"""CAMERA WORK routes (owner 2026-12-11): show it to the camera, ASKODOX does that page's work.

``/read`` only reads (nothing saved); ``/sale`` and ``/return`` save after the person's yes through the SAME invoice /
credit-note code the counter uses; ``/reel`` joins a shop video's best clips into one video, with a voice when asked.
Design: ``docs/designs/camera-work/design_draft.md`` (section 10 binding); engine: ``app/services/camera_work.py``.
"""
from __future__ import annotations

import base64
import uuid
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import Response
from pydantic import BaseModel, Field

from app.api.ranged import ranged
from app.api.routes.pos import _call, _online_sync, _purchases, _store, _user
from app.services import rate_limit
from app.services.camera_work import CameraWork, MAX_PHOTOS, REEL_MAX_CLIPS, build_reel, reel_script

router = APIRouter(prefix="/api/pos", tags=["POS camera work"])

PHOTO_MIMES = ("image/jpeg", "image/png", "image/webp")


def _camera(request: Request) -> CameraWork:
    from app.services.push_service import push_service

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_camera_work", None)
    if existing is None or existing.store is not store:
        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            try:
                push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
            except Exception:
                pass

        existing = CameraWork(store, notify=notify)
        try:
            container.pos_camera_work = existing
        except Exception:
            pass
    return existing


def _photos(images: List[Dict[str, Any]]) -> list:
    out = []
    for entry in images[:MAX_PHOTOS]:
        raw = str(entry.get("data") or "")
        if len(raw) > 6_000_000:
            raise HTTPException(status_code=413, detail="Photo too large. Use a smaller picture.")
        try:
            data = base64.b64decode(raw, validate=False)
        except Exception:
            raise HTTPException(status_code=400, detail="Photo could not be read.") from None
        mime = str(entry.get("mime") or "image/jpeg").lower()
        if mime not in PHOTO_MIMES:
            raise HTTPException(status_code=400, detail="Send a JPEG or PNG photo.")
        out.append((data, mime))
    if not out:
        raise HTTPException(status_code=400, detail="Show something to the camera first.")
    return out


class ReadIn(BaseModel):
    images: List[Dict[str, Any]] = Field(default_factory=list, max_length=MAX_PHOTOS)
    hint: str = Field(default="", max_length=20)  # the chip the person tapped: "this is a ..."


@router.get("/businesses/{business_id}/camera-work/kinds")
def camera_kinds(business_id: str, request: Request, lang: str = "te") -> dict:
    return _call(_camera(request).kinds, business_id, _user(request), lang)


@router.post("/businesses/{business_id}/camera-work/read")
def camera_read(business_id: str, body: ReadIn, request: Request) -> dict:
    """Photo(s) -> what it is + that page's PREVIEW. Nothing is saved. Members only, checked before any AI call."""
    from app.api.routes.pos import _bill_photo
    from app.api.routes.pos_frontdesk import _desk
    from app.services import pos_bill_photo

    user = _user(request, "camera-work", 30)
    photos = _photos(body.images)
    container = getattr(request.app.state, "container", None)
    service = getattr(container, "universal_image_service", None)
    readers = {
        "product": lambda imgs: pos_bill_photo.read_product(service, imgs[:2]),
        "shelf": lambda imgs: _desk(request).parse_shelf_photo(business_id, user, imgs, service),
        "menu_board": lambda imgs: _desk(request).parse_menu_photo(business_id, user, imgs, service),
        # Nothing known was seen: a banner without prices, or goods without a packet (names only).
        "goods": lambda imgs: _desk(request).parse_menu_photo(business_id, user, imgs, service, goods=True),
        "supplier_bill": lambda imgs: _bill_photo(request).preview(business_id, user, imgs, service),
    }
    from app.api.routes.shop_plans import plan_use

    with plan_use(request, business_id, user, "photo") as use:
        out = _call(_camera(request).read, business_id, user, photos, service, hint=body.hint, readers=readers)
        if out.get("kind") in (None, "", "other"):
            use.empty()
    return out


