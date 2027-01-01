"""Shop link (owner 2026-11-22, design artifact GyGuSkNsVrf6cxXQBZk7h4): ONE free public page per shop,
``askodox.com/s/<slug>`` -- menu with prices, order on WhatsApp (a ready message), call, map, the shop's OWN UPI,
offer line, stars, follow / app banner, and "get the app" after an order. Proxied on askodox.com (website Caddyfile).

Rules:
- Only the shop OWNER (signed in with their own OTP) turns a link on: a page in a shop's name never exists without
  them. Managers / accountants (``reports``) may read it and its counts; other staff never.
- The money goes straight to the shop's own UPI (``payment_methods``); ASKODOX never holds it.
- No customer identity is stored: the page counts views / taps per day only (``shop_link_counts``).
- An old slug keeps working (``shop_link_aliases`` -> 301 to the new one) so printed posters never break.
- Offer / about lines refuse web links (a shop page must never carry a phishing link).
"""
from __future__ import annotations

import json
import logging
import re
import secrets
import sqlite3
import threading
import time
from contextlib import closing
from datetime import datetime, timedelta, timezone
from difflib import SequenceMatcher
from typing import Any, Callable, Dict, List, Optional
from urllib.parse import quote

from app.services import item_page, link_orders, turn_view
from app.services.name_sound import latin, sound
from app.services.pos_store import PosError, PosStore

PUBLIC_BASE = "https://askodox.com/s/"
PLAY_URL = "https://play.google.com/store/apps/details?id=com.askodox.askodox"
IST = timezone(timedelta(hours=5, minutes=30))

SCHEMA = [
    "CREATE TABLE IF NOT EXISTS shop_links (business_id TEXT PRIMARY KEY, slug TEXT NOT NULL UNIQUE,"
    " enabled INTEGER NOT NULL DEFAULT 1, settings TEXT NOT NULL DEFAULT '{}', created_by TEXT NOT NULL,"
    " created_at TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS shop_link_aliases (slug TEXT PRIMARY KEY, business_id TEXT NOT NULL, at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS shop_link_counts (business_id TEXT NOT NULL, day TEXT NOT NULL, kind TEXT NOT NULL,"
    " n INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, day, kind))",
    link_orders.TABLE,
]

# Owner 2026-11-23 ("orders come in the app; WhatsApp too?" -> "into the app + WhatsApp backup"): a customer WITHOUT
# the app orders from the page with a name + phone; the order lands in the shop's Live orders like any app order.
MAX_LINK_ORDERS_PER_DAY = 150  # per shop, only orders the shop took; a person is limited by the desk's 3 running orders per phone
# The number on the form is not proven. Before 2026-12-28 one address with made-up numbers could use up a shop's 150 in 25
# minutes and real customers were turned away. Now one address may leave this many orders that no shop has taken.
MAX_WAITING_PER_VISITOR = 5  # in one shop, in one day
MAX_WAITING_PER_VISITOR_ALL = 15  # over all shops
NOT_TAKEN = ("placed", "rejected", "cancelled")
# Not one address but many: link_orders.py ends what new numbers may leave waiting in a shop (40) and asks the shop once.
WEB_CUSTOMER_PREFIX = "weblink-"

# What the page counts (no person, only how many): a page view, the two order ways, call / map / pay taps,
# a WhatsApp chat, the app banner, follow (opens the app page) and "a free link for my shop too".
# "install" (owner 2026-11-25, phase 2): the app was installed from this shop's link (Play install referrer).
COUNT_KINDS = ("view", "order_shop", "order_wa", "order_app", "call", "chat", "map", "pay", "app", "follow", "join", "drive",
               "install")

COLORS: Dict[str, str] = {"green": "#0B7A4B", "blue": "#1D4ED8", "maroon": "#9D1D5A", "orange": "#C2410C",
                          "purple": "#6D28D9", "dark": "#1E293B"}

DEFAULTS: Dict[str, Any] = {"show_menu": True, "show_prices": True, "show_call": True, "show_map": True,
                            "show_pay": True, "show_google": True, "offer": "", "about": "", "color": "green", "whatsapp": ""}

RESERVED = {"admin", "api", "app", "askodox", "help", "support", "login", "signin", "www", "shop", "shops", "static",
            "staff", "official", "pay", "bill", "bills", "order", "orders", "play", "store", "s", "p", "b", "go",
            "about", "terms", "privacy", "contact", "news", "jobs", "test", "demo", "null", "none", "undefined"}

KIND_LABELS: Dict[str, tuple] = {
    "general": ("Shop", "షాప్"), "kirana": ("Kirana store", "కిరాణా షాప్"), "supermarket": ("Supermarket", "సూపర్ మార్కెట్"),
    "meat_fish": ("Meat & fish", "చికెన్ / మటన్ / చేపలు"), "restaurant": ("Hotel & food", "హోటల్ / ఫుడ్"),
    "pharmacy": ("Medical shop", "మెడికల్ షాప్"), "salon": ("Salon", "సెలూన్"), "repair": ("Repairs", "రిపేర్ షాప్"),
    "wholesale": ("Wholesale", "హోల్‌సేల్"), "clothing": ("Clothes", "బట్టల షాప్"), "electronics": ("Electronics", "ఎలక్ట్రానిక్స్"),
    "jewellery": ("Jewellery", "నగల షాప్"), "bakery": ("Bakery", "బేకరీ"), "vegetables": ("Vegetables", "కూరగాయలు"),
    "hardware": ("Hardware", "హార్డ్‌వేర్"), "stationery": ("Stationery", "స్టేషనరీ"),
}

