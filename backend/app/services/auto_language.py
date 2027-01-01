"""The answer comes in the language the person is speaking; there is no setting for it.

Owner 2027-01-01, on his phone: "frize konali" (Telugu: I want to buy a fridge) and "dep frezee" were answered in English. "In Claude the
language changes by itself; put it in that mode, then everybody can speak in the language they want."

Before, a word table or the language picked in the menu decided. Now an AI hears it: one very small call of its own (``Hearing``), beside the
others, only for words code cannot be sure of (an Indian script, a clear table hit and a whole English sentence need none). It was first asked
of the big answering call itself; that one has forty thousand words to follow and forgot this one (real model: 20 of 32 right).

What was heard is remembered as the person's usual language (codes of their last turns, never their words), so words that show none
("dep frezee", "Samsung 253L", "ok") keep it, in a new chat too; a wish said in words ("always answer in Hindi") is kept until they say
otherwise. The phone's language is the last resort.
"""
from __future__ import annotations

import json
import re
import sqlite3
import threading
from contextlib import closing
from typing import Any, Iterable, Mapping

from app.services import romanized_language

KEEP_LETTERS = "keep_letters"  # told to the writer: a name or a number typed in a talk in Telugu letters does not change the letters
NAMES = {"en": "English", "te": "Telugu", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "bn": "Bengali", "mr": "Marathi",
         "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu", "as": "Assamese", "mni": "Manipuri", "sat": "Santali"}
TURNS_KEPT = 12
AUTO = "auto"
WAIT = 2.5  # seconds an answer may wait to know its language
_SHARED = {"hi": ("mr",), "bn": ("as",)}  # one script, two languages
_BARE = {"ok", "okay", "k", "yes", "no", "hi", "hii", "hello", "hey", "thanks", "thank", "you", "hmm", "good", "super", "bye"}


def words_of(text: Any) -> list[str]:
    """Words of two letters and more, in any script (a Telugu or Hindi word is letters AND signs; no numbers)."""
    return [w for w in re.findall(r"[^\s.,!?;:()\[\]{}\"'`/\\|_+=*&#@₹-]{2,}", str(text or "").lower()) if not w[0].isdigit()]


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
    spoken = code(spoken) if len(words_of(words)) >= 2 else ""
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


# -------------------------------------------------------------------------------------------------------- what code knows
def shown(text: str) -> str:
    """The language these words show by themselves, as far as a table knows; '' for 'ok', a number, a product name."""
    found = romanized_language.detect(text)
    if found:
        return found
    words = re.findall(r"[a-z]+", str(text or "").lower())
    return "en" if len(words) >= 5 and sum(w in romanized_language.ENGLISH for w in words) * 2 >= len(words) else ""


def settled(text: str, known: str = "") -> str:
    """Only what needs no AI: an Indian script, a clear table hit, a whole English sentence. '' = somebody has to listen."""
    script = romanized_language.script_language(text)
    if script:
        return known if known in _SHARED.get(script, ()) else script if script not in _SHARED or known == script else ""
    points = sorted(romanized_language.scores(text).values(), reverse=True)
    if points and points[0] >= 5 and (len(points) == 1 or points[0] >= points[1] + 2):
        return romanized_language.romanized_language(text) or ""
    return "en" if not points and shown(text) == "en" else ""


def of_talk(history: Iterable[Mapping[str, Any]]) -> str:
    """What the person spoke last in this talk."""
    return next((found for turn in reversed(list(history or [])) if str(turn.get("role") or "") == "user" and (found := shown(str(turn.get("text") or "")))), "")


def wrote_native(history: Iterable[Mapping[str, Any]]) -> bool:
    """Their last words before these were in an Indian script: a product name typed now does not change the letters they read."""
    said = [str(t.get("text") or "") for t in history or [] if str(t.get("role") or "") == "user" and words_of(t.get("text"))]
    return bool(said) and romanized_language.script_language(said[-1]) is not None


def keep(db: str, user: str, history: Iterable[Mapping[str, Any]], phone: str, earlier: Any = None) -> tuple[str, str, bool]:
    """(their wish, the language to keep when the words show none, do we know it from THEM): this talk, their usual one, what they asked
    ASKODOX before, the phone. ``earlier`` = gives lines they wrote before this was kept; asked only for somebody nothing is known about."""
    wish, usual, known = remembered(db, user)
    here = of_talk(history)
    if not (wish or here or usual or known) and user and callable(earlier):
        usual = most([found for line in reversed(list(earlier() or [])) if (found := romanized_language.detect(str(line)))])
    mine = wish or here or usual
    return wish, mine or code(phone), bool(mine)


