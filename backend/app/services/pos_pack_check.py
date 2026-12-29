"""Packing photo + the customer's yes / no BEFORE the order leaves (owner 2026-12-05, problem 1 of the e-commerce list:
"damaged fruits / vegetables arrive and you find out only at the door").

* The shop person packing a takeaway / delivery order taps ONE camera button: up to 3 photos of what is packed.
* ONE Haiku look (``read_pack``) compares the photo with the order's items: looks_ok / issue / unclear + one line in
  Telugu and English. It never accuses; it only says what it sees ("one tomato looks soft").
* The customer gets the photo (app push -> order page, or the shop-link order page for people without the app) and
  answers అవును / కాదు. "కాదు" stops the order from going out (``blocked``) until the shop sends a new photo; no answer
  never blocks (the customer may be busy). Money is untouched; nothing is decided by the AI.
* Photos are shrunk and kept 30 days, then deleted. Universal: any shop, any item, any kind of order that is packed.
"""
from __future__ import annotations

import base64
import json
import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.database.columns import build
from app.services.pos_returns import _photo_bytes, shrink_photo
from app.services.pos_store import PosError, PosStore, _clean

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_pack_checks (id TEXT PRIMARY KEY, order_id TEXT NOT NULL, business_id TEXT NOT NULL,"
    " by_user TEXT NOT NULL, verdict TEXT NOT NULL DEFAULT '', seen_te TEXT NOT NULL DEFAULT '',"
    " seen_en TEXT NOT NULL DEFAULT '', answer TEXT NOT NULL DEFAULT '', answer_note TEXT NOT NULL DEFAULT '',"
    " created_at TEXT NOT NULL, answered_at TEXT NOT NULL DEFAULT '')",
    "CREATE INDEX IF NOT EXISTS pos_pack_checks_order ON pos_pack_checks (order_id, created_at)",
    "CREATE TABLE IF NOT EXISTS pos_pack_photos (id TEXT PRIMARY KEY, check_id TEXT NOT NULL, data BLOB NOT NULL,"
    " mime TEXT NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS pos_pack_photos_check ON pos_pack_photos (check_id)",
)
PHOTO_MAX = 3
KEEP_DAYS = 30
VERDICTS = ("looks_ok", "issue", "unclear")
# Stages where the order is being made / packed (a photo before it leaves).
PACK_STAGES = ("accepted", "preparing", "ready", "packed")
# Steps that hand the order over: a customer's "no" holds them.
LEAVING = ("out_for_delivery", "handed")
WEB_PREFIX = "weblink-"

PACK_PROMPT = (
    "These photos show a shop order being packed for a customer. The order: {items}. Look ONLY at the photos. "
    "Does anything look spoiled, damaged, broken, the wrong item, or clearly missing compared with the order? "
    "Never accuse anyone. Answer as JSON: "
    '{{"verdict":"looks_ok|issue|unclear","seen_en":"<one short line: what the photo shows>",'
    '"seen_te":"<the same line in simple Telugu>"}}')


def clean_check(raw: Any) -> Dict[str, str]:
    raw = raw if isinstance(raw, dict) else {}
    verdict = str(raw.get("verdict") or "").strip().lower()
    verdict = verdict if verdict in VERDICTS else "unclear"

    def line(value: Any) -> str:
        text = re.sub(r"\s+", " ", str(value or "")).strip()[:140]
        return "" if re.search(r"https?://|www\.|\d{6,}|fake|fraud|cheat|ఫేక్|మోసం", text, re.I) else text
    return {"verdict": verdict, "seen_te": line(raw.get("seen_te")), "seen_en": line(raw.get("seen_en"))}


def read_pack(image_service: Any, photos: List[tuple], items: List[str]) -> Dict[str, str]:
    """ONE Haiku look at the packing photos (no key / no answer -> 'unclear'; never raises)."""
    if not photos or image_service is None:
        return clean_check({})
    prompt = PACK_PROMPT.format(items=", ".join(items)[:300])
    try:
        if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude_many"):
            return clean_check(image_service._analyze_claude_many(prompt, list(photos)))
        if hasattr(image_service, "analyze_with_prompt"):
            payload, _ = image_service.analyze_with_prompt(list(photos), prompt, fast=True)
            return clean_check(payload)
    except Exception:
        pass
    return clean_check({})


