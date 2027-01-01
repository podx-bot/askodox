"""Front Desk APIs: the customer's order QR / menu / receptionist / tracking and the shop's order desk + spoken menu.

Customer routes (any signed-in person): ``/api/pos/order-desk/*``.
Shop routes (floor staff, role-checked in the service): ``/api/pos/businesses/{id}/desk/*``.
"""
from __future__ import annotations

from datetime import datetime, timedelta
import logging
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, File, Form, HTTPException, Request, UploadFile
from pydantic import BaseModel, Field, model_validator

from app.api.routes.pos import _call, _restaurant, _store, _user
from app.api.routes.pos_print import PrintIn, _block as _print_block, _on as _print_on, attach as _attach_printer
from app.services.pos_frontdesk import PosFrontDesk

router = APIRouter(prefix="/api/pos", tags=["POS front desk"])


def _desk(request: Request) -> PosFrontDesk:
    from app.api.routes.payment_methods import payment_methods
    from app.services.push_service import push_service

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_frontdesk", None)
    if existing is None or existing.store is not store:
        def notify(user_id: str, title: str, body: str, route: str, event_key: str, speak=None) -> None:
            if speak:
                # the phone shows ONE notification and SAYS it (type=say), even with ASKODOX closed
                push_service(container).send_data_async(user_id, data={**speak, "route": route}, event_key=event_key,
                                                        ttl_seconds=300)
                return
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)

        methods = payment_methods(container)

        def pay_to(owner: str, amount_paise: int, note: str, ref: str) -> List[Dict[str, Any]]:
            return methods.pay_to(owner, amount=amount_paise / 100.0, note=note, reference=ref)

        existing = PosFrontDesk(store, _restaurant(request), notify=notify, pay_to=pay_to)
        try:
            container.pos_frontdesk = existing
        except Exception:
            pass
    if existing.writer is None:
        service = getattr(container, "universal_ai_assistant_service", None)
        if service is not None and hasattr(service, "write_text"):
            existing.writer = lambda prompt: service.write_text(prompt, max_tokens=500)
    if existing.names_writer is None:
        from app.services import item_names

        existing.names_writer = item_names.writer_of(container)
    if existing.collect is None:
        from app.api.routes.pos import _payment_alerts
        from app.services import pay_when

        existing.collect = _payment_alerts(request)
        pay_when.register(existing)
    if existing.printer is None:
        try:  # the QR print engine rides on the desk (its reject / cancel / money hooks call it back)
            _attach_printer(request, existing)
        except Exception:
            pass
    return existing


class LineIn(BaseModel):
    product_id: str = Field(max_length=60)
    qty: float = Field(default=1, gt=0, le=50)
    note: str = Field(default="", max_length=120)
    choices: List[str] = Field(default_factory=list, max_length=32)  # answers of the item's page: "size.full" (item_page.py)
    deal_id: str = Field(default="", max_length=40)  # a price agreed with the shop (pos_bargain.py)


class OrderIn(BaseModel):
    code: Optional[str] = Field(default=None, max_length=120)
    items: List[LineIn] = Field(default_factory=list, max_length=60)
    # QR print (owner 2026-12-13): files + options instead of menu items (lines are made from the shop's print rates)
    print: Optional[PrintIn] = None
    kind: Optional[str] = Field(default=None, pattern="^(dine_in|takeaway|delivery)$")
    name: str = Field(default="", max_length=40)
    phone: str = Field(default="", max_length=20)
    address: str = Field(default="", max_length=240)
    landmark: str = Field(default="", max_length=80)
    lat: Optional[float] = None
    lng: Optional[float] = None
    notes: str = Field(default="", max_length=160)
    reservation_id: Optional[str] = Field(default=None, max_length=40)
    client_txn_id: str = Field(min_length=8, max_length=64)
    # Owner 2026-12-22: this app can ask "the shop wants the money first, yes / change / no" (older apps do not send it)
    pay_first_ask: bool = False
    pay_first_ok: bool = False
    # Owner 2026-12-25: what the customer will hand over in cash (-1 = exactly the bill). Any = a wrong value never stops an order.
    cash_note_paise: Any = None

    @model_validator(mode="after")
    def _items_or_print(self) -> "OrderIn":
        if not self.items and self.print is None:
            raise ValueError("Choose 1-60 items.")
        return self


class StaffOrderIn(OrderIn):
    source: str = Field(default="counter", pattern="^(counter|reception|desk_phone)$")
    table_id: Optional[str] = Field(default=None, max_length=60)


class AssistIn(BaseModel):
    code: Optional[str] = Field(default=None, max_length=120)
    text: str = Field(max_length=300)
    cart: List[Dict[str, Any]] = Field(default_factory=list, max_length=60)
    te: bool = True


class ConfirmIn(BaseModel):
    decisions: Dict[str, bool] = Field(default_factory=dict)
    note: str = Field(default="", max_length=160)


class ReasonIn(BaseModel):
    reason: str = Field(default="", max_length=160)


class LinkOrdersIn(BaseModel):
    """The shop's answer about many orders of new numbers from its web link: ``refuse`` = not real, ``keep`` = real."""
    refuse: list[str] = Field(default_factory=list, max_length=300)
    keep: list[str] = Field(default_factory=list, max_length=300)


class AdvanceIn(BaseModel):
    stage: str = Field(max_length=20)
    assignee: str = Field(default="", max_length=40)
    assignee_user: str = Field(default="", max_length=60)
    # Owner 2026-12-04: a delivery order sent by courier -- its name + the AWB / consignment number on the receipt.
    courier: str = Field(default="", max_length=40)
    awb: str = Field(default="", max_length=40)


class CourierIn(BaseModel):
    courier: str = Field(min_length=1, max_length=40)
    awb: str = Field(min_length=4, max_length=40)


class BillIn(BaseModel):
    pay_full: str = Field(default="", pattern="^(|cash|upi|card)$")  # the whole bill this way, whatever tax adds to it
    payments: List[Dict[str, Any]] = Field(default_factory=list, max_length=6)
    client_txn_id: str = Field(default="", max_length=64)
    customer_id: Optional[str] = Field(default=None, max_length=60)


class MenuTextIn(BaseModel):
    text: str = Field(min_length=1, max_length=20000)


class MenuPhotoIn(BaseModel):
    """Up to 4 photos of the menu, each base64 (JPEG / PNG), about 4 MB at most."""
    images: List[Dict[str, str]] = Field(min_length=1, max_length=4)


class MenuItemIn(BaseModel):
    name: str = Field(max_length=80)
    price_paise: int = Field(ge=0, le=10_00_00_000_00)  # 0 only with ask_price (checked below)
    unit: str = Field(default="plate", max_length=10)
    today_only: bool = False
    menu_group: str = Field(default="", max_length=40)
    food_type: str = Field(default="", pattern="^(|veg|nonveg|egg)$")
    # Items that came by themselves (owner 2026-11-24): what the photo / ASKODOX knew of the pack.
    barcode: str = Field(default="", max_length=20)
    brand: str = Field(default="", max_length=60)
    pack: str = Field(default="", max_length=30)
    mrp_paise: Optional[int] = Field(default=None, ge=1, le=10_00_00_000_00)
    photo: str = Field(default="", max_length=40)  # a shared pack photo ref ("p:<id>" / "m:<barcode>")
    photo_b64: str = Field(default="", max_length=200_000)  # the pack cut out of the shelf photo
    site_url: str = Field(default="", max_length=500)  # owner 2026-12-04: the item's page on the shop's own website
    # Shop video (owner 2026-12-04): no price shown = "ask the price"; one design in many colours = one item + options;
    # what was said about it = its line; the design code shown.
    ask_price: bool = False
    code: str = Field(default="", max_length=20)
    about: str = Field(default="", max_length=200)
    options: List[str] = Field(default_factory=list, max_length=12)
    clip: str = Field(default="", max_length=40)  # the item's own reel cut from the video (draft token)

    @model_validator(mode="after")
    def _priced(self):
        if self.price_paise < 1 and not self.ask_price:
            raise ValueError("price_paise must be 1 or more (or ask_price)")
        return self


class MenuImportIn(BaseModel):
    items: List[MenuItemIn] = Field(min_length=1, max_length=200)
    rate_bp: int = Field(default=0, ge=0, le=4000)


class AvailabilityIn(BaseModel):
    available: bool


class TodayOnlyIn(BaseModel):
    today_only: bool


class QuickLineIn(BaseModel):
    name: str = Field(default="", max_length=80)
    amount_paise: int = Field(default=0, ge=0, le=10_00_00_000_00)
    # Billed by the menu NUMBER ("3 two"): item_no + count; the amount then comes from the menu price.
    item_no: int = Field(default=0, ge=0, le=100000)
    count: int = Field(default=0, ge=0, le=1000)
    qty_milli: int = Field(default=0, ge=0, le=10_000_000)
    rate_paise: int = Field(default=0, ge=0, le=10_00_00_000_00)


class QuickBillIn(BaseModel):
    lines: List[QuickLineIn] = Field(min_length=1, max_length=100)
    advance_paise: int = Field(default=0, ge=0, le=10_00_00_000_00)
    method: str = Field(default="cash", pattern="^(cash|upi|online|card|bank_transfer|phonepe|gpay|paytm|bhim|other_upi)$")
    cash_paise: int = Field(default=0, ge=0, le=10_00_00_000_00)
    online_paise: int = Field(default=0, ge=0, le=10_00_00_000_00)
    revise_of: str = Field(default="", max_length=60)
    name: str = Field(default="", max_length=80)
    phone: str = Field(default="", max_length=20)
    customer_id: Optional[str] = Field(default=None, max_length=60)
    rate_bp: int = Field(default=0, ge=0, le=4000)
    notes: str = Field(default="", max_length=200)
    client_txn_id: str = Field(min_length=8, max_length=64)
    # Counter camera P0: how the bill was made and how long the person took (measured only).
    way: Optional[str] = Field(default=None, pattern="^(tap|pad|voice|photo)$")
    took_ms: Optional[int] = Field(default=None, ge=0, le=86_400_000)


class AssigneeIn(BaseModel):
    assignee: str = Field(default="", max_length=40)
    assignee_user: str = Field(default="", max_length=60)


class DeskSettingsIn(BaseModel):
    """routing: {new | kitchen | ready | delivery: [staff user ids]} (empty list = the role defaults)."""
    routing: Optional[Dict[str, List[str]]] = None
    auto_confirm: Optional[bool] = None


class AskIn(BaseModel):
    kinds: List[str] = Field(default_factory=list, max_length=8)
    text: str = Field(default="", max_length=160)
    qty: int = Field(default=1, ge=1, le=9)


class CustomRequestIn(BaseModel):
    key: str = Field(default="", max_length=40)
    en: str = Field(default="", max_length=40)
    te: str = Field(default="", max_length=40)


class RequestSettingsIn(BaseModel):
    off: Optional[List[str]] = Field(default=None, max_length=12)
    custom: Optional[List[CustomRequestIn]] = Field(default=None, max_length=8)


# ------------------------------------------------------------------------------------------- customer
def _watch(request: Request) -> Any:
    """Table watch (owner 2026-11-27): one per store, kept on the container."""
    from app.services.pos_table_watch import PosTableWatch

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_table_watch", None)
    if existing is None or existing.store is not store:
        existing = PosTableWatch(store)
        try:
            container.pos_table_watch = existing
        except Exception:
            pass
    return existing


@router.get("/order-desk/resolve")
def resolve(code: str, request: Request) -> dict:
    out = _call(_desk(request).resolve, code, _user(request, "desk-resolve", 60))
    table = out.get("table") if isinstance(out, dict) else None
    if table and out.get("open"):
        # The table's own QR was opened = someone sat down (table watch). Best effort: the menu never waits on it.
        try:
            _watch(request).sat(out["business"]["id"], table["id"])
        except Exception:
            pass
    return out


@router.post("/order-desk/assist")
def assist(body: AssistIn, request: Request) -> dict:
    user = _user(request, "desk-assist", 90)
    return _call(_desk(request).assist, body.code or "", user, body.text, body.cart, body.te)


@router.post("/order-desk/orders")
def place(body: OrderIn, request: Request) -> dict:
    user = _user(request, "desk-place", 20)
    payload = body.model_dump()
    if body.print is not None:
        _print_on(request)  # 404 while the print flag is off
        payload["print"] = _print_block(body.print)
    else:
        payload.pop("print", None)
    return _call(_desk(request).place, user, body.code, {**payload, "items": [i for i in payload["items"]]})


@router.get("/order-desk/mine")
def mine(request: Request) -> dict:
    return {"orders": _call(_desk(request).mine, _user(request, "desk-mine", 120))}


@router.get("/order-desk/mine/{order_id}")
def mine_one(order_id: str, request: Request) -> dict:
    desk = _desk(request)
    order = _call(desk.view_mine, _user(request, "desk-track", 240), order_id)
    return _on_the_map(request, desk, order)


