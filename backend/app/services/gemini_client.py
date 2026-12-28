"""The one place that makes a Google Gemini client (full audit 2026-12-28, speed-7).

The library waits for ever when nothing else is said: one silent connection held a person's chat, and one of the server's hands,
until the next restart. Every client made here gives up after `ANSWER` seconds; a video, a long file or a long written answer asks
for more time in its own call: ``GenerateContentConfig(http_options=gemini_client.wait(gemini_client.LONG))``.
Guard: tests/test_audit_engine.py (no other file makes a client).
"""
from __future__ import annotations

from typing import Any

from google import genai
from google.genai import types

ANSWER = 30.0  # seconds
LONG = 120.0


def wait(seconds: float) -> types.HttpOptions:
    return types.HttpOptions(timeout=int(seconds * 1000))  # the library counts in milliseconds


def gemini_client(api_key: str, *, seconds: float = ANSWER) -> Any:
    return genai.Client(api_key=api_key, http_options=wait(seconds))
