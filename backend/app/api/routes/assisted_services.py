"""Recharge & bill requests done by nearby shops (see ``app/services/assisted_services.py``).

User (signed in; flag ``services.assisted`` OFF = only the owner, shops and distributors may test):
    GET  /api/services/status                      -> {enabled, types}
    POST /api/services/flow                        -> one action on the user's request, answers the chat card
                                                      (action proof = my screenshot, ONLY in a dispute)
    GET  /api/services/requests                    -> my requests
    GET  /api/services/requests/{id}
    POST /api/services/requests/{id}/compare       -> other operators (signal = users' reports, labelled)
    GET/DELETE /api/services/saved[/{id}]           -> saved numbers ("అమ్మ నంబర్")
    POST /api/services/signal                      -> my signal report
    GET  /api/services/requests/{id}/proof/{pid}   -> a proof picture (the user or the shop on it)
Shop:
    GET  /api/services/shop                        -> my shops + open requests (masked until I accept)
    POST /api/services/shop                        -> join as a recharge shop (normal seller)
    PUT  /api/services/shop/{shop_id}              -> UPI, app, services, location, wallet balance, open / pause
    POST /api/services/shop/requests/{id}/{action} -> accept | money | done | cannot | proof (image = base64)
    GET  /api/services/shop/{shop_id}/summary      -> today's count + ESTIMATED commission + wallet
    GET  /api/services/shop/{shop_id}/ledger.csv
Distributor:
    GET/POST /api/services/distributor/retailers, PUT .../retailers/{id} {paused}, GET .../requests, GET .../ledger.csv
Staff (Command Center):
    GET /admin/cc/services, GET /admin/cc/services/proofs/{pid}, PUT /admin/cc/services/shops/{id}, POST .../shops/{id}/strike, POST .../tickets/{id}/close,
    POST /admin/cc/services/distributors
"""
from __future__ import annotations

import os
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import Response
from pydantic import BaseModel, Field

from app.api.routes.pos import _user
from app.services.assisted_services import FLAG, AssistedServices, ServiceError, service_types

router = APIRouter(prefix="/api/services", tags=["Recharge & bills by shops"])
admin_router = APIRouter(prefix="/admin/cc/services", tags=["command-center"])


def services(container: Any) -> AssistedServices:
    existing = getattr(container, "assisted_services", None)
    if existing is None or existing.database_path != container.settings.database_path:
        from app.services.push_service import push_service

        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            try:
                push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)
            except Exception:
                pass

        def gap(subject: str, detail: Dict[str, Any]) -> None:
            try:
                from app.api.routes.platform import platform

                platform(container).repo.record_event("knowledge_gap", detail={"subject": subject[:80], **detail},
                                                      source="services")
            except Exception:
                pass

        existing = AssistedServices(container.settings.database_path, notify=notify, gap=gap)
        try:
            container.assisted_services = existing
        except Exception:
            pass
    return existing


def _svc(request: Request) -> AssistedServices:
    svc = services(request.app.state.container)
    if svc.collect is None:
        try:  # the shop's own payment-alert matcher (amount + time window) sees the money of an accepted request
            from app.api.routes.pos import _payment_alerts

            svc.collect = _payment_alerts(request)
        except Exception:
            svc.collect = None
    return svc


def _flag_on(request: Request) -> bool:
    from app.api.routes.command_center import feature_enabled

    return feature_enabled(request.app.state.container, FLAG)


def _member(request: Request, bucket: str = "services", limit: int = 120) -> str:
    """Signed in AND allowed: flag ON, or (testing) the owner / a shop / a distributor."""
    user = _user(request, bucket, limit)
    if not _svc(request).can_use(user, _flag_on(request), os.getenv("ASKODOX_OWNER_PHONE") or ""):
        raise HTTPException(status_code=403, detail={"code": "not_enabled",
                                                     "message": "Recharge through shops is not switched on yet."})
    return user


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except ServiceError as error:
        raise HTTPException(status_code=error.status,
                            detail={"code": error.code, "message": error.message, **error.extra})


def _te(locale: str) -> bool:
    return str(locale or "te").lower().startswith("te")


# ------------------------------------------------------------------------------------------------------- user ---

