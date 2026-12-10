"""Store compare (owner 2026-12-10, design docs/designs/store-compare/design_draft.md section 11).

A product ask searches more Indian online stores than Amazon / Flipkart / Meesho, keeps only each store's OWN product
pages, and shows them lowest stated price first. Stores are DATA: rows of the existing Command Center resource
``sources`` (connector ``site_search``), seeded once here and editable by staff. Nothing here fetches a store page:
prices come only from the search result's own text (``price_truth``) and are always "page price".
"""
from __future__ import annotations

import re
import statistics
import urllib.parse
from typing import Any, Dict, List

# Generic product words per kind. ``universal_sources.applies`` matches them against the need's words, so a store
# appears only for the kinds it sells. Never per-product scripts: kinds of things.
_ELECTRONICS = ["electronics", "mobile", "phone", "smartphone", "laptop", "computer", "tablet", "camera", "cctv",
                "television", "tv", "speaker", "headphone", "earbuds", "watch", "printer", "router", "monitor",
                "charger", "gadget", "appliance", "fridge", "refrigerator", "washing", "cooler", "fan", "mixer",
                "grinder", "oven", "microwave", "geyser", "iron", "purifier", "inverter", "battery", "ac"]
_FASHION = ["fashion", "clothes", "dress", "shirt", "tshirt", "jeans", "saree", "kurti", "kurta", "lehenga",
            "shoes", "footwear", "sandal", "chappal", "bag", "handbag", "wallet", "jewellery", "watch", "sunglasses"]
_BEAUTY = ["beauty", "makeup", "cosmetic", "skincare", "cream", "lotion", "shampoo", "perfume", "lipstick", "serum"]
_HOME = ["furniture", "sofa", "bed", "mattress", "table", "chair", "wardrobe", "decor", "curtain", "kitchen",
         "cookware", "utensil", "storage", "lamp"]
_GROCERY = ["grocery", "atta", "rice", "dal", "oil", "sugar", "masala", "snacks", "biscuits", "detergent", "soap"]
_SPORTS = ["sports", "fitness", "gym", "cycle", "bicycle", "cricket", "football", "badminton", "yoga", "treadmill"]
_PHARMACY = ["medicine", "tablet", "syrup", "pharmacy", "health", "vitamin", "supplement", "thermometer",
             "glucometer", "bp", "sanitizer", "mask"]
_KIDS = ["baby", "kids", "toy", "toys", "diaper", "stroller", "school"]

# (key, name, host, kinds, product_path regex fragment, priority)
STORES: List[tuple[str, str, str, List[str], str, int]] = [
    ("croma", "Croma", "croma.com", _ELECTRONICS, r"/p/\d+", 90),
    ("reliancedigital", "Reliance Digital", "reliancedigital.in", _ELECTRONICS, r"/p/\d+|/product/", 88),
    ("vijaysales", "Vijay Sales", "vijaysales.com", _ELECTRONICS, r"/p/|/\d{4,}/", 86),
    ("tatacliq", "Tata CLiQ", "tatacliq.com", _ELECTRONICS + _FASHION + _HOME, r"/p-mp\d+", 84),
    ("jiomart", "JioMart", "jiomart.com", _ELECTRONICS + _GROCERY + _HOME + _FASHION, r"/p/", 82),
    ("snapdeal", "Snapdeal", "snapdeal.com", _ELECTRONICS + _FASHION + _HOME + _KIDS, r"/product/", 70),
    ("myntra", "Myntra", "myntra.com", _FASHION + _BEAUTY, r"/\d+/buy", 80),
    ("ajio", "AJIO", "ajio.com", _FASHION, r"/p/", 78),
    ("nykaa", "Nykaa", "nykaa.com", _BEAUTY, r"/p/\d+", 80),
    ("pepperfry", "Pepperfry", "pepperfry.com", _HOME, r"/product/|\.html", 76),
    ("ikea", "IKEA India", "ikea.com", _HOME, r"/p/", 74),
    ("decathlon", "Decathlon", "decathlon.in", _SPORTS, r"/p/", 80),
    ("tata1mg", "Tata 1mg", "1mg.com", _PHARMACY, r"/otc/|/drugs/", 80),
    ("pharmeasy", "PharmEasy", "pharmeasy.in", _PHARMACY, r"/health-care/products/|/online-medicine-order/", 78),
    ("firstcry", "FirstCry", "firstcry.com", _KIDS, r"/product-detail|/\d+/\d+", 78),
    ("bigbasket", "BigBasket", "bigbasket.com", _GROCERY, r"/pd/\d+", 76),
]
PHARMACY_KEYS = {"tata1mg", "pharmeasy"}


