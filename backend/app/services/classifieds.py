"""Person-to-person posts (owner 2026-12-11, marketplace wave 2B; OLX / NoBroker style). ONE small engine for every
kind a person sells or lets out themselves -- a used item, a property for rent, a property for sale, a vehicle:

1. The poster sends photos. ONE AI look fills the title and the details of that kind (rooms / BHK, rent, deposit,
   area for property; year, km for a vehicle; condition for an item) -- the poster checks / edits them and says
   అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). API values (all still accepted): ``yes`` = post it; ``stop`` =
   keep the draft, nothing lost; ``no`` = drop it. సరిచెయ్యి opens the draft's boxes in the app (``edit``).
   Nothing is posted without that yes.
2. Buyers browse by kind + area (distance from their pin) + price.
3. Buyer and poster talk ONLY through the in-app ask: phone numbers, e-mails and links typed in a message are hidden,
   and neither side sees the other's phone or account.
4. Property: the buyer asks for a visit slot (day + part of day); the poster says yes / no.
5. The poster marks it sold / rented, renews it, or removes it. A post goes away 30 days after it went live unless
   renewed (``expire``); expired posts are deleted 30 days later.
6. "Report fake": one report per person; at 3 reports the post is hidden until staff look (keep or remove).

No payment of any kind happens here: the people meet and deal themselves.
"""
from __future__ import annotations

import json
import re
import sqlite3
from datetime import date, datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional

from app.services.pos_store import PosError
from app.services.service_orders import _clean, _id, _rupees, photo_bytes
from app.services.shop_directory import pin
from app.services.workforce import NO_PIN, _about_km

KINDS: Dict[str, Dict[str, Any]] = {
    "item": {"en": "Used item", "te": "వాడిన వస్తువు", "price": ("Price", "ధర"), "done": "sold",
             "fields": {"category": 40, "brand": 40, "condition": 20, "age_years": 4}},
    "rent": {"en": "Property for rent", "te": "అద్దెకు ఇల్లు / షాప్", "price": ("Rent a month", "నెల అద్దె"),
             "done": "rented",
             "fields": {"property_type": 30, "bhk": 4, "deposit_rupees": 9, "area_sqft": 6, "furnishing": 20,
                        "floor": 10, "available_from": 10, "for_whom": 30}},
    "sale": {"en": "Property for sale", "te": "అమ్మకానికి ఇల్లు / స్థలం", "price": ("Price", "ధర"), "done": "sold",
             "fields": {"property_type": 30, "bhk": 4, "area_sqft": 7, "facing": 12, "age_years": 4,
                        "approval": 30}},
    "vehicle": {"en": "Vehicle", "te": "వాహనం", "price": ("Price", "ధర"), "done": "sold",
                "fields": {"vehicle_type": 20, "brand": 30, "model": 40, "year": 4, "km": 7, "fuel": 12,
                           "owners": 2}},
}
CONDITIONS = ("new", "like_new", "good", "fair", "for_parts")
PROPERTY = ("rent", "sale")
LIVE_DAYS = 30
KEEP_EXPIRED_DAYS = 30
MAX_PHOTOS = 6
MAX_LIVE = 10
MAX_DRAFTS = 5
REPORTS_TO_HIDE = 3
MAX_KM = 50.0
PARTS = ("morning", "afternoon", "evening")
STAFF_ACTIONS = ("keep", "remove")

DRAFT_PROMPT = (
    "These photos are for a person-to-person {what} post in India. Fill a short post from what you can SEE only. "
    "Never invent a price, phone number, address or name. Leave a field empty when you cannot tell. Answer ONLY JSON: "
    '{{"title": "<short title, at most 60 characters>", "details": {{{fields}}}, '
    '"about_en": "<one or two plain lines>", "about_te": "<the same in simple Telugu>"}}')

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS cl_posts (id TEXT PRIMARY KEY, user_id TEXT NOT NULL, kind TEXT NOT NULL, title TEXT"
    " NOT NULL DEFAULT '', about TEXT NOT NULL DEFAULT '', details TEXT NOT NULL DEFAULT '{}', price_paise INTEGER NOT"
    " NULL DEFAULT 0, lat REAL, lng REAL, area TEXT NOT NULL DEFAULT '', status TEXT NOT NULL, client_txn_id TEXT NOT"
    " NULL DEFAULT '', live_at TEXT, expires_at TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_cl_posts_kind ON cl_posts(kind, status)",
    "CREATE INDEX IF NOT EXISTS idx_cl_posts_user ON cl_posts(user_id)",
    "CREATE TABLE IF NOT EXISTS cl_photos (id TEXT PRIMARY KEY, post_id TEXT NOT NULL, mime TEXT NOT NULL, data BLOB"
    " NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_cl_photos_post ON cl_photos(post_id)",
    "CREATE TABLE IF NOT EXISTS cl_threads (id TEXT PRIMARY KEY, post_id TEXT NOT NULL, buyer_user TEXT NOT NULL,"
    " created_at TEXT NOT NULL, updated_at TEXT NOT NULL, UNIQUE (post_id, buyer_user))",
    "CREATE TABLE IF NOT EXISTS cl_messages (id TEXT PRIMARY KEY, thread_id TEXT NOT NULL, from_user TEXT NOT NULL,"
    " text TEXT NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_cl_messages_thread ON cl_messages(thread_id, created_at)",
    "CREATE TABLE IF NOT EXISTS cl_visits (id TEXT PRIMARY KEY, post_id TEXT NOT NULL, buyer_user TEXT NOT NULL,"
    " day TEXT NOT NULL, part TEXT NOT NULL, status TEXT NOT NULL, created_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_cl_visits_post ON cl_visits(post_id)",
    "CREATE TABLE IF NOT EXISTS cl_reports (post_id TEXT NOT NULL, user_id TEXT NOT NULL, reason TEXT NOT NULL,"
    " created_at TEXT NOT NULL, PRIMARY KEY (post_id, user_id))",
]

