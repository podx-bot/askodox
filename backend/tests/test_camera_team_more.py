"""Camera team slice 4 (docs/designs/camera-team-more, section 7 binding): smoke / flame and a person at night are RED,
ring everyone, never behind routing / trial / caps, need two sightings (the first asks the phone for a second look);
"కాదు" sleeps that camera an hour, a boss's "పూర్తిగా ముగించు" (API stop) turns the check off; floor spill and long line are ordinary jobs."""

import json
import sqlite3
from datetime import datetime, timedelta

import pytest

from app.services import camera_eyes as ce
from app.services import camera_jobs as cj
from app.services import shop_cameras as sc
from app.services.camera_jobs import CameraJobs, JobsError
from app.services.pos_store import PosStore
from app.services.shop_cameras import ShopCameras

OWNER, MANAGER, CASHIER, HELPER = "owner-1", "9300006001", "9300006003", "9300006004"


class FakePush:
    def __init__(self):
        self.notes, self.alarms = [], []

    def notify_async(self, user, **kw):
        self.notes.append((user, kw))

    def send_data(self, user, *, data, event_key, ttl_seconds=120, exclude_tokens=()):
        self.alarms.append((user, data))
        return 1


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Big Mart", "state_code": "37", "template": "kirana"})["id"]
    store.set_member(biz, OWNER, MANAGER, "manager")
    store.set_member(biz, OWNER, CASHIER, "cashier")
    store.set_member(biz, OWNER, HELPER, "attendant")
    clock = {"now": datetime(2026, 12, 18, 11, 0, tzinfo=cj.IST)}
    for mod in (cj, ce, sc):
        monkeypatch.setattr(mod, "_now", lambda: clock["now"])
    for who in (MANAGER, CASHIER, HELPER):
        with store._connect() as conn:
            store.role_of(conn, biz, who)
    cams = ShopCameras(db, store)
    cams.save(biz, OWNER, brand="cpplus", every_min=15, learn_ok=False,
              cameras=[{"cam_no": 1, "name": "Aisle 3", "role": "rack", "racks": ["Rice"]},
                       {"cam_no": 2, "name": "Till 1", "role": "counter"},
                       {"cam_no": 3, "name": "Back gate", "role": "gate"},
                       {"cam_no": 4, "name": "Kitchen", "role": "kitchen"}])
    return CameraJobs(db, store), biz, store, db, clock, cams


def _read(db, biz, cam_no, at, people=None, checks=None, trigger="timer", staffed=None):
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks, counter_staffed,"
                     " checks) VALUES (?, ?, ?, ?, ?, ?, '{}', ?, ?)", (biz, cam_no, at.isoformat(), at.date().isoformat(),
                                                                       at.hour, people, staffed, json.dumps(checks or {})))
    return {"people": people, "racks": {}, "counter_staffed": None if staffed is None else bool(staffed),
            "trigger": trigger, **(checks or {})}


def _items(db, biz, kind):
    with sqlite3.connect(db) as conn:
        conn.row_factory = sqlite3.Row
        return [dict(r) for r in conn.execute("SELECT * FROM camera_job_items WHERE business_id = ? AND kind = ?",
                                              (biz, kind))]


