"""Camera eyes routes (owner 2026-12-10, docs/designs/camera-eyes/design_draft.md).

The shop's camera phone works everything out itself; these routes give the plan, keep sealed boxes of counts for the
owner's phone, turn a night movement into ONE alarm, and look at one setup picture / one scale crop (never kept).
Device calls carry the camera phone's own secret in ``X-Eyes-Device``."""
from __future__ import annotations

import base64
import binascii
import uuid
from typing import Any, Optional

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _user
from app.services import camera_eyes
from app.services.camera_eyes import CameraEyes, EyesError

router = APIRouter(tags=["Camera eyes"])


def _service(request: Request) -> CameraEyes:
    return camera_eyes.service(request.app.state.container)


def _push(request: Request) -> Any:
    try:
        from app.services.push_service import push_service

        return push_service(request.app.state.container)
    except Exception:
        return None


def _secret(request: Request) -> Optional[str]:
    return request.headers.get("x-eyes-device") or None


def _run(fn, *args, **kwargs):
    try:
        return _call(fn, *args, **kwargs)
    except EyesError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


def _picture(data: str) -> bytes:
    try:
        raw = base64.b64decode(data, validate=False)
    except (binascii.Error, ValueError):
        raw = b""
    if not raw:
        raise HTTPException(status_code=400, detail={"code": "bad_picture", "message": "Picture could not be read."})
    return raw


class DeviceIn(BaseModel):
    push_token: str = Field(default="", max_length=400)
    kid: str = Field(default="", max_length=32)


class AliveIn(BaseModel):
    guard_from: Optional[str] = Field(default=None, max_length=40)
    guard_to: Optional[str] = Field(default=None, max_length=40)
    push_token: Optional[str] = Field(default=None, max_length=400)


class BoxIn(BaseModel):
    box: str = Field(max_length=16_000)
    news: bool = False


class AlertIn(BaseModel):
    cam_name: str = Field(default="", max_length=40)


class ListenIn(BaseModel):
    on: bool


class PictureIn(BaseModel):
    data: str = Field(max_length=2_100_000)
    mime: str = Field(default="image/jpeg", max_length=40)


@router.get("/api/pos/businesses/{business_id}/camera-eyes/plan")
def plan(business_id: str, request: Request) -> dict:
    return _run(_service(request).plan, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/camera-eyes/device")
def device(business_id: str, body: DeviceIn, request: Request) -> dict:
    return _run(_service(request).register_device, business_id, _user(request), body.push_token, body.kid)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/alive")
def alive(business_id: str, body: AliveIn, request: Request) -> dict:
    return _run(_service(request).alive, business_id, _user(request), _secret(request), body.guard_from,
                body.guard_to, body.push_token)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/relay")
def relay_put(business_id: str, body: BoxIn, request: Request) -> dict:
    return _run(_service(request).relay_put, business_id, _user(request), _secret(request), body.box,
                _push(request), body.news)


@router.get("/api/pos/businesses/{business_id}/camera-eyes/relay")
def relay_get(business_id: str, request: Request, after: int = 0, limit: int = 200) -> dict:
    return _run(_service(request).relay_get, business_id, _user(request), after, limit)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/alert")
def alert(business_id: str, body: AlertIn, request: Request) -> dict:
    return _run(_service(request).alert, business_id, _user(request), _secret(request), body.cam_name, _push(request))


@router.get("/api/pos/businesses/{business_id}/camera-eyes/alerts")
def alerts(business_id: str, request: Request) -> dict:
    return _run(_service(request).alerts, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/camera-eyes/listen")
def listen(business_id: str, body: ListenIn, request: Request) -> dict:
    return _run(_service(request).listen, business_id, _user(request), body.on)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/quiet")
def quiet(business_id: str, request: Request) -> dict:
    return _run(_service(request).quiet, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/camera-eyes/guess")
def guess(business_id: str, body: PictureIn, request: Request) -> dict:
    """ONE setup picture (faces blurred on the phone). ASKODOX pays (capped). The picture is dropped."""
    images = getattr(request.app.state.container, "universal_image_service", None)
    return _run(_service(request).guess, business_id, _user(request), _picture(body.data), body.mime, images)


@router.post("/api/pos/businesses/{business_id}/camera-eyes/ask")
def ask(business_id: str, body: PictureIn, request: Request) -> dict:
    """ONE crop of a scale display the phone could not read: one AI Credits image use, given back when unread."""
    user = _user(request)
    data = _picture(body.data)
    container: Any = request.app.state.container
    images = getattr(container, "universal_image_service", None)
    from app.api.routes.ai_credits import ai_credits
    from app.services.ai_credits import CreditsError

    service = _service(request)
    _run(service._device, business_id, user, _secret(request))  # never charge a call that is not the camera phone
    credits = ai_credits(container)
    ref = f"eyes:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "image", ref)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail={"code": "AI_CREDITS_LOW", "message": "AI Credits low."})
        raise
    try:
        out = _run(service.ask, business_id, user, _secret(request), data, body.mime, images)
    except Exception:
        credits.release(user, ref)
        raise
    if out.get("kg") is None:
        credits.release(user, ref)
    return out


def watch_tick(container: Any) -> Any:
    """Periodic (every 5 min): a quiet ARMED camera phone -> one alarm a night; expired boxes / old rows purged."""
    from app.services.push_service import push_service

    try:
        push = push_service(container)
    except Exception:
        push = None
    return camera_eyes.service(container).watch(push)