@router.get("/status")
def status(request: Request, locale: str = "te") -> dict:
    user = _user(request, "services", 120)
    svc = _svc(request)
    enabled = svc.can_use(user, _flag_on(request), os.getenv("ASKODOX_OWNER_PHONE") or "")
    te = _te(locale)
    return {"enabled": enabled, "flag_on": _flag_on(request),
            "types": [{"key": t["key"], "label": t.get("te" if te else "en") or t["en"]} for t in service_types()]
            if enabled else []}


class FlowIn(BaseModel):
    action: str = Field(pattern="^(start|number|operator|plan|amount|send|paid|not_received|got_it|cancel|card|"
                                "reminder|rate|proof)$")
    request_id: str = Field(default="", max_length=40)
    text: str = Field(default="", max_length=400)
    service: str = Field(default="", max_length=30)
    number: str = Field(default="", max_length=30)
    label: str = Field(default="", max_length=30)
    saved_id: str = Field(default="", max_length=40)
    own: bool = False
    save: bool = False
    operator: str = Field(default="", max_length=30)
    circle: str = Field(default="", max_length=40)
    confirm: bool = True
    plan_id: str = Field(default="", max_length=60)
    amount_paise: int = Field(default=0, ge=0, le=10_000_00)
    lat: Optional[float] = Field(default=None, ge=-90, le=90)
    lon: Optional[float] = Field(default=None, ge=-180, le=180)
    need_gb_day: float = Field(default=0, ge=0, le=100)
    current_paise: int = Field(default=0, ge=0, le=10_000_00)
    current_till: str = Field(default="", max_length=12)
    sms: bool = False
    sms_consent: bool = False
    on: bool = True
    stars: int = Field(default=0, ge=0, le=5)
    image: str = Field(default="", max_length=1_000_000)
    locale: str = Field(default="te", max_length=12)


def _reply(card: Dict[str, Any], te: bool) -> str:
    """One answer-first line for the chat bubble (the card carries the rest)."""
    step, state = card.get("step"), card.get("state")
    if card.get("no_shop"):
        return card["no_shop"]["say"]
    lines = {
        "number": ("ఏ నంబర్‌కి? మీ నంబర్, సేవ్ చేసిన నంబర్ లేదా కొత్తది చెప్పండి." if te else
                   "Which number? Yours, a saved one, or a new one."),
        "confirm": card.get("ask") or "",
        "operator": "ఏ ఆపరేటర్?" if te else "Which operator?",
        "plan": ("మీకు సరిపోయే 3 ప్లాన్స్ ఇవి." if te else "Three plans that fit you.") if card.get("plans") else
        (card.get("note") or ""),
        "amount": "ఎంత కట్టాలి?" if te else "How much to pay?",
        "verify": (("అన్నీ సరిపోయాయి. షాప్‌కి పంపనా?" if te else "All checks passed. Send to a shop?")
                   if (card.get("verify") or {}).get("ok") else
                   ("ఒక వివరం సరిపోలేదు, పే బటన్ ఉండదు." if te else "A check failed, so there is no pay button.")),
    }
    if step != "status":
        return lines.get(step, "")
    shop = (card.get("shop") or {}).get("name", "")
    return {
        "offered": ((f"{shop} కి పంపాను. ఇప్పుడే పే చేయొచ్చు — డబ్బు నేరుగా {shop} UPI కి వెళ్తుంది, ASKODOX కి కాదు." if te else
                     f"Sent to {shop}. You can pay now -- straight to {shop}'s UPI, not ASKODOX.") if card.get("team") else
                    (f"{shop} కి పంపాను. వాళ్ళు ఒప్పుకున్నాక పే చేయండి." if te else f"Sent to {shop}. Pay once they accept.")),
        "accepted": (f"{shop} ఒప్పుకున్నారు. {card.get('amount')} పే చేయండి — డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX కి కాదు."
                     if te else f"{shop} accepted. Pay {card.get('amount')} -- straight to the shop, not ASKODOX."),
        "paid": "పే చేశారు. షాప్ రీఛార్జ్ చేస్తోంది." if te else "Paid. The shop is doing it now.",
        "done": "రీఛార్జ్ అయింది ✓" if te else "Recharge done ✓",
        "disputed": ("షాప్‌కి గట్టిగా చెప్పాను. 24 గంటల్లో అదే UPI కి డబ్బు వెనక్కి రావాలి." if te else
                     "The shop has been told; the money must come back to the same UPI within 24 h."),
        "refunded": "షాప్ డబ్బు వెనక్కి పంపిందని చెప్పింది." if te else "The shop says it sent the money back.",
        "expired": "షాప్ దొరకలేదు." if te else "No shop could take it.",
        "cancelled": "క్యాన్సిల్ చేశాను." if te else "Cancelled.",
    }.get(state, "")


