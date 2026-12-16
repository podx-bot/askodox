"""The answer is written in the letters the person typed in.

Owner 2026-11-29 (chat-quality run, Tenglish): a person who types Telugu / Hindi in ENGLISH letters
("sign in lo OTP raavatledu") still got the answer in Telugu / Hindi script about one time in three, even
after the prompt rule said otherwise -- the small model sometimes ignores it. This is the safety net behind
that rule, universal for every language and every topic (no word list, no category):

* ``mismatch`` -- the person's own words hold NO native-script letter, and the answer holds native-script
  letters (all of it, or a few words mixed into English letters). Pure letter counting; nothing is guessed from words.
* ``rewrite`` -- ONE extra model call, only when the check above fires, asks the model to write the SAME
  answer in English letters (the language the person typed in, or plain English when they typed English).
  The rewrite is used only when it is clean (no native letters left, same length range, same ``[[more]]``
  mark and ``[ok]`` / ``[caution]`` / ``[risk]`` tags); otherwise the first answer stays as it was.
"""
from __future__ import annotations

import logging
import re

from app.services import romanized_language

logger = logging.getLogger(__name__)

_MARK = "[[more]]"
_TAG = re.compile(r"\[(?:ok|caution|risk)\]", re.I)
_WORDS = re.compile(r"[A-Za-z]{2,}")
_URL = re.compile(r"https?://\S+")


def _native_letters(text: str) -> int:
    count = 0
    for ch in text:
        code = ord(ch)
        for start, end, _lang in romanized_language.SCRIPTS:
            if start <= code <= end:
                count += 1
                break
    return count


def mismatch(user_words: str, reply: str) -> bool:
    """True when the person typed in English letters and the answer is mostly in a native script."""
    typed = str(user_words or "")
    answer = _URL.sub(" ", _TAG.sub(" ", str(reply or "").replace(_MARK, " ")))
    if _native_letters(typed) or len(_WORDS.findall(typed)) < 2:
        return False  # real native script typed, or a bare "ok" / number: the script so far stays
    if romanized_language.names_a_language(typed):
        return False  # "translate into Telugu" / "a poem in Telugu": the native script was ASKED for (2026-11-29)
    native = _native_letters(answer)
    return native >= 4  # mostly native OR a Latin answer with native words mixed in: both break the person's script


def stray_native(user_words: str, reply: str) -> bool:
    """An answer in English letters with a few native words left in it ("జాగ్రత్తలు:", "app ఆ slot" -- owner phone test
    2026-12-16). Wrong whatever language the person locked: two kinds of letters in one answer."""
    if not mismatch(user_words, reply):
        return False
    latin = sum(len(w) for w in _WORDS.findall(_URL.sub(" ", str(reply or ""))))
    return latin >= 4 * _native_letters(reply)


def _prompt(user_words: str, reply: str) -> str:
    return (
        "The person typed their message in ENGLISH LETTERS:\n"
        f"{user_words.strip()[:600]}\n\n"
        "The answer below came back in a native script (not English letters). Rewrite the SAME answer so that "
        "every word is in English letters:\n"
        "- if the person typed an Indian language in English letters (Telugu, Hindi, Tamil ... the way people "
        "text it), write the answer in that same language in English letters, with NO native-script character "
        "anywhere, headings and bullets included;\n"
        "- if the person typed plain English, write the answer in plain English.\n"
        "Keep the meaning, the order, the line breaks, the markdown (## headings, - bullets), the tags [ok] "
        "[caution] [risk], the line [[more]] (if present), and every number, name, app word, phone number and "
        "link exactly as they are. Add nothing, remove nothing. Output only the rewritten answer.\n\n"
        f"ANSWER:\n{reply}"
    )


def _clean(first: str, second: str) -> bool:
    if not second or _native_letters(second) > 2:
        return False
    if not 0.4 <= len(second) / max(1, len(first)) <= 2.5:
        return False
    if first.count(_MARK) != second.count(_MARK):
        return False
    return len(_TAG.findall(first)) == len(_TAG.findall(second))


def rewrite(service, user_words: str, reply: str) -> str:
    """The answer in English letters, or ``reply`` itself when the check does not fire / the rewrite is not clean."""
    if not mismatch(user_words, reply):
        return reply
    try:
        second = str(service.write_text(_prompt(user_words, reply), max_tokens=1800) or "").strip()
    except Exception:
        logger.info("ASKODOX SCRIPT MATCH failed")
        return reply
    if not _clean(reply, second):
        logger.info("ASKODOX SCRIPT MATCH kept (rewrite not clean)")
        return reply
    logger.info("ASKODOX SCRIPT MATCH rewritten native=%d", _native_letters(reply))
    return second
