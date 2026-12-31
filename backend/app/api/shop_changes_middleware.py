"""Bumps the live refresh channel (app/services/shop_changes.py) after a shop write by the owner or staff.

A non-GET call under /api/pos/businesses/{id}/... (or a signed payment webhook for that shop) that ends with a status
below 400 tells the shop's open pages "something changed". Customer writes (orders, cancels, table requests, pay
choice) are bumped inside the services, where the shop is known. Read-only POSTs (AI assist, menu photo reading,
questions) are left out so they don't reload every open page. Pure ASGI: every byte passes through untouched, and it
never raises into the request.
"""
from __future__ import annotations

import asyncio
import re
from typing import Any

from app.services.shop_changes import shop_changes

_SHOP_PATH = re.compile(r"^/api/pos/(?:businesses/([^/]+)/(.+)|payment-webhooks/[^/]+/([^/]+)/?)$")
_READ_ONLY = re.compile(
    r"^(?:desk/assist|desk/menu/(?:parse|photo|video|video/file|video/qa)|agents/[^/]+/ask|ask|purchases/photo|products/photo"
    r"|products/[^/]+/turn"  # a view the seller only looks at yet
    # the live camera looks every few seconds: it changes nothing in the shop (owner 2026-12-28)
    r"|camera-eyes/live-(?:look|order|watch|read)|changes)/?$")
_WRITES = {"POST", "PUT", "PATCH", "DELETE"}


def shop_of(method: str, path: str) -> str:
    """The shop a successful call with this method and path changed, or "" when it changed none."""
    if method not in _WRITES:
        return ""
    m = _SHOP_PATH.match(path or "")
    if not m:
        return ""
    if m.group(3):
        return m.group(3)
    if _READ_ONLY.match(m.group(2) or ""):
        return ""
    return m.group(1) or ""


class ShopChangesMiddleware:
    def __init__(self, app: Any) -> None:
        self.app = app

    async def __call__(self, scope, receive, send):  # type: ignore[no-untyped-def]
        if scope.get("type") != "http":
            return await self.app(scope, receive, send)
        try:
            bid = shop_of(str(scope.get("method") or "").upper(), str(scope.get("path") or ""))
        except Exception:
            bid = ""
        if not bid:
            return await self.app(scope, receive, send)
        status = {"code": 500}

        async def watch(message):  # type: ignore[no-untyped-def]
            if message.get("type") == "http.response.start":
                status["code"] = int(message.get("status") or 500)
            await send(message)

        await self.app(scope, receive, watch)
        if status["code"] < 400:
            changes = shop_changes()
            if changes.together:  # written into the file all processes share: that can wait, so not here on the event loop
                await asyncio.to_thread(changes.bump, bid)
            else:
                changes.bump(bid)
