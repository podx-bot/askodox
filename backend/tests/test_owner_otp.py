"""Owner key + phone code (owner 2026-12-01): off by default; when on, the key alone opens nothing."""
import dataclasses
import uuid

import pytest
from fastapi.testclient import TestClient

from app.services import owner_otp

KEY = "owner-otp-key-" + uuid.uuid4().hex[:8]
HDR = {"X-ASKODOX-Admin-Key": KEY}


@pytest.fixture()
def cc(monkeypatch, tmp_path):
    monkeypatch.setenv("DATABASE_PATH", str(tmp_path / "o.db"))
    from server import app, container

    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY))
    owner_otp.reset_for_tests()
    sent = []
    from app.services import otp_delivery

    monkeypatch.setattr(otp_delivery, "deliver",
                        lambda c, mobile, text, **k: sent.append((mobile, text)) or {"success": True, "channel": "sms",
                                                                                      "attempts": []})
    from app.services import rate_limit

    for name in ("_hits",):
        getattr(rate_limit, name).clear() if hasattr(rate_limit, name) else None
    pushed = []

    class _Push:
        def notify(self, user, **k):
            pushed.append((user, k))
            return 0

    from app.services import push_service as ps

    monkeypatch.setattr(ps, "push_service", lambda c: _Push())
    yield TestClient(app), sent


def test_off_by_default_key_alone_works(cc, monkeypatch):
    client, _ = cc
    monkeypatch.delenv("ASKODOX_OWNER_KEY_NEEDS_OTP", raising=False)
    assert client.get("/admin/cc/me", headers=HDR).status_code == 200
    assert client.post("/admin/cc/owner-otp/start", headers=HDR).json() == {"needed": False}


def test_switch_needs_phone_too(monkeypatch):
    monkeypatch.setenv("ASKODOX_OWNER_KEY_NEEDS_OTP", "yes")
    monkeypatch.delenv("ASKODOX_OWNER_PHONE", raising=False)
    assert not owner_otp.required(), "no phone set = never locks the owner out"


def test_on_key_alone_refused_code_gives_session(cc, monkeypatch):
    client, sent = cc
    monkeypatch.setenv("ASKODOX_OWNER_KEY_NEEDS_OTP", "yes")
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "9876500001")
    got = client.get("/admin/cc/me", headers=HDR)
    assert got.status_code == 401 and got.json()["detail"] == "owner_otp_required"
    start = client.post("/admin/cc/owner-otp/start", headers=HDR).json()
    assert start["needed"] and start["sent_to"].endswith("0001")
    code = sent[-1][1].split("code: ")[1][:6]
    assert sent[-1][0] == "+919876500001"
    bad = client.post("/admin/cc/owner-otp/verify", headers=HDR, json={"code": "000000" if code != "000000" else "111111"})
    assert bad.status_code == 401
    ok = client.post("/admin/cc/owner-otp/verify", headers=HDR, json={"code": code}).json()
    me = client.get("/admin/cc/me", headers={"X-ASKODOX-Staff-Session": ok["session"]})
    assert me.status_code == 200 and me.json()["role"] == "super_admin"
    again = client.post("/admin/cc/owner-otp/verify", headers=HDR, json={"code": code})
    assert again.status_code == 401, "a code is used once"
    assert client.post("/admin/cc/owner-otp/start", headers={"X-ASKODOX-Admin-Key": "wrong"}).status_code == 401


def test_code_expires_and_locks():
    owner_otp.reset_for_tests()
    code = owner_otp.start("k", now=1000)
    assert owner_otp.check("k", code, now=1000 + owner_otp.CODE_SECONDS + 1) == "expired"
    code = owner_otp.start("k", now=1000)
    for _ in range(owner_otp.MAX_TRIES):
        assert owner_otp.check("k", "x", now=1001) == "wrong"
    assert owner_otp.check("k", code, now=1001) == "locked"


def test_code_goes_to_owner_app_when_no_sms(monkeypatch, tmp_path):
    monkeypatch.setenv("DATABASE_PATH", str(tmp_path / "p.db"))
    from server import app, container

    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=KEY))
    monkeypatch.setenv("ASKODOX_OWNER_KEY_NEEDS_OTP", "yes")
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "9876500002")
    owner_otp.reset_for_tests()
    from app.services import otp_delivery, push_service as ps

    monkeypatch.setattr(otp_delivery, "deliver", lambda *a, **k: {"success": False, "attempts": []})
    pushed = []

    class _Push:
        def notify(self, user, **k):
            pushed.append((user, k))
            return 1

    monkeypatch.setattr(ps, "push_service", lambda c: _Push())
    client = TestClient(app)
    got = client.post("/admin/cc/owner-otp/start", headers=HDR).json()
    assert got["channel"] == "app" and pushed[0][0] == "app-phone-9876500002"
    code = pushed[0][1]["body"][:6]
    ok = client.post("/admin/cc/owner-otp/verify", headers=HDR, json={"code": code})
    assert ok.status_code == 200 and ok.json()["session"].startswith("sts.0.")
    monkeypatch.setattr(ps, "push_service", lambda c: type("P", (), {"notify": lambda self, u, **k: 0})())
    assert client.post("/admin/cc/owner-otp/start", headers=HDR).status_code in (429, 502)


def test_code_survives_restart_and_wrong_code_never_locks_the_key(tmp_path):
    owner_otp.reset_for_tests()
    owner_otp.use_database(str(tmp_path / "otp.db"))
    code = owner_otp.start("k", now=1000)
    owner_otp._pending.clear()  # a redeploy wipes memory; the code is in the database
    assert owner_otp.check("k", code, now=1000 + 540) == "ok"  # 9 minutes later still fine (10-minute code)
    owner_otp.reset_for_tests()


def test_wrong_codes_do_not_feed_the_owner_key_lockout(cc, monkeypatch):
    client, sent = cc
    monkeypatch.setenv("ASKODOX_OWNER_KEY_NEEDS_OTP", "yes")
    monkeypatch.setenv("ASKODOX_OWNER_PHONE", "9876500003")
    client.post("/admin/cc/owner-otp/start", headers=HDR)
    for _ in range(8):
        assert client.post("/admin/cc/owner-otp/verify", headers=HDR, json={"code": "000000"}).status_code == 401
    # the key is still accepted (asks for the code, never "too many failed sign-in attempts")
    me = client.get("/admin/cc/me", headers=HDR)
    assert me.status_code == 401 and me.json()["detail"] == "owner_otp_required"
