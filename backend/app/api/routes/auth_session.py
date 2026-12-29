"""The signed-in session on THIS phone: check it, sign it out, test a push.

* ``GET  /api/me/session``  -- is the stored session still valid? (401 when
  expired / signed out / revoked). The app checks this on every start so it
  never shows an authenticated profile without a valid identity.
* ``POST /api/me/logout``   -- signs out THIS session only: the token stops
  working everywhere (``session_logouts``), this phone's push token is
  unlinked. Nothing else is touched: profile, listings, orders, roles and
  business data stay on the server for the next sign-in.
* ``POST /api/me/session/renew`` -- a NEW session token, silently (owner 2026-12-07: 401s on the payment-alerts
  heartbeat / order desk when a token ran out). Either the current token is still valid (sliding renewal, the
  app does it when the token is older than a week), or -- after a 401 -- the app sends the Firebase ID token of
  the phone's own Firebase sign-in (Google SMS proved this number). The Firebase way never creates or brings back
  an account: a number with no account link, or an account deleted / test-reset / blocked AFTER that Firebase
  sign-in, gets 401 ``sign_in_again`` (number -> OTP on the phone).
* ``POST /api/me/push-test`` -- one test notification to the caller's OWN
  registered devices only (never anybody else, never a campaign), at most
  three per ten minutes, obeying their notification switches.
"""
from __future__ import annotations

import sqlite3
import threading
import time
from contextlib import closing

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services.session_tokens import DEFAULT_TTL_SECONDS, issue_token, token_issued_at

router = APIRouter(prefix="/api/me", tags=["session"])

_PUSH_TEST_WINDOW = 600
_PUSH_TEST_MAX = 3
_push_tests: dict[str, list[float]] = {}
_push_lock = threading.Lock()


def _ensure(conn) -> None:
    conn.execute("CREATE TABLE IF NOT EXISTS session_logouts (user_id TEXT NOT NULL, issued_at INTEGER NOT NULL, "
                 "logged_out_at INTEGER NOT NULL, PRIMARY KEY (user_id, issued_at))")


def logged_out(database_path: str, user_id: str, issued_at: int) -> bool:
    """Revocation hook: this exact session was signed out.

    Runs on EVERY signed request: the worker thread's own connection, table made only when missing (owner
    2026-12-10, speed fix 1 -- a new connection + CREATE per request queued the app-open burst)."""
    from app.database.reader import read_conn

    conn = read_conn(database_path)
    query = "SELECT 1 FROM session_logouts WHERE user_id=? AND issued_at=?"
    try:
        return conn.execute(query, (user_id, int(issued_at))).fetchone() is not None
    except sqlite3.OperationalError:
        _ensure(conn)
        return conn.execute(query, (user_id, int(issued_at))).fetchone() is not None


def _bearer(request: Request) -> str:
    header = request.headers.get("authorization") or ""
    return header[7:].strip() if header.lower().startswith("bearer ") else ""


@router.get("/session")
def session_status(request: Request) -> dict:
    user_id = _authenticated_app_user(request)
    container = request.app.state.container
    proven = token_issued_at(_bearer(request), container.settings.session_token_secret)
    issued_at = proven[1] if proven else int(time.time())
    from app.api.routes.onboarding_auth import _profile_summary

    return {"valid": True, "app_user_id": user_id, "issued_at": issued_at,
            "expires_at": issued_at + DEFAULT_TTL_SECONDS, "profile": _profile_summary(container, user_id)}


SIGN_IN_AGAIN = {
    "code": "sign_in_again",
    "message": "Please sign in again with your number.",
    "message_te": "మీ నంబర్‌తో మళ్ళీ సైన్ ఇన్ అవ్వండి.",
}


class RenewRequest(BaseModel):
    id_token: str | None = Field(default=None, max_length=8192)


def _new_session(container, user_id: str, how: str) -> dict:
    token = issue_token(user_id, container.settings.session_token_secret)
    now = int(time.time())
    return {"token": token, "app_user_id": user_id, "issued_at": now, "expires_at": now + DEFAULT_TTL_SECONDS,
            "how": how}