@router.post("/flow")
def flow(body: FlowIn, request: Request) -> dict:
    user = _member(request, "services", 120)
    svc, te, rid = _svc(request), _te(body.locale), body.request_id
    a = body.action
    if a != "start" and not rid:
        raise HTTPException(status_code=400, detail={"code": "request_id", "message": "request_id is needed."})
    if a == "start":
        card = _call(svc.start, user, body.text, body.service, te=te)
    elif a == "number":
        card = _call(svc.set_number, user, rid, body.number, label=body.label, saved_id=body.saved_id, own=body.own,
                     save=body.save, te=te)
    elif a == "operator":
        card = _call(svc.set_operator, user, rid, body.operator, body.circle, confirm=body.confirm, te=te)
    elif a == "plan":
        card = _call(svc.set_plan, user, rid, body.plan_id, te=te)
    elif a == "amount":
        card = _call(svc.set_amount, user, rid, body.amount_paise, te=te)
    elif a == "send":
        card = _call(svc.send, user, rid, body.lat, body.lon, te=te)
    elif a == "paid":
        card = _call(svc.mark_paid, user, rid, te=te)
    elif a == "not_received":
        card = _call(svc.not_received, user, rid, te=te)
    elif a == "got_it":
        card = _call(svc.user_confirm, user, rid, sms=body.sms, sms_consent=body.sms_consent, te=te)
    elif a == "cancel":
        card = _call(svc.cancel, user, rid, te=te)
    elif a == "reminder":
        _call(svc.reminder, user, rid, body.on)
        card = _call(svc.card, user, rid, te=te)
    elif a == "proof":
        card = _call(svc.add_proof, user, rid, "user", body.image, te=te)
    elif a == "rate":
        _call(svc.rate, user, rid, body.stars)
        card = _call(svc.card, user, rid, te=te)
    else:
        from app.services import ai_usage_meter

        ai_usage_meter.note_side("none")  # the card asks again every few seconds: not a use
        card = _call(svc.card, user, rid, te=te, need_gb_day=body.need_gb_day,
                     current_paise=body.current_paise if body.sms_consent else 0, current_till=body.current_till)
    return {"reply": _reply(card, te), "card": card}


@router.get("/requests")
def my_requests(request: Request, locale: str = "te") -> dict:
    user = _member(request)
    return {"requests": _svc(request).mine(user, te=_te(locale))}


@router.get("/requests/{request_id}")
def one_request(request_id: str, request: Request, locale: str = "te") -> dict:
    user = _member(request)
    return {"card": _call(_svc(request).card, user, request_id, te=_te(locale))}


@router.post("/requests/{request_id}/compare")
def compare(request_id: str, request: Request, locale: str = "te") -> dict:
    user = _member(request)
    return _call(_svc(request).compare, user, request_id, te=_te(locale))


@router.get("/saved")
def saved(request: Request) -> dict:
    user = _member(request)
    return {"saved": [{k: v for k, v in s.items() if not k.startswith("_")} for s in _svc(request).saved(user)]}


@router.delete("/saved/{saved_id}")
def delete_saved(saved_id: str, request: Request) -> dict:
    return _svc(request).delete_saved(_member(request), saved_id)


@router.get("/requests/{request_id}/proof/{proof_id}")
def proof_picture(request_id: str, proof_id: str, request: Request) -> Response:
    data, mime = _call(_svc(request).proof, _member(request, "services", 120), request_id, proof_id)
    return Response(data, media_type=mime, headers={"Cache-Control": "private, max-age=3600"})


class SignalIn(BaseModel):
    operator: str = Field(max_length=30)
    area: str = Field(max_length=40)
    stars: int = Field(ge=1, le=5)


@router.post("/signal")
def signal(body: SignalIn, request: Request) -> dict:
    return _call(_svc(request).report_signal, _member(request), body.operator, body.area, body.stars)


