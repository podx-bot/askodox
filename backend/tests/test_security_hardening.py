"""Owner 2026-12-06 security check: limits cannot be dodged with a made-up address, the AI chat cannot be scripted
for free without end, and a server with no session secret never falls back to the public fixed one."""
from __future__ import annotations

from types import SimpleNamespace

import pytest
from fastapi import HTTPException

from app.services import rate_limit


def _req(headers: dict, host: str = "203.0.113.9") -> SimpleNamespace:
    return SimpleNamespace(headers={k.lower(): v for k, v in headers.items()}, client=SimpleNamespace(host=host))


def test_a_made_up_first_forwarded_address_is_not_the_client_key():
    # Railway's edge sets X-Real-IP itself; the caller only controls the start of X-Forwarded-For.
    assert rate_limit.client_key(_req({"x-real-ip": "198.51.100.7", "x-forwarded-for": "1.2.3.4"})) == "198.51.100.7"
    # No edge header: the last hop (added by our nearest proxy) counts, never the caller's first value.
    assert rate_limit.client_key(_req({"x-forwarded-for": "1.2.3.4, 198.51.100.8"})) == "198.51.100.8"
    assert rate_limit.client_key(_req({})) == "203.0.113.9"


def test_spoofing_forwarded_for_no_longer_escapes_a_limit():
    for i in range(3):
        rate_limit.check(_req({"x-real-ip": "198.51.100.7", "x-forwarded-for": f"10.9.9.{i}"}), "t_spoof", limit=3)
    with pytest.raises(HTTPException) as err:
        rate_limit.check(_req({"x-real-ip": "198.51.100.7", "x-forwarded-for": "10.9.9.99"}), "t_spoof", limit=3)
    assert err.value.status_code == 429


def test_visitor_address_from_our_website_proxy_needs_the_shared_key(monkeypatch):
    monkeypatch.setenv("ASKODOX_PROXY_KEY", "k" * 40)
    good = {"x-real-ip": "198.51.100.1", "x-askodox-proxy-key": "k" * 40, "x-askodox-client-ip": "192.0.2.44"}
    assert rate_limit.client_key(_req(good)) == "192.0.2.44"
    forged = {**good, "x-askodox-proxy-key": "wrong"}
    assert rate_limit.client_key(_req(forged)) == "198.51.100.1"
    monkeypatch.delenv("ASKODOX_PROXY_KEY")
    assert rate_limit.client_key(_req(good)) == "198.51.100.1"  # no key on the server: the header is ignored


def test_unsigned_chat_is_limited_per_address_and_for_everyone(monkeypatch):
    from app.api.routes import in_app_assistant

    monkeypatch.setenv("ASKODOX_CHAT_LIMIT_ANON_MINUTE", "2")
    monkeypatch.setenv("ASKODOX_CHAT_LIMIT_ANON_ALL_HOUR", "3")
    one = _req({"x-real-ip": "198.51.100.20"})
    in_app_assistant._chat_guard(one)
    in_app_assistant._chat_guard(one)
    with pytest.raises(HTTPException):
        in_app_assistant._chat_guard(one)  # same address, third in a minute
    in_app_assistant._chat_guard(_req({"x-real-ip": "198.51.100.21"}))
    with pytest.raises(HTTPException) as err:
        in_app_assistant._chat_guard(_req({"x-real-ip": "198.51.100.22"}))  # all unsigned callers together
    assert "sign in" in err.value.detail.lower()


def test_signed_in_chat_is_limited_per_person_not_per_address(monkeypatch):
    from app.api.routes import in_app_assistant, in_app_deal

    monkeypatch.setenv("ASKODOX_CHAT_LIMIT_USER_MINUTE", "2")
    monkeypatch.setattr(in_app_deal, "_authenticated_app_user", lambda request: "app-phone-9000000001")
    for ip in ("198.51.100.30", "198.51.100.31"):
        in_app_assistant._chat_guard(_req({"authorization": "Bearer x", "x-real-ip": ip}))
    with pytest.raises(HTTPException):
        in_app_assistant._chat_guard(_req({"authorization": "Bearer x", "x-real-ip": "198.51.100.32"}))


def test_a_server_without_a_session_secret_never_uses_the_public_fixed_one(monkeypatch):
    from app.core import settings

    monkeypatch.delenv("SESSION_TOKEN_SECRET", raising=False)
    monkeypatch.delenv("ADMIN_SEED_KEY", raising=False)
    monkeypatch.setenv("RAILWAY_ENVIRONMENT", "production")
    monkeypatch.setattr(settings, "_RANDOM_SESSION_SECRET", "")
    secret = settings._session_token_secret()
    assert "insecure" not in secret and len(secret) >= 64
    assert settings._session_token_secret() == secret  # the same for the whole process
    monkeypatch.setenv("ADMIN_SEED_KEY", "a-real-owner-key")
    assert settings._session_token_secret() != secret
