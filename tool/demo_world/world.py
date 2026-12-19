"""DEMO WORLD (owner 2026-12-19): a pretend town on a TEST server -- one demo shop for EVERY business kit
(backend/app/services/business_kit.py, all categories x all subs), with items, stock, staff, a delivery person,
customers, and then every shop flow the kit uses, step by step, over real HTTP:

  counter bill cash / UPI / due + due paid, held bill, return (credit note), stock in / out / count,
  customer order from the in-app order desk -> accept -> preparing -> ready -> bill, customer cancel,
  order from the public shop link page, buyer cart checkout, delivery job -> rider yes -> picked -> done,
  flow pages (2 table + kitchen, 3 bookings, 4 job cards, 5 monthly + members, 6 enquiries, 7 classes,
  8 seats, 9 doctor OP), staff attendance, worker / hiring, camera endpoints with a sample photo,
  day close, reports, morning brief, low stock.

NEVER the live server: refuses a production address. Nothing real is sent (no AI / WhatsApp / push / payment
keys on the test server; UPI and cash are only recorded). Every person is a made-up number.

  python tool/demo_world/world.py --base http://127.0.0.1:8765 --secret <SESSION_TOKEN_SECRET> --out report.json
  [--only chicken,salon] [--limit 20] [--seed-only out_personas.json]
"""
from __future__ import annotations

import argparse
import base64
import io
import json
import os
import sys
import time
import traceback
import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

import httpx

HERE = os.path.dirname(os.path.abspath(__file__))
BACKEND = os.path.normpath(os.path.join(HERE, "..", "..", "backend"))
sys.path.insert(0, BACKEND)

from app.services import business_kit  # noqa: E402  (data only)
from app.services.session_tokens import issue_token  # noqa: E402

LIVE = ("podx-ai-connect-production", "admin.askodox.com", "askodox.com/api", "railway.app")


def _id(n: int = 16) -> str:
    return uuid.uuid4().hex[:n]


def phone_for(n: int) -> str:
    # 10-digit made-up numbers starting 70000 (never a real customer's series used by the shop)
    return f"70{n:08d}"


def sample_jpeg() -> str:
    """A small made-up picture (coloured blocks + numbers) for the camera paths."""
    try:
        from PIL import Image, ImageDraw

        img = Image.new("RGB", (320, 240), (240, 230, 210))
        d = ImageDraw.Draw(img)
        for i in range(6):
            d.rectangle([10 + i * 50, 40, 50 + i * 50, 200], fill=(200 - i * 20, 80 + i * 20, 60))
            d.text((15 + i * 50, 210), f"Rs{(i + 1) * 10}", fill=(0, 0, 0))
        buf = io.BytesIO()
        img.save(buf, "JPEG", quality=80)
        return base64.b64encode(buf.getvalue()).decode()
    except Exception:
        return base64.b64encode(b"\xff\xd8\xff\xd9").decode()


class World:
    def __init__(self, base: str, secret: str, fake_ip: bool = True) -> None:
        if any(x in base for x in LIVE):
            raise SystemExit("REFUSED: demo world never runs on the live server")
        self.base = base.rstrip("/")
        self.secret = secret
        self.c = httpx.Client(base_url=self.base, timeout=60, follow_redirects=False)
        self.results: List[Dict[str, Any]] = []
        self.kit = ""
        self.ip_n = 0
        self.fake_ip = fake_ip
        self.photo = sample_jpeg()

    # ---------------------------------------------------------------- http helpers
    def h(self, phone: str) -> Dict[str, str]:
        self.ip_n += 1
        hd = {"Authorization": f"Bearer {issue_token('app-phone-' + phone, self.secret)}"}
        if self.fake_ip:
            hd["X-Real-IP"] = f"10.{(self.ip_n >> 16) & 255}.{(self.ip_n >> 8) & 255}.{self.ip_n & 255}"
        return hd

    def call(self, method: str, path: str, phone: Optional[str] = None, **kw) -> httpx.Response:
        headers = kw.pop("headers", {}) or {}
        if phone:
            headers.update(self.h(phone))
        elif self.fake_ip:
            self.ip_n += 1
            headers["X-Real-IP"] = f"11.{(self.ip_n >> 16) & 255}.{(self.ip_n >> 8) & 255}.{self.ip_n & 255}"
        return self.c.request(method, path, headers=headers, **kw)

    def step(self, name: str, fn: Callable[[], Any], need: bool = False) -> Any:
        t0 = time.time()
        try:
            out = fn()
            self.results.append({"kit": self.kit, "step": name, "ok": True, "ms": int((time.time() - t0) * 1000)})
            return out
        except Exception as e:  # recorded, the run goes on
            msg = str(e)
            if not isinstance(e, StepFail):
                msg = f"{type(e).__name__}: {e} | {traceback.format_exc().splitlines()[-2][:160]}"
            self.results.append({"kit": self.kit, "step": name, "ok": False, "ms": int((time.time() - t0) * 1000),
                                 "error": msg[:600]})
            if need:
                raise SkipKit(name)
            return None


