"""Owner 2026-12-25: "I give 1000 for a 400 bill" is said before, both phones show the same change, nobody is blamed."""
import pytest

from app.services import change_money as cm
from app.services.delivery_track_page import render
from app.services.pos_store import PosError
from tests.test_counter_delivery import OWNER, RAVI, env  # noqa: F401

BUYER = "app-phone-9400000811"
KIRAN = "app-phone-9400000803"


def _buy(env, txn="buy-chg-0001", qty=10, **extra):
    store, desk, jobs, shop, item, _ = env
    code = desk.qr_codes(shop, OWNER)["shop"]
    order = desk.place(BUYER, code, {"items": [{"product_id": item, "qty": qty}], "client_txn_id": txn, "kind": "delivery",
                                     "address": "Main road, temple side", "phone": "9400000811", **extra})
    return order


def _given(env, order, sent=None):
    store, desk, jobs, shop, _, _ = env
    if order["stage"] == "placed":
        desk.confirm(shop, OWNER, order["id"])
    job = jobs.create(shop, OWNER, {"to": "Main road", "collect_paise": 40000, "desk_order_id": order["id"], "ask": [RAVI]})
    jobs.give(shop, OWNER, job["id"], RAVI)
    return job["id"], cm.ChangeMoney(store, (lambda *a: sent.append(a)) if sent is not None else None)


def test_chips_are_round_amounts_over_the_bill():
    assert cm.chips(40000) == [50000, 100000]
    assert cm.chips(13000) == [20000, 50000, 100000]
    assert cm.chips(50000) == [60000, 100000]
    assert all(c > 185000 for c in cm.chips(185000))


@pytest.mark.parametrize("bad", ["abc", None, -5, 0, 100, 99_00_00_00_000, 3.0e400, [], True])
def test_a_wrong_note_never_stops_the_order(env, bad):
    order = _buy(env, cash_note_paise=bad)
    assert order["stage"] != "rejected" and order["change"]["note_paise"] == 0 and order["change"]["can_note"]


def test_said_with_the_order_carried_agreed(env):
    store, desk, jobs, shop, _, _ = env
    order, sent = _buy(env, cash_note_paise=100000), []
    assert (order["change"]["note_paise"], order["change"]["carry_paise"], order["pay_choice"]) == (100000, 60000, "cash")
    job, work = _given(env, order, sent)
    assert jobs.mine(RAVI)["running"][0]["change"]["carry_paise"] == 60000
    work.rider_has(RAVI, job, "yes")
    assert sent[-1][0] == BUYER and "₹600" in sent[-1][1]
    jobs.step(RAVI, job, "picked")
    asked = work.at_door(RAVI, job, 100000)
    assert asked["door"] == "asked" and asked["back_paise"] == 60000 and "₹600" in sent[-1][1]
    with pytest.raises(PosError) as changed:
        work.customer_answer(order["id"], "yes", 100000, 10000, customer=BUYER)
    assert changed.value.code == "changed"
    with pytest.raises(PosError) as other:
        work.customer_answer(order["id"], "yes", 100000, 60000, customer=KIRAN)
    assert other.value.status == 404
    assert work.customer_answer(order["id"], "yes", 100000, 60000, customer=BUYER)["door"] == "agreed"
    with pytest.raises(PosError):
        work.at_door(RAVI, job, 40000)  # after the yes the person cannot rewrite it
    jobs.step(RAVI, job, "done", "cash")
    assert jobs.mine(RAVI)["cash_today"][0]["paise"] == 40000


def test_a_finish_that_says_nothing_still_asks_the_customer(env):
    """The person took ₹1000 and only tapped "cash, done" (older app too): the customer sees it and can say no."""
    store, _, jobs, _, _, _ = env
    order, sent = _buy(env, cash_note_paise=100000), []
    job, work = _given(env, order, sent)
    jobs.step(RAVI, job, "done", "cash")
    with store._connect() as conn:
        got = cm.view(conn, work._order(conn, order["id"]))
    assert (got["door"], got["back_paise"]) == ("asked", 60000)
    work.customer_answer(order["id"], "no", 100000, 60000, customer=BUYER)
    assert {s[0] for s in sent[-2:]} == {RAVI, OWNER}  # after the finish the owner hears it too
    assert jobs.mine(RAVI)["change_open"][0]["change"]["door"] == "not_yet"


def test_no_note_said_the_customer_can_still_correct_exact(env):
    store, _, jobs, _, _, _ = env
    order, sent = _buy(env), []
    job, work = _given(env, order, sent)
    jobs.step(RAVI, job, "done", "cash")
    with store._connect() as conn:
        assert cm.view(conn, work._order(conn, order["id"]))["door"] == "exact"
    out = work.customer_answer(order["id"], "change", 40000, 0, given=50000, customer=BUYER)
    assert (out["door"], out["claim_paise"]) == ("not_yet", 50000)
    assert "₹500" in sent[-1][2]