def test_smoke_needs_a_second_look_then_rings_everyone_even_with_routing_off(shop):
    jobs, biz, store, db, clock, _ = shop
    push = FakePush()
    now = clock["now"]
    assert jobs.routing_on(biz) is False
    r = _read(db, biz, 1, now - timedelta(minutes=15), checks={"smoke": False})
    r = _read(db, biz, 1, now, checks={"smoke": True})
    assert jobs.red_from_reading(biz, 1, r, push) == {"relook": True} and push.alarms == []
    clock["now"] = now + timedelta(minutes=2)
    r = _read(db, biz, 1, clock["now"], checks={"smoke": True}, trigger="relook")
    out = jobs.red_from_reading(biz, 1, r, push)
    assert out["smoke"]["reason"] == "sent"
    assert sorted(u for u, _ in push.alarms) == sorted([OWNER, MANAGER, CASHIER, HELPER])
    assert all(d["type"] == "alarm" and "101" in d["text"] and "ఫైర్ అలారం కాదు" in d["text"] for _, d in push.alarms)
    # another camera only joins; no second alarm inside 10 minutes
    _read(db, biz, 4, clock["now"] - timedelta(minutes=1), checks={"smoke": True})
    r = _read(db, biz, 4, clock["now"], checks={"smoke": True})
    assert jobs.red_from_reading(biz, 4, r, push)["smoke"]["reason"] == "too_soon" and len(push.alarms) == 4
    item = _items(db, biz, "smoke")[0]
    assert item["place"] == "shop" and json.loads(item["cams_json"]) == [1, 4] and item["to_kind"] == "all"
    assert cj.item_level(item) == "red"
    # two clear readings of each camera: gone (never "done by camera")
    for cam in (1, 4):
        for k in range(2):
            clock["now"] += timedelta(minutes=2)
            jobs.red_from_reading(biz, cam, _read(db, biz, cam, clock["now"], checks={"smoke": False}), push)
    item = _items(db, biz, "smoke")[0]
    assert item["status"] == "closed" and item["done_how"] == "gone"


def test_a_hand_photo_or_a_stale_first_sighting_never_rings(shop):
    jobs, biz, _store, db, clock, _ = shop
    push = FakePush()
    now = clock["now"]
    _read(db, biz, 1, now - timedelta(minutes=30), checks={"smoke": True})
    r = _read(db, biz, 1, now, checks={"smoke": True})
    assert jobs.red_from_reading(biz, 1, r, push) == {"relook": True}  # the old one is too old to confirm
    r = _read(db, biz, 1, now + timedelta(minutes=2), checks={"smoke": True}, trigger="manual")
    assert jobs.red_from_reading(biz, 1, r, push) == {} and push.alarms == []


def test_no_sleeps_that_camera_an_hour_and_only_a_boss_stops_the_check(shop):
    jobs, biz, _store, db, clock, _ = shop
    push = FakePush()
    now = clock["now"]
    _read(db, biz, 1, now - timedelta(minutes=2), checks={"smoke": True})
    jobs.red_from_reading(biz, 1, _read(db, biz, 1, now, checks={"smoke": True}), push)
    item = _items(db, biz, "smoke")[0]
    view = jobs.view(biz, HELPER)  # no job, still sees the red alarm
    assert [i["id"] for i in view["items"]] == [item["id"]] and view["items"][0]["red"] is True
    with pytest.raises(JobsError):
        jobs.red_answer(biz, HELPER, item["id"], "stop")
    jobs.red_answer(biz, HELPER, item["id"], "no")
    assert _items(db, biz, "smoke")[0]["done_how"] == "not"
    clock["now"] = now + timedelta(minutes=20)
    _read(db, biz, 1, clock["now"] - timedelta(minutes=2), checks={"smoke": True})
    assert jobs.red_from_reading(biz, 1, _read(db, biz, 1, clock["now"], checks={"smoke": True}), push) == {}
    clock["now"] = now + timedelta(minutes=70)  # the hour is over
    _read(db, biz, 1, clock["now"] - timedelta(minutes=2), checks={"smoke": True})
    out = jobs.red_from_reading(biz, 1, _read(db, biz, 1, clock["now"], checks={"smoke": True}), push)
    assert out["smoke"]["reason"] == "sent"
    item2 = [i for i in _items(db, biz, "smoke") if i["status"] == "open"][0]
    view = jobs.red_answer(biz, MANAGER, item2["id"], "stop")
    assert view["checks"]["smoke_on"] is False
    clock["now"] += timedelta(minutes=90)
    _read(db, biz, 2, clock["now"] - timedelta(minutes=2), checks={"smoke": True})
    assert jobs.red_from_reading(biz, 2, _read(db, biz, 2, clock["now"], checks={"smoke": True}), push) == {}
    assert jobs.checks_set(biz, OWNER, smoke="on")["checks"]["smoke_on"] is True


