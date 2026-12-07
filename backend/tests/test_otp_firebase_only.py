"""Sign-in OTP = Firebase SMS only (owner 2026-12-07, production logs of that day).

* WhatsApp is never a code channel (an old ASKODOX_OTP_CHANNELS listing it is ignored); with no server SMS the
  answer is ONE clean "use_firebase" detail (English + Telugu), never a raw provider error.
* The owner's Command Center code never tries WhatsApp; no app device = a clean "open the app" reason.
* WhatsApp messages that reach the number are kept, but no automatic reply goes out (every reply failed with Meta
  133010); a dead sender stops calling Meta for a while.
* CI emulator traces ("e2e-..." builds) are logged apart from real people's "signin.trace".
* /api/me/session/renew: sliding renewal with a valid token; after a 401 a Firebase ID token renews ONLY an
  account that still exists and was not deleted / test-reset after that Firebase sign-in.
"""
import dataclasses
import logging
import sqlite3
import time
import uuid
from contextlib import closing

import pytest
from fastapi.testclient import TestClient

from app.services import firebase_id_token, otp_delivery


@pytest.fixture()
def env(monkeypatch, tmp_path):
    from server import app, container

    monkeypatch.setattr(container, "settings", dataclasses.replace(container.settings,
                                                                   database_path=str(tmp_path / "otp.db")))
    for attr in ("user_profile_repository", "push_service", "platform"):
        monkeypatch.setattr(container, attr, None, raising=False)
    for name in ("RAILWAY_ENVIRONMENT_NAME", "ASKODOX_ENV", "FIREBASE_PROJECT_ID", "ASKODOX_FIREBASE_PHONE_AUTH",
                 "ASKODOX_OTP_CHANNELS", "ASKODOX_WHATSAPP_AUTO_REPLY"):
        monkeypatch.delenv(name, raising=False)
    monkeypatch.setenv("ASKODOX_TEST_OTP_MODE", "yes")
    from app.api.routes import onboarding_auth
    from app.services import rate_limit

    onboarding_auth._otps.clear()
    for name in ("_hits", "_buckets"):
        if hasattr(rate_limit, name):
            getattr(rate_limit, name).clear()
    firebase_id_token.clear_cache()
    yield TestClient(app), monkeypatch, container


def _number():
    return "9" + str(uuid.uuid4().int)[:9]


class _Wa:
    def __init__(self):
        self.sent = []

    def is_configured(self):
        return True

    def send_text_message(self, mobile, text=None, **kwargs):
        self.sent.append(mobile)
        return {"success": True, "status": "SENT_TO_PROVIDER", "provider_message_id": "wamid.1"}


# ---------------------------------------------------------------- channels --

def test_channel_order_never_holds_whatsapp():
    assert otp_delivery.order({}) == ["sms"]
    assert otp_delivery.order({"ASKODOX_OTP_CHANNELS": "whatsapp_template,whatsapp,sms"}) == ["sms"]
    assert otp_delivery.order({"ASKODOX_OTP_CHANNELS": "whatsapp"}) == ["sms"]
    assert set(otp_delivery.RETIRED_CHANNELS).isdisjoint(otp_delivery.CHANNELS)


def test_send_without_a_server_sender_says_use_firebase_cleanly(env, caplog):
    client, mp, container = env
    mp.setenv("RAILWAY_ENVIRONMENT_NAME", "production")
    mp.setenv("ASKODOX_OTP_CHANNELS", "whatsapp_template,whatsapp,sms")
    wa = _Wa()
    mp.setattr(container, "whatsapp_service", wa, raising=False)
    caplog.set_level(logging.INFO, logger="uvicorn.error")
    r = client.post("/onboarding/otp/send", json={"mobile": "+91 " + _number()})
    assert r.status_code == 503
    detail = r.json()["detail"]
    assert detail["code"] == "use_firebase"
    assert "Google SMS" in detail["message"] and "Google SMS" in detail["message_te"]
    assert wa.sent == [], "WhatsApp is never tried"
    assert "whatsapp" not in caplog.text.lower()
    methods = client.get("/onboarding/methods").json()
    assert methods["server_channels"] == [] and "whatsapp" not in str(methods).lower()


