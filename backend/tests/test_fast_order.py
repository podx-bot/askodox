"""Owner 2026-12-16 18:51: "only Cash is fast; parcel and delivery are slow" -- one call does the whole order, the
customer marks their own place, the delivery person's taps move the order and the cash."""
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from app.services import fast_order
from app.services.delivery_track_page import render
from app.services.pos_store import PosError
from tests.test_counter_delivery import OWNER, RAVI, env  # noqa: F401  (the same small shop)


def _fast(env, txn, **extra):
    _, desk, jobs, shop, item, _ = env
    return fast_order.run(desk, jobs, shop, OWNER, {"items": [{"product_id": item, "qty": 2}], "client_txn_id": txn, **extra})


def test_parcel_paid_in_cash_is_one_call_and_only_one_order(env):
    store, desk, _, shop, _, _ = env
    out = _fast(env, "ctr-fast-0001", kind="takeaway", pay="cash")
    order = out["order"]
    assert out["token"] == 1 and out["problems"] == [] and out["job"] is None
    assert order["stage"] in ("accepted", "preparing") and order["invoice"]["balance_paise"] == 0
    assert order["invoice"]["total_paise"] == 8000
    again = _fast(env, "ctr-fast-0001", kind="takeaway", pay="cash")  # no answer came: sent again
    assert (again["order"]["id"], again["token"], again["order"]["invoice"]["id"]) == (order["id"], 1, order["invoice"]["id"])
    with store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM pos_invoices WHERE business_id = ?", (shop,)).fetchone()[0] == 1


def test_a_paid_counter_parcel_closes_by_itself_an_unpaid_one_waits(env):
    store, desk, _, shop, _, _ = env
    paid = _fast(env, "ctr-fast-0002", kind="takeaway", pay="cash")["order"]["id"]
    later = _fast(env, "ctr-fast-0003", kind="takeaway")["order"]["id"]
    clock = datetime.now(timezone.utc)
    for minutes in (60, 120, 120, 120, 180, 180, 180):
        desk._now = lambda m=minutes: clock + timedelta(minutes=m)
        desk.escalate_due()
    assert desk.order(shop, OWNER, paid)["stage"] == "done"
    assert desk.order(shop, OWNER, later)["stage"] == "packed"


def test_delivery_asks_the_shops_own_people_and_no_address_is_fine(env):
    _, desk, jobs, shop, _, _ = env
    out = _fast(env, "ctr-fast-0004", kind="delivery", phone="9400000811", ready_min=10)
    assert out["riders"] == "asked" and out["place_known"] is False  # Ravi never said "free": he is asked all the same
    assert [a["user"] for a in out["job"]["asks"]] == [RAVI] and out["job"]["collect_paise"] == 8000
    assert "Mark your place" in out["job"]["share_text"]
    again = _fast(env, "ctr-fast-0004", kind="delivery", phone="9400000811", ready_min=10)
    assert again["job"]["id"] == out["job"]["id"]
    jobs.set_status(RAVI, "off")
    alone = _fast(env, "ctr-fast-0005", kind="delivery", phone="9400000822", address="Bus stand road", pay="cash")
    assert alone["riders"] == "none" and alone["problems"] == []
    assert alone["job"]["share_text"] and "Track your order" in alone["job"]["share_text"] and alone["job"]["collect_paise"] == 0


def test_the_customer_marks_the_place_once(env):
    store, desk, jobs, shop, _, maps = env
    out = _fast(env, "ctr-fast-0006", kind="delivery", phone="9400000811")
    token = out["job"]["track_path"].split("/")[-1]
    page = render(jobs.public(token), token)
    assert f'action="/t/{token}/where"' in page and "refresh" not in page and "9400000811" not in page
    with pytest.raises(PosError):
        desk.set_place(jobs.order_of(token), None, None, "x")
    order = desk.set_place(jobs.order_of(token), 16.37, 80.85, "")
    jobs.place_came(token, order)
    job = jobs.of_order(shop, OWNER, out["order"]["id"])
    assert job["km"] == 2.1 and job["maps_url"].endswith("destination=16.370000,80.850000")
    assert "/where" not in render(jobs.public(token), token)
    with pytest.raises(PosError):
        desk.set_place(out["order"]["id"], 1.0, 1.0, "")