def test_night_person_is_off_until_a_boss_gives_the_hours_and_respects_eyes_quiet(shop):
    jobs, biz, _store, db, clock, _ = shop
    push = FakePush()
    clock["now"] = datetime(2026, 12, 18, 23, 30, tzinfo=cj.IST)
    _read(db, biz, 3, clock["now"] - timedelta(minutes=2), people=1)
    r = _read(db, biz, 3, clock["now"], people=1)
    assert jobs.red_from_reading(biz, 3, r, push) == {}  # off by default
    with pytest.raises(JobsError):
        jobs.checks_set(biz, OWNER, night="on")
    with pytest.raises(JobsError):
        jobs.checks_set(biz, CASHIER, night="on", open_at="09:00", close_at="22:00")
    view = jobs.checks_set(biz, OWNER, night="on", open_at="9:00", close_at="22:00")
    assert view["checks"]["night_watch"] is True and view["checks"]["open"] == "09:00"
    out = jobs.red_from_reading(biz, 3, r, push)
    assert out["night_person"]["reason"] == "sent" and len(push.alarms) == 4
    # a rack camera never rings for a person at night; the shop's open hours never ring
    _read(db, biz, 1, clock["now"] - timedelta(minutes=2), people=1)
    assert jobs.red_from_reading(biz, 1, _read(db, biz, 1, clock["now"], people=1), push) == {}
    clock["now"] = datetime(2026, 12, 19, 12, 0, tzinfo=cj.IST)
    _read(db, biz, 3, clock["now"] - timedelta(minutes=2), people=3)
    assert jobs.red_from_reading(biz, 3, _read(db, biz, 3, clock["now"], people=3), push) == {}
    # camera eyes' "quiet tonight" also stops it
    clock["now"] = datetime(2026, 12, 19, 23, 0, tzinfo=cj.IST)
    with sqlite3.connect(db) as conn:
        conn.execute("CREATE TABLE IF NOT EXISTS camera_eye_quiet (business_id TEXT, night_day TEXT)")
        conn.execute("INSERT INTO camera_eye_quiet VALUES (?, ?)", (biz, ce.night_day(clock["now"])))
    _read(db, biz, 3, clock["now"] - timedelta(minutes=2), people=1)
    assert "night_person" not in jobs.red_from_reading(biz, 3, _read(db, biz, 3, clock["now"], people=1), push)


def test_closed_now_wraps_past_midnight():
    at = lambda h, m: datetime(2026, 12, 18, h, m, tzinfo=cj.IST)
    assert cj.closed_now("09:00", "22:00", at(23, 0)) and not cj.closed_now("09:00", "22:00", at(12, 0))
    assert cj.closed_now("18:00", "02:00", at(10, 0)) and not cj.closed_now("18:00", "02:00", at(1, 0))
    assert not cj.closed_now("", "22:00", at(23, 0))


def test_floor_spill_seen_twice_goes_to_the_floor_job_and_the_camera_ticks_it(shop):
    jobs, biz, _store, db, clock, _ = shop
    push = FakePush()
    view = jobs.view(biz, OWNER)
    assert "floor" in view["offered"] and "security" in view["offered"]
    helper = next(p for p in view["people"] if p["role"] == "attendant")
    jobs.assign(biz, OWNER, "yes", {helper["id"]: ["floor"]})
    now = clock["now"]
    _read(db, biz, 1, now - timedelta(minutes=15), checks={"floor": "spill"})
    made = jobs.from_reading(biz, 1, _read(db, biz, 1, now, checks={"floor": "spill"}), push)
    assert len(made) == 1 and [u for u, _ in push.notes] == [HELPER]
    body = push.notes[0][1]["body"]
    assert "Aisle 3" in body and "కెమెరానే ✓" in body
    clock["now"] = now + timedelta(minutes=15)
    jobs.from_reading(biz, 1, _read(db, biz, 1, clock["now"], checks={"floor": "none"}), push)
    item = _items(db, biz, "floor_mess")[0]
    assert item["status"] == "done" and item["done_how"] == "camera"


