"""The answer comes in the language the person is speaking; there is no setting for it.

Owner 2027-01-01, on his phone: "frize konali" (Telugu: I want to buy a fridge) and "dep frezee" were answered in English. "In Claude the
language changes by itself; put it in that mode, then everybody can speak in the language they want."

Before, a word table or the language picked in the menu decided before the AI ever read the words. Now the AI decides, in the same call
that writes the answer: it is told only which language to keep when the words themselves do not show one. What it found is remembered as
this person's usual language (codes of their last turns, never their words), so the next chat starts right; a wish said in words ("always
answer in Hindi") is kept until they say otherwise. The table and the phone's language are only the last resort, and the first guess for the
parts that run before the AI.
"""
from __future__ import annotations

import re
import sqlite3
from contextlib import closing
from typing import Any, Iterable, Mapping

from app.services import romanized_language

CAPABILITY = "auto_language:"  # + the language to keep when the words show none
WISH = "language_wish:"  # + the language they asked for, for every answer
NAMES = {"en": "English", "te": "Telugu", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "bn": "Bengali", "mr": "Marathi",
         "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu", "as": "Assamese", "mni": "Manipuri", "sat": "Santali"}
TURNS_KEPT = 12
AUTO = "auto"


def code(value: Any) -> str:
    """'te-IN' / 'Telugu' / 'TE' -> 'te'; anything else -> ''."""
    text = str(value or "").strip().lower()
    short = re.split(r"[-_]", text)[0]
    return short if short in NAMES else next((c for c, name in NAMES.items() if name.lower() == text), "")


# ---------------------------------------------------------------------------------------------------------- remembered
def _connect(db: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db, timeout=10)
    conn.execute("CREATE TABLE IF NOT EXISTS spoken_languages (user_id TEXT PRIMARY KEY, wish TEXT NOT NULL DEFAULT '', recent TEXT NOT NULL DEFAULT '', "
                 "updated_at TEXT DEFAULT CURRENT_TIMESTAMP)")
    return conn


def remembered(db: str, user: str) -> tuple[str, str, bool]:
    """(the language they asked for, the one they usually speak, is anything kept about them)."""
    if not user:
        return "", "", False
    try:
        with closing(_connect(db)) as conn:
            row = conn.execute("SELECT wish, recent FROM spoken_languages WHERE user_id = ?", (user,)).fetchone()
    except sqlite3.Error:
        return "", "", False
    if row is None:
        return "", "", False
    recent = [c for c in str(row[1]).split() if c in NAMES]
    return code(row[0]), most(recent), True


def most(codes: list[str]) -> str:
    """The one spoken most; of two alike, the later one."""
    return max(reversed(codes), key=codes.count) if codes else ""


def learn(db: str, user: str, spoken: str, words: str, wish: Any = None) -> None:
    """What these words showed, as the AI heard it ('' = nothing). One word says nothing about a person either."""
    wish = AUTO if str(wish or "").strip().lower() == AUTO else code(wish)
    spoken = code(spoken) if len(re.findall(r"[^\W\d_]{2,}", str(words or ""))) >= 2 else ""
    if not user or not (spoken or wish):
        return
    try:
        with closing(_connect(db)) as conn:
            row = conn.execute("SELECT wish, recent FROM spoken_languages WHERE user_id = ?", (user,)).fetchone() or ("", "")
            recent = [*str(row[1]).split(), *([spoken] if spoken else [])][-TURNS_KEPT:]
            kept = "" if wish == AUTO else wish or row[0]
            conn.execute("INSERT OR REPLACE INTO spoken_languages(user_id, wish, recent) VALUES(?,?,?)", (user, kept, " ".join(recent)))
            conn.commit()
    except sqlite3.Error:
        pass


# ------------------------------------------------------------------------------------------------- before the AI reads
def shown(text: str) -> str:
    """The language these words show by themselves; '' for 'ok', a number, a product name."""
    found = romanized_language.detect(text)
    if found:
        return found
    words = re.findall(r"[a-z]+", str(text or "").lower())
    return "en" if len(words) >= 5 and sum(w in romanized_language.ENGLISH for w in words) * 2 >= len(words) else ""


def of_talk(history: Iterable[Mapping[str, Any]]) -> str:
    """What the person spoke last in this talk."""
    return next((found for turn in reversed(list(history or [])) if str(turn.get("role") or "") == "user" and (found := shown(str(turn.get("text") or "")))), "")


def wrote_native(history: Iterable[Mapping[str, Any]]) -> bool:
    """Their last words before these were in an Indian script: a product name typed now does not change the letters they read."""
    said = [str(t.get("text") or "") for t in history or [] if str(t.get("role") or "") == "user" and re.search(r"[^\W\d_]{2}", str(t.get("text") or ""))]
    return bool(said) and romanized_language.script_language(said[-1]) is not None


def keep(db: str, user: str, history: Iterable[Mapping[str, Any]], phone: str, earlier: Any = None) -> tuple[str, str]:
    """(their wish, the language to keep when the words show none): this talk, their usual one, what they asked ASKODOX before, the phone.
    ``earlier`` = gives lines they wrote before this was kept; asked only for somebody nothing is known about."""
    wish, usual, known = remembered(db, user)
    here = of_talk(history)
    if not (wish or here or usual or known) and user and callable(earlier):
        usual = most([found for line in reversed(list(earlier() or [])) if (found := romanized_language.detect(str(line)))])
    return wish, wish or here or usual or code(phone)