@router.post("/session/renew")
def renew_session(payload: RenewRequest, request: Request) -> dict:
    from app.services import rate_limit

    rate_limit.check(request, "session_renew", limit=20, window_seconds=600)
    container = request.app.state.container
    proven = token_issued_at(_bearer(request), container.settings.session_token_secret)
    if proven is not None:
        return _new_session(container, proven[0], "session")
    if not (payload.id_token or "").strip():
        raise HTTPException(status_code=401, detail=dict(SIGN_IN_AGAIN))
    from app.services import account_identity, firebase_id_token

    project = firebase_id_token.project_id()
    if not project:
        raise HTTPException(status_code=503, detail="Sign-in could not be checked right now.")
    try:
        claims = firebase_id_token.verify(payload.id_token, project)
    except firebase_id_token.InvalidIdToken:
        raise HTTPException(status_code=401, detail=dict(SIGN_IN_AGAIN)) from None
    except Exception:
        raise HTTPException(status_code=503, detail="Sign-in could not be checked right now.") from None
    database = container.settings.database_path
    user_id = None if account_identity.foreign_lookalike(claims["phone_number"]) else \
        account_identity.existing(database, claims["phone_number"])
    if not user_id:
        raise HTTPException(status_code=401, detail=dict(SIGN_IN_AGAIN))
    from app.api.routes.account_privacy import deleted_before
    from app.api.routes.platform import is_blocked_user

    if deleted_before(database, user_id, int(claims.get("auth_time") or 0)) or is_blocked_user(container, user_id):
        raise HTTPException(status_code=401, detail=dict(SIGN_IN_AGAIN))
    return _new_session(container, user_id, "firebase")


class LogoutRequest(BaseModel):
    push_token: str | None = Field(default=None, max_length=4096)


@router.post("/logout")
def logout(payload: LogoutRequest, request: Request) -> dict:
    """Always succeeds for the phone (an already-invalid session is simply
    reported); never deletes any account data."""
    container = request.app.state.container
    proven = token_issued_at(_bearer(request), container.settings.session_token_secret)
    if proven is None:
        return {"signed_out": True, "server_session": "already_invalid", "push_token_removed": False}
    user_id, issued_at = proven
    with closing(sqlite3.connect(container.settings.database_path)) as conn:
        _ensure(conn)
        conn.execute("INSERT OR IGNORE INTO session_logouts(user_id, issued_at, logged_out_at) VALUES(?,?,?)",
                     (user_id, issued_at, int(time.time())))
        conn.commit()
    removed = False
    token = (payload.push_token or "").strip()
    if token:
        from app.services.push_service import push_service

        push_service(container).unregister(user_id, token)
        removed = True
    return {"signed_out": True, "server_session": "revoked", "push_token_removed": removed}


@router.post("/push-test")
def push_test_to_my_devices(request: Request) -> dict:
    user_id = _authenticated_app_user(request)
    from app.api.routes.platform import platform

    service = platform(request.app.state.container).push()
    if not service.configured:
        return {"status": "NOT_CONFIGURED", "delivered": 0,
                "detail": "Push is not configured on the server (FIREBASE_SERVICE_ACCOUNT_JSON)."}
    if not service.tokens(user_id):
        return {"status": "NO_DEVICE_TOKENS", "delivered": 0,
                "detail": "This phone has not registered for push (needs an APK built with the Firebase values)."}
    now = time.time()
    with _push_lock:
        recent = [t for t in _push_tests.get(user_id, []) if now - t < _PUSH_TEST_WINDOW]
        if len(recent) >= _PUSH_TEST_MAX:
            raise HTTPException(status_code=429, detail="Too many test notifications. Try again in a few minutes.")
        _push_tests[user_id] = recent + [now]
    delivered = service.notify(user_id, title="ASKODOX test", body="Test notification to your own phone",
                               route="/updates", event_key=f"self-test:{int(now * 1000)}")
    return {"status": "SENT" if delivered else "NOT_DELIVERED", "delivered": delivered,
            "detail": "FCM accepted the message; check the phone." if delivered else
            "FCM did not accept it, or notifications are switched off in the app."}
