"""QR print APIs (owner 2026-12-13; design docs/designs/qr-print section 15, piece 1 = server).

Customer (signed in): ``/api/pos/order-desk/{business_id}/print/*`` (files, quote, info) + the desk order place route with
a ``print`` block + ``/api/pos/order-desk/mine/{id}/print/pay|paid``.
Public: ``GET /api/pos/shop-links/{slug}/print-info``.
Shop (role-checked): ``/api/pos/businesses/{id}/print/*`` and ``.../desk/orders/{id}/print/*``.
The shop's computer (JSON only; the HTML page is piece 2): ``/print/api/*`` with the ``askodox_print`` cookie.
Phone's 5-minute signed file link: ``GET /api/pos/print/f/{signed}``.
Everything answers 404 while the server flag ``print.enabled`` is off.
"""
from __future__ import annotations

from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _store, _user
from app.services import pos_print
from app.services.pos_store import PosError
from app.services import rate_limit

router = APIRouter(tags=["QR print"])

_NOSNIFF = {"X-Content-Type-Options": "nosniff", "Cache-Control": "no-store"}


def _on(request: Request) -> None:
    from app.api.routes.command_center import feature_enabled

    if not feature_enabled(request.app.state.container, pos_print.FLAG):
        raise HTTPException(status_code=404, detail="Not Found")


def attach(request: Request, desk: Any) -> pos_print.PosPrint:
    """The ONE print engine of this process, tied to the desk (the desk's hooks call it back)."""
    from app.api.routes.payment_methods import payment_methods
    from app.api.routes.pos import _payment_alerts

    container: Any = request.app.state.container
    existing = getattr(container, "pos_print", None)
    if existing is None or existing.store is not desk.store:
        existing = pos_print.PosPrint(desk.store, desk=lambda: desk, collect=lambda: _payment_alerts(request),
                                      notify=desk.notify, methods=payment_methods(container),
                                      session_secret=container.settings.session_token_secret)
        try:
            container.pos_print = existing
        except Exception:
            pass
        pos_print.register(existing)
    desk.printer = existing
    return existing


def _engine(request: Request) -> pos_print.PosPrint:
    from app.api.routes.pos_frontdesk import _desk

    return _desk(request).printer or attach(request, _desk(request))


# ------------------------------------------------------------------------------------------------- customer
@router.get("/api/pos/shop-links/{slug}/print-info")
def print_info_by_link(slug: str, request: Request) -> dict:
    """Public: what a shop link's print page needs (rates, kinds, limits). Unknown / off / not ready = 404."""
    _on(request)
    rate_limit.check(request, "print-info", limit=60)
    from app.api.routes.shop_links import links

    found = links(request).resolve(slug)
    if not found.get("business_id"):
        raise HTTPException(status_code=404, detail="Not Found")
    out = _call(_engine(request).info, found["business_id"])
    if not out["ready"]:
        raise HTTPException(status_code=404, detail="Not Found")
    return {**out, "slug": found["slug"]}


@router.get("/api/pos/order-desk/{business_id}/print")
def print_info(business_id: str, request: Request) -> dict:
    _on(request)
    _user(request, "print-info", 120)
    out = _call(_engine(request).info, business_id)
    if not out["ready"]:
        raise HTTPException(status_code=404, detail={"code": "business", "message": "This shop does not take print orders."})
    return out


