"""One cart from many shops + safe pay through a payment partner (owner 2026-12-11; services/buyer_cart.py,
services/escrow.py). The signed-in app user is the buyer; a shop never sees the other shops of a basket."""
from __future__ import annotations

import hashlib
import hmac
import time
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException, Request
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from app.api.routes.pos import _call, _user
from app.api.routes.pos_frontdesk import _desk
from app.services.buyer_cart import BuyerCart
from app.services.escrow import FLAG, RazorpayRoute, SafePay, SandboxProvider

router = APIRouter(prefix="/api/me", tags=["Cart and safe pay"])
admin_router = APIRouter(prefix="/admin/cc/escrow", tags=["command-center"])
page_router = APIRouter(tags=["Cart and safe pay"])  # the hosted Razorpay checkout page (no app session)
PAY_LINK_TTL_SECONDS = 30 * 60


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


# Owner 2026-12-22: Safe Pay is retired -- "pay in advance brings headaches". Money is paid on arrival, or first straight to
# the shop when that shop asks (services/pay_when.py). No new basket can choose it; the code below only serves old rows.
SAFE_PAY_RETIRED = True


def _escrow_ok(request: Request):
    if SAFE_PAY_RETIRED:
        return lambda user, business_ids: {b: False for b in business_ids}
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
    out["escrow_possible"] = not SAFE_PAY_RETIRED and bool(_safe(request).provider())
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
        out["escrow"] = _with_pay_url(request, _call(_safe(request).start, user, out["id"]))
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
    return _with_pay_url(request, _call(_safe(request).view, _user(request, "escrow", 240), basket_id[:64]))


@router.post("/escrow/{basket_id}/pay")
def escrow_pay(basket_id: str, body: SandboxPayIn, request: Request) -> dict:
    """The TEST pay sheet (sandbox only): అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు; old "stop" still accepted)."""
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


# ------------------------------------------------------------------------------- hosted checkout page ---
# Razorpay Standard Checkout runs in a browser, outside the app's session (same pattern as /billing/pay).
# The link carries a short-lived token bound to ONE basket; amount, order and key come from the server,
# and the server checks Razorpay's signature before any money counts as held. Sandbox (TEST) baskets use
# the in-app అవును / సరిచెయ్యి / కాదు sheet instead, so they never get a link.
def _link_key(container: Any) -> bytes:
    return ("safe-pay-link:" + str(container.settings.session_token_secret)).encode()


def pay_token(container: Any, basket_id: str, *, ttl: int = PAY_LINK_TTL_SECONDS) -> str:
    expires = int(time.time()) + int(ttl)
    sig = hmac.new(_link_key(container), f"{basket_id}.{expires}".encode(), hashlib.sha256).hexdigest()[:40]
    return f"{expires}.{sig}"


def check_pay_token(container: Any, basket_id: str, token: str) -> bool:
    try:
        expires_s, sig = str(token or "").split(".", 1)
        expires = int(expires_s)
    except ValueError:
        return False
    if expires < time.time():
        return False
    expected = hmac.new(_link_key(container), f"{basket_id}.{expires}".encode(), hashlib.sha256).hexdigest()[:40]
    return hmac.compare_digest(expected, sig)


def _with_pay_url(request: Request, view: dict) -> dict:
    if isinstance(view, dict) and view.get("checkout") and not view.get("test"):
        from app.api.routes.partners import _public_base

        basket_id = str(view["basket_id"])
        view["pay_url"] = (f"{_public_base(request)}/safe-pay/{basket_id}"
                           f"?t={pay_token(request.app.state.container, basket_id)}")
    return view


def _linked(request: Request, basket_id: str, token: str) -> str:
    """The buyer of a basket whose link token is valid, else 404."""
    basket_id = basket_id[:64]
    buyer = _safe(request).buyer_of(basket_id) if check_pay_token(request.app.state.container, basket_id, token) else None
    if not buyer:
        raise HTTPException(status_code=404, detail="This payment link is invalid or has expired")
    return buyer


class PageConfirmIn(BaseModel):
    t: str = Field(min_length=10, max_length=80)
    razorpay_order_id: str = Field(min_length=3, max_length=64)
    razorpay_payment_id: str = Field(min_length=3, max_length=64)
    razorpay_signature: str = Field(min_length=10, max_length=200)


def _page_state(view: dict) -> dict:
    return {"status": view.get("status"), "total_paise": view.get("total_paise"), "test": bool(view.get("test"))}


@page_router.post("/api/safe-pay/{basket_id}/confirm")
def safe_pay_page_confirm(basket_id: str, body: PageConfirmIn, request: Request) -> dict:
    from app.services import rate_limit

    rate_limit.check(request, "safe_pay_page_confirm", limit=20)
    buyer = _linked(request, basket_id, body.t)
    return _page_state(_call(_safe(request).confirm, buyer, basket_id[:64], body.razorpay_order_id,
                             body.razorpay_payment_id, body.razorpay_signature))


@page_router.get("/api/safe-pay/{basket_id}/status")
def safe_pay_page_status(basket_id: str, t: str, request: Request) -> dict:
    buyer = _linked(request, basket_id, t)
    return _page_state(_call(_safe(request).view, buyer, basket_id[:64]))


_PAY_CSP = ("default-src 'self'; script-src 'self' 'unsafe-inline' https://checkout.razorpay.com https://*.razorpay.com; "
            "frame-src https://api.razorpay.com https://*.razorpay.com; connect-src 'self' https://*.razorpay.com; "
            "img-src 'self' data: https:; style-src 'self' 'unsafe-inline' https://*.razorpay.com; "
            "base-uri 'none'; form-action 'self'")
_PAGE_HEADERS = {"Content-Security-Policy": _PAY_CSP, "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer",
                 "Cache-Control": "no-store"}


