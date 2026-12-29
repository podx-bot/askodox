"""AI ask link (owner 2026-12-01, "ASKODOX call + AI, any topic, only our own AI credits").

A phone call cannot carry an app's voice (Android 10+ / iPhone never let an app hear or speak into a SIM call), so a
person who is NOT on ASKODOX gets a LINK instead: askodox.com/c/<token>. The sender writes what to ask ("servicing
tomorrow 10 am -- will you come?") and the facts ASKODOX may tell; the person opens the link in any browser (no app,
no sign-in), taps a ready reply or says / types anything in their own language, and ASKODOX answers ONLY from those
facts. Anything the facts do not cover -> "I will ask <sender>" + a push to the sender, who answers from the app
(the answer shows on the same page). Any topic, any business or person: COD confirm, appointment, servicing, dues,
fees, a doubt -- never a fixed script.

Rules: no web links in the question / ready replies / answers; the AI never asks for OTP / PIN / bank details; one AI
Credits `chat` use of the SENDER per AI answer (free while charging is OFF); max MAX_AI answers a link; a link lives
LIFE_DAYS; the sender sees every turn and can close it; deleting the account deletes its links.
"""
from __future__ import annotations

import json
import re
import secrets
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

LIFE_DAYS = 3
MAX_AI = 20
MAX_OPEN = 30
MAX_TURNS_SHOWN = 40
ASK_OWNER_TAG = "[ask_owner]"

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS ask_links (token TEXT PRIMARY KEY, owner TEXT NOT NULL, owner_label TEXT NOT NULL,"
    " to_name TEXT NOT NULL DEFAULT '', ask TEXT NOT NULL, facts TEXT NOT NULL DEFAULT '',"
    " choices_json TEXT NOT NULL DEFAULT '[]', lang TEXT NOT NULL DEFAULT 'te', state TEXT NOT NULL DEFAULT 'open',"
    " ai_uses INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL, expires_at TEXT NOT NULL,"
    " told_at TEXT NOT NULL DEFAULT '', seen_at TEXT NOT NULL DEFAULT '')",
    "CREATE INDEX IF NOT EXISTS idx_ask_links_owner ON ask_links(owner)",
    "CREATE TABLE IF NOT EXISTS ask_link_turns (id INTEGER PRIMARY KEY AUTOINCREMENT, token TEXT NOT NULL,"
    " at TEXT NOT NULL, who TEXT NOT NULL, text TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_ask_link_turns ON ask_link_turns(token)",
]

WHO = ("person", "ai", "owner")
_LINK = re.compile(r"(https?://|www\.|\b[a-z0-9-]+\.(?:com|in|net|org|xyz|top|link|app|info)\b)", re.I)
_SECRET_ASK = re.compile(r"\b(otp|pin|cvv|password|passcode)\b|ఓటీపీ|పిన్|पासवर्ड|ओटीपी", re.I)

LABELS: Dict[str, Dict[str, str]] = {
    "te": {"from": "నుంచి", "reply": "మీ జవాబు రాయండి…", "send": "పంపు", "speak": "🎤 మాట్లాడండి",
           "stop": "⏹ ముగించు", "listen": "🔊 వినండి", "or": "లేదా ఒక్క టచ్:", "closed": "ఈ లింక్ ముగిసింది.",
           "gone": "ఈ లింక్ పాతది. పంపినవారిని అడగండి.", "note": "మీ మాటలు పంపినవారికి మాత్రమే వెళ్తాయి.",
           "ai": "ASKODOX AI", "you": "మీరు", "wait": "అడిగి చెబుతారు…"},
    "hi": {"from": "की ओर से", "reply": "अपना जवाब लिखें…", "send": "भेजें", "speak": "🎤 बोलिए",
           "stop": "⏹ रोकें", "listen": "🔊 सुनें", "or": "या एक टच:", "closed": "यह लिंक बंद है।",
           "gone": "यह लिंक पुराना है। भेजने वाले से पूछें।", "note": "आपकी बातें सिर्फ भेजने वाले को जाती हैं।",
           "ai": "ASKODOX AI", "you": "आप", "wait": "पूछकर बताएंगे…"},
    "en": {"from": "from", "reply": "Type your answer…", "send": "Send", "speak": "🎤 Speak",
           "stop": "⏹ Stop", "listen": "🔊 Listen", "or": "Or one tap:", "closed": "This link is closed.",
           "gone": "This link has expired. Please ask the sender.", "note": "Your words go only to the sender.",
           "ai": "ASKODOX AI", "you": "You", "wait": "They will ask and reply…"},
}