async def _stream_file(request: Request, engine: pos_print.PosPrint, business_id: str, owner_ref: str,
                       draft: str, fields: Optional[Dict[str, str]] = None) -> Dict[str, Any]:
    """ONE file per request, read as it arrives: the bytes are encrypted chunk by chunk (never plain on disk), the
    stream stops at the 25 MB cap. Field name ``file``. ``fields`` (the web form) collects the small text boxes too;
    a filled honeypot box ``website`` drops the file."""
    from python_multipart.multipart import MultipartParser, parse_options_header

    ctype, params = parse_options_header(request.headers.get("content-type") or "")
    boundary = params.get(b"boundary")
    if ctype != b"multipart/form-data" or not boundary:
        raise PosError(400, "form", "Send the file as multipart form data (field 'file').")
    try:
        length = int(request.headers.get("content-length") or 0) or None
    except ValueError:
        length = None
    state = await run_in_threadpool(engine.start_upload, business_id, owner_ref, draft, "", length)
    writer: pos_print.EncryptedWriter = state["writer"]
    part: Dict[str, Any] = {"headers": {}, "field": b"", "value": b"", "is_file": False, "files": 0, "error": None,
                            "name": b"", "text": b""}

    def on_part_begin() -> None:
        part.update(headers={}, field=b"", value=b"", is_file=False, name=b"", text=b"")

    def on_part_end() -> None:
        if fields is not None and not part["is_file"] and part["name"]:
            fields[part["name"].decode("utf-8", "replace")[:40]] = part["text"].decode("utf-8", "replace")[:400]

    def on_header_field(data: bytes, start: int, end: int) -> None:
        part["field"] += data[start:end]

    def on_header_value(data: bytes, start: int, end: int) -> None:
        part["value"] += data[start:end]

    def on_header_end() -> None:
        part["headers"][part["field"].lower()] = part["value"]
        part["field"], part["value"] = b"", b""

    def on_headers_finished() -> None:
        disposition, options = parse_options_header(part["headers"].get(b"content-disposition", b""))
        part["name"], part["text"] = options.get(b"name", b""), b""
        if options.get(b"name") == b"file" and b"filename" in options:
            part["files"] += 1
            if part["files"] > 1:
                part["error"] = PosError(400, "one_file", "ఒక్కసారికి ఒక్క ఫైల్ పంపండి (one file per request).")
                return
            part["is_file"] = True
            state["name"] = options[b"filename"].decode("utf-8", "replace")

    def on_part_data(data: bytes, start: int, end: int) -> None:
        if fields is not None and not part["is_file"] and len(part["text"]) < 400:
            part["text"] += data[start:end][:400]
        if part["is_file"] and part["error"] is None:
            writer.write(data[start:end])
            if writer.size > pos_print.MAX_FILE_BYTES:
                part["error"] = PosError(413, "too_big", "ఫైల్ 25 MB కంటే పెద్దది. చిన్నది చేసి పంపండి.")

    parser = MultipartParser(boundary, {"on_part_begin": on_part_begin, "on_header_field": on_header_field,
                                        "on_header_value": on_header_value, "on_header_end": on_header_end,
                                        "on_headers_finished": on_headers_finished, "on_part_data": on_part_data,
                                        "on_part_end": on_part_end})
    total = 0
    try:
        async for chunk in request.stream():
            total += len(chunk)
            if total > pos_print.MAX_BODY_BYTES:
                raise PosError(413, "too_big", "ఫైల్ 25 MB కంటే పెద్దది. చిన్నది చేసి పంపండి.")
            await run_in_threadpool(parser.write, chunk)  # it encrypts and writes to the disk
            if part["error"] is not None:
                raise part["error"]
        parser.finalize()
        if part["error"] is not None:
            raise part["error"]
        if fields is not None and str(fields.get("website") or "").strip():  # the box people never see
            raise PosError(400, "form", "Please try again.")
        if not part["files"]:
            raise PosError(400, "file", "ఫైల్ రాలేదు (field 'file').")
    except Exception:
        writer.abort()
        raise
    return await run_in_threadpool(engine.finish_upload, business_id, owner_ref, state)


@router.post("/api/pos/order-desk/{business_id}/print/files")
async def upload_file(business_id: str, request: Request, draft: str = "") -> dict:
    """One file -> {token, draft, pages, kind, url}. Kinds: PDF / JPG / PNG / WebP (counted) + office files (counter)."""
    def first() -> tuple:
        _on(request)
        who = _user(request, "print-upload", 60)
        rate_limit.check(request, "print-upload-ip", limit=pos_print.UPLOADS_PER_IP_MINUTE)
        return who, _engine(request)

    user, engine = await run_in_threadpool(first)
    try:
        return await _stream_file(request, engine, business_id, user, draft)
    except PosError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message, **error.extra})


@router.get("/api/pos/order-desk/{business_id}/print/files/{token}")
def file_info(business_id: str, token: str, request: Request, pages: Optional[int] = None, kind: str = "") -> dict:
    _on(request)
    return _call(_engine(request).file_info, business_id, _user(request, "print-file", 240), token)


