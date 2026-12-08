"""Write for another app (owner 2026-12-08: "the ASKODOX bubble: tap, speak, and it writes it in that app").

The person is in WhatsApp / Messages / Facebook, taps the ASKODOX bubble and says what to write, e.g.
"రాజుకి రేపు 10 గంటలకు వస్తాను అని రాయి". The app shows ONE message ready to paste or to hand to WhatsApp / SMS;
ASKODOX never sends it (the person presses Send in that app).

`write` = ONE short model call that turns the spoken words into the message itself (same language and script as said,
the person's own meaning, nothing added) + who it is for when a name was said. No model / a refused answer = `plain`:
the spoken words with the command words cut off. Nothing is stored.
"""
from __future__ import annotations

import json
import re
from typing import Any, Callable, Dict, Optional

MAX_WORDS_CHARS = 1200

# "... అని రాయి" / "write ..." / "... लिखो" said around the message. Cut off only at the ends.
_TAIL = re.compile(
    r"(\s*(అని|ani)?\s*(రాయి|రాయండి|రాసి పెట్టు|టైప్ చేయి|పంపు|పంపించు|మెసేజ్ పెట్టు|రాయవా)|"
    r"\s*(ऐसा\s*)?(लिखो|लिख दो|लिखिए|भेजो|टाइप करो)|"
    r"\s*(write( it)?|type( it)?|send( it)?)( please)?)\s*[.!।]*\s*$",
    re.IGNORECASE,
)
_HEAD = re.compile(r"^\s*(please\s+)?(write|type|send)\s+(a\s+)?(message|msg)?\s*(saying|that)?\s*[:,-]?\s*", re.IGNORECASE)
_TO_TE = re.compile(r"^\s*([^\s,]{2,20}?)(కి|కు)\s+")
_TO_EN = re.compile(r"^\s*to\s+([A-Za-z][A-Za-z .'-]{1,30}?)\s*[:,-]\s*", re.IGNORECASE)

PROMPT = """The person is in a chat app and spoke what they want written. Spoken words:
\"\"\"{words}\"\"\"

Write ONLY the message they want to send, as they would type it themselves:
- same language AND same script as the spoken words (Telugu letters stay Telugu, English letters stay English letters),
- keep their meaning exactly; add nothing they did not say (no greetings, no signatures, no emojis, no promises),
- drop the instruction words ("write", "అని రాయి", "लिखो", "send to X"),
- fix only obvious speech-to-text slips.
If they said who it is for ("రాజుకి", "to Ravi", "माँ को"), put that name in "to" (else "").
Answer JSON only: {{"text": "...", "to": "..."}}"""


def plain(words: str) -> Dict[str, str]:
    """The spoken words as the message, with the command words cut off (no model)."""
    text = re.sub(r"\s+", " ", (words or "").strip())[:MAX_WORDS_CHARS]
    to = ""
    m = _TO_EN.match(text)
    if m:
        to, text = m.group(1).strip(), text[m.end():]
    text = _HEAD.sub("", text)
    # Telugu "రాజుకి ..." only when the line ends with a write word (else "అమ్మకు బాగాలేదు" would lose a word).
    if _TAIL.search(text):
        text = _TAIL.sub("", text).strip()
        m = _TO_TE.match(text)
        if m and len(text.split()) > 2:
            to, text = m.group(1), text[m.end():]
    return {"text": text.strip(" ,.-"), "to": to.strip()}


def _json(raw: str) -> Optional[Dict[str, Any]]:
    raw = (raw or "").strip()
    start, end = raw.find("{"), raw.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(raw[start:end + 1])
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def _script(text: str) -> str:
    """'native' when Indian letters, 'latin' when English letters, '' when neither."""
    native = sum(1 for ch in text if "ऀ" <= ch <= "෿")
    latin = sum(1 for ch in text if ch.isascii() and ch.isalpha())
    if native == latin == 0:
        return ""
    return "native" if native >= latin else "latin"


def write(words: str, write_text: Optional[Callable[[str], str]] = None) -> Dict[str, Any]:
    """{text, to, source: ai | plain}. Never raises."""
    words = (words or "").strip()[:MAX_WORDS_CHARS]
    fallback = plain(words)
    if not words:
        return {**fallback, "source": "plain"}
    if write_text is not None:
        try:
            data = _json(write_text(PROMPT.format(words=words)))
        except Exception:  # noqa: BLE001 - a model failure falls back to the spoken words
            data = None
        if data:
            text = str(data.get("text") or "").strip()
            to = str(data.get("to") or "").strip()[:40]
            # Keep the model's line only when it stayed in the person's script and did not grow a speech.
            if text and len(text) <= max(60, len(words) * 2) and _script(text) in ("", _script(words)):
                return {"text": text, "to": to, "source": "ai"}
    return {**fallback, "source": "plain"}
