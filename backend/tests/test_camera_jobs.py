"""Camera jobs (owner 2026-12-18, docs/designs/camera-jobs): routing OFF until a boss says yes, the work goes to the
job's people -> managers -> owner, one alert for one thing, two reads decide, unknown never clears, staff see only
their own jobs, no person is stored, caps, trial quiet, stale items close."""

import json
import sqlite3
from datetime import datetime, timedelta

import pytest

from app.services import camera_eyes as ce
from app.services import camera_jobs as cj
from app.services import data_notices
from app.services.camera_eyes import CameraEyes
from app.services.camera_jobs import CameraJobs, JobsError, member_id
from app.services.pos_store import PosError, PosStore, TOOLS
from app.services.shop_cameras import ShopCameras

OWNER, MANAGER, CASHIER, HELPER = "owner-1", "9300005001", "9300005003", "9300005004"


class FakePush:
    def __init__(self):
        self.notes = []

    def notify_async(self, user, **kw):
        self.notes.append((user, kw))


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Lakshmi Kirana", "state_code": "37", "template": "kirana"})["id"]
    store.set_member(biz, OWNER, MANAGER, "manager")
    store.set_member(biz, OWNER, CASHIER, "cashier")
    store.set_member(biz, OWNER, HELPER, "attendant")
    clock = {"now": datetime(2026, 12, 18, 11, 0, tzinfo=cj.IST)}
    monkeypatch.setattr(cj, "_now", lambda: clock["now"])
    monkeypatch.setattr(ce, "_now", lambda: clock["now"])
    jobs = CameraJobs(db, store)
    for who in (MANAGER, CASHIER, HELPER):  # each opens ASKODOX once (their phone becomes reachable)
        jobs.view(biz, who) if who == MANAGER else None
        with store._connect() as conn:
            store.role_of(conn, biz, who)
    return jobs, biz, store, db, clock


def _yes(jobs, biz, who=OWNER, members=None):
    view = jobs.view(biz, who)
    plan = members if members is not None else {p["id"]: p["suggest"] for p in view["people"]}
    return jobs.assign(biz, who, "yes", plan)


def _cams(db, store, biz, racks=("Rice", "Oil")):
    cams = ShopCameras(db, store)
    cams.save(biz, OWNER, brand="cp_plus", every_min=15, learn_ok=False,
              cameras=[{"cam_no": 1, "name": "Aisle", "role": "rack", "racks": list(racks)},
                       {"cam_no": 2, "name": "Till", "role": "counter", "racks": []}])
    return cams


def _read(db, biz, cam_no, at, racks=None, people=None, staffed=None):
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks, counter_staffed)"
                     " VALUES (?, ?, ?, ?, ?, ?, ?, ?)", (biz, cam_no, at.isoformat(), at.date().isoformat(), at.hour,
                                                          people, json.dumps(racks or {}), staffed))
    return {"people": people, "racks": racks or {}, "counter_staffed": None if staffed is None else bool(staffed)}


def test_routing_is_off_until_a_boss_says_yes_and_the_old_push_stays(shop):
    jobs, biz, *_ = shop
    push = FakePush()
    assert jobs.signal(biz, "counter_wait", push) is False and push.notes == []
    with pytest.raises(JobsError):
        jobs.assign(biz, CASHIER, "yes", {})
    with pytest.raises(PosError):
        jobs.view(biz, "stranger")
    view = jobs.view(biz, OWNER)
    assert view["on"] is False and view["decided"] is False
    cashier = next(p for p in view["people"] if p["role"] == "cashier")
    assert cashier["suggest"] == ["bill"] and cashier["last4"] == "5003" and CASHIER not in json.dumps(view)
    assert jobs.assign(biz, OWNER, "no", {})["on"] is False
    out = _yes(jobs, biz)
    assert out["on"] is True
    assert next(p for p in out["people"] if p["role"] == "cashier")["jobs"] == ["bill"]
    assert jobs.assign(biz, OWNER, "stop", {})["on"] is False


