"""Paid notifications routes (owner 2026-11-24): any signed-in person sends one; receivers open it in the app."""
from __future__ import annotations

import base64
import binascii
from typing import Any, Dict, Optional

from fastapi import APIRouter, HTTPException, Request, Response
from pydantic import BaseModel, Field

from app.api.routes.pos import _store, _user
from app.services import platform_settings
from app.services.notice_broadcast import NoticeBroadcast, NoticeError
from app.services.notice_offers import NoticeOffers

router = APIRouter(tags=["Notices"])


def _service(request: Request) -> NoticeBroadcast:
    container: Any = request.app.state.container
    existing = getattr(container, "notice_broadcast", None)
    if existing is None:
        existing = NoticeBroadcast(_store(request).db_path, setting=platform_settings.get)
        try:
            container.notice_broadcast = existing
        except Exception:
            pass
    return existing


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except NoticeError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message,
                                                              **error.extra})


class Audience(BaseModel):
    audience: str = Field(default="followers", max_length=12)
    business_id: str = Field(default="", max_length=64)
    radius_km: float = Field(default=3, ge=0, le=20)
    lat: Optional[float] = Field(default=None, ge=-90, le=90)
    lon: Optional[float] = Field(default=None, ge=-180, le=180)


def _offers(request: Request) -> NoticeOffers:
    container: Any = request.app.state.container
    existing = getattr(container, "notice_offers", None)
    if existing is None:
        def write(prompt: str) -> str:
            ai = getattr(container, "universal_ai_assistant_service", None)
            if not callable(getattr(ai, "write_text", None)):
                raise RuntimeError("no writer")
            return ai.write_text(prompt, max_tokens=300)

        existing = NoticeOffers(_service(request), writer=write)
        try:
            container.notice_offers = existing
        except Exception:
            pass
    return existing


class DraftIn(BaseModel):
    business_id: str = Field(min_length=1, max_length=64)
    say: str = Field(default="", max_length=600)
    again: str = Field(default="", max_length=40)
    lang: str = Field(default="te", max_length=8)


class AnswerIn(BaseModel):
    business_id: str = Field(min_length=1, max_length=64)
    card: str = Field(max_length=12)
    ref: str = Field(default="", max_length=64)
    answer: str = Field(max_length=6)


class NoticeIn(Audience):
    ref: str = Field(default="", max_length=64)
    auto: bool = False
    lang: str = Field(default="", max_length=8)
    title: str = Field(min_length=1, max_length=120)
    body: str = Field(default="", max_length=400)
    image_base64: str = Field(default="", max_length=4_100_000)
    image_mime: str = Field(default="", max_length=20)
    client_txn_id: str = Field(min_length=1, max_length=64)


@router.post("/api/notices/preview")
def preview(body: Audience, request: Request) -> Dict[str, Any]:
    """How many people it would reach today and what it costs (nothing is sent)."""
    user = _user(request, bucket="notices", limit=60)
    from app.api.routes.ai_credits import ai_credits

    out = _call(_service(request).preview, user, audience=body.audience, business_id=body.business_id,
                radius_km=body.radius_km, lat=body.lat, lon=body.lon)
    credits = ai_credits(request.app.state.container)
    out["charging"] = bool(credits.settings()["charging"])
    out["balance_paise"] = credits.balance(user).get("live", 0)
    return out


@router.post("/api/notices")
def send(body: NoticeIn, request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="notices_send", limit=10)
    image = b""
    if body.image_base64:
        try:
            image = base64.b64decode(body.image_base64, validate=True)
        except (binascii.Error, ValueError):
            raise HTTPException(status_code=400, detail={"code": "image", "message": "The picture could not be read."})
    return _call(send_one, request, user, title=body.title, body=body.body, image=image, image_mime=body.image_mime,
                 audience=body.audience, business_id=body.business_id, radius_km=body.radius_km, lat=body.lat,
                 lon=body.lon, client_txn_id=body.client_txn_id, ref=body.ref, auto=body.auto, lang=body.lang)


