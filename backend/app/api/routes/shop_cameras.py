"""Shop CCTV + AI routes (owner 2026-12-01). Owner sets the cameras up; the shop's own spare phone (signed in as a member)
sends ONE still picture per camera every few minutes -- only numbers are kept. Staff approve kind-level lessons."""
from __future__ import annotations

from typing import Any, Dict, List, Optional

import base64
import binascii
import uuid

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services.shop_cameras import CameraError, ShopCameras

router = APIRouter(tags=["Shop cameras"])


def _service(request: Request) -> ShopCameras:
    container: Any = request.app.state.container
    existing = getattr(container, "shop_cameras", None)
    if existing is None:
        existing = ShopCameras(container.settings.database_path, _store(request))
        try:
            container.shop_cameras = existing
        except Exception:
            pass
    return existing


def _run(fn, *args, **kwargs):
    try:
        return _call(fn, *args, **kwargs)
    except CameraError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})


class CameraIn(BaseModel):
    cam_no: int = Field(ge=1, le=64)
    name: str = Field(default="", max_length=40)
    role: str = Field(default="other", pattern="^(door|rack|counter|gate|kitchen|store_room|other)$")
    racks: List[str] = Field(default_factory=list, max_length=8)
    # {rack name: [x1, y1, x2, y2]} as 0..1 fractions of the camera picture (owner 2026-12-20: draw each rack once)
    areas: Dict[str, List[float]] = Field(default_factory=dict)


class SetupIn(BaseModel):
    brand: str = Field(default="other", max_length=20)
    every_min: int = Field(default=15, ge=5, le=120)
    learn_ok: bool = False
    cameras: List[CameraIn] = Field(default_factory=list, max_length=16)


class DecideIn(BaseModel):
    approve: bool


@router.get("/api/pos/businesses/{business_id}/cameras")
def get_setup(business_id: str, request: Request) -> dict:
    return _run(_service(request).setup, business_id, _user(request))


@router.put("/api/pos/businesses/{business_id}/cameras")
def put_setup(business_id: str, body: SetupIn, request: Request) -> dict:
    return _run(_service(request).save, business_id, _user(request), brand=body.brand, every_min=body.every_min,
                learn_ok=body.learn_ok, cameras=[c.model_dump() for c in body.cameras])


class PictureIn(BaseModel):
    data: str = Field(max_length=2_100_000)
    mime: str = Field(default="image/jpeg", max_length=40)
    trigger: str = Field(default="timer", max_length=10)  # timer | motion | relook | manual (a hand photo: never a moment)


@router.post("/api/pos/businesses/{business_id}/cameras/{cam_no}/read")
def read_picture(business_id: str, cam_no: int, body: PictureIn, request: Request) -> dict:
    """ONE still picture (base64) from the shop's spare phone. Only numbers are kept; the picture is dropped."""
    user = _user(request)
    try:
        data = base64.b64decode(body.data, validate=False)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail={"code": "bad_picture", "message": "Picture could not be read."})
    if not data:
        raise HTTPException(status_code=400, detail={"code": "bad_picture", "message": "Picture could not be read."})
    container: Any = request.app.state.container
    images = getattr(container, "universal_image_service", None)
    from app.services.ai_credits import CreditsError
    from app.api.routes.ai_credits import ai_credits

    credits = ai_credits(container)
    ref = f"cam:{uuid.uuid4().hex}"
    try:  # camera trial (owner 2026-12-18): readings during a watching trial are on ASKODOX, capped a day
        from app.services import camera_trial

        if camera_trial.service(container).free_read(business_id):
            out = _run(_service(request).read, business_id, user, cam_no, data, body.mime, images, body.trigger)
            _red(container, business_id, cam_no, out)
            _jobs(container, business_id, cam_no, out)
            _moment(container, business_id, user, cam_no, body.trigger, data, out)
            return out
    except HTTPException:
        raise
    except Exception:
        pass
    from app.api.routes.shop_plans import camera_minute

    camera_minute(container, business_id)
    try:  # one AI Credits image use per picture (free while charging is OFF), given back when nothing was read
        credits.reserve(user, "photo_read", ref, business_id=business_id)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail={"code": "AI_CREDITS_LOW", "message": "AI Credits low."})
        raise
    try:
        out = _run(_service(request).read, business_id, user, cam_no, data, body.mime, images, body.trigger)
    except Exception:
        credits.release(user, ref)
        raise
    if out.get("people") is None and all(v == "unknown" for v in (out.get("racks") or {}).values()):
        credits.release(user, ref)
    _red(container, business_id, cam_no, out)
    _jobs(container, business_id, cam_no, out)
    _moment(container, business_id, user, cam_no, body.trigger, data, out)
    return out