class AskLinkError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status, self.code, self.message = status, code, message


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _clean(value: Any, limit: int) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def lang_of(value: Any) -> str:
    code = str(value or "").lower().split("-")[0]
    return code if code in LABELS else "en"


def no_links(text: str) -> str:
    """Web links never travel through an ask link (no phishing through ASKODOX)."""
    return _LINK.sub("", text).strip()


def prompt(link: Dict[str, Any], turns: List[Dict[str, Any]], said: str) -> str:
    """The one instruction for an AI answer: the sender's own facts only, the person's own language."""
    history = "\n".join(f"{t['who']}: {t['text']}" for t in turns[-12:])
    return (
        f"You are ASKODOX AI answering ONE person on behalf of {link['owner_label']}. "
        f"{link['owner_label']} sent them this question: \"{link['ask']}\".\n"
        f"Facts {link['owner_label']} allowed you to tell (the ONLY facts you may use): "
        f"{link['facts'] or '(none)'}\n"
        "Rules: reply in the SAME language and script the person wrote in (English letters stay English letters); "
        "1-3 short, warm sentences; use ONLY the facts above, never invent a price, date, time, place or promise; "
        f"when the person asks or wants something the facts do not cover, say you will ask {link['owner_label']} "
        f"who will reply here, and end your reply with {ASK_OWNER_TAG}; never ask for or accept an OTP, PIN, "
        "password, card or bank details; no web links; if they say no / stop, thank them politely.\n"
        f"Conversation so far:\n{history}\nperson: {said}\nYour reply:"
    )