@page_router.get("/safe-pay/{basket_id}", response_class=HTMLResponse)
def safe_pay_page(basket_id: str, request: Request, t: str = "") -> HTMLResponse:
    """Razorpay Standard Checkout for ONE safe-pay basket (money goes to the partner, not ASKODOX)."""
    import html as h
    import json as js

    try:
        buyer = _linked(request, basket_id, t)
        view = _safe(request).view(buyer, basket_id[:64])
    except Exception:
        return HTMLResponse(_PAGE.replace("__BODY__", "<h1>లింక్ పాతది</h1><p>ఈ పే లింక్ పని చేయదు లేదా సమయం అయిపోయింది. "
                                          "ASKODOX యాప్‌కి వెళ్లి మళ్లీ మొదలుపెట్టండి.</p>").replace("__CONFIG__", "null")
                            .replace("__ID__", '""').replace("__T__", '""'), status_code=404, headers=_PAGE_HEADERS)
    checkout = view.get("checkout") if not view.get("test") else None
    config = None
    if view.get("status") == "CREATED" and checkout and checkout.get("key_id") and checkout.get("order_id"):
        config = {"key": checkout["key_id"], "order_id": checkout["order_id"], "amount": int(checkout["amount"]),
                  "currency": checkout.get("currency") or "INR", "name": "ASKODOX",
                  "description": f"సేఫ్ పే · {len(view.get('holds') or [])} షాప్‌లు",
                  "notes": checkout.get("notes") or {}}
    shops = "".join(f"<li>{h.escape(str(x.get('shop') or 'షాప్'))} · &#8377;{int(x.get('amount_paise') or 0) / 100:,.2f}</li>"
                    for x in view.get("holds") or [])
    body = (f'<h1>సేఫ్ పే</h1><p class="amt">&#8377;{int(view.get("total_paise") or 0) / 100:,.2f}</p><ul>{shops}</ul>'
            f'<p id="status">స్థితి: <b>{h.escape(str(view.get("status")))}</b></p>'
            + ('<button id="pay">ఇప్పుడు కట్టు</button>' if config else '')
            + '<button id="check" class="sec">స్థితి చూడు</button>'
            '<p class="note">డబ్బు payment partner దగ్గర ఉంటుంది, ASKODOX దగ్గర కాదు. డెలివరీ తర్వాతే షాప్‌కి వెళ్తుంది. '
            'Card / UPI వివరాలు Razorpay పేజీలోనే వేస్తారు; ASKODOX చూడదు. అయిపోయాక ASKODOX యాప్‌కి తిరిగి వెళ్లండి.</p>')
    page = _PAGE.replace("__BODY__", body).replace("__CONFIG__", js.dumps(config).replace("</", "<\\/"))
    page = page.replace("__ID__", js.dumps(basket_id[:64]).replace("</", "<\\/")).replace("__T__", js.dumps(t).replace("</", "<\\/"))
    return HTMLResponse(page, headers=_PAGE_HEADERS)


_PAGE = """<!doctype html><html lang="te"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>ASKODOX సేఫ్ పే</title>
<style>body{font-family:system-ui,sans-serif;max-width:420px;margin:0 auto;padding:24px 16px;color:#101828;background:#fff}
h1{font-size:22px;margin:18px 0 4px}.amt{font-size:28px;font-weight:800;margin:0 0 12px}ul{padding-left:18px}
button{display:block;width:100%;padding:14px;margin:10px 0;border:0;border-radius:10px;font-size:16px;font-weight:700;
background:#2563EB;color:#fff}button.sec{background:#EEF2F6;color:#101828}.note{font-size:13px;color:#667085}</style>
</head><body>__BODY__
<script src="https://checkout.razorpay.com/v1/checkout.js"></script>
<script>
const CFG=__CONFIG__, ID=__ID__, T=__T__;
const WORD={HELD:"డబ్బు partner దగ్గర సురక్షితంగా ఉంది. యాప్‌కి వెళ్లండి.",CREATED:"",CANCELLED:"రద్దయింది."};
const show=(s,extra)=>{const el=document.getElementById("status");if(el)el.innerHTML="స్థితి: <b>"+s+"</b>"+((extra||WORD[s])?"<br>"+(extra||WORD[s]):"");
  if(s!=="CREATED"){const b=document.getElementById("pay");if(b)b.remove()}};
async function check(){const r=await fetch("/api/safe-pay/"+encodeURIComponent(ID)+"/status?t="+encodeURIComponent(T));
  const d=await r.json().catch(()=>({}));if(d.status)show(d.status)}
const c=document.getElementById("check");if(c)c.onclick=check;
const p=document.getElementById("pay");
if(p&&CFG&&window.Razorpay){p.onclick=()=>{const rzp=new Razorpay({key:CFG.key,order_id:CFG.order_id,amount:CFG.amount,
  currency:CFG.currency,name:CFG.name,description:CFG.description,notes:CFG.notes,
  handler:async(resp)=>{show("చూస్తున్నాం");const r=await fetch("/api/safe-pay/"+encodeURIComponent(ID)+"/confirm",{method:"POST",
    headers:{"Content-Type":"application/json"},body:JSON.stringify(Object.assign({t:T},resp))});
    const d=await r.json().catch(()=>({}));if(d.status)show(d.status);else show("చెక్ కాలేదు","స్థితి చూడు నొక్కండి.")}});
  rzp.on("payment.failed",()=>show("CREATED","ఆ ప్రయత్నం కాలేదు. మళ్లీ కట్టొచ్చు."));rzp.open()}}
else if(p){p.disabled=true;show("CREATED","Razorpay పేజీ రాలేదు. నెట్ చూసి మళ్లీ తెరవండి.")}
</script></body></html>"""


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
