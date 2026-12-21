"""Camera trial (owner 2026-12-18, docs/designs/camera-trial): a trial row for EVERY Business Kit, only the owner /
manager says yes, the clock starts at the first data, bills counted in IST hours, findings say what was seen, money
never invented, one ready push, pushes from a trial's camera phone held back, and no / stop delete only what the
trial added."""

import json
import sqlite3
from datetime import datetime, timedelta, timezone

import pytest

from app.services import camera_eyes as ce
from app.services import camera_trial as ct
from app.services import data_notices
from app.services.camera_eyes import CameraEyes
from app.services.camera_trial import CameraTrial, TrialError
from app.services.pos_store import PosError, PosStore, TEMPLATES
from app.services.shop_cameras import ShopCameras

OWNER, MANAGER, CASHIER = "owner-1", "9300004001", "9300004003"


class FakePush:
    def __init__(self):
        self.notes, self.data = [], []

    def notify_async(self, user, **kw):
        self.notes.append((user, kw))

    def send_data(self, user, **kw):
        self.data.append((user, kw))
        return 1


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Lakshmi Kirana", "state_code": "37", "template": "kirana"})["id"]
    store.set_member(biz, OWNER, MANAGER, "manager")
    store.set_member(biz, OWNER, CASHIER, "cashier")
    clock = {"now": datetime(2026, 12, 18, 10, 0, tzinfo=ct.IST)}
    monkeypatch.setattr(ct, "_now", lambda: clock["now"])
    monkeypatch.setattr(ce, "_now", lambda: clock["now"])
    return CameraTrial(db, store), biz, store, db, clock


def _bill(db, biz, issued_at, local_date, status="issued", n=[0]):
    n[0] += 1
    with sqlite3.connect(db) as conn:
        conn.execute(
            "INSERT INTO pos_invoices (id, business_id, doc_kind, document_type, number, series, fy, issued_at,"
            " local_date, customer_snapshot, business_snapshot, place_of_supply, mode, totals, rate_summary,"
            " rules_version, status, client_txn_id, payload_digest, created_by, synced_at) VALUES"
            " (?, ?, 'invoice', 'bill', ?, 'A', '2026', ?, ?, '{}', '{}', '37', 'b2c', '{}', '{}', 'v', ?, ?, 'd',"
            " 'o', ?)", (f"inv{n[0]}", biz, str(n[0]), issued_at, local_date, status, f"t{n[0]}", issued_at))


def test_every_kit_has_a_trial_row_and_at_least_two_days():
    assert set(TEMPLATES) <= set(ce.PLANS) <= set(ct.KIT_TRIAL)
    for kind in ce.PLANS:
        row = ct.kit_row(kind)
        assert row["days"] >= 2, "owner said 2-3 days"
        assert row["cams_min"] < row["cams_max"]
        assert row["focus_te"] and row["focus_en"]
    assert ct.kit_row("petrol")["kind"] == "general"
    assert ct.kit_row("supermarket")["setup_days"] == 10


def test_only_owner_or_manager_and_the_current_card_version(shop):
    trial, biz, _, _, _ = shop
    with pytest.raises(TrialError):
        trial.state(biz, CASHIER)
    with pytest.raises(PosError):
        trial.state(biz, "stranger")
    with pytest.raises(TrialError) as err:
        trial.consent(biz, OWNER, "old")
    assert err.value.code == "version"
    out = trial.state(biz, OWNER)
    assert out["state"] == "none" and out["shop"] == "Lakshmi Kirana" and out["kit"]["days"] == 2


def test_manager_yes_tells_the_owner(shop):
    trial, biz, _, _, _ = shop
    push = FakePush()
    out = trial.consent(biz, MANAGER, ct.CONSENT_VERSION, push)
    assert out["state"] == "watching" and out["consent_role"] == "manager"
    assert [u for u, _ in push.notes] == [OWNER]
    with pytest.raises(TrialError):
        trial.consent(biz, OWNER, ct.CONSENT_VERSION)


