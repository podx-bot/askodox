"""Prescription photo -> nearby pharmacies (owner 2026-12-11, marketplace wave 2B). ONE flow for every medical shop
(Business Kit kind ``pharmacy`` or the pharmacy template), no per-shop code:

1. The buyer sends a photo of the prescription (1-3 photos) with their area / map pin. It is kept PRIVATE: only the
   buyer and the (at most 3) nearest open pharmacies it was sent to can open it. Photos are deleted 30 days after the
   ask (``prune``) and at once when the account is erased (``delete_user``).
2. The shop's PHARMACIST reads it and replies: the items + prices (or "not available"). Replying needs the pharmacist
   to tick "I checked the prescription" -- the shop's pharmacist is responsible, not ASKODOX.
3. The buyer sees every reply with the line "the shop's pharmacist checks the prescription" and says
   అవును / సరిచెయ్యి / కాదు on one shop (owner 2026-12-20: no ఆపు; API yes / no / stop kept). అవును makes a normal desk order at that shop (``PosFrontDesk.place``): the shop
   accepts, bills and hands over as with any order. ASKODOX never takes the money.
4. Schedule H / X (the pharmacist marks it): the order is pickup in person only, with the ORIGINAL prescription.

ASKODOX AI NEVER picks, suggests, doses or swaps a medicine for the buyer. At most it reads the medicine names it can
see in the photo and shows them to the PHARMACIST only, as a guess to check against the photo.
"""
from __future__ import annotations

import json
import re
import sqlite3
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services.pos_store import PosError
from app.services.service_orders import _clean, _id, _rupees, photo_bytes
from app.services.shop_directory import _km, pin, shop_rows
from app.services.workforce import _about_km

MAX_SHOPS = 3
MAX_KM = 15.0
MAX_PHOTOS = 3
MAX_OPEN = 3
MAX_LINES = 30
ANSWER_HOURS = 48
KEEP_DAYS = 30

PHARMACIST_LINE = ("షాప్ ఫార్మసిస్ట్ మీ prescription చెక్ చేసి ఇస్తారు. ASKODOX మందులు ఎంచుకోదు, డోస్ చెప్పదు."
                   " (The shop's pharmacist checks your prescription. ASKODOX does not pick or dose medicines.)")
HX_LINE = ("Schedule H/X మందు: ఒరిజినల్ prescription తో షాప్‌కి వచ్చి తీసుకోవాలి."
           " (Schedule H/X: pick up in person with the original prescription.)")

NAMES_PROMPT = (
    "This photo is a doctor's prescription sent to a pharmacy. For the PHARMACIST only, list the medicine names you can "
    "clearly read, exactly as written. Do not guess unreadable words, do not add doses, strengths you cannot read, "
    "advice, substitutes or any other medicine. If nothing is readable, give an empty list. Answer ONLY JSON: "
    '{"names": ["<name as written>", ...]}')

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS rx_requests (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, lat REAL, lng REAL,"
    " area TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '', ai_names TEXT NOT NULL DEFAULT '[]',"
    " status TEXT NOT NULL, business_id TEXT NOT NULL DEFAULT '', order_id TEXT NOT NULL DEFAULT '',"
    " client_txn_id TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_rx_requests_user ON rx_requests(user_id, created_at)",
    "CREATE TABLE IF NOT EXISTS rx_photos (id TEXT PRIMARY KEY, request_id TEXT NOT NULL, mime TEXT NOT NULL,"
    " data BLOB NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_rx_photos_request ON rx_photos(request_id)",
    "CREATE TABLE IF NOT EXISTS rx_targets (request_id TEXT NOT NULL, business_id TEXT NOT NULL, status TEXT NOT NULL,"
    " items TEXT NOT NULL DEFAULT '[]', total_paise INTEGER NOT NULL DEFAULT 0, note TEXT NOT NULL DEFAULT '',"
    " schedule_hx INTEGER NOT NULL DEFAULT 0, checked_by TEXT NOT NULL DEFAULT '', distance_km REAL,"
    " replied_at TEXT, PRIMARY KEY (request_id, business_id))",
    "CREATE INDEX IF NOT EXISTS idx_rx_targets_shop ON rx_targets(business_id, status)",
]