def _on_the_map(request: Request, desk: PosFrontDesk, order: Dict[str, Any]) -> Dict[str, Any]:
    """The buyer's own order + its map (owner 2026-12-27): ``shop_place``, and ``live`` while somebody brings it. The page
    reads this every few seconds: no paid map call, and the order is shown also when the map part fails."""
    try:
        from app.api.routes.pos_delivery import _jobs

        pin = desk.shop_pins([order["business_id"]]).get(order["business_id"]) or (None, None)
        with desk.store._connect() as conn:
            address = desk.store._business_row(conn, order["business_id"])["address"] or ""
        given = (order.get("track") or {}).get("status") in ("given", "picked")
        live = _jobs(request).for_customer(order) if given else None
        return {**order, "shop_place": {"address": address, "lat": pin[0], "lng": pin[1]}, **({"live": live} if live else {})}
    except Exception:
        return order


class PayChoiceIn(BaseModel):
    choice: str = Field(pattern="^(cash|online)$")


@router.post("/order-desk/mine/{order_id}/pay-choice")
def mine_pay_choice(order_id: str, body: PayChoiceIn, request: Request) -> dict:
    """The customer says how they will pay: cash (at the counter / table) or online (the shop's own UPI)."""
    desk = _desk(request)
    return _on_the_map(request, desk, _call(desk.set_pay_choice, _user(request, "desk-paychoice", 30), order_id, body.choice))


@router.post("/order-desk/mine/{order_id}/cancel")
def mine_cancel(order_id: str, request: Request) -> dict:
    return _call(_desk(request).cancel_mine, _user(request, "desk-cancel", 30), order_id)


@router.post("/order-desk/mine/{order_id}/received")
def mine_received(order_id: str, request: Request) -> dict:
    """Owner 2026-12-12: the buyer's one tap "అందింది / I got it" -- Handed over / Served / Delivered."""
    return _call(_desk(request).received_mine, _user(request, "desk-received", 30), order_id)


# ------------------------------------------------------------------------------------------- shop
@router.get("/businesses/{business_id}/desk/orders")
def desk_orders(business_id: str, request: Request, lane: str = "active") -> dict:
    return _call(_desk(request).orders, business_id, _user(request, "desk", 300), lane)


@router.get("/businesses/{business_id}/desk/orders/{order_id}")
def desk_order(business_id: str, order_id: str, request: Request) -> dict:
    return _call(_desk(request).order, business_id, _user(request, "desk", 300), order_id)


@router.get("/businesses/{business_id}/desk/receivers")
def desk_receivers(business_id: str, request: Request, phone: str = "") -> dict:
    return _call(_desk(request).receivers, business_id, _user(request, "desk", 300), phone[:20])


@router.post("/businesses/{business_id}/desk/orders")
def desk_place(business_id: str, body: StaffOrderIn, request: Request) -> dict:
    user = _user(request, "desk-staff-place", 120)
    payload = body.model_dump()
    if payload.pop("print", None) is not None:  # a print order comes only from the customer's own files
        raise HTTPException(status_code=400, detail={"code": "print", "message": "Print orders come from the customer."})
    return _call(_desk(request).place, user, None, payload, business_id=business_id, source=body.source)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/confirm")
def desk_confirm(business_id: str, order_id: str, body: ConfirmIn, request: Request) -> dict:
    return _call(_desk(request).confirm, business_id, _user(request, "desk", 300), order_id, body.decisions, body.note)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/reject")
def desk_reject(business_id: str, order_id: str, body: ReasonIn, request: Request) -> dict:
    return _call(_desk(request).reject, business_id, _user(request, "desk", 300), order_id, body.reason)


@router.post("/businesses/{business_id}/desk/link-orders")
def desk_link_orders(business_id: str, body: LinkOrdersIn, request: Request) -> dict:
    """"Are these orders real?" (``link_ask`` of the orders list): turns down all of ``refuse``, leaves ``keep`` in peace."""
    from app.services import link_orders

    return _call(link_orders.answer, _desk(request), business_id, _user(request, "desk", 300), body.refuse, body.keep)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/advance")
def desk_advance(business_id: str, order_id: str, body: AdvanceIn, request: Request) -> dict:
    return _call(_desk(request).advance, business_id, _user(request, "desk", 300), order_id, body.stage, body.assignee,
                 body.assignee_user, body.courier, body.awb)


class NotReadyIn(BaseModel):
    minutes: int = Field(default=10, ge=5, le=120)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/not-ready")
def desk_not_ready(business_id: str, order_id: str, body: NotReadyIn, request: Request) -> dict:
    """Owner 2026-12-12: the shop's one-tap correction -- back to Preparing, the buyer hears the new time."""
    return _call(_desk(request).not_ready, business_id, _user(request, "desk", 300), order_id, body.minutes)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/courier")
def desk_courier(business_id: str, order_id: str, body: CourierIn, request: Request) -> dict:
    """Owner 2026-12-04: the courier + AWB number of a parcel the shop sent (typed or fixed later); the customer sees it
    with a tracking link. A packed order goes out with it."""
    return _call(_desk(request).set_courier, business_id, _user(request, "desk", 300), order_id, body.courier, body.awb)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/bill")
def desk_bill(business_id: str, order_id: str, body: BillIn, request: Request) -> dict:
    return _call(_desk(request).bill, business_id, _user(request, "desk", 300), order_id, body.payments, body.client_txn_id, body.customer_id,
                 {"method": body.pay_full} if body.pay_full and not body.payments else None)


class UnpaidAnswerIn(BaseModel):
    said: str = Field(pattern="^(yes|edit|no)$")
    how: str = Field(default="", pattern="^(|part|due|cancel)$")
    method: str = Field(default="cash", pattern="^(cash|upi)$")
    amount_paise: int = Field(default=0, ge=0, le=100_000_000)
    total_paise: Optional[int] = Field(default=None, ge=0, le=100_000_000)
    upi_event_id: str = Field(default="", max_length=60)
    name: str = Field(default="", max_length=80)
    phone: str = Field(default="", max_length=20)


class UnpaidSettingsIn(BaseModel):
    on: Optional[bool] = None
    wait_min: Optional[int] = Field(default=None, ge=1, le=60)


def _unpaid(request: Request):
    from app.services import unpaid_watch

    return unpaid_watch.service(request.app.state.container, _desk(request))


@router.get("/me/unpaid")
def my_unpaid(request: Request) -> dict:
    """Goods given, money not in: what this owner / cashier can answer now (unpaid_watch.py)."""
    return _call(_unpaid(request).mine, _user(request, "desk", 300))


@router.post("/businesses/{business_id}/unpaid/{ask_id}")
def answer_unpaid(business_id: str, ask_id: str, body: UnpaidAnswerIn, request: Request) -> dict:
    data = body.model_dump()
    return _call(_unpaid(request).answer, business_id, _user(request, "desk", 300), ask_id, data.pop("said"), **data)


@router.put("/businesses/{business_id}/unpaid-settings")
def set_unpaid(business_id: str, body: UnpaidSettingsIn, request: Request) -> dict:
    return _call(_unpaid(request).set_settings, business_id, _user(request, "desk", 300), body.on, body.wait_min)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/assign")
def desk_assign(business_id: str, order_id: str, body: AssigneeIn, request: Request) -> dict:
    return _call(_desk(request).assign, business_id, _user(request, "desk", 300), order_id, body.assignee, body.assignee_user)


@router.post("/businesses/{business_id}/desk/assist")
def desk_assist(business_id: str, body: AssistIn, request: Request) -> dict:
    return _call(_desk(request).assist_counter, business_id, _user(request, "desk-assist", 120), body.text, body.cart, body.te)


@router.get("/businesses/{business_id}/desk/people")
def desk_people(business_id: str, request: Request) -> dict:
    return _call(_desk(request).people, business_id, _user(request, "desk", 300))


@router.get("/businesses/{business_id}/desk/settings")
def desk_settings(business_id: str, request: Request) -> dict:
    """Who is told about each step (new order / kitchen / ready / delivery) + auto-confirm. Owner only."""
    return _call(_desk(request).desk_settings, business_id, _user(request, "desk", 120))


@router.put("/businesses/{business_id}/desk/settings")
def desk_settings_save(business_id: str, body: DeskSettingsIn, request: Request) -> dict:
    return _call(_desk(request).set_desk_settings, business_id, _user(request, "desk", 120), body.routing, body.auto_confirm)


@router.get("/businesses/{business_id}/sales")
def sales(business_id: str, request: Request, period: str = "day", date: str = "") -> dict:
    """Today / week / month sales from the shop's own bills (owner, manager, accountant)."""
    from app.services.pos_sales import PosSales

    return _call(PosSales(_store(request)).summary, business_id, _user(request, "sales", 120), period, date)


@router.get("/businesses/{business_id}/desk/menu")
def desk_menu(business_id: str, request: Request) -> dict:
    return _call(_desk(request).menu_admin, business_id, _user(request, "desk", 300))


@router.post("/businesses/{business_id}/desk/menu/parse")
def desk_menu_parse(business_id: str, body: MenuTextIn, request: Request) -> dict:
    user = _user(request, "desk", 300)
    phrase = None
    from app.services import pos_menu_table, pos_menu_voice

    if not (pos_menu_table.parse(body.text, "pcs") or pos_menu_voice.parse_menu(body.text, "pcs")):
        from app.api.routes.pos import _phraser

        phrase, metered = _phraser(request, "te")
        if metered and metered.get("blocked"):
            phrase = None
    return _call(_desk(request).parse_menu, business_id, user, body.text, phrase)


@router.post("/businesses/{business_id}/desk/menu/photo")
def desk_menu_photo(business_id: str, body: MenuPhotoIn, request: Request) -> dict:
    """A photo of the menu -> items + prices as a preview (nothing is saved until /menu/import)."""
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

    user = _user(request, "desk-photo", 20)
    with plan_use(request, business_id, user, "photo") as use:
        out = _call(_desk(request).parse_menu_photo, business_id, user, photos, service)
        if not out.get("items"):
            use.empty()
    return out


@router.post("/businesses/{business_id}/desk/menu/shelf")
def desk_menu_shelf(business_id: str, body: MenuPhotoIn, request: Request) -> dict:
    """A photo of a shelf / counter -> every pack on it (own photo, brand, pack, printed MRP) as a preview."""
    photos = _photos(body)
    container = getattr(request.app.state, "container", None)
    service = getattr(container, "universal_image_service", None)
    from app.api.routes.shop_plans import plan_use

    user = _user(request, "desk-photo", 20)
    with plan_use(request, business_id, user, "photo") as use:
        out = _call(_desk(request).parse_shelf_photo, business_id, user, photos, service)
        if not out.get("items"):
            use.empty()
    return out


class MenuVideoIn(BaseModel):
    """One shop video, base64 (mp4 / mov / 3gp / webm), about 60 MB at most."""
    data: str = ""
    mime: str = "video/mp4"


@router.post("/businesses/{business_id}/desk/menu/video")
def desk_menu_video(business_id: str, body: MenuVideoIn, request: Request) -> dict:
    """Owner 2026-12-04: one shop video -> every product in it (own photo, variant, condition, the price shown or said)
    as a preview, plus the shop details the video shows. Nothing is saved until /menu/import; the video is not kept.
    One AI Credits ``image`` use (free while charging is OFF; given back when nothing was read)."""
    import base64

    if len(body.data) > 82_000_000:
        raise HTTPException(status_code=413, detail="VIDEO_TOO_LARGE")
    try:
        data = base64.b64decode(body.data, validate=False)
    except Exception:
        raise HTTPException(status_code=400, detail="Video could not be read.") from None
    if not data:
        raise HTTPException(status_code=400, detail="Send a video of your items.")
    return _menu_video(request, business_id, _user(request, "desk-video", 6), data, body.mime)


@router.post("/businesses/{business_id}/desk/menu/video/file")
def desk_menu_video_file(business_id: str, request: Request, file: UploadFile = File(...),
                         mime: str = Form("video/mp4", max_length=100)) -> dict:
    """The same with the video sent as the file it is (audit 2026-12-28): a third less to send, never in memory whole."""
    from app.api import uploaded

    user = _user(request, "desk-video", 6)
    with uploaded.on_disk(file, empty="Send a video of your items.") as video:
        return _menu_video(request, business_id, user, video, mime)


