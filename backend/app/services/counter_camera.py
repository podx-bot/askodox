"""COUNTER CAMERA (owner 2026-12-18, docs/designs/counter-camera/design_draft.md, P1).

The shop's camera phone sees goods put down at the counter for a customer and the owner's phone asks
"2 tea, 1 coffee, Rs 30. Bill?" -- the owner only says అవును / సరిచెయ్యి / కాదు. Nothing is billed without a person's yes.
What the camera cannot tell (which of two look-alikes, how many, a weighed item) is a question on the card, never a
guess. Items with an asked price, numbered pieces, batches or pack sizes never go on a card: that ask opens the bill.

The pictures are never kept: one AI read, then dropped. The camera phone pixelates the PIN pad and blurs faces before
sending. ON / OFF lives here (the camera phone's setup), off by default.
"""
from __future__ import annotations

import json
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

from app.database.columns import add_column
from app.services.pos_store import IST, MAX_BILL_MS, PERMISSIONS, PosError

DAILY_SEES = 1500  # hand-overs a shop a day (a busy tea stall sells ~800 cups a day)
PUSH_GAP = timedelta(seconds=10)  # at most one tray notification a shop every 10 seconds
UPI_BEFORE = timedelta(minutes=3)
UPI_AFTER = timedelta(minutes=10)
ANSWERING_STALE = timedelta(minutes=2)  # a yes that never finished: the ask can be answered again
EXPIRE = timedelta(minutes=15)  # nobody answered: counted as a miss
BY_HAND_BEFORE = timedelta(minutes=1)
BY_HAND_AFTER = timedelta(minutes=5)
MAX_LINES = 30
MAX_QTY_MILLI = 200_000
BOSSES = ("owner", "manager")

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS counter_camera_shops (business_id TEXT PRIMARY KEY, on_ INTEGER NOT NULL DEFAULT 0,"
    " stopped_day TEXT NOT NULL DEFAULT '', last_push TEXT NOT NULL DEFAULT '', updated_by TEXT NOT NULL DEFAULT '',"
    " updated_at TEXT NOT NULL DEFAULT '')",
    "CREATE TABLE IF NOT EXISTS counter_camera_asks (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, seq INTEGER NOT NULL,"
    " at TEXT NOT NULL, local_date TEXT NOT NULL, seen_by TEXT NOT NULL DEFAULT '', lines_json TEXT NOT NULL,"
    " asks_json TEXT NOT NULL, others_json TEXT NOT NULL, open_bill INTEGER NOT NULL DEFAULT 0, total_paise INTEGER,"
    " status TEXT NOT NULL, answer_by TEXT NOT NULL DEFAULT '', answered_at TEXT NOT NULL DEFAULT '',"
    " invoice_id TEXT NOT NULL DEFAULT '', upi_event_id TEXT NOT NULL DEFAULT '', UNIQUE (business_id, seq))",
    "CREATE INDEX IF NOT EXISTS idx_counter_camera_asks_day ON counter_camera_asks(business_id, local_date, status)",
    "CREATE TABLE IF NOT EXISTS counter_camera_upi (event_id TEXT PRIMARY KEY, ask_id TEXT NOT NULL UNIQUE)",
    "CREATE TABLE IF NOT EXISTS counter_camera_daily (business_id TEXT NOT NULL, day TEXT NOT NULL,"
    " sees INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, day))",
    # board 12: a new thing the camera saw is asked about ONCE -- the owner's yes made an item, a no is remembered
    "CREATE TABLE IF NOT EXISTS counter_camera_names (business_id TEXT NOT NULL, name_key TEXT NOT NULL,"
    " said TEXT NOT NULL, product_id TEXT NOT NULL DEFAULT '', by_user TEXT NOT NULL DEFAULT '', at TEXT NOT NULL,"
    " PRIMARY KEY (business_id, name_key))",
)
# board 11 / 12 columns added to an existing table
ASK_COLUMNS = (("news_json", "TEXT NOT NULL DEFAULT '[]'"), ("codes_json", "TEXT NOT NULL DEFAULT '[]'"),
               ("moving", "INTEGER NOT NULL DEFAULT 0"))
MAX_NEWS = 3
MARKUP_DEFAULT = 1.2  # a new shop with no priced purchases yet: cost + 20% (the owner corrects it on the card)

WORDS = {
    "te": {"title": "కౌంటర్ కెమెరా", "ask": "{items}. బిల్లు వేయనా?", "doubt": "{items}. ఒక ప్రశ్న ఉంది, చూడండి.",
           "open": "కౌంటర్ దగ్గర సరుకు కనిపించింది. బిల్లులో చూడండి.", "more": "ఇంకా {n}",
           "new": "కొత్త సరుకు: {name}. గుర్తుంచుకోనా?"},
    "en": {"title": "Counter camera", "ask": "{items}. Make the bill?", "doubt": "{items}. One question, please look.",
           "open": "Goods seen at the counter. Please look in the bill.", "more": "{n} more",
           "new": "New item: {name}. Remember it?"},
}


def _iso(at: datetime) -> str:
    return at.astimezone(timezone.utc).isoformat(timespec="seconds")


def _parse(value: str) -> Optional[datetime]:
    try:
        at = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except (TypeError, ValueError):
        return None
    return at if at.tzinfo else at.replace(tzinfo=timezone.utc)


