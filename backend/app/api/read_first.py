"""What a route needs from the request before it starts: the whole body or the whole form.

Reading a body can only be done on the event loop, everything after it (database, AI, messages) must not be: one slow
save there makes every other person wait (full audit 2026-12-28). A route that takes one of these stays a plain ``def``,
so FastAPI runs all of its own work in a thread:

    @router.post("/x")
    def x(request: Request, body: bytes = Depends(raw_body)): ...
"""
from __future__ import annotations

from typing import Any, Dict

from fastapi import Request
from starlette.datastructures import FormData


async def raw_body(request: Request) -> bytes:
    return await request.body()


async def whole_form(request: Request) -> FormData:
    return await request.form()


async def json_or_form(request: Request) -> Dict[str, Any]:
    """What was sent with a POST, as JSON or as a form; anything else = nothing."""
    if request.method != "POST":
        return {}
    try:
        body = await request.json()
        return dict(body) if isinstance(body, dict) else {}
    except Exception:
        form = await request.form()
        return {k: v for k, v in form.items()}