# ------------------------------------------------------------------------------------------------------- shop ---

@router.get("/shop")
def shop_inbox(request: Request, shop_id: str = "", locale: str = "te") -> dict:
    user = _user(request, "services", 240)
    return _svc(request).inbox(user, shop_id, te=_te(locale))


class ShopIn(BaseModel):
    name: Optional[str] = Field(default=None, max_length=80)
    business_id: Optional[str] = Field(default=None, max_length=40)
    upi_vpa: Optional[str] = Field(default=None, max_length=100)
    payee_name: Optional[str] = Field(default=None, max_length=60)
    recharge_app: Optional[str] = Field(default=None, max_length=30)
    services: Optional[List[str]] = Field(default=None, max_length=20)
    lat: Optional[float] = Field(default=None, ge=-90, le=90)
    lon: Optional[float] = Field(default=None, ge=-180, le=180)
    area: Optional[str] = Field(default=None, max_length=60)
    open: Optional[bool] = None
    wallet_paise: Optional[int] = Field(default=None, ge=0, le=100_000_000)
    low_alert_paise: Optional[int] = Field(default=None, ge=0, le=100_000_000)


@router.post("/shop")
def join_shop(body: ShopIn, request: Request) -> dict:
    user = _member(request, "services", 30)
    return _call(_svc(request).join_as_shop, user, body.model_dump(exclude_none=True))


@router.put("/shop/{shop_id}")
def shop_settings(shop_id: str, body: ShopIn, request: Request) -> dict:
    user = _user(request, "services", 120)
    data = body.model_dump(exclude_none=True)
    data.pop("name", None)
    data.pop("business_id", None)
    return _call(_svc(request).shop_settings, user, shop_id, data)


class ShopActionIn(BaseModel):
    txn_id: str = Field(default="", max_length=40)
    proof: str = Field(default="", max_length=200)
    refunded: bool = False
    image: str = Field(default="", max_length=1_000_000)
    locale: str = Field(default="te", max_length=12)


@router.post("/shop/requests/{request_id}/{action}")
def shop_action(request_id: str, action: str, body: ShopActionIn, request: Request) -> dict:
    user = _user(request, "services", 240)
    svc, te = _svc(request), _te(body.locale)
    if action == "accept":
        return {"request": _call(svc.accept, user, request_id, te=te)}
    if action == "money":
        return {"request": _call(svc.money_received, user, request_id, te=te)}
    if action == "done":
        return {"request": _call(svc.done, user, request_id, body.txn_id, body.proof, te=te)}
    if action == "cannot":
        return {"request": _call(svc.cannot_do, user, request_id, body.refunded, te=te)}
    if action == "proof":
        return {"request": _call(svc.add_proof, user, request_id, "shop", body.image, te=te)}
    raise HTTPException(status_code=404, detail={"code": "action", "message": "Unknown action."})


class WorkerIn(BaseModel):
    name: str = Field(max_length=60)
    phone: str = Field(max_length=20)


@router.get("/shop/{shop_id}/workers")
def shop_workers(shop_id: str, request: Request) -> dict:
    return {"workers": _call(_svc(request).workers, _user(request, "services", 120), shop_id)}


@router.post("/shop/{shop_id}/workers")
def add_worker(shop_id: str, body: WorkerIn, request: Request) -> dict:
    """The shop owner adds his OWN staff (owner 2026-12-04: the work goes only to our own people)."""
    return {"workers": _call(_svc(request).add_worker, _user(request, "services", 30), shop_id, body.name, body.phone)}


@router.delete("/shop/{shop_id}/workers/{worker_id}")
def remove_worker(shop_id: str, worker_id: str, request: Request) -> dict:
    return {"workers": _call(_svc(request).remove_worker, _user(request, "services", 30), shop_id, worker_id)}


class DutyIn(BaseModel):
    on: bool
    worker_id: str = Field(default="", max_length=40)


@router.put("/worker/duty")
def worker_duty(body: DutyIn, request: Request) -> dict:
    return _call(_svc(request).set_duty, _user(request, "services", 60), body.on, body.worker_id)


@router.get("/shop/{shop_id}/summary")
def shop_summary(shop_id: str, request: Request, day: str = "") -> dict:
    return _call(_svc(request).summary, _user(request, "services", 120), shop_id, day[:10])