def test_money_is_never_invented(shop, monkeypatch):
    trial, biz, _, _, _ = shop
    plans = trial.state(biz, OWNER)["estimate"]
    assert [p["cameras"] for p in plans] == [1, 2, 4]
    assert all("monthly" not in p and "one_time" not in p for p in plans), "not decided -> no number"
    values = {"trial.fees_decided": 1, "trial.fee_base_inr": 200, "trial.fee_per_camera_inr": 300,
              "trial.prices_decided": 1, "trial.cam_price_low_inr": 1500, "trial.cam_price_high_inr": 3000}
    monkeypatch.setattr(ct, "_setting", lambda key: values.get(key, 0))
    plans = trial.state(biz, OWNER)["estimate"]
    assert plans[1]["monthly"] == 200 + 2 * 300 and plans[1]["one_time"] == [1500, 3000]
    assert plans[0]["one_time"] == [0, 0], "with what you have: nothing to buy"


def test_equal_plans_are_merged():
    kit = ct.kit_row("kirana")
    plans = ct.estimate(kit, 4, {"fees_decided": False, "prices_decided": False})
    assert [p["cameras"] for p in plans] == [4, 5]
    assert [p["n"] for p in plans] == [1, 2]


def test_trial_end_counts_full_days_and_late_starts():
    start = datetime(2026, 12, 18, 10, 0, tzinfo=ct.IST)
    assert ct.trial_end(start, 2, "21:30") == datetime(2026, 12, 19, 21, 30, tzinfo=ct.IST)
    late = datetime(2026, 12, 18, 19, 0, tzinfo=ct.IST)
    assert ct.trial_end(late, 2, "22:00") == datetime(2026, 12, 20, 22, 0, tzinfo=ct.IST)
    assert ct.trial_end(start, 3, "01:00") == datetime(2026, 12, 21, 1, 0, tzinfo=ct.IST)


def test_clock_starts_at_first_data_and_one_ready_push(shop):
    trial, biz, store, db, clock = shop
    push = FakePush()
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    clock["now"] += timedelta(hours=50)
    assert trial.tick(push)["started"] == 0
    assert trial.state(biz, OWNER)["no_camera_yet"] is True
    assert push.notes == [], "no data -> no ready push"
    eyes = CameraEyes(db, store)
    secret = eyes.register_device(biz, OWNER)["secret"]
    eyes.relay_put(biz, OWNER, secret, "abc.def")
    assert trial.tick(push)["started"] == 1
    row = trial.state(biz, OWNER)
    assert row["started_at"] and row["ends_at"] and row["day_n"] == 1
    clock["now"] += timedelta(days=3)
    assert trial.tick(push)["ready"] == 1
    assert trial.tick(push)["ready"] == 0, "the row is claimed once"
    assert [u for u, _ in push.notes] == [OWNER]
    assert trial.state(biz, OWNER)["state"] == "report"


def test_trial_phone_is_quiet_but_an_earlier_phone_keeps_its_alarms(shop):
    trial, biz, store, db, clock = shop
    eyes = CameraEyes(db, store)
    push = FakePush()
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    clock["now"] += timedelta(minutes=5)
    secret = eyes.register_device(biz, OWNER)["secret"]
    eyes.relay_put(biz, OWNER, secret, "abc.def", push, news=True, hint="day_report")
    assert push.notes == []
    assert eyes.alert(biz, OWNER, secret, "Door", push)["reason"] == "trial"
    # a shop whose phone was there before the trial keeps its alarms
    trial.answer(biz, OWNER, "stop")
    secret = eyes.register_device(biz, OWNER)["secret"]
    clock["now"] += timedelta(minutes=5)
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    eyes.relay_put(biz, OWNER, secret, "abc.def", push, news=True, hint="day_report")
    assert push.notes, "the earlier phone's tray line still goes"


