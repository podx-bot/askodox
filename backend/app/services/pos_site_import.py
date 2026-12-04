"""A shop's OWN website -> its ASKODOX items (owner 2026-12-04: "they have only a website, no API -- their items must
show in ASKODOX too").

The seller pastes the website link once. ASKODOX reads what any website already publishes for search engines -- no API
work for the shop:

1. Shopify shops: the public ``/products.json`` list;
2. WooCommerce (WordPress) shops: the public Store API ``/wp-json/wc/store/v1/products``;
3. any other site: ``/sitemap.xml`` -> product-looking pages -> each page's own product data (schema.org / Open Graph,
   ``affiliate_catalog.parse_metadata``);
4. the link itself when it is one product page.

Owner rules kept here:

* only the shop's OWN website: the items go live only when the site shows the owner's sign-in number, or the short
  ASKODOX code we give is put on the site (``verified``). Anyone else's shop cannot be copied in;
* a preview first, saved only on the owner's yes (same ``import_menu`` as photos / video);
* every fetch goes through ``affiliate_catalog._open_public`` (public https hosts only, redirects re-checked, size and
  time bounded); a site that refuses is told honestly (``blocked``), never guessed;
* once a day the site is read again (periodic job ``site_sync``): a price follows the site only while the owner has
  not changed it in ASKODOX; out of stock on the site = "out today" here; gone from the site = hidden here (never
  deleted).
"""
from __future__ import annotations

import base64
import io
import json
import re
import secrets
import sqlite3
import xml.etree.ElementTree as ET
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple
from urllib.parse import urljoin, urlparse

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_site_links (business_id TEXT PRIMARY KEY, url TEXT NOT NULL, origin TEXT NOT NULL,"
    " verify_code TEXT NOT NULL, verified_at TEXT, how TEXT NOT NULL DEFAULT '', last_sync_at TEXT,"
    " last_count INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS pos_site_items (business_id TEXT NOT NULL, product_id TEXT NOT NULL,"
    " site_url TEXT NOT NULL, synced_price_paise INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (business_id, product_id))",
)

MAX_ITEMS = 200
MAX_PAGES = 40          # sitemap way: product pages opened per read
MAX_PHOTOS = 60         # photos fetched per read (the rest keep no photo until the next read)
THUMB_PX = 480
MAX_RUPEES = 1_00_00_000
SYNC_EVERY = timedelta(hours=20)
_PRODUCT_PATH = re.compile(r"/(products?|p|item|items|shop|store|catalog(ue)?|buy)/[^/?#]+", re.IGNORECASE)
_SKIP_PATH = re.compile(r"/(blog|news|tag|category|categories|collections?|pages?|policies|cart|account|search)(/|$)",
                        re.IGNORECASE)
_PHONE = re.compile(r"(?<!\d)(?:\+?91[\s-]?|0)?([6-9]\d{2}[\s-]?\d{3}[\s-]?\d{4}|[6-9]\d{4}[\s-]?\d{5})(?!\d)")

Fetch = Callable[[str], str]


def _now() -> datetime:
    return datetime.now(timezone.utc)


def origin_of(url: str) -> str:
    """'shop.example.in/products/x' -> 'https://shop.example.in' ('' when it is not a web address)."""
    raw = str(url or "").strip()
    if raw and "://" not in raw:
        raw = "https://" + raw
    parts = urlparse(raw)
    if parts.scheme not in ("https", "http") or not parts.hostname or "." not in parts.hostname:
        return ""
    return f"https://{parts.hostname.lower()}"


def page_url(url: str) -> str:
    raw = str(url or "").strip()
    if raw and "://" not in raw:
        raw = "https://" + raw
    parts = urlparse(raw)
    return f"https://{(parts.hostname or '').lower()}{parts.path or '/'}" + (f"?{parts.query}" if parts.query else "")


def _paise(value: Any, minor: int = 2, minor_units: bool = False) -> int:
    """'1,400.00' / 1400 / '140000' (minor units) -> paise; 0 when it is not a usable price."""
    try:
        if value is None or isinstance(value, bool):
            return 0
        number = float(re.sub(r"[^\d.]", "", str(value)) or "x")
    except (TypeError, ValueError):
        return 0
    rupees = number / (10 ** minor) if minor_units else number
    if rupees <= 0 or rupees > MAX_RUPEES:
        return 0
    return int(round(rupees * 100))


