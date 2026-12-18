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
    assert view["offered"] == ["bill", "goods_in"]  # kirana has an unloading spot; no DVR racks yet
    assert any(n["job"] == "stock" for n in view["needs"]) and any(n["job"] == "bill" for n in view["needs"])
    assert {j["key"] for j in view["jobs"]} == set(cj.JOBS) and len(view["not_yet"]) >= 5
    _cams(db, store, biz)
    view = jobs.view(biz, OWNER)
    assert view["offered"] == ["bill", "goods_in", "stock"] and view["needs"] == []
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