def test_offered_jobs_follow_the_shop_and_never_promise_what_has_no_signal(shop):
    jobs, biz, store, db, _ = shop
    view = jobs.view(biz, OWNER)
    assert view["offered"] == ["bill", "goods_in", "security"]  # kirana has an unloading spot; no DVR racks yet
    assert {n["job"] for n in view["needs"]} == {"stock", "bill", "floor"}  # DVR-only checks are said plainly
    assert {j["key"] for j in view["jobs"]} == set(cj.JOBS) and len(view["not_yet"]) >= 5
    _cams(db, store, biz)
    view = jobs.view(biz, OWNER)
    assert view["offered"] == ["bill", "goods_in", "stock", "floor", "security"] and view["needs"] == []
    helper = next(p for p in view["people"] if p["role"] == "attendant")
    assert helper["suggest"] == ["goods_in", "stock"]


def test_every_plan_kind_gets_the_bill_job(tmp_path):
    for kind in ce.PLANS:
        db = str(tmp_path / f"{kind}.db")
        store = PosStore(db)
        biz = store.create_business(OWNER, {"name": "S", "state_code": "37"})["id"]
        with sqlite3.connect(db) as conn:
            conn.execute("UPDATE pos_businesses SET template = ? WHERE id = ?", (kind, biz))
        assert "bill" in CameraJobs(db, store)._offered(biz)["jobs"]


def test_manager_cannot_change_a_boss_and_unknown_member_is_refused(shop):
    jobs, biz, store, *_ = shop
    store.set_member(biz, OWNER, "9300005009", "manager")
    view = jobs.view(biz, MANAGER)
    other = next(p for p in view["people"] if p["last4"] == "5009")
    assert other["can_change"] is False
    with pytest.raises(JobsError):
        jobs.assign(biz, MANAGER, "yes", {other["id"]: ["bill"]})
    with pytest.raises(JobsError):
        jobs.assign(biz, MANAGER, "yes", {"nobody": ["bill"]})
    cashier = next(p for p in view["people"] if p["role"] == "cashier")
    assert jobs.assign(biz, MANAGER, "yes", {cashier["id"]: ["bill", "cash", "fly"]})["on"] is True
    with sqlite3.connect(jobs.db_path) as conn:
        assert [r[0] for r in conn.execute("SELECT job FROM camera_job_staff")] == ["bill"]


def test_phone_hint_goes_to_the_job_holder_once_and_replaces_the_reader_push(shop, monkeypatch):
    jobs, biz, store, db, clock = shop
    _yes(jobs, biz)
    push = FakePush()
    assert jobs.signal(biz, "counter_wait", push) is True
    assert [u for u, _ in push.notes] == [CASHIER]
    note = push.notes[0][1]
    assert note["route"] == f"/pos/{biz}/camera-jobs" and "కౌంటర్" in note["body"]
    assert jobs.signal(biz, "counter_wait", push) is True and len(push.notes) == 1  # one alert for one thing
    # camera eyes relay: the reader (owner / manager) push is not sent on top
    eyes = CameraEyes(db, store)
    monkeypatch.setattr(eyes, "_device", lambda *a, **k: None)
    monkeypatch.setattr(eyes, "_trial_quiet", lambda b: False)
    push2 = FakePush()
    jobs.tick()
    clock["now"] += timedelta(minutes=25)
    assert jobs.tick()["closed"] == 1  # the phone never says cleared: closed by time
    eyes.relay_put(biz, OWNER, "s", "abc", push=push2, news=True, hint="arrival")
    assert [u for u, _ in push2.notes] == [HELPER] and "సరుకు" in push2.notes[0][1]["body"]


def test_chain_falls_to_managers_then_owner(shop):
    jobs, biz, *_ = shop
    jobs.assign(biz, OWNER, "yes", {})  # routing on, nobody holds a job
    push = FakePush()
    jobs.signal(biz, "counter_wait", push)
    assert [u for u, _ in push.notes] == [MANAGER]
    item = jobs.view(biz, OWNER)["items"][0]
    assert item["to_te"] == "మేనేజర్‌కు"


def test_staff_see_only_their_jobs_and_mark_done_without_a_name(shop):
    jobs, biz, *_ = shop
    _yes(jobs, biz)
    jobs.signal(biz, "counter_wait", FakePush())
    jobs.signal(biz, "arrival", FakePush())
    mine = jobs.view(biz, CASHIER)
    assert mine["boss"] is False and "people" not in mine and [i["job"] for i in mine["items"]] == ["bill"]
    helper_item = jobs.view(biz, HELPER)["items"][0]
    with pytest.raises(JobsError):
        jobs.mark(biz, CASHIER, helper_item["id"], "done")
    item = mine["items"][0]
    assert jobs.mark(biz, CASHIER, item["id"], "going")["changed"] is True
    out = jobs.mark(biz, CASHIER, item["id"], "done")
    assert out["changed"] is True and out["items"] == [] and out["totals"]["hand"] == 1
    assert jobs.mark(biz, CASHIER, item["id"], "done")["changed"] is False
    with sqlite3.connect(jobs.db_path) as conn:
        cols = [r[1] for r in conn.execute("PRAGMA table_info(camera_job_items)")]
    assert "done_by" not in cols and "user" not in cols