def send_one(request: Request, user: str, **fields: Any) -> Dict[str, Any]:
    """Stores, charges and sends one notification (the offer page and the shop talk)."""
    container: Any = request.app.state.container
    from app.api.routes.ai_credits import ai_credits
    from app.services.ai_credits import CreditsError

    credits, service = ai_credits(container), _service(request)

    def charge(ref: str, paise: int) -> Dict[str, Any]:
        try:
            return credits.spend(user, paise, f"notice:{ref}", feature="notice", note="notification",
                                 people=paise // rate if (rate := int(service.setting("notices.rate_paise"))) > 0 else 0)
        except CreditsError as error:
            raise NoticeError(402, "AI_CREDITS_LOW", "Not enough AI Credits for this many people. Recharge a little "
                                                     "or choose fewer people.", **(error.detail or {}))

    out = service.create(user, charge=charge, **fields)
    people = out.pop("people", None)
    if people is not None:  # a new notification (a repeat of the same tap returns the stored one)
        def unused(paise: int) -> None:
            credits.refund_unused(user, f"notice:{out['id']}", paise, feature="notice")

        from app.services.push_service import push_service

        service.deliver_async(out["id"], push_service(container), on_unused=unused)
        out["people"] = len(people)
    return out


class Reach:
    """What the shop talk needs to reach people (``services/shop_reach.py``)."""

    def __init__(self, request: Request, user: str) -> None:
        from app.api.routes.shop_links import links

        self.request, self.user = request, user
        self.offers, self.links = _offers(request), links(request)

    def send(self, c: Dict[str, Any], txn: str) -> None:
        image, mime = self.offers.picture_of(self.user, c["business"], c["title"], c["ref"])
        send_one(self.request, self.user, title=c["title"], body=c["body"], image=image, image_mime=mime, audience=c["audience"],
                 business_id=c["business"], radius_km=c["km"], client_txn_id=txn, ref=c["ref"], auto=c["auto"], lang=c["lang"])

    def credits(self) -> int | None:
        from app.api.routes.ai_credits import ai_credits

        credits = ai_credits(self.request.app.state.container)
        return int(credits.balance(self.user).get("live", 0)) if credits.settings()["charging"] else None

    def waiting(self, business_id: str) -> list:
        from app.services.pos_customer_suggestions import suggestions

        with _store(self.request)._connect() as conn:
            return suggestions(conn, business_id)


@router.get("/api/notices/mine")
def mine(request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="notices", limit=120)
    return {"notices": _service(request).mine(user)}


def _charging(request: Request, user: str, out: Dict[str, Any]) -> Dict[str, Any]:
    from app.api.routes.ai_credits import ai_credits

    credits = ai_credits(request.app.state.container)
    out["charging"] = bool(credits.settings()["charging"])
    out["balance_paise"] = credits.balance(user).get("live", 0)
    return out


@router.post("/api/notices/draft")
def draft(body: DraftIn, request: Request) -> Dict[str, Any]:
    """The whole notification, ready: words, picture, who, how many, price. Nothing is sent, nothing is charged."""
    user = _user(request, bucket="notices_draft", limit=20)
    out = _call(_offers(request).draft, user, body.business_id, say=body.say, again=body.again, lang=body.lang)
    image = out.pop("image", b"")
    out["image_base64"] = base64.b64encode(image).decode("ascii") if image else ""
    return _charging(request, user, out)


@router.get("/api/notices/home")
def home(business_id: str, request: Request, lang: str = "te") -> Dict[str, Any]:
    """The ONE card of the shop's Home ({} = nothing to say now)."""
    user = _user(request, bucket="notices", limit=120)
    out = _call(_offers(request).home, user, business_id, lang)
    return _charging(request, user, out) if out else {}


@router.post("/api/notices/home/answer")
def home_answer(body: AnswerIn, request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="notices", limit=120)
    _call(_offers(request).answer, user, body.business_id, body.card, body.ref, body.answer)
    return {"ok": True}


@router.get("/api/notices/received")
def received(request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="notices", limit=120)
    return {"offers": _offers(request).received(user)}


@router.get("/api/notices/{notice_id}")
def open_notice(notice_id: str, request: Request) -> Dict[str, Any]:
    user = _user(request, bucket="notices", limit=240)
    out = _call(_service(request).open, notice_id, user)
    offers = _offers(request)
    if out["mine"]:
        out["result"] = _call(offers.result, notice_id, user)
    return {**out, **offers.ways(out.get("business_id"))}


@router.get("/api/notices/{notice_id}/image")
def notice_image(notice_id: str, request: Request) -> Response:
    user = _user(request, bucket="notices", limit=240)
    data, mime = _call(_service(request).image, notice_id, user)
    return Response(content=data, media_type=mime or "image/png", headers={"Cache-Control": "private, max-age=86400"})
