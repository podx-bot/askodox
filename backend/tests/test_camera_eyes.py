"""Camera eyes phase 1 (owner 2026-12-10): a plan for EVERY kind of shop, night hours from the server, the camera
phone's own secret, sealed boxes read by owner / manager phones with their own cursor (never deleted on read), night
alarms capped / quieted / never on the camera phone / not muted by the notices switch, one phone-down alarm a night,
setup guess clamped and capped, doubt crop pays AI Credits only when it reads."""

from datetime import datetime, timedelta

import pytest

from app.services import camera_eyes as ce
from app.services import data_notices
from app.services.camera_eyes import CameraEyes, EyesError
from app.services.pos_closing_time import PosClosingTime
from app.services.pos_store import PosError, PosStore, TEMPLATES
from app.services.push_service import PushService

OWNER, MANAGER, ACCOUNTANT, CASHIER = "owner-1", "9300004001", "9300004002", "9300004003"


class FakePush:
    def __init__(self):
        self.data, self.notes = [], []

    def send_data(self, user, *, data, event_key, ttl_seconds=120, exclude_tokens=()):
        self.data.append((user, data, event_key, list(exclude_tokens)))
        return 1

    def notify_async(self, user, **kw):
        self.notes.append((user, kw))


class FakeImages:
    def __init__(self, payload):
        self.payload, self.prompts = payload, []

    def analyze_with_prompt(self, images, prompt, **_):
        self.prompts.append(prompt)
        return self.payload, 1


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Chicken centre", "state_code": "37", "template": "meat_fish"})["id"]
    store.set_member(biz, OWNER, MANAGER, "manager")
    store.set_member(biz, OWNER, ACCOUNTANT, "accountant")
    store.set_member(biz, OWNER, CASHIER, "cashier")
    clock = {"now": datetime(2026, 12, 10, 23, 0, tzinfo=ce.IST)}
    monkeypatch.setattr(ce, "_now", lambda: clock["now"])
    return CameraEyes(db, store), biz, store, clock


def test_every_template_has_its_own_plan_and_unknown_is_general():
    assert set(TEMPLATES) <= set(ce.PLANS)
    meat = ce.plan_for("meat_fish")
    assert [p["key"] for p in meat["places"]] == ["unload", "counter_scale", "cut", "door", "staff", "drawer", "counter_bill", "night"]
    assert meat["places"][0]["pieces"] == ["line", "display"]
    assert ce.plan_for("petrol")["kind"] == "general"
    assert any(not p["ready"] for p in meat["pieces"]), "person counting is shown as soon, never pretended"


def test_plan_has_night_hours_from_closing_time_or_default(shop):
    eyes, biz, store, _ = shop
    out = eyes.plan(biz, MANAGER)  # a manager's camera phone reads it; closing time route is owner-only
    assert out["kind"] == "meat_fish" and out["night"] == {"from": "22:00", "to": "06:00", "source": "default"}
    PosClosingTime(store).set(biz, OWNER, "20:30")
    assert eyes.plan(biz, OWNER)["night"] == {"from": "20:30", "to": "06:00", "source": "closing_time"}
    with pytest.raises(EyesError):
        eyes.plan(biz, ACCOUNTANT)
    with pytest.raises(PosError):
        eyes.plan(biz, "stranger")


def test_guard_window_wraps_past_midnight_and_night_day():
    late = datetime(2026, 12, 11, 2, 0, tzinfo=ce.IST)
    assert ce.night_day(late) == "2026-12-10"
    start, end = ce.guard_window("22:00", "06:00", late)
    assert start.isoformat().startswith("2026-12-10T22:00") and end.isoformat().startswith("2026-12-11T06:00")


def test_device_secret_is_needed_and_a_new_phone_replaces_the_old(shop):
    eyes, biz, _, _ = shop
    first = eyes.register_device(biz, OWNER, "tok-a")["secret"]
    eyes.alive(biz, OWNER, first)
    with pytest.raises(EyesError):
        eyes.alive(biz, OWNER, "guess")
    with pytest.raises(EyesError):
        eyes.register_device(biz, CASHIER)
    second = eyes.register_device(biz, MANAGER, "tok-b")["secret"]
    with pytest.raises(EyesError):
        eyes.relay_put(biz, OWNER, first, "abc")
    assert eyes.relay_put(biz, MANAGER, second, "abc")["id"] > 0


