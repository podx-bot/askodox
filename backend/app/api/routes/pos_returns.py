"""Returns at any hour (owner 2026-12-05): customer asks from a bill, shop rules decide, pickup by the shop's own
people, refund recorded as the shop's credit note. See ``app/services/pos_returns.py``."""
from __future__ import annotations

from typing import Any, List, Optional

from fastapi import APIRouter, Depends, Request
from fastapi.responses import HTMLResponse, RedirectResponse
from starlette.datastructures import FormData
from pydantic import BaseModel, Field

from app.api.read_first import whole_form
from app.api.routes.pos import _call, _store, _user
from app.services import pos_return_pages as pages
from app.services import rate_limit
from app.services.pos_returns import PHOTO_MAX, PosError, PosReturns, read_photos

router = APIRouter(tags=["POS returns"])
page_router = APIRouter(tags=["POS returns"])


def _returns(request: Request) -> PosReturns:
    from app.api.routes.pos_delivery import _jobs
    from app.services.push_service import push_service

    container: Any = request.app.state.container

    def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
        try:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
        except Exception:
            pass

    try:
        jobs = _jobs(request)
    except Exception:
        jobs = None
    image_service = getattr(container, "universal_image_service", None)

    def photo_reader(photos, reason, items, reference=None):
        return read_photos(image_service, photos, reason, items, reference)

    return PosReturns(_store(request), notify=notify, deliveries=jobs, photo_reader=photo_reader)


class LineIn(BaseModel):
    line_no: int = Field(ge=1)
    qty_milli: int = Field(default=0, ge=0)


class ReturnIn(BaseModel):
    invoice_id: str = Field(min_length=1, max_length=64)
    lines: List[LineIn] = Field(default_factory=list, max_length=50)
    reason: str = Field(max_length=20)
    note: str = Field(default="", max_length=200)
    when: str = Field(default="now", max_length=20)
    address: str = Field(default="", max_length=200)
    lat: Optional[float] = None
    lng: Optional[float] = None
    bring_self: bool = False
    photos: List[str] = Field(default_factory=list, max_length=PHOTO_MAX)


class DecideIn(BaseModel):
    yes: bool
    reason: str = Field(default="", max_length=160)


class ReceivedIn(BaseModel):
    method: str = Field(max_length=20)
    restock: bool = True


class SayIn(BaseModel):
    text: str = Field(min_length=1, max_length=300)


# ---------------------------------------------------------------------------- customer
@router.get("/api/me/returns")
def my_returns(request: Request) -> dict:
    return _call(_returns(request).mine, _user(request, "returns", 240))


@router.get("/api/me/returns/options/{invoice_id}")
def return_options(invoice_id: str, request: Request) -> dict:
    return _call(_returns(request).options, _user(request, "returns", 240), invoice_id)


@router.post("/api/me/returns")
def ask_return(body: ReturnIn, request: Request) -> dict:
    service = _returns(request)

    def ask(user: str, data: dict) -> dict:
        if any(len(photo) > 9_000_000 for photo in data.get("photos") or []):
            raise PosError(400, "photo", "Send a photo (JPEG / PNG / WebP, up to 6 MB).")
        return service.ask(user, data)
    return _call(ask, _user(request, "returns-ask", 30), body.model_dump())


@router.post("/api/me/returns/{rid}/cancel")
def cancel_return(rid: str, request: Request) -> dict:
    return _call(_returns(request).cancel, _user(request, "returns", 240), rid)


# ---------------------------------------------------------------------------- shop
@router.get("/api/pos/businesses/{business_id}/returns")
def shop_returns(business_id: str, request: Request) -> dict:
    return _call(_returns(request).shop_list, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/returns/{rid}/decide")
def shop_decide(business_id: str, rid: str, body: DecideIn, request: Request) -> dict:
    return _call(_returns(request).decide_owner, business_id, _user(request), rid, body.yes, body.reason)


@router.post("/api/pos/businesses/{business_id}/returns/{rid}/pickup")
def shop_pickup(business_id: str, rid: str, request: Request) -> dict:
    return _call(_returns(request).pickup, business_id, _user(request), rid)


@router.post("/api/pos/businesses/{business_id}/returns/{rid}/received")
def shop_received(business_id: str, rid: str, body: ReceivedIn, request: Request) -> dict:
    return _call(_returns(request).received, business_id, _user(request), rid, body.method, body.restock)


@router.get("/api/pos/businesses/{business_id}/returns/{rid}/photo/{pid}")
def shop_photo(business_id: str, rid: str, pid: str, request: Request) -> dict:
    """One return photo for the shop, as base64 (the app's other shop photos come the same way)."""
    import base64

    data, mime = _call(_returns(request).photo, business_id, _user(request), rid, pid)
    return {"image_base64": base64.b64encode(data).decode("ascii"), "mime": mime}


@router.get("/api/pos/businesses/{business_id}/return-rules")
def get_rules(business_id: str, request: Request) -> dict:
    return _call(_returns(request).get_rules, business_id, _user(request))


@router.post("/api/pos/businesses/{business_id}/return-rules/say")
def say_rules(business_id: str, body: SayIn, request: Request) -> dict:
    return _call(_returns(request).say_rules, business_id, _user(request), body.text)


# ---------------------------------------------------------------------------- bill link (no app)
_HEADERS = {"Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Robots-Tag": "noindex",
            "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; img-src 'self' data:;"
                                       " form-action 'self'; base-uri 'none'"}


def bill_page_block(request: Request, token: str) -> str:
    """The return part of the public bill page: the newest return's status, or the "ask a return" button."""
    try:
        service = PosReturns(_store(request))
        status = service.web_status(token)
        if status is None:
            service.web_options(token)  # refuses a cancelled bill / credit note
        return pages.bill_block(token, status)
    except Exception:
        return ""


@page_router.get("/b/{token}/return", response_class=HTMLResponse)
def web_return_form(token: str, request: Request):
    rate_limit.check(request, "billreturn-page", limit=60)
    try:
        options = PosReturns(_store(request)).web_options(token)
    except PosError as exc:
        return HTMLResponse(pages.message(pages.error_text(exc)), status_code=exc.status, headers=_HEADERS)
    return HTMLResponse(pages.form(token, options), headers=_HEADERS)


@page_router.post("/b/{token}/return", response_class=HTMLResponse)
def web_return_send(token: str, request: Request, form: FormData = Depends(whole_form)):
    rate_limit.check(request, "billreturn-send", limit=6)
    photos: List[bytes] = []
    for item in form.getlist("photo")[:PHOTO_MAX]:
        if hasattr(item, "file"):
            data = item.file.read(6 * 1024 * 1024 + 1)
            if data:
                photos.append(data)
    lines = []
    for value in form.getlist("line"):
        try:
            lines.append({"line_no": int(str(value))})
        except ValueError:
            continue
    data = {"lines": lines, "reason": str(form.get("reason") or ""), "note": str(form.get("note") or ""),
            "when": str(form.get("when") or "now"), "address": str(form.get("address") or ""),
            "bring_self": str(form.get("bring_self") or "") == "1", "photos": photos}
    service = _returns(request)
    try:
        service.web_ask(token, data)
    except PosError as exc:
        try:
            options = service.web_options(token)
        except PosError:
            return HTMLResponse(pages.message(pages.error_text(exc)), status_code=exc.status, headers=_HEADERS)
        return HTMLResponse(pages.form(token, options, error=pages.error_text(exc), before=data), status_code=400,
                            headers=_HEADERS)
    return RedirectResponse(f"/b/{token}#return", status_code=303)
