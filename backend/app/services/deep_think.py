"""A bigger job, only when the person says yes (owner 2026-11-29; wording 2026-12-04): answers start on the fast
model. When the planner calls a question HARD, the reply ends with one plain line "this is a bit of a bigger job --
shall I do it fully, in detail?" and ONE chip "yes, do it fully" in the person's own language and letters. The
person never sees HOW we work (no model names, no "thinking deeper" -- owner: "we don't show the user our back
side"). Tapping the chip, typing the same words, or a bare "yes" right after that line answers the PREVIOUS
question again on the strongest model with its own thinking on (more time, more cost -- only on their yes).

Universal: no topic lists. The only words matched are the think-deeper command itself.
"""
from __future__ import annotations

import contextvars
import re
from typing import Any

_TELUGU = re.compile(r"[ఀ-౿]")
_DEVANAGARI = re.compile(r"[ऀ-ॿ]")

CHIPS = {
    "te": "అవును, పూర్తిగా చేసి ఇవ్వు",
    "te_latin": "Avunu, purthiga chesi ivvu",
    "hi": "हाँ, पूरा विस्तार से करके दो",
    "hi_latin": "Haan, poora vistaar se karke do",
    "en": "Yes, do it fully",
}

# The one line that ends a hard answer: a bigger job, asked in plain words (never how it is done).
OFFER_LINES = {
    "te": "ఇది కొంచెం పెద్ద పని. పూర్తిగా వివరంగా చేసి ఇవ్వమంటారా?",
    "te_latin": "Idi konchem pedda pani. Purthiga vivaranga chesi ivvamantara?",
    "hi": "यह थोड़ा बड़ा काम है। पूरा विस्तार से करके दूँ?",
    "hi_latin": "Yeh thoda bada kaam hai. Poora vistaar se karke doon?",
    "en": "This is a bit of a bigger job. Shall I do it fully, in detail?",
}

_ASK = re.compile(
    r"think\s+(more\s+)?deep(er|ly)?|deeper|deep\s*(ga|gaa)\s*alochi|lothu\s*ga|lothuga|లోతుగా|లోతైన|"
    r"gehr(aa|a)i\s*se|गहराई|गहरा\s*सोच|more\s+carefully|think\s+harder|"
    r"పూర్తిగా\s*(వివరంగా\s*)?చేసి|purthiga\s*(vivaranga\s*)?chesi|p(?:oo|u|uu)ra?\s*vistaar|पूरा\s*विस्तार|"
    r"do\s+it\s+fully|in\s+full\s+detail|full\s+detail",
    re.IGNORECASE)
_YES = re.compile(r"^\s*(అవును|సరే|ఓకే|చేయి|చేయండి|ok|okay|yes|ya|yeah|sure|haan|ha|हाँ|हां|ठीक\s*है|avunu|sare|"
                  r"cheyi|cheyandi|karo|kar\s*do)\s*[.!]*\s*$", re.IGNORECASE)


# Full audit 2026-12-28: "think deeper" is the most expensive answer there is. The route says whether this caller may
# have one more now (`paid_guard` row "deep"); no = the same question is answered again by the ordinary model.
_MAY: contextvars.ContextVar[Any] = contextvars.ContextVar("askodox_may_think_deeper", default=None)


def ask_first(may: Any) -> None:
    _MAY.set(may)


def may_go() -> bool:
    may = _MAY.get()
    return True if may is None else bool(may())


def asked(user_text: str, history: list[dict[str, str]] | None = None) -> bool:
    """The person's own short message says yes to the bigger job: the tapped chip, the same words typed / spoken,
    or a bare "yes" right after the offer line."""
    text = str(user_text or "").strip()
    if not text or len(text.split()) > 9:
        return False
    if _ASK.search(text):
        return True
    if not _YES.match(text):
        return False
    last = next((str(t.get("text") or "") for t in reversed(list(history or []))
                 if str(t.get("role") or "").lower() != "user"), "")
    return any(line in last for line in OFFER_LINES.values())


