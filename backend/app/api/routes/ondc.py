"""ONDC buyer app routes (design docs/designs/ondc-buyer/, section 8 binding).

- Protocol (public, signed by the seller app, ``async`` so callbacks are never stuck behind waiting app requests):
  ``POST /ondc/on_<action>``, ``POST /ondc/on_subscribe``, ``GET /ondc-site-verification.html``.
- App (signed-in buyer, the ONDC gate + order ownership on every call): ``/api/ondc/*``.
- Command Center: ``GET /admin/cc/ondc`` (integrations:view), ``POST /admin/cc/ondc/keys`` (integrations:manage).
"""
from __future__ import annotations

import json
import os
from typing import Any, Dict, List

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.concurrency import run_in_threadpool
from fastapi.responses import HTMLResponse, JSONResponse
from pydantic import BaseModel, Field

from app.api.read_first import raw_body
from app.services import rate_limit
from app.services.ondc import crypto
from app.services.ondc.buyer import CALLBACK_ACTIONS, OndcError
from app.services.ondc.config import ENVIRONMENTS, config
from app.services.ondc.service import allowed, ondc_buyer

protocol_router = APIRouter(tags=["ONDC network"])
router = APIRouter(prefix="/api/ondc", tags=["ONDC buyer"])
admin_router = APIRouter(prefix="/admin/cc/ondc", tags=["command-center"])
MAX_CALLBACK_BYTES = 4 * 1024 * 1024


# ------------------------------------------------------------------------------------------------ protocol ---
async def _callback(action: str, request: Request) -> JSONResponse:
    await run_in_threadpool(lambda: rate_limit.check(request, f"ondc_cb:{action}", limit=600))
    size = request.headers.get("content-length")
    if size and size.isdigit() and int(size) > MAX_CALLBACK_BYTES:
        return JSONResponse({"message": {"ack": {"status": "NACK"}}}, status_code=413)
    raw = await request.body()  # the EXACT bytes the seller signed
    if len(raw) > MAX_CALLBACK_BYTES:
        return JSONResponse({"message": {"ack": {"status": "NACK"}}}, status_code=413)
    status, body = await run_in_threadpool(lambda: ondc_buyer(request.app.state.container).handle_callback(
        action, raw, request.headers.get("authorization", "")))
    return JSONResponse(body, status_code=status)


def _register(action: str) -> None:
    async def handler(request: Request) -> JSONResponse:
        return await _callback(action, request)

    handler.__name__ = f"ondc_{action}"
    protocol_router.add_api_route(f"/ondc/{action}", handler, methods=["POST"], name=f"ondc_{action}")


for _action in CALLBACK_ACTIONS:
    _register(_action)


@protocol_router.post("/ondc/on_subscribe")
def ondc_on_subscribe(request: Request, raw: bytes = Depends(raw_body)) -> JSONResponse:
    """The registry's challenge: decrypt with our x25519 key + ONDC's public key, answer the plain text."""
    rate_limit.check(request, "ondc_subscribe", limit=30)
    cfg = config()
    try:
        data = json.loads(raw[:8192] or b"{}")
    except ValueError:
        return JSONResponse({"error": "bad json"}, status_code=400)
    env = ENVIRONMENTS.get(cfg.mode)
    if not cfg.real or env is None or str(data.get("subscriber_id") or "") != cfg.subscriber_id:
        return JSONResponse({"error": "unknown"}, status_code=404)
    buyer = ondc_buyer(request.app.state.container)
    private = buyer.encryption_private()
    if not private:
        return JSONResponse({"error": "no keys"}, status_code=503)
    try:
        answer = crypto.decrypt_challenge(str(data.get("challenge") or ""), our_private_b64=private,
                                          ondc_public_b64=env["ondc_encryption_public"])
    except Exception:
        return JSONResponse({"error": "challenge"}, status_code=400)
    return JSONResponse({"answer": answer})


@protocol_router.get("/ondc-site-verification.html", response_class=HTMLResponse)
def ondc_site_verification(request: Request) -> HTMLResponse:
    rate_limit.check(request, "ondc_site", limit=60)
    cfg = config()
    request_id = str(os.environ.get("ASKODOX_ONDC_REQUEST_ID", "") or "").strip()
    if not cfg.real or not request_id:
        raise HTTPException(status_code=404)
    try:
        _, private, _ = ondc_buyer(request.app.state.container).signing()
    except OndcError:
        raise HTTPException(status_code=404)
    return HTMLResponse(crypto.site_verification_html(request_id, private))


