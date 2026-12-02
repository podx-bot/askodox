"""ASKODOX internet calls (owner 2026-12-01, "Yes turn on"): one ASKODOX user calls another inside the app.

Voice goes phone-to-phone over WebRTC (audio only); this service only carries the call SETUP (offer / answer / ICE
candidates, read by short polls) and hands out the ICE servers: free public STUN always, plus a TURN relay when one
is configured (Cloudflare Realtime TURN keys, or any TURN url + username + credential). No voice ever passes through
or is kept on the ASKODOX server.

When the person called does not pick up (ring time over) or taps "ASKODOX answer", and their own call settings have
AI answering ON, the caller is moved to an AI ask link of the person called (ask_links.py): ASKODOX answers ONLY
from the note that person wrote ("busy till 6, orders on WhatsApp ..."), anything else goes back to them with a push.
Cost = AI Credits of the person called, exactly like an ask link. Calls between two people cost nothing on our side
except the TURN relay bandwidth when used.
"""
from __future__ import annotations

import json
import re
import secrets
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

RING_SECONDS = 30
MAX_CALL_SECONDS = 60 * 60
MAX_CALLS_PER_HOUR = 30
STUN = [{"urls": ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"]}]
STATES = ("ringing", "accepted", "ended", "declined", "missed", "ai")
# The person called picks ONE mode (owner 2026-12-02): "me" = it rings (and, with ai_answer on, ASKODOX Answer
# takes it when not picked up); "answer" = ASKODOX Answer picks up AT ONCE, nothing rings, no waiting.
MODES = ("me", "answer")
MIGRATIONS = [
    ("app_call_settings", "mode", "TEXT NOT NULL DEFAULT 'me'"),
    ("app_calls", "about_kind", "TEXT NOT NULL DEFAULT ''"),
    ("app_calls", "about_label", "TEXT NOT NULL DEFAULT ''"),
    ("app_calls", "about_facts", "TEXT NOT NULL DEFAULT ''"),
    ("app_calls", "business_id", "TEXT NOT NULL DEFAULT ''"),
]

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS app_calls (id TEXT PRIMARY KEY, caller TEXT NOT NULL, callee TEXT NOT NULL,"
    " state TEXT NOT NULL, created_at TEXT NOT NULL, answered_at TEXT NOT NULL DEFAULT '',"
    " ended_at TEXT NOT NULL DEFAULT '', offer TEXT NOT NULL DEFAULT '', answer TEXT NOT NULL DEFAULT '',"
    " ai_token TEXT NOT NULL DEFAULT '', end_reason TEXT NOT NULL DEFAULT '')",
    "CREATE INDEX IF NOT EXISTS idx_app_calls_callee ON app_calls(callee, state)",
    "CREATE INDEX IF NOT EXISTS idx_app_calls_caller ON app_calls(caller, created_at)",
    "CREATE TABLE IF NOT EXISTS app_call_ice (id INTEGER PRIMARY KEY AUTOINCREMENT, call_id TEXT NOT NULL,"
    " side TEXT NOT NULL, cand TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_app_call_ice ON app_call_ice(call_id)",
    "CREATE TABLE IF NOT EXISTS app_call_settings (user_id TEXT PRIMARY KEY, ai_answer INTEGER NOT NULL DEFAULT 0,"
    " ai_note TEXT NOT NULL DEFAULT '', label TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL)",
]


class CallError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> datetime:
    return datetime.now(timezone.utc)


def phone_key(raw: Any) -> str:
    digits = re.sub(r"\D", "", str(raw or ""))
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    if len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    return digits if re.fullmatch(r"[6-9]\d{9}", digits) else ""


def last4(user_id: str) -> str:
    digits = re.sub(r"\D", "", str(user_id or ""))
    return digits[-4:] if len(digits) >= 4 else ""


def ice_servers(env: Callable[[str], str], http_post: Optional[Callable[..., Any]] = None) -> List[Dict[str, Any]]:
    """[env(field) = commerce_finance.env_value(..., "call_turn", field)] STUN always; TURN from Cloudflare keys (short-lived credentials) or a fixed TURN url, when configured."""
    servers: List[Dict[str, Any]] = list(STUN)
    key_id, token = env("cf_key_id"), env("cf_api_token")
    if key_id and token and http_post is not None:
        try:
            response = http_post(
                f"https://rtc.live.cloudflare.com/v1/turn/keys/{key_id}/credentials/generate-ice-servers",
                headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
                json={"ttl": 3 * 3600}, timeout=5.0)
            if getattr(response, "status_code", 0) in (200, 201):
                got = (response.json() or {}).get("iceServers") or []
                for server in got if isinstance(got, list) else [got]:
                    if isinstance(server, dict) and server.get("urls"):
                        servers.append({k: server[k] for k in ("urls", "username", "credential") if k in server})
                return servers
        except Exception:
            pass
    urls = [u.strip() for u in env("urls").split(",") if u.strip()]
    if urls and env("username") and env("credential"):
        servers.append({"urls": urls, "username": env("username"),
                        "credential": env("credential")})
    return servers


def has_relay(servers: List[Dict[str, Any]]) -> bool:
    return any(str(u).startswith("turn") for s in servers for u in
               (s.get("urls") if isinstance(s.get("urls"), list) else [s.get("urls")]))


class AppCalls:
    def __init__(self, database_path: str, *,
                 notify: Optional[Callable[[str, str, str, str, str], None]] = None,
                 open_ai_link: Optional[Callable[[str, str, str, str], str]] = None,
                 ring: Optional[Callable[[str, str, str, str], None]] = None):
        self.database_path = database_path
        self.notify = notify or (lambda user, title, body, route, key: None)
        # (callee, call_id, title, body): a high-priority data push the phone turns into a FULL-SCREEN ring, even
        # with ASKODOX closed or the phone locked (owner 2026-12-02); falls back to a plain notification.
        self.ring = ring
        # (callee, callee_label, caller_label, note) -> ask link token (ask_links.AskLinks.create)
        self.open_ai_link = open_ai_link
        with closing(self._connect()) as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            for table, column, kind in MIGRATIONS:
                have = {r[1] for r in conn.execute(f"PRAGMA table_info({table})").fetchall()}
                if column not in have:
                    conn.execute(f"ALTER TABLE {table} ADD COLUMN {column} {kind}")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.database_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    # ------------------------------------------------------------------ settings
    def settings(self, user: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM app_call_settings WHERE user_id = ?", (user,)).fetchone()
        mode = (row["mode"] if row and row["mode"] in MODES else "me")
        # Owner 2026-12-02 ("30 sec kuda vadhu"): no waiting -- ASKODOX Answer answers ONLY in its own mode (at once);
        # "I pick up" rings and a call not picked up is a missed call, never a late AI answer.
        return {"ai_answer": mode == "answer", "ai_note": row["ai_note"] if row else "",
                "label": row["label"] if row else "", "mode": mode}

    def save_settings(self, user: str, *, ai_answer: bool, ai_note: str, label: str,
                      mode: Optional[str] = None) -> Dict[str, Any]:
        mode = mode if mode in MODES else self.settings(user)["mode"]
        note = re.sub(r"\s+", " ", str(ai_note or "")).strip()[:800]
        name = re.sub(r"\s+", " ", str(label or "")).strip()[:40]
        if re.search(r"https?://|www\.", note, re.I):
            raise CallError(400, "no_links", "Web links cannot be in the AI note.")
        with closing(self._connect()) as conn:
            conn.execute("INSERT INTO app_call_settings (user_id, ai_answer, ai_note, label, mode, updated_at) VALUES"
                         " (?,?,?,?,?,?) ON CONFLICT(user_id) DO UPDATE SET ai_answer = excluded.ai_answer,"
                         " ai_note = excluded.ai_note, label = excluded.label, mode = excluded.mode,"
                         " updated_at = excluded.updated_at",
                         (user, 1 if ai_answer else 0, note, name, mode, _now().isoformat()))
            conn.commit()
        return self.settings(user)

    # ------------------------------------------------------------------ calls
    def start(self, caller: str, callee: str, offer: str,
              about: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
        """`about` = where the caller pressed Call (call_context.build): kind, label, facts, business_id."""
        about = about or {}
        if not callee:
            raise CallError(404, "not_on_askodox", "This number is not on ASKODOX yet. Send an AI link instead.")
        if callee == caller:
            raise CallError(400, "self", "You cannot call yourself.")
        if not offer or len(offer) > 20000:
            raise CallError(400, "offer", "Call could not start.")
        now = _now()
        with closing(self._connect()) as conn:
            self._expire(conn)
            recent = conn.execute("SELECT COUNT(*) FROM app_calls WHERE caller = ? AND created_at > ?",
                                  (caller, (now - timedelta(hours=1)).isoformat())).fetchone()[0]
            if recent >= MAX_CALLS_PER_HOUR:
                raise CallError(429, "too_many", "Too many calls. Try again later.")
            busy = conn.execute("SELECT 1 FROM app_calls WHERE callee = ? AND state IN ('ringing', 'accepted')",
                                (callee,)).fetchone() or conn.execute(
                "SELECT 1 FROM app_calls WHERE caller = ? AND state = 'accepted'", (callee,)).fetchone()
            call_id = secrets.token_hex(12)
            state = "ringing"
            conn.execute("INSERT INTO app_calls (id, caller, callee, state, created_at, offer, about_kind, about_label,"
                         " about_facts, business_id) VALUES (?,?,?,?,?,?,?,?,?,?)",
                         (call_id, caller, callee, state, now.isoformat(), offer, str(about.get("kind") or "")[:20],
                          str(about.get("label") or "")[:80], str(about.get("facts") or "")[:1500],
                          str(about.get("business_id") or "")[:80]))
            conn.commit()
        who = self._label(caller)
        if self.settings(callee)["mode"] == "answer":
            # ASKODOX Answer picks up at once: nothing rings, the owner is told what the call was about.
            self._finish(call_id, "missed", "answer_mode")
            self._maybe_ai(call_id, force=True)
            what = str(about.get("label") or "").strip()
            self.notify(callee, f"📞 {who}", f"ASKODOX Answer మాట్లాడుతోంది{' · ' + what if what else ''}",
                        "/calls", f"callans:{call_id}")
        elif busy:
            self._finish(call_id, "missed", "busy")
            self._maybe_ai(call_id)
        elif self.ring is not None:
            self.ring(callee, call_id, f"📞 {who}", "ASKODOX call")
        else:
            self.notify(callee, f"📞 {who}", "ASKODOX call · tap to answer", f"/call/{call_id}", f"call:{call_id}")
        return self.view(call_id, caller)

    def remind(self, shop_owner: str, customer: str, *, shop: str, text: str, business_id: str) -> Dict[str, Any]:
        """A baaki reminder CALL from a shop to its customer on ASKODOX (owner 2026-12-02): it rings like a call;
        picking up plays ASKODOX Answer's fixed reminder (no AI, so it stays free like every baaki tool) with
        pay / pay-later buttons. Never more than one ringing reminder per customer at a time."""
        if not customer or customer == shop_owner:
            raise CallError(404, "not_on_askodox", "This customer is not on ASKODOX yet.")
        now = _now()
        with closing(self._connect()) as conn:
            self._expire(conn)
            if conn.execute("SELECT 1 FROM app_calls WHERE callee = ? AND state = 'ringing' AND about_kind = 'reminder'",
                            (customer,)).fetchone():
                raise CallError(409, "already_ringing", "A reminder is already ringing for this customer.")
            call_id = secrets.token_hex(12)
            conn.execute("INSERT INTO app_calls (id, caller, callee, state, created_at, about_kind, about_label,"
                         " about_facts, business_id) VALUES (?,?,?,?,?,?,?,?,?)",
                         (call_id, shop_owner, customer, "ringing", now.isoformat(), "reminder", str(shop)[:80],
                          str(text)[:600], str(business_id)[:80]))
            conn.commit()
        self.notify(customer, f"📞 {shop}", "ASKODOX Answer · బాకీ గుర్తు / dues reminder", f"/call/{call_id}",
                    f"callrem:{call_id}")
        return self.view(call_id, shop_owner)

    def incoming(self, user: str) -> List[Dict[str, Any]]:
        """Calls ringing for this person now (the app polls this while open, so a call rings without a push)."""
        with closing(self._connect()) as conn:
            self._expire(conn)
            rows = conn.execute("SELECT id FROM app_calls WHERE callee = ? AND state = 'ringing' ORDER BY created_at",
                                (user,)).fetchall()
        return [self.view(r["id"], user) for r in rows]

    def view(self, call_id: str, user: str, since: int = 0) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            self._expire(conn)
            row = self._row(conn, call_id, user)
            side = "caller" if row["caller"] == user else "callee"
            other = "callee" if side == "caller" else "caller"
            ice = conn.execute("SELECT id, cand FROM app_call_ice WHERE call_id = ? AND side = ? AND id > ? ORDER BY id",
                               (call_id, other, since)).fetchall()
        peer = row["callee"] if side == "caller" else row["caller"]
        out = {"id": call_id, "state": row["state"], "side": side, "peer": self._label(peer),
               "peer_last4": last4(peer), "created_at": row["created_at"], "answered_at": row["answered_at"],
               "end_reason": row["end_reason"], "ice": [json.loads(r["cand"]) for r in ice],
               "ice_after": ice[-1]["id"] if ice else since}
        if side == "callee" and row["state"] == "ringing":
            out["offer"] = row["offer"]
        if "about_kind" in row.keys() and row["about_kind"] == "reminder":
            # A shop's baaki reminder: the shop's name is the caller, the fixed words are what is said.
            out["reminder"] = row["about_facts"] if side == "callee" else ""
            out["business_id"] = row["business_id"]
            if side == "callee":
                out["peer"] = row["about_label"] or out["peer"]
        if side == "caller" and row["answer"]:
            out["answer"] = row["answer"]
        keys = row.keys()
        if "about_label" in keys:
            out["about_kind"], out["about_label"] = row["about_kind"], row["about_label"]
            # The shop a call is about (owner 2026-12-02): the caller's screen shows its menu to order in the call.
            out["business_id"] = row["business_id"]
        if row["state"] == "ai" and row["ai_token"]:
            out["ai_token"] = row["ai_token"]
            if side == "caller":
                out["ai_path"] = f"/c/{row['ai_token']}"
        return out

    def answer(self, call_id: str, user: str, sdp: str) -> Dict[str, Any]:
        if not sdp or len(sdp) > 20000:
            raise CallError(400, "answer", "Call could not connect.")
        with closing(self._connect()) as conn:
            row = self._row(conn, call_id, user)
            if row["callee"] != user:
                raise CallError(403, "not_yours", "Only the person called can answer.")
            if row["state"] != "ringing":
                raise CallError(409, row["state"], "This call is no longer ringing.")
            conn.execute("UPDATE app_calls SET state = 'accepted', answer = ?, answered_at = ? WHERE id = ?",
                         (sdp, _now().isoformat(), call_id))
            conn.commit()
        return self.view(call_id, user)

    def add_ice(self, call_id: str, user: str, candidates: List[Dict[str, Any]]) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            row = self._row(conn, call_id, user)
            side = "caller" if row["caller"] == user else "callee"
            have = conn.execute("SELECT COUNT(*) FROM app_call_ice WHERE call_id = ?", (call_id,)).fetchone()[0]
            for cand in (candidates or [])[: max(0, 120 - have)]:
                if isinstance(cand, dict) and len(json.dumps(cand)) < 2000:
                    conn.execute("INSERT INTO app_call_ice (call_id, side, cand) VALUES (?,?,?)",
                                 (call_id, side, json.dumps(cand)))
            conn.commit()
        return {"ok": True}

    def end(self, call_id: str, user: str, reason: str = "hangup") -> Dict[str, Any]:
        """Hang up (either side), decline (callee, ringing) or "ASKODOX answer" (callee, ringing, reason 'ai')."""
        with closing(self._connect()) as conn:
            row = self._row(conn, call_id, user)
        if row["state"] in ("ended", "declined", "missed", "ai"):
            return self.view(call_id, user)
        if row["state"] == "ringing" and row["callee"] == user and row["about_kind"] == "reminder":
            # The customer heard the reminder (or let it go); nothing is sent to an AI.
            self._finish(call_id, "ended", "heard" if reason in ("heard", "hangup") else "declined")
        elif row["state"] == "ringing" and row["callee"] == user:
            self._finish(call_id, "declined", "ai" if reason == "ai" else "declined")
            if reason == "ai":
                self._maybe_ai(call_id, force=True)
        elif row["state"] == "ringing":
            self._finish(call_id, "ended", "cancelled")
            self.notify(row["callee"], f"📞 {self._label(row['caller'])}", "Missed ASKODOX call", "/calls",
                        f"callmiss:{call_id}")
        else:
            self._finish(call_id, "ended", "hangup")
        return self.view(call_id, user)

    def recent(self, user: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            self._expire(conn)
            rows = conn.execute("SELECT id FROM app_calls WHERE caller = ? OR callee = ? ORDER BY created_at DESC"
                                " LIMIT 30", (user, user)).fetchall()
        return [self.view(r["id"], user) for r in rows]

    def forget(self, user: str) -> None:
        with closing(self._connect()) as conn:
            ids = [r["id"] for r in conn.execute("SELECT id FROM app_calls WHERE caller = ? OR callee = ?",
                                                 (user, user))]
            for call_id in ids:
                conn.execute("DELETE FROM app_call_ice WHERE call_id = ?", (call_id,))
            conn.execute("DELETE FROM app_calls WHERE caller = ? OR callee = ?", (user, user))
            conn.execute("DELETE FROM app_call_settings WHERE user_id = ?", (user,))
            conn.commit()

    # ------------------------------------------------------------------ helpers
    def _row(self, conn: sqlite3.Connection, call_id: str, user: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM app_calls WHERE id = ?", (str(call_id or ""),)).fetchone()
        if not row or user not in (row["caller"], row["callee"]):
            raise CallError(404, "not_found", "Call not found.")
        return row

    def _label(self, user: str) -> str:
        name = self.settings(user).get("label") or ""
        return name or (f"••{last4(user)}" if last4(user) else "ASKODOX")

    def _shop_or_label(self, row: sqlite3.Row) -> str:
        """A call to a shop is answered in the SHOP's name; a person-to-person call in the person's call name."""
        business = row["business_id"] if "business_id" in row.keys() else ""
        if business:
            try:
                with closing(self._connect()) as conn:
                    found = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (business,)).fetchone()
                if found and found["name"]:
                    return str(found["name"])[:40]
            except sqlite3.Error:
                pass
        return self._label(row["callee"])

    def _finish(self, call_id: str, state: str, reason: str) -> None:
        with closing(self._connect()) as conn:
            conn.execute("UPDATE app_calls SET state = ?, end_reason = ?, ended_at = ?, offer = '', answer = ''"
                         " WHERE id = ?", (state, reason, _now().isoformat(), call_id))
            conn.execute("DELETE FROM app_call_ice WHERE call_id = ?", (call_id,))
            conn.commit()

    def _expire(self, conn: sqlite3.Connection) -> None:
        now = _now()
        rang = conn.execute("SELECT id FROM app_calls WHERE state = 'ringing' AND created_at < ?",
                            ((now - timedelta(seconds=RING_SECONDS)).isoformat(),)).fetchall()
        long_calls = conn.execute("SELECT id FROM app_calls WHERE state = 'accepted' AND answered_at < ?",
                                  ((now - timedelta(seconds=MAX_CALL_SECONDS)).isoformat(),)).fetchall()
        if not rang and not long_calls:
            return
        conn.commit()
        for r in long_calls:
            self._finish(r["id"], "ended", "too_long")
        for r in rang:
            self._finish(r["id"], "missed", "no_answer")
            self._maybe_ai(r["id"], tell_missed=True)

    def _maybe_ai(self, call_id: str, *, force: bool = False, tell_missed: bool = False) -> None:
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM app_calls WHERE id = ?", (call_id,)).fetchone()
        if not row:
            return
        prefs = self.settings(row["callee"])
        if row["about_kind"] == "reminder":
            if tell_missed:
                self.notify(row["callee"], f"📞 {row['about_label']}", "బాకీ గుర్తు / dues reminder", "/me/bills",
                            f"callremmiss:{call_id}")
            return
        if tell_missed:
            self.notify(row["callee"], f"📞 {self._label(row['caller'])}", "Missed ASKODOX call", "/calls",
                        f"callmiss:{call_id}")
        if not self.open_ai_link or not (prefs["mode"] == "answer" or force):
            return
        try:
            facts = "\n".join(part for part in (prefs["ai_note"], row["about_facts"] if "about_facts" in row.keys()
                                                             else "") if part)
            token = self.open_ai_link(row["callee"], self._shop_or_label(row), self._label(row["caller"]), facts)
        except Exception:
            token = ""
        if token:
            with closing(self._connect()) as conn:
                conn.execute("UPDATE app_calls SET state = 'ai', ai_token = ? WHERE id = ?", (token, call_id))
                conn.commit()


def callee_for_phone(conn: sqlite3.Connection, raw: Any) -> str:
    """The ASKODOX user signed in with this 10-digit number, or ''."""
    key = phone_key(raw)
    if not key:
        return ""
    if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'auth_accounts'").fetchone():
        row = conn.execute("SELECT user_id FROM auth_accounts WHERE phone_key = ?", (key,)).fetchone()
        if row and row["user_id"]:
            return str(row["user_id"])
    if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'push_tokens'").fetchone():
        user = f"app-phone-{key}"
        if conn.execute("SELECT 1 FROM push_tokens WHERE user_id = ?", (user,)).fetchone():
            return user
    return ""


