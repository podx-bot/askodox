"""One cart from many shops + safe pay through a payment partner (owner 2026-12-11; services/buyer_cart.py,
services/escrow.py). The signed-in app user is the buyer; a shop never sees the other shops of a basket."""
from __future__ import annotations

from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Request
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _user
from app.api.routes.pos_frontdesk import _desk
from app.services.buyer_cart import BuyerCart
from app.services.escrow import FLAG, RazorpayRoute, SafePay, SandboxProvider

router = APIRouter(prefix="/api/me", tags=["Cart and safe pay"])
admin_router = APIRouter(prefix="/admin/cc/escrow", tags=["command-center"])


def _cart(request: Request) -> BuyerCart:
    container: Any = request.app.state.container
    desk = _desk(request)
    existing = getattr(container, "buyer_cart", None)
    if existing is None or existing.desk is not desk:
        existing = BuyerCart(desk)
        try:
            container.buyer_cart = existing
        except Exception:
            pass
    return existing


def _safe(request: Request) -> SafePay:
    return _safe_for(request.app.state.container, _cart(request))


def _safe_for(container: Any, cart: BuyerCart) -> SafePay:
    existing = getattr(container, "safe_pay", None)
    if existing is None or existing.cart is not cart:
        providers: Dict[str, Any] = {"sandbox": SandboxProvider()}
        try:
            from app.api.routes.platform import platform

            pf = platform(container)
            providers["razorpay_route"] = RazorpayRoute(pf.razorpay.registry, pf.razorpay.http)
        except Exception:
            pass

        def notify(user_id: str, title: str, body: str, route: str, event_key: str) -> None:
            from app.services.push_service import push_service

            push_service(container).notify_async(user_id, title=title, body=body, route=route, event_key=event_key)

        existing = SafePay(cart.desk, cart, providers=providers, notify=notify)
        try:
            container.safe_pay = existing
        except Exception:
            pass
    return existing


def _escrow_ok(request: Request):
    from app.api.routes.command_center import feature_enabled
    from app.api.routes.test_runs import who_tests

    container = request.app.state.container
    flag_on = feature_enabled(container, FLAG)
    safe = _safe(request)

    def check(user: str, business_ids: List[str]) -> Dict[str, bool]:
        tester = False
        try:
            staff, is_tester = who_tests(request, user)
            tester = bool(staff) or bool(is_tester)
        except Exception:
            tester = False
        return safe.ok_for(user, business_ids, flag_on=flag_on, tester=tester)

    return check


# ---------------------------------------------------------------------------------------------------- cart ---
class CartItemIn(BaseModel):
    business_id: str = Field(min_length=1, max_length=64)
    product_id: str = Field(min_length=1, max_length=64)
    qty: float = Field(ge=0, le=50)
    note: str = Field(default="", max_length=120)


class CheckoutIn(BaseModel):
    kind: str = Field(default="takeaway", pattern="^(takeaway|delivery)$")
    pay_way: str = Field(default="direct", pattern="^(direct|escrow)$")
    address: str = Field(default="", max_length=240)
    landmark: str = Field(default="", max_length=80)
    lat: Optional[float] = None
    lng: Optional[float] = None
    phone: str = Field(default="", max_length=20)
    name: str = Field(default="", max_length=40)
    client_txn_id: str = Field(default="", max_length=40)
    totals_hash: str = Field(default="", max_length=64)


@router.get("/cart")
def cart_view(request: Request) -> dict:
    out = _call(_cart(request).view, _user(request, "cart", 240))
    out["escrow_possible"] = bool(_safe(request).provider())
    return out


@router.post("/cart/items")
def cart_set(body: CartItemIn, request: Request) -> dict:
    return _call(_cart(request).set_item, _user(request, "cart-set", 240), body.business_id, body.product_id,
                 body.qty, body.note)


@router.delete("/cart")
def cart_clear(request: Request, business_id: str = "") -> dict:
    return _call(_cart(request).clear, _user(request, "cart-set", 60), business_id[:64])


@router.post("/cart/checkout/preview")
def cart_preview(body: CheckoutIn, request: Request) -> dict:
    user = _user(request, "cart-checkout", 60)
    return _call(_cart(request).checkout_preview, user, body.model_dump(), escrow_ok=_escrow_ok(request))


@router.post("/cart/checkout")
def cart_checkout(body: CheckoutIn, request: Request) -> dict:
    """The buyer's one yes. With safe pay the orders wait until the money is held (then they go to the shops)."""
    user = _user(request, "cart-checkout", 30)
    out = _call(_cart(request).checkout, user, body.model_dump(), escrow_ok=_escrow_ok(request))
    if out.get("pay_way") == "escrow":
        out["escrow"] = _call(_safe(request).start, user, out["id"])
    return out


