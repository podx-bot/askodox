"""Read an Indian language typed in English letters in its own script before the brain answers.

Owner 2026-11-29: "kotta tiffin centre ki 8 perlu" was read as Kottayam (a town) -- the small model guesses the
meaning of English-letter words. Fixing word by word is impossible (lakhs of words, 20+ languages), so the message is
first converted into its native script (Sarvam transliteration: one cheap call, no AI credits, no word list) and the
brain gets BOTH: the person's own words and the same message in native script ("కొత్త టిఫిన్ సెంటర్"), where the
meaning is plain. The reply script rules do not change. Best effort: no key / slow / error = nothing added.
"""
from __future__ import annotations

import logging
from collections import OrderedDict
from typing import Any

import httpx

from app.services import romanized_language

logger = logging.getLogger(__name__)

URL = "https://api.sarvam.ai/transliterate"
TIMEOUT_SECONDS = 2.5
_CODES = {"te": "te-IN", "hi": "hi-IN", "ta": "ta-IN", "kn": "kn-IN", "ml": "ml-IN", "bn": "bn-IN",
          "mr": "mr-IN", "gu": "gu-IN", "pa": "pa-IN", "od": "od-IN", "or": "od-IN"}
_CACHE: "OrderedDict[tuple[str, str], str]" = OrderedDict()
_CACHE_MAX = 2000


_LATIN = __import__("re").compile(r"[A-Za-z]{2,}")


def language_of(text: str, locale: str = "") -> str | None:
    """The Indian language of an English-letter message, else None. The word detector first; when it has no clear
    answer (it misses many real sentences: "kotta tiffin centre ki ..."), the person's own conversation language,
    unless the message is mostly plain English words. Native script / too short = None."""
    words = str(text or "")
    if romanized_language.script_language(words):
        return None
    latin = [w.lower() for w in _LATIN.findall(words)]
    if len(latin) < 2:
        return None
    lang = romanized_language.romanized_language(words)
    if lang in _CODES:
        return lang
    code = str(locale or "").strip().lower().replace("_", "-").split("-")[0]
    if code not in _CODES:
        return None
    english = sum(1 for w in latin if w in romanized_language.ENGLISH)
    return code if english * 10 < len(latin) * 7 else None


def read(api_key: str, text: str, locale: str = "", *, post: Any = None) -> str:
    """The message in its native script, or "" (never raises)."""
    key, words = str(api_key or "").strip(), str(text or "").strip()[:1000]
    lang = language_of(words, locale)
    if not key or not words or not lang:
        return ""
    cache_key = (lang, words)
    if cache_key in _CACHE:
        _CACHE.move_to_end(cache_key)
        return _CACHE[cache_key]
    try:
        response = (post or httpx.post)(URL, json={"input": words, "source_language_code": "en-IN",
                                                    "target_language_code": _CODES[lang]},
                                        headers={"api-subscription-key": key}, timeout=TIMEOUT_SECONDS)
        if getattr(response, "status_code", 0) != 200:
            logger.warning("ASKODOX ROMANIZED READ status=%s", getattr(response, "status_code", 0))
            return ""
        native = str((response.json() or {}).get("transliterated_text") or "").strip()
    except Exception as exc:  # noqa: BLE001 -- best effort
        logger.warning("ASKODOX ROMANIZED READ failed: %s", type(exc).__name__)
        return ""
    if not native or native == words:
        return ""
    _CACHE[cache_key] = native
    if len(_CACHE) > _CACHE_MAX:
        _CACHE.popitem(last=False)
    return native


MEANS = "In plain English: "  # auto_language.py understood the words already; no second call


def prompt_block(reading: str) -> str:
    if not str(reading or "").strip():
        return ""
    if str(reading).startswith(MEANS):
        return ("WHAT THE PERSON MEANS, understood from their short or misspelt words (answer THIS; the reply still follows the reply language): "
                f"{str(reading)[len(MEANS):].strip()[:300]}\n")
    return ("THE SAME MESSAGE IN ITS OWN SCRIPT (machine transliteration of the person's English letters, use it to "
            "UNDERSTAND the words: read each word as an ordinary word of their language first, never as a town, brand "
            "or name unless it clearly is one; it may have small spelling slips; your reply still follows the reply "
            f"language and script rules): {str(reading).strip()[:1000]}\n")