# ------------------------------------------------------------------------------------------------------ app ---
def _who(request: Request, bucket: str, limit: int = 120) -> str:
    from app.api.routes.pos import _user

    user = _user(request, f"ondc_{bucket}", limit)
    if not allowed(request.app.state.container, user):
        raise HTTPException(status_code=404, detail={"code": "off", "message": "off"})
    return user


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except OndcError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.code,
                                                                **error.extra})


class Line(BaseModel):
    item_id: str = Field(min_length=1, max_length=120)
    qty: int = Field(ge=1, le=99)


class QuoteIn(BaseModel):
    search_id: str = Field(min_length=8, max_length=64)
    bpp_id: str = Field(min_length=3, max_length=200)
    provider_id: str = Field(min_length=1, max_length=120)
    location_id: str = Field(default="", max_length=120)
    lines: List[Line] = Field(min_length=1, max_length=20)


class AddressIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    phone: str = Field(min_length=10, max_length=16)
    building: str = Field(min_length=1, max_length=120)
    locality: str = Field(min_length=1, max_length=120)
    city: str = Field(min_length=1, max_length=60)
    state: str = Field(min_length=1, max_length=60)
    area_code: str = Field(min_length=6, max_length=6)
    gps: str = Field(default="", max_length=40)  # empty = the point the search was made from


class ConfirmIn(BaseModel):
    quote_hash: str = Field(min_length=8, max_length=32)
    client_txn_id: str = Field(min_length=6, max_length=64)
    address: AddressIn


class CancelIn(BaseModel):
    reason_id: str = Field(min_length=3, max_length=3)


@router.get("/me")
def ondc_me(request: Request) -> Dict[str, Any]:
    """What the app may show: is ONDC on for this person, and is it the pretend (test) network."""
    from app.api.routes.pos import _user

    user = _user(request, "ondc_me", 120)
    cfg = config()
    on = allowed(request.app.state.container, user)
    return {"on": on, "test": on and cfg.mode == "mock", "pay": ["on_delivery"]}


@router.post("/quote")
def ondc_quote(body: QuoteIn, request: Request) -> Dict[str, Any]:
    """The seller's real price for these items (select -> on_select). Sends nothing about the buyer."""
    user = _who(request, "quote", 30)
    buyer = ondc_buyer(request.app.state.container)
    return _call(buyer.quote, user, search_id=body.search_id, bpp_id=body.bpp_id, provider_id=body.provider_id,
                 location_id=body.location_id, lines=[line.model_dump() for line in body.lines])


@router.post("/orders/{order_id}/confirm")
def ondc_confirm(order_id: str, body: ConfirmIn, request: Request) -> Dict[str, Any]:
    """The user's ONE yes for the total + terms they saw and their address going to that shop."""
    user = _who(request, "confirm", 20)
    buyer = ondc_buyer(request.app.state.container)
    return _call(buyer.confirm, user, order_id, quote_hash=body.quote_hash, client_txn_id=body.client_txn_id,
                 address=body.address.model_dump())


@router.get("/orders")
def ondc_orders(request: Request) -> Dict[str, Any]:
    user = _who(request, "orders")
    return {"orders": ondc_buyer(request.app.state.container).orders(user)}


@router.get("/orders/{order_id}")
def ondc_order(order_id: str, request: Request, ask: bool = True) -> Dict[str, Any]:
    user = _who(request, "order")
    return _call(ondc_buyer(request.app.state.container).status, user, order_id, ask=ask)


@router.post("/orders/{order_id}/cancel")
def ondc_cancel(order_id: str, body: CancelIn, request: Request) -> Dict[str, Any]:
    user = _who(request, "cancel", 20)
    return _call(ondc_buyer(request.app.state.container).cancel, user, order_id, body.reason_id)


# --------------------------------------------------------------------------------------------------- admin ---
def _staff(request: Request, permission: str) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    return _require(request, permission)


@admin_router.get("")
def ondc_admin(request: Request) -> Dict[str, Any]:
    _staff(request, "integrations:view")
    return ondc_buyer(request.app.state.container).admin_view()


@admin_router.post("/keys")
def ondc_admin_keys(request: Request) -> Dict[str, Any]:
    """A new signing + encryption key pair for the ONDC registry. Only the PUBLIC parts are returned."""
    staff = _staff(request, "integrations:manage")
    result = _call(ondc_buyer(request.app.state.container).make_keys)
    try:
        from app.api.routes.command_center import command_center

        command_center(request.app.state.container).audit(staff["id"], "ondc_keys", "ondc", result.get("ukid", ""))
    except Exception:
        pass
    return result