def test_dvr_rack_two_reads_one_alert_and_only_its_camera_clears(shop):
    jobs, biz, store, db, clock = shop
    _cams(db, store, biz)
    _yes(jobs, biz)
    push = FakePush()
    t = clock["now"]
    r = _read(db, biz, 1, t, racks={"Rice": "empty", "Oil": "full"})
    assert jobs.from_reading(biz, 1, r, push) == []  # one read is not enough
    r = _read(db, biz, 1, t + timedelta(minutes=15), racks={"Rice": "empty", "Oil": "empty"})
    assert len(jobs.from_reading(biz, 1, r, push)) == 1  # Oil only once; Rice twice
    assert [u for u, _ in push.notes] == [HELPER]
    r = _read(db, biz, 1, t + timedelta(minutes=30), racks={"Rice": "empty", "Oil": "empty"})
    made = jobs.from_reading(biz, 1, r, push)
    assert len(made) == 1 and len(push.notes) == 2  # Oil now; Rice is still the same open item
    r = _read(db, biz, 1, t + timedelta(minutes=45), racks={"Rice": "unknown", "Oil": "half"})
    jobs.from_reading(biz, 1, r, push)
    items = {i["place"]: i for i in jobs.view(biz, OWNER)["items"]}
    assert items["Rice"]["status"] == "open" and items["Oil"]["status"] == "done"
    assert items["Oil"]["done_how"] == "camera" and items["Rice"]["cams"] == 1
    # filled 15 min ago: an empty read again does not reopen within 30 min
    r = _read(db, biz, 1, t + timedelta(minutes=60), racks={"Rice": "unknown", "Oil": "empty"})
    r = _read(db, biz, 1, t + timedelta(minutes=61), racks={"Rice": "unknown", "Oil": "empty"})
    assert jobs.from_reading(biz, 1, r, push) == []


def test_dvr_counter_and_several_racks_make_one_push(shop):
    jobs, biz, store, db, clock = shop
    _cams(db, store, biz)
    _yes(jobs, biz)
    push = FakePush()
    t = clock["now"]
    _read(db, biz, 2, t, people=3, staffed=0)
    r = _read(db, biz, 2, t + timedelta(minutes=15), people=3, staffed=0)
    assert len(jobs.from_reading(biz, 2, r, push)) == 1 and [u for u, _ in push.notes] == [CASHIER]
    r = _read(db, biz, 2, t + timedelta(minutes=30), people=2, staffed=None)
    jobs.from_reading(biz, 2, r, push)
    assert jobs.view(biz, OWNER)["items"][0]["status"] == "open"  # a failed read never clears
    r = _read(db, biz, 2, t + timedelta(minutes=45), people=2, staffed=1)
    jobs.from_reading(biz, 2, r, push)
    assert jobs.view(biz, OWNER)["items"][0]["done_how"] == "camera"
    _cams(db, store, biz, racks=("A", "B", "C"))
    push = FakePush()
    _read(db, biz, 1, t + timedelta(hours=1), racks={"A": "empty", "B": "empty", "C": "empty"})
    r = _read(db, biz, 1, t + timedelta(hours=1, minutes=15), racks={"A": "empty", "B": "empty", "C": "empty"})
    assert len(jobs.from_reading(biz, 1, r, push)) == 3 and len(push.notes) == 1
    assert push.notes[0][1]["body"].startswith("3 ")


