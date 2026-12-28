"""One cart from many shops (owner 2026-12-11, marketplace gap 6; design docs/designs/marketplace-gaps 3.6 + 8).

A buyer adds items from any ASKODOX shop into ONE cart. The checkout preview lists, per shop, the items, the total,
when it reaches (delivery_promise) and anything that stops a shop (closed, finished, only N left, ask the price) BEFORE
the buyer's one yes. The yes places one normal buyer order per shop (``PosFrontDesk.place(..., source="cart")``), so
each shop's own rules, auto-accept and bill-on-accept run exactly as for a shop-link order. Nothing is paid here:
pay way ``direct`` = each shop's own UPI / cash as today; ``escrow`` = the safe-pay partner (services/escrow.py) and
the orders wait in ``awaiting_pay`` until the money is held.

A shop never sees the other shops of a basket. A preview carries ``totals_hash``; a checkout with another hash gets
409 ``changed`` and the new preview (the buyer is asked again, never charged silently)."""
from __future__ import annotations

import hashlib
import json
import sqlite3
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services.pos_frontdesk import QR_PREFIX, PosFrontDesk
from app.services.pos_store import PosError, _clean, _id
from app.services.how_many import how_many

MAX_SHOPS = 15
MAX_LINES = 60
PAY_WAYS = ("direct", "escrow")
KINDS = ("takeaway", "delivery")

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS buyer_cart_items (user_id TEXT NOT NULL, business_id TEXT NOT NULL,"
    " product_id TEXT NOT NULL, qty_milli INTEGER NOT NULL, note TEXT NOT NULL DEFAULT '', added_at TEXT NOT NULL,"
    " PRIMARY KEY (user_id, business_id, product_id))",
    "CREATE TABLE IF NOT EXISTS buyer_baskets (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, client_txn_id TEXT NOT NULL,"
    " order_ids TEXT NOT NULL DEFAULT '[]', refused TEXT NOT NULL DEFAULT '[]', total_paise INTEGER NOT NULL DEFAULT 0,"
    " pay_way TEXT NOT NULL DEFAULT 'direct', escrow_id TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,"
    " UNIQUE (user_id, client_txn_id))",
    "CREATE INDEX IF NOT EXISTS buyer_baskets_user ON buyer_baskets (user_id, created_at)",
)


def _rupees(paise: int) -> str:
    return f"₹{paise / 100:,.0f}" if paise % 100 == 0 else f"₹{paise / 100:,.2f}"