def test_relay_is_read_by_cursor_by_both_owner_phones_and_never_by_staff(shop):
    eyes, biz, _, clock = shop
    secret = eyes.register_device(biz, OWNER)["secret"]
    ids = [eyes.relay_put(biz, OWNER, secret, f"box{i}")["id"] for i in range(3)]
    a = eyes.relay_get(biz, OWNER)
    assert [b["box"] for b in a["boxes"]] == ["box0", "box1", "box2"] and a["last"] == ids[-1]
    assert [b["box"] for b in eyes.relay_get(biz, MANAGER, after=ids[0])["boxes"]] == ["box1", "box2"]
    assert len(eyes.relay_get(biz, OWNER)["boxes"]) == 3, "reading deletes nothing"
    for who in (ACCOUNTANT, CASHIER):
        with pytest.raises(EyesError):
            eyes.relay_get(biz, who)
    with pytest.raises(EyesError):
        eyes.relay_put(biz, OWNER, secret, "not a sealed box!")
    clock["now"] += timedelta(days=8)
    assert eyes.relay_get(biz, OWNER)["boxes"] == []
    assert eyes.purge()["boxes"] == 3


def test_relay_cap_drops_the_oldest_and_tells_the_phone(shop, monkeypatch):
    eyes, biz, _, _ = shop
    monkeypatch.setattr(ce, "MAX_BOXES", 3)
    secret = eyes.register_device(biz, OWNER)["secret"]
    ids = [eyes.relay_put(biz, OWNER, secret, f"b{i}")["id"] for i in range(5)]
    out = eyes.relay_get(biz, OWNER, after=ids[0])
    assert [b["box"] for b in out["boxes"]] == ["b2", "b3", "b4"] and out["gap"] is True


def test_news_box_tells_readers_once_an_hour(shop):
    eyes, biz, _, _ = shop
    push = FakePush()
    eyes.plan(biz, MANAGER)  # a manager who has opened ASKODOX (their account is linked to the shop)
    secret = eyes.register_device(biz, OWNER)["secret"]
    eyes.relay_put(biz, OWNER, secret, "a", push, news=True)
    users = sorted(u for u, _ in push.notes)
    assert users == sorted([OWNER, MANAGER])
    assert all(kw["event_key"].startswith("camera_eyes:box:") for _, kw in push.notes)


def test_alarm_goes_to_listeners_not_the_camera_phone_and_is_capped(shop):
    eyes, biz, _, clock = shop
    push = FakePush()
    secret = eyes.register_device(biz, OWNER, "camera-phone-token")["secret"]
    out = eyes.alert(biz, OWNER, secret, "Back door", push)
    assert out["sent"] == 1 and [u for u, *_ in push.data] == [OWNER], "managers say yes themselves"
    user, data, key, skip = push.data[0]
    assert data["type"] == "alarm" and "Back door" in data["text"] and key.startswith("camera_alarm:")
    assert skip == ["camera-phone-token"]
    assert "దొంగ" not in data["text"] and "thief" not in data["text"].lower()
    eyes.listen(biz, MANAGER, True)
    for _ in range(5):
        clock["now"] += timedelta(minutes=11)
        eyes.alert(biz, OWNER, secret, "Back door", push)
    assert eyes.alert(biz, OWNER, secret, "Back door", push)["reason"] == "night_cap"
    clock["now"] += timedelta(hours=20)  # next night
    eyes.quiet(biz, MANAGER)
    assert eyes.alert(biz, OWNER, secret, "Back door", push)["reason"] == "quiet"


def test_alarm_kind_is_not_muted_by_the_notices_switch(tmp_path):
    push = PushService(str(tmp_path / "p.db"))
    push.set_prefs("u", enabled=True, muted=["notices"])
    assert push.allows("u", "camera_alarm:x") and not push.allows("u", "camera_eyes:box:1")
    push.set_prefs("u", enabled=False, muted=[])
    assert not push.allows("u", "camera_alarm:x")


def test_quiet_armed_phone_raises_one_down_alarm_a_night(shop):
    eyes, biz, _, clock = shop
    push = FakePush()
    secret = eyes.register_device(biz, OWNER, "cam-tok")["secret"]
    eyes.alive(biz, OWNER, secret, guard_from="2026-12-10T22:00:00+05:30", guard_to="2026-12-11T06:00:00+05:30")
    clock["now"] += timedelta(minutes=10)
    assert eyes.watch(push)["down"] == 0
    clock["now"] += timedelta(minutes=10)
    assert eyes.watch(push)["down"] == 1
    assert "ఆగిపోయింది" in push.data[-1][1]["text"]
    clock["now"] += timedelta(minutes=30)
    assert eyes.watch(push)["down"] == 0, "once a night"
    assert [a["kind"] for a in eyes.alerts(biz, OWNER)["alerts"]] == ["down"]