def is_pharmacy(shop: Dict[str, Any]) -> bool:
    return shop.get("template") == "pharmacy" or shop.get("kind") == "pharmacy" or "medical_shop" in shop.get("subs", [])


def read_names(image_service: Any, photos: List[tuple]) -> List[str]:
    """ONE look for the pharmacist: the medicine names readable in the photo. Never raises; [] when unsure / no key."""
    if image_service is None or not photos:
        return []
    raw: Any = None
    try:
        if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude_many"):
            raw = image_service._analyze_claude_many(NAMES_PROMPT, photos)
        elif hasattr(image_service, "analyze_with_prompt"):
            raw, _ = image_service.analyze_with_prompt(photos, NAMES_PROMPT, fast=True)
    except Exception:
        raw = None
    names: List[str] = []
    if isinstance(raw, dict) and isinstance(raw.get("names"), list):
        for value in raw["names"][:15]:
            text = _clean(value, 60)
            if text and not re.search(r"https?://|www\.|\d{6,}|@", text) and text not in names:
                names.append(text)
    return names


class RxOrders:
    def __init__(self, store: Any, *, place: Optional[Callable[..., Dict[str, Any]]] = None,
                 notify: Optional[Callable[[str, str, str, str, str], Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None, image_service: Any = None) -> None:
        self.store = store
        self.place = place
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.image_service = image_service
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    def _now(self) -> str:
        return self.clock().isoformat()

    # ------------------------------------------------------------------ the buyer
    def pharmacies(self, lat: Any, lng: Any) -> List[Dict[str, Any]]:
        """The open pharmacies near the pin, nearest first (the buyer may pick up to 3, or let ASKODOX send)."""
        near = pin(lat, lng)
        if near is None:
            raise PosError(400, "pin", "మీ లొకేషన్ ఇవ్వండి (Share your location).")
        with self.store._connect() as conn:
            shops = [s for s in shop_rows(conn) if s["open"] and is_pharmacy(s) and s["pin"]]
        out = []
        for s in shops:
            d = _km(near, s["pin"])
            if d <= MAX_KM:
                out.append({"id": s["id"], "name": s["name"], "address": s["address"], "distance_km": round(d, 1)})
        out.sort(key=lambda s: s["distance_km"])
        return out[:12]

    def ask(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        txn = _clean(data.get("client_txn_id"), 64)
        if txn:
            with self.store._connect() as conn:
                seen = conn.execute("SELECT id FROM rx_requests WHERE user_id = ? AND client_txn_id = ?",
                                    (user, txn)).fetchone()
            if seen:
                return self.view(user, seen["id"])
        raw_photos = list(data.get("photos") or [])[:MAX_PHOTOS + 1]
        if not raw_photos or len(raw_photos) > MAX_PHOTOS:
            raise PosError(400, "photos", "prescription ఫోటో 1 నుండి 3 పంపండి (Send 1-3 photos of the prescription).")
        photos = [photo_bytes(p) for p in raw_photos]
        near = pin(data.get("lat"), data.get("lng"))
        chosen = [str(x)[:40] for x in (data.get("business_ids") or []) if str(x)][:MAX_SHOPS + 1]
        if len(chosen) > MAX_SHOPS:
            raise PosError(400, "shops", f"At most {MAX_SHOPS} pharmacies.")
        if near is None and not chosen:
            raise PosError(400, "pin", "మీ లొకేషన్ ఇవ్వండి లేదా షాప్ ఎంచుకోండి (Share your location or pick a shop).")
        with self.store._connect() as conn:
            open_now = conn.execute("SELECT COUNT(*) AS n FROM rx_requests WHERE user_id = ? AND status = 'open'",
                                    (user,)).fetchone()["n"]
            if open_now >= MAX_OPEN:
                raise PosError(429, "too_many", "మీకు ఇప్పటికే 3 ప్రిస్క్రిప్షన్ రిక్వెస్ట్‌లు ఉన్నాయి. ఒకటి అయ్యాక అడగండి.")
            shops = [s for s in shop_rows(conn, chosen if chosen else None) if s["open"] and is_pharmacy(s)]
        targets: List[Dict[str, Any]] = []
        for s in shops:
            d = _km(near, s["pin"]) if near and s["pin"] else None
            if not chosen and (d is None or d > MAX_KM):
                continue
            targets.append({**s, "distance_km": d})
        if chosen and len(targets) != len(set(chosen)):
            raise PosError(400, "shops", "ఒక షాప్ ఫార్మసీ కాదు లేదా ఇప్పుడు తెరిచి లేదు (A shop is not an open pharmacy).")
        targets.sort(key=lambda s: s["distance_km"] if s["distance_km"] is not None else 1e9)
        # A shop is told whole km from a ~1 km grid: the exact distance, asked from a few places, gives a home away.
        targets = [{**s, "distance_km": _about_km(near, s["pin"]) if s["distance_km"] is not None else None} for s in targets[:MAX_SHOPS]]
        if not targets:
            raise PosError(404, "no_pharmacy", "దగ్గర్లో ASKODOX లో తెరిచి ఉన్న మెడికల్ షాప్ లేదు (No open pharmacy nearby).")
        names = read_names(self.image_service, photos)
        rid = _id("rx")
        now = self._now()
        with self.store._tx() as conn:
            conn.execute("INSERT INTO rx_requests (id, user_id, lat, lng, area, note, ai_names, status, client_txn_id,"
                         " created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, 'open', ?, ?, ?)",
                         (rid, user, near[0] if near else None, near[1] if near else None, _clean(data.get("area"), 80),
                          _clean(data.get("note"), 200), json.dumps(names), txn, now, now))
            for blob, mime in photos:
                conn.execute("INSERT INTO rx_photos (id, request_id, mime, data, created_at) VALUES (?, ?, ?, ?, ?)",
                             (_id("rxp"), rid, mime, blob, now))
            for s in targets:
                conn.execute("INSERT INTO rx_targets (request_id, business_id, status, distance_km) VALUES (?, ?,"
                             " 'asked', ?)", (rid, s["id"], s["distance_km"]))
        for s in targets:
            self.notify(s["owner"], "కొత్త prescription / New prescription",
                        "ఒక కస్టమర్ ప్రిస్క్రిప్షన్ పంపారు. ఫార్మసిస్ట్ చూసి ధర చెప్పండి.", f"/biz/{s['id']}/rx",
                        f"rx-ask:{rid}:{s['id']}")
        out = self.view(user, rid)
        out["reply"] = (f"{len(targets)} దగ్గర్లోని మెడికల్ షాపులకు పంపాను. ఫార్మసిస్ట్ చూసి ధర చెప్తారు. "
                        f"{PHARMACIST_LINE}")
        return out

    def _photo_ids(self, conn: sqlite3.Connection, rid: str) -> List[str]:
        return [r["id"] for r in conn.execute("SELECT id FROM rx_photos WHERE request_id = ? ORDER BY created_at, id",
                                              (rid,))]

    def _buyer_view(self, conn: sqlite3.Connection, req: sqlite3.Row) -> Dict[str, Any]:
        replies = []
        for t in conn.execute("SELECT t.*, b.name AS shop FROM rx_targets t JOIN pos_businesses b ON b.id ="
                              " t.business_id WHERE t.request_id = ? ORDER BY t.distance_km, t.rowid", (req["id"],)):
            item = {"business_id": t["business_id"], "shop": t["shop"], "status": t["status"],
                    "distance_km": t["distance_km"]}
            if t["status"] in ("replied", "picked", "declined", "closed"):
                item.update({"items": json.loads(t["items"] or "[]"), "total_paise": t["total_paise"],
                             "total": _rupees(t["total_paise"]), "note": t["note"],
                             "schedule_hx": bool(t["schedule_hx"]), "checked_by_pharmacist": bool(t["checked_by"])})
                if t["schedule_hx"]:
                    item["hx_line"] = HX_LINE
                if t["status"] == "replied" and req["status"] == "open":
                    item["question"] = f"{t['shop']} నుండి {_rupees(t['total_paise'])} కి తీసుకోనా? అవును / సరిచెయ్యి / కాదు"
                    item["choices"] = ["yes", "no", "stop"]
            replies.append(item)
        return {"id": req["id"], "status": req["status"], "area": req["area"], "note": req["note"],
                "order_id": req["order_id"], "business_id": req["business_id"], "created_at": req["created_at"],
                "photos": self._photo_ids(conn, req["id"]), "replies": replies, "pharmacist_line": PHARMACIST_LINE}

    def view(self, user: str, rid: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            req = conn.execute("SELECT * FROM rx_requests WHERE id = ? AND user_id = ?", (rid, user)).fetchone()
            if req is None:
                raise PosError(404, "rx", "Prescription request not found.")
            return self._buyer_view(conn, req)

    def mine(self, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            rows = conn.execute("SELECT * FROM rx_requests WHERE user_id = ? ORDER BY created_at DESC LIMIT 30",
                                (user,)).fetchall()
            return [self._buyer_view(conn, r) for r in rows]

    def answer(self, user: str, rid: str, business_id: str, answer: str, data: Optional[Dict[str, Any]] = None
               ) -> Dict[str, Any]:
        data = data or {}
        if answer not in ("yes", "no", "stop"):
            raise PosError(400, "answer", "answer must be yes, no or stop.")
        with self.store._connect() as conn:
            req = conn.execute("SELECT * FROM rx_requests WHERE id = ? AND user_id = ?", (rid, user)).fetchone()
            if req is None:
                raise PosError(404, "rx", "Prescription request not found.")
            t = conn.execute("SELECT t.*, b.owner_user_id AS owner, b.name AS shop FROM rx_targets t JOIN pos_businesses"
                             " b ON b.id = t.business_id WHERE t.request_id = ? AND t.business_id = ?",
                             (rid, business_id)).fetchone()
        if t is None:
            raise PosError(404, "shop", "That shop did not get this prescription.")
        if answer == "stop":
            out = self.view(user, rid)
            out["reply"] = "సరే, ఇప్పటికి ఏమీ మార్చలేదు. తర్వాత నిర్ణయించుకోండి."
            return out
        if req["status"] != "open":
            raise PosError(409, "closed", "This prescription request is already closed.")
        if t["status"] != "replied":
            raise PosError(409, "not_replied", "ఈ షాప్ ఇంకా ధర చెప్పలేదు (The shop has not replied yet).")
        now = self._now()
        if answer == "no":
            with self.store._tx() as conn:
                conn.execute("UPDATE rx_targets SET status = 'declined' WHERE request_id = ? AND business_id = ?",
                             (rid, business_id))
                conn.execute("UPDATE rx_requests SET updated_at = ? WHERE id = ?", (now, rid))
            out = self.view(user, rid)
            out["reply"] = f"సరే, {t['shop']} వద్దు."
            return out
        if self.place is None:
            raise PosError(503, "desk", "Orders are not available right now.")
        hx = bool(t["schedule_hx"])
        kind = "takeaway" if hx else ("delivery" if data.get("kind") == "delivery" else "takeaway")
        lines = json.loads(t["items"] or "[]")
        notes = "Prescription order (ASKODOX). " + ("Schedule H/X: original prescription at pickup. " if hx else "")
        payload = {"client_txn_id": f"rx-{rid}"[:64], "kind": kind,
                   "items": [{"product_id": li["product_id"], "qty": li["qty"]} for li in lines],
                   "notes": notes, "address": data.get("address") or "", "phone": data.get("phone") or "",
                   "lat": data.get("lat"), "lng": data.get("lng")}
        from app.services.pos_frontdesk import QR_PREFIX

        order = self.place(user, f"{QR_PREFIX}{business_id}", payload)
        with self.store._tx() as conn:
            conn.execute("UPDATE rx_requests SET status = 'picked', business_id = ?, order_id = ?, updated_at = ? WHERE"
                         " id = ?", (business_id, str(order.get("id") or ""), now, rid))
            conn.execute("UPDATE rx_targets SET status = 'picked' WHERE request_id = ? AND business_id = ?",
                         (rid, business_id))
            others = conn.execute("SELECT t.business_id, b.owner_user_id AS owner FROM rx_targets t JOIN pos_businesses"
                                  " b ON b.id = t.business_id WHERE t.request_id = ? AND t.business_id != ? AND"
                                  " t.status IN ('asked', 'replied')", (rid, business_id)).fetchall()
            conn.execute("UPDATE rx_targets SET status = 'closed' WHERE request_id = ? AND business_id != ? AND status"
                         " IN ('asked', 'replied')", (rid, business_id))
        for o in others:
            self.notify(o["owner"], "Prescription: వేరే షాప్", "ఈ కస్టమర్ వేరే షాప్ ఎంచుకున్నారు.",
                        f"/biz/{o['business_id']}/rx", f"rx-closed:{rid}:{o['business_id']}")
        out = self.view(user, rid)
        out["order"] = order
        out["reply"] = (f"{t['shop']} కి ఆర్డర్ పంపాను. " + (HX_LINE if hx else "షాప్ ఒప్పుకున్నాక చెప్తాను."))
        return out

    def cancel(self, user: str, rid: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            req = conn.execute("SELECT status FROM rx_requests WHERE id = ? AND user_id = ?", (rid, user)).fetchone()
            if req is None:
                raise PosError(404, "rx", "Prescription request not found.")
            if req["status"] == "open":
                conn.execute("UPDATE rx_requests SET status = 'cancelled', updated_at = ? WHERE id = ?",
                             (self._now(), rid))
                conn.execute("UPDATE rx_targets SET status = 'closed' WHERE request_id = ? AND status IN"
                             " ('asked', 'replied')", (rid,))
                conn.execute("DELETE FROM rx_photos WHERE request_id = ?", (rid,))
        return self.view(user, rid)

    def photo(self, photo_id: str, *, user: str = "", business_id: str = "", staff_user: str = "") -> tuple:
        """The buyer's own photo, or a shop it was sent to (pharmacist / staff with the sell right)."""
        with self.store._connect() as conn:
            row = conn.execute("SELECT p.*, r.user_id FROM rx_photos p JOIN rx_requests r ON r.id = p.request_id"
                               " WHERE p.id = ?", (photo_id,)).fetchone()
            if row is None:
                raise PosError(404, "photo", "Photo not found.")
            if business_id:
                self.store._require(conn, business_id, staff_user, "sell")
                if conn.execute("SELECT 1 FROM rx_targets WHERE request_id = ? AND business_id = ? AND status != 'closed'",
                                (row["request_id"], business_id)).fetchone() is None:
                    raise PosError(404, "photo", "Photo not found.")
            elif row["user_id"] != user:
                raise PosError(404, "photo", "Photo not found.")
            return bytes(row["data"]), row["mime"]

    # ------------------------------------------------------------------ the pharmacy
    def shop_list(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "sell")
            rows = conn.execute(
                "SELECT t.*, r.area, r.note AS buyer_note, r.ai_names, r.status AS req_status, r.created_at FROM"
                " rx_targets t JOIN rx_requests r ON r.id = t.request_id WHERE t.business_id = ? ORDER BY r.created_at"
                " DESC LIMIT 60", (business_id,)).fetchall()
            out = []
            for t in rows:
                item = {"id": t["request_id"], "status": t["status"], "area": t["area"], "note": t["buyer_note"],
                        "distance_km": t["distance_km"], "at": t["created_at"],
                        "photos": self._photo_ids(conn, t["request_id"]) if t["status"] != "closed" else [],
                        "items": json.loads(t["items"] or "[]"), "total_paise": t["total_paise"],
                        "schedule_hx": bool(t["schedule_hx"]), "reply_note": t["note"]}
                if t["status"] == "asked" and t["req_status"] == "open":
                    item["ai_names"] = json.loads(t["ai_names"] or "[]")
                    item["ai_note"] = ("AI చదివిన పేర్లు మాత్రమే, తప్పు కావచ్చు. ఫోటో చూసి మీరే చెక్ చేయండి."
                                       " (Names the AI read, may be wrong. Check the photo yourself.)")
                out.append(item)
        return {"requests": out, "pharmacist_line": PHARMACIST_LINE}

    def reply(self, business_id: str, user: str, rid: str, data: Dict[str, Any]) -> Dict[str, Any]:
        available = bool(data.get("available", True))
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "sell")
            t = conn.execute("SELECT t.status, r.status AS req_status, r.user_id FROM rx_targets t JOIN rx_requests r ON"
                             " r.id = t.request_id WHERE t.request_id = ? AND t.business_id = ?",
                             (rid, business_id)).fetchone()
        if t is None:
            raise PosError(404, "rx", "Prescription request not found.")
        if t["req_status"] != "open" or t["status"] not in ("asked", "replied"):
            raise PosError(409, "closed", "This prescription request is closed.")
        now = self._now()
        if not available:
            with self.store._tx() as conn:
                conn.execute("UPDATE rx_targets SET status = 'not_available', note = ?, items = '[]', total_paise = 0,"
                             " replied_at = ? WHERE request_id = ? AND business_id = ?",
                             (_clean(data.get("note"), 160), now, rid, business_id))
            self.notify(t["user_id"], "Prescription", "ఒక షాప్‌లో ఈ మందులు లేవు.", "/me/prescriptions",
                        f"rx-na:{rid}:{business_id}")
            return {"id": rid, "status": "not_available"}
        if not data.get("checked"):
            raise PosError(400, "checked", "ఫార్మసిస్ట్ prescription చెక్ చేసినట్టు టిక్ చేయండి (The pharmacist must"
                                           " check the prescription first).")
        raw = list(data.get("items") or [])
        if not raw or len(raw) > MAX_LINES:
            raise PosError(400, "items", f"Give 1-{MAX_LINES} items.")
        lines: List[Dict[str, Any]] = []
        for li in raw:
            try:
                qty = int(li.get("qty") or 1)
            except (TypeError, ValueError):
                raise PosError(400, "qty", "Quantity must be a whole number.")
            if not 1 <= qty <= 50:
                raise PosError(400, "qty", "Quantity must be between 1 and 50.")
            pid = str(li.get("product_id") or "")
            product = self._product(business_id, user, pid, li)
            lines.append({"product_id": product["id"], "name": product["name"], "qty": qty,
                          "price_paise": int(product["price_paise"]),
                          "line_paise": int(product["price_paise"]) * qty})
        total = sum(li["line_paise"] for li in lines)
        hx = bool(data.get("schedule_hx"))
        with self.store._tx() as conn:
            conn.execute("UPDATE rx_targets SET status = 'replied', items = ?, total_paise = ?, note = ?, schedule_hx = ?,"
                         " checked_by = ?, replied_at = ? WHERE request_id = ? AND business_id = ?",
                         (json.dumps(lines), total, _clean(data.get("note"), 160), 1 if hx else 0, user, now, rid,
                          business_id))
            shop = conn.execute("SELECT name FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()["name"]
        self.notify(t["user_id"], f"{shop}: prescription ధర", f"{len(lines)} మందులు, మొత్తం {_rupees(total)}."
                    " తీసుకోనా? అవును / సరిచెయ్యి / కాదు", "/me/prescriptions", f"rx-reply:{rid}:{business_id}")
        return {"id": rid, "status": "replied", "items": lines, "total_paise": total, "schedule_hx": hx}

    def _product(self, business_id: str, user: str, pid: str, line: Dict[str, Any]) -> Dict[str, Any]:
        """An item of the shop's own catalogue: by id, or by name (found, or added with the pharmacist's price)."""
        with self.store._connect() as conn:
            if pid:
                row = conn.execute("SELECT id, name, price_paise FROM pos_products WHERE id = ? AND business_id = ? AND"
                                   " active = 1", (pid, business_id)).fetchone()
                if row is None:
                    raise PosError(400, "items", "An item is not in your shop's list.")
                if int(row["price_paise"] or 0) <= 0:
                    raise PosError(400, "price", f"{row['name']}: ధర పెట్టండి (set a price first).")
                return dict(row)
            name = _clean(line.get("name"), 80)
            if not name:
                raise PosError(400, "items", "Each line needs an item from your list or a name.")
            row = conn.execute("SELECT id, name, price_paise FROM pos_products WHERE business_id = ? AND active = 1 AND"
                               " lower(name) = lower(?) AND price_paise > 0", (business_id, name)).fetchone()
            if row is not None:
                return dict(row)
        try:
            price = int(line.get("price_paise") or 0)
        except (TypeError, ValueError):
            price = 0
        if price <= 0:
            raise PosError(400, "price", f"{name}: ధర చెప్పండి (give the price).")
        made = self.store.add_product(business_id, user, {"name": name, "price_paise": price, "unit": "pcs",
                                                          "track_stock": False})
        return {"id": made["id"], "name": made["name"], "price_paise": made["price_paise"]}

    # ------------------------------------------------------------------ housekeeping
    def prune(self, days: int = KEEP_DAYS) -> int:
        """Open asks with no pick after 48 hours expire; prescription photos (and the AI-read names) go 30 days after
        the ask, whatever happened."""
        now = self.clock()
        stale = (now - timedelta(hours=ANSWER_HOURS)).isoformat()
        cut = (now - timedelta(days=days)).isoformat()
        with self.store._tx() as conn:
            for r in conn.execute("SELECT id, user_id FROM rx_requests WHERE status = 'open' AND created_at < ?",
                                  (stale,)).fetchall():
                conn.execute("UPDATE rx_requests SET status = 'expired', updated_at = ? WHERE id = ?",
                             (now.isoformat(), r["id"]))
                conn.execute("UPDATE rx_targets SET status = 'closed' WHERE request_id = ? AND status IN"
                             " ('asked', 'replied')", (r["id"],))
            gone = conn.execute("DELETE FROM rx_photos WHERE request_id IN (SELECT id FROM rx_requests WHERE"
                                " created_at < ?)", (cut,)).rowcount
            conn.execute("UPDATE rx_requests SET ai_names = '[]' WHERE created_at < ?", (cut,))
        return gone

    def delete_user(self, user: str) -> None:
        with self.store._tx() as conn:
            ids = [r["id"] for r in conn.execute("SELECT id FROM rx_requests WHERE user_id = ?", (user,))]
            for rid in ids:
                conn.execute("DELETE FROM rx_photos WHERE request_id = ?", (rid,))
                conn.execute("DELETE FROM rx_targets WHERE request_id = ?", (rid,))
            conn.execute("DELETE FROM rx_requests WHERE user_id = ?", (user,))