# ------------------------------------------------------------------------------------------------------- told to the AI
def _after(prefix: str, capabilities: Any) -> str | None:
    return next((str(c)[len(prefix):] for c in capabilities or () if str(c).startswith(prefix)), None)


def on(capabilities: Any) -> bool:
    return _after(CAPABILITY, capabilities) is not None


def wish_of(capabilities: Any) -> str:
    return code(_after(WISH, capabilities))


def rule(capabilities: Any, letters: str = "") -> str:
    """The rule for every writer of an answer. ``letters`` = native / latin when they chose what they can read."""
    name = NAMES.get(_after(CAPABILITY, capabilities) or "", "")
    keep_line = f"answer in {name}" if name else "keep the language of their earlier messages; with none, plain English"
    if letters == "native":
        script = ("LETTERS: ALWAYS that language's own native script, also when they type in English letters: they type that way but can READ ONLY the "
                  "native script (their own choice). Headings, steps and every chip too.\n")
    elif letters == "latin":
        script = ("LETTERS: an Indian language is ALWAYS WRITTEN IN ENGLISH LETTERS (their own choice: they cannot read the native script); no "
                  "native-script character anywhere, headings and chips included.\n")
    else:
        script = ("LETTERS: the same as theirs. Typed in English letters -> that language in English letters, with no native-script character anywhere, "
                  "headings, bullets and chips too. Typed or spoken in its own script -> that script, also when a photo, document or web text here is in "
                  f"English. No words of their own (a photo, a tap) -> {(name or 'their language') + chr(39)}s own script, unless they typed in English "
                  "letters before. When the latest message shows no language by itself, the letters of their earlier messages stay too.\n")
    return (
        "LANGUAGE OF YOUR ANSWER -- you hear it, as a person hears which language somebody speaks; there is no setting for it. Read their latest "
        "message first the way a person in India would mean it. Telugu, Hindi, Tamil, Kannada or any other Indian language typed in ENGLISH LETTERS, "
        "misspelt, cut short, or mixed with English product words is THAT language, never English, and every one of them is its own, not Telugu by habit: "
        "'fan konali' / 'kavali' is Telugu, 'fan lagwana hai' Hindi, 'fan venum' Tamil, 'nanage fan beku' Kannada, 'oru fan venam' Malayalam, 'amar ekta fan "
        "lagbe' Bengali, 'mala fan pahije' Marathi, 'mane fan joie che' Gujarati, 'mainu fan chahida' Punjabi. A real sentence in English is English. When the "
        "latest message does not show it by itself (a product, brand or place name, also a misspelt one or one with a size; one English word; a number; ok / "
        f"yes), {keep_line}. When they change language you change with them in the same answer, and say nothing about it. An earlier answer of yours in "
        "another language never decides.\n" + script +
        "WORDS: the language people really speak at home -- an English word only when they use it themselves (phone, mixie, bill), never a label or idea "
        "translated from English; every word must be a real word. Brand names, product names, links and the exact words written on a button stay as they "
        "are. Never state a detail they did not give (family size, daily use) as if they had, and never end on an empty line like 'the decision is yours'.\n")


def json_keys(capabilities: Any) -> str:
    """For the one call that answers in JSON, right before the person's words: a rule far above them was forgotten for "dep frezee"."""
    if not on(capabilities):
        return ""
    name = NAMES.get(_after(CAPABILITY, capabilities) or "", "")
    wish = NAMES.get(wish_of(capabilities), "")
    then = (f"\"lang\" is {wish}, whatever they show" if wish else
            f"\"none\" -> \"lang\" is {name}, also when the thing they named is an English word" if name else
            "\"none\" -> \"lang\" is the language of their earlier messages, else English")
    return ("LANGUAGE NOW -- the VERY FIRST two keys of your JSON, before reply, in this order: \"shows\" = the language the words of the current message show "
            "by themselves (a code of: " + ", ".join(NAMES) + "), or \"none\" when they are only a product / brand / model / place name (also misspelt, also with "
            f"a size), a number, ok / yes; then \"lang\" = the language you answer in: {then}; otherwise the one they show. reply, next_question and every chip "
            "are in \"lang\". One more key, \"lang_wish\", ONLY when they ask you to answer in one language from now on, whatever they write (its code), or to "
            f"follow what they speak again (\"{AUTO}\"); asking for one text or one translation in a language is not that. Else leave lang_wish out.\n")


def told(data: Any) -> dict[str, str]:
    """``shows`` / ``lang`` / ``lang_wish`` of the AI's JSON, cleaned. ``shows`` = '' when the words showed none (or nobody said)."""
    data = data if isinstance(data, dict) else {}
    wish = str(data.get("lang_wish") or "").strip().lower()
    return {k: v for k, v in (("shows", code(data.get("shows"))), ("lang", code(data.get("lang"))), ("lang_wish", AUTO if wish == AUTO else code(wish))) if v}
