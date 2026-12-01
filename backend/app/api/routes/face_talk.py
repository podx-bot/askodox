"""Face-to-face talk (owner 2026-12-01): the phone sits between two people, each speaks their own language and
ASKODOX says it again in the other one's language. The app records + transcribes each side with the normal chat mic
(`/api/in-app/voice/transcribe`) and speaks the result with the app voice; this route only turns one line into the
other language. One AI Credits `chat` use per line (free while charging is OFF, given back when nothing came back).
Nothing is stored here: the lines stay on the phone, and the summary goes into the person's own chat.
"""
from __future__ import annotations

import uuid
from typing import Any

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.ai_credits import ai_credits
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.ai_credits import CreditsError

router = APIRouter(tags=["Face-to-face talk"])

LANGS = {"te": "Telugu", "hi": "Hindi", "en": "English", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam",
         "mr": "Marathi", "bn": "Bengali", "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu",
         "as": "Assamese"}


class LineIn(BaseModel):
    text: str = Field(default="", max_length=600)
    to: str = Field(default="en", max_length=8)


def translate_prompt(text: str, to: str) -> str:
    name = LANGS.get(to, "English")
    return (
        f"Say this spoken line again in {name}, in {name}'s own script, the way people talk in a shop or at home "
        "(everyday words; keep names, numbers, money and dates exactly). Do not answer it, explain it or add "
        f"anything. Reply with ONLY the {name} line.\nLine: {text}"
    )


@router.post("/api/in-app/face-talk/translate")
async def face_talk_translate(body: LineIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "face-talk", limit=60)
    text = " ".join(body.text.split())
    to = body.to.lower().split("-")[0]
    if not text:
        raise HTTPException(status_code=400, detail="text_needed")
    if to not in LANGS:
        raise HTTPException(status_code=400, detail="language_not_supported")
    container: Any = request.app.state.container
    ai = getattr(container, "universal_ai_assistant_service", None)
    if ai is None:
        raise HTTPException(status_code=503, detail="TRANSLATE_UNAVAILABLE")
    credits = ai_credits(container)
    ref = f"face:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "chat", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = str(await run_in_threadpool(ai.write_text, translate_prompt(text, to), max_tokens=400) or "").strip()
    if not out:
        credits.release(user, ref)
        raise HTTPException(status_code=503, detail="TRANSLATE_FAILED")
    return {"text": out[:900], "to": to}
