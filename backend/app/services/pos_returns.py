"""Returns at ANY hour (owner 2026-12-05, problem "working people cannot return outside business hours").

The customer asks in the app whenever they like -- 11 pm included -- from a bill the shop sent them (`pos_bill_shares`):
which items, why, and when someone may pick it up (or "I'll bring it"). ASKODOX does the rest:

* ``decide`` (pure): inside the shop's own return rules (days since the bill, items the shop said never come back)
  -> ACCEPTED by itself; outside them -> DECLINED with the reason; no rules said -> left for the owner (one yes / no).
* The owner sets the rules by SAYING them ("7 రోజుల్లో రిటర్న్", "returns within 3 days", "కూరగాయలు రిటర్న్ లేదు",
  "returns off") -> ``parse_said``. Nothing is guessed: a sentence with no rule changes nothing.
* Pickup = ONE delivery job on the shop's own people (`pos_delivery_jobs`, ask "auto" = the dispatcher), from the
  customer's address to the shop, at the customer's time. The owner can also say "they bring it".
* Money: ASKODOX never holds it. When the item reaches the shop the owner taps "received" + how the money went back
  (cash / UPI / ...): that writes the shop's own CREDIT NOTE (`PosStore.create_credit_note`, stock comes back) and
  tells the customer. Refund is the owner's yes -- the only manual step (owner rule: payments need acceptance).
* Nothing personal is kept beyond the request itself; the optional photo is read for a one-line note and dropped.
"""
from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services.account_identity import phone_key
from app.services.pos_store import PAY_METHODS, PosError, PosStore, _clean

IST = timezone(timedelta(hours=5, minutes=30))
STATUSES = ("asked", "accepted", "declined", "pickup", "received", "refunded", "cancelled")
REASONS = ("damaged", "wrong_item", "size", "quality", "not_needed", "other")
SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_return_rules (business_id TEXT PRIMARY KEY, enabled INTEGER NOT NULL DEFAULT 1,"
    " days INTEGER, never TEXT NOT NULL DEFAULT '', said TEXT NOT NULL DEFAULT '', updated_by TEXT NOT NULL DEFAULT '',"
    " updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_returns (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, invoice_id TEXT NOT NULL,"
    " invoice_number TEXT NOT NULL DEFAULT '', customer_user TEXT NOT NULL, lines TEXT NOT NULL, reason TEXT NOT NULL,"
    " note TEXT NOT NULL DEFAULT '', photo_note TEXT NOT NULL DEFAULT '', pickup_when TEXT NOT NULL DEFAULT '',"
    " pickup_at TEXT NOT NULL DEFAULT '', address TEXT NOT NULL DEFAULT '', bring_self INTEGER NOT NULL DEFAULT 0,"
    " status TEXT NOT NULL, decided_by TEXT NOT NULL DEFAULT '', decide_reason TEXT NOT NULL DEFAULT '',"
    " job_id TEXT NOT NULL DEFAULT '', credit_note_id TEXT NOT NULL DEFAULT '', refund_paise INTEGER NOT NULL DEFAULT 0,"
    " refund_method TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS pos_returns_shop ON pos_returns (business_id, created_at)",
    "CREATE INDEX IF NOT EXISTS pos_returns_customer ON pos_returns (customer_user, created_at)",
)
WHEN = {"now": (0, ""), "evening": (18, "today"), "night": (21, "today"), "morning": (8, "tomorrow"),
        "tomorrow_evening": (18, "tomorrow")}
_NO = r"వద్దు|లేదు|తీసుకోము|తీసుకోను|no|not|don'?t|nahi|नहीं|off|ఆపు|ఆపేయి|band|बंद"
_RET = r"రిటర్న్|return|వాపస్|తిరిగి|vapas|वापस|exchange|ఎక్స్చేంజ్"


