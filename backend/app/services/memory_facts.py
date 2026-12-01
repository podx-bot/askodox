"""About-you memory (owner 2026-12-01): what a person TOLD ASKODOX about themselves in chat -- their language,
town, budget, sizes, family, work, food habit, how they like to pay -- kept as short facts so later answers fit them,
the way Claude remembers a person.

* Always used (owner: "memory vadatham"); it works like History: facts update when the person says something new and
  the person can delete one or all from "What ASKODOX remembers".
* Only the person's OWN words, never a guess: one small model call reads a message only when it talks about the person
  ("my / I / naa / nenu / mera ..."), and is told to return nothing unless a fact is plainly said.
* Never kept: health, caste, religion, politics, sex life, crime, money owed / salary, and any number of 6+ digits
  (phone, account, Aadhaar, OTP) -- told to the model AND checked in code (``_blocked``); values pass ``mask_sensitive``.
* One row per (person, label): "Phone budget" said again replaces the old value. At most ``MAX_FACTS``; the oldest go.
* Strictly per user; deleted with the account and with "delete everything remembered". Never raises.
"""
from __future__ import annotations

import json
import logging
import re
import sqlite3
import time
from contextlib import closing
from typing import Any, Callable

from app.services.pii_mask import mask_sensitive

logger = logging.getLogger(__name__)

KINDS = ("language", "place", "family", "work", "food", "size", "budget", "payment", "likes", "other")
MAX_FACTS = 30
MAX_NEW_PER_MESSAGE = 4
MAX_READS_PER_DAY = 20  # model calls per person per day (cost); the rest of the day's messages are not read
_reads: dict[str, tuple[str, int]] = {}

# A message about the person themself (any of the app's main languages, native or English letters). Without one of
# these no model call is made (cost).
_ABOUT_ME = re.compile(
    r"\b(i|i'm|im|i am|my|mine|me|we|our|us|naa|nenu|maa|maaku|naaku|mera|meri|mere|main|mai|hum|hamara|hamari"
    r"|mujhe|humein|en|enakku|ennoda|nanna|nanage|ente|enikku|amar|ami|majha|maza|mi|maro|hu)\b"
    r"|నా|నేను|మా |మాకు|నాకు|మేము|మేం|मेरा|मेरी|मेरे|मैं|हम|हमारा|हमारी|मुझे|என்|எனக்கு|நான்|ನನ್ನ|ನಾನು|ನನಗೆ"
    r"|എന്റെ|ഞാൻ|എനിക്ക്|আমার|আমি|माझा|माझी|मी|મારો|મારી|હું",
    re.IGNORECASE)
_BLOCKED = re.compile(
    r"diabet|sugar patient|bp |blood pressure|cancer|hiv|pregnan|disease|illness|medicine|therap|depress"
    r"|suicid|caste|religio|hindu|muslim|christian|bjp|congress|ysrcp|tdp|vote|sex|loan due|debt|salary|income"
    r"|police case|arrest|jail|kulam|జాతి|కులం|మతం|వ్యాధి|షుగర్|जाति|धर्म|बीमारी",
    re.IGNORECASE)
_LONG_NUMBER = re.compile(r"\d[\d\s-]{5,}\d")

_PROMPT = """A person wrote this to an everyday-help app. Pick out ONLY facts they plainly said about THEMSELVES or
their home that would help future answers: language they want, town / area, family (who lives with them, kids' ages),
work / business, food habit (veg / non-veg), sizes (clothes, shoes), budgets they set, how they like to pay, things
they like. Do NOT guess. Do NOT keep: health, caste, religion, politics, sex life, crime, debts or salary, any phone /
account / ID / OTP number. A question or a one-time request (e.g. "find me a tiffin centre") is NOT a fact.

Return ONLY JSON: {"facts": [{"kind": one of %(kinds)s, "label": "2-3 word name in English, e.g. Phone budget",
"value": "short value in the person's own language and script"}]}. Nothing to keep -> {"facts": []}. At most %(max)d.

MESSAGE:
%(message)s
"""


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path)
    conn.row_factory = sqlite3.Row
    conn.execute("""CREATE TABLE IF NOT EXISTS profile_memory_facts (
        id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT NOT NULL, kind TEXT NOT NULL, label TEXT NOT NULL,
        label_key TEXT NOT NULL, value TEXT NOT NULL, said TEXT, created_at REAL NOT NULL, updated_at REAL NOT NULL,
        UNIQUE(user_id, label_key))""")
    return conn


def about_me(message: str) -> bool:
    """Worth one model call: talks about the person and is not a bare word."""
    text = " ".join(str(message or "").split())
    return len(text) >= 8 and bool(_ABOUT_ME.search(text))


def _blocked(text: str) -> bool:
    return bool(_BLOCKED.search(text) or _LONG_NUMBER.search(text))