def _menu_video(request: Request, business_id: str, user: str, data: Any, said: str) -> dict:
    import uuid

    from app.api.routes.ai_credits import ai_credits
    from app.api.routes.shop_plans import plan_use
    from app.services import pos_menu_video
    from app.services.ai_credits import CreditsError

    mime = str(said or "video/mp4").lower()
    if mime not in pos_menu_video.VIDEO_MIMES:
        mime = "video/mp4"
    container: Any = request.app.state.container
    credits = ai_credits(container)
    ref = f"menuv:{uuid.uuid4().hex}"
    with plan_use(request, business_id, user, "video_catalogue", ref=ref) as use:
        if use.source == "off":  # shop plans not running: one credits use, as before
            try:
                credits.reserve(user, "photo_read", ref, business_id=business_id)
            except CreditsError as error:
                if error.code == "insufficient":
                    raise HTTPException(status_code=402, detail="AI_CREDITS_LOW") from None
                raise
        try:
            out = _call(_desk(request).parse_menu_video, business_id, user, data, mime,
                        getattr(container, "universal_image_service", None), pos_menu_video.voice_transcriber(container))
        except Exception:
            credits.release(user, ref)
            raise
        if not out.get("items"):
            use.empty()
            credits.release(user, ref)
    return out


class SiteIn(BaseModel):
    url: str = Field(min_length=4, max_length=500)


def _site(request: Request):
    from app.services.pos_site_import import PosSiteImport

    container: Any = request.app.state.container
    existing = getattr(container, "pos_site_import", None)
    desk = _desk(request)
    if existing is None or existing.store is not desk.store:
        existing = PosSiteImport(desk.store, desk)
        try:
            container.pos_site_import = existing
        except Exception:
            pass
    return existing


@router.post("/businesses/{business_id}/desk/menu/site")
def desk_menu_site(business_id: str, body: SiteIn, request: Request) -> dict:
    """Owner 2026-12-04: the shop's OWN website (no API) -> every item on it as a preview (Shopify / WooCommerce lists,
    else the sitemap's product pages), plus whether the site is proven his (his number or our code on it)."""
    return _call(_site(request).preview, business_id, _user(request, "desk-site", 10), body.url)


@router.post("/businesses/{business_id}/desk/menu/site/import")
def desk_menu_site_import(business_id: str, body: MenuImportIn, request: Request) -> dict:
    """The owner's yes for website items: only a verified own website; each item keeps its page for the daily re-read."""
    out = _call(_site(request).save, business_id, _user(request, "desk", 120), [i.model_dump() for i in body.items],
                body.rate_bp)
    try:
        from app.api.routes.pos import _online_sync

        _online_sync(request, business_id, None)
    except Exception:
        pass
    return out


class SaidQaIn(BaseModel):
    qa: List[Dict[str, str]] = Field(min_length=1, max_length=12)


@router.post("/businesses/{business_id}/desk/menu/video/qa")
def desk_menu_video_qa(business_id: str, body: SaidQaIn, request: Request) -> dict:
    """Owner 2026-12-04: what the seller SAID in the shop video (delivery places, warranty, timings ...) as question +
    answer, after his one yes -- buyers' questions are then answered from his own words."""
    from app.services.shop_follows import ShopFollows

    desk = _desk(request)
    return _call(ShopFollows(desk.store.db_path).add_said, business_id, _user(request, "desk", 60), body.qa)


@router.get("/businesses/{business_id}/desk/menu/site")
def desk_menu_site_status(business_id: str, request: Request) -> dict:
    return _call(_site(request).status, business_id, _user(request, "desk", 300))


def _photos(body: "MenuPhotoIn") -> list:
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
    return photos


@router.get("/businesses/{business_id}/barcode-lookup")
def product_lookup(business_id: str, request: Request, barcode: str = "") -> dict:
    """A scanned barcode -> the pack's name / brand / pack / MRP / photo from shops on ASKODOX, else Open Food Facts.
    Never another shop's selling price."""
    from app.services.product_master import ProductMaster

    user = _user(request, "product-lookup", 120)
    store = _store(request)

    def lookup() -> dict:
        with store._connect() as conn:
            store._require(conn, business_id, user, "products")
        found = ProductMaster(store.db_path).lookup(barcode)
        return {"found": bool(found), "item": found or None}

    return _call(lookup)


@router.get("/product-master/photo")
def product_master_photo(request: Request, ref: str = "") -> dict:
    """A shared PACK photo (barcoded items only) for the item previews of any signed-in shop person. JSON (the app's
    API client speaks JSON): base64 image + its type."""
    import base64

    from app.services.product_master import ProductMaster

    _user(request, "product-photo", 600)
    found = ProductMaster(_store(request).db_path).photo(ref)
    if not found:
        raise HTTPException(status_code=404, detail="No photo.")
    return {"image_base64": base64.b64encode(found[0]).decode("ascii"), "mime": found[1]}


@router.post("/businesses/{business_id}/desk/menu/import")
def desk_menu_import(business_id: str, body: MenuImportIn, request: Request) -> dict:
    out = _call(_desk(request).import_menu, business_id, _user(request, "desk", 120), [i.model_dump() for i in body.items], body.rate_bp)
    try:  # online listings follow the new prices
        from app.api.routes.pos import _online_sync

        _online_sync(request, business_id, None)
    except Exception:
        pass
    return out


@router.post("/businesses/{business_id}/desk/menu/{product_id}/availability")
def desk_availability(business_id: str, product_id: str, body: AvailabilityIn, request: Request) -> dict:
    return _call(_desk(request).set_availability, business_id, _user(request, "desk", 300), product_id, body.available)


@router.post("/businesses/{business_id}/desk/menu/{product_id}/today-only")
def desk_today_only(business_id: str, product_id: str, body: TodayOnlyIn, request: Request) -> dict:
    return _call(_desk(request).set_today_only, business_id, _user(request, "desk", 300), product_id, body.today_only)


@router.get("/order-desk/shops")
def desk_shop_search(request: Request, q: str = "") -> dict:
    """Find a shop by its name (the box beside the QR scanner): shops with a menu, open ones first."""
    _user(request, "desk-search", 120)
    return {"shops": _desk(request).search_shops(q[:60])}


@router.get("/shopping")
def askodox_shopping(request: Request, q: str = "", lat: Optional[float] = None, lng: Optional[float] = None) -> dict:
    """ASKODOX Shopping (owner 2026-11-18): businesses on ASKODOX first (by name or by what their menu has), then the
    affiliate store items that match what was searched. No Google / web / videos here -- that stays in the main chat."""
    from app.api.routes.affiliate_catalog import catalog
    from app.services import affiliate_catalog as ac

    _user(request, "shopping", 120)
    q = q[:80]
    near = (lat, lng) if lat is not None and lng is not None and -90 <= lat <= 90 and -180 <= lng <= 180 else None
    shops = _desk(request).shopping(q, near=near)  # owner 2026-11-19: nearest first when the place is known
    items: list = []
    if len(q.strip()) >= 2:
        try:
            items = [ac.result_row(i) for i in catalog(request.app.state.container).search(q, limit=8)]
        except Exception:  # a catalog problem never hides our shops
            items = []
    return {"query": q, "shops": shops, "items": items}


@router.get("/businesses/{business_id}/desk/qr")
def desk_qr(business_id: str, request: Request) -> dict:
    return _call(_desk(request).qr_codes, business_id, _user(request, "desk", 120))


@router.post("/businesses/{business_id}/quick-bill")
def quick_bill(business_id: str, body: QuickBillIn, request: Request) -> dict:
    """The calculator bill as a REAL bill: items, rate, GST only for a registered shop, advance and pending."""
    from app.services.pos_quick_bill import PosQuickBill

    return _call(PosQuickBill(_store(request)).make, business_id, _user(request, "pos-quick", 120), body.model_dump())


# ---------------------------------------------------------------- bills: send, pay later, history, customer inbox
def _bills(request: Request):
    from app.api.routes.payment_methods import payment_methods
    from app.services.pos_bills import PosBills
    from app.services.push_service import push_service

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_bills", None)
    if existing is None or existing.store is not store:
        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)

        methods = payment_methods(container)

        def pay_to(owner: str, amount_paise: int, note: str, ref: str) -> List[Dict[str, Any]]:
            return methods.pay_to(owner, amount=amount_paise / 100.0, note=note, reference=ref)

        existing = PosBills(store, notify=notify, pay_to=pay_to)
        try:
            container.pos_bills = existing
        except Exception:
            pass
    return existing


class BillSendIn(BaseModel):
    phone: str = Field(min_length=10, max_length=20)


class BillSettleIn(BaseModel):
    pay: str = Field(default="cash", max_length=20)
    amount_paise: int = Field(default=0, ge=0, le=10_00_00_000_00)
    client_txn_id: str = Field(min_length=8, max_length=64)


class SaysPaidIn(BaseModel):
    app: str = Field(default="", max_length=20)


@router.post("/businesses/{business_id}/bills/{invoice_id}/send")
def bill_send(business_id: str, invoice_id: str, body: BillSendIn, request: Request) -> dict:
    """The bill to the customer's number: their ASKODOX inbox when they use the app, else a WhatsApp text + link."""
    from app.api.routes.partners import customer_base

    return _call(_bills(request).send, business_id, _user(request, "bill-send", 120), invoice_id, body.phone,
                 base_url=customer_base(request))


@router.post("/businesses/{business_id}/bills/{invoice_id}/settle")
def bill_settle(business_id: str, invoice_id: str, body: BillSettleIn, request: Request) -> dict:
    user = _user(request, "bill-settle", 120)
    out = _call(_bills(request).settle, business_id, user, invoice_id, body.pay, body.amount_paise, body.client_txn_id)
    try:  # owner 2026-12-12: the order behind this bill moves to Handed over / Delivered / Done by itself
        _desk(request).money_in_for_bill(business_id, user, invoice_id)
    except Exception:
        pass
    return out


class ChatBillIn(BaseModel):
    text: str = Field(min_length=1, max_length=400)
    te: bool = True


@router.post("/chat-bill")
def chat_bill(body: ChatBillIn, request: Request) -> dict:
    """Main chat, owner 2026-11-19: item NUMBERS said by a shop's own staff -> the bill preview from the shop's own
    numbered items (no AI call, no guessed items). ``card`` is null when the words are not a number bill or the caller
    sells in no shop -- the chat then answers normally. The real bill = ``/businesses/{id}/quick-bill``."""
    from app.services.pos_chat_bill import PosChatBill, parse, reply_text

    if not parse(body.text):
        return {"card": None}
    card = _call(PosChatBill(_store(request)).card, _user(request, "chat-bill", 120), body.text)
    if card is None:
        return {"card": None}
    return {"card": card, "reply": reply_text(card, body.te)}


class CalcBillIn(BaseModel):
    text: str = Field(min_length=1, max_length=600)
    te: bool = True
    asked: bool = False  # the chat's own question is open: these words answer it


def _chat_calc(request: Request):
    from app.services.chat_calc import ChatCalc

    container: Any = request.app.state.container
    existing = getattr(container, "chat_calc", None)
    if existing is None:
        existing = ChatCalc(container.settings.database_path)
        try:
            container.chat_calc = existing
        except Exception:
            pass
    return existing


@router.post("/calc-bill")
def calc_bill(body: CalcBillIn, request: Request) -> dict:
    """Main chat, owner 2026-11-30: a sum or item list said by anyone -> the answer AND a ready bill saved in the
    person's name (no AI call, paise arithmetic). Only the one missing rate / amount is asked; the next message that
    gives it finishes the bill. ``card`` null + no ``reply`` = not a sum -- the chat answers normally."""
    user = _user(request, "calc-bill", 120)
    from app.services import make_intent
    from app.services.chat_sop import ChatSop

    if make_intent.wants_creation(body.text):
        # "పోస్టర్ / ఫోటో / design / price list తయారు చేయి" (owner 2026-12-03): never a bill -- the assistant answers.
        return {"card": None}

    container: Any = request.app.state.container
    sop = getattr(container, "chat_sop", None)
    if sop is None or sop.path != container.settings.database_path:
        sop = ChatSop(container.settings.database_path)
        try:
            container.chat_sop = sop
        except Exception:
            pass
    # Standard measures (SOP) first: "బిర్యానీ 3 ప్లేట్లకి కొలతలు" -> the person's own sheet, scaled.
    out = sop.solve(user, body.text, body.te) or _chat_calc(request).solve(user, body.text, body.te, body.asked)
    if out is None:
        return {"card": None}
    if not _bill_was_asked(container, user, body, out):
        _chat_calc(request).drop(user, str(out["card"].get("id") or ""))  # the bill that waits for a yes goes; the chat's AI answers instead
        return {"card": None}
    return _with_pay(request, user, out)


