"""The language of the app's own buttons and pages, changed by talking (docs/designs/app-language-by-chat/).

The answers follow the language a person speaks (auto_language.py); the buttons did not. Now: said = changed at once (the AI's own field
``app_language``), and somebody who keeps talking in another language than the buttons is asked ONCE, by an ordinary line under an answer.
Code only chooses the moment to ask; the words are the AI's, and nothing changes without their yes."""
from __future__ import annotations

import json
import re
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Mapping, Optional

from app.database.reader import read_conn
from app.services import app_words, auto_language, read_script, romanized_language

WHICH = "which"  # the open question is "in which language?"
AUTO = auto_language.AUTO  # like the phone
NAMES = {"en": "English", "te": "Telugu", **{code: name.split(" (")[0] for code, name in app_words.LANGUAGES.items()}}  # what the app can show its buttons and pages in
READY = ("en", "te", *(code for code in app_words.LANGUAGES if app_words.checked(code)))  # every word is there; the others are still being written
OWN = {"te": "తెలుగు", "hi": "हिन्दी", "ta": "தமிழ்", "kn": "ಕನ್ನಡ", "ml": "മലയാളം", "mr": "मराठी", "bn": "বাংলা", "gu": "ગુજરાતી", "pa": "ਪੰਜਾਬੀ",
       "or": "ଓଡ଼ିଆ", "ur": "اردو", "as": "অসমীয়া", "en": "English"}
QUIET_DAYS = (0, 21, 90)  # before the first, the second and the third time; after that it is never asked again by itself
WAIT = 3.0  # seconds the answer may wait for the question
TALKED = 3  # so many times in a row in another language than the buttons

RULES = (
    "THE APP'S OWN LANGUAGE: the app changes the language of its buttons, menus and pages by itself when you return one more key, app_language = one of these codes: "
    + ", ".join(f"{code} {name}" for code, name in NAMES.items()) + "; or auto when they want it the same as their phone. Return it when they want the APP, its buttons, menu, screens, pages or 'everything' in a "
    "language, in any words or spelling, also when they ask how or where to change the app's language and name one, or say yes to your own question about it. "
    "The reply is then ONE short line that the buttons and pages are now in that language, said in the language THEY speak: never where to tap, no where, no app_action, no steps. "
    "Every word is ready in " + ", ".join(NAMES[code] for code in READY) + "; for any other language add that the words will change little by little. "
    "When they ask for something else in the same message, do that too, as always. Never return it for the language the buttons are in already. "
    "They want to change it and NAME no language ('change the app language'): leave the key out and ask in one line which language they want; never take the one they speak "
    "or the one it is in now. It is ONLY about the app itself: an answer, a text or a translation in a language ('tell me in Hindi', 'write this in English') is never app_language, and "
    "the payment voice has its own page, as always. "
)


def of(value: Any) -> str:
    """A language the app has, or 'auto'; '' for anything else."""
    text = str(value or "").strip().lower()
    short = re.split(r"[-_]", text)[0]
    return AUTO if text == AUTO else short if short in NAMES else next((code for code, name in NAMES.items() if name.lower() == text), "")


def line(screens: str, asked: str = "") -> str:
    """For this turn: what they are in now, and our own open question about it (``asked`` = a language, or WHICH)."""
    if screens not in NAMES:
        return ""
    if asked == WHICH:
        return (f"The app's buttons and pages are in {NAMES[screens]} now. You have just asked them in which language these should be: the language they name now is app_language, and "
                "not the language of your answers.\n")
    return f"The app's buttons and pages are in {NAMES[screens]} now.\n" + (
        f"You have just asked them whether the app's buttons and pages should be in {NAMES[asked]} too. When these words agree, in any way, return app_language = {asked} and say it is done; "
        "when they name another language, that one; when they refuse or speak of something else, leave it out and answer them.\n" if asked in NAMES else "")


# ------------------------------------------------------------------------------------------------------------------ the moment
def _connect(db: str) -> sqlite3.Connection:
    conn = auto_language._connect(db)
    have = {row[1] for row in conn.execute("PRAGMA table_info(spoken_languages)")}
    if "screens_asked" not in have:
        from app.database.columns import add_column

        add_column(conn, "ALTER TABLE spoken_languages ADD COLUMN screens_asked TEXT NOT NULL DEFAULT ''")
    return conn


