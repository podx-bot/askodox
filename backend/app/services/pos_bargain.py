"""Price talk with the shop (owner 2026-12-05, problem 10 of the e-commerce list: "no way to bargain / ask a bulk price").

The buyer offers a price on an item from the shop's own menu ("10 kg rice for ₹500?"). ASKODOX answers by itself
from the owner's OWN rule, said once in words ("5% వరకు తగ్గించు", "10 kg పైన 8% తగ్గింపు", "no bargaining"):

* inside the rule            -> ACCEPTED at the offer;
* below what the rule allows -> COUNTERED by itself at the best price the rule allows (the buyer says yes / no);
* no rule said / rule needs more quantity -> the OWNER says yes / no / his own price (one push).

An agreed price is a one-time deal (24 h, that item, that buyer, up to that quantity): the buyer's next order from this
shop uses it (``use_price`` in the front desk) and the bill shows the difference as a line discount
(``deal_discounts``). ASKODOX never moves money and never goes under the floor the owner set; the AI is not involved --
the decision is plain arithmetic on the owner's own numbers.
"""
from __future__ import annotations

import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.database import look_first
from app.services.pos_store import PosError, PosStore, _clean, tables_once

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_bargain_rules (business_id TEXT PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 1,"
    " max_off_bp INTEGER NOT NULL DEFAULT 0, bulk_qty_milli INTEGER NOT NULL DEFAULT 0, bulk_off_bp INTEGER NOT NULL"
    " DEFAULT 0, said TEXT NOT NULL DEFAULT '', updated_by TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_bargains (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, product_id TEXT NOT NULL,"
    " name TEXT NOT NULL, customer_user TEXT NOT NULL, qty_milli INTEGER NOT NULL, list_paise INTEGER NOT NULL,"
    " offer_paise INTEGER NOT NULL, deal_paise INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL,"
    " decided_by TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '', order_id TEXT NOT NULL DEFAULT '',"
    " created_at TEXT NOT NULL, updated_at TEXT NOT NULL, expires_at TEXT NOT NULL DEFAULT '')",
    "CREATE INDEX IF NOT EXISTS pos_bargains_shop ON pos_bargains (business_id, created_at)",
    "CREATE INDEX IF NOT EXISTS pos_bargains_buyer ON pos_bargains (customer_user, created_at)",
)
STATUSES = ("asked", "countered", "accepted", "declined", "used", "expired", "cancelled")
OPEN = ("asked", "countered")
DEAL_HOURS = 24
MAX_OPEN_PER_BUYER = 5
_NO = r"బేరం\s*(?:లేదు|వద్దు|ఆపు)|no\s+bargain|bargain(?:ing)?\s+off|no\s+discount|తగ్గింపు\s*(?:లేదు|వద్దు)|मोलभाव\s*नहीं"  # heard-word
_PCT = r"(\d{1,2}(?:\.\d)?)\s*(?:%|శాతం|percent|प्रतिशत)"
_QTY = r"(\d{1,4})\s*(?:kg|కేజీ|కిలో|kgs|pcs|పీసులు|ముక్కలు|units?|items?|bags?|బస్తాలు|boxes?|బాక్సులు)"


def parse_said(text: str) -> Dict[str, Any]:
    """The owner's sentence -> the rule fields it states. ``found`` empty = nothing heard (nothing changes)."""
    raw = re.sub(r"\s+", " ", str(text or "")).strip()[:300]
    low = raw.lower()
    if re.search(_NO, low):
        return {"enabled": False, "found": ["enabled"], "said": raw}
    pct = re.search(_PCT, low)
    if not pct:
        return {"found": [], "said": raw}
    bp = min(5000, int(round(float(pct.group(1)) * 100)))
    qty = re.search(r"(?:పైన|పై|above|over|more than|or more|కంటే ఎక్కువ|से ज़्यादा|ఎక్కువ)", low)
    amount = re.search(_QTY, low)
    if qty and amount:
        return {"enabled": True, "bulk_qty_milli": int(amount.group(1)) * 1000, "bulk_off_bp": bp,
                "found": ["bulk"], "said": raw}
    return {"enabled": True, "max_off_bp": bp, "found": ["max_off"], "said": raw}


def allowed_bp(rules: Optional[Dict[str, Any]], qty_milli: int) -> Optional[int]:
    """Discount the owner's rule allows for this quantity (basis points); None = no rule (the owner decides)."""
    if not rules:
        return None
    if not rules.get("enabled", True):
        return 0
    bp = int(rules.get("max_off_bp") or 0)
    if rules.get("bulk_qty_milli") and qty_milli >= int(rules["bulk_qty_milli"]):
        bp = max(bp, int(rules.get("bulk_off_bp") or 0))
    return bp


