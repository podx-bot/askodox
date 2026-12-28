"""A few words every answer carries, so a browser treats our pages carefully (full audit, owner 2026-12-28)."""
from __future__ import annotations

from typing import Any

HEADERS: tuple[tuple[bytes, bytes], ...] = (
    (b"strict-transport-security", b"max-age=31536000"),  # always https
    (b"x-content-type-options", b"nosniff"),  # a kept photo is never run as a page
    (b"referrer-policy", b"strict-origin-when-cross-origin"),  # an order link is not told to other sites
)


class SafeHeadersMiddleware:
    """Pure ASGI; a page that already says one of these itself keeps its own word."""

    def __init__(self, app: Any) -> None:
        self.app = app

    async def __call__(self, scope: Any, receive: Any, send: Any) -> None:
        if scope.get("type") != "http":
            return await self.app(scope, receive, send)

        async def tell(message: Any) -> None:
            if message.get("type") == "http.response.start":
                have = {name.lower() for name, _ in message.get("headers") or ()}
                message = {**message, "headers": [*(message.get("headers") or ()),
                                                  *((n, v) for n, v in HEADERS if n not in have)]}
            await send(message)

        await self.app(scope, receive, tell)