def test_guess_is_clamped_capped_and_needs_reports(shop, monkeypatch):
    eyes, biz, _, _ = shop
    images = FakeImages({"place": "unload", "line": [0.1, 0.5, 0.9, 0.5], "inside": "b",
                         "display": [0.6, 0.1, 0.8, 0.2], "who": "a man"})
    out = eyes.guess(biz, MANAGER, b"jpeg", "image/jpeg", images)
    assert out == {"place": "unload", "line": [0.1, 0.5, 0.9, 0.5], "inside": "b", "display": [0.6, 0.1, 0.8, 0.2],
                   "handover": None, "pin": None}
    assert "Never describe, name or identify" in images.prompts[0] and "unload" in images.prompts[0]
    assert ce.clean_guess({"place": "vault", "line": [0, 0, 0.01, 0], "display": [0.5, 0.5, 0.4, 0.6]},
                          ["door"]) == {"place": None, "line": None, "inside": None, "display": None,
                                        "handover": None, "pin": None}
    with pytest.raises(PosError):
        eyes.guess(biz, CASHIER, b"j", "", images)
    monkeypatch.setattr(ce, "GUESSES_A_SHOP_DAY", 1)
    with pytest.raises(EyesError) as e:
        eyes.guess(biz, OWNER, b"j", "", images)
    assert e.value.status == 429


def test_ask_reads_kg_only_from_the_camera_phone(shop):
    eyes, biz, _, _ = shop
    secret = eyes.register_device(biz, OWNER)["secret"]
    assert eyes.ask(biz, OWNER, secret, b"j", "", FakeImages({"shown": "52.40"}), 2) == {"kg": 52.4}
    # an older app does not say how many digits follow the point: no read, no AI call
    assert eyes.ask(biz, OWNER, secret, b"j", "", FakeImages({"shown": "52.40"})) == {"kg": None}
    assert eyes.ask(biz, OWNER, secret, b"j", "", FakeImages({"shown": "9000"}), 0) == {"kg": None}
    with pytest.raises(EyesError):
        eyes.ask(biz, OWNER, None, b"j", "", FakeImages({"kg": 1}))


def test_no_picture_is_ever_stored(shop):
    import sqlite3

    eyes, biz, _, _ = shop
    tables = [r[0] for r in sqlite3.connect(eyes.db_path).execute(
        "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'camera_eye%'")]
    for table in tables:
        cols = [r[1] for r in sqlite3.connect(eyes.db_path).execute(f"PRAGMA table_info({table})")]
        assert not any("picture" in c or "image" in c or "photo" in c for c in cols), table
        assert "user_id" not in cols, table


def test_retention_row_matches_the_code():
    row = next(r for r in data_notices.RETENTION if r["id"] == "camera_eyes")
    assert row["days"] == ce.BOX_DAYS and str(ce.ALERT_DAYS) in row["en"] and str(ce.ALERT_DAYS) in row["te"]


def test_watch_job_is_scheduled():
    from app.services.periodic_jobs import default_jobs

    assert "camera_eyes_watch" in [name for name, _, _ in default_jobs()]


