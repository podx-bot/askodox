"""What the chat is doing right now (owner 2026-12-10, design docs/designs/chat-status-line).

The streaming route sends ``{"type": "stage", "stage": <name>}`` right before a REAL long step starts, so the app's
status line says what is happening ("checking the internet…", "drawing the pictures…"). A name outside ``STAGES`` is
never sent, a failure here never touches the answer, and a step that is not really starting is never announced.
"""
from __future__ import annotations

import logging
import threading
from typing import Any, Callable, Optional

logger = logging.getLogger(__name__)

STAGES = ("web", "think", "draw", "make_file", "skill", "idea", "video")

_ROUTE = threading.local()


def send(callback: Optional[Callable[[str], Any]], name: str) -> None:
    """Best effort: tell the app a real step starts now."""
    if callback is None or name not in STAGES:
        return
    try:
        callback(name)
    except Exception:  # pragma: no cover - never let the status line hurt the answer
        logger.debug("chat_stages: send failed", exc_info=True)


def bind(callback: Optional[Callable[[str], Any]]) -> None:
    """The route's stage callback for this request's thread (None = no streaming / old route)."""
    _ROUTE.stage = callback if callable(callback) else None


def say(name: str) -> None:
    """A route hook is about to do real work."""
    send(getattr(_ROUTE, "stage", None), name)
