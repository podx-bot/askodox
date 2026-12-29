"""A page that waits for ONE thing asks for that one (full audit 2026-12-28, DT-08): the delivery a shop has just asked for, the change
at the door, the payment on the desk phone. Every three to five seconds the whole list came (60 jobs, 50 payments)."""
from dataclasses import replace

import pytest
from fastapi.testclient import TestClient

from app.services import rate_limit
from app.services.session_tokens import issue_token

OWNER, RAVI, SURESH, KIRAN, BUYER = (f"app-phone-960000003{n}" for n in range(5))


class World:
    def __init__(self, path, monkeypatch):
        from app.api.app_factory import create_app

        monkeypatch.setenv("PODX_DATABASE_PATH", path)
        monkeypatch.setenv("SESSION_TOKEN_SECRET", "one-of-a-list")
        monkeypatch.setattr(rate_limit, "check", lambda *a, **k: None)
        monkeypatch.setattr(rate_limit, "check_key", lambda *a, **k: None)
        self.app = create_app()
        container = self.app.state.container
        monkeypatch.setattr(container, "settings", replace(container.settings, secrets_key="k" * 40))
        self.http, self.secret = TestClient(self.app, raise_server_exceptions=False), container.settings.session_token_secret
        for person in (RAVI, SURESH):
            self.go("POST", "/api/dispatch/consent", person)
        self.shop, self.other = self.new_shop("Shop A"), self.new_shop("Shop B")

    def go(self, way, path, who=OWNER, ok=True, **body):
        out = self.http.request(way, path, headers={"Authorization": f"Bearer {issue_token(who, self.secret)}"}, json=body or None)
        assert not ok or out.status_code < 300, (path, out.status_code, out.text[:300])
        return out.json() if ok else out

    def new_shop(self, name):
        shop = self.go("POST", "/api/pos/businesses", name=name, state_code="36", template="restaurant")["id"]
        for person, label in ((RAVI, "Ravi"), (SURESH, "Suresh")):
            self.go("POST", f"/api/pos/businesses/{shop}/members", phone=person[-10:], role="delivery", label=label)
        return shop

    def job(self, shop=None, ask=RAVI, **body):
        return self.go("POST", f"/api/pos/businesses/{shop or self.shop}/delivery-jobs", **{"from": "Uyyuru", "to": "Main road", "ask": [ask], **body})["id"]


@pytest.fixture()
def world(tmp_path, monkeypatch):
    return World(str(tmp_path / "one.db"), monkeypatch)


def test_the_shop_asks_for_one_delivery(world):
    base = f"/api/pos/businesses/{world.shop}/delivery-jobs"
    world.go("POST", f"/api/pos/businesses/{world.shop}/members", phone=KIRAN[-10:], role="kitchen", label="Kiran", tools=[])
    first, second, theirs = world.job(ask=KIRAN), world.job(ask=SURESH), world.job(world.other)
    whole = world.go("GET", base)
    one = world.go("GET", f"{base}?id={second}")
    assert {j["id"] for j in whole["jobs"]} == {first, second}  # without the id: as before
    assert [j["id"] for j in one["jobs"]] == [second] and set(one) == set(whole)
    assert one["jobs"][0] == next(j for j in whole["jobs"] if j["id"] == second)
    assert world.go("GET", f"{base}?id={theirs}")["jobs"] == [] and world.go("GET", f"{base}?id=nothing")["jobs"] == []
    # A helper sees only the ones he was asked for, with an id too; a stranger none.
    assert [j["id"] for j in world.go("GET", f"{base}?id={first}", KIRAN)["jobs"]] == [first]
    assert world.go("GET", f"{base}?id={second}", KIRAN)["jobs"] == []
    assert world.go("GET", f"{base}?id={first}", BUYER, ok=False).status_code == 404


def test_who_delivers_asks_for_one_of_his(world):
    page = "/api/me/delivery-jobs"
    first, second = world.job(), world.job(world.other)
    world.job(ask=SURESH)
    assert {j["id"] for j in world.go("GET", page, RAVI)["offers"]} == {first, second}
    one = world.go("GET", f"{page}?id={second}", RAVI)
    assert ([j["id"] for j in one["offers"]], one["running"], one["change_open"]) == ([second], [], [])
    assert world.go("GET", f"{page}?id={second}", SURESH)["offers"] == []  # he was never asked
    world.go("POST", f"{page}/{first}/answer", RAVI, answer="now")
    world.go("POST", f"/api/pos/businesses/{world.shop}/delivery-jobs/{first}/give", person=RAVI)
    one = world.go("GET", f"{page}?id={first}", RAVI)
    assert ([j["id"] for j in one["running"]], one["offers"]) == ([first], [])
    assert one["running"] == [j for j in world.go("GET", page, RAVI)["running"] if j["id"] == first]
    assert world.go("GET", f"{page}?id={first}", SURESH)["running"] == []


def test_the_change_at_the_door_is_followed_after_the_finish_too(world):
    item = world.go("POST", f"/api/pos/businesses/{world.shop}/products", name="Dosa", unit="plate", price_paise=4000)["id"]
    code = world.go("GET", f"/api/pos/businesses/{world.shop}/desk/qr")["shop"]
    order = world.go("POST", "/api/pos/order-desk/orders", BUYER, code=code, items=[{"product_id": item, "qty": 10}], kind="delivery",
                     address="Main road, temple side", name="Lakshmi", phone="9400000811", client_txn_id="one-order-0001", cash_note_paise=100000)
    if order["stage"] == "placed":
        world.go("POST", f"/api/pos/businesses/{world.shop}/desk/orders/{order['id']}/confirm", decisions={})
    job = world.job(collect_paise=40000, desk_order_id=order["id"])
    world.go("POST", f"/api/pos/businesses/{world.shop}/delivery-jobs/{job}/give", person=RAVI)
    door = lambda part: world.go("GET", f"/api/me/delivery-jobs?id={job}", RAVI)[part][0]["change"]  # noqa: E731
    assert door("running")["carry_paise"] == 60000
    world.go("POST", f"/api/me/delivery-jobs/{job}/step", RAVI, step="picked")
    world.go("POST", f"/api/me/delivery-jobs/{job}/step", RAVI, step="done", money="cash")
    said = world.go("POST", f"/api/pos/order-desk/mine/{order['id']}/change", BUYER, answer="no", seen_given_paise=100000, seen_back_paise=60000)["change"]
    assert said["door"] == "not_yet"
    assert door("change_open")["door"] == "not_yet"


def test_the_desk_phone_asks_for_the_payment_it_waits_for(world):
    method = world.go("POST", "/api/me/payment-methods", kind="upi", upi_id="ravi@ybl", payee_name="Shop")["methods"][0]
    base = f"/api/pos/businesses/{world.shop}/collect"
    world.go("PUT", base, method_id=method["id"])
    ids = [world.go("POST", f"{base}/requests", amount_paise=25000 + n)["id"] for n in range(3)]
    whole = world.go("GET", f"{base}/requests")["requests"]
    assert {r["id"] for r in whole} == set(ids)
    assert world.go("GET", f"{base}/requests?id={ids[1]}")["requests"] == [r for r in whole if r["id"] == ids[1]]
    assert world.go("GET", f"{base}/requests?id=nothing")["requests"] == []
    world.go("POST", f"{base}/requests/{ids[1]}", action="confirm", checked_bank=True)
    assert world.go("GET", f"{base}/requests?id={ids[1]}")["requests"][0]["status"] == "confirmed"  # paid: still the one asked for
    assert world.go("GET", f"/api/pos/businesses/{world.other}/collect/requests?id={ids[0]}")["requests"] == []