def test_owed_needs_the_customers_yes_and_the_person_keeps_it_in_the_count(env):
    store, _, jobs, shop, _, _ = env
    order, sent = _buy(env), []
    job, work = _given(env, order, sent)
    jobs.step(RAVI, job, "picked")
    assert work.at_door(RAVI, job, 100000, no_change=True)["door"] == "owed_ask"
    with pytest.raises(PosError):
        work.shop_gave(shop, OWNER, order["id"])  # nothing is owed before the customer agrees to the amount
    assert work.customer_answer(order["id"], "yes", 100000, 60000, customer=BUYER)["door"] == "owed"
    jobs.step(RAVI, job, "done", "cash")
    assert jobs.mine(RAVI)["cash_today"][0]["paise"] == 100000
    assert jobs.day(shop, OWNER)["people"][0]["cash_paise"] == 100000
    with pytest.raises(PosError):
        work.shop_gave(shop, RAVI, order["id"])
    assert work.shop_gave(shop, OWNER, order["id"])["door"] == "settled"
    assert work.customer_answer(order["id"], "no", 100000, 60000, customer=BUYER)["door"] == "owed"
    work.shop_gave(shop, OWNER, order["id"])
    assert work.customer_answer(order["id"], "yes", 100000, 60000, customer=BUYER)["door"] == "agreed"
    assert jobs.day(shop, OWNER)["people"][0]["cash_paise"] == 100000


def test_change_taken_from_the_shop_is_counted(env):
    _, _, jobs, _, _, _ = env
    order = _buy(env, cash_note_paise=100000)
    job, work = _given(env, order)
    work.rider_has(RAVI, job, "shop")
    jobs.step(RAVI, job, "done", "upi")  # paid by UPI in the end: the ₹600 is still with the person
    assert jobs.mine(RAVI)["cash_today"][0]["paise"] == 60000


def test_the_carrier_never_gets_the_customers_link(env):
    _, desk, jobs, shop, _, _ = env
    order = _buy(env, cash_note_paise=100000)
    job, _ = _given(env, order)
    assert jobs.mine(RAVI)["running"][0]["track_path"] == ""
    assert jobs.job(shop, OWNER, job)["track_path"].startswith("/t/")
    assert desk.order(shop, RAVI, order["id"])["track"] is None and desk.order(shop, OWNER, order["id"])["track"]


def test_link_page_shows_both_questions_and_works_after_the_finish(env):
    store, _, jobs, shop, _, _ = env
    order = _buy(env)
    job, work = _given(env, order)
    token = jobs.token_of(job)
    page = render(jobs.public(token), token)
    assert 'action="/t/' in page and "₹1000" in page and "ఆపు" not in page
    assert work.order_by_link(token) == order["id"] and work.order_by_link("nope") == ""
    work.note(order["id"], 100000)
    jobs.step(RAVI, job, "done", "cash")
    assert "మీ చేతికి వచ్చాయా" in render(jobs.public(token), token)
    assert work.order_by_link(token) == order["id"]
    work.customer_answer(order["id"], "yes", 100000, 60000)


def test_online_order_is_never_asked_and_upi_drops_the_note(env):
    _, desk, _, _, _, _ = env
    order = _buy(env, cash_note_paise=100000)
    assert desk.set_pay_choice(BUYER, order["id"], "online")["change"] is None


def test_exact_follows_the_bill(env):
    store, _, _, _, _, _ = env
    order = _buy(env, cash_note_paise=-1)
    assert order["change"]["exact"] and order["change"]["carry_paise"] == 0
    with store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET bill_paise = 42000, invoice_id = NULL WHERE id = ?", (order["id"],))
        got = cm.view(conn, cm.ChangeMoney._order(conn, order["id"]))
    assert got["note_paise"] == 42000 and got["exact"]


def test_routes(tmp_path, monkeypatch):
    """The whole road over HTTP: the note goes with the order, a stranger gets 404, the link page answers."""
    import dataclasses

    from fastapi.testclient import TestClient

    from app.services import rate_limit
    from app.services.session_tokens import issue_token
    from server import app, container

    rate_limit.reset_for_tests()
    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, database_path=str(tmp_path / "http.db")))
    for name in ("pos_store", "pos_frontdesk"):
        monkeypatch.setattr(container, name, None, raising=False)
    client = TestClient(app)

    def who(user):
        return {"Authorization": "Bearer " + issue_token(user, container.settings.session_token_secret)}

    shop = client.post("/api/pos/businesses", headers=who(OWNER), json={"name": "Change Tiffins", "state_code": "37"}).json()
    item = client.post(f"/api/pos/businesses/{shop['id']}/products", headers=who(OWNER), json={
        "name": "Idli", "unit": "plate", "price_paise": 4000, "rate_bp": 0, "category": "exempt", "price_includes_tax": True}).json()
    code = client.get(f"/api/pos/businesses/{shop['id']}/desk/qr", headers=who(OWNER)).json()["shop"]
    body = {"code": code, "items": [{"product_id": item["id"], "qty": 10}], "kind": "delivery", "address": "Main road temple",
            "phone": "9400000811", "client_txn_id": "http-chg-0001"}
    bad = client.post("/api/pos/order-desk/orders", headers=who(BUYER), json={**body, "cash_note_paise": "lots"})
    assert bad.status_code == 200, bad.text
    oid = bad.json()["id"]
    assert client.post(f"/api/pos/order-desk/mine/{oid}/cash-note", headers=who(KIRAN), json={"note_paise": 100000}).status_code == 404
    said = client.post(f"/api/pos/order-desk/mine/{oid}/cash-note", headers=who(BUYER), json={"note_paise": 100000})
    assert said.status_code == 200 and said.json()["change"]["carry_paise"] == 60000
    ride = client.post(f"/api/pos/businesses/{shop['id']}/desk/orders/{oid}/ride", headers=who(OWNER), json={"rider": ""}).json()
    path = ride["job"]["track_path"]
    assert "₹600" in client.get(path).text
    done = client.post(f"{path}/cash", data={"act": "note", "value": "50000", "given": "0", "back": "0"}, follow_redirects=False)
    assert done.status_code == 303 and "₹100" in client.get(path).text
