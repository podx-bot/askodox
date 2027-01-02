"""Voice expression tags for chat answers (owner 2026-12-06, after the Eleven v4 audio-tags reel).

The brain may start a sentence with ONE short audio tag (``[cheerfully]``, ``[laughs]``, ``[sympathetic]`` ...)
chosen by what the sentence means. The tag is for the VOICE only:

- ``take(reply)`` removes every tag from the text the app shows and remembers which sentence carried which tag;
- ``StreamFilter`` does the same for the streamed pieces (a tag split over two pieces never reaches the screen);
- ``for_speech(text)`` puts the remembered tag back in front of that sentence when the app asks the voice for it
  (``/api/in-app/voice/speak``), so the current app needs no change.

Owner rules (2026-12-06 test, corrected 2026-12-07): most sentences carry NO tag -- money, dues, bills and facts are
said plain and clear. Whispering is NOT banned: "సమయం సందర్భాన్ని బట్టి చెప్పాలి" -- ``[softly]`` / ``[whispers]`` only
where the moment really is quiet (a surprise being planned, a real secret the person shares, a sleeping baby, a
tender private moment); a due whispered for no reason sounded like a secret. Payment voice never gets a tag (its
sentences are never recorded here). Switch: ``ASKODOX_VOICE_TAGS=no`` turns tags off everywhere.
"""

from __future__ import annotations

import os
import re
import threading
import time
from collections import OrderedDict
from typing import Callable, Optional, Tuple

from app.services import shared_memory

CAPABILITY = "voice_tags"
# The app builds that speak answers send these (answer_card = every current build); WhatsApp / other callers send
# neither, so they never get tags.
SPEAKING_APPS = (CAPABILITY, "answer_card")

# Only these reach the voice. Anything else in single brackets is dropped from the text and not spoken.
ALLOWED = (
    "cheerfully", "happily", "excited", "impressed", "laughs", "laughing", "chuckles", "curious", "warmly",
    "sympathetic", "reassuring", "calm", "sighs", "firmly", "serious", "concerned",
    "softly", "whispers", "whispering",
)
NEVER = ("sheepish", "mock serious")

PROMPT_RULES = (
    "Voice expression (the answer is also spoken): you MAY start a sentence with ONE audio tag in square brackets "
    "chosen by what THAT sentence means -- good news / a win: [cheerfully] or [excited]; a joke or a playful line: "
    "[laughs]; loss, illness, a worry, bad news: [sympathetic] or [reassuring]; a surprising fact or the ending of an "
    "explanation: [impressed] or [curious] for a question that opens it; a fraud / danger warning: [firmly] or "
    "[concerned]; a truly quiet moment only -- a surprise being planned, a secret the person shares, a sleeping child, a "
    "tender private moment: [softly] or [whispers]. Never whisper ordinary information (money, dues, bills, steps): a "
    "plain fact said in a whisper sounds like a secret. Most sentences carry NO tag: money, dues, bills, prices, "
    "numbers, steps and facts are said plain. At most two tags in a whole answer, never two in one sentence, never on "
    "headings or list lines. Never use [sheepish] or any tag not listed here. Tags are English words even when the answer is in "
    "another language. Write natural spoken punctuation: commas where a person pauses, '...' for a real pause, '?' "
    "only for a real question, '!' only for real excitement. "
)

_TAG = re.compile(r"(?<!\[)\[\s*([a-z][a-z ]{1,22}?)\s*\](?!\])")
_SENTENCE_END = re.compile(r"[.!?।\n]")
_KEY_CHARS = 36
_MAX_KEYS = 4000
_TTL_SECONDS = 1800.0

_lock = threading.Lock()
_remembered: "OrderedDict[str, Tuple[str, float]]" = OrderedDict()


def prompt_block(capabilities) -> str:
    """The rule for the brain, only for the app (it strips the tags and speaks them)."""
    caps = set(capabilities or ())
    return PROMPT_RULES if enabled() and caps & set(SPEAKING_APPS) else ""


def enabled() -> bool:
    return str(os.environ.get("ASKODOX_VOICE_TAGS", "yes")).strip().lower() not in ("no", "0", "off", "false")


def _key(text: str) -> str:
    """A sentence start, spaces and punctuation ignored, so the app's own trimming still matches."""
    letters = "".join(ch for ch in str(text or "").lower() if ch.isalnum())
    return letters[:_KEY_CHARS]


def _allowed(tag: str) -> Optional[str]:
    word = " ".join(tag.lower().split())
    if word in NEVER:
        return None
    return word if word in ALLOWED else None


def _remember(sentence_start: str, tag: str) -> None:
    key = _key(sentence_start)
    if len(key) < 6:
        return
    now = time.monotonic()
    with _lock:
        _remembered[key] = (tag, now)
        _remembered.move_to_end(key)
        while len(_remembered) > _MAX_KEYS:
            _remembered.popitem(last=False)
    if shared_memory.many():  # the voice may be asked from another process of the server
        shared_memory.shared().put("voice-tag", key, tag, _TTL_SECONDS)


