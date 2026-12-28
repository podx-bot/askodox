"""Owner 2026-12-12: (1) online-paid orders and returning customers' cash orders are accepted by themselves, a NEW
customer's cash order rings the shop for a one-tap yes / no; (2) after the yes the steps move by themselves --
Preparing at once, Ready at the ready-by time, Packed with it, Served 10 min after Ready at a table, Handed over when
the buyer taps "I got it" or pays at the counter, Done when paid; the shop corrects with one tap "not ready yet"."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore
from app.services.shop_order_rules import decide, describe, parse_said

OWNER = "app-phone-9400000301"
BUYER = "app-phone-9876500031"
T0 = datetime(2026, 12, 12, 6, 30, tzinfo=timezone.utc)  # 12:00 IST


def _env(tmp_path, template="restaurant"):
    tmp_path.mkdir(parents=True, exist_ok=True)
    now = [T0]
    store = PosStore(str(tmp_path / "steps.db"), clock=lambda: now[0])
    pushes = []
    desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda u, t, b, r, k: pushes.append((u, t, b, k)))
    biz = store.create_business(OWNER, {"name": "Test Hotel", "template": template, "state_code": "37"})["id"]
    item = store.add_product(biz, OWNER, {"name": "Test Tea", "unit": "pcs", "price_paise": 2000})["id"]
    return desk, store, biz, item, now, pushes


def _place(desk, biz, item, txn, kind="takeaway", user=BUYER):
    return desk.place(user, f"{QR_PREFIX}{biz}", {"items": [{"product_id": item}], "kind": kind, "client_txn_id": txn})


def _returning(desk, store, biz, item):
    first = _place(desk, biz, item, "txn-first-0001")
    assert first["stage"] == "placed"
    with store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET stage = 'done', delivered_at = ? WHERE id = ?", (T0.isoformat(), first["id"]))


def _stage(desk, biz, order_id):
    return desk.order(biz, OWNER, order_id)["stage"]


def test_rule_paid_or_returning_accepts_new_cash_asks():
    rules = {"auto_accept": True, "close_after": "", "open_from": "", "min_order_paise": 0, "max_km": None,
             "no_delivery": False}
    order = {"kind": "takeaway", "total_paise": 2000, "items": ["Tea"]}
    assert decide(rules, order, T0, short=[], alternatives=[], paid=True, known=False)["action"] == "accept"
    assert decide(rules, order, T0, short=[], alternatives=[], paid=False, known=True)["action"] == "accept"
    ask = decide(rules, order, T0, short=[], alternatives=[], paid=False, known=False)
    assert ask["action"] == "owner" and ask["code"] == "new_cash" and "అవును" in ask["te"]
    assert "కొత్త" in describe(rules, True)


def test_status_auto_is_heard_in_the_chat():
    assert parse_said("status auto off")["auto_steps"] is False
    assert parse_said("స్టేటస్ ఆటో ఆపు")["auto_steps"] is False  # heard-word: still understood
    assert parse_said("auto status on")["auto_steps"] is True
    assert "auto_steps" not in parse_said("రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు")


def test_new_cash_buyer_rings_the_shop_and_returning_buyer_is_accepted(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    new = _place(desk, biz, item, "txn-new-00001")
    assert new["stage"] == "placed"
    assert any(p[0] == OWNER and "కొత్త కస్టమర్ క్యాష్" in p[1] for p in pushes)
    with store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET stage = 'done', delivered_at = ? WHERE id = ?", (T0.isoformat(), new["id"]))
    again = _place(desk, biz, item, "txn-again-0001")
    assert again["stage"] == "accepted"


def test_takeaway_moves_by_itself_buyer_got_it_then_done_when_paid(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    o = _place(desk, biz, item, "txn-steps-0001")
    assert o["stage"] == "accepted"
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "preparing"
    with pytest.raises(PosError):
        desk.received_mine(BUYER, o["id"])  # not ready yet: the buyer cannot say "I got it"
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "preparing", "Ready waits for the ready-by time"
    now[0] = T0 + timedelta(minutes=45)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "ready"
    assert any(p[0] == BUYER and o["id"] in p[3] and ":ready" in p[3] for p in pushes), "the buyer hears Ready"
    now[0] += timedelta(seconds=6)  # opening the page moves the steps at most every five seconds (STEPS_EVERY)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "packed"
    got = desk.received_mine(BUYER, o["id"])
    assert got["stage"] == "handed"
    desk.bill(biz, OWNER, o["id"], [{"method": "cash", "amount_paise": 2000}])
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "done"


def test_paid_at_the_counter_is_handed_over_and_done(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    o = _place(desk, biz, item, "txn-counter-0001")
    desk.orders(biz, OWNER)
    now[0] = T0 + timedelta(minutes=45)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "ready"
    out = desk.bill(biz, OWNER, o["id"], [{"method": "cash", "amount_paise": 2000}])
    assert out["stage"] == "done"


def test_shop_not_ready_yet_and_status_auto_off(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    o = _place(desk, biz, item, "txn-notready-01")
    desk.orders(biz, OWNER)
    now[0] = T0 + timedelta(minutes=45)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "ready"
    back = desk.not_ready(biz, OWNER, o["id"], 10)
    assert back["stage"] == "preparing"
    assert any(p[0] == BUYER and "10" in p[2] for p in pushes), "the buyer hears the new time"
    now[0] += timedelta(minutes=5)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "preparing"
    now[0] += timedelta(minutes=6)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "ready"
    # the owner turns it off: nothing moves by itself any more
    said = desk.say_order_rules(biz, OWNER, "status auto off")
    assert "auto_steps" in said["changed"]
    o2 = _place(desk, biz, item, "txn-notready-02")
    assert o2["stage"] == "accepted"
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o2["id"]) == "accepted"


def test_table_food_is_served_and_salon_waits_for_the_shop(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    table = PosRestaurant(store).add_table(biz, OWNER, {"name": "T1"})["id"]
    o = desk.place(BUYER, f"{QR_PREFIX}{biz}:{table}", {"items": [{"product_id": item}], "kind": "dine_in",
                                                        "client_txn_id": "txn-table-0001"})
    assert o["stage"] == "accepted", "a table order is someone sitting in the shop: accepted"
    desk.orders(biz, OWNER)
    now[0] = T0 + timedelta(minutes=45)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "ready"
    now[0] += timedelta(minutes=11)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "served"

    desk2, store2, biz2, item2, now2, _ = _env(tmp_path.parent / (tmp_path.name + "_salon"), template="salon")
    _returning(desk2, store2, biz2, item2)
    s = _place(desk2, biz2, item2, "txn-salon-0001")
    desk2.orders(biz2, OWNER)
    assert _stage(desk2, biz2, s["id"]) == "preparing"
    now2[0] = T0 + timedelta(hours=3)
    desk2.orders(biz2, OWNER)
    assert _stage(desk2, biz2, s["id"]) == "preparing", "no fixed time: the shop says Ready"


def test_old_open_orders_are_left_for_the_shop(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    o = _place(desk, biz, item, "txn-old-00001")
    now[0] = T0 + timedelta(hours=13)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "accepted"


# Owner 2026-12-12 "ఆ బటన్ కూడా పెట్టు": a billed order that is not paid yet gets "డబ్బు తీసుకున్నాను"; the money
# moves the order on by itself, for every business type.
def test_money_received_later_finishes_a_handed_takeaway_even_the_next_day(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    o = _place(desk, biz, item, "txn-later-00001")
    desk.orders(biz, OWNER)
    now[0] = T0 + timedelta(minutes=45)
    desk.orders(biz, OWNER)
    desk.orders(biz, OWNER)
    assert desk.received_mine(BUYER, o["id"])["stage"] == "handed"
    view = desk.order(biz, OWNER, o["id"])
    assert view["invoice"]["balance_paise"] == 2000, "billed on accept, nothing paid yet"
    now[0] = T0 + timedelta(hours=20)  # outside the 12 h window of the automatic steps
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "handed"
    part = desk.bill(biz, OWNER, o["id"], [{"method": "cash", "amount_paise": 500}], "txn-part-000001")
    assert part["stage"] == "handed" and part["invoice"]["balance_paise"] == 1500, "part paid: not done yet"
    out = desk.bill(biz, OWNER, o["id"], [{"method": "upi", "amount_paise": 1500}], "txn-rest-000001")
    assert out["stage"] == "done" and out["invoice"]["balance_paise"] == 0


def test_money_from_the_bills_page_moves_the_order_too(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    o = _place(desk, biz, item, "txn-billspage-01")
    desk.orders(biz, OWNER)
    now[0] = T0 + timedelta(minutes=45)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "ready"
    invoice_id = desk.order(biz, OWNER, o["id"])["invoice"]["id"]
    desk.bills.settle(biz, OWNER, invoice_id, "cash", 0, "txn-settle-0001")
    desk.money_in_for_bill(biz, OWNER, invoice_id)
    assert _stage(desk, biz, o["id"]) == "done", "paid at the counter: handed over, then done"


def test_delivery_cash_at_the_door_is_delivered_and_done(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path, template="general")
    _returning(desk, store, biz, item)
    o = desk.place(BUYER, f"{QR_PREFIX}{biz}", {"items": [{"product_id": item}], "kind": "delivery",
                                                "address": "4-12 Gandhi Road, Vuyyuru", "client_txn_id": "txn-door-00001"})
    if o["stage"] == "placed":
        desk.confirm(biz, OWNER, o["id"])
    with store._tx() as conn:
        conn.execute("UPDATE pos_desk_orders SET stage = 'out_for_delivery' WHERE id = ?", (o["id"],))
    assert desk.order(biz, OWNER, o["id"])["invoice"]["balance_paise"] > 0
    due = desk.order(biz, OWNER, o["id"])["invoice"]["balance_paise"]
    out = desk.bill(biz, OWNER, o["id"], [{"method": "cash", "amount_paise": due}])
    assert out["stage"] == "done"
    with store._connect() as conn:
        stages = [r["stage"] for r in conn.execute("SELECT stage FROM pos_desk_events WHERE order_id = ? ORDER BY id",
                                                    (o["id"],))]
    assert stages[-2:] == ["delivered", "done"], "cash at the door = delivered, then done"


def test_table_paying_after_eating_is_done(tmp_path):
    desk, store, biz, item, now, pushes = _env(tmp_path)
    _returning(desk, store, biz, item)
    table = PosRestaurant(store).add_table(biz, OWNER, {"name": "T2"})["id"]
    o = desk.place(BUYER, f"{QR_PREFIX}{biz}:{table}", {"items": [{"product_id": item}], "kind": "dine_in",
                                                        "client_txn_id": "txn-tablepay-01"})
    desk.orders(biz, OWNER)
    now[0] = T0 + timedelta(minutes=45)
    desk.orders(biz, OWNER)
    now[0] += timedelta(minutes=11)
    desk.orders(biz, OWNER)
    assert _stage(desk, biz, o["id"]) == "served"
    out = desk.bill(biz, OWNER, o["id"], [{"method": "cash", "amount_paise": 2000}])
    assert out["stage"] == "done"