class GoodsIn(BaseModel):
    images: List[Dict[str, Any]] = Field(default_factory=list, max_length=MAX_PHOTOS)


@router.post("/businesses/{business_id}/camera-work/goods")
def camera_goods(business_id: str, body: GoodsIn, request: Request) -> dict:
    """What one customer is taking -> the shop's own items + counts for the bill page. Nothing saved, photo not kept."""
    user = _user(request, "camera-goods", 30)
    photos = _photos(body.images)
    service = getattr(getattr(request.app.state, "container", None), "universal_image_service", None)
    from app.api.routes.shop_plans import plan_use

    with plan_use(request, business_id, user, "photo") as use:  # one photo fill of the shop's plan, once plans are on
        out = _call(_camera(request).goods, business_id, user, photos, service)
        if not out["read"]:
            use.empty()
    return out


class SaleLineIn(BaseModel):
    name: str = Field(default="", max_length=80)
    product_id: Optional[str] = Field(default=None, max_length=64)
    qty_milli: int = Field(ge=1, le=1_000_000_000)
    unit_price_paise: int = Field(ge=0, le=1_000_000_000)
    unit: str = Field(default="pcs", max_length=12)
    rate_bp: int = Field(default=0, ge=0, le=4000)


class SaleIn(BaseModel):
    card_nonce: str = Field(min_length=8, max_length=64)
    lines: List[SaleLineIn] = Field(min_length=1, max_length=300)
    pay: str = Field(default="cash", max_length=20)
    customer_id: Optional[str] = Field(default=None, max_length=64)
    part_paid_paise: int = Field(default=0, ge=0)
    bill_no: str = Field(default="", max_length=40)
    bill_date: str = Field(default="", max_length=10)
    photo_sha256: str = Field(default="", max_length=64)
    photo: str = Field(default="", max_length=6_000_000)  # the slip itself, kept as a small proof picture


def _proof(raw: str) -> Optional[bytes]:
    if not raw:
        return None
    try:
        return base64.b64decode(raw, validate=False)
    except Exception:
        return None


@router.post("/businesses/{business_id}/camera-work/sale")
def camera_sale(business_id: str, body: SaleIn, request: Request) -> dict:
    """The person said yes to the slip: today's sale through the SAME invoice code as the counter."""
    data = body.model_dump()
    data["lines"] = [line.model_dump() for line in body.lines]
    data["_photo_bytes"] = _proof(data.pop("photo", ""))
    out = _call(_camera(request).save_sale, business_id, _user(request), data)
    _online_sync(request, business_id, [line.get("product_id") for line in out.get("lines") or []])
    return out


class ReturnLineIn(BaseModel):
    line_no: int = Field(ge=1)
    qty_milli: int = Field(ge=0)
    restock: bool = True


class ReturnIn(BaseModel):
    card_nonce: str = Field(min_length=8, max_length=64)
    invoice_id: str = Field(min_length=1, max_length=64)
    lines: List[ReturnLineIn] = Field(min_length=1, max_length=100)
    reason: str = Field(default="not_wanted", max_length=20)
    refund_how: str = Field(default="refund", pattern="^(refund|dues)$")
    refund_method: str = Field(default="cash", max_length=20)
    photo_sha256: str = Field(default="", max_length=64)
    photo: str = Field(default="", max_length=6_000_000)


@router.post("/businesses/{business_id}/camera-work/return")
def camera_return(business_id: str, body: ReturnIn, request: Request) -> dict:
    """The person said yes to the return: the SAME credit note as the counter's return."""
    data = body.model_dump()
    data["lines"] = [line.model_dump() for line in body.lines]
    data["_photo_bytes"] = _proof(data.pop("photo", ""))
    out = _call(_camera(request).save_return, business_id, _user(request), data)
    _online_sync(request, business_id, None)
    return out


class ReturnPreviewIn(BaseModel):
    invoice_id: str = Field(min_length=1, max_length=64)


