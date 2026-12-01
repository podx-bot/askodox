"""Owner key + a code on the owner's phone (owner 2026-12-01, after the AI-hacker video: "a strong password is not
enough; two-factor login is where the AI stopped").

OFF until BOTH Railway variables are set (so nobody is ever locked out by a deploy):
  ASKODOX_OWNER_KEY_NEEDS_OTP=yes
  ASKODOX_OWNER_PHONE=<10-digit number>
When ON, the owner key alone opens nothing in the Command Center: the console sends the key to
/admin/cc/owner-otp/start (a 6-digit code goes to the ASKODOX app signed in with the owner's number as a push
notification -- the server has no working SMS / WhatsApp sender (deploy log 2026-12-01), app sign-in uses Firebase
SMS on the phone -- and by SMS / WhatsApp too when one is set up),
then /admin/cc/owner-otp/verify returns a 12-hour session (``sts.0....``, staff id 0 = the owner).
To undo (lost phone): remove ASKODOX_OWNER_KEY_NEEDS_OTP in Railway; the key works alone again.
"""
from __future__ import annotations

import hashlib
import hmac
import os
import re
import secrets
import threading
import time
from typing import Dict, Optional, Tuple

CODE_SECONDS = 300
MAX_TRIES = 5
OWNER_STAFF_ID = 0

_lock = threading.Lock()
_pending: Dict[str, Tuple[str, float, int]] = {}  # key fingerprint -> (code hash, expires, tries)


def owner_phone() -> str:
    digits = re.sub(r"\D", "", os.getenv("ASKODOX_OWNER_PHONE") or "")
    return digits[-10:] if len(digits) >= 10 else ""


def required() -> bool:
    return (os.getenv("ASKODOX_OWNER_KEY_NEEDS_OTP") or "").strip().lower() in ("1", "yes", "true", "on") \
        and bool(owner_phone())


def _fp(key: str) -> str:
    return hashlib.sha256(("owner-otp|" + key).encode()).hexdigest()


def _hash(code: str, key: str) -> str:
    return hmac.new(key.encode(), code.encode(), hashlib.sha256).hexdigest()


def start(key: str, *, now: Optional[float] = None) -> str:
    """A new 6-digit code for this key (the caller sends it). Replaces any earlier code."""
    code = f"{secrets.randbelow(1_000_000):06d}"
    with _lock:
        _pending[_fp(key)] = (_hash(code, key), (now or time.time()) + CODE_SECONDS, 0)
    return code


def check(key: str, code: str, *, now: Optional[float] = None) -> str:
    """'ok' | 'wrong' | 'expired' | 'locked' | 'none'. A good code is used once."""
    fp = _fp(key)
    typed = re.sub(r"\D", "", str(code or ""))
    with _lock:
        got = _pending.get(fp)
        if got is None:
            return "none"
        digest, expires, tries = got
        if (now or time.time()) > expires:
            _pending.pop(fp, None)
            return "expired"
        if tries >= MAX_TRIES:
            return "locked"
        if typed and hmac.compare_digest(digest, _hash(typed, key)):
            _pending.pop(fp, None)
            return "ok"
        _pending[fp] = (digest, expires, tries + 1)
        return "wrong"


def owner_app_user(db_path: str) -> str:
    """The app account signed in with the owner's number (read only; never creates one)."""
    import sqlite3
    from contextlib import closing

    from app.services.account_identity import phone_key

    phone = owner_phone()
    if not phone:
        return ""
    try:
        with closing(sqlite3.connect(db_path, timeout=5)) as conn:
            row = conn.execute("SELECT user_id FROM auth_accounts WHERE phone_key = ?", (phone_key(phone),)).fetchone()
    except sqlite3.Error:
        row = None
    return str(row[0]) if row else f"app-phone-{phone}"


def masked_phone() -> str:
    phone = owner_phone()
    return f"••••••{phone[-4:]}" if phone else ""


def reset_for_tests() -> None:
    with _lock:
        _pending.clear()
