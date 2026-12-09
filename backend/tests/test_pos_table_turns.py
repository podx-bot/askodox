"""Table turns (owner 2026-12-09, "123 do"): dirty tables, the waiting list and the day's table report."""
from datetime import datetime, timedelta, timezone

import pytest

from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_restaurant import PosRestaurant
from app.services.pos_store import PosError, PosStore
from app.services.pos_table_watch import (CLEAN_ALERT_MINUTES, CLEAN_ALERT_WAITING_MINUTES, CLEAN_HOURS, WAIT_COUNT_DAYS,
                                          WAIT_KEEP_HOURS, PosTableWatch, _pair, clean_text)

OWNER = "app-phone-9400000301"
WAITER = "app-phone-9400000302"
COOK = "app-phone-9400000303"
CASHIER = "app-phone-9400000304"
CUSTOMER = "app-phone-9876500011"
T0 = datetime(2026, 12, 9, 6, 0, tzinfo=timezone.utc)  # 11:30 in India


@pytest.fixture()
def env(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    rest = PosRestaurant(store)
    desk = PosFrontDesk(store, rest, notify=lambda u, t, b, r, k: None)
    watch = PosTableWatch(store)
    biz = store.create_business(OWNER, {"name": "Sample Hotel", "template": "restaurant", "invoice_prefix": "SH",
                                         "state_code": "37"})["id"]
    store.set_member(biz, OWNER, "9400000302", "waiter")
    store.set_member(biz, OWNER, "9400000303", "kitchen", accepts_orders=True)
    store.set_member(biz, OWNER, "9400000304", "cashier")
    t1 = rest.add_table(biz, OWNER, {"name": "T1", "seats": 2})["id"]
    t2 = rest.add_table(biz, OWNER, {"name": "T2", "seats": 6})["id"]
    item = store.add_product(biz, OWNER, {"name": "Idli", "unit": "plate", "price_paise": 4000})["id"]
    watch.watch(biz, WAITER)  # links the waiter's staff row to the account
    watch.watch(biz, CASHIER)
    return watch, desk, store, rest, biz, t1, t2, item, now


def _state(watch, biz, table):
    return next(t for t in watch.watch(biz, OWNER)["tables"] if t["id"] == table)


def _eat_and_pay(desk, biz, table, item, now, txn):
    code = f"{QR_PREFIX}{biz}:{table}"
    order = desk.place(CUSTOMER, code, {"items": [{"product_id": item, "qty": 1}], "client_txn_id": txn})
    try:
        desk.confirm(biz, COOK, order["id"], {})
    except PosError:
        pass  # in stock: the shop's rules accepted it by themselves
    for stage in ("preparing", "ready", "served"):
        desk.advance(biz, COOK if stage != "served" else OWNER, order["id"], stage)
    now[0] = now[0] + timedelta(minutes=30)
    desk.bill(biz, OWNER, order["id"], [{"method": "cash", "amount_paise": 4000}])
    desk.advance(biz, OWNER, order["id"], "done")
    return order


def test_paid_table_turns_dirty_then_cleaners_told_once_then_clean(env):
    watch, desk, store, rest, biz, t1, t2, item, now = env
    watch.sat(biz, t1)
    now[0] = T0 + timedelta(minutes=2)
    _eat_and_pay(desk, biz, t1, item, now, "txn-turn-0001")
    assert watch.sync(biz) == 1 and watch.sync(biz) == 0  # one turn per paid order
    one = _state(watch, biz, t1)
    assert one["state"] == "dirty" and one["dirty"] is True and one["minutes"] == 0
    assert watch.watch(biz, OWNER)["counts"]["dirty"] == 1
    now[0] += timedelta(minutes=CLEAN_ALERT_MINUTES - 1)
    assert watch.due_clean_alerts() == []  # nobody waiting: the staff get the full time first
    now[0] += timedelta(minutes=1)
    due = watch.due_clean_alerts()
    assert len(due) == 1 and due[0]["table_name"] == "T1" and due[0]["waiting"] is None
    assert due[0]["users"] == [WAITER]  # the waiter cleans; the owner and the cashier are not rung for every table
    text = clean_text(due[0])
    assert "T1" in text["title"] and text["route"] == f"/pos/{biz}/tables/watch" and "లేదు" not in text["title"] + text["body"]
    assert watch.due_clean_alerts() == []  # once per turn
    out = watch.clean(biz, WAITER, t1)
    assert out["ok"] and out["changed"] is True and out["next"] == []
    assert _state(watch, biz, t1)["state"] == "empty"
    assert watch.clean(biz, WAITER, t1)["changed"] is False
    with pytest.raises(PosError):
        watch.clean(biz, WAITER, "tbl_none")


def test_dirty_mark_ends_by_itself_and_with_a_new_order(env):
    watch, desk, store, rest, biz, t1, t2, item, now = env
    _eat_and_pay(desk, biz, t1, item, now, "txn-turn-0002")
    watch.sync(biz)
    assert _state(watch, biz, t1)["state"] == "dirty"
    now[0] += timedelta(hours=CLEAN_HOURS, minutes=1)
    assert _state(watch, biz, t1)["state"] == "empty"  # a forgotten tap never blocks the table for ever
    # a QR sitting on a dirty table still starts, with "clean first"
    now[0] = T0 + timedelta(hours=10)
    _eat_and_pay(desk, biz, t2, item, now, "txn-turn-0003")
    watch.sync(biz)
    assert watch.sat(biz, t2) is True
    seated = _state(watch, biz, t2)
    assert seated["state"] == "seated" and seated["dirty"] is True
    assert watch.due_clean_alerts() == []  # people sat there again: no cleaning push


def test_they_left_without_ordering_is_a_turn_but_not_dirty(env):
    watch, desk, store, rest, biz, t1, t2, item, now = env
    watch.sat(biz, t1)
    now[0] = T0 + timedelta(minutes=4)
    watch.free(biz, WAITER, t1)
    assert _state(watch, biz, t1)["state"] == "empty"
    rep = watch.report(biz, OWNER)
    assert rep["left_without_order"] == 1 and rep["turns"] == 0


def test_waiting_list_pairs_the_right_table_and_calls_by_draft(env):
    watch, desk, store, rest, biz, t1, t2, item, now = env
    big = watch.wait_add(biz, WAITER, "Ravi", 4, "+91 98480 22338")
    small = watch.wait_add(biz, WAITER, "", 2)
    assert small["name"].startswith("వేచి ఉన్నవారు")
    with pytest.raises(PosError):
        watch.wait_add(biz, WAITER, "x", 0)
    with pytest.raises(PosError):
        watch.wait_add(biz, WAITER, "x", 2, "12345")
    view = watch.watch(biz, CASHIER)
    ravi = next(w for w in view["waitlist"] if w["id"] == big["id"])
    assert ravi["phone_last4"] == "2338" and "phone" not in ravi  # the floor view never carries the number
    # Ravi (4) fits only T2 (6 seats); the 2 people take T1 (2 seats) though they came later
    assert [(p["name"], p["table_name"]) for p in view["next"]] == [("Ravi", "T2"), (small["name"], "T1")]
    call = watch.wait_call(biz, WAITER, big["id"], t2)
    assert call["whatsapp_to"] == "919848022338" and "T2" in call["whatsapp_text"] and "Sample Hotel" in call["whatsapp_text"]
    assert all(p["table_id"] != t2 for p in watch.watch(biz, OWNER)["next"])  # a called table is held
    assert watch.wait_call(biz, WAITER, small["id"], t1)["whatsapp_to"] == ""
    # the called party's table gets a QR sitting -> they are marked seated by the next sync
    now[0] += timedelta(minutes=3)
    watch.sat(biz, t1)
    watch.sync(biz)
    assert [w["id"] for w in watch.watch(biz, OWNER)["waitlist"]] == [big["id"]]
    assert watch.wait_seat(biz, WAITER, big["id"])["changed"] is True
    two = _state(watch, biz, t2)
    assert two["state"] == "seated" and two["seen"] is True  # staff are with them: no nobody-went push
    with pytest.raises(PosError):
        watch.wait_call(biz, WAITER, big["id"], t2)
    gone = watch.wait_add(biz, WAITER, "Sita", 2)
    assert watch.wait_left(biz, WAITER, gone["id"])["changed"] is True
    assert watch.wait_left(biz, WAITER, gone["id"])["changed"] is False


def test_cleaning_push_comes_sooner_when_people_wait_and_names_them(env):
    watch, desk, store, rest, biz, t1, t2, item, now = env
    _eat_and_pay(desk, biz, t2, item, now, "txn-turn-0004")
    watch.wait_add(biz, WAITER, "Ravi", 4)
    watch.sync(biz)
    assert watch.watch(biz, OWNER)["next"] == []  # the only big table is dirty
    now[0] += timedelta(minutes=CLEAN_ALERT_WAITING_MINUTES)
    due = watch.due_clean_alerts()
    assert len(due) == 1 and due[0]["waiting"] == {"name": "Ravi", "people": 4}
    assert "Ravi" in clean_text(due[0])["body"]
    out = watch.clean(biz, WAITER, t2)
    assert [(p["name"], p["table_name"]) for p in out["next"]] == [("Ravi", "T2")]


def test_owner_alone_hears_the_cleaning_push(tmp_path):
    now = [T0]
    store = PosStore(str(tmp_path / "pos.db"), clock=lambda: now[0])
    rest = PosRestaurant(store)
    desk = PosFrontDesk(store, rest, notify=lambda u, t, b, r, k: None)
    watch = PosTableWatch(store)
    biz = store.create_business(OWNER, {"name": "Tea Stall", "template": "restaurant", "invoice_prefix": "TS",
                                         "state_code": "37"})["id"]
    table = rest.add_table(biz, OWNER, {"name": "A"})["id"]
    order = rest.open_order(biz, OWNER, {"table_id": table, "kind": "dine_in"})
    item = store.add_product(biz, OWNER, {"name": "Tea", "unit": "pcs", "price_paise": 1500})["id"]
    rest.add_items(biz, OWNER, order["id"], [{"product_id": item, "qty": 1}])
    with store._tx() as conn:  # a billed table order, as the counter bill leaves it
        conn.execute("UPDATE pos_orders SET status = 'billed', updated_at = ? WHERE id = ?", (now[0].isoformat(), order["id"]))
    now[0] += timedelta(minutes=CLEAN_ALERT_MINUTES)
    due = watch.due_clean_alerts()
    assert len(due) == 1 and due[0]["users"] == [OWNER]


def test_report_counts_india_days_and_hours(env):
    watch, desk, store, rest, biz, t1, t2, item, now = env
    now[0] = datetime(2026, 12, 8, 19, 0, tzinfo=timezone.utc)  # 00:30 on the 9th in India
    watch.sat(biz, t1)
    _eat_and_pay(desk, biz, t1, item, now, "txn-turn-0005")
    watch.sync(biz)
    now[0] += timedelta(minutes=12)
    watch.clean(biz, WAITER, t1)
    w = watch.wait_add(biz, WAITER, "Ravi", 2)
    now[0] += timedelta(minutes=5)
    watch.wait_call(biz, WAITER, w["id"], t1)
    rep = watch.report(biz, OWNER)
    assert rep["from"] == "2026-12-09" and rep["turns"] == 1 and rep["avg_sit_minutes"] == 30
    assert rep["avg_clean_minutes"] == 12 and rep["busiest_hour"] == 0  # 00:30 India time, the late-night hour counts
    assert rep["tables"] == [{"table_id": t1, "name": "T1", "turns": 1, "avg_minutes": 30}]
    assert rep["waitlist"] == {"added": 1, "seated": 0, "left": 0, "avg_wait_minutes": 5}
    assert len(rep["hours"]) == 24
    with pytest.raises(PosError):
        watch.report(biz, COOK)  # the kitchen cannot read reports
    assert watch.report(biz, OWNER, days=7)["days"] == 7


def test_old_waiting_rows_lose_name_and_number(env):
    watch, desk, store, rest, biz, t1, t2, item, now = env
    w = watch.wait_add(biz, WAITER, "Ravi", 2, "9848022338")
    now[0] += timedelta(hours=WAIT_KEEP_HOURS, minutes=1)
    watch.due_clean_alerts()
    with store._connect() as conn:
        row = conn.execute("SELECT name, phone FROM pos_table_waitlist WHERE id = ?", (w["id"],)).fetchone()
    assert (row["name"], row["phone"]) == ("", "")
    assert watch.watch(biz, OWNER)["waitlist"] == []
    now[0] += timedelta(days=WAIT_COUNT_DAYS)
    watch.due_clean_alerts()
    with store._connect() as conn:
        assert conn.execute("SELECT COUNT(*) AS n FROM pos_table_waitlist").fetchone()["n"] == 0


def test_pair_skips_dirty_reserved_and_too_small_tables():
    tables = [{"id": "a", "name": "A", "seats": 2, "state": "empty", "dirty": False},
              {"id": "b", "name": "B", "seats": 4, "state": "dirty", "dirty": True},
              {"id": "c", "name": "C", "seats": 4, "state": "empty", "dirty": False, "reserved_soon": True}]
    waiting = [{"id": "w1", "name": "Big", "people": 4, "state": "waiting", "waited": 9, "called_minutes": 0}]
    assert _pair(tables, waiting) == []
