"""A person's name tag that says nothing about them (full audit, owner 2026-12-28).

An account id is "app-phone-<number>", so an answer that hides the phone number but carries the id still gives it away.
Where the other side only has to hand a value back ("invite this one"), it gets this tag instead. It is made with the
server's own secret: without that nobody can try all numbers and find the right one, as they could with a plain hash.
"""
from __future__ import annotations

import hashlib
import hmac
import re
from functools import lru_cache
from typing import Any, Iterable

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


# ---- The stored codes of the staff pages (full audit 2026-12-28, "short codes can be turned back into the number") ----
#
# Blocks, consents, message switches, test runs ... stand in the tables under older codes: a plain hash of the account id.
# Whoever sees such a code can try all numbers until one fits. The tables keep them (a block or a "no messages" must never
# get lost because a secret changed); what a staff page sees is the same code under the server's secret, and it is opened
# again when the page sends it back (app/api/staff_codes.py).
_STAFF = "u."
_COVERED = re.compile(r"u\.([0-9a-f]{42,48})(?![0-9a-f])")


@lru_cache(maxsize=1)
def _lock(secret: bytes) -> Any:
    from cryptography.hazmat.primitives.ciphers.aead import AESSIV

    return AESSIV(hashlib.sha512(b"staff-code|" + secret).digest())


@lru_cache(maxsize=4096)
def _covered(secret: bytes, kept: str) -> str:
    return _STAFF + _lock(secret).encrypt(bytes.fromhex(kept), None).hex()


def cover(kept: str) -> str:
    """A stored code (10-16 hex letters) as a staff page may see it: the same code is always the same one."""
    kept = str(kept or "")
    return _covered(_secret(), kept) if re.fullmatch(r"(?:[0-9a-f]{2}){5,8}", kept) else kept


def uncover(text: str) -> str:
    """The stored codes back in what a staff page sent. Anything else (also a stored code from a page opened before this
    change) stays as it is."""
    def back(found: "re.Match[str]") -> str:
        try:
            return _lock(_secret()).decrypt(bytes.fromhex(found.group(1)), None).hex()
        except Exception:  # noqa: BLE001 - not one of ours (or from before a new secret): nobody
            return found.group(0)

    return _COVERED.sub(back, text) if _STAFF in str(text or "") else text
