"""Words the voice reads aloud (owner 2026-12-09).

A "/" between two words ("షాప్ / టేబుల్", "Buy / Sell") was read out as "slash" / "అడ్డగీత". On the screen it means
"or", so the voice says the word "or" in the reply's language. Numbers, rates and dates keep their "/" ("₹160/kg",
"12/12"), and links are left alone.
"""
from __future__ import annotations

import re

OR_WORD = {
    "te": "లేదా", "hi": "या", "en": "or", "ta": "அல்லது", "kn": "ಅಥವಾ", "ml": "അല്ലെങ്കിൽ", "mr": "किंवा",
    "bn": "অথবা", "gu": "અથવા", "pa": "ਜਾਂ", "or": "କିମ୍ବା", "ur": "یا", "as": "বা",
}

_SCRIPT_LANG = [
    (re.compile(r"[ఀ-౿]"), "te"), (re.compile(r"[஀-௿]"), "ta"),
    (re.compile(r"[ಀ-೿]"), "kn"), (re.compile(r"[ഀ-ൿ]"), "ml"),
    (re.compile(r"[ঀ-৿]"), "bn"), (re.compile(r"[઀-૿]"), "gu"),
    (re.compile(r"[਀-੿]"), "pa"), (re.compile(r"[଀-୿]"), "or"),
    (re.compile(r"[؀-ۿ]"), "ur"), (re.compile(r"[ऀ-ॿ]"), "hi"),
]

# A "/" with a letter or vowel sign (not a digit, not another "/") on both sides; spaces around it are allowed.
_SLASH = re.compile(r"(?<=[^\s\d/₹.,])[ \t]*/[ \t]*(?=[^\s\d/])")


def _language(text: str, locale: str) -> str:
    code = (locale or "").split("-")[0].split("_")[0].lower()
    if code in OR_WORD:
        return code
    for pattern, lang in _SCRIPT_LANG:
        if pattern.search(text):
            return lang
    return "en"


def for_voice(text: str, locale: str = "") -> str:
    """The text as the voice should say it."""
    if "/" not in (text or ""):
        return text or ""
    word = OR_WORD[_language(text, locale)]
    parts = re.split(r"(\S*://\S*)", text)  # links stay as they are
    return "".join(part if "://" in part else _SLASH.sub(f" {word} ", part) for part in parts)
