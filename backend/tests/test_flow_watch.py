"""Manager agent watch (design docs/designs/agents-chat-first/ section 12)."""
import sqlite3
from datetime import datetime, timedelta, timezone

from app.services.flow_watch import ASKS_BEFORE_STAFF, FLOWS, FlowWatch, route_of

IST = timezone(timedelta(hours=5, minutes=30))


def _db(tmp_path):
    path = str(tmp_path / "f.db")
    with sqlite3.connect(path) as c:
        c.execute("CREATE TABLE pos_businesses (id TEXT, owner_user_id TEXT, address TEXT, created_at TEXT)")
        c.execute("CREATE TABLE pos_products (business_id TEXT, active INT, price_paise INT)")
        c.execute("INSERT INTO pos_businesses VALUES ('b1','app-1','','2026-12-23T00:00:00+00:00')")
        c.execute("INSERT INTO pos_businesses VALUES ('old','app-2','','2026-11-01T00:00:00+00:00')")
        c.execute("INSERT INTO pos_businesses VALUES ('b3','app-staff','','2026-12-23T00:00:00+00:00')")
    return path


class Clock:
    def __init__(self):
        self.t = datetime(2026, 12, 23, 10, 0, tzinfo=IST)

    def __call__(self):
        return self.t


def test_waits_a_day_then_asks_then_staff_task(tmp_path):
    path, clock, pushes, tasks = _db(tmp_path), Clock(), [], []
    w = FlowWatch(path, notify=lambda u, **k: pushes.append((u, k)), escalate=lambda d: tasks.append(d) or {"id": "t1"},
                  skip_user=lambda u: u == "app-staff", now=clock)
    w.run()  # seed + first look
    w.run()
    assert not pushes  # a day to do it alone; old shop and staff never seeded
    with sqlite3.connect(path) as c:
        assert [r[0] for r in c.execute("SELECT subject FROM flow_progress")] == ["b1"]
    for day in range(ASKS_BEFORE_STAFF):
        clock.t += timedelta(days=1)
        w.run()
    assert len(pushes) == ASKS_BEFORE_STAFF and pushes[0][1]["route"] == route_of("shop_items")
    assert len({p[1]["event_key"] for p in pushes}) == ASKS_BEFORE_STAFF  # a new key per ask (push_sent)
    clock.t += timedelta(days=1)
    w.run()
    assert len(tasks) == 1 and tasks[0]["dedupe_key"] == "flow:app-1:seller_join:b1:catalogue"
    clock.t += timedelta(days=1)
    w.run()
    assert len(tasks) == 1 and len(pushes) == ASKS_BEFORE_STAFF  # escalated = quiet


def test_moves_to_next_step_when_fact_appears_and_no_stops(tmp_path):
    path, clock, pushes = _db(tmp_path), Clock(), []
    w = FlowWatch(path, notify=lambda u, **k: pushes.append(k), now=clock)
    w.run(); clock.t += timedelta(days=1); w.run()
    assert w.asks("app-1")[0]["step"] == "catalogue"
    with sqlite3.connect(path) as c:
        c.execute("INSERT INTO pos_products VALUES ('b1', 1, 2000)")
    w.run()
    assert w.asks("app-1") == []  # step changed: a fresh day before asking for the UPI QR
    clock.t += timedelta(days=1); w.run()
    ask = w.asks("app-1")[0]
    assert ask["step"] == "upi" and ask["answers"] == ["yes", "edit", "no"]
    assert w.answer("app-1", "seller_join", "b1", "upi", "no") == {"state": "declined"}
    clock.t += timedelta(days=3); w.run()
    assert w.asks("app-1") == [] and len([p for p in pushes if ":b1:" in p["event_key"]]) == 2


def test_no_push_at_night_and_two_a_day(tmp_path):
    path, clock, pushes = _db(tmp_path), Clock(), []
    clock.t = datetime(2026, 12, 23, 23, 0, tzinfo=IST)
    w = FlowWatch(path, notify=lambda u, **k: pushes.append(k), now=clock)
    w.run(); clock.t += timedelta(days=1); w.run()
    assert pushes == []
    clock.t = (clock.t + timedelta(days=1)).replace(hour=9); w.run()
    assert len(pushes) == 2  # b1 + b3 (no skip set): two owners, one ask each
    clock.t += timedelta(hours=1); w.run()
    assert len(pushes) == 2  # one ask a step a day


def test_checklist_shows_every_step_with_done(tmp_path):
    path, clock = _db(tmp_path), Clock()
    w = FlowWatch(path, now=clock)
    w.run()
    with sqlite3.connect(path) as c:
        c.execute("INSERT INTO pos_products VALUES ('b1', 1, 2000)")
    items = w.checklist("app-1")
    assert len(items) == 1 and items[0]["subject"] == "b1"
    steps = items[0]["steps"]
    assert steps[0]["step"] == "catalogue" and steps[0]["done"] and not steps[1]["done"]
    assert all(s["name"] and s["route"].startswith("/") for s in steps)
    clock.t += timedelta(days=20)
    assert w.checklist("app-1") == []  # only the first 14 days


def test_never_holds_the_write_lock_while_pushing_or_making_staff_tasks(tmp_path):
    """Demo world 2026-12-22: the whole scan ran inside ONE write transaction; other writes timed out."""
    path, clock, seen = _db(tmp_path), Clock(), []

    def writes_elsewhere(*_a, **_k):
        other = sqlite3.connect(path, timeout=0, isolation_level=None)
        try:
            other.execute("BEGIN IMMEDIATE")  # fails at once if the job still holds the lock
            other.execute("ROLLBACK")
            seen.append("free")
        finally:
            other.close()
        return {"id": "t1"}

    w = FlowWatch(path, notify=writes_elsewhere, escalate=writes_elsewhere, now=clock)
    w.run()
    for _ in range(ASKS_BEFORE_STAFF + 1):
        clock.t += timedelta(days=1)
        w.run()
    assert seen and set(seen) == {"free"}
    assert len(seen) >= ASKS_BEFORE_STAFF + 1  # every push and the staff task ran with the lock free


def test_where_the_shop_stands_is_never_asked_here(tmp_path):
    """Owner 2026-12-27: the phone finds the place where the bills are made; no card or push asks for it. Who was already
    left to staff over that step goes on with the next one."""
    assert "place" not in [s["id"] for s in FLOWS["seller_join"]["steps"]]
    path, clock = _db(tmp_path), Clock()
    w = FlowWatch(path, now=clock)
    w.run()
    for state in ("asked", "escalated"):
        with sqlite3.connect(path) as c:
            c.execute("UPDATE flow_progress SET step='place', state=?, asks=3 WHERE subject='b1'", (state,))
        assert w.asks("app-1") == []
        w.run()
        with sqlite3.connect(path) as c:
            assert c.execute("SELECT step, state, asks FROM flow_progress WHERE subject='b1'").fetchone() == ("catalogue", "open", 0)