# ------------------------------------------------------------------------------------------------------- who listens
_LISTEN = """In which language is this person in India speaking? People type Telugu, Hindi, Tamil and the others in English letters, misspelt and cut short, mixed
with English product words. Judge the words around the product name; one verb or its ending is enough:
Telugu -ali, -andi, -undi, -unna (fan konali, pettali) | Hindi -na hai, -na h, chahiye (fan lagana hai) | Tamil -num, -anum, vendum (fan venum, podanum) | Kannada -beku,
-beku always, ide (fan beku, hakbeku) | Malayalam -anam, venam (fan venam, idanam) | Bengali -bo, lagbe, korbo (fan lagbe) | Marathi pahije, -aycha, aahe (fan pahije) |
Gujarati joie, -vu che (fan joie che) | Punjabi chahida, -na e (fan chahida). Every language is its own: never Telugu by habit.
{before}THE MESSAGE: {words}

Your whole reply is this one JSON, no other word before or after it: {{"shows": "", "wish": ""}}
shows = {codes}; en only for words that really are English speech ("show me a fan", "how much"); none when it is just a product, brand, model or place name (also
misspelt, also with a size: "celing fen", "Bajaj 1200mm"), a number, ok or yes: anybody could have typed that.
wish = the code ONLY when they ask that all answers come in one language from now on; "auto" when they ask for answers in whatever they speak again; else "".
Asking for one text, one translation or one answer in a language is no wish."""


def _prompt(words: str, history: Iterable[Mapping[str, Any]]) -> str:
    said = [" ".join(str(t.get("text") or "").split())[:160] for t in history or [] if str(t.get("role") or "") == "user"][-3:]
    before = "THEY WROTE BEFORE (only to understand, the answer is about the message):\n" + "\n".join(f"- {t}" for t in said if t) + "\n" if any(said) else ""
    return _LISTEN.format(before=before, words=json.dumps(" ".join(str(words or "").split())[:400], ensure_ascii=False), codes=" / ".join(c for c in NAMES if c not in ("mni", "sat")))


def _told(raw: Any) -> dict[str, str]:
    found = re.search(r"\{.*\}", str(raw or ""), re.S)
    try:
        data = json.loads(found.group(0)) if found else {}
    except ValueError:
        data = {}
    if not found:  # it explained instead ("... is Hindi written in Roman script"): the language it names first
        at = {c: where for c, name in NAMES.items() if (where := str(raw or "").find(f"is {name}")) >= 0}
        data = {"shows": min(at, key=at.get)} if at else {}  # type: ignore[arg-type]
    wish = str(data.get("wish") or "").strip().lower()
    return {"shows": code(data.get("shows")), "wish": AUTO if wish == AUTO else code(wish)}


class Hearing:
    """The small call, on its way beside everything else. Never raises; no answer in time = the words showed nothing."""

    def __init__(self, ask: Any, words: str, history: Any, wished: str = "") -> None:
        from app.services.ai_usage_meter import carry

        self.wished, self.heard = wished, {}  # type: str, dict[str, str]
        prompt = _prompt(words, history)

        def listen() -> None:
            try:
                self.heard = _told(ask(prompt))
            except Exception:  # noqa: BLE001
                self.heard = {}

        self._thread = threading.Thread(target=carry(listen), name="hearing", daemon=True)
        self._thread.start()

    def result(self, wait: float = WAIT) -> dict[str, str]:
        self._thread.join(wait)
        return self.heard

    def language(self, wait: float = WAIT) -> str:
        """What to answer in because of these words: a wish said now, else what they show ('' = keep). An older wish stays over what they show."""
        heard = self.result(wait)
        wish = heard.get("wish") or ""
        return wish if wish and wish != AUTO else "" if self.wished and wish != AUTO else heard.get("shows") or ""


def listener(service: Any, words: str, history: Any, *, wished: str = "", known: str = "") -> Hearing | None:
    """Starts to listen when code cannot be sure; None = nothing to hear, or nobody to ask."""
    ask = getattr(service, "_call_claude", None)
    if ask is None or not getattr(service, "anthropic_api_key", ""):
        return None
    said = words_of(words)
    if not said or all(w in _BARE for w in said):
        return None
    if not romanized_language.names_a_language(words) and (wished or settled(words, known)):
        return None
    return Hearing(lambda prompt: ask(prompt, max_tokens=60, timeout=5.0), words, history, wished)
