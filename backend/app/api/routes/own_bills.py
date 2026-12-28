"""Command Center: our own bills + GST month file, and the alerts (services/own_bills.py, services/ops_alerts.py).

finance:view sees and downloads (every download is in the audit log), finance:manage adds / corrects / removes.
"""
from __future__ import annotations

from typing import Any, Dict, Optional
from urllib.parse import quote

from fastapi import APIRouter, HTTPException, Request, Response
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field

from app.services.ops_alerts import kept_errors, ops_alerts
from app.services.own_bills import MAX_FILE_BYTES, BillError, own_bills

router = APIRouter(prefix="/admin/cc", tags=["command-center"])
_MIME = {"pdf": "application/pdf", "jpg": "image/jpeg", "png": "image/png", "zip": "application/zip"}


def _staff(request: Request, permission: str) -> Dict[str, Any]:
    from app.api.routes.command_center import _require

    return _require(request, permission)


def _audit(request: Request, staff: Dict[str, Any], action: str, kind: str, ref: Any) -> None:
    try:
        from app.api.routes.command_center import command_center

        command_center(request.app.state.container).audit(staff["id"], action, kind, str(ref))
    except Exception:
        pass


def _bills(request: Request):
    return own_bills(request.app.state.container)


def _fail(error: BillError) -> HTTPException:
    return HTTPException(status_code=error.status, detail=error.message)


def _send(data: bytes, kind: str, name: str) -> Response:
    return Response(data, media_type=_MIME[kind], headers={
        "Content-Disposition": f"attachment; filename*=UTF-8''{quote(name)}", "X-Content-Type-Options": "nosniff",
        "Cache-Control": "no-store"})


@router.get("/own-bills")
def month(request: Request, month: str = "") -> Dict[str, Any]:
    staff = _staff(request, "finance:view")
    from app.api.routes.command_center import _can

    bills, manage = _bills(request), _can(staff, "finance:manage")
    out = {**bills.month(month), "can_manage": manage}
    from app.services import plan_invoice

    db = request.app.state.container.settings.database_path
    out["sold"] = plan_invoice.month(db, str(out["month"]))
    return {**out, "address": bills.address(), "gstin": bills._get("gstin"), "seller": plan_invoice.seller(db)} if manage else out


@router.post("/own-bills/file")
async def add_file(request: Request) -> Dict[str, Any]:
    """The file itself is the body (no form): read with a hard stop at the size limit."""
    staff = await run_in_threadpool(_staff, request, "finance:manage")
    data = bytearray()
    async for chunk in request.stream():
        data += chunk
        if len(data) > MAX_FILE_BYTES:
            raise HTTPException(status_code=413, detail="ఫైల్ 5 MB కన్నా పెద్దది. చిన్నది ఇవ్వండి.")
    return await run_in_threadpool(_keep_file, request, staff, bytes(data))


def _keep_file(request: Request, staff: Dict[str, Any], data: bytes) -> Dict[str, Any]:
    try:
        out = _bills(request).add(data, str(staff["id"]))
    except BillError as error:
        raise _fail(error) from None
    _audit(request, staff, "own_bill.add", "own_bill", out["id"])
    return out


class GstinIn(BaseModel):
    gstin: str = Field(default="", max_length=20)


class SellerIn(BaseModel):
    name: str = Field(default="", max_length=200)
    address: str = Field(default="", max_length=400)
    sac: str = Field(default="", max_length=10)


@router.put("/own-bills/seller")
def save_seller(body: SellerIn, request: Request) -> Dict[str, bool]:
    """What stands on the GST bills ASKODOX gives."""
    from app.services import plan_invoice

    staff = _staff(request, "finance:manage")
    try:
        plan_invoice.save_seller(request.app.state.container.settings.database_path, body.model_dump())
    except plan_invoice.InvoiceError as error:
        raise HTTPException(status_code=422, detail={"name": "పేరు సరిగ్గా లేదు.", "address": "చిరునామా పూర్తిగా రాయండి.", "sac": "SAC కోడ్ 99 తో మొదలయ్యే 6 అంకెలు."}[str(error)]) from None
    _audit(request, staff, "own_bill.seller", "own_bill", "settings")
    return {"ok": True}


@router.put("/own-bills/gstin")
def save_gstin(body: GstinIn, request: Request) -> Dict[str, bool]:
    staff = _staff(request, "finance:manage")
    try:
        _bills(request).set_gstin(body.gstin)
    except BillError as error:
        raise _fail(error) from None
    _bills(request).read_soon()
    _audit(request, staff, "own_bill.gstin", "own_bill", "settings")
    return {"ok": True}