def test_long_line_needs_two_counters_and_waits_while_the_counter_is_empty(shop):
    jobs, biz, store, db, clock, cams = shop
    push = FakePush()
    jobs.assign(biz, OWNER, "yes", {})
    now = clock["now"]
    _read(db, biz, 2, now - timedelta(minutes=15), checks={"queue": 6}, people=6, staffed=1)
    r = _read(db, biz, 2, now, checks={"queue": 7}, people=7, staffed=1)
    assert jobs.from_reading(biz, 2, r, push) == []  # one counter: nowhere to send a second cashier
    cams.save(biz, OWNER, brand="cpplus", every_min=15, learn_ok=False,
              cameras=[{"cam_no": 2, "name": "Till 1", "role": "counter"}, {"cam_no": 5, "name": "Till 2", "role": "counter"}])
    assert jobs.view(biz, OWNER)["checks"]["queue_ready"] is True
    assert len(jobs.from_reading(biz, 2, r, push)) == 1
    assert jobs.checks_set(biz, OWNER, queue_people=50)["checks"]["queue_people"] == 20
    clock["now"] = now + timedelta(minutes=15)
    jobs.from_reading(biz, 2, _read(db, biz, 2, clock["now"], checks={"queue": 1}, people=1, staffed=1), push)
    assert _items(db, biz, "queue")[0]["done_how"] == "camera"


def test_red_items_are_never_passed_on_or_resent_and_old_readings_go(shop):
    jobs, biz, _store, db, clock, _ = shop
    push = FakePush()
    jobs.assign(biz, OWNER, "yes", {})
    _read(db, biz, 1, clock["now"] - timedelta(minutes=2), checks={"smoke": True})
    jobs.red_from_reading(biz, 1, _read(db, biz, 1, clock["now"], checks={"smoke": True}), push)
    _read(db, biz, 1, clock["now"] - timedelta(days=40))
    clock["now"] += timedelta(minutes=20)
    _read(db, biz, 1, clock["now"], checks={"smoke": True})  # still seen; the camera keeps reading
    out = jobs.tick(push)
    assert out["passed"] == 0 and out["resent"] == 0 and push.notes == []
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT COUNT(*) FROM shop_camera_reads WHERE day < '2026-11-01'").fetchone()[0] == 0


class FakeImages:
    def __init__(self, payload):
        self.payload = payload

    def analyze_with_prompt(self, pictures, prompt, **kw):
        assert "agarbatti" in prompt and "mopped" in prompt
        return self.payload, 1


def test_reading_keeps_the_checks_and_a_relook_may_come_early_only_after_a_suspicion(shop):
    _jobs, biz, _store, db, clock, cams = shop
    out = cams.read(biz, OWNER, 3, b"x", "image/jpeg", FakeImages({"people": 0, "smoke": "maybe", "floor": "spill",
                                                                    "queue": 3}))
    assert out["smoke"] is None and out["floor"] == "spill" and out["queue"] == 3 and out["role"] == "gate"
    clock["now"] += timedelta(minutes=2)
    with pytest.raises(sc.CameraError):  # no suspicion: a relook is just a timer reading (15 min floor)
        cams.read(biz, OWNER, 3, b"x", "image/jpeg", FakeImages({"people": 0}), trigger="relook")
    sc.mark_relook(db, biz, 3)
    out = cams.read(biz, OWNER, 3, b"x", "image/jpeg", FakeImages({"people": 1, "smoke": True}), trigger="relook")
    assert out["trigger"] == "relook" and out["smoke"] is True
    with sqlite3.connect(db) as conn:
        assert json.loads(conn.execute("SELECT checks FROM shop_camera_reads ORDER BY id DESC").fetchone()[0]) == \
            {"smoke": True}
