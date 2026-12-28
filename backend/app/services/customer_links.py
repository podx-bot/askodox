"""Links a customer opens: a bill, the page that opens their UPI app (full audit 2026-12-28).

They used to carry the server's own address: while a new version starts (half a minute) the hosting answers there with a raw
error. askodox.com hands the same pages on and says "one minute, opening again" instead. So the links say askodox.com, but
only while the website really hands these pages on: looked at every five minutes from here, and until it was seen, or when the
website is away, the server's own address goes out. Links sent before keep working: they are the same pages."""
from __future__ import annotations

import os
import urllib.error
import urllib.request
from typing import Callable, Tuple

SITE = "https://askodox.com"
NO_SUCH_BILL = "/b/askodox-watch-no-such-bill"
_open = False

Ask = Callable[[str], Tuple[int, str]]


def _live() -> bool:
    """Only the live server stands behind askodox.com; a test server or staging sends its own address."""
    return os.getenv("RAILWAY_ENVIRONMENT_NAME", "").strip().lower() == "production"


def _get(url: str) -> Tuple[int, str]:
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "askodox-links"}), timeout=8) as answer:  # noqa: S310
            return answer.status, answer.read(4000).decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        return error.code, error.read(4000).decode("utf-8", "replace")
    except Exception as error:
        return 0, type(error).__name__


def look(ask: Ask = _get) -> str:
    """Does askodox.com answer with OUR bill page? (Its own "not found" page is a 404 too, so the words are read.)"""
    global _open
    if not _live():
        _open = False
        return "not live"
    status, text = ask(SITE + NO_SUCH_BILL)
    _open = status == 404 and "bill link is not valid" in text
    return "askodox.com" if _open else f"own address ({status})"


def base(own: str) -> str:
    return SITE if _open and _live() else own