def _has(conn: sqlite3.Connection, table: str) -> bool:
    return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (table,)).fetchone() is not None


def _qty(value: Any) -> int:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return 0
    n = int(value)
    return n if 0 < n <= MAX_QTY_MILLI else 0


def build_ask(seen: Dict[str, Any], products: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
    """bill_goods' read -> the card: lines it is sure of, questions (which item / how many), whether the bill must be
    opened (an item a card may not bill by itself), and names that are not this shop's items."""
    by_id = {p["id"]: p for p in products}
    lines: List[Dict[str, Any]] = []
    questions: List[Dict[str, Any]] = []
    open_bill = False
    for item in seen.get("items") or []:
        p = by_id.get(item.get("product_id"))
        if p is None:
            continue
        if not p.get("plain"):
            open_bill = True
            continue
        n = int(item.get("count") or 0)
        if n <= 0:
            questions.append({"kind": "count", "product_id": p["id"], "weigh": bool(item.get("weigh"))})
        else:
            lines.append({"product_id": p["id"], "qty_milli": n * 1000})
    for ask in seen.get("asks") or []:
        options = [pid for pid in ask.get("product_ids") or [] if pid in by_id]
        if not options:
            continue
        if not all(by_id[pid].get("plain") for pid in options):
            open_bill = True
            continue
        questions.append({"kind": "which", "options": options[:4], "count": int(ask.get("count") or 0),
                          "name": str(ask.get("name") or "")[:60]})
    return {"lines": lines[:MAX_LINES], "questions": questions[:6], "open_bill": open_bill,
            "others": [str(o)[:60] for o in (seen.get("others") or [])][:6]}


def with_codes(ask: Dict[str, Any], coded: Dict[str, Dict[str, Any]],
               products: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
    """Board 12: a barcode read off the goods says WHICH item it is (never how many). ``coded`` = product_id ->
    {"pack": bool}. A look-alike question it settles becomes a line; an item the photo missed is asked "how many";
    a box / pack barcode or an item a card may not bill opens the bill."""
    by_id = {p["id"]: p for p in products}
    lines = list(ask["lines"])
    questions = list(ask["questions"])
    open_bill = ask["open_bill"]
    known: List[str] = []
    for pid, how in coded.items():
        p = by_id.get(pid)
        if p is None:
            continue
        known.append(pid)
        if how.get("pack") or not p.get("plain"):
            open_bill = True
            continue
        if any(l["product_id"] == pid for l in lines):
            continue
        which = next((q for q in questions if q["kind"] == "which" and pid in q["options"]), None)
        if which is not None:
            questions.remove(which)
            if which.get("count") and not bill_weighed(p):
                lines.append({"product_id": pid, "qty_milli": int(which["count"]) * 1000})
            else:
                questions.append({"kind": "count", "product_id": pid, "weigh": bill_weighed(p)})
            continue
        if not any(q["kind"] == "count" and q.get("product_id") == pid for q in questions):
            questions.append({"kind": "count", "product_id": pid, "weigh": bill_weighed(p)})
    return {**ask, "lines": lines[:MAX_LINES], "questions": questions[:6], "open_bill": open_bill, "known": known}


def bill_weighed(p: Dict[str, Any]) -> bool:
    from app.services import bill_goods

    return bill_goods.weighed(p.get("unit"))


def nice_price(paise: float) -> int:
    """Rs 37.40 -> Rs 37; Rs 143 -> Rs 145 (a price the owner would say out loud)."""
    rupees = paise / 100
    step = 1 if rupees < 100 else 5
    return max(100, int(round(rupees / step) * step) * 100)


class CounterCamera:
    def __init__(self, store: Any, eyes: Any = None, *, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.eyes = eyes
        self.clock = clock or getattr(store, "clock", None) or (lambda: datetime.now(timezone.utc))
        with self.store._tx() as conn:
            for sql in SCHEMA:
                conn.execute(sql)
            have = {r[1] for r in conn.execute("PRAGMA table_info(counter_camera_asks)")}
            for col, kind in ASK_COLUMNS:
                if col not in have:
                    add_column(conn, f"ALTER TABLE counter_camera_asks ADD COLUMN {col} {kind}")

    # ---------------------------------------------------------------------------------------------- basics
    def _today(self) -> str:
        return self.clock().astimezone(IST).date().isoformat()

    def _shop(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT * FROM counter_camera_shops WHERE business_id = ?", (business_id,)).fetchone()
        return dict(row) if row else {"business_id": business_id, "on_": 0, "stopped_day": "", "last_push": ""}

    def _boss(self, conn: sqlite3.Connection, business_id: str, user: str) -> str:
        role = self.store._require(conn, business_id, user, "view")
        if role not in BOSSES:
            raise PosError(403, "permission", "Only the owner or a manager turns the counter camera on or off.")
        return role

    def _lang(self, conn: sqlite3.Connection, business_id: str) -> str:
        if _has(conn, "pos_alert_settings"):
            row = conn.execute("SELECT language FROM pos_alert_settings WHERE business_id = ?", (business_id,)).fetchone()
            if row and row["language"] != "te":
                return "en"
        return "te"

    def _state(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        shop = self._shop(conn, business_id)
        return {"on": bool(shop["on_"]), "stopped_today": shop["stopped_day"] == self._today()}

    def state(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            return self._state(conn, business_id)

    def set_state(self, business_id: str, user: str, on: bool) -> Dict[str, Any]:
        """The camera phone's setup: ON only when the owner / manager picked the counter-bill place."""
        now = _iso(self.clock())
        with self.store._tx() as conn:
            self._boss(conn, business_id, user)
            conn.execute("INSERT INTO counter_camera_shops (business_id, on_, updated_by, updated_at) VALUES (?, ?, ?, ?)"
                         " ON CONFLICT(business_id) DO UPDATE SET on_ = excluded.on_, updated_by = excluded.updated_by,"
                         " updated_at = excluded.updated_at, stopped_day = CASE WHEN excluded.on_ = 1 THEN ''"
                         " ELSE stopped_day END", (business_id, 1 if on else 0, user, now))
            self.store._audit(conn, business_id, user, "counter_camera.state", business_id, {"on": bool(on)}, now)
            return self._state(conn, business_id)

    # ---------------------------------------------------------------------------------------------- camera phone
    def _quiet(self, conn: sqlite3.Connection, business_id: str, device: Any) -> bool:
        """True = the phone must stop sending today (off, stopped, day closed, night guard, too many)."""
        state = self._state(conn, business_id)
        if not state["on"] or state["stopped_today"]:
            return True
        today = self._today()
        if conn.execute("SELECT 1 FROM pos_day_close WHERE business_id = ? AND local_date = ?",
                        (business_id, today)).fetchone():
            return True
        start, end = (_parse(device["guard_from"]) if device is not None and device["guard_from"] else None,
                      _parse(device["guard_to"]) if device is not None and device["guard_to"] else None)
        now = self.clock()
        if start and end and start <= now <= end:
            return True
        row = conn.execute("SELECT sees FROM counter_camera_daily WHERE business_id = ? AND day = ?",
                           (business_id, today)).fetchone()
        return bool(row and row["sees"] >= DAILY_SEES)

    @staticmethod
    def _codes(conn: sqlite3.Connection, business_id: str,
               codes: Sequence[str]) -> Tuple[Dict[str, Dict[str, Any]], List[str]]:
        """Barcodes read on the phone -> {product_id: {"pack": bool}} for this shop's active items (item or box
        barcode), and the codes no item has (one may go onto a new item the owner teaches)."""
        found: Dict[str, Dict[str, Any]] = {}
        unknown: List[str] = []
        for code in codes:
            row = conn.execute("SELECT id FROM pos_products WHERE business_id = ? AND barcode = ? AND active = 1"
                               " AND COALESCE(buy_only, 0) = 0 LIMIT 1", (business_id, code)).fetchone()
            if row is not None:
                found.setdefault(row["id"], {"pack": False})
                continue
            row = conn.execute("SELECT k.product_id FROM pos_product_packs k JOIN pos_products p ON p.id = k.product_id"
                               " WHERE k.business_id = ? AND k.barcode = ? AND p.active = 1 LIMIT 1",
                               (business_id, code)).fetchone()
            if row is not None:
                found[row["product_id"]] = {"pack": True}
                continue
            if code not in unknown:
                unknown.append(code)
        return found, unknown

    @staticmethod
    def _markup(conn: sqlite3.Connection, business_id: str) -> float:
        """This shop's own selling price / last purchase cost, middle of its items (a guess is the shop's own)."""
        ratios = []
        for r in conn.execute(
                "SELECT p.price_paise AS price, (SELECT l.cost_paise FROM pos_purchase_lines l JOIN pos_purchases u ON"
                " u.id = l.purchase_id WHERE u.business_id = p.business_id AND l.product_id = p.id AND u.status !="
                " 'cancelled' ORDER BY u.created_at DESC LIMIT 1) AS cost FROM pos_products p WHERE p.business_id = ?"
                " AND p.active = 1 AND COALESCE(p.buy_only, 0) = 0 AND p.price_paise > 0 LIMIT 400",
                (business_id,)) if _has(conn, "pos_purchase_lines") else []:
            if r["cost"] and r["cost"] > 0:
                ratio = r["price"] / r["cost"]
                if 1.0 <= ratio <= 3.0:
                    ratios.append(ratio)
        if len(ratios) < 2:
            return MARKUP_DEFAULT
        ratios.sort()
        return ratios[len(ratios) // 2]

    def _news(self, conn: sqlite3.Connection, business_id: str, seen: Dict[str, Any],
              unknown: Sequence[str]) -> List[Dict[str, Any]]:
        """Board 12: things the camera saw that are not this shop's items yet -> "looks like onion. Remember it at
        Rs 40 a kilo?" Asked ONCE a name. The price is a guess from the shop's own last purchase of it (a buy-only
        item) times the shop's own markup; with no purchase the owner says the price."""
        from app.services.camera_work import match_item
        from app.services.pos_bill_photo import norm

        bought = [dict(r) for r in conn.execute(
            "SELECT id, name, name_te, unit FROM pos_products WHERE business_id = ? AND active = 1 AND"
            " COALESCE(buy_only, 0) = 1 ORDER BY name LIMIT 2000", (business_id,))]
        counts = seen.get("other_counts") or {}
        units = seen.get("other_units") or {}
        markup = None
        out: List[Dict[str, Any]] = []
        for name in (seen.get("others") or [])[:6]:
            key = norm(name)
            if len(key) < 2 or conn.execute("SELECT 1 FROM counter_camera_names WHERE business_id = ? AND name_key = ?",
                                            (business_id, key)).fetchone():
                continue
            product, exact = match_item(bought, name) if bought else (None, False)
            item = {"name": str(name)[:60], "unit": units.get(name) or "pcs", "count": int(counts.get(name) or 0),
                    "guess_paise": None, "from_buy": "", "code": ""}
            if product is not None and exact:
                item["from_buy"] = product["id"]
                item["unit"] = product["unit"] or item["unit"]
                item["name"] = product["name"]
                cost = conn.execute(
                    "SELECT l.cost_paise FROM pos_purchase_lines l JOIN pos_purchases u ON u.id = l.purchase_id WHERE"
                    " u.business_id = ? AND l.product_id = ? AND u.status != 'cancelled' ORDER BY u.created_at DESC"
                    " LIMIT 1", (business_id, product["id"])).fetchone() if _has(conn, "pos_purchase_lines") else None
                if cost is not None and cost["cost_paise"] > 0:
                    markup = markup or self._markup(conn, business_id)
                    item["guess_paise"] = nice_price(cost["cost_paise"] * markup)
            if bill_weighed(item):
                item["count"] = 0
            out.append(item)
            if len(out) >= MAX_NEWS:
                break
        if len(out) == 1 and unknown:
            out[0]["code"] = str(unknown[0])[:64]  # one new thing + one unknown barcode: the code is its own
        return out

    def see(self, business_id: str, user: str, secret: Optional[str], picture: bytes, mime: str, seq: int,
            image_service: Any, push: Any = None, barcodes: Sequence[str] = (), crossed: int = 0) -> Dict[str, Any]:
        """ONE hand-over picture (PIN pad pixelated, faces blurred, cropped to the counter) -> one ask, or nothing.
        Board 12: ``barcodes`` read on the camera phone itself name the item for sure (the photo still counts).
        Board 11: ``crossed`` = things the phone numbered crossing the counter's line (shown next to the bill, never
        billed by itself)."""
        device = None
        if self.eyes is not None:
            device = self.eyes._device(business_id, user, secret)
            self.eyes._picture(picture)
        from app.services import bill_goods

        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "view")
            if self._quiet(conn, business_id, device):
                return {"stopped": True}
            seen = conn.execute("SELECT id FROM counter_camera_asks WHERE business_id = ? AND seq = ?",
                                (business_id, int(seq))).fetchone()
            if seen:
                return {"ask_id": seen["id"], "again": True}
            conn.execute("INSERT INTO counter_camera_daily (business_id, day, sees) VALUES (?, ?, 1) ON CONFLICT"
                         " (business_id, day) DO UPDATE SET sees = sees + 1", (business_id, self._today()))
            products = bill_goods.sellable(conn, business_id)
            codes = [str(c).strip()[:64] for c in barcodes if str(c).strip()][:8]
            coded, unknown = self._codes(conn, business_id, codes) if codes else ({}, [])
        if not picture or not products:
            return {"seen": False}
        out = bill_goods.see(image_service, [(picture, mime or "image/jpeg")], products)
        ask = with_codes(build_ask(out, products), coded, products)
        with self.store._connect() as conn:
            news = self._news(conn, business_id, out, unknown)
        if not ask["lines"] and not ask["questions"] and not ask["open_bill"] and not news:
            return {"seen": False}
        ask["news"] = news
        at = self.clock()
        ask_id = uuid.uuid4().hex[:20]
        with self.store._tx() as conn:
            try:
                conn.execute("INSERT INTO counter_camera_asks (id, business_id, seq, at, local_date, seen_by, lines_json,"
                             " asks_json, others_json, open_bill, status, news_json, codes_json, moving) VALUES (?, ?, ?,"
                             " ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?, ?)",
                             (ask_id, business_id, int(seq), _iso(at), self._today(), user, json.dumps(ask["lines"]),
                              json.dumps(ask["questions"]), json.dumps(ask["others"]), 1 if ask["open_bill"] else 0,
                              json.dumps(news), json.dumps(ask["known"]), max(0, min(int(crossed or 0), 200))))
            except sqlite3.IntegrityError:
                row = conn.execute("SELECT id FROM counter_camera_asks WHERE business_id = ? AND seq = ?",
                                   (business_id, int(seq))).fetchone()
                return {"ask_id": row["id"] if row else "", "again": True}
            targets, words = self._push_words(conn, business_id, user, ask, products, at)
        if push is not None and targets:
            for target in targets:
                try:
                    push.notify_async(target, title=words["title"], body=words["body"],
                                      route=f"/pos/{business_id}/sale?ask={ask_id}", event_key=f"counter_ask:{ask_id}")
                except Exception:
                    pass
        return {"ask_id": ask_id, "seen": True}

    def _push_words(self, conn: sqlite3.Connection, business_id: str, seen_by: str, ask: Dict[str, Any],
                    products: Sequence[Dict[str, Any]], at: datetime) -> Tuple[List[str], Dict[str, str]]:
        shop = self._shop(conn, business_id)
        last = _parse(shop.get("last_push") or "")
        if last is not None and at - last < PUSH_GAP:
            return [], {}
        conn.execute("INSERT INTO counter_camera_shops (business_id, last_push) VALUES (?, ?) ON CONFLICT(business_id)"
                     " DO UPDATE SET last_push = excluded.last_push", (business_id, _iso(at)))
        lang = self._lang(conn, business_id)
        w = WORDS[lang]
        by_id = {p["id"]: p for p in products}
        names = []
        for line in ask["lines"][:3]:
            p = by_id[line["product_id"]]
            name = p["name_te"] if lang == "te" and p.get("name_te") else p["name"]
            names.append(f"{line['qty_milli'] // 1000} {name}")
        if len(ask["lines"]) > 3:
            names.append(w["more"].format(n=len(ask["lines"]) - 3))
        items = ", ".join(names)
        if not items and not ask["open_bill"] and not ask["questions"] and ask.get("news"):
            body = w["new"].format(name=ask["news"][0]["name"])
        elif ask["open_bill"] or not items:
            body = w["open"]
        elif ask["questions"]:
            body = w["doubt"].format(items=items)
        else:
            body = w["ask"].format(items=items)
        people = []
        for r in conn.execute("SELECT app_user_id, role FROM pos_members WHERE business_id = ? AND active = 1"
                              " AND COALESCE(app_user_id, '') != ''", (business_id,)):
            role = r["role"]
            if role in PERMISSIONS and "sell" in self.store.permissions_of(conn, business_id, r["app_user_id"], role):
                people.append(r["app_user_id"])
        others = [p for p in people if p != seen_by]
        return (others or people), {"title": w["title"], "body": body}

    # ---------------------------------------------------------------------------------------------- owner phone
    def _upi_candidate(self, conn: sqlite3.Connection, business_id: str, ask_id: str, at: datetime,
                       total: int) -> Optional[Dict[str, Any]]:
        """The unlinked, real payment notification of exactly this total, nearest in time to the hand-over."""
        if total <= 0 or not _has(conn, "pos_payment_events"):
            return None
        matched = _has(conn, "pos_payment_requests")
        rows = conn.execute(
            "SELECT e.id, e.amount_paise, e.source_label, e.received_at FROM pos_payment_events e"
            " LEFT JOIN counter_camera_upi u ON u.event_id = e.id"
            " WHERE e.business_id = ? AND e.test = 0 AND e.amount_paise = ? AND e.received_at >= ?"
            " AND (u.event_id IS NULL OR u.ask_id = ?)"
            + (" AND NOT EXISTS (SELECT 1 FROM pos_payment_requests r WHERE r.business_id = e.business_id"
               " AND r.matched_event_id = e.id)" if matched else ""),
            (business_id, total, (at - timedelta(days=1)).date().isoformat(), ask_id)).fetchall()
        best = None
        for r in rows:
            when = _parse(r["received_at"])
            if when is None or not (at - UPI_BEFORE <= when <= at + UPI_AFTER):
                continue
            gap = abs((when - at).total_seconds())
            if best is None or gap < best[0]:
                best = (gap, r)
        if best is None:
            return None
        r = best[1]
        return {"event_id": r["id"], "amount_paise": int(r["amount_paise"]), "app": r["source_label"] or ""}

    def _by_hand(self, conn: sqlite3.Connection, business_id: str, at: datetime, total: int) -> bool:
        """A person billed this sale already: a bill of the same total, not the camera's, near the hand-over."""
        if total <= 0:
            return False
        for r in conn.execute("SELECT totals, issued_at FROM pos_invoices WHERE business_id = ? AND status = 'issued'"
                              " AND client_txn_id NOT LIKE 'counter-%' AND local_date = ?",
                              (business_id, at.astimezone(IST).date().isoformat())):
            when = _parse(r["issued_at"])
            if when is None or not (at - BY_HAND_BEFORE <= when <= at + BY_HAND_AFTER):
                continue
            try:
                if int(json.loads(r["totals"]).get("grand_total_paise") or 0) == total:
                    return True
            except (TypeError, ValueError):
                continue
        return False

    def _price(self, business_id: str, user: str, lines: Sequence[Dict[str, Any]]) -> Optional[int]:
        if not lines:
            return None
        try:
            return int(self.store.price_preview(business_id, user, {"lines": list(lines)})["grand_total_paise"])
        except PosError:
            return None

    def _shape(self, row: sqlite3.Row, products: Dict[str, Dict[str, Any]], total: Optional[int],
               upi: Optional[Dict[str, Any]], role: str) -> Dict[str, Any]:
        def item(pid: str) -> Dict[str, Any]:
            p = products.get(pid) or {}
            return {"product_id": pid, "name": p.get("name") or "", "name_te": p.get("name_te") or "",
                    "unit": p.get("unit") or "pcs", "price_paise": int(p.get("price_paise") or 0)}

        known = set(json.loads(row["codes_json"] or "[]"))
        lines = [{**item(l["product_id"]), "qty_milli": l["qty_milli"], "by_code": l["product_id"] in known}
                 for l in json.loads(row["lines_json"])]
        questions = []
        for q in json.loads(row["asks_json"]):
            if q["kind"] == "which":
                questions.append({"kind": "which", "count": q.get("count") or 0, "name": q.get("name") or "",
                                  "options": [item(pid) for pid in q["options"]]})
            else:
                questions.append({"kind": "count", "weigh": bool(q.get("weigh")), "by_code": q["product_id"] in known,
                                  **item(q["product_id"])})
        news = [{"name": n["name"], "unit": n["unit"], "guess_paise": n.get("guess_paise"),
                 "from_buy": bool(n.get("from_buy")), "code": bool(n.get("code"))}
                for n in json.loads(row["news_json"] or "[]")]
        return {"id": row["id"], "at": row["at"], "status": row["status"], "lines": lines, "questions": questions,
                "open_bill": bool(row["open_bill"]), "others": json.loads(row["others_json"]),
                "new_items": news, "moving": int(row["moving"] or 0),
                "total_paise": total, "upi": upi, "can_stop": role in BOSSES, "can_teach": role in BOSSES}

    def asks(self, business_id: str, user: str, ask_id: str = "") -> Dict[str, Any]:
        """The owner's counter page (every 5 s while ON): the open asks, newest first, each with its exact total and a
        payment notification of that total when one came. Old asks expire; asks billed by hand close themselves."""
        from app.services import bill_goods

        now = self.clock()
        # Asked every 5 seconds by an open counter page, so only read (full audit 2026-12-28); each change below names the state it
        # leaves, so an answer given at the same moment is never written over.
        waits = " AND status IN ('pending', 'answering')"
        with self.store._connect() as conn:
            role = self.store._require(conn, business_id, user, "sell")
            state = self._state(conn, business_id)
            products = {p["id"]: p for p in bill_goods.sellable(conn, business_id)}
            stale = _iso(now - ANSWERING_STALE)
            rows = conn.execute(
                "SELECT * FROM counter_camera_asks WHERE business_id = ? AND (status = 'pending' OR"
                " (status = 'answering' AND answered_at < ?) OR id = ?) ORDER BY at DESC LIMIT 12",
                (business_id, stale, ask_id)).fetchall()
            out = []
            for row in rows:
                at = _parse(row["at"]) or now
                if row["status"] in ("pending", "answering"):
                    if now - at > EXPIRE:
                        conn.execute("UPDATE counter_camera_asks SET status = 'expired' WHERE id = ?" + waits, (row["id"],))
                        continue
                total = None
                if not json.loads(row["asks_json"]) and not row["open_bill"]:
                    lines = json.loads(row["lines_json"])
                    if any(l["product_id"] not in products or not products[l["product_id"]].get("plain") for l in lines):
                        conn.execute("UPDATE counter_camera_asks SET open_bill = 1 WHERE id = ?", (row["id"],))
                    else:
                        total = row["total_paise"]
                if row["status"] in ("pending", "answering") and total is not None and self._by_hand(conn, business_id,
                                                                                                     at, total):
                    conn.execute("UPDATE counter_camera_asks SET status = 'by_hand' WHERE id = ?" + waits, (row["id"],))
                    continue
                upi = self._upi_candidate(conn, business_id, row["id"], at, total) if total else None
                out.append((row, total, upi))
        # totals are worked out outside the read transaction (each is its own rolled-back issue)
        shaped = []
        for row, total, upi in out:
            if total is None and not json.loads(row["asks_json"]) and not row["open_bill"] and json.loads(
                    row["lines_json"]):
                total = self._price(business_id, user, json.loads(row["lines_json"]))
                if total is not None:
                    with self.store._tx() as conn:
                        conn.execute("UPDATE counter_camera_asks SET total_paise = ? WHERE id = ?", (total, row["id"]))
                        upi = self._upi_candidate(conn, business_id, row["id"], _parse(row["at"]) or now, total)
            shaped.append(self._shape(row, products, total, upi, role))
        return {**state, "asks": shaped}

    def _final_lines(self, conn: sqlite3.Connection, business_id: str, row: sqlite3.Row,
                     lines: Optional[Sequence[Dict[str, Any]]]) -> List[Dict[str, Any]]:
        """The lines the person settled on the card: only items the camera saw or offered, plain ones, sane counts."""
        from app.services import bill_goods

        if lines is None:
            return json.loads(row["lines_json"])
        allowed = {l["product_id"] for l in json.loads(row["lines_json"])}
        for q in json.loads(row["asks_json"]):
            allowed |= set(q.get("options") or [q.get("product_id")])
        plain = {p["id"] for p in bill_goods.sellable(conn, business_id) if p["plain"]}
        out: Dict[str, int] = {}
        for l in list(lines)[:MAX_LINES]:
            pid, n = str((l or {}).get("product_id") or ""), _qty((l or {}).get("qty_milli"))
            if pid not in allowed or pid not in plain:
                raise PosError(400, "lines", "This item can't be billed from the card. Open the bill.")
            if n:
                out[pid] = out.get(pid, 0) + n
        if not out:
            raise PosError(400, "lines", "Nothing to bill.")
        return [{"product_id": pid, "qty_milli": n} for pid, n in out.items()]

    def _row(self, conn: sqlite3.Connection, business_id: str, ask_id: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM counter_camera_asks WHERE id = ? AND business_id = ?",
                           (ask_id, business_id)).fetchone()
        if row is None:
            raise PosError(404, "ask", "This counter ask is gone.")
        return row

    def price(self, business_id: str, user: str, ask_id: str, lines: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
        """After the questions are answered: the exact total of what the person settled (nothing is billed)."""
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            row = self._row(conn, business_id, ask_id)
            final = self._final_lines(conn, business_id, row, lines)
            at = _parse(row["at"]) or self.clock()
        total = self._price(business_id, user, final)
        if total is None:
            raise PosError(400, "lines", "This bill can't be priced here. Open the bill.")
        with self.store._tx() as conn:
            conn.execute("UPDATE counter_camera_asks SET total_paise = ? WHERE id = ?", (total, ask_id))
            upi = self._upi_candidate(conn, business_id, ask_id, at, total)
        return {"total_paise": total, "lines": final, "upi": upi}

    def answer(self, business_id: str, user: str, ask_id: str, said: str, *,
               lines: Optional[Sequence[Dict[str, Any]]] = None, total_paise: Optional[int] = None, pay: str = "cash",
               upi_event_id: str = "") -> Dict[str, Any]:
        """అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). Yes = one bill (never two, even when two phones say yes); no = nothing billed (the person
        opens the bill); stop = no more asks today (owner / manager)."""
        now = self.clock()
        if said not in ("yes", "no", "stop"):
            raise PosError(400, "said", "Say yes, no or stop.")
        if said in ("no", "stop"):
            with self.store._tx() as conn:
                role = self.store._require(conn, business_id, user, "sell")
                if said == "stop" and role not in BOSSES:
                    raise PosError(403, "permission", "Only the owner or a manager stops the counter camera.")
                self._row(conn, business_id, ask_id)
                conn.execute("UPDATE counter_camera_asks SET status = ?, answer_by = ?, answered_at = ? WHERE id = ?"
                             " AND status IN ('pending', 'answering')",
                             ("no" if said == "no" else "stopped", user, _iso(now), ask_id))
                if said == "stop":
                    conn.execute("INSERT INTO counter_camera_shops (business_id, stopped_day, updated_by, updated_at)"
                                 " VALUES (?, ?, ?, ?) ON CONFLICT(business_id) DO UPDATE SET stopped_day ="
                                 " excluded.stopped_day, updated_by = excluded.updated_by, updated_at ="
                                 " excluded.updated_at", (business_id, self._today(), user, _iso(now)))
                    conn.execute("UPDATE counter_camera_asks SET status = 'stopped' WHERE business_id = ? AND"
                                 " status = 'pending' AND local_date = ?", (business_id, self._today()))
                return {"status": "no" if said == "no" else "stopped", **self._state(conn, business_id)}
        if pay not in ("cash", "upi"):
            raise PosError(400, "pay", "Cash or UPI.")
        # 1. take the ask (one yes wins) and the payment notification, together
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            row = self._row(conn, business_id, ask_id)
            if row["status"] == "billed":
                return {"status": "billed", "invoice": self.store.invoice(business_id, user, row["invoice_id"])}
            if row["open_bill"]:
                raise PosError(409, "open_bill", "This one needs the bill page.")
            final = self._final_lines(conn, business_id, row, lines)
            if lines is None and json.loads(row["asks_json"]):
                raise PosError(409, "questions", "Answer the questions on the card first.")
            taken = conn.execute(
                "UPDATE counter_camera_asks SET status = 'answering', answer_by = ?, answered_at = ? WHERE id = ? AND"
                " (status = 'pending' OR (status = 'answering' AND answered_at < ?))",
                (user, _iso(now), ask_id, _iso(now - ANSWERING_STALE))).rowcount
            if taken != 1:
                raise PosError(409, "already_answered", "Someone already answered this one.",
                               by=row["answer_by"], status=row["status"])
        total = self._price(business_id, user, final)
        try:
            if total is None:
                raise PosError(400, "lines", "This bill can't be priced here. Open the bill.")
            if total_paise is not None and int(total_paise) != total:
                raise PosError(409, "price_changed", "The total changed. Please look again.", total_paise=total)
            if pay == "upi" and upi_event_id:
                with self.store._tx() as conn:
                    at = _parse(row["at"]) or now
                    candidate = self._upi_candidate(conn, business_id, ask_id, at, total)
                    if candidate is None or candidate["event_id"] != upi_event_id:
                        raise PosError(409, "upi_taken", "That payment is already linked to another bill.")
                    conn.execute("INSERT OR IGNORE INTO counter_camera_upi (event_id, ask_id) VALUES (?, ?)",
                                 (upi_event_id, ask_id))
            at = _parse(row["at"]) or now
            took = int((now - at).total_seconds() * 1000)
            invoice = self.store.create_invoice(business_id, user, {
                "client_txn_id": f"counter-{ask_id}", "lines": final,
                "payments": [{"method": pay, "amount_paise": total, "reference": ""}],
                "way": "camera", "took_ms": took if 0 < took <= MAX_BILL_MS else None})
        except Exception:
            with self.store._tx() as conn:
                conn.execute("UPDATE counter_camera_asks SET status = 'pending', answer_by = '', answered_at = ''"
                             " WHERE id = ? AND status = 'answering'", (ask_id,))
                conn.execute("DELETE FROM counter_camera_upi WHERE ask_id = ?", (ask_id,))
            raise
        with self.store._tx() as conn:
            conn.execute("UPDATE counter_camera_asks SET status = 'billed', invoice_id = ?, total_paise = ?,"
                         " upi_event_id = ? WHERE id = ?",
                         (invoice["id"], total, upi_event_id if pay == "upi" else "", ask_id))
        return {"status": "billed", "invoice": invoice}

    def teach(self, business_id: str, user: str, ask_id: str, name: str, said: str, *,
              price_paise: Optional[int] = None, unit: str = "") -> Dict[str, Any]:
        """Board 12: "looks like onion. Remember it at Rs 40 a kilo?" -- yes makes it the shop's item (or puts a
        buy-only item on sale) at that price, or at the price the owner said, and adds it to this ask; no is
        remembered so the same name is never asked again. Owner / manager only."""
        from app.services import bill_goods
        from app.services.pos_bill_photo import norm
        from app.services.pos_store import UNITS

        if said not in ("yes", "no"):
            raise PosError(400, "said", "Say yes or no.")
        now = self.clock()
        key = norm(name)
        with self.store._tx() as conn:
            role = self.store._require(conn, business_id, user, "sell")
            if role not in BOSSES:
                raise PosError(403, "permission", "Only the owner or a manager adds a new item.")
            row = self._row(conn, business_id, ask_id)
            news = json.loads(row["news_json"] or "[]")
            entry = next((n for n in news if norm(n["name"]) == key), None)
            if entry is None:
                raise PosError(404, "new_item", "This new item is not on the card any more.")
            if said == "no":
                conn.execute("INSERT OR REPLACE INTO counter_camera_names (business_id, name_key, said, by_user, at)"
                             " VALUES (?, ?, 'no', ?, ?)", (business_id, key, user, _iso(now)))
                left = [n for n in news if n is not entry]
                conn.execute("UPDATE counter_camera_asks SET news_json = ? WHERE id = ?", (json.dumps(left), ask_id))
                if (not left and not json.loads(row["lines_json"]) and not json.loads(row["asks_json"])
                        and row["status"] == "pending"):
                    # only a new thing was on the card and it is not for sale: nothing is left to ask
                    conn.execute("UPDATE counter_camera_asks SET status = 'done', answer_by = ?, answered_at = ?"
                                 " WHERE id = ?", (user, _iso(now), ask_id))
                return {"said": "no"}
        price = int(price_paise) if price_paise is not None else entry.get("guess_paise")
        if not price or price <= 0:
            raise PosError(400, "price", "Say the selling price.")
        unit = unit or entry.get("unit") or "pcs"
        if unit not in UNITS:
            raise PosError(400, "unit", "Unknown unit.")
        if entry.get("from_buy"):
            data: Dict[str, Any] = {"price_paise": price, "unit": unit}
            if entry.get("code"):
                with self.store._connect() as conn:
                    had = conn.execute("SELECT barcode FROM pos_products WHERE id = ?", (entry["from_buy"],)).fetchone()
                if had is not None and not had["barcode"]:
                    data["barcode"] = entry["code"]
            product = self.store.update_product(business_id, user, entry["from_buy"], data)
        else:
            product = self.store.add_product(business_id, user, {"name": entry["name"], "unit": unit,
                                                                 "price_paise": price, "barcode": entry.get("code") or ""})
        pid = product["id"]
        with self.store._tx() as conn:
            row = self._row(conn, business_id, ask_id)
            news = [n for n in json.loads(row["news_json"] or "[]") if norm(n["name"]) != key]
            conn.execute("INSERT OR REPLACE INTO counter_camera_names (business_id, name_key, said, product_id, by_user,"
                         " at) VALUES (?, ?, 'yes', ?, ?, ?)", (business_id, key, pid, user, _iso(now)))
            lines, questions = json.loads(row["lines_json"]), json.loads(row["asks_json"])
            count = int(entry.get("count") or 0)
            if row["status"] in ("pending", "answering"):
                if count > 0 and not bill_goods.weighed(unit):
                    lines.append({"product_id": pid, "qty_milli": count * 1000})
                else:
                    questions.append({"kind": "count", "product_id": pid, "weigh": bill_goods.weighed(unit)})
            conn.execute("UPDATE counter_camera_asks SET news_json = ?, lines_json = ?, asks_json = ?, total_paise ="
                         " NULL WHERE id = ?", (json.dumps(news), json.dumps(lines[:MAX_LINES]),
                                                json.dumps(questions[:6]), ask_id))
            self.store._audit(conn, business_id, user, "counter_camera.new_item", pid,
                              {"name": entry["name"], "price_paise": price, "unit": unit}, _iso(now))
        return {"said": "yes", "product_id": pid}

    # ---------------------------------------------------------------------------------------------- day close
    @staticmethod
    def day_counts(conn: sqlite3.Connection, business_id: str, local_date: str) -> Dict[str, int]:
        """Day close: "camera: 40 yes, 3 no, 2 nobody answered" (billed by hand counts as nobody)."""
        if not _has(conn, "counter_camera_asks"):
            return {"yes": 0, "no": 0, "none": 0}
        counts = {r["status"]: r["n"] for r in conn.execute(
            "SELECT status, COUNT(*) AS n FROM counter_camera_asks WHERE business_id = ? AND local_date = ?"
            " GROUP BY status", (business_id, local_date))}
        return {"yes": counts.get("billed", 0), "no": counts.get("no", 0) + counts.get("stopped", 0),
                "none": counts.get("expired", 0) + counts.get("by_hand", 0)}


def service(container: Any) -> CounterCamera:
    existing = getattr(container, "counter_camera", None)
    if existing is None:
        from app.services import camera_eyes

        eyes = camera_eyes.service(container)
        existing = CounterCamera(eyes.store, eyes)
        try:
            container.counter_camera = existing
        except Exception:
            pass
    return existing
