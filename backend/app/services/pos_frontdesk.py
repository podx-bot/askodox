"""ASKODOX Front Desk -- ONE order desk for every way a customer orders (owner 2026-11-15).

Counter / receptionist, a table QR, the shop QR, a parcel or a home delivery all become the same thing: a *desk
order* that walks the same lanes, on top of the POS core (never a copy of it):

    placed -> accepted -> preparing -> ready -> (packed) -> served | handed | out_for_delivery -> delivered -> done

* The customer uses their OWN phone (signed in with their OTP number): scan the shop / table QR, read the shop's
  live menu, order by tapping or by voice, give a delivery address with a map pin, follow the order, pay the shop
  directly. ASKODOX never holds the money (owner rule).
* Staff accept an order only after the kitchen confirms every item is available (an unavailable item is sold-out
  for the rest of the day and the customer is told). Accepting opens the real POS order + KOT (``PosRestaurant``)
  so tables, kitchen display, billing and GST are the shop's existing ones: GST appears on a bill only when the
  shop is registered (``PosStore._issue``), the shop's own GST rate per item, never guessed here.
* Nobody answers in a minute -> the owner is told (``escalate_due``); the customer never waits unseen.
* Customer orders sit in ``pos_desk_orders`` (a staging record, items as a snapshot) until staff accept them, so a
  customer never needs a POS permission and a prank order never touches the kitchen.

Money = integer paise, quantities = milli-units (the POS core's rules).
"""
from __future__ import annotations

import hashlib
import json
import logging
import re
import sqlite3
import uuid
from datetime import datetime, timedelta, timezone
from contextlib import closing
from typing import Any, Callable, Dict, Iterable, List, Optional, Sequence

from app.database.columns import add_column, add_columns
from app.services import commerce_chief, courier_track, item_reels, pay_when, pos_bargain, pos_menu_voice, pos_pack_check
from app.services import change_money, item_page, turn_view
from app.services import fair_deal, food_gst, link_orders, online_plans, order_care
from app.services.account_identity import phone_key
from app.services.pos_bills import PosBills
from app.services.pos_desk_requests import PosDeskRequests
from app.services.pos_store import FLOOR, PERMISSIONS, PosError, PosStore, _clean, _id, in_setup
from app.services.shop_changes import bump as shop_changed
from app.services.how_many import how_many

logger = logging.getLogger(__name__)