_SLUG_OK = re.compile(r"^[a-z0-9](?:[a-z0-9]|-(?=[a-z0-9])){2,29}$")
_WEB_LINK = re.compile(r"(https?://|www\.|\b[a-z0-9-]+\.(?:com|in|net|org|ly|io|co|me|xyz|top|link|site|app)\b)", re.I)
_WEIGHED = {"kg", "g", "l", "ml", "m"}


def clean_slug(text: str) -> str:
    """Lower-case letters, digits and single hyphens; spaces / dots / underscores -> hyphen; others dropped."""
    s = re.sub(r"[\s._/]+", "-", str(text or "").strip().lower())
    s = re.sub(r"[^a-z0-9-]", "", s)
    s = re.sub(r"-{2,}", "-", s).strip("-")
    return s[:30].strip("-")


# English words shops write in Indian letters ("చికెన్ మరియు మటన్ షాప్"), spelled the English way in the link name.
# Only the spelling of a suggested name (the owner may change it); every other word is written as it sounds.
_ENGLISH = ("chicken mutton fish eggs shop store stores center tea coffee hotel tiffin tiffins bakery sweets juice "
            "restaurant biryani fast food foods mess curry point corner house home general super market mart medical "
            "medicals pharmacy clinic hospital dental optical lab xerox print prints printing studio photo digital mobile "
            "mobiles electronics electrical electricals computers computer hardware steel furniture paints tiles glass "
            "cement motors auto garage tyres service services bike car travels tours tailor tailors ladies gents beauty "
            "parlour saloon spa gym fitness fashion textiles boutique collections footwear shoes jewellery gold fancy "
            "gift gifts toys books stationery school tuition institute academy college kirana provision provisions "
            "vegetables fruits flowers dairy milk water rice traders trading enterprises agency agencies wholesale "
            "finance financial utility real estate decorators events caterers catering laundry dry cleaning fresh new "
            "showroom").split()
# Heard spellings whose sound is too far from (or too short for) the English word.
_HEARD = {"ti": "tea", "shri": "sri", "jiraks": "xerox", "jeraks": "xerox", "jeroks": "xerox", "jhiraks": "xerox",
          "sentar": "center", "sentara": "center", "phyashan": "fashion", "phyashans": "fashions", "phaishan": "fashion",
          "sayi": "sai", "kaphe": "cafe", "photo": "photo", "jyus": "juice", "phast": "fast", "phud": "food"}
_JOIN_WORDS = {"mariyu", "aur", "tatha", "mattu", "marrum", "ani", "ane", "and"}


def _english_word(word: str) -> str:
    """One word as it sounds -> its English spelling when it is plainly one of ``_ENGLISH``, else itself."""
    if word in _HEARD:
        return _HEARD[word]
    best, score = word, 0.0
    for known in _ENGLISH:
        if known[0] == word[0] or sound(known)[:1] == sound(word)[:1]:
            if sound(known) == sound(word):
                close = SequenceMatcher(None, known, word).ratio()
                if close > score:
                    best, score = known, close
    return best if score >= 0.5 else word


def _as_said(word: str) -> str:
    """An Indian-script word in Latin letters the way people write it: సెంటర్ -> sentar (not semtar), राम -> ram."""
    word = word.replace("\u200c", "").replace("\u200d", "")
    # The dot (anusvara) is an "n" before every sound but p / b / m: శంకర్ -> shankar, అంబికా stays ambika.
    word = "".join(chr(ord(ch) - 0x02 + 0x28) + chr(ord(ch) - 0x02 + 0x4D)
                   if (0x0900 <= ord(ch) <= 0x0D7F and ord(ch) % 0x80 == 0x02 and i + 1 < len(word)
                       and not 0x2A <= ord(word[i + 1]) % 0x80 <= 0x2E) else ch for i, ch in enumerate(word))
    out = latin(word)
    # Hindi / Marathi / Bengali / Punjabi / Gujarati do not say the last bare consonant's "a".
    if len(out) > 3 and "\u0900" <= word[-1] < "\u0b00" and (ord(word[-1]) - 0x0900) % 0x80 in range(0x15, 0x3A):
        out = out[:-1]
    return out


def slug_from_name(name: str) -> str:
    """The shop's name in English letters: Latin words stay as written, Indian letters are written as they sound.
    Whole words only, up to 26 letters (a cut word looks like a mistake on a poster)."""
    words: List[str] = []
    for raw in re.split(r"[\s._/&,()-]+", str(name or "")):
        indic = any("\u0900" <= ch <= "\u0d7f" for ch in raw)
        word = clean_slug(_as_said(raw) if indic else raw)
        if not word or (indic and word in _JOIN_WORDS):
            continue
        word = _english_word(word) if indic and word.isalpha() else word
        if words and len("-".join([*words, word])) > 26:
            break
        words.append(word)
    return "-".join(words)[:26].strip("-")


def slug_problem(slug: str) -> str:
    """'' = fine; else a short reason key (too_short / format / reserved)."""
    if len(slug) < 3:
        return "too_short"
    if not _SLUG_OK.match(slug):
        return "format"
    if slug in RESERVED or slug.startswith("askodox"):
        return "reserved"
    return ""


def ten_digits(phone: Any) -> str:
    d = re.sub(r"\D", "", str(phone or ""))
    if len(d) == 12 and d.startswith("91"):
        d = d[2:]
    elif len(d) == 11 and d.startswith("0"):
        d = d[1:]
    return d if len(d) == 10 and d[0] in "6789" else ""


def _rupees(paise: int) -> str:
    paise = int(paise or 0)
    return f"₹{paise // 100:,}" if paise % 100 == 0 else f"₹{paise / 100:,.2f}"


def _qty_text(qty: float) -> str:
    return f"{qty:g}"