def _form(user_text: str, locale: str = "") -> str:
    text = str(user_text or "")
    loc = str(locale or "").lower()[:2]
    if _TELUGU.search(text):
        return "te"
    if _DEVANAGARI.search(text):
        return "hi"
    if loc == "te":
        return "te_latin"
    if loc == "hi":
        return "hi_latin"
    return "en"


def chip(user_text: str, locale: str = "") -> str:
    """The yes chip, in the letters the person typed and the conversation language."""
    return CHIPS[_form(user_text, locale)]


# An answer this long already did the job; "shall I do it fully?" under it reads as if it had not.
FULL_ANSWER = 450


def offer_line(user_text: str, locale: str = "") -> str:
    """The plain closing line of a hard answer, in the same letters as the chip."""
    return OFFER_LINES[_form(user_text, locale)]


def _asks_already(spoken: str) -> bool:
    """The answer already ends by asking the person something (one of its last two sentences is a question)."""
    sentences = [s for s in re.split(r"(?<=[.!?।])\s+|\n+", spoken.strip()) if s.strip()]
    return any("?" in s for s in sentences[-2:])


def with_offer(reply: str, user_text: str, locale: str = "") -> str:
    """The reply with the offer line added once -- before the [[more]] details, so it is seen and spoken.

    Never a second question (tester note 24, 2026-12-11): when the answer itself already ends by asking the person
    something ("how old are you?"), the line is not added -- the person answered the AI's question and the added
    "shall I do it fully?" after it made the next turn misread. The yes chip still offers the bigger job."""
    line = offer_line(user_text, locale)
    text = str(reply or "").rstrip()
    if not text or line in text:
        return text
    if _asks_already(text.split("[[more]]", 1)[0]):
        return text
    if len(text) >= FULL_ANSWER:
        return text  # the whole working is already there (rocket sum, tester 2026-12-16): the chip alone offers more
    if "[[more]]" in text:
        head, tail = text.split("[[more]]", 1)
        return head.rstrip() + "\n\n" + line + "\n[[more]]" + tail
    return text + "\n\n" + line


def chip_or_yes(user_text: str, history: list[dict[str, str]] | None = None) -> bool:
    """The person tapped the "do it fully" chip (its exact text), or said a bare yes right after the offer line --
    answers to ASKODOX's own offer. Any other wording is the planner's to judge (``redo``), never a word rule
    (owner 2026-12-11: "బోర్ ఎంత లోతుగా వేయాలి?" is a new question, not "deeper")."""
    text = " ".join(str(user_text or "").split())
    if not text:
        return False
    if text.casefold().rstrip(".!") in {chip.casefold() for chip in CHIPS.values()}:
        return True
    if not _YES.match(text):
        return False
    last = next((str(t.get("text") or "") for t in reversed(list(history or []))
                 if str(t.get("role") or "").lower() != "user"), "")
    return any(line in last for line in OFFER_LINES.values())


def previous_question(history: list[dict[str, str]] | None) -> str:
    """The person's last real question before this turn: skips only ASKODOX's own chips and bare yeses (a question
    that merely contains "deep" / a lens word is a real question)."""
    from app.services import explain_lens

    own_chips = {c.casefold() for c in CHIPS.values()} | explain_lens.chip_texts()
    for turn in reversed(list(history or [])):
        if str(turn.get("role") or "").lower() != "user":
            continue
        text = str(turn.get("text") or "").strip()
        if not text or " ".join(text.split()).casefold().rstrip(".!") in own_chips or _YES.match(text):
            continue
        if "?" not in text and len(text.split()) <= 6 and asked(text):
            continue  # an earlier short "think deeper" is a redo, not the question (skipped, never acted on)
        return text
    return ""


def should_offer(level: str, mode: str, deep: bool, fuller: bool | None = None) -> bool:
    """Offer only on HARD jobs (owner 2026-12-04: "for heavy works") that were not already the full answer, and only
    when the planner judged that a fuller version really gives more (phone test 2026-12-19: "shall I do it fully?"
    under a loan-fraud warning and a child's-fever answer made no sense). ``fuller`` None = an older caller."""
    return not deep and str(level or "") == "hard" and fuller is not False