# ------------------------------------------------------------- owner code --

def test_owner_code_never_tries_whatsapp_and_explains_a_missing_app(env, monkeypatch):
    client, mp, container = env
    key = "owner-key-" + uuid.uuid4().hex[:8]
    mp.setattr(container, "settings", dataclasses.replace(container.settings, admin_seed_key=key))
    mp.setenv("ASKODOX_OWNER_KEY_NEEDS_OTP", "yes")
    mp.setenv("ASKODOX_OWNER_PHONE", "9876500009")
    from app.services import owner_otp, push_service as ps

    owner_otp.reset_for_tests()
    wa = _Wa()
    mp.setattr(container, "whatsapp_service", wa, raising=False)
    mp.setattr(ps, "push_service", lambda c: type("P", (), {"notify": lambda self, u, **k: 0})())
    r = client.post("/admin/cc/owner-otp/start", headers={"X-ASKODOX-Admin-Key": key})
    assert r.status_code == 502 and r.json()["detail"] == "owner_otp_open_app"
    assert wa.sent == []
    from pathlib import Path

    console = Path(__file__).resolve().parents[1] / "app" / "api" / "routes" / "admin_console.py"
    assert "owner_otp_open_app:" in console.read_text()


# --------------------------------------------------------------- WhatsApp --

def _text_payload(message_id, sender="919000000001", text="hello"):
    return {"object": "whatsapp_business_account", "entry": [{"changes": [{"value": {"messages": [{
        "id": message_id, "from": sender, "type": "text", "text": {"body": text}}]}}]}]}


def test_whatsapp_messages_are_kept_without_an_auto_reply(env):
    client, mp, container = env
    wa = _Wa()
    mp.setattr(container, "whatsapp_service", wa, raising=False)
    kept = []

    class _Inbound:
        def exists(self, message_id):
            return message_id in kept

        def save(self, provider_message_id, sender_mobile, message_text):
            kept.append(provider_message_id)

    mp.setattr(container, "inbound_message_repository", _Inbound(), raising=False)
    from app.api.routes import webhook

    assert webhook.auto_reply_on({}) is False and webhook.auto_reply_on({"ASKODOX_WHATSAPP_AUTO_REPLY": "yes"})
    import asyncio

    class _Req:
        def __init__(self, payload):
            self._payload = payload
            self.app = type("A", (), {"state": type("S", (), {"container": container})()})()

        async def json(self):
            return self._payload

    out = asyncio.run(webhook.receive_webhook(_Req(_text_payload("wamid.keep-1"))))
    assert out == {"status": "received", "replies": [], "auto_reply": "off"}
    assert kept == ["wamid.keep-1"] and wa.sent == [], "kept, never answered"
    asyncio.run(webhook.receive_webhook(_Req(_text_payload("wamid.keep-1"))))
    assert kept == ["wamid.keep-1"], "a duplicate is kept once"


def test_a_dead_whatsapp_sender_stops_calling_meta():
    from app.whatsapp.whatsapp_service import WhatsAppService

    service = WhatsAppService("token", "phone-id", "v21.0", max_attempts=3, retry_delay_seconds=0)
    calls = []

    def _once(url, headers, payload):
        calls.append(payload)
        return {"success": False, "status": "PROVIDER_HTTP_ERROR", "http_status": 400, "retryable": False,
                "provider_response": {"error": {"message": "(#133010) Account not registered", "code": 133010}}}

    service._send_once = _once
    first = service.send_text_message("919000000001", "hi")
    assert first["success"] is False and len(calls) == 1
    again = service.send_text_message("919000000002", "hi")
    assert again["status"] == "SENDER_PAUSED" and again["meta_code"] == 133010 and len(calls) == 1
    assert service.paused() and not service.paused(now=time.time() + service.PAUSE_SECONDS + 1)
    service.close()


# ------------------------------------------------------------------ trace --

