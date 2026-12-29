"""Camera AI at home (owner 2026-12-11, docs/designs/camera-ai-modes/design_draft.md 3.6 + 7).

A spare phone watches a baby / an elder (baby cry, fall, scream, smoke alarm, glass) or a farm (herd not back, an
animal close to giving birth). Its alerts go to the
person's own other phones and to the phones they PAIRED: the watching phone shows a QR / 6-digit code (10 minutes),
the other phone joins with it, and the watching person says yes to each new listener (pending until yes). Either side
can remove a pairing. Alerts are fixed words per kind and language (never free text from the phone), capped (one per
kind every 3 minutes, 40 a day), and carry NO picture or sound. Codes are stored hashed.
"""
from __future__ import annotations

import hashlib
import hmac
import secrets
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from app.services import person_ref

IST = timezone(timedelta(hours=5, minutes=30))
CODE_MINUTES = 10
JOINS_A_CODE = 5            # listeners one code can add (each still needs the watcher's yes)
JOINS_AN_HOUR = 10          # join tries per person per hour (right or wrong)
LISTENERS_MAX = 10
KIND_GAP_MIN = 3
ALERTS_A_DAY = 40
ROUTE = "/me/camera-ai"

KINDS: Dict[str, Dict[str, str]] = {
    "baby_cry": {"te": "పాప ఏడుస్తోంది", "en": "The baby is crying", "hi": "बच्चा रो रहा है"},
    "fall": {"te": "ఎవరో పడిపోయినట్టు ఉంది, జవాబు రాలేదు", "en": "Someone may have fallen and did not answer",
             "hi": "लगता है कोई गिर गया है, जवाब नहीं आया"},
    "scream": {"te": "అరుపు వినిపించింది", "en": "A scream was heard", "hi": "चीख सुनाई दी"},
    "smoke_alarm": {"te": "పొగ / ఫైర్ అలారం మోగుతోంది", "en": "A smoke or fire alarm is ringing",
                    "hi": "धुआँ / फायर अलार्म बज रहा है"},
    "glass": {"te": "అద్దం పగిలిన శబ్దం", "en": "Glass breaking was heard", "hi": "काँच टूटने की आवाज़"},
    # Farm jobs on the same pairing (a phone at the shed, the owner's phone listens).
    "herd_missing": {"te": "పశువులు అన్నీ తిరిగి రాలేదు", "en": "Not all the animals are back",
                     "hi": "सारे पशु वापस नहीं आए"},
    "birth": {"te": "ఒక పశువు చాలా అశాంతిగా ఉంది, ఈనే సమయం కావచ్చు", "en": "An animal is very restless, it may be close to giving birth",
              "hi": "एक पशु बहुत बेचैन है, ब्याने का समय हो सकता है"},
}

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS camera_ai_codes (code_hash TEXT PRIMARY KEY, owner TEXT NOT NULL,"
    " expires_at TEXT NOT NULL, joins INTEGER NOT NULL DEFAULT 0)",
    "CREATE INDEX IF NOT EXISTS camera_ai_codes_owner ON camera_ai_codes (owner)",
    "CREATE TABLE IF NOT EXISTS camera_ai_links (owner TEXT NOT NULL, listener TEXT NOT NULL,"
    " state TEXT NOT NULL, created_at TEXT NOT NULL, PRIMARY KEY (owner, listener))",
    "CREATE INDEX IF NOT EXISTS camera_ai_links_listener ON camera_ai_links (listener)",
    "CREATE TABLE IF NOT EXISTS camera_ai_join_tries (user TEXT NOT NULL, at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS camera_ai_alerts (id TEXT PRIMARY KEY, owner TEXT NOT NULL, kind TEXT NOT NULL,"
    " at TEXT NOT NULL, day TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS camera_ai_alerts_owner ON camera_ai_alerts (owner, day)",
)


class CameraAiError(Exception):
    def __init__(self, status: int, code: str, message: str) -> None:
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> datetime:
    return datetime.now(IST)


def _iso(at: datetime) -> str:
    return at.astimezone(IST).isoformat(timespec="seconds")


def _hash(code: str) -> str:
    return hashlib.sha256(("askodox-camera-ai:" + code).encode()).hexdigest()


def _who(user: str) -> str:
    """How the other side is shown: never the whole id (a phone number), only its last 4."""
    tail = "".join(ch for ch in str(user) if ch.isalnum())[-4:]
    return f"…{tail}" if tail else "…"


def _code_from(raw: str) -> str:
    """The 6 digits from a typed code or a scanned QR ("askodox-ai:1:123456")."""
    text = str(raw or "").strip()
    if text.startswith("askodox-ai:1:"):
        text = text[len("askodox-ai:1:"):]
    digits = "".join(ch for ch in text if ch.isdigit())
    return digits if len(digits) == 6 else ""