@router.post("/businesses/{business_id}/camera-work/return/preview")
def camera_return_preview(business_id: str, body: ReturnPreviewIn, request: Request) -> dict:
    """The return card for a bill the person picked (when the photo's number matched no single bill)."""
    return _call(_camera(request).return_preview, business_id, _user(request), body.invoice_id)


class ReelItemIn(BaseModel):
    name: str = Field(default="", max_length=80)
    price_paise: int = Field(default=0, ge=0)
    clip: str = Field(default="", max_length=40)  # a draft clip token from the video just read
    product_id: str = Field(default="", max_length=80)  # or a saved item with its own reel


class ReelIn(BaseModel):
    items: List[ReelItemIn] = Field(min_length=1, max_length=REEL_MAX_CLIPS)
    voice: bool = True
    lang: str = Field(default="te", pattern="^(te|en)$")
    gender: str = Field(default="female", pattern="^(female|male)$")
    by_name: bool = False  # the items were just added: find each one's saved reel by its name


@router.post("/businesses/{business_id}/camera-work/reel")
def camera_reel(business_id: str, body: ReelIn, request: Request) -> dict:
    """The video's best scenes joined into one vertical video, with the shop's items read out when ``voice``. One AI
    Credits ``image`` use for a voiced video (given back when it could not be made)."""
    from app.api.routes.ai_credits import ai_credits
    from app.api.routes.reel_machine import _RENDER
    from app.services.ai_credits import CreditsError
    from app.services.product_video import synthesize

    user = _user(request, "camera-reel", 6)
    camera = _camera(request)
    clips = _call(camera.reel_clips, business_id, user, [i.clip for i in body.items if i.clip],
                  [i.product_id for i in body.items if i.product_id and not i.clip],
                  [i.name for i in body.items if body.by_name and i.name])
    if not clips:
        raise HTTPException(status_code=400, detail={"code": "clips", "message": "These scenes are not here any more."
                                                                                " Read the video again."})
    container: Any = request.app.state.container
    voice_bytes, ref, credits = None, "", None
    if body.voice:
        with _store(request)._connect() as conn:
            shop = _store(request)._business_row(conn, business_id)["name"]
        script = reel_script(shop, [i.model_dump() for i in body.items], body.lang)
        if script:
            credits = ai_credits(container)
            ref = f"camreel:{uuid.uuid4().hex}"
            try:
                credits.reserve(user, "photo_read", ref, business_id=business_id)
            except CreditsError as error:
                if error.code == "insufficient":
                    raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
                raise
            try:
                voice_bytes, _path = synthesize(container, script, body.gender)
            except Exception:
                voice_bytes = None
    video = build_reel(clips, voice_bytes, lock=_RENDER)
    if credits is not None and (not video or not voice_bytes):
        credits.release(user, ref)
    if not video:
        raise HTTPException(status_code=503, detail={"code": "reel", "message": "The video could not be made. Try"
                                                                              " again."})
    token = camera.keep_reel(business_id, video, bool(voice_bytes))
    return {"token": token, "voiced": bool(voice_bytes), "clips": len(clips), "bytes": len(video),
            "voice_missing": body.voice and not voice_bytes}


@router.get("/businesses/{business_id}/camera-work/reel/{token}")
def camera_reel_video(business_id: str, token: str, request: Request):
    """The made video for the in-app player / share sheet (the random 24-hour token is the key)."""
    rate_limit.check(request, "camera-reel-get", limit=120)
    video = _call(_camera(request).reel, business_id, token)
    return ranged(request, video, "video/mp4", {"Cache-Control": "private, max-age=600"})


@router.get("/businesses/{business_id}/camera-work/log")
def camera_log(business_id: str, request: Request) -> dict:
    """Owner only: what staff saved with the camera, with a small picture of each paper (90 days)."""
    return {"log": _call(_camera(request).log, business_id, _user(request))}


@router.get("/businesses/{business_id}/camera-work/log/{log_id}/photo")
def camera_log_photo(business_id: str, log_id: str, request: Request):
    data = _call(_camera(request).log_thumb, business_id, _user(request), log_id)
    return Response(data, media_type="image/jpeg", headers={"Cache-Control": "private, max-age=3600"})