def _kept(db: str, user: str) -> tuple[list[str], dict[str, Any]]:
    """(the languages of their last turns, what is known about asking). Runs on every turn: the thread's own connection, one row."""
    try:
        row = read_conn(db).execute("SELECT recent, screens_asked FROM spoken_languages WHERE user_id = ?", (user,)).fetchone()
    except sqlite3.OperationalError:  # the first turn of this server
        _connect(db).close()
        return [], {}
    try:
        kept = json.loads(row[1]) if row and row[1] else {}
    except ValueError:
        kept = {}
    return str(row[0]).split() if row else [], kept if isinstance(kept, dict) else {}


def _keep(db: str, user: str, kept: dict[str, Any]) -> None:
    with closing(_connect(db)) as conn:
        conn.execute("INSERT INTO spoken_languages(user_id, screens_asked) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET screens_asked = excluded.screens_asked",
                     (user, json.dumps(kept)))
        conn.commit()


def may_ask(kept: Mapping[str, Any], now: datetime) -> bool:
    times = int(kept.get("times") or 0)
    waits = [("since", 1), ("chosen", QUIET_DAYS[-1]), ("tried", 1), ("at", QUIET_DAYS[min(times, len(QUIET_DAYS) - 1)])]
    return times < len(QUIET_DAYS) and bool(kept.get("since")) and all(
        not kept.get(key) or now - datetime.fromisoformat(str(kept[key])) >= timedelta(days=days) for key, days in waits)


def note(db: str, user: str, now: datetime, *, asked: bool) -> None:
    """Asked: counted. Not asked after all (a bad moment, no good words, too slow): tomorrow at the earliest."""
    kept = _kept(db, user)[1]
    _keep(db, user, {**kept, "at": now.isoformat(), "times": int(kept.get("times") or 0) + 1} if asked else {**kept, "tried": now.isoformat()})


def due(db: str, user: str, words: str, screens: str, now: datetime) -> str:
    """The language they have been speaking for a while, when the buttons are in another one, they can read it and it may be asked; else ''. These
    words are not learned yet. Buttons that changed since the last turn were changed by them (in the menu or by talking): long quiet."""
    if not user or screens not in NAMES:
        return ""
    recent, kept = _kept(db, user)
    if kept.get("seen") != screens:
        _keep(db, user, {**kept, "seen": screens, **({"chosen": now.isoformat()} if kept.get("seen") else {"since": now.isoformat()})})
        return ""
    before = recent[-(TALKED - 1):]
    spoken = before[-1] if len(before) == TALKED - 1 and len(set(before)) == 1 else ""
    if spoken not in READY or spoken == screens or len(auto_language.words_of(words)) < 2 or not may_ask(kept, now):
        return ""
    script = romanized_language.script_language(words)
    if script:
        same = script == spoken or spoken in auto_language._SHARED.get(script, ())
    else:  # in English letters: an English sentence, or somebody who chose to read their own letters
        same = auto_language.shown(words) == spoken and (spoken == "en" or read_script.saved(db, user) == read_script.NATIVE)
    return spoken if same else ""


# --------------------------------------------------------------------------------------------------------------- the question
_WRITE = """ASKODOX is an app in India that people talk to. This person speaks {spoken}; the app's buttons and pages are in {screens}. You may now ask them, in {spoken}, whether the
buttons and pages should be in {spoken} too. The answers stay as they are in any case.

THEY SAID: {words}
THE APP ANSWERED: {reply}

Is this a bad moment for a small question of our own? It is when they are sad, ill, afraid, in danger, angry, in a hurry, or in the middle of something that is not finished.
Then your whole reply is {{"now": false}}

Otherwise one JSON, every line in simple spoken {spoken}, {letters}, polite, one short sentence, no name, no number, no mark:
{{"now": true, "ask": "the question, ending in ?", "yes": "said after they agree: the buttons and pages are in {spoken} now", "no": "said after they refuse: fine, it stays as it is",
"which": "said when they want another language: which language do they want, ending in ?", "chips": ["Yes", "Change", "No" as the three short words people say in {spoken}]}}"""


