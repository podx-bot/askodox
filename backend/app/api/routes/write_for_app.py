"""Write for another app (see ``app/services/write_for_app.py``). Signed in.

  POST /api/in-app/write-for-app {words} -> {text, to, source}

One short model call, free (a few words), 20 a minute per person. Nothing is stored and nothing is sent: the app
copies the text / hands it to WhatsApp or SMS, and the person presses Send there.
"""
from __future__ import annotations

from typing import Any, Dict

from fastapi import APIRouter, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.write_for_app import write

router = APIRouter(prefix="/api/in-app", tags=["write-for-app"])


class WriteIn(BaseModel):
    words: str = Field(default="", max_length=2000)


@router.post("/write-for-app")
async def write_for_app(request: Request, body: WriteIn) -> Dict[str, Any]:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"write-for-app:{user}", limit=20)
    ai = getattr(request.app.state.container, "universal_ai_assistant_service", None)

    def write_text(prompt: str) -> str:
        if ai is None or not hasattr(ai, "write_text"):
            return ""
        return ai.write_text(prompt, max_tokens=300) or ""

    return await run_in_threadpool(write, body.words, write_text)