def play_link(slug: str, source: str = "shop_link") -> str:
    """The Play Store page with the shop in the install referrer (read by the app in phase 2)."""
    return PLAY_URL + "&referrer=" + quote(f"utm_source={source}&utm_campaign={slug}", safe="")



# ---- page-view counts kept in memory, written in sums (see ShopLinks.count)
_COUNTS_LOCK = threading.Lock()
_COUNTS: Dict[tuple, int] = {}
_COUNTS_FLUSHER: Optional[threading.Thread] = None
COUNTS_FLUSH_SECONDS = 5.0


def _counts_add(db_path: str, business_id: str, day: str, kind: str) -> None:
    global _COUNTS_FLUSHER
    with _COUNTS_LOCK:
        key = (db_path, business_id, day, kind)
        _COUNTS[key] = _COUNTS.get(key, 0) + 1
        if _COUNTS_FLUSHER is None or not _COUNTS_FLUSHER.is_alive():
            _COUNTS_FLUSHER = threading.Thread(target=_counts_loop, name="shop-link-counts", daemon=True)
            _COUNTS_FLUSHER.start()


def _counts_pending(db_path: str, business_id: str) -> List[tuple]:
    with _COUNTS_LOCK:
        return [(day, kind, n) for (path, biz, day, kind), n in _COUNTS.items() if path == db_path and biz == business_id]


def counts_flush() -> int:
    """Write the sums now (also called by the flusher thread). A failed write keeps the sums for the next try."""
    with _COUNTS_LOCK:
        batch = dict(_COUNTS)
        _COUNTS.clear()
    written = 0
    by_path: Dict[str, List[tuple]] = {}
    for (path, biz, day, kind), n in batch.items():
        by_path.setdefault(path, []).append((biz, day, kind, n))
    for path, rows in by_path.items():
        try:
            with closing(sqlite3.connect(path, timeout=10, isolation_level=None)) as conn:
                conn.execute("BEGIN IMMEDIATE")
                conn.executemany("INSERT INTO shop_link_counts (business_id, day, kind, n) VALUES (?, ?, ?, ?)"
                                 " ON CONFLICT(business_id, day, kind) DO UPDATE SET n = n + excluded.n", rows)
                conn.execute("COMMIT")
                written += len(rows)
        except sqlite3.Error:
            with _COUNTS_LOCK:  # keep them for the next try (a count never fails a page)
                for biz, day, kind, n in rows:
                    key = (path, biz, day, kind)
                    _COUNTS[key] = _COUNTS.get(key, 0) + n
    return written


def _counts_loop() -> None:
    while True:
        time.sleep(COUNTS_FLUSH_SECONDS)
        try:
            counts_flush()
        except Exception:  # noqa: BLE001 -- the flusher never dies on one bad write
            pass