class StepFail(Exception):
    pass


class SkipKit(Exception):
    pass


def ok(r: httpx.Response, *codes: int) -> Any:
    codes = codes or (200, 201)
    if r.status_code not in codes:
        raise StepFail(f"{r.request.method} {r.request.url.path} -> {r.status_code} {r.text[:400]}")
    try:
        return r.json()
    except Exception:
        return r.text


def first_id(d: Any) -> str:
    if isinstance(d, dict):
        for k in ("id", "product_id", "invoice_id", "order_id", "job_id"):
            if d.get(k):
                return str(d[k])
        for k in ("product", "invoice", "order", "job", "item", "booking", "member", "lead", "doctor", "token",
                  "show", "unit", "plan", "class", "student", "request"):
            if isinstance(d.get(k), dict) and d[k].get("id"):
                return str(d[k]["id"])
    raise StepFail(f"no id in {str(d)[:300]}")


# ---------------------------------------------------------------------------- products per kit
UNITS = {"meat_fish": "kg", "veg_fruits": "kg", "grocery": "kg", "food": "plate", "dairy_bakery": "pcs"}


def demo_items(cat: str, sub: Dict[str, Any]) -> List[Dict[str, Any]]:
    unit = UNITS.get(cat, "pcs")
    name = sub.get("en") or sub["key"]
    return [{"name": f"{name} item {i}", "unit": unit, "price_paise": 1000 * (i + 1) + 500, "track_stock": True}
            for i in range(1, 6)]