def parse_said(text: str) -> Dict[str, Any]:
    """The owner's sentence -> the rule fields it states (only those). ``found`` empty = no rule heard."""
    raw = re.sub(r"\s+", " ", str(text or "")).strip()[:300]
    low = raw.lower()
    out: Dict[str, Any] = {}
    if not re.search(_RET, low):
        return {"found": [], "said": raw}
    days = re.search(r"(\d{1,2})\s*(?:రోజు|రోజుల|days?|din|दिन)", low)
    if days:
        out["days"] = max(0, min(90, int(days.group(1))))
        out["enabled"] = True
    elif re.search(r"(?:returns?|రిటర్న్(?:లు|స్)?)\s*(?:" + _NO + r")\b|(?:no|అసలు)\s+returns?", low) and \
            not re.search(r"\w+\s+(?:" + _RET + r")\s*(?:" + _NO + r")", low.replace("no return", "")):
        out["enabled"] = False
    # "కూరగాయలు, పాలు రిటర్న్ లేదు" / "no returns on vegetables, milk"
    items = re.search(r"(?:no returns? (?:on|for) )([\w\s,]+)", low) or \
        re.search(r"([\wఀ-౿\s,]+?)\s*(?:" + _RET + r")\S*\s*(?:" + _NO + r")", low)
    if items and "days" not in out:
        words = [w.strip() for w in re.split(r",|\band\b|మరియు|\s{2,}", items.group(1)) if w.strip()]
        words = [w for w in words if not re.fullmatch(r"(?:no|అసలు|all|అన్ని|any)", w)]
        if words:
            out["never"] = ", ".join(words)[:200]
            out.pop("enabled", None)
    out["found"] = [k for k in ("enabled", "days", "never") if k in out]
    out["said"] = raw
    return out


def _never_words(rules: Dict[str, Any]) -> List[str]:
    return [w.strip().lower() for w in str(rules.get("never") or "").split(",") if len(w.strip()) >= 2]


def decide(rules: Optional[Dict[str, Any]], issued_at: datetime, names: List[str], now: datetime) -> Dict[str, Any]:
    """Pure. -> {"status": accepted | declined | asked, "reason": str}. ``rules`` None = the owner never said any."""
    if not rules:
        return {"status": "asked", "reason": "owner"}
    if not rules.get("enabled", True):
        return {"status": "declined", "reason": "no_returns"}
    never = _never_words(rules)
    for name in names:
        low = str(name or "").lower()
        if any(w in low for w in never):
            return {"status": "declined", "reason": f"never:{name}"}
    days = rules.get("days")
    if days is None:
        return {"status": "asked", "reason": "owner"}
    if (now - issued_at) > timedelta(days=int(days), hours=12):
        return {"status": "declined", "reason": f"days:{int(days)}"}
    return {"status": "accepted", "reason": "rules"}


def reason_text(reason: str, te: bool) -> str:
    if reason.startswith("days:"):
        n = reason.split(":", 1)[1]
        return f"ఈ షాపులో బిల్లు తర్వాత {n} రోజుల్లోనే రిటర్న్." if te else f"This shop takes returns within {n} days of the bill."
    if reason.startswith("never:"):
        item = reason.split(":", 1)[1]
        return f"'{item}' ఈ షాపు రిటర్న్ తీసుకోదు." if te else f"This shop does not take back '{item}'."
    return {"no_returns": ("ఈ షాపు రిటర్న్స్ తీసుకోదు." if te else "This shop does not take returns."),
            "rules": ("షాపు నియమాల ప్రకారం అంగీకరించింది." if te else "Accepted under the shop's own rules."),
            "owner": ("షాపు యజమాని చూస్తారు." if te else "The shop owner will decide.")}.get(
        reason, reason)


def pickup_time(when: str, now: datetime) -> str:
    """'evening' / 'night' / 'morning' / 'tomorrow_evening' / 'now' -> ISO time in IST (past -> next day)."""
    hour, day = WHEN.get(when, (0, ""))
    local = now.astimezone(IST)
    if not day:
        return local.replace(microsecond=0).isoformat()
    at = local.replace(hour=hour, minute=0, second=0, microsecond=0)
    if day == "tomorrow" or at <= local:
        at += timedelta(days=1)
    return at.isoformat()


