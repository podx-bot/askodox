"""Answers library (owner 2026-11-30): a question that has ONE answer for everyone ("photosynthesis అంటే ఏంటి",
"వేదాలు ఎన్ని") is answered by the model once, kept, and given again to the next person who asks the same words in
the same language -- no AI cost, under a second.

Never kept / never reused:
- anything personal (first-person words, a conversation already going on, the person's own shop / payments),
- anything live (news, prices, today, scores: the brain's own ``_needs_lookup``),
- answers with results, app actions, shop menus, live grounding or an honesty flag,
- answers older than KEEP_DAYS (knowledge moves on).
Exact words first (normalised); then MEANING-MATCH (owner 2026-12-01): the same question with other filler / order
("what is photosynthesis" == "photosynthesis means what") = the same CONTENT words, same language, same shape. Near
copies count only when the content words overlap >= SIMILAR (and every number and every "not" word is the same), so
"is X safe" never takes the answer of "is X not safe". No AI call, no embeddings.
"""

from __future__ import annotations

import hashlib
import json
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, Optional

from app.database.columns import add_column

KEEP_DAYS = 30
MIN_CHARS = 6
MAX_CHARS = 300
_PERSONAL = {
    "i", "i'm", "im", "my", "me", "mine", "we", "our", "us", "నా", "నాకు", "నేను", "నన్ను", "మా", "మాకు", "మేము", "మన",
    "మనం", "naa", "naku", "nenu", "maa", "maaku", "mana", "मेरा", "मेरी", "मेरे", "मुझे", "मैं", "हम", "हमारा", "mera",
    "meri", "mujhe", "main", "hum",
}
SIMILAR = 0.8
MIN_CONTENT = 2
# Words that carry no meaning of their own in a question (te / Tenglish / hi / Hinglish / en). Never negations and
# never how / why / who / when / where words ("who invented X" and "when was X invented" are different questions).
_FILLER = {
    "what", "whats", "is", "are", "was", "the", "a", "an", "of", "to", "in", "on", "for", "and", "about", "please",
    "tell", "me", "explain", "do", "does", "can", "you", "means", "meaning", "define", "definition",
    "it", "this", "that", "give", "say", "kindly", "pls", "plz", "briefly", "simple",
    "ante", "enti", "emiti", "anteenti", "gurinchi", "cheppu", "cheppandi", "chepandi", "cheppara",
    "ante", "ki", "ni", "lo", "oka", "ga",
    "అంటే", "ఏంటి", "ఏమిటి", "గురించి", "చెప్పు", "చెప్పండి", "చెప్పగలరా", "ఒక", "కి", "ని", "లో", "గా", "దయచేసి", "వివరించండి", "వివరించు",
    "क्या", "है", "हैं", "का", "की", "के", "को", "में", "बताओ", "बताइए", "बताएं", "समझाओ",
    "kya", "hai", "hain", "ka", "ki", "ke", "ko", "mein", "batao", "bataiye", "samjhao",
}
_NEGATION = {"not", "no", "never", "dont", "doesnt", "isnt", "kadu", "ledu", "vaddu", "kaadu", "కాదు", "లేదు", "వద్దు",
             "కాని", "నహీం", "नहीं", "मत", "nahi", "nahin", "mat"}


def content_words(text: str) -> frozenset:
    words = set(normalise(text).split())
    return frozenset(w for w in words if w not in _FILLER)


def signature(text: str) -> str:
    return " ".join(sorted(content_words(text)))


def _same_meaning(a: frozenset, b: frozenset) -> bool:
    if len(a) < MIN_CONTENT or len(b) < MIN_CONTENT:
        return False
    if {w for w in a if w.isdigit()} != {w for w in b if w.isdigit()} or (a & _NEGATION) != (b & _NEGATION):
        return False
    return len(a & b) / len(a | b) >= SIMILAR


def _shape(capabilities: Iterable[str]) -> str:
    caps = set(capabilities or ())
    letters = next((c for c in ("read_native", "read_latin") if c in caps), "")  # an answer in chosen letters is its own
    # ":places" (2026-12-30): answers kept before the chat knew where the pages are now said "open the three lines".
    # ":thought" (2027-01-02): what the small model wrote before questions were thought through is not given again.
    return ("card" if "answer_card" in caps else "plain") + (f":{letters}" if letters else "") + (":places" if "one_setup" in caps else "") + ":thought"


# Capabilities that make an answer depend on who asks (their shop, their side of the app).
_PERSONAL_CAPABILITIES = {"seller_mode", "shopping_tools", "shopping_mode", "shop_menu"}


def normalise(text: str) -> str:
    t = re.sub(r"[\s‌‍]+", " ", str(text or "").strip().lower())
    return re.sub(r"[?!.,;:'\"।]+", "", t).strip()


def key(words: str, locale: str, capabilities: Iterable[str]) -> str:
    shape = _shape(capabilities)
    return hashlib.sha256(f"{normalise(words)}|{(locale or '').lower()}|{shape}".encode("utf-8")).hexdigest()