# ---------------------------------------------------------------------------- one kit
def run_kit(w: World, n: int, cat: Dict[str, Any], sub: Dict[str, Any], personas: Dict[str, Any]) -> None:
    w.kit = f"{cat['key']}/{sub['key']}"
    owner = phone_for(n * 10 + 1)
    cashier = phone_for(n * 10 + 2)
    rider = phone_for(n * 10 + 3)
    buyer = phone_for(n * 10 + 4)
    buyer2 = phone_for(n * 10 + 5)
    flows = [str(f) for f in sub.get("flows") or ["1"]]
    kind = sub.get("kind") or "general"

    biz = w.step("shop: create", lambda: first_id(ok(w.call("POST", "/api/pos/businesses", owner, json={
        "name": f"Demo {sub.get('en') or sub['key']}"[:60], "state_code": "36", "template": kind}))), need=True)
    B = f"/api/pos/businesses/{biz}"
    w.step("shop: kit profile", lambda: ok(w.call("PUT", f"/api/shops/{biz}/profile", owner, json={
        "category": cat["key"], "subcategory": sub["key"], "description": "Demo shop for testing",
        "address": "Main road, Vuyyuru"})))
    kit = w.step("shop: kit loads", lambda: ok(w.call("GET", B, owner)).get("kit") or {})
    if kit is not None and kit.get("subs") is not None and sub["key"] not in (kit.get("subs") or []):
        w.results.append({"kit": w.kit, "step": "shop: kit matches", "ok": False,
                          "error": f"kit subs {kit.get('subs')} miss {sub['key']}"})

    # items + stock
    prods: List[str] = []
    for it in demo_items(cat["key"], sub):
        pid = w.step(f"items: add {it['name'][-6:]}", lambda it=it: first_id(ok(w.call("POST", f"{B}/products", owner, json=it))))
        if pid:
            prods.append(pid)
    if not prods:
        raise SkipKit("no items")
    p0, p1 = prods[0], prods[1 % len(prods)]
    for pid in prods:
        w.step("stock: in (purchase)", lambda pid=pid: ok(w.call("POST", f"{B}/stock", owner, json={
            "product_id": pid, "kind": "purchase", "qty_milli": 100000, "reason": "demo stock"})))
    w.step("stock: wastage out", lambda: ok(w.call("POST", f"{B}/stock", owner, json={
        "product_id": p1, "kind": "wastage", "qty_milli": 1000, "reason": "damaged"})))
    w.step("stock: count", lambda: ok(w.call("POST", f"{B}/stock", owner, json={
        "product_id": p1, "kind": "count", "qty_milli": 98000, "reason": "count"})))
    w.step("stock: read", lambda: ok(w.call("GET", f"{B}/stock/{p0}", owner)))

    # staff
    w.step("staff: add cashier", lambda: ok(w.call("POST", f"{B}/members", owner, json={"phone": cashier, "role": "cashier"})))
    w.step("staff: add delivery", lambda: ok(w.call("POST", f"{B}/members", owner, json={"phone": rider, "role": "delivery"})))
    w.step("staff: attendance setup (shop pin)", lambda: ok(w.call("PUT", f"{B}/attendance/settings", owner, json={
        "pin_lat": 16.36, "pin_lng": 80.84, "radius_m": 200, "own_phone": True})))
    w.step("staff: attendance in", lambda: ok(w.call("POST", f"{B}/attendance/check", cashier, json={
        "action": "in", "method": "device_lock", "lat": 16.36, "lng": 80.84})))
    w.step("staff: attendance today", lambda: ok(w.call("GET", f"{B}/attendance/today", owner)))

    # counter bills
    cust = w.step("customer: add", lambda: first_id(ok(w.call("POST", f"{B}/customers", owner, json={"name": "Ravi demo", "phone": buyer}))))
    line = [{"product_id": p0, "qty_milli": 2000}]
    price = 2 * 2500
    w.step("bill: cash (cashier)", lambda: ok(w.call("POST", f"{B}/invoices", cashier, json={
        "client_txn_id": _id(), "lines": line, "payments": [{"method": "cash", "amount_paise": price}]})))
    inv = w.step("bill: UPI", lambda: first_id(ok(w.call("POST", f"{B}/invoices", owner, json={
        "client_txn_id": _id(), "lines": line, "payments": [{"method": "upi", "amount_paise": price}]}))))
    if cust:
        w.step("bill: due (baaki)", lambda: ok(w.call("POST", f"{B}/invoices", owner, json={
            "client_txn_id": _id(), "customer_id": cust, "lines": line, "payments": []})))
        w.step("due: paid back", lambda: ok(w.call("POST", f"{B}/customers/{cust}/payments", owner, json={
            "client_txn_id": _id(), "method": "cash", "amount_paise": 2000})))
        w.step("due: list", lambda: ok(w.call("GET", f"{B}/dues", owner)))
    w.step("bill: quick bill", lambda: ok(w.call("POST", f"{B}/quick-bill", owner, json={
        "lines": [{"name": "Misc", "amount_paise": 3000}], "advance_paise": 0, "name": "Walk-in", "client_txn_id": _id()})))
    w.step("bill: held", lambda: ok(w.call("POST", f"{B}/drafts", owner, json={
        "kind": "hold", "title": "Table 2", "payload": {"lines": line}})))
    w.step("bill: held list", lambda: ok(w.call("GET", f"{B}/drafts", owner)))
    if inv:
        w.step("return: credit note", lambda: ok(w.call("POST", f"{B}/invoices/{inv}/credit-notes", owner, json={
            "client_txn_id": _id(), "lines": [{"line_no": 1, "qty_milli": 1000, "restock": True}], "reason": "damaged",
            "refund": {"method": "upi", "amount_paise": 2500}})))
    bad = w.step("bill: cancel", lambda: first_id(ok(w.call("POST", f"{B}/invoices", owner, json={
        "client_txn_id": _id(), "lines": line, "payments": [{"method": "cash", "amount_paise": price}]}))))
    if bad:
        w.step("bill: cancelled", lambda: ok(w.call("POST", f"{B}/invoices/{bad}/cancel", owner, json={"reason": "wrong item"})))
    # same txn id twice = one bill (phone retry safety)
    tx = _id()
    body = {"client_txn_id": tx, "lines": line, "payments": [{"method": "cash", "amount_paise": price}]}
    a = w.step("bill: retry safe 1", lambda: first_id(ok(w.call("POST", f"{B}/invoices", owner, json=body))))
    b = w.step("bill: retry safe 2", lambda: first_id(ok(w.call("POST", f"{B}/invoices", owner, json=body))))
    if a and b and a != b:
        w.results.append({"kit": w.kit, "step": "bill: retry = one bill", "ok": False, "error": f"two bills {a} {b}"})

    # numbers must add up: stock of item 0 went down by the bills, the due shows what is left
    def stock_check():
        st = ok(w.call("GET", f"{B}/stock/{p0}", owner))
        moves = st.get("moves") if isinstance(st, dict) else None
        if not moves:
            raise StepFail(f"no stock moves in {str(st)[:200]}")
        have = max(moves, key=lambda m: m.get("at") or "").get("balance_milli")
        if not (0 < int(have) < 100000):
            raise StepFail(f"stock after bills = {have}, expected below 100000 (bills must take stock out)")
    w.step("check: bills took stock out", stock_check)
    if cust:
        def due_check():
            d = ok(w.call("GET", f"{B}/customers/{cust}", owner))
            if int(d.get("balance_paise", -1)) != price - 2000:
                raise StepFail(f"due = {d.get('balance_paise')}, expected {price - 2000}")
        w.step("check: due adds up", due_check)

    # customer orders from the in-app order desk
    code = f"ASKODOX-ORDER:{biz}"
    w.step("order: customer sees menu", lambda: ok(w.call("GET", "/api/pos/order-desk/resolve", buyer, params={"code": code})))

    def place(who: str, kind_: str = "takeaway") -> str:
        body = {"code": code, "items": [{"product_id": p0, "qty": 2}], "client_txn_id": _id(), "kind": kind_,
                "name": "Demo buyer", "phone": who}
        if kind_ == "delivery":
            body["address"] = "House 4, Gandhi road, Vuyyuru"
        return first_id(ok(w.call("POST", "/api/pos/order-desk/orders", who, json=body)))

    o1 = w.step("order: customer places (takeaway)", lambda: place(buyer))
    if o1:
        w.step("order: shop sees new", lambda: ok(w.call("GET", f"{B}/desk/orders", owner, params={"lane": "new"})))
        w.step("order: shop accepts", lambda: ok(w.call("POST", f"{B}/desk/orders/{o1}/confirm", owner, json={"decisions": {}})))
        for st in ("preparing", "ready"):
            w.step(f"order: {st}", lambda st=st: ok(w.call("POST", f"{B}/desk/orders/{o1}/advance", owner, json={"stage": st})))
        w.step("order: bill", lambda: ok(w.call("POST", f"{B}/desk/orders/{o1}/bill", owner, json={"pay_full": "cash"})))
        w.step("order: customer tracks", lambda: ok(w.call("GET", f"/api/pos/order-desk/mine/{o1}", buyer)))
    o2 = w.step("order: customer places 2", lambda: place(buyer2))
    if o2:
        w.step("order: customer cancels", lambda: ok(w.call("POST", f"/api/pos/order-desk/mine/{o2}/cancel", buyer2, json={})))
    o3 = w.step("order: place 3 (shop rejects)", lambda: place(buyer2))
    if o3:
        w.step("order: shop rejects", lambda: ok(w.call("POST", f"{B}/desk/orders/{o3}/reject", owner, json={"reason": "closed"})))

    # delivery: order -> job -> rider
    w.step("rider: goes free", lambda: ok(w.call("PUT", "/api/me/work-status", rider, json={"colour": "free"})))
    od = w.step("delivery: customer orders home delivery", lambda: place(buyer, "delivery"))
    if od:
        w.step("delivery: shop accepts", lambda: ok(w.call("POST", f"{B}/desk/orders/{od}/confirm", owner, json={"decisions": {}}), 200, 409))
    w.step("rider: agrees trip location", lambda: ok(w.call("POST", "/api/dispatch/consent", rider, json={})))
    job = w.step("delivery: job made", lambda: first_id(ok(w.call("POST", f"{B}/delivery-jobs", owner, json={
        "to": "House 4, Gandhi road", "item": "Demo parcel", "fee_paise": 3000, "collect_paise": 5000, "ask": "auto",
        **({"desk_order_id": od} if od else {})}))))
    if job:
        w.step("delivery: rider sees job", lambda: ok(w.call("GET", "/api/me/delivery-jobs", rider)))
        w.step("delivery: rider says now", lambda: ok(w.call("POST", f"/api/me/delivery-jobs/{job}/answer", rider, json={"answer": "now"})))
        w.step("delivery: picked", lambda: ok(w.call("POST", f"/api/me/delivery-jobs/{job}/step", rider, json={"step": "picked"})))
        w.step("delivery: done + cash", lambda: ok(w.call("POST", f"/api/me/delivery-jobs/{job}/step", rider, json={"step": "done", "money": "cash"})))
        w.step("delivery: live board", lambda: ok(w.call("GET", f"{B}/desk/deliveries", owner)))
        w.step("delivery: day list", lambda: ok(w.call("GET", f"{B}/delivery-jobs/day", owner)))
    w.step("fast order: counter parcel one tap", lambda: ok(w.call("POST", f"{B}/desk/fast-order", owner, json={
        "items": [{"product_id": p0, "qty": 1}], "client_txn_id": _id(), "kind": "takeaway", "name": "Counter",
        "source": "counter", "pay": "cash"})))

    # public shop link
    slug = f"demo-{sub['key'].replace('_', '-')}-{n}-{_id(4)}"[:40]
    if w.step("link: set", lambda: ok(w.call("PUT", f"{B}/link", owner, json={"slug": slug}))) is not None:
        w.step("link: page opens", lambda: ok(w.call("GET", f"/s/{slug}"), 200))
        def link_order():
            r = w.call("POST", f"/s/{slug}/order", data={f"q_{p0}": "1", "name": "Link buyer", "phone": buyer2,
                                                          "kind": "takeaway", "txn": _id(), "via": "shop", "website": ""})
            if r.status_code not in (303, 302):
                raise StepFail(f"link order -> {r.status_code} {r.text[:300]}")
            return r.headers.get("location")
        loc = w.step("link: order placed", link_order)
        if loc:
            w.step("link: order page", lambda: ok(w.call("GET", loc), 200))

    # buyer cart
    w.step("online: shop online", lambda: ok(w.call("PUT", f"{B}/online", owner, json={"channel": "both"})))
    w.step("online: item online", lambda: ok(w.call("PUT", f"{B}/products/{p0}/online", owner, json={"online": True})))
    if w.step("cart: add", lambda: ok(w.call("POST", "/api/me/cart/items", buyer, json={"business_id": biz, "product_id": p0, "qty": 1}))) is not None:
        cb = {"kind": "takeaway", "pay_way": "direct", "name": "Cart buyer", "phone": buyer, "business_id": biz}
        pv = w.step("cart: preview", lambda: ok(w.call("POST", "/api/me/cart/checkout/preview", buyer, json=cb)))
        if isinstance(pv, dict):
            th = pv.get("totals_hash") or (pv.get("preview") or {}).get("totals_hash")
            w.step("cart: checkout", lambda: ok(w.call("POST", "/api/me/cart/checkout", buyer, json={
                **cb, "client_txn_id": _id(), "totals_hash": th})))

    # flow pages
    if "2" in flows:
        tbl = w.step("flow2: table", lambda: first_id(ok(w.call("POST", f"{B}/tables", owner, json={"name": "T1", "seats": 4}))))
        if tbl:
            ordr = w.step("flow2: dine-in order", lambda: first_id(ok(w.call("POST", f"{B}/orders", owner, json={"kind": "dine_in", "table_id": tbl, "guests": 2}))))
            if ordr:
                w.step("flow2: add items", lambda: ok(w.call("POST", f"{B}/orders/{ordr}/items", owner, json={"items": [{"product_id": p0, "qty_milli": 1000}]})))
                kot = w.step("flow2: KOT", lambda: ok(w.call("POST", f"{B}/orders/{ordr}/kot", owner, json={})))
                w.step("flow2: kitchen list", lambda: ok(w.call("GET", f"{B}/kitchen", owner)))
                w.step("flow2: table bill", lambda: ok(w.call("POST", f"{B}/orders/{ordr}/bill", owner, json={
                    "client_txn_id": _id(), "payments": [{"method": "cash", "amount_paise": 2500}]})))
    if "3" in flows:
        bi = w.step("flow3: booking item", lambda: first_id(ok(w.call("POST", f"{B}/book-items", owner, json={
            "name": "Slot", "mode": "slot", "slot_minutes": 30, "capacity": 2, "price_paise": 10000}))))
        if bi:
            at = (datetime.now(timezone.utc) + timedelta(days=1)).replace(hour=5, minute=0, second=0, microsecond=0).isoformat()
            bk = w.step("flow3: booking", lambda: first_id(ok(w.call("POST", f"{B}/bookings", owner, json={
                "item_id": bi, "at": at, "people": 1, "name": "Booker", "phone": buyer}))))
            if bk:
                w.step("flow3: arrived", lambda: ok(w.call("POST", f"{B}/bookings/{bk}/status", owner, json={"status": "arrived"})))
                w.step("flow3: done", lambda: ok(w.call("POST", f"{B}/bookings/{bk}/status", owner, json={"status": "done"})))
    if "4" in flows:
        jc = w.step("flow4: job card", lambda: first_id(ok(w.call("POST", f"{B}/jobs", owner, json={
            "item": "Demo repair", "name": "Job customer", "phone": buyer, "estimate_paise": 50000, "advance_paise": 10000,
            "ready_by": (date.today() + timedelta(days=2)).isoformat()}))))
        if jc:
            for st in ("working", "ready", "delivered"):
                w.step(f"flow4: {st}", lambda st=st: ok(w.call("PATCH", f"{B}/jobs/{jc}", owner, json={"status": st})))
    if "5" in flows:
        pl = w.step("flow5: monthly plan", lambda: first_id(ok(w.call("POST", f"{B}/monthly/plans", owner, json={"name": "Monthly", "amount_paise": 50000}))))
        if pl:
            w.step("flow5: monthly member", lambda: ok(w.call("POST", f"{B}/monthly/members", owner, json={"plan_id": pl, "name": "Member", "due_day": 5})))
        mem = w.step("flow5: membership", lambda: first_id(ok(w.call("POST", f"{B}/memberships", owner, json={
            "name": "Gym member", "phone": buyer, "months": 1, "fee_paise": 80000, "paid": True}))))
        if mem:
            w.step("flow5: visit", lambda: ok(w.call("POST", f"{B}/memberships/{mem}/visit", owner, json={"came": True})))
    if "6" in flows:
        ld = w.step("flow6: enquiry", lambda: first_id(ok(w.call("POST", f"{B}/crm/leads", owner, json={"kind": "enquiry", "name": "Enquirer", "phone": buyer2}))))
        if ld:
            w.step("flow6: follow-up", lambda: ok(w.call("POST", f"{B}/crm/followups", owner, json={
                "due_at": (datetime.now(timezone.utc) + timedelta(days=1)).strftime("%Y-%m-%dT%H:%M"), "note": "call back", "lead_id": ld})))
    if "7" in flows:
        cl = w.step("flow7: class", lambda: first_id(ok(w.call("POST", f"{B}/school/classes", owner, json={"name": "Class 5"}))))
        if cl:
            w.step("flow7: student", lambda: ok(w.call("POST", f"{B}/school/students", owner, json={"class_id": cl, "name": "Student", "parent_phone": buyer})))
    if "8" in flows:
        un = w.step("flow8: seat hall", lambda: first_id(ok(w.call("POST", f"{B}/seat-units", owner, json={"name": "Hall", "rows": 3, "per_row": 5}))))
        if un:
            sh = w.step("flow8: show", lambda: first_id(ok(w.call("POST", f"{B}/shows", owner, json={
                "unit_id": un, "title": "Evening", "starts_at": (datetime.now(timezone.utc) + timedelta(days=1)).isoformat(),
                "prices": {"Normal": 10000}}))))
            if sh:
                w.step("flow8: sell seat", lambda: ok(w.call("POST", f"{B}/shows/{sh}/sell", owner, json={"seats": ["A1"], "name": "Viewer", "phone": buyer})))
    if "9" in flows:
        dr = w.step("flow9: doctor", lambda: first_id(ok(w.call("POST", f"{B}/op/doctors", owner, json={"name": "Dr Demo", "department": "General", "fee_paise": 20000}))))
        if dr:
            tk = w.step("flow9: OP token", lambda: first_id(ok(w.call("POST", f"{B}/op/tokens", owner, json={"doctor_id": dr, "name": "Patient", "phone": buyer}))))
            if tk:
                w.step("flow9: in", lambda: ok(w.call("POST", f"{B}/op/tokens/{tk}/status", owner, json={"status": "in"})))
                w.step("flow9: done", lambda: ok(w.call("POST", f"{B}/op/tokens/{tk}/status", owner, json={"status": "done"})))

    # camera with a sample photo (no AI on the test server: it must answer calmly, never crash)
    w.step("camera: show the camera (read)", lambda: ok(w.call("POST", f"{B}/camera-work/read", owner, json={
        "images": [{"data": w.photo, "mime": "image/jpeg"}], "hint": ""}), 200, 402, 503))

    # reports + day close
    for nm, path in (("report: day", f"{B}/reports/day"), ("report: sales", f"{B}/sales"), ("report: GST", f"{B}/reports/gst?date_from={date.today().replace(day=1).isoformat()}&date_to={date.today().isoformat()}"),
                     ("report: stock value", f"{B}/reports/valuation"), ("report: hub", f"{B}/hub"),
                     ("morning brief", f"{B}/morning-brief"), ("low stock automations", f"{B}/automations")):
        w.step(nm, lambda path=path: ok(w.call("GET", path, owner)))
    w.step("day close", lambda: ok(w.call("POST", f"{B}/day-close", owner, json={
        "local_date": date.today().isoformat(), "counted_cash_paise": 10000, "opening_float_paise": 0})))
    # a stranger must not see this shop
    w.step("safety: stranger blocked", lambda: ok(w.call("GET", B, buyer2), 403, 404))

    if not personas:
        personas.update({"owner": owner, "cashier": cashier, "rider": rider, "buyer": buyer, "shop_id": biz,
                         "kit": w.kit, "slug": slug})


