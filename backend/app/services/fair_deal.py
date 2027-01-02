"""Keep the goods, pay less (owner 2026-12-25; design docs/designs/fair-deal/, "V2 -- BINDING for B + C").

Late, leaned, broken, bad, missing, wrong: the customer says it once on the order, the shop's own rule (or the shop itself) names
an amount, the customer says yes / change / no. Money not paid yet simply becomes less; money already paid is given back by the
shop itself, never by ASKODOX. Nobody is accused: a photo that shows nothing only means "the shop looks", and the count of
earlier cases is seen by staff alone.

status: asked (the shop decides) | offered (the customer decides) | agreed (``back_paise`` > 0 = the shop still gives it) | paid
(the shop says it gave it) | closed | declined | take_back (the goods go back: the ordinary Return) | cancelled (bill cancelled)."""
from __future__ import annotations

import base64
import json
import sqlite3
import uuid
from datetime import datetime, timedelta
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services.account_identity import link_customer
from app.services.pos_store import PosError, _clean, tables_once

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_fair (id TEXT PRIMARY KEY, order_id TEXT NOT NULL, business_id TEXT NOT NULL,"
    " invoice_id TEXT NOT NULL, customer_user TEXT NOT NULL DEFAULT '', rider_user TEXT NOT NULL DEFAULT '', kind TEXT NOT NULL,"
    " lines TEXT NOT NULL DEFAULT '[]', base_paise INTEGER NOT NULL, note TEXT NOT NULL DEFAULT '', photo_te TEXT NOT NULL DEFAULT '',"
    " photo_en TEXT NOT NULL DEFAULT '', verdict TEXT NOT NULL DEFAULT '', clock_late INTEGER NOT NULL DEFAULT 0,"
    " status TEXT NOT NULL, auto INTEGER NOT NULL DEFAULT 0, offer_paise INTEGER NOT NULL DEFAULT 0,"
    " claim_paise INTEGER NOT NULL DEFAULT 0, claims INTEGER NOT NULL DEFAULT 0, want_back INTEGER NOT NULL DEFAULT 0,"
    " less_paise INTEGER NOT NULL DEFAULT 0, back_paise INTEGER NOT NULL DEFAULT 0, paid_paise INTEGER NOT NULL DEFAULT 0,"
    " paid_how TEXT NOT NULL DEFAULT '', mark INTEGER NOT NULL DEFAULT 0, reason TEXT NOT NULL DEFAULT '', lat REAL, lng REAL,"
    " reminded INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, UNIQUE (order_id, kind))",
    "CREATE INDEX IF NOT EXISTS pos_fair_shop ON pos_fair (business_id, status)",
    "CREATE INDEX IF NOT EXISTS pos_fair_bill ON pos_fair (invoice_id)",
    "CREATE INDEX IF NOT EXISTS pos_fair_user ON pos_fair (customer_user, kind)",
    "CREATE TABLE IF NOT EXISTS pos_fair_photos (id TEXT PRIMARY KEY, fair_id TEXT NOT NULL, data BLOB NOT NULL, mime TEXT NOT NULL,"
    " created_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_fair_rules (business_id TEXT PRIMARY KEY, late_pct INTEGER NOT NULL, small_pct INTEGER NOT NULL,"
    " big_pct INTEGER NOT NULL, max_paise INTEGER NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_fair_clears (user_id TEXT NOT NULL, kind TEXT NOT NULL, at TEXT NOT NULL, by_staff TEXT NOT NULL,"
    " PRIMARY KEY (user_id, kind))",
)
# kind -> (share of the rule, the reason word of the photo look)
KINDS: Dict[str, Tuple[str, str]] = {"late": ("late_pct", ""), "leaned": ("small_pct", "damaged"), "broken": ("big_pct", "damaged"),
                                     "bad": ("big_pct", "quality"), "missing": ("big_pct", ""), "wrong": ("big_pct", "wrong_item")}
WORDS = {"late": "ఆలస్యం · Late", "leaned": "వంగింది / చెదిరింది · Leaned", "broken": "పగిలింది · Broken", "bad": "బాగాలేదు · Not good",
         "missing": "ఒకటి రాలేదు · Missing", "wrong": "వేరేది వచ్చింది · Wrong item"}
START = {"late_pct": 10, "small_pct": 15, "big_pct": 30, "max_paise": 500_00}  # only a starting figure, never sent by itself
GONE = {"delivery": ("out_for_delivery", "delivered", "done"), "takeaway": ("handed", "done"), "dine_in": ("served", "done")}
ARRIVED = ("delivered", "handed", "served", "done")
MONEY_ENDED = ("agreed", "paid", "closed")
WINDOW = timedelta(days=2)
GRACE = timedelta(minutes=10)
AUTO_A_DAY = 10
PER_ORDER = 3
PHOTOS = 3
LOOK_BACK = timedelta(days=180)
SHOP_DAYS = timedelta(days=30)
PHOTO_DAYS, CASE_DAYS = 90, 400


def ensure_schema(conn: sqlite3.Connection) -> None:
    for sql in SCHEMA:
        conn.execute(sql)


def rupees(paise: int) -> str:
    whole, rest = divmod(int(paise), 100)
    return f"₹{whole}" + (f".{rest:02d}" if rest else "")


def _sum(conn: sqlite3.Connection, columns: str, invoice_id: Optional[str]) -> int:
    if not invoice_id:
        return 0
    try:
        return int(conn.execute(f"SELECT COALESCE(SUM({columns}), 0) AS s FROM pos_fair WHERE invoice_id = ? AND status IN"
                                " ('agreed','paid','closed')", (invoice_id,)).fetchone()["s"])
    except sqlite3.OperationalError:  # a shop where nobody ever needed it
        return 0


# The same "taken off the due" for every bill of a shop at once; ``i`` is the bill (``pos_bills`` reads all dues in one question).
LESS_SQL = ("COALESCE((SELECT SUM(f.less_paise) FROM pos_fair f WHERE f.invoice_id = i.id AND f.status IN ('agreed','paid','closed')), 0)")


