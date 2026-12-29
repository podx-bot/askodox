"""Auto Dub routes (see ``app/services/auto_dub.py``). All signed in.

GET    /api/me/auto-dub/status           -> {has_voice}
POST   /api/me/auto-dub/voice            {data, mime, consent: true}  one-time voice set-up (clone of the person's own voice)
DELETE /api/me/auto-dub/voice            remove the clone here and at ElevenLabs
POST   /api/me/auto-dub/draft            {data, mime, language} -> {job, seconds, title, lines}   (no charge)
POST   /api/me/auto-dub/draft/file       the same, the video as a file (form: file, mime, language)
POST   /api/me/auto-dub/{job}/make       {lines} -> {ok, video_url, spoken, skipped}  (AI Credits charged HERE, per video minute)
GET    /api/me/auto-dub/{job}/video      the dubbed MP4 (owner only, 24 h)
"""
from __future__ import annotations

import base64
from typing import Any, Dict, List

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from app.api import uploaded
from app.api.routes.ai_credits import ai_credits
from app.api.routes.in_app_assistant import _elevenlabs
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import auto_dub, cash_video, rate_limit
from app.services.ai_credits import CreditsError
from app.services.auto_dub import AutoDub
from app.services.video_on_disk import Video

router = APIRouter(tags=["auto-dub"])
LANGUAGES = {"te": "Telugu", "hi": "Hindi", "en": "English", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam"}


def dub_service(container: Any) -> AutoDub:
    service = getattr(container, "auto_dub", None)
    if service is None:
        service = AutoDub(container.settings.database_path)
        container.auto_dub = service
    return service


class VoiceIn(BaseModel):
    data: str = ""
    mime: str = "audio/mp4"
    consent: bool = False


class DraftIn(BaseModel):
    data: str = ""
    mime: str = "video/mp4"
    language: str = "te"


class MakeIn(BaseModel):
    lines: List[Dict[str, Any]] = Field(default_factory=list, max_length=auto_dub.MAX_LINES)


def _decode(data: str, limit: int) -> bytes:
    if len(data) > limit:
        raise HTTPException(status_code=413, detail="TOO_LARGE")
    try:
        raw = base64.b64decode(data, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail="UNREADABLE") from None
    if not raw:
        raise HTTPException(status_code=400, detail="EMPTY")
    return raw


@router.get("/api/me/auto-dub/status")
def status(request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"has_voice": bool(dub_service(request.app.state.container).voice_of(user))}


@router.post("/api/me/auto-dub/voice")
def set_voice(body: VoiceIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "auto-dub-voice", limit=5)
    if body.consent is not True:
        raise HTTPException(status_code=400, detail="CONSENT_NEEDED")
    audio = _decode(body.data, 14_000_000)
    mime = body.mime if body.mime in ("audio/mp4", "audio/mpeg", "audio/aac", "audio/wav", "audio/webm") else "audio/mp4"
    out = dub_service(request.app.state.container).clone(user, audio, mime, True)
    if not out["ok"]:
        raise HTTPException(status_code=422 if out["code"] in ("too_short", "refused") else 503, detail=out["code"])
    return {"ok": True}


@router.delete("/api/me/auto-dub/voice")
def remove_voice(request: Request) -> dict:
    user = _authenticated_app_user(request)
    return {"removed": dub_service(request.app.state.container).delete_voice(user)}


@router.post("/api/me/auto-dub/draft")
def make_draft(body: DraftIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "auto-dub-draft", limit=8)
    video = _decode(body.data, 82_000_000)
    body.data = ""  # the text of a video is 60 MB: not kept for the minutes its reading takes
    return _draft(request, user, video, body.mime, body.language)


@router.post("/api/me/auto-dub/draft/file")
def make_draft_from_file(request: Request, file: UploadFile = File(...), mime: str = Form("video/mp4", max_length=100),
                         language: str = Form("te", max_length=12)) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "auto-dub-draft", limit=8)
    with uploaded.on_disk(file, too_big="TOO_LARGE", empty="EMPTY") as video:
        return _draft(request, user, video, mime, language)


def _draft(request: Request, user: str, video: Video, said: str, language: str) -> dict:
    mime = said if said in cash_video.VIDEO_MIMES else "video/mp4"
    container: Any = request.app.state.container
    out = auto_dub.draft(getattr(container, "universal_image_service", None), video, mime,
                         LANGUAGES.get(language, "Telugu"))
    if not out["ok"]:
        raise HTTPException(status_code=422, detail=out.get("hint") or "NOTHING_WRITTEN")
    job = dub_service(container).new_job(user, video, out["seconds"])
    return {"job": job, "seconds": out["seconds"], "title": out["title"], "lines": out["lines"]}


@router.post("/api/me/auto-dub/{job}/make")
def make_video(job: str, body: MakeIn, request: Request) -> dict:
    user = _authenticated_app_user(request)
    rate_limit.check(request, "auto-dub-make", limit=6)
    container: Any = request.app.state.container
    service = dub_service(container)
    meta = service.job(job, user)
    if not meta:
        raise HTTPException(status_code=404, detail="EXPIRED")
    if not service.voice_of(user):
        raise HTTPException(status_code=409, detail="NO_VOICE")
    credits = ai_credits(container)
    paise = credits.price("auto_dub") * auto_dub.minutes_of(float(meta.get("seconds") or 0))
    ref = f"dub:{job}"
    try:
        credits.spend(user, paise, ref, feature="auto_dub", note="ఆటో డబ్")
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
        raise
    out = service.make(job, user, body.lines, _elevenlabs(container))
    if not out["ok"]:
        credits.release(user, ref)
        raise HTTPException(status_code=503 if out["code"] in ("voice_unavailable", "mix_failed") else 422,
                            detail=out["code"])
    return {"ok": True, "video_url": f"/api/me/auto-dub/{job}/video", "spoken": out["spoken"],
            "skipped": out["skipped"]}


@router.get("/api/me/auto-dub/{job}/video")
def dubbed_video(job: str, request: Request):
    user = _authenticated_app_user(request)
    path = dub_service(request.app.state.container).result_path(job, user)
    if not path:
        raise HTTPException(status_code=404, detail="EXPIRED")
    return FileResponse(path, media_type="video/mp4", filename="askodox-dub.mp4")