def write(service: Any, words: str, reply: str, spoken: str, screens: str) -> Optional[dict[str, Any]]:
    """The question and the three answers to it, or None: not now, or the words are not good enough to be shown."""
    from app.services.shop_talk import CHIPS

    told = service.write_text(_WRITE.format(spoken=NAMES[spoken], screens=NAMES[screens], words=json.dumps(words[:400], ensure_ascii=False),
                                            reply=json.dumps(reply[:900], ensure_ascii=False),
                                            letters="in English letters" if spoken == "en" else f"in {NAMES[spoken]} letters"), max_tokens=500)
    found = re.search(r"\{.*\}", str(told or ""), re.S)
    try:
        said = json.loads(found.group(0)) if found else {}
    except ValueError:
        return None
    if not isinstance(said, dict) or said.get("now") is not True:
        return None
    lines = {key: " ".join(str(said.get(key) or "").split()) for key in ("ask", "yes", "no", "which")}
    if not all(_fits(text, spoken) for text in lines.values()) or not all(asks(lines[key]) for key in ("ask", "which")):
        return None
    chips = CHIPS.get(spoken) or [" ".join(str(c).split()) for c in said.get("chips") or []]
    if len(chips) != 3 or len(set(chips)) != 3 or not all(0 < len(c) <= 20 and _fits(c, spoken) for c in chips):
        return None
    return {**lines, "chips": list(chips), "to": spoken}


def _fits(text: str, spoken: str) -> bool:
    script = romanized_language.script_language(text)
    return 0 < len(text) <= 200 and not re.search(r"\d|https?:|[\[\]{}*]", text) and (
        script is None and text.isascii() if spoken == "en" else script == spoken or spoken in auto_language._SHARED.get(script or "", ()))


def asks(text: str) -> bool:
    return str(text or "").rstrip(" *_\n").endswith(("?", "؟"))


# Answers of a talk that may still wait for a yes, or that the app shows in its own way (the same as answer_checker._may_tell).
_NOT_UNDER = {"ask_side", "clarify_need", "sums", "exact_sums", "work_talk", "act_on_option", "create_poster", "to_pay", "keep", "refuse", "shop_talk", "app_language"}


def ordinary(out: Any) -> bool:
    """An answer that is finished and has nothing else of its own on it: one more line may stand under it."""
    from app.services import prepared

    return bool(out.source == "universal_ai" and out.reply.strip() and not (
        out.transactional or out.search_ready or out.chat_card or out.app_action or out.card or out.keep or out.to_chat or out.open_page or out.shop_menu
        or out.intelligence or out.buying_guide or out.next_question or out.story_pictures or out.switch_mode or out.switch_shop or out.app_language
        or (out.entities or {}).get("offered_to_keep") or (out.entities or {}).get("waits") or out.action in _NOT_UNDER) and not prepared.asks(out.reply))


# ------------------------------------------------------------------------------------------------------------------ their answer
def just_asked(state: Mapping[str, Any], last: str) -> bool:
    from app.services import shop_talk

    return bool(state.get("ask")) and shop_talk._bare(state["ask"]) in shop_talk._bare(last)


def heard(state: Mapping[str, Any], words: str, last: str) -> str:
    """'yes' / 'change' / 'no' to the question, when it is the last thing they read; '' = something else (the AI hears it)."""
    from app.services import shop_talk

    if not just_asked(state, last) or state.get("to") == WHICH:
        return ""
    said = re.sub(r"[.!,।\s]+", " ", str(words or "")).strip().casefold()
    yes, change, no = (str(c).casefold() for c in (*(state.get("chips") or ()), "", "", "")[:3])
    return "yes" if said in shop_talk._YES | {yes} else "no" if said in shop_talk._NO | {no} else "change" if said in shop_talk._EDIT | {change} else ""


def choices(spoken: str, screens: str) -> list[str]:
    """After "change": a few languages by their own names; any other is said."""
    return [OWN[code] for code in dict.fromkeys((spoken, "hi", "en", "te")) if code != screens][:3]


def today() -> datetime:
    return datetime.now(timezone.utc)
