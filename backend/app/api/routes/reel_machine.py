"""Reel Machine routes (see ``app/services/reel_machine.py``). All signed in; the caller comes from the token, never
from the body.

Shop side (the shop OWNER only -- a yes spends the owner's AI Credits; staff 403, a stranger 404):
  GET    /api/pos/businesses/{biz}/reels?lang=te ......... setup guess or schedule, today's card, extra card, history
  POST   /api/pos/businesses/{biz}/reels/preview ......... ONE free sample reel now (first open, before any question)
  POST   /api/pos/businesses/{biz}/reels/setup/change .... {setup, words} -> the changed guess, shown again for a yes
  POST   /api/pos/businesses/{biz}/reels/schedule ........ {setup} = the yes on the setup card
  POST   /api/pos/businesses/{biz}/reels/schedule/pause|resume
  POST   /api/pos/businesses/{biz}/reels/photo ........... {data, mime} one photo for reels (needs_photo)
  POST   /api/pos/businesses/{biz}/reels/seen ............ the first-time spoken line was heard
  POST   /api/pos/businesses/{biz}/reels/{id}/choice ..... {choice: yes|no|stop|retry, change, stop: today|daily|extra}
  POST   /api/pos/businesses/{biz}/reels/{id}/shared ..... the person shared it themselves (counted)
  GET    /api/pos/businesses/{biz}/reels/{id}/video|poster  private, no-store
  DELETE /api/pos/businesses/{biz}/reels/{id} ............ one reel; DELETE .../reels = forget all
Me side (a person without a shop): the same under /api/me/reels.

Nothing is ever posted anywhere by ASKODOX: the person saves and shares the reel themselves.
"""
from __future__ import annotations

import base64
import os
from typing import Any, Dict, Optional

from fastapi import APIRouter, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import rate_limit
from app.services.reel_machine import LOCALES, ReelError, ReelMachine

router = APIRouter(tags=["reel_machine"])


def reels(container: Any) -> ReelMachine:
    found = getattr(container, "reel_machine", None)
    if found is not None:
        return found
    ai = getattr(container, "universal_ai_assistant_service", None)

    def write_text(prompt: str) -> str:
        if ai is None or not hasattr(ai, "write_text"):
            return ""
        return ai.write_text(prompt, max_tokens=700) or ""

    def voice(text: str, language: str) -> Optional[bytes]:
        from app.api.routes.in_app_assistant import _elevenlabs

        spoken = _elevenlabs(container).synthesize(text, locale=LOCALES.get(language, "en-IN"),
                                                   model_override=os.environ.get("ELEVENLABS_KEEP_MODEL", ""))
        return spoken.get("content") if spoken.get("success") else None

    def notify(user: str, **kwargs: Any) -> int:
        from app.services.push_service import push_service

        return push_service(container).notify(user, **kwargs)

    def setting(key: str, default: float) -> float:
        from app.services import platform_settings

        return platform_settings.get(key, None)

    from app.api.routes.ai_credits import ai_credits

    found = ReelMachine(container.settings.database_path, write_text=write_text, voice=voice,
                        credits=ai_credits(container), notify=notify, setting=setting)
    container.reel_machine = found
    return found


def tick(container: Any) -> Dict[str, Any]:
    """Periodic job (every 5 minutes): make due reels overnight, push at the hour, close unanswered days, clean."""
    return reels(container).tick()


def _fail(error: ReelError) -> HTTPException:
    return HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


def _user(request: Request, bucket: str, limit: int = 120) -> str:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"reels-{bucket}:{user}", limit=limit)
    return user


def _biz_scope(request: Request, biz: str, bucket: str, limit: int = 120) -> tuple:
    user = _user(request, bucket, limit)
    service = reels(request.app.state.container)
    from app.api.routes.pos import _store
    from app.services.pos_store import PosError

    store = _store(request)
    try:
        with store._connect() as conn:
            store._require(conn, biz, user, "view")  # a stranger: the shop's 404, as everywhere
            owner = store._business_row(conn, biz)["owner_user_id"]
    except PosError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message}) from None
    if owner != user:  # a yes spends the OWNER's AI Credits: staff never run the shop's reels
        raise HTTPException(status_code=403, detail={"code": "not_owner",
                                                     "message": "Only the shop owner can run its reels."})
    return service, service.scope_biz(biz), user, biz