def test_bills_are_counted_in_ist_hours_and_findings_say_what_was_seen(shop):
    trial, biz, store, db, clock = shop
    cams = ShopCameras(db, store)
    cams.save(biz, OWNER, brand="cpplus", every_min=15, learn_ok=False, cameras=[
        {"cam_no": 1, "name": "Counter", "role": "counter"}, {"cam_no": 2, "name": "Racks", "role": "rack",
                                                              "racks": ["Rice"]}])
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    day = "2026-12-18"
    with sqlite3.connect(db) as conn:
        for i in range(6):  # 7 pm IST = 13:30 UTC: six readings, 7 people, counter alone, rice empty 45 minutes
            at = datetime(2026, 12, 18, 19, i * 15 % 60, tzinfo=ct.IST) + timedelta(hours=i // 4)
            conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks,"
                         " counter_staffed) VALUES (?, 1, ?, ?, ?, 7, '{}', 0)", (biz, at.isoformat(), day, at.hour))
        for i in range(5):
            at = datetime(2026, 12, 18, 11, 0, tzinfo=ct.IST) + timedelta(minutes=15 * i)
            conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks,"
                         " counter_staffed) VALUES (?, 2, ?, ?, ?, 0, ?, NULL)" if i < 4 else
                         "INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks,"
                         " counter_staffed) VALUES (?, 2, ?, ?, ?, 0, ?, NULL)",
                         (biz, at.isoformat(), day, at.hour, json.dumps({"Rice": "empty" if i else "full"})))
    for minute in range(10):  # ten bills at 10 am IST, written in UTC (04:30Z)
        _bill(db, biz, f"2026-12-18T04:{30 + minute}:00+00:00", day)
    _bill(db, biz, "2026-12-18T13:35:00+00:00", day)  # one bill at 7 pm IST
    _bill(db, biz, "2026-12-18T13:40:00+00:00", day, status="cancelled")
    clock["now"] = datetime(2026, 12, 18, 9, 0, tzinfo=ct.IST)
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE camera_trials SET consent_at = ?", (ct._iso(clock["now"]),))
    clock["now"] = datetime(2026, 12, 18, 23, 0, tzinfo=ct.IST)
    trial.tick()
    out = trial.report(biz, OWNER)
    numbers = out["numbers"][0]
    assert numbers["bills"][10] == 10 and numbers["bills"][19] == 1 and numbers["bills"][4] == 0
    assert numbers["people"][19] == 7, "one camera's count, never a sum"
    assert numbers["rack_empty_min"] == {"Rice": 45}
    rules = {f["rule"]: f for f in out["findings"]}
    assert rules["busy_no_bills"]["hour"] == 19 and rules["busy_no_bills"]["people"] == 7
    assert rules["rack_empty"]["minutes"] == 45 and rules["counter_alone"]["times"] == 6
    assert not any("thief" in f["en"].lower() or "missed" in f["en"].lower() for f in out["findings"])


def test_no_deletes_only_what_the_trial_added(shop):
    trial, biz, store, db, clock = shop
    cams = ShopCameras(db, store)
    cams.save(biz, OWNER, brand="cpplus", every_min=15, learn_ok=False,
              cameras=[{"cam_no": 1, "name": "Door", "role": "door"}])
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks) VALUES"
                     " (?, 1, ?, '2026-12-18', 9, 2, '{}')", (biz, datetime(2026, 12, 18, 9, tzinfo=ct.IST).isoformat()))
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    clock["now"] += timedelta(minutes=10)
    cams.save(biz, OWNER, brand="cpplus", every_min=15, learn_ok=False, cameras=[
        {"cam_no": 1, "name": "Door", "role": "door"}, {"cam_no": 2, "name": "Counter", "role": "counter"}])
    eyes = CameraEyes(db, store)
    secret = eyes.register_device(biz, OWNER)["secret"]
    eyes.relay_put(biz, OWNER, secret, "abc.def")
    with sqlite3.connect(db) as conn:
        for cam in (1, 2):
            conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks) VALUES"
                         " (?, ?, ?, '2026-12-18', 10, 3, '{}')", (biz, cam, clock["now"].isoformat()))
    out = trial.answer(biz, OWNER, "no")
    assert out["state"] == "no" and out["forget_eyes"] is True
    with sqlite3.connect(db) as conn:
        assert [r[0] for r in conn.execute("SELECT cam_no FROM shop_cameras WHERE business_id = ?", (biz,))] == [1]
        assert conn.execute("SELECT COUNT(*) FROM shop_camera_reads WHERE cam_no = 2").fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM shop_camera_reads WHERE cam_no = 1").fetchone()[0] == 2
        assert conn.execute("SELECT COUNT(*) FROM camera_eye_devices").fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM camera_eye_relay").fetchone()[0] == 0
    assert "summary" in trial.report(biz, OWNER), "the owner keeps a numbers summary"
    # a new yes starts a fresh trial
    assert trial.consent(biz, OWNER, ct.CONSENT_VERSION)["state"] == "watching"


