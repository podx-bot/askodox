"""Camera trial moment pictures (slice 1b, docs/designs/camera-trial/moments_1b.md): at most 8 small blurred pictures,
only from DVR / spare-phone readings (timer / motion), never from counter cameras or private-room / no-guess kits,
tagged with the trial, one transaction per upload, wiped on no / new consent / 30 days after the trial, never in the
report JSON, and seen only by the owner / manager."""

import io
import sqlite3
from datetime import datetime, timedelta

import pytest
from PIL import Image

from app.services import camera_eyes as ce
from app.services import camera_trial as ct
from app.services.camera_eyes import CameraEyes
from app.services.camera_trial import CameraTrial, TrialError
from app.services.pos_store import PosStore
from app.services.shop_cameras import ShopCameras

OWNER, MANAGER, CASHIER = "owner-1", "9300004001", "9300004003"


def _jpeg(seed=0, w=640, h=480, q=85):
    img = Image.new("RGB", (w, h), (20, 20, 20))
    px = img.load()
    for x in range(w):
        for y in range(h):
            v = ((x * (3 + seed)) // 7 + (y * 5) // 11) % 256
            px[x, y] = (v, (v * 2 + seed * 40) % 256, 255 - v)
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=q)
    return buf.getvalue()


def _small(data, w=320):
    img = Image.open(io.BytesIO(data))
    img = img.resize((w, int(img.height * w / img.width)))
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=70)
    return buf.getvalue()


PIC = _jpeg()
OTHER = _jpeg(seed=5)


def _setup(tmp_path, monkeypatch, template="kirana"):
    db = str(tmp_path / "t.db")
    store = PosStore(db)
    biz = store.create_business(OWNER, {"name": "Lakshmi Kirana", "state_code": "37", "template": template})["id"]
    store.set_member(biz, OWNER, MANAGER, "manager")
    store.set_member(biz, OWNER, CASHIER, "cashier")
    clock = {"now": datetime(2026, 12, 18, 10, 0, tzinfo=ct.IST)}
    monkeypatch.setattr(ct, "_now", lambda: clock["now"])
    monkeypatch.setattr(ce, "_now", lambda: clock["now"])
    ShopCameras(db, store)
    trial = CameraTrial(db, store)
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO shop_cameras (business_id, cam_no, name, role) VALUES (?, 1, 'Door', 'door')", (biz,))
        conn.execute("INSERT INTO shop_cameras (business_id, cam_no, name, role) VALUES (?, 2, 'Till', 'counter')",
                     (biz,))
    trial.consent(biz, OWNER, ct.CONSENT_VERSION, pictures=True)
    clock["now"] += timedelta(minutes=1)
    eyes = CameraEyes(db, store)
    secret = eyes.register_device(biz, OWNER)["secret"]
    eyes.relay_put(biz, OWNER, secret, "abc.def")
    trial.tick(None)
    return trial, biz, db, clock


@pytest.fixture()
def shop(tmp_path, monkeypatch):
    return _setup(tmp_path, monkeypatch)


def _read(db, biz, clock, cam=1, people=0, racks="{}", staffed=None):
    at = clock["now"]
    with sqlite3.connect(db) as conn:
        conn.execute("INSERT INTO shop_camera_reads (business_id, cam_no, at, day, hour, people, racks, counter_staffed)"
                     " VALUES (?, ?, ?, ?, ?, ?, ?, ?)", (biz, cam, at.isoformat(), at.date().isoformat(), at.hour,
                                                          people, racks, staffed))


def _ask(trial, biz, clock, db, cam=1, people=3, trigger="timer", user=OWNER, **kw):
    clock["now"] += timedelta(minutes=15)
    _read(db, biz, clock, cam=cam, people=people, **kw)
    return trial.moment_ask(biz, user, cam, trigger, PIC)


def test_the_state_is_watching(shop):
    trial, biz, _, _ = shop
    assert trial.state(biz, OWNER)["state"] == "watching"


def test_only_timer_or_motion_and_never_a_counter_camera(shop):
    trial, biz, db, clock = shop
    assert _ask(trial, biz, clock, db, trigger="manual") is None
    assert _ask(trial, biz, clock, db, cam=2, people=5) is None, "counter camera never sends a picture"
    tok = _ask(trial, biz, clock, db, people=4, trigger="motion")
    assert tok and tok["reason"] == "peak" and len(tok["token"]) == 32


def test_kits_without_pictures(tmp_path, monkeypatch):
    for template in ("salon", "clothing", "pharmacy", "general", "jewellery"):
        sub = tmp_path / template
        sub.mkdir()
        trial, biz, db, clock = _setup(sub, monkeypatch, template)
        assert trial.moment_allowed(biz) == "kind"
        assert _ask(trial, biz, clock, db, people=6) is None


def test_an_older_card_never_gets_pictures(shop):
    trial, biz, db, clock = shop
    trial.answer(biz, OWNER, "stop")
    clock["now"] += timedelta(minutes=5)
    trial.consent(biz, OWNER, ct.CONSENT_VERSION)
    assert _ask(trial, biz, clock, db, people=6) is None