@router.delete("/api/pos/order-desk/{business_id}/print/drafts/{draft}")
def drop_draft(business_id: str, draft: str, request: Request) -> dict:
    """కాదు (ఫైళ్ళు తీసేయి): the unsent files go at once. Owner 2026-12-20: no ఆపు word."""
    _on(request)
    return _call(_engine(request).drop_draft, business_id, _user(request, "print-file", 60), draft)


class FileOptionsIn(BaseModel):
    token: str = Field(max_length=60)
    range: str = Field(default="", max_length=120)
    copies: int = Field(default=1, ge=1, le=pos_print.MAX_COPIES)
    colour: Optional[str] = Field(default=None, pattern="^(bw|colour)$")
    sides: Optional[int] = Field(default=None, ge=1, le=2)
    size: Optional[str] = Field(default=None, pattern="^(A4|A3|Legal|4x6|5x7)$")
    pages: Optional[int] = Field(default=None, ge=1, le=pos_print.MAX_PRINTED)  # "other" files: the page count told


class PrintIn(BaseModel):
    draft: str = Field(default="", max_length=40)
    files: List[FileOptionsIn] = Field(min_length=1, max_length=pos_print.MAX_FILES)
    here: Optional[bool] = None  # "are you in the shop?" yes = pay at the counter
    pay: str = Field(default="", pattern="^(|first|counter)$")
    seen_total: Optional[int] = Field(default=None, ge=0)


def _block(body: PrintIn) -> Dict[str, Any]:
    out = body.model_dump()
    out["files"] = [{k: v for k, v in f.items() if v is not None} for f in out["files"]]
    return out


@router.post("/api/pos/order-desk/{business_id}/print/quote")
def quote(business_id: str, body: PrintIn, request: Request) -> dict:
    """The ONE total (the real bill engine, rolled back): tiers, offers, GST, round-off exactly as the bill later."""
    _on(request)
    return _call(_engine(request).quote, business_id, _user(request, "print-quote", 120), _block(body))


@router.post("/api/pos/order-desk/mine/{order_id}/print/pay")
def pay(order_id: str, request: Request) -> dict:
    """The owner's own UPI with the exact amount (paise make it this order's). ASKODOX never holds the money."""
    _on(request)
    return _call(_engine(request).pay, _user(request, "print-pay", 30), order_id)


@router.post("/api/pos/order-desk/mine/{order_id}/print/paid")
def said_paid(order_id: str, request: Request) -> dict:
    """"కట్టాను": the owner gets a yes / no "టోకెన్ 12 ₹96.37 వచ్చిందా?"."""
    _on(request)
    return _call(_engine(request).said_paid, _user(request, "print-pay", 30), order_id)


# ------------------------------------------------------------------------------------------------- shop
class RatesTextIn(BaseModel):
    text: str = Field(min_length=1, max_length=600)


class RateRowIn(BaseModel):
    colour: str = Field(default="bw", pattern="^(bw|colour)$")
    sides: int = Field(default=1, ge=1, le=2)
    size: str = Field(default="A4", pattern="^(A4|A3|Legal|4x6|5x7)$")
    price_paise: int = Field(ge=1, le=100_000)


class RatesIn(BaseModel):
    rows: List[RateRowIn] = Field(default_factory=list, max_length=20)
    answer: str = Field(default="yes", pattern="^(yes|no|stop)$")
    gst_bp: Optional[int] = Field(default=None, ge=0, le=4000)
    with_gst: bool = False


@router.get("/api/pos/businesses/{business_id}/print/rates")
def rates(business_id: str, request: Request) -> dict:
    _on(request)
    return _call(_engine(request).rates, business_id, _user(request, "print-shop", 240))


@router.post("/api/pos/businesses/{business_id}/print/rates/preview")
def rates_preview(business_id: str, body: RatesTextIn, request: Request) -> dict:
    """Said / typed rates -> rows to show with అవును / సరిచెయ్యి / కాదు (nothing saved)."""
    _on(request)
    return _call(_engine(request).preview_rates, business_id, _user(request, "print-shop", 60), body.text)


@router.put("/api/pos/businesses/{business_id}/print/rates")
def rates_save(business_id: str, body: RatesIn, request: Request) -> dict:
    _on(request)
    return _call(_engine(request).save_rates, business_id, _user(request, "print-shop", 60),
                 [r.model_dump() for r in body.rows], answer=body.answer, gst_bp=body.gst_bp, with_gst=body.with_gst)