class BuyerCart:
    """``escrow_ok(user, business_ids) -> {business_id: bool}`` says which shops can take safe pay for this buyer
    (flag + provider + tester / linked account); None = safe pay is off everywhere."""

    def __init__(self, desk: PosFrontDesk, *,
                 escrow_ok: Optional[Callable[[str, List[str]], Dict[str, bool]]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.desk = desk
        self.store = desk.store
        self.escrow_ok = escrow_ok
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self.store._tx() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    # ------------------------------------------------------------------------------------------------- cart ---
    def set_item(self, user: str, business_id: str, product_id: str, qty: float, note: str = "") -> Dict[str, Any]:
        """Set an item's quantity in the cart; 0 removes it."""
        try:
            qty_milli = int(round(float(qty) * 1000))
        except (TypeError, ValueError):
            raise PosError(400, "qty", "Quantity must be a number.")
        if not 0 <= qty_milli <= 50_000:
            raise PosError(400, "qty", "Quantity must be between 0 and 50.")
        with self.store._tx() as conn:
            if qty_milli == 0:
                conn.execute("DELETE FROM buyer_cart_items WHERE user_id = ? AND business_id = ? AND product_id = ?",
                             (user, business_id, product_id))
            else:
                product = conn.execute("SELECT id FROM pos_products WHERE id = ? AND business_id = ? AND active = 1",
                                       (product_id, business_id)).fetchone()
                if product is None:
                    raise PosError(404, "product", "This item is not in that shop any more.")
                have = conn.execute("SELECT 1 FROM buyer_cart_items WHERE user_id = ? AND business_id = ? AND"
                                    " product_id = ?", (user, business_id, product_id)).fetchone()
                if have is None:
                    lines = conn.execute("SELECT COUNT(*) FROM buyer_cart_items WHERE user_id = ?", (user,)).fetchone()[0]
                    shops = {r[0] for r in conn.execute("SELECT DISTINCT business_id FROM buyer_cart_items"
                                                         " WHERE user_id = ?", (user,))}
                    if lines >= MAX_LINES:
                        raise PosError(409, "cart_full", f"కార్ట్‌లో {how_many(MAX_LINES, 'ఐటమ్', 'ఐటమ్స్')} వరకే (up to {MAX_LINES} items).")
                    if business_id not in shops and len(shops) >= MAX_SHOPS:
                        raise PosError(409, "cart_full", f"ఒక కార్ట్‌లో {MAX_SHOPS} షాప్‌ల వరకే (up to {MAX_SHOPS} shops).")
                conn.execute(
                    "INSERT INTO buyer_cart_items (user_id, business_id, product_id, qty_milli, note, added_at)"
                    " VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (user_id, business_id, product_id) DO UPDATE SET"
                    " qty_milli = excluded.qty_milli, note = excluded.note",
                    (user, business_id, product_id, qty_milli, _clean(note, 120), self.clock().isoformat()))
        return self.view(user)

    def clear(self, user: str, business_id: str = "") -> Dict[str, Any]:
        with self.store._tx() as conn:
            if business_id:
                conn.execute("DELETE FROM buyer_cart_items WHERE user_id = ? AND business_id = ?", (user, business_id))
            else:
                conn.execute("DELETE FROM buyer_cart_items WHERE user_id = ?", (user,))
        return self.view(user)

    def _shops(self, conn: sqlite3.Connection, user: str, kind: str = "takeaway", lat: Any = None,
               lng: Any = None) -> List[Dict[str, Any]]:
        rows = conn.execute("SELECT * FROM buyer_cart_items WHERE user_id = ? ORDER BY added_at, rowid", (user,)).fetchall()
        by_shop: Dict[str, List[sqlite3.Row]] = {}
        for r in rows:
            by_shop.setdefault(r["business_id"], []).append(r)
        from app.services import delivery_promise

        now = self.clock()
        shops = []
        for biz, lines in by_shop.items():
            business = conn.execute("SELECT id, name, status FROM pos_businesses WHERE id = ?", (biz,)).fetchone()
            if business is None:
                shops.append({"business_id": biz, "name": "", "open": False, "lines": [],
                              "problems": [{"code": "gone", "text": "ఈ షాప్ ASKODOX లో లేదు (shop gone)."}],
                              "total_paise": 0})
                continue
            menu = {m["id"]: m for m in self.desk._menu(conn, biz)}
            out_lines, problems, total = [], [], 0
            for r in lines:
                item = menu.get(r["product_id"])
                line = {"product_id": r["product_id"], "qty": r["qty_milli"] / 1000, "note": r["note"]}
                if item is None:
                    line.update(name="", ok=False, why="not_on_menu")
                    problems.append({"code": "unavailable", "product_id": r["product_id"],
                                     "text": "ఒక ఐటమ్ ఈరోజు మెనూలో లేదు (an item is not on the menu today)."})
                    out_lines.append(line)
                    continue
                line.update(name=item["name"], name_te=item.get("name_te") or "", unit=item.get("unit") or "",
                            price_paise=item["price_paise"], has_photo=item.get("has_photo", False), ok=True)
                if item.get("ask_price"):
                    line.update(ok=False, why="ask_price")
                    problems.append({"code": "ask_price", "product_id": r["product_id"],
                                     "text": f"{item['name']}: ధర షాప్‌ని అడగండి (ask the shop for the price)."})
                elif not item["available"]:
                    line.update(ok=False, why="unavailable")
                    problems.append({"code": "unavailable", "product_id": r["product_id"],
                                     "text": f"{item['name']} ఈరోజు అయిపోయింది (finished for today)."})
                else:
                    left = item.get("only_left")
                    if left is not None:
                        line["only_left"] = left
                        if r["qty_milli"] > int(round(left * 1000)):
                            line.update(ok=False, why="short", left=left)
                            problems.append({"code": "short", "product_id": r["product_id"], "left": left,
                                             "text": f"{item['name']}: {left:g} మాత్రమే ఉంది, {left:g} తీసుకోనా? "
                                                     "అవును / సరిచెయ్యి / కాదు"})
                if line["ok"]:
                    line["line_paise"] = item["price_paise"] * r["qty_milli"] // 1000
                    total += line["line_paise"]
                out_lines.append(line)
            is_open = (business["status"] or "open") == "open"
            if not is_open:
                problems.insert(0, {"code": "closed", "text": "ఈ షాప్ ఇప్పుడు తెరిచి లేదు (closed right now)."})
            km = None
            if kind == "delivery" and lat is not None and lng is not None:
                pin = self.desk.shop_pins([biz]).get(biz)
                if pin:
                    km = self.desk._km(pin, (float(lat), float(lng)))
            try:
                promise = delivery_promise.promise(conn, biz, kind, now, km=km)
                promise_text = delivery_promise.describe(promise.get("by"), promise.get("how") or "", now)
            except Exception:
                promise, promise_text = {}, {}
            if promise.get("how") == "no_delivery" and kind == "delivery":
                problems.append({"code": "no_delivery", "text": "ఈ షాప్ డెలివరీ చేయదు; తీసుకెళ్లండి (no delivery here)."})
            shops.append({"business_id": biz, "name": business["name"], "open": is_open, "lines": out_lines,
                          # owner 2026-12-22: said before the one yes, frozen on the order by the desk
                          "pay_when": "first" if self.desk.pays_first(conn, biz, kind) else "arrival",
                          "problems": problems, "total_paise": total, "promise": promise, "promise_text": promise_text})
        return shops

    def view(self, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            shops = self._shops(conn, user)
        return {"shops": shops, "total_paise": sum(s["total_paise"] for s in shops),
                "lines": sum(len(s["lines"]) for s in shops)}

    # --------------------------------------------------------------------------------------------- checkout ---
    def _ways(self, user: str, shops: List[Dict[str, Any]], want: str,
              escrow_ok: Optional[Callable[[str, List[str]], Dict[str, bool]]] = None) -> Dict[str, str]:
        check = escrow_ok or self.escrow_ok
        if want != "escrow" or check is None:
            return {s["business_id"]: "direct" for s in shops}
        ok = check(user, [s["business_id"] for s in shops]) or {}
        return {s["business_id"]: ("escrow" if ok.get(s["business_id"]) else "direct") for s in shops}

    def checkout_preview(self, user: str, data: Dict[str, Any], *,
                         escrow_ok: Optional[Callable[[str, List[str]], Dict[str, bool]]] = None) -> Dict[str, Any]:
        kind = str(data.get("kind") or "takeaway")
        if kind not in KINDS:
            raise PosError(400, "kind", "Cart orders are takeaway or delivery.")
        want = str(data.get("pay_way") or "direct")
        if want not in PAY_WAYS:
            raise PosError(400, "pay_way", "pay_way is direct or escrow.")
        lat, lng = PosFrontDesk._pin(data.get("lat"), data.get("lng"))
        with self.store._connect() as conn:
            shops = self._shops(conn, user, kind, lat, lng)
        if not shops:
            raise PosError(409, "empty", "కార్ట్ ఖాళీగా ఉంది (the cart is empty).")
        ways = self._ways(user, shops, want, escrow_ok)
        ready, stopped = [], []
        for s in shops:
            s["pay_way"] = ways[s["business_id"]]
            hard = [p for p in s["problems"] if p["code"] in ("closed", "gone", "no_delivery")]
            s["will_order"] = not hard and any(line["ok"] for line in s["lines"])
            (ready if s["will_order"] else stopped).append(s)
        total = sum(s["total_paise"] for s in ready)
        escrow_paise = sum(s["total_paise"] for s in ready if s["pay_way"] == "escrow")
        lines = []
        for s in ready:
            how = ("సేఫ్ పే" if s["pay_way"] == "escrow" else "షాప్ ఒప్పుకున్నాక ముందే కట్టాలి" if s.get("pay_when") == "first"
                   else "అందినప్పుడు షాప్‌కే నేరుగా")
            when = (s.get("promise_text") or {}).get("te") or ""
            lines.append(f"{s['name']}: {_rupees(s['total_paise'])} · {how}" + (f" · {when}" if when else ""))
        for s in stopped:
            lines.append(f"{s['name'] or 'ఒక షాప్'}: ఆర్డర్ వెళ్లదు, {s['problems'][0]['text'] if s['problems'] else ''}")
        skipped = [line for s in ready for line in s["lines"] if not line["ok"]]
        if skipped:
            lines.append(f"{how_many(len(skipped), 'ఐటమ్', 'ఐటమ్స్')} వెళ్లవు (అయిపోయాయి / ధర అడగాలి / తక్కువ ఉంది).")
        if any(s.get("pay_when") == "first" and s["pay_way"] != "escrow" for s in ready):
            lines.append("ముందే కట్టే డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX దగ్గర ఉండదు. షాప్ పంపలేకపోతే షాప్ తిరిగి ఇవ్వాలి.")
        if want == "escrow" and escrow_paise < total:
            lines.append("సేఫ్ పే లేని షాప్‌లకు నేరుగా షాప్‌కే కట్టాలి.")
        reply = ("\n".join(lines) + f"\nమొత్తం {_rupees(total)}. {len(ready)} షాప్‌లకు ఆర్డర్ పెట్టనా? అవును / సరిచెయ్యి / కాదు"
                 if ready else "\n".join(lines) + "\nఏ షాప్‌కీ ఆర్డర్ వెళ్లదు. కార్ట్ మార్చనా? అవును / సరిచెయ్యి / కాదు")
        key = json.dumps([[s["business_id"], s["pay_way"], [[line["product_id"], line["qty"], line.get("price_paise"),
                                                           line["ok"]] for line in s["lines"]]] for s in ready]
                         + [kind] + [f"first:{s['business_id']}" for s in ready if s.get("pay_when") == "first"], sort_keys=True)
        return {"shops": shops, "kind": kind, "pay_way": want, "total_paise": total, "escrow_paise": escrow_paise,
                "direct_paise": total - escrow_paise, "orders": len(ready), "reply": reply,
                "totals_hash": hashlib.sha256(key.encode()).hexdigest()[:24]}

    def checkout(self, user: str, data: Dict[str, Any], *,
                 escrow_ok: Optional[Callable[[str, List[str]], Dict[str, bool]]] = None) -> Dict[str, Any]:
        """The buyer's ONE yes: one order per shop. A re-try with the same client_txn_id returns the same basket."""
        txn = _clean(data.get("client_txn_id"), 40)
        if len(txn) < 8:
            raise PosError(400, "client_txn_id", "client_txn_id (8-40 characters) is required.")
        with self.store._connect() as conn:
            seen = conn.execute("SELECT * FROM buyer_baskets WHERE user_id = ? AND client_txn_id = ?",
                                (user, txn)).fetchone()
        if seen is not None:
            return self.basket(user, seen["id"])
        preview = self.checkout_preview(user, data, escrow_ok=escrow_ok)
        if str(data.get("totals_hash") or "") != preview["totals_hash"]:
            raise PosError(409, "changed", "కార్ట్‌లో ఏదో మారింది, మళ్లీ చూడండి (something changed, check again).",
                           preview=preview)
        if not preview["orders"]:
            raise PosError(409, "nothing", "ఏ షాప్‌కీ ఆర్డర్ వెళ్లదు (no shop can take this order now).", preview=preview)
        basket_id = _id("bsk")
        placed, refused, total = [], [], 0
        base = {"kind": preview["kind"], "address": data.get("address") or "", "landmark": data.get("landmark") or "",
                "lat": data.get("lat"), "lng": data.get("lng"), "phone": data.get("phone") or "",
                "name": data.get("name") or "", "notes": "ASKODOX cart"}
        for s in preview["shops"]:
            if not s.get("will_order"):
                continue
            biz = s["business_id"]
            items = [{"product_id": line["product_id"], "qty": line["qty"], "note": line.get("note") or ""}
                     for line in s["lines"] if line["ok"]]
            escrow = s["pay_way"] == "escrow"
            try:
                order = self.desk.place(user, f"{QR_PREFIX}{biz}",
                                        {**base, "items": items, "client_txn_id": f"{txn}:{biz[-12:]}"},
                                        source="cart", awaiting_pay=escrow, basket_id=basket_id)
            except PosError as error:
                refused.append({"business_id": biz, "name": s["name"], "code": error.code, "text": error.message,
                                **{k: v for k, v in error.extra.items() if k in ("product_id", "left_milli")}})
                continue
            order_total = int(order.get("estimate_paise") or s["total_paise"])
            placed.append({"order_id": order["id"], "business_id": biz, "name": s["name"], "pay_way": s["pay_way"],
                           "total_paise": order_total})
            total += order_total
        pay_way = "escrow" if any(p["pay_way"] == "escrow" for p in placed) else "direct"
        with self.store._tx() as conn:
            conn.execute("INSERT INTO buyer_baskets (id, user_id, client_txn_id, order_ids, refused, total_paise,"
                         " pay_way, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                         (basket_id, user, txn, json.dumps(placed), json.dumps(refused), total, pay_way,
                          self.clock().isoformat()))
            for p in placed:
                conn.execute("DELETE FROM buyer_cart_items WHERE user_id = ? AND business_id = ?", (user, p["business_id"]))
        return self.basket(user, basket_id)

    def set_escrow(self, basket_id: str, escrow_id: str) -> None:
        with self.store._tx() as conn:
            conn.execute("UPDATE buyer_baskets SET escrow_id = ? WHERE id = ?", (escrow_id, basket_id))

    def basket(self, user: str, basket_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM buyer_baskets WHERE id = ? AND user_id = ?", (basket_id, user)).fetchone()
        if row is None:
            raise PosError(404, "basket", "Basket not found.")
        placed = json.loads(row["order_ids"] or "[]")
        refused = json.loads(row["refused"] or "[]")
        orders = []
        for p in placed:
            try:
                orders.append({**p, "order": self.desk.view_mine(user, p["order_id"])})
            except PosError:
                orders.append({**p, "order": None})
        lines = [f"{len(placed)} షాప్‌లకు ఆర్డర్ వెళ్లింది, మొత్తం {_rupees(row['total_paise'])}."]
        for r in refused:
            lines.append(f"{r['name']}: వెళ్లలేదు, {r['text']}")
        if row["pay_way"] == "escrow":
            lines.append("సేఫ్ పే కట్టిన తర్వాతే షాప్‌లకు ఆర్డర్ కనిపిస్తుంది.")
        return {"id": row["id"], "client_txn_id": row["client_txn_id"], "orders": orders, "refused": refused,
                "total_paise": row["total_paise"], "pay_way": row["pay_way"], "escrow_id": row["escrow_id"],
                "created_at": row["created_at"], "reply": "\n".join(lines)}

    def basket_row(self, basket_id: str) -> Optional[Dict[str, Any]]:
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM buyer_baskets WHERE id = ?", (basket_id,)).fetchone()
        return dict(row) if row else None