def _label_key(label: str) -> str:
    return " ".join(re.findall(r"\w+", label.casefold()))[:60]


def parse(text: str) -> list[dict[str, str]]:
    """The model's answer -> clean facts (kind checked, blocked topics and long numbers dropped)."""
    match = re.search(r"\{.*\}", str(text or ""), re.S)
    try:
        data = json.loads(match.group(0)) if match else {}
    except ValueError:
        return []
    out: list[dict[str, str]] = []
    for row in (data.get("facts") or [])[:MAX_NEW_PER_MESSAGE] if isinstance(data, dict) else []:
        if not isinstance(row, dict):
            continue
        kind = str(row.get("kind") or "").strip().lower()
        label = " ".join(str(row.get("label") or "").split())[:40]
        value = " ".join(str(row.get("value") or "").split())[:120]
        if kind not in KINDS or not label or not value or not _label_key(label):
            continue
        if _blocked(label) or _blocked(value):
            continue
        out.append({"kind": kind, "label": label, "value": mask_sensitive(value)})
    return out


def save(db_path: str, user_id: str, facts: list[dict[str, str]], said: str = "", *,
         now: float | None = None) -> int:
    """Upsert by label (a new value replaces the old); keep at most MAX_FACTS (oldest go). Returns rows written."""
    if not user_id or not facts:
        return 0
    now = now or time.time()
    said = mask_sensitive(" ".join(str(said or "").split()))[:200]
    with closing(_connect(db_path)) as conn:
        for fact in facts:
            conn.execute(
                "INSERT INTO profile_memory_facts(user_id, kind, label, label_key, value, said, created_at, updated_at)"
                " VALUES(?,?,?,?,?,?,?,?) ON CONFLICT(user_id, label_key) DO UPDATE SET kind=excluded.kind,"
                " label=excluded.label, value=excluded.value, said=excluded.said, updated_at=excluded.updated_at",
                (user_id, fact["kind"], fact["label"], _label_key(fact["label"]), fact["value"], said, now, now))
        conn.execute("DELETE FROM profile_memory_facts WHERE user_id=? AND id NOT IN (SELECT id FROM "
                     "profile_memory_facts WHERE user_id=? ORDER BY updated_at DESC, id DESC LIMIT ?)",
                     (user_id, user_id, MAX_FACTS))
        conn.commit()
    return len(facts)


def _may_read(user_id: str) -> bool:
    day = time.strftime("%Y-%m-%d", time.gmtime(time.time() + 5.5 * 3600))
    seen_day, count = _reads.get(user_id, (day, 0))
    count = count if seen_day == day else 0
    if count >= MAX_READS_PER_DAY:
        return False
    if len(_reads) > 50000:
        _reads.clear()
    _reads[user_id] = (day, count + 1)
    return True


def learn(db_path: str, user_id: str, message: str, write_text: Callable[[str], str]) -> int:
    """Read one message for facts about the person (one small model call, only when ``about_me``). Never raises."""
    try:
        if not user_id or not about_me(message) or not _may_read(user_id):
            return 0
        prompt = _PROMPT % {"kinds": "/".join(KINDS), "max": MAX_NEW_PER_MESSAGE,
                            "message": mask_sensitive(str(message))[:800]}
        facts = parse(write_text(prompt))
        n = save(db_path, user_id, facts, message)
        if n:
            logger.info("ASKODOX MEMORY FACTS saved=%s kinds=%s", n, ",".join(f["kind"] for f in facts))
        return n
    except Exception:
        logger.exception("memory_facts: learn failed")
        return 0


def facts(db_path: str, user_id: str) -> list[dict[str, Any]]:
    with closing(_connect(db_path)) as conn:
        rows = conn.execute("SELECT id, kind, label, value, said, created_at, updated_at FROM profile_memory_facts "
                            "WHERE user_id=? ORDER BY updated_at DESC, id DESC", (user_id,)).fetchall()
    return [dict(r) for r in rows]


def prompt_lines(db_path: str, user_id: str, limit: int = 12) -> list[str]:
    """For the brain: 'About this person (they said earlier) -- Phone budget: ₹15,000'."""
    try:
        return [f"About this person (they said earlier) -- {f['label']}: {f['value']}"
                for f in facts(db_path, user_id)[:limit]]
    except Exception:
        return []


def delete(db_path: str, user_id: str, fact_id: int | None = None) -> int:
    """One fact, or (fact_id None) all of the person's facts."""
    with closing(_connect(db_path)) as conn:
        if fact_id is None:
            n = conn.execute("DELETE FROM profile_memory_facts WHERE user_id=?", (user_id,)).rowcount
        else:
            n = conn.execute("DELETE FROM profile_memory_facts WHERE user_id=? AND id=?", (user_id, fact_id)).rowcount
        conn.commit()
    return n