def has_table(conn: sqlite3.Connection) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_fair'").fetchone() is not None


def not_kept_of(conn: sqlite3.Connection, business_id: str) -> Dict[str, int]:
    """{bill id: ``not_kept``} of the whole shop: a list of bills asks once, not once a bill."""
    if not has_table(conn):
        return {}
    return {r["invoice_id"]: int(r["s"] or 0) for r in conn.execute(
        "SELECT invoice_id, SUM(less_paise + paid_paise) AS s FROM pos_fair WHERE business_id = ? AND status IN"
        " ('agreed','paid','closed') GROUP BY invoice_id", (business_id,))}


def allowed(conn: sqlite3.Connection, invoice_id: Optional[str]) -> int:
    """What was taken off this bill's due. Never money received."""
    return _sum(conn, "less_paise", invoice_id)


def not_kept(conn: sqlite3.Connection, invoice_id: Optional[str]) -> int:
    """Of the bill's total, what the shop did not keep: taken off, or given back."""
    return _sum(conn, "less_paise + paid_paise", invoice_id)


def goes_back(conn: sqlite3.Connection, invoice_id: Optional[str]) -> bool:
    """Did the shop say yes to taking the goods of this bill back?"""
    try:
        return conn.execute("SELECT 1 FROM pos_fair WHERE invoice_id = ? AND status = 'take_back'", (invoice_id or "",)).fetchone() is not None
    except sqlite3.OperationalError:
        return False


def on_cancel(store: Any, conn: sqlite3.Connection, business_id: str, invoice: Any, user: str, at: datetime) -> None:
    """The bill is cancelled: the allowance leaves the customer's account, money given back is counted back, cases close."""
    try:
        rows = conn.execute("SELECT * FROM pos_fair WHERE invoice_id = ? AND status NOT IN ('cancelled','declined')",
                            (invoice["id"],)).fetchall()
    except sqlite3.OperationalError:
        return
    for row in rows:
        if row["less_paise"] and invoice["customer_id"]:
            store._ledger(conn, business_id, invoice["customer_id"], "allowance_back", row["id"], debit=int(row["less_paise"]), at=at,
                          note=f"cancelled {invoice['number']}", user=user)
        if row["paid_paise"]:
            store._insert_payment(conn, business_id, invoice["id"], invoice["customer_id"], row["paid_how"] or "cash",
                                  int(row["paid_paise"]), "bill cancelled", "allowance", user, at)
        conn.execute("UPDATE pos_fair SET status = 'cancelled', updated_at = ? WHERE id = ?", (at.isoformat(), row["id"]))


def _when(value: Any) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(value) if value else None
    except (TypeError, ValueError):
        return None


def late_by_clock(order: Dict[str, Any], now: datetime) -> bool:
    """Only a delivery's own promised time, only when it is known when it came (or it is still on the way)."""
    promised = _when(order.get("promise_by"))
    if promised is None or (order.get("promise_how") or "") != "delivery":
        return False
    came = _when(order.get("delivered_at"))
    if came is None and order.get("stage") in ARRIVED:
        return False
    return (came or now) > promised + GRACE


def open_kinds(order: Dict[str, Any], now: datetime) -> List[str]:
    """What can be said about this order right now ([] = nothing)."""
    stage, kind = order.get("stage") or "", order.get("kind") or ""
    if not order.get("invoice_id") or stage in ("rejected", "cancelled") or (order.get("pay_choice") or "") == "escrow":
        return []
    if stage in ARRIVED:
        came = _when(order.get("delivered_at")) or _when(order.get("updated_at"))
        if came is not None and now - came > WINDOW:
            return []
    promised = _when(order.get("promise_by"))
    out = ["late"] if kind == "delivery" and (stage in GONE["delivery"] or (promised is not None and now > promised)) else []
    if stage in GONE.get(kind, ()):
        out += [k for k in KINDS if k != "late"]
    return out


