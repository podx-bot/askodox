"""Which LETTERS this person reads (owner 2026-12-16: "everyone as they like -- I type in English letters, but I can
read only Telugu letters"). How someone types never tells how they read, so nobody is forced either way:

* no choice yet -> the answer comes in the letters they typed (as before) with ONE chip that offers the other letters;
* the chip, or saying it in any words ("telugu lo rayi", "I can't read this, write in Telugu letters" -> the AI's own
  field ``letters``), is remembered for this person from then on, until they say otherwise;
* the chip's turn also gives the last answer again in those letters.

Signed in = kept with the account (and deleted with it); a guest = the last chip in this chat counts. All languages.
"""
from __future__ import annotations

import re
import sqlite3
from typing import Any, Iterable

from app.services import romanized_language

NATIVE, LATIN = "native", "latin"
# what the brain's prompts see (one more capability, so every prompt builder already has it)
CAPS = {NATIVE: "read_native", LATIN: "read_latin"}

CHIPS: dict[str, str] = {
    "te": "తెలుగు అక్షరాల్లో చెప్పు", "hi": "हिंदी अक्षरों में बताओ", "ta": "தமிழ் எழுத்தில் சொல்லுங்கள்", "kn": "ಕನ್ನಡ ಅಕ್ಷರದಲ್ಲಿ ಹೇಳಿ",
    "ml": "മലയാളം അക്ഷരത്തിൽ പറയൂ", "bn": "বাংলা অক্ষরে বলো", "mr": "मराठी अक्षरांत सांगा", "gu": "ગુજરાતી અક્ષરમાં કહો",
    "pa": "ਪੰਜਾਬੀ ਅੱਖਰਾਂ ਵਿੱਚ ਦੱਸੋ", "or": "ଓଡ଼ିଆ ଅକ୍ଷରରେ କୁହ", "ur": "اردو حروف میں بتائیں",
}
LATIN_CHIPS: dict[str, str] = {"te": "English letters lo cheppu", "hi": "English letters mein batao"}
LATIN_CHIP = "Write in English letters"


def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path)
    conn.execute("CREATE TABLE IF NOT EXISTS read_letters (user_id TEXT PRIMARY KEY, script TEXT NOT NULL, "
                 "updated_at TEXT DEFAULT CURRENT_TIMESTAMP)")
    return conn


def save(db_path: str, user_id: str, script: str) -> None:
    if not user_id or script not in CAPS:
        return
    conn = _connect(db_path)
    try:
        conn.execute("INSERT OR REPLACE INTO read_letters(user_id, script) VALUES(?,?)", (user_id, script))
        conn.commit()
    finally:
        conn.close()


def saved(db_path: str, user_id: str) -> str:
    if not user_id:
        return ""
    conn = _connect(db_path)
    try:
        row = conn.execute("SELECT script FROM read_letters WHERE user_id=?", (user_id,)).fetchone()
    finally:
        conn.close()
    return str(row[0]) if row and row[0] in CAPS else ""


def tapped(text: Any) -> str:
    """The choice of a chip ASKODOX showed, when the whole message IS that chip."""
    said = " ".join(str(text or "").split()).casefold()
    if said in {c.casefold() for c in CHIPS.values()}:
        return NATIVE
    if said in {c.casefold() for c in (*LATIN_CHIPS.values(), LATIN_CHIP)}:
        return LATIN
    return ""


def choice(db_path: str, user_id: str, user_words: str, history: Iterable[dict[str, Any]]) -> str:
    """This person's letters now: the chip just tapped, else what they chose earlier, else a chip in this chat."""
    now = tapped(user_words)
    if now:
        return now
    try:
        kept = saved(db_path, user_id)
    except sqlite3.Error:
        kept = ""
    if kept:
        return kept
    for turn in reversed(list(history or [])):
        if str(turn.get("role") or "") == "user" and (earlier := tapped(turn.get("text"))):
            return earlier
    return ""