def floor_price(list_paise: int, bp: int) -> int:
    """The lowest per-unit price the rule allows (rounded UP to the rupee: never under the owner's floor)."""
    lowest = list_paise * (10000 - bp) / 10000
    return min(list_paise, int(-(-lowest // 100) * 100))


def decide(rules: Optional[Dict[str, Any]], list_paise: int, offer_paise: int, qty_milli: int) -> Dict[str, Any]:
    """Pure: accepted / countered (with the price) / declined / asked (the owner)."""
    if offer_paise >= list_paise:
        return {"status": "accepted", "deal_paise": list_paise, "why": "full_price"}
    bp = allowed_bp(rules, qty_milli)
    if bp is None:
        return {"status": "asked", "deal_paise": 0, "why": "owner"}
    if rules and not rules.get("enabled", True):
        return {"status": "declined", "deal_paise": 0, "why": "no_bargain"}
    lowest = floor_price(list_paise, bp)
    if offer_paise >= lowest:
        return {"status": "accepted", "deal_paise": offer_paise, "why": "rules"}
    if lowest < list_paise:
        return {"status": "countered", "deal_paise": lowest, "why": "rules"}
    # The rule gives nothing at this quantity (e.g. only a bulk discount): the owner may still say yes.
    return {"status": "asked", "deal_paise": 0, "why": "owner"}


class PosBargain:
    def __init__(self, store: PosStore, *, notify: Optional[Callable[..., Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.notify = notify
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        tables_once(store, "pos_bargain", SCHEMA)

    # ------------------------------------------------------------------ owner's rule
    def rules(self, conn, business_id: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT * FROM pos_bargain_rules WHERE business_id = ?", (business_id,)).fetchone()
        if row is None:
            return None
        return {"enabled": bool(row["enabled"]), "max_off_bp": row["max_off_bp"], "bulk_qty_milli": row["bulk_qty_milli"],
                "bulk_off_bp": row["bulk_off_bp"], "said": row["said"]}

    def get_rules(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            return {"rules": self.rules(conn, business_id)}

    def say_rules(self, business_id: str, user: str, text: str) -> Dict[str, Any]:
        heard = parse_said(text)
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "price_override")
            if not heard["found"]:
                return {"rules": self.rules(conn, business_id), "found": [], "said": heard["said"]}
            current = self.rules(conn, business_id) or {"enabled": True, "max_off_bp": 0, "bulk_qty_milli": 0,
                                                        "bulk_off_bp": 0}
            for key in ("enabled", "max_off_bp", "bulk_qty_milli", "bulk_off_bp"):
                if key in heard:
                    current[key] = heard[key]
            conn.execute("INSERT OR REPLACE INTO pos_bargain_rules (business_id, enabled, max_off_bp, bulk_qty_milli,"
                         " bulk_off_bp, said, updated_by, updated_at) VALUES (?,?,?,?,?,?,?,?)",
                         (business_id, 1 if current["enabled"] else 0, current["max_off_bp"], current["bulk_qty_milli"],
                          current["bulk_off_bp"], heard["said"], user, self.clock().isoformat()))
            return {"rules": self.rules(conn, business_id), "found": heard["found"], "said": heard["said"]}

    # ------------------------------------------------------------------ buyer
    def offer(self, user: str, business_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        pid = _clean(data.get("product_id"), 64)
        try:
            qty = int(round(float(data.get("qty") or 1) * 1000))
            offer = int(data.get("price_paise") or 0)
        except (TypeError, ValueError):
            raise PosError(400, "price", "Say the price you want to pay.")
        if not 1 <= qty <= 1_000_000:
            raise PosError(400, "qty", "Quantity must be between 1 and 1000.")
        if offer <= 0:
            raise PosError(400, "price", "Say the price you want to pay.")
        now = self.clock()
        with self.store._tx() as conn:
            biz = self.store._business_row(conn, business_id)
            if biz["owner_user_id"] == user:
                raise PosError(409, "own", "This is your own shop.")
            item = conn.execute("SELECT * FROM pos_products WHERE id = ? AND business_id = ? AND active = 1",
                                (pid, business_id)).fetchone()
            if item is None or int(item["price_paise"] or 0) <= 0:
                raise PosError(404, "item", "This item is not on the shop's menu with a price.")
            open_n = conn.execute("SELECT COUNT(*) AS n FROM pos_bargains WHERE customer_user = ? AND business_id = ?"
                                  " AND status IN ('asked','countered')", (user, business_id)).fetchone()["n"]
            if open_n >= MAX_OPEN_PER_BUYER:
                raise PosError(429, "too_many", "Wait for the shop to answer your earlier price asks.")
            list_paise = int(item["price_paise"])
            if offer < list_paise // 5:
                raise PosError(400, "price", "That price is too far below the shop's price.")
            verdict = decide(self.rules(conn, business_id), list_paise, offer, qty)
            bid = f"brg_{uuid.uuid4().hex[:16]}"
            iso = now.isoformat()
            expires = (now + timedelta(hours=DEAL_HOURS)).isoformat() if verdict["status"] == "accepted" else ""
            conn.execute("INSERT INTO pos_bargains (id, business_id, product_id, name, customer_user, qty_milli, list_paise,"
                         " offer_paise, deal_paise, status, decided_by, created_at, updated_at, expires_at)"
                         " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                         (bid, business_id, pid, item["name"], user, qty, list_paise, offer, verdict["deal_paise"],
                          verdict["status"], "" if verdict["status"] == "asked" else "rules", iso, iso, expires))
            owner = biz["owner_user_id"]
        rupees = f"₹{offer / 100:,.0f}"
        if verdict["status"] == "asked":
            self._push(owner, f"🤝 బేరం · Price ask: {item['name']} {rupees}", "అవును / కాదు / మీ ధర · Yes / no / your price",
                       f"/pos/{business_id}/bargains", f"brg:{bid}:asked")
        return self.mine_one(user, bid)

    def mine(self, user: str, business_id: str = "") -> Dict[str, Any]:
        self._expire()
        with self.store._connect() as conn:
            rows = conn.execute("SELECT * FROM pos_bargains WHERE customer_user = ?" + (" AND business_id = ?" if business_id else "")
                                + " ORDER BY created_at DESC LIMIT 50",
                                (user, business_id) if business_id else (user,)).fetchall()
            return {"bargains": [self._view(conn, r) for r in rows]}

    def mine_one(self, user: str, bid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_bargains WHERE id = ? AND customer_user = ?", (bid, user)).fetchone()
            if row is None:
                raise PosError(404, "bargain", "Price ask not found.")
            return self._view(conn, row)

    def answer_counter(self, user: str, bid: str, yes: bool) -> Dict[str, Any]:
        now = self.clock()
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_bargains WHERE id = ? AND customer_user = ?", (bid, user)).fetchone()
            if row is None:
                raise PosError(404, "bargain", "Price ask not found.")
            if row["status"] != "countered":
                raise PosError(409, "status", "There is no shop price to answer.")
            conn.execute("UPDATE pos_bargains SET status = ?, updated_at = ?, expires_at = ? WHERE id = ?",
                         ("accepted" if yes else "cancelled", now.isoformat(),
                          (now + timedelta(hours=DEAL_HOURS)).isoformat() if yes else "", bid))
        return self.mine_one(user, bid)

    def give_back(self, user: str, order_id: str) -> None:
        """The order never came to be (the shop's own rule refused it): the agreed price is theirs again, as long as it was given for."""
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_bargains SET status = 'accepted', order_id = '', updated_at = ? WHERE customer_user = ? AND order_id = ? AND status = 'used'",
                         (self.clock().isoformat(), user, order_id))

    # ------------------------------------------------------------------ owner
    def shop_list(self, business_id: str, user: str) -> Dict[str, Any]:
        self._expire()
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "price_override")
            rows = conn.execute("SELECT * FROM pos_bargains WHERE business_id = ? AND status != 'cancelled'"
                                " ORDER BY created_at DESC LIMIT 100", (business_id,)).fetchall()
            return {"bargains": [self._view(conn, r, shop=True) for r in rows], "rules": self.rules(conn, business_id)}

    def owner_decide(self, business_id: str, user: str, bid: str, answer: str, price_paise: int = 0,
                     note: str = "") -> Dict[str, Any]:
        """answer = yes (the buyer's offer) / no / counter (``price_paise`` per unit)."""
        if answer not in ("yes", "no", "counter"):
            raise PosError(400, "answer", "Yes, no, or your price.")
        now = self.clock()
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "price_override")
            row = conn.execute("SELECT * FROM pos_bargains WHERE id = ? AND business_id = ?", (bid, business_id)).fetchone()
            if row is None:
                raise PosError(404, "bargain", "Price ask not found.")
            if row["status"] not in OPEN:
                raise PosError(409, "status", "Already answered.")
            if answer == "counter" and not 0 < int(price_paise or 0) <= row["list_paise"]:
                raise PosError(400, "price", "Your price must be above zero and not above the menu price.")
            status, deal = {"yes": ("accepted", row["offer_paise"]), "no": ("declined", 0),
                            "counter": ("countered", int(price_paise or 0))}[answer]
            if answer == "counter" and deal <= row["offer_paise"]:
                status, deal = "accepted", row["offer_paise"]  # a "counter" at or under the offer = yes
            conn.execute("UPDATE pos_bargains SET status = ?, deal_paise = ?, decided_by = ?, note = ?, updated_at = ?,"
                         " expires_at = ? WHERE id = ?",
                         (status, deal, user, _clean(note, 120), now.isoformat(),
                          (now + timedelta(hours=DEAL_HOURS)).isoformat() if status == "accepted" else "", bid))
            buyer = row["customer_user"]
        title = {"accepted": "🤝 షాపు ఒప్పుకుంది · Shop agreed", "declined": "🤝 షాపు ఈ ధరకు ఇవ్వలేదు · Shop said no",
                 "countered": f"🤝 షాపు ధర ₹{deal / 100:,.0f} · Shop's price"}[status]
        self._push(buyer, f"{title}: {row['name']}", _clean(note, 100) or "ఆర్డర్ చేసేటప్పుడు ఈ ధర · Use it when you order",
                   f"/order-desk?code=ASKODOX-ORDER:{business_id}", f"brg:{bid}:{status}")
        with self.store._connect() as conn:
            return self._view(conn, conn.execute("SELECT * FROM pos_bargains WHERE id = ?", (bid,)).fetchone(), shop=True)

    # ------------------------------------------------------------------ helpers
    def _expire(self) -> None:
        now = self.clock().isoformat()
        with self.store._connect() as conn:
            look_first.update(conn, "pos_bargains", "status = 'expired', updated_at = ?", (now,),
                              "status = 'accepted' AND expires_at != '' AND expires_at < ?", (now,))
            stale = (self.clock() - timedelta(days=2)).isoformat()
            look_first.update(conn, "pos_bargains", "status = 'expired', updated_at = ?", (now,),
                              "status IN ('asked','countered') AND created_at < ?", (stale,))

    def _view(self, conn, row, shop: bool = False) -> Dict[str, Any]:
        biz = self.store._business_row(conn, row["business_id"])
        out = {"id": row["id"], "business_id": row["business_id"], "shop": biz["name"], "product_id": row["product_id"],
               "name": row["name"], "qty": row["qty_milli"] / 1000, "list_paise": row["list_paise"],
               "offer_paise": row["offer_paise"], "deal_paise": row["deal_paise"], "status": row["status"],
               "decided_by": "rules" if row["decided_by"] == "rules" else ("owner" if row["decided_by"] else ""),
               "note": row["note"], "expires_at": row["expires_at"], "created_at": row["created_at"]}
        if shop:
            out["order_id"] = row["order_id"]
        return out

    def _push(self, user: str, title: str, body: str, route: str, key: str) -> None:
        if not user or user.startswith("weblink-") or self.notify is None:
            return
        try:
            self.notify(user, title, body, route, key)
        except Exception:
            pass


def deal_price(conn, business_id: str, user: str, product_id: str, bid: str, qty_milli: int, now_iso: str) -> int:
    """An agreed deal on an order line -> its per-unit price (read only; ``spend_deal`` marks it used)."""
    try:
        row = conn.execute("SELECT * FROM pos_bargains WHERE id = ?", (bid,)).fetchone()
    except Exception:
        row = None
    if (row is None or row["business_id"] != business_id or not user or row["customer_user"] != user
            or row["product_id"] != product_id):
        raise PosError(400, "deal", "This agreed price is not for this item.")
    if row["status"] != "accepted" or (row["expires_at"] and row["expires_at"] < now_iso):
        raise PosError(409, "deal", "This agreed price has ended. Ask again.")
    if qty_milli > row["qty_milli"]:
        raise PosError(409, "deal", f"The agreed price is for up to {row['qty_milli'] / 1000:g} of {row['name']}.")
    return int(row["deal_paise"])


def spend_deal(conn, bid: str, order_id: str, now_iso: str) -> None:
    conn.execute("UPDATE pos_bargains SET status = 'used', order_id = ?, updated_at = ? WHERE id = ? AND status = 'accepted'",
                 (order_id, now_iso, bid))


def deal_discounts(items: List[Dict[str, Any]], prices: Dict[str, int]) -> Dict[str, int]:
    """Order lines with an agreed price -> {product id: discount paise} against the item's price at billing time."""
    out: Dict[str, int] = {}
    for line in items:
        if not line.get("deal_id"):
            continue
        pid = str(line.get("product_id") or "")
        gap = int(prices.get(pid, 0)) - int(line.get("price_paise") or 0)
        if gap > 0:
            out[pid] = out.get(pid, 0) + gap * int(line.get("qty_milli") or 0) // 1000
    return out
