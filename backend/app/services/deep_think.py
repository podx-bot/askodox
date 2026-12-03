"""Think deeper (owner 2026-11-29): answers start on the fast model; when a question is hard (the planner called it
hard, or it is an advice / decision ask) the reply offers ONE chip "think deeper?" in the person's own language and
letters. Tapping it sends the chip text back; that turn answers the PREVIOUS question again on the strongest model
with its own thinking switched on (more time, more cost -- only when the person asks for it).

Universal: no topic lists. The only words matched are the think-deeper command itself.
"""
from __future__ import annotations

import re

_TELUGU = re.compile(r"[ఀ-౿]")
_DEVANAGARI = re.compile(r"[ऀ-ॿ]")

CHIPS = {
    "te": "ఇంకా లోతుగా ఆలోచించి చెప్పు",
    "te_latin": "Inka lothuga alochinchi cheppu",
    "hi": "और गहराई से सोचकर बताओ",
    "hi_latin": "Aur gehraai se sochkar batao",
    "en": "Think deeper",
}

_ASK = re.compile(
    r"think\s+(more\s+)?deep(er|ly)?|deeper|deep\s*(ga|gaa)\s*alochi|lothu\s*ga|lothuga|లోతుగా|లోతైన|"
    r"gehr(aa|a)i\s*se|गहराई|गहरा\s*सोच|more\s+carefully|think\s+harder",
    re.IGNORECASE)


def asked(user_text: str) -> bool:
    """The person's own short message asks to think deeper (a tapped chip, or the same words typed / spoken)."""
    text = str(user_text or "").strip()
    if not text or len(text.split()) > 9:
        return False
    return bool(_ASK.search(text))


def chip(user_text: str, locale: str = "") -> str:
    """The offer chip, in the letters the person typed and the conversation language."""
    text = str(user_text or "")
    loc = str(locale or "").lower()[:2]
    if _TELUGU.search(text):
        return CHIPS["te"]
    if _DEVANAGARI.search(text):
        return CHIPS["hi"]
    if loc == "te":
        return CHIPS["te_latin"]
    if loc == "hi":
        return CHIPS["hi_latin"]
    return CHIPS["en"]


def previous_question(history: list[dict[str, str]] | None) -> str:
    """The person's last real question before this turn (never an earlier think-deeper ask)."""
    for turn in reversed(list(history or [])):
        if str(turn.get("role") or "").lower() != "user":
            continue
        text = str(turn.get("text") or "").strip()
        if text and not asked(text) and not _is_lens(text):
            return text
    return ""


def _is_lens(text: str) -> bool:
    from app.services import explain_lens

    return explain_lens.lens_of(text) is not None


def should_offer(level: str, mode: str, deep: bool) -> bool:
    """Offer the chip only on hard / advice answers that were not already the deep answer."""
    return not deep and (str(level or "") == "hard" or str(mode or "") == "advice")