def test_trial_watching_makes_no_dvr_work_and_stale_dvr_items_close(shop):
    jobs, biz, store, db, clock = shop
    _cams(db, store, biz)
    _yes(jobs, biz)
    t = clock["now"]
    _read(db, biz, 1, t, racks={"Rice": "empty"})
    r = _read(db, biz, 1, t + timedelta(minutes=15), racks={"Rice": "empty"})
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS camera_trials (business_id TEXT PRIMARY KEY, state TEXT)")
        conn.execute("INSERT INTO camera_trials (business_id, state) VALUES (?, 'watching')", (biz,))
    assert jobs.from_reading(biz, 1, r, FakePush()) == []
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE camera_trials SET state = 'yes'")
    assert len(jobs.from_reading(biz, 1, r, FakePush())) == 1
    clock["now"] = t + timedelta(minutes=40)
    assert jobs.tick()["closed"] == 0
    clock["now"] = t + timedelta(minutes=50)  # no read for more than 2 x every_min
    assert jobs.tick()["closed"] == 1


def test_caps_skip_a_busy_person_and_the_shop_cap_holds(shop, monkeypatch):
    jobs, biz, *_ = shop
    _yes(jobs, biz)
    monkeypatch.setattr(cj, "NO_REOPEN_MIN", 0)
    push = FakePush()
    for _ in range(cj.PERSON_HOUR_CAP + 1):
        jobs.signal(biz, "counter_wait", push)
        item = jobs.view(biz, OWNER)["items"][0]
        jobs.mark(biz, OWNER, item["id"], "done")
    users = [u for u, _ in push.notes]
    assert users.count(CASHIER) == cj.PERSON_HOUR_CAP and users[-1] == MANAGER


def test_tile_tool_and_data_notice(shop):
    jobs, biz, store, *_ = shop
    assert "camerajobs" in TOOLS
    with store._connect() as conn:
        conn.execute("UPDATE pos_members SET tools = ? WHERE business_id = ? AND role = 'cashier'",
                     (json.dumps(["payalerts"]), biz))
    _yes(jobs, biz)
    with store._connect() as conn:
        tools = json.loads(conn.execute("SELECT tools FROM pos_members WHERE business_id = ? AND role = 'cashier'",
                                        (biz,)).fetchone()[0])
    assert tools == ["payalerts", "camerajobs"]
    assert any(r["id"] == "camera_jobs" for r in data_notices.RETENTION)


# ---------------------------------------------------------------------------------- slice 2b (camera alerts)
def _counter_open(jobs, biz, db, store, clock, push):
    _cams(db, store, biz)
    _yes(jobs, biz)
    t = clock["now"]
    jobs.from_reading(biz, 2, _read(db, biz, 2, t, people=3, staffed=0), push)
    clock["now"] = t + timedelta(minutes=15)
    made = jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=3, staffed=0), push)
    assert len(made) == 1 and [u for u, _ in push.notes] == [CASHIER]
    return t


def test_dvr_item_goes_on_only_after_a_newer_reading_still_sees_it(shop):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    t = _counter_open(jobs, biz, db, store, clock, push)
    clock["now"] = t + timedelta(minutes=35)
    assert jobs.tick(push)["passed"] == 0  # no newer reading: maybe already fixed, nobody is nagged
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=3, staffed=0), push)
    assert jobs.tick(push)["passed"] == 1
    assert push.notes[-1][0] == MANAGER and "సహాయం" in push.notes[-1][1]["body"]
    assert "ఎవరూ వెళ్ళలేదు" not in push.notes[-1][1]["body"]  # no blame
    item = jobs.view(biz, OWNER)["items"][0]
    assert item["level"] == "red" and item["passed"] is True and item["to_en"] == "to the manager"
    assert jobs.tick(push)["passed"] == 0  # same reading again: nothing
    clock["now"] = t + timedelta(minutes=52)
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=4, staffed=0), push)
    assert jobs.tick(push)["passed"] == 1 and push.notes[-1][0] == OWNER
    clock["now"] = t + timedelta(minutes=70)
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=4, staffed=0), push)
    assert jobs.tick(push)["passed"] == 0  # the owner is the last one; never resent
    keys = [kw["event_key"] for _, kw in push.notes]
    assert len(keys) == len(set(keys)) == 3
    # the camera sees someone at the counter: green
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"] + timedelta(minutes=1), people=2, staffed=1), push)
    assert jobs.view(biz, OWNER)["items"][0]["level"] == "green"