class MoneyIn(BaseModel):
    method: str = Field(pattern="^(cash|upi)$")


class LinkIn(BaseModel):
    file_id: str = Field(default="", max_length=60)


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/print/ok")
def print_ok(business_id: str, order_id: str, request: Request) -> dict:
    """"ప్రింట్ చేయి": print ok before the money (the shop's own risk). Never marks money."""
    _on(request)
    return _call(_engine(request).print_ok, business_id, _user(request, "print-shop", 120), order_id)


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/print/claim")
def claim(business_id: str, order_id: str, request: Request) -> dict:
    """This phone prints it (one claim per job: 409 already_claimed / not_ready)."""
    _on(request)
    user = _user(request, "print-shop", 120)
    from contextlib import closing

    engine = _engine(request)
    with closing(engine.store._connect()) as conn:
        _call(engine.store._require, conn, business_id, user, "sell")
    out = _call(engine.claim, business_id, user, order_id, how="phone")
    out["link"] = _call(engine.make_link, business_id, user, order_id)
    return out


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/print/link")
def link(business_id: str, order_id: str, body: LinkIn, request: Request) -> dict:
    _on(request)
    return _call(_engine(request).make_link, business_id, _user(request, "print-shop", 120), order_id, body.file_id)


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/print/printed")
def printed(business_id: str, order_id: str, request: Request) -> dict:
    _on(request)
    user = _user(request, "print-shop", 120)
    engine = _engine(request)
    from contextlib import closing

    with closing(engine.store._connect()) as conn:
        _call(engine.store._require, conn, business_id, user, "sell")
    _call(engine.printed, business_id, user, order_id)
    return _call(engine.desk().order, business_id, user, order_id)


@router.post("/api/pos/businesses/{business_id}/desk/orders/{order_id}/print/money")
def money(business_id: str, order_id: str, body: MoneyIn, request: Request) -> dict:
    """"డబ్బు వచ్చింది" (UPI: confirms the open request) / counter cash: ONE bill, paid in full, walk-in."""
    _on(request)
    return _call(_engine(request).confirm_money, business_id, _user(request, "print-shop", 60), order_id, body.method)


@router.get("/api/pos/print/f/{signed}")
def signed_file(signed: str, request: Request) -> Response:
    _on(request)
    rate_limit.check(request, "print-link", limit=60)
    data, media, name = _call(_engine(request).open_link, signed)
    disposition = "inline" if media == "application/pdf" else "attachment"
    return Response(content=data, media_type=media,
                    headers={**_NOSNIFF, "Content-Disposition": f'{disposition}; filename="{name}"'})


# devices (the shop's computer)
class CodeIn(BaseModel):
    code: str = Field(min_length=6, max_length=12)


class DeviceIn(BaseModel):
    prints: Optional[str] = Field(default=None, pattern="^(bw|colour|both)$")
    cap_paise: Optional[int] = Field(default=None, ge=100, le=100_000)
    auto_print: Optional[bool] = None


@router.get("/api/pos/businesses/{business_id}/print/devices")
def devices(business_id: str, request: Request) -> dict:
    _on(request)
    return _call(_engine(request).devices, business_id, _user(request, "print-shop", 240))


@router.post("/api/pos/businesses/{business_id}/print/devices/preview")
def device_preview(business_id: str, body: CodeIn, request: Request) -> dict:
    """What is shown before the yes: "Chrome · Windows · 40 సెకన్ల క్రితం"."""
    _on(request)
    return _call(_engine(request).device_preview, business_id, _user(request, "print-pair", 20), body.code)


@router.post("/api/pos/businesses/{business_id}/print/devices")
def device_pair(business_id: str, body: CodeIn, request: Request) -> dict:
    _on(request)
    return _call(_engine(request).device_pair, business_id, _user(request, "print-pair", 20), body.code)


@router.patch("/api/pos/businesses/{business_id}/print/devices/{device_id}")
def device_update(business_id: str, device_id: str, body: DeviceIn, request: Request) -> dict:
    _on(request)
    return _call(_engine(request).device_update, business_id, _user(request, "print-pair", 60), device_id,
                 {k: v for k, v in body.model_dump().items() if v is not None})


