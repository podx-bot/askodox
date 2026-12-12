"""The talking friend's three server jobs (owner 2026-12-12, docs/designs/askodox-buddy).

Signed in. Free (only ffmpeg on our side; the fixed lines are said once and kept). Nothing the person says is kept.
"""
from __future__ import annotations

import base64
import binascii
import os
from typing import Any, Literal

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.app_files import APP_FILES_DIR
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import buddy, rate_limit
from app.services.buddy import BuddyError

router = APIRouter(tags=["Talking friend"])

Character = Literal["chick", "calf", "puppy", "elephant"]
Mode = Literal["fun", "shop", "kids"]


def _db(request: Request) -> str:
    return request.app.state.container.settings.database_path


def _cache_dir(request: Request) -> str:
    return os.path.join(os.path.dirname(os.path.abspath(_db(request))), "buddy_lines")


def _fail(error: BuddyError) -> HTTPException:
    return HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


def _audio(text: str) -> bytes:
    try:
        return base64.b64decode(text, validate=True)
    except (binascii.Error, ValueError) as error:
        raise HTTPException(status_code=400, detail={"code": "BAD_AUDIO", "message": "invalid audio"}) from error


class VoiceIn(BaseModel):
    audio_b64: str = Field(min_length=16, max_length=820_000)
    character: Character
    mode: Mode = "fun"


class VideoIn(VoiceIn):
    name: str = Field(default="", max_length=60)
    lang: str = Field(default="te", max_length=12)
    business_id: str = Field(default="", max_length=80)


@router.post("/api/buddy/voice")
async def voice(request: Request, body: VoiceIn) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check_key(user, "buddy-voice", limit=30)
    data = _audio(body.audio_b64)
    if not await run_in_threadpool(buddy.take_use, _db(request), user, "voice"):
        raise HTTPException(status_code=429, detail={"code": "DAY_DONE", "message": "enough for today"})
    try:
        made = await run_in_threadpool(buddy.funny_voice, data, body.character, body.mode)
    except BuddyError as error:
        await run_in_threadpool(buddy.give_back, _db(request), user, "voice")
        raise _fail(error)
    return {"audio_b64": base64.b64encode(made["audio"]).decode(), "levels": made["levels"],
            "seconds": made["seconds"], "level_ms": buddy.LEVEL_MS}


@router.get("/api/buddy/line/{character}/{mode}/{line}")
async def line(request: Request, character: Character, mode: Mode, line: str, lang: str = "te") -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check_key(user, "buddy-line", limit=60)

    def speak(text: str, locale: str) -> dict:
        from app.api.routes.in_app_assistant import _elevenlabs
        from app.services.elevenlabs_tts import KEEP_MODEL

        service = _elevenlabs(request.app.state.container)
        return service.synthesize(text, voice="automatic", locale=locale, timeout_seconds=20, keep=True,
                                  model_override=KEEP_MODEL)

    try:
        made = await run_in_threadpool(buddy.fixed_line, line, lang, character, mode, _cache_dir(request), speak)
    except BuddyError as error:
        # The words still show on the phone; only the voice is missing.
        if error.code == "NO_VOICE_ENGINE":
            raise HTTPException(status_code=503, detail={"code": error.code, "message": error.message,
                                                         "text": buddy.line_text(line, lang)})
        raise _fail(error)
    return {"audio_b64": base64.b64encode(made["audio"]).decode(), "levels": made["levels"], "text": made["text"],
            "lang": made["lang"], "level_ms": buddy.LEVEL_MS}


def _shop_name(request: Request, business_id: str, user: str) -> str:
    """The shop band on a shop-mode video: the shop's own name, read here after a member check (never client text)."""
    if not business_id:
        return ""
    try:
        from app.services.pos_store import PosStore

        container: Any = request.app.state.container
        store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
        return buddy.clean_band(str(store.business(business_id, user).get("name") or ""))
    except Exception:
        return ""


@router.post("/api/buddy/video")
async def video(request: Request, body: VideoIn) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check_key(user, "buddy-video", limit=6, window_seconds=600)
    data = _audio(body.audio_b64)
    if not await run_in_threadpool(buddy.take_use, _db(request), user, "video"):
        raise HTTPException(status_code=429, detail={"code": "DAY_DONE", "message": "enough for today"})
    band = await run_in_threadpool(_shop_name, request, body.business_id, user) if body.mode == "shop" else ""
    name = buddy.clean_name(body.name, body.character, body.lang)
    try:
        made = await run_in_threadpool(buddy.funny_voice, data, body.character, body.mode)
        clip = await run_in_threadpool(buddy.make_video, made["audio"], made["levels"], made["seconds"],
                                       body.character, name, band, APP_FILES_DIR)
    except BuddyError as error:
        await run_in_threadpool(buddy.give_back, _db(request), user, "video")
        raise _fail(error)
    return {"video_b64": base64.b64encode(clip).decode(), "seconds": made["seconds"], "name": name}