def _text(value: Any, limit: int) -> str:
    text = re.sub(r"<[^>]+>", " ", str(value or ""))
    return re.sub(r"\s+", " ", text).strip()[:limit]


def _item(name: str, price: int, *, url: str, image: str = "", brand: str = "", group: str = "", options: str = "",
          in_stock: Optional[bool] = None) -> Dict[str, Any]:
    return {"name": _text(name, 80), "price_paise": price, "needs_price": price <= 0, "price_from": "site" if price else "",
            "unit": "pcs", "today_only": False, "menu_group": _text(group, 40), "food_type": "", "brand": _text(brand, 40),
            "pack": _text(options, 30), "mrp_paise": None, "photo_b64": "", "image_url": image, "site_url": url,
            "in_stock": in_stock}


# ---------------------------------------------------------------- the four ways
def _shopify(origin: str, fetch_json: Fetch) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    for page in range(1, 5):
        data = json.loads(fetch_json(f"{origin}/products.json?limit=250&page={page}"))
        products = data.get("products") if isinstance(data, dict) else None
        if not isinstance(products, list) or not products:
            break
        for p in products:
            variants = [v for v in p.get("variants") or [] if isinstance(v, dict)]
            prices = [x for x in (_paise(v.get("price")) for v in variants) if x]
            options = ", ".join(dict.fromkeys(_text(v.get("title"), 20) for v in variants
                                              if _text(v.get("title"), 20).lower() not in ("", "default title")))
            images = [i.get("src") for i in p.get("images") or [] if isinstance(i, dict) and i.get("src")]
            stock = any(v.get("available") for v in variants) if variants else None
            out.append(_item(p.get("title"), min(prices) if prices else 0, url=f"{origin}/products/{p.get('handle')}",
                             image=images[0] if images else "", brand=p.get("vendor") or "",
                             group=p.get("product_type") or "", options=options, in_stock=stock))
        if len(products) < 250 or len(out) >= MAX_ITEMS:
            break
    return out


def _woocommerce(origin: str, fetch_json: Fetch) -> List[Dict[str, Any]]:
    out: List[Dict[str, Any]] = []
    for page in range(1, 4):
        data = json.loads(fetch_json(f"{origin}/wp-json/wc/store/v1/products?per_page=100&page={page}"))
        if not isinstance(data, list) or not data:
            break
        for p in data:
            if not isinstance(p, dict):
                continue
            prices = p.get("prices") if isinstance(p.get("prices"), dict) else {}
            minor = int(prices.get("currency_minor_unit") or 2)
            images = [i.get("src") for i in p.get("images") or [] if isinstance(i, dict) and i.get("src")]
            cats = [c.get("name") for c in p.get("categories") or [] if isinstance(c, dict) and c.get("name")]
            out.append(_item(p.get("name"), _paise(prices.get("price"), minor, minor_units=True),
                             url=p.get("permalink") or origin, image=images[0] if images else "",
                             group=cats[0] if cats else "", in_stock=p.get("is_in_stock")))
        if len(data) < 100 or len(out) >= MAX_ITEMS:
            break
    return out


def sitemap_product_urls(origin: str, fetch_text: Fetch, limit: int = MAX_PAGES) -> List[str]:
    """Product-looking page links of the site's own sitemap (a sitemap index: product sitemaps first)."""
    def locs(xml: str) -> Tuple[List[str], bool]:
        root = ET.fromstring(xml.encode("utf-8") if isinstance(xml, str) else xml)
        tag = root.tag.split("}")[-1]
        found = [el.text.strip() for el in root.iter() if el.tag.split("}")[-1] == "loc" and el.text]
        return found, tag == "sitemapindex"

    found, index = locs(fetch_text(f"{origin}/sitemap.xml"))
    pages: List[str] = []
    if index:
        children = sorted(found, key=lambda u: 0 if "product" in u.lower() else 1)[:3]
        for child in children:
            if origin_of(child) != origin:
                continue
            try:
                more, _ = locs(fetch_text(child))
            except Exception:
                continue
            pages.extend(more)
    else:
        pages = found
    keep: List[str] = []
    for url in pages:
        path = urlparse(url).path
        if origin_of(url) == origin and _PRODUCT_PATH.search(path) and not _SKIP_PATH.search(path) and url not in keep:
            keep.append(url)
        if len(keep) >= limit:
            break
    return keep