def test_yes_needs_the_report_and_a_plan_and_gives_a_setup_plan(shop):
    trial, biz, store, db, clock = shop
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    with pytest.raises(TrialError):
        trial.answer(biz, OWNER, "yes", 1)
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE camera_trials SET state = 'report', started_at = ?, ends_at = ?, ready_at = ?",
                     (ct._iso(clock["now"]), ct._iso(clock["now"]), ct._iso(clock["now"])))
    with pytest.raises(TrialError):
        trial.answer(biz, OWNER, "yes", 9)
    out = trial.answer(biz, OWNER, "yes", 2)
    assert out["state"] == "yes" and out["setup"]["plan"]["n"] == 2
    assert out["setup"]["steps"] and all(s["te"] and s["en"] for s in out["setup"]["steps"])
    assert any("బోర్డు" in n["te"] for n in out["setup"]["notes"]), "staff notice"


def test_private_rooms_note_in_the_plan():
    plan = ct.setup_plan(ct.kit_row("salon"), {"n": 1, "cameras": 2, "buy": 1, "setup_days": 3}, True)
    assert any("changing room" in n["en"] for n in plan["notes"])


def test_unanswered_report_expires_after_30_days(shop):
    trial, biz, store, db, clock = shop
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    with sqlite3.connect(db) as conn:
        conn.execute("UPDATE camera_trials SET state = 'report', started_at = ?, ends_at = ?, ready_at = ?",
                     (ct._iso(clock["now"]), ct._iso(clock["now"]), ct._iso(clock["now"])))
    clock["now"] += timedelta(days=31)
    assert trial.tick()["expired"] == 1
    assert trial.state(biz, OWNER)["state"] == "expired"


def test_free_reads_are_capped_a_day(shop, monkeypatch):
    trial, biz, _, _, _ = shop
    monkeypatch.setattr(ct, "_setting", lambda key: 2 if key == "trial.free_reads_day" else 0)
    assert trial.free_read(biz) is False, "no trial -> normal credits"
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    assert [trial.free_read(biz) for _ in range(3)] == [True, True, False]


def test_not_now_hides_the_card_for_a_week(shop):
    trial, biz, _, _, clock = shop
    assert trial.not_now(biz, OWNER)["hidden"] is True
    clock["now"] += timedelta(days=8)
    assert trial.state(biz, OWNER)["hidden"] is False


def test_data_notice_and_settings_bounds():
    assert any(r["id"] == "camera_trial" for r in data_notices.RETENTION)
    from app.services.platform_schema import SETTING_BOUNDS

    for key in ("trial.fees_decided", "trial.fee_base_inr", "trial.fee_per_camera_inr", "trial.prices_decided",
                "trial.cam_price_low_inr", "trial.cam_price_high_inr"):
        assert SETTING_BOUNDS[key][0] == 0 and SETTING_BOUNDS[key][2] == 0, "default = not decided"