class ShopLinks:
    def __init__(self, store: PosStore, *,
                 menu: Optional[Callable[[sqlite3.Connection, str], List[Dict[str, Any]]]] = None,
                 upi: Optional[Callable[[str], Optional[Dict[str, Any]]]] = None,
                 clock: Optional[Callable[[], datetime]] = None, desk: Optional[Callable[[], Any]] = None) -> None:
        """``menu(conn, business_id)`` = the shop's live menu (the front desk's own list); ``upi(owner_user_id)`` =
        {"upi_id", "payee_name", "upi_link"} of the owner's default UPI or None; ``desk()`` = the front desk service
        (orders into the shop's app)."""
        self.store = store
        self.desk = desk
        self.menu = menu or (lambda conn, business_id: [])
        self.upi = upi or (lambda owner: None)
        self.clock = clock or (lambda: datetime.now(IST))
        with closing(store._connect()) as conn:
            for statement in SCHEMA:
                conn.execute(statement)
            link_orders.ensure_schema(conn)

    # ------------------------------------------------------------------ helpers
    def _now(self) -> str:
        return self.clock().isoformat(timespec="seconds")

    def _day(self, delta: int = 0) -> str:
        return (self.clock().astimezone(IST) + timedelta(days=delta)).date().isoformat()

    @staticmethod
    def _settings(raw: Any) -> Dict[str, Any]:
        try:
            data = json.loads(raw) if isinstance(raw, str) else dict(raw or {})
        except (TypeError, ValueError):
            data = {}
        return {**DEFAULTS, **{k: v for k, v in data.items() if k in DEFAULTS}}

    def _link_row(self, conn: sqlite3.Connection, business_id: str) -> Optional[sqlite3.Row]:
        return conn.execute("SELECT * FROM shop_links WHERE business_id = ?", (business_id,)).fetchone()

    def _taken(self, conn: sqlite3.Connection, slug: str, business_id: str) -> bool:
        row = conn.execute("SELECT business_id FROM shop_links WHERE slug = ?", (slug,)).fetchone()
        if row and row["business_id"] != business_id:
            return True
        alias = conn.execute("SELECT business_id FROM shop_link_aliases WHERE slug = ?", (slug,)).fetchone()
        return bool(alias and alias["business_id"] != business_id)

    def suggest(self, conn: sqlite3.Connection, business_id: str, name: str, template: str) -> str:
        """A free slug from the shop's own name in any Indian script; no usable name -> the shop kind + a short number."""
        base = slug_from_name(name)
        if slug_problem(base):
            kind = clean_slug(KIND_LABELS.get(template, ("shop",))[0]) or "shop"
            base = f"{kind}-{secrets.randbelow(9000) + 1000}"
        base = base[:26].strip("-")
        if slug_problem(base) == "reserved":
            base = f"{base}-shop"
        slug, n = base, 2
        while self._taken(conn, slug, business_id):
            slug = f"{base}-{n}"
            n += 1
        return slug

    def _out(self, row: sqlite3.Row) -> Dict[str, Any]:
        return {"slug": row["slug"], "enabled": bool(row["enabled"]), "url": PUBLIC_BASE + row["slug"],
                **self._settings(row["settings"]), "updated_at": row["updated_at"]}

    # ------------------------------------------------------------------ owner side
    @staticmethod
    def sms_card(name: str, url: str, upi_id: str = "") -> str:
        """ASKODOX Lite step 6 (owner 2026-11-23): one plain SMS (<= 160 Latin characters, no app needed) a shop
        sends to keypad / small phones: shop name, the light page (menu + order) and the owner's own UPI id."""
        link = url.replace("https://", "")
        tail = f" UPI: {upi_id}" if upi_id else ""
        head = " ".join(str(name or "").split())
        text = f"{head} - menu & order: {link}{tail}"
        if len(text) > 160:
            room = max(10, 160 - len(text) + len(head))
            text = f"{head[:room].rstrip()} - menu & order: {link}{tail}"
        return text[:160]

    def get(self, business_id: str, user: str) -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            role = self.store._require(conn, business_id, user, "reports")
            biz = self.store._business_row(conn, business_id)
            row = self._link_row(conn, business_id)
            suggested = row["slug"] if row else self.suggest(conn, business_id, biz["name"], biz["template"])
            stats = self._stats(conn, business_id)
        upi = self.upi(biz["owner_user_id"]) or {}
        # The WhatsApp box starts with the shop phone, else the owner's own sign-in number (shown to the owner only):
        # a shop made from the short setup card has no phone, and an empty box meant no WhatsApp orders.
        own = ten_digits(biz["owner_user_id"]) if role == "owner" else ""
        return {"link": self._out(row) if row else None, "suggested_slug": suggested, "base": PUBLIC_BASE,
                "whatsapp_default": ten_digits(biz["phone"]) or own,
                "my_role": role, "can_change": role == "owner", "has_upi": bool(upi.get("upi_id")),
                "upi_id": upi.get("upi_id", ""), "shop": {"name": biz["name"], "phone": biz["phone"],
                                                          "template": biz["template"], "address": biz["address"]},
                "colors": COLORS, "stats": stats,
                "sms_text": self.sms_card(biz["name"], PUBLIC_BASE + (row["slug"] if row else suggested),
                                          upi.get("upi_id", "")) if row else ""}

    def check_slug(self, business_id: str, user: str, slug: str) -> Dict[str, Any]:
        cleaned = clean_slug(slug)
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "reports")
            problem = slug_problem(cleaned) or ("taken" if self._taken(conn, cleaned, business_id) else "")
        return {"slug": cleaned, "ok": not problem, "problem": problem, "url": PUBLIC_BASE + cleaned}

    def save(self, business_id: str, user: str, body: Dict[str, Any]) -> Dict[str, Any]:
        with self.store._tx() as conn:
            role = self.store._require(conn, business_id, user, "settings")
            if role != "owner":
                raise PosError(403, "owner_only", "Only the shop owner can make or change the shop link.")
            biz = self.store._business_row(conn, business_id)
            row = self._link_row(conn, business_id)
            current = self._settings(row["settings"]) if row else dict(DEFAULTS)
            slug = clean_slug(body.get("slug") or (row["slug"] if row else ""))
            if not slug:
                slug = self.suggest(conn, business_id, biz["name"], biz["template"])
            problem = slug_problem(slug)
            if problem:
                raise PosError(422, f"slug_{problem}", "Link name: 3-30 English letters / numbers / hyphens.")
            if self._taken(conn, slug, business_id):
                raise PosError(409, "slug_taken", "Another shop already has this link name. Try another.")
            settings = dict(current)
            for key in ("show_menu", "show_prices", "show_call", "show_map", "show_pay", "show_google"):
                if key in body:
                    settings[key] = bool(body[key])
            for key, limit in (("offer", 80), ("about", 120)):
                if key in body:
                    text = re.sub(r"\s+", " ", str(body.get(key) or "")).strip()[:limit]
                    if _WEB_LINK.search(text):
                        raise PosError(422, "no_links", "Web links are not allowed on the shop page.")
                    settings[key] = text
            if "color" in body:
                color = str(body.get("color") or "")
                if color not in COLORS:
                    raise PosError(422, "color", "Choose one of the colours.")
                settings["color"] = color
            if "whatsapp" in body:
                raw = str(body.get("whatsapp") or "").strip()
                number = ten_digits(raw)
                if raw and not number:
                    raise PosError(422, "whatsapp", "WhatsApp number: 10 digits starting with 6-9.")
                settings["whatsapp"] = number
            if not row and not settings["whatsapp"] and "whatsapp" not in body:
                settings["whatsapp"] = ten_digits(biz["phone"]) or ten_digits(biz["owner_user_id"])
            enabled = bool(body.get("enabled", row["enabled"] if row else True))
            now = self._now()
            if row is None:
                conn.execute("INSERT INTO shop_links (business_id, slug, enabled, settings, created_by, created_at, updated_at)"
                             " VALUES (?, ?, ?, ?, ?, ?, ?)",
                             (business_id, slug, 1 if enabled else 0, json.dumps(settings), user, now, now))
            else:
                if row["slug"] != slug:  # the old name keeps working (printed posters)
                    conn.execute("INSERT OR REPLACE INTO shop_link_aliases (slug, business_id, at) VALUES (?, ?, ?)",
                                 (row["slug"], business_id, now))
                    conn.execute("DELETE FROM shop_link_aliases WHERE slug = ?", (slug,))
                conn.execute("UPDATE shop_links SET slug = ?, enabled = ?, settings = ?, updated_at = ? WHERE business_id = ?",
                             (slug, 1 if enabled else 0, json.dumps(settings), now, business_id))
            saved = self._link_row(conn, business_id)
        return {"link": self._out(saved)}

    def _stats(self, conn: sqlite3.Connection, business_id: str) -> Dict[str, Any]:
        today, week, month = self._day(), self._day(-6), self._day(-29)
        out: Dict[str, Dict[str, int]] = {"today": {}, "week": {}, "month": {}}
        rows = [(r["day"], r["kind"], int(r["n"])) for r in conn.execute(
            "SELECT day, kind, n FROM shop_link_counts WHERE business_id = ? AND day >= ?", (business_id, month))]
        rows += _counts_pending(self.store.db_path, business_id)
        for day, kind, n in rows:
            if day < month:
                continue
            for span, since in (("today", today), ("week", week), ("month", month)):
                if day >= since:
                    out[span][kind] = out[span].get(kind, 0) + n
        return out

    def stats(self, business_id: str, user: str) -> Dict[str, Any]:
        with closing(self.store._connect()) as conn:
            self.store._require(conn, business_id, user, "reports")
            return self._stats(conn, business_id)

    # ------------------------------------------------------------------ public side
    def resolve(self, slug: str) -> Dict[str, Any]:
        """{"business_id", "slug"} for a live link; {"moved": new} for an old name; {} when unknown."""
        cleaned = clean_slug(slug)
        if not cleaned:
            return {}
        with closing(self.store._connect()) as conn:
            row = conn.execute("SELECT business_id, slug, enabled FROM shop_links WHERE slug = ?", (cleaned,)).fetchone()
            if row is None:
                alias = conn.execute("SELECT l.slug FROM shop_link_aliases a JOIN shop_links l ON l.business_id = a.business_id"
                                     " WHERE a.slug = ?", (cleaned,)).fetchone()
                return {"moved": alias["slug"]} if alias else {}
        if not row["enabled"]:
            return {"off": True}
        return {"business_id": row["business_id"], "slug": row["slug"]}

    def photo(self, slug: str, product_id: str) -> Optional[tuple]:
        """(bytes, mime) of one menu item's photo on a live link whose menu is shown; None otherwise."""
        found = self.resolve(slug)
        if not found.get("business_id"):
            return None
        with closing(self.store._connect()) as conn:
            if not self._settings(self._link_row(conn, found["business_id"])["settings"])["show_menu"]:
                return None
            row = conn.execute("SELECT image, mime FROM pos_product_photos WHERE product_id = ? AND business_id = ?",
                               (product_id, found["business_id"])).fetchone()
        return (bytes(row["image"]), str(row["mime"] or "image/jpeg")) if row is not None else None

    def clip(self, slug: str, product_id: str) -> Optional[sqlite3.Row]:
        """One menu item's own reel (shop video, owner 2026-12-04) on a live link whose menu is shown; None otherwise."""
        found = self.resolve(slug)
        if not found.get("business_id"):
            return None
        with closing(self.store._connect()) as conn:
            if not self._settings(self._link_row(conn, found["business_id"])["settings"])["show_menu"]:
                return None
            try:
                return conn.execute("SELECT c.* FROM pos_product_clips c JOIN pos_products p ON p.id = c.product_id"
                                    " WHERE c.product_id = ? AND c.business_id = ? AND p.active = 1",
                                    (product_id, found["business_id"])).fetchone()
            except sqlite3.Error:
                return None

    def turn(self, slug: str, product_id: str) -> str:
        """One menu item's view from all sides (turn_view.py) on a live link whose menu is shown; '' otherwise."""
        found = self.resolve(slug)
        if not found.get("business_id"):
            return ""
        with closing(self.store._connect()) as conn:
            if not self._settings(self._link_row(conn, found["business_id"])["settings"])["show_menu"]:
                return ""
            return turn_view.live_in(conn, found["business_id"]).get(product_id, "")

    def installed(self, slug: str) -> Dict[str, Any]:
        """The app was installed from this shop's link: counted (a number only), and the shop to open is returned."""
        found = self.resolve(slug)
        if found.get("moved"):
            found = self.resolve(found["moved"])
        if not found.get("business_id"):
            return {}
        self.count(found["business_id"], "install")
        with closing(self.store._connect()) as conn:
            name = self.store._business_row(conn, found["business_id"])["name"]
        return {"business_id": found["business_id"], "slug": found["slug"], "name": name}

    def opened(self, slug: str) -> Dict[str, Any]:
        """A shop's link was tapped on a phone that has the app (owner 2027-01-01: it opened Home, on the business side): which
        shop it is, and whether its menu may be shown there. {} = no such link any more."""
        found = self.resolve(slug)
        if found.get("moved"):
            found = self.resolve(found["moved"])
        if not found.get("business_id"):
            return {}
        self.count(found["business_id"], "view")
        with closing(self.store._connect()) as conn:
            name = self.store._business_row(conn, found["business_id"])["name"]
            menu = self._settings(self._link_row(conn, found["business_id"])["settings"])["show_menu"]
        return {"business_id": found["business_id"], "slug": found["slug"], "name": name, "menu": bool(menu)}

    def count(self, business_id: str, kind: str) -> None:
        """Adds 1 in memory; a background thread writes the sums every few seconds (load test 2026-12-19: one write per
        page view put every shop page in the queue behind order writes). The owner's numbers include what is not
        written yet (``_stats``)."""
        if kind not in COUNT_KINDS:
            return
        _counts_add(self.store.db_path, business_id, self._day(), kind)

    def public(self, slug: str) -> Optional[Dict[str, Any]]:
        found = self.resolve(slug)
        if not found.get("business_id"):
            return None
        business_id = found["business_id"]
        with closing(self.store._connect()) as conn:
            biz = self.store._business_row(conn, business_id)
            settings = self._settings(self._link_row(conn, business_id)["settings"])
            keys = biz.keys()
            status = (biz["status"] if "status" in keys else "open") or "open"
            items: List[Dict[str, Any]] = []
            if settings["show_menu"]:
                try:
                    items = [i for i in self.menu(conn, business_id) if i.get("name")]
                except Exception:
                    items = []
            # Phase 2 (owner 2026-11-25): the shop's own item photos on its public menu (never another shop's).
            try:
                with_photo = {r[0] for r in conn.execute(
                    "SELECT product_id FROM pos_product_photos WHERE business_id = ?", (business_id,))}
            except sqlite3.Error:
                with_photo = set()
            try:
                with_clip = {r[0] for r in conn.execute(
                    "SELECT product_id FROM pos_product_clips WHERE business_id = ?", (business_id,))}
            except sqlite3.Error:
                with_clip = set()
            turns = turn_view.live_in(conn, business_id)
            try:  # the two lines about an item that its own page shows (owner 2027-01-01)
                about = {r[0]: item_page.for_buyers(item_page._attributes(r[1]).get("about")) for r in conn.execute(
                    "SELECT id, attributes FROM pos_products WHERE business_id = ? AND attributes LIKE '%about%'", (business_id,))}
            except sqlite3.Error:
                about = {}
            try:  # owner 2026-12-22: kinds this shop wants paid first -- said on the page before the order goes
                pay_first = [k for k in ("delivery", "takeaway") if self.desk is not None
                             and self.desk().pays_first(conn, business_id, k)]
            except Exception:
                pay_first = []
            for item in items:
                item["photo"] = str(item.get("id")) in with_photo
                item["clip"] = str(item.get("id")) in with_clip
                item["about"] = about.get(str(item.get("id"))) or item_page.for_buyers(item.get("about"))
                item["turn"] = bool(turns.get(str(item.get("id"))))
            rating: Dict[str, Any] = {"average": None, "count": 0}
            try:
                from app.services.pos_ratings import PosRatings

                rating = PosRatings.summary(conn, business_id)
            except Exception:
                pass
            followers = 0
            try:
                followers = int(conn.execute("SELECT COUNT(*) AS n FROM shop_follows WHERE business_id = ?",
                                             (business_id,)).fetchone()["n"])
            except Exception:
                pass
            from app.services.shop_follows import profile_place

            # The owner hid the map: neither the pin nor the address of the shop's details gets out here.
            words, pin = profile_place(conn, business_id) if settings["show_map"] else ("", None)
        upi = (self.upi(biz["owner_user_id"]) or {}) if settings["show_pay"] else {}
        kind_en, kind_te = KIND_LABELS.get(biz["template"], KIND_LABELS["general"])
        return {"business_id": business_id, "slug": found["slug"], "url": PUBLIC_BASE + found["slug"],
                "name": biz["name"], "owner": biz["owner_user_id"], "kind_en": kind_en, "kind_te": kind_te, "address": biz["address"] or words,
                "pin": pin,
                "phone": ten_digits(biz["phone"]) if settings["show_call"] else "",
                "whatsapp": settings["whatsapp"], "status": status, "settings": settings,
                "color": COLORS.get(settings["color"], COLORS["green"]), "items": items, "rating": rating,
                "followers": followers, "upi_id": upi.get("upi_id", ""), "upi_link": upi.get("upi_link", ""),
                "can_order": status == "open" and bool(items) and settings["show_menu"],
                "app_orders": self.desk is not None, "pay_first": pay_first,
                "play": play_link(found["slug"]), "join": play_link(found["slug"], "shop_link_join")}

    def order(self, page: Dict[str, Any], quantities: Dict[str, Any], name: str = "", note: str = "") -> Dict[str, Any]:
        """The customer's picks -> lines, a rough total and the WhatsApp message (nothing is saved)."""
        menu = {str(i.get("id")): i for i in page.get("items") or [] if i.get("available", True) and not i.get("ask_price")}
        lines: List[Dict[str, Any]] = []
        total = 0
        for item_id, raw in list(quantities.items())[:120]:
            item = menu.get(str(item_id))
            if item is None:
                continue
            try:
                qty = float(str(raw).replace(",", ".").strip() or 0)
            except ValueError:
                continue
            weighed = str(item.get("unit") or "") in _WEIGHED
            qty = round(qty * 4) / 4 if weighed else float(int(qty))
            if qty <= 0:
                continue
            qty = min(qty, 50.0)
            amount = int(round(int(item.get("price_paise") or 0) * qty))
            total += amount
            lines.append({"id": item.get("id"), "name": item.get("name"), "qty": qty, "unit": item.get("unit") or "",
                          "amount_paise": amount})
            if len(lines) >= 40:
                break
        name = re.sub(r"\s+", " ", str(name or "")).strip()[:40]
        note = re.sub(r"\s+", " ", str(note or "")).strip()[:160]
        show_prices = bool(page.get("settings", {}).get("show_prices", True))
        text_lines = [f"నమస్తే {page.get('name', '')} 🙏", "ASKODOX లింక్ నుండి ఆర్డర్:"]
        for line in lines:
            unit = f" {line['unit']}" if line["unit"] in _WEIGHED else ""
            price = f" — {_rupees(line['amount_paise'])}" if show_prices else ""
            text_lines.append(f"• {_qty_text(line['qty'])}{unit} × {line['name']}{price}")
        if show_prices and lines:
            text_lines.append(f"మొత్తం సుమారు {_rupees(total)}")
        if name:
            text_lines.append(f"పేరు: {name}")
        if note:
            text_lines.append(f"గమనిక: {note}")
        text_lines.append(page.get("url", ""))
        text = "\n".join(text_lines)
        wa = ""
        if page.get("whatsapp") and lines:
            wa = f"https://wa.me/91{page['whatsapp']}?text={quote(text, safe='')}"
        return {"lines": lines, "total_paise": total, "text": text, "whatsapp_url": wa}


    # ------------------------------------------------------------------ orders into the shop's app
    def _room_for(self, conn: sqlite3.Connection, business_id: str, visitor: str, known: bool = False, phone: str = "") -> None:
        """Refuses when the shop has taken its 150 of the day, when this visitor (a tag, never the address itself) already left
        orders that nobody took, or when too many orders of new numbers wait in this shop. An order a shop refused or never took
        does not use up the shop's day. ``known`` = a customer of this shop: never held back. ``phone`` = the shop's own number,
        when its page shows one."""
        if known:
            return
        call = f"షాప్‌కి కాల్ చేయండి: {phone}" if phone else "షాప్‌కి కాల్ చేయండి."
        printed = " AND o.order_id NOT IN (SELECT order_id FROM pos_print_jobs)" \
            if conn.execute("SELECT 1 FROM sqlite_master WHERE name = 'pos_print_jobs'").fetchone() else ""
        # print orders (QR print) have their own cap (pos_print.PRINT_ORDERS_PER_DAY), never these 150
        idle = f"(d.stage IN ({','.join('?' * len(NOT_TAKEN))}) OR {link_orders.UNPAID_FIRST})"
        base = f" FROM shop_link_orders o JOIN pos_desk_orders d ON d.id = o.order_id WHERE o.day = ?{printed}"
        taken = conn.execute(f"SELECT COUNT(*){base} AND o.business_id = ? AND NOT {idle}",
                             (self._day(), business_id, *NOT_TAKEN)).fetchone()[0]
        if taken >= MAX_LINK_ORDERS_PER_DAY:
            raise PosError(429, "busy", f"ఈ రోజు ఈ షాప్‌కి లింక్ ఆర్డర్లు చాలా వచ్చాయి. {call}")
        since = (self.desk()._now() if self.desk is not None else self.clock()) - timedelta(hours=link_orders.DOOR_HOURS)
        if len(link_orders.waiting(conn, business_id, since.isoformat())) >= link_orders.MOST_WAITING:
            raise PosError(429, "busy", f"ఈ షాప్‌లో చాలా ఆర్డర్లు ఆగి ఉన్నాయి, మీ ఆర్డర్ పంపలేదు. {call}")
        if not visitor:
            # The address is not known (our website sent no key): everybody looks like one person, so there is more room than for
            # one, but it ends too, also when the shop keeps turning them down.
            left = conn.execute(f"SELECT COUNT(*){base} AND o.business_id = ? AND o.visitor = '' AND o.known = 0 AND {idle}"
                                " AND COALESCE(d.reason, '') NOT LIKE 'auto:%'", (self._day(), business_id, *NOT_TAKEN)).fetchone()[0]
            if left >= link_orders.MOST_WAITING:
                raise PosError(429, "busy", f"ఈ షాప్‌లో చాలా ఆర్డర్లు ఆగి ఉన్నాయి, మీ ఆర్డర్ పంపలేదు. {call}")
            return
        here, everywhere = conn.execute(f"SELECT COALESCE(SUM(o.business_id = ?), 0), COUNT(*){base} AND o.visitor = ? AND o.known = 0 AND {idle}",
                                        (business_id, self._day(), visitor, *NOT_TAKEN)).fetchone()
        if here >= MAX_WAITING_PER_VISITOR or everywhere >= MAX_WAITING_PER_VISITOR_ALL:
            raise PosError(429, "busy", f"ముందు పంపిన ఆర్డర్లను షాప్ ఇంకా తీసుకోలేదు, ఇది పంపలేదు. {call}")

    def place_order(self, page: Dict[str, Any], form: Dict[str, Any], visitor: str = "") -> Dict[str, Any]:
        """The page's form -> one front desk order in the shop's app (source ``shop_link``). Returns {"token"}.
        The phone is the customer's own word (not OTP-checked): the shop sees that, calls before cooking if unsure, and
        the desk allows 3 running orders per phone; a shop gets at most MAX_LINK_ORDERS_PER_DAY link orders a day."""
        if self.desk is None or not page.get("can_order"):
            raise PosError(409, "no_orders", "ఈ షాప్ ఇప్పుడు ఆర్డర్లు తీసుకోవడం లేదు.")
        if str(form.get("website") or "").strip():  # the hidden box people never fill
            raise PosError(400, "form", "Please try again.")
        phone = ten_digits(form.get("phone"))
        if not phone:
            raise PosError(400, "phone", "మీ ఫోన్ నంబర్ (10 అంకెలు) రాయండి — షాప్ మీకు కాల్ చేస్తుంది.")
        name = re.sub(r"\s+", " ", str(form.get("name") or "")).strip()[:40]
        if len(name) < 2:
            raise PosError(400, "name", "మీ పేరు రాయండి.")
        kind = "delivery" if str(form.get("kind") or "") == "delivery" else "takeaway"
        address = re.sub(r"\s+", " ", str(form.get("address") or "")).strip()[:240]
        if kind == "delivery" and len(address) < 6:
            raise PosError(400, "address", "డెలివరీకి చిరునామా రాయండి.")
        quantities = {key[2:]: value for key, value in form.items() if str(key).startswith("q_")}
        lines = self.order(page, quantities)["lines"]
        if not lines:
            raise PosError(400, "items", "ఏమీ ఎంచుకోలేదు — ఐటమ్ పక్కన ఎన్ని కావాలో రాయండి.")
        txn = re.sub(r"[^A-Za-z0-9-]", "", str(form.get("txn") or ""))[:40]
        if len(txn) < 8:
            txn = secrets.token_hex(8)
        business_id = page["business_id"]
        with closing(self.store._connect()) as conn:
            known = link_orders.knows(conn, business_id, phone)
            # The same order sent again (a second tap, the page loaded again) is that order: nothing new needs room.
            if conn.execute("SELECT 1 FROM pos_desk_orders WHERE business_id = ? AND client_txn_id = ?",
                            (business_id, f"link-{txn}")).fetchone() is None:
                self._room_for(conn, business_id, visitor, known, str(page.get("phone") or ""))
        note = re.sub(r"\s+", " ", str(form.get("note") or "")).strip()[:120]
        payload = {"client_txn_id": f"link-{txn}", "kind": kind, "name": name, "phone": phone, "address": address,
                   "notes": ("🔗 లింక్ ఆర్డర్ · ఫోన్ OTP తో సరిచూడలేదు. " + note).strip(),
                   "items": [{"product_id": line["id"], "qty": line["qty"]} for line in lines]}
        view = self.desk().place(WEB_CUSTOMER_PREFIX + phone, business_id, payload, source="shop_link")
        token, fresh = self.link_token(business_id, view["id"], visitor, known)
        if fresh:
            self.count(business_id, "order_shop")
            if not known:
                self._ask_shop(business_id)
        return {"token": token, "order": view}

    def _ask_shop(self, business_id: str) -> None:
        """Once, when several orders of new numbers wait: are these real? The card on the live orders page takes the answer."""
        try:
            desk = self.desk()
            with closing(self.store._connect()) as conn:
                many = link_orders.ask_now(conn, business_id)
                people = desk._targets(conn, business_id, "new") if many else []
            if many:
                desk._push(people, f"ఈ {many} లింక్ ఆర్డర్లు నిజమైనవేనా? · Are these {many} orders real?",
                           "కొత్త నంబర్లు, ఎవరూ ఒప్పుకోలేదు. ఒకేసారి చెప్పండి: అవును / సరిచెయ్యి / కాదు (New numbers. Answer for all at once)",
                           f"/desk/{business_id}", f"desk:{business_id}:linkask:{self._now()}")
        except Exception:  # noqa: BLE001 - the customer's order stands, the question can wait for the next one
            logging.getLogger(__name__).exception("shop link: the question to %s was not sent", business_id)

    def link_token(self, business_id: str, order_id: str, visitor: str = "", known: bool = False) -> tuple:
        """The random token of an order's public page (``/s/<slug>/o/<token>``): (token, made now). The same order sent
        twice keeps its first token."""
        with closing(self.store._connect()) as conn:
            row = conn.execute("SELECT token FROM shop_link_orders WHERE order_id = ?", (order_id,)).fetchone()
            if row:
                return row["token"], False
            token = secrets.token_urlsafe(16)
            conn.execute("INSERT INTO shop_link_orders (token, order_id, business_id, day, created_at, visitor, known) VALUES"
                         " (?, ?, ?, ?, ?, ?, ?)", (token, order_id, business_id, self._day(), self._now(), visitor, int(known)))
        return token, True

    def said_paid(self, page: Dict[str, Any], token: str) -> Optional[Dict[str, Any]]:
        row = self._link_order(page, token) if self.desk is not None else None
        return self.desk().said_paid(row["customer_user"], row["order_id"]) if row is not None else None

    def _link_order(self, page: Dict[str, Any], token: str) -> Optional[sqlite3.Row]:
        with closing(self.store._connect()) as conn:
            row = conn.execute("SELECT o.order_id, d.customer_user FROM shop_link_orders o JOIN pos_desk_orders d"
                               " ON d.id = o.order_id WHERE o.token = ? AND o.business_id = ?",
                               (str(token or "")[:64], page["business_id"])).fetchone()
        return row

    def order_status(self, page: Dict[str, Any], token: str) -> Optional[Dict[str, Any]]:
        row = self._link_order(page, token) if self.desk is not None else None
        if row is None:
            return None
        view = self.desk().view_mine(row["customer_user"], row["order_id"])
        try:  # the packing photo + yes / no (owner 2026-12-05): people without the app answer on this page
            view["pack"] = self._pack().latest_for_customer(row["customer_user"], row["order_id"])["pack"]
        except Exception:
            view["pack"] = None
        view["care_user"] = row["customer_user"]  # for the route only, it never reaches the page
        return view

    def _pack(self):
        from app.services.pos_pack_check import PosPackCheck

        return PosPackCheck(self.store, notify=getattr(self, "pack_notify", None))

    def pack_answer(self, page: Dict[str, Any], token: str, yes: bool, note: str = "") -> None:
        row = self._link_order(page, token) if self.desk is not None else None
        if row is not None:
            self._pack().answer(row["customer_user"], row["order_id"], yes, note)

    def pack_photo(self, page: Dict[str, Any], token: str, pid: str):
        row = self._link_order(page, token) if self.desk is not None else None
        return self._pack().photo_bytes(row["order_id"], pid) if row is not None else None

    def cancel_order(self, page: Dict[str, Any], token: str) -> Optional[Dict[str, Any]]:
        row = self._link_order(page, token) if self.desk is not None else None
        if row is None:
            return None
        return self.desk().cancel_mine(row["customer_user"], row["order_id"])