def _bill_was_asked(container: Any, user: str, body: CalcBillIn, out: dict) -> bool:
    """Staff and testers: the card is read again before it goes out (owner 2026-12-29). False = two looks say no bill was asked for."""
    from app.services import answer_checker as checker

    try:
        if not checker.for_them(container, user):
            return True
        now = checker.begin(container, user, asked=body.text, history=[{"role": "app", "text": "(the chat's own question was still open)"}] if body.asked else [],
                            decision={"reply": out.get("reply"), "action": "calc_bill", "card": out.get("card"), "source": "universal_ai"}, language="te" if body.te else "en")
        card = out.get("card")
        if now is None or not isinstance(card, dict) or card.get("kind") != "calc_bill" or card.get("saved") or not now.wait(checker.BILL_SECONDS):
            return True
        if now.fix and now.kind in ("did_wrong", "misread"):
            checker.told(container.settings.database_path, now.row, "before")
            return False
    except Exception:
        logging.getLogger(__name__).warning("calc-bill: answer check not done", exc_info=True)
    return True


def _with_pay(request: Request, user: str, out: dict) -> dict:
    card = out.get("card")
    if card and card.get("kind") == "calc_bill":
        try:
            from app.api.routes.payment_methods import payment_methods

            card["pay"] = payment_methods(request.app.state.container).pay_to(
                user, amount=card["total_paise"] / 100, note="ASKODOX bill", reference=card["id"])
        except Exception:
            card["pay"] = []
    return out


class CalcBillConfirmIn(BaseModel):
    id: str = Field(min_length=1, max_length=40)
    save: bool = True
    te: bool = True


@router.post("/calc-bill/confirm")
def calc_bill_confirm(body: CalcBillConfirmIn, request: Request) -> dict:
    """The bill card's Save / Don't save (owner 2026-12-03: nothing is saved without the person's yes). 409 when that
    bill no longer waits (30 minutes passed, or a newer sum replaced it)."""
    user = _user(request, "calc-bill", 120)
    out = _chat_calc(request).confirm(user, body.id, body.save, body.te)
    if out is None:
        raise HTTPException(status_code=409, detail="calc_bill_expired")
    return _with_pay(request, user, out)


@router.post("/businesses/{business_id}/bills/{invoice_id}/printed")
def bill_printed(business_id: str, invoice_id: str, request: Request) -> dict:
    """The phone printed this bill; history stops flagging it as "print pending"."""
    return _call(_bills(request).mark_printed, business_id, _user(request, "bill-printed", 300), invoice_id)


@router.get("/businesses/{business_id}/bills")
def bill_history(business_id: str, request: Request, date_from: str = "", date_to: str = "", due: bool = False,
                 q: str = "", customer: str = "", skip: int = 0, before: str = "", sums: bool = False) -> dict:
    return _call(_bills(request).history, business_id, _user(request, "bills", 300), date_from=date_from[:10],
                 date_to=date_to[:10], only_due=due, query=q[:40], customer_id=customer[:80], skip=skip, before=before[:80], sums=sums)


@router.get("/me/bills")
def my_bills(request: Request) -> dict:
    """Bills shops sent to the signed-in person's number, with the shop's own UPI pay link for any balance."""
    bills = _call(_bills(request).my_bills, _user(request, "my-bills", 300))
    try:  # the date the person gave for a pending bill ("I will pay on ...")
        given = dues_followup(request.app.state.container, _store(request), _bills(request)).promises(
            [b["invoice_id"] for b in bills if int(b.get("due_paise") or 0) > 0])
        for b in bills:
            b["promised_date"] = given.get(b["invoice_id"], "")
    except Exception:
        pass
    return {"bills": bills}


@router.post("/me/bills/{token}/paid")
def my_bill_paid(token: str, body: SaysPaidIn, request: Request) -> dict:
    _user(request, "my-bills", 60)
    return _call(_bills(request).customer_says_paid, token, body.app)


class PromiseIn(BaseModel):
    date: str


def dues_followup(container: Any, store: Any, bills: Any):
    from app.services.pos_dues_followup import PosDuesFollowup
    from app.services.push_service import push_service

    existing = getattr(container, "pos_dues_followup", None)
    if existing is None or existing.store is not store:
        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)

        existing = PosDuesFollowup(store, bills, notify=notify)
        try:
            container.pos_dues_followup = existing
        except Exception:
            pass
    return existing


def _dues_with_auto(request: Request):
    """The follow-up with today's automatic-WhatsApp state (staff setting + template may change at any time)."""
    from app.services.pos_dues_followup import auto_whatsapp

    followup = dues_followup(request.app.state.container, _store(request), _bills(request))
    try:
        followup.whatsapp, followup.auto, followup.base_url = auto_whatsapp(request.app.state.container)
    except Exception:
        pass  # the list still works; automatic sending just shows as not available
    return followup


@router.post("/me/bills/{token}/promise")
def my_bill_promise(token: str, body: PromiseIn, request: Request) -> dict:
    """The customer's own answer to a baaki reminder: the date they will pay (the shop is told; reminders wait)."""
    user = _user(request, "my-bills", 60)
    return _call(dues_followup(request.app.state.container, _store(request), _bills(request)).promise, user, token,
                 body.date[:10])


class DueDateIn(BaseModel):
    date: str


@router.get("/businesses/{business_id}/dues/reminders")
def dues_reminders(business_id: str, request: Request) -> dict:
    """Owner 2026-11-20: today's baaki reminders (3 days before the pay date .. the date) with the WhatsApp text ready."""
    from app.api.routes.partners import customer_base

    return _call(_dues_with_auto(request).reminders, business_id, _user(request, "dues", 120),
                 base_url=customer_base(request))


class DueAutoIn(BaseModel):
    on: bool


@router.put("/businesses/{business_id}/dues/auto")
def dues_set_auto(business_id: str, body: DueAutoIn, request: Request) -> dict:
    """Owner 2026-11-25: the shop OWNER's switch -- ASKODOX may send the day's baaki reminders on WhatsApp by itself."""
    return _call(_dues_with_auto(request).set_auto, business_id, _user(request, "dues-auto", 30), body.on)


@router.put("/businesses/{business_id}/dues/{invoice_id}/date")
def dues_set_date(business_id: str, invoice_id: str, body: DueDateIn, request: Request) -> dict:
    """The shop sets / changes a baaki bill's pay date (the reminder days start again from it)."""
    return _call(dues_followup(request.app.state.container, _store(request), _bills(request)).set_date, business_id,
                 _user(request, "dues-date", 120), invoice_id, body.date[:10])


@router.post("/businesses/{business_id}/dues/{invoice_id}/sent")
def dues_mark_sent(business_id: str, invoice_id: str, request: Request) -> dict:
    """The owner sent today's WhatsApp reminder for this bill."""
    return _call(dues_followup(request.app.state.container, _store(request), _bills(request)).mark_sent, business_id,
                 _user(request, "dues-sent", 300), invoice_id)


@router.post("/businesses/{business_id}/dues/{invoice_id}/call")
def dues_call(business_id: str, invoice_id: str, request: Request) -> dict:
    """Owner 2026-12-02: a baaki reminder as an ASKODOX call to a customer who is on ASKODOX (free, no AI).
    Counts as today's reminder for the bill. A customer not on ASKODOX -> 404 not_on_askodox (use WhatsApp)."""
    from app.api.routes.app_calls import _calls
    from app.services.app_calls import CallError, callee_for_phone

    user = _user(request, "dues-call", 60)
    follow = dues_followup(request.app.state.container, _store(request), _bills(request))
    store = _store(request)
    with store._connect() as conn:
        _call(store._require, conn, business_id, user, "sell")  # said as "not allowed", it was a server error (full audit 2026-12-28)
        inv = conn.execute("SELECT * FROM pos_invoices WHERE id = ? AND business_id = ?", (invoice_id, business_id)).fetchone()
        if inv is None:
            raise HTTPException(status_code=404, detail="Bill not found.")
        due = follow.bills._due(conn, inv)
        phone = follow._phone_of(conn, inv)
        biz = store._business_row(conn, business_id)
        customer = callee_for_phone(conn, phone) if phone else ""
    if due <= 0:
        raise HTTPException(status_code=409, detail={"code": "paid", "message": "This bill is already paid."})
    rupees = f"{due // 100}" + (f".{due % 100:02d}" if due % 100 else "")
    text = (f"నమస్తే. {biz['name']} నుంచి ASKODOX Answer. బిల్లు {inv['number']} మీద మీ బాకీ {rupees} రూపాయలు ఉంది. "
            f"కింద 'కట్టు' నొక్కి కట్టొచ్చు, లేదా ఎప్పుడు కడతారో తేదీ చెప్పొచ్చు. "
            f"Hello, ASKODOX Answer for {biz['name']}: Rs {rupees} is due on bill {inv['number']}.")
    try:
        call = _calls(request).remind(user, customer, shop=str(biz["name"]), text=text, business_id=business_id)
    except CallError as error:
        raise HTTPException(status_code=error.status, detail={"code": error.code, "message": error.message})
    _call(follow.mark_sent, business_id, user, invoice_id)
    return {"call": call}


class ReserveIn(BaseModel):
    table_id: str
    at: str
    people: int = 2
    name: str = ""
    note: str = ""
    client_txn_id: str = ""


class ReservationStatusIn(BaseModel):
    status: str


def _reservations(request: Request):
    from app.services.pos_reservations import PosReservations
    from app.services.push_service import push_service

    container: Any = request.app.state.container
    store = _store(request)
    existing = getattr(container, "pos_reservations", None)
    if existing is None or existing.store is not store:
        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)

        existing = PosReservations(store, notify=notify)
        try:
            container.pos_reservations = existing
        except Exception:
            pass
    return existing


@router.get("/order-desk/{business_id}/tables/free")
def free_tables(business_id: str, at: str, request: Request, people: int = 2) -> dict:
    """Tables that are free around a time (for reserving ahead)."""
    _user(request, "table-res", 120)
    return _call(_reservations(request).free_tables, business_id, at, people)


@router.post("/order-desk/{business_id}/reservations")
def reserve_table(business_id: str, body: ReserveIn, request: Request) -> dict:
    return _call(_reservations(request).book, _user(request, "table-res-book", 20), business_id, body.model_dump())


@router.get("/me/reservations")
def my_reservations(request: Request) -> dict:
    return {"reservations": _call(_reservations(request).mine, _user(request, "table-res", 120))}


@router.post("/me/reservations/{reservation_id}/cancel")
def cancel_my_reservation(reservation_id: str, request: Request) -> dict:
    return _call(_reservations(request).cancel_mine, _user(request, "table-res", 120), reservation_id)


@router.get("/businesses/{business_id}/reservations")
def shop_reservations(business_id: str, request: Request) -> dict:
    return {"reservations": _call(_reservations(request).for_business, business_id, _user(request, "table-res", 120))}


@router.post("/businesses/{business_id}/reservations/{reservation_id}/status")
def shop_reservation_status(business_id: str, reservation_id: str, body: ReservationStatusIn, request: Request) -> dict:
    return _call(_reservations(request).set_status, business_id, _user(request, "table-res", 120), reservation_id, body.status)


bill_page_router = APIRouter(tags=["POS"])


def _rupees(paise: int) -> str:
    return f"₹{paise // 100:,}" if paise % 100 == 0 else f"₹{paise / 100:,.2f}"


def _day_here(at: Any) -> str:
    """The day in India: a bill made at 1 at night is kept as the evening before in world time."""
    from app.services.pos_store import IST

    return datetime.fromisoformat(str(at)).astimezone(IST).date().isoformat()