def _red(container: Any, business_id: str, cam_no: int, out: Dict[str, Any]) -> None:
    """Camera team slice 4 (section 7.2 / 7.5): smoke and a person at night. Called straight from here, never behind
    camera-job routing, a trial, hour caps or the no-reopen wait. ``relook`` asks the phone for a second look."""
    try:
        from app.services import camera_jobs
        from app.services.push_service import push_service

        red = camera_jobs.service(container).red_from_reading(business_id, int(cam_no), out, push_service(container))
        if red.get("relook"):
            out["relook"] = True
            out["relook_in_sec"] = 120
    except Exception:
        pass


def _jobs(container: Any, business_id: str, cam_no: int, out: Dict[str, Any]) -> None:
    """Camera jobs (owner 2026-12-18): an empty rack / an empty counter becomes work on the right person's phone."""
    try:
        from app.services import camera_jobs
        from app.services.push_service import push_service

        camera_jobs.service(container).from_reading(business_id, int(cam_no), out, push_service(container))
    except Exception:
        pass


def _moment(container: Any, business_id: str, user: str, cam_no: int, trigger: str, picture: bytes,
             out: Dict[str, Any]) -> None:
    """Camera trial slice 1b: a notable reading during a watching trial asks the phone for ONE blurred picture."""
    try:
        from app.services import camera_trial

        ask = camera_trial.service(container).moment_ask(business_id, user, int(cam_no), trigger, picture)
        if ask:
            out["trial_moment"] = ask
    except Exception:
        pass


class FindRacksIn(BaseModel):
    data: str = Field(max_length=2_100_000)
    mime: str = Field(default="image/jpeg", max_length=40)
    names: List[str] = Field(default_factory=list, max_length=8)


@router.post("/api/pos/businesses/{business_id}/cameras/find-racks")
def find_racks(business_id: str, body: FindRacksIn, request: Request) -> dict:
    """Setup (owner 2026-12-20): ONE picture of a rack camera -> where each rack is, for the owner's yes / redraw.
    Nothing is saved here; the picture is dropped at once. One AI Credits image use (given back when none found)."""
    user = _user(request)
    try:
        data = base64.b64decode(body.data, validate=False)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail={"code": "bad_picture", "message": "Picture could not be read."})
    if not data:
        raise HTTPException(status_code=400, detail={"code": "bad_picture", "message": "Picture could not be read."})
    container: Any = request.app.state.container
    images = getattr(container, "universal_image_service", None)
    from app.services.ai_credits import CreditsError
    from app.api.routes.ai_credits import ai_credits

    credits = ai_credits(container)
    ref = f"camfind:{uuid.uuid4().hex}"
    try:
        credits.reserve(user, "photo_read", ref, business_id=business_id)
    except CreditsError as error:
        if error.code == "insufficient":
            raise HTTPException(status_code=402, detail={"code": "AI_CREDITS_LOW", "message": "AI Credits low."})
        raise
    try:
        out = _run(_service(request).find_racks, business_id, user, data, body.mime, body.names, images)
    except Exception:
        credits.release(user, ref)
        raise
    if not out.get("racks"):
        credits.release(user, ref)
    return out


@router.get("/api/pos/businesses/{business_id}/cameras/today")
def today(business_id: str, request: Request, day: Optional[str] = None) -> dict:
    return _run(_service(request).today, business_id, _user(request), day)


def _staff(request: Request) -> dict:
    from app.api.routes.staff_workspace import _can, _workspace

    principal = _workspace(request)
    if not (_can(principal, "tasks:view") or _can(principal, "support:view")):
        raise HTTPException(status_code=403, detail={"code": "forbidden", "message": "Not allowed."})
    return principal


@router.get("/admin/cc/workspace/business-lessons")
def staff_lessons(request: Request, status: str = "NEW") -> Dict[str, Any]:
    _staff(request)
    status = status if status in ("NEW", "APPROVED", "REJECTED") else "NEW"
    return {"lessons": _service(request).lessons(status)}


@router.post("/admin/cc/workspace/business-lessons/{lesson_id}")
def staff_decide(lesson_id: str, body: DecideIn, request: Request) -> dict:
    principal = _staff(request)
    return _run(_service(request).decide, lesson_id, str(principal.get("id")), body.approve)
