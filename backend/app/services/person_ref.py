"""A person's name tag that says nothing about them (full audit, owner 2026-12-28).

An account id is "app-phone-<number>", so an answer that hides the phone number but carries the id still gives it away.
Where the other side only has to hand a value back ("invite this one"), it gets this tag instead. It is made with the
server's own secret: without that nobody can try all numbers and find the right one, as they could with a plain hash.
"""
from __future__ import annotations

import hashlib
import hmac
from typing import Iterable

_MARK = "p."


def _secret() -> bytes:
    from app.core.settings import _session_token_secret

    return _session_token_secret().encode()


def ref(user: str, scope: str = "") -> str:
    """The same person and scope = the same tag. Another scope (another shop, another request) = another tag."""
    if not user:
        return ""
    return _MARK + hmac.new(_secret(), f"person|{scope}|{user}".encode(), hashlib.sha256).hexdigest()[:24]


def is_ref(value: str) -> bool:
    return str(value or "").startswith(_MARK)


def find(value: str, people: Iterable[str], scope: str = "") -> str:
    """Who a tag stands for, among the people it can stand for. A plain id (a page opened before this change) is taken
    as it is; an unknown tag gives ""."""
    value = str(value or "").strip()
    if not is_ref(value):
        return value
    return next((p for p in people if p and hmac.compare_digest(ref(p, scope), value)), "")