@bill_page_router.get("/b/{token}")
def bill_page(token: str, request: Request):
    """Public page of ONE bill (the unguessable link the shop sent on WhatsApp): items, total, and a button that
    opens the customer's own UPI app for the balance. Read-only; money goes straight to the shop."""
    import html as _html

    from fastapi.responses import HTMLResponse

    bill = _bills(request).public(token)
    if bill is None:
        return HTMLResponse("<h3>This bill link is not valid · ఈ బిల్లు లింక్ సరైనది కాదు.</h3>", status_code=404)
    esc = _html.escape
    M = "#9d1d5a"

    def qty(l: Dict[str, Any]) -> str:
        q = l["qty_milli"] / 1000
        return f"{q:g} {esc(str(l.get('unit') or ''))}".strip() if l.get("unit") not in (None, "", "pcs", "plate") else f"{q:g}"

    lines = bill.get("paper_lines") or bill["lines"]
    rows = "".join(
        f'<tr><td>{esc(str(l["name"]))}</td><td class="c">{qty(l)}</td>'
        f'<td class="r">{_rupees(int(l.get("rate_paise") or 0)) if l.get("rate_paise") else ""}</td>'
        f'<td class="r">{_rupees(int(l["amount_paise"] or 0))}</td></tr>' for l in lines)
    kind = bill.get("bill_kind") or ("credit" if bill["due_paise"] > 0 else "cash")
    title = {"cash": "క్యాష్ బిల్లు", "online": "ఆన్‌లైన్ బిల్లు", "mixed": "క్యాష్ + ఆన్‌లైన్ బిల్లు",
             "credit": "క్రెడిట్ బిల్లు", "part": "బిల్లు (కొంత బాకీ)"}.get(kind, "బిల్లు")
    tax = (f'<div class="k"><span>GST</span><span>{_rupees(int(bill.get("tax_paise") or 0))}</span></div>'
           if bill.get("gst") else '<div class="k"><span>GST</span><span>లేదు</span></div>')
    disc = (f'<div class="k"><span>తగ్గింపు</span><span>−{_rupees(int(bill["discount_paise"]))}</span></div>'
            if bill.get("discount_paise") else "")
    apps = ", ".join(bill.get("online_apps") or [])
    paid = ""
    if bill.get("cash_paise"):
        paid += f'<div class="k"><span>క్యాష్</span><b>{_rupees(int(bill["cash_paise"]))}</b></div>'
    if bill.get("online_paise"):
        paid += f'<div class="k"><span>ఆన్‌లైన్{(" (" + esc(apps) + ")") if apps else ""}</span><b>{_rupees(int(bill["online_paise"]))}</b></div>'
    if bill["due_paise"] > 0:
        paid += f'<div class="k due"><span>బాకీ (ఇంకా కట్టాలి)</span><b>{_rupees(bill["due_paise"])}</b></div>'
    upi = next((m.get("upi_link") for m in bill["pay"] if m.get("upi_link")), "")
    if bill["status"] == "cancelled":
        action = '<p class="m">ఈ బిల్లు రద్దు అయింది (సవరించిన బిల్ వేరే నంబర్‌తో వస్తుంది) · This bill was cancelled.</p>'
    elif bill["due_paise"] <= 0:
        action = '<p class="ok">కట్టారు ✓ Paid</p>'
    elif upi:
        action = (f'<a class="b" href="{esc(upi, quote=True)}">UPI లో {_rupees(bill["due_paise"])} కట్టండి · Pay</a>'
                  '<p class="m">PhonePe / Google Pay / Paytm / BHIM / మీ బ్యాంక్ యాప్ — మొత్తం ముందే నిండి ఉంటుంది. '
                  'డబ్బు నేరుగా షాప్‌కి వెళ్తుంది; ASKODOX పట్టుకోదు.</p>')
    else:
        action = f'<p class="m">కట్టాల్సింది {_rupees(bill["due_paise"])} — షాప్‌లో కట్టండి · Pay at the shop.</p>'
    shop_line = " · ".join(x for x in [esc(bill.get("shop_category") or ""), esc(bill.get("shop_address") or "")] if x)
    gst_line = (f'GSTIN: {esc(bill["shop_gstin"])}' if bill.get("shop_gstin") else "GST లేదు")
    phone = f'Cell: {esc(bill.get("shop_phone") or "")} · ' if bill.get("shop_phone") else ""
    who = esc(bill.get("customer_name") or "")
    from app.api.routes.pos_returns import bill_page_block

    if bill["status"] != "cancelled":
        action += bill_page_block(request, token)
    page = ('<!doctype html><html lang="te"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,'
            'initial-scale=1"><title>' + esc(bill["shop"]) + ' · ' + esc(str(bill["number"])) + '</title><style>'
            'body{font-family:system-ui,sans-serif;background:#f3f4f6;margin:0;padding:12px;color:#1f1f1f}'
            f'.p{{background:#fff;border:2px solid {M};border-radius:6px;max-width:460px;margin:8px auto;padding-bottom:10px}}'
            f'.top{{display:flex;justify-content:space-between;padding:6px 10px;color:{M};font-weight:800;font-size:13px}}'
            f'.hd{{background:#fce9f1;text-align:center;padding:10px;border-top:1px solid {M};border-bottom:1px solid {M}}}'
            f'.hd h1{{margin:0;font-size:22px;color:{M}}}.hd div{{font-size:12.5px}}'
            f'.cu{{padding:8px 10px;border-bottom:1px dotted {M};font-size:14px}}'
            'table{width:100%;border-collapse:collapse;font-size:14px}td{padding:6px 8px}'
            f'th{{color:{M};text-align:left;padding:6px 8px;border-bottom:1px solid {M};font-size:13px}}'
            '.c{text-align:center}.r{text-align:right}'
            f'.tot{{margin:4px 10px 0;border-top:1px solid {M};padding-top:4px;font-size:14px}}'
            '.k{display:flex;justify-content:space-between;padding:2px 0}'
            f'.g{{font-weight:900;font-size:17px;color:{M}}}.pay{{margin:8px 10px 0;background:#faf5f8;border-radius:6px;padding:6px 8px}}'
            '.due{color:#b45309}.b{display:block;background:#2f5bd3;color:#fff;padding:14px;border-radius:12px;'
            'text-decoration:none;font-weight:700;margin:12px 10px 0;text-align:center}.m{color:#5b6475;font-size:13px;margin:8px 10px}'
            '.ok{color:#1f7a4a;font-weight:700;font-size:17px;margin:10px}'
            f'.f{{text-align:center;font-size:11.5px;color:{M};padding-top:8px}}@media print{{.b{{display:none}}}}</style></head><body>'
            '<div class="p"><div class="top"><span>నెం. ' + esc(str(bill["number"])) + '</span><span>' + title + '</span><span>'
            + esc(_day_here(bill["issued_at"])) + '</span></div><div class="hd"><h1>' + esc(bill["shop"]) + '</h1>'
            + (f'<div>{shop_line}</div>' if shop_line else '') + f'<div><b>{phone}{gst_line}</b></div></div>'
            + (f'<div class="cu">శ్రీ <b>{who}</b></div>' if who else '')
            + '<table><tr><th>ఐటమ్</th><th class="c">పరిమాణం</th><th class="r">రేటు</th><th class="r">మొత్తం</th></tr>'
            + rows + '</table><div class="tot">' + disc + tax
            + (f'<div class="k"><span>రౌండ్ ఆఫ్</span><span>{_rupees(int(bill["round_off_paise"]))}</span></div>' if bill.get("round_off_paise") else "")
            + '<div class="k g"><span>మొత్తం · Total</span><span>' + _rupees(bill["total_paise"]) + '</span></div></div>'
            + (f'<div class="f">{esc(bill["gst_note"])}</div>' if bill.get("gst_note") else "")
            + (f'<div class="pay">{paid}</div>' if paid else '') + action
            + '<div class="f">ధన్యవాదాలు · ASKODOX ద్వారా పంపిన బిల్లు</div></div></body></html>')
    return HTMLResponse(page, headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer",
                                       "X-Robots-Tag": "noindex"})


class FillFieldIn(BaseModel):
    key: str = Field(max_length=60)
    label: str = Field(default="", max_length=80)
    # Any box kind the app knows (place / time / money / count / search ...): the service maps unknown ones to text
    # (owner phone 2026-12-09: a "place" box got a raw 422 pattern error in the eye line).
    kind: str = Field(default="text", pattern="^[a-z_]{1,20}$")
    options: List[str] = Field(default_factory=list, max_length=20)
    value: str = Field(default="", max_length=200)


class FormFillIn(BaseModel):
    fields: List[FillFieldIn] = Field(min_length=1, max_length=40)
    text: str = Field(default="", max_length=600)
    locale: str = Field(default="te", max_length=8)
    # "fill" = the person tapped "fill it for me" (owner 2026-12-08: people do not know what to say).
    want: str = Field(default="", pattern="^(|fill|records)$")


@router.post("/form-fill")
def form_fill(body: FormFillIn, request: Request) -> dict:
    """One mic at the bottom of a page: the words become the page's box values (model maps, rules check)."""
    from app.api.routes.pos import _phraser
    from app.services import form_fill as service

    user = _user(request, "form-fill", 60)
    if body.want not in ("fill", "records") and not body.text.strip():
        return {"values": {}, "used_ai": False, "intent": "values", "guesses": {}, "from_records": [], "hints": {}}
    if body.want == "records":  # page opened: own records only, no model, no credits
        out = service.fill([f.model_dump() for f in body.fields], "", locale=body.locale, want="records",
                           known=_known_about(request, user, body.locale, page_open=True))
        return {k: out[k] for k in ("values", "used_ai", "intent", "guesses", "from_records", "hints")}
    phrase, metered = _phraser(request, body.locale)
    if metered and metered.get("blocked"):
        phrase = None
    known = _known_about(request, user, body.locale) if body.want == "fill" or service.asks_to_fill(body.text) else {}
    out = service.fill([f.model_dump() for f in body.fields], body.text, locale=body.locale, phrase=phrase,
                       want=body.want, known=known)
    return {"values": out["values"], "used_ai": out["used_ai"], "intent": out["intent"],
            "guesses": out["guesses"], "from_records": out["from_records"], "hints": out["hints"]}


def _known_about(request: Request, user: str, locale: str, page_open: bool = False) -> dict:
    """The caller's OWN records for "fill it for me": profile, their shops, what they told the chat. Best effort."""
    from app.services import form_fill as service

    container = request.app.state.container
    db = container.settings.database_path
    profile, shops, memory = {}, [], []
    try:
        from app.repositories.user_profile_repository import UserProfileRepository

        profile = UserProfileRepository(db).get(user)
    except Exception:
        pass
    try:
        shops = _store(request).my_businesses(user)
    except Exception:
        pass
    try:
        from app.services import memory_facts, profile_memory

        if profile_memory.enabled(db, user):
            memory = memory_facts.facts(db, user)
    except Exception:
        pass
    known = service.known_facts(profile, shops, memory, te=str(locale or "").startswith("te"))
    if page_open and shops:
        # Owner phone 2026-12-16: "+ a new shop" came up with his OLD shop's name in the box. A shop that exists shows
        # its own name, so an EMPTY shop-name box on page open is a NEW shop: never the old one's name.
        known.pop("shop_name", None)
    return known


# ------------------------------------------------------------------------------------------- table service requests
@router.get("/order-desk/mine/{order_id}/requests")
def my_requests(order_id: str, request: Request) -> dict:
    return _call(_desk(request).requests.for_order, _user(request, "desk", 300), order_id)


@router.post("/order-desk/mine/{order_id}/requests")
def ask_service(order_id: str, body: AskIn, request: Request) -> dict:
    """Water / extra gravy / onions / bring the bill / call the waiter -- tapped from the shop's list or said in words."""
    return _call(_desk(request).requests.ask, _user(request, "desk", 120), order_id, body.kinds, body.text, body.qty)


@router.post("/order-desk/requests/{request_id}/cancel")
def cancel_service(request_id: str, request: Request) -> dict:
    return _call(_desk(request).requests.cancel_mine, _user(request, "desk", 120), request_id)


@router.get("/businesses/{business_id}/desk/requests")
def desk_requests(business_id: str, request: Request) -> dict:
    return _call(_desk(request).requests.open_list, business_id, _user(request, "desk", 600))


@router.post("/businesses/{business_id}/desk/requests/{request_id}/done")
def desk_request_done(business_id: str, request_id: str, request: Request) -> dict:
    return _call(_desk(request).requests.done, business_id, _user(request, "desk", 300), request_id)


# ------------------------------------------------------------------------------------------- table watch (QR only)
@router.get("/businesses/{business_id}/desk/table-watch")
def table_watch(business_id: str, request: Request) -> dict:
    return _call(_watch(request).watch, business_id, _user(request, "desk", 600))


@router.post("/businesses/{business_id}/desk/table-watch/{table_id}/seen")
def table_watch_seen(business_id: str, table_id: str, request: Request) -> dict:
    return _call(_watch(request).seen, business_id, _user(request, "desk", 300), table_id)


@router.post("/businesses/{business_id}/desk/table-watch/{table_id}/free")
def table_watch_free(business_id: str, table_id: str, request: Request) -> dict:
    return _call(_watch(request).free, business_id, _user(request, "desk", 300), table_id)


@router.post("/businesses/{business_id}/desk/table-watch/{table_id}/clean")
def table_watch_clean(business_id: str, table_id: str, request: Request) -> dict:
    return _call(_watch(request).clean, business_id, _user(request, "desk", 300), table_id)


@router.get("/businesses/{business_id}/desk/table-report")
def table_report(business_id: str, request: Request, days: int = 1) -> dict:
    return _call(_watch(request).report, business_id, _user(request, "desk", 120), days)


class TableWaitIn(BaseModel):
    name: str = Field(default="", max_length=60)
    people: int = Field(default=2, ge=1, le=30)
    phone: str = Field(default="", max_length=20)


class TableWaitCallIn(BaseModel):
    table_id: str = Field(min_length=1, max_length=64)


@router.post("/businesses/{business_id}/desk/table-wait")
def table_wait_add(business_id: str, body: TableWaitIn, request: Request) -> dict:
    return _call(_watch(request).wait_add, business_id, _user(request, "desk", 120), body.name, body.people, body.phone)


@router.post("/businesses/{business_id}/desk/table-wait/{wait_id}/call")
def table_wait_call(business_id: str, wait_id: str, body: TableWaitCallIn, request: Request) -> dict:
    return _call(_watch(request).wait_call, business_id, _user(request, "desk", 120), wait_id, body.table_id)