def test_camera_ai_alarm_kinds_have_their_own_words_caps_and_ignore_quiet_tonight(shop):
    # Camera AI (owner 2026-12-11): herd missing / birth / sound alarms ring even on a quiet night; own caps and gaps.
    eyes, biz, _, clock = shop
    push = FakePush()
    secret = eyes.register_device(biz, OWNER, "camera-phone-token")["secret"]
    eyes.quiet(biz, OWNER)
    assert eyes.alert(biz, OWNER, secret, "Back door", push)["reason"] == "quiet"
    out = eyes.alert(biz, OWNER, secret, "Pen", push, kind="birth")
    assert out["reason"] == "sent" and out["kind"] == "birth"
    data = push.data[-1][1]
    assert "Pen" in data["text"] and "birth" in data["text"] and data["type"] == "alarm"
    assert eyes.alert(biz, OWNER, secret, "Pen", push, kind="birth")["reason"] == "too_soon"
    clock["now"] += timedelta(minutes=31)
    assert eyes.alert(biz, OWNER, secret, "Pen", push, kind="birth")["reason"] == "sent"
    assert eyes.alert(biz, OWNER, secret, "Gate", push, kind="herd_missing")["reason"] == "sent"
    clock["now"] += timedelta(minutes=61)
    assert eyes.alert(biz, OWNER, secret, "Gate", push, kind="herd_missing")["reason"] == "sent"
    clock["now"] += timedelta(minutes=61)
    assert eyes.alert(biz, OWNER, secret, "Gate", push, kind="herd_missing")["reason"] == "night_cap"
    assert eyes.alert(biz, OWNER, secret, "Shop", push, kind="sound")["reason"] == "sent"
    assert "glass" in push.data[-1][1]["text"]
    assert eyes.alert(biz, OWNER, secret, "Shop", push, kind="nonsense")["reason"] == "quiet"  # unknown -> motion
    kinds = {a["kind"] for a in eyes.alerts(biz, OWNER)["alerts"]}
    assert kinds == {"birth", "herd_missing", "sound"}


def test_own_phone_rush_alert_is_an_app_alarm_capped_and_skips_the_recording_phone(shop):
    # Owner 2026-12-20: a rush seen by his own phone while it records -> ONE loud ASKODOX alarm (never WhatsApp), any
    # shop member may send it (no camera-phone secret), fixed words, spaced and capped per day.
    eyes, biz, _, clock = shop
    push = FakePush()
    out = eyes.own_alert(biz, CASHIER, "rush", 7, push, "recording-phone-token")
    assert out["reason"] == "sent" and out["kind"] == "rush"
    user, data, key, skip = push.data[-1]
    assert user == OWNER and data["type"] == "alarm" and data["route"] == f"/pos/{biz}/camera-eyes"
    assert "7 మంది" in data["text"] and "Camera eyes: a rush" in data["text"] and skip == ["recording-phone-token"]
    assert key.startswith("camera_alarm:")
    assert eyes.own_alert(biz, OWNER, "rush", 9, push)["reason"] == "too_soon"
    for _ in range(5):
        clock["now"] += timedelta(minutes=31)
        assert eyes.own_alert(biz, OWNER, "rush", 6, push)["reason"] == "sent"
    clock["now"] += timedelta(minutes=31)
    assert eyes.own_alert(biz, OWNER, "rush", 6, push)["reason"] == "day_cap"
    assert {a["kind"] for a in eyes.alerts(biz, OWNER)["alerts"]} == {"rush"}
    with pytest.raises(ce.EyesError):
        eyes.own_alert(biz, OWNER, "motion", 3, push)
    with pytest.raises(Exception):
        eyes.own_alert(biz, "stranger-9", "rush", 3, push)


def test_a_scale_read_with_the_point_in_the_wrong_place_is_never_a_weight():
    """Owner's own shop photo, 2026-12-23: the display said 3.605 and the AI answered 36.95."""
    from app.services.camera_eyes import clean_kg
    assert clean_kg({"shown": "36.95"}, 3) is None
    assert clean_kg({"shown": "3605"}, 3) == 3.605
    assert clean_kg({"shown": "3.605"}, 3) == 3.605
    assert clean_kg({"shown": "2.50"}, 2) == 2.5
    assert clean_kg({"shown": "2.5"}, 2) is None
    assert clean_kg({"shown": "12"}, 0) == 12
    for bad in (None, "", "3 605", "E1", 3.605, True):
        assert clean_kg({"shown": bad}, 3) is None
    assert clean_kg({"kg": 36.95}, 3) is None



def test_a_scale_read_counts_only_when_two_reads_agree(tmp_path):
    from types import SimpleNamespace
    from app.services.camera_eyes import CameraEyes
    said = iter([{"shown": "3695"}, {"shown": "3605"}, {"shown": "3605"}, {"shown": "3.605"}])
    me = SimpleNamespace(_device=lambda *a: None, _picture=lambda *a: None, _use=lambda *a: None,
                         _ask=lambda *a: next(said))
    assert CameraEyes.ask(me, "b", "u", "s", b"j", "", object(), 3) == {"kg": None}
    assert CameraEyes.ask(me, "b", "u", "s", b"j", "", object(), 3) == {"kg": 3.605}