@router.get("/cart/baskets/{basket_id}")
def cart_basket(basket_id: str, request: Request) -> dict:
    return _call(_cart(request).basket, _user(request, "cart", 240), basket_id[:64])


# ---------------------------------------------------------------------------------------------- safe pay ---
class SandboxPayIn(BaseModel):
    answer: str = Field(pattern="^(yes|no|stop)$")


class ConfirmIn(BaseModel):
    razorpay_order_id: str = Field(max_length=64)
    razorpay_payment_id: str = Field(max_length=64)
    razorpay_signature: str = Field(max_length=200)


class BuyerSaysIn(BaseModel):
    order_id: str = Field(max_length=64)
    answer: str = Field(pattern="^(received|problem)$")


@router.get("/escrow/{basket_id}")
def escrow_view(basket_id: str, request: Request) -> dict:
    return _call(_safe(request).view, _user(request, "escrow", 240), basket_id[:64])


@router.post("/escrow/{basket_id}/pay")
def escrow_pay(basket_id: str, body: SandboxPayIn, request: Request) -> dict:
    """The TEST pay sheet (sandbox only): అవును / కాదు / ఆపు."""
    return _call(_safe(request).pay_sandbox, _user(request, "escrow-pay", 20), basket_id[:64], body.answer)


@router.post("/escrow/{basket_id}/confirm")
def escrow_confirm(basket_id: str, body: ConfirmIn, request: Request) -> dict:
    return _call(_safe(request).confirm, _user(request, "escrow-pay", 20), basket_id[:64], body.razorpay_order_id,
                 body.razorpay_payment_id, body.razorpay_signature)


@router.post("/escrow/{basket_id}/says")
def escrow_says(basket_id: str, body: BuyerSaysIn, request: Request) -> dict:
    """అందింది (received) / సమస్య ఉంది (problem)."""
    return _call(_safe(request).buyer_says, _user(request, "escrow-says", 30), basket_id[:64], body.order_id,
                 body.answer)


@router.get("/escrow-shop/{business_id}")
def escrow_shop(business_id: str, request: Request) -> dict:
    """The shop's own held money (owner / staff of that shop only)."""
    user = _user(request, "escrow-shop", 120)
    desk = _desk(request)

    def lines() -> dict:
        with desk.store._connect() as conn:
            desk.store._require(conn, business_id, user, "sell")
        return {"holds": _safe(request).shop_lines(business_id)}

    return _call(lines)


def run_release(container: Any) -> Dict[str, int]:
    """Periodic job (every 5 minutes)."""
    safe = getattr(container, "safe_pay", None)
    if safe is None:
        from app.services.pos_frontdesk import PosFrontDesk
        from app.services.pos_restaurant import PosRestaurant
        from app.services.pos_store import PosStore

        store = getattr(container, "pos_store", None) or PosStore(container.settings.database_path)
        desk = getattr(container, "pos_frontdesk", None)
        if desk is None or desk.store is not store:
            desk = PosFrontDesk(store, PosRestaurant(store), notify=lambda *a, **k: None, pay_to=lambda *a: [])
        cart = getattr(container, "buyer_cart", None)
        if cart is None or cart.desk is not desk:
            cart = BuyerCart(desk)
        safe = _safe_for(container, cart)
    return safe.run()


# --------------------------------------------------------------------------------------------------- staff ---
class DecideIn(BaseModel):
    decision: str = Field(pattern="^(release|refund)$")


class AccountIn(BaseModel):
    escrow_account: str = Field(default="", max_length=40, pattern="^(acc_[A-Za-z0-9]{6,36})?$")


@admin_router.get("")
def admin_escrow(request: Request, status: str = "") -> dict:
    from app.api.routes.command_center import _require, feature_enabled

    _require(request, "payments:view")
    out = _safe(request).admin_list(status[:20].upper())
    out["flag_on"] = feature_enabled(request.app.state.container, FLAG)
    return out


@admin_router.post("/holds/{hold_id}/decide")
def admin_decide(hold_id: str, body: DecideIn, request: Request) -> dict:
    from app.api.routes.command_center import _require

    staff = _require(request, "payments:manage")
    actor = f"staff:{staff.get('id') or staff.get('email') or 'staff'}"
    return _call(_safe(request).staff_decide, hold_id[:64], body.decision, actor)


@admin_router.post("/shops/{business_id}/account")
def admin_account(business_id: str, body: AccountIn, request: Request) -> dict:
    """Staff set a shop's Razorpay linked account id, only after Razorpay shows it activated."""
    from app.api.routes.command_center import _require

    _require(request, "payments:manage")
    safe = _safe(request)
    with safe.store._tx() as conn:
        changed = conn.execute("UPDATE pos_businesses SET escrow_account = ? WHERE id = ?",
                               (body.escrow_account, business_id[:64])).rowcount
    return {"ok": bool(changed), "business_id": business_id, "escrow_account": body.escrow_account}