def suggest(rule: Optional[Dict[str, Any]], kind: str, base: int) -> int:
    """Whole rupees, never over the shop's own top or the goods themselves."""
    use = rule if rule and rule["max_paise"] else START  # top 0 = "ask me every time": a starting figure for the owner
    amount = -(-base * int(use[KINDS[kind][0]]) // 100)
    amount = -(-amount // 100) * 100
    return max(0, min(amount, int(use["max_paise"]), base))


def mark_for(conn: sqlite3.Connection, user: str, kind: str, now: datetime) -> int:
    """0 = trusted, 1 = the second time, 2 = again and again. Staff only. Never for a person who is not signed in."""
    if not user.startswith("app-"):
        return 0
    clear = conn.execute("SELECT at FROM pos_fair_clears WHERE user_id = ? AND kind = ?", (user, kind)).fetchone()
    since = max((now - LOOK_BACK).isoformat(), clear["at"] if clear else "")
    rows = conn.execute("SELECT id, business_id, order_id, created_at FROM pos_fair WHERE customer_user = ? AND kind = ? AND status IN"
                        " ('agreed','paid','closed') AND clock_late = 0 AND created_at > ? ORDER BY created_at", (user, kind, since)).fetchall()
    count, last = 0, ""
    for row in rows:
        near = _when(row["created_at"]) or now
        others = conn.execute("SELECT COUNT(DISTINCT customer_user) AS n FROM pos_fair WHERE business_id = ? AND kind = ? AND"
                              " customer_user NOT IN (?, '') AND created_at BETWEEN ? AND ?",
                              (row["business_id"], kind, user, (near - SHOP_DAYS).isoformat(), (near + SHOP_DAYS).isoformat())).fetchone()["n"]
        if others >= 3:  # many people, one shop: the trouble is the shop's
            continue
        count, last = count + 1, row["created_at"]
    if count:
        clean = conn.execute("SELECT COUNT(*) AS n FROM pos_desk_orders o WHERE o.customer_user = ? AND o.placed_at > ? AND o.stage IN"
                             " ('delivered','handed','served','done') AND NOT EXISTS (SELECT 1 FROM pos_fair f WHERE f.order_id = o.id)",
                             (user, last)).fetchone()["n"]
        if clean >= 5:
            return 0
    return min(2, count)


def same_place(conn: sqlite3.Connection, order: Dict[str, Any], kind: str, now: datetime) -> bool:
    """Another account, the same spot (150 m), the same trouble: never a mark, only not automatic."""
    if order.get("lat") is None or order.get("lng") is None:
        return False
    lat, lng = float(order["lat"]), float(order["lng"])
    return conn.execute("SELECT 1 FROM pos_fair WHERE kind = ? AND customer_user != ? AND created_at > ? AND clock_late = 0 AND status IN"
                        " ('agreed','paid','closed') AND ABS(lat - ?) < 0.00135 AND ABS(lng - ?) < 0.0014 LIMIT 1",
                        (kind, order.get("customer_user") or "", (now - LOOK_BACK).isoformat(), lat, lng)).fetchone() is not None


def peek(store: Any, conn: sqlite3.Connection, order: Dict[str, Any]) -> Dict[str, Any]:
    """The customer's part of an order view (no new connection, no schema work)."""
    work = object.__new__(FairDeal)
    work.store = store
    return work._view(conn, order)


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """The account is deleted: words, photos and the person go; the figure stays with the shop's bill."""
    link = link_customer(user)  # the same number on a shop's link page
    try:
        conn.execute("DELETE FROM pos_fair_photos WHERE fair_id IN (SELECT id FROM pos_fair WHERE customer_user IN (?, ?))", (user, link))
        conn.execute("UPDATE pos_fair SET customer_user = '', note = '', photo_te = '', photo_en = '', lat = NULL, lng = NULL"
                     " WHERE customer_user IN (?, ?)", (user, link))
        conn.execute("UPDATE pos_fair SET rider_user = '' WHERE rider_user = ?", (user,))
        conn.execute("DELETE FROM pos_fair_clears WHERE user_id = ?", (user,))
    except sqlite3.OperationalError:
        pass


class FairDeal:
    def __init__(self, store: Any, push: Optional[Callable[[str, str, str, str, str], None]] = None,
                 reader: Optional[Callable[..., Dict[str, str]]] = None) -> None:
        self.store, self._push, self.reader = store, push or (lambda *a: None), reader
        tables_once(store, "fair_deal", SCHEMA)

    # ------------------------------------------------------------------ reading
    @staticmethod
    def _order(conn: sqlite3.Connection, order_id: str, customer: Optional[str]) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        if row is None or not order_id or (customer is not None and (not customer or row["customer_user"] != customer)):
            raise PosError(404, "order", "Order not found.")
        return dict(row)

    @staticmethod
    def _invoice(conn: sqlite3.Connection, invoice_id: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM pos_invoices WHERE id = ? AND status = 'issued' AND doc_kind = 'invoice'", (invoice_id or "",)).fetchone()
        if row is None:
            raise PosError(409, "fair_closed", "There is no live bill for this order.")
        return row

    @staticmethod
    def _left(conn: sqlite3.Connection, invoice: Any, but: str = "") -> int:
        """The most that can still be taken off: the bill, less what was credited, less the other cases."""
        total = int(json.loads(invoice["totals"])["grand_total_paise"])
        notes = sum(int(json.loads(r["totals"])["grand_total_paise"]) for r in conn.execute(
            "SELECT totals FROM pos_invoices WHERE original_invoice_id = ? AND status = 'issued'", (invoice["id"],)))
        others = conn.execute("SELECT COALESCE(SUM(offer_paise), 0) AS s FROM pos_fair WHERE invoice_id = ? AND id != ? AND status IN"
                              " ('offered','agreed','paid','closed')", (invoice["id"], but)).fetchone()["s"]
        return max(0, total - notes - int(others))

    def rule(self, conn: sqlite3.Connection, business_id: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT late_pct, small_pct, big_pct, max_paise FROM pos_fair_rules WHERE business_id = ?", (business_id,)).fetchone()
        return dict(row) if row else None

    def _case(self, conn: sqlite3.Connection, row: Any, shop: bool = False) -> Dict[str, Any]:
        out = {"id": row["id"], "order_id": row["order_id"], "kind": row["kind"], "words": WORDS[row["kind"]], "status": row["status"],
               "offer_paise": row["offer_paise"], "claim_paise": row["claim_paise"], "base_paise": row["base_paise"],
               "less_paise": row["less_paise"], "back_paise": row["back_paise"], "paid_paise": row["paid_paise"], "want_back": bool(row["want_back"]),
               "can_change": int(row["claims"]) < 1, "reason": row["reason"], "created_at": row["created_at"],
               "helpline": row["status"] == "declined" or (row["status"] in ("asked", "agreed") and int(row["reminded"]) >= 2)}
        if shop:
            order = conn.execute("SELECT customer_name FROM pos_desk_orders WHERE id = ?", (row["order_id"],)).fetchone()
            number = conn.execute("SELECT number FROM pos_invoices WHERE id = ?", (row["invoice_id"],)).fetchone()
            picked = set(json.loads(row["lines"]))
            items = [r["name"] for r in conn.execute("SELECT line_no, name FROM pos_invoice_lines WHERE invoice_id = ? ORDER BY line_no",
                                                     (row["invoice_id"],)) if not picked or r["line_no"] in picked]
            out.update({"note": row["note"], "seen_te": row["photo_te"], "seen_en": row["photo_en"], "items": items,
                        "customer": (order["customer_name"] if order else "") or "", "bill": number["number"] if number else "",
                        "suggest_paise": row["claim_paise"] or row["offer_paise"], "max_paise": self._left(conn, self._invoice(conn, row["invoice_id"]), row["id"])
                        if row["status"] == "asked" else 0,
                        "photos": [p["id"] for p in conn.execute("SELECT id FROM pos_fair_photos WHERE fair_id = ? ORDER BY created_at", (row["id"],))]})
        return out

    def _view(self, conn: sqlite3.Connection, order: Dict[str, Any]) -> Dict[str, Any]:
        rows = conn.execute("SELECT * FROM pos_fair WHERE order_id = ? ORDER BY created_at", (order["id"],)).fetchall()
        said = {r["kind"] for r in rows}
        kinds = [] if len(rows) >= PER_ORDER or any(r["status"] in ("asked", "offered", "take_back") for r in rows) else \
            [k for k in open_kinds(order, self.store.clock()) if k not in said]
        lines = [{"line_no": r["line_no"], "name": r["name"], "amount_paise": r["total_paise"]} for r in conn.execute(
            "SELECT line_no, name, total_paise FROM pos_invoice_lines WHERE invoice_id = ? ORDER BY line_no", (order.get("invoice_id") or "",))] if kinds else []
        return {"kinds": kinds, "lines": lines, "cases": [self._case(conn, r) for r in rows]}

    def view(self, order_id: str, customer: Optional[str] = None) -> Dict[str, Any]:
        with self.store._connect() as conn:
            return self._view(conn, self._order(conn, order_id, customer))

    def order_by_link(self, token: str) -> str:
        """The order behind a tracking link while something can still be said or answered about it."""
        import re

        if not re.fullmatch(r"[A-Za-z0-9_-]{12,40}", str(token or "")):
            return ""
        with self.store._connect() as conn:
            row = conn.execute("SELECT o.* FROM pos_dlv_jobs j JOIN pos_desk_orders o ON o.id = j.desk_order_id WHERE j.track_token = ?"
                               " AND j.status != 'cancelled'", (token,)).fetchone()
            if row is None:
                return ""
            came = _when(row["delivered_at"]) or (_when(row["updated_at"]) if row["stage"] in ARRIVED else None)
            return "" if came is not None and self.store.clock() - came > WINDOW + timedelta(days=1) else row["id"]

    # ------------------------------------------------------------------ telling people
    def _tell_customer(self, order: Dict[str, Any], title: str, body: str, key: str) -> None:
        user = order.get("customer_user") or ""
        if user and not user.startswith("weblink-"):
            self._push(user, title, body, f"/order-desk/track/{order['id']}", f"fair:{key}")

    def _tell_shop(self, owner: str, business_id: str, title: str, body: str, key: str) -> None:
        self._push(owner, title, body, f"/desk/{business_id}", f"fair:{key}")

    @staticmethod
    def _offer_words(amount: int) -> Tuple[str, str]:
        return (f"{rupees(amount)} తగ్గిస్తాం, సరేనా? · {rupees(amount)} less, ok?", "సరుకు మీ దగ్గరే ఉంటుంది · You keep the goods")

    # ------------------------------------------------------------------ the customer
    def report(self, order_id: str, kind: str, *, lines: Any = None, note: str = "", photos: Any = None,
               customer: Optional[str] = None) -> Dict[str, Any]:
        """``customer`` None = the tracking link (no photo there: the shop decides)."""
        from app.services.pos_returns import _photo_bytes, clean_photo_check, shrink_photo

        if kind not in KINDS:
            raise PosError(400, "fair_kind", "Say what happened.")
        raw = list(photos or [])[:PHOTOS] if customer is not None else []
        shrunk = [shrink_photo(_photo_bytes(p)) for p in raw]
        with self.store._connect() as conn:  # cheap checks before the photo look
            order = self._order(conn, order_id, customer)
            self._may_open(conn, order, kind)
            bill = {r["line_no"]: r for r in conn.execute("SELECT line_no, name, total_paise FROM pos_invoice_lines WHERE invoice_id = ?", (order["invoice_id"],))}
            picked = [] if kind == "late" else sorted({int(n) for n in (lines or []) if isinstance(n, int) and n in bill})
            names = [bill[n]["name"] for n in (picked or bill)]
            packing = self._packing(conn, order_id)
        look = {"verdict": "", "seen_te": "", "seen_en": ""}
        if shrunk and self.reader is not None:
            try:
                look = clean_photo_check(self.reader(shrunk, KINDS[kind][1] or "other", names, packing))
            except Exception:
                look = clean_photo_check({})
        now = self.store.clock()
        iso = now.isoformat()
        with self.store._tx() as conn:
            order = self._order(conn, order_id, customer)
            self._may_open(conn, order, kind)
            invoice = self._invoice(conn, order["invoice_id"])
            left = self._left(conn, invoice)
            base = min(left, sum(int(bill[n]["total_paise"]) for n in picked) if picked else left)
            if base <= 0:
                raise PosError(409, "fair_closed", "Nothing is left on this bill to take off.")
            late = kind == "late" and late_by_clock(order, now)
            who = order.get("customer_user") or ""
            mark = 0 if late else mark_for(conn, who, kind, now)
            rule = self.rule(conn, order["business_id"])
            amount = 0 if mark >= 2 else suggest(rule, kind, base)
            today = conn.execute("SELECT COUNT(*) AS n FROM pos_fair WHERE business_id = ? AND auto = 1 AND created_at > ?",
                                 (order["business_id"], (now - timedelta(days=1)).isoformat())).fetchone()["n"]
            auto = bool(rule and rule["max_paise"] and amount and not mark and customer is not None and today < AUTO_A_DAY and (late or look["verdict"] == "matches")
                        and (late or not same_place(conn, order, kind, now)))
            job = self._job(conn, order_id)
            fid = f"fair_{uuid.uuid4().hex[:16]}"
            conn.execute("INSERT INTO pos_fair (id, order_id, business_id, invoice_id, customer_user, rider_user, kind, lines, base_paise, note, photo_te,"
                         " photo_en, verdict, clock_late, status, auto, offer_paise, mark, lat, lng, created_at, updated_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,"
                         "?,?,?,?,?,?,?,?,?)", (fid, order_id, order["business_id"], invoice["id"], who, job.get("assignee_user") or "", kind, json.dumps(picked),
                                                base, _clean(note, 200), look["seen_te"], look["seen_en"], look["verdict"], int(late),
                                                "offered" if auto else "asked", int(auto), amount, mark, order.get("lat"), order.get("lng"), iso, iso))
            for data, mime in shrunk:
                conn.execute("INSERT INTO pos_fair_photos (id, fair_id, data, mime, created_at) VALUES (?,?,?,?,?)", (f"fph_{uuid.uuid4().hex[:16]}", fid, data, mime, iso))
            owner = self.store._business_row(conn, order["business_id"])["owner_user_id"]
            out = self._view(conn, order)
        if not auto:
            self._tell_shop(owner, order["business_id"], f"{WORDS[kind]}: {invoice['number']}",
                            "ఎంత తగ్గిద్దాం? అవును / సరిచెయ్యి / కాదు · How much less? Yes / change / no", f"{fid}:asked")
        return out

    def _may_open(self, conn: sqlite3.Connection, order: Dict[str, Any], kind: str) -> None:
        got = self._view(conn, order)
        if kind not in got["kinds"]:
            raise PosError(409, "fair_closed", "This cannot be said about the order now.")
        self._invoice(conn, order["invoice_id"])
        try:
            busy = conn.execute("SELECT 1 FROM pos_returns WHERE invoice_id = ? AND status IN ('asked','accepted','pickup','received')", (order["invoice_id"],)).fetchone()
        except sqlite3.OperationalError:
            busy = None
        if busy:
            raise PosError(409, "fair_return", "A return is already open for this bill.")

    @staticmethod
    def _job(conn: sqlite3.Connection, order_id: str) -> Dict[str, Any]:
        try:
            row = conn.execute("SELECT * FROM pos_dlv_jobs WHERE desk_order_id = ? AND status != 'cancelled' ORDER BY created_at DESC LIMIT 1", (order_id,)).fetchone()
        except sqlite3.OperationalError:
            return {}
        return dict(row) if row else {}

    @staticmethod
    def _packing(conn: sqlite3.Connection, order_id: str) -> Optional[tuple]:
        try:
            row = conn.execute("SELECT p.data, p.mime FROM pos_pack_checks c JOIN pos_pack_photos p ON p.check_id = c.id WHERE c.order_id = ?"
                               " ORDER BY c.created_at DESC, p.created_at LIMIT 1", (order_id,)).fetchone()
        except sqlite3.OperationalError:
            return None
        return (bytes(row["data"]), row["mime"], "packing") if row else None

    def _row(self, conn: sqlite3.Connection, fair_id: str, status: Tuple[str, ...]) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM pos_fair WHERE id = ?", (fair_id,)).fetchone()
        if row is None:
            raise PosError(404, "fair", "Not found.")
        if row["status"] not in status:
            raise PosError(409, "changed", "This changed. Look once more.")
        return dict(row)

    def _set(self, conn: sqlite3.Connection, fair_id: str, **fields: Any) -> None:
        fields["updated_at"] = self.store.clock().isoformat()
        conn.execute(f"UPDATE pos_fair SET {', '.join(k + ' = ?' for k in fields)} WHERE id = ?", (*fields.values(), fair_id))

    def _in_flight(self, conn: sqlite3.Connection, order: Dict[str, Any], job: Dict[str, Any]) -> bool:
        """Is money for the OLD amount already moving? Then nothing comes off the due; the shop gives it back."""
        if order.get("pay_said_at") or job.get("status") == "done":
            return True
        try:
            door = conn.execute("SELECT door FROM pos_change WHERE order_id = ?", (order["id"],)).fetchone()
            if door and door["door"]:
                return True
        except sqlite3.OperationalError:
            pass
        try:
            return conn.execute("SELECT 1 FROM pos_payment_requests WHERE (ref_key = ? OR id = ?) AND status IN ('pending','matched','confirmed')",
                                (f"order:{order['id']}", job.get("request_id") or "")).fetchone() is not None
        except sqlite3.OperationalError:
            return False

    def _agree(self, conn: sqlite3.Connection, row: Dict[str, Any], order: Dict[str, Any], amount: int, user: str) -> Dict[str, Any]:
        from app.services import pay_when

        invoice = self._invoice(conn, row["invoice_id"])
        amount = min(amount, self._left(conn, invoice, row["id"]))
        if amount <= 0:
            raise PosError(409, "fair_closed", "Nothing is left on this bill to take off.")
        job = self._job(conn, order["id"])
        due = 0 if self._in_flight(conn, order, job) else int(pay_when.due_paise(conn, invoice["id"]) or 0)
        less = min(amount, due)
        self._set(conn, row["id"], status="agreed" if amount > less else "closed", offer_paise=amount, less_paise=less, back_paise=amount - less)
        if invoice["customer_id"] and less:
            self.store._ledger(conn, row["business_id"], invoice["customer_id"], "allowance", row["id"], credit=less, at=self.store.clock(),
                               note=f"less on {invoice['number']}", user=user)
        self.store._audit(conn, row["business_id"], user, "fair.agreed", row["id"], {"less_paise": less, "back_paise": amount - less}, self.store.clock().isoformat())
        return {"less": less, "back": amount - less, "due": due - less, "job": job}

    def answer(self, order_id: str, fair_id: str, answer: str, seen: Any, amount: Any = 0, customer: Optional[str] = None) -> Dict[str, Any]:
        """yes = this amount, I keep it; change = another amount (once); no = take the goods back."""
        if answer not in ("yes", "change", "no"):
            raise PosError(400, "answer", "Say yes, change or no.")
        done: Dict[str, Any] = {}
        with self.store._tx() as conn:
            order = self._order(conn, order_id, customer)
            row = self._row(conn, fair_id, ("offered",))
            if row["order_id"] != order_id:
                raise PosError(404, "fair", "Not found.")
            if int(seen or 0) != row["offer_paise"]:
                raise PosError(409, "changed", "This changed. Look once more.")
            owner = self.store._business_row(conn, order["business_id"])["owner_user_id"]
            if answer == "yes":
                done = self._agree(conn, row, order, row["offer_paise"], order.get("customer_user") or "customer")
            elif answer == "change":
                want = int(amount or 0)
                if row["claims"]:
                    raise PosError(409, "fair_once", "Another amount was already asked once.")
                if want <= 0 or want > min(row["base_paise"], self._left(conn, self._invoice(conn, row["invoice_id"]), fair_id)):
                    raise PosError(400, "fair_amount", "The amount cannot be more than these goods.")
                self._set(conn, fair_id, status="asked", claim_paise=want, claims=1, reminded=0)
            else:
                self._set(conn, fair_id, status="asked", want_back=1, reminded=0)
            out = self._view(conn, order)
        if answer == "yes":
            self._after_yes(row, order, owner, done)
        else:
            self._tell_shop(owner, order["business_id"], f"కస్టమర్ {rupees(int(amount or 0))} అడుగుతున్నారు · The customer asks {rupees(int(amount or 0))}" if answer == "change"
                            else "కస్టమర్ సరుకు తిరిగి ఇస్తామంటున్నారు · The customer wants to give it back", "అవును / సరిచెయ్యి / కాదు · Yes / change / no", f"{fair_id}:{answer}")
        return out

    def _after_yes(self, row: Dict[str, Any], order: Dict[str, Any], owner: str, done: Dict[str, Any]) -> None:
        job = done["job"]
        if done["less"] and job.get("assignee_user") and job.get("status") in ("given", "picked"):
            self._push(job["assignee_user"], f"#{job['order_no']} {rupees(done['due'])} మాత్రమే తీసుకోండి · Take only {rupees(done['due'])}",
                       f"{rupees(done['less'])} షాప్ తగ్గించింది · The shop took off {rupees(done['less'])}", "/me/deliveries", f"fair:{row['id']}:less")
        if done["back"]:
            self._tell_shop(owner, row["business_id"], f"కస్టమర్‌కి {rupees(done['back'])} ఇవ్వాలి · {rupees(done['back'])} to give back",
                            "ఇచ్చాక నొక్కండి · Tap after you give it", f"{row['id']}:back")

    def got(self, order_id: str, fair_id: str, answer: str, seen: Any, amount: Any = 0, customer: Optional[str] = None) -> Dict[str, Any]:
        """The shop said it gave the money back: yes = it came, change = only this much came, no = nothing came."""
        if answer not in ("yes", "change", "no"):
            raise PosError(400, "answer", "Say yes, change or no.")
        with self.store._tx() as conn:
            order = self._order(conn, order_id, customer)
            row = self._row(conn, fair_id, ("paid",))
            if row["order_id"] != order_id:
                raise PosError(404, "fair", "Not found.")
            if int(seen or 0) != row["paid_paise"]:
                raise PosError(409, "changed", "This changed. Look once more.")
            came = row["paid_paise"] if answer == "yes" else 0 if answer == "no" else int(amount or 0)
            if answer == "change" and not 0 < came < row["paid_paise"]:
                raise PosError(400, "fair_amount", "The amount cannot be more than these goods.")
            missing = row["paid_paise"] - came
            invoice = self._invoice(conn, row["invoice_id"])
            if missing:
                self.store._insert_payment(conn, row["business_id"], row["invoice_id"], invoice["customer_id"], row["paid_how"] or "cash", missing,
                                           "not received", "allowance", order.get("customer_user") or "customer", self.store.clock())
            self._set(conn, fair_id, status="agreed" if missing else "closed", paid_paise=came, back_paise=missing, reminded=0)
            owner = self.store._business_row(conn, order["business_id"])["owner_user_id"]
            out = self._view(conn, order)
        if missing:
            self._tell_shop(owner, order["business_id"], f"{rupees(missing)} ఇంకా రాలేదంటున్నారు · {rupees(missing)} did not come yet", "", f"{fair_id}:missing:{missing}")
        return out

    def refused_at_door(self, user: str, job_id: str) -> Dict[str, Any]:
        """The customer does not want to take it: both are asked at once, before anybody walks back."""
        with self.store._connect() as conn:
            job = conn.execute("SELECT * FROM pos_dlv_jobs WHERE id = ? AND assignee_user = ? AND status = 'picked'", (job_id, user)).fetchone()
            if job is None or not job["desk_order_id"]:
                raise PosError(404, "job", "Job not found.")
            order = self._order(conn, job["desk_order_id"], None)
            owner = self.store._business_row(conn, order["business_id"])["owner_user_id"]
        self._tell_customer(order, "ఏమైంది? చెప్పండి · What happened? Tell us", "కొంచెం తగ్గిస్తే ఉంచుకుంటారా? · Would you keep it for less?", f"{job_id}:door")
        self._tell_shop(owner, order["business_id"], f"#{job['order_no']} తీసుకోనంటున్నారు · The customer does not want to take it",
                        "కస్టమర్‌తో ఇప్పుడే మాట్లాడండి · Talk to the customer now", f"{job_id}:door")
        return {"told": True}

    # ------------------------------------------------------------------ the shop
    def shop_view(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "return")
            rule = self.rule(conn, business_id)
            rows = conn.execute("SELECT * FROM pos_fair WHERE business_id = ? AND (status = 'asked' OR (status = 'agreed' AND back_paise > 0))"
                                " ORDER BY created_at LIMIT 50", (business_id,)).fetchall()
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
            cases = []
            for row in rows:
                try:
                    cases.append(self._case(conn, row, shop=True))
                except PosError:  # its bill was cancelled another way
                    continue
            return {"rule": rule, "start": dict(START), "is_owner": user == owner, "cases": cases}

    def set_rule(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "return")
            if user != self.store._business_row(conn, business_id)["owner_user_id"]:
                raise PosError(403, "owner_only", "Only the owner can set this.")
            values = [max(0, min(100, int(data.get(k) or 0))) for k in ("late_pct", "small_pct", "big_pct")]
            top = max(0, min(1_00_000_00, int(data.get("max_paise") or 0)))
            conn.execute("INSERT OR REPLACE INTO pos_fair_rules (business_id, late_pct, small_pct, big_pct, max_paise, updated_at) VALUES (?,?,?,?,?,?)",
                         (business_id, *values, top, self.store.clock().isoformat()))
        return self.shop_view(business_id, user)

    def _shop_row(self, conn: sqlite3.Connection, business_id: str, user: str, fair_id: str, status: Tuple[str, ...]) -> Tuple[Dict[str, Any], Dict[str, Any]]:
        self.store._require(conn, business_id, user, "return")
        row = self._row(conn, fair_id, status)
        if row["business_id"] != business_id:
            raise PosError(404, "fair", "Not found.")
        return row, self._order(conn, row["order_id"], None)

    def decide(self, business_id: str, user: str, fair_id: str, answer: str, seen: Any, amount: Any = 0, reason: str = "") -> Dict[str, Any]:
        """yes = the figure shown (or: take the goods back); change = this figure; no = nothing, with a reason."""
        if answer not in ("yes", "change", "no"):
            raise PosError(400, "answer", "Say yes, change or no.")
        done: Dict[str, Any] = {}
        with self.store._tx() as conn:
            row, order = self._shop_row(conn, business_id, user, fair_id, ("asked",))
            shown = row["claim_paise"] or row["offer_paise"]
            if int(seen or 0) != shown:
                raise PosError(409, "changed", "This changed. Look once more.")
            owner = self.store._business_row(conn, business_id)["owner_user_id"]
            if answer == "no":
                if len(_clean(reason, 160)) < 2:
                    raise PosError(400, "reason", "Say why, in a few words.")
                self._set(conn, fair_id, status="declined", reason=_clean(reason, 160))
                status, give = "declined", 0
            elif answer == "yes" and row["want_back"]:
                self._set(conn, fair_id, status="take_back")
                status, give = "take_back", 0
            else:
                give = shown if answer == "yes" else int(amount or 0)
                if give <= 0 or give > self._left(conn, self._invoice(conn, row["invoice_id"]), fair_id):
                    raise PosError(400, "fair_amount", "The amount cannot be more than these goods.")
                if row["claim_paise"] and give >= row["claim_paise"] and not row["want_back"]:  # the customer's own figure: agreed
                    done = self._agree(conn, row, order, give, user)
                    status = "agreed"
                else:
                    self._set(conn, fair_id, status="offered", offer_paise=give, want_back=0)
                    status = "offered"
        if status == "agreed":
            self._after_yes(row, order, owner, done)
            self._tell_customer(order, f"షాప్ {rupees(give)} ఒప్పుకుంది · The shop agreed to {rupees(give)}", "", f"{fair_id}:agreed")
        elif status == "offered":
            self._tell_customer(order, *self._offer_words(give), f"{fair_id}:offer:{give}")
        elif status == "take_back":
            self._tell_customer(order, "షాప్ సరుకు తిరిగి తీసుకుంటుంది · The shop takes it back", "ఇక్కడ నొక్కి రిటర్న్ పెట్టండి · Tap here and send the return", f"{fair_id}:takeback")
        else:
            self._tell_customer(order, "షాప్ కాదంది · The shop said no", _clean(reason, 120), f"{fair_id}:no")
        return self.shop_view(business_id, user)

    def shop_paid(self, business_id: str, user: str, fair_id: str, how: str, seen: Any) -> Dict[str, Any]:
        if how not in ("cash", "upi"):
            raise PosError(400, "payment", "Say cash or UPI.")
        with self.store._tx() as conn:
            row, order = self._shop_row(conn, business_id, user, fair_id, ("agreed",))
            back = int(row["back_paise"])
            if back <= 0 or int(seen or 0) != back:
                raise PosError(409, "changed", "This changed. Look once more.")
            invoice = self._invoice(conn, row["invoice_id"])
            self.store._insert_payment(conn, business_id, row["invoice_id"], invoice["customer_id"], how, -back, "given back", "allowance", user, self.store.clock())
            self._set(conn, fair_id, status="paid", paid_paise=int(row["paid_paise"]) + back, back_paise=0, paid_how=how, reminded=0)
        self._tell_customer(order, f"షాప్ {rupees(back)} ఇచ్చిందట. వచ్చాయా? · The shop says it gave {rupees(back)}. Got it?", "", f"{fair_id}:paid:{back}")
        return self.shop_view(business_id, user)

    def photo(self, business_id: str, user: str, fair_id: str, photo_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "return")
            row = conn.execute("SELECT p.data, p.mime FROM pos_fair_photos p JOIN pos_fair f ON f.id = p.fair_id WHERE p.id = ? AND f.id = ? AND"
                               " f.business_id = ?", (photo_id, fair_id, business_id)).fetchone()
        if row is None:
            raise PosError(404, "photo", "Photo not found.")
        return {"image_base64": base64.b64encode(bytes(row["data"])).decode("ascii"), "mime": row["mime"]}

    # ------------------------------------------------------------------ staff
    def staff_offer(self, order_id: str, kind: str, amount: int, staff: str) -> Dict[str, Any]:
        """An ASKODOX person talked with the shop and it gives this much: the customer is asked, as with the shop's own offer."""
        with self.store._tx() as conn:
            order = self._order(conn, order_id, None)
            got = conn.execute("SELECT * FROM pos_fair WHERE order_id = ? AND kind = ?", (order_id, kind)).fetchone()
            if got is None or got["status"] not in ("asked", "offered", "declined"):
                raise PosError(409, "changed", "This changed. Look once more.")
            if not 0 < int(amount) <= self._left(conn, self._invoice(conn, got["invoice_id"]), got["id"]):
                raise PosError(400, "fair_amount", "The amount cannot be more than these goods.")
            self._set(conn, got["id"], status="offered", offer_paise=int(amount), want_back=0, reminded=0)
            self.store._audit(conn, got["business_id"], staff, "fair.staff_offer", got["id"], {"offer_paise": int(amount)}, self.store.clock().isoformat())
        self._tell_customer(order, *self._offer_words(int(amount)), f"{got['id']}:staff:{amount}")
        return self.view(order_id)

    def staff_view(self) -> Dict[str, Any]:
        """Who keeps having the same trouble. Three sides, one rule; last 4 digits only."""
        since = (self.store.clock() - SHOP_DAYS).isoformat()
        with self.store._connect() as conn:
            marked = [dict(r) for r in conn.execute("SELECT id, customer_user AS user, kind, MAX(mark) AS mark, COUNT(*) AS cases, MAX(created_at) AS last FROM pos_fair"
                                                    " WHERE mark > 0 AND customer_user != '' GROUP BY customer_user, kind ORDER BY last DESC LIMIT 200")]
            cleared = {(r["user_id"], r["kind"]): r["at"] for r in conn.execute("SELECT * FROM pos_fair_clears")}
            people = [{"id": m["id"], "who": "…" + m["user"][-4:], "kind": WORDS[m["kind"]], "mark": m["mark"], "cases": m["cases"], "last": m["last"]} for m in marked if cleared.get((m["user"], m["kind"]), "") < m["last"]]
            shops = [{"shop": r["name"], "kind": WORDS[r["kind"]], "people": r["n"]} for r in conn.execute(
                "SELECT b.name, f.kind, COUNT(DISTINCT f.customer_user) AS n FROM pos_fair f JOIN pos_businesses b ON b.id = f.business_id WHERE f.created_at > ?"
                " GROUP BY f.business_id, f.kind HAVING n >= 3 ORDER BY n DESC LIMIT 100", (since,))]
            riders = [{"who": "…" + r["rider_user"][-4:], "people": r["n"]} for r in conn.execute(
                "SELECT rider_user, COUNT(DISTINCT customer_user) AS n FROM pos_fair WHERE rider_user != '' AND kind IN ('leaned','broken') AND created_at > ?"
                " GROUP BY rider_user HAVING n >= 3 ORDER BY n DESC LIMIT 100", (since,))]
            total = {r["status"]: r["n"] for r in conn.execute("SELECT status, COUNT(*) AS n FROM pos_fair WHERE created_at > ? GROUP BY status", (since,))}
        return {"people": people, "shops": shops, "riders": riders, "total": total}

    def clear_mark(self, fair_id: str, staff: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = conn.execute("SELECT customer_user, kind FROM pos_fair WHERE id = ? AND customer_user != ''", (fair_id,)).fetchone()
            if row is None:
                raise PosError(404, "fair", "Not found.")
            user, kind = row["customer_user"], row["kind"]
            conn.execute("INSERT OR REPLACE INTO pos_fair_clears (user_id, kind, at, by_staff) VALUES (?,?,?,?)", (user, kind, self.store.clock().isoformat(), staff[:60]))
        return self.staff_view()

    # ------------------------------------------------------------------ the clock
    def tick(self) -> Dict[str, int]:
        """The shop is reminded after 2 hours and after a day; old photos and cases go."""
        from app.services import order_care

        now, told = self.store.clock(), 0
        with self.store._tx() as conn:
            if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'pos_desk_orders'").fetchone() is None:
                return {"told": 0}
            order_care.ensure_schema(conn)  # one clock: an order whose trouble is held there is reminded there
            rows = conn.execute("SELECT f.id, f.business_id, f.kind, f.status, f.back_paise, f.reminded, f.updated_at, b.owner_user_id FROM pos_fair f JOIN pos_businesses b"
                                " ON b.id = f.business_id WHERE (f.status = 'asked' OR (f.status = 'agreed' AND f.back_paise > 0)) AND f.reminded < 2"
                                " AND NOT EXISTS (SELECT 1 FROM care_cases c WHERE c.order_id = f.order_id AND c.closed_at = '') LIMIT 200").fetchall()
            tell = []
            for row in rows:
                waited = now - (_when(row["updated_at"]) or now)
                if waited >= (timedelta(hours=24) if row["reminded"] else timedelta(hours=2)):
                    conn.execute("UPDATE pos_fair SET reminded = reminded + 1 WHERE id = ?", (row["id"],))
                    tell.append(dict(row))
            conn.execute("DELETE FROM pos_fair_photos WHERE created_at < ?", ((now - timedelta(days=PHOTO_DAYS)).isoformat(),))
            old = ("(updated_at < ? OR order_id NOT IN (SELECT id FROM pos_desk_orders))", ((now - timedelta(days=CASE_DAYS)).isoformat(),))
            conn.execute(f"DELETE FROM pos_fair WHERE less_paise = 0 AND paid_paise = 0 AND {old[0]}", old[1])
            # The figure belongs to the bill and stays; who it was and what they wrote does not.
            conn.execute("UPDATE pos_fair SET customer_user = '', rider_user = '', note = '', photo_te = '', photo_en = '', lat = NULL, lng = NULL"
                         f" WHERE customer_user != '' AND {old[0]}", old[1])
        for row in tell:
            self._tell_shop(row["owner_user_id"], row["business_id"], "కస్టమర్ మీ జవాబు కోసం చూస్తున్నారు · A customer is waiting for your answer",
                            f"{rupees(row['back_paise'])} ఇవ్వాలి · to give back" if row["status"] == "agreed" else WORDS[row["kind"]], f"{row['id']}:again:{row['reminded']}")
            told += 1
        return {"told": told}