def blocked(conn, order_id: str) -> bool:
    """True when the customer said NO to the newest packing photo (a new photo clears it)."""
    try:
        row = conn.execute("SELECT answer FROM pos_pack_checks WHERE order_id = ? ORDER BY created_at DESC LIMIT 1",
                           (order_id,)).fetchone()
    except Exception:
        return False
    return bool(row) and row["answer"] == "no"


class PosPackCheck:
    def __init__(self, store: PosStore, *, notify: Optional[Callable[..., Any]] = None,
                 reader: Optional[Callable[[List[tuple], List[str]], Dict[str, str]]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.store = store
        self.notify = notify
        self.reader = reader
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        build(self.store._connect, SCHEMA)  # only when they are not there yet: the card of a customer's order makes this class each time

    # ------------------------------------------------------------------ shop
    def _order(self, conn, order_id: str):
        row = conn.execute("SELECT * FROM pos_desk_orders WHERE id = ?", (order_id,)).fetchone()
        if row is None:
            raise PosError(404, "order", "Order not found.")
        return row

    def send(self, business_id: str, user: str, order_id: str, photos: List[Any]) -> Dict[str, Any]:
        if not photos:
            raise PosError(400, "photos", "Take a photo of the packed order.")
        if len(photos) > PHOTO_MAX:
            raise PosError(400, "photos", f"At most {PHOTO_MAX} photos.")
        shrunk = [shrink_photo(_photo_bytes(p)) for p in photos]
        with self.store._connect() as conn:
            if self.store.role_of(conn, business_id, user) is None:
                raise PosError(404, "business", "Business not found.")
            order = self._order(conn, order_id)
            if order["business_id"] != business_id:
                raise PosError(404, "order", "Order not found.")
            if order["stage"] not in PACK_STAGES:
                raise PosError(409, "stage", "A packing photo is for an order being packed.")
            items = [f"{i.get('name')} x {int(i.get('qty_milli') or 1000) / 1000:g}"
                     for i in json.loads(order["items_json"] or "[]") if i.get("status") != "unavailable"]
        check = clean_check({})
        if self.reader is not None:
            try:
                check = clean_check(self.reader(shrunk, items))
            except Exception:
                check = clean_check({})
        now = self.clock()
        iso = now.isoformat()
        cid = f"pck_{uuid.uuid4().hex[:16]}"
        with self.store._tx() as conn:
            conn.execute("INSERT INTO pos_pack_checks (id, order_id, business_id, by_user, verdict, seen_te, seen_en,"
                         " created_at) VALUES (?,?,?,?,?,?,?,?)",
                         (cid, order_id, business_id, user, check["verdict"], check["seen_te"], check["seen_en"], iso))
            for data, mime in shrunk:
                conn.execute("INSERT INTO pos_pack_photos (id, check_id, data, mime, created_at) VALUES (?,?,?,?,?)",
                             (f"ppp_{uuid.uuid4().hex[:16]}", cid, data, mime, iso))
            old = (now - timedelta(days=KEEP_DAYS)).isoformat()
            conn.execute("DELETE FROM pos_pack_photos WHERE created_at < ?", (old,))
            shop = self.store._business_row(conn, business_id)["name"]
        self._push(order["customer_user"], f"📷 {shop}: మీ సరుకు ఫోటో · Photo of your order",
                   "బాగుందా? అవును / కాదు · Looks right? Yes / no", f"/order-desk/track/{order_id}", f"pack:{cid}")
        return self.latest_for_shop(business_id, user, order_id)

    def latest_for_shop(self, business_id: str, user: str, order_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            if self.store.role_of(conn, business_id, user) is None:
                raise PosError(404, "business", "Business not found.")
            order = self._order(conn, order_id)
            if order["business_id"] != business_id:
                raise PosError(404, "order", "Order not found.")
            return {"pack": self._latest(conn, order_id)}

    def photo_for_shop(self, business_id: str, user: str, order_id: str, pid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            if self.store.role_of(conn, business_id, user) is None:
                raise PosError(404, "business", "Business not found.")
            return self._photo(conn, order_id, pid, business_id=business_id)

    # ------------------------------------------------------------------ customer
    def _mine(self, conn, user: str, order_id: str):
        order = self._order(conn, order_id)
        if not user or order["customer_user"] != user:
            raise PosError(404, "order", "Order not found.")
        return order

    def latest_for_customer(self, user: str, order_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self._mine(conn, user, order_id)
            return {"pack": self._latest(conn, order_id)}

    def photo_for_customer(self, user: str, order_id: str, pid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self._mine(conn, user, order_id)
            return self._photo(conn, order_id, pid)

    def answer(self, user: str, order_id: str, yes: bool, note: str = "") -> Dict[str, Any]:
        with self.store._tx() as conn:
            order = self._mine(conn, user, order_id)
            row = conn.execute("SELECT * FROM pos_pack_checks WHERE order_id = ? ORDER BY created_at DESC LIMIT 1",
                               (order_id,)).fetchone()
            if row is None:
                raise PosError(404, "pack", "No packing photo yet.")
            if row["answer"]:
                raise PosError(409, "answered", "You already answered this photo.")
            conn.execute("UPDATE pos_pack_checks SET answer = ?, answer_note = ?, answered_at = ? WHERE id = ?",
                         ("yes" if yes else "no", _clean(note, 160), self.clock().isoformat(), row["id"]))
            owner = self.store._business_row(conn, order["business_id"])["owner_user_id"]
            people = {owner}
            assignee = order["assignee_user"] if "assignee_user" in order.keys() else ""
            if assignee:
                people.add(assignee)
        if not yes:
            for person in people:
                self._push(person, "📷 కస్టమర్ ఫోటో చూసి 'కాదు' అన్నారు · Customer said no to the photo",
                           (_clean(note, 100) or "మార్చి కొత్త ఫోటో పంపండి · Change it and send a new photo"),
                           f"/desk/{order['business_id']}", f"packno:{row['id']}")
        return {"pack": self._latest_conn(order_id)}

    # ------------------------------------------------------------------ helpers
    def _latest_conn(self, order_id: str) -> Optional[Dict[str, Any]]:
        with self.store._connect() as conn:
            return self._latest(conn, order_id)

    def _latest(self, conn, order_id: str) -> Optional[Dict[str, Any]]:
        row = conn.execute("SELECT * FROM pos_pack_checks WHERE order_id = ? ORDER BY created_at DESC LIMIT 1",
                           (order_id,)).fetchone()
        if row is None:
            return None
        photos = [p["id"] for p in conn.execute("SELECT id FROM pos_pack_photos WHERE check_id = ? ORDER BY created_at",
                                                (row["id"],))]
        return {"id": row["id"], "verdict": row["verdict"], "seen_te": row["seen_te"], "seen_en": row["seen_en"],
                "answer": row["answer"], "answer_note": row["answer_note"], "photos": photos,
                "created_at": row["created_at"], "answered_at": row["answered_at"]}

    def _photo(self, conn, order_id: str, pid: str, business_id: str = "") -> Dict[str, Any]:
        row = conn.execute("SELECT p.data, p.mime FROM pos_pack_photos p JOIN pos_pack_checks c ON c.id = p.check_id"
                           " WHERE p.id = ? AND c.order_id = ?" + (" AND c.business_id = ?" if business_id else ""),
                           (pid, order_id, business_id) if business_id else (pid, order_id)).fetchone()
        if row is None:
            raise PosError(404, "photo", "Photo not found.")
        return {"image_base64": base64.b64encode(bytes(row["data"])).decode("ascii"), "mime": row["mime"]}

    def photo_bytes(self, order_id: str, pid: str) -> Optional[tuple]:
        """For the shop-link order page (the link token was already checked by the caller)."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT p.data, p.mime FROM pos_pack_photos p JOIN pos_pack_checks c ON c.id = p.check_id"
                               " WHERE p.id = ? AND c.order_id = ?", (pid, order_id)).fetchone()
            return (bytes(row["data"]), row["mime"]) if row else None

    def _push(self, user: str, title: str, body: str, route: str, key: str) -> None:
        if not user or user.startswith(WEB_PREFIX) or self.notify is None:
            return
        try:
            self.notify(user, title, body, route, key)
        except Exception:
            pass