# A place with no name comes from the map as bare numbers; in the public area line they would show the exact house.
_POINT = re.compile(r"-?\d{1,3}\.\d{3,}\s*,\s*-?\d{1,3}\.\d{3,}")
_CONTACT = re.compile(r"(\+?\d[\d\s\-().]{7,}\d)|([\w.+-]+@[\w-]+\.[\w.]+)|(https?://\S+|www\.\S+)", re.I)


def hide_contacts(text: str) -> str:
    """Phone numbers, e-mails and links typed in a post or a message are hidden: talk stays inside ASKODOX."""
    try:
        from app.services.pii_mask import mask_sensitive

        text = mask_sensitive(text)
    except Exception:
        pass
    return _CONTACT.sub("•••", text)


def _area(value: Any) -> str:
    return _clean(hide_contacts(_POINT.sub("", str(value or ""))), 80).strip(" ,-")


def _same_area(before: str, now: str) -> bool:
    """A street put before or after keeps the marked place; other words are another place (the app's box does the same)."""
    plain = [re.sub(r"[\s,.\-]+", " ", words.lower()).strip() for words in (before, now)]
    return bool(plain[0]) and plain[0] in plain[1]


def _number(value: Any, limit: int) -> str:
    text = re.sub(r"[^\d.]", "", str(value or ""))[:limit]
    return text


