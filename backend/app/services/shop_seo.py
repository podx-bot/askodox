"""Shop pages on Google (owner 2027-01-01: "keep them ON; will downloads go up?"). What a search engine reads on ``/s/<slug>``: title, words,
picture, one JSON-LD block; the list of pages ``/s/sitemap.xml``; and the one rule WHICH pages may be found.

Everything is said from what the page itself shows (name, place, items, prices), never invented words. A page is listed only when the shop
switched its link on, left "On Google" on, is open, says where it is, and has at least ``LEAST`` items to buy. Test and demo shops, orders, bills
and packing photos stay hidden (``noindex``).
"""
from __future__ import annotations

import html
import json
import re
from contextlib import closing
from typing import Any, Dict, List

from app.services import tester_identity

LEAST = 3
MAX_PAGES = 20_000
_TEST_NAME = re.compile(r"\b(?:test\w*|demo|sample|trial|dummy|xyz|abc)\b|పరీక్ష|టెస్ట్|డెమో|परीक्षा|टेस्ट|डेमो", re.IGNORECASE)
_UNIT = {"kg": "kg", "l": "litre", "m": "metre", "dozen": "dozen"}


def may_show(page: Dict[str, Any]) -> bool:
    """True = this shop page may be found on Google."""
    on_sale = [i for i in page.get("items") or [] if int(i.get("price_paise") or 0) > 0 or i.get("ask_price")]
    return bool(page["settings"].get("show_google", True) and page.get("status") == "open" and str(page.get("address") or "").strip()
                and len(on_sale) >= LEAST and not _TEST_NAME.search(str(page.get("name") or ""))
                and not tester_identity.is_demo_account(str(page.get("owner") or "")))


def _rupees(paise: int) -> str:
    return f"₹{paise / 100:,.0f}" if paise % 100 == 0 else f"₹{paise / 100:,.2f}"


def _items(page: Dict[str, Any]) -> List[Dict[str, Any]]:
    return [i for i in page.get("items") or [] if i.get("name") and i.get("available", True)]


def title(page: Dict[str, Any]) -> str:
    place = str(page.get("address") or "").split(",")[-1].strip() if "," in str(page.get("address") or "") else str(page.get("address") or "")
    kind = str(page.get("kind_en") or "")
    return f"{page['name']}{' - ' + kind if kind else ''}{', ' + place[:40] if place else ''} | ASKODOX"[:110]


def words(page: Dict[str, Any]) -> str:
    """One or two plain lines: what is sold here, for how much, where."""
    prices = page["settings"].get("show_prices", True)
    goods = []
    for i in _items(page)[:6]:
        name = str(i.get("name_te") or i["name"])
        paise = int(i.get("price_paise") or 0)
        goods.append(f"{name} {_rupees(paise)}" if prices and paise > 0 else name)
    return ". ".join(x for x in (f"{page['name']}, {page.get('address') or ''}".strip(", "), ", ".join(goods), str(page["settings"].get("about") or "")) if x)[:300]


def _thing(page: Dict[str, Any], i: Dict[str, Any]) -> Dict[str, Any]:
    url = page["url"]
    good: Dict[str, Any] = {"@type": "Service" if i.get("unit") in ("service", "hour") else "Product", "name": str(i["name"])}
    if i.get("name_te") and i["name_te"] != i["name"]:
        good["alternateName"] = str(i["name_te"])
    if i.get("about"):
        good["description"] = str(i["about"])
    if i.get("photo"):
        good["image"] = f"{url}/p/{i['id']}"
    offer: Dict[str, Any] = {"@type": "Offer", "itemOffered": good, "url": url, "availability": "https://schema.org/InStock"}
    paise = int(i.get("price_paise") or 0)
    if paise > 0 and page["settings"].get("show_prices", True):
        offer.update(price=f"{paise / 100:.2f}", priceCurrency="INR")
        if i.get("unit") in _UNIT:
            offer["eligibleQuantity"] = {"@type": "QuantitativeValue", "value": 1, "unitText": _UNIT[i["unit"]]}
    return offer


def data(page: Dict[str, Any]) -> Dict[str, Any]:
    """The shop for a search engine: only what stands on the page."""
    out: Dict[str, Any] = {"@context": "https://schema.org", "@type": "LocalBusiness", "@id": page["url"], "url": page["url"], "name": page["name"],
                           "description": words(page), "currenciesAccepted": "INR"}
    if page.get("address"):
        out["address"] = {"@type": "PostalAddress", "streetAddress": page["address"], "addressCountry": "IN"}
    if page.get("phone"):
        out["telephone"] = f"+91{page['phone']}"
    pin = page.get("pin")
    if isinstance(pin, (list, tuple)) and len(pin) == 2:
        out["geo"] = {"@type": "GeoCoordinates", "latitude": pin[0], "longitude": pin[1]}
    rating = page.get("rating") or {}
    if rating.get("average") and int(rating.get("count") or 0) > 0:
        out["aggregateRating"] = {"@type": "AggregateRating", "ratingValue": rating["average"], "ratingCount": int(rating["count"])}
    goods = _items(page)[:60]
    if goods:
        out["hasOfferCatalog"] = {"@type": "OfferCatalog", "name": page["name"], "itemListElement": [_thing(page, i) for i in goods]}
    return out


def head(page: Dict[str, Any]) -> str:
    """The lines inside <head>. The same lines make the card WhatsApp shows when the link is sent."""
    q = lambda text: html.escape(str(text), quote=True)  # noqa: E731
    photo = next((i for i in _items(page) if i.get("photo")), None)
    picture = f"{page['url']}/p/{photo['id']}" if photo else "https://askodox.com/icon-512.png"
    lines = [f'<meta name="description" content="{q(words(page))}">', f'<link rel="canonical" href="{q(page["url"])}">',
             '<meta property="og:type" content="website"><meta property="og:site_name" content="ASKODOX">',
             f'<meta property="og:title" content="{q(title(page))}"><meta property="og:description" content="{q(words(page))}">',
             f'<meta property="og:url" content="{q(page["url"])}"><meta property="og:image" content="{q(picture)}">']
    if may_show(page):  # data, not a script: nothing in it runs (the page's own rule forbids scripts)
        said = json.dumps(data(page), ensure_ascii=False).replace("<", "\\u003c").replace("&", "\\u0026")
        lines.append(f'<script type="application/ld+json">{said}</script>')
    return "".join(lines)


def sitemap(links: Any) -> str:
    """Every shop page that may be found, newest change first."""
    with closing(links.store._connect()) as conn:
        slugs = [(r[0], str(r[1])[:10]) for r in conn.execute("SELECT slug, updated_at FROM shop_links WHERE enabled = 1 ORDER BY updated_at DESC LIMIT ?",
                                                              (MAX_PAGES,))]
    rows = []
    for slug, changed in slugs:
        try:
            page = links.public(slug)
        except Exception as error:  # noqa: BLE001 - one broken shop never empties the list
            print(f"ASKODOX SHOP SEO: {type(error).__name__}", flush=True)
            continue
        if page and may_show(page):
            rows.append(f"<url><loc>{html.escape(page['url'])}</loc><lastmod>{changed}</lastmod></url>")
    return '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">' + "".join(rows) + "</urlset>\n"
