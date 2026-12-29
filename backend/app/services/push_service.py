"""Background push notifications (Firebase Cloud Messaging HTTP v1).

Status: server side is complete; it sends ONLY when configured.
* ``FIREBASE_SERVICE_ACCOUNT_JSON`` (Railway variable) -- the Firebase
  service-account key JSON (project_id, client_email, private_key). Absent
  -> ``configured`` is False and nothing is sent (the app keeps its
  in-app / while-open silent notifications). Never faked as delivered.
* Devices register their FCM token via ``POST /api/me/push-token``.
* Every event is sent at most once per user (``push_sent`` keyed by the
  event), on the silent ``askodox_updates`` Android channel, with the
  in-app route to open when tapped.
"""
from __future__ import annotations

import base64
import json
import logging
import os
import sqlite3
import threading
import time
from contextlib import closing
from typing import Any

logger = logging.getLogger(__name__)

import httpx

TOKEN_URL = "https://oauth2.googleapis.com/token"
SCOPE = "https://www.googleapis.com/auth/firebase.messaging"


def _b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


class PushLater(Exception):
    """Google could not take it just now."""


class PushService:
    def __init__(self, database_path: str, *, service_account_json: str | None = None, client=None) -> None:
        self.database_path = database_path
        raw = service_account_json if service_account_json is not None else os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON", "")
        try:
            self._account = json.loads(raw) if raw.strip() else None
        except ValueError:
            self._account = None
        self.client = client or httpx.Client(timeout=10)
        self._access: tuple[str, float] | None = None
        self._lock = threading.Lock()
        with closing(sqlite3.connect(self.database_path)) as conn:
            conn.execute("CREATE TABLE IF NOT EXISTS push_tokens (token TEXT PRIMARY KEY, user_id TEXT NOT NULL, "
                         "platform TEXT, updated_at INTEGER NOT NULL)")
            conn.execute("CREATE INDEX IF NOT EXISTS idx_push_tokens_user ON push_tokens(user_id)")
            conn.execute("CREATE TABLE IF NOT EXISTS push_sent (user_id TEXT NOT NULL, event_key TEXT NOT NULL, "
                         "sent_at INTEGER NOT NULL, PRIMARY KEY(user_id, event_key))")
            conn.execute("CREATE TABLE IF NOT EXISTS push_prefs (user_id TEXT PRIMARY KEY, enabled INTEGER NOT NULL, "
                         "muted TEXT NOT NULL DEFAULT '[]', updated_at INTEGER NOT NULL)")
            conn.commit()

    @property
    def configured(self) -> bool:
        account = self._account or {}
        return all(account.get(k) for k in ("project_id", "client_email", "private_key"))

    # ---------------------------------------------------------- tokens --

    def register(self, user_id: str, token: str, platform: str = "android") -> None:
        with closing(sqlite3.connect(self.database_path)) as conn:
            conn.execute("INSERT OR REPLACE INTO push_tokens(token, user_id, platform, updated_at) VALUES(?,?,?,?)",
                         (token, user_id, platform[:20], int(time.time())))
            conn.commit()

    def unregister(self, user_id: str, token: str | None = None) -> None:
        with closing(sqlite3.connect(self.database_path)) as conn:
            if token:
                conn.execute("DELETE FROM push_tokens WHERE user_id=? AND token=?", (user_id, token))
            else:
                conn.execute("DELETE FROM push_tokens WHERE user_id=?", (user_id,))
            conn.commit()

    def tokens(self, user_id: str) -> list[str]:
        with closing(sqlite3.connect(self.database_path)) as conn:
            return [r[0] for r in conn.execute("SELECT token FROM push_tokens WHERE user_id=?", (user_id,))]

    def _person(self, user_id: str) -> str:
        """The account behind an id that was built from a number. "app-phone-<ten digits>" is not the account of somebody
        who signed in by Firebase ("app-phone-91..."): news about a repair, a booking, a delivery went to nobody
        (full audit 2026-12-28)."""
        if len(user_id) == 20 and user_id.startswith("app-phone-") and not self.tokens(user_id):
            from app.services.account_identity import account_of

            try:
                with closing(sqlite3.connect(self.database_path)) as conn:
                    return account_of(conn, user_id) or user_id
            except sqlite3.Error:
                pass
        return user_id

    # ----------------------------------------------------- preferences --

    KINDS = ("requests", "replies", "leads", "opportunities", "notices", "offers")

    def set_prefs(self, user_id: str, *, enabled: bool, muted: list[str]) -> dict[str, Any]:
        """The app's Notifications switches (same keys as the app), so the
        server never pushes what the user turned off."""
        clean = sorted({m for m in muted if m in self.KINDS})
        with closing(sqlite3.connect(self.database_path)) as conn:
            conn.execute("INSERT OR REPLACE INTO push_prefs(user_id, enabled, muted, updated_at) VALUES(?,?,?,?)",
                         (user_id, 1 if enabled else 0, json.dumps(clean), int(time.time())))
            conn.commit()
        return {"enabled": bool(enabled), "muted": clean}

    def prefs(self, user_id: str) -> dict[str, Any]:
        with closing(sqlite3.connect(self.database_path)) as conn:
            row = conn.execute("SELECT enabled, muted FROM push_prefs WHERE user_id=?", (user_id,)).fetchone()
        if not row:
            return {"enabled": True, "muted": []}
        try:
            muted = [m for m in json.loads(row[1] or "[]") if m in self.KINDS]
        except ValueError:
            muted = []
        return {"enabled": bool(row[0]), "muted": muted}

    @staticmethod
    def kind_of(event_key: str, route: str = "") -> str:
        """Which app switch an event belongs to."""
        key = event_key or ""
        if key.startswith("order:") and key.endswith(":request"):
            return "leads"  # a new request for me as a seller / provider
        if key.startswith("order:"):
            return "requests"  # my own request's progress
        if key.startswith("demand:"):
            return "opportunities"
        if key.startswith("counter_ask:"):
            return "counter"  # counter camera (owner 2026-12-18): turned off with the camera itself, not with notices
        if key.startswith("camera_alarm:"):
            return "alarms"  # camera eyes night guard (owner 2026-12-10): the "notices" switch never mutes it
        if key.startswith("notice:"):
            return "offers"  # a shop's / person's paid notification (owner 2026-11-24); the person can switch it off
        if key.startswith(("reply:", "message:")) or "/deals" in route:
            return "replies"
        return "notices"

    def allows(self, user_id: str, event_key: str, route: str = "") -> bool:
        prefs = self.prefs(user_id)
        return prefs["enabled"] and self.kind_of(event_key, route) not in prefs["muted"]

    # ------------------------------------------------------------ send --

    def _access_token(self) -> str | None:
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
        response = self.client.post(TOKEN_URL, data={
            "grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
            "assertion": f"{header}.{claims}.{_b64(signature)}",
        })
        if response.status_code != 200:
            return None
        data = response.json()
        with self._lock:
            self._access = (data["access_token"], time.time() + int(data.get("expires_in", 3600)))
        return self._access[0]

    def notify(self, user_id: str, *, title: str, body: str, route: str, event_key: str, must: bool = False) -> int:
        """Send one silent update to all of the user's devices, once per
        event. Returns the number of devices it was delivered to (0 when not
        configured, no device, already sent, or FCM refused). ``must`` = a reminder at a time the person named: it wakes a sleeping
        phone, and when Google cannot take it just now ``PushLater`` is raised and the caller asks again."""
        if not self.configured or not user_id:
            return 0
        user_id = self._person(user_id)
        if not self.allows(user_id, event_key, route):
            return 0  # the user switched this kind (or all) off in the app
        with closing(sqlite3.connect(self.database_path)) as conn:
            fresh = conn.execute("INSERT OR IGNORE INTO push_sent(user_id, event_key, sent_at) VALUES(?,?,?)",
                                 (user_id, event_key[:120], int(time.time()))).rowcount
            conn.commit()
        if not fresh:
            return 0  # the same event never notifies twice
        tokens = self.tokens(user_id)
        if not tokens:
            return 0
        if must:
            try:
                return self._to_phones(user_id, tokens, title, body, route, event_key, must=True)
            except Exception as error:  # noqa: BLE001 - nothing reached a phone: it may be sent again
                with closing(sqlite3.connect(self.database_path)) as conn:
                    conn.execute("DELETE FROM push_sent WHERE user_id = ? AND event_key = ?", (user_id, event_key[:120]))
                    conn.commit()
                raise PushLater(str(error)[:120]) from None
        return self._to_phones(user_id, tokens, title, body, route, event_key)

    def _to_phones(self, user_id: str, tokens: Any, title: str, body: str, route: str, event_key: str, must: bool = False) -> int:
        access = self._access_token()
        if not access:
            if must:
                raise PushLater("no access")
            return 0
        url = f"https://fcm.googleapis.com/v1/projects/{self._account['project_id']}/messages:send"
        sent, busy = 0, None
        for token in tokens:
            message = {"message": {
                "token": token,
                "notification": {"title": title[:80], "body": body[:180]},
                "data": {"route": route},
                "android": {"priority": "high" if must else "normal", "notification": {
                    "channel_id": "askodox_updates", "notification_priority": "PRIORITY_LOW", "tag": event_key[:60]}},
            }}
            try:
                response = self.client.post(url, json=message, headers={"Authorization": f"Bearer {access}"})
            except Exception as error:  # noqa: BLE001
                if not must:
                    raise
                busy = error
                continue
            if response.status_code == 200:
                sent += 1
            elif response.status_code in (400, 404) and "UNREGISTERED" in response.text:
                self.unregister(user_id, token)  # app uninstalled / token rotated
            elif response.status_code == 429 or response.status_code >= 500:
                busy = response.status_code
        if must and busy and not sent:
            raise PushLater(str(busy))
        return sent

    def send_data(self, user_id: str, *, data: dict[str, str], event_key: str, ttl_seconds: int = 120,
                  exclude_tokens: Any = ()) -> int:
        """One HIGH-priority, data-only message per device (no tray notification), e.g. a payment alert the
        phone must SPEAK even when ASKODOX is closed. Short TTL: a stale alert is dropped, never spoken late.
        Sent at most once per user + event; obeys the user's notification switches. ``exclude_tokens``: devices that
        must NOT get it (camera eyes: the shop's own camera phone never sounds the night alarm)."""
        if not self.configured or not user_id:
            return 0
        user_id = self._person(user_id)
        if not self.allows(user_id, event_key):
            return 0
        with closing(sqlite3.connect(self.database_path)) as conn:
            fresh = conn.execute("INSERT OR IGNORE INTO push_sent(user_id, event_key, sent_at) VALUES(?,?,?)",
                                 (user_id, ("data:" + event_key)[:120], int(time.time()))).rowcount
            conn.commit()
        if not fresh:
            return 0
        skip = {t for t in (exclude_tokens or ()) if t}
        tokens = [t for t in self.tokens(user_id) if t not in skip]
        access = self._access_token() if tokens else None
        if not access:
            return 0
        url = f"https://fcm.googleapis.com/v1/projects/{self._account['project_id']}/messages:send"
        sent = 0
        codes: list[int] = []
        payload = {k: str(v)[:500] for k, v in data.items()}
        payload.setdefault("sent_at", str(int(time.time() * 1000)))  # the phone stays silent on a late copy
        for token in tokens:
            message = {"message": {"token": token, "data": payload,
                                   "android": {"priority": "high", "ttl": f"{int(ttl_seconds)}s"}}}
            response = None
            for attempt in range(2):  # one retry on FCM's busy answers (429 / 5xx), never on a bad token
                try:
                    response = self.client.post(url, json=message, headers={"Authorization": f"Bearer {access}"})
                except Exception:
                    response = None
                if response is not None and response.status_code < 429:
                    break
                time.sleep(0.6)
            code = response.status_code if response is not None else 0
            codes.append(code)
            if code == 200:
                sent += 1
            elif response is not None and code in (400, 404) and "UNREGISTERED" in response.text:
                self.unregister(user_id, token)
        # Owner 2026-11-17 (a staff phone hears it one time, not the next): the delivery trail, no identities.
        logger.info("push.data key=%s user=..%s tokens=%d sent=%d codes=%s", event_key[:40], user_id[-4:], len(tokens),
                    sent, codes)
        # print: the app logger's INFO lines never reach Railway (a staff phone that shows the alert but stays silent
        # could not be traced, owner 2026-11-19). No identities beyond the last 4.
        print(f"ASKODOX PUSH DATA: key={event_key[:40]} user=..{user_id[-4:]} tokens={len(tokens)} sent={sent} codes={codes}",
              flush=True)
        return sent

    def send_data_async(self, user_id: str, **kwargs: Any) -> None:
        if not self.configured:
            return

        def run() -> None:
            try:
                self.send_data(user_id, **kwargs)
            except Exception:
                pass

        threading.Thread(target=run, daemon=True).start()

    def already_sent(self, user_id: str, event_key: str) -> bool:
        """This person was already sent this event (what goes on after a restart asks nobody twice)."""
        with closing(sqlite3.connect(self.database_path)) as conn:
            return conn.execute("SELECT 1 FROM push_sent WHERE user_id=? AND event_key=?",
                                (self._person(user_id), event_key[:120])).fetchone() is not None

    def notify_async(self, user_id: str, **kwargs: Any) -> None:
        """Fire and forget: a push never slows down or breaks the request."""
        if not self.configured:
            return

        def run() -> None:
            try:
                self.notify(user_id, **kwargs)
            except Exception:
                pass

        threading.Thread(target=run, daemon=True).start()


def push_service(container) -> PushService:
    service = getattr(container, "push_service", None)
    if service is None:
        service = PushService(container.settings.database_path)
        container.push_service = service
    return service