@router.post("/businesses/{business_id}/desk/table-wait/{wait_id}/seat")
def table_wait_seat(business_id: str, wait_id: str, request: Request) -> dict:
    return _call(_watch(request).wait_seat, business_id, _user(request, "desk", 120), wait_id)


@router.post("/businesses/{business_id}/desk/table-wait/{wait_id}/left")
def table_wait_left(business_id: str, wait_id: str, request: Request) -> dict:
    return _call(_watch(request).wait_left, business_id, _user(request, "desk", 120), wait_id)


@router.get("/businesses/{business_id}/desk/request-settings")
def desk_request_settings(business_id: str, request: Request) -> dict:
    return _call(_desk(request).requests.settings, business_id, _user(request, "desk", 120))


@router.put("/businesses/{business_id}/desk/request-settings")
def desk_request_settings_save(business_id: str, body: RequestSettingsIn, request: Request) -> dict:
    custom = None if body.custom is None else [c.model_dump() for c in body.custom]
    return _call(_desk(request).requests.set_settings, business_id, _user(request, "desk", 120), body.off, custom)


# ------------------------------------------------------------------------------------------- menu sort (owner 2026-11-17)
class MenuSortRowIn(BaseModel):
    id: str = Field(max_length=60)
    menu_group: str = Field(default="", max_length=40)
    food_type: str = Field(default="", pattern="^(|veg|nonveg|egg)$")
    name: Optional[str] = Field(default=None, max_length=120)
    item_no: Optional[int] = Field(default=None, ge=1, le=99999)


class MenuSortApplyIn(BaseModel):
    items: List[MenuSortRowIn] = Field(min_length=1, max_length=300)


def _menu_sort_jobs(request: Request):
    from app.services.pos_menu_sort import MenuSortJobs

    container: Any = request.app.state.container
    jobs = getattr(container, "pos_menu_sort_jobs", None)
    if jobs is None:
        jobs = MenuSortJobs()
        try:
            container.pos_menu_sort_jobs = jobs
        except Exception:
            pass
    return jobs


def _menu_sort_input(request: Request, business_id: str, user: str):
    store = _store(request)
    with store._connect() as conn:
        _call(store._require, conn, business_id, user, "products")
    items = _call(_desk(request).menu_admin, business_id, user)["items"]
    service = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    if service is None or not hasattr(service, "write_text"):
        raise HTTPException(503, "The AI helper is not available right now. Set sections by hand with ✏.")
    rows = [{"id": i["id"], "name": i["name"], "menu_group": i.get("menu_group", ""),
             "food_type": i.get("food_type", "")} for i in items][:300]
    return rows, service.write_text


@router.post("/businesses/{business_id}/desk/menu/sort")
def menu_sort(business_id: str, request: Request, background: bool = False, lang: str = "te") -> dict:
    """Preview only: the model reads the item NAMES and proposes sections + veg / non-veg. Nothing is saved.
    ``background=1`` (owner 2026-11-23): starts the reading and answers at once; GET gives the state, a notification
    says when it is ready. Without it (older apps) the answer waits for the reading, as before."""
    from app.services.pos_menu_sort import sort_menu

    user = _user(request, "menu-sort", 10)
    rows, write_text = _menu_sort_input(request, business_id, user)
    if not background:
        out = sort_menu(rows, write_text)
        if not out["read"]:
            raise HTTPException(503, "Could not read the menu just now. Try again in a minute.")
        return out
    desk = _desk(request)
    te = lang != "en"

    def done(view: dict) -> None:
        ok = view.get("status") == "done"
        n = len(view.get("items") or [])
        title = (("మెనూ సర్దడం అయింది ✓" if te else "Menu sorted ✓") if ok
                 else ("మెనూ చదవలేకపోయాను" if te else "Could not read the menu"))
        body = ((f"{n} ఐటమ్స్ — చూసి సేవ్ చేయండి" if te else f"{n} items — check and save") if ok
                else ("ఒక నిమిషం ఆగి మళ్ళీ నొక్కండి" if te else "Try again in a minute"))
        desk.notify(user, title, body, f"/biz/{business_id}/menu/sort", f"menu_sort:{business_id}:{int(view.get('seconds', 0))}:{n}")

    return _menu_sort_jobs(request).start(business_id, lambda: sort_menu(rows, write_text), done)


@router.get("/businesses/{business_id}/desk/menu/sort")
def menu_sort_state(business_id: str, request: Request) -> dict:
    user = _user(request, "menu-sort-state", 120)
    store = _store(request)
    with store._connect() as conn:
        _call(store._require, conn, business_id, user, "products")
    return _menu_sort_jobs(request).get(business_id)


@router.post("/businesses/{business_id}/desk/menu/sort/apply")
def menu_sort_apply(business_id: str, body: MenuSortApplyIn, request: Request) -> dict:
    user = _user(request, "menu-sort", 20)
    _menu_sort_jobs(request).clear(business_id)
    store = _store(request)
    saved = 0
    for row in body.items:
        change = {"menu_group": row.menu_group, "food_type": row.food_type}
        if row.name and row.name.strip():
            change["name"] = row.name.strip()
        _call(store.update_product, business_id, user, row.id, change)
        if row.item_no:
            # The printed menu number becomes the item number, unless another item of this shop already has it.
            with store._connect() as conn:
                taken = conn.execute("SELECT 1 FROM pos_products WHERE business_id = ? AND item_no = ? AND id != ?",
                                     (business_id, row.item_no, row.id)).fetchone()
                if not taken:
                    conn.execute("UPDATE pos_products SET item_no = ? WHERE id = ? AND business_id = ?",
                                 (row.item_no, row.id, business_id))
        saved += 1
    _menu_sort_jobs(request).clear(business_id)  # the preview is used: reopening the page reads afresh
    return {"saved": saved}


# ------------------------------------------------------------------------------------------- ratings, reviews, shop page
class RateIn(BaseModel):
    shop: Optional[int] = Field(default=None, ge=1, le=5)
    items: Dict[str, int] = Field(default_factory=dict)
    later: bool = False


class ReviewPhotoIn(BaseModel):
    data: str = Field(max_length=600_000)
    mime: str = Field(default="image/jpeg", max_length=20)


class ReviewIn(BaseModel):
    stars: int = Field(ge=1, le=5)
    text: str = Field(default="", max_length=800)
    photos: List[ReviewPhotoIn] = Field(default_factory=list, max_length=3)


class ReplyIn(BaseModel):
    text: str = Field(max_length=400)


class WelcomeIn(BaseModel):
    enabled: Optional[bool] = None
    hello: Optional[str] = Field(default=None, max_length=160)
    again: Optional[str] = Field(default=None, max_length=160)
    thanks: Optional[str] = Field(default=None, max_length=160)


@router.get("/order-desk/mine/{order_id}/rate")
def rate_ask(order_id: str, request: Request) -> dict:
    return {"ask": _call(_desk(request).ratings.ask, _user(request, "rate", 120), order_id)}


@router.post("/order-desk/mine/{order_id}/rate")
def rate(order_id: str, body: RateIn, request: Request) -> dict:
    return _call(_desk(request).ratings.rate, _user(request, "rate", 30), order_id, body.shop, body.items, body.later)


@router.get("/shops/{business_id}/page")
def shop_page(business_id: str, request: Request) -> dict:
    return _call(_desk(request).ratings.shop_page, business_id, _user(request, "shop-page", 120))


@router.post("/shops/{business_id}/review")
def write_review(business_id: str, body: ReviewIn, request: Request) -> dict:
    ratings = _desk(request).ratings
    out = _call(ratings.write_review, _user(request, "review", 10), business_id, body.stars, body.text,
                [p.model_dump() for p in body.photos])
    if out["waits"]:  # it was hidden before: nobody sees the new words until our person has looked at them
        _ask_our_person(request, out["id"], ratings.held(out["id"]))
    return out


@router.delete("/shops/{business_id}/review")
def delete_review(business_id: str, request: Request) -> dict:
    return _call(_desk(request).ratings.delete_review, _user(request, "review", 20), business_id)


@router.post("/shops/{business_id}/reviews/{review_id}/reply")
def reply_review(business_id: str, review_id: str, body: ReplyIn, request: Request) -> dict:
    return _call(_desk(request).ratings.reply, business_id, _user(request, "review", 30), review_id, body.text)


@router.post("/shops/reviews/{review_id}/report")
def report_review(review_id: str, request: Request) -> dict:
    ratings = _desk(request).ratings
    out = _call(ratings.report, _user(request, "review", 20), review_id)
    if out["hidden"]:
        _ask_our_person(request, review_id, ratings.held(review_id))
    return out


def _ask_our_person(request: Request, review_id: str, review: Optional[dict]) -> None:
    """A review hidden by reports waits for ONE person's yes / no on the staff page (full audit 2026-12-28)."""
    if review is None:
        return
    from app.api.routes.platform import platform
    from app.api.routes.staff_workspace import create_task_once
    from app.services import call_back
    from app.services.push_service import push_service

    container = request.app.state.container
    before = ("ఈ రివ్యూని ముందు చూసి నిర్ణయించాం. కస్టమర్ ఇప్పుడు మళ్ళీ రాశారు; మీరు చూసేవరకు ఎవరికీ కనపడదు." if review["checked_at"] else
              "ఈ షాపు రివ్యూని కొందరు తప్పు అన్నారు, అందుకే ఇప్పుడు ఎవరికీ కనపడట్లేదు.")
    photos = f" ఫోటోలు: {review['photos']}." if review["photos"] else ""
    data = {"title": f"రివ్యూ చూడండి: {review['shop']}"[:120], "kind": "support", "priority": "normal", "assignee_role": "any",
            "dedupe_key": f"shop_review:{review_id}", "evidence": {"review_id": review_id, "at": review["at"]},
            "why": f"{before} {review['stars']} స్టార్లు: “{review['text'][:600]}”{photos}",
            "expected_action": "నిజమైన కస్టమర్ మాటే అనిపిస్తే మళ్ళీ చూపించండి. తిట్లు, ఇతరుల వివరాలు ఉంటే తీసేయండి."}
    try:
        pf = platform(container)
        task, new = create_task_once(pf, data, actor="system:shop_review")
        if not new:  # it still waits with the words of before
            pf.resources.update("staff_tasks", task["id"], {"why": data["why"], "evidence": data["evidence"]}, actor="system:shop_review")
        for who in (call_back.people(container) if new else ()):
            push_service(container).notify_async(who, title="ఒక రివ్యూ చూడాలి · Look at a review", body=str(review["shop"])[:80], route="/profile",
                                                 event_key=f"shop_review:{review_id}:{review['at']}")  # a second round is told too
    except Exception:  # noqa: BLE001 - the report itself is kept; the next report asks again
        print(f"ASKODOX SHOP REVIEW task not made review={review_id}", flush=True)


@router.get("/businesses/{business_id}/desk/menu/clip/{token}")
def desk_menu_clip(business_id: str, token: str, request: Request):
    """The owner plays an item's reel in the video preview before saving (owner 2026-12-04). The token is a random
    32-hex draft id that lives 3 hours, so the in-app player needs no sign-in header."""
    from app.services import rate_limit

    rate_limit.check(request, "desk-clip", limit=300)
    return _reel(request, _call(_desk(request).clip_draft_row, business_id, "", token), "private, max-age=600")


def _reel(request: Request, row: Any, cache: str):
    from app.services import item_reels

    answer = item_reels.shown(_store(request).db_path, row, request, {"Cache-Control": cache})
    if answer is None:
        raise HTTPException(status_code=404, detail={"code": "clip", "message": "No reel for this item."})
    return answer


@router.get("/shops/{business_id}/clip/{product_id}")
def shop_clip(business_id: str, product_id: str, request: Request):
    """An item's own reel from the shop video, public like its photo (a video player carries no sign-in)."""
    from app.services import rate_limit

    rate_limit.check(request, "shop-clip", limit=120)
    return _reel(request, _call(_desk(request).product_clip_row, business_id, product_id), "public, max-age=3600")


@router.get("/shops/{business_id}/photo/{kind}/{photo_id}")
def shop_photo(business_id: str, kind: str, photo_id: str, request: Request, w: int = 0):
    """``?w=240`` = a small copy for a list (small_picture.py)."""
    from fastapi.responses import Response

    from app.services import rate_limit, small_picture

    # Public like the shop page photos on a map (an <img> carries no sign-in); limited per client.
    rate_limit.check(request, "shop-photo", limit=300)
    if kind == "review":
        out = _call(_desk(request).ratings.photo, photo_id)
        image, mime = small_picture.tile(out["image"], w)
        return Response(image, media_type=mime if w else out["mime"], headers={"Cache-Control": "public, max-age=3600"})
    store = _store(request)
    if kind == "more":  # the 2nd to 5th photo of an item (item_page.py)
        from app.services import item_page

        _desk(request)
        kept, its_mime = _call(item_page.photo, store, business_id, photo_id)
        image, mime = small_picture.tile(kept, w)
        return Response(image, media_type=mime if w else its_mime, headers={"Cache-Control": "public, max-age=86400"})
    with store._connect() as conn:
        row = conn.execute("SELECT image, mime FROM pos_product_photos WHERE business_id = ? AND product_id = ?",
                           (business_id, photo_id)).fetchone()
    if row is None:
        raise HTTPException(404, "Photo not found.")
    image, mime = small_picture.tile(bytes(row["image"]), w)
    return Response(image, media_type=mime if w else row["mime"], headers={"Cache-Control": "public, max-age=3600"})


