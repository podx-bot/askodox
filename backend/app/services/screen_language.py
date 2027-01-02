"""The language of the app's own buttons and pages, changed by talking (docs/designs/app-language-by-chat/).

The answers follow the language a person speaks (auto_language.py); the buttons did not. Now: said = changed at once (the small AI that hears the
language of every turn hears this too: its field ``app``), and somebody who keeps talking in another language than the buttons is asked ONCE, by an ordinary line under an answer.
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
from app.services.pos_payment_alerts import LANGUAGES as VOICES  # the voice that says payments speaks these

ASK = "ask"  # they want another one and did not say which
AUTO = auto_language.AUTO  # like the phone
NAMES = {"en": "English", "te": "Telugu", **{code: name.split(" (")[0] for code, name in app_words.LANGUAGES.items()}}  # what the app can show its buttons and pages in
READY = ("en", "te", *(code for code in app_words.LANGUAGES if app_words.checked(code)))  # every word is there; the others are still being written
OWN = {"te": "తెలుగు", "hi": "हिन्दी", "ta": "தமிழ்", "kn": "ಕನ್ನಡ", "ml": "മലയാളം", "mr": "मराठी", "bn": "বাংলা", "gu": "ગુજરાતી", "pa": "ਪੰਜਾਬੀ",
       "or": "ଓଡ଼ିଆ", "ur": "اردو", "as": "অসমীয়া", "en": "English"}
QUIET_DAYS = (0, 21, 90)  # before the first, the second and the third time; after that it is never asked again by itself
WAIT = 3.0  # seconds the answer may wait for the question
TALKED = 3  # so many times in a row in another language than the buttons


def voice_of(value: Any) -> str:
    """A language the voice that says payments speaks, or 'ask'; '' for anything else."""
    text = str(value or "").strip().lower()
    return ASK if text == ASK else found if (found := of(text)) in VOICES else ""


def of(value: Any) -> str:
    """A language the app has, or 'auto'; '' for anything else."""
    text = str(value or "").strip().lower()
    short = re.split(r"[-_]", text)[0]
    return AUTO if text == AUTO else short if short in NAMES else next((code for code, name in NAMES.items() if name.lower() == text), "")


_SAY = """Say this to somebody in India, in {spoken}, {letters}: {what}
One short, simple, friendly spoken sentence, the way people say it there, not word for word. No name, no number, no mark, nothing about menus or taps. Your whole reply is that sentence."""
_PLAIN = {"te": ("సరే, యాప్ బటన్లు, పేజీలు ఇప్పుడు {0} భాషలో ఉన్నాయి.", "యాప్ బటన్లు, పేజీలు ఏ భాషలో కావాలి?", "సరే, ఇక పేమెంట్ వస్తే {0} భాషలో చెప్తాను.", "పేమెంట్ వస్తే ఏ భాషలో చెప్పాలి?"),
          "hi": ("ठीक है, ऐप के बटन और पेज अब {0} में हैं।", "ऐप के बटन और पेज किस भाषा में चाहिए?", "ठीक है, अब पेमेंट आने पर {0} में बोलूँगा।", "पेमेंट आने पर किस भाषा में बोलूँ?"),
          "en": ("Done, the app's buttons and pages are in {0} now.", "Which language would you like the app's buttons and pages in?", "Done, I will say payments in {0} from now on.",
                 "Which language should I say payments in?")}
# What the voice of a shop's payments does, when it is not changed with the phone's (only its owner may, and one shop at a time).
STAYS = {"owner": " The payments of the shop stay in the language its owner chose.", "which": " For a shop of theirs they say the same while they are in that shop."}


def say(service: Any, to: str, screens: str, spoken: str, native: bool, pays: str = "", stays: str = "") -> str:
    """The whole answer when they asked for nothing else: one sentence of the small AI. The big call kept explaining where to tap (real model 2027-01-02).
    ``pays`` = the voice that says payments gets this language (or 'ask'); ``stays`` = see STAYS."""
    name = "the language of their phone" if to == AUTO else NAMES.get(to, "")
    what = "" if not to else "ask them in which language they want the app's buttons and pages." if to == ASK else (
        f"the app's buttons and pages are in {name} already." if to == screens else f"okay, the app's buttons and pages are in {name} now." + (
            "" if to in (AUTO, *READY) else " The words will change little by little."))
    if pays and to != ASK:
        voice = "in which language should I tell you when a payment comes in?" if pays == ASK else (
            f"okay, from now on I will tell you in {NAMES[pays]} when a payment comes in." + STAYS.get(stays, ""))
        what = f"{what} {voice}".strip()
    spoken = spoken if spoken in NAMES else "en"
    letters = f"in {NAMES[spoken]} letters" if native and spoken != "en" else "in English letters, the way people type it on a phone" if spoken != "en" else "in English letters"
    try:
        told = " ".join(str(service.write_text(_SAY.format(spoken=NAMES[spoken], letters=letters, what=what), max_tokens=200) or "").split()).strip('"“”')
        script = romanized_language.script_language(told)
        if 0 < len(told) <= 220 and not re.search(r'[☰:"“”]|letters', told) and (script is not None) == (native and spoken != "en") and (ASK not in (to, pays) or asks(told)):
            return told
    except Exception:  # noqa: BLE001
        pass
    done, which, paid, which_voice = _PLAIN.get(spoken if native else "en", _PLAIN["en"])
    if to == ASK or (pays == ASK and not to):
        return which if to == ASK else which_voice
    return " ".join([*([done.format(OWN.get(to) or NAMES.get(to) or "the phone's language")] if to else []),
                     *([which_voice] if pays == ASK else [paid.format(OWN.get(pays) or NAMES[pays])] if pays else [])])


def voice_line(pays: str, stays: str = "") -> str:
    """What the brain is told about the voice that says payments, when they asked for something else too."""
    if not pays:
        return ""
    if pays == ASK:
        return "THE VOICE THAT SAYS PAYMENTS: they want it in another language and have not said which: ask that in one short line of `reply`; no app_action for it.\n"
    return (f"THE VOICE THAT SAYS PAYMENTS: they want it in {NAMES[pays]}; the app does that this very moment.{STAYS.get(stays, '')} Say so in ONE short line of `reply`, in the language THEY "
            "speak; never where to tap, no app_action for it. What else they asked for in the same message you do as always.\n")


def line(to: str, screens: str) -> str:
    """What the brain is told when they asked for something else too. ``to`` = a language, AUTO or ASK."""
    if to == ASK:
        return ("THE APP'S OWN LANGUAGE: they want to change the language of the app's buttons and pages and have not said to which one. `reply` is ONE short line that asks which language, in "
                "the language they speak; never where to tap, no where, no app_action, no steps, no suggestions of your own.\n")
    if to not in NAMES and to != AUTO:
        return ""
    name = "the language of their phone" if to == AUTO else NAMES[to]
    done = f"They are in {name} already: say so." if to == screens else f"The app puts them in {name} this very moment: say that it is done." + (
        "" if to in (AUTO, *READY) else " The words will change little by little: say that too.")
    return (f"THE APP'S OWN LANGUAGE: they want the app's buttons and pages in {name}. {done} That is ONE short line of `reply`, in the language THEY speak, not in {name} unless they speak it; "
            "never where to tap, no where, no app_action, no steps, and do not speak of the language of your answers. What else they asked for in the same message you do as always.\n")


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

Otherwise one JSON, every line in simple spoken {spoken}, {letters}, polite, one short sentence of at most 12 words, no name, no number, no mark:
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
def heard(state: Mapping[str, Any], words: str, last: str) -> str:
    """'yes' / 'change' / 'no' to the question, when it is the last thing they read; '' = something else (the AI hears it)."""
    from app.services import shop_talk

    if not state.get("ask") or shop_talk._bare(state["ask"]) not in shop_talk._bare(last):
        return ""
    said = re.sub(r"[.!,।\s]+", " ", str(words or "")).strip().casefold()
    yes, change, no = (str(c).casefold() for c in (*(state.get("chips") or ()), "", "", "")[:3])
    return "yes" if said in shop_talk._YES | {yes} else "no" if said in shop_talk._NO | {no} else "change" if said in shop_talk._EDIT | {change} else ""


def choices(spoken: str, screens: str) -> list[str]:
    """After "change": a few languages by their own names; any other is said."""
    return [OWN[code] for code in dict.fromkeys((spoken, "hi", "en", "te")) if code != screens and code in OWN][:3]


def today() -> datetime:
    return datetime.now(timezone.utc)
