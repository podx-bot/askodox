"""A few words every answer carries, so a browser treats our pages carefully (full audit, owner 2026-12-28)."""
from __future__ import annotations

from typing import Any

HEADERS: tuple[tuple[bytes, bytes], ...] = (
    (b"strict-transport-security", b"max-age=31536000"),  # always https
    (b"x-content-type-options", b"nosniff"),  # a kept photo is never run as a page
    (b"referrer-policy", b"strict-origin-when-cross-origin"),  # an order link is not told to other sites
)
# Our own pages are never shown inside somebody else's (the owner types a key, a customer pays there). A page that says it
# itself, by this header or by `frame-ancestors`, keeps its own word; the print page's frame of itself still works.
FRAME = (b"x-frame-options", b"SAMEORIGIN")


def _to_add(headers: Any) -> list[tuple[bytes, bytes]]:
    have = {name.lower(): value for name, value in headers}
    more = [(n, v) for n, v in HEADERS if n not in have]
    if (have.get(b"content-type") or b"").lower().startswith(b"text/html") and FRAME[0] not in have \
            and b"frame-ancestors" not in (have.get(b"content-security-policy") or b"").lower():
        more.append(FRAME)
    return more


class SafeHeadersMiddleware:
    """Pure ASGI; a page that already says one of these itself keeps its own word."""

    def __init__(self, app: Any) -> None:
        self.app = app

    async def __call__(self, scope: Any, receive: Any, send: Any) -> None:
        if scope.get("type") != "http":
            return await self.app(scope, receive, send)

        async def tell(message: Any) -> None:
            if message.get("type") == "http.response.start":
                headers = list(message.get("headers") or ())
                message = {**message, "headers": headers + _to_add(headers)}
            await send(message)

        await self.app(scope, receive, tell)