class PosReturns:
    def __init__(self, store: PosStore, *, notify: Optional[Callable[..., Any]] = None, deliveries: Any = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.notify = notify
        self.deliveries = deliveries
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self.store._tx() as conn:
            for sql in SCHEMA:
                conn.execute(sql)

    # ------------------------------------------------------------------ rules
    def rules(self, conn, business_id: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT * FROM pos_return_rules WHERE business_id = ?", (business_id,)).fetchone()
        if row is None:
            return None
        return {"enabled": bool(row["enabled"]), "days": row["days"], "never": row["never"], "said": row["said"]}

    def get_rules(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            return {"rules": self.rules(conn, business_id)}

    def say_rules(self, business_id: str, user: str, text: str) -> Dict[str, Any]:
        heard = parse_said(text)
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "return")
            current = self.rules(conn, business_id) or {"enabled": True, "days": None, "never": "", "said": ""}
            if not heard["found"]:
                return {"rules": self.rules(conn, business_id), "found": [], "said": heard["said"]}
            for k in heard["found"]:
                current[k] = heard[k]
            conn.execute("INSERT OR REPLACE INTO pos_return_rules (business_id, enabled, days, never, said, updated_by,"
                         " updated_at) VALUES (?,?,?,?,?,?,?)",
                         (business_id, 1 if current["enabled"] else 0, current["days"], current["never"] or "",
                          heard["said"], user, self.clock().isoformat()))
            return {"rules": self.rules(conn, business_id), "found": heard["found"], "said": heard["said"]}

    # ------------------------------------------------------------------ customer side
    def _share(self, conn, user: str, invoice_id: str):
        key = phone_key(user)
        try:
            row = conn.execute("SELECT phone_key FROM auth_accounts WHERE user_id = ?", (user,)).fetchone()
            if row:
                key = row["phone_key"]
        except Exception:
            pass
        return conn.execute("SELECT * FROM pos_bill_shares WHERE invoice_id = ? AND (customer_user = ? OR"
                            " (phone_key = ? AND length(phone_key) >= 10)) ORDER BY created_at DESC LIMIT 1",
                            (invoice_id, user, key)).fetchone()

    def _bill_lines(self, conn, invoice_id: str) -> Dict[int, Any]:
        return {r["line_no"]: r for r in conn.execute("SELECT * FROM pos_invoice_lines WHERE invoice_id = ?",
                                                      (invoice_id,))}

    def options(self, user: str, invoice_id: str) -> Dict[str, Any]:
        """One bill's items that can still be asked back, and what the shop's rules would say right now."""
        with self.store._connect() as conn:
            share = self._share(conn, user, invoice_id)
            if share is None:
                raise PosError(404, "bill", "This bill was not sent to you.")
            inv = conn.execute("SELECT * FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
            if inv is None or inv["status"] != "issued" or inv["doc_kind"] != "invoice":
                raise PosError(409, "bill", "This bill cannot be returned.")
            lines = self._bill_lines(conn, invoice_id)
            rules = self.rules(conn, share["business_id"])
            names = [l["name"] for l in lines.values()]
            verdict = decide(rules, datetime.fromisoformat(inv["issued_at"]), names, self.clock())
            return {"business_id": share["business_id"], "invoice_id": invoice_id, "number": inv["number"],
                    "lines": [{"line_no": n, "name": l["name"], "qty_milli": l["qty_milli"], "unit": l["unit"],
                               "amount_paise": l["total_paise"],
                               "never": any(w in l["name"].lower() for w in _never_words(rules or {}))}
                              for n, l in sorted(lines.items())],
                    "rules": rules, "likely": verdict["status"]}

    def ask(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        invoice_id = _clean(data.get("invoice_id"), 64)
        reason = str(data.get("reason") or "")
        if reason not in REASONS:
            raise PosError(400, "reason", "Choose why.")
        bring_self = bool(data.get("bring_self"))
        address = _clean(data.get("address"), 200)
        if not bring_self and len(address) < 6:
            raise PosError(400, "address", "Say where to pick it up, or choose 'I will bring it'.")
        when = str(data.get("when") or "now")
        if when not in WHEN:
            when = "now"
        now = self.clock()
        with self.store._tx() as conn:
            share = self._share(conn, user, invoice_id)
            if share is None:
                raise PosError(404, "bill", "This bill was not sent to you.")
            inv = conn.execute("SELECT * FROM pos_invoices WHERE id = ?", (invoice_id,)).fetchone()
            if inv is None or inv["status"] != "issued" or inv["doc_kind"] != "invoice":
                raise PosError(409, "bill", "This bill cannot be returned.")
            open_row = conn.execute("SELECT id FROM pos_returns WHERE invoice_id = ? AND customer_user = ? AND status IN"
                                    " ('asked','accepted','pickup','received')", (invoice_id, user)).fetchone()
            if open_row:
                raise PosError(409, "open", "A return for this bill is already on its way.")
            bill_lines = self._bill_lines(conn, invoice_id)
            picked: List[Dict[str, Any]] = []
            for raw in data.get("lines") or []:
                src = bill_lines.get(int(raw.get("line_no") or 0))
                if src is None:
                    raise PosError(400, "line", "Unknown item on the bill.")
                qty = int(raw.get("qty_milli") or src["qty_milli"])
                if qty <= 0 or qty > src["qty_milli"]:
                    raise PosError(400, "qty", f"At most {src['qty_milli'] / 1000:g} {src['unit']} of {src['name']}.")
                picked.append({"line_no": src["line_no"], "name": src["name"], "qty_milli": qty, "unit": src["unit"]})
            if not picked:
                raise PosError(400, "lines", "Choose the items to return.")
            rules = self.rules(conn, share["business_id"])
            verdict = decide(rules, datetime.fromisoformat(inv["issued_at"]), [p["name"] for p in picked], now)
            rid = f"ret_{uuid.uuid4().hex[:16]}"
            iso = now.isoformat()
            conn.execute(
                "INSERT INTO pos_returns (id, business_id, invoice_id, invoice_number, customer_user, lines, reason,"
                " note, photo_note, pickup_when, pickup_at, address, bring_self, status, decided_by, decide_reason,"
                " created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                (rid, share["business_id"], invoice_id, inv["number"], user, json.dumps(picked, ensure_ascii=False),
                 reason, _clean(data.get("note"), 200), _clean(data.get("photo_note"), 200), when,
                 "" if bring_self else pickup_time(when, now), "" if bring_self else address, 1 if bring_self else 0,
                 verdict["status"], "rules" if verdict["status"] != "asked" else "", verdict["reason"], iso, iso))
            biz = self.store._business_row(conn, share["business_id"])
            owner = biz["owner_user_id"]
        items = ", ".join(p["name"] for p in picked)[:80]
        if verdict["status"] == "asked":
            self._push(owner, f"↩️ రిటర్న్ అడిగారు · Return asked: {items}", "అవును / కాదు? · Yes / no?",
                       f"/pos/{share['business_id']}/returns", f"ret:{rid}:asked")
        elif verdict["status"] == "accepted":
            self._push(owner, f"↩️ రిటర్న్ అంగీకరించాను · Return accepted: {items}",
                       "మీ నియమాల ప్రకారం · Under your rules", f"/pos/{share['business_id']}/returns", f"ret:{rid}:auto")
        return self.mine_one(user, rid)

    def mine(self, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            rows = conn.execute("SELECT * FROM pos_returns WHERE customer_user = ? ORDER BY created_at DESC LIMIT 50",
                                (user,)).fetchall()
            return {"returns": [self._view(conn, r) for r in rows]}

    def mine_one(self, user: str, rid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_returns WHERE id = ? AND customer_user = ?", (rid, user)).fetchone()
            if row is None:
                raise PosError(404, "return", "Return not found.")
            return self._view(conn, row)

    def cancel(self, user: str, rid: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_returns WHERE id = ? AND customer_user = ?", (rid, user)).fetchone()
            if row is None:
                raise PosError(404, "return", "Return not found.")
            if row["status"] not in ("asked", "accepted"):
                raise PosError(409, "status", "Pickup has started; ask the shop.")
            conn.execute("UPDATE pos_returns SET status = 'cancelled', updated_at = ? WHERE id = ?",
                         (self.clock().isoformat(), rid))
        return self.mine_one(user, rid)

    # ------------------------------------------------------------------ shop side
    def shop_list(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "return")
            rows = conn.execute("SELECT * FROM pos_returns WHERE business_id = ? AND status != 'cancelled'"
                                " ORDER BY created_at DESC LIMIT 100", (business_id,)).fetchall()
            return {"returns": [self._view(conn, r) for r in rows], "rules": self.rules(conn, business_id)}

    def _shop_row(self, conn, business_id: str, user: str, rid: str):
        self.store._require(conn, business_id, user, "return")
        row = conn.execute("SELECT * FROM pos_returns WHERE id = ? AND business_id = ?", (rid, business_id)).fetchone()
        if row is None:
            raise PosError(404, "return", "Return not found.")
        return row

    def decide_owner(self, business_id: str, user: str, rid: str, yes: bool, reason: str = "") -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = self._shop_row(conn, business_id, user, rid)
            if row["status"] not in ("asked", "accepted", "declined"):
                raise PosError(409, "status", "Already on its way.")
            conn.execute("UPDATE pos_returns SET status = ?, decided_by = ?, decide_reason = ?, updated_at = ?"
                         " WHERE id = ?", ("accepted" if yes else "declined", user,
                                           "owner" if yes else (_clean(reason, 160) or "owner_no"),
                                           self.clock().isoformat(), rid))
            customer = row["customer_user"]
        self._push(customer, "↩️ రిటర్న్ అంగీకరించారు · Return accepted" if yes else "↩️ రిటర్న్ తీసుకోలేము · Return declined",
                   ("షాపు తీసుకెళ్తుంది · The shop will pick it up" if yes else (_clean(reason, 120) or "షాపు నిర్ణయం · Shop's decision")),
                   "/me/returns", f"ret:{rid}:{'yes' if yes else 'no'}")
        return self.shop_one(business_id, user, rid)

    def pickup(self, business_id: str, user: str, rid: str) -> Dict[str, Any]:
        """Send ONE pickup job to the shop's own people (the AI dispatcher asks the nearest free one)."""
        with self.store._connect() as conn:
            row = self._shop_row(conn, business_id, user, rid)
            if row["status"] != "accepted":
                raise PosError(409, "status", "Accept the return first.")
            if row["bring_self"]:
                raise PosError(409, "bring_self", "The customer will bring it.")
        if self.deliveries is None:
            raise PosError(503, "deliveries", "Delivery is not set up.")
        with self.store._connect() as conn:
            shop = self.store._business_row(conn, business_id)["name"]
        lines = json.loads(row["lines"])
        when = row["pickup_at"][11:16] if row["pickup_at"] else ""
        job = self.deliveries.create(business_id, user, {
            "from": row["address"], "to": shop, "item": f"↩️ {lines[0]['name']}"[:80], "ask": "auto",
            "note": f"Return {row['invoice_number']} · pickup {when}".strip()})
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_returns SET status = 'pickup', job_id = ?, updated_at = ? WHERE id = ?",
                         (job.get("id", ""), self.clock().isoformat(), rid))
        self._push(row["customer_user"], "↩️ పికప్ కోసం వస్తున్నారు · Pickup on the way",
                   f"{when} · ఐటమ్ సిద్ధం చేయండి · Keep the item ready", "/me/returns", f"ret:{rid}:pickup")
        return self.shop_one(business_id, user, rid)

    def received(self, business_id: str, user: str, rid: str, method: str, restock: bool = True) -> Dict[str, Any]:
        """The item is back: the shop's own credit note (stock returns) + how the money went back. Owner's yes."""
        if method not in PAY_METHODS:
            raise PosError(400, "method", "How did the money go back? cash / upi / card / bank_transfer / cheque.")
        with self.store._connect() as conn:
            row = self._shop_row(conn, business_id, user, rid)
            if row["status"] not in ("accepted", "pickup", "received"):
                raise PosError(409, "status", "This return is not open.")
        lines = json.loads(row["lines"])
        note = self.store.create_credit_note(business_id, user, row["invoice_id"], {
            "client_txn_id": f"ret-{rid}"[:64], "reason": f"Return asked in the app ({row['reason']})",
            "lines": [{"line_no": l["line_no"], "qty_milli": l["qty_milli"], "restock": bool(restock)} for l in lines],
            "refund": {"method": method, "full": True}})
        total = int((note.get("totals") or {}).get("grand_total_paise") or 0)
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_returns SET status = 'refunded', credit_note_id = ?, refund_paise = ?,"
                         " refund_method = ?, updated_at = ? WHERE id = ?",
                         (note.get("id", ""), total, method, self.clock().isoformat(), rid))
        self._push(row["customer_user"], f"↩️ ₹{total / 100:,.0f} తిరిగి ఇచ్చారు · Refunded",
                   f"{method.upper()} · {row['invoice_number']}", "/me/returns", f"ret:{rid}:refund")
        return self.shop_one(business_id, user, rid)

    def shop_one(self, business_id: str, user: str, rid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            return self._view(conn, self._shop_row(conn, business_id, user, rid))

    # ------------------------------------------------------------------ helpers
    def _view(self, conn, row) -> Dict[str, Any]:
        biz = self.store._business_row(conn, row["business_id"])
        return {"id": row["id"], "business_id": row["business_id"], "shop": biz["name"],
                "invoice_id": row["invoice_id"], "number": row["invoice_number"], "lines": json.loads(row["lines"]),
                "reason": row["reason"], "note": row["note"], "photo_note": row["photo_note"],
                "pickup_when": row["pickup_when"], "pickup_at": row["pickup_at"], "address": row["address"],
                "bring_self": bool(row["bring_self"]), "status": row["status"],
                "decided_by": "rules" if row["decided_by"] == "rules" else ("owner" if row["decided_by"] else ""),
                "why_te": reason_text(row["decide_reason"], True) if row["status"] == "declined" else "",
                "why_en": reason_text(row["decide_reason"], False) if row["status"] == "declined" else "",
                "job_id": row["job_id"], "refund_paise": row["refund_paise"], "refund_method": row["refund_method"],
                "created_at": row["created_at"], "updated_at": row["updated_at"]}

    def _push(self, user: str, title: str, body: str, route: str, key: str) -> None:
        if self.notify and user:
            try:
                self.notify(user, title, body, route, key)
            except Exception:
                pass