@router.get("/businesses/{business_id}/welcome")
def welcome_settings(business_id: str, request: Request) -> dict:
    user = _user(request)
    store = _store(request)
    with store._connect() as conn:
        _call(store._require, conn, business_id, user, "settings")
        return _desk(request).ratings.welcome_settings(conn, business_id)


@router.put("/businesses/{business_id}/welcome")
def set_welcome(business_id: str, body: WelcomeIn, request: Request) -> dict:
    return _call(_desk(request).ratings.set_welcome, business_id, _user(request), body.model_dump())


@router.get("/businesses/{business_id}/bills/{invoice_id}/paper")
def bill_paper(business_id: str, invoice_id: str, request: Request) -> dict:
    """The bill as the customer sees it (shop details, lines, GST or none, cash / online / due)."""
    return _call(_bills(request).paper_for, business_id, _user(request), invoice_id)


# ------------------------------------------------------------------------------------------ the business hub + ASK bar
class BizAskIn(BaseModel):
    text: str = Field(min_length=1, max_length=400)
    page: str = Field(default="hub", max_length=40)
    lang: str = Field(default="te", pattern="^(te|en)$")


class AskConfirmIn(BaseModel):
    action: str = Field(max_length=30)
    product_id: str = Field(default="", max_length=60)
    price_paise: Optional[int] = Field(default=None, ge=1, le=100_000_000)
    amount_paise: Optional[int] = Field(default=None, ge=1, le=1_000_000_000)
    category: str = Field(default="", max_length=30)
    note: str = Field(default="", max_length=120)
    ref: str = Field(default="", max_length=20)


@router.get("/businesses/{business_id}/hub")
def business_hub(business_id: str, request: Request) -> dict:
    """Today's numbers for the hub and the 6 group pages (owner 2026-11-18). Members of the shop only."""
    from app.services import pos_hub

    user = _user(request, "hub", 240)
    store = _store(request)
    with store._connect() as conn:
        role = _call(store._require, conn, business_id, user, "view")
        out = pos_hub.summary(conn, business_id, pos_hub.money_hidden(store, conn, business_id, user, role))
    out["role"] = role
    return out


@router.get("/businesses/{business_id}/hub/month")
def business_hub_month(business_id: str, request: Request) -> dict:
    """This month's sales by day + last month's total for the today board (owner 2026-12-19). Reports people only:
    a cashier or helper does not see the month's money."""
    from app.services import pos_hub

    user = _user(request, "hub_month", 120)
    store = _store(request)
    with store._connect() as conn:
        _call(store._require, conn, business_id, user, "reports")
        return pos_hub.month_sales(conn, business_id)


@router.post("/businesses/{business_id}/ask")
def business_ask(business_id: str, body: BizAskIn, request: Request) -> dict:
    """The ASK bar: one sentence -> open a page, answer from the shop's own numbers, or ONE change waiting for ✓."""
    from app.services import pos_hub

    user = _user(request, "ask", 60)
    store = _store(request)
    with store._connect() as conn:
        role = _call(store._require, conn, business_id, user, "view")
        numbers = pos_hub.summary(conn, business_id, pos_hub.money_hidden(store, conn, business_id, user, role))
    service = getattr(request.app.state.container, "universal_ai_assistant_service", None)
    if service is None or not hasattr(service, "write_text"):
        raise HTTPException(503, "The AI helper is not available right now.")
    intent = pos_hub.read(body.text, body.page, service.write_text)
    items: List[Dict[str, Any]] = []
    if intent["action"] in ("item_off", "item_on", "item_price"):
        items = _call(_desk(request).menu_admin, business_id, user)["items"]
    people: List[Dict[str, Any]] = []
    report = None
    if intent["action"] in ("staff_advance", "task_add", "att_mark"):
        people = [{"id": p["ref"], "name": p["name"]} for p in _call(_att(request).today, business_id, user)["people"]]
    if intent["action"] == "report":
        try:
            when = intent.get("when") or "today"
            if when in ("week", "month"):
                report = pos_hub.range_say(_reports(request).range(business_id, user, 7 if when == "week" else 30),
                                           body.lang == "te")
            else:
                from app.services.pos_store import IST

                day = (datetime.now(IST) - timedelta(days=1)).strftime("%Y-%m-%d") if when == "yesterday" else ""
                report = _reports(request).day(business_id, user, day)
        except Exception:
            report = None  # no reports permission: the page itself explains
    out = pos_hub.plan(intent, items, numbers, body.lang == "te", people=people, report=report)
    out["intent"] = intent["action"]
    from app.services import shop_talk

    if body.page == "chat" and intent["action"] == "fill_shop":  # the chat's own turn opens the page that does it (shop_ready.py)
        return {"intent": "unknown", "reply": "", "open": None}
    if body.page == "chat" and (intent["action"] in ("answer", "report", "att_mark", "item_price", "staff_advance") or out.get("open") in shop_talk.PAGES):
        # The shop's books in the chat are TALKED about (owner 2026-12-24): these words go on to the chat's own turn.
        from app.api.routes.in_app_assistant import shop_talk_on, shop_talk_store

        if shop_talk_on(request, user):
            shop_talk_store(request).hint(user, body.text, business_id)
            return {"intent": "unknown", "reply": "", "open": None}
    return out


@router.post("/businesses/{business_id}/ask/confirm")
def business_ask_confirm(business_id: str, body: AskConfirmIn, request: Request) -> dict:
    from app.services import pos_hub

    user = _user(request, "ask-confirm", 60)
    return _call(pos_hub.run, body.model_dump(), store=_store(request), desk=_desk(request),
                 business_id=business_id, user=user)


# ------------------------------------------------------------------------------------------ cashbook + dues
class CashbookIn(BaseModel):
    kind: str = Field(pattern="^(income|expense)$")
    amount_paise: int = Field(ge=1, le=1_000_000_000)
    category: str = Field(default="other", max_length=30)
    note: str = Field(default="", max_length=120)
    local_date: str = Field(default="", max_length=10)
    client_txn_id: str = Field(default="", max_length=60)


def _cashbook(request: Request):
    from app.services.pos_cashbook import PosCashbook

    return PosCashbook(_store(request))


@router.get("/businesses/{business_id}/cashbook")
def cashbook_month(business_id: str, request: Request, month: str = "") -> dict:
    return _call(_cashbook(request).month, business_id, _user(request, "cashbook", 240), month[:7])


@router.post("/businesses/{business_id}/cashbook")
def cashbook_add(business_id: str, body: CashbookIn, request: Request) -> dict:
    return _call(_cashbook(request).add, business_id, _user(request, "cashbook-add", 120), body.model_dump())


@router.delete("/businesses/{business_id}/cashbook/{entry_id}")
def cashbook_remove(business_id: str, entry_id: str, request: Request, undo: bool = False) -> dict:
    return _call(_cashbook(request).remove, business_id, _user(request, "cashbook-add", 120), entry_id, undo)


@router.get("/businesses/{business_id}/dues")
def dues(business_id: str, request: Request) -> dict:
    """Everyone who still owes money, biggest first, with ALL their open bills (oldest first)."""
    user = _user(request, "dues", 240)
    bills = _call(_bills(request).due_bills, business_id, user)
    return _cashbook(request).dues(business_id, user, bills)


# ------------------------------------------------------------------------------------------ attendance, salary, tasks
class CheckIn(BaseModel):
    action: str = Field(pattern="^(in|out|leave|half)$")
    lat: Optional[float] = Field(default=None, ge=-90, le=90)
    lng: Optional[float] = Field(default=None, ge=-180, le=180)
    method: str = Field(default="device_lock", pattern="^(device_lock|photo|face_live)$")
    photo: str = Field(default="", max_length=600_000)
    for_ref: str = Field(default="", max_length=20)
    # Owner 2026-11-23: the phone says when its location comes from a fake-GPS app; "outside" = the person asks the
    # owner to accept a check-in away from the shop (field work).
    mocked: bool = False
    outside: bool = False


class MarkIn(BaseModel):
    ref: str = Field(max_length=20)
    date: str = Field(max_length=10)
    status: str = Field(pattern="^(P|A|OT|leave|half)$")
    ot_min: int = Field(default=0, ge=0, le=1440)
    note: str = Field(default="", max_length=120)


class AttSettingsIn(BaseModel):
    start_time: Optional[str] = Field(default=None, max_length=5)
    end_time: Optional[str] = Field(default=None, max_length=5)
    grace_min: Optional[int] = Field(default=None, ge=0, le=180)
    radius_m: Optional[int] = Field(default=None, ge=30, le=5000)
    own_phone: Optional[bool] = None
    kiosk: Optional[bool] = None
    require_location: Optional[bool] = None
    require_live_face: Optional[bool] = None
    outside_needs_ok: Optional[bool] = None
    pin_lat: Optional[float] = Field(default=None, ge=-90, le=90)
    pin_lng: Optional[float] = Field(default=None, ge=-180, le=180)


class PayIn(BaseModel):
    salary_kind: str = Field(default="month", pattern="^(month|day)$")
    salary_paise: int = Field(default=0, ge=0, le=100_000_000)
    ot_rate_paise: int = Field(default=0, ge=0, le=10_000_000)


class StaffAdvanceIn(BaseModel):
    amount_paise: int = Field(ge=1, le=100_000_000)
    note: str = Field(default="", max_length=120)
    client_txn_id: str = Field(default="", max_length=64)  # the same yes twice gives it once


class TaskIn(BaseModel):
    title: str = Field(min_length=1, max_length=120)
    ref: str = Field(max_length=20)
    due_at: str = Field(default="", max_length=25)


def _att(request: Request):
    from app.services.pos_attendance import PosAttendance

    desk = _desk(request)
    return PosAttendance(_store(request), notify=getattr(desk, "notify", None))


@router.get("/businesses/{business_id}/attendance/today")
def attendance_today(business_id: str, request: Request) -> dict:
    return _call(_att(request).today, business_id, _user(request, "att", 300))


@router.post("/businesses/{business_id}/attendance/check")
def attendance_check(business_id: str, body: CheckIn, request: Request) -> dict:
    return _call(_att(request).check, business_id, _user(request, "att-check", 60), body.action, lat=body.lat,
                 lng=body.lng, method=body.method, photo_b64=body.photo, for_ref=body.for_ref, mocked=body.mocked,
                 outside=body.outside)


@router.post("/businesses/{business_id}/attendance/remind")
def attendance_remind(business_id: str, request: Request) -> dict:
    """Camera eyes phase 2: the owner / manager said yes to "remind the ones not checked in" (never marks anyone)."""
    return _call(_att(request).remind, business_id, _user(request, "att-mark", 30))


@router.post("/businesses/{business_id}/attendance/mark")
def attendance_mark(business_id: str, body: MarkIn, request: Request) -> dict:
    return _call(_att(request).mark, business_id, _user(request, "att-mark", 120), body.ref, body.date, body.status,
                 body.ot_min, body.note)


@router.get("/businesses/{business_id}/attendance/settings")
def attendance_settings(business_id: str, request: Request) -> dict:
    return _call(_att(request).get_settings, business_id, _user(request, "att", 120))


@router.put("/businesses/{business_id}/attendance/settings")
def attendance_settings_set(business_id: str, body: AttSettingsIn, request: Request) -> dict:
    return _call(_att(request).set_settings, business_id, _user(request, "att-mark", 60), body.model_dump())


@router.get("/businesses/{business_id}/attendance/month")
def attendance_month(business_id: str, request: Request, ref: str = "", month: str = "") -> dict:
    return _call(_att(request).month, business_id, _user(request, "att", 240), ref[:20], month[:7])


@router.get("/businesses/{business_id}/attendance/photo/{attendance_id}")
def attendance_photo(business_id: str, attendance_id: str, request: Request) -> dict:
    import base64

    image, mime = _call(_att(request).photo, business_id, _user(request, "att", 120), attendance_id)
    return {"image_base64": base64.b64encode(image).decode("ascii"), "mime": mime}


@router.put("/businesses/{business_id}/staff/{ref}/pay")
def staff_pay_set(business_id: str, ref: str, body: PayIn, request: Request) -> dict:
    return _call(_att(request).set_pay, business_id, _user(request, "att-mark", 60), ref[:20], body.model_dump())


