"""Answers library (owner 2026-11-30): a question that has ONE answer for everyone ("photosynthesis అంటే ఏంటి",
"వేదాలు ఎన్ని") is answered by the model once, kept, and given again to the next person who asks the same words in
the same language -- no AI cost, under a second.

Never kept / never reused:
- anything personal (first-person words, a conversation already going on, the person's own shop / payments),
- anything live (news, prices, today, scores: the brain's own ``_needs_lookup``),
- answers with results, app actions, shop menus, live grounding or an honesty flag,
- answers older than KEEP_DAYS (knowledge moves on).
Exact words only (normalised): matching by meaning is a later step.
"""

from __future__ import annotations

import hashlib
import json
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Iterable, Optional

KEEP_DAYS = 30
MIN_CHARS = 6
MAX_CHARS = 300
_PERSONAL = {
    "i", "i'm", "im", "my", "me", "mine", "we", "our", "us", "నా", "నాకు", "నేను", "నన్ను", "మా", "మాకు", "మేము", "మన",
    "మనం", "naa", "naku", "nenu", "maa", "maaku", "mana", "मेरा", "मेरी", "मेरे", "मुझे", "मैं", "हम", "हमारा", "mera",
    "meri", "mujhe", "main", "hum",
}
# Capabilities that make an answer depend on who asks (their shop, their side of the app).
_PERSONAL_CAPABILITIES = {"seller_mode", "shopping_tools", "shopping_mode", "shop_menu"}


def normalise(text: str) -> str:
    t = re.sub(r"[\s‌‍]+", " ", str(text or "").strip().lower())
    return re.sub(r"[?!.,;:'\"।]+", "", t).strip()


def key(words: str, locale: str, capabilities: Iterable[str]) -> str:
    shape = "card" if "answer_card" in set(capabilities or ()) else "plain"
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
    if decision.get("transactional") or decision.get("search_ready"):
        return False
    if any(decision.get(k) for k in ("app_action", "shop_menu", "grounding", "honesty", "switch_mode", "advice")):
        return False
    return str(decision.get("mode") or "chat") in ("chat", "advice")


class AnswerLibrary:
    def __init__(self, path: str) -> None:
        self.path = path
        with self._connect() as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS answer_library (
                key TEXT PRIMARY KEY, words TEXT NOT NULL, locale TEXT NOT NULL, answer TEXT NOT NULL,
                hits INTEGER NOT NULL DEFAULT 0, saved_at TEXT NOT NULL)""")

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

    def save(self, k: str, words: str, locale: str, answer: Dict[str, Any]) -> None:
        kept = {f: answer.get(f) for f in ("reply", "domain", "transactional", "action", "confidence", "mode", "card")
                if f in answer}
        with self._connect() as conn:
            conn.execute(
                "INSERT INTO answer_library(key, words, locale, answer, saved_at) VALUES (?,?,?,?,?) "
                "ON CONFLICT(key) DO UPDATE SET answer = excluded.answer, saved_at = excluded.saved_at",
                (k, normalise(words)[:MAX_CHARS], locale or "", json.dumps(kept, ensure_ascii=False),
                 datetime.now(timezone.utc).isoformat()))

    def forget(self, words: str) -> int:
        """A reported-wrong answer is never given again (any language / shape of the same words)."""
        with self._connect() as conn:
            return conn.execute("DELETE FROM answer_library WHERE words = ?", (normalise(words)[:MAX_CHARS],)).rowcount


def library(container: Any) -> AnswerLibrary:
    existing = getattr(container, "answer_library", None)
    if existing is None or existing.path != container.settings.database_path:
        existing = AnswerLibrary(container.settings.database_path)
        try:
            container.answer_library = existing
        except Exception:
            pass
    return existing