def test_upload_checks_token_user_and_picture(shop):
    trial, biz, db, clock = shop
    tok = _ask(trial, biz, clock, db, people=3)
    with pytest.raises(TrialError) as err:
        trial.moment_put(biz, OWNER, tok["token"], b"not a jpeg")
    assert err.value.code == "picture"
    with pytest.raises(TrialError) as err:
        trial.moment_put(biz, MANAGER, tok["token"], _small(PIC))
    assert err.value.code == "token", "another user cannot use the token"
    tok = _ask(trial, biz, clock, db, people=5)
    with pytest.raises(TrialError) as err:
        trial.moment_put(biz, OWNER, tok["token"], _small(OTHER))
    assert err.value.code == "picture", "a different picture than the one read"
    tok = _ask(trial, biz, clock, db, people=7)
    out = trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
    assert out["ok"] and not out["replaced"]
    with pytest.raises(TrialError) as err:
        trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
    assert err.value.code == "token", "a token is used once"
    big = _jpeg(w=800, h=600, q=95)
    assert ct.clean_moment(big) is None, "bigger than 360 x 480 is refused"


def test_token_expires(shop):
    trial, biz, db, clock = shop
    tok = _ask(trial, biz, clock, db, people=3)
    clock["now"] += timedelta(minutes=ct.MOMENT_TOKEN_MIN + 1)
    with pytest.raises(TrialError) as err:
        trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
    assert err.value.code == "token"


def test_a_higher_peak_replaces_and_a_lower_one_is_not_asked(shop):
    trial, biz, db, clock = shop
    tok = _ask(trial, biz, clock, db, people=3)
    first = trial.moment_put(biz, OWNER, tok["token"], _small(PIC))["id"]
    assert _ask(trial, biz, clock, db, people=2) is None
    tok = _ask(trial, biz, clock, db, people=6)
    out = trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
    assert out == {"ok": True, "id": first, "replaced": True}
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT COUNT(*), MAX(people) FROM camera_trial_moments").fetchone() == (1, 6)


def test_rack_empty_and_counter_alone(shop):
    trial, biz, db, clock = shop
    _ask(trial, biz, clock, db, people=0, racks='{"Rice": "full"}')
    tok = _ask(trial, biz, clock, db, people=0, racks='{"Rice": "empty"}')
    assert tok["reason"] == "rack_empty"
    trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
    tok = _ask(trial, biz, clock, db, people=2, staffed=0)
    assert tok["reason"] == "counter_alone"
    assert _ask(trial, biz, clock, db, people=1, staffed=0) is None


def test_day_cap_and_total_cap(shop):
    trial, biz, db, clock = shop
    with sqlite3.connect(db) as conn:
        for cam in range(3, 10):
            conn.execute("INSERT INTO shop_cameras (business_id, cam_no, name, role) VALUES (?, ?, ?, 'floor')",
                         (biz, cam, f"Aisle {cam}"))
    cap = ct.day_cap(trial.state(biz, OWNER)["kit"]["days"])
    got = 0
    for cam in [1] + list(range(3, 10)):
        tok = _ask(trial, biz, clock, db, cam=cam, people=3)
        if tok:
            trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
            got += 1
    assert got == cap, "one IST day holds ceil(8 / days) pictures, one per camera per reason"
    assert ct.day_cap(1) == 8 and ct.day_cap(2) == 4 and ct.day_cap(3) == 3


def test_report_lists_without_picture_data_and_boss_only(shop):
    trial, biz, db, clock = shop
    tok = _ask(trial, biz, clock, db, people=4)
    mid = trial.moment_put(biz, OWNER, tok["token"], _small(PIC))["id"]
    clock["now"] += timedelta(days=4)
    trial.tick(None)
    rep = trial.report(biz, OWNER)
    assert rep["moments_max"] == 8 and len(rep["moments"]) == 1
    row = rep["moments"][0]
    assert row["camera"] == "Door" and row["people"] == 4 and row["te"] and row["en"]
    assert "jpeg" not in str(rep) and "data" not in row
    assert rep["moments_delete_on"]
    pic = trial.moment_picture(biz, MANAGER, mid)
    assert pic["mime"] == "image/jpeg" and len(pic["data"]) > 100
    with pytest.raises(TrialError):
        trial.moment_picture(biz, CASHIER, mid)


def test_no_and_new_consent_wipe_and_sweep(shop):
    trial, biz, db, clock = shop
    tok = _ask(trial, biz, clock, db, people=4)
    trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
    assert _ask(trial, biz, clock, db, people=0, racks='{"X": "full"}') is None, "a full rack is no moment"
    assert _ask(trial, biz, clock, db, cam=1, people=9) is not None, "a waiting token is wiped too"
    trial.answer(biz, OWNER, "stop")
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT COUNT(*) FROM camera_trial_moments").fetchone()[0] == 0
        assert conn.execute("SELECT COUNT(*) FROM camera_trial_moment_tokens").fetchone()[0] == 0


def test_pictures_go_30_days_after_the_trial(shop):
    trial, biz, db, clock = shop
    tok = _ask(trial, biz, clock, db, people=4)
    trial.moment_put(biz, OWNER, tok["token"], _small(PIC))
    clock["now"] += timedelta(days=4)
    trial.tick(None)
    clock["now"] += timedelta(days=ct.MOMENT_KEEP_DAYS + 1)
    trial.tick(None)
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT COUNT(*) FROM camera_trial_moments").fetchone()[0] == 0


def test_fingerprint_survives_blur_and_resize():
    a = ct.picture_fp(PIC)
    assert ct.fp_distance(a, ct.picture_fp(_small(PIC))) <= ct.MOMENT_FP_DIST
    assert ct.fp_distance(a, ct.picture_fp(_small(OTHER))) > ct.MOMENT_FP_DIST