def _lookup(sentence_start: str) -> Optional[str]:
    key = _key(sentence_start)
    if len(key) < 6:
        return None
    now = time.monotonic()
    with _lock:
        hit = _remembered.get(key)
        if hit is None:
            # The app may cut a long sentence into a first spoken part shorter than the key.
            for known, value in reversed(_remembered.items()):
                if len(key) >= 12 and known.startswith(key):
                    hit = value
                    break
        if hit is not None and now - hit[1] <= _TTL_SECONDS:
            return hit[0]
    return shared_memory.shared().get("voice-tag", key) if shared_memory.many() else None


def take(reply: str) -> str:
    """Text for the screen: every single-bracket tag removed; allowed ones remembered for the voice."""
    text = str(reply or "")
    if "[" not in text:
        return text
    out = []
    last = 0
    for match in _TAG.finditer(text):
        out.append(text[last:match.start()])
        last = match.end()
        tag = _allowed(match.group(1))
        if tag and enabled():
            following = text[last:last + 200].lstrip()
            end = _SENTENCE_END.search(following)
            _remember(following[: end.start() if end else len(following)] or following, tag)
    out.append(text[last:])
    cleaned = "".join(out)
    # A tag at a line start leaves a doubled space behind.
    cleaned = re.sub(r"[ \t]{2,}", " ", cleaned)
    cleaned = re.sub(r"(^|\n)[ \t]+", r"\1", cleaned)
    return cleaned.strip()


def for_speech(text: str) -> str:
    """The voice text with each remembered tag back in front of its sentence (never for guide / payment lines)."""
    spoken = str(text or "")
    if not enabled() or not spoken.strip() or not _remembered:
        return spoken
    pieces = []
    start = 0
    for match in _SENTENCE_END.finditer(spoken + "."):
        end = match.end()
        sentence = spoken[start:end]
        if sentence.strip():
            tag = _lookup(sentence.strip())
            lead = len(sentence) - len(sentence.lstrip())
            pieces.append(sentence[:lead] + (f"[{tag}] " if tag else "") + sentence[lead:])
        else:
            pieces.append(sentence)
        start = end
    return "".join(pieces)


def speaks_tags(model: str) -> bool:
    """Audio tags are performed by the Eleven v3 / v4 family; older models would read them out."""
    name = str(model or "").lower()
    return name.startswith("eleven_v4") or name.startswith("eleven_v3")


class StreamFilter:
    """Streamed reply pieces -> the same pieces without tags (a tag may arrive split over pieces)."""

    def __init__(self, emit: Callable[[str], None]) -> None:
        self._emit = emit
        self._held = ""
        self._seen = ""

    def feed(self, piece: str) -> None:
        text = self._held + str(piece or "")
        self._held = ""
        cut = text.rfind("[")
        if cut != -1 and "]" not in text[cut:] and len(text) - cut <= 26 and not text[cut:cut + 2] == "[[":
            self._held = text[cut:]
            text = text[:cut]
        if text:
            self._send(text)

    def flush(self) -> None:
        if self._held:
            held, self._held = self._held, ""
            self._send(held)

    def reset(self) -> None:
        self._held = ""
        self._seen = ""

    def _send(self, text: str) -> None:
        cleaned = _TAG.sub("", text)
        if self._seen.endswith(("\n", " ")) or not self._seen:
            cleaned = cleaned.lstrip(" ")
        cleaned = re.sub(r"[ \t]{2,}", " ", cleaned)
        if cleaned:
            self._seen = (self._seen + cleaned)[-8:]
            self._emit(cleaned)


def wrap_on_text(on_text: Callable[..., None]) -> Callable[..., None]:
    """The route's streaming callback with tags filtered out; keeps its ``text_done`` / ``hold`` / ``stage`` extras."""
    filt = StreamFilter(lambda piece: on_text(piece))

    def filtered(piece: Optional[str]) -> None:
        if piece is None:
            filt.reset()
            on_text(None)
            return
        filt.feed(piece)

    done = getattr(on_text, "text_done", None)
    if callable(done):
        def text_done() -> None:
            filt.flush()
            done()
        filtered.text_done = text_done  # type: ignore[attr-defined]
    filtered.thought = getattr(on_text, "thought", None)  # type: ignore[attr-defined]
    hold = getattr(on_text, "hold", None)
    if callable(hold):
        filtered.hold = hold  # type: ignore[attr-defined]
    stage = getattr(on_text, "stage", None)
    if callable(stage):
        filtered.stage = stage  # type: ignore[attr-defined]
    filtered.flush = filt.flush  # type: ignore[attr-defined]
    return filtered


def clear() -> None:
    """Tests only."""
    with _lock:
        _remembered.clear()


def remembered_count() -> int:
    with _lock:
        return len(_remembered)