def test_the_riders_taps_move_the_order_and_the_cash(env):
    store, desk, jobs, shop, _, _ = env
    out = _fast(env, "ctr-fast-0007", kind="delivery", phone="9400000811", address="Main road")
    oid, jid = out["order"]["id"], out["job"]["id"]
    jobs.answer(RAVI, jid, "now")
    fast_order.rider_step(desk, jobs.step(RAVI, jid, "picked"), "picked")
    assert desk.order(shop, OWNER, oid)["stage"] == "out_for_delivery"
    fast_order.rider_step(desk, jobs.step(RAVI, jid, "done", "cash"), "done", "cash")
    order = desk.order(shop, OWNER, oid)
    assert order["stage"] == "done" and order["invoice"]["balance_paise"] == 0 and order["assignee"] == "Ravi"


def test_upi_at_the_door_is_left_for_the_shop_to_check(env):
    _, desk, jobs, shop, _, _ = env
    out = _fast(env, "ctr-fast-0008", kind="delivery", phone="9400000811", address="Main road")
    jobs.answer(RAVI, out["job"]["id"], "now")
    jobs.step(RAVI, out["job"]["id"], "picked")
    fast_order.rider_step(desk, jobs.step(RAVI, out["job"]["id"], "done", "upi"), "done", "upi")
    order = desk.order(shop, OWNER, out["order"]["id"])
    assert order["stage"] == "delivered" and order["invoice"] is None


def test_the_page_follows_the_order_when_an_outside_app_took_it(env):
    _, desk, jobs, shop, _, _ = env
    jobs.set_status(RAVI, "off")
    out = _fast(env, "ctr-fast-0009", kind="delivery", phone="9400000811", address="Main road", pay="upi")
    oid, token = out["order"]["id"], out["job"]["track_path"].split("/")[-1]
    for stage in ("ready", "packed"):
        if desk.order(shop, OWNER, oid)["stage"] != stage:
            desk.advance(shop, OWNER, oid, "ready") if stage == "ready" and desk.order(shop, OWNER, oid)["stage"] in (
                "accepted", "preparing") else desk.advance(shop, OWNER, oid, stage)
    desk.advance(shop, OWNER, oid, "out_for_delivery", assignee="Porter")
    assert jobs.public(token)["status"] == "picked"


def test_routes(tmp_path):
    import server

    with TestClient(server.app) as client:
        assert client.get("/t/static/where.js").headers["content-type"].startswith("text/javascript")
        assert client.get("/t/nosuchtoken1234").status_code == 404
        assert client.post("/t/nosuchtoken1234/where", data={"address": "Main road"}, follow_redirects=False).status_code == 303
        assert client.post("/api/pos/businesses/b/desk/fast-order", json={"items": [{"product_id": "p"}],
                                                                           "client_txn_id": "ctr-fast-0010"}).status_code == 401


def test_i_gave_it_is_one_tap_from_the_kitchen(env):
    _, desk, _, shop, _, _ = env
    oid = _fast(env, "ctr-fast-0011", kind="takeaway")["order"]["id"]
    assert desk.advance(shop, OWNER, oid, "handed")["stage"] == "handed"
    assert desk.bill(shop, OWNER, oid, [{"method": "cash", "amount_paise": 8000}])["stage"] == "done"
    with pytest.raises(PosError):
        desk.advance(shop, OWNER, _fast(env, "ctr-fast-0012", kind="takeaway")["order"]["id"], "done")


def test_the_chosen_person_is_on_the_order_at_once(env):
    _, desk, jobs, shop, item, _ = env
    out = _fast(env, "ctr-fast-0013", kind="delivery", phone="9400000811", address="Main road", rider=RAVI, rider_label="Ravi")
    assert out["order"]["assignee"] == "Ravi" and [a["user"] for a in out["job"]["asks"]] == [RAVI]
    plain = desk.place(OWNER, None, {"items": [{"product_id": item, "qty": 1}], "client_txn_id": "ctr-fast-0014",
                                     "kind": "takeaway"}, business_id=shop, source="counter")
    with pytest.raises(PosError):
        fast_order.ride(desk, jobs, shop, OWNER, plain["id"])