def _from_page(url: str, html: str) -> Optional[Dict[str, Any]]:
    from app.services.affiliate_catalog import is_block_page_title, parse_metadata

    fields = (parse_metadata(html, url) or {}).get("fields") or {}
    title = fields.get("title")
    if not title or is_block_page_title(title) or not (fields.get("price") or fields.get("image_url")):
        return None
    stock = {"IN_STOCK": True, "OUT_OF_STOCK": False}.get(str(fields.get("availability") or ""))
    return _item(title, _paise(fields.get("price")), url=url, image=fields.get("image_url") or "",
                 brand=fields.get("brand") or "", in_stock=stock)


def _thumb(data: bytes) -> str:
    try:
        from PIL import Image

        with Image.open(io.BytesIO(data)) as picture:
            picture = picture.convert("RGB")
            picture.thumbnail((THUMB_PX, THUMB_PX))
            out = io.BytesIO()
            picture.save(out, format="JPEG", quality=80)
        small = out.getvalue()
        return base64.b64encode(small).decode("ascii") if len(small) <= 150_000 else ""
    except Exception:
        return ""


def owner_seen(html: str, owner_digits: str, code: str) -> bool:
    """The site itself shows the owner's sign-in number or our code -> it is his own site."""
    text = str(html or "")
    if code and code in text:
        return True
    if len(owner_digits) == 10:
        for match in _PHONE.finditer(text):
            if re.sub(r"\D", "", match.group(1)) == owner_digits:
                return True
    return False


def read_site(url: str, *, fetch_json: Fetch, fetch_text: Fetch, fetch_html: Fetch,
              fetch_image: Optional[Callable[[str], bytes]] = None, photos: bool = True) -> Dict[str, Any]:
    """Link -> {"items", "how", "origin", "home_html", "blocked", "read"}. Never raises for a site problem."""
    origin = origin_of(url)
    empty = {"items": [], "how": "", "origin": origin, "home_html": "", "blocked": False, "read": False}
    if not origin:
        return {**empty, "bad_url": True}
    items: List[Dict[str, Any]] = []
    how = ""
    refused = 0
    for name, way in (("shopify", _shopify), ("woocommerce", _woocommerce)):
        try:
            items = way(origin, fetch_json)
        except Exception:
            refused += 1
            items = []
        if items:
            how = name
            break
    if not items:
        try:
            pages = sitemap_product_urls(origin, fetch_text)
        except Exception:
            refused += 1
            pages = []
        start = page_url(url)
        if _PRODUCT_PATH.search(urlparse(start).path) and start not in pages:
            pages.insert(0, start)

        def one(link: str) -> Optional[Dict[str, Any]]:
            try:
                return _from_page(link, fetch_html(link))
            except Exception:
                return None

        if pages:
            with ThreadPoolExecutor(max_workers=6) as pool:
                items = [i for i in pool.map(one, pages[:MAX_PAGES]) if i]
            how = "sitemap" if items else ""
    home = ""
    try:
        home = fetch_html(origin + "/")
    except Exception:
        refused += 1
    seen, unique = set(), []
    for item in items:
        key = re.sub(r"[^\w]+", " ", item["name"].lower()).strip()
        if len(key) < 2 or key in seen:
            continue
        seen.add(key)
        unique.append(item)
        if len(unique) >= MAX_ITEMS:
            break
    if photos and fetch_image is not None:
        wanted = [i for i in unique if i["image_url"]][:MAX_PHOTOS]

        def pic(item: Dict[str, Any]) -> None:
            try:
                item["photo_b64"] = _thumb(fetch_image(urljoin(origin, item["image_url"])))
            except Exception:
                item["photo_b64"] = ""

        with ThreadPoolExecutor(max_workers=6) as pool:
            list(pool.map(pic, wanted))
    return {"items": unique, "how": how, "origin": origin, "home_html": home,
            "blocked": not unique and refused >= 3, "read": bool(unique)}