def eligible(words: str, history: list, capabilities: Iterable[str], needs_live: bool) -> bool:
    text = normalise(words)
    if not (MIN_CHARS <= len(text) <= MAX_CHARS) or history or needs_live:
        return False
    if set(text.split()) & _PERSONAL or set(capabilities or ()) & _PERSONAL_CAPABILITIES:
        return False
    return True


def keepable(decision: Dict[str, Any]) -> bool:
    if not str(decision.get("reply") or "").strip():
        return False
    if decision.get("transactional") or decision.get("search_ready") or decision.get("action") == "make_video":
        return False
    if any(decision.get(k) for k in ("app_action", "shop_menu", "grounding", "honesty", "switch_mode", "switch_shop", "app_language", "advice")):
        return False
    # Something the AI chose to MAKE / show for this person (a file token dies in 24 h), a refusal, a card, or a make
    # that failed: never kept for the next person (owner 2026-12-11).
    if any(decision.get(k) for k in ("make", "chat_card", "info_card", "unsafe", "make_failed", "story_pictures")):
        return False
    return str(decision.get("mode") or "chat") in ("chat", "advice")


class AnswerLibrary:
    def __init__(self, path: str) -> None:
        self.path = path
        with self._connect() as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS answer_library (
                key TEXT PRIMARY KEY, words TEXT NOT NULL, locale TEXT NOT NULL, answer TEXT NOT NULL,
                hits INTEGER NOT NULL DEFAULT 0, saved_at TEXT NOT NULL)""")
            have = {r[1] for r in conn.execute("PRAGMA table_info(answer_library)")}
            for column in ("sig", "shape"):
                if column not in have:
                    add_column(conn, f"ALTER TABLE answer_library ADD COLUMN {column} TEXT NOT NULL DEFAULT ''")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def get(self, k: str) -> Optional[Dict[str, Any]]:
        with self._connect() as conn:
            row = conn.execute("SELECT answer, saved_at FROM answer_library WHERE key = ?", (k,)).fetchone()
            if row is None:
                return None
            if datetime.now(timezone.utc) - datetime.fromisoformat(row["saved_at"]) > timedelta(days=KEEP_DAYS):
                conn.execute("DELETE FROM answer_library WHERE key = ?", (k,))
                return None
            conn.execute("UPDATE answer_library SET hits = hits + 1 WHERE key = ?", (k,))
            return json.loads(row["answer"])

    def similar(self, words: str, locale: str, capabilities: Iterable[str]) -> Optional[Dict[str, Any]]:
        """An answer kept for the same question in other words (same language + shape), or None."""
        mine = content_words(words)
        if len(mine) < MIN_CONTENT:
            return None
        anchor = max(mine, key=len)  # the longest content word: rare enough to narrow the rows read
        since = (datetime.now(timezone.utc) - timedelta(days=KEEP_DAYS)).isoformat()
        with self._connect() as conn:
            rows = conn.execute(
                "SELECT key, sig, answer FROM answer_library WHERE locale = ? AND shape = ? AND sig != '' "
                "AND saved_at >= ? AND (' ' || sig || ' ') LIKE ? ORDER BY hits DESC LIMIT 200",
                ((locale or "").lower(), _shape(capabilities), since, f"% {anchor} %")).fetchall()
            for row in rows:
                if _same_meaning(mine, frozenset(row["sig"].split())):
                    conn.execute("UPDATE answer_library SET hits = hits + 1 WHERE key = ?", (row["key"],))
                    return json.loads(row["answer"])
        return None

    def save(self, k: str, words: str, locale: str, answer: Dict[str, Any],
             capabilities: Iterable[str] = ()) -> None:
        kept = {f: answer.get(f) for f in ("reply", "domain", "transactional", "action", "confidence", "mode", "card", "reply_language")
                if f in answer}
        with self._connect() as conn:
            conn.execute(
                "INSERT INTO answer_library(key, words, locale, answer, saved_at, sig, shape) VALUES (?,?,?,?,?,?,?) "
                "ON CONFLICT(key) DO UPDATE SET answer = excluded.answer, saved_at = excluded.saved_at, "
                "sig = excluded.sig, shape = excluded.shape",
                (k, normalise(words)[:MAX_CHARS], (locale or "").lower(), json.dumps(kept, ensure_ascii=False),
                 datetime.now(timezone.utc).isoformat(), signature(words), _shape(capabilities)))

    def forget(self, words: str, reply: str = "") -> int:
        """A reported-wrong answer is never given again (any language / shape of the same words; ``reply`` = also where it was kept
        for the same question in other words)."""
        with self._connect() as conn:
            sig = signature(words)
            return conn.execute("DELETE FROM answer_library WHERE words = ? OR (sig != '' AND sig = ?) OR (? != '' AND json_extract(answer, '$.reply') = ?)",
                                (normalise(words)[:MAX_CHARS], sig, reply, reply)).rowcount


def library(container: Any) -> AnswerLibrary:
    existing = getattr(container, "answer_library", None)
    if existing is None or existing.path != container.settings.database_path:
        existing = AnswerLibrary(container.settings.database_path)
        try:
            container.answer_library = existing
        except Exception:
            pass
    return existing
