"""Telugu words for the server's own error sentences.

Owner 2026-12-04 (app audit): Telugu screens still showed the server's English sentences ("Choose the date.",
"Only the shop owner can change this."). ONE table, `error_words_te.json`: English sentence -> Telugu.

- A sentence with values (an f-string) is keyed by its skeleton, `{}` for every value, in the order they appear.
  The Telugu side uses `{0}`, `{1}` ... so the word order may change.
- `install(app)` adds `message_te` next to `message` in every HTTP error whose detail is {"code", "message", ...}
  -- one place for all routes, so no route has to remember it. `message` stays English for every other language.
- The app shows `message_te` on a Telugu screen (lib/core/api/api_client.dart).
- A NEW PosError sentence needs its line in the table: `tests/test_error_words.py` fails otherwise.
"""
from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Dict, List, Optional, Tuple

_TABLE_FILE = Path(__file__).with_name("error_words_te.json")
_TELUGU = re.compile("[ఀ-౿]")
_SLOT = re.compile(r"\{(\d+)\}")

_table: Optional[Dict[str, str]] = None
_patterns: Optional[List[Tuple[re.Pattern, str]]] = None


def table() -> Dict[str, str]:
    global _table, _patterns
    if _table is None:
        try:
            _table = json.loads(_TABLE_FILE.read_text(encoding="utf-8"))
        except Exception:  # a broken file must never break an error answer
            _table = {}
        rows = []
        for english, telugu_words in _table.items():
            if "{}" not in english:
                continue
            parts = english.split("{}")
            pattern = re.compile("^" + "(.+?)".join(re.escape(part) for part in parts) + "$", re.S)
            rows.append((len(english) - 2 * english.count("{}"), pattern, telugu_words))
        # The most specific skeleton first: "Line {}: item not found." before "Line {}: {}".
        rows.sort(key=lambda row: -row[0])
        _patterns = [(pattern, words) for _, pattern, words in rows]
    return _table


def _exact(message: str) -> str:
    words = table().get(message, "")
    return words if words and "{" not in message else ""


def telugu(message: object) -> str:
    """The Telugu sentence for one server sentence, or "" when the table has none (the app then shows English)."""
    if not isinstance(message, str):
        return ""
    text = message.strip()
    if not text or _TELUGU.search(text):  # empty, or already Telugu
        return ""
    found = _exact(text)
    if found:
        return found
    table()
    for pattern, words in _patterns or []:
        match = pattern.match(text)
        if not match:
            continue
        values = [_exact(value.strip()) or value for value in match.groups()]
        return _SLOT.sub(lambda slot: values[int(slot.group(1))] if int(slot.group(1)) < len(values) else "", words)
    return ""


def with_telugu(detail: object) -> object:
    """Adds `message_te` to an error detail dict when the table knows its sentence; anything else is returned as is."""
    if not isinstance(detail, dict) or "message_te" in detail:
        return detail
    words = telugu(detail.get("message"))
    return {**detail, "message_te": words} if words else detail


def install(app) -> None:
    """One handler for every HTTP error: same answer as FastAPI's own, plus `message_te` when known."""
    from fastapi.exception_handlers import http_exception_handler
    from starlette.exceptions import HTTPException as StarletteHTTPException

    async def _with_words(request, exc: StarletteHTTPException):
        try:
            detail = with_telugu(exc.detail)
            if detail is not exc.detail:
                exc.detail = detail
        except Exception:
            pass
        return await http_exception_handler(request, exc)

    app.add_exception_handler(StarletteHTTPException, _with_words)