class YesNo(BaseModel):
    yes: bool


@router.post("/own-bills/gmail")
def gmail(body: YesNo, request: Request) -> Dict[str, Any]:
    staff = _staff(request, "finance:manage")
    try:
        out = _bills(request).gmail_answer(body.yes)
    except BillError as error:
        raise _fail(error) from None
    _audit(request, staff, "own_bill.gmail_" + ("yes" if body.yes else "no"), "own_bill", "settings")
    return out


@router.get("/own-bills/pack/{month}")
def pack(month: str, request: Request) -> Response:
    staff = _staff(request, "finance:view")
    try:
        data, name = _bills(request).pack(month)
    except BillError as error:
        raise _fail(error) from None
    _audit(request, staff, "own_bill.month_file", "own_bill", month[:7])
    return _send(data, "zip", name)


@router.get("/own-bills/{bill_id}/file")
def one_file(bill_id: int, request: Request) -> Response:
    staff = _staff(request, "finance:view")
    try:
        data, kind, name = _bills(request).file(bill_id)
    except BillError as error:
        raise _fail(error) from None
    _audit(request, staff, "own_bill.open", "own_bill", bill_id)
    return _send(data, kind, name)


class BillIn(BaseModel):
    vendor: Optional[str] = Field(default=None, max_length=80)
    bill_no: Optional[str] = Field(default=None, max_length=60)
    day: Optional[str] = Field(default=None, max_length=10)
    currency: Optional[str] = Field(default=None, max_length=3)
    total: Optional[str] = Field(default=None, max_length=20)
    gst: Optional[str] = Field(default=None, max_length=20)
    inr: Optional[str] = Field(default=None, max_length=20)
    kind: Optional[str] = Field(default=None, max_length=10)
    our_gstin: Optional[bool] = None


@router.patch("/own-bills/{bill_id}")
def correct(bill_id: int, body: BillIn, request: Request) -> Dict[str, bool]:
    staff = _staff(request, "finance:manage")
    try:
        _bills(request).correct(bill_id, body.model_dump(exclude_none=True), str(staff["id"]))
    except BillError as error:
        raise _fail(error) from None
    _audit(request, staff, "own_bill.correct", "own_bill", bill_id)
    return {"ok": True}


@router.post("/own-bills/{bill_id}/trust")
def trust(bill_id: int, request: Request) -> Dict[str, bool]:
    staff = _staff(request, "finance:manage")
    try:
        _bills(request).trust_sender(bill_id, str(staff["id"]))
    except BillError as error:
        raise _fail(error) from None
    _audit(request, staff, "own_bill.trust_sender", "own_bill", bill_id)
    return {"ok": True}


@router.delete("/own-bills/{bill_id}")
def remove(bill_id: int, request: Request, for_good: bool = False) -> Dict[str, bool]:
    staff = _staff(request, "finance:manage")
    try:
        _bills(request).remove(bill_id, for_good=for_good)
    except BillError as error:
        raise _fail(error) from None
    _audit(request, staff, "own_bill.delete" if for_good else "own_bill.hide", "own_bill", bill_id)
    return {"ok": True}


# ------------------------------------------------------------------------------------------------------------ alerts --

@router.get("/alerts")
def alerts(request: Request) -> Dict[str, Any]:
    from app.api.routes.command_center import _can

    staff = _staff(request, "overview:view")
    can = lambda perm: _can(staff, perm)  # noqa: E731
    store = ops_alerts(request.app.state.container)
    return {**store.list(can), "server_errors": kept_errors(store.db_path) if can("health:view") else [], "can_system": can("integrations:manage"),
            "can_bills": can("finance:manage")}


class AlertIn(BaseModel):
    what: str = Field(pattern="^(later|done)$")


@router.post("/alerts/{alert_id}")
def act(alert_id: int, body: AlertIn, request: Request) -> Dict[str, bool]:
    from app.api.routes.command_center import _can

    staff = _staff(request, "overview:view")
    if not ops_alerts(request.app.state.container).act(alert_id, body.what, str(staff["id"]), lambda perm: _can(staff, perm)):
        raise HTTPException(status_code=403, detail="ఈ హెచ్చరిక ఇప్పుడు లేదు, లేదా మార్చే permission మీకు లేదు.")
    _audit(request, staff, "ops_alert." + body.what, "ops_alert", alert_id)
    return {"ok": True}