@router.post("/businesses/{business_id}/staff/{ref}/advance")
def staff_advance(business_id: str, ref: str, body: StaffAdvanceIn, request: Request) -> dict:
    return _call(_att(request).advance, business_id, _user(request, "att-mark", 60), ref[:20], body.amount_paise, body.note,
                 txn=body.client_txn_id)


class StaffBonusIn(StaffAdvanceIn):
    month: str = Field(default="", max_length=7)


class HolidayIn(BaseModel):
    date: str = Field(max_length=10)
    name: str = Field(default="", max_length=40)
    remove: bool = False


@router.post("/businesses/{business_id}/staff/{ref}/bonus")
def staff_bonus(business_id: str, ref: str, body: StaffBonusIn, request: Request) -> dict:
    return _call(_att(request).bonus, business_id, _user(request, "att-mark", 60), ref[:20], body.amount_paise, body.note,
                 body.month, txn=body.client_txn_id)


@router.get("/businesses/{business_id}/attendance/holidays")
def attendance_holidays(business_id: str, request: Request) -> dict:
    return {"holidays": _call(_att(request).holidays, business_id, _user(request, "att", 120))}


@router.post("/businesses/{business_id}/attendance/holidays")
def attendance_set_holiday(business_id: str, body: HolidayIn, request: Request) -> dict:
    return {"holidays": _call(_att(request).set_holiday, business_id, _user(request, "att-mark", 60), body.date, body.name,
                              body.remove)}


@router.get("/businesses/{business_id}/salary")
def team_salary(business_id: str, request: Request, month: str = "") -> dict:
    return _call(_att(request).team_salary, business_id, _user(request, "att", 120), month[:7])


@router.post("/businesses/{business_id}/staff/{ref}/salary/{month}/paid")
def salary_paid(business_id: str, ref: str, month: str, request: Request) -> dict:
    return _call(_att(request).pay_salary, business_id, _user(request, "att-mark", 30), ref[:20], month[:7])


@router.get("/businesses/{business_id}/tasks")
def tasks(business_id: str, request: Request) -> dict:
    return _call(_att(request).tasks, business_id, _user(request, "tasks", 300))


@router.post("/businesses/{business_id}/tasks")
def task_add(business_id: str, body: TaskIn, request: Request) -> dict:
    return _call(_att(request).add_task, business_id, _user(request, "tasks", 120), body.title, body.ref, body.due_at)


@router.get("/businesses/{business_id}/tasks/chips")
def task_chips(business_id: str, request: Request) -> dict:
    """Owner 2026-11-24: one-tap task chips learned from the tasks given most often (by person, time of day)."""
    return _call(_att(request).task_chips, business_id, _user(request, "tasks", 300))


class TaskChipIn(BaseModel):
    title: str = Field(min_length=1, max_length=120)
    state: str = Field(pattern="^(pin|hide|auto)$")


@router.put("/businesses/{business_id}/tasks/chips")
def set_task_chip(business_id: str, body: TaskChipIn, request: Request) -> dict:
    return _call(_att(request).set_task_chip, business_id, _user(request, "tasks", 120), body.title, body.state)


@router.post("/businesses/{business_id}/tasks/{task_id}/done")
def task_done(business_id: str, task_id: str, request: Request, undo: bool = False) -> dict:
    return _call(_att(request).task_done, business_id, _user(request, "tasks", 120), task_id, not undo)


# ---------------------------------------------------------------- reports & analytics (owner 2026-11-18)
class ReportSettingsIn(BaseModel):
    night_push: Optional[bool] = None
    send_time: Optional[str] = Field(default=None, max_length=5)


def _reports(request: Request):
    from app.services.pos_reports import PosReports

    return PosReports(_store(request), notify=getattr(_desk(request), "notify", None))


@router.get("/businesses/{business_id}/reports/day")
def report_day(business_id: str, request: Request, date: str = "") -> dict:
    return _call(_reports(request).day, business_id, _user(request, "reports", 120), date[:10])


@router.get("/businesses/{business_id}/reports/range")
def report_range(business_id: str, request: Request, days: int = 7) -> dict:
    return _call(_reports(request).range, business_id, _user(request, "reports", 60), days)


@router.get("/businesses/{business_id}/reports/settings")
def report_settings(business_id: str, request: Request) -> dict:
    return _call(_reports(request).settings, business_id, _user(request, "reports", 120))


@router.put("/businesses/{business_id}/reports/settings")
def report_settings_save(business_id: str, body: ReportSettingsIn, request: Request) -> dict:
    return _call(_reports(request).save_settings, business_id, _user(request, "reports", 60), body.night_push, body.send_time)


# ------------------------------------------------------------------------------------------- closing time (owner only)
class ClosingTimeIn(BaseModel):
    closing_time: Optional[str] = Field(default=None, max_length=5)


def _closing(request: Request) -> Any:
    from app.services.pos_closing_time import PosClosingTime

    return PosClosingTime(_store(request))


@router.get("/businesses/{business_id}/closing-time")
def closing_time(business_id: str, request: Request) -> dict:
    return _call(_closing(request).get, business_id, _user(request, "desk", 600))


@router.put("/businesses/{business_id}/closing-time")
def closing_time_set(business_id: str, payload: ClosingTimeIn, request: Request) -> dict:
    return _call(_closing(request).set, business_id, _user(request, "desk", 60), payload.closing_time)


# ---- Auto-accept rules (owner 2026-12-01): said in the chat, checked on every customer order (shop_order_rules.py).
class OrderRulesIn(BaseModel):
    auto_accept: Optional[bool] = None
    close_after: Optional[str] = Field(default=None, max_length=5)
    open_from: Optional[str] = Field(default=None, max_length=5)
    min_order_paise: Optional[int] = Field(default=None, ge=0)
    max_km: Optional[float] = Field(default=None, ge=0, le=500)
    no_delivery: Optional[bool] = None
    pay_first: Optional[List[str]] = Field(default=None, max_length=2)  # delivery / takeaway; [] = money on arrival
    te: bool = True


class SayRulesIn(BaseModel):
    text: str = Field(min_length=2, max_length=300)
    business_id: str = Field(default="", max_length=60)
    te: bool = True
    dry_run: bool = False  # True = show what would change; the chat card saves after the owner's yes


class OverrideIn(BaseModel):
    action: str = Field(pattern="^(accept|reject)$")
    reason: str = Field(default="", max_length=160)


@router.get("/businesses/{business_id}/order-rules")
def get_order_rules(business_id: str, request: Request, te: bool = True) -> dict:
    return _call(_desk(request).order_rules, business_id, _user(request), te)


@router.put("/businesses/{business_id}/order-rules")
def put_order_rules(business_id: str, body: OrderRulesIn, request: Request) -> dict:
    data = {k: v for k, v in body.model_dump().items() if k != "te" and v is not None}
    if "max_km" in body.model_fields_set and body.max_km in (None, 0):
        data["max_km"] = None
    return _call(_desk(request).set_order_rules, business_id, _user(request), data, "", body.te)


class PayAnswerIn(BaseModel):
    answer: str = Field(pattern="^(yes|no|later|returned)$")


@router.post("/order-desk/mine/{order_id}/paid")
def said_paid(order_id: str, request: Request) -> dict:
    """Pay-first order (owner 2026-12-22): the buyer says "కట్టాను"; the shop checks and answers."""
    desk = _desk(request)
    return _on_the_map(request, desk, _call(desk.said_paid, _user(request, "desk-paid", 12), order_id))


@router.post("/businesses/{business_id}/desk/orders/{order_id}/pay-first")
def pay_first_answer(business_id: str, order_id: str, body: PayAnswerIn, request: Request) -> dict:
    """The shop's one tap: yes (money came) | no | later (send it, money later) | returned (after turning it down)."""
    return _call(_desk(request).pay_answer, business_id, _user(request), order_id, body.answer)


@router.post("/me/order-rules/say")
def say_order_rules(body: SayRulesIn, request: Request) -> dict:
    """The owner says a rule in the chat; it applies to the shop named (or the person's only / first own shop)."""
    user = _user(request)
    desk = _desk(request)
    business_id = body.business_id
    if not business_id:
        with desk.store._connect() as conn:
            row = conn.execute("SELECT id FROM pos_businesses WHERE owner_user_id = ? ORDER BY created_at LIMIT 1",
                               (user,)).fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail={"code": "no_shop", "message": "You have no shop on ASKODOX yet."})
        business_id = row["id"]
    return _call(desk.say_order_rules, business_id, user, body.text, body.te, body.dry_run)


@router.post("/businesses/{business_id}/desk/orders/{order_id}/override")
def override_order(business_id: str, order_id: str, body: OverrideIn, request: Request) -> dict:
    """One tap over ASKODOX's automatic answer: turn an auto-accepted order down, or accept an auto-declined one."""
    return _call(_desk(request).override, business_id, _user(request), order_id, body.action, body.reason)


# ---- owner 2026-12-11 (marketplace gaps): full listing from photos, item Q&A, the honest delivery time
class ListingPreviewIn(BaseModel):
    """1-8 photos of ONE item (front, back label, size tag), base64; the seller's own line is optional."""
    images: List[Dict[str, str]] = Field(min_length=1, max_length=8)
    said: str = Field(default="", max_length=400)


class ListingSaveIn(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    name_te: str = Field(default="", max_length=80)
    unit: str = Field(default="pcs", max_length=10)
    price_paise: int = Field(default=0, ge=0, le=10_00_00_000_00)
    mrp_paise: Optional[int] = Field(default=None, ge=0, le=10_00_00_000_00)
    brand: str = Field(default="", max_length=40)
    about: str = Field(default="", max_length=200)
    details: Dict[str, Any] = Field(default_factory=dict)
    photo_b64: str = Field(default="", max_length=450_000)


@router.post("/businesses/{business_id}/listing/preview")
def listing_preview(business_id: str, body: ListingPreviewIn, request: Request) -> dict:
    """Photos of one item -> the whole listing (template details, MRP, a suggested price) for a yes / no / stop card.
    Nothing is saved here."""
    from app.services.listing_fill import ListingFill

    photos = _photos(MenuPhotoIn.model_construct(images=body.images))
    container = getattr(request.app.state, "container", None)
    service = getattr(container, "universal_image_service", None)
    return _call(ListingFill(_desk(request)).preview, business_id, _user(request, "listing-fill", 30), photos, service,
                 body.said)


@router.post("/businesses/{business_id}/listing/save")
def listing_save(business_id: str, body: ListingSaveIn, request: Request) -> dict:
    """The owner's yes: the item is saved with its details (values typed earlier are never overwritten)."""
    from app.services.listing_fill import ListingFill

    return _call(ListingFill(_desk(request)).save, business_id, _user(request, "listing-fill", 60), body.model_dump())


@router.get("/order-desk/items/{business_id}/{product_id}/qa")
def item_questions(business_id: str, product_id: str, request: Request) -> dict:
    """What buyers usually ask about an item, answered only from the item's own facts (the shop's answers first)."""
    from app.services.listing_fill import item_qa

    _user(request, "desk-resolve", 120)
    desk = _desk(request)
    with desk.store._connect() as conn:
        return {"qa": _call(item_qa, conn, business_id, product_id)}


@router.get("/order-desk/promise")
def order_promise(business_id: str, request: Request, kind: str = "delivery", lat: Optional[float] = None,
                  lng: Optional[float] = None) -> dict:
    """Before ordering: when it would reach the buyer (the shop's hours, its kind of work, the distance)."""
    from app.services import delivery_promise

    if kind not in ("delivery", "takeaway", "dine_in"):
        raise HTTPException(status_code=400, detail="kind must be delivery, takeaway or dine_in.")
    _user(request, "desk-resolve", 120)
    desk = _desk(request)
    with desk.store._connect() as conn:
        if conn.execute("SELECT 1 FROM pos_businesses WHERE id = ?", (business_id,)).fetchone() is None:
            raise HTTPException(status_code=404, detail="Shop not found.")
        lat_, lng_ = desk._pin(lat, lng)
        out = desk._promise_for(conn, business_id, kind, lat_, lng_, [])
    return delivery_promise.describe(out.get("by"), out.get("how") or "", desk._now())


class CountToStockIn(BaseModel):
    product_id: str = Field(min_length=3, max_length=64)
    seen: float = Field(ge=0, le=10000)
    save: bool = False


@router.post("/businesses/{business_id}/stock/from-count")
def stock_from_count(business_id: str, body: CountToStockIn, request: Request) -> dict:
    """Owner 2026-12-11: what the camera / photo counted on the shelf becomes the online stock (after the yes)."""
    return _call(_desk(request).count_to_stock, business_id, _user(request, "stock-count", 60), body.product_id,
                 body.seen, body.save)