@router.get("/shop/{shop_id}/ledger.csv")
def shop_ledger(shop_id: str, request: Request) -> Response:
    text = _call(_svc(request).ledger_csv, _user(request, "services", 30), shop_id)
    return Response(text, media_type="text/csv",
                    headers={"Content-Disposition": 'attachment; filename="askodox-recharge-ledger.csv"'})


# ------------------------------------------------------------------------------------------------ distributor ---

class RetailerIn(BaseModel):
    name: str = Field(default="", max_length=60)
    phone: str = Field(max_length=20)
    shop_name: str = Field(max_length=80)
    upi_vpa: str = Field(default="", max_length=100)
    recharge_app: str = Field(default="other", max_length=30)
    services: Optional[List[str]] = Field(default=None, max_length=20)
    area: str = Field(default="", max_length=60)


@router.get("/distributor/retailers")
def retailers(request: Request) -> dict:
    return {"retailers": _call(_svc(request).retailers, _user(request, "services", 120))}


@router.post("/distributor/retailers")
def add_retailer(body: RetailerIn, request: Request) -> dict:
    return _call(_svc(request).add_retailer, _user(request, "services", 30), body.model_dump(exclude_none=True))


class PauseIn(BaseModel):
    paused: bool


@router.put("/distributor/retailers/{shop_id}")
def pause_retailer(shop_id: str, body: PauseIn, request: Request) -> dict:
    return _call(_svc(request).pause_retailer, _user(request, "services", 60), shop_id, body.paused)


@router.get("/distributor/requests")
def distributor_requests(request: Request, locale: str = "te") -> dict:
    return {"requests": _call(_svc(request).distributor_requests, _user(request, "services", 120), te=_te(locale))}


@router.get("/distributor/ledger.csv")
def distributor_ledger(request: Request) -> Response:
    text = _call(_svc(request).ledger_csv, _user(request, "services", 30), "", True)
    return Response(text, media_type="text/csv",
                    headers={"Content-Disposition": 'attachment; filename="askodox-retailers-ledger.csv"'})


# ------------------------------------------------------------------------------------------------------ staff ---

@admin_router.get("")
def admin_overview(request: Request) -> dict:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    out = services(request.app.state.container).admin_overview()
    out["flag_on"] = _flag_on(request)
    return out


@admin_router.get("/proofs/{proof_id}")
def admin_proof(proof_id: str, request: Request) -> Response:
    from app.api.routes.command_center import _require

    _require(request, "support:view")
    data, mime = _call(services(request.app.state.container).admin_proof, proof_id)
    return Response(data, media_type=mime, headers={"Cache-Control": "private, no-store"})


class AdminShopIn(BaseModel):
    owner_phone: Optional[str] = Field(default=None, max_length=20)
    upi_vpa: Optional[str] = Field(default=None, max_length=100)
    clear_strikes: bool = False
    status: Optional[str] = Field(default=None, pattern="^(active|paused)$")
    own: Optional[bool] = None


@admin_router.put("/shops/{shop_id}")
def admin_shop(shop_id: str, body: AdminShopIn, request: Request) -> dict:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:manage")
    return _call(services(request.app.state.container).admin_shop, principal["id"], shop_id,
                 body.model_dump(exclude_none=True))


@admin_router.post("/shops/{shop_id}/strike")
def admin_strike(shop_id: str, request: Request) -> dict:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:manage")
    return _call(services(request.app.state.container).admin_strike, principal["id"], shop_id)


class TicketCloseIn(BaseModel):
    note: str = Field(default="", max_length=200)


@admin_router.post("/tickets/{ticket_id}/close")
def admin_close_ticket(ticket_id: str, body: TicketCloseIn, request: Request) -> dict:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:manage")
    return services(request.app.state.container).close_ticket(principal["id"], ticket_id, body.note)


class DistributorIn(BaseModel):
    phone: str = Field(max_length=20)
    name: str = Field(max_length=80)


@admin_router.post("/distributors")
def admin_distributor(body: DistributorIn, request: Request) -> dict:
    from app.api.routes.command_center import _require

    principal = _require(request, "support:manage")
    return _call(services(request.app.state.container).make_distributor, principal["id"], body.phone, body.name)
