"""ASKODOX Universal POS APIs (``/api/pos/...``).

Every route is token-proven (``_authenticated_app_user``) and the store checks
the caller's membership + role in that business on every call (owner /
manager / cashier / accountant). A business the caller does not belong to
answers 404, exactly like a missing one.

Public: GET /api/pos/meta  -- templates, units, GST rates, State codes, rule sources.
"""
from __future__ import annotations

import logging
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, Field

from app.api.read_first import raw_body
from app.api.routes.in_app_deal import _authenticated_app_user
from app.services import pos_tax, rate_limit
from app.services.pos_store import LIST_MOST, PAY_METHODS, PERMISSIONS, ROLES, TEMPLATES, UNITS, PosError, PosStore

router = APIRouter(prefix="/api/pos", tags=["POS"])


def _store(request: Request) -> PosStore:
    container: Any = request.app.state.container
    existing = getattr(container, "pos_store", None)
    if existing is None:
        existing = PosStore(container.settings.database_path)
        try:
            container.pos_store = existing
        except Exception:
            pass
    return existing


def _user(request: Request, bucket: str = "pos", limit: int = 240) -> str:
    user = _authenticated_app_user(request)
    rate_limit.check(request, f"{bucket}:{user}", limit=limit)
    return user


def _call(fn, *args, **kwargs):
    try:
        return fn(*args, **kwargs)
    except PosError as error:
        raise HTTPException(status_code=error.status,
                            detail={"code": error.code, "message": error.message, **error.extra})


class BusinessIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    address: str = Field(default="", max_length=240)
    phone: str = Field(default="", max_length=20)
    registration_type: str = Field(default="unregistered", pattern="^(regular|composition|unregistered)$")
    gstin: Optional[str] = Field(default=None, max_length=15)
    state_code: Optional[str] = Field(default=None, max_length=2)
    template: str = Field(default="general", max_length=20)
    invoice_prefix: str = Field(default="INV", max_length=3)
    turnover_above_5cr: bool = False
    round_off: bool = False


class SettingsIn(BaseModel):
    name: Optional[str] = Field(default=None, max_length=80)
    address: Optional[str] = Field(default=None, max_length=240)
    phone: Optional[str] = Field(default=None, max_length=20)
    round_off: Optional[bool] = None
    turnover_above_5cr: Optional[bool] = None


class MemberIn(BaseModel):
    phone: str = Field(min_length=10, max_length=16)
    role: str = Field(pattern="^(manager|cashier|accountant|waiter|kitchen|attendant|delivery|removed)$")
    label: Optional[str] = Field(default=None, max_length=40)
    accepts_orders: Optional[bool] = None
    # owner 2026-11-20: the shop tools this person gets (dashboard tile ids); None = the role's full set
    tools: Optional[List[str]] = None


class ProductIn(BaseModel):
    name: Optional[str] = Field(default=None, max_length=80)
    name_te: Optional[str] = Field(default=None, max_length=80)
    sku: Optional[str] = Field(default=None, max_length=40)
    barcode: Optional[str] = Field(default=None, max_length=64)
    hsn_sac: Optional[str] = Field(default=None, max_length=10)
    is_service: Optional[bool] = None
    unit: Optional[str] = Field(default=None, max_length=10)
    price_paise: Optional[int] = Field(default=None, ge=0)
    price_includes_tax: Optional[bool] = None
    rate_bp: Optional[int] = Field(default=None, ge=0)
    cess_bp: Optional[int] = Field(default=None, ge=0, le=30000)
    category: Optional[str] = Field(default=None, max_length=20)
    track_stock: Optional[bool] = None
    track_batches: Optional[bool] = None
    track_serials: Optional[bool] = None
    serial_kind: Optional[str] = Field(default=None, pattern="^(|imei)$")
    low_stock_milli: Optional[int] = Field(default=None, ge=0)
    opening_stock_milli: Optional[int] = None
    active: Optional[bool] = None
    menu_group: Optional[str] = Field(default=None, max_length=40)
    food_type: Optional[str] = Field(default=None, pattern="^(|veg|nonveg|egg)$")
    offer: Optional[Dict[str, Any]] = None  # {} / null clears it
    client_txn_id: Optional[str] = Field(default=None, max_length=64)  # a new item: the same tap sent twice is one item


class StockIn(BaseModel):
    product_id: str = Field(max_length=40)
    kind: str = Field(pattern="^(purchase|adjustment|count|wastage)$")
    qty_milli: int
    reason: str = Field(default="", max_length=160)
    client_txn_id: Optional[str] = Field(default=None, max_length=64)
    batch_no: Optional[str] = Field(default=None, max_length=40)
    expiry_date: Optional[str] = Field(default=None, max_length=10)


class CustomerIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    phone: str = Field(default="", max_length=20)
    gstin: Optional[str] = Field(default=None, max_length=15)
    address: str = Field(default="", max_length=240)
    state_code: Optional[str] = Field(default=None, max_length=2)
    credit_limit_paise: int = Field(default=0, ge=0)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class PriceIn(BaseModel):
    price_paise: Optional[int] = Field(default=None, ge=0)


class WeightIn(BaseModel):
    gross_milli: int = Field(gt=0)
    tare_milli: int = Field(default=0, ge=0)
    live_weight_milli: Optional[int] = Field(default=None, ge=0)
    source: str = Field(default="typed", pattern="^(typed|scale)$")


class LineIn(BaseModel):
    product_id: str = Field(max_length=40)
    qty_milli: int = Field(default=0, ge=0, le=10_000_000_000)
    unit_price_paise: Optional[int] = Field(default=None, ge=0)
    discount_paise: int = Field(default=0, ge=0)
    weight: Optional[WeightIn] = None
    pack: Optional[str] = Field(default=None, max_length=20)
    serials: Optional[List[str]] = Field(default=None, max_length=500)


class PaymentIn(BaseModel):
    method: str = Field(max_length=20)
    amount_paise: int = Field(gt=0)
    reference: str = Field(default="", max_length=60)


class InvoiceIn(BaseModel):
    client_txn_id: str = Field(min_length=8, max_length=64)
    lines: List[LineIn] = Field(min_length=1, max_length=300)
    customer_id: Optional[str] = Field(default=None, max_length=40)
    place_of_supply: Optional[str] = Field(default=None, max_length=2)
    payments: List[PaymentIn] = Field(default_factory=list, max_length=6)
    # One-word bill (owner 2026-12-16): "fully paid in cash" -- the server works out the total, the phone never guesses it.
    pay_full_method: Optional[str] = Field(default=None, pattern="^(cash|upi)$")
    notes: str = Field(default="", max_length=240)
    offline: bool = False
    issued_at: Optional[str] = Field(default=None, max_length=40)
    device_id: Optional[str] = Field(default=None, max_length=64)
    invoice_number: Optional[str] = Field(default=None, max_length=16)
    # Counter camera P0 (owner 2026-12-18): how the bill was made and how long the person took (from the first touch
    # of this bill to the save tap). Only measured, never checked against anything.
    way: Optional[str] = Field(default=None, pattern="^(tap|pad|voice|photo)$")
    took_ms: Optional[int] = Field(default=None, ge=0, le=86_400_000)


class CreditLineIn(BaseModel):
    line_no: int = Field(ge=1)
    qty_milli: int = Field(gt=0)
    restock: bool = True
    serials: Optional[List[str]] = Field(default=None, max_length=500)


class CreditIn(BaseModel):
    client_txn_id: str = Field(min_length=8, max_length=64)
    lines: List[CreditLineIn] = Field(min_length=1, max_length=300)
    reason: str = Field(min_length=1, max_length=160)
    refund: Optional[PaymentIn] = None


class CancelIn(BaseModel):
    reason: str = Field(min_length=1, max_length=160)


class CollectIn(BaseModel):
    client_txn_id: str = Field(min_length=8, max_length=64)
    method: str = Field(max_length=20)
    amount_paise: int = Field(gt=0)
    reference: str = Field(default="", max_length=60)


class DayCloseIn(BaseModel):
    local_date: str = Field(max_length=10)
    opening_float_paise: int = Field(default=0, ge=0)
    counted_cash_paise: int = Field(ge=0)
    note: str = Field(default="", max_length=240)


class DraftIn(BaseModel):
    id: Optional[str] = Field(default=None, max_length=40)
    kind: str = Field(pattern="^(hold|quotation)$")
    title: str = Field(default="", max_length=80)
    payload: Dict[str, Any] = Field(default_factory=dict)


class DeviceSeriesIn(BaseModel):
    device_id: str = Field(min_length=6, max_length=64)


def _dump(model: BaseModel) -> Dict[str, Any]:
    return model.model_dump(exclude_none=True)


# ---- Live refresh (owner 2026-12-10, speed fix 5): an open shop page waits here; any write for the shop answers it.
_WATCH_SEEN: Dict[tuple, float] = {}
_WATCH_TTL_S = 300.0  # a removed staff member can keep watching a bare change counter for at most 5 minutes


def _watch_user(request: Request, business_id: str) -> str:
    import time
    from contextlib import closing

    user = _user(request, "changes", 120)
    key = (user, business_id)
    now = time.monotonic()
    if _WATCH_SEEN.get(key, 0.0) > now:
        return user
    store = _store(request)
    with closing(store._connect()) as conn:
        _call(store._require, conn, business_id, user, "view")
    if len(_WATCH_SEEN) > 20000:
        _WATCH_SEEN.clear()
    _WATCH_SEEN[key] = now + _WATCH_TTL_S
    return user


@router.get("/businesses/{business_id}/changes")
async def shop_changes_wait(business_id: str, request: Request, since: int = -1, boot: str = "",
                            wait: float = 25.0) -> dict:
    """Answers {boot, v} at once when the server restarted (boot differs) or the shop changed after `since`, else after
    the next change or `wait` seconds (max 25). Only the shop's owner / staff. No order data: the page reloads itself."""
    from fastapi.concurrency import run_in_threadpool

    from app.services.shop_changes import shop_changes

    await run_in_threadpool(_watch_user, request, business_id)
    feed = shop_changes()
    hold = max(0.0, min(float(wait), 25.0))
    if boot != feed.boot or since < 0:
        hold = 0.0
    v = await feed.wait(business_id, since, hold)
    return {"boot": feed.boot, "v": v}


@router.get("/meta")
def meta() -> dict:
    return {"templates": list(TEMPLATES), "units": list(UNITS), "payment_methods": list(PAY_METHODS),
            "roles": {r: sorted(PERMISSIONS[r]) for r in ROLES}, "gst_rates_bp": sorted(pos_tax.ALLOWED_RATES_BP),
            "tax_categories": list(pos_tax.TAX_CATEGORIES), "states": pos_tax.STATE_CODES,
            "utgst_codes": sorted(pos_tax.UTGST_CODES), "rules": pos_tax.RULES,
            "payment_note": "UPI / card entered at the counter is cashier-confirmed, not bank-verified."}


@router.get("/gstin/{gstin}")
def check_gstin(gstin: str, request: Request) -> dict:
    _user(request)
    return pos_tax.validate_gstin(gstin)


@router.get("/businesses")
def my_businesses(request: Request) -> dict:
    user = _user(request)
    from app.api.routes.in_app_assistant import shop_talk_on

    # ``shop_talk``: this person's shop work is talked about, so the app opens no bill card before the AI (owner 2026-12-25).
    talk = shop_talk_on(request, user)
    return {"businesses": [{**b, "shop_talk": talk} for b in _store(request).my_businesses(user)]}


@router.post("/businesses")
def create_business(body: BusinessIn, request: Request) -> dict:
    user = _user(request, "pos-create", 20)
    return _call(_store(request).create_business, user, _dump(body))


@router.get("/businesses/{business_id}")
def business(business_id: str, request: Request) -> dict:
    return _call(_store(request).business, business_id, _user(request))


@router.patch("/businesses/{business_id}")
def update_business(business_id: str, body: SettingsIn, request: Request) -> dict:
    return _call(_store(request).update_settings, business_id, _user(request), _dump(body))


class StatusIn(BaseModel):
    status: str = Field(max_length=10)
    note: str = Field(default="", max_length=160)