# Words about letters / reading, in any spelling. They only STOP a wrong "letters" field: on 2026-12-17 the model filled it
# from the letters a message was TYPED in, that was kept as the person's choice, and a question asked in Telugu script came
# back in English letters. (The table name changed with it, so choices guessed that way are gone.)
_ABOUT_LETTERS = re.compile(
    r"letter|script|lipi|akshar|aksar|read|chadav|chadiv|padh|padi|likh|raay|raas|\brayi|font|language|bhasha"
    r"|అక్షర|లిపి|చదవ|చదివ|రాయి|రాయండి|భాష|अक्षर|लिपि|पढ़|पढ|लिख|भाषा|எழுத்|படிக்க|மொழி|ಅಕ್ಷರ|ಓದ|ಭಾಷೆ"
    r"|അക്ഷര|വായ|ഭാഷ|অক্ষর|পড়|ভাষা|અક્ષર|વાંચ|ભાષા|ਅੱਖਰ|ਪੜ੍ਹ|ਭਾਸ਼ਾ|ଅକ୍ଷର|ପଢ|ଭାଷା|حروف|پڑھ|زبان", re.IGNORECASE)


def really_asked(user_words: str) -> bool:
    """The message itself talks about letters, reading or a language (not just typed in some letters)."""
    words = str(user_words or "")
    return bool(_ABOUT_LETTERS.search(words)) or romanized_language.names_a_language(words)


def language_of(user_words: str, locale: Any) -> str:
    """The Indian language of this turn ("" = English or unknown: no letters to choose)."""
    code = (romanized_language.script_language(user_words) or romanized_language.romanized_language(user_words)
            or str(locale or "").lower().split("-")[0].split("_")[0])
    return code if code in CHIPS else ""


def offer(user_words: str, locale: Any, reply: str, heard: str = "") -> str:
    """The one chip to show to someone who typed an Indian language in English letters and has not chosen yet. ``heard`` = the language
    the AI says it is (auto_language.py): it knows words no table has."""
    if romanized_language.script_language(user_words):
        return ""
    typed = (heard if heard in CHIPS and len(re.findall(r"[A-Za-z]{2,}", str(user_words or ""))) >= 2 else "") or romanized_language.romanized_language(user_words)
    # Owner test 2026-12-17: "1500 rupayala lopu pressure cooker chupinchu" was not recognised, the answer came in English
    # letters and no chip was shown -- the answer's own letters and language tell it too.
    if not typed and not mostly_native(reply):
        typed = romanized_language.romanized_language(str(reply or ""))
        own = str(locale or "")[:2].lower()
        # "avunu" alone tells nothing and a short Telugu answer in English letters looked Punjabi: theirs is the surer one (real model 2027-01-02).
        typed = own if typed and own in CHIPS and own != "en" else typed
    if not typed:
        return ""
    lang = typed if typed in CHIPS else language_of(user_words, locale)
    if not lang or not str(reply or "").strip():
        return ""
    return LATIN_CHIPS.get(lang, LATIN_CHIP) if mostly_native(reply) else CHIPS[lang]


def mostly_native(reply: str) -> bool:
    native = sum(1 for ch in str(reply or "") if any(a <= ord(ch) <= b for a, b, _ in romanized_language.SCRIPTS))
    return native > len(re.findall(r"[A-Za-z]", re.sub(r"https?://\S+", " ", str(reply or ""))))


def to_native(service: Any, user_words: str, locale: Any, reply: str) -> str:
    """Someone who reads only native letters never gets an answer in English letters: ONE rewrite when the model
    slipped. Kept only when it really came in native letters and no line was lost."""
    lang = language_of(user_words, locale)
    if not lang or len(str(reply or "")) < 12 or mostly_native(reply) or not hasattr(service, "write_text"):
        return reply
    from app.services.universal_ai_assistant_service import _LANGUAGE_NAMES

    name = _LANGUAGE_NAMES.get(lang, lang)
    try:
        second = str(service.write_text(
            f"Write the SAME answer in {name}, in {name}'s own native script (the person cannot read English letters). Keep "
            "the meaning, order, line breaks, markdown, [[more]], the tags [ok] [caution] [risk], numbers, links and brand "
            "names. Everyday spoken words. Output only the rewritten answer.\n\nANSWER:\n" + reply, max_tokens=2500) or "").strip()
    except Exception:  # noqa: BLE001 - the first answer is still an answer
        return reply
    good = mostly_native(second) and second.count("[[more]]") == reply.count("[[more]]") and len(second) > 0.4 * len(reply)
    return second if good else reply