def _me_scope(request: Request, bucket: str, limit: int = 120) -> tuple:
    user = _user(request, bucket, limit)
    service = reels(request.app.state.container)
    return service, service.scope_me(user), user, None


class SetupBody(BaseModel):
    setup: Dict[str, Any] = Field(default_factory=dict)
    words: str = Field(default="", max_length=300)
    lang: str = Field(default="te", max_length=5)


class ChoiceBody(BaseModel):
    choice: str = Field(min_length=2, max_length=6)
    change: str = Field(default="", max_length=300)
    stop: str = Field(default="", max_length=6)


class SharedBody(BaseModel):
    target: str = Field(default="", max_length=20)


class PhotoBody(BaseModel):
    data: str = Field(min_length=10, max_length=6_000_000)
    mime: str = Field(default="image/jpeg", max_length=20)


class LangBody(BaseModel):
    lang: str = Field(default="te", max_length=5)


# ------------------------------------------------------------ handlers --
def _overview(ctx: tuple, lang: str) -> Dict[str, Any]:
    service, scope, _user_id, _biz = ctx
    try:
        return service.overview(scope, lang)
    except ReelError as error:
        raise _fail(error) from None


def _call(fn: Any, *args: Any, **kwargs: Any) -> Any:
    try:
        return fn(*args, **kwargs)
    except ReelError as error:
        raise _fail(error) from None


def _file(ctx: tuple, reel_id: str, which: str) -> FileResponse:
    service, scope, _user_id, _biz = ctx
    path = _call(service.file_of, scope, reel_id, which)
    return FileResponse(path, media_type="video/mp4" if which == "video" else "image/jpeg",
                        headers={"Cache-Control": "private, no-store"})


def _photo(ctx: tuple, body: PhotoBody) -> Dict[str, Any]:
    service, scope, user, biz = ctx
    raw = body.data.split(",", 1)[1] if body.data.startswith("data:") else body.data
    try:
        data = base64.b64decode(raw, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail={"code": "bad_photo", "message": "The photo could not be read."})
    return {"id": _call(service.add_photo, scope, user, data, body.mime, business_id=biz)}


# ------------------------------------------------------------ shop side --
@router.get("/api/pos/businesses/{biz}/reels")
async def biz_overview(biz: str, request: Request, lang: str = "te") -> Dict[str, Any]:
    ctx = _biz_scope(request, biz, "read")
    return await run_in_threadpool(_overview, ctx, lang)


