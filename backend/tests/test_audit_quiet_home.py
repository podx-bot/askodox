"""Home's question "is a trip, an offer or a delivery of mine going on?" (full audit 2026-12-28): every open phone asked it every
15 seconds, 28 ms of the one processor each time. Almost everybody gets the empty answer from a few short looks now, with
``again_s`` = when to ask again; whoever can get a 20-second offer (partners, a shop's own delivery people) keeps the short pace."""
import uuid

import pytest
from fastapi.testclient import TestClient

from app.api.routes import dispatch
from app.services.session_tokens import issue_token
from tests.test_dispatch_http import _driver, _town, _user, env  # noqa: F401 - the same city of drivers


def _ask(client, headers):
    out = client.get("/api/dispatch/me", headers=headers)
    assert out.status_code == 200, out.text
    return out.json()


def test_nobody_special_gets_the_empty_answer_without_the_long_way(env, monkeypatch):  # noqa: F811
    client, container, _ = env
    _, who = _user(container)
    long_way = _ask(client, who)
    assert {k: v for k, v in long_way.items() if k not in ("consent", "again_s")} == {
        "trip": None, "offers": [], "driving": [], "partner": None, "fees_owed": []}
    assert long_way["again_s"] == 300 and long_way["consent"]["agreed"] is False and long_way["consent"]["text"]["te"]
    monkeypatch.setattr(dispatch, "_shop_jobs", lambda request: pytest.fail("the long way for a person with nothing"))
    monkeypatch.setattr(dispatch._delivery(), "_partners", lambda container: pytest.fail("every partner read again"))
    assert _ask(client, who) == long_way
    client.post("/api/dispatch/consent", headers=who)
    assert _ask(client, who)["consent"]["agreed"] is True


def test_partners_and_trips_keep_the_short_pace(env):  # noqa: F811
    client, container, _ = env
    pickup, drop = _town()
    _, driver = _user(container)
    _driver(client, driver, pickup)
    mine = _ask(client, driver)
    assert mine["partner"]["status"] == "ACTIVE" and mine["again_s"] == 15
    _, customer = _user(container)
    assert _ask(client, customer)["again_s"] == 300
    client.post("/api/dispatch/request", headers=customer, json={"vehicle": "auto", "pickup": pickup, "drop": drop})
    asked = _ask(client, customer)
    assert asked["trip"]["status"] == "PARTNER_SEARCH" and asked["again_s"] == 15
    assert _ask(client, driver)["offers"], "his offer is there"
    client.post(f"/api/dispatch/trips/{asked['trip']['job_id']}/cancel", headers=customer, json={})
    assert _ask(client, customer)["trip"] is None and _ask(client, customer)["again_s"] == 300


def test_a_shops_own_delivery_person_is_asked_in_time(env):  # noqa: F811
    client, container, _ = env

    def person():
        digits = "9" + str(uuid.uuid4().int)[:9]
        return digits, {"Authorization": f"Bearer {issue_token('app-phone-91' + digits, container.settings.session_token_secret)}"}

    _, owner = person()
    number, ravi = person()
    helper, sita = person()
    shop = client.post("/api/pos/businesses", headers=owner, json={"name": "Audit bakery", "registration_type": "unregistered",
                                                                   "state_code": "37", "template": "kirana"}).json()["id"]
    assert _ask(client, ravi)["again_s"] == 300
    for phone, role in ((number, "delivery"), (helper, "cashier")):
        client.post(f"/api/pos/businesses/{shop}/members", headers=owner, json={"phone": phone, "role": role, "label": role})
    assert _ask(client, ravi)["again_s"] == 15, "delivery staff have no partner record"
    assert _ask(client, sita)["again_s"] == 300
    client.get(f"/api/pos/businesses/{shop}/products", headers=sita)  # she opened the shop once
    client.put("/api/me/work-status", headers=sita, json={"colour": "free"})  # green = may be asked now
    assert _ask(client, sita)["again_s"] == 15
    client.post("/api/dispatch/consent", headers=sita)
    made = client.post(f"/api/pos/businesses/{shop}/delivery-jobs", headers=owner,
                       json={"from": "Shop", "to": "Market", "ask": "auto"})
    assert made.status_code == 200, made.text
    offer = _ask(client, sita)["offers"][0]
    client.post(f"/api/dispatch/offers/shop/{offer['job_id']}/answer", headers=sita, json={"answer": "accept"})
    assert _ask(client, sita)["driving"][0]["job_id"] == offer["job_id"]