def run_people(w: World) -> None:
    """Jobs / workers / delivery partners (not tied to one kit)."""
    w.kit = "people/jobs"
    worker = phone_for(99999001)
    giver = phone_for(99999002)
    w.step("worker: profile", lambda: ok(w.call("PUT", "/api/me/work", worker, json={
        "name": "Demo worker", "work_types": ["delivery", "helper"], "town": "Vuyyuru", "km": 10, "adult": True})))
    types = w.step("hire: work types", lambda: ok(w.call("GET", "/api/hire/work-types", giver)))
    biz = w.step("hire: giver shop", lambda: first_id(ok(w.call("POST", "/api/pos/businesses", giver, json={"name": "Hiring shop", "state_code": "36"}))))
    if biz:
        w.step("hire: business set up for workers", lambda: ok(w.call("PUT", f"/api/pos/businesses/{biz}/workforce", giver, json={
            "udyam": "UDYAM-AP-01-0000001", "address": "Main road, Vuyyuru", "agency": True, "assigned_money": "cash", "lat": 16.36, "lon": 80.84})))
        wt = "helper"
        if isinstance(types, dict):
            lst = types.get("types") or types.get("work_types") or []
            if lst and isinstance(lst[0], dict):
                wt = lst[0].get("key") or wt
        w.step("hire: customer books a worker", lambda: ok(w.call("POST", "/api/hire/orders", phone_for(99999003), json={
            "work_type": wt, "business_id": biz, "details": "Loading 2 hours", "place": "Vuyyuru",
            "at": (datetime.now(timezone.utc) + timedelta(hours=3)).isoformat(), "price_paise": 50000})))
    w.step("delivery partner: apply", lambda: ok(w.call("POST", "/api/delivery/partners/apply", worker, json={
        "name": "Demo rider", "vehicle": "bike", "town": "Vuyyuru"}), 200, 201, 409, 422))
    w.step("me: morning brief", lambda: ok(w.call("GET", "/api/me/morning-brief", worker)))
    w.step("camera: photo count", lambda: ok(w.call("POST", "/api/me/photo-count/read", worker, json={
        "data": w.photo, "mime": "image/jpeg", "what": "items", "grades": []}), 200, 402, 503))
    w.step("camera: cash count", lambda: ok(w.call("POST", "/api/me/cash-count/read", worker, json={
        "data": w.photo, "mime": "image/jpeg"}), 200, 402, 503))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True)
    ap.add_argument("--secret", required=True)
    ap.add_argument("--out", default="demo_world.json")
    ap.add_argument("--only", default="")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--personas", default="")
    ap.add_argument("--staff-db", default="", help="TEST database file: the demo owner becomes ASKODOX staff there, "
                                                   "so the phone test sees every early-access page as the owner does")
    a = ap.parse_args()
    w = World(a.base, a.secret)
    only = {x.strip() for x in a.only.split(",") if x.strip()}
    personas: Dict[str, Any] = {}
    n = 0
    t0 = time.time()
    kits = 0
    for cat in business_kit.DEFAULT_CATEGORIES:
        for sub in cat.get("subs") or []:
            if only and sub["key"] not in only:
                continue
            n += 1
            if a.limit and n > a.limit:
                break
            kits += 1
            try:
                run_kit(w, n, cat, sub, personas)
            except SkipKit as e:
                w.results.append({"kit": w.kit, "step": "kit stopped", "ok": False, "error": f"stopped at {e}"})
            except Exception as e:
                w.results.append({"kit": w.kit, "step": "kit crashed", "ok": False, "error": repr(e)[:400]})
    run_people(w)
    fails = [r for r in w.results if not r["ok"]]
    out = {"kits": kits, "steps": len(w.results), "passed": len(w.results) - len(fails), "failed": len(fails),
           "seconds": int(time.time() - t0), "results": w.results}
    with open(a.out, "w") as f:
        json.dump(out, f, ensure_ascii=False, indent=1)
    if a.staff_db and personas.get("owner"):
        from app.repositories.command_center_repository import CommandCenterRepository

        repo = CommandCenterRepository(a.staff_db)
        row = repo.create_staff("Demo world owner", "viewer", [], created_by="demo-world")
        sid = row.get("id") or (row.get("staff") or {}).get("id")
        repo.link_staff_app_user(int(sid), "app-phone-" + personas["owner"])
        print("demo owner is staff on the TEST database (early-access pages open)")
    if a.personas:
        with open(a.personas, "w") as f:
            json.dump(personas, f)
    by: Dict[str, int] = {}
    for r in fails:
        by[r["step"]] = by.get(r["step"], 0) + 1
    print(f"kits={kits} steps={out['steps']} passed={out['passed']} failed={out['failed']} in {out['seconds']}s")
    for k, v in sorted(by.items(), key=lambda x: -x[1])[:60]:
        ex = next(r["error"] for r in fails if r["step"] == k)
        print(f"  {v:4d} x {k}: {ex[:220]}")


if __name__ == "__main__":
    main()