QR_PREFIX = "ASKODOX-ORDER:"
FEE_SKU = "ASKODOX-DELIVERY"  # the shop's delivery charge, kept as a service item of its own

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS pos_desk_orders (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, source TEXT NOT NULL,"
    " kind TEXT NOT NULL, table_id TEXT, customer_user TEXT NOT NULL DEFAULT '', customer_name TEXT NOT NULL DEFAULT '',"
    " customer_phone TEXT NOT NULL DEFAULT '', address TEXT NOT NULL DEFAULT '', landmark TEXT NOT NULL DEFAULT '',"
    " lat REAL, lng REAL, items_json TEXT NOT NULL, notes TEXT NOT NULL DEFAULT '', stage TEXT NOT NULL,"
    " reason TEXT NOT NULL DEFAULT '', pos_order_id TEXT, invoice_id TEXT, assignee TEXT NOT NULL DEFAULT '',"
    " client_txn_id TEXT NOT NULL, placed_at TEXT NOT NULL, updated_at TEXT NOT NULL, escalated_at TEXT,"
    " UNIQUE (business_id, client_txn_id))",
    "CREATE INDEX IF NOT EXISTS idx_pos_desk_biz ON pos_desk_orders(business_id, stage)",
    "CREATE INDEX IF NOT EXISTS idx_pos_desk_user ON pos_desk_orders(customer_user, placed_at)",
    "CREATE INDEX IF NOT EXISTS idx_pos_desk_stage ON pos_desk_orders(stage, updated_at)",
    "CREATE INDEX IF NOT EXISTS idx_pos_desk_bill ON pos_desk_orders(invoice_id)",  # the order behind a bill (dues, reminders)
    "CREATE TABLE IF NOT EXISTS pos_desk_events (id INTEGER PRIMARY KEY AUTOINCREMENT, order_id TEXT NOT NULL,"
    " business_id TEXT NOT NULL, stage TEXT NOT NULL, actor TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_desk_events ON pos_desk_events(order_id)",
    # Who is told about which step + the shop's auto-confirm switch (owner 2026-11-16). One row per shop.
    # Owner 2026-12-04: each video item's own short reel. Drafts live until the owner's yes (3 hours at most).
    "CREATE TABLE IF NOT EXISTS pos_video_clip_drafts (token TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " clip BLOB NOT NULL, made_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_product_clips (product_id TEXT PRIMARY KEY, business_id TEXT NOT NULL,"
    " clip BLOB NOT NULL, at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_desk_settings (business_id TEXT PRIMARY KEY, routing_json TEXT NOT NULL DEFAULT '{}',"
    " auto_confirm INTEGER NOT NULL DEFAULT 0, updated_at TEXT NOT NULL)",
]

FLOWS: Dict[str, tuple] = {
    "dine_in": ("placed", "accepted", "preparing", "ready", "served", "done"),
    "takeaway": ("placed", "accepted", "preparing", "ready", "packed", "handed", "done"),
    "delivery": ("placed", "accepted", "preparing", "ready", "packed", "out_for_delivery", "delivered", "done"),
}
CLOSED = ("done", "rejected", "cancelled")
# The parts of the shop's live orders page: which stages, and only this kind of order ('' = every kind).
LANES: Dict[str, tuple] = {
    "new": (("placed",), ""),
    "kitchen": (("accepted", "preparing"), ""),
    "ready": (("ready", "packed", "served", "handed"), ""),
    "delivery": (("packed", "out_for_delivery"), "delivery"),
    "done": ((*CLOSED, "delivered"), ""),
    "active": (("placed", "accepting", "accepted", "preparing", "ready", "packed", "served", "handed", "out_for_delivery", "delivered"), ""),
}
STEPS_EVERY = timedelta(seconds=5)
LIST_ALL = -1  # SQLite's "no limit"
ORDERS_MOST = 300  # orders in one answer; `more` says when there are others
SOURCES = ("table_qr", "shop_qr", "counter", "reception", "shop_link",  # shop_link = the public askodox.com/s/<name> page
           "desk_phone",  # desk_phone = ASKODOX Desk: the shop's own phone / tablet at the entrance (owner 2026-12-04)
           "cart")  # cart = one shop's part of the buyer's many-shop cart (buyer_cart.py, owner 2026-12-11)
# Owner 2026-12-11 (marketplace gaps): an open order HOLDS its items, so two buyers can never get the last one.
HOLD_PLACED = timedelta(minutes=30)   # a placed order holds its items this long (then the shop has to look)
HOLD_AWAITING = timedelta(minutes=15)  # an order waiting for its safe (escrow) payment holds only this long
SHOW_LEFT_UNDER = 5000  # buyers see "only N left" when 1..5 are left
ESCALATE_AFTER = timedelta(seconds=60)
# Owner 2026-12-12: after the yes the steps move by themselves -- Preparing at once, Ready at its ready-by time, a
# takeaway / delivery is Packed with it, a table's food is Served a few minutes after Ready, Handed over / Delivered when
# the buyer taps "I got it" (or the shop taps), Done when that is paid. The shop corrects with one tap ("not ready yet").
SERVE_AFTER = timedelta(minutes=10)
COUNTER_GONE_AFTER = timedelta(minutes=15)
AUTO_WINDOW = timedelta(hours=12)  # older open orders are left for the shop (never a burst of old pushes)
NOT_READY_MINUTES = 10
_GOT_IT = {"takeaway": "handed", "dine_in": "served", "delivery": "delivered"}
MAX_OPEN_PER_CUSTOMER = 3

STAGE_TEXT: Dict[str, tuple] = {  # (English, Telugu)
    "placed": ("Order sent. Waiting for the shop to accept.", "ఆర్డర్ పంపాం. షాప్ ఒప్పుకునే వరకు ఆగండి."),
    "accepting": ("Order sent. Waiting for the shop to accept.", "ఆర్డర్ పంపాం. షాప్ ఒప్పుకునే వరకు ఆగండి."),
    # camera demo 2026-12-19: a kirana order told the buyer "the kitchen confirmed" -- every kind of shop, so "the shop"
    "accepted": ("Accepted. The shop has confirmed your items.", "ఒప్పుకున్నారు. షాప్ మీ ఐటమ్స్ సరిచూసింది."),
    "preparing": ("Being prepared.", "తయారవుతోంది."),
    "ready": ("Ready.", "సిద్ధంగా ఉంది."),
    "packed": ("Packed.", "ప్యాక్ చేశారు."),
    "served": ("Served. Enjoy!", "వడ్డించారు. ఆనందించండి!"),
    "handed": ("Handed over. Thank you!", "ఇచ్చారు. ధన్యవాదాలు!"),
    "out_for_delivery": ("On its way to you.", "మీ వైపు వస్తోంది."),
    "delivered": ("Delivered. Thank you, come again!", "డెలివరీ అయింది. ధన్యవాదాలు, మళ్ళీ రండి!"),
    "done": ("Completed. Thank you!", "పూర్తయింది. ధన్యవాదాలు!"),
    "rejected": ("The shop could not take this order.", "షాప్ ఈ ఆర్డర్ తీసుకోలేకపోయింది."),
    "cancelled": ("Cancelled.", "రద్దు చేశారు."),
    # Owner 2026-12-11: a cart order paid through the safe-pay (escrow) partner waits here until the money is held.
    "awaiting_pay": ("Waiting for your payment.", "మీ పేమెంట్ కోసం ఆగింది."),
}
_THANKS = ("served", "handed", "delivered", "done")
KITCHEN_TEMPLATES = ("restaurant", "bakery")  # shop types whose accepted order is cooked (the rest are packed)
ROUTE_EVENTS = ("new", "kitchen", "ready", "delivery")


def _maps_url(lat: Optional[float], lng: Optional[float], address: str) -> str:
    if lat is not None and lng is not None:
        return f"https://www.google.com/maps/search/?api=1&query={lat:.6f},{lng:.6f}"
    if address:
        from urllib.parse import quote

        return "https://www.google.com/maps/search/?api=1&query=" + quote(address)
    return ""


def parse_code(code: str) -> Dict[str, Optional[str]]:
    text = str(code or "").strip()
    if text.upper().startswith(QR_PREFIX):
        text = text[len(QR_PREFIX):]
    parts = [p for p in text.split(":") if p]
    if not parts or not re.fullmatch(r"biz_[A-Za-z0-9]{6,40}", parts[0]):
        raise PosError(400, "code", "This QR is not a shop order QR.")
    table = parts[1] if len(parts) > 1 and re.fullmatch(r"tbl_[A-Za-z0-9]{6,40}", parts[1]) else None
    return {"business_id": parts[0], "table_id": table}



def _rupees(paise: Any) -> str:
    try:
        n = int(paise or 0)
    except (TypeError, ValueError):
        n = 0
    return f"₹{n // 100}" + (f".{n % 100:02d}" if n % 100 else "")

class _SameStage(Exception):
    """advance() to the stage the order is already at."""


# Demo world 2026-12-20: "preparing" / "ready" can be set by the kitchen screen (KOT) a moment before the owner's
# own tap lands ("packed" by the auto steps, 2026-12-29); a second tap on the step the order is already at is a no-op, not an error.
_GOT_IT_OR_DONE = ("preparing", "ready", "packed", "handed", "served", "delivered", "done")


class PosFrontDesk:
    def __init__(self, store: PosStore, restaurant: Any, *,
                 notify: Optional[Callable[[str, str, str, str, str], None]] = None,
                 pay_to: Optional[Callable[[str, int, str, str], List[Dict[str, Any]]]] = None,
                 bills: Optional[PosBills] = None) -> None:
        self.store = store
        self._looked: Dict[str, datetime] = {}  # shop -> when its own steps were last moved by somebody looking
        # One short model call (prompt -> text) for the order desk; None = the word matcher only (set by the route).
        self.writer: Optional[Callable[[str], str]] = None
        self.names_writer: Optional[Callable[[str], str]] = None  # other names of items (`item_names`), longer answers
        # Bills go to the customer's own "My bills" (owner 2026-11-16); the same notify / pay_to unless one is given.
        self.bills = bills
        self.restaurant = restaurant
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.pay_to = pay_to or (lambda owner, amount, note, ref: [])
        if self.bills is None:
            self.bills = PosBills(store, notify=self.notify, pay_to=self.pay_to, clock=self._now)
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            add_columns(conn, item_reels.COLUMNS)
            try:
                add_column(conn, "ALTER TABLE pos_products ADD COLUMN item_no INTEGER")
            except sqlite3.OperationalError:
                pass
            try:  # who the order is assigned to (an app user), next to the typed name
                add_column(conn, "ALTER TABLE pos_desk_orders ADD COLUMN assignee_user TEXT NOT NULL DEFAULT ''")
            except sqlite3.OperationalError:
                pass
            try:  # owner 2026-11-18: the customer says how they will pay -- cash or online ('' = not said)
                add_column(conn, "ALTER TABLE pos_desk_orders ADD COLUMN pay_choice TEXT NOT NULL DEFAULT ''")
            except sqlite3.OperationalError:
                pass
            for column in ("courier", "awb"):  # owner 2026-12-04: sent by courier -> its name + AWB number
                try:
                    add_column(conn, f"ALTER TABLE pos_desk_orders ADD COLUMN {column} TEXT NOT NULL DEFAULT ''")
                except sqlite3.OperationalError:
                    pass
            # Owner 2026-12-11 (marketplace gaps): when it will reach the buyer, when it was handed over, its cart.
            for column, kind in (("promise_by", "TEXT"), ("promise_how", "TEXT NOT NULL DEFAULT ''"),
                                 ("delivered_at", "TEXT"), ("basket_id", "TEXT NOT NULL DEFAULT ''")):
                try:
                    add_column(conn, f"ALTER TABLE pos_desk_orders ADD COLUMN {column} {kind}")
                except sqlite3.OperationalError:
                    pass
            from app.services.shop_order_rules import SCHEMA as RULES_SCHEMA

            conn.execute(RULES_SCHEMA)  # owner 2026-12-01: auto-accept rules said in the chat
            try:  # owner 2026-12-12: the steps after the yes move by themselves unless the owner says no
                add_column(conn, "ALTER TABLE pos_order_rules ADD COLUMN auto_steps INTEGER NOT NULL DEFAULT 1")
            except sqlite3.OperationalError:
                pass
            try:  # owner 2026-12-12: when an automatically-moving order turns Ready (None = the shop says it)
                add_column(conn, "ALTER TABLE pos_desk_orders ADD COLUMN ready_by TEXT")
            except sqlite3.OperationalError:
                pass
            for statement in ("ALTER TABLE pos_desk_orders ADD COLUMN is_test INTEGER NOT NULL DEFAULT 0",  # a new shop's own trial of itself
                              "ALTER TABLE pos_order_rules ADD COLUMN delivery_fee_paise INTEGER NOT NULL DEFAULT 0"):
                try:
                    add_column(conn, statement)
                except sqlite3.OperationalError:
                    pass
            try:  # owner 2026-12-16: the real bill total (GST, offers), so the right money is asked for at the door
                add_column(conn, "ALTER TABLE pos_desk_orders ADD COLUMN bill_paise INTEGER")
            except sqlite3.OperationalError:
                pass

            from app.services import pos_print as _pos_print

            _pos_print.ensure_schema(conn)  # QR print (owner 2026-12-13): a print order IS a desk order
            pay_when.ensure_schema(conn)  # owner 2026-12-22: pay on arrival, or first when the shop says so
            online_plans.ensure_schema(conn)  # owner 2026-12-26: a month plan counts online orders
            item_page.ensure_schema(conn)  # owner 2026-12-31: what a buyer chooses on an item's page, its photos
            fair_deal.ensure_schema(conn)  # owner 2026-12-25: late / broken / bad -> keep it and pay less
            order_care.ensure_schema(conn)  # owner 2026-12-26: a trouble about an order stays open until it is settled
            change_money.ensure_schema(conn)  # owner 2026-12-25: the note the customer gives, the change that comes back
            link_orders.ensure_schema(conn)  # orders from the shop's web link: does the shop know the number
        # QR print engine (pos_print.PosPrint): set by the route layer; None = print orders are refused.
        self.printer: Any = None
        # Owner-UPI payment requests (pos_payment_alerts), set by the route layer: a pay-first order asks its exact amount.
        self.collect: Any = None
        self.requests = PosDeskRequests(self)  # table service requests (water / gravy / onions / bill)
        self._ratings = None
        _ = self.ratings  # ratings / reviews / welcome tables made now, never inside a read

    # ------------------------------------------------------------------ helpers
    def _now(self) -> datetime:
        return self.store.clock()

    def _today(self) -> str:
        return self.store._local(self._now())

    def _floor(self, conn: sqlite3.Connection, business_id: str, user: str, *, delivery_ok: bool = False,
               pages: Sequence[str] = ()) -> str:
        """Anyone on the floor (waiter / kitchen / cashier / manager / owner) to whom the owner gave the desk may work it. A delivery
        person only sees and moves the delivery orders assigned to them (delivery_ok); so does a colleague without the desk who was
        given such an order: his role is said as "delivery". ``pages`` = a tick of one of these is enough too."""
        self.store._business_row(conn, business_id)
        role = self.store.role_of(conn, business_id, user)
        if role is None:
            raise PosError(404, "business", "Business not found.")
        if role != "delivery" and self.store.works_desk(conn, business_id, user, role):
            return role
        if delivery_ok and (role == "delivery" or self._carries(conn, business_id, user)):
            return "delivery"
        if not PERMISSIONS[role] & FLOOR:
            raise PosError(403, "permission", f"Your role ({role}) cannot work the order desk.", role=role)
        if role == "delivery":
            raise PosError(403, "permission", "A delivery person can only take the delivery orders assigned to them.", role=role)
        if not set(pages) & set(self.store._member_tools(conn, business_id, user, role) or ()):
            raise PosError(403, "permission", "The shop owner has not given you this. Ask the owner to tick it in Staff.", role=role)
        return role

    def _carries(self, conn: sqlite3.Connection, business_id: str, user: str) -> bool:
        """The shop gave him a delivery today: he sees that one, whatever his role."""
        return conn.execute("SELECT 1 FROM pos_desk_orders WHERE business_id = ? AND kind = 'delivery' AND assignee_user = ? AND"
                            " updated_at >= ? LIMIT 1", (business_id, user, (self._now() - timedelta(days=1)).isoformat())).fetchone() is not None

    # ------------------------------------------------------------------ who is told (owner 2026-11-16)
    def _people(self, conn: sqlite3.Connection, business_id: str) -> List[Dict[str, Any]]:
        """The owner + every active member with an app account: the people an order can be assigned / routed to."""
        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        people = [{"id": owner["owner_user_id"], "role": "owner", "label": "Owner"}] if owner else []
        if people:
            people[0]["accepts_orders"] = True
        for r in conn.execute("SELECT role, app_user_id, label, phone_key, accepts_orders FROM pos_members WHERE"
                              " business_id = ? AND active = 1 AND paused = 0 AND role != 'owner'"
                              " AND app_user_id IS NOT NULL AND app_user_id != ''", (business_id,)):
            people.append({"id": r["app_user_id"], "role": r["role"], "last4": str(r["phone_key"])[-4:],
                           "label": r["label"] or f"••{str(r['phone_key'])[-4:]}",
                           "accepts_orders": bool(r["accepts_orders"])})
        return people

    def _may_accept(self, conn: sqlite3.Connection, business_id: str, user: str) -> None:
        """Owner 2026-11-17: an order is accepted (or turned down) only by the owner, or by a person the owner allowed
        ('accepts orders', not paused). Never by the server on its own."""
        if any(p["id"] == user and p.get("accepts_orders") for p in self._people(conn, business_id)):
            return
        raise PosError(403, "accept", "Only the owner, or a person the owner allowed, can accept orders here.")

    @property
    def ratings(self) -> Any:
        """Ratings / reviews / welcome on the same store (created once)."""
        if getattr(self, "_ratings", None) is None:
            from app.services.pos_ratings import PosRatings

            self._ratings = PosRatings(self.store, clock=self._now)
        return self._ratings

    def _routing(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        row = conn.execute("SELECT routing_json, auto_confirm FROM pos_desk_settings WHERE business_id = ?", (business_id,)).fetchone()
        try:
            routing = json.loads(row["routing_json"]) if row else {}
        except ValueError:
            routing = {}
        # auto-confirm is gone (owner 2026-11-17: a person always accepts); the key stays False for old apps
        return {"routing": {k: [str(x) for x in routing.get(k, []) if x] for k in ROUTE_EVENTS},
                "auto_confirm": False}

    def _targets(self, conn: sqlite3.Connection, business_id: str, event: str) -> List[str]:
        """Who hears about [event]: the people the owner chose; otherwise by role -- new order: owner / manager / cashier,
        kitchen: owner / kitchen, ready: owner / waiter / cashier, delivery: owner / delivery. Never everyone."""
        people = self._people(conn, business_id)
        valid = {p["id"] for p in people if event != "new" or p.get("accepts_orders")}  # a new order rings only accepters
        chosen = [u for u in self._routing(conn, business_id)["routing"].get(event, []) if u in valid]
        if chosen:
            return list(dict.fromkeys(chosen))
        if event == "new":  # the people who may accept it
            return list(dict.fromkeys(p["id"] for p in people if p.get("accepts_orders")))
        return self._targets_default(conn, business_id, event)

    def people(self, business_id: str, user: str) -> Dict[str, Any]:
        """Who an order can be assigned to (the floor staff see it; a delivery person does not)."""
        with self.store._connect() as conn:
            self._floor(conn, business_id, user)
            return {"people": [{**p, "you": p["id"] == user} for p in self._people(conn, business_id)]}

    def desk_settings(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "settings")
            out = self._routing(conn, business_id)
            out["people"] = [{**p, "you": p["id"] == user} for p in self._people(conn, business_id)]
            out["defaults"] = {e: self._targets_default(conn, business_id, e) for e in ROUTE_EVENTS}
            return out

    def _targets_default(self, conn: sqlite3.Connection, business_id: str, event: str) -> List[str]:
        if event == "new":
            return [p["id"] for p in self._people(conn, business_id) if p.get("accepts_orders")]
        roles = {"new": ("owner", "manager", "cashier"), "kitchen": ("owner", "kitchen", "manager"),
                 "ready": ("owner", "waiter", "cashier"), "delivery": ("owner", "delivery")}[event]
        return list(dict.fromkeys(p["id"] for p in self._people(conn, business_id)  # nobody whom the desk would then refuse
                                  if p["role"] in roles and self._works(conn, business_id, p["id"], p["role"])))

    def _works(self, conn: sqlite3.Connection, business_id: str, user: str, role: str) -> bool:
        return role in ("owner", "delivery") or self.store.works_desk(conn, business_id, user, role)

    def set_desk_settings(self, business_id: str, user: str, routing: Optional[Dict[str, Any]],
                          auto_confirm: Optional[bool]) -> Dict[str, Any]:
        """Owner only. routing {event: [user ids]} (empty list = the role defaults); auto_confirm on/off."""
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            valid = {p["id"] for p in self._people(conn, business_id)}
            current = self._routing(conn, business_id)
            merged = dict(current["routing"])
            for event, ids in (routing or {}).items():
                if event not in ROUTE_EVENTS:
                    raise PosError(400, "routing", f"Unknown step {event}.")
                if not isinstance(ids, list) or any(str(i) not in valid for i in ids):
                    raise PosError(400, "routing", "Choose people who are on this shop's staff.")
                merged[event] = [str(i) for i in ids][:10]
            auto = False  # auto-confirm removed (owner 2026-11-17)
            conn.execute("INSERT INTO pos_desk_settings (business_id, routing_json, auto_confirm, updated_at) VALUES (?, ?, ?, ?)"
                         " ON CONFLICT(business_id) DO UPDATE SET routing_json = excluded.routing_json,"
                         " auto_confirm = excluded.auto_confirm, updated_at = excluded.updated_at",
                         (business_id, json.dumps(merged), 1 if auto else 0, self._now().isoformat()))
        return self.desk_settings(business_id, user)

    def _staff_users(self, conn: sqlite3.Connection, business_id: str) -> List[str]:
        """The owner + every active member who can work the floor (and has an app account)."""
        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        users = [owner["owner_user_id"]] if owner else []
        for r in conn.execute("SELECT role, app_user_id FROM pos_members WHERE business_id = ? AND active = 1 AND"
                              " app_user_id IS NOT NULL AND app_user_id != ''", (business_id,)):
            if self._works(conn, business_id, r["app_user_id"], r["role"]):
                users.append(r["app_user_id"])
        return list(dict.fromkeys(users))

    def _event(self, conn: sqlite3.Connection, order_id: str, business_id: str, stage: str, actor: str, note: str = "") -> None:
        conn.execute("INSERT INTO pos_desk_events (order_id, business_id, stage, actor, note, at) VALUES (?, ?, ?, ?, ?, ?)",
                     (order_id, business_id, stage, actor, _clean(note, 160), self._now().isoformat()))
        shop_changed(business_id)  # open orders / kitchen pages reload now (the wake waits ~150 ms for this commit)

    def _push(self, users: List[str], title: str, body: str, route: str, key: str, speak: bool = False) -> None:
        """speak=True: the phone also SAYS it (new order, a table asking for water) -- owner 2026-11-17."""
        if route.startswith("/desk/"):
            shop_changed(route[len("/desk/"):].split("/")[0])  # a table request, cash choice, late alert: pages reload too
        for u in dict.fromkeys(users):
            try:
                if speak:
                    try:
                        self.notify(u, title, body, route, f"{key}:{u}",
                                    speak={"type": "say", "title": title, "text": f"{title}. {body}"[:300],
                                           "route": route})  # a tap opens that order
                        continue
                    except TypeError:
                        pass  # an older notify without speech: a normal notification
                self.notify(u, title, body, route, f"{key}:{u}")
            except Exception:
                pass  # a push problem never fails an order

    # ------------------------------------------------------------------ menu
    def _held(self, conn: sqlite3.Connection, business_id: str, exclude: str = "") -> Dict[str, int]:
        """What open, not-yet-billed orders hold (product -> qty_milli). Billing takes the stock itself, so a billed
        order holds nothing more; a placed order holds 30 minutes, one waiting for its safe payment 15 minutes; an
        accepted one holds until it is billed or closed."""
        now = self._now()
        held: Dict[str, int] = {}
        for r in conn.execute("SELECT id, stage, placed_at, items_json FROM pos_desk_orders WHERE business_id = ? AND"
                              " invoice_id IS NULL AND stage NOT IN ('done', 'rejected', 'cancelled')", (business_id,)):
            if r["id"] == exclude:
                continue
            try:
                age = now - datetime.fromisoformat(r["placed_at"])
            except (TypeError, ValueError):
                continue
            if (r["stage"] == "placed" and age > HOLD_PLACED) or (r["stage"] == "awaiting_pay" and age > HOLD_AWAITING):
                continue
            try:
                lines = json.loads(r["items_json"] or "[]")
            except (TypeError, ValueError):
                continue
            for line in lines:
                if line.get("status") == "unavailable":
                    continue
                pid = line.get("product_id")
                if pid:
                    held[pid] = held.get(pid, 0) + int(line.get("qty_milli") or 0)
        return held

    def _left_map(self, conn: sqlite3.Connection, business_id: str, exclude: str = "") -> Dict[str, int]:
        """Tracked items only: stock - held (may be below 0 when the counter sold more than the book says)."""
        stock = self.store._stock_map(conn, business_id)
        held = self._held(conn, business_id, exclude)
        return {r["id"]: stock.get(r["id"], 0) - held.get(r["id"], 0) for r in conn.execute(
            "SELECT id FROM pos_products WHERE business_id = ? AND track_stock = 1", (business_id,))}

    def _menu(self, conn: sqlite3.Connection, business_id: str, *, everything: bool = False,
              hold: bool = True, print_items: Optional[bool] = None) -> List[Dict[str, Any]]:
        """``print_items`` False hides the shop's print-rate items (QR print, owner 2026-12-13): a buyer never orders
        "B&W print A4" from a menu, only through the print page. Default = shown only on the owner's ``everything``."""
        today = self._today()
        from app.services.pos_print import rate_product_ids
        from app.services.pos_quick_bill import AMOUNT_ONLY

        hidden = set() if (everything if print_items is None else print_items) else rate_product_ids(conn, business_id)
        stock = self.store._stock_map(conn, business_id)
        left_map = self._left_map(conn, business_id) if hold else {}
        PosBills.number_items(conn, business_id)  # every item has its menu number (billing by number)
        out = []
        photos: set = set()
        sold: Dict[str, int] = {}
        try:  # the customer's menu shows the item photos FIRST too (owner 2026-11-26), so "has a photo" is for everyone
            photos = {r[0] for r in conn.execute("SELECT product_id FROM pos_product_photos WHERE business_id = ?",
                                                 (business_id,))}
        except Exception:
            photos = set()
        if not everything:
            hidden = hidden | {r[0] for r in conn.execute("SELECT id FROM pos_products WHERE business_id = ? AND sku LIKE ?", (business_id, FEE_SKU + "%"))}
        # the priced answers of an item page ("+ egg") are lines of a bill, never things on a menu
        hidden = set(hidden) | {r[0] for r in conn.execute("SELECT id FROM pos_products WHERE business_id = ? AND sku LIKE ?", (business_id, item_page.ADD_SKU + "%"))}
        try:
            clips = {r[0] for r in conn.execute("SELECT product_id FROM pos_product_clips WHERE business_id = ?",
                                                (business_id,))}
        except Exception:
            clips = set()
        turns = turn_view.live_in(conn, business_id)  # items one can turn with a finger (owner 2026-12-31)
        if everything:  # the owner's menu pages show how many sold today (owner 2026-11-18)
            try:
                for r in conn.execute(
                        "SELECT l.product_id AS pid, SUM(l.qty_milli) AS q FROM pos_invoice_lines l JOIN pos_invoices i"
                        " ON i.id = l.invoice_id WHERE i.business_id = ? AND i.local_date = ? AND i.status != 'cancelled'"
                        " AND i.doc_kind = 'invoice' GROUP BY l.product_id", (business_id, today)):
                    if r["pid"]:
                        sold[r["pid"]] = int((r["q"] or 0) // 1000)
            except Exception:
                pass
        for r in conn.execute("SELECT * FROM pos_products WHERE business_id = ? AND active = 1 ORDER BY item_no, name", (business_id,)):
            if r["id"] in hidden or AMOUNT_ONLY.match(r["name"]):
                continue  # AMOUNT_ONLY = "55, cash" with no item: never a thing on a menu
            buy_only = bool(r["buy_only"]) if "buy_only" in r.keys() else False
            if buy_only and not everything:
                continue  # bought, not sold as it is (owner 2026-11-26): never on a customer's menu
            only_on = r["only_on"] if "only_on" in r.keys() else None
            if only_on and only_on != today and not everything:
                continue  # a "today only" item of another day
            sold_out = ("sold_out_on" in r.keys() and r["sold_out_on"] == today)
            left = left_map.get(r["id"], stock.get(r["id"], 0)) if r["track_stock"] else None
            tracked_out = bool(r["track_stock"]) and (left if left is not None else 0) <= 0
            item = {"id": r["id"], "name": r["name"], "name_te": r["name_te"] or "", "price_paise": r["price_paise"],
                    "unit": r["unit"], "today_only": bool(only_on) and only_on == today,
                    "available": not sold_out and not tracked_out, "rate_bp": r["rate_bp"],
                    "price_includes_tax": bool(r["price_includes_tax"]),
                    "item_no": r["item_no"] if "item_no" in r.keys() else None,
                    "menu_group": (r["menu_group"] if "menu_group" in r.keys() else "") or "",
                    "food_type": (r["food_type"] if "food_type" in r.keys() else "") or "",
                    "has_photo": r["id"] in photos,
                    # In the photo's address: a new photo is asked for at once, an old one stays kept on the phone.
                    "photo_at": (r["photo_at"] if "photo_at" in r.keys() and r["id"] in photos else None) or "",
                    "has_clip": r["id"] in clips, "turn": turns.get(r["id"], ""),
                    "ask_price": bool(r["ask_price"]) if "ask_price" in r.keys() else False}
            try:  # the shop's own offer on this item (shown to the customer; applied when the order is billed)
                item["offer"] = json.loads(r["offer"]) if "offer" in r.keys() and r["offer"] else None
            except (TypeError, ValueError):
                item["offer"] = None
            if left is not None and 0 < left <= SHOW_LEFT_UNDER and not everything:
                item["only_left"] = round(left / 1000, 3)  # "only 2 left" (never the exact stock otherwise)
            if everything:
                item["stock_left"] = round(left / 1000, 3) if left is not None else None
                item["buy_only"] = buy_only
                item["today_only_flag"] = bool(only_on)
                item["sold_out"] = sold_out
                item["sold_today"] = sold.get(r["id"], 0)
            out.append(item)
        return out

    def menu_admin(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            role = self.store._require(conn, business_id, user, "view")
            if role == "delivery" or not PERMISSIONS[role] & FLOOR:
                raise PosError(403, "permission", f"Your role ({role}) cannot work the order desk.", role=role)
            items = self._menu(conn, business_id, everything=True)
        # the shop's own staff: other names of each item ride along for the phone's matcher (design item-other-names)
        return {"items": self._named(business_id, items), "today": self._today()}

    def _named(self, business_id: str, menu: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
        """Adds ``aliases`` (taught here) / ``maybe`` (AI, other shops) to the rows, in place (owner 2026-12-20,
        "2 ఛాయ్" = Tea). Only for matching and staff screens: never in a buyer-facing payload."""
        try:
            from app.services import item_names

            item_names.service(self.store, self.names_writer or self.writer).attach(business_id, menu)
        except Exception:  # noqa: BLE001 -- the own names still match
            logger.exception("item names attach failed")
        return menu

    def parse_menu(self, business_id: str, user: str, text: str, phrase: Any = None) -> Dict[str, Any]:
        """Spoken / typed menu -> a PREVIEW (nothing is saved). The owner reviews, then calls import_menu."""
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            existing = {pos_menu_voice.normalize(r["name"]): r["price_paise"] for r in conn.execute(
                "SELECT name, price_paise FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))}
            default_unit = self.store.default_unit(conn, business)
        # Owner 2026-11-19 (bulk upload): rows pasted from Excel / Sheets / CSV are read as a table first.
        from app.services import pos_menu_table

        items = pos_menu_table.parse(text, default_unit) or pos_menu_voice.parse_menu(text, default_unit)
        if not items:  # names without rates: the model splits them (nothing invented, rates asked on the preview)
            items = pos_menu_voice.parse_menu_words(text, phrase, default_unit)
        self._own_units(business, items, default_unit)
        for item in items:
            key = pos_menu_voice.normalize(item["name"])
            item["exists"] = key in existing
            item["old_price_paise"] = existing.get(key)
            if not item.get("price_paise") and existing.get(key):
                item["price_paise"] = existing[key]  # the shop's own rate for an item it already has
        self._suggest_rates(business_id, items)
        return {"items": items, "gst": business["registration_type"] != "unregistered"}

    def _own_units(self, business: Any, items: List[Dict[str, Any]], default_unit: str) -> None:
        """An item nobody named a unit for takes its OWN unit from the shop's ready list (eggs in a chicken shop are
        counted, not weighed)."""
        with self.store._connect() as conn:
            for item in items:
                if item.get("unit") in (None, "", default_unit):
                    item["unit"] = self.store.default_unit(conn, business, str(item.get("name") or ""))

    def _suggest_rates(self, business_id: str, items: List[Dict[str, Any]]) -> None:
        """An item with no rate gets `suggested_price_paise` = ASKODOX's ESTIMATE from the SAME item name in at least
        three other shops, rounded (``rate_estimate``: never one shop's own rate, never worded as other shops' rate);
        a guess the owner says yes / no to, never saved by itself, no shop named."""
        wanted = {pos_menu_voice.normalize(i["name"]): i for i in items if not i.get("price_paise")}
        if not wanted:
            return
        try:
            with self.store._connect() as conn:
                rows = conn.execute("SELECT name, price_paise, business_id FROM pos_products WHERE active = 1 AND "
                                    "price_paise > 0 AND business_id != ?", (business_id,)).fetchall()
        except Exception:
            return
        rates: Dict[str, Dict[str, int]] = {}
        for r in rows:
            key = pos_menu_voice.normalize(r["name"])
            if key in wanted:
                rates.setdefault(key, {})[r["business_id"]] = int(r["price_paise"])
        from app.services import rate_estimate

        for key, by_shop in rates.items():
            guess = rate_estimate.estimate(by_shop.values())
            if guess:
                wanted[key]["suggested_price_paise"] = guess

    def parse_menu_photo(self, business_id: str, user: str, images: List[Any], image_service: Any,
                         goods: bool = False) -> Dict[str, Any]:
        """Menu photo(s) -> a PREVIEW (nothing saved): every item with the price printed on the photo, marked when it
        already exists (old price shown) or when the photo had no clear price (the owner types it)."""
        from app.services import pos_menu_photo

        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            existing = {pos_menu_voice.normalize(r["name"]): r["price_paise"] for r in conn.execute(
                "SELECT name, price_paise FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))}
            default_unit = self.store.default_unit(conn, business)
        out = pos_menu_photo.read_menu(image_service, images, default_unit, goods=goods)
        self._own_units(business, out.get("items") or [], default_unit)
        return self._preview(business_id, business, existing, out)

    def parse_shelf_photo(self, business_id: str, user: str, images: List[Any], image_service: Any) -> Dict[str, Any]:
        """Owner 2026-11-24: a photo of a shelf / counter -> every pack on it as a PREVIEW (nothing saved), each with its
        own cut-out photo, brand, pack and the MRP when printed; what ASKODOX already knows fills the rest."""
        from app.services import pos_menu_photo

        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            existing = {pos_menu_voice.normalize(r["name"]): r["price_paise"] for r in conn.execute(
                "SELECT name, price_paise FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))}
        return self._preview(business_id, business, existing, pos_menu_photo.read_shelf(image_service, images))

    def parse_menu_video(self, business_id: str, user: str, data: Any, mime: str, image_service: Any,
                         transcribe: Any = None) -> Dict[str, Any]:
        """Owner 2026-12-04: ONE shop video -> every product in it as a PREVIEW (nothing saved): name, brand, variant,
        condition, the price shown / said for it (else empty), its own photo from the video; plus what the video says
        about the shop (name, phone, area, offers) as hints."""
        from app.services import pos_menu_video

        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            existing = {pos_menu_voice.normalize(r["name"]): r["price_paise"] for r in conn.execute(
                "SELECT name, price_paise FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))}
        out = pos_menu_video.read_video(image_service, data, mime, transcribe)
        if out.get("items"):
            self._clip_drafts(business_id, data, mime, out["items"])
        preview = self._preview(business_id, business, existing, out)
        preview.update(shop=out.get("shop") or {}, seconds=out.get("seconds", 0), hints=out.get("hints") or [])
        return preview

    def _clip_drafts(self, business_id: str, data: Any, mime: str, items: List[Dict[str, Any]]) -> None:
        """Each item's own short reel from the video, kept as a DRAFT (token on the item) until the owner saves it;
        drafts older than 3 hours go. A clip that cannot be cut is simply left out."""
        from app.services import pos_menu_video, volume

        if not volume.room_for(self.store.db_path, 60 * volume.MB):
            return  # no room on the disk: the items are read all the same, only without their reels
        try:
            clips = pos_menu_video.cut_clips(data, mime, [i.get("at_second") for i in items])
            # The files first, then the rows: forty reels inside one save held every shop's save up (full audit 2026-12-28).
            tokens = [uuid.uuid4().hex if clip else "" for clip in clips]
            kept = {token: item_reels.keep(self.store.db_path, clip) for token, clip in zip(tokens, clips) if token}
        except Exception:
            return
        now = self._now()
        with self.store._tx() as conn:
            item_reels.forget_drafts(conn, (now - timedelta(hours=3)).isoformat())
            for token, name in kept.items():
                conn.execute("INSERT INTO pos_video_clip_drafts (token, business_id, clip, file, made_at) VALUES (?, ?, x'', ?, ?)",
                             (token, business_id, name, now.isoformat()))
        for item, token in zip(items, tokens):
            if token:
                item["clip"] = token

    def clip_draft_row(self, business_id: str, user: str, token: str) -> sqlite3.Row:
        """The owner plays an item's reel in the preview before saving. With a user, that user must manage items; the
        in-app player passes none (the random 3-hour draft token is the key)."""
        with self.store._connect() as conn:
            if user:
                self.store._require(conn, business_id, user, "products")
            row = conn.execute("SELECT * FROM pos_video_clip_drafts WHERE token = ? AND business_id = ?",
                               (str(token)[:40], business_id)).fetchone()
        if row is None:
            raise PosError(404, "clip", "This reel is not here any more. Read the video again.")
        return row

    def clip_draft(self, business_id: str, user: str, token: str) -> bytes:
        return item_reels.read(self.store.db_path, self.clip_draft_row(business_id, user, token))

    def product_clip(self, business_id: str, product_id: str) -> bytes:
        return item_reels.read(self.store.db_path, self.product_clip_row(business_id, product_id))

    def product_clip_row(self, business_id: str, product_id: str) -> sqlite3.Row:
        """An item's saved reel (public like its photo: a <video> carries no sign-in)."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT c.* FROM pos_product_clips c JOIN pos_products p ON p.id = c.product_id"
                               " WHERE c.product_id = ? AND c.business_id = ? AND p.active = 1",
                               (str(product_id)[:80], business_id)).fetchone()
        if row is None:
            raise PosError(404, "clip", "No reel for this item.")
        return row

    def _preview(self, business_id: str, business: Any, existing: Dict[str, int], out: Dict[str, Any]) -> Dict[str, Any]:
        from app.services.product_master import ProductMaster

        try:  # brand / pack / MRP / pack photo from what shops on ASKODOX already keep (barcoded packs only)
            items = ProductMaster(self.store.db_path).enrich(out["items"], business_id=business_id)
        except Exception:
            items = out["items"]
        for item in items:
            key = pos_menu_voice.normalize(item["name"])
            item["exists"] = key in existing
            item["old_price_paise"] = existing.get(key)
        return {"items": items, "read": out["read"], "gst": business["registration_type"] != "unregistered"}

    def import_menu(self, business_id: str, user: str, items: List[Dict[str, Any]], rate_bp: int = 0) -> Dict[str, Any]:
        if not items or len(items) > 200:
            raise PosError(400, "items", "Add 1-200 items.")
        created = updated = 0
        today = self._today()
        from app.services.pos_menu_sort import printed_number

        for raw in items:
            name = _clean(raw.get("name"), 80)
            if not name:
                continue
            # "117) Fish Biryani" (read from a photo) -> name "Fish Biryani", item number 117 (owner 2026-11-18).
            name, printed = printed_number(name)
            price = int(raw.get("price_paise") or 0)
            # Owner 2026-12-04: an item the video showed with no price (a stove "CALL NOW") is kept as "ask the
            # price" -- buyers see it and ask; it is never billed at Rs 0.
            ask = price <= 0 and bool(raw.get("ask_price"))
            unit = str(raw.get("unit") or "plate")
            with self.store._connect() as conn:
                found = conn.execute("SELECT id FROM pos_products WHERE business_id = ? AND lower(name) = lower(?)",
                                     (business_id, name)).fetchone()
            if found:
                product_id = found["id"]
                change: Dict[str, Any] = {"active": True}
                if not ask:  # an item that already has a price keeps it when the video showed none
                    change["price_paise"] = price
                self.store.update_product(business_id, user, product_id, change)
                updated += 1
            else:
                made = self.store.add_product(business_id, user, {"name": name, "unit": unit, "price_paise": price,
                                                                  "ask_price": ask, "rate_bp": int(rate_bp or 0),
                                                                  "price_includes_tax": True})
                product_id = made["id"]
                created += 1
            group = _clean(raw.get("menu_group"), 40)
            food = str(raw.get("food_type") or "")
            self._import_details(business_id, product_id, raw)
            if raw.get("clip"):
                with self.store._tx() as conn:
                    draft = conn.execute("SELECT clip, file FROM pos_video_clip_drafts WHERE token = ? AND business_id = ?",
                                         (str(raw["clip"])[:40], business_id)).fetchone()
                    if draft is not None:
                        item_reels.let_go(conn, [r[0] for r in conn.execute("SELECT file FROM pos_product_clips WHERE product_id = ?", (product_id,))])
                        conn.execute("INSERT OR REPLACE INTO pos_product_clips (product_id, business_id, clip, file, at)"
                                     " VALUES (?, ?, ?, ?, ?)", (product_id, business_id, draft["clip"], draft["file"], today))
                        conn.execute("DELETE FROM pos_video_clip_drafts WHERE token = ?", (str(raw["clip"])[:40],))
            with self.store._tx() as conn:
                conn.execute("UPDATE pos_products SET only_on = ?, sold_out_on = NULL WHERE id = ? AND business_id = ?",
                             (today if raw.get("today_only") else None, product_id, business_id))
                if group:
                    conn.execute("UPDATE pos_products SET menu_group = ? WHERE id = ?", (group, product_id))
                if food in ("veg", "nonveg", "egg"):
                    conn.execute("UPDATE pos_products SET food_type = ? WHERE id = ?", (food, product_id))
                if printed and not conn.execute("SELECT 1 FROM pos_products WHERE business_id = ? AND item_no = ?"
                                                " AND id != ?", (business_id, printed, product_id)).fetchone():
                    conn.execute("UPDATE pos_products SET item_no = ? WHERE id = ?", (printed, product_id))
        return {"created": created, "updated": updated}

    def _import_details(self, business_id: str, product_id: str, raw: Dict[str, Any]) -> None:
        """What a photo / ASKODOX knew of an imported item: barcode, brand / pack / MRP (item details) and a pack photo
        -- each only where the item has none yet (the owner's own entries are never overwritten)."""
        import base64

        from app.services.product_master import ProductMaster, clean_barcode

        barcode = clean_barcode(raw.get("barcode"))
        details = {k: str(raw.get(k) or "").strip()[:limit] for k, limit in
                   (("brand", 40), ("pack", 40), ("code", 20), ("about", 200))  # video: code + what was said of it
                   if str(raw.get(k) or "").strip()}
        options = [str(o).strip()[:30] for o in (raw.get("options") or []) if str(o).strip()][:12]
        if options:  # one design in many colours / sizes = ONE item with its choices (owner 2026-12-04)
            details["options"] = ", ".join(options)[:160]
        mrp = raw.get("mrp_paise")
        if isinstance(mrp, int) and mrp > 0:
            details["mrp"] = f"{mrp / 100:g}"
        image, mime = None, None
        if raw.get("photo_b64"):
            try:
                image = base64.b64decode(str(raw["photo_b64"]), validate=False)
                mime = "image/jpeg" if image[:3] == b"\xff\xd8\xff" else ("image/png" if image[:8] == b"\x89PNG\r\n\x1a\n" else None)
            except Exception:
                image = None
        elif raw.get("photo"):
            try:
                found = ProductMaster(self.store.db_path).photo(str(raw["photo"]))
                if found:
                    image, mime = found
            except Exception:
                image = None
        if not (barcode or details or (image and mime)):
            return
        now = self._now().isoformat()
        with self.store._tx() as conn:
            row = conn.execute("SELECT barcode, attributes FROM pos_products WHERE id = ? AND business_id = ?",
                               (product_id, business_id)).fetchone()
            if row is None:
                return
            if barcode and not row["barcode"] and not conn.execute(
                    "SELECT 1 FROM pos_products WHERE business_id = ? AND barcode = ? AND id != ?",
                    (business_id, barcode, product_id)).fetchone():
                conn.execute("UPDATE pos_products SET barcode = ? WHERE id = ?", (barcode, product_id))
            if details:
                try:
                    have = json.loads(row["attributes"] or "{}") or {}
                except ValueError:
                    have = {}
                merged = {**details, **{k: v for k, v in have.items() if v not in (None, "")}}
                conn.execute("UPDATE pos_products SET attributes = ? WHERE id = ?",
                             (json.dumps(merged, ensure_ascii=False), product_id))
            if image and mime and len(image) <= 300_000 and not conn.execute(
                    "SELECT 1 FROM pos_product_photos WHERE product_id = ?", (product_id,)).fetchone():
                conn.execute("INSERT INTO pos_product_photos (business_id, product_id, image, mime, updated_at)"
                             " VALUES (?, ?, ?, ?, ?)", (business_id, product_id, sqlite3.Binary(image), mime, now))
                conn.execute("UPDATE pos_products SET photo_at = ? WHERE id = ?", (now, product_id))

    def set_availability(self, business_id: str, user: str, product_id: str, available: bool) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self._floor(conn, business_id, user, pages=("items", "stock"))
            if conn.execute("SELECT 1 FROM pos_products WHERE id = ? AND business_id = ?", (product_id, business_id)).fetchone() is None:
                raise PosError(404, "product", "Item not found.")
            conn.execute("UPDATE pos_products SET sold_out_on = ? WHERE id = ?", (None if available else self._today(), product_id))
            self.store._audit(conn, business_id, user, "menu.availability", product_id, {"available": available},
                              self._now().isoformat())
            return {"id": product_id, "available": bool(available)}

    def set_today_only(self, business_id: str, user: str, product_id: str, today_only: bool) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            conn.execute("UPDATE pos_products SET only_on = ? WHERE id = ? AND business_id = ?",
                         (self._today() if today_only else None, product_id, business_id))
            return {"id": product_id, "today_only": bool(today_only)}

    # ------------------------------------------------------------------ QR + resolve
    def qr_codes(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "tables")
            name = self.store._business_row(conn, business_id)["name"]
            tables = [{"id": t["id"], "name": t["name"], "area": t["area"], "code": f"{QR_PREFIX}{business_id}:{t['id']}"}
                      for t in conn.execute("SELECT id, name, area FROM pos_tables WHERE business_id = ? AND active = 1"
                                            " ORDER BY area, name", (business_id,))]
        return {"shop": f"{QR_PREFIX}{business_id}", "name": name, "tables": tables}

    _GENERIC = {"the", "and", "shop", "store", "stores", "hotel", "restaurant", "mess", "centre", "center", "mart", "tiffins"}

    @staticmethod
    def _words(text: str) -> set:
        return {w for w in re.findall(r"[\w]+", str(text or "").lower(), flags=re.UNICODE) if len(w) >= 3}

    def find_shops(self, text: str, limit: int = 2) -> List[Dict[str, Any]]:
        """Shops on ASKODOX whose own NAME the person said (data match, no categories): open, with a menu.
        A multi-word name needs at least two of its words in the message (one generic word like 'shop' never counts)."""
        from app.services.name_sound import same, sound, sounds

        said = sounds(text)  # any script: "మురళి మనోహర్" sounds like "Murali Manohar"
        if not said:
            return []
        generic = {sound(g) for g in self._GENERIC}
        found: List[Dict[str, Any]] = []
        with self.store._connect() as conn:
            for r in conn.execute("SELECT id, name, status FROM pos_businesses WHERE " + order_care.SHOWN):
                if ((r["status"] if "status" in r.keys() else "open") or "open") != "open":
                    continue
                words = list(dict.fromkeys(sounds(r["name"])))
                matched = [w for w in words if any(same(w, x) for x in said)]
                real = [w for w in matched if w not in generic]
                hit = len(matched)
                if not real or hit < min(2, len(words)):
                    continue
                items = conn.execute("SELECT COUNT(*) AS n FROM pos_products WHERE business_id = ? AND active = 1",
                                     (r["id"],)).fetchone()["n"]
                if items:
                    found.append({"id": r["id"], "name": r["name"], "code": f"{QR_PREFIX}{r['id']}", "score": hit})
        found.sort(key=lambda x: -x["score"])
        return found[:limit]

    def search_shops(self, text: str, limit: int = 8) -> List[Dict[str, Any]]:
        """Shops with a menu whose NAME contains what the person typed (any part, any case). For the "find a shop" box
        next to the QR scanner: a customer cannot type a long order code."""
        q = re.sub(r"\s+", " ", str(text or "")).strip().lower()
        if len(q) < 2:
            return []
        found: List[Dict[str, Any]] = []
        with self.store._connect() as conn:
            rows = conn.execute("SELECT id, name, address, status FROM pos_businesses WHERE lower(name) LIKE ? AND " + order_care.SHOWN + " LIMIT 60",
                                (f"%{q}%",)).fetchall()
            if not rows:  # typed in Telugu / Hindi / ... or spelled differently: compare how the words sound
                from app.services.name_sound import same, sounds

                typed = sounds(q)
                if typed:
                    rows = [r for r in conn.execute("SELECT id, name, address, status FROM pos_businesses WHERE " + order_care.SHOWN)
                            if all(any(same(n, t) or same(t, n) or n.startswith(t) for n in sounds(r["name"])) for t in typed)][:60]
            for r in rows:
                status = ((r["status"] if "status" in r.keys() else "open") or "open")
                if status == "closed":
                    continue
                items = conn.execute("SELECT COUNT(*) AS n FROM pos_products WHERE business_id = ? AND active = 1",
                                     (r["id"],)).fetchone()["n"]
                if items:
                    found.append({"id": r["id"], "name": r["name"], "address": r["address"], "open": status == "open",
                                  "code": f"{QR_PREFIX}{r['id']}", "items": items})
        found.sort(key=lambda s: (not s["open"], not s["name"].lower().startswith(q), s["name"].lower()))
        if len(found) < limit:  # owner test 2026-12-12: "testmilk" (an item) found no shop -- show the shops selling it
            have = {s["id"] for s in found}
            found += [s for s in self._shops_selling(q, limit) if s["id"] not in have]
        return found[:limit]

    def _shops_selling(self, q: str, limit: int) -> List[Dict[str, Any]]:
        """Open shops whose menu has an item matching what was typed, spaces ignored ("testmilk" = "Test Milk").
        Each carries the matching item names so the person sees why the shop is listed."""
        squash = re.sub(r"\s+", "", q.lower())
        if len(squash) < 3:
            return []
        out: Dict[str, Dict[str, Any]] = {}
        with self.store._connect() as conn:
            rows = conn.execute(
                "SELECT p.business_id AS bid, p.name AS item, b.name AS name, b.address AS address, b.status AS status"
                " FROM pos_products p JOIN pos_businesses b ON b.id = p.business_id WHERE p.active = 1 AND"
                " p.business_id NOT IN (SELECT business_id FROM care_hidden) AND p.id NOT IN (SELECT product_id FROM pos_print_rates) AND (replace(lower(p.name), ' ', '') LIKE ? OR replace(lower(p.name_te), ' ', '') LIKE ?) LIMIT 200",
                (f"%{squash}%", f"%{squash}%")).fetchall()
            for r in rows:
                status = (r["status"] or "open")
                if status == "closed":
                    continue
                row = out.setdefault(r["bid"], {"id": r["bid"], "name": r["name"], "address": r["address"],
                                                "open": status == "open", "code": f"{QR_PREFIX}{r['bid']}",
                                                "items": 0, "matched": []})
                row["items"] += 1
                if len(row["matched"]) < 3:
                    row["matched"].append(r["item"])
        shops = sorted(out.values(), key=lambda s: (not s["open"], -s["items"], s["name"].lower()))
        return shops[:limit]

    def receivers(self, business_id: str, user: str, phone: str = "") -> Dict[str, Any]:
        """Who this shop delivered to before + its customer list, newest first: one tap fills the delivery (owner
        2026-12-16). Only who makes bills: it is old customers' numbers, addresses and pins, and a waiter or the kitchen has no
        use for them (full audit 2026-12-28). ``phone`` = the digits typed so far."""
        digits = re.sub(r"\D", "", str(phone or ""))[-10:]
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "sell")
            rows: Dict[str, Dict[str, Any]] = {}

            def add(number: Any, name: Any, address: Any, landmark: Any = "", lat: Any = None, lng: Any = None) -> None:
                key = phone_key(str(number or ""))[-10:]
                if len(key) != 10 or (digits and not key.startswith(digits)):
                    return
                row = rows.setdefault(key, {"phone": key, "name": "", "address": "", "landmark": "", "lat": None, "lng": None})
                row["name"] = row["name"] or str(name or "")
                if not row["address"] and row["lat"] is None and (address or lat is not None):
                    row.update(address=str(address or ""), landmark=str(landmark or ""), lat=lat, lng=lng)

            # While a number is typed, every order and customer is looked through: behind the newest 500 / 1,000 a known customer "was
            # not there" and the address was asked again (full audit 2026-12-28).
            orders, people = (LIST_ALL, LIST_ALL) if digits else (500, 1000)
            for r in conn.execute("SELECT customer_phone, customer_name, address, landmark, lat, lng FROM pos_desk_orders"
                                  " WHERE business_id = ? AND customer_phone != '' AND kind = 'delivery' ORDER BY placed_at"
                                  " DESC LIMIT ?", (business_id, orders)):
                add(r["customer_phone"], r["customer_name"], r["address"], r["landmark"], *self._pin(r["lat"], r["lng"]))
            for r in conn.execute("SELECT phone, name, address FROM pos_customers WHERE business_id = ? ORDER BY updated_at"
                                  " DESC LIMIT ?", (business_id, people)):
                add(r["phone"], r["name"], r["address"])
            pin = self.shop_pins([business_id]).get(business_id)
        out = list(rows.values())[:20]
        for row in out:
            row["km"] = round(self._km(pin, (row["lat"], row["lng"])), 1) if pin and row["lat"] is not None else None
        return {"receivers": out, "shop_pin": {"lat": pin[0], "lng": pin[1]} if pin else None}

    def shop_pins(self, ids: List[str]) -> Dict[str, tuple]:
        """Map pins the owners set in their shop profile (shop_follows.shop_profiles: lat / lng). {} when none."""
        if not ids:
            return {}
        pins: Dict[str, tuple] = {}
        try:
            with self.store._connect() as conn:
                marks = ",".join("?" for _ in ids)
                for r in conn.execute(f"SELECT business_id, data FROM shop_profiles WHERE business_id IN ({marks})", ids):
                    try:
                        data = json.loads(r["data"] or "{}")
                        lat, lng = float(data.get("lat")), float(data.get("lng"))
                    except (TypeError, ValueError):
                        continue
                    if -90 <= lat <= 90 and -180 <= lng <= 180 and (lat, lng) != (0.0, 0.0):
                        pins[r["business_id"]] = (lat, lng)
        except sqlite3.OperationalError:
            return {}
        return pins

    # Owner 2026-11-19: questions about a named ASKODOX shop are answered from the shop's OWN data (its profile +
    # menu), never guessed. Words that ask about a shop (en / te / hi / typed Telugu).
    _ASKS = {
        "hours": ("timing", "timings", "time", "open", "close", "hours", "టైమింగ్", "సమయం", "తెరిచి", "తెరుస్తారు",
                  "समय", "kab", "eppudu", "ఎప్పుడు", "తెరుస్త", "మూస"),
        "address": ("address", "where", "location", "అడ్రస్", "ఎక్కడ", "చిరునామా", "पता", "kahan", "ekkada", "landmark"),
        "delivery": ("delivery", "deliver", "home delivery", "డెలివరీ", "ఇంటికి", "डिलीवरी", "parcel", "పార్సెల్"),
        "offers": ("offer", "offers", "discount", "ఆఫర్", "డిస్కౌంట్", "छूट"),
        "contact": ("phone", "number", "contact", "whatsapp", "నంబర్", "ఫోన్", "నెంబర్", "नंबर"),
        "price": ("price", "cost", "rate", "how much", "ధర", "ఎంత", "రేటు", "कीमत", "kitna", "entha"),
    }

    def shop_answer(self, business_id: str, text: str, te: bool) -> str:
        """A short answer about the shop from its own profile / menu for what the person asked, or '' when the words
        ask nothing about the shop (or the shop never filled that detail -- then it says so, never invents)."""
        words = " " + str(text or "").lower() + " "
        asked = [k for k, cues in self._ASKS.items() if any(c in words for c in cues)]
        if not asked:
            return self._shop_qa(business_id, text, te)
        profile: Dict[str, Any] = {}
        name = ""
        try:
            with self.store._connect() as conn:
                b = conn.execute("SELECT name, address FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
                name = b["name"] if b else ""
                if b and b["address"]:
                    profile["address"] = b["address"]
                try:
                    row = conn.execute("SELECT data FROM shop_profiles WHERE business_id = ?", (business_id,)).fetchone()
                    if row:
                        profile.update({k: v for k, v in json.loads(row["data"] or "{}").items() if str(v or "").strip()})
                except sqlite3.OperationalError:
                    pass
                menu = self._menu(conn, business_id) if "price" in asked else []
        except Exception:
            return ""
        lines: List[str] = []
        missing = "{} ఈ వివరం ఇంకా ASKODOX లో పెట్టలేదు." if te else "{} has not added this detail on ASKODOX yet."
        for k in asked:
            if k == "hours":
                v = profile.get("hours")
                lines.append((f"⏰ టైమింగ్స్: {v}" if te else f"⏰ Hours: {v}") if v else missing.format(name))
            elif k == "address":
                v = ", ".join(x for x in (profile.get("address"), profile.get("landmark")) if x)
                lines.append((f"📍 అడ్రస్: {v}" if te else f"📍 Address: {v}") if v else missing.format(name))
            elif k == "delivery":
                v = profile.get("delivery")
                lines.append((f"🛵 డెలివరీ: {v}" if te else f"🛵 Delivery: {v}") if v else missing.format(name))
            elif k == "offers":
                v = profile.get("offers")
                lines.append((f"🏷 ఆఫర్లు: {v}" if te else f"🏷 Offers: {v}") if v else
                             (f"{name} లో ఇప్పుడు ఆఫర్లు లేవు." if te else f"{name} has no offers listed now."))
            elif k == "contact":
                v = profile.get("whatsapp")
                lines.append((f"📞 WhatsApp: {v}" if te else f"📞 WhatsApp: {v}") if v else missing.format(name))
            elif k == "price":
                said = self._words(text) - self._GENERIC
                hits = [m for m in menu if m["available"] and said & (self._words(m["name"]) | self._words(m.get("name_te") or ""))]
                for m in hits[:4]:
                    p = int(m["price_paise"])
                    lines.append(f"• {m['name']}: ₹{p // 100}" if p % 100 == 0 else f"• {m['name']}: ₹{p / 100:.2f}")
        return "\n".join(dict.fromkeys(lines)) or self._shop_qa(business_id, text, te)

    def _shop_qa(self, business_id: str, text: str, te: bool) -> str:
        """Business Kit (owner 2026-11-24): a question this kind of business is usually asked, or the customer's own,
        answered from the OWNER's answer. Not answered yet -> said so, and the owner is told (once a day per question)
        to answer it once for everyone. Never a guess."""
        from app.services import business_kit
        from app.services.shop_follows import ShopFollows

        try:
            qa = ShopFollows(self.store.db_path)
            known = qa.known_answers(business_id)
            hit = business_kit.match_question(text, known)
            if hit and hit["answer"]:
                return f"💬 {hit['answer']}"
            if hit is None:
                if not business_kit.looks_like_question(text):
                    return ""
                with self.store._connect() as conn:
                    menu = self._menu(conn, business_id, everything=True, print_items=False)
                heard = pos_menu_voice.assist(text, menu, te=te, cart=[], last_items=[]) if menu else {}
                if heard.get("add") or heard.get("suggest") or heard.get("options"):
                    return ""  # it names an item (any script): the menu card answers that
                norm = " ".join(business_kit.tokens(text))
                hit = {"key": "c:" + hashlib.sha1(norm.encode("utf-8")).hexdigest()[:12],
                       "question": " ".join(str(text).split()), "source": "customer"}
            with self.store._connect() as conn:
                row = conn.execute("SELECT name, owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            if row is None:
                return ""
            if qa.asked(business_id, hit["key"], hit["question"], hit["source"]):
                self.notify(row["owner_user_id"], "కస్టమర్ ప్రశ్న / A customer asked", hit["question"][:120],
                            f"/me/business/{business_id}/profile?qa=1",
                            f"shopqa:{business_id}:{hit['key']}:{datetime.now(timezone.utc).date().isoformat()}")
            return (f"{row['name']} ఈ వివరం ఇంకా ASKODOX లో పెట్టలేదు. షాప్‌కి చెప్పాం." if te
                    else f"{row['name']} has not added this on ASKODOX yet. We have told the shop.")
        except Exception:
            return ""

    def tell_owner_question(self, business_id: str, question: str) -> bool:
        """A customer's question nobody here can answer: the owner hears it (once a day for the same one) and answers it for everyone."""
        from app.services import business_kit
        from app.services.shop_follows import ShopFollows

        norm = " ".join(business_kit.tokens(question))
        if not norm:
            return False
        try:
            with self.store._connect() as conn:
                owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["owner_user_id"]
            key = "c:" + hashlib.sha1(norm.encode("utf-8")).hexdigest()[:12]
            if ShopFollows(self.store.db_path).asked(business_id, key, question, "customer"):
                self.notify(owner, "కస్టమర్ ప్రశ్న / A customer asked", question[:120], f"/me/business/{business_id}/profile?qa=1",
                            f"shopqa:{business_id}:{key}:{datetime.now(timezone.utc).date().isoformat()}")
            return True
        except Exception:
            return False

    @staticmethod
    def _km(a: tuple, b: tuple) -> float:
        import math

        la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
        h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
        return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(h)))

    def nearest_first(self, shops: List[Dict[str, Any]], near: Optional[tuple]) -> List[Dict[str, Any]]:
        """Owner 2026-11-19: the nearest ASKODOX shops first. Shops with a map pin are ordered by distance (and carry
        ``distance_km``); shops without a pin keep their order after them. No location -> unchanged."""
        if not near or not shops:
            return shops
        pins = self.shop_pins([s["id"] for s in shops])
        pinned = []
        for s in shops:
            if s["id"] in pins:
                s["distance_km"] = round(self._km(near, pins[s["id"]]), 1)
                pinned.append(s)
        pinned.sort(key=lambda s: s["distance_km"])
        return pinned + [s for s in shops if s["id"] not in pins]

    def shopping(self, text: str, limit: int = 12, near: Optional[tuple] = None) -> List[Dict[str, Any]]:
        """ASKODOX Shopping (owner 2026-11-18): ONLY businesses on ASKODOX -- shops whose NAME matches, then shops whose
        MENU has it (with those items + prices). Nothing typed = the open shops with a menu (newest first). Data match only.
        With [near] (the person's place) the nearest pinned shops come first (owner 2026-11-19)."""
        return self.nearest_first(self._shopping(text, limit if not near else max(limit, 40)), near)[:limit]

    def _shopping(self, text: str, limit: int = 12) -> List[Dict[str, Any]]:
        q = re.sub(r"\s+", " ", str(text or "")).strip()
        if len(q) < 2:
            out: List[Dict[str, Any]] = []
            with self.store._connect() as conn:
                for r in conn.execute("SELECT id, name, address, status FROM pos_businesses WHERE " + order_care.SHOWN + " ORDER BY created_at DESC LIMIT 200"):
                    status = ((r["status"] if "status" in r.keys() else "open") or "open")
                    if status != "open":
                        continue
                    n = conn.execute("SELECT COUNT(*) AS n FROM pos_products WHERE business_id = ? AND active = 1",
                                     (r["id"],)).fetchone()["n"]
                    if n:
                        out.append({"id": r["id"], "name": r["name"], "address": r["address"], "open": True,
                                    "code": f"{QR_PREFIX}{r['id']}", "items": [], "item_count": n, "why": "shop"})
                    if len(out) >= limit:
                        break
            return out
        seen: Dict[str, Dict[str, Any]] = {}
        for s in self.search_shops(q, limit):
            seen[s["id"]] = {"id": s["id"], "name": s["name"], "address": s.get("address") or "", "open": s["open"],
                             "code": s["code"], "items": [], "item_count": s.get("items"), "why": "name"}
        for s in self.find_items(q, limit):
            row = seen.setdefault(s["id"], {"id": s["id"], "name": s["name"], "address": "", "open": True,
                                            "code": s["code"], "items": [], "item_count": None, "why": "menu"})
            row["items"] = s["items"]
        return list(seen.values())[:limit]

    def chat_card(self, business_id: str, user: str, text: str = "", te: bool = True, limit: int = 8) -> Dict[str, Any]:
        """The shop's menu as a card INSIDE the chat (owner 2026-11-16): the items to tap, the ways to get it, the
        person's last order ("again"), and -- when their own words already name items ("2 biryani 1 tea") or ask for
        the usual -- that order PREPARED for one confirm tap. Nothing is placed here."""
        data = self.resolve(f"{QR_PREFIX}{business_id}", user)
        menu = data["menu"]
        prepared: List[Dict[str, Any]] = []
        named = self._named(business_id, [dict(m) for m in menu]) if text else menu  # copies: matching only
        if text and data["open"]:
            heard = pos_menu_voice.assist(text, named, te=te, cart=[], last_items=data["last_items"])
            prepared = [{"product_id": a["product_id"], "qty": a.get("qty", 1)} for a in heard.get("add") or []]
        wanted = {p["product_id"] for p in prepared}
        # Owner 2026-11-19: asked for "biryani" -> the card shows the biryani items, not the whole menu (one link opens
        # the rest). Matched on the item's own words; a match on most of the menu (e.g. the shop's name) is no focus.
        said = set(re.findall(r"[^\W\d_]{3,}", (text or "").lower()))
        focus = [m["id"] for m in named
                 if m["id"] in wanted or said & set(re.findall(
                     r"[^\W\d_]{3,}", f"{m['name']} {m.get('name_te') or ''} {' '.join(m.get('aliases') or [])}".lower()))]
        if len(focus) * 10 > len(menu) * 6 and not wanted:
            focus = []
        limit = max(limit, min(len(focus), 12))
        ordered = sorted(menu, key=lambda m: (m["id"] not in wanted, m["id"] not in focus, not m["available"], m.get("item_no") or 0))
        return {"business_id": business_id, "name": data["business"]["name"], "code": f"{QR_PREFIX}{business_id}",
                "open": data["open"], "message": data["message"], "modes": data["modes"],
                "items": [{"id": m["id"], "name": m["name"], "name_te": m["name_te"], "price_paise": m["price_paise"],
                           "available": m["available"], "item_no": m.get("item_no"), "menu_group": m.get("menu_group", ""),
                           "food_type": m.get("food_type", ""), "rating": m.get("rating"), "offer": m.get("offer")}
                          for m in ordered[:limit]],
                "rating": data["business"].get("rating"), "welcome": data.get("welcome"),
                "more": max(0, len(menu) - limit), "last_items": data["last_items"], "prepared": prepared,
                "focus": focus[:12]}

    @staticmethod
    def in_place(address: str, place: str) -> bool:
        """True when the shop's own address names the place the person asked about, in any script ("విజయవాడ" =
        "Vijayawada"); no place asked -> True. A shop with no address is not assumed to be there."""
        from app.services.name_sound import latin, same, sounds

        def forms(text: str) -> set:  # "Vuyyuru" / "Uyyuru": a leading v before a vowel is often dropped
            words = re.findall(r"[a-z]+", latin(text).lower())
            words += [w[1:] for w in words if len(w) > 3 and w[0] == "v" and w[1] in "aeiou"]
            return {f for w in words if len(w) >= 3 for f in sounds(w)}

        wanted = forms(place)
        if not wanted:
            return True
        have = forms(address)
        return any(same(w, h) or same(h, w) for w in wanted for h in have)

    def find_items(self, text: str, limit: int = 3, place: str = "", but: str = "") -> List[Dict[str, Any]]:
        """Shops on ASKODOX (open) whose MENU has what the person asked for -- matched on the item's own words
        ("biryani" finds "Chicken Dum Biryani"), never on a category list. Only items on sale today. Each shop carries
        its matching items with the menu prices; best match first (owner 2026-11-16: our shops are shown first).
        ``place`` = the town / area the person named ("biryani in Hyderabad"): only shops whose address is there
        (production probe 2026-11-26: a Vuyyuru shop was offered for Vijayawada and Hyderabad).
        ``but`` = the person who asks: nobody is sent to buy in their OWN shop (owner 2026-12-30)."""
        said = self._words(text) - self._GENERIC - self._words(place)
        if not said:
            return []
        found: List[Dict[str, Any]] = []
        with self.store._connect() as conn:
            for b in conn.execute("SELECT id, name, status, address, owner_user_id FROM pos_businesses WHERE " + order_care.SHOWN):
                if ((b["status"] if "status" in b.keys() else "open") or "open") != "open":
                    continue
                if but and b["owner_user_id"] == but:
                    continue
                if place and not self.in_place(b["address"] or "", place):
                    continue
                hits = []
                for item in self._menu(conn, b["id"]):
                    if not item["available"]:
                        continue
                    score = len((self._words(item["name"]) | self._words(item.get("name_te") or "")) & said)
                    # A whole sentence sharing ONE word with an item ("washing machine for a family" -> "Family Pack") is
                    # not a match: a long message (7+ content words) needs two shared words, a short ask ("biryani") one.
                    if score >= (2 if len(said) >= 7 else 1):
                        hits.append((score, item))
                if not hits:
                    continue
                hits.sort(key=lambda h: (-h[0], h[1]["price_paise"]))
                found.append({"id": b["id"], "name": b["name"], "code": f"{QR_PREFIX}{b['id']}",
                              "score": sum(h[0] for h in hits[:3]),
                              "items": [{"name": h[1]["name"], "price_paise": h[1]["price_paise"], "unit": h[1]["unit"]}
                                        for h in hits[:3]]})
        found.sort(key=lambda x: -x["score"])
        return found[:limit]

    def resolve(self, code: str, user: str) -> Dict[str, Any]:
        ref = parse_code(code)
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (ref["business_id"],)).fetchone()
            if row is None:
                raise PosError(404, "code", "This shop is not on ASKODOX any more.")
            status = (row["status"] if "status" in row.keys() else "open") or "open"
            if in_setup(row) and row["owner_user_id"] == user:  # their own shop, before it opens: they try it as a customer
                status = "open"
            table = None
            if ref["table_id"]:
                t = conn.execute("SELECT id, name FROM pos_tables WHERE id = ? AND business_id = ? AND active = 1",
                                 (ref["table_id"], row["id"])).fetchone()
                table = dict(t) if t else None
            menu = self._menu(conn, row["id"]) if status == "open" else []
            item_page.dress(menu, conn, row["id"])
            brings = self._brings(conn, row["id"], self._now()) if status == "open" else {}
            last = self._last_items(conn, row["id"], user)
            ratings = self.ratings
            items_rated = ratings.item_ratings(conn, row["id"])
            for m in menu:
                if m["id"] in items_rated:
                    m["rating"] = items_rated[m["id"]]
            shop_rating = ratings.summary(conn, row["id"])
            welcome = ratings.welcome(conn, row["id"], user)
            try_on = self._try_on_kind(conn, row)
            link = self._link(conn, row["id"])
        modes = (["dine_in"] if table else []) + ["takeaway", "delivery"]
        return {"business": {"id": row["id"], "name": row["name"], "address": row["address"], "phone": row["phone"],
                             "status": status, "gst": row["registration_type"] != "unregistered", "rating": shop_rating, "link": link},
                "try_on": try_on, "welcome": welcome,
                "table": table, "modes": modes, "menu": menu, "open": status == "open", "last_items": last, "brings": brings,
                "message": "" if status == "open" else "ఈ షాప్ ఇప్పుడు తెరిచి లేదు (This shop is closed right now)."}

    @staticmethod
    def _link(conn: sqlite3.Connection, business_id: str) -> str:
        """The shop's own public page, for a buyer who sends an item to a friend ("" = it has none)."""
        from app.services.shop_links import PUBLIC_BASE

        try:
            row = conn.execute("SELECT slug FROM shop_links WHERE business_id = ? AND enabled = 1", (business_id,)).fetchone()
        except sqlite3.OperationalError:
            return ""
        return PUBLIC_BASE + row["slug"] if row else ""

    def _brings(self, conn: sqlite3.Connection, business_id: str, now: datetime) -> Dict[str, Any]:
        """The boxes of an item's page: when it comes and what the bringing costs. What is not known is left out."""
        from app.services import delivery_promise

        out: Dict[str, Any] = {}
        try:
            for kind in ("delivery", "takeaway"):
                got = delivery_promise.promise(conn, business_id, kind, now)
                if got.get("by"):
                    # A trip whose length nobody knows yet is an "about"; a closed shop tells the hour it reaches them.
                    minutes = round((datetime.fromisoformat(got["by"]) - now).total_seconds() / 60)
                    out[kind] = {"minutes": minutes if minutes <= 120 else None, "how": got["how"], **{
                        k: v for k, v in delivery_promise.describe(got["by"], got["how"], now).items() if k in ("te", "en")}}
                else:
                    out[kind] = {"minutes": None, "how": got.get("how") or ""}
            out["fee_paise"] = int(self._rules(conn, business_id)["delivery_fee_paise"] or 0)
        except Exception:
            logging.getLogger(__name__).exception("desk: item page boxes failed for %s", business_id)
        return out

    @staticmethod
    def _try_on_kind(conn: sqlite3.Connection, row: Any) -> str:
        """Owner 2026-11-26: "Try it" on a shop's own items. The shop's Business Kit decides whether (and how) its
        items can be shown: "on_me" (worn / held), "in_home" (a thing in the customer's room), or "" (not offered).
        A shop that holds both kinds gets "on_me"; any failure reads as "not offered", never a guess."""
        try:
            kinds = list(PosStore._kit(conn, row["id"], (row["template"] if "template" in row.keys() else "") or "").get("try_on") or [])
        except Exception:
            return ""
        if "on_me" in kinds:
            return "on_me"
        if "in_home" in kinds:
            return "in_home"
        return ""

    def _last_items(self, conn: sqlite3.Connection, business_id: str, user: str) -> List[Dict[str, Any]]:
        row = conn.execute("SELECT items_json FROM pos_desk_orders WHERE business_id = ? AND customer_user = ? AND stage NOT IN"
                           " ('rejected', 'cancelled') ORDER BY placed_at DESC LIMIT 1", (business_id, user)).fetchone()
        if row is None:
            return []
        return [{"product_id": i["product_id"], "name": i["name"], "qty": round(i["qty_milli"] / 1000, 3)}
                for i in json.loads(row["items_json"]) if not i.get("fee") and not i.get("extra_of")]

    def assist(self, code: str, user: str, text: str, cart: Optional[List[Dict[str, Any]]] = None,
               te: bool = True) -> Dict[str, Any]:
        """The receptionist for a customer who scanned the QR: one sentence in, a reply + cart changes out."""
        return self._assist(parse_code(code)["business_id"], user, text, cart, te)

    def assist_counter(self, business_id: str, user: str, text: str, cart: Optional[List[Dict[str, Any]]] = None,
                       te: bool = True) -> Dict[str, Any]:
        """The same receptionist for staff taking a walk-in's order at the counter."""
        with self.store._connect() as conn:
            self._floor(conn, business_id, user)
        return self._assist(business_id, "", text, cart, te)

    def _assist(self, business_id: str, user: str, text: str, cart: Optional[List[Dict[str, Any]]], te: bool) -> Dict[str, Any]:
        with self.store._connect() as conn:
            menu = self._menu(conn, business_id)
            last = self._last_items(conn, business_id, user) if user else []
            popular = {r["product_id"]: r["n"] for r in conn.execute(
                "SELECT product_id, COUNT(*) AS n FROM pos_order_items WHERE business_id = ? GROUP BY product_id", (business_id,))}
        # Owner 2026-12-18 (desk said "tea is usually Rs 20-30" while the shop sells it at Rs 10): the AI reads the
        # customer's meaning against THIS menu and the reply's prices come from the menu only (`pos_menu_ai`). The word
        # matcher answers when no model does, and keeps "same as last time" / "for 4 people" (it knows the history).
        self._named(business_id, menu)
        heard = pos_menu_voice.assist(text, menu, te=te, cart=cart or [], last_items=last, popular=popular)
        if heard.get("intent") in ("repeat", "suggest", "name"):
            return heard
        from app.services import pos_menu_ai

        read = pos_menu_ai.assist(text, menu, te=te, cart=cart or [], writer=self.writer)
        return read if read is not None else heard

    # ------------------------------------------------------------------ placing
    def _items_from(self, conn: sqlite3.Connection, business_id: str, raw_items: List[Dict[str, Any]],
                    user: str = "", check_left: bool = False, staff: bool = False) -> List[Dict[str, Any]]:
        """``staff`` (owner 2026-12-17, "the process stopped right there"): an order the shop's own staff makes at the
        counter is never stopped by the buyer's menu rules -- the item is in their hand, so "finished for today", a
        print-rate item and a big parcel (catering, 100 chapatis) all go; an ask-the-price item takes the counter's price."""
        if not raw_items or len(raw_items) > 60:
            raise PosError(400, "items", "Choose 1-60 items.")
        menu = {m["id"]: m for m in self._menu(conn, business_id, hold=check_left, everything=staff)}
        most = 10_000_000 if staff else 50_000
        merged: Dict[str, Dict[str, Any]] = {}
        extras: Dict[str, List[Dict[str, Any]]] = {}
        asks = item_page.of_shop(conn, business_id) if any(raw.get("choices") for raw in raw_items) else {}
        for raw in raw_items:
            pid = str(raw.get("product_id") or "")
            item = menu.get(pid)
            if item is None:
                raise PosError(400, "items", "An item is not on the menu today.")
            if not item["available"] and not staff:
                raise PosError(409, "unavailable", f"{item['name']} is finished for today.", product_id=pid)
            price_paise = item["price_paise"]
            if item.get("ask_price"):  # owner 2026-12-04: no fixed price -> the buyer asks the shop first
                said = raw.get("price_paise") if staff else None
                if isinstance(said, (int, float)) and not isinstance(said, bool) and 0 < said <= 100_000_000:
                    price_paise = int(said)  # the counter said the price
                elif not (staff and int(price_paise or 0) > 0):
                    raise PosError(409, "ask_price", f"{item['name']}: ధర షాప్‌ని అడగండి (ask the shop for the price).",
                                   product_id=pid)
            try:
                qty = int(round(float(raw.get("qty") or 1) * 1000))
            except (TypeError, ValueError):
                raise PosError(400, "qty", "Quantity must be a number.")
            if not 1 <= qty <= most:
                if staff:
                    raise PosError(400, "qty", "Quantity must be between 1 and 10000.")
                raise PosError(400, "qty", "Quantity must be between 1 and 50.")
            chosen = item_page.pick(asks.get(pid) or [], raw.get("choices"), item["name"])
            said = item_page.words(chosen)
            note = "; ".join(x for x in (said, _clean(raw.get("note"), 120)) if x)[:240]
            mark = "~" + ",".join(o["key"] for o in chosen) if chosen else ""
            deal = _clean(raw.get("deal_id"), 40)
            if deal:  # owner 2026-12-05: a price agreed with the shop (pos_bargain.py) for this buyer + item
                price = pos_bargain.deal_price(conn, business_id, user, pid, deal, qty, self._now().isoformat())
                key = f"{pid}#{deal}{mark}"
                merged[key] = {"product_id": pid, "name": item["name"], "qty_milli": qty, "note": note,
                               "price_paise": price, "deal_id": deal}
            else:
                key = pid + mark
                line = merged.setdefault(key, {"product_id": pid, "name": item["name"], "qty_milli": 0, "note": "",
                                               "price_paise": price_paise})
                line["qty_milli"] += qty
                if note:
                    line["note"] = note
            if chosen:
                merged[key]["said"] = said
                extras[key] = item_page.lines(self.store, conn, business_id, pid, item["unit"], merged[key]["qty_milli"], chosen,
                                              self._now().isoformat())
        if check_left:  # owner 2026-12-11: a buyer never orders more than is left -> "only N left, take N?"
            left = self._left_map(conn, business_id)
            want: Dict[str, int] = {}
            for line in merged.values():
                want[line["product_id"]] = want.get(line["product_id"], 0) + line["qty_milli"]
            for pid, qty in want.items():
                if pid in left and qty > left[pid]:
                    have = max(0, left[pid])
                    name = menu[pid]["name"]
                    raise PosError(409, "short", f"{name}: {have / 1000:g} మాత్రమే ఉంది (only {have / 1000:g} left).", product_id=pid, left_milli=have, name=name)
        return [x for key, line in merged.items() for x in (line, *extras.get(key, []))]

    @commerce_chief.noting
    def place(self, user: str, code: Optional[str], payload: Dict[str, Any], *, business_id: Optional[str] = None,
              source: Optional[str] = None, awaiting_pay: bool = False, basket_id: str = "") -> Dict[str, Any]:
        """A customer (code = the QR text) or a staff member for a walk-in (business_id + source counter / reception).

        awaiting_pay (owner 2026-12-11): a cart order paid through the safe-pay partner -- saved but hidden from the
        shop (no push, no automatic decision) until the money is held (``release_awaiting``); it lapses in 15 minutes."""
        txn = _clean(payload.get("client_txn_id"), 64)
        if len(txn) < 8:
            raise PosError(400, "client_txn_id", "client_txn_id (8-64 characters) is required.")
        table_id: Optional[str] = None
        staff_made = business_id is not None
        if code:
            ref = parse_code(code)
            business_id, table_id = ref["business_id"], ref["table_id"]
        if not business_id:
            raise PosError(400, "code", "Scan the shop's QR first.")
        print_block = payload.get("print") if isinstance(payload.get("print"), dict) else None
        if print_block is not None:  # QR print (owner 2026-12-13): a takeaway order of print-rate lines + files
            if self.printer is None:
                raise PosError(404, "print", "This shop does not take print orders.")
            payload = {**payload, "kind": "takeaway"}
            table_id = None
        kind = str(payload.get("kind") or ("dine_in" if table_id else "takeaway"))
        if kind not in FLOWS:
            raise PosError(400, "kind", "kind must be dine_in, takeaway or delivery.")
        src = source or ("table_qr" if table_id else "shop_qr")
        if src not in SOURCES:
            raise PosError(400, "source", "Unknown source.")
        with self.store._tx() as conn:
            business = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            if business is None:
                raise PosError(404, "code", "This shop is not on ASKODOX any more.")
            if staff_made:
                self._floor(conn, business_id, user)
                table_id = payload.get("table_id") or table_id
            test = in_setup(business) and not staff_made and business["owner_user_id"] == user
            if (business["status"] or "open") != "open" and not test:
                raise PosError(409, "shop", "ఈ షాప్ ఇప్పుడు తెరిచి లేదు (This shop is closed right now).")
            seen = conn.execute("SELECT * FROM pos_desk_orders WHERE business_id = ? AND client_txn_id = ?",
                                (business_id, txn)).fetchone()
            if seen:
                return self._view(conn, dict(seen), user)
            not_online = "" if staff_made or print_block is not None else online_plans.closed_for(conn, business, kind, src, user, self._now())
            if not_online:
                raise PosError(409, "online_paused", not_online, phone=str(business["phone"] or ""))
            reserved_note = ""
            if kind == "dine_in" and not table_id and payload.get("reservation_id") and not staff_made:
                # Owner 2026-11-19: a person who reserved a table may order the food BEFORE arriving -- the table comes
                # from their own reservation and the order says when they will come.
                try:
                    res = conn.execute("SELECT table_id, at_utc FROM pos_table_reservations WHERE id = ? AND business_id = ?"
                                       " AND customer_user = ? AND status = 'booked'",
                                       (str(payload["reservation_id"]), business_id, user)).fetchone()
                except sqlite3.OperationalError:
                    res = None
                if res is None:
                    raise PosError(409, "reservation", "That table reservation is not active any more.")
                table_id = res["table_id"]
                when = datetime.fromisoformat(res["at_utc"]).astimezone(timezone(timedelta(hours=5, minutes=30))).strftime("%I:%M %p")
                reserved_note = f"రిజర్వ్ · వచ్చే సమయం {when} (Reserved, arriving {when}). "
            if kind == "dine_in":
                if not table_id or conn.execute("SELECT 1 FROM pos_tables WHERE id = ? AND business_id = ? AND active = 1",
                                                (table_id, business_id)).fetchone() is None:
                    raise PosError(400, "table", "Scan the QR on your table for dine-in.")
            else:
                table_id = None
            if not staff_made:
                # a print order counts only until it is handed over (the money may come a little later)
                open_now = conn.execute("SELECT COUNT(*) AS n FROM pos_desk_orders WHERE business_id = ? AND customer_user = ?"
                                        " AND stage NOT IN ('done', 'rejected', 'cancelled') AND NOT (stage = 'handed' AND"
                                        " id IN (SELECT order_id FROM pos_print_jobs))", (business_id, user)).fetchone()["n"]
                if open_now >= MAX_OPEN_PER_CUSTOMER:
                    raise PosError(429, "too_many", "You already have 3 orders running here. Wait for one to finish.")
            print_quote = None
            if print_block is not None:
                made = self.printer.lines_for(conn, business_id, user, print_block)
                items, print_quote = made["items"], made["quote"]
            else:
                items = self._items_from(conn, business_id, payload.get("items") or [], "" if staff_made else user,
                                         check_left=not staff_made, staff=staff_made)
                if not staff_made:
                    items = self.with_fee(conn, business_id, items, kind)
            # Owner 2026-12-22: the shop decides when it is paid; the buyer hears it BEFORE the order goes and says yes or no.
            first = (not test and not staff_made and print_block is None and not awaiting_pay and src != "desk_phone"
                     and self.pays_first(conn, business_id, kind))
            if first and payload.get("pay_first_ask") and not payload.get("pay_first_ok"):
                about = self._bill_total(conn, business_id, items, kind, src) or sum(i["price_paise"] * i["qty_milli"] // 1000 for i in items)
                words = pay_when.ask_words(business["name"], about)
                raise PosError(409, "pay_first", words["en"], amount_paise=about, **words)
            address = _clean(payload.get("address"), 240)
            lat, lng = self._pin(payload.get("lat"), payload.get("lng"))
            # Owner 2026-12-16: at the counter the address may come later -- the customer marks it on the tracking link.
            later = staff_made and payload.get("address_later") is True
            if kind == "delivery" and len(address) < 6 and lat is None and not later:
                raise PosError(400, "address", "Give the delivery address (or drop a map pin).")
            phone = phone_key(payload.get("phone") or "") or (phone_key(user) if not staff_made else "")
            # Owner 2026-12-17: at the counter the number is the customer's choice ("the cashier has no time to type a
            # phone number"); the delivery person then calls the shop. A buyer's own order still needs one.
            if kind == "delivery" and len(phone) < 10 and not later:
                raise PosError(400, "phone", "Give a phone number the delivery person can call.")
            order_id = _id("dsk")
            now = self._now().isoformat()
            for line in items:
                if line.get("deal_id"):
                    pos_bargain.spend_deal(conn, line["deal_id"], order_id, now)
            notes = reserved_note + str(payload.get("notes") or "")
            token = 0
            if src == "desk_phone" or print_quote is not None or (src == "counter" and kind in ("takeaway", "delivery")):
                # Owner 2026-12-16: a counter parcel asks for no name -- the token is who it belongs to (a delivery too).
                # Owner 2026-12-04: the customer at the entrance desk gets a TOKEN (today's count of this shop's orders,
                # India day) and the kitchen sees the same number on the order.
                token = self.token_today(conn, business_id)
                notes = f"Token {token}. {notes}".strip()
            conn.execute(
                "INSERT INTO pos_desk_orders (id, business_id, source, kind, table_id, customer_user, customer_name,"
                " customer_phone, address, landmark, lat, lng, items_json, notes, stage, client_txn_id, placed_at,"
                " updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'placed', ?, ?, ?)",
                (order_id, business_id, src, kind, table_id, "" if staff_made else user,
                 _clean(payload.get("name"), 40), phone[-15:], address, _clean(payload.get("landmark"), 80), lat, lng,
                 json.dumps(items), _clean(notes, 160), txn, now, now))
            if test:
                conn.execute("UPDATE pos_desk_orders SET is_test = 1 WHERE id = ?", (order_id,))
            if first:
                conn.execute("UPDATE pos_desk_orders SET pay_when = 'first' WHERE id = ?", (order_id,))
            promise = self._promise_for(conn, business_id, kind, lat, lng, items, at_shop=src in ("counter", "desk_phone"))
            conn.execute("UPDATE pos_desk_orders SET promise_by = ?, promise_how = ?, basket_id = ?, stage = ? WHERE id = ?",
                         (promise.get("by"), promise.get("how") or "", _clean(basket_id, 40),
                          "awaiting_pay" if awaiting_pay else "placed", order_id))
            if staff_made or kind == "delivery":
                conn.execute("UPDATE pos_desk_orders SET bill_paise = ? WHERE id = ?",
                             (self._bill_total(conn, business_id, items, kind, src), order_id))
            if payload.get("cash_note_paise") is not None:
                saved = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
                if not awaiting_pay and change_money.keep_note(conn, saved, payload["cash_note_paise"], now):
                    conn.execute("UPDATE pos_desk_orders SET pay_choice = 'cash' WHERE id = ?", (order_id,))
            if awaiting_pay:
                conn.execute("UPDATE pos_desk_orders SET pay_choice = 'escrow' WHERE id = ?", (order_id,))
            if print_quote is not None:
                self.printer.attach(conn, business_id, order_id, token, print_quote)
            self._event(conn, order_id, business_id, "awaiting_pay" if awaiting_pay else "placed", user)
            row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            targets = self._targets(conn, business_id, "new")
            view = self._view(conn, row, user)
            if token:
                view["token"] = token
        if awaiting_pay:
            return view
        if test:  # their own shop rings as it will ring for a customer, and waits for their yes
            self._push([user], "పరీక్ష ఆర్డర్ వచ్చింది · Test order", "కస్టమర్ ఆర్డర్ ఇలాగే వస్తుంది. ఒప్పుకోండి (Accept it)", f"/desk/{business_id}",
                       f"desk:{order_id}:new", speak=True)
            return view
        return self._announce(business_id, order_id, user, items, kind, targets, view, token,
                              auto=not staff_made or src == "desk_phone")

    def _announce(self, business_id: str, order_id: str, user: str, items: List[Dict[str, Any]], kind: str,
                  targets: List[str], view: Dict[str, Any], token: int = 0, auto: bool = True) -> Dict[str, Any]:
        """The shop hears about a new order; a customer's order then gets the owner's automatic decision."""
        total = sum(i["price_paise"] * i["qty_milli"] // 1000 for i in items)
        items = [i for i in items if not i.get("extra_of")]  # counted as people count: a biryani with egg is one
        if auto and self._cash_ask(business_id, order_id):
            # Owner 2026-12-12: a new buyer's cash order is never taken by itself -- the phone SAYS it and asks.
            self._push([u for u in targets if u != user], "కొత్త కస్టమర్ క్యాష్ ఆర్డర్ · New buyer, cash",
                       f"₹{total // 100} · {how_many(len(items), 'ఐటమ్', 'ఐటమ్స్')} · ఒప్పుకుంటారా? అవును / కాదు (Accept? Yes / No)",
                       f"/desk/{business_id}", f"desk:{order_id}:new", speak=True)
        else:
            self._push([u for u in targets if u != user], "కొత్త ఆర్డర్ · New order",
                       f"{how_many(len(items), 'ఐటమ్', 'ఐటమ్స్')} · ₹{total // 100} · {kind}", f"/desk/{business_id}", f"desk:{order_id}:new",
                       speak=True)
        # Owner 2026-12-01 (replaces 2026-11-17 "never accepted here"): a customer's order is accepted BY ITSELF when
        # every item is in stock and the owner's own rules are kept; a broken rule = a reject with a reason, an
        # alternative and the refund line; anything in between waits for the owner. The owner overrides in one tap.
        if auto:  # the desk phone stands in for the customer: the owner's rules decide
            try:
                decided = self._auto_decide(business_id, order_id)
                if decided is not None and token:
                    decided["token"] = token
                if decided is not None:
                    return decided
            except Exception:
                import logging

                logging.getLogger(__name__).exception("desk: auto decision failed for %s", order_id)
        return view

    def release_awaiting(self, order_id: str, actor: str = "system:escrow") -> Optional[Dict[str, Any]]:
        """The safe-pay money is held -> the waiting order goes to the shop like any new order. None = not waiting."""
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
            if row is None or row["stage"] != "awaiting_pay":
                return None
            row = dict(row)
            self._set_stage(conn, row, "placed", actor, "payment held safely")
            targets = self._targets(conn, row["business_id"], "new")
            fresh = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            view = self._view(conn, fresh, row["customer_user"])
        return self._announce(row["business_id"], order_id, row["customer_user"], json.loads(row["items_json"]),
                              row["kind"], targets, view)

    def count_to_stock(self, business_id: str, user: str, product_id: str, seen: float,
                       save: bool = False) -> Dict[str, Any]:
        """Owner 2026-12-11 (gap 2, camera stock = online stock): a photo / camera count of an item -> its stock, so
        buyers online see what is really on the shelf. Billed-but-not-yet-handed items are still on the shelf but
        already off the stock, so they come off the count. save=False = the yes / no card (nothing written)."""
        try:
            seen_milli = int(round(float(seen) * 1000))
        except (TypeError, ValueError):
            raise PosError(400, "seen", "The count must be a number.")
        if not 0 <= seen_milli <= 10_000_000:
            raise PosError(400, "seen", "The count must be between 0 and 10000.")
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "stock")
            product = conn.execute("SELECT id, name, track_stock FROM pos_products WHERE id = ? AND business_id = ?",
                                   (product_id, business_id)).fetchone()
            if product is None:
                raise PosError(404, "product", "Item not found.")
            waiting = 0
            for r in conn.execute("SELECT items_json FROM pos_desk_orders WHERE business_id = ? AND invoice_id IS NOT NULL"
                                  " AND stage IN ('accepted', 'preparing', 'ready', 'packed')", (business_id,)):
                for line in json.loads(r["items_json"] or "[]"):
                    if line.get("product_id") == product_id and line.get("status") != "unavailable":
                        waiting += int(line.get("qty_milli") or 0)
            now_stock = self.store._stock_of(conn, business_id, product_id) if product["track_stock"] else None
        target = max(0, seen_milli - waiting)
        out = {"product_id": product_id, "name": product["name"], "seen": seen_milli / 1000,
               "billed_waiting": waiting / 1000, "stock_now": None if now_stock is None else now_stock / 1000,
               "stock_new": target / 1000, "saved": False,
               "reply": (f"{product['name']}: షెల్ఫ్‌లో {seen_milli / 1000:g}"
                         + (f", బిల్ అయి ఇంకా ఇవ్వనివి {waiting / 1000:g}" if waiting else "")
                         + f". ఆన్‌లైన్ స్టాక్ {target / 1000:g} గా పెట్టనా? అవును / సరిచెయ్యి / కాదు")}
        if not save:
            return out
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_products SET track_stock = 1 WHERE id = ? AND business_id = ?", (product_id, business_id))
        self.store.stock_move(business_id, user, {"kind": "count", "product_id": product_id, "qty_milli": target,
                                                  "reason": "camera count"})
        shop_changed(business_id)
        out.update(saved=True, reply=f"సరే. {product['name']} స్టాక్ {target / 1000:g}.")
        return out

    def with_fee(self, conn: sqlite3.Connection, business_id: str, items: List[Dict[str, Any]], kind: str) -> List[Dict[str, Any]]:
        """The shop's own delivery charge as a line of its bill (owner 2026-12-26: the total they agree to is the total they pay)."""
        fee = self._rules(conn, business_id)["delivery_fee_paise"] if kind == "delivery" else 0
        if not fee or any(i.get("fee") for i in items):
            return items
        now = self._now().isoformat()
        # what is brought and the bringing are one supply: the charge carries the highest rate of the goods in the bill
        rate = max([r["rate_bp"] for i in items for r in conn.execute("SELECT rate_bp FROM pos_products WHERE id = ?", (i["product_id"],))] or [0])
        # one item for each charge: an order that waits is billed what its customer agreed to, also when the owner changes the charge meanwhile
        sku = f"{FEE_SKU}-{fee}-{rate}"
        row = conn.execute("SELECT id FROM pos_products WHERE business_id = ? AND sku = ?", (business_id, sku)).fetchone()
        if row is None:
            business = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            fields = self.store._product_fields({"name": "Delivery charge", "name_te": "డెలివరీ ఛార్జ్", "sku": sku, "unit": "service",
                                                 "price_paise": fee, "is_service": True, "rate_bp": rate}, business, partial=False)
            pid = _id("prd")
            cols = ["id", "business_id", *fields.keys(), "created_at", "updated_at"]
            conn.execute(f"INSERT INTO pos_products ({', '.join(cols)}) VALUES ({', '.join('?' for _ in cols)})", (pid, business_id, *fields.values(), now, now))
        else:
            pid = row["id"]
            conn.execute("UPDATE pos_products SET price_paise = ?, rate_bp = ?, active = 1, updated_at = ? WHERE id = ?", (fee, rate, now, pid))
        return [*items, {"product_id": pid, "name": "డెలివరీ ఛార్జ్ (Delivery charge)", "qty_milli": 1000, "note": "", "price_paise": fee, "fee": True}]

    def _bill_total(self, conn: sqlite3.Connection, business_id: str, items: List[Dict[str, Any]], kind: str = "",
                    source: str = "") -> Optional[int]:
        """What the bill of these items will really be (GST, offers, quantity rates): a rolled-back run of the bill engine,
        so nobody collects the plain price x count. An agreed price (pos_bargain) comes off as when it is billed: the better of it
        and the shop's offer. None = not known (out of stock ...)."""
        merged: Dict[str, int] = {}
        for i in items:
            if i.get("status") != "unavailable":
                merged[i["product_id"]] = merged.get(i["product_id"], 0) + int(i["qty_milli"])
        if not merged:
            return None
        conn.execute("SAVEPOINT desk_total")
        try:
            shop = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
            owner = shop["owner_user_id"]
            saved = dict(self.store.order_discounts(conn, business_id, merged))
            if any(i.get("deal_id") for i in items):
                prices = {r["id"]: int(r["price_paise"] or 0) for r in conn.execute("SELECT id, price_paise FROM pos_products WHERE business_id = ?", (business_id,))}
                for pid, off in pos_bargain.deal_discounts(items, prices).items():
                    saved[pid] = max(int(saved.get(pid) or 0), off)
            made = self.store._issue(conn, business_id, owner, "owner", {
                "lines": [{"product_id": p, "qty_milli": q, **({"discount_paise": saved[p]} if saved.get(p) else {})}
                          for p, q in merged.items()], "pay_full_method": "cash", "gst_by_app": food_gst.covers(conn, shop, kind, source)}, f"desktotal-{uuid.uuid4().hex[:12]}", "quote")
            totals = json.loads(conn.execute("SELECT totals FROM pos_invoices WHERE id = ?", (made,)).fetchone()["totals"])
            return int(totals.get("grand_total_paise") or 0) or None
        except Exception:
            return None
        finally:
            conn.execute("ROLLBACK TO desk_total")
            conn.execute("RELEASE desk_total")

    def _promise_for(self, conn: sqlite3.Connection, business_id: str, kind: str, lat: Any, lng: Any,
                     items: List[Dict[str, Any]], at_shop: bool = False) -> Dict[str, Any]:
        """When it reaches the buyer (delivery_promise.py); a failure never stops an order."""
        try:
            from app.services import delivery_promise

            km = None
            if kind == "delivery" and lat is not None and lng is not None:
                pin = self.shop_pins([business_id]).get(business_id)
                if pin:
                    km = self._km(pin, (lat, lng))
            return delivery_promise.promise(conn, business_id, kind, self._now(), km=km, at_shop=at_shop)
        except Exception:
            import logging

            logging.getLogger(__name__).exception("desk: promise failed for %s", business_id)
            return {}

    def token_today(self, conn: sqlite3.Connection, business_id: str) -> int:
        """The next desk token: 1 + this shop's orders placed since midnight India time (every source counts, so the
        kitchen never sees two orders with one number)."""
        ist = timezone(timedelta(hours=5, minutes=30))
        start = self._now().astimezone(ist).replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)
        n = conn.execute("SELECT COUNT(*) AS n FROM pos_desk_orders WHERE business_id = ? AND placed_at >= ?",
                         (business_id, start.isoformat())).fetchone()["n"]
        return int(n) + 1

    # ------------------------------------------------------------------ auto-accept rules (owner 2026-12-01)
    def _rules(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        from app.services.shop_order_rules import DEFAULTS

        row = conn.execute("SELECT * FROM pos_order_rules WHERE business_id = ?", (business_id,)).fetchone()
        if row is None:
            return {**DEFAULTS, "said": ""}
        steps = row["auto_steps"] if "auto_steps" in row.keys() else 1
        return {"auto_accept": bool(row["auto_accept"]), "close_after": row["close_after"], "open_from": row["open_from"],
                "min_order_paise": row["min_order_paise"], "max_km": row["max_km"],
                "no_delivery": bool(row["no_delivery"]), "auto_steps": steps is None or bool(steps), "said": row["said"],
                "delivery_fee_paise": int((row["delivery_fee_paise"] if "delivery_fee_paise" in row.keys() else 0) or 0),
                "pay_first": pay_when.clean_kinds(row["pay_first"] if "pay_first" in row.keys() else "[]")}

    def _can_take_upi(self, conn: sqlite3.Connection, business_id: str) -> bool:
        if self.collect is not None:
            return bool(self.collect._collect_method(conn, business_id))
        owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["owner_user_id"]
        try:
            return any(m.get("upi_link") for m in self.pay_to(owner, 100, "ASKODOX", "check"))
        except Exception:
            return False

    def _pay_list(self, conn: sqlite3.Connection, business_id: str, owner: str, paise: int, note: str, ref: str) -> List[Dict[str, Any]]:
        """The owner's ways to be paid, THIS shop's own UPI first (an owner of two shops has two)."""
        try:
            ways = list(self.pay_to(owner, paise, note, ref))
            mine = (self.collect._collect_method(conn, business_id) or {}).get("id") if self.collect is not None else None
        except Exception:
            return []
        return sorted(ways, key=lambda w: w.get("id") != mine) if mine else ways

    def close_test(self, business_id: str, user: str) -> bool:
        """Every running test order of the shop is put away; was one of them accepted?"""
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            rows = [dict(r) for r in conn.execute("SELECT * FROM pos_desk_orders WHERE business_id = ? AND is_test = 1", (business_id,))]
            for row in rows:
                if row["stage"] not in CLOSED:
                    self._set_stage(conn, row, "cancelled", user, "test order")
            return conn.execute("SELECT 1 FROM pos_desk_events e JOIN pos_desk_orders o ON o.id = e.order_id WHERE o.business_id = ? AND o.is_test = 1"
                                " AND e.stage = 'accepted' LIMIT 1", (business_id,)).fetchone() is not None

    def pays_first(self, conn: sqlite3.Connection, business_id: str, kind: str) -> bool:
        """Does this shop ask for the money first for this kind? A shop with no UPI saved cannot (it is on arrival then)."""
        return kind in self._rules(conn, business_id)["pay_first"] and self._can_take_upi(conn, business_id)

    def order_rules(self, business_id: str, user: str, te: bool = True) -> Dict[str, Any]:
        from app.services.shop_order_rules import describe

        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "settings")
            rules = self._rules(conn, business_id)
        return {**rules, "summary": describe(rules, te)}

    def set_order_rules(self, business_id: str, user: str, data: Dict[str, Any], said: str = "",
                        te: bool = True, save: bool = True) -> Dict[str, Any]:
        """Owner / settings people only. Only the fields given change. save=False = what they WOULD be (nothing written)."""
        import re as _re

        from app.services.shop_order_rules import describe

        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            rules = self._rules(conn, business_id)
            for key in ("close_after", "open_from"):
                if key in data:
                    value = str(data.get(key) or "")
                    if value and not _re.fullmatch(r"(?:[01]\d|2[0-3]):[0-5]\d", value):
                        raise PosError(400, key, "Time must be HH:MM (24 hours).")
                    rules[key] = value
            if "min_order_paise" in data:
                rules["min_order_paise"] = max(0, min(10_00_000_00, int(data.get("min_order_paise") or 0)))
            if "delivery_fee_paise" in data:
                rules["delivery_fee_paise"] = max(0, min(5_000_00, int(data.get("delivery_fee_paise") or 0)))
            if "max_km" in data:
                km = data.get("max_km")
                rules["max_km"] = float(km) if isinstance(km, (int, float)) and 0 < float(km) <= 500 else None
            for key in ("auto_accept", "no_delivery", "auto_steps"):
                if key in data:
                    rules[key] = bool(data.get(key))
            if data.get("pay_first_off"):
                rules["pay_first"] = [k for k in rules["pay_first"] if k not in data["pay_first_off"]]
            if "pay_first" in data:
                rules["pay_first"] = pay_when.clean_kinds(data.get("pay_first"))
                if rules["pay_first"] and not self._can_take_upi(conn, business_id):
                    raise PosError(409, "no_upi", "Add your UPI ID first (Payment methods), then ask for payment first.")
            if not save:
                return {**rules, "said": said or rules.get("said", ""), "summary": describe(rules, te)}
            conn.execute(
                "INSERT INTO pos_order_rules (business_id, auto_accept, close_after, open_from, min_order_paise, max_km,"
                " no_delivery, said, updated_by, updated_at, auto_steps, pay_first, delivery_fee_paise) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(business_id) DO"
                " UPDATE SET delivery_fee_paise = excluded.delivery_fee_paise, pay_first = excluded.pay_first, auto_steps = excluded.auto_steps, auto_accept = excluded.auto_accept, close_after = excluded.close_after, open_from ="
                " excluded.open_from, min_order_paise = excluded.min_order_paise, max_km = excluded.max_km, no_delivery ="
                " excluded.no_delivery, said = CASE WHEN excluded.said != '' THEN excluded.said ELSE pos_order_rules.said"
                " END, updated_by = excluded.updated_by, updated_at = excluded.updated_at",
                (business_id, 1 if rules["auto_accept"] else 0, rules["close_after"], rules["open_from"],
                 rules["min_order_paise"], rules["max_km"], 1 if rules["no_delivery"] else 0, _clean(said, 300), user,
                 self._now().isoformat(), 0 if rules.get("auto_steps") is False else 1,
                 json.dumps(rules.get("pay_first") or []), rules.get("delivery_fee_paise") or 0))
            self.store._audit(conn, business_id, user, "order_rules.set", business_id,
                              {k: rules.get(k) for k in ("auto_accept", "close_after", "open_from", "min_order_paise",
                                                         "max_km", "no_delivery", "auto_steps", "pay_first", "delivery_fee_paise")}, self._now().isoformat())
        return {**rules, "said": said or rules.get("said", ""), "summary": describe(rules, te)}

    def _own_shop_prefix(self, business_id: str, user: str) -> str:
        """The shop's name before the change when the person has more than one shop (which one is changing?)."""
        with self.store._connect() as conn:
            rows = conn.execute("SELECT id, name FROM pos_businesses WHERE owner_user_id = ?", (user,)).fetchall()
        return next((f"{r['name']}: " for r in rows if r["id"] == business_id), "") if len(rows) > 1 else ""

    def say_order_rules(self, business_id: str, user: str, text: str, te: bool = True,
                        dry_run: bool = False) -> Dict[str, Any]:
        """The owner's chat sentence -> the rules it states; nothing heard = nothing changed (and the reply says so).

        dry_run = the chat card shows what WOULD change and saves only after the owner's yes (`dry_run` true, nothing
        written, `would_change` true)."""
        from app.services.shop_order_rules import is_question, parse_said

        if dry_run and is_question(text):  # "how does pay first work?": the AI's explanation stays, nothing is offered
            return {**self.order_rules(business_id, user, te), "changed": [], "dry_run": True, "would_change": False,
                    "reply": ""}
        got = parse_said(text)
        found = got.pop("found")
        if not found:
            current = self.order_rules(business_id, user, te)
            return {**current, "changed": [], "reply": ("ఈ మాటలో ఆర్డర్ రూల్ అర్థం కాలేదు. ఉదా: 'రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు', "
                                                        "'కనీసం 200', '5 km దాటితే డెలివరీ వద్దు'." if te else
                                                        "I could not find an order rule in that. For example: 'no orders after "
                                                        "10 pm', 'minimum 200', 'no delivery beyond 5 km'.")}
        if dry_run:
            try:
                out = self.set_order_rules(business_id, user, got, said=text, te=te, save=False)
            except PosError as error:
                if error.code != "no_upi":
                    raise
                # Phone test 2026-12-23: the refusal was silent, the owner only saw the AI's words and no answer row.
                return {**self.order_rules(business_id, user, te), "changed": [], "dry_run": True, "would_change": False,
                        "reply": ("ముందే డబ్బు తీసుకోవాలంటే మీ UPI ID ముందు పెట్టాలి: నా QR / ఖాతాలు పేజీలో పెట్టి, మళ్ళీ చెప్పండి." if te
                                  else "To take payment first, please add your UPI ID (Payment methods page), then say it again.")}
            return {**out, "changed": found, "dry_run": True, "would_change": True, "business_id": business_id,
                    "reply": (f"{self._own_shop_prefix(business_id, user)}"
                              + ("ఇలా మారుస్తాను: " if te else "I will change it to: ") + out["summary"])}
        out = self.set_order_rules(business_id, user, got, said=text, te=te)
        return {**out, "changed": found, "reply": ("సరే. " if te else "Done. ") + out["summary"]}

    @staticmethod
    def _is_print(conn: sqlite3.Connection, order_id: str) -> bool:
        from app.services.pos_print import job_row

        return job_row(conn, order_id) is not None

    def _paid_or_known(self, row: Dict[str, Any]) -> tuple:
        """Owner 2026-12-12: (paid up front, known buyer). Paid = the safe-pay money is held. Known = the buyer is in the
        shop (table QR, the shop's desk phone) or has COLLECTED an order from this shop before (same app account or
        same phone number) -- a buyer who never came before and pays cash is the shop's one-tap decision."""
        paid = (row.get("pay_choice") or "") == "escrow" or pay_when.is_first(row)  # nothing is made before the money
        if row.get("source") in ("table_qr", "desk_phone"):
            return paid, True
        user, phone = row.get("customer_user") or "", row.get("customer_phone") or ""
        if not user and not phone:
            return paid, False
        with self.store._connect() as conn:
            seen = conn.execute(
                "SELECT 1 FROM pos_desk_orders WHERE business_id = ? AND id != ? AND ((? != '' AND customer_user = ?) OR"
                " (? != '' AND customer_phone = ?)) AND (delivered_at IS NOT NULL OR stage IN"
                " ('served', 'handed', 'delivered', 'done')) LIMIT 1",
                (row["business_id"], row["id"], user, user, phone, phone)).fetchone()
        return paid, seen is not None

    def _cash_ask(self, business_id: str, order_id: str) -> bool:
        """True = this new order is a new buyer's cash order the shop must say yes / no to (owner 2026-12-12)."""
        try:
            with self.store._connect() as conn:
                if not self._rules(conn, business_id)["auto_accept"]:
                    return False
                row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
                if self._is_print(conn, order_id):
                    return False  # a print order: money first or at the counter, never the cash-order ask
            paid, known = self._paid_or_known(row)
            return not paid and not known
        except Exception:
            return False

    def _auto_decide(self, business_id: str, order_id: str) -> Optional[Dict[str, Any]]:
        from app.services.shop_order_rules import decide

        with self.store._connect() as conn:
            rules = self._rules(conn, business_id)
            if not rules["auto_accept"]:
                return None
            row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            if row["stage"] != "placed":
                return None
            owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["owner_user_id"]
            items = json.loads(row["items_json"])
            stock = self.store._stock_map(conn, business_id)
            stock.update(self._left_map(conn, business_id, exclude=order_id))  # owner 2026-12-11: minus other holds
            tracked = {r["id"]: r["track_stock"] for r in conn.execute(
                "SELECT id, track_stock FROM pos_products WHERE business_id = ?", (business_id,))}
            short = [i["name"] for i in items if tracked.get(i["product_id"]) and stock.get(i["product_id"], 0) < i["qty_milli"]]
            wanted = {i["product_id"] for i in items}
            words = {w for i in items if i["name"] in short for w in self._words(i["name"]) if len(w) > 2}
            alternatives = []
            for m in self._menu(conn, business_id):
                if m["id"] in wanted or not m["available"]:
                    continue
                if tracked.get(m["id"]) and stock.get(m["id"], 0) <= 0:
                    continue
                if words & self._words(m["name"]):
                    alternatives.append(m["name"])
        km = None
        if row["kind"] == "delivery" and row["lat"] is not None and row["lng"] is not None:
            pin = self.shop_pins([business_id]).get(business_id)
            if pin:
                km = round(self._km(pin, (row["lat"], row["lng"])), 1)
        total = sum(i["price_paise"] * i["qty_milli"] // 1000 for i in items if not i.get("fee"))
        paid, known = self._paid_or_known(row)
        with self.store._connect() as conn:
            if self._is_print(conn, order_id):
                known = True  # a print order is never a "new buyer's cash order": the money comes first or at the counter
        verdict = decide(rules, {"kind": row["kind"], "total_paise": total, "items": [i["name"] for i in items]},
                         self._now(), short=short, alternatives=alternatives, km=km, paid=paid, known=known)
        if verdict["action"] == "accept":
            out = self.confirm(business_id, owner, order_id, note="auto: in stock, owner's rules kept")
            out["auto"] = {"action": "accept"}
            return out
        if verdict["action"] == "reject":
            reason = f"auto:{verdict['code']} {verdict['en']}"
            with self.store._tx() as conn:
                fresh = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
                if fresh["stage"] != "placed":
                    return None
                self._set_stage(conn, fresh, "rejected", "system:auto", reason[:160], reason=_clean(reason, 160))
            line = f"{verdict['te']} {verdict['alternative_te']} {verdict['refund_te']}"
            self._tell_customer(row, "rejected", line)
            with self.store._connect() as conn:
                deciders = self._targets(conn, business_id, "new")
                view = self._view(conn, dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()), row["customer_user"])
            self._push(deciders, "ఆర్డర్ ఆటోగా వద్దన్నాం · Auto-declined", f"{verdict['te']} — ఒప్పుకోవాలంటే ఒక్క టచ్ (15 ని.)"[:160],
                       f"/desk/{business_id}", f"desk:{order_id}:autoreject")
            view["auto"] = {"action": "reject", **{k: verdict[k] for k in verdict if k != "action"}}
            return view
        return None

    def override(self, business_id: str, user: str, order_id: str, action: str, reason: str = "") -> Dict[str, Any]:
        """The owner's one tap over an automatic answer: turn an auto-accepted order down, or accept an auto-declined
        one within OVERRIDE_MINUTES."""
        from app.services.shop_order_rules import OVERRIDE_MINUTES

        if action not in ("accept", "reject"):
            raise PosError(400, "action", "Action must be accept or reject.")
        if action == "reject":
            return self.reject(business_id, user, order_id, _clean(reason, 160) or "shop owner changed the answer")
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            self._may_accept(conn, business_id, user)
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            if row["stage"] != "rejected" or not str(row["reason"] or "").startswith("auto:"):
                raise PosError(409, "stage", "Only an order ASKODOX declined by itself can be accepted here.")
            if self._now() - datetime.fromisoformat(row["updated_at"]) > timedelta(minutes=OVERRIDE_MINUTES):
                raise PosError(409, "late", "Too late to accept it now -- ask the customer to order again.")
            self._set_stage(conn, dict(row), "placed", user, "owner override", reason="")
        return self.confirm(business_id, user, order_id, note="owner accepted after the automatic decline")

    @staticmethod
    def _pin(lat: Any, lng: Any) -> tuple:
        """A map pin only when both numbers are real coordinates; otherwise no pin (the typed address still works). 0,0 is an
        empty box, not a place: prescription orders sent it and their pins stood in the sea."""
        try:
            a, b = float(lat), float(lng)
        except (TypeError, ValueError):
            return None, None
        return (a, b) if -90 <= a <= 90 and -180 <= b <= 180 and (a, b) != (0.0, 0.0) else (None, None)

    # ------------------------------------------------------------------ views
    def _timeline(self, conn: sqlite3.Connection, order_id: str) -> List[Dict[str, Any]]:
        """Every event; the FIRST event of a stage is that step ("step"), later ones on the same stage (billed,
        assigned, owner alerted) are notes ("note") -- an app must never show a step twice."""
        out: List[Dict[str, Any]] = []
        seen: set = set()
        for e in conn.execute("SELECT stage, at, note FROM pos_desk_events WHERE order_id = ? ORDER BY id", (order_id,)):
            kind = "note" if e["stage"] in seen else "step"
            seen.add(e["stage"])
            out.append({"stage": e["stage"], "at": e["at"], "note": e["note"], "kind": kind})
        return out

    def _view(self, conn: sqlite3.Connection, row: Dict[str, Any], viewer: str, *, staff: bool = False) -> Dict[str, Any]:
        items = json.loads(row["items_json"])
        estimate = sum(i["price_paise"] * i["qty_milli"] // 1000 for i in items if i.get("status") != "unavailable")
        business = conn.execute("SELECT name, owner_user_id, registration_type, phone, address FROM pos_businesses WHERE id = ?",
                                (row["business_id"],)).fetchone()
        table = conn.execute("SELECT name FROM pos_tables WHERE id = ?", (row["table_id"],)).fetchone() if row["table_id"] else None
        flow = FLOWS[row["kind"]]
        nxt = None
        if row["stage"] in flow and row["stage"] != flow[-1]:
            nxt = flow[flow.index(row["stage"]) + 1]
        pin = self._pin(row["lat"], row["lng"])
        out: Dict[str, Any] = {
            "id": row["id"], "business_id": row["business_id"], "business_name": business["name"] if business else "",
            "source": row["source"], "kind": row["kind"], "table_name": table["name"] if table else None,
            "stage": row["stage"], "stage_text": {"en": STAGE_TEXT[row["stage"]][0], "te": STAGE_TEXT[row["stage"]][1]},
            "next_stage": nxt, "flow": list(flow), "reason": row["reason"], "items": [
                {"product_id": i["product_id"], "name": i["name"], "qty": round(i["qty_milli"] / 1000, 3),
                 "price_paise": i["price_paise"], "note": i.get("note", ""), "status": i.get("status", "ok"),
                 **({"extra_of": i["extra_of"]} if i.get("extra_of") else {})} for i in items],
            "estimate_paise": estimate, "bill_paise": int(row.get("bill_paise") or 0) or estimate, "customer_name": row["customer_name"], "notes": row["notes"],
            "address": row["address"], "landmark": row["landmark"], "lat": pin[0], "lng": pin[1],
            "maps_url": _maps_url(*pin, row["address"]) if row["kind"] == "delivery" else "",
            "assignee": row["assignee"], "assignee_user": (row.get("assignee_user") or "") if staff else "", "placed_at": row["placed_at"], "updated_at": row["updated_at"],
            "can_cancel": row["stage"] in ("placed", "awaiting_pay"), "timeline": self._timeline(conn, row["id"]),
            "gst": bool(business and business["registration_type"] != "unregistered"),
            "business_phone": business["phone"] if business else "", "invoice": None, "pay": [],
            "pay_choice": row.get("pay_choice") or "",
            # Owner 2026-12-04: a parcel the shop sent by courier -- the courier, its AWB and a link that tracks it.
            "courier": row.get("courier") or "", "awb": row.get("awb") or "",
            "track_url": courier_track.track_url(row.get("courier") or "", row.get("awb") or ""),
            # Owner 2026-12-02: the people of an order can reach each other by an ASKODOX call from it.
            "customer_on_askodox": bool(row.get("customer_user")) and not str(row.get("customer_user")).startswith("weblink-"),
        }
        from app.services import pos_print

        printed = pos_print.job_view(conn, row)
        if printed is not None:  # QR print: its own words, lane and cancel rule (design section 15.4)
            job = pos_print.job_row(conn, row["id"])
            words = pos_print.stage_words(job, row["stage"], printed["token"])
            if words:
                out["stage_text"] = {"en": words[0], "te": words[1]}
            out["flow"] = list(pos_print.PRINT_FLOW)
            out["next_stage"] = {"ready": "handed", "handed": "done"}.get(row["stage"])
            out["can_cancel"] = row["stage"] in ("placed", "accepted") and not job["sent_at"]
            out["print"] = printed
            out["token"] = printed["token"]
        self._view_extras(conn, row, out)
        out.update(pay_when.view(conn, row))
        out["is_test"] = bool(row.get("is_test"))
        if out["is_test"] and row["stage"] not in ("placed", "rejected", "cancelled") and business:
            out["pay"] = self._pay_list(conn, row["business_id"], business["owner_user_id"], 100, "ASKODOX test", row["id"])
        out["change"] = change_money.view(conn, row)
        out["care"] = [] if staff else order_care.peek(self.store, conn, row)
        out["fair"] = fair_deal.peek(self.store, conn, row) if not staff and row.get("invoice_id") else None
        if row["invoice_id"]:
            inv = conn.execute("SELECT id, doc_kind, status, customer_id, number, totals, paid_paise, balance_paise FROM pos_invoices WHERE id = ?",
                               (row["invoice_id"],)).fetchone()
            if inv:
                totals = json.loads(inv["totals"])
                total = int(totals.get("grand_total_paise") or totals.get("total_paise") or 0)
                # as it stands now: money received later is off the balance
                paid, balance = PosBills.money_now(conn, row["business_id"], [inv])[inv["id"]]
                off = fair_deal.not_kept(conn, row["invoice_id"])
                out["invoice"] = {"id": row["invoice_id"], "number": inv["number"], "total_paise": total,
                                  "paid_paise": paid, "balance_paise": balance, "less_paise": off}
                if balance > 0 and business and (row.get("pay_choice") or "") != "escrow":  # safe-pay: paid already
                    try:
                        out["pay"] = self._pay_list(conn, row["business_id"], business["owner_user_id"], balance, f"Bill {inv['number']}", row["id"])
                    except Exception:
                        out["pay"] = []
        if row.get("pay_said_at") and out["pay_when"] != pay_when.FIRST and (out["invoice"] or {}).get("balance_paise"):
            out["said_paid"] = True  # the shop is looking whether it came
        if out["pay_when"] == pay_when.FIRST:
            state = out["pay_first"]["state"]
            request = pay_when.request_of(conn, row["id"])
            if state not in ("pay", "said"):
                out["pay"] = []
            elif request is not None:
                out["pay"] = pay_when.pay_list(request)
            out["can_cancel"] = out["can_cancel"] or (row["stage"] == "accepted" and state == "pay"
                                                      and not pay_when.received_paise(conn, row["invoice_id"]))
        if not staff and row["customer_user"] == viewer and row["stage"] in ("served", "handed", "delivered", "done"):
            try:
                welcome = self.ratings.welcome(conn, row["business_id"], viewer)
                out["thanks"] = welcome["thanks"] if welcome else ""
            except Exception:
                out["thanks"] = ""
            out["can_rate"] = not conn.execute("SELECT 1 FROM pos_ratings WHERE user_id = ? AND ref = ? LIMIT 1",
                                               (viewer, row["id"])).fetchone() if self._has_ratings(conn) else True
        if row["kind"] == "dine_in":
            out["requests"] = [{"id": r["id"], "kind": r["kind"], "label": r["label"], "text": r["text"], "qty": r["qty"]}
                               for r in conn.execute("SELECT id, kind, label, text, qty FROM pos_desk_requests WHERE order_id = ?"
                                                     " AND status = 'open' ORDER BY created_at", (row["id"],))]
        if staff:
            out["customer_phone"] = row["customer_phone"]
            out["due_paise"] = out["invoice"]["balance_paise"] if out["invoice"] else int(row.get("bill_paise") or estimate)
            out["ready_by"] = (row.get("ready_by") or "") if row["stage"] in ("accepted", "preparing") else ""
            out["customer_user_last4"] = (row["customer_user"] or "")[-4:]
            out["pos_order_id"] = row["pos_order_id"]
            out["escalated"] = bool(row["escalated_at"])
        return out

    def _view_extras(self, conn: sqlite3.Connection, row: Dict[str, Any], out: Dict[str, Any]) -> None:
        """Owner 2026-12-11 (marketplace gaps): the promised time, live tracking, the return button, the cart."""
        out["promise"] = None
        if row.get("promise_by") or row.get("promise_how"):
            from app.services.delivery_promise import describe

            out["promise"] = describe(row.get("promise_by"), row.get("promise_how") or "", self._now())
        out["delivered_at"] = row.get("delivered_at")
        out["basket_id"] = row.get("basket_id") or ""
        out["track"] = None
        if row["kind"] == "delivery":
            try:
                job = conn.execute("SELECT track_token, drop_code, minutes, status FROM pos_dlv_jobs WHERE desk_order_id = ?"
                                   " ORDER BY created_at DESC LIMIT 1", (row["id"],)).fetchone()
            except sqlite3.OperationalError:
                job = None
            if job and job["track_token"] and job["status"] != "cancelled":
                out["track"] = {"url": f"https://askodox.com/t/{job['track_token']}", "drop_code": job["drop_code"] or "",
                                "eta_min": job["minutes"], "status": job["status"]}
        out["can_return"] = False
        out["return_invoice_id"] = None
        if row.get("invoice_id") and row["stage"] in ("delivered", "handed", "done", "served"):
            try:
                rules = conn.execute("SELECT enabled, days FROM pos_return_rules WHERE business_id = ?",
                                     (row["business_id"],)).fetchone()
            except sqlite3.OperationalError:
                rules = None
            since = row.get("delivered_at") or row["updated_at"]
            open_window = True
            if rules is not None:
                if not rules["enabled"]:
                    open_window = False
                elif rules["days"] is not None:
                    try:
                        open_window = self._now() - datetime.fromisoformat(since) <= timedelta(days=int(rules["days"]), hours=12)
                    except (TypeError, ValueError):
                        open_window = True
            out["can_return"] = bool(row.get("customer_user")) and (open_window or fair_deal.goes_back(conn, row["invoice_id"])) and row["kind"] != "dine_in"
            out["return_invoice_id"] = row["invoice_id"] if out["can_return"] else None

    @staticmethod
    def _has_ratings(conn: sqlite3.Connection) -> bool:
        return conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'pos_ratings'").fetchone() is not None

    def _escalate(self, conn: sqlite3.Connection, business_id: Optional[str] = None) -> List[Dict[str, Any]]:
        """Orders nobody accepted for a minute -> tell the OWNER once (the team's lane is the first minute)."""
        cutoff = (self._now() - ESCALATE_AFTER).isoformat()
        sql = "SELECT id, business_id, kind FROM pos_desk_orders WHERE stage = 'placed' AND escalated_at IS NULL AND placed_at <= ?"
        args: List[Any] = [cutoff]
        if business_id:
            sql += " AND business_id = ?"
            args.append(business_id)
        due = [dict(r) for r in conn.execute(sql, args)]
        for d in due:
            conn.execute("UPDATE pos_desk_orders SET escalated_at = ? WHERE id = ?", (self._now().isoformat(), d["id"]))
            self._event(conn, d["id"], d["business_id"], "placed", "system", "owner alerted: nobody accepted in 1 minute")
        return due

    def lapse_awaiting(self, conn: sqlite3.Connection, business_id: Optional[str] = None) -> int:
        """A safe-pay order whose money never came in 15 minutes lapses (nothing was taken; the items are free again)."""
        cutoff = (self._now() - HOLD_AWAITING).isoformat()
        sql = "SELECT * FROM pos_desk_orders WHERE stage = 'awaiting_pay' AND placed_at <= ?"
        args: List[Any] = [cutoff]
        if business_id:
            sql += " AND business_id = ?"
            args.append(business_id)
        rows = [dict(r) for r in conn.execute(sql, args)]
        for r in rows:
            self._set_stage(conn, r, "cancelled", "system", "payment not done in 15 minutes", reason="payment not done")
        return len(rows)

    # ------------------------------------------------------------------ steps that move by themselves (owner 2026-12-12)
    def _ready_by(self, conn: sqlite3.Connection, row: Dict[str, Any]) -> Optional[str]:
        """When this order turns Ready by itself. None = no fixed time (salon / repair / tailor / clinic ... the shop says
        it, by voice or one tap). Pickup / table: the time the buyer was promised (never sooner than 5 minutes)."""
        from app.services.delivery_promise import ASK_SHOP, PREP_MINUTES

        how = row.get("promise_how") or ""
        if how in ("ask_shop", "courier", "no_delivery"):
            return None
        biz = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (row["business_id"],)).fetchone()
        template = (biz["template"] if biz else "") or "general"
        if template in ASK_SHOP:
            return None
        now = self._now()
        soonest = now + timedelta(minutes=5)
        # A counter order has its buyer standing there: after the shop's closing hour the promise says "tomorrow morning"
        # (a parcel paid at 22:30 stayed Preparing till 9:20), so only the cooking time counts for it.
        if how in ("pickup", "table") and row.get("promise_by") and row.get("source") != "counter":
            try:
                return max(datetime.fromisoformat(row["promise_by"]), soonest).isoformat()
            except (TypeError, ValueError):
                pass
        return max(now + timedelta(minutes=PREP_MINUTES.get(template, 20)), soonest).isoformat()

    def _sync_kot(self, conn: sqlite3.Connection, row: Dict[str, Any], stage: str) -> None:
        """Keep the kitchen display in step with the order."""
        if not row.get("pos_order_id") or stage not in ("preparing", "ready"):
            return
        for kot in conn.execute("SELECT id, status FROM pos_kots WHERE order_id = ?", (row["pos_order_id"],)).fetchall():
            if stage == "preparing" and kot["status"] in ("new", "held"):
                conn.execute("UPDATE pos_kots SET status = 'preparing', updated_at = ? WHERE id = ?", (self._now().isoformat(), kot["id"]))
            if stage == "ready" and kot["status"] in ("new", "held", "preparing"):
                conn.execute("UPDATE pos_kots SET status = 'ready', updated_at = ? WHERE id = ?", (self._now().isoformat(), kot["id"]))

    def _paid_up(self, conn: sqlite3.Connection, row: Dict[str, Any]) -> bool:
        if not row.get("invoice_id"):
            return False
        if (row.get("pay_choice") or "") == "escrow":
            return True
        return pay_when.due_paise(conn, row["invoice_id"]) == 0

    def _auto_steps(self, conn: sqlite3.Connection, business_id: Optional[str] = None) -> List[tuple]:
        """One step per order per look (the buyer's page and the shop's page look every few seconds). Returns
        (order row, new stage) for the pushes, sent after the transaction."""
        now = self._now()
        sql = ("SELECT * FROM pos_desk_orders WHERE stage IN ('accepted', 'preparing', 'ready', 'packed', 'served',"
               " 'handed', 'delivered') AND updated_at >= ?")
        args: List[Any] = [(now - AUTO_WINDOW).isoformat()]
        if business_id:
            sql += " AND business_id = ?"
            args.append(business_id)
        moved: List[tuple] = []
        rules: Dict[str, bool] = {}
        for r in conn.execute(sql, args).fetchall():
            row = dict(r)
            biz = row["business_id"]
            if biz not in rules:
                rules[biz] = self._rules(conn, biz).get("auto_steps", True) is not False
            if not rules[biz]:
                continue
            stage, kind = row["stage"], row["kind"]
            new, fields, note = None, {}, ""
            if self._is_print(conn, row["id"]):
                # a print order moves only by the print taps (claim / printed / handed); here only handed + paid -> done
                if stage == "handed" and self._paid_up(conn, row):
                    self._set_stage(conn, row, "done", "system:auto", "ఆటో: డబ్బు అందింది, పూర్తి (auto, paid)")
                    moved.append((row, "done"))
                continue
            if pay_when.unpaid(conn, row):
                continue  # owner 2026-12-22: a pay-first order waits for the money before anything is made
            if stage == "accepted":
                new, note = "preparing", "ఆటో: తయారీ మొదలైంది (auto)"
                fields["ready_by"] = self._ready_by(conn, row)
            elif stage == "preparing":
                ready_by = row.get("ready_by")
                if not ready_by:
                    ready_by = self._ready_by(conn, row)
                    if ready_by:  # the shop moved it to Preparing by hand: the clock starts now
                        conn.execute("UPDATE pos_desk_orders SET ready_by = ? WHERE id = ?", (ready_by, row["id"]))
                    continue
                if datetime.fromisoformat(ready_by) <= now:
                    new, note = "ready", "ఆటో: సిద్ధం సమయం (auto, ready-by time)"
            elif stage == "ready" and kind in ("takeaway", "delivery"):
                if not pos_pack_check.blocked(conn, row["id"]):
                    new, note = "packed", "ఆటో: ప్యాక్ (auto)"
            elif stage == "packed" and kind == "takeaway" and row["source"] == "counter" and self._paid_up(conn, row):
                # the buyer stood at the counter and paid: it left long ago, nobody has to tap it away
                if datetime.fromisoformat(row["updated_at"]) + COUNTER_GONE_AFTER <= now:
                    new, note = "handed", "ఆటో: కౌంటర్ పార్సిల్ ఇచ్చేశారు (auto, paid at the counter)"
                    fields["delivered_at"] = row.get("delivered_at") or now.isoformat()
            elif stage == "ready" and kind == "dine_in":
                if datetime.fromisoformat(row["updated_at"]) + SERVE_AFTER <= now:
                    new, note = "served", "ఆటో: వడ్డించారు (auto)"
                    fields["delivered_at"] = row.get("delivered_at") or now.isoformat()
            elif stage in ("served", "handed", "delivered") and self._paid_up(conn, row):
                new, note = "done", "ఆటో: డబ్బు అందింది, పూర్తి (auto, paid)"
            if new is None:
                continue
            self._set_stage(conn, row, new, "system:auto", note, **fields)
            self._sync_kot(conn, row, new)
            moved.append((row, new))
        return moved

    def _after_auto(self, moved: List[tuple]) -> None:
        for row, stage in moved:
            if stage in ("ready", "served"):
                self._tell_customer(row, stage)
            if stage in ("ready", "packed"):
                self._tell_staff_step(row, stage, "system:auto")

    def not_ready(self, business_id: str, user: str, order_id: str, minutes: int = NOT_READY_MINUTES) -> Dict[str, Any]:
        """The shop's one-tap correction (owner 2026-12-12): "ఇంకా సిద్ధం కాలేదు" -- back to Preparing with a new ready
        time; the buyer is told how many more minutes."""
        minutes = max(5, min(120, int(minutes or NOT_READY_MINUTES)))
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            row = dict(row)
            if row["stage"] not in ("accepted", "preparing", "ready", "packed"):
                raise PosError(409, "stage", "This order already left the shop.")
            ready_by = (self._now() + timedelta(minutes=minutes)).isoformat()
            self._set_stage(conn, row, "preparing", user, f"ఇంకా {minutes} నిమిషాలు (not ready yet)", ready_by=ready_by)
            if row.get("pos_order_id"):
                conn.execute("UPDATE pos_kots SET status = 'preparing', updated_at = ? WHERE order_id = ? AND status = 'ready'",
                             (self._now().isoformat(), row["pos_order_id"]))
        self._tell_customer(row, "preparing", f"ఇంకా {minutes} నిమిషాల్లో సిద్ధం (ready in about {minutes} minutes)")
        rider = row.get("assignee_user") or ""
        if row["kind"] == "delivery" and rider and rider != user:  # the person who carries it plans by the same time
            self._push([rider], f"{minutes} నిమిషాల్లో రెడీ · Ready in {minutes} min", f"#{order_id[-5:]}", "/me/deliveries",
                       f"desk:{order_id}:readyin:{minutes}")
        return self.order(business_id, user, order_id)

    def rider_moved(self, business_id: str, order_id: str, step: str, rider: str, label: str, *, cash: bool = False) -> None:
        """Owner 2026-12-16 ("delivery is slow"): the delivery person's own tap moves the order -- picked = on the way,
        done = delivered; cash taken at the door closes the bill (made then, if there was none)."""
        if step == "cancelled":  # they will not take it after all: the order asks for a person again
            with self.store._tx() as conn:
                conn.execute("UPDATE pos_desk_orders SET assignee = '', assignee_user = '', updated_at = ? WHERE id = ? AND"
                             " business_id = ? AND assignee_user = ? AND stage NOT IN ('delivered', 'done')",
                             (self._now().isoformat(), order_id, business_id, rider))
            return
        target = "out_for_delivery" if step == "picked" else "delivered"
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ? AND kind = 'delivery'",
                               (order_id, business_id)).fetchone()
            if row is None:
                return
            row = dict(row)
            flow = FLOWS["delivery"]
            if row["stage"] not in flow or row["stage"] == "placed" or flow.index(row["stage"]) >= flow.index(target):
                moved = False
            else:
                fields: Dict[str, Any] = {} if row["assignee"] else {"assignee": _clean(label, 40), "assignee_user": rider}
                if target == "delivered" and not row.get("delivered_at"):
                    fields["delivered_at"] = self._now().isoformat()
                self._set_stage(conn, row, target, rider or "system:rider", "డెలివరీ వ్యక్తి (delivery person)", **fields)
                moved = True
            owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["owner_user_id"]
        if moved:
            self._tell_customer(row, target, f"{label} తీసుకొస్తున్నారు" if target == "out_for_delivery" and label else "")
        if cash:
            if row["invoice_id"]:
                due = self.bills.due_of(row["invoice_id"])
                if due > 0:
                    self.bill(business_id, owner, order_id, [{"method": "cash", "amount_paise": due}], f"dlvcash-{order_id}")
            else:
                self.bill(business_id, owner, order_id, pay_full={"method": "cash"})
        elif step == "done":  # paid before: nothing is due, so it closes by itself
            self._money_in(business_id, owner, row)

    def set_place(self, order_id: str, lat: Any, lng: Any, address: str) -> Dict[str, Any]:
        """The customer marked where they are on their tracking link. Only while the shop has no place for the order."""
        pin, text = self._pin(lat, lng), _clean(address, 240)
        if pin[0] is None and len(text) < 6:
            raise PosError(400, "address", "Give the delivery address (or drop a map pin).")
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND kind = 'delivery'", (order_id,)).fetchone()
            if row is None or row["stage"] in CLOSED or row["stage"] == "delivered":
                raise PosError(409, "stage", "This order is closed.")
            if row["lat"] is not None or len(row["address"] or "") >= 6:
                raise PosError(409, "place", "The shop already has the place.")
            conn.execute("UPDATE pos_desk_orders SET lat = ?, lng = ?, address = ?, updated_at = ? WHERE id = ?",
                         (*pin, text or row["address"] or "", self._now().isoformat(), order_id))
            self._event(conn, order_id, row["business_id"], row["stage"], "customer", "చోటు పెట్టారు (marked the place)")
            return dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())

    def say_place(self, business_id: str, user: str, order_id: str, text: str, phone: str = "", lat: Any = None,
                  lng: Any = None) -> Dict[str, Any]:
        """Owner 2026-12-17: the cashier SAYS where the delivery goes, before or after it was sent ("near the bus stand").
        The words are kept as said, never turned into a map pin by guess; a pin that was there is for another place, unless
        the cashier showed this one on the map (``lat`` / ``lng``; a pin alone keeps the words)."""
        said, number, pin = _clean(text, 240), phone_key(phone or "")[-10:], self._pin(lat, lng)
        if len(said) < 2 and len(number) < 10 and pin[0] is None:
            raise PosError(400, "address", "Give the delivery address (or drop a map pin).")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "sell")
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ? AND kind = 'delivery'",
                               (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            if row["stage"] in CLOSED or row["stage"] == "delivered":
                raise PosError(409, "stage", "This order is closed.")
            if len(said) >= 2:
                conn.execute("UPDATE pos_desk_orders SET address = ?, landmark = '', lat = ?, lng = ? WHERE id = ?",
                             (said, *pin, order_id))
                self._event(conn, order_id, business_id, row["stage"], user, "చోటు చెప్పారు (the shop said the place)")
            elif pin[0] is not None:
                conn.execute("UPDATE pos_desk_orders SET lat = ?, lng = ? WHERE id = ?", (*pin, order_id))
                self._event(conn, order_id, business_id, row["stage"], user, "మ్యాప్‌లో చోటు చూపించారు (the shop marked the place)")
            if len(number) == 10:
                conn.execute("UPDATE pos_desk_orders SET customer_phone = ? WHERE id = ?", (number, order_id))
            conn.execute("UPDATE pos_desk_orders SET updated_at = ? WHERE id = ?", (self._now().isoformat(), order_id))
            return dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())

    def received_mine(self, user: str, order_id: str) -> Dict[str, Any]:
        """The buyer's one tap "అందింది / I got it" (owner 2026-12-12): Handed over / Served / Delivered, then Done when
        the bill is paid. Only the buyer's own order, only once it is ready or on its way."""
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND customer_user = ?", (order_id, user)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            row = dict(row)
            target = _GOT_IT[row["kind"]]
            if row["stage"] == target or row["stage"] == "done":
                return self._view(conn, row, user)
            if row["stage"] not in ("ready", "packed", "out_for_delivery"):
                raise PosError(409, "stage", "The shop has not made it ready yet.")
            pay_when.gate(conn, row)
            self._set_stage(conn, row, target, user, "కొనేవారు అందింది అన్నారు (buyer: I got it)",
                            delivered_at=row.get("delivered_at") or self._now().isoformat())
            fresh = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            if self._paid_up(conn, fresh):
                self._set_stage(conn, fresh, "done", "system:auto", "ఆటో: డబ్బు అందింది, పూర్తి (auto, paid)")
            staff = self._staff_users(conn, row["business_id"])
        self._push(staff, "అందజేశారు · Handed over", f"#{order_id[-5:]} · కొనేవారు అందింది అన్నారు",
                   f"/desk/{row['business_id']}", f"desk:{order_id}:gotit")
        return self.view_mine(user, order_id)

    def _move_on(self, business_ids: Iterable[str]) -> None:
        """What a customer's look at an order moves on the way: like the shop's own list at most every ``STEPS_EVERY`` for one shop,
        and never by waiting for somebody else's save (the job ``desk_escalate`` does the same steps every 20 s)."""
        for shop in sorted({b for b in business_ids if b}):
            if self._look_again(shop):
                try:
                    self.escalate_due([shop], wait=False)
                except PosStore.SomebodySaves:
                    self._looked.pop(shop, None)

    def escalate_due(self, business_ids: Optional[Iterable[str]] = None, wait: bool = True) -> int:
        """All shops: the periodic job ``desk_escalate`` (every 20 s). One buyer's tracking read passes only the shops of
        that buyer's own orders (load test 2026-12-19: every buyer's look used to lock and scan EVERY shop's orders,
        so 30 people tracking at once queued the whole server behind one write lock)."""
        scopes: List[Optional[str]] = [None] if business_ids is None else sorted({b for b in business_ids if b})
        moved: List[tuple] = []
        due: List[Dict[str, Any]] = []
        owners: Dict[str, Any] = {}
        waited: List[tuple] = []
        for scope in scopes:
            # Look first WITHOUT the write lock (load test 2026-12-19, 400 people: every buyer's look queued behind the
            # one writer though nearly every look changes nothing). Only when something is due does it lock and redo
            # the same steps; the locked pass decides, the look only saves the wait.
            if business_ids is not None and not self._anything_due(scope):
                continue
            with self.store._tx(wait) as conn:
                self.lapse_awaiting(conn, scope)
                waited += pay_when.lapse(self, conn, scope)
                moved += self._auto_steps(conn, scope)
                got = self._escalate(conn, scope)
                due += got
                owners.update({d["id"]: (conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?",
                                                      (d["business_id"],)).fetchone() or [None])[0] for d in got})
        for d in due:
            if owners.get(d["id"]):
                self._push([owners[d["id"]]], "ఆర్డర్ వేచి ఉంది · Order waiting", "ఒక నిమిషం అయింది, ఎవరూ ఒప్పుకోలేదు",
                           f"/desk/{d['business_id']}", f"desk:{d['id']}:late")
        self._after_auto(moved)
        pay_when.after_lapse(self, waited)
        return len(due)

    def _anything_due(self, scope: Optional[str]) -> bool:
        """Could the locked pass of ``escalate_due`` change anything for this shop? A read-only look (WAL: readers never
        wait for the writer) at the same rows its three steps read. It may say yes when the locked pass then finds
        nothing (a ready parcel waiting on a pack check, a bill not paid yet); it never says no when one would move."""
        now = self._now()
        where = " AND business_id = ?" if scope else ""
        args: List[Any] = [scope] if scope else []
        sql = ("SELECT 1 FROM pos_desk_orders WHERE ("
               "(stage = 'awaiting_pay' AND placed_at <= ?)"
               " OR (stage = 'placed' AND escalated_at IS NULL AND placed_at <= ?)"
               " OR (updated_at >= ? AND (stage IN ('accepted', 'preparing', 'ready', 'packed')"
               " OR (stage IN ('served', 'handed', 'delivered') AND COALESCE(invoice_id, '') != ''))))" + where + " LIMIT 1")
        params = [(now - HOLD_AWAITING).isoformat(), (now - ESCALATE_AFTER).isoformat(), (now - AUTO_WINDOW).isoformat()] + args
        with closing(self.store._connect()) as conn:
            return conn.execute(sql, params).fetchone() is not None

    # ------------------------------------------------------------------ customer side
    def _open_shops(self, user: str, order_id: str = "") -> List[str]:
        """The shops of this buyer's orders that can still move (read only, no lock)."""
        with closing(self.store._connect()) as conn:
            if order_id:
                rows = conn.execute("SELECT business_id FROM pos_desk_orders WHERE id = ? AND customer_user = ?",
                                    (order_id, user)).fetchall()
            else:
                rows = conn.execute("SELECT DISTINCT business_id FROM pos_desk_orders WHERE customer_user = ? AND stage NOT IN"
                                    " ('done', 'cancelled', 'rejected') ORDER BY placed_at DESC LIMIT 20", (user,)).fetchall()
        return [r["business_id"] for r in rows]

    def mine(self, user: str) -> List[Dict[str, Any]]:
        self._move_on(self._open_shops(user))
        with self.store._connect() as conn:
            rows = [dict(r) for r in conn.execute("SELECT * FROM pos_desk_orders WHERE customer_user = ? ORDER BY placed_at DESC"
                                                  " LIMIT 20", (user,))]
            return [self._view(conn, r, user) for r in rows]

    def view_mine(self, user: str, order_id: str) -> Dict[str, Any]:
        self._move_on(self._open_shops(user, order_id))
        self._ask_first(order_id)
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND customer_user = ?", (order_id, user)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            return self._view(conn, dict(row), user)

    def cancel_mine(self, user: str, order_id: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND customer_user = ?", (order_id, user)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            from app.services.pos_print import job_row

            job = job_row(conn, order_id)
            open_print = job is not None and row["stage"] == "accepted" and not job["sent_at"] and not job["billed_at"]
            pay = pay_when.request_of(conn, order_id)
            # a pay-first order nobody paid yet can be left free, any time before the money (owner 2026-12-22)
            open_first = (row["stage"] == "accepted" and pay_when.unpaid(conn, row) and not row["pay_said_at"]
                          and not (pay is not None and pay["status"] == "matched")
                          and not pay_when.received_paise(conn, row["invoice_id"]))
            if row["stage"] not in ("placed", "awaiting_pay") and not open_print and not open_first:
                raise PosError(409, "stage", "The shop already accepted this order. Ask the shop to cancel it.")
            conn.execute("UPDATE pos_desk_orders SET stage = 'cancelled', updated_at = ? WHERE id = ?", (self._now().isoformat(), order_id))
            self._event(conn, order_id, row["business_id"], "cancelled", user, "cancelled by the customer")
            online_plans.stage_changed(conn, row, "cancelled", self._now())
            if open_first:
                pay_when.close_request(conn, order_id, self._now().isoformat())
            view = self._view(conn, dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()), user)
        if open_first:
            pay_when.void_bill(self, dict(row), "cancelled by the customer before paying")
            with self.store._connect() as conn:
                deciders = self._targets(conn, row["business_id"], "new")
            self._push(deciders, "కస్టమర్ రద్దు చేశారు · Cancelled", f"#{order_id[-5:]} · డబ్బు కట్టలేదు (not paid)",
                       f"/desk/{row['business_id']}", f"desk:{order_id}:firstcancel")
        if job is not None and self.printer is not None:
            self.printer.on_closed(order_id, "cancelled")
            with self.store._connect() as conn:
                view = self._view(conn, dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()), user)
        return view

    def set_pay_choice(self, user: str, order_id: str, choice: str) -> Dict[str, Any]:
        """Owner 2026-11-18: the customer chooses cash or online. Cash = the shop collects it at the counter / table;
        nothing is marked paid here (the cashier still records the money). The floor staff are told once."""
        if choice not in ("cash", "online"):
            raise PosError(400, "choice", "choice must be cash or online.")
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND customer_user = ?", (order_id, user)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            if row["stage"] in ("rejected", "cancelled"):
                raise PosError(409, "stage", "This order is closed.")
            changed = (row["pay_choice"] if "pay_choice" in row.keys() else "") != choice
            conn.execute("UPDATE pos_desk_orders SET pay_choice = ?, updated_at = ? WHERE id = ?",
                         (choice, self._now().isoformat(), order_id))
            table = conn.execute("SELECT name FROM pos_tables WHERE id = ?", (row["table_id"],)).fetchone() \
                if row["table_id"] else None
            staff = self._staff_users(conn, row["business_id"]) if changed and choice == "cash" else []
            out = self._view(conn, dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()), user)
        if changed:
            shop_changed(row["business_id"])
        if staff:
            where = f"{table['name']} · " if table else ""
            self._push(staff, "💵 క్యాష్ కడతారు · Cash", f"{where}{row['customer_name'] or ''} {_rupees(out['estimate_paise'])}".strip(),
                       f"/desk/{row['business_id']}", f"desk:{order_id}:paycash")
        return out

    # ------------------------------------------------------------------ staff side
    def _look_again(self, business_id: str) -> bool:
        """The steps that go by themselves are counted in minutes: opening the page moves them at most every ``STEPS_EVERY``. It took
        the database for writing on every look of every phone, so the live orders stood still while one save was slow (full audit
        2026-12-28); the job ``desk_escalate`` does the same steps when nobody looks."""
        now = self._now()
        last = self._looked.get(business_id)
        if last is not None and timedelta(0) <= now - last < STEPS_EVERY:
            return False
        self._looked[business_id] = now
        return True

    def orders(self, business_id: str, user: str, lane: str = "active") -> Dict[str, Any]:
        """lane: active (everything running), new, kitchen, ready, delivery, done."""
        with self.store._connect() as conn:
            role = self._floor(conn, business_id, user, delivery_ok=True)
        if self._look_again(business_id) and self._anything_due(business_id):
            moved = []
            try:
                with self.store._tx(wait=False) as conn:
                    self._escalate(conn, business_id)
                    moved = self._auto_steps(conn, business_id)
            except PosStore.SomebodySaves:
                self._looked.pop(business_id, None)
            self._after_auto(moved)
        with self.store._connect() as conn:
            # The stage is asked in the question itself: the newest 300 orders of any kind were read before, so on a busy day an order
            # still waiting for its yes left the page behind 300 finished ones, and the count said 0 (full audit 2026-12-28).
            sql, args = "FROM pos_desk_orders WHERE business_id = ? AND stage != 'awaiting_pay'", [business_id]  # not the shop's until the money is held
            if role == "delivery":  # a delivery person sees only the orders assigned to them (== _is_mine)
                sql += " AND kind = 'delivery' AND COALESCE(assignee_user, '') = ?"
                args.append(user)
            counts = {k: 0 for k in LANES}
            for r in conn.execute(f"SELECT stage, kind, COUNT(*) AS n {sql} GROUP BY stage, kind", args):
                for k, (stages, kind) in LANES.items():
                    if r["stage"] in stages and kind in ("", r["kind"]):
                        counts[k] += int(r["n"])
            stages, kind = LANES.get(lane, LANES["active"])
            whole = counts.get(lane, counts["active"])
            rows = [dict(r) for r in conn.execute(  # when there are too many: those that still need the shop's hand first
                f"SELECT * {sql} AND stage IN ({','.join('?' * len(stages))})" + (" AND kind = ?" if kind else "")
                + " ORDER BY stage IN ('placed', 'accepting', 'accepted', 'preparing') DESC, placed_at DESC LIMIT ?",
                (*args, *stages, *([kind] if kind else []), ORDERS_MOST))]
            rows.sort(key=lambda r: r["placed_at"], reverse=True)
            counts["done"] = min(counts["done"], ORDERS_MOST)  # finished ones: the newest, as before
            may = self._may_share(conn, business_id, user, role)
            out = {"orders": [self._for_role(self._view(conn, r, user, staff=True), user, may) for r in rows], "counts": counts,
                   "more": whole > len(rows)}
            # Many orders of new numbers from the web link: are they real? Asked of the people who may turn an order down.
            if counts["new"] + counts["kitchen"] >= link_orders.ASK_AFTER and any(
                    p["id"] == user and p.get("accepts_orders") for p in self._people(conn, business_id)):
                out["link_ask"] = link_orders.question(conn, business_id)
            return out

    def order(self, business_id: str, user: str, order_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            role = self._floor(conn, business_id, user, delivery_ok=True)
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None or row["stage"] == "awaiting_pay" or (role == "delivery" and not self._is_mine(dict(row), user)):
                raise PosError(404, "order", "Order not found.")
            return self._for_role(self._view(conn, dict(row), user, staff=True), user, self._may_share(conn, business_id, user, role))

    def _may_share(self, conn: sqlite3.Connection, business_id: str, user: str, role: str) -> bool:
        return role != "delivery" and "sell" in self.store.permissions_of(conn, business_id, user, role)

    @staticmethod
    def _for_role(out: Dict[str, Any], user: str, may: bool) -> Dict[str, Any]:
        """The tracking link and its code are the CUSTOMER's voice: only who sends them to him gets them, and never the person who
        carries this parcel, whatever his role (a waiter who took it read the code here, full audit 2026-12-28)."""
        if not may or out.get("assignee_user") == user:
            out["track"] = None
        return out

    @staticmethod
    def _is_mine(row: Dict[str, Any], user: str) -> bool:
        """A delivery person's own order: a delivery order assigned to them."""
        return row["kind"] == "delivery" and (row.get("assignee_user") or "") == user

    def _set_stage(self, conn: sqlite3.Connection, row: Dict[str, Any], stage: str, actor: str, note: str = "",
                   **fields: Any) -> None:
        now = self._now().isoformat()
        sets = ", ".join(["stage = ?", "updated_at = ?"] + [f"{k} = ?" for k in fields])
        conn.execute(f"UPDATE pos_desk_orders SET {sets} WHERE id = ?", (stage, now, *fields.values(), row["id"]))
        self._event(conn, row["id"], row["business_id"], stage, actor, note)
        online_plans.stage_changed(conn, row, stage, self._now())

    def _tell_customer(self, row: Dict[str, Any], stage: str, extra: str = "") -> None:
        if not row.get("customer_user"):
            return
        en, te = STAGE_TEXT[stage]
        from app.services import pos_print

        with self.store._connect() as conn:
            job = pos_print.job_row(conn, row["id"])
        words = pos_print.stage_words(job, stage, int(job["token"] or 0)) if job is not None else None
        if words:
            en, te = words
        title = f"{te.split('.')[0]}" if stage not in _THANKS else te
        self._push([row["customer_user"]], title[:70], (extra or en)[:160], f"/order-desk/track/{row['id']}", f"desk:{row['id']}:{stage}")

    def confirm(self, business_id: str, user: str, order_id: str, decisions: Optional[Dict[str, bool]] = None,
                note: str = "", counter: bool = False) -> Dict[str, Any]:
        """The kitchen's yes/no per item. Yes for all (or some) -> the order is accepted and a real KOT is cut; an item
        the kitchen cannot make is sold out for today and the customer is told which. Nothing left -> rejected."""
        decisions = decisions or {}
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            # ``counter``: the staff member took this order from the customer in front of them -- nobody else has to say yes.
            if not (counter and row is not None and row["source"] == "counter"):
                self._may_accept(conn, business_id, user)
            if row is None:
                raise PosError(404, "order", "Order not found.")
            row = dict(row)
            if row["stage"] != "placed":
                raise PosError(409, "stage", "This order was already answered.")
            # claim it in this transaction: two people tapping Accept together make ONE acceptance (one event, one KOT)
            claimed = conn.execute("UPDATE pos_desk_orders SET stage = 'accepting', updated_at = ? WHERE id = ? AND stage = 'placed'",
                                   (self._now().isoformat(), order_id)).rowcount
            if not claimed:
                raise PosError(409, "stage", "This order was already answered.")
            items = json.loads(row["items_json"])
            kept, dropped = [], []
            for i in items:
                if i.get("fee") or (i.get("status") != "unavailable" and decisions.get(i.get("extra_of") or i["product_id"], True)):
                    i["status"] = "ok"
                    kept.append(i)
                else:
                    i["status"] = "unavailable"
                    if i.get("extra_of"):  # an egg goes with its biryani; it is no item of its own
                        continue
                    dropped.append(i)
                    conn.execute("UPDATE pos_products SET sold_out_on = ? WHERE id = ? AND business_id = ?",
                                 (self._today(), i["product_id"], business_id))
            if all(i.get("fee") for i in kept):  # nothing to bring: no charge for bringing it
                kept = []
            conn.execute("UPDATE pos_desk_orders SET items_json = ? WHERE id = ?", (json.dumps(items), order_id))
            if dropped and row.get("bill_paise"):
                conn.execute("UPDATE pos_desk_orders SET bill_paise = ? WHERE id = ?",
                             (self._bill_total(conn, business_id, items, row["kind"], row["source"]), order_id))
            owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["owner_user_id"]
            if not kept:
                self._set_stage(conn, row, "rejected", user, note or "no item available", reason=_clean(note, 160) or "not_available")
        if not kept:
            self._tell_customer(row, "rejected", "ఈ ఐటమ్స్ ఇప్పుడు లేవు (these items are finished)")
            if self.printer is not None:
                self.printer.on_closed(order_id, "rejected")
            return self.order(business_id, user, order_id)
        if row.get("is_test"):  # nothing was sold: no kitchen ticket, no bill, no stock
            with self.store._tx() as conn:
                self._set_stage(conn, row, "accepted", user, "test order")
            self._tell_customer(row, "accepted")
            return self.order(business_id, user, order_id)
        with self.store._connect() as conn:
            is_print = self._is_print(conn, order_id)
        if is_print:  # QR print: no KOT, no kitchen push, no unpaid bill -- the money / print taps move it
            with self.store._tx() as conn:
                row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
                self._set_stage(conn, row, "accepted", user, note)
                job = conn.execute("SELECT pay_mode FROM pos_print_jobs WHERE order_id = ?", (order_id,)).fetchone()
                if job is not None and job["pay_mode"] == "counter":  # the buyer pays at the counter: print it now
                    conn.execute("UPDATE pos_print_jobs SET print_ok_at = COALESCE(print_ok_at, ?), print_ok_by ="
                                 " COALESCE(print_ok_by, ?) WHERE order_id = ?", (self._now().isoformat(), user, order_id))
            self._tell_customer(row, "accepted")
            if self.printer is not None:
                self.printer._became_ready(business_id, order_id)
            return self.order(business_id, user, order_id)
        # the real POS order + KOT, made as the owner (a system action; the actor is in the desk timeline)
        try:
            pos_order = self.restaurant.open_order(business_id, owner, {"kind": row["kind"], "table_id": row["table_id"],
                                                                        "notes": f"desk {order_id}"})
            self.restaurant.add_items(business_id, owner, pos_order["id"], [
                {"product_id": i["product_id"], "qty_milli": i["qty_milli"], "note": i.get("note", ""),
                 "client_txn_id": self._line_txn(order_id, kept, n)} for n, i in enumerate(kept) if not i.get("fee")])
            self.restaurant.send_kot(business_id, owner, pos_order["id"])
            fee = [i for i in kept if i.get("fee")]
            if fee:  # on the bill, never on the kitchen's ticket
                self.restaurant.add_items(business_id, owner, pos_order["id"], [
                    {"product_id": i["product_id"], "qty_milli": i["qty_milli"], "client_txn_id": f"{order_id}:{i['product_id']}"} for i in fee])
                with self.store._tx() as conn:
                    conn.execute("UPDATE pos_order_items SET status = 'sent' WHERE order_id = ? AND status = 'pending'", (pos_order["id"],))
        except Exception:
            with self.store._tx() as conn:  # nothing was accepted: back to waiting
                conn.execute("UPDATE pos_desk_orders SET stage = 'placed' WHERE id = ? AND stage = 'accepting'", (order_id,))
            raise
        with self.store._tx() as conn:
            row = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            self._set_stage(conn, row, "accepted", user, note, pos_order_id=pos_order["id"])
            if pay_when.is_first(row):  # the kitchen screen gets the ticket when the money is in
                conn.execute("UPDATE pos_kots SET status = 'held' WHERE order_id = ? AND status = 'new'", (pos_order["id"],))
        names = ", ".join(i["name"] for i in dropped)
        self._tell_customer(row, "accepted", (f"లేనివి: {names}. " if names else "") + STAGE_TEXT["accepted"][1])
        self._bill_on_accept(business_id, owner, row)
        if pay_when.is_first(row):
            self._ask_first(order_id)
            with self.store._connect() as conn:
                still = pay_when.is_first(conn.execute("SELECT pay_when FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone())
            if still:
                return self.order(business_id, user, order_id)
            self._release_kot(row)
        self._tell_kitchen(business_id, user, order_id, kept)
        return self.order(business_id, user, order_id)

    @staticmethod
    def _line_txn(order_id: str, lines: List[Dict[str, Any]], n: int) -> str:
        """One item in two ways (a full with egg, a single) is two lines: each needs a name of its own, or the second is taken
        for the first one sent again."""
        pid = lines[n]["product_id"]
        before = sum(1 for i in lines[:n] if i["product_id"] == pid)
        return f"{order_id}:{pid}" + (f":{before}" if before else "")

    def _release_kot(self, row: Dict[str, Any]) -> None:
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_kots SET status = 'new', updated_at = ? WHERE order_id = (SELECT pos_order_id FROM"
                         " pos_desk_orders WHERE id = ?) AND status = 'held'", (self._now().isoformat(), row["id"]))

    def _ask_first(self, order_id: str) -> None:
        try:
            pay_when.ask_money(self, order_id)
        except Exception:
            logging.getLogger(__name__).exception("desk: pay-first request failed for %s", order_id)

    def money_came(self, business_id: str, order_id: str, amount_paise: int, txn: str = "", user: str = "") -> None:
        """The shop said the money of this order came by UPI: it goes on the order's own bill, never more than is due."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                return
            due = pay_when.due_paise(conn, row["invoice_id"])
            owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["owner_user_id"]
        if due:
            self.bill(business_id, user or owner, order_id, [{"method": "upi", "amount_paise": min(int(amount_paise), due)}], txn)

    def said_paid(self, user: str, order_id: str) -> Dict[str, Any]:
        """The buyer's "కట్టాను": the shop is asked once; the order does not lapse while the shop has not answered."""
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND customer_user = ?", (order_id, user)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            # Any order whose money is still due, not only a pay-first one (2026-12-26: a customer who had paid by UPI was told nothing was due).
            due = pay_when.due_paise(conn, row["invoice_id"])
            if row["stage"] in ("placed", "accepting", "rejected", "cancelled") or due == 0:
                raise PosError(409, "stage", "There is nothing to pay on this order now.")
            again = bool(row["pay_said_at"])
            conn.execute("UPDATE pos_desk_orders SET pay_said_at = COALESCE(pay_said_at, ?) WHERE id = ?",
                         (self._now().isoformat(), order_id))
            amount = pay_when.view(conn, row)["pay_first"]["amount_paise"] if pay_when.is_first(row) else 100 if row["is_test"] else due or int(row["bill_paise"] or 0)
            people = self._targets(conn, row["business_id"], "new")
        if not again:
            self._push(people, f"{pay_when.rupees(amount)} వచ్చిందా? · Did it come?", f"#{order_id[-5:]} కస్టమర్ కట్టానన్నారు. బ్యాంక్‌లో చూసి చెప్పండి",
                       f"/desk/{row['business_id']}", f"desk:{order_id}:saidpaid:{self._now().isoformat()[:16]}")
        return self.view_mine(user, order_id)

    def pay_answer(self, business_id: str, user: str, order_id: str, answer: str) -> Dict[str, Any]:
        """The shop's one tap on a pay-first order: yes (I saw the money) | no (it did not come) | later (send it, money
        later: a customer the shop trusts) | returned (a turned-down order: the money went back)."""
        if answer not in ("yes", "no", "later", "returned"):
            raise PosError(400, "answer", "answer must be yes, no, later or returned.")
        now = self._now()
        claimed = False
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "collect")
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            row = dict(row)
            if row["refund_state"] == "claimed" and answer in ("yes", "no"):
                claimed = True
            elif answer == "returned":
                if row["refund_state"] != "owed":
                    raise PosError(409, "refund", "Nothing has to go back on this order.")
                conn.execute("UPDATE pos_desk_orders SET refund_state = 'returned', updated_at = ? WHERE id = ?",
                             (now.isoformat(), order_id))
                self._event(conn, order_id, business_id, row["stage"], user, "డబ్బు తిరిగి ఇచ్చాం (money returned)")
                online_plans.money_returned(conn, order_id, now)
            else:
                if row["stage"] in ("placed", "rejected", "cancelled", "done"):
                    raise PosError(409, "stage", "This order is closed.")
                if not pay_when.unpaid(conn, row):
                    return self._view(conn, row, user, staff=True)
                request = pay_when.request_of(conn, order_id)
                due = int(pay_when.due_paise(conn, row["invoice_id"]) or 0)
                if answer == "no":
                    conn.execute("UPDATE pos_desk_orders SET pay_said_at = NULL, pay_by = ? WHERE id = ?",
                                 ((now + pay_when.PAY_WINDOW).isoformat(), order_id))
                    if request is not None and request["status"] == "matched":
                        conn.execute("UPDATE pos_payment_requests SET status = 'pending', matched_event_id = NULL, updated_at = ?"
                                     " WHERE id = ?", (now.isoformat(), request["id"]))
                    self._event(conn, order_id, business_id, row["stage"], user, "డబ్బు రాలేదు (money not seen)")
                elif answer == "later":
                    conn.execute("UPDATE pos_desk_orders SET pay_when = '', pay_by = NULL, updated_at = ? WHERE id = ?",
                                 (now.isoformat(), order_id))
                    pay_when.close_request(conn, order_id, now.isoformat())
                    self._event(conn, order_id, business_id, row["stage"], user, "డబ్బు తర్వాత, పంపమన్నారు (send it, money later)")
        track = f"/order-desk/track/{order_id}"
        if claimed:
            self.claim_answer(business_id, order_id, answer == "yes", actor=user)
        elif answer == "returned":
            pay_when.void_bill(self, row, "order turned down, money returned")
            self._push([row["customer_user"]], f"షాప్ {pay_when.rupees(int(row['refund_paise'] or 0))} తిరిగి ఇచ్చింది · Returned",
                       "మీ బ్యాంక్‌లో చూసుకోండి.", track, f"desk:{order_id}:returned")
        elif answer == "no":
            self._push([row["customer_user"]], "షాప్‌కి డబ్బు ఇంకా రాలేదు · Not received",
                       "మీ UPI యాప్‌లో చూడండి. కట్టి ఉంటే షాప్‌కి కాల్ చేయండి.", track, f"desk:{order_id}:notcame:{now.isoformat()[:16]}")
        elif answer == "later":
            self._release_kot(row)
            self._push([row["customer_user"]], "డబ్బు తర్వాత కట్టవచ్చు · Pay later", "షాప్ మీ ఆర్డర్ మొదలుపెట్టింది.", track, f"desk:{order_id}:paylater")
            self._tell_kitchen(business_id, user, order_id, [i for i in json.loads(row["items_json"]) if i.get("status") != "unavailable"])
        else:
            if request is not None and self.collect is not None:
                self.collect.decide_request(business_id, user, request["id"], "confirm", checked_bank=True)
            self.money_came(business_id, order_id, due, f"orderyes-{order_id}"[:64], user)
        shop_changed(business_id)
        return self.order(business_id, user, order_id)

    def claim_answer(self, business_id: str, order_id: str, came: bool, amount_paise: int = 0, actor: str = "") -> int:
        """A turned-down order whose customer said "I paid": it came -> the shop owes it (-> how much); it did not -> the bill is
        voided. Also asked by an ASKODOX person who looked at both sides (order_care.py)."""
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None or row["stage"] not in ("rejected", "cancelled") or row["refund_state"] not in ("claimed", "denied"):
                raise PosError(409, "changed", "This changed. Look once more.")
            row = dict(row)
            top = int(row["refund_paise"] or 0)
            amount = min(int(amount_paise or 0) or top, top)
            conn.execute("UPDATE pos_desk_orders SET refund_state = ?, refund_paise = ?, updated_at = ? WHERE id = ?",
                         ("owed" if came else "denied", amount if came else top, self._now().isoformat(), order_id))
            self._event(conn, order_id, business_id, row["stage"], actor or "system",
                        "డబ్బు వచ్చింది, తిరిగి ఇవ్వాలి (money came, to return)" if came else "డబ్బు రాలేదు (money not seen)")
            due = int(pay_when.due_paise(conn, row["invoice_id"]) or 0)
            owner = conn.execute("SELECT owner_user_id FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["owner_user_id"]
        track = f"/order-desk/track/{order_id}"
        if came:
            if due:  # into the books, so that giving it back is in the books too
                try:
                    self.bills.settle(business_id, owner, row["invoice_id"], "upi", min(amount, due), f"claim-{order_id}"[:64])
                except PosError:
                    logger.exception("desk: claimed money of %s not booked", order_id)
            self._push([row["customer_user"]], f"షాప్ మీకు {pay_when.rupees(amount)} తిరిగి ఇవ్వాలి · To be returned",
                       "మీ డబ్బు వచ్చిందని షాప్ చెప్పింది.", track, f"desk:{order_id}:claimyes")
            return amount
        pay_when.void_bill(self, row, "order turned down")
        self._push([row["customer_user"]], "షాప్‌కి మీ డబ్బు కనిపించలేదట · Not received", "మీ UPI యాప్‌లో చూడండి. కట్టి ఉంటే చెప్పండి, ASKODOX మనిషి చూస్తారు.",
                   track, f"desk:{order_id}:claimno")
        return 0

    def _tell_kitchen(self, business_id: str, user: str, order_id: str, kept: List[Dict[str, Any]]) -> None:
        with self.store._connect() as conn:  # the kitchen people the owner chose (or the kitchen role) hear it now
            kitchen = self._targets(conn, business_id, "kitchen")
            biz = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        # a food shop's order goes to its kitchen; a kirana / pharmacy / any other shop's order is packed, not cooked
        cooks = ((biz["template"] if biz else "") or "") in KITCHEN_TEMPLATES
        self._push([u for u in kitchen if u != user],
                   "వంటగదికి ఆర్డర్ · Kitchen order" if cooks else "ఆర్డర్ సిద్ధం చేయండి · Get the order ready",
                   ", ".join(f"{i['name']} ×{i['qty_milli'] // 1000}" for i in kept)[:140], f"/desk/{business_id}", f"desk:{order_id}:kitchen")

    def _bill_on_accept(self, business_id: str, owner: str, row: Dict[str, Any]) -> None:
        """Owner 2026-11-16: a parcel / delivery order placed from the customer's app is BILLED the moment the shop accepts
        it -- unpaid, on that customer -- so the bill with its Pay button reaches their app at once. Dine-in is billed at
        the end (more may be ordered at the table). A problem here never undoes the acceptance; the cashier can still
        bill by hand."""
        if row["kind"] == "dine_in" or not row["customer_user"] or row.get("invoice_id"):
            return
        try:
            from app.services.pos_quick_bill import PosQuickBill

            phone = row["customer_phone"] or phone_key(row["customer_user"])
            customer_id = PosQuickBill(self.store)._customer(business_id, owner, {"name": row["customer_name"], "phone": phone})
            self.bill(business_id, owner, row["id"], payments=[], customer_id=customer_id)
        except Exception:
            import logging

            logging.getLogger(__name__).exception("desk: bill on accept failed for %s", row["id"])

    def reject(self, business_id: str, user: str, order_id: str, reason: str, only_waiting: bool = False) -> Dict[str, Any]:
        """``only_waiting`` = one of many turned down together (link_orders.py): not one that was taken or paid meanwhile."""
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            row = dict(row)
            if only_waiting and not link_orders.still_waits(conn, row):
                raise PosError(409, "stage", "This order is already closed.")
            if row["stage"] in ("placed", "accepting"):  # turning a NEW order down = answering it
                self._may_accept(conn, business_id, user)
            if row["stage"] in CLOSED:
                raise PosError(409, "stage", "This order is already closed.")
            self._set_stage(conn, row, "rejected", user, reason, reason=_clean(reason, 160))
            # Owner 2026-12-22: money already taken must go back, and both sides are told who owes it to whom.
            back = pay_when.received_paise(conn, row.get("invoice_id"))
            # Owner 2026-12-26: money the customer says he paid, but the shop never looked, is not forgotten: the shop is asked.
            said = 0 if back else pay_when.said_paise(conn, row)
            pay_when.close_request(conn, order_id, self._now().isoformat())
            if back or said:
                conn.execute("UPDATE pos_desk_orders SET refund_state = ?, refund_paise = ? WHERE id = ?",
                             ("owed" if back else "claimed", back or said, order_id))
            people = self._targets(conn, business_id, "new") if said else []
        if not back and not said:
            pay_when.void_bill(self, row, "order turned down")
        self._tell_customer(row, "rejected", ((f"షాప్ మీకు {pay_when.rupees(back)} తిరిగి ఇవ్వాలి. " if back else
                                               f"మీరు కట్టిన {pay_when.rupees(said)} వచ్చిందా అని షాపుని అడిగాం. " if said else "") + _clean(reason, 120)))
        if said:
            self._push(people, f"{pay_when.rupees(said)} వచ్చిందా? · Did it come?", f"#{order_id[-5:]} రద్దు చేశారు. కస్టమర్ కట్టానన్నారు. బ్యాంక్‌లో చూసి చెప్పండి",
                       f"/desk/{business_id}", f"desk:{order_id}:claimed")
        if self.printer is not None:
            self.printer.on_closed(order_id, "rejected")
        return self.order(business_id, user, order_id)

    def advance(self, business_id: str, user: str, order_id: str, stage: str, assignee: str = "",
                assignee_user: str = "", courier: str = "", awb: str = "") -> Dict[str, Any]:
        """Forward only along this order's own lane; 'preparing' may be skipped. A delivery order may go out by courier
        (owner 2026-12-04): the courier's name + its AWB number stand in for the delivery person."""
        courier, awb = courier_track.courier_name(courier), courier_track.clean_awb(awb)
        if courier and not awb and stage == "out_for_delivery":
            raise PosError(400, "awb", "Type the AWB / consignment number from the courier receipt.")
        if awb and not courier:
            raise PosError(400, "courier", "Say which courier it went by.")
        if courier and awb and not _clean(assignee, 40):
            assignee = courier
        try:
            with self.store._tx() as conn:
                role = self._floor(conn, business_id, user, delivery_ok=True)
                row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
                if row is None or (role == "delivery" and not self._is_mine(dict(row), user)):
                    raise PosError(404, "order", "Order not found.")
                row = dict(row)
                if role == "delivery" and stage not in ("out_for_delivery", "delivered"):
                    raise PosError(403, "permission", "A delivery person can only mark an order out for delivery or delivered.")
                if _clean(assignee_user, 60) and role != "delivery":
                    self._assign_user(conn, row, _clean(assignee_user, 60))
                    row["assignee_user"] = _clean(assignee_user, 60)
                flow = FLOWS[row["kind"]]
                if self._is_print(conn, order_id):
                    # QR print: preparing only by a claim, ready only by "printed"; a tap here hands over / closes
                    flow = ("placed", "accepted", "preparing", "ready", "handed", "done")
                    if stage not in ("handed", "done") and row["stage"] != stage:
                        raise PosError(409, "stage", "ప్రింట్ ఆర్డర్: 'ప్రింట్ చేయి' / 'ప్రింట్ అయింది' బటన్లు వాడండి.")
                if row["stage"] == stage and stage in _GOT_IT_OR_DONE:  # already there (moved by itself when the money came in): no error
                    raise _SameStage()
                if row["stage"] in CLOSED or row["stage"] == "placed":
                    raise PosError(409, "stage", "Accept the order first." if row["stage"] == "placed" else "This order is closed.")
                if stage not in flow or flow.index(stage) <= flow.index(row["stage"]):
                    raise PosError(409, "stage", f"A {row['stage']} order cannot go to {stage}.")
                expected = flow[flow.index(row["stage"]) + 1]
                # Owner 2026-12-16: "I gave it" is ONE tap -- a parcel / delivery may leave straight from the kitchen.
                leaves = stage in ("handed", "out_for_delivery") and expected != stage and not self._is_print(conn, order_id)
                if stage != expected and not leaves and not (row["stage"] == "accepted" and stage == "ready"):
                    raise PosError(409, "stage", f"Next step is {expected}.")
                if stage in pos_pack_check.LEAVING and pos_pack_check.blocked(conn, order_id):
                    raise PosError(409, "pack_no", "The customer said no to the packing photo. Fix it and send a new photo first.")
                if stage in pay_when.LEAVING:
                    pay_when.gate(conn, row)
                if stage == "done" and not row["invoice_id"]:
                    raise PosError(409, "bill", "Make the bill before closing the order.")
                if stage == "out_for_delivery" and not (_clean(assignee, 40) or row["assignee"]):
                    raise PosError(400, "assignee", "Say who is taking it (delivery person's name).")
                fields: Dict[str, Any] = {}
                if _clean(assignee, 40):
                    fields["assignee"] = _clean(assignee, 40)
                if courier and awb:
                    if row["kind"] != "delivery":
                        raise PosError(409, "kind", "Only a delivery order goes by courier.")
                    fields.update(courier=courier, awb=awb)
                if stage in ("delivered", "handed", "served", "done") and not row.get("delivered_at"):
                    fields["delivered_at"] = self._now().isoformat()  # the return window + safe-pay release start here
                self._set_stage(conn, row, stage, user, **fields)
                self._sync_kot(conn, row, "ready" if leaves else stage)  # keep the kitchen display in step
            if stage in ("ready", "out_for_delivery") or stage in _THANKS:
                extra = f"{fields.get('assignee', row['assignee'])} తీసుకొస్తున్నారు" if stage == "out_for_delivery" else ""
                if stage == "out_for_delivery" and fields.get("awb"):
                    extra = f"{fields['courier']} కొరియర్‌లో పంపారు · AWB {fields['awb']}"
                self._tell_customer(row, stage, extra)
            self._tell_staff_step(row, stage, user)
        except _SameStage:
            pass
        return self.order(business_id, user, order_id)

    def set_courier(self, business_id: str, user: str, order_id: str, courier: str, awb: str) -> Dict[str, Any]:
        """Owner 2026-12-04: the courier name / AWB typed (or fixed) after the parcel left. A packed delivery order goes
        out with it; one already on the way or delivered just gets the number. The customer is told."""
        courier, awb = courier_track.courier_name(courier), courier_track.clean_awb(awb)
        if not courier or not awb:
            raise PosError(400, "awb", "Give the courier's name and the AWB / consignment number.")
        with self.store._tx() as conn:
            role = self._floor(conn, business_id, user)
            if role == "delivery":
                raise PosError(403, "permission", "Only the shop sets the courier details.")
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            row = dict(row)
            if row["kind"] != "delivery":
                raise PosError(409, "kind", "Only a delivery order goes by courier.")
            if row["stage"] not in ("packed", "ready", "out_for_delivery", "delivered", "done"):
                raise PosError(409, "stage", "Pack the order first.")
            if row["stage"] in ("packed", "ready"):
                pay_when.gate(conn, row)
                self._set_stage(conn, row, "out_for_delivery", user, f"{courier} {awb}", courier=courier, awb=awb,
                                assignee=row["assignee"] or courier)
            else:
                conn.execute("UPDATE pos_desk_orders SET courier = ?, awb = ?, updated_at = ? WHERE id = ?",
                             (courier, awb, self._now().isoformat(), order_id))
                self._event(conn, order_id, business_id, row["stage"], user, f"{courier} {awb}")
        self._tell_customer(row, "out_for_delivery" if row["stage"] in ("packed", "ready", "out_for_delivery") else row["stage"],
                            f"{courier} కొరియర్‌లో పంపారు · AWB {awb}")
        return self.order(business_id, user, order_id)

    def _tell_staff_step(self, row: Dict[str, Any], stage: str, actor: str) -> None:
        """The next person hears it: the one the order is assigned to; otherwise ready -> waiter (dine-in) / cashier
        (takeaway), packed delivery -> the delivery people. Never the whole team."""
        biz, kind = row["business_id"], row["kind"]
        with self.store._connect() as conn:
            fresh = conn.execute("SELECT assignee_user FROM pos_desk_orders WHERE id = ?", (row["id"],)).fetchone()
            assigned = (fresh["assignee_user"] if fresh else "") or ""
            if stage == "ready" and kind in ("dine_in", "takeaway"):
                who, title = self._targets(conn, biz, "ready"), ("వడ్డించండి · Ready to serve" if kind == "dine_in" else "సిద్ధం — ఇవ్వండి · Ready for pickup")
            elif stage == "packed" and kind == "delivery":
                who, title = self._targets(conn, biz, "delivery"), "డెలివరీకి సిద్ధం · Ready for delivery"
            else:
                return
        if assigned:
            who = [assigned]
        self._push([u for u in who if u != actor], title, f"#{row['id'][-5:]}", f"/desk/{biz}", f"desk:{row['id']}:{stage}:step")

    def bill(self, business_id: str, user: str, order_id: str, payments: Optional[List[Dict[str, Any]]] = None,
             client_txn_id: str = "", customer_id: Optional[str] = None,
             pay_full: Optional[Dict[str, str]] = None) -> Dict[str, Any]:
        """Bill through the POS core (GST only if the shop is registered). ``payments`` are the cashier's confirmation of
        what was paid; a bill not fully paid needs a ``customer_id`` (the balance goes on that customer's credit)."""
        with self.store._connect() as conn:
            role = self._floor(conn, business_id, user)
            if "sell" not in PERMISSIONS[role]:
                raise PosError(403, "permission", f"Your role ({role}) cannot bill.", role=role)
            self.store._require(conn, business_id, user, "sell")  # and the owner's ticks
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            row = dict(row)
            is_print = self._is_print(conn, order_id)
            # Said again after a lost answer: the bill (with what was paid) was made by the first try; the part payment is
            # not a second one on top (full audit 2026-12-28).
            again = conn.execute("SELECT number FROM pos_invoices WHERE id = ? AND client_txn_id = ?",
                                 (row["invoice_id"], _clean(client_txn_id, 64))).fetchone() if row["invoice_id"] and client_txn_id else None
        if row.get("is_test"):
            raise PosError(409, "test_order", "This is a test order: nothing was sold, so no bill is made.")
        if again:
            return {**self.order(business_id, user, order_id), "invoice_number": again["number"]}
        if is_print and not row["invoice_id"] and pay_full is None and self.printer is not None:
            # QR print at the counter: a bill is made only when the money is taken, paid in full, walk-in
            method = str(((payments or [{}])[0] or {}).get("method") or "cash")
            if method not in ("cash", "upi"):
                method = "upi" if method in ("card", "online", "other_upi") else "cash"
            if not payments:
                raise PosError(409, "money_first", "ప్రింట్ ఆర్డర్: డబ్బు తీసుకున్నప్పుడే బిల్ (cash / UPI ఎంచుకోండి).")
            return self.printer.confirm_money(business_id, user, order_id, method)
        if not row["pos_order_id"]:
            raise PosError(409, "stage", "Accept the order before billing it.")
        txn = _clean(client_txn_id, 64) or f"dskbill-{order_id}"
        if row["invoice_id"] and pay_full and not payments:  # "all of it, this way": what is still due on that bill
            payments = [{"method": pay_full.get("method") or "cash", "amount_paise": 0}]
        if row["invoice_id"]:
            # Already billed (on accept, unpaid): what the cashier now took is money received for THAT bill.
            for index, p in enumerate(payments or []):
                left = self.bills.due_of(row["invoice_id"])
                if left <= 0:
                    break
                self.bills.settle(business_id, user, row["invoice_id"], str(p.get("app") or p.get("method") or "cash"),
                                  min(int(p.get("amount_paise") or 0) or left, left), f"{txn}:s{index}"[:64])
            if payments:
                self._money_in(business_id, user, row)
            return self.order(business_id, user, order_id)
        line_discounts: Dict[str, int] = {}
        try:  # agreed prices (pos_bargain.py) come off the bill as line discounts
            items = json.loads(row["items_json"] or "[]")
            if any(i.get("deal_id") for i in items):
                with self.store._connect() as conn:
                    prices = {r["id"]: int(r["price_paise"] or 0) for r in conn.execute(
                        "SELECT id, price_paise FROM pos_products WHERE business_id = ?", (business_id,))}
                line_discounts = pos_bargain.deal_discounts(items, prices)
        except Exception:
            line_discounts = {}
        with self.store._connect() as conn:
            by_app = food_gst.covers(conn, self.store._business_row(conn, business_id), row["kind"], row["source"])
        bill_data = {"client_txn_id": txn, "payments": payments or [], "include_unsent": True, "gst_by_app": by_app,
                     "customer_id": customer_id, "line_discounts": line_discounts}
        if pay_full:  # paid in full by one way (QR print: the owner confirmed the UPI / the counter took it)
            bill_data.update(pay_full_method=pay_full.get("method") or "cash", pay_reference=pay_full.get("reference"))
        result = self.restaurant.bill(business_id, user, row["pos_order_id"], bill_data)
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_desk_orders SET invoice_id = ?, updated_at = ? WHERE id = ?",
                         (result["id"], self._now().isoformat(), order_id))
            self._event(conn, order_id, business_id, row["stage"], user, f"billed {result.get('number', '')}")
        try:  # the customer who ordered in the app sees this bill in "My bills", with Pay
            self.bills.share_to_user(business_id, result["id"], row["customer_user"], user)
        except Exception:
            pass
        if payments or pay_full:  # paid while billing (a table paying after eating, a delivery's cash at the door): it moves on too
            self._money_in(business_id, user, {**row, "invoice_id": result["id"]})
        out = self.order(business_id, user, order_id)
        out["invoice_number"] = result.get("number")
        return out

    def _money_in(self, business_id: str, user: str, row: Dict[str, Any]) -> None:
        """Owner 2026-12-12 ("డబ్బు తీసుకున్నాను" button): money recorded for an order's bill. A ready takeaway paid at the
        counter has been handed over (the buyer is standing there); a delivery whose cash is in has been delivered (the
        money was taken at the door). Then Done once nothing is due -- for every business type."""
        moved: list = []
        with self.store._tx() as conn:
            fresh = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (row["id"],)).fetchone()
            if fresh is None:
                return
            fresh = dict(fresh)
            if fresh["stage"] in ("done", "rejected", "cancelled"):
                return
            first = pay_when.is_first(fresh)
            started = first and bool(fresh["pay_by"]) and not pay_when.unpaid(conn, fresh)
            if started:  # the money of a pay-first order is in: the work starts, the goods are still in the shop
                conn.execute("UPDATE pos_desk_orders SET pay_by = NULL, updated_at = ? WHERE id = ?",
                             (self._now().isoformat(), fresh["id"]))
                self._event(conn, fresh["id"], business_id, fresh["stage"], user, "ముందే డబ్బు అందింది (paid first)")
            if first:
                pass
            elif fresh["kind"] == "takeaway" and fresh["stage"] in ("ready", "packed") \
                    and not pos_pack_check.blocked(conn, row["id"]):
                self._set_stage(conn, fresh, "handed", user, "కౌంటర్‌లో డబ్బు తీసుకున్నారు (paid at the counter)",
                                delivered_at=fresh.get("delivered_at") or self._now().isoformat())
                moved.append(("handed", user))
            elif fresh["kind"] == "delivery" and fresh["stage"] == "out_for_delivery" and self._paid_up(conn, fresh):
                self._set_stage(conn, fresh, "delivered", user, "డోర్ దగ్గర డబ్బు తీసుకున్నారు (paid at the door)",
                                delivered_at=fresh.get("delivered_at") or self._now().isoformat())
                moved.append(("delivered", user))
            fresh = dict(conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (row["id"],)).fetchone())
            if fresh["stage"] in ("handed", "served", "delivered") and self._paid_up(conn, fresh) \
                    and self._rules(conn, business_id).get("auto_steps", True) is not False:
                self._set_stage(conn, fresh, "done", "system:auto", "ఆటో: డబ్బు అందింది, పూర్తి (auto, paid)")
                moved.append(("done", "system:auto"))
        if started:
            self._release_kot(fresh)
            self._push([fresh["customer_user"]], "డబ్బు అందింది · Paid", "షాప్ మీ ఆర్డర్ మొదలుపెట్టింది.",
                       f"/order-desk/track/{fresh['id']}", f"desk:{fresh['id']}:paidfirst")
            self._tell_kitchen(business_id, user, fresh["id"],
                               [i for i in json.loads(fresh["items_json"]) if i.get("status") != "unavailable"])
        for stage, actor in moved:  # the buyer gets the same "thank you" as a tapped step; staff see the step
            self._tell_customer(fresh, stage)
            self._tell_staff_step(fresh, stage, actor)

    def money_in_for_bill(self, business_id: str, user: str, invoice_id: str) -> None:
        """Money taken later from the Bills page (bill_settle): the order behind that bill moves on too."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE business_id = ? AND invoice_id = ?",
                               (business_id, invoice_id)).fetchone()
        if row is not None:
            self._money_in(business_id, user, dict(row))

    def _assign_user(self, conn: sqlite3.Connection, row: Dict[str, Any], person_id: str) -> Dict[str, Any]:
        people = {p["id"]: p for p in self._people(conn, row["business_id"])}
        person = people.get(person_id)
        if person is None:
            raise PosError(400, "assignee", "Choose a person who is on this shop's staff.")
        label = _clean(person["label"], 40) or person["role"]
        conn.execute("UPDATE pos_desk_orders SET assignee = ?, assignee_user = ?, updated_at = ? WHERE id = ?",
                     (label, person_id, self._now().isoformat(), row["id"]))
        self._event(conn, row["id"], row["business_id"], row["stage"], "assign", f"assigned to {label}")
        return person

    def assign(self, business_id: str, user: str, order_id: str, assignee: str, assignee_user: str = "") -> Dict[str, Any]:
        """Assign an order to a staff PERSON (they get the alert on their own phone) or, for old callers, a typed name."""
        person_id = ""
        with self.store._tx() as conn:
            self._floor(conn, business_id, user)
            row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ? AND business_id = ?", (order_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "order", "Order not found.")
            if _clean(assignee_user, 60):
                person_id = _clean(assignee_user, 60)
                self._assign_user(conn, dict(row), person_id)
            else:
                conn.execute("UPDATE pos_desk_orders SET assignee = ?, assignee_user = '', updated_at = ? WHERE id = ? AND business_id = ?",
                             (_clean(assignee, 40), self._now().isoformat(), order_id, business_id))
        if person_id and person_id != user:
            self._push([person_id], "మీకు ఆర్డర్ అసైన్ అయింది · Order for you", f"#{order_id[-5:]}", f"/desk/{business_id}", f"desk:{order_id}:assign")
        return self.order(business_id, user, order_id)
