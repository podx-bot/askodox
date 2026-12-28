"""The server log never holds a whole phone number or a key (full audit 2026-12-28).

An app id is "app-phone-<number>" and older app builds send it in the address (`/api/orders/mine?buyer_user_id=...`), so
uvicorn's access line wrote every person's number once a minute. The last four digits stay: enough to follow one
person's trouble, not enough to call them. Addresses of public pages (`/t/<token>`, `/c/<token>`, `/b/<token>` ...)
open somebody's order, so only the first six letters of the token stay.
"""
from __future__ import annotations

import logging
import re
from typing import Any

_APP_ID = re.compile(r"(app-phone-|phone-|%2B|\+)?(?<!\d)(\d{6,11})(\d{4})(?!\d)")
_SECRET = re.compile(r"(?i)((?:[a-z_]*token|api_?key|[a-z_]*key|secret|(?<=[?&])(?:t|code|otp|signature|sig|state))=)[^&\s\"]+")
_PAGE_TOKEN = re.compile(r"^(/(?:t|c|b|r|o)/[A-Za-z0-9_-]{6})[A-Za-z0-9_-]+")
_SHOP_ORDER = re.compile(r"(/s/[^/?]+/(?:o|print)/[A-Za-z0-9_-]{6})[A-Za-z0-9_-]+")


def safe_address(address: Any) -> str:
    """The address of a request as it may stand in the log."""
    text = str(address or "")
    text = _SECRET.sub(r"\1[redacted]", text)
    text = _SHOP_ORDER.sub(r"\1..", _PAGE_TOKEN.sub(r"\1..", text))
    return _APP_ID.sub(lambda m: f"{m.group(1) or ''}..{m.group(3)}", text)


class AccessLogSafety(logging.Filter):
    """uvicorn.access: args = (client, method, full path, http version, status)."""

    def filter(self, record: logging.LogRecord) -> bool:
        if isinstance(record.args, tuple):
            record.args = tuple(safe_address(a) if isinstance(a, str) and ("/" in a or "=" in a) else a for a in record.args)
        if isinstance(record.msg, str):
            record.msg = safe_address(record.msg)
        return True


def install() -> None:
    log = logging.getLogger("uvicorn.access")
    if not any(isinstance(f, AccessLogSafety) for f in log.filters):
        log.addFilter(AccessLogSafety())