def test_on_my_way_stops_passing_on_and_reads_orange(shop):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    t = _counter_open(jobs, biz, db, store, clock, push)
    item = jobs.view(biz, CASHIER)["items"][0]
    jobs.mark(biz, CASHIER, item["id"], "going")
    clock["now"] = t + timedelta(minutes=35)
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=3, staffed=0), push)
    assert jobs.tick(push)["passed"] == 0 and len(push.notes) == 1
    assert jobs.view(biz, OWNER)["items"][0]["level"] == "orange"


def test_no_manager_goes_straight_to_the_owner_and_a_manager_holding_the_job_is_not_told_twice(shop):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    _cams(db, store, biz)
    view = jobs.view(biz, OWNER)
    plan = {p["id"]: (["bill"] if p["role"] == "manager" else []) for p in view["people"]}
    jobs.assign(biz, OWNER, "yes", plan)
    t = clock["now"]
    jobs.from_reading(biz, 2, _read(db, biz, 2, t, people=3, staffed=0), push)
    clock["now"] = t + timedelta(minutes=15)
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=3, staffed=0), push)
    assert [u for u, _ in push.notes] == [MANAGER]
    clock["now"] = t + timedelta(minutes=35)
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=3, staffed=0), push)
    jobs.tick(push)
    assert [u for u, _ in push.notes] == [MANAGER, OWNER]


def test_phone_items_are_never_passed_on_or_red(shop):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    _yes(jobs, biz)
    assert jobs.signal(biz, "counter_wait", push) is True
    t = clock["now"]
    for minutes in (12, 16, 19):
        clock["now"] = t + timedelta(minutes=minutes)
        jobs.signal(biz, "counter_wait", push)  # the same hint again only joins the open item
        jobs.tick(push)
    assert [u for u, _ in push.notes] == [CASHIER]
    assert jobs.view(biz, OWNER)["items"][0]["level"] == "orange"
    view = jobs.view(biz, OWNER)
    assert view["has_staff"] is True and view["waits"] == {"bill": 10, "goods_in": 15, "stock": 30, "floor": 15}


def test_stop_closes_open_work_and_the_tick_sends_nothing(shop):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    t = _counter_open(jobs, biz, db, store, clock, push)
    jobs.assign(biz, OWNER, "stop", {})
    clock["now"] = t + timedelta(minutes=35)
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], people=3, staffed=0), push)
    assert jobs.tick(push)["passed"] == 0 and len(push.notes) == 1
    assert jobs.view(biz, OWNER)["items"][0]["status"] == "closed"


def test_a_first_push_stopped_by_the_cap_is_sent_later(shop, monkeypatch):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    _yes(jobs, biz)
    monkeypatch.setattr(cj, "SHOP_HOUR_CAP", 0)
    jobs.signal(biz, "counter_wait", push)
    assert push.notes == []
    monkeypatch.setattr(cj, "SHOP_HOUR_CAP", 30)
    assert jobs.tick(push)["resent"] == 1 and [u for u, _ in push.notes] == [CASHIER]
    assert jobs.tick(push)["resent"] == 0


def test_night_summary_once_after_closing_and_stop(shop):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    t = _counter_open(jobs, biz, db, store, clock, push)
    item = jobs.view(biz, CASHIER)["items"][0]
    clock["now"] = t + timedelta(minutes=20)
    jobs.mark(biz, CASHIER, item["id"], "done")
    clock["now"] = datetime(2026, 12, 18, 22, 10, tzinfo=cj.IST)
    assert jobs.tick(push)["night"] == 0  # 22:00 + 30 min not yet
    clock["now"] = datetime(2026, 12, 18, 22, 40, tzinfo=cj.IST)
    assert jobs.tick(push)["night"] == 2  # owner + manager
    body = push.notes[-1][1]["body"]
    assert "కెమెరా పనులు 1" in body and "సుమారు 5 నిమిషాలు" in body
    assert jobs.tick(push)["night"] == 0
    assert "CASHIER" not in body and CASHIER not in body  # counts only
    # stop: no summary the next night
    jobs.night_switch(biz, OWNER, "stop")
    assert jobs.view(biz, OWNER)["night_on"] is False
    clock["now"] = datetime(2026, 12, 19, 11, 0, tzinfo=cj.IST)
    jobs.signal(biz, "counter_wait", push)
    clock["now"] = datetime(2026, 12, 19, 22, 40, tzinfo=cj.IST)
    assert jobs.tick(push)["night"] == 0
    with pytest.raises(JobsError):
        jobs.night_switch(biz, CASHIER, "yes")