@router.post("/businesses/{business_id}/status")
def set_business_status(business_id: str, body: StatusIn, request: Request) -> dict:
    """Owner only: open / paused / closed. Listings follow at once; nothing is deleted."""
    out = _call(_store(request).set_status, business_id, _user(request), body.status, body.note)
    _online_sync(request, business_id, None)
    return out


@router.get("/businesses/{business_id}/members")
def members(business_id: str, request: Request) -> dict:
    return {"members": _call(_store(request).members, business_id, _user(request))}


@router.post("/businesses/{business_id}/members")
def set_member(business_id: str, body: MemberIn, request: Request) -> dict:
    return _call(_store(request).set_member, business_id, _user(request), body.phone, body.role, body.label,
                 body.accepts_orders, None, body.tools)


class MemberEditIn(BaseModel):
    role: Optional[str] = None
    label: Optional[str] = None
    accepts_orders: Optional[bool] = None
    paused: Optional[bool] = None
    tools: Optional[List[str]] = None


@router.patch("/businesses/{business_id}/members/{ref}")
def edit_member(business_id: str, ref: str, body: MemberEditIn, request: Request) -> dict:
    store = _store(request)
    role = body.role
    if role is None:
        role = next((m["role"] for m in _call(store.members, business_id, _user(request))
                     if m["phone_last4"] == ref[-4:] and m["active"]), None)
        if role is None:
            raise HTTPException(404, "No such staff member.")
    return _call(store.member_by_ref, business_id, _user(request), ref, role, body.label, body.accepts_orders,
                 body.paused, body.tools)


@router.delete("/businesses/{business_id}/members/{ref}")
def remove_member(business_id: str, ref: str, request: Request) -> dict:
    return _call(_store(request).member_by_ref, business_id, _user(request), ref, "removed")


@router.post("/businesses/{business_id}/device-series")
def device_series(business_id: str, body: DeviceSeriesIn, request: Request) -> dict:
    return _call(_store(request).register_device_series, business_id, _user(request), body.device_id)


@router.get("/businesses/{business_id}/products")
def products(business_id: str, request: Request, q: str = "", include_inactive: bool = False) -> dict:
    rows = _call(_store(request).products, business_id, _user(request), q, include_inactive)
    return {"products": _named(request, business_id, rows), "more": len(rows) >= LIST_MOST}  # more = ask again with ?q=


def _item_names(request: Request):
    from app.services import item_names

    return item_names.service(_store(request), item_names.writer_of(request.app.state.container))


def _named(request: Request, business_id: str, rows: list) -> list:
    """Owner 2026-12-20 ("2 ఛాయ్" = Tea): other names of each item for the phone's matcher (staff lists only;
    design `docs/designs/item-other-names/`). A failure leaves the own names, never the list."""
    try:
        _item_names(request).attach(business_id, rows)
    except Exception:  # noqa: BLE001
        pass
    return rows


class NamesMeaningIn(BaseModel):
    phrases: List[str] = Field(default_factory=list, max_length=6)


class NamesLearnIn(BaseModel):
    said: str = Field(min_length=1, max_length=60)
    product_id: str = Field(min_length=1, max_length=60)


@router.post("/businesses/{business_id}/names/meaning")
def names_meaning(business_id: str, body: NamesMeaningIn, request: Request) -> dict:
    """Which of this shop's items the said words mean ("ఛాయ్" -> Tea): ids from the shop's own menu only. Free
    (the counter bill is shop core); capped a day per shop and app-wide."""
    user = _user(request, "names", 120)
    store = _store(request)

    def run() -> dict:
        with store._connect() as conn:
            store._require(conn, business_id, user, "sell")
            menu = [dict(r) for r in conn.execute(
                "SELECT id, name, name_te FROM pos_products WHERE business_id = ? AND active = 1 ORDER BY name LIMIT ?",
                (business_id, LIST_MOST))]
        phrases = [str(p)[:60] for p in body.phrases if str(p).strip()]
        return {"phrases": _item_names(request).meaning(business_id, phrases, menu)}

    return _call(run)


@router.post("/businesses/{business_id}/names/learn")
def names_learn(business_id: str, body: NamesLearnIn, request: Request) -> dict:
    """The person picked an item for words the shop did not know: this shop finds it by those words from now on."""
    user = _user(request, "names", 120)
    store = _store(request)

    def run() -> dict:
        with store._connect() as conn:
            store._require(conn, business_id, user, "sell")
        return _item_names(request).learn(business_id, body.said, body.product_id)

    return _call(run)


@router.post("/businesses/{business_id}/products")
def add_product(business_id: str, body: ProductIn, request: Request) -> dict:
    out = _call(_store(request).add_product, business_id, _user(request), _dump(body))
    _online_sync(request, business_id, [out.get("id")])
    return out


@router.get("/businesses/{business_id}/products/{product_id}")
def get_product(business_id: str, product_id: str, request: Request) -> dict:
    return _call(_store(request).product, business_id, _user(request), product_id)


@router.patch("/businesses/{business_id}/products/{product_id}")
def update_product(business_id: str, product_id: str, body: ProductIn, request: Request) -> dict:
    out = _call(_store(request).update_product, business_id, _user(request), product_id, _dump(body))
    _online_sync(request, business_id, [product_id])
    return out


@router.get("/businesses/{business_id}/products/{product_id}/history")
def product_history(business_id: str, product_id: str, request: Request) -> dict:
    return {"history": _call(_store(request).product_history, business_id, _user(request), product_id)}


@router.post("/businesses/{business_id}/stock")
def stock(business_id: str, body: StockIn, request: Request) -> dict:
    out = _call(_store(request).stock_move, business_id, _user(request), _dump(body))
    _online_sync(request, business_id, [body.product_id])
    return out


@router.get("/businesses/{business_id}/stock/{product_id}")
def stock_moves(business_id: str, product_id: str, request: Request) -> dict:
    return {"moves": _call(_store(request).stock_moves, business_id, _user(request), product_id)}


@router.get("/businesses/{business_id}/customers")
def customers(business_id: str, request: Request, q: str = "") -> dict:
    rows = _call(_store(request).customers, business_id, _user(request), q)
    return {"customers": rows, "more": len(rows) >= LIST_MOST}  # more = the list was cut: ask again with ?q=


@router.get("/businesses/{business_id}/customers/suggestions")
def customer_suggestions(business_id: str, request: Request) -> dict:
    """Owner 2026-11-24: the customer list grows by itself -- suggested from orders / sent bills, saved on a tap."""
    return {"suggestions": _call(_store(request).customer_suggestions, business_id, _user(request))}


class SuggestionSkipIn(BaseModel):
    phone: str = Field(min_length=10, max_length=20)


@router.post("/businesses/{business_id}/customers/suggestions/skip")
def skip_customer_suggestion(business_id: str, body: SuggestionSkipIn, request: Request) -> dict:
    return _call(_store(request).skip_customer_suggestion, business_id, _user(request), body.phone)