class CameraAi:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with self._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    # ---------------------------------------------------------------------------------------------- pairing
    def pair_start(self, owner: str) -> Dict[str, Any]:
        """A new code for the watching phone (the old one stops working)."""
        code = f"{secrets.randbelow(1_000_000):06d}"
        now = _now()
        with self._connect() as conn:
            conn.execute("DELETE FROM camera_ai_codes WHERE owner = ? OR expires_at <= ?", (owner, _iso(now)))
            conn.execute("INSERT OR REPLACE INTO camera_ai_codes (code_hash, owner, expires_at, joins)"
                         " VALUES (?, ?, ?, 0)", (_hash(code), owner, _iso(now + timedelta(minutes=CODE_MINUTES))))
        return {"code": code, "qr": f"askodox-ai:1:{code}", "expires_in": CODE_MINUTES * 60}

    def pair_join(self, user: str, raw_code: str, push: Any = None) -> Dict[str, Any]:
        """The listening phone joins with the code / QR. Pending until the watching person says yes."""
        now = _now()
        with self._connect() as conn:
            conn.execute("DELETE FROM camera_ai_join_tries WHERE at <= ?", (_iso(now - timedelta(hours=1)),))
            tries = conn.execute("SELECT COUNT(*) FROM camera_ai_join_tries WHERE user = ?", (user,)).fetchone()[0]
            if tries >= JOINS_AN_HOUR:
                raise CameraAiError(429, "too_many", "Too many tries. Try again in an hour.")
            conn.execute("INSERT INTO camera_ai_join_tries (user, at) VALUES (?, ?)", (user, _iso(now)))
        # the try is kept even when the code is wrong (a refusal below rolls back only its own block)
        with self._connect() as conn:
            code = _code_from(raw_code)
            row = None
            if code:
                want = _hash(code)
                for r in conn.execute("SELECT * FROM camera_ai_codes WHERE expires_at > ?", (_iso(now),)).fetchall():
                    if hmac.compare_digest(r["code_hash"], want):
                        row = r
                        break
            if row is None:
                raise CameraAiError(404, "bad_code", "That code is wrong or has expired.")
            owner = row["owner"]
            if owner == user:
                raise CameraAiError(400, "own_phone", "Your own phones already get the alerts.")
            if row["joins"] >= JOINS_A_CODE:
                raise CameraAiError(410, "code_used", "This code was used too many times. Ask for a new one.")
            existing = conn.execute("SELECT state FROM camera_ai_links WHERE owner = ? AND listener = ?",
                                    (owner, user)).fetchone()
            if existing is None:
                count = conn.execute("SELECT COUNT(*) FROM camera_ai_links WHERE owner = ?", (owner,)).fetchone()[0]
                if count >= LISTENERS_MAX:
                    raise CameraAiError(409, "full", "This phone already has the most listeners.")
                conn.execute("INSERT INTO camera_ai_links (owner, listener, state, created_at) VALUES (?, ?, 'pending', ?)",
                             (owner, user, _iso(now)))
                conn.execute("UPDATE camera_ai_codes SET joins = joins + 1 WHERE code_hash = ?", (row["code_hash"],))
            state = existing["state"] if existing is not None else "pending"
        if state == "pending" and push is not None:
            try:
                push.notify_async(owner, title="కెమెరా AI", route=ROUTE,
                                  body=f"{_who(user)} అలర్ట్‌లు అడుగుతున్నారు, ఒప్పుకుంటారా? "
                                       f"{_who(user)} asks for your camera AI alerts. Allow?",
                                  event_key=f"camera_ai:join:{owner}:{user}")
            except Exception:
                pass
        return {"state": state, "who": _who(owner)}

    @staticmethod
    def _other(conn: Any, user: str, tag: str) -> str:
        """Who a tag of `links` stands for: one of this person's own pairings (the number is never sent)."""
        rows = conn.execute("SELECT listener AS who FROM camera_ai_links WHERE owner = ? UNION"
                            " SELECT owner FROM camera_ai_links WHERE listener = ?", (user, user)).fetchall()
        return person_ref.find(tag, [r["who"] for r in rows], "camera_ai")

    def links(self, user: str) -> Dict[str, Any]:
        """Who listens to my phone, and whose phones I listen to."""
        with self._connect() as conn:
            mine = conn.execute("SELECT listener, state, created_at FROM camera_ai_links WHERE owner = ?"
                                " ORDER BY created_at", (user,)).fetchall()
            theirs = conn.execute("SELECT owner, state, created_at FROM camera_ai_links WHERE listener = ?"
                                  " ORDER BY created_at", (user,)).fetchall()
        return {
            "listeners": [{"id": person_ref.ref(r["listener"], "camera_ai"), "who": _who(r["listener"]), "state": r["state"],
                           "since": r["created_at"]} for r in mine],
            "watching": [{"id": person_ref.ref(r["owner"], "camera_ai"), "who": _who(r["owner"]), "state": r["state"], "since": r["created_at"]}
                         for r in theirs],
        }

    def approve(self, owner: str, listener: str, yes: bool) -> Dict[str, Any]:
        """The watching person's yes / no to a listener."""
        with self._connect() as conn:
            listener = self._other(conn, owner, listener)
            row = conn.execute("SELECT state FROM camera_ai_links WHERE owner = ? AND listener = ?",
                               (owner, listener)).fetchone()
            if row is None:
                raise CameraAiError(404, "no_link", "No such listener.")
            if yes:
                conn.execute("UPDATE camera_ai_links SET state = 'on' WHERE owner = ? AND listener = ?",
                             (owner, listener))
                return {"state": "on"}
            conn.execute("DELETE FROM camera_ai_links WHERE owner = ? AND listener = ?", (owner, listener))
        return {"state": "removed"}

    def remove(self, user: str, other: str) -> Dict[str, Any]:
        """Either side ends a pairing."""
        with self._connect() as conn:
            other = self._other(conn, user, other)
            gone = conn.execute("DELETE FROM camera_ai_links WHERE (owner = ? AND listener = ?) OR"
                                " (owner = ? AND listener = ?)", (user, other, other, user)).rowcount
        return {"removed": gone}

    # ---------------------------------------------------------------------------------------------- alerts
    def alert(self, owner: str, kind: str, lang: str = "te", skip_token: str = "", push: Any = None) -> Dict[str, Any]:
        """One alert from the watching phone to the owner's other phones and the approved listeners."""
        if kind not in KINDS:
            raise CameraAiError(400, "kind", "Unknown alert kind.")
        now = _now()
        day = now.date().isoformat()
        with self._connect() as conn:
            conn.execute("DELETE FROM camera_ai_alerts WHERE day < ?", ((now - timedelta(days=30)).date().isoformat(),))
            if conn.execute("SELECT COUNT(*) FROM camera_ai_alerts WHERE owner = ? AND day = ?",
                            (owner, day)).fetchone()[0] >= ALERTS_A_DAY:
                return {"sent": 0, "reason": "day_cap"}
            if conn.execute("SELECT 1 FROM camera_ai_alerts WHERE owner = ? AND kind = ? AND at > ?",
                            (owner, kind, _iso(now - timedelta(minutes=KIND_GAP_MIN)))).fetchone():
                return {"sent": 0, "reason": "too_soon"}
            alert_id = uuid.uuid4().hex
            conn.execute("INSERT INTO camera_ai_alerts (id, owner, kind, at, day) VALUES (?, ?, ?, ?, ?)",
                         (alert_id, owner, kind, _iso(now), day))
            listeners = [r["listener"] for r in conn.execute(
                "SELECT listener FROM camera_ai_links WHERE owner = ? AND state = 'on'", (owner,)).fetchall()]
        words = KINDS[kind]
        line = words.get(lang) or words["en"]
        when = now.strftime("%I:%M %p").lstrip("0")
        sent = 0
        if push is not None:
            for user in [owner, *listeners]:
                text = f"{line}, {when}." if user == owner else f"{line} ({_who(owner)}), {when}."
                if lang != "en":
                    text += f" {words['en']}."
                try:
                    sent += int(push.send_data(user, data={"type": "alarm", "title": "ASKODOX కెమెరా AI", "text": text,
                                                           "route": ROUTE},
                                               event_key=f"camera_alarm:ai:{alert_id}", ttl_seconds=600,
                                               exclude_tokens=[skip_token] if (skip_token and user == owner) else [])
                                or 0)
                except Exception:
                    pass
        return {"sent": sent, "id": alert_id, "reason": "sent", "listeners": len(listeners)}

    def alerts(self, user: str, days: int = 7) -> Dict[str, Any]:
        """Recent alerts from my phone and from the phones I listen to (kind + time, nothing else)."""
        since = (_now() - timedelta(days=max(1, min(days, 30)))).date().isoformat()
        with self._connect() as conn:
            owners = [user] + [r["owner"] for r in conn.execute(
                "SELECT owner FROM camera_ai_links WHERE listener = ? AND state = 'on'", (user,)).fetchall()]
            marks = ",".join("?" * len(owners))
            rows = conn.execute(f"SELECT owner, kind, at FROM camera_ai_alerts WHERE owner IN ({marks}) AND day >= ?"
                                " ORDER BY at DESC LIMIT 100", (*owners, since)).fetchall()
        return {"alerts": [{"kind": r["kind"], "at": r["at"], "mine": r["owner"] == user,
                            "who": _who(r["owner"])} for r in rows]}


def service(container: Any) -> CameraAi:
    existing: Optional[CameraAi] = getattr(container, "camera_ai", None)
    if existing is None:
        existing = CameraAi(container.settings.database_path)
        try:
            container.camera_ai = existing
        except Exception:
            pass
    return existing


__all__: List[str] = ["CameraAi", "CameraAiError", "KINDS", "service"]