def test_night_summary_after_midnight_closing_and_no_late_summary(shop):
    jobs, biz, store, db, clock = shop
    push = FakePush()
    _yes(jobs, biz)
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS pos_closing_time (business_id TEXT PRIMARY KEY, hhmm TEXT NOT NULL,"
                     " set_by TEXT NOT NULL, sent_day TEXT NOT NULL DEFAULT '')")
        conn.execute("INSERT INTO pos_closing_time (business_id, hhmm, set_by) VALUES (?, '01:00', ?)", (biz, OWNER))
    clock["now"] = datetime(2026, 12, 18, 23, 0, tzinfo=cj.IST)
    jobs.signal(biz, "counter_wait", push)
    clock["now"] = datetime(2026, 12, 19, 1, 35, tzinfo=cj.IST)
    assert jobs.tick(push)["night"] == 2
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT sent_day FROM camera_job_nights").fetchone()[0] == "2026-12-18"
    # server down at closing: nothing at 4 AM
    clock["now"] = datetime(2026, 12, 20, 4, 0, tzinfo=cj.IST)
    jobs.signal(biz, "arrival", push)
    assert jobs.tick(push)["night"] == 0


def test_new_columns_are_added_to_an_old_table_without_a_burst(tmp_path, monkeypatch):
    db = str(tmp_path / "old.db")
    store = PosStore(db)
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE camera_job_items (id INTEGER PRIMARY KEY AUTOINCREMENT, business_id TEXT NOT NULL,"
                     " job TEXT NOT NULL, kind TEXT NOT NULL, place TEXT NOT NULL, src TEXT NOT NULL, status TEXT NOT NULL,"
                     " opened_at TEXT NOT NULL, sent_at TEXT, done_at TEXT, done_how TEXT, cams_json TEXT NOT NULL"
                     " DEFAULT '[]', to_kind TEXT NOT NULL DEFAULT '', day TEXT NOT NULL)")
        conn.execute("CREATE TABLE camera_job_routing (business_id TEXT PRIMARY KEY, on_ INTEGER NOT NULL DEFAULT 0,"
                     " by_role TEXT NOT NULL DEFAULT '', at TEXT NOT NULL DEFAULT '')")
        conn.execute("INSERT INTO camera_job_items (business_id, job, kind, place, src, status, opened_at, sent_at, day)"
                     " VALUES ('b', 'stock', 'rack_empty', 'Rice', 'dvr', 'open', 'x', 'x', 'd')")
    CameraJobs(db, store)
    with sqlite3.connect(db) as conn:
        row = conn.execute("SELECT step, stepped_at, seen_at FROM camera_job_items").fetchone()
        cols = {r[1] for r in conn.execute("PRAGMA table_info(camera_job_routing)")}
    assert row[0] == 0 and row[1] and row[2] is None and "night_off" in cols
    CameraJobs(db, store)  # second start: nothing changes, no error


def test_levels_and_night_words():
    assert cj.item_level({"status": "done"}) == "green"
    assert cj.item_level({"status": "closed"}) == "grey"
    assert cj.item_level({"status": "open", "step": 1}) == "red"
    assert cj.item_level({"status": "going", "step": 2}) == "orange"
    assert cj.item_level({"status": "open", "step": None}) == "orange"
    assert cj.night_words([]) is None


# ---------------------------------------------------------------------------------- slice 3a: team report
def _purchase(db, biz, at, status="recorded"):
    from app.services.pos_purchases import PosPurchases

    with sqlite3.connect(db) as conn:
        have = conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'pos_purchases'").fetchone()
    if not have:
        PosPurchases(PosStore(db))
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO pos_purchases (id, business_id, supplier_id, supplier_bill_no, bill_date, mode, totals,"
                     " status, client_txn_id, payload_digest, created_by, created_at) VALUES (?, ?, 's', '1', ?, 'b2b',"
                     " '{}', ?, ?, 'd', ?, ?)", (f"p{at.timestamp()}", biz, at.date().isoformat(), status,
                                                  f"t{at.timestamp()}", OWNER, at.astimezone(cj.timezone.utc).isoformat()))


