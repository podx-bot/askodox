"""Binds the signed-in ASKODOX user to the request so the AI usage meter can attribute provider calls to them.

Pure ASGI (outermost), so the context var is set before any inner task / thread is created. Only a VALID session
token (signature + age; revocation is the route's job) binds a user; a missing / bad / expired token binds nothing and changes nothing else (routes still do their
own auth). Never raises into the request.
"""
from __future__ import annotations

import asyncio
import time
from typing import Any

from app.services import ai_usage_meter, ops_alerts
from app.services.session_tokens import issued_at_of, verify_token
from app.services.usage_report import shop_of


class AiUsageUserMiddleware:
    def __init__(self, app: Any, container: Any) -> None:
        self.app = app
        self.container = container

    async def __call__(self, scope, receive, send):  # type: ignore[no-untyped-def]
        if scope.get("type") != "http":
            return await self.app(scope, receive, send)
        user = raw = ""
        try:
            for name, value in scope.get("headers") or ():
                if name == b"authorization":
                    raw = value.decode("latin-1").strip()
                    if raw.lower().startswith("bearer "):
                        # Signature + age only: this runs on the event loop for every request, and a database lookup
                        # here stalled every request at app open (owner 2026-12-10, speed fix 1). The route itself
                        # still refuses a revoked session, so nothing is metered for it.
                        user = verify_token(raw[7:].strip(), self.container.settings.session_token_secret,
                                            check_revoked=False) or ""
                    break
        except Exception:
            user = ""
        status = 0
        path, began = str(scope.get("path") or ""), time.monotonic()

        async def arriving():  # type: ignore[no-untyped-def]
            nonlocal began
            message = await receive()
            if message.get("type") == "http.request" and not message.get("more_body"):
                began = time.monotonic()  # a slow phone that sends a photo is not a slow page
            return message

        async def watch(message):  # type: ignore[no-untyped-def]
            nonlocal status
            if message.get("type") == "http.response.start":
                status = int(message.get("status") or 0)
                ops_alerts.note_time(path, time.monotonic() - began)
                if status == 500:  # alerts (owner 2026-12-16): only which page, never who or what
                    ops_alerts.note_error("server", path)
            await send(message)

        async def counted():  # type: ignore[no-untyped-def]
            try:
                return await self.app(scope, arriving, watch)
            except Exception as error:
                if status != 500:
                    ops_alerts.note_error("server", path)
                await asyncio.to_thread(ops_alerts.keep_error, self.container.settings.database_path, path, error)
                raise

        if not user:
            return await counted()
        token = ai_usage_meter.bind_user(user, *shop_of(path))

        try:
            return await counted()
        finally:
            side = ai_usage_meter.current_side()
            ai_usage_meter.reset_user(token)
            try:  # usage report (owner 2026-12-16): counts in memory only, never a database call here
                report = getattr(self.container, "usage_report", None)
                if report is not None:
                    report.note(user, str(scope.get("method") or ""), str(scope.get("path") or ""), status, side,
                                issued=issued_at_of(raw[7:]))
            except Exception:
                pass