@router.post("/api/pos/businesses/{biz}/reels/preview")
def biz_preview(biz: str, body: LangBody, request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _biz_scope(request, biz, "preview", limit=10)
    return _call(service.preview, scope, user, body.lang, business_id=biz)


@router.post("/api/pos/businesses/{biz}/reels/setup/change")
async def biz_setup_change(biz: str, body: SetupBody, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _biz_scope(request, biz, "change", limit=30)
    return await run_in_threadpool(_call, service.setup_change, scope, body.setup, body.words)


@router.post("/api/pos/businesses/{biz}/reels/schedule")
def biz_schedule(biz: str, body: SetupBody, request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _biz_scope(request, biz, "schedule", limit=30)
    return _call(service.save_schedule, scope, user, body.setup, business_id=biz)


@router.post("/api/pos/businesses/{biz}/reels/schedule/{action}")
def biz_schedule_state(biz: str, action: str, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _biz_scope(request, biz, "schedule", limit=30)
    if action not in ("pause", "resume"):
        raise HTTPException(status_code=404, detail="Not found")
    return _call(service.set_state, scope, "paused" if action == "pause" else "active", "owner")


@router.post("/api/pos/businesses/{biz}/reels/photo")
def biz_photo(biz: str, body: PhotoBody, request: Request) -> Dict[str, Any]:
    return _photo(_biz_scope(request, biz, "photo", limit=20), body)


@router.post("/api/pos/businesses/{biz}/reels/seen")
def biz_seen(biz: str, request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _biz_scope(request, biz, "seen")
    service.mark_seen(scope, user)
    return {"ok": True}


@router.post("/api/pos/businesses/{biz}/reels/{reel_id}/choice")
async def biz_choice(biz: str, reel_id: str, body: ChoiceBody, request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _biz_scope(request, biz, "choice", limit=40)
    return await run_in_threadpool(_call, service.choose, scope, user, reel_id, body.choice, change=body.change,
                                   stop=body.stop)


@router.post("/api/pos/businesses/{biz}/reels/{reel_id}/shared")
def biz_shared(biz: str, reel_id: str, body: SharedBody, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _biz_scope(request, biz, "shared")
    return _call(service.shared, scope, reel_id, body.target)


@router.get("/api/pos/businesses/{biz}/reels/{reel_id}/video")
def biz_video(biz: str, reel_id: str, request: Request) -> FileResponse:
    return _file(_biz_scope(request, biz, "file", limit=60), reel_id, "video")


@router.get("/api/pos/businesses/{biz}/reels/{reel_id}/poster")
def biz_poster(biz: str, reel_id: str, request: Request) -> FileResponse:
    return _file(_biz_scope(request, biz, "file", limit=120), reel_id, "poster")


@router.delete("/api/pos/businesses/{biz}/reels/{reel_id}")
def biz_delete_one(biz: str, reel_id: str, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _biz_scope(request, biz, "delete", limit=30)
    return {"deleted": _call(service.delete_one, scope, reel_id)}


@router.delete("/api/pos/businesses/{biz}/reels")
def biz_forget(biz: str, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _biz_scope(request, biz, "delete", limit=10)
    return {"removed": service.delete_scope(scope)}


# --------------------------------------------------------------- me side --
@router.get("/api/me/reels")
async def me_overview(request: Request, lang: str = "te") -> Dict[str, Any]:
    ctx = _me_scope(request, "read")
    return await run_in_threadpool(_overview, ctx, lang)


@router.post("/api/me/reels/preview")
def me_preview(body: LangBody, request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _me_scope(request, "preview", limit=10)
    return _call(service.preview, scope, user, body.lang)


@router.post("/api/me/reels/setup/change")
async def me_setup_change(body: SetupBody, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _me_scope(request, "change", limit=30)
    return await run_in_threadpool(_call, service.setup_change, scope, body.setup, body.words)


@router.post("/api/me/reels/schedule")
def me_schedule(body: SetupBody, request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _me_scope(request, "schedule", limit=30)
    return _call(service.save_schedule, scope, user, body.setup)


@router.post("/api/me/reels/schedule/{action}")
def me_schedule_state(action: str, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _me_scope(request, "schedule", limit=30)
    if action not in ("pause", "resume"):
        raise HTTPException(status_code=404, detail="Not found")
    return _call(service.set_state, scope, "paused" if action == "pause" else "active", "owner")


@router.post("/api/me/reels/photo")
def me_photo(body: PhotoBody, request: Request) -> Dict[str, Any]:
    return _photo(_me_scope(request, "photo", limit=20), body)


@router.post("/api/me/reels/seen")
def me_seen(request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _me_scope(request, "seen")
    service.mark_seen(scope, user)
    return {"ok": True}


@router.post("/api/me/reels/{reel_id}/choice")
async def me_choice(reel_id: str, body: ChoiceBody, request: Request) -> Dict[str, Any]:
    service, scope, user, _b = _me_scope(request, "choice", limit=40)
    return await run_in_threadpool(_call, service.choose, scope, user, reel_id, body.choice, change=body.change,
                                   stop=body.stop)


@router.post("/api/me/reels/{reel_id}/shared")
def me_shared(reel_id: str, body: SharedBody, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _me_scope(request, "shared")
    return _call(service.shared, scope, reel_id, body.target)


@router.get("/api/me/reels/{reel_id}/video")
def me_video(reel_id: str, request: Request) -> FileResponse:
    return _file(_me_scope(request, "file", limit=60), reel_id, "video")


@router.get("/api/me/reels/{reel_id}/poster")
def me_poster(reel_id: str, request: Request) -> FileResponse:
    return _file(_me_scope(request, "file", limit=120), reel_id, "poster")


@router.delete("/api/me/reels/{reel_id}")
def me_delete_one(reel_id: str, request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _me_scope(request, "delete", limit=30)
    return {"deleted": _call(service.delete_one, scope, reel_id)}


@router.delete("/api/me/reels")
def me_forget(request: Request) -> Dict[str, Any]:
    service, scope, _user_id, _b = _me_scope(request, "delete", limit=10)
    return {"removed": service.delete_scope(scope)}