def seed_missing(resources: Any) -> int:
    """Add each store once as an ACTIVE site_search source -- only hosts no source row has yet; staff edits and
    switched-off rows are never touched."""
    rows = resources.repo.list("sources", include_archived=True)
    have = set()
    for row in rows:
        for domain in (row.get("data") or {}).get("domains") or []:
            have.add(str(domain).lower().removeprefix("www."))
    count = 0
    for key, name, host, kinds, path, priority in STORES:
        if host in have:
            continue
        resources.create("sources", {
            "name": name, "domains": [host], "source_type": "marketplace", "sectors": sorted(set(kinds)),
            "countries": ["IN"], "priority": priority, "monetization": "organic", "connector": "site_search",
            "product_path": path, "notes": f"store_compare seed ({key}); organic search results only",
        }, actor="system:seed", status="ACTIVE")
        count += 1
    return count


# ---------------------------------------------------------------- pages --

_TRACKING = re.compile(r"^(ref|ref_|tag|utm_|affid|affExtParam|pf_rd|pd_rd|qid|sr|srs|keywords|spm|gclid|fbclid)",
                       re.IGNORECASE)


def canonical(url: str) -> str:
    """The same page whatever tracking it carries: host + path, plus only non-tracking query values."""
    try:
        parts = urllib.parse.urlsplit(str(url or "").strip())
    except ValueError:
        return str(url or "")
    query = [(k, v) for k, v in urllib.parse.parse_qsl(parts.query) if not _TRACKING.match(k)]
    host = parts.netloc.lower().removeprefix("www.")
    return f"{host}{parts.path.rstrip('/')}" + (f"?{urllib.parse.urlencode(sorted(query))}" if query else "")


def store_product_page(url: str, product_path: str) -> bool:
    """The store's own pattern for ONE product's page (from its source row)."""
    if not product_path:
        return False
    try:
        return bool(re.search(product_path, str(url or ""), re.IGNORECASE))
    except re.error:
        return False


# --------------------------------------------------------------- prices --

PLAIN_PRICE_KINDS = {"selling", "offer"}


def _amount(row: Dict[str, Any]) -> float | None:
    for key in ("price", "price_value", "amount"):
        value = row.get(key)
        if isinstance(value, (int, float)) and value > 0:
            return float(value)
    return None


def price_order(rows: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Lowest STATED price first; rows without a plain price after them (their order kept). Rows far below the
    others (under 30% of the median -- an accessory, a part, an EMI amount) are dropped. ONE row gets
    ``lowest_price`` only when 2+ plain prices exist. Never invents or changes a price."""
    plain = [(r, _amount(r)) for r in rows if str(r.get("price_kind") or "") in PLAIN_PRICE_KINDS and _amount(r)]
    keep = rows
    if len(plain) >= 3:
        median = statistics.median(a for _, a in plain)
        drop = {id(r) for r, a in plain if a < 0.3 * median}
        keep = [r for r in rows if id(r) not in drop]
        plain = [(r, a) for r, a in plain if id(r) not in drop]
    priced_ids = {id(r) for r, _ in plain}
    ordered = [r for r, _ in sorted(plain, key=lambda p: p[1])] + [r for r in keep if id(r) not in priced_ids]
    for row in ordered:
        row.pop("lowest_price", None)
    if len(plain) >= 2:
        ordered[0]["lowest_price"] = True
    return ordered
