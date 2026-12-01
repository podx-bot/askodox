"""Play Integrity in WATCH mode (owner 2026-12-01: "make the app hard to reverse engineer, do all").

The app asks the server for a one-time nonce, asks Google Play for an integrity token with it, and sends the token
back. The server asks Google to decode it and keeps a SHORT verdict: is this the genuine ASKODOX from Play
(``app``), a real untampered phone (``device``), installed / bought from Play (``licensing``). Nothing is blocked:
this only counts, so staff can see how many requests come from changed copies / emulators / bots before any rule
that stops them is switched on (that switch is a later owner decision).

Google needs: the Play Integrity API enabled on the Cloud project the Play app is linked to, and a service account
of that project (``PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON``, else ``FIREBASE_SERVICE_ACCOUNT_JSON``). Without them
every report is ``not_configured``. The token, the nonce and the raw answer are never stored or logged.
"""
from __future__ import annotations

import base64
import json
import os
import secrets
import sqlite3
import threading
import time
from contextlib import closing
from typing import Any, Dict, Optional

import httpx

PACKAGE = "com.askodox.askodox"
SCOPE = "https://www.googleapis.com/auth/playintegrity"
TOKEN_URL = "https://oauth2.googleapis.com/token"
DECODE_URL = "https://playintegrity.googleapis.com/v1/{package}:decodeIntegrityToken"
NONCE_SECONDS = 600
KEEP_DAYS = 90

SCHEMA = """
CREATE TABLE IF NOT EXISTS app_integrity_nonces (nonce TEXT PRIMARY KEY, issued_at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS app_integrity_reports (
  id INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER NOT NULL, user_id TEXT NOT NULL DEFAULT '',
  outcome TEXT NOT NULL, app TEXT NOT NULL DEFAULT '', device TEXT NOT NULL DEFAULT '',
  licensing TEXT NOT NULL DEFAULT '', build TEXT NOT NULL DEFAULT '', reason TEXT NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS idx_app_integrity_at ON app_integrity_reports(at);
"""


def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def summarize(payload: Dict[str, Any], *, nonce_ok: bool) -> Dict[str, str]:
    """Google's decoded answer -> ok / suspect / unknown + the three short verdicts."""
    app = str(((payload.get("appIntegrity") or {}).get("appRecognitionVerdict")) or "UNEVALUATED")
    package = str((payload.get("appIntegrity") or {}).get("packageName") or "")
    labels = list(((payload.get("deviceIntegrity") or {}).get("deviceRecognitionVerdict")) or [])
    device = "strong" if "MEETS_STRONG_INTEGRITY" in labels else "device" if "MEETS_DEVICE_INTEGRITY" in labels \
        else "basic" if "MEETS_BASIC_INTEGRITY" in labels else "none"
    licensing = str(((payload.get("accountDetails") or {}).get("appLicensingVerdict")) or "UNEVALUATED")
    reasons = []
    if not nonce_ok:
        reasons.append("nonce")
    if package and package != PACKAGE:
        reasons.append("package")
    if app == "UNRECOGNIZED_VERSION":
        reasons.append("changed_app")
    if device == "none":
        reasons.append("device")
    if reasons:
        outcome = "suspect"
    elif app == "PLAY_RECOGNIZED":
        outcome = "ok"
    else:
        outcome = "unknown"
    return {"outcome": outcome, "app": app, "device": device, "licensing": licensing, "reason": ",".join(reasons)}