def test_ci_emulator_traces_are_logged_apart_from_real_people(env, caplog):
    client, _mp, _c = env
    caplog.set_level(logging.INFO, logger="uvicorn.error")
    lines = ["+6ms send_otp.tap valid=true path=firebase resend=false", "+7ms firebase.e2e_fake_send",
             "+387ms send_otp.code_sent path=firebase"]
    r = client.post("/onboarding/diagnostics/trace", json={
        "outcome": "failed", "stage": "verify_otp", "code": "invalid-verification-id", "app_version": "e2e-1",
        "lines": lines})
    assert r.status_code == 200 and r.json()["kept"] == 3, "event names with digits are kept"
    messages = [rec.getMessage() for rec in caplog.records]
    assert any(m.startswith("signin.e2e_trace ") and "firebase.e2e_fake_send" in m for m in messages)
    assert not any("signin.trace " in m for m in messages), "real people's sign-in log stays clean"
    client.post("/onboarding/diagnostics/trace", json={"outcome": "code_sent", "app_version": "1938",
                                                        "lines": lines[:1]})
    assert any("signin.trace outcome=code_sent" in rec.getMessage() for rec in caplog.records)


# ------------------------------------------------------------ session renew --

def _signed_in(client, mp, number):
    from app.api.routes import onboarding_auth

    mp.setenv("ASKODOX_TEST_OTP_MOBILES", number)
    onboarding_auth._otps.clear()
    assert client.post("/onboarding/otp/send", json={"mobile": number}).status_code == 200
    return client.post("/onboarding/otp/verify", json={"mobile": number, "otp": "123456"}).json()


def test_a_valid_session_is_renewed_silently(env):
    client, mp, _c = env
    me = _signed_in(client, mp, "91" + _number())
    r = client.post("/api/me/session/renew", headers={"Authorization": "Bearer " + me["token"]}, json={})
    assert r.status_code == 200 and r.json()["how"] == "session" and r.json()["app_user_id"] == me["app_user_id"]
    fresh = r.json()["token"]
    assert client.get("/api/me/session", headers={"Authorization": "Bearer " + fresh}).status_code == 200


def test_after_a_401_firebase_renews_only_a_living_account(env):
    client, mp, container = env
    number = "91" + _number()
    me = _signed_in(client, mp, number)
    mp.setenv("FIREBASE_PROJECT_ID", "askodox-test-project")
    signed_at = int(time.time()) - 600
    mp.setattr(firebase_id_token, "verify",
               lambda token, project, **k: {"uid": "u1", "phone_number": "+" + number, "auth_time": signed_at})
    bad = {"Authorization": "Bearer not-a-real-token"}
    assert client.post("/api/me/session/renew", headers=bad, json={}).json()["detail"]["code"] == "sign_in_again"
    ok = client.post("/api/me/session/renew", headers=bad, json={"id_token": "firebase-id-token"})
    assert ok.status_code == 200 and ok.json()["how"] == "firebase" and ok.json()["app_user_id"] == me["app_user_id"]
    # The account is deleted / test-reset AFTER that Firebase sign-in -> number -> OTP again, never silently back.
    from app.api.routes.account_privacy import _ensure

    with closing(sqlite3.connect(container.settings.database_path)) as conn:
        _ensure(conn)
        conn.execute("INSERT OR REPLACE INTO account_deletions(user_id, deleted_at) VALUES(?,?)",
                     (me["app_user_id"], int(time.time())))
        conn.commit()
    gone = client.post("/api/me/session/renew", headers=bad, json={"id_token": "firebase-id-token"})
    assert gone.status_code == 401 and gone.json()["detail"]["code"] == "sign_in_again"
    assert gone.json()["detail"]["message_te"]


def test_firebase_never_creates_an_account_through_renew(env):
    client, mp, container = env
    number = "91" + _number()
    mp.setenv("FIREBASE_PROJECT_ID", "askodox-test-project")
    mp.setattr(firebase_id_token, "verify",
               lambda token, project, **k: {"uid": "u2", "phone_number": "+" + number, "auth_time": int(time.time())})
    r = client.post("/api/me/session/renew", json={"id_token": "firebase-id-token"})
    assert r.status_code == 401 and r.json()["detail"]["code"] == "sign_in_again"
    from app.services import account_identity

    assert account_identity.existing(container.settings.database_path, number) is None