@router.post("/businesses/{business_id}/customers")
def add_customer(business_id: str, body: CustomerIn, request: Request) -> dict:
    return _call(_store(request).add_customer, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/customers/{customer_id}")
def customer(business_id: str, customer_id: str, request: Request) -> dict:
    store, user = _store(request), _user(request)
    out = _call(store.customer, business_id, user, customer_id)
    out["prices"] = _call(store.customer_prices, business_id, user, customer_id)
    return out


@router.put("/businesses/{business_id}/customers/{customer_id}/prices/{product_id}")
def customer_price(business_id: str, customer_id: str, product_id: str, body: PriceIn, request: Request) -> dict:
    return _call(_store(request).set_customer_price, business_id, _user(request), customer_id, product_id,
                 body.price_paise)


@router.post("/businesses/{business_id}/customers/{customer_id}/payments")
def collect(business_id: str, customer_id: str, body: CollectIn, request: Request) -> dict:
    return _call(_store(request).collect, business_id, _user(request), customer_id, _dump(body))


@router.get("/businesses/{business_id}/customers/{customer_id}/statement")
def statement(business_id: str, customer_id: str, month: str, request: Request) -> dict:
    return _call(_store(request).statement, business_id, _user(request), customer_id, month)


@router.post("/businesses/{business_id}/invoices")
def create_invoice(business_id: str, body: InvoiceIn, request: Request) -> dict:
    data = body.model_dump()
    data["lines"] = [{k: v for k, v in line.items() if v is not None} for line in data["lines"]]
    out = _call(_store(request).create_invoice, business_id, _user(request), data)
    _online_sync(request, business_id, [line.get("product_id") for line in data["lines"]])
    return out


@router.get("/businesses/{business_id}/invoices")
def invoices(business_id: str, request: Request, date_from: str = "", date_to: str = "", customer_id: str = "",
             limit: int = 200, before: str = "") -> dict:
    return _call(_store(request).invoice_list, business_id, _user(request), date_from=date_from, date_to=date_to,
                 customer_id=customer_id, limit=limit, before=before[:80])


@router.get("/businesses/{business_id}/invoices/{invoice_id}")
def invoice(business_id: str, invoice_id: str, request: Request) -> dict:
    return _call(_store(request).invoice, business_id, _user(request), invoice_id)


@router.post("/businesses/{business_id}/invoices/{invoice_id}/credit-notes")
def credit_note(business_id: str, invoice_id: str, body: CreditIn, request: Request) -> dict:
    out = _call(_store(request).create_credit_note, business_id, _user(request), invoice_id, body.model_dump())
    _online_sync(request, business_id, None)
    return out


@router.post("/businesses/{business_id}/invoices/{invoice_id}/cancel")
def cancel(business_id: str, invoice_id: str, body: CancelIn, request: Request) -> dict:
    out = _call(_store(request).cancel_invoice, business_id, _user(request), invoice_id, body.reason)
    _online_sync(request, business_id, None)
    return out


@router.get("/businesses/{business_id}/bill-speed")
def bill_speed(business_id: str, request: Request, days: int = 7) -> dict:
    """Counter camera P0: seconds a person spends per bill, by way (tap / pad / voice / photo / camera)."""
    return _call(_store(request).bill_speed, business_id, _user(request), days=days)


@router.get("/businesses/{business_id}/day/{local_date}")
def day(business_id: str, local_date: str, request: Request) -> dict:
    return _call(_store(request).day_summary, business_id, _user(request), local_date)


@router.post("/businesses/{business_id}/day-close")
def day_close(business_id: str, body: DayCloseIn, request: Request) -> dict:
    return _call(_store(request).close_day, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/reports/gst")
def gst_report(business_id: str, date_from: str, date_to: str, request: Request) -> dict:
    return _call(_store(request).gst_summary, business_id, _user(request), date_from, date_to)


@router.get("/businesses/{business_id}/reports/register.csv")
def register_csv(business_id: str, date_from: str, date_to: str, request: Request) -> Response:
    text = _call(_store(request).register_csv, business_id, _user(request), date_from, date_to)
    return Response(content=text, media_type="text/csv",
                    headers={"Content-Disposition": f'attachment; filename="register-{date_from}-{date_to}.csv"'})


@router.get("/businesses/{business_id}/drafts")
def drafts(business_id: str, request: Request, kind: str = "") -> dict:
    return {"drafts": _call(_store(request).drafts, business_id, _user(request), kind)}


@router.post("/businesses/{business_id}/drafts")
def save_draft(business_id: str, body: DraftIn, request: Request) -> dict:
    user = _user(request)
    out = _call(_store(request).save_draft, business_id, user, _dump(body))
    payload = body.payload or {}
    if body.kind == "quotation" and (payload.get("lead_id") or payload.get("customer_id")):
        # The quotation joins its lead / customer in the Business CRM (best effort; the draft is already saved).
        try:
            _crm(request).link_quote(business_id, user, out["id"], {"lead_id": payload.get("lead_id")})
            out["crm_linked"] = True
        except PosError:
            out["crm_linked"] = False
    return out


@router.delete("/businesses/{business_id}/drafts/{draft_id}")
def delete_draft(business_id: str, draft_id: str, request: Request) -> dict:
    _call(_store(request).delete_draft, business_id, _user(request), draft_id)
    return {"deleted": True}


@router.get("/businesses/{business_id}/audit")
def audit(business_id: str, request: Request, limit: int = 200) -> dict:
    return {"audit": _call(_store(request).audit, business_id, _user(request), limit)}


# ------------------------------------------------------------------ restaurant
def _restaurant(request: Request):
    from app.services.pos_restaurant import PosRestaurant

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_restaurant", None)
    if existing is None or existing.store is not store:
        existing = PosRestaurant(store)
        try:
            container.pos_restaurant = existing
        except Exception:
            pass
    return existing


class TableIn(BaseModel):
    name: str = Field(min_length=1, max_length=30)
    area: str = Field(default="", max_length=30)
    seats: int = Field(default=4, ge=1, le=50)


class OrderIn(BaseModel):
    kind: str = Field(default="dine_in", pattern="^(dine_in|takeaway|delivery)$")
    table_id: Optional[str] = Field(default=None, max_length=40)
    guests: int = Field(default=0, ge=0, le=200)
    notes: str = Field(default="", max_length=160)


class OrderItemIn(BaseModel):
    product_id: str = Field(max_length=40)
    qty_milli: int = Field(default=1000, gt=0, le=1_000_000_000)
    note: str = Field(default="", max_length=120)
    client_txn_id: Optional[str] = Field(default=None, max_length=64)


class OrderItemsIn(BaseModel):
    items: List[OrderItemIn] = Field(min_length=1, max_length=100)


class ReasonIn(BaseModel):
    reason: str = Field(default="", max_length=160)


class MoveIn(BaseModel):
    table_id: str = Field(max_length=40)


class KotStatusIn(BaseModel):
    status: str = Field(pattern="^(preparing|ready|served)$")


class OrderBillIn(BaseModel):
    client_txn_id: str = Field(min_length=8, max_length=64)
    item_ids: List[str] = Field(default_factory=list, max_length=300)
    customer_id: Optional[str] = Field(default=None, max_length=40)
    payments: List[PaymentIn] = Field(default_factory=list, max_length=6)
    include_unsent: bool = False


@router.get("/businesses/{business_id}/tables")
def tables(business_id: str, request: Request) -> dict:
    return {"tables": _call(_restaurant(request).tables, business_id, _user(request))}


@router.post("/businesses/{business_id}/tables")
def add_table(business_id: str, body: TableIn, request: Request) -> dict:
    return _call(_restaurant(request).add_table, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/orders")
def open_orders(business_id: str, request: Request) -> dict:
    return {"orders": _call(_restaurant(request).open_orders, business_id, _user(request))}


@router.post("/businesses/{business_id}/orders")
def open_order(business_id: str, body: OrderIn, request: Request) -> dict:
    return _call(_restaurant(request).open_order, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/orders/{order_id}")
def order(business_id: str, order_id: str, request: Request) -> dict:
    return _call(_restaurant(request).order, business_id, _user(request), order_id)


@router.post("/businesses/{business_id}/orders/{order_id}/items")
def add_order_items(business_id: str, order_id: str, body: OrderItemsIn, request: Request) -> dict:
    return _call(_restaurant(request).add_items, business_id, _user(request), order_id,
                 [_dump(i) for i in body.items])


@router.post("/businesses/{business_id}/orders/{order_id}/items/{item_id}/remove")
def remove_order_item(business_id: str, order_id: str, item_id: str, body: ReasonIn, request: Request) -> dict:
    return _call(_restaurant(request).remove_item, business_id, _user(request), order_id, item_id, body.reason)


@router.post("/businesses/{business_id}/orders/{order_id}/kot")
def send_kot(business_id: str, order_id: str, request: Request) -> dict:
    return _call(_restaurant(request).send_kot, business_id, _user(request), order_id)


@router.post("/businesses/{business_id}/orders/{order_id}/move")
def move_order(business_id: str, order_id: str, body: MoveIn, request: Request) -> dict:
    return _call(_restaurant(request).move, business_id, _user(request), order_id, body.table_id)


@router.post("/businesses/{business_id}/orders/{order_id}/bill")
def bill_order(business_id: str, order_id: str, body: OrderBillIn, request: Request) -> dict:
    return _call(_restaurant(request).bill, business_id, _user(request), order_id, body.model_dump())


@router.post("/businesses/{business_id}/orders/{order_id}/void")
def void_order(business_id: str, order_id: str, body: ReasonIn, request: Request) -> dict:
    return _call(_restaurant(request).void_order, business_id, _user(request), order_id, body.reason)


@router.get("/businesses/{business_id}/kitchen")
def kitchen(business_id: str, request: Request) -> dict:
    return {"kots": _call(_restaurant(request).kitchen, business_id, _user(request))}


@router.post("/businesses/{business_id}/kitchen/{kot_id}")
def kot_status(business_id: str, kot_id: str, body: KotStatusIn, request: Request) -> dict:
    return _call(_restaurant(request).set_kot_status, business_id, _user(request), kot_id, body.status)


# ------------------------------------------------------------ stock batches / expiry
@router.get("/businesses/{business_id}/stock/{product_id}/batches")
def batches(business_id: str, product_id: str, request: Request) -> dict:
    return {"batches": _call(_store(request).batches, business_id, _user(request), product_id)}


@router.get("/businesses/{business_id}/reports/expiry")
def expiry_report(business_id: str, request: Request, days: int = 30) -> dict:
    return _call(_store(request).expiry_report, business_id, _user(request), days)


# ------------------------------------------------------------ Business CRM (pos_crm.py)
def _crm(request: Request):
    from app.services.pos_crm import PosCrm

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_crm", None)
    if existing is None or existing.store is not store:
        existing = PosCrm(store)
        try:
            container.pos_crm = existing
        except Exception:
            pass
    return existing


class LeadIn(BaseModel):
    kind: str = Field(default="lead", pattern="^(lead|enquiry)$")
    name: str = Field(default="", max_length=80)
    phone: str = Field(default="", max_length=20)
    customer_id: Optional[str] = Field(default=None, max_length=40)
    source: str = Field(default="walk_in", max_length=20)
    source_ref: str = Field(default="", max_length=80)
    need: str = Field(default="", max_length=500)
    value_paise: int = Field(default=0, ge=0)
    assigned_to: Optional[str] = Field(default=None, max_length=20)
    followup_at: Optional[str] = Field(default=None, max_length=25)
    followup_note: Optional[str] = Field(default=None, max_length=240)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class LeadPatch(BaseModel):
    version: Optional[int] = None
    name: Optional[str] = Field(default=None, max_length=80)
    phone: Optional[str] = Field(default=None, max_length=20)
    need: Optional[str] = Field(default=None, max_length=500)
    value_paise: Optional[int] = Field(default=None, ge=0)
    stage: Optional[str] = Field(default=None, max_length=20)
    lost_reason: Optional[str] = Field(default=None, max_length=200)
    won_invoice_id: Optional[str] = Field(default=None, max_length=40)
    assigned_to: Optional[str] = Field(default=None, max_length=20)
    customer_id: Optional[str] = Field(default=None, max_length=40)


class LeadCustomerIn(BaseModel):
    name: Optional[str] = Field(default=None, max_length=80)
    phone: Optional[str] = Field(default=None, max_length=20)
    address: str = Field(default="", max_length=240)
    gstin: Optional[str] = Field(default=None, max_length=15)
    state_code: Optional[str] = Field(default=None, max_length=2)


class ActivityIn(BaseModel):
    kind: str = Field(default="note", max_length=20)
    text: str = Field(min_length=1, max_length=500)
    lead_id: Optional[str] = Field(default=None, max_length=40)
    customer_id: Optional[str] = Field(default=None, max_length=40)
    complaint_id: Optional[str] = Field(default=None, max_length=40)


class FollowupIn(BaseModel):
    due_at: str = Field(min_length=10, max_length=25)
    note: str = Field(min_length=1, max_length=240)
    lead_id: Optional[str] = Field(default=None, max_length=40)
    customer_id: Optional[str] = Field(default=None, max_length=40)
    complaint_id: Optional[str] = Field(default=None, max_length=40)
    assigned_to: Optional[str] = Field(default=None, max_length=20)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class FollowupCloseIn(BaseModel):
    status: str = Field(default="done", pattern="^(done|skipped)$")
    outcome: str = Field(default="", max_length=240)
    next_at: Optional[str] = Field(default=None, max_length=25)
    next_note: Optional[str] = Field(default=None, max_length=240)


class QuoteIn(BaseModel):
    lead_id: Optional[str] = Field(default=None, max_length=40)
    customer_id: Optional[str] = Field(default=None, max_length=40)
    status: Optional[str] = Field(default=None, max_length=20)
    estimate_paise: Optional[int] = Field(default=None, ge=0)
    valid_until: Optional[str] = Field(default=None, max_length=10)
    invoice_id: Optional[str] = Field(default=None, max_length=40)


class ComplaintIn(BaseModel):
    subject: str = Field(min_length=1, max_length=120)
    detail: str = Field(default="", max_length=1000)
    customer_id: Optional[str] = Field(default=None, max_length=40)
    name: str = Field(default="", max_length=80)
    phone: str = Field(default="", max_length=20)
    invoice_id: Optional[str] = Field(default=None, max_length=40)
    priority: str = Field(default="normal", pattern="^(low|normal|high|urgent)$")
    assigned_to: Optional[str] = Field(default=None, max_length=20)
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


class ComplaintPatch(BaseModel):
    status: Optional[str] = Field(default=None, max_length=20)
    resolution: Optional[str] = Field(default=None, max_length=500)
    priority: Optional[str] = Field(default=None, max_length=10)
    assigned_to: Optional[str] = Field(default=None, max_length=20)


def _set(model: BaseModel) -> Dict[str, Any]:
    """Only the fields the caller actually sent (a PATCH never blanks the rest)."""
    return model.model_dump(exclude_unset=True)


@router.get("/businesses/{business_id}/crm/pipeline")
def crm_pipeline(business_id: str, request: Request, mine: bool = False) -> dict:
    return _call(_crm(request).pipeline, business_id, _user(request), mine=mine)


@router.get("/businesses/{business_id}/crm/staff")
def crm_staff(business_id: str, request: Request) -> dict:
    return {"staff": _call(_crm(request).staff, business_id, _user(request))}


@router.get("/businesses/{business_id}/crm/leads")
def crm_leads(business_id: str, request: Request, stage: str = "", kind: str = "", q: str = "", mine: bool = False,
              customer_id: str = "") -> dict:
    return {"leads": _call(_crm(request).leads, business_id, _user(request), stage=stage, kind=kind, q=q, mine=mine,
                           customer_id=customer_id)}


@router.post("/businesses/{business_id}/crm/leads")
def crm_add_lead(business_id: str, body: LeadIn, request: Request) -> dict:
    return _call(_crm(request).add_lead, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/crm/leads/{lead_id}")
def crm_lead(business_id: str, lead_id: str, request: Request) -> dict:
    return _call(_crm(request).lead, business_id, _user(request), lead_id)


@router.patch("/businesses/{business_id}/crm/leads/{lead_id}")
def crm_update_lead(business_id: str, lead_id: str, body: LeadPatch, request: Request) -> dict:
    return _call(_crm(request).update_lead, business_id, _user(request), lead_id, _set(body))


@router.post("/businesses/{business_id}/crm/leads/{lead_id}/customer")
def crm_lead_to_customer(business_id: str, lead_id: str, body: LeadCustomerIn, request: Request) -> dict:
    return _call(_crm(request).lead_to_customer, business_id, _user(request), lead_id, _dump(body))


@router.post("/businesses/{business_id}/crm/activity")
def crm_activity(business_id: str, body: ActivityIn, request: Request) -> dict:
    return _call(_crm(request).add_activity, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/crm/followups")
def crm_followups(business_id: str, request: Request, when: str = "due", mine: bool = False) -> dict:
    return {"followups": _call(_crm(request).followups, business_id, _user(request), when=when, mine=mine)}


@router.post("/businesses/{business_id}/crm/followups")
def crm_add_followup(business_id: str, body: FollowupIn, request: Request) -> dict:
    return _call(_crm(request).add_followup, business_id, _user(request), _dump(body))


@router.post("/businesses/{business_id}/crm/followups/{followup_id}/close")
def crm_close_followup(business_id: str, followup_id: str, body: FollowupCloseIn, request: Request) -> dict:
    return _call(_crm(request).close_followup, business_id, _user(request), followup_id, _dump(body))


@router.get("/businesses/{business_id}/crm/quotations")
def crm_quotations(business_id: str, request: Request) -> dict:
    return {"quotations": _call(_crm(request).quotations, business_id, _user(request))}


@router.put("/businesses/{business_id}/crm/quotations/{draft_id}")
def crm_quote(business_id: str, draft_id: str, body: QuoteIn, request: Request) -> dict:
    return _call(_crm(request).link_quote, business_id, _user(request), draft_id, _set(body))


@router.get("/businesses/{business_id}/crm/complaints")
def crm_complaints(business_id: str, request: Request, status: str = "", customer_id: str = "") -> dict:
    return {"complaints": _call(_crm(request).complaints, business_id, _user(request), status=status,
                                customer_id=customer_id)}


@router.post("/businesses/{business_id}/crm/complaints")
def crm_add_complaint(business_id: str, body: ComplaintIn, request: Request) -> dict:
    return _call(_crm(request).add_complaint, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/crm/complaints/{complaint_id}")
def crm_complaint(business_id: str, complaint_id: str, request: Request) -> dict:
    return _call(_crm(request).complaint, business_id, _user(request), complaint_id)


@router.patch("/businesses/{business_id}/crm/complaints/{complaint_id}")
def crm_update_complaint(business_id: str, complaint_id: str, body: ComplaintPatch, request: Request) -> dict:
    return _call(_crm(request).update_complaint, business_id, _user(request), complaint_id, _set(body))


@router.get("/businesses/{business_id}/crm/customers/{customer_id}/history")
def crm_customer_history(business_id: str, customer_id: str, request: Request) -> dict:
    return _call(_crm(request).customer_history, business_id, _user(request), customer_id)


@router.get("/businesses/{business_id}/crm/report")
def crm_report(business_id: str, request: Request, date_from: str, date_to: str) -> dict:
    return _call(_crm(request).report, business_id, _user(request), date_from, date_to)


# ------------------------------------------------------------ Role-based AI agents (pos_agents.py)
def _agents(request: Request):
    from app.services.pos_agents import PosAgents

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_agents", None)
    if existing is None or existing.store is not store:
        existing = PosAgents(store, _crm(request))
        try:
            container.pos_agents = existing
        except Exception:
            pass
    return existing


class AgentAskIn(BaseModel):
    question: str = Field(default="", max_length=600)
    locale: str = Field(default="en", max_length=10)
    use_ai: bool = True


class AgentActionIn(BaseModel):
    action: str = Field(min_length=1, max_length=40)
    params: Dict[str, Any] = Field(default_factory=dict)


class AgentSettingsIn(BaseModel):
    agents_off: Optional[List[str]] = Field(default=None, max_length=12)
    approvers: Optional[str] = Field(default=None, max_length=20)


class AgentDecisionIn(BaseModel):
    approve: bool
    note: str = Field(default="", max_length=200)


def _phraser(request: Request, locale: str):
    """The model may only re-word the facts. AI Credits are reserved first (only when charging is ON) and
    given back when the model gives nothing; no model / no credits -> the rule-based answer stays."""
    from app.api.routes.in_app_assistant import _release_credits, _reserve_credits

    service = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    if service is None or not hasattr(service, "write_text"):
        return None, None
    metered = _reserve_credits(request, locale)
    if metered and metered.get("blocked"):
        return None, metered

    def phrase(prompt: str) -> str:
        text = service.write_text(prompt, max_tokens=350) or ""
        if not text.strip() and metered:
            _release_credits(request, metered)
        return text

    return phrase, metered


@router.get("/businesses/{business_id}/agents")
def agents(business_id: str, request: Request) -> dict:
    return {"agents": _call(_agents(request).agents, business_id, _user(request))}


@router.post("/businesses/{business_id}/agents/{agent}/ask")
def agent_ask(business_id: str, agent: str, body: AgentAskIn, request: Request) -> dict:
    user = _user(request, "pos_agent", 60)
    te = body.locale.lower().startswith("te")
    service = _agents(request)
    _call(service._agent, business_id, user, agent)  # role check BEFORE any AI credit is reserved
    phrase, metered = _phraser(request, body.locale) if body.use_ai and body.question.strip() else (None, None)
    out = _call(service.ask, business_id, user, agent, body.question, te=te, phrase=phrase)
    if metered:
        out["credits"] = metered.get("credits")
    return out


AGENT_WAIT_TEXT = {
    "te": ("మీ OK కోసం ఒక పని ఆగింది", "{agent} అడిగింది: {summary}"),
    "en": ("One job is waiting for your OK", "{agent} asked: {summary}"),
}


def _tell_approvers(request: Request, service: Any, business_id: str, proposer: str, out: dict) -> None:
    """Owner 2026-11-28: when an agent proposes something sensitive, the people who may say yes get ONE push.
    Best effort -- a push that fails never fails the proposal. No numbers, no customer names (the summary is the
    action's own words); the route opens the OK inbox."""
    if out.get("status") != "PENDING_APPROVAL":
        return
    try:
        from app.services.push_service import push_service

        push = push_service(request.app.state.container)
        title, body = AGENT_WAIT_TEXT["te"]
        name = AGENTS_NAMES.get(str(out.get("agent")), "AI")
        text = body.format(agent=name, summary=str(out.get("summary") or "")[:120])
        for user_id in service.approvers(business_id, exclude=proposer):
            push.notify_async(user_id, title=title, body=text, route=f"/pos/{business_id}/agents/inbox",
                              event_key=f"agent_wait:{out.get('id')}:{user_id}")
    except Exception:
        return


AGENTS_NAMES = {"owner": "ఓనర్ ఏజెంట్", "sales": "సేల్స్ ఏజెంట్", "support": "సపోర్ట్ ఏజెంట్", "finance": "డబ్బు లెక్కల ఏజెంట్",
                "inventory": "స్టాక్ ఏజెంట్", "hr": "సిబ్బంది ఏజెంట్", "tax": "GST ఏజెంట్"}


@router.post("/businesses/{business_id}/agents/{agent}/actions")
def agent_propose(business_id: str, agent: str, body: AgentActionIn, request: Request) -> dict:
    user = _user(request)
    service = _agents(request)
    out = _call(service.propose, business_id, user, agent, body.action, body.params)
    _tell_approvers(request, service, business_id, user, out)
    return out


@router.get("/businesses/{business_id}/agent-team")
def agent_team(business_id: str, request: Request) -> dict:
    """The team map in one read: agents my role may use, how many proposals wait, the latest few, the settings."""
    return _call(_agents(request).team, business_id, _user(request))


@router.get("/businesses/{business_id}/agent-settings")
def agent_settings(business_id: str, request: Request) -> dict:
    return _call(_agents(request).settings, business_id, _user(request))


@router.put("/businesses/{business_id}/agent-settings")
def agent_settings_set(business_id: str, body: AgentSettingsIn, request: Request) -> dict:
    return _call(_agents(request).set_settings, business_id, _user(request), body.agents_off, body.approvers)


@router.get("/businesses/{business_id}/agent-actions")
def agent_actions(business_id: str, request: Request, status: str = "") -> dict:
    return {"actions": _call(_agents(request).actions, business_id, _user(request), status=status)}


@router.post("/businesses/{business_id}/agent-actions/{action_id}/decision")
def agent_decide(business_id: str, action_id: str, body: AgentDecisionIn, request: Request) -> dict:
    return _call(_agents(request).decide, business_id, _user(request), action_id, body.approve, body.note)


@router.post("/me/agents/buyer/ask")
def buyer_agent_ask(body: AgentAskIn, request: Request) -> dict:
    """The personal buyer agent: the caller's own records only; it never pays or approves for them."""
    from app.services.pos_agents import buyer_answer, buyer_facts

    user = _user(request, "pos_agent", 60)
    facts = buyer_facts(_store(request), user)
    lines = buyer_answer(facts, body.locale.lower().startswith("te"))
    return {"agent": "buyer", "answer": "\n".join(lines), "answer_source": "rules", "facts": facts,
            "basis": "Only your own records in ASKODOX."}


# ------------------------------------------------------------ suppliers / purchases
def _purchases(request: Request):
    from app.services.pos_purchases import PosPurchases

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_purchases", None)
    if existing is None or existing.store is not store:
        existing = PosPurchases(store)
        try:
            container.pos_purchases = existing
        except Exception:
            pass
    return existing


class SupplierIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    phone: str = Field(default="", max_length=20)
    gstin: Optional[str] = Field(default=None, max_length=15)
    address: str = Field(default="", max_length=240)
    state_code: Optional[str] = Field(default=None, max_length=2)
    client_txn_id: Optional[str] = Field(default=None, max_length=64)


class PurchaseLineIn(BaseModel):
    product_id: str = Field(max_length=40)
    qty_milli: int = Field(gt=0, le=10_000_000_000)
    cost_paise: int = Field(ge=0)
    rate_bp: Optional[int] = Field(default=None, ge=0)
    cess_bp: int = Field(default=0, ge=0, le=30000)
    discount_paise: int = Field(default=0, ge=0)
    batch_no: Optional[str] = Field(default=None, max_length=40)
    expiry_date: Optional[str] = Field(default=None, max_length=10)
    pack: Optional[str] = Field(default=None, max_length=20)
    serials: Optional[List[str]] = Field(default=None, max_length=500)


class PurchaseIn(BaseModel):
    client_txn_id: str = Field(min_length=8, max_length=64)
    supplier_id: str = Field(max_length=40)
    supplier_bill_no: str = Field(min_length=1, max_length=40)
    bill_date: Optional[str] = Field(default=None, max_length=10)
    lines: List[PurchaseLineIn] = Field(min_length=1, max_length=300)
    supplier_total_paise: Optional[int] = Field(default=None, ge=0)
    notes: str = Field(default="", max_length=240)


class SupplierPayIn(BaseModel):
    client_txn_id: str = Field(min_length=8, max_length=64)
    method: str = Field(max_length=20)
    amount_paise: int = Field(gt=0)
    reference: str = Field(default="", max_length=60)


@router.get("/businesses/{business_id}/suppliers")
def suppliers(business_id: str, request: Request) -> dict:
    return {"suppliers": _call(_purchases(request).suppliers, business_id, _user(request))}


@router.post("/businesses/{business_id}/suppliers")
def add_supplier(business_id: str, body: SupplierIn, request: Request) -> dict:
    return _call(_purchases(request).add_supplier, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/suppliers/{supplier_id}")
def supplier(business_id: str, supplier_id: str, request: Request) -> dict:
    return _call(_purchases(request).supplier, business_id, _user(request), supplier_id)


@router.post("/businesses/{business_id}/suppliers/{supplier_id}/payments")
def pay_supplier(business_id: str, supplier_id: str, body: SupplierPayIn, request: Request) -> dict:
    return _call(_purchases(request).pay_supplier, business_id, _user(request), supplier_id, _dump(body))


@router.get("/businesses/{business_id}/suppliers/{supplier_id}/statement")
def supplier_statement(business_id: str, supplier_id: str, month: str, request: Request) -> dict:
    return _call(_purchases(request).supplier_statement, business_id, _user(request), supplier_id, month)


@router.get("/businesses/{business_id}/purchases")
def purchases(business_id: str, request: Request, supplier_id: str = "") -> dict:
    return {"purchases": _call(_purchases(request).purchases, business_id, _user(request), supplier_id)}


@router.post("/businesses/{business_id}/purchases")
def record_purchase(business_id: str, body: PurchaseIn, request: Request) -> dict:
    data = body.model_dump()
    data["lines"] = [{k: v for k, v in line.items() if v is not None} for line in data["lines"]]
    out = _call(_purchases(request).record_purchase, business_id, _user(request), data)
    _online_sync(request, business_id, [line.get("product_id") for line in data["lines"]])
    return out


class BillPhotoIn(BaseModel):
    images: List[Dict[str, Any]] = Field(default_factory=list, max_length=4)


class BillPhotoSaveIn(BaseModel):
    client_txn_id: str
    supplier_id: Optional[str] = None
    supplier: Dict[str, Any] = Field(default_factory=dict)
    supplier_bill_no: str = ""
    bill_date: Optional[str] = None
    supplier_total_paise: Optional[int] = None
    lines: List[Dict[str, Any]] = Field(default_factory=list, max_length=300)


def _bill_photo(request: Request):
    from app.services.pos_bill_photo import PosBillPhoto

    return PosBillPhoto(_store(request), _purchases(request))


@router.post("/businesses/{business_id}/purchases/photo")
def purchase_bill_photo(business_id: str, body: BillPhotoIn, request: Request) -> dict:
    """A photo of the supplier's bill -> supplier, bill number and every line as a PREVIEW (nothing is saved)."""
    import base64

    photos = []
    for entry in body.images:
        raw = str(entry.get("data") or "")
        if len(raw) > 6_000_000:
            raise HTTPException(status_code=413, detail="Photo too large. Use a smaller picture.")
        try:
            data = base64.b64decode(raw, validate=False)
        except Exception:
            raise HTTPException(status_code=400, detail="Photo could not be read.")
        mime = str(entry.get("mime") or "image/jpeg").lower()
        if mime not in ("image/jpeg", "image/png", "image/webp"):
            raise HTTPException(status_code=400, detail="Send a JPEG or PNG photo.")
        photos.append((data, mime))
    container = getattr(request.app.state, "container", None)
    service = getattr(container, "universal_image_service", None)
    from app.api.routes.shop_plans import plan_use

    user = _user(request, "bill-photo", 20)
    with plan_use(request, business_id, user, "photo") as use:
        out = _call(_bill_photo(request).preview, business_id, user, photos, service)
        if not out.get("lines"):
            use.empty()
    _bill_reads(request, "keep_bill_read", user, business_id, out)
    return out


def _bill_reads(request: Request, do: str, *args: Any, **more: Any) -> None:
    """The read bill waits for "save it" in the chat (owner 2026-12-25); never stops the page or card."""
    from app.api.routes.in_app_assistant import shop_talk_on, shop_talk_store

    try:
        if shop_talk_on(request, args[0]):
            getattr(shop_talk_store(request), do)(*args, **more)
    except Exception:
        logging.getLogger(__name__).exception("bill reads: %s failed", do)


class CombosIn(BaseModel):
    combos: List[Dict[str, Any]] = Field(default_factory=list, max_length=30)


@router.get("/businesses/{business_id}/combos")
def get_combos(business_id: str, request: Request) -> dict:
    return {"combos": _call(_store(request).combos, business_id, _user(request))}


@router.put("/businesses/{business_id}/combos")
def put_combos(business_id: str, body: CombosIn, request: Request) -> dict:
    """Combo offers: 2-6 of the shop's own items for one price (applied by the bill as line discounts)."""
    return {"combos": _call(_store(request).set_combos, business_id, _user(request), body.combos)}


@router.post("/businesses/{business_id}/products/photo")
def product_photo(business_id: str, body: BillPhotoIn, request: Request) -> dict:
    """A photo of one packet -> name, MRP, expiry, barcode for the new-item form (nothing is saved)."""
    import base64

    from app.services import pos_bill_photo

    user = _user(request, "product-photo", 40)
    store = _store(request)
    with store._connect() as conn:  # who may add the item: the reader is paid for (404 for anyone else)
        _call(store._require, conn, business_id, user, "products")
    photos = []
    for entry in body.images[:2]:
        raw = str(entry.get("data") or "")
        if len(raw) > 6_000_000:
            raise HTTPException(status_code=413, detail="Photo too large. Use a smaller picture.")
        try:
            data = base64.b64decode(raw, validate=False)
        except Exception:
            raise HTTPException(status_code=400, detail="Photo could not be read.")
        mime = str(entry.get("mime") or "image/jpeg").lower()
        if mime not in ("image/jpeg", "image/png", "image/webp"):
            raise HTTPException(status_code=400, detail="Send a JPEG or PNG photo.")
        photos.append((data, mime))
    container = getattr(request.app.state, "container", None)
    from app.api.routes.shop_plans import plan_use

    with plan_use(request, business_id, user, "photo") as use:
        out = pos_bill_photo.read_product(getattr(container, "universal_image_service", None), photos)
        if not out or not any(out.values()):
            use.empty()
    return out


@router.post("/businesses/{business_id}/purchases/from-photo")
def purchase_from_photo(business_id: str, body: BillPhotoSaveIn, request: Request) -> dict:
    """The confirmed bill: missing supplier / items are created, then the SAME purchase record as a typed bill."""
    out = _call(_bill_photo(request).save, business_id, _user(request), body.model_dump())
    _bill_reads(request, "bill_entered", _user(request), business=business_id)
    _online_sync(request, business_id, out.get("product_ids") or [])
    return out


@router.get("/businesses/{business_id}/purchases/{purchase_id}")
def purchase(business_id: str, purchase_id: str, request: Request) -> dict:
    return _call(_purchases(request).purchase, business_id, _user(request), purchase_id)


@router.post("/businesses/{business_id}/purchases/{purchase_id}/cancel")
def cancel_purchase(business_id: str, purchase_id: str, body: CancelIn, request: Request) -> dict:
    out = _call(_purchases(request).cancel_purchase, business_id, _user(request), purchase_id, body.reason)
    _online_sync(request, business_id, None)
    return out


@router.get("/businesses/{business_id}/reports/valuation")
def valuation(business_id: str, request: Request) -> dict:
    return _call(_purchases(request).valuation, business_id, _user(request))


@router.get("/businesses/{business_id}/reports/input-tax")
def input_tax(business_id: str, date_from: str, date_to: str, request: Request) -> dict:
    return _call(_purchases(request).input_tax, business_id, _user(request), date_from, date_to)


# ------------------------------------------------------------ packs / serials / purchase orders
class PackIn(BaseModel):
    name: str = Field(min_length=1, max_length=20)
    factor_milli: Optional[int] = Field(default=None, gt=0)
    price_paise: Optional[int] = Field(default=None, ge=0)
    barcode: str = Field(default="", max_length=64)
    remove: bool = False


@router.put("/businesses/{business_id}/products/{product_id}/packs")
def set_pack(business_id: str, product_id: str, body: PackIn, request: Request) -> dict:
    return _call(_store(request).set_pack, business_id, _user(request), product_id, body.model_dump())


@router.get("/businesses/{business_id}/products/{product_id}/serials")
def serials_in_stock(business_id: str, product_id: str, request: Request) -> dict:
    return {"serials": _call(_store(request).serials_in_stock, business_id, _user(request), product_id)}


@router.get("/businesses/{business_id}/serials/{serial}")
def serial_lookup(business_id: str, serial: str, request: Request) -> dict:
    return _call(_store(request).serial_lookup, business_id, _user(request), serial)


class PoLineIn(BaseModel):
    product_id: str = Field(max_length=40)
    qty_milli: int = Field(gt=0, le=10_000_000_000)
    pack: Optional[str] = Field(default=None, max_length=20)
    cost_paise: Optional[int] = Field(default=None, ge=0)


class PoIn(BaseModel):
    supplier_id: str = Field(max_length=40)
    lines: List[PoLineIn] = Field(min_length=1, max_length=200)
    expected_date: Optional[str] = Field(default=None, max_length=10)
    notes: str = Field(default="", max_length=240)


class PoStatusIn(BaseModel):
    status: str = Field(pattern="^(sent|cancelled)$")


class PoReceiveLineIn(BaseModel):
    line_no: int = Field(ge=1)
    qty_milli: int = Field(gt=0)
    cost_paise: Optional[int] = Field(default=None, ge=0)
    rate_bp: Optional[int] = Field(default=None, ge=0)
    batch_no: Optional[str] = Field(default=None, max_length=40)
    expiry_date: Optional[str] = Field(default=None, max_length=10)
    serials: Optional[List[str]] = Field(default=None, max_length=500)


class PoReceiveIn(BaseModel):
    client_txn_id: str = Field(min_length=8, max_length=64)
    supplier_bill_no: str = Field(min_length=1, max_length=40)
    bill_date: Optional[str] = Field(default=None, max_length=10)
    lines: List[PoReceiveLineIn] = Field(min_length=1, max_length=200)
    supplier_total_paise: Optional[int] = Field(default=None, ge=0)


@router.get("/businesses/{business_id}/purchase-orders")
def purchase_orders(business_id: str, request: Request, status: str = "") -> dict:
    return {"orders": _call(_purchases(request).pos_list, business_id, _user(request), status)}


@router.post("/businesses/{business_id}/purchase-orders")
def create_po(business_id: str, body: PoIn, request: Request) -> dict:
    data = body.model_dump()
    data["lines"] = [{k: v for k, v in l.items() if v is not None} for l in data["lines"]]
    return _call(_purchases(request).create_po, business_id, _user(request), data)


@router.get("/businesses/{business_id}/purchase-orders/{po_id}")
def purchase_order(business_id: str, po_id: str, request: Request) -> dict:
    return _call(_purchases(request).po, business_id, _user(request), po_id)


@router.post("/businesses/{business_id}/purchase-orders/{po_id}/status")
def po_status(business_id: str, po_id: str, body: PoStatusIn, request: Request) -> dict:
    return _call(_purchases(request).set_po_status, business_id, _user(request), po_id, body.status)


@router.post("/businesses/{business_id}/purchase-orders/{po_id}/receive")
def po_receive(business_id: str, po_id: str, body: PoReceiveIn, request: Request) -> dict:
    data = body.model_dump()
    data["lines"] = [{k: v for k, v in l.items() if v is not None} for l in data["lines"]]
    out = _call(_purchases(request).receive_po, business_id, _user(request), po_id, data)
    _online_sync(request, business_id, [line.get("product_id") for line in data["lines"]])
    return out


# ------------------------------------------------------------ shop advance (store credit)
def _advances(request: Request):
    from app.services.pos_advance import PosAdvances

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_advances", None)
    if existing is None or existing.store is not store:
        existing = PosAdvances(store)
        try:
            container.pos_advances = existing
        except Exception:
            pass
    return existing


class AdvanceSettingsIn(BaseModel):
    enabled: bool
    max_balance_paise: Optional[int] = Field(default=None, ge=1)
    accept_terms_version: Optional[str] = Field(default=None, max_length=20)


class AdvanceRequestIn(BaseModel):
    amount_paise: int = Field(ge=1)
    method: Optional[str] = Field(default=None, max_length=20)
    reference: Optional[str] = Field(default=None, max_length=60)
    note: Optional[str] = Field(default=None, max_length=160)
    client_txn_id: str = Field(min_length=8, max_length=64)


class AdvanceDecisionIn(BaseModel):
    approve: bool
    accept_terms_version: Optional[str] = Field(default=None, max_length=20)


@router.get("/businesses/{business_id}/advance/settings")
def advance_settings(business_id: str, request: Request) -> dict:
    return _call(_advances(request).settings, business_id, _user(request))


@router.put("/businesses/{business_id}/advance/settings")
def update_advance_settings(business_id: str, body: AdvanceSettingsIn, request: Request) -> dict:
    return _call(_advances(request).update_settings, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/customers/{customer_id}/advance")
def customer_advance(business_id: str, customer_id: str, request: Request) -> dict:
    return _call(_advances(request).customer_view, business_id, _user(request), customer_id)


@router.post("/businesses/{business_id}/customers/{customer_id}/advance/{kind}")
def request_advance(business_id: str, customer_id: str, kind: str, body: AdvanceRequestIn, request: Request) -> dict:
    """kind = deposit | redeem | refund. Nothing counts until the customer approves in their own app."""
    return _call(_advances(request).request, business_id, _user(request), customer_id, kind, _dump(body))


@router.post("/businesses/{business_id}/advance/{entry_id}/withdraw")
def withdraw_advance(business_id: str, entry_id: str, request: Request) -> dict:
    return _call(_advances(request).withdraw, business_id, _user(request), entry_id)


@router.get("/me/advances")
def my_advances(request: Request) -> dict:
    """The signed-in customer's shop advances: balances, requests waiting for them, history, terms."""
    return _call(_advances(request).mine, _user(request))


@router.post("/me/advances/{entry_id}/decision")
def decide_advance(entry_id: str, body: AdvanceDecisionIn, request: Request) -> dict:
    return _call(_advances(request).decide, _user(request), entry_id, body.approve, body.accept_terms_version)


# ------------------------------------------------------------ online (POS only / Online / Both)
def _online(request: Request):
    from app.services.pos_online import PosOnline

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_online", None)
    if existing is None or existing.store is not store:
        def screen(seller: str, fields: Dict[str, Any]) -> Dict[str, Any]:
            from app.api.routes.platform import platform
            from app.services import listing_quality, platform_settings

            pf = platform(container)
            return listing_quality.check(store.db_path, seller, fields,
                                         prohibited=listing_quality.prohibited_terms(pf.repo),
                                         max_per_hour=int(platform_settings.get("listings.max_per_hour")),
                                         cross_seller_limit=int(platform_settings.get("listings.cross_seller_limit")))

        def queue_review(listing_id: int, seller: str, subject: str, reasons: List[str]) -> None:
            from app.api.routes.platform import platform, user_ref

            platform(container).resources.create(
                "listing_reviews", {"product_id": int(listing_id), "seller_ref": user_ref(seller),
                                    "subject": subject[:300], "reasons": reasons}, actor="pos_online")

        existing = PosOnline(store, screen=screen, queue_review=queue_review)
        try:
            container.pos_online = existing
        except Exception:
            pass
    return existing


def _online_sync(request: Request, business_id: str, product_ids) -> None:
    """Best effort: a listing sync problem never fails the sale / edit that caused it."""
    try:
        ids = None if product_ids is None else [str(i) for i in product_ids if i]
        if ids == []:
            return
        _online(request).sync(business_id, ids)
    except Exception:  # pragma: no cover - logged by the platform, never surfaced as a POS failure
        pass


class OnlineChannelIn(BaseModel):
    channel: Optional[str] = Field(default=None, pattern="^(pos|online|both)$")


@router.get("/businesses/{business_id}/online")
def online_status(business_id: str, request: Request) -> dict:
    return _call(_online(request).status, business_id, _user(request))


@router.put("/businesses/{business_id}/online")
def online_default(business_id: str, body: OnlineChannelIn, request: Request) -> dict:
    """Shop default: pos (counter only) / online (ASKODOX only) / both."""
    return _call(_online(request).set_default, business_id, _user(request), body.channel or "pos", False)


@router.put("/businesses/{business_id}/products/{product_id}/online")
def online_channel(business_id: str, product_id: str, body: OnlineChannelIn, request: Request) -> dict:
    """One item: pos / online / both, or null to follow the shop default."""
    return _call(_online(request).set_channel, business_id, _user(request), product_id, body.channel)


# ------------------------------------------------------------ ready-made catalogue + item details
def _catalogue(request: Request):
    from app.services.pos_catalogue import PosCatalogue

    return PosCatalogue(_store(request))


class CatalogueTemplateIn(BaseModel):
    template_key: Optional[str] = Field(default=None, max_length=40)


class AttributesIn(BaseModel):
    values: Dict[str, Any] = Field(default_factory=dict)


class OnlinePriceIn(BaseModel):
    online_price_paise: Optional[int] = Field(default=None, ge=1)


class CatalogueImportLine(BaseModel):
    item_key: str = Field(min_length=1, max_length=80)
    size: Optional[str] = Field(default=None, max_length=40)
    price_paise: Optional[int] = Field(default=None, ge=1)
    rate_bp: Optional[int] = Field(default=None, ge=0)
    track_stock: bool = False


class CatalogueImportIn(BaseModel):
    items: List[CatalogueImportLine] = Field(min_length=1, max_length=200)


@router.get("/businesses/{business_id}/catalogue")
def shop_catalogue(business_id: str, request: Request) -> dict:
    """The shop's ready-made catalogue: details to fill (attributes) + generic items to pick (no prices)."""
    return _call(_catalogue(request).catalogue, business_id, _user(request))


@router.put("/businesses/{business_id}/catalogue")
def set_shop_catalogue(business_id: str, body: CatalogueTemplateIn, request: Request) -> dict:
    return _call(_catalogue(request).set_template, business_id, _user(request), body.template_key)


@router.post("/businesses/{business_id}/catalogue/import")
def import_catalogue(business_id: str, body: CatalogueImportIn, request: Request) -> dict:
    out = _call(_catalogue(request).import_items, business_id, _user(request),
                {"items": [line.model_dump() for line in body.items]})
    _online_sync(request, business_id, [a["id"] for a in out["added"]])
    return out


@router.put("/businesses/{business_id}/products/{product_id}/attributes")
def set_product_attributes(business_id: str, product_id: str, body: AttributesIn, request: Request) -> dict:
    out = _call(_catalogue(request).set_attributes, business_id, _user(request), product_id, body.values)
    _online_sync(request, business_id, [product_id])
    return out


@router.put("/businesses/{business_id}/products/{product_id}/online-price")
def set_online_price(business_id: str, product_id: str, body: OnlinePriceIn, request: Request) -> dict:
    """Online price (ASKODOX listing) = this, or null = the same as the shop price."""
    out = _call(_catalogue(request).set_online_price, business_id, _user(request), product_id, body.online_price_paise)
    _online_sync(request, business_id, [product_id])
    return out


class TierIn(BaseModel):
    min_qty_milli: int = Field(ge=1)
    price_paise: int = Field(ge=1)


class PricingIn(BaseModel):
    tiers: List[TierIn] = Field(default_factory=list, max_length=12)
    min_qty_milli: Optional[int] = Field(default=None, ge=0)


class PhotoIn(BaseModel):
    image_base64: str = Field(min_length=10, max_length=2_900_000)  # 2 MB; older phones send PNG


@router.put("/businesses/{business_id}/products/{product_id}/pricing")
def set_product_pricing(business_id: str, product_id: str, body: PricingIn, request: Request) -> dict:
    """Rates by quantity (per base unit) + the least a customer may buy; [] = one rate for any quantity."""
    return _call(_catalogue(request).set_pricing, business_id, _user(request), product_id,
                 {"tiers": [t.model_dump() for t in body.tiers], "min_qty_milli": body.min_qty_milli})


@router.put("/businesses/{business_id}/products/{product_id}/photo")
def set_product_photo(business_id: str, product_id: str, body: PhotoIn, request: Request) -> dict:
    import base64
    import binascii

    try:
        image = base64.b64decode(body.image_base64, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail={"code": "photo", "message": "The photo could not be read."})
    return _call(_catalogue(request).set_photo, business_id, _user(request), product_id, image)


def _desk_schema(request: Request) -> None:
    """The tables of an item's page are made with the front desk's."""
    from app.api.routes.pos_frontdesk import _desk

    _desk(request)


class NeatIn(BaseModel):
    image_base64: str = Field(min_length=10, max_length=2_900_000)
    wish: str = Field(default="", max_length=200)  # after "change": the owner's words about the light and the place


@router.post("/businesses/{business_id}/products/{product_id}/photo/neat")
def neat_product_photo(business_id: str, product_id: str, body: NeatIn, request: Request) -> dict:
    """The photo just taken -> the same thing in good light (photo_neat.py). Nothing is kept: the owner sees both and says yes.
    Counted like every picture of a person (image_studio.py); none left today or no picture AI = light by code, free."""
    import base64

    from app.api.routes import image_studio
    from app.api.routes.ai_credits import ai_credits
    from app.services import photo_neat, platform_settings, rate_limit
    from app.services.ai_credits import CreditsError

    user = _user(request)
    rate_limit.check(request, "photo_neat", limit=10)
    data = image_studio._decode([image_studio.ImageIn(data_base64=body.image_base64)])[0]
    store = _store(request)
    with store._connect() as conn:
        _call(store._require, conn, business_id, user, "products")
        row = conn.execute("SELECT p.name, b.template FROM pos_products p JOIN pos_businesses b ON b.id = p.business_id WHERE p.id = ?"
                           " AND p.business_id = ?", (product_id, business_id)).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail={"code": "product", "message": "Item not found."})
    container = request.app.state.container
    service = getattr(container, "openai_image_service", None)
    why, made, use_id, left = "", None, "", None
    cap = int(platform_settings.get("image_edit.daily_per_user"))
    if service is None or not getattr(service, "configured", False) or cap <= 0:
        why = "not_configured"
    else:
        credits = ai_credits(container)
        pricing = credits.settings()
        paid = bool(pricing["charging"]) and int(pricing["rates_paise"].get("image", 0)) > 0
        use_id, used = image_studio._start(container, user, "neat", 1, None if paid else cap)
        if not use_id:
            why = "daily_limit"
        else:
            ref = f"image:{use_id}"
            try:
                credits.reserve(user, "image", ref)
            except CreditsError as error:
                image_studio._finish(container, use_id, "refused", reason=error.code)
                why = "credits_low"
            else:
                try:
                    made, why = photo_neat.make(service, data[0], data[1], row["name"], row["template"] or "", body.wish)
                except Exception as error:  # noqa: BLE001 - the owner still gets the light put right
                    why = type(error).__name__
                if made is None:
                    credits.release(user, ref)
                image_studio._finish(container, use_id, "ok" if made else "failed", reason="" if made else why)
                left = None if paid else max(0, cap - used - (1 if made else 0))
    how = "ai" if made else "light"
    if made is None:
        made = photo_neat.light_only(data[0])
    print(f"ASKODOX PHOTO NEAT: how={how} why={why[:60]}", flush=True)
    if made is None:
        raise HTTPException(status_code=400, detail={"code": "photo", "message": "The photo could not be read."})
    from app.services import small_picture

    image, mime = small_picture.small(made[0], side=1000, quality=84)
    return {"image_base64": base64.b64encode(image).decode("ascii"), "mime": mime, "how": how, "why": why, "left": left}


class ItemPageIn(BaseModel):
    choices: Optional[List[Dict[str, Any]]] = Field(default=None, max_length=4)
    about: Optional[str] = Field(default=None, max_length=300)


@router.get("/businesses/{business_id}/products/{product_id}/page")
def item_page_setup(business_id: str, product_id: str, request: Request) -> dict:
    """What a buyer is asked on this item's page, and the ready questions of this kind of shop (item_page.py)."""
    from app.services import item_page

    _desk_schema(request)
    return _call(item_page.setup, _store(request), business_id, _user(request), product_id)


@router.put("/businesses/{business_id}/products/{product_id}/page")
def item_page_save(business_id: str, product_id: str, body: ItemPageIn, request: Request) -> dict:
    from app.services import item_page

    _desk_schema(request)
    return _call(item_page.save, _store(request), business_id, _user(request), product_id, body.choices, body.about)


@router.post("/businesses/{business_id}/products/{product_id}/photos")
def item_photo_add(business_id: str, product_id: str, body: PhotoIn, request: Request) -> dict:
    """One more photo of the item (its first one is PUT .../photo)."""
    import base64
    import binascii

    from app.services import item_page

    try:
        image = base64.b64decode(body.image_base64, validate=True)
    except (binascii.Error, ValueError):
        raise HTTPException(status_code=400, detail={"code": "photo", "message": "The photo could not be read."})
    _desk_schema(request)
    return _call(item_page.add_photo, _store(request), business_id, _user(request), product_id, image)


@router.delete("/businesses/{business_id}/products/{product_id}/photos/{photo_id}")
def item_photo_drop(business_id: str, product_id: str, photo_id: str, request: Request) -> dict:
    from app.services import item_page

    _desk_schema(request)
    return _call(item_page.drop_photo, _store(request), business_id, _user(request), product_id, photo_id)


@router.get("/businesses/{business_id}/products/{product_id}/photo")
def get_product_photo(business_id: str, product_id: str, request: Request) -> dict:
    """JSON (the app's API client speaks JSON): base64 image + its type. Counted apart: a page of 200 tiles used up the "too many
    questions" allowance the bills need (full audit 2026-12-28)."""
    import base64

    image, mime = _call(_catalogue(request).photo, business_id, _user(request, "photo", 600), product_id)
    return {"image_base64": base64.b64encode(image).decode("ascii"), "mime": mime}


# ------------------------------------------------------------ self-shopping (scan & go)
def _selfshop(request: Request):
    from app.services.pos_selfshop import PosSelfShop

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_selfshop", None)
    if existing is None or existing.store is not store:
        existing = PosSelfShop(store)
        try:
            container.pos_selfshop = existing
        except Exception:
            pass
    return existing


class SelfShopSettingsIn(BaseModel):
    enabled: bool
    minutes: int = Field(default=90, ge=15, le=240)


class SelfShopJoinIn(BaseModel):
    code: str = Field(min_length=1, max_length=40)


class SelfShopScanIn(BaseModel):
    barcode: str = Field(min_length=1, max_length=64)


class SelfShopQtyIn(BaseModel):
    product_id: str = Field(min_length=1, max_length=64)
    pack: str = Field(default="", max_length=30)
    qty_milli: int = Field(ge=0)


class SelfShopVerifyIn(BaseModel):
    barcodes: List[str] = Field(default_factory=list, max_length=200)


class SelfShopBillIn(BaseModel):
    payments: List[Dict[str, Any]] = Field(default_factory=list, max_length=10)
    customer_id: Optional[str] = Field(default=None, max_length=64)


@router.get("/businesses/{business_id}/selfshop")
def selfshop_settings(business_id: str, request: Request) -> dict:
    return _call(_selfshop(request).settings, business_id, _user(request))


@router.put("/businesses/{business_id}/selfshop")
def update_selfshop_settings(business_id: str, body: SelfShopSettingsIn, request: Request) -> dict:
    return _call(_selfshop(request).update_settings, business_id, _user(request), _dump(body))


@router.get("/businesses/{business_id}/selfshop/exit/{code}")
def selfshop_by_exit_code(business_id: str, code: str, request: Request) -> dict:
    return _call(_selfshop(request).by_exit_code, business_id, _user(request, "selfshop_exit", 60), code)


@router.get("/businesses/{business_id}/selfshop/sessions/{session_id}")
def selfshop_staff_view(business_id: str, session_id: str, request: Request) -> dict:
    return _call(_selfshop(request).staff_view, business_id, _user(request), session_id)


@router.put("/businesses/{business_id}/selfshop/sessions/{session_id}/items")
def selfshop_staff_qty(business_id: str, session_id: str, body: SelfShopQtyIn, request: Request) -> dict:
    return _call(_selfshop(request).set_qty, _user(request), session_id, body.product_id, body.pack, body.qty_milli,
                 staff_business=business_id)


@router.post("/businesses/{business_id}/selfshop/sessions/{session_id}/verify")
def selfshop_verify(business_id: str, session_id: str, body: SelfShopVerifyIn, request: Request) -> dict:
    return _call(_selfshop(request).verify, business_id, _user(request), session_id, body.barcodes)


@router.post("/businesses/{business_id}/selfshop/sessions/{session_id}/bill")
def selfshop_bill(business_id: str, session_id: str, body: SelfShopBillIn, request: Request) -> dict:
    return _call(_selfshop(request).bill, business_id, _user(request), session_id, _dump(body))


@router.post("/businesses/{business_id}/selfshop/sessions/{session_id}/cancel")
def selfshop_staff_cancel(business_id: str, session_id: str, request: Request) -> dict:
    return _call(_selfshop(request).staff_cancel, business_id, _user(request), session_id)


@router.post("/selfshop/join")
def selfshop_join(body: SelfShopJoinIn, request: Request) -> dict:
    # Few tries per minute: a 6-digit daily code must not be guessable by trying.
    return _call(_selfshop(request).join, _user(request, "selfshop_join", 10), body.code)


@router.get("/selfshop/mine")
def selfshop_mine(request: Request) -> dict:
    return _call(_selfshop(request).mine, _user(request))


@router.get("/selfshop/{session_id}")
def selfshop_view(session_id: str, request: Request) -> dict:
    return _call(_selfshop(request).view, _user(request), session_id)


@router.post("/selfshop/{session_id}/scan")
def selfshop_scan(session_id: str, body: SelfShopScanIn, request: Request) -> dict:
    return _call(_selfshop(request).scan, _user(request, "selfshop_scan", 120), session_id, body.barcode)


@router.put("/selfshop/{session_id}/items")
def selfshop_qty(session_id: str, body: SelfShopQtyIn, request: Request) -> dict:
    return _call(_selfshop(request).set_qty, _user(request), session_id, body.product_id, body.pack, body.qty_milli)


@router.post("/selfshop/{session_id}/checkout")
def selfshop_checkout(session_id: str, request: Request) -> dict:
    return _call(_selfshop(request).checkout, _user(request), session_id)


@router.post("/selfshop/{session_id}/reopen")
def selfshop_reopen(session_id: str, request: Request) -> dict:
    return _call(_selfshop(request).checkout, _user(request), session_id, True)


@router.post("/selfshop/{session_id}/cancel")
def selfshop_cancel(session_id: str, request: Request) -> dict:
    return _call(_selfshop(request).cancel, _user(request), session_id)


# ------------------------------------------------------------ payment voice alerts (soundbox on the phone)
def _payment_alerts(request: Request):
    from app.api.routes.command_center import feature_enabled
    from app.services.pos_payment_alerts import PosPaymentAlerts
    from app.services.push_service import push_service

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_payment_alerts", None)
    if existing is None or existing.store is not store:
        def notify(user_id: str, title: str, body: str, route: str, event_key: str, speak=None) -> None:
            push = push_service(container)
            if speak:
                # the phone's own service shows the ONE visible notification + speaks (no second FCM notification)
                # Owner 2026-11-19: a staff phone whose internet was off still hears it when the net comes back -- the
                # message waits 30 minutes (was 10). One event is spoken once however late (event id on the phone).
                push.send_data_async(user_id, data=speak, event_key=event_key, ttl_seconds=1800)
            else:
                push.notify_async(user_id, title=title, body=body, route=route, event_key=event_key)

        from app.api.routes.payment_methods import payment_methods

        existing = PosPaymentAlerts(store, notify=notify,
                                    feature_on=lambda: feature_enabled(container, "pos.payment_alerts"),
                                    methods=payment_methods(container))
        try:
            container.pos_payment_alerts = existing
        except Exception:
            pass
    return existing


class AlertSettingsIn(BaseModel):
    enabled: Optional[bool] = None
    language: Optional[str] = Field(default=None, pattern="^(te|hi|en|ta|kn|ml|bn|mr|gu|pa|or|ur)$")
    voice: Optional[str] = Field(default=None, pattern="^(female|male|female2|male2)$")
    say_name: Optional[bool] = None
    rate_pct: Optional[int] = Field(default=None, ge=50, le=200)
    volume_pct: Optional[int] = Field(default=None, ge=10, le=100)
    quiet_start: Optional[str] = Field(default=None, max_length=5)
    quiet_end: Optional[str] = Field(default=None, max_length=5)
    roles: Optional[List[str]] = Field(default=None, max_length=10)
    apps: Optional[Dict[str, str]] = None


class AlertDeviceIn(BaseModel):
    device_key: str = Field(min_length=8, max_length=80)
    label: str = Field(default="", max_length=60)
    listener_on: bool = False
    speaks_remote: bool = True
    alerts_on: bool = True


class PaymentEventIn(BaseModel):
    client_event_id: str = Field(min_length=8, max_length=120)
    source_app: str = Field(default="", max_length=120)
    amount_paise: Optional[int] = None
    reference: Optional[str] = Field(default=None, max_length=60)
    detected_at: Optional[str] = Field(default=None, max_length=40)
    device_id: Optional[str] = Field(default=None, max_length=40)
    spoken: Optional[str] = Field(default=None, max_length=20)
    reason: Optional[str] = Field(default=None, max_length=40)
    test: bool = False
    # Owner 2026-11-23: an EARLIER payment the owner moved from "My own" to the shop (its account is now ON for the
    # shop). Owner only; up to MOVED_MAX_AGE old; never spoken on any phone.
    moved: bool = False
    # Present only so a client claiming more than a notification is REFUSED (never trusted).
    verification: Optional[str] = Field(default=None, max_length=40)
    status: Optional[str] = Field(default=None, max_length=40)


class PaymentAckIn(BaseModel):
    device_id: str = Field(max_length=40)
    state: str = Field(max_length=20)
    # what the phone measured (volume %, audio route, ms played) -- diagnostics only, never shown to anyone
    detail: str = Field(default="", max_length=200)


@router.get("/businesses/{business_id}/payment-alerts/settings")
def payment_alert_settings(business_id: str, request: Request) -> dict:
    return _call(_payment_alerts(request).settings, business_id, _user(request))


@router.put("/businesses/{business_id}/payment-alerts/settings")
def update_payment_alert_settings(business_id: str, body: AlertSettingsIn, request: Request) -> dict:
    return _call(_payment_alerts(request).update_settings, business_id, _user(request), _dump(body))


class AlertShareIn(BaseModel):
    mode: str = Field(pattern="^(all|none|some)$")
    listeners: List[str] = Field(default_factory=list, max_length=50)


class AlertListenIn(BaseModel):
    source: str = Field(min_length=1, max_length=60)
    muted: Optional[bool] = None
    pause_minutes: Optional[int] = Field(default=None, ge=0, le=1440)


@router.put("/businesses/{business_id}/payment-alerts/share")
def set_payment_alert_share(business_id: str, body: AlertShareIn, request: Request) -> dict:
    """Who hears MY payments (the caller's own detections): everyone allowed / nobody / chosen people."""
    return _call(_payment_alerts(request).set_share, business_id, _user(request), body.model_dump())


@router.put("/businesses/{business_id}/payment-alerts/listening")
def set_payment_alert_listening(business_id: str, body: AlertListenIn, request: Request) -> dict:
    """What I hear: mute / pause one person's payments (or '*' = everyone) on my phones."""
    return _call(_payment_alerts(request).set_listening, business_id, _user(request), body.model_dump())


@router.post("/businesses/{business_id}/payment-alerts/devices")
def register_payment_alert_device(business_id: str, body: AlertDeviceIn, request: Request) -> dict:
    return _call(_payment_alerts(request).register_device, business_id, _user(request), body.model_dump())


@router.get("/businesses/{business_id}/payment-alerts/devices")
def payment_alert_devices(business_id: str, request: Request) -> dict:
    return {"devices": _call(_payment_alerts(request).devices, business_id, _user(request))}


class AlertHeartbeatIn(BaseModel):
    device_key: str = Field(min_length=8, max_length=80)
    health: str = Field(max_length=20)
    sound: Optional[bool] = None  # this phone's one sound switch (newer apps say it)


@router.post("/me/payment-alerts/heartbeat")
def payment_alert_heartbeat(body: AlertHeartbeatIn, request: Request) -> dict:
    """This phone says how its payment sound is (app start / alerts page) -- for the owner's phone status."""
    return _counter_said(request, _call(_payment_alerts(request).heartbeat, _user(request), body.model_dump()))


def _counter_said(request: Request, answer: dict) -> dict:
    """A phone that hears payments spoke to us with its sign-in: its payment voice, which asks without one, is no stranger's."""
    from app.services import paid_guard

    paid_guard.counter_here(request)
    return answer


@router.get("/businesses/{business_id}/payment-alerts/phones")
def payment_alert_phones(business_id: str, request: Request) -> dict:
    """Owner 2026-11-18: each phone's payment sound -- working / permission off / not answering."""
    return _call(_payment_alerts(request).phone_status, business_id, _user(request))


class SoundHearsIn(BaseModel):
    hears: bool


@router.get("/businesses/{business_id}/payment-sound")
def payment_sound_people(business_id: str, request: Request) -> dict:
    """Owner 2026-12-14: who hears the shop's payments (owner's ON / OFF per person), does that phone work, where the
    shop money reaching each phone goes."""
    return _call(_payment_alerts(request).sound_people, business_id, _user(request))


@router.put("/businesses/{business_id}/payment-sound/people/{key}")
def payment_sound_hears(business_id: str, key: str, body: SoundHearsIn, request: Request) -> dict:
    return _call(_payment_alerts(request).set_hears, business_id, _user(request), key, body.hears)


@router.post("/businesses/{business_id}/payment-sound/people/{key}/ask")
def payment_sound_ask(business_id: str, key: str, request: Request) -> dict:
    return _call(_payment_alerts(request).ask_tells, business_id, _user(request), key)


@router.post("/businesses/{business_id}/payment-alerts/devices/{device_id}/revoke")
def revoke_payment_alert_device(business_id: str, device_id: str, request: Request) -> dict:
    return {"devices": _call(_payment_alerts(request).revoke_device, business_id, _user(request), device_id)}


@router.post("/businesses/{business_id}/payment-alerts/events")
def report_payment_event(business_id: str, body: PaymentEventIn, request: Request) -> dict:
    """A phone reports one detected payment NOTIFICATION (never bank-verified)."""
    user = _user(request, "pos_payalert", 120)
    return _counter_said(request, _call(_payment_alerts(request).report, business_id, user, body.model_dump()))


@router.get("/businesses/{business_id}/payment-alerts/events")
def payment_events(business_id: str, request: Request, status: str = "", q: str = "", since: str = "",
                   include_test: bool = True, limit: int = 100) -> dict:
    return _call(_payment_alerts(request).events, business_id, _user(request), status=status, q=q, since=since,
                 include_test=include_test, limit=limit)


@router.post("/businesses/{business_id}/payment-alerts/events/{event_id}/ack")
def ack_payment_event(business_id: str, event_id: str, body: PaymentAckIn, request: Request) -> dict:
    return _counter_said(request, _call(_payment_alerts(request).ack, business_id, _user(request), event_id, body.model_dump()))


@router.get("/businesses/{business_id}/payment-alerts/export.csv")
def export_payment_events(business_id: str, request: Request) -> Response:
    text = _call(_payment_alerts(request).export_csv, business_id, _user(request))
    return Response(content=text, media_type="text/csv",
                    headers={"Content-Disposition": "attachment; filename=payment-alerts.csv"})


@router.get("/admin/payment-alerts/summary")
def payment_alerts_admin_summary(request: Request) -> dict:
    """Command Center monitoring (staff permission overview:view): counts only, no shop / person data."""
    from app.api.routes.command_center import _require

    _require(request, "overview:view")
    return _payment_alerts(request).admin_summary()


# ------------------------------------------------------------ bank / provider-confirmed alerts (shop's own Razorpay)
def _payment_providers(request: Request):
    from app.services.pos_payment_providers import PosPaymentProviders
    from app.services.secret_box import box_from_settings

    container: Any = request.app.state.container
    alerts = _payment_alerts(request)
    existing = getattr(container, "pos_payment_providers", None)
    if existing is None or existing.store is not alerts.store:
        http = getattr(container, "pos_provider_http", None)
        existing = PosPaymentProviders(alerts.store, alerts, box_from_settings(container.settings), http=http)
        try:
            container.pos_payment_providers = existing
        except Exception:
            pass
    return existing


def _public_base(request: Request) -> str:
    proto = request.headers.get("x-forwarded-proto") or request.url.scheme
    host = request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc
    return f"{proto}://{host}"


class ProviderConnectIn(BaseModel):
    key_id: str = Field(min_length=10, max_length=60)
    key_secret: str = Field(min_length=10, max_length=120)
    webhook_secret: str = Field(min_length=8, max_length=120)


@router.get("/businesses/{business_id}/payment-alerts/provider")
def payment_provider_status(business_id: str, request: Request) -> dict:
    return _call(_payment_providers(request).status, business_id, _user(request), _public_base(request))


@router.put("/businesses/{business_id}/payment-alerts/provider")
def connect_payment_provider(business_id: str, body: ProviderConnectIn, request: Request) -> dict:
    """The shop's OWN Razorpay keys (stored encrypted, never returned). Live keys need owner approval on the server."""
    return _call(_payment_providers(request).connect, business_id, _user(request), body.model_dump(),
                 _public_base(request))


@router.delete("/businesses/{business_id}/payment-alerts/provider")
def disconnect_payment_provider(business_id: str, request: Request) -> dict:
    return _call(_payment_providers(request).disconnect, business_id, _user(request))


@router.post("/businesses/{business_id}/payment-alerts/provider/qr")
def create_provider_qr(business_id: str, request: Request) -> dict:
    return _call(_payment_providers(request).create_qr, business_id, _user(request), _public_base(request))


@router.post("/payment-webhooks/{provider}/{business_id}")
def payment_provider_webhook(provider: str, business_id: str, request: Request,
                             body: bytes = Depends(raw_body)) -> dict:
    """Razorpay -> ASKODOX. Public, but counts only with a valid signature AND Razorpay's own API confirming capture."""
    rate_limit.check(request, "pos_webhook", limit=1200)  # a fixed name first: made-up shop ids each opened a new count
    rate_limit.check(request, f"pos_webhook:{business_id}", limit=300)
    return _call(_payment_providers(request).webhook, provider, business_id, body,
                 request.headers.get("x-razorpay-signature", ""), request.headers.get("x-razorpay-event-id", ""))


# ------------------------------------------------------------ collect to the shop's OWN UPI (any app / bank QR)
class CollectMethodIn(BaseModel):
    method_id: str = Field(min_length=3, max_length=40)


class CollectRequestIn(BaseModel):
    amount_paise: int = Field(gt=0)
    label: str = Field(default="", max_length=60)


class CollectDecisionIn(BaseModel):
    action: str = Field(pattern="^(confirm|cancel|reopen)$")
    checked_bank: bool = False


@router.get("/businesses/{business_id}/collect")
def collect_settings(business_id: str, request: Request) -> dict:
    return _call(_payment_alerts(request).collect_settings, business_id, _user(request))


@router.put("/businesses/{business_id}/collect")
def set_collect_method(business_id: str, body: CollectMethodIn, request: Request) -> dict:
    return _call(_payment_alerts(request).set_collect_method, business_id, _user(request), body.method_id)


@router.post("/businesses/{business_id}/collect/requests")
def create_collect_request(business_id: str, body: CollectRequestIn, request: Request) -> dict:
    """A UPI QR / link with the amount, to the shop's OWN UPI ID. Money goes straight to the shop."""
    return _with_share(request, _call(_payment_alerts(request).create_request, business_id, _user(request),
                                      body.model_dump()))


@router.get("/businesses/{business_id}/collect/requests")
def collect_requests(business_id: str, request: Request, status: str = "", id: str = "") -> dict:
    return {"requests": [_with_share(request, r) for r in
                         _call(_payment_alerts(request).requests, business_id, _user(request), status, id[:40])]}


@router.post("/businesses/{business_id}/collect/requests/{request_id}")
def decide_collect_request(business_id: str, request_id: str, body: CollectDecisionIn, request: Request) -> dict:
    return _with_share(request, _call(_payment_alerts(request).decide_request, business_id, _user(request), request_id,
                                      body.action, checked_bank=body.checked_bank))


def _pay_token(request: Request, request_id: str) -> str:
    import hashlib
    import hmac

    secret = str(request.app.state.container.settings.session_token_secret).encode()
    return hmac.new(secret, f"upi-pay:{request_id}".encode(), hashlib.sha256).hexdigest()[:20]


def _with_share(request: Request, out: dict) -> dict:
    """Adds ``share_url``: an https page the CUSTOMER opens on their phone; it opens their own UPI app with the
    amount filled in (money goes straight to the shop's UPI; ASKODOX never holds it)."""
    from app.api.routes.partners import customer_base

    if isinstance(out, dict) and out.get("id") and out.get("status") in ("pending", "matched"):
        out["share_url"] = f"{customer_base(request)}/pay/upi/{out['id']}?t={_pay_token(request, out['id'])}"
    return out


pay_page_router = APIRouter(tags=["POS"])


@pay_page_router.get("/pay/upi/{request_id}")
def upi_pay_page(request_id: str, request: Request, t: str = ""):
    """Public, token-bound page for one collect request: shows the shop name + amount and a button that opens the
    customer's UPI app (upi://pay ...). Read-only; reveals nothing but what the shop's QR already shows."""
    import hmac
    import html as _html

    from fastapi.responses import HTMLResponse

    if not hmac.compare_digest(t or "", _pay_token(request, request_id)):
        return HTMLResponse("<h3>This payment link is not valid.</h3>", status_code=404)
    row = _payment_alerts(request).request_public(request_id)
    if row is None:
        return HTMLResponse("<h3>This payment link is not valid.</h3>", status_code=404)
    amount = f"₹{row['amount_paise'] / 100:,.2f}".replace(".00", "")
    payee = _html.escape(row["payee"] or row["upi_id"])
    open_ = row["status"] in ("pending", "matched")
    link = _html.escape(row["upi_link"] or "", quote=True)
    import segno

    qr = segno.make(row["upi_link"], error="m").svg_inline(scale=6, border=4) if open_ and row["upi_link"] else ""  # black on white, scanned from this screen
    body = (f'<div class="q">{qr}</div>' f'<a class="b" href="{link}">Pay {amount} with any UPI app · UPI app తో కట్టండి</a>'
            f'<p class="m">Opens PhonePe / Google Pay / Paytm / BHIM with the amount filled in. Money goes straight to'
            f' {payee}. ASKODOX never holds it.</p>' if open_ else
            '<p class="m">This payment request is closed · ఈ request ముగిసింది.</p>')
    page = ('<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,'
            'initial-scale=1"><title>Pay ' + payee + '</title><style>body{font-family:system-ui,sans-serif;'
            'background:#f6f7fb;margin:0;padding:24px;color:#1d1b20;text-align:center}.c{background:#fff;'
            'border-radius:18px;padding:24px;max-width:420px;margin:24px auto;box-shadow:0 2px 12px #0001}'
            'h1{font-size:40px;margin:8px 0}.b{display:block;background:#5b4fa0;color:#fff;padding:16px;'
            'border-radius:14px;text-decoration:none;font-weight:700;margin-top:16px}.m{color:#555;font-size:14px}.q svg{width:100%;max-width:300px;height:auto;background:#fff}'
            '</style></head><body><div class="c"><div>' + payee + '</div><h1>' + amount + '</h1><div class="m">'
            + _html.escape(row["label"] or "") + '</div>' + body + '</div></body></html>')
    return HTMLResponse(page, headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer"})


class BulkPriceIn(BaseModel):
    """Bulk price change (pos_bulk_price.py): which items + how; ``apply`` false = preview only."""
    scope: str = Field(default="all", pattern="^(all|groups|items)$")
    groups: List[str] = Field(default_factory=list, max_length=60)
    product_ids: List[str] = Field(default_factory=list, max_length=500)
    mode: str = Field(pattern="^(up_percent|down_percent|up_rupees|down_rupees|set)$")
    value: float = Field(gt=0, le=1_000_000)
    round_paise: int = Field(default=100)
    apply: bool = False
    shown: Optional[Dict[str, int]] = Field(default=None, max_length=500)  # the old prices the person saw: another price now = asked again
    client_txn_id: str = Field(default="", max_length=64)  # one id for one yes (said_once.py)


@router.post("/businesses/{business_id}/prices/bulk")
def bulk_price(business_id: str, body: BulkPriceIn, request: Request) -> dict:
    from app.services import pos_bulk_price

    store = _store(request)
    data = _dump(body)
    if not body.apply:
        from app.services import ai_usage_meter

        ai_usage_meter.note_side("none")  # only a look at the new prices: not a use
        return _call(pos_bulk_price.preview, store, business_id, _user(request), data)
    out = _call(pos_bulk_price.apply, store, business_id, _user(request), data)
    _online_sync(request, business_id, out.get("product_ids") or [])
    return out