class AskLinks:
    def __init__(self, database_path: str, *, answer: Optional[Callable[[str], str]] = None,
                 notify: Optional[Callable[[str, str, str, str, str], None]] = None):
        self.database_path = database_path
        self.answer = answer
        self.notify = notify or (lambda user, title, body, route, key: None)
        with closing(self._connect()) as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.database_path, timeout=30)
        conn.row_factory = sqlite3.Row
        return conn

    # ------------------------------------------------------------------ sender side
    def create(self, owner: str, *, owner_label: str, ask: str, to_name: str = "", facts: str = "",
               choices: Optional[List[str]] = None, lang: str = "te") -> Dict[str, Any]:
        ask = _clean(ask, 400)
        facts = _clean(facts, 1500)
        label = _clean(owner_label, 60) or "ASKODOX"
        picks = [c for c in (_clean(c, 30) for c in (choices or [])) if c][:4]
        if len(ask) < 3:
            raise AskLinkError(400, "ask_needed", "Write what to ask.")
        if any(_LINK.search(t) for t in [ask, facts, label, *picks]):
            raise AskLinkError(400, "no_links", "Web links cannot be sent in an ASKODOX ask link.")
        if _SECRET_ASK.search(ask) or any(_SECRET_ASK.search(c) for c in picks):
            raise AskLinkError(400, "no_secrets", "An ask link never asks for OTP / PIN / passwords.")
        now = _now()
        with closing(self._connect()) as conn:
            open_count = conn.execute("SELECT COUNT(*) FROM ask_links WHERE owner = ? AND state = 'open' AND "
                                      "expires_at > ?", (owner, now.isoformat())).fetchone()[0]
            if open_count >= MAX_OPEN:
                raise AskLinkError(429, "too_many", "Close some open links first.")
            token = secrets.token_hex(16)
            conn.execute(
                "INSERT INTO ask_links (token, owner, owner_label, to_name, ask, facts, choices_json, lang, created_at,"
                " expires_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
                (token, owner, label, _clean(to_name, 40), ask, facts, json.dumps(picks, ensure_ascii=False),
                 lang_of(lang), now.isoformat(), (now + timedelta(days=LIFE_DAYS)).isoformat()))
            conn.commit()
        return self._own(owner, token)

    def mine(self, owner: str) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT token FROM ask_links WHERE owner = ? ORDER BY created_at DESC LIMIT 50",
                                (owner,)).fetchall()
        return [self._own(owner, r["token"]) for r in rows]

    def _own(self, owner: str, token: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            link = conn.execute("SELECT * FROM ask_links WHERE token = ? AND owner = ?", (token, owner)).fetchone()
            if not link:
                raise AskLinkError(404, "not_found", "Link not found.")
            turns = self._turns(conn, token)
        out = self._public(link, turns)
        out.update({"token": token, "to_name": link["to_name"], "facts": link["facts"], "ai_uses": link["ai_uses"],
                    "created_at": link["created_at"], "new": any(t["at"] > (link["seen_at"] or "") and
                                                                t["who"] == "person" for t in turns)})
        return out

    def seen(self, owner: str, token: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            conn.execute("UPDATE ask_links SET seen_at = ? WHERE token = ? AND owner = ?",
                         (_now().isoformat(), token, owner))
            conn.commit()
        return self._own(owner, token)

    def owner_say(self, owner: str, token: str, text: str) -> Dict[str, Any]:
        text = no_links(_clean(text, 500))
        if not text:
            raise AskLinkError(400, "text_needed", "Write the answer.")
        with closing(self._connect()) as conn:
            link = conn.execute("SELECT * FROM ask_links WHERE token = ? AND owner = ?", (token, owner)).fetchone()
            if not link:
                raise AskLinkError(404, "not_found", "Link not found.")
            self._add(conn, token, "owner", text)
            conn.execute("UPDATE ask_links SET seen_at = ? WHERE token = ?", (_now().isoformat(), token))
            conn.commit()
        return self._own(owner, token)

    def close(self, owner: str, token: str) -> Dict[str, Any]:
        with closing(self._connect()) as conn:
            conn.execute("UPDATE ask_links SET state = 'closed' WHERE token = ? AND owner = ?", (token, owner))
            conn.commit()
        return self._own(owner, token)

    def close_oldest(self, owner: str) -> None:
        """Make room for a new call answer (a busy shop gets many calls): the oldest open link is closed."""
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT token FROM ask_links WHERE owner = ? AND state = 'open' ORDER BY created_at"
                               " LIMIT 1", (owner,)).fetchone()
            if row:
                conn.execute("UPDATE ask_links SET state = 'closed' WHERE token = ?", (row["token"],))
                conn.commit()

    def forget(self, owner: str) -> int:
        """Account deletion: the sender's links and every turn in them go."""
        with closing(self._connect()) as conn:
            tokens = [r["token"] for r in conn.execute("SELECT token FROM ask_links WHERE owner = ?", (owner,))]
            for token in tokens:
                conn.execute("DELETE FROM ask_link_turns WHERE token = ?", (token,))
            conn.execute("DELETE FROM ask_links WHERE owner = ?", (owner,))
            conn.commit()
        return len(tokens)

    # ------------------------------------------------------------------ the person's side (public)
    def view(self, token: str) -> Optional[Dict[str, Any]]:
        if not re.fullmatch(r"[0-9a-f]{32}", str(token or "")):
            return None
        with closing(self._connect()) as conn:
            link = conn.execute("SELECT * FROM ask_links WHERE token = ?", (token,)).fetchone()
            if not link or link["expires_at"] <= _now().isoformat():
                return None
            return self._public(link, self._turns(conn, token))

    def open_for_words(self, token: str) -> bool:
        """May this link still take the person's words? (asked before a recording is written down for money)"""
        with closing(self._connect()) as conn:
            link = conn.execute("SELECT state, expires_at FROM ask_links WHERE token = ?", (token,)).fetchone()
            return bool(link and link["state"] == "open" and link["expires_at"] > _now().isoformat()
                        and sum(1 for t in self._turns(conn, token) if t["who"] == "person") < MAX_AI * 2)

    def say(self, token: str, text: str, *, charge: Optional[Callable[[str], bool]] = None,
            refund: Optional[Callable[[str], None]] = None) -> Dict[str, Any]:
        """The person's words (typed, spoken or a ready reply) -> ASKODOX's answer from the sender's facts."""
        said = no_links(_clean(text, 500))
        if not said:
            raise AskLinkError(400, "text_needed", "Write or say something.")
        with closing(self._connect()) as conn:
            link = conn.execute("SELECT * FROM ask_links WHERE token = ?", (token,)).fetchone()
            if not link or link["expires_at"] <= _now().isoformat():
                raise AskLinkError(404, "gone", "This link has expired.")
            if link["state"] != "open":
                raise AskLinkError(409, "closed", "This link is closed.")
            turns = self._turns(conn, token)
            if sum(1 for t in turns if t["who"] == "person") >= MAX_AI * 2:
                raise AskLinkError(429, "too_many", "This link has had many messages. The sender will reply.")
            self._add(conn, token, "person", said)
            conn.commit()
            link = dict(link)
        lab = LABELS[link["lang"]]
        choices = json.loads(link["choices_json"] or "[]")
        reply, needs_owner, used_ai = "", False, False
        if said in choices:
            reply = {"te": "ధన్యవాదాలు! మీ జవాబు {o} కి చేరింది.", "hi": "धन्यवाद! आपका जवाब {o} तक पहुँच गया।",
                     "en": "Thank you! Your answer has reached {o}."}[link["lang"]].format(o=link["owner_label"])
        elif self.answer and link["ai_uses"] < MAX_AI and (charge is None or charge(link["owner"])):
            used_ai = True
            try:
                out = str(self.answer(prompt(link, turns, said)) or "").strip()
            except Exception:
                out = ""
            if not out and refund is not None:
                refund(link["owner"])
            needs_owner = ASK_OWNER_TAG in out
            reply = no_links(out.replace(ASK_OWNER_TAG, "")).strip()[:600]
        if not reply:
            needs_owner = True
            reply = {"te": "{o} కి చెప్పాను. వాళ్లు ఇక్కడే జవాబు ఇస్తారు.", "hi": "{o} को बता दिया है। वे यहीं जवाब देंगे।",
                     "en": "I have told {o}. They will reply here."}[link["lang"]].format(o=link["owner_label"])
        with closing(self._connect()) as conn:
            self._add(conn, token, "ai", reply)
            if used_ai:
                conn.execute("UPDATE ask_links SET ai_uses = ai_uses + 1 WHERE token = ?", (token,))
            told = link["told_at"] or ""
            tell = needs_owner or said in choices or not told or told < (_now() - timedelta(minutes=10)).isoformat()
            if tell:
                conn.execute("UPDATE ask_links SET told_at = ? WHERE token = ?", (_now().isoformat(), token))
            conn.commit()
        if tell:
            who = link["to_name"] or {"te": "ఎవరో", "hi": "किसी ने", "en": "Someone"}[link["lang"]]
            self.notify(link["owner"], f"{who}: {said[:80]}", lab["wait"] if needs_owner else reply[:100],
                        f"/ask-links?open={token}", f"asklink:{token}:{len(turns)}")
        return {"reply": reply, "needs_owner": needs_owner}

    # ------------------------------------------------------------------ helpers
    def _add(self, conn: sqlite3.Connection, token: str, who: str, text: str) -> None:
        conn.execute("INSERT INTO ask_link_turns (token, at, who, text) VALUES (?,?,?,?)",
                     (token, _now().isoformat(), who, text))

    def _turns(self, conn: sqlite3.Connection, token: str) -> List[Dict[str, Any]]:
        rows = conn.execute("SELECT at, who, text FROM ask_link_turns WHERE token = ? ORDER BY id DESC LIMIT ?",
                            (token, MAX_TURNS_SHOWN)).fetchall()
        return [dict(r) for r in reversed(rows)]

    @staticmethod
    def _public(link: sqlite3.Row, turns: List[Dict[str, Any]]) -> Dict[str, Any]:
        expired = link["expires_at"] <= _now().isoformat()
        return {"owner_label": link["owner_label"], "ask": link["ask"], "lang": link["lang"],
                "choices": json.loads(link["choices_json"] or "[]"),
                "open": link["state"] == "open" and not expired, "turns": turns,
                "path": f"/c/{link['token']}"}