@router.delete("/api/pos/businesses/{business_id}/print/devices/{device_id}")
def device_remove(business_id: str, device_id: str, request: Request) -> dict:
    _on(request)
    return _call(_engine(request).device_remove, business_id, _user(request, "print-pair", 60), device_id)


# ------------------------------------------------------------------------------------------------- the computer
def _secret(request: Request) -> str:
    return str(request.cookies.get(pos_print.COOKIE) or "")


def _device(request: Request, money: bool = False) -> Dict[str, Any]:
    _on(request)
    rate_limit.check(request, "print-device", limit=240)
    return _call(_engine(request).device_check, _secret(request), money=money)


@router.post("/print/api/start")
def device_start(request: Request, response: Response) -> dict:
    """A new computer asks to pair: a 6-digit code (10 minutes) + its own secret in a cookie (never in a page)."""
    _on(request)
    rate_limit.check(request, "print-start", limit=5)
    out = _call(_engine(request).device_start, request.headers.get("user-agent") or "")
    response.set_cookie(pos_print.COOKIE, out["secret"], max_age=pos_print.COOKIE_MAX_AGE, path="/print",
                        httponly=True, secure=True, samesite="strict")
    response.headers["Cache-Control"] = "no-store"
    return {"code": out["code"], "expires_in": out["expires_in"]}


@router.get("/print/api/me")
def device_me(request: Request) -> dict:
    _on(request)
    rate_limit.check(request, "print-device", limit=240)
    return _call(_engine(request).device_me, _secret(request))


class AnswerIn(BaseModel):
    yes: bool


@router.post("/print/api/me/answer")
def device_answer(body: AnswerIn, request: Request) -> dict:
    _on(request)
    rate_limit.check(request, "print-device", limit=60)
    return _call(_engine(request).device_answer, _secret(request), body.yes)


@router.get("/print/api/jobs")
async def device_jobs(request: Request, wait: float = 0.0, since: int = -1, boot: str = "") -> dict:
    """{today_count, jobs, boot, v}; ``wait`` (max 25 s) holds the answer until the shop changes (live refresh)."""
    from app.services.shop_changes import shop_changes

    device = await run_in_threadpool(_device, request)
    feed = shop_changes()
    hold = max(0.0, min(float(wait), 25.0))
    if boot != feed.boot or since < 0:
        hold = 0.0
    v = await feed.wait(device["business_id"], since, hold)
    out = await run_in_threadpool(lambda: _call(_engine(request).device_jobs, device))
    return {**out, "boot": feed.boot, "v": v}


@router.post("/print/api/jobs/{order_id}/claim")
def device_claim(order_id: str, request: Request) -> dict:
    device = _device(request)
    return _call(_engine(request).device_claim, device, order_id)


@router.get("/print/api/jobs/{order_id}/file.pdf")
def device_file(order_id: str, request: Request) -> Response:
    device = _device(request)
    data = _call(_engine(request).device_file, device, order_id)
    return Response(content=data, media_type="application/pdf",
                    headers={**_NOSNIFF, "Content-Disposition": f'inline; filename="print-{order_id[-6:]}.pdf"'})


@router.get("/print/api/jobs/{order_id}/other/{file_id}")
def device_other(order_id: str, file_id: str, request: Request) -> Response:
    device = _device(request)
    data, name = _call(_engine(request).device_other, device, order_id, file_id)
    return Response(content=data, media_type="application/octet-stream",
                    headers={**_NOSNIFF, "Content-Disposition": f'attachment; filename="{name}"'})


@router.post("/print/api/jobs/{order_id}/printed")
def device_printed(order_id: str, request: Request) -> dict:
    device = _device(request)
    return _call(_engine(request).printed, device["business_id"], device["paired_by"], order_id)


@router.post("/print/api/jobs/{order_id}/stop")
def device_stop(order_id: str, request: Request) -> dict:
    device = _device(request)
    return _call(_engine(request).stop, device["business_id"], device["paired_by"], order_id)


@router.post("/print/api/jobs/{order_id}/money")
def device_money(order_id: str, body: MoneyIn, request: Request) -> dict:
    device = _device(request, money=True)
    out = _call(_engine(request).confirm_money, device["business_id"], device["paired_by"], order_id, body.method)
    return {"order_id": order_id, "stage": out.get("stage")}