class Classifieds:
    def __init__(self, store: Any, *, notify: Optional[Callable[[str, str, str, str, str], Any]] = None,
                 clock: Optional[Callable[[], datetime]] = None, image_service: Any = None) -> None:
        self.store = store
        self.notify = notify or (lambda user, title, body, route, key: None)
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        self.image_service = image_service
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    def _now(self) -> str:
        return self.clock().isoformat()

    @staticmethod
    def kinds() -> List[Dict[str, Any]]:
        return [{"key": k, "en": v["en"], "te": v["te"], "price_en": v["price"][0], "price_te": v["price"][1],
                 "fields": list(v["fields"]), "done": v["done"]} for k, v in KINDS.items()]

    # ------------------------------------------------------------------ helpers
    @staticmethod
    def _details(kind: str, raw: Any) -> Dict[str, str]:
        out: Dict[str, str] = {}
        if not isinstance(raw, dict):
            return out
        for key, limit in KINDS[kind]["fields"].items():
            value = raw.get(key)
            if value in (None, ""):
                continue
            if key in ("bhk", "deposit_rupees", "area_sqft", "age_years", "year", "km", "owners"):
                text = _number(value, limit)
            else:
                text = hide_contacts(_clean(value, limit))
            if key == "condition":
                text = text.lower().replace(" ", "_")
                text = text if text in CONDITIONS else ""
            if text:
                out[key] = text
        return out

    def _ai_draft(self, kind: str, photos: List[tuple]) -> Dict[str, Any]:
        """ONE look at the photos -> title + details for the poster to check. Never raises; {} when unsure / no key."""
        if self.image_service is None:
            return {}
        fields = ", ".join(f'"{f}": "<or empty>"' for f in KINDS[kind]["fields"])
        if kind == "item":
            fields += ' (condition one of: ' + ", ".join(CONDITIONS) + ")"
        prompt = DRAFT_PROMPT.format(what=KINDS[kind]["en"].lower(), fields=fields)
        raw: Any = None
        try:
            svc = self.image_service
            if getattr(svc, "anthropic_api_key", "") and hasattr(svc, "_analyze_claude_many"):
                raw = svc._analyze_claude_many(prompt, photos)
            elif hasattr(svc, "analyze_with_prompt"):
                raw, _ = svc.analyze_with_prompt(photos, prompt, fast=True)
        except Exception:
            raw = None
        if not isinstance(raw, dict):
            return {}
        about = _clean(raw.get("about_te"), 300) or _clean(raw.get("about_en"), 300)
        return {"title": hide_contacts(_clean(raw.get("title"), 60)), "details": self._details(kind, raw.get("details")),
                "about": hide_contacts(about)}

    def _photo_ids(self, conn: sqlite3.Connection, pid: str) -> List[str]:
        return [r["id"] for r in conn.execute("SELECT id FROM cl_photos WHERE post_id = ? ORDER BY created_at, id",
                                              (pid,))]

    def _view(self, conn: sqlite3.Connection, row: sqlite3.Row, user: str, near: Optional[tuple] = None
              ) -> Dict[str, Any]:
        mine = row["user_id"] == user
        out = {"id": row["id"], "kind": row["kind"], "title": row["title"], "about": row["about"],
               "details": json.loads(row["details"] or "{}"), "price_paise": row["price_paise"],
               "price": _rupees(row["price_paise"]) if row["price_paise"] else "", "area": row["area"],
               "status": row["status"], "photos": self._photo_ids(conn, row["id"]), "mine": mine,
               "live_at": row["live_at"], "expires_at": row["expires_at"]}
        away = _about_km(near or NO_PIN, (row["lat"], row["lng"]))
        if away is not None:
            out["distance_km"] = away
        if mine:
            out["threads"] = conn.execute("SELECT COUNT(*) AS n FROM cl_threads WHERE post_id = ?",
                                          (row["id"],)).fetchone()["n"]
            if row["status"] == "draft":
                out["question"] = "ఇలా పోస్ట్ చేయనా? అవును / సరిచెయ్యి / కాదు"
                out["choices"] = ["yes", "no", "stop"]
        return out

    def _own(self, conn: sqlite3.Connection, user: str, pid: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM cl_posts WHERE id = ? AND user_id = ?", (pid, user)).fetchone()
        if row is None:
            raise PosError(404, "post", "Post not found.")
        return row

    def _seen(self, conn: sqlite3.Connection, user: str, pid: str) -> sqlite3.Row:
        row = conn.execute("SELECT * FROM cl_posts WHERE id = ?", (pid,)).fetchone()
        if row is None or (row["user_id"] != user and row["status"] != "live"):
            raise PosError(404, "post", "Post not found.")
        return row

    # ------------------------------------------------------------------ the poster
    def draft(self, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        kind = str(data.get("kind") or "")
        if kind not in KINDS:
            raise PosError(400, "kind", "Pick: used item, rent, sale or vehicle.")
        txn = _clean(data.get("client_txn_id"), 64)
        with self.store._connect() as conn:
            if txn:
                seen = conn.execute("SELECT * FROM cl_posts WHERE user_id = ? AND client_txn_id = ?",
                                    (user, txn)).fetchone()
                if seen:
                    return self._view(conn, seen, user)
            drafts = conn.execute("SELECT COUNT(*) AS n FROM cl_posts WHERE user_id = ? AND status = 'draft'",
                                  (user,)).fetchone()["n"]
        if drafts >= MAX_DRAFTS:
            raise PosError(429, "drafts", f"మీకు ఇప్పటికే {MAX_DRAFTS} డ్రాఫ్ట్‌లు ఉన్నాయి. ముందు వాటిని ముగించండి.")
        raw = list(data.get("photos") or [])
        if not raw or len(raw) > MAX_PHOTOS:
            raise PosError(400, "photos", f"1 నుండి {MAX_PHOTOS} ఫోటోలు పంపండి (Send 1-{MAX_PHOTOS} photos).")
        photos = [photo_bytes(p) for p in raw]
        near = pin(data.get("lat"), data.get("lng"))
        if near is None:
            raise PosError(400, "pin", "ఇది ఎక్కడ ఉందో లొకేషన్ ఇవ్వండి (Share where it is).")
        guess = self._ai_draft(kind, photos)
        details = {**guess.get("details", {}), **self._details(kind, data.get("details"))}
        title = hide_contacts(_clean(data.get("title"), 60)) or guess.get("title", "")
        about = hide_contacts(_clean(data.get("about"), 600)) or guess.get("about", "")
        price = max(0, int(data.get("price_paise") or 0))
        pid = _id("cl")
        now = self._now()
        with self.store._tx() as conn:
            conn.execute("INSERT INTO cl_posts (id, user_id, kind, title, about, details, price_paise, lat, lng, area,"
                         " status, client_txn_id, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'draft',"
                         " ?, ?, ?)", (pid, user, kind, title, about, json.dumps(details), price, near[0], near[1],
                                       _area(data.get("area")), txn, now, now))
            for blob, mime in photos:
                conn.execute("INSERT INTO cl_photos (id, post_id, mime, data, created_at) VALUES (?, ?, ?, ?, ?)",
                             (_id("clp"), pid, mime, blob, now))
            out = self._view(conn, self._own(conn, user, pid), user)
        out["ai_filled"] = bool(guess)
        out["reply"] = ("ఫోటో చూసి వివరాలు నింపాను. సరిచూసి ధర పెట్టండి. ఇలా పోస్ట్ చేయనా? అవును / సరిచెయ్యి / కాదు"
                        if guess else "వివరాలు, ధర నింపండి. ఇలా పోస్ట్ చేయనా? అవును / సరిచెయ్యి / కాదు")
        return out

    def edit(self, user: str, pid: str, data: Dict[str, Any]) -> Dict[str, Any]:
        with self.store._tx() as conn:
            row = self._own(conn, user, pid)
            if row["status"] not in ("draft", "live"):
                raise PosError(409, "status", "This post can't be changed now.")
            details = json.loads(row["details"] or "{}")
            if "details" in data:
                details = self._details(row["kind"], data.get("details"))
            title = hide_contacts(_clean(data.get("title"), 60)) if "title" in data else row["title"]
            about = hide_contacts(_clean(data.get("about"), 600)) if "about" in data else row["about"]
            price = max(0, int(data.get("price_paise") or 0)) if "price_paise" in data else row["price_paise"]
            area = _area(data.get("area")) if "area" in data else row["area"]
            at = pin(data.get("lat"), data.get("lng"))
            if at is None:
                # Other words over the old point would show one town and measure from another; ``same_place`` = the
                # poster was asked and said the spot is the same.
                if area and not data.get("same_place") and not _same_area(row["area"], area):
                    raise PosError(400, "pin", "ఏరియా మారింది. చోటు మ్యాప్‌లో చూపించండి (The area changed: show the place on the map).")
                at = (row["lat"], row["lng"])
            conn.execute("UPDATE cl_posts SET title = ?, about = ?, details = ?, price_paise = ?, area = ?, lat = ?,"
                         " lng = ?, updated_at = ? WHERE id = ?",
                         (title, about, json.dumps(details), price, area, at[0], at[1], self._now(), pid))
            return self._view(conn, self._own(conn, user, pid), user)

    def answer(self, user: str, pid: str, answer: str) -> Dict[str, Any]:
        if answer not in ("yes", "no", "stop"):
            raise PosError(400, "answer", "answer must be yes, no or stop.")
        now = self.clock()
        with self.store._tx() as conn:
            row = self._own(conn, user, pid)
            if row["status"] != "draft":
                raise PosError(409, "status", "This post is not a draft.")
            if answer == "stop":
                out = self._view(conn, row, user)
                out["reply"] = "సరే, డ్రాఫ్ట్‌గా ఉంచాను."
                return out
            if answer == "no":
                conn.execute("DELETE FROM cl_photos WHERE post_id = ?", (pid,))
                conn.execute("UPDATE cl_posts SET status = 'removed', updated_at = ? WHERE id = ?", (now.isoformat(), pid))
                return {"id": pid, "status": "removed", "reply": "సరే, పోస్ట్ చేయలేదు. ఫోటోలు తీసేశాను."}
            if len(row["title"]) < 3:
                raise PosError(400, "title", "ఒక పేరు / టైటిల్ పెట్టండి (Give a title).")
            if row["price_paise"] <= 0:
                raise PosError(400, "price", f"{KINDS[row['kind']]['price'][1]} పెట్టండి (Set the price).")
            live = conn.execute("SELECT COUNT(*) AS n FROM cl_posts WHERE user_id = ? AND status IN ('live', 'hidden')",
                                (user,)).fetchone()["n"]
            if live >= MAX_LIVE:
                raise PosError(429, "too_many", f"ఒకేసారి {MAX_LIVE} పోస్టులు మాత్రమే.")
            ends = (now + timedelta(days=LIVE_DAYS)).isoformat()
            conn.execute("UPDATE cl_posts SET status = 'live', live_at = ?, expires_at = ?, updated_at = ? WHERE id = ?",
                         (now.isoformat(), ends, now.isoformat(), pid))
            out = self._view(conn, self._own(conn, user, pid), user)
        out["reply"] = f"పోస్ట్ చేశాను. {LIVE_DAYS} రోజులు కనిపిస్తుంది, తర్వాత రెన్యూ చేయొచ్చు."
        return out

    def mark(self, user: str, pid: str, action: str) -> Dict[str, Any]:
        """sold / rented / renew / remove (the poster only)."""
        now = self.clock()
        with self.store._tx() as conn:
            row = self._own(conn, user, pid)
            if action in ("sold", "rented"):
                if action != KINDS[row["kind"]]["done"]:
                    raise PosError(400, "action", f"Mark this as {KINDS[row['kind']]['done']}.")
                if row["status"] not in ("live", "expired"):
                    raise PosError(409, "status", "Only a posted ad can be marked done.")
                conn.execute("UPDATE cl_posts SET status = ?, updated_at = ? WHERE id = ?", (action, now.isoformat(), pid))
                reply = "బాగుంది! పోస్ట్ మూసేశాను."
            elif action == "renew":
                if row["status"] not in ("live", "expired"):
                    raise PosError(409, "status", "Only a posted or expired ad can be renewed.")
                conn.execute("UPDATE cl_posts SET status = 'live', expires_at = ?, updated_at = ? WHERE id = ?",
                             ((now + timedelta(days=LIVE_DAYS)).isoformat(), now.isoformat(), pid))
                reply = f"ఇంకో {LIVE_DAYS} రోజులు కనిపిస్తుంది."
            elif action == "remove":
                conn.execute("DELETE FROM cl_photos WHERE post_id = ?", (pid,))
                conn.execute("UPDATE cl_posts SET status = 'removed', updated_at = ? WHERE id = ?", (now.isoformat(), pid))
                reply = "పోస్ట్ తీసేశాను."
            else:
                raise PosError(400, "action", "action must be sold, rented, renew or remove.")
            out = self._view(conn, self._own(conn, user, pid), user)
        out["reply"] = reply
        return out

    def mine(self, user: str) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            return [self._view(conn, r, user) for r in conn.execute(
                "SELECT * FROM cl_posts WHERE user_id = ? AND status != 'removed' ORDER BY updated_at DESC LIMIT 50",
                (user,))]

    # ------------------------------------------------------------------ buyers
    def browse(self, user: str, *, kind: str = "", lat: Any = None, lng: Any = None, km: float = 10.0,
               min_paise: int = 0, max_paise: int = 0, q: str = "", offset: int = 0) -> Dict[str, Any]:
        if kind and kind not in KINDS:
            raise PosError(400, "kind", "Pick: used item, rent, sale or vehicle.")
        near = pin(lat, lng) or NO_PIN
        km = round(max(1.0, min(MAX_KM, float(km or 10))))  # whole km only: small steps would measure out the house
        sql = "SELECT * FROM cl_posts WHERE status = 'live'"
        args: List[Any] = []
        if kind:
            sql += " AND kind = ?"
            args.append(kind)
        if min_paise:
            sql += " AND price_paise >= ?"
            args.append(int(min_paise))
        if max_paise:
            sql += " AND price_paise <= ?"
            args.append(int(max_paise))
        for word in [w for w in str(q or "").lower().split() if w][:4]:
            sql += " AND (lower(title) LIKE ? OR lower(about) LIKE ? OR lower(area) LIKE ?)"
            args += [f"%{word[:30]}%"] * 3
        with self.store._connect() as conn:
            rows = conn.execute(sql + " ORDER BY live_at DESC LIMIT 2000", args).fetchall()
            away = {r["id"]: _about_km(near, (r["lat"], r["lng"])) for r in rows}
            found = [r for r in rows if away[r["id"]] is None or away[r["id"]] <= km]
            found.sort(key=lambda r: away[r["id"]] or 0)  # the newest first at the same distance
            start = max(0, int(offset or 0))
            page = [self._view(conn, r, user, near) for r in found[start:start + 30]]
        for p in page:
            p["photos"] = p["photos"][:1]
            p.pop("about", None)
        return {"posts": page, "total": len(found), "km": km}

    def post(self, user: str, pid: str, lat: Any = None, lng: Any = None) -> Dict[str, Any]:
        with self.store._connect() as conn:
            row = self._seen(conn, user, pid)
            out = self._view(conn, row, user, pin(lat, lng))
            if not out["mine"]:
                t = conn.execute("SELECT id FROM cl_threads WHERE post_id = ? AND buyer_user = ?",
                                 (pid, user)).fetchone()
                out["thread_id"] = t["id"] if t else ""
                out["reported"] = conn.execute("SELECT 1 FROM cl_reports WHERE post_id = ? AND user_id = ?",
                                               (pid, user)).fetchone() is not None
                v = conn.execute("SELECT day, part, status FROM cl_visits WHERE post_id = ? AND buyer_user = ? ORDER BY"
                                 " created_at DESC LIMIT 1", (pid, user)).fetchone()
                out["visit"] = dict(v) if v else None
        return out

    def photo(self, user: str, photo_id: str, *, staff: bool = False) -> tuple:
        with self.store._connect() as conn:
            row = conn.execute("SELECT p.data, p.mime, c.user_id, c.status FROM cl_photos p JOIN cl_posts c ON c.id ="
                               " p.post_id WHERE p.id = ?", (photo_id,)).fetchone()
        if row is None or not (staff or row["user_id"] == user or row["status"] == "live"):
            raise PosError(404, "photo", "Photo not found.")
        return bytes(row["data"]), row["mime"]

    # ------------------------------------------------------------------ talk (no phone numbers)
    def send(self, user: str, pid: str, text: str, thread_id: str = "") -> Dict[str, Any]:
        words = hide_contacts(_clean(text, 500))
        if not words:
            raise PosError(400, "text", "Type a message.")
        now = self._now()
        with self.store._tx() as conn:
            post = conn.execute("SELECT * FROM cl_posts WHERE id = ?", (pid,)).fetchone()
            if post is None:
                raise PosError(404, "post", "Post not found.")
            if post["user_id"] == user:
                t = conn.execute("SELECT * FROM cl_threads WHERE id = ? AND post_id = ?", (thread_id, pid)).fetchone()
                if t is None:
                    raise PosError(404, "thread", "Conversation not found.")
                to = t["buyer_user"]
            else:
                if post["status"] != "live":
                    raise PosError(409, "status", "This post is not open any more.")
                t = conn.execute("SELECT * FROM cl_threads WHERE post_id = ? AND buyer_user = ?", (pid, user)).fetchone()
                if t is None:
                    started = conn.execute("SELECT COUNT(*) AS n FROM cl_threads WHERE buyer_user = ? AND created_at >= ?",
                                           (user, (self.clock() - timedelta(days=1)).isoformat())).fetchone()["n"]
                    if started >= 20:
                        raise PosError(429, "too_many", "Too many new chats today. Try tomorrow.")
                    conn.execute("INSERT INTO cl_threads (id, post_id, buyer_user, created_at, updated_at) VALUES"
                                 " (?, ?, ?, ?, ?)", (_id("clt"), pid, user, now, now))
                    t = conn.execute("SELECT * FROM cl_threads WHERE post_id = ? AND buyer_user = ?",
                                     (pid, user)).fetchone()
                to = post["user_id"]
            sent = conn.execute("SELECT COUNT(*) AS n FROM cl_messages WHERE thread_id = ? AND from_user = ? AND"
                                " created_at >= ?", (t["id"], user, (self.clock() - timedelta(days=1)).isoformat())
                                ).fetchone()["n"]
            if sent >= 60:
                raise PosError(429, "too_many", "Too many messages today.")
            conn.execute("INSERT INTO cl_messages (id, thread_id, from_user, text, created_at) VALUES (?, ?, ?, ?, ?)",
                         (_id("clm"), t["id"], user, words, now))
            conn.execute("UPDATE cl_threads SET updated_at = ? WHERE id = ?", (now, t["id"]))
            title = post["title"]
        self.notify(to, f"{title[:40]}: కొత్త మెసేజ్", words[:80], f"/posts/{pid}/talk/{t['id']}",
                    f"cl-msg:{t['id']}:{now}")
        out = self.thread(user, pid, t["id"])
        if words != _clean(text, 500):
            out["note"] = "ఫోన్ నంబర్లు, లింకులు దాచాను. ఇక్కడే మాట్లాడండి."
        return out

    def thread(self, user: str, pid: str, thread_id: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            t = conn.execute("SELECT t.*, c.user_id AS poster, c.title FROM cl_threads t JOIN cl_posts c ON c.id ="
                             " t.post_id WHERE t.id = ? AND t.post_id = ?", (thread_id, pid)).fetchone()
            if t is None or user not in (t["poster"], t["buyer_user"]):
                raise PosError(404, "thread", "Conversation not found.")
            msgs = [{"mine": m["from_user"] == user, "text": m["text"], "at": m["created_at"]} for m in conn.execute(
                "SELECT * FROM cl_messages WHERE thread_id = ? ORDER BY created_at LIMIT 300", (thread_id,))]
        return {"thread_id": thread_id, "post_id": pid, "title": t["title"], "messages": msgs,
                "i_am": "poster" if user == t["poster"] else "buyer"}

    def threads(self, user: str, pid: str) -> List[Dict[str, Any]]:
        """The poster's list of people who asked (shown as Buyer 1, 2, ... -- never a phone or an account)."""
        with self.store._connect() as conn:
            self._own(conn, user, pid)
            out = []
            for n, t in enumerate(conn.execute("SELECT * FROM cl_threads WHERE post_id = ? ORDER BY created_at",
                                               (pid,)).fetchall(), start=1):
                last = conn.execute("SELECT text, created_at FROM cl_messages WHERE thread_id = ? ORDER BY created_at"
                                    " DESC LIMIT 1", (t["id"],)).fetchone()
                visit = conn.execute("SELECT id, day, part, status FROM cl_visits WHERE post_id = ? AND buyer_user = ?"
                                     " ORDER BY created_at DESC LIMIT 1", (pid, t["buyer_user"])).fetchone()
                out.append({"thread_id": t["id"], "label": f"కొనేవారు {n} (Buyer {n})",
                            "last": last["text"] if last else "", "at": last["created_at"] if last else t["created_at"],
                            "visit": dict(visit) if visit else None})
        out.sort(key=lambda x: x["at"], reverse=True)
        return out

    # ------------------------------------------------------------------ property visits
    def ask_visit(self, user: str, pid: str, day: str, part: str) -> Dict[str, Any]:
        try:
            on = date.fromisoformat(str(day))
        except ValueError:
            raise PosError(400, "day", "day must be YYYY-MM-DD.")
        today = self.clock().date()
        if not today <= on <= today + timedelta(days=30):
            raise PosError(400, "day", "Pick a day in the next 30 days.")
        if part not in PARTS:
            raise PosError(400, "part", "Pick morning, afternoon or evening.")
        with self.store._tx() as conn:
            post = self._seen(conn, user, pid)
            if post["user_id"] == user:
                raise PosError(400, "own", "This is your own post.")
            if post["kind"] not in PROPERTY:
                raise PosError(400, "kind", "Visits are for houses / property posts.")
            if conn.execute("SELECT COUNT(*) AS n FROM cl_visits WHERE post_id = ? AND buyer_user = ? AND status ="
                            " 'asked'", (pid, user)).fetchone()["n"]:
                raise PosError(409, "asked", "మీరు ఇప్పటికే ఒక సమయం అడిగారు. జవాబు కోసం ఆగండి.")
            vid = _id("clv")
            conn.execute("INSERT INTO cl_visits (id, post_id, buyer_user, day, part, status, created_at) VALUES"
                         " (?, ?, ?, ?, ?, 'asked', ?)", (vid, pid, user, on.isoformat(), part, self._now()))
            owner = post["user_id"]
        self.notify(owner, "చూడటానికి రావాలని అడిగారు", f"{on.isoformat()} {part}. అవును / కాదు?",
                    f"/posts/{pid}", f"cl-visit:{vid}")
        return {"id": vid, "day": on.isoformat(), "part": part, "status": "asked",
                "reply": "ఓనర్‌ని అడిగాను. ఒప్పుకుంటే చెప్తాను."}

    def answer_visit(self, user: str, pid: str, visit_id: str, answer: str) -> Dict[str, Any]:
        if answer not in ("yes", "no"):
            raise PosError(400, "answer", "answer must be yes or no.")
        with self.store._tx() as conn:
            self._own(conn, user, pid)
            v = conn.execute("SELECT * FROM cl_visits WHERE id = ? AND post_id = ?", (visit_id, pid)).fetchone()
            if v is None:
                raise PosError(404, "visit", "Visit not found.")
            if v["status"] != "asked":
                raise PosError(409, "status", "Already answered.")
            status = "ok" if answer == "yes" else "no"
            conn.execute("UPDATE cl_visits SET status = ? WHERE id = ?", (status, visit_id))
        self.notify(v["buyer_user"], "చూడటానికి రావచ్చు" if status == "ok" else "ఆ సమయం కుదరదు",
                    f"{v['day']} {v['part']}", f"/posts/{pid}", f"cl-visit-ans:{visit_id}")
        return {"id": visit_id, "status": status}

    # ------------------------------------------------------------------ fake posts
    def report(self, user: str, pid: str, reason: str) -> Dict[str, Any]:
        with self.store._tx() as conn:
            post = self._seen(conn, user, pid)
            if post["user_id"] == user:
                raise PosError(400, "own", "This is your own post.")
            conn.execute("INSERT OR IGNORE INTO cl_reports (post_id, user_id, reason, created_at) VALUES (?, ?, ?, ?)",
                         (pid, user, hide_contacts(_clean(reason, 200)) or "fake", self._now()))
            n = conn.execute("SELECT COUNT(*) AS n FROM cl_reports WHERE post_id = ?", (pid,)).fetchone()["n"]
            hidden = n >= REPORTS_TO_HIDE and post["status"] == "live"
            if hidden:
                conn.execute("UPDATE cl_posts SET status = 'hidden', updated_at = ? WHERE id = ?", (self._now(), pid))
        if hidden:
            self.notify(post["user_id"], "మీ పోస్ట్ ఆపాం", "కొందరు రిపోర్ట్ చేశారు. ASKODOX టీమ్ చూసి చెప్తుంది.",
                        f"/posts/{pid}", f"cl-hidden:{pid}")
        return {"id": pid, "reported": True, "reply": "థాంక్స్. ASKODOX టీమ్ చూస్తుంది."}

    def staff_list(self) -> List[Dict[str, Any]]:
        with self.store._connect() as conn:
            rows = conn.execute("SELECT * FROM cl_posts WHERE status = 'hidden' ORDER BY updated_at LIMIT 100").fetchall()
            out = []
            for r in rows:
                reasons = [x["reason"] for x in conn.execute("SELECT reason FROM cl_reports WHERE post_id = ?", (r["id"],))]
                out.append({"id": r["id"], "kind": r["kind"], "title": r["title"], "about": r["about"],
                            "details": json.loads(r["details"] or "{}"), "price": _rupees(r["price_paise"]),
                            "area": r["area"], "photos": self._photo_ids(conn, r["id"]), "reasons": reasons})
        return out

    def staff_decide(self, pid: str, action: str, actor: str) -> Dict[str, Any]:
        if action not in STAFF_ACTIONS:
            raise PosError(400, "action", "action must be keep or remove.")
        with self.store._tx() as conn:
            row = conn.execute("SELECT * FROM cl_posts WHERE id = ? AND status = 'hidden'", (pid,)).fetchone()
            if row is None:
                raise PosError(404, "post", "No hidden post with that id.")
            if action == "keep":
                conn.execute("DELETE FROM cl_reports WHERE post_id = ?", (pid,))
                conn.execute("UPDATE cl_posts SET status = 'live', updated_at = ? WHERE id = ?", (self._now(), pid))
            else:
                conn.execute("DELETE FROM cl_photos WHERE post_id = ?", (pid,))
                conn.execute("UPDATE cl_posts SET status = 'removed', updated_at = ? WHERE id = ?", (self._now(), pid))
        self.notify(row["user_id"], "మీ పోస్ట్", "మళ్లీ కనిపిస్తుంది." if action == "keep" else
                    "ASKODOX నియమాల ప్రకారం తీసేశాం.", "/posts/mine", f"cl-staff:{pid}")
        return {"id": pid, "status": "live" if action == "keep" else "removed", "by": actor}

    # ------------------------------------------------------------------ housekeeping
    def expire(self) -> int:
        """Live posts past 30 days -> expired (the poster hears, may renew); expired / removed posts go for good after
        30 more days, with their photos and chats."""
        now = self.clock()
        cut = (now - timedelta(days=KEEP_EXPIRED_DAYS)).isoformat()
        with self.store._tx() as conn:
            due = conn.execute("SELECT id, user_id, title FROM cl_posts WHERE status = 'live' AND expires_at < ?",
                               (now.isoformat(),)).fetchall()
            for r in due:
                conn.execute("UPDATE cl_posts SET status = 'expired', updated_at = ? WHERE id = ?", (now.isoformat(), r["id"]))
            old = [r["id"] for r in conn.execute(
                "SELECT id FROM cl_posts WHERE status IN ('expired', 'removed', 'sold', 'rented') AND updated_at < ?",
                (cut,))]
            for pid in old:
                self._wipe(conn, pid)
        for r in due:
            self.notify(r["user_id"], "పోస్ట్ గడువు అయిపోయింది", f"{r['title'][:40]}: ఇంకా కావాలంటే రెన్యూ చేయండి.",
                        f"/posts/{r['id']}", f"cl-expired:{r['id']}")
        return len(due)

    @staticmethod
    def _wipe(conn: sqlite3.Connection, pid: str) -> None:
        for t in conn.execute("SELECT id FROM cl_threads WHERE post_id = ?", (pid,)).fetchall():
            conn.execute("DELETE FROM cl_messages WHERE thread_id = ?", (t["id"],))
        for table in ("cl_threads", "cl_photos", "cl_visits", "cl_reports"):
            conn.execute(f"DELETE FROM {table} WHERE post_id = ?", (pid,))
        conn.execute("DELETE FROM cl_posts WHERE id = ?", (pid,))

    def delete_user(self, user: str) -> None:
        with self.store._tx() as conn:
            for r in conn.execute("SELECT id FROM cl_posts WHERE user_id = ?", (user,)).fetchall():
                self._wipe(conn, r["id"])
            for t in conn.execute("SELECT id FROM cl_threads WHERE buyer_user = ?", (user,)).fetchall():
                conn.execute("DELETE FROM cl_messages WHERE thread_id = ?", (t["id"],))
            conn.execute("DELETE FROM cl_threads WHERE buyer_user = ?", (user,))
            conn.execute("DELETE FROM cl_messages WHERE from_user = ?", (user,))
            conn.execute("DELETE FROM cl_visits WHERE buyer_user = ?", (user,))
            conn.execute("DELETE FROM cl_reports WHERE user_id = ?", (user,))
