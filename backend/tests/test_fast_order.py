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


@pytest.mark.parametrize("hour_utc", [2, 8, 16, 18, 21])  # 7:30 AM, 1:30 PM, 9:30 PM, 11:30 PM, 2:30 AM in India
def test_a_counter_order_is_for_now_even_after_the_usual_hours(env, hour_utc):
    """2026-12-16: a parcel sold at the counter after 9 PM was promised for the next morning and stayed Preparing. An order
    sent from home at night still waits for the opening."""
    from app.services.delivery_promise import promise

    store, desk, _, shop, _, _ = env
    at = datetime.now(timezone.utc).replace(hour=hour_utc, minute=0, second=0, microsecond=0) + timedelta(days=1)
    desk._now = lambda: at
    with store._connect() as conn:
        here = promise(conn, shop, "takeaway", at, at_shop=True)["by"]
        home = promise(conn, shop, "takeaway", at)["by"]
    assert datetime.fromisoformat(here) - at <= timedelta(hours=1)
    if hour_utc in (16, 18, 21):
        assert datetime.fromisoformat(home) - at > timedelta(hours=3)
    order = _fast(env, f"ctr-night-{hour_utc:04d}", kind="takeaway", pay="cash")["order"]
    assert datetime.fromisoformat(order["promise"]["by"]) - at <= timedelta(hours=1)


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


def test_the_chosen_person_is_asked_and_stands_on_the_order_once_they_say_yes(env):
    _, desk, jobs, shop, item, _ = env
    out = _fast(env, "ctr-fast-0013", kind="delivery", phone="9400000811", address="Main road", rider=RAVI)
    assert out["order"]["assignee"] == "" and [a["user"] for a in out["job"]["asks"]] == [RAVI]
    jobs.answer(RAVI, out["job"]["id"], "now")
    assert desk.order(shop, OWNER, out["order"]["id"])["assignee"] == "Ravi"
    view = jobs.step(RAVI, out["job"]["id"], "cancelled")  # cannot go after all
    fast_order.rider_step(desk, view, "cancelled")
    assert desk.order(shop, OWNER, out["order"]["id"])["assignee"] == ""
    plain = desk.place(OWNER, None, {"items": [{"product_id": item, "qty": 1}], "client_txn_id": "ctr-fast-0014",
                                     "kind": "takeaway"}, business_id=shop, source="counter")
    with pytest.raises(PosError):
        fast_order.ride(desk, jobs, shop, OWNER, plain["id"])


def test_nobody_then_somebody_the_same_delivery_asks_again(env):
    _, desk, jobs, shop, _, _ = env
    jobs.set_status(RAVI, "off")
    out = _fast(env, "ctr-fast-0015", kind="delivery", phone="9400000811", address="Main road")
    assert out["riders"] == "none"
    jobs.set_status(RAVI, "free")
    again = fast_order.ride(desk, jobs, shop, OWNER, out["order"]["id"])
    assert again["riders"] == "asked" and again["job"]["id"] == out["job"]["id"]
    jobs.answer(RAVI, again["job"]["id"], "no")
    assert fast_order.ride(desk, jobs, shop, OWNER, out["order"]["id"], rider=RAVI)["riders"] == "asked"


def test_the_rider_collects_the_real_bill_and_a_paid_order_collects_nothing(env):
    store, desk, jobs, shop, item, _ = env
    with store._tx() as conn:
        conn.execute("UPDATE pos_products SET offer = ? WHERE id = ?", ('{"kind": "percent", "bp": 1000}', item))
        off = store.order_discounts(conn, shop, {item: 2000}).get(item, 0)
    out = _fast(env, "ctr-fast-0016", kind="delivery", phone="9400000811", address="Main road")
    assert off == 800
    assert out["job"]["collect_paise"] == 8000 - off == out["order"]["due_paise"]


def test_a_cashier_who_may_not_accept_app_orders_still_sends_the_counter_order(env):
    store, desk, jobs, shop, item, _ = env
    store.set_member(shop, OWNER, "9400000803", "cashier", label="Sita")
    sita = "app-phone-9400000803"
    out = fast_order.run(desk, jobs, shop, sita, {"items": [{"product_id": item, "qty": 1}], "client_txn_id": "ctr-fast-0017",
                                                  "kind": "delivery", "phone": "9400000811", "address": "Main road", "pay": "cash"})
    assert out["problems"] == [] and out["order"]["invoice"]["balance_paise"] == 0 and out["job"]["collect_paise"] == 0


def test_no_phone_number_on_the_public_page(env):
    _, desk, jobs, _, _, _ = env
    out = _fast(env, "ctr-fast-0018", kind="delivery", phone="9400000811")
    token = out["job"]["track_path"].split("/")[-1]
    jobs.place_came(token, desk.set_place(out["order"]["id"], 16.37, 80.85, ""))
    assert "9400000811" not in render(jobs.public(token), token)
    with_number = _fast(env, "ctr-fast-0019", kind="delivery", phone="9400000811", address="9400000811 ki ivvandi")
    token = with_number["job"]["track_path"].split("/")[-1]
    assert "9400000811" not in render(jobs.public(token), token)


def test_all_of_it_on_a_bill_made_before(env):
    _, desk, _, shop, _, _ = env
    oid = _fast(env, "ctr-fast-0020", kind="takeaway", pay="cash")["order"]["id"]
    assert desk.bill(shop, OWNER, oid, pay_full={"method": "cash"})["invoice"]["balance_paise"] == 0


def test_a_counter_delivery_needs_no_phone_number(env):
    """Owner 2026-12-17: the walk-in delivery stopped at "Tap the phone number" -- the cashier has no time to type it.
    The order goes with only what was said (or nothing); the delivery person calls the shop."""
    said = _fast(env, "ctr-fast-0101", kind="delivery", address="Gandhi nagar 3rd line", pay="cash")
    assert said["order"]["kind"] == "delivery" and said["order"]["customer_phone"] == ""
    assert said["place_known"] is True and said["job"] is not None
    nothing = _fast(env, "ctr-fast-0102", kind="delivery")
    assert nothing["order"]["kind"] == "delivery" and nothing["job"] is not None
    assert nothing["place_known"] is False


def test_the_counter_is_not_stopped_by_the_buyers_menu_rules(env):
    """Owner 2026-12-17: finished-for-today, a big parcel and an ask-the-price item all go at the counter."""
    store, desk, _, shop, item, _ = env
    with store._tx() as conn:
        conn.execute("UPDATE pos_products SET sold_out_on = ? WHERE id = ?", (desk._today(), item))
    big = fast_order.run(desk, None, shop, OWNER, {"items": [{"product_id": item, "qty": 100}],
                                                   "client_txn_id": "ctr-fast-0201", "kind": "takeaway"})
    assert big["order"]["kind"] == "takeaway" and big["token"] >= 1
    with store._connect() as conn:  # a buyer still cannot order what is finished, nor 100 at once
        with pytest.raises(PosError):
            desk._items_from(conn, shop, [{"product_id": item, "qty": 1}], "buyer-1", check_left=True)
        lines = desk._items_from(conn, shop, [{"product_id": item, "qty": 100}], "", staff=True)
    assert lines[0]["qty_milli"] == 100_000