def public_fetchers() -> Dict[str, Any]:
    """The real fetchers: public https only (``affiliate_catalog._open_public``), time and size bounded."""
    from app.services.affiliate_catalog import _open_public, fetch_image, fetch_page

    def text(url: str, accept: str) -> str:
        with _open_public(url, accept=accept, timeout=8.0) as response:
            return response.read(4_000_000).decode("utf-8", errors="replace")

    return {"fetch_json": lambda u: text(u, "application/json"),
            "fetch_text": lambda u: text(u, "application/xml,text/xml"),
            "fetch_html": lambda u: fetch_page(u, timeout=8.0), "fetch_image": fetch_image}


# ---------------------------------------------------------------- the shop's link
class PosSiteImport:
    """The shop's website link: preview, the owner check, the save and the daily re-read."""

    def __init__(self, store: Any, desk: Any, fetchers: Optional[Dict[str, Any]] = None) -> None:
        self.store = store
        self.desk = desk
        self.fetchers = fetchers
        with store._connect() as conn:
            for statement in SCHEMA:
                conn.execute(statement)

    def _fetchers(self) -> Dict[str, Any]:
        return self.fetchers or public_fetchers()

    @staticmethod
    def _owner_digits(conn: sqlite3.Connection, business_id: str) -> str:
        row = conn.execute("SELECT owner_user_id, phone FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        owner = str(row["owner_user_id"] if row else "")
        digits = re.sub(r"\D", "", owner)[-10:]
        return digits if len(digits) == 10 else ""

    def _link(self, conn: sqlite3.Connection, business_id: str, url: str) -> Dict[str, Any]:
        origin = origin_of(url)
        row = conn.execute("SELECT * FROM pos_site_links WHERE business_id = ?", (business_id,)).fetchone()
        if row and row["origin"] == origin:
            return dict(row)
        code = "askodox-" + secrets.token_hex(3)
        now = _now().isoformat()
        conn.execute("INSERT INTO pos_site_links (business_id, url, origin, verify_code, verified_at, how, created_at)"
                     " VALUES (?, ?, ?, ?, NULL, '', ?) ON CONFLICT(business_id) DO UPDATE SET url = excluded.url,"
                     " origin = excluded.origin, verify_code = excluded.verify_code, verified_at = NULL",
                     (business_id, page_url(url), origin, code, now))
        return dict(conn.execute("SELECT * FROM pos_site_links WHERE business_id = ?", (business_id,)).fetchone())

    def preview(self, business_id: str, user: str, url: str) -> Dict[str, Any]:
        from app.services.pos_store import PosError

        if not origin_of(url):
            raise PosError(400, "url", "Paste your website's link (like shop.example.in).")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            if self.store.role_of(conn, business_id, user) != "owner":
                raise PosError(403, "not_owner", "Only the shop owner can connect the shop's website.")
            link = self._link(conn, business_id, url)
            digits = self._owner_digits(conn, business_id)
        out = read_site(url, **self._fetchers())
        verified = bool(link["verified_at"]) or owner_seen(out["home_html"], digits, link["verify_code"])
        with self.store._tx() as conn:
            conn.execute("UPDATE pos_site_links SET how = ?, verified_at = COALESCE(verified_at, ?) WHERE business_id = ?",
                         (out["how"], _now().isoformat() if verified else None, business_id))
        preview = self.desk._preview(business_id, self.store_business(business_id), self._existing(business_id), out)
        preview.update(how=out["how"], site=out["origin"], verified=verified, verify_code=link["verify_code"],
                       blocked=out["blocked"])
        return preview

    def store_business(self, business_id: str) -> Any:
        with self.store._connect() as conn:
            return self.store._business_row(conn, business_id)

    def _existing(self, business_id: str) -> Dict[str, int]:
        from app.services import pos_menu_voice

        with self.store._connect() as conn:
            return {pos_menu_voice.normalize(r["name"]): r["price_paise"] for r in conn.execute(
                "SELECT name, price_paise FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))}

    def save(self, business_id: str, user: str, items: List[Dict[str, Any]], rate_bp: int = 0) -> Dict[str, Any]:
        """The owner's yes: only for his own (verified) website; each item remembers its page for the daily re-read."""
        from app.services.pos_store import PosError

        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            link = conn.execute("SELECT verified_at FROM pos_site_links WHERE business_id = ?", (business_id,)).fetchone()
        if not link or not link["verified_at"]:
            raise PosError(403, "site_not_verified", "First show that this website is yours (your number or the ASKODOX code on it).")
        out = self.desk.import_menu(business_id, user, items, rate_bp)
        with self.store._tx() as conn:
            for raw in items:
                url = str(raw.get("site_url") or "")
                if not origin_of(url):
                    continue
                row = conn.execute("SELECT id, price_paise FROM pos_products WHERE business_id = ? AND lower(name) = lower(?)",
                                   (business_id, _text(raw.get("name"), 80))).fetchone()
                if row:
                    conn.execute("INSERT INTO pos_site_items (business_id, product_id, site_url, synced_price_paise)"
                                 " VALUES (?, ?, ?, ?) ON CONFLICT(business_id, product_id) DO UPDATE SET"
                                 " site_url = excluded.site_url, synced_price_paise = excluded.synced_price_paise",
                                 (business_id, row["id"], page_url(url), int(row["price_paise"] or 0)))
            conn.execute("UPDATE pos_site_links SET last_sync_at = ?, last_count = ? WHERE business_id = ?",
                         (_now().isoformat(), len(items), business_id))
        return out

    def status(self, business_id: str, user: str) -> Dict[str, Any]:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            row = conn.execute("SELECT url, origin, verify_code, verified_at, how, last_sync_at, last_count FROM pos_site_links"
                               " WHERE business_id = ?", (business_id,)).fetchone()
            linked = conn.execute("SELECT COUNT(*) FROM pos_site_items WHERE business_id = ?", (business_id,)).fetchone()[0]
        return {"linked": bool(row), **(dict(row) if row else {}), "items": int(linked), "verified": bool(row and row["verified_at"])}

    def sync_due(self, now: Optional[datetime] = None) -> Dict[str, int]:
        """Daily re-read of every verified site: price follows the site while the owner has not changed it here; out of
        stock there = out today here; gone from the site = hidden (never deleted)."""
        now = now or _now()
        with self.store._connect() as conn:
            due = [dict(r) for r in conn.execute("SELECT * FROM pos_site_links WHERE verified_at IS NOT NULL")
                   if not r["last_sync_at"] or datetime.fromisoformat(r["last_sync_at"]) <= now - SYNC_EVERY]
        changed = hidden = 0
        for link in due[:20]:
            try:
                out = read_site(link["url"], photos=False, **self._fetchers())
            except Exception:
                continue
            if not out["read"]:  # the site did not answer today: change nothing
                continue
            by_url = {page_url(i["site_url"]): i for i in out["items"]}
            today = now.astimezone(timezone(timedelta(hours=5, minutes=30))).date().isoformat()
            with self.store._tx() as conn:
                for row in conn.execute("SELECT s.product_id, s.site_url, s.synced_price_paise, p.price_paise, p.active"
                                        " FROM pos_site_items s JOIN pos_products p ON p.id = s.product_id"
                                        " WHERE s.business_id = ?", (link["business_id"],)).fetchall():
                    item = by_url.get(row["site_url"])
                    if item is None:
                        if row["active"]:
                            conn.execute("UPDATE pos_products SET active = 0 WHERE id = ?", (row["product_id"],))
                            hidden += 1
                        continue
                    price = int(item["price_paise"] or 0)
                    if price and row["price_paise"] == row["synced_price_paise"] and price != row["price_paise"]:
                        conn.execute("UPDATE pos_products SET price_paise = ? WHERE id = ?", (price, row["product_id"]))
                        conn.execute("UPDATE pos_site_items SET synced_price_paise = ? WHERE business_id = ? AND product_id = ?",
                                     (price, link["business_id"], row["product_id"]))
                        changed += 1
                    if item.get("in_stock") is False:
                        conn.execute("UPDATE pos_products SET sold_out_on = ? WHERE id = ?", (today, row["product_id"]))
                conn.execute("UPDATE pos_site_links SET last_sync_at = ? WHERE business_id = ?",
                             (now.isoformat(), link["business_id"]))
        print(f"ASKODOX SITE SYNC: sites={len(due)} price_changed={changed} hidden={hidden}", flush=True)
        return {"sites": len(due), "price_changed": changed, "hidden": hidden}


__all__ = ["PosSiteImport", "read_site", "origin_of", "owner_seen", "sitemap_product_urls", "public_fetchers"]