class AppIntegrity:
    def __init__(self, db_path: str, client: Optional[httpx.Client] = None) -> None:
        self.db_path = db_path
        self.client = client or httpx.Client(timeout=10)
        self._lock = threading.Lock()
        self._access: Optional[tuple] = None
        raw = os.getenv("PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON") or os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON") or ""
        try:
            self._account = json.loads(raw) if raw.strip() else None
        except ValueError:
            self._account = None
        with closing(self._db()) as conn:
            conn.executescript(SCHEMA)
            conn.commit()

    @property
    def configured(self) -> bool:
        return bool(self._account and self._account.get("client_email") and self._account.get("private_key"))

    def _db(self) -> sqlite3.Connection:
        return sqlite3.connect(self.db_path, timeout=5)

    # -------------------------------------------------------------- nonce --
    def nonce(self) -> str:
        value = _b64(secrets.token_bytes(24))
        now = int(time.time())
        with closing(self._db()) as conn:
            conn.execute("DELETE FROM app_integrity_nonces WHERE issued_at < ?", (now - NONCE_SECONDS,))
            conn.execute("INSERT INTO app_integrity_nonces(nonce, issued_at) VALUES(?,?)", (value, now))
            conn.commit()
        return value

    def _take_nonce(self, value: str) -> bool:
        if not value:
            return False
        with closing(self._db()) as conn:
            row = conn.execute("SELECT issued_at FROM app_integrity_nonces WHERE nonce = ?", (value,)).fetchone()
            conn.execute("DELETE FROM app_integrity_nonces WHERE nonce = ?", (value,))
            conn.commit()
        return bool(row) and int(row[0]) >= int(time.time()) - NONCE_SECONDS

    # ------------------------------------------------------------- google --
    def _access_token(self) -> Optional[str]:
        with self._lock:
            if self._access and self._access[1] > time.time() + 60:
                return self._access[0]
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import padding

        account = self._account or {}
        now = int(time.time())
        header = _b64(json.dumps({"alg": "RS256", "typ": "JWT"}).encode())
        claims = _b64(json.dumps({"iss": account["client_email"], "scope": SCOPE, "aud": TOKEN_URL,
                                  "iat": now, "exp": now + 3600}).encode())
        key = serialization.load_pem_private_key(account["private_key"].encode(), password=None)
        signature = key.sign(f"{header}.{claims}".encode(), padding.PKCS1v15(), hashes.SHA256())
        response = self.client.post(TOKEN_URL, data={"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                                                     "assertion": f"{header}.{claims}.{_b64(signature)}"})
        if response.status_code != 200:
            return None
        data = response.json()
        with self._lock:
            self._access = (data["access_token"], time.time() + int(data.get("expires_in", 3600)))
        return self._access[0]

    def _decode(self, token: str) -> tuple:
        access = self._access_token()
        if not access:
            return None, "auth_failed"
        response = self.client.post(DECODE_URL.format(package=PACKAGE), json={"integrity_token": token},
                                    headers={"Authorization": f"Bearer {access}"})
        if response.status_code != 200:
            return None, f"google_{response.status_code}"
        return (response.json() or {}).get("tokenPayloadExternal") or {}, ""

    # ------------------------------------------------------------- report --
    def report(self, *, token: str, nonce: str, user_id: str = "", build: str = "", error: str = "") -> Dict[str, str]:
        """Never raises, never blocks anything: returns the short verdict that was kept."""
        nonce_ok = self._take_nonce(nonce)
        if error or not token:
            out = {"outcome": "no_token", "app": "", "device": "", "licensing": "", "reason": (error or "empty")[:60]}
        elif not self.configured:
            out = {"outcome": "not_configured", "app": "", "device": "", "licensing": "", "reason": ""}
        else:
            try:
                payload, why = self._decode(token)
            except (httpx.HTTPError, ValueError, KeyError):
                payload, why = None, "google_unreachable"
            if payload is None:
                out = {"outcome": "not_checked", "app": "", "device": "", "licensing": "", "reason": why}
            else:
                returned = str((payload.get("requestDetails") or {}).get("nonce") or "")
                out = summarize(payload, nonce_ok=nonce_ok and returned.rstrip("=") == nonce.rstrip("="))
        now = int(time.time())
        with closing(self._db()) as conn:
            conn.execute("DELETE FROM app_integrity_reports WHERE at < ?", (now - KEEP_DAYS * 86400,))
            conn.execute("INSERT INTO app_integrity_reports(at,user_id,outcome,app,device,licensing,build,reason) "
                         "VALUES(?,?,?,?,?,?,?,?)", (now, user_id[:80], out["outcome"], out["app"], out["device"],
                                                     out["licensing"], build[:20], out["reason"]))
            conn.commit()
        print(f"ASKODOX INTEGRITY outcome={out['outcome']} app={out['app']} device={out['device']} "
              f"licensing={out['licensing']} reason={out['reason']} build={build[:20]} signed_in={bool(user_id)}",
              flush=True)
        return out

    def summary(self, days: int = 7) -> Dict[str, Any]:
        since = int(time.time()) - max(1, min(int(days), KEEP_DAYS)) * 86400
        with closing(self._db()) as conn:
            rows = conn.execute("SELECT outcome, reason, COUNT(*), COUNT(DISTINCT user_id) FROM app_integrity_reports "
                                "WHERE at >= ? GROUP BY outcome, reason ORDER BY 3 DESC", (since,)).fetchall()
        total = sum(r[2] for r in rows)
        return {"days": days, "configured": self.configured, "mode": "watch", "total": total,
                "rows": [{"outcome": r[0], "reason": r[1], "reports": r[2], "people": r[3]} for r in rows]}


def app_integrity(container) -> AppIntegrity:
    service = getattr(container, "app_integrity", None)
    if service is None:
        service = AppIntegrity(container.settings.database_path)
        container.app_integrity = service
    return service