def test_team_report_is_for_bosses_with_shop_totals_only(shop):
    jobs, biz, store, db, clock = shop
    team = jobs.view(biz, OWNER)["team"]
    assert team["questions"] == [] and team["stopped"] is False
    keys = [r["key"] for r in team["rows"]]
    assert keys == ["bill", "eyes", "goods_in", "gate", "goods_age"]  # kirana: unloading spot, no DVR racks -> no rack row, no nag
    bill = team["rows"][0]
    assert bill["bills"] == 0 and bill["asks"] == {"yes": 0, "expired": 0, "by_hand": 0}
    assert next(r for r in team["rows"] if r["key"] == "eyes")["route"] == "camera-eyes?card=sales"
    assert "team" in jobs.view(biz, MANAGER)
    assert "team" not in jobs.view(biz, CASHIER)
    with pytest.raises(JobsError):
        jobs.team_answer(biz, CASHIER, "x", "no")
    _cams(db, store, biz)
    _read(db, biz, 1, clock["now"], racks={"Rice": "empty", "Oil": "ok"})
    team = jobs.view(biz, OWNER)["team"]
    stock = next(r for r in team["rows"] if r["key"] == "stock")
    assert stock["racks_empty"] == 1 and stock["racks"] == 2
    assert MANAGER not in json.dumps(team) and CASHIER not in json.dumps(team)


def test_goods_seen_without_a_supplier_bill_asks_once_after_the_wait(shop):
    jobs, biz, store, db, clock = shop
    _yes(jobs, biz)
    assert jobs.signal(biz, "arrival", FakePush()) is True
    assert jobs.view(biz, OWNER)["team"]["questions"] == []  # supplier bills often come a little later
    clock["now"] += timedelta(minutes=cj.GOODS_WAIT_DEFAULT + 1)
    qs = jobs.view(biz, OWNER)["team"]["questions"]
    assert len(qs) == 1 and qs[0]["route"] == "purchase/new" and "సప్లయర్ బిల్లు" in qs[0]["te"]
    # a bill entered after the goods came: no question
    _purchase(db, biz, clock["now"])
    assert jobs.view(biz, OWNER)["team"]["questions"] == []


def test_team_no_hides_for_today_stop_hides_all_and_on_brings_back(shop):
    jobs, biz, store, db, clock = shop
    _yes(jobs, biz)
    jobs.signal(biz, "arrival", FakePush())
    _purchase(db, biz, clock["now"] - timedelta(hours=2), status="cancelled")  # a cancelled bill does not count
    clock["now"] += timedelta(hours=4)
    q = jobs.view(biz, OWNER)["team"]["questions"][0]["q"]
    out = jobs.team_answer(biz, OWNER, q, "no")
    assert out["team"]["questions"] == []
    assert jobs.view(biz, MANAGER)["team"]["questions"][0]["q"] == q  # answers are per person
    clock["now"] += timedelta(days=1)
    assert jobs.view(biz, OWNER)["team"]["questions"][0]["q"] == q  # asked again the next day ("later")
    out = jobs.team_answer(biz, OWNER, "", "stop")
    assert out["team"]["stopped"] is True and out["team"]["questions"] == []
    clock["now"] += timedelta(days=1)
    assert jobs.view(biz, OWNER)["team"]["stopped"] is True
    assert jobs.team_answer(biz, OWNER, "", "on")["team"]["stopped"] is False
    clock["now"] += timedelta(days=3)
    assert jobs.view(biz, OWNER)["team"]["questions"] == []  # older than two days: not asked any more


def test_team_counts_bills_asks_and_job_items(shop):
    jobs, biz, store, db, clock = shop
    day = clock["now"].date().isoformat()
    from app.services import counter_camera  # noqa: F401  (table owner)
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS counter_camera_asks (business_id TEXT, local_date TEXT, status TEXT)")
        for st in ("billed", "billed", "expired", "by_hand", "stopped"):
            conn.execute("INSERT INTO counter_camera_asks (business_id, local_date, status) VALUES (?, ?, ?)",
                         (biz, day, st))
    _yes(jobs, biz)
    jobs.signal(biz, "counter_wait", FakePush())
    bill = jobs.view(biz, OWNER)["team"]["rows"][0]
    assert bill["asks"] == {"yes": 2, "expired": 1, "by_hand": 1}
    assert bill["jobs"]["spotted"] == 1 and bill["jobs"]["open"] == 1


def test_team_setting_is_bounded():
    from app.services import platform_schema

    assert platform_schema.SETTING_BOUNDS["team.goods_wait_min"] == (0, 1440, 180)
