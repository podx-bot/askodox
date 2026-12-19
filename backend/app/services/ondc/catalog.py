"""on_search catalog -> the items ASKODOX can show (design section 8.10): only what a user can finish today --
enabled, in stock, cash / UPI on delivery, no customisation choice needed, not a prescription item. Everything else is
counted (``not_shown``) so the trace says why, never shown as a dead card."""
from __future__ import annotations

import math
from typing import Any, Dict, List, Optional, Tuple

ORG = "@ondc/org/"


def _f(value: Any) -> Optional[float]:
    try:
        return float(str(value).strip())
    except (TypeError, ValueError):
        return None


def paise(value: Any) -> Optional[int]:
    number = _f(value)
    return None if number is None else int(round(number * 100))


def gps(text: Any) -> Optional[Tuple[float, float]]:
    try:
        lat, lng = (float(p) for p in str(text or "").split(",")[:2])
    except (TypeError, ValueError):
        return None
    return (lat, lng) if -90 <= lat <= 90 and -180 <= lng <= 180 else None


def km(a: Optional[Tuple[float, float]], b: Optional[Tuple[float, float]]) -> Optional[float]:
    if not a or not b:
        return None
    lat1, lng1, lat2, lng2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lng2 - lng1) / 2) ** 2
    return round(6371 * 2 * math.asin(min(1.0, math.sqrt(h))), 1)


def _tags(node: Dict[str, Any]) -> Dict[str, Dict[str, str]]:
    out: Dict[str, Dict[str, str]] = {}
    for tag in node.get("tags") or []:
        if isinstance(tag, dict) and tag.get("code"):
            out[str(tag["code"])] = {str(x.get("code")): str(x.get("value") or "")
                                     for x in tag.get("list") or [] if isinstance(x, dict)}
    return out


def _enabled(node: Dict[str, Any]) -> bool:
    return str(((node.get("time") or {}).get("label")) or "enable").lower() != "disable"


def _truth(value: Any) -> bool:
    return value is True or str(value).strip().lower() in ("true", "yes", "1")


def parse(body: Dict[str, Any], *, buyer_gps: Optional[Tuple[float, float]] = None
          ) -> Tuple[List[Dict[str, Any]], Dict[str, int]]:
    """(items, not_shown counts) from one on_search body."""
    context = body.get("context") or {}
    catalog = (body.get("message") or {}).get("catalog") or {}
    bpp_id, bpp_uri, domain = str(context.get("bpp_id") or ""), str(context.get("bpp_uri") or ""), \
        str(context.get("domain") or "")
    not_shown: Dict[str, int] = {}
    items: List[Dict[str, Any]] = []

    def skip(why: str) -> None:
        not_shown[why] = not_shown.get(why, 0) + 1

    for provider in catalog.get("bpp/providers") or []:
        if not isinstance(provider, dict) or not provider.get("id"):
            continue
        pname = str(((provider.get("descriptor") or {}).get("name")) or "").strip()
        if not _enabled(provider):
            skip("shop_closed")
            continue
        locations = {str(loc.get("id")): loc for loc in provider.get("locations") or [] if isinstance(loc, dict)}
        fulfillments = {str(f.get("id")): f for f in provider.get("fulfillments") or [] if isinstance(f, dict)}
        for item in provider.get("items") or []:
            if not isinstance(item, dict) or not item.get("id"):
                continue
            desc = item.get("descriptor") or {}
            tags = _tags(item)
            kind = (tags.get("type") or {}).get("type", "item")
            if kind == "customization":
                continue  # an add-on, never an item of its own
            if not _enabled(item):
                skip("disabled")
                continue
            quantity = item.get("quantity") or {}
            available = _f(((quantity.get("available") or {}).get("count")))
            if available is not None and available <= 0:
                skip("out_of_stock")
                continue
            if "custom_group" in tags:
                skip("needs_choice")  # food add-ons / sizes -> later phase (design 8.15)
                continue
            category = str(item.get("category_id") or "")
            if "prescription" in category.lower() or _truth((tags.get("prescription") or {}).get("required")):
                skip("prescription")
                continue
            if not _truth(item.get(ORG + "available_on_cod")):
                skip("pay_first")  # v1 = pay on delivery only (owner rule: ASKODOX never holds money)
                continue
            price = item.get("price") or {}
            value = paise(price.get("value"))
            if value is None or value <= 0:
                skip("no_price")
                continue
            loc_id = str(item.get("location_id") or next(iter(locations), ""))
            loc = locations.get(loc_id) or {}
            if not _enabled(loc):
                skip("shop_closed")
                continue
            measure = ((quantity.get("unitized") or {}).get("measure")) or {}
            maximum = _f(((quantity.get("maximum") or {}).get("count")))
            fulfil = fulfillments.get(str(item.get("fulfillment_id") or "")) or {}
            images = [u for u in (desc.get("images") or []) if isinstance(u, str) and u.startswith("https://")]
            symbol = desc.get("symbol") if str(desc.get("symbol") or "").startswith("https://") else ""
            address = loc.get("address") or {}
            items.append({
                "bpp_id": bpp_id, "bpp_uri": bpp_uri, "domain": domain,
                "provider_id": str(provider["id"]), "provider_name": pname[:80],
                "location_id": loc_id, "item_id": str(item["id"]), "parent_item_id": str(item.get("parent_item_id") or ""),
                "fulfillment_id": str(item.get("fulfillment_id") or ""),
                "fulfillment_type": str(fulfil.get("type") or "Delivery"),
                "name": str(desc.get("name") or "").strip()[:120],
                "image": symbol or (images[0] if images else ""),
                "price_paise": value,
                "mrp_paise": paise(price.get("maximum_value")) or value,
                "unit": str(measure.get("unit") or ""), "measure": str(measure.get("value") or ""),
                "max_qty": int(min(available or 99, maximum or 99, 99)),
                "category": category[:60],
                "returnable": _truth(item.get(ORG + "returnable")),
                "cancellable": _truth(item.get(ORG + "cancellable")),
                "return_window": str(item.get(ORG + "return_window") or ""),
                "time_to_ship": str(item.get(ORG + "time_to_ship") or ""),
                "veg": (tags.get("veg_nonveg") or {}).get("veg", ""),
                "statutory": item.get(ORG + "statutory_reqs_packaged_commodities") or {},
                "consumer_care": str(item.get(ORG + "contact_details_consumer_care") or "")[:160],
                "locality": str(address.get("locality") or address.get("city") or "")[:60],
                "km": km(buyer_gps, gps(loc.get("gps"))),
            })
    return items, not_shown


def wanted(item: Dict[str, Any], subject: str) -> bool:
    """A catalog row answers the ask when one real word of the ask is in its name / category (sellers often send their
    whole catalog for a search)."""
    words = [w for w in "".join(c if c.isalnum() else " " for c in subject.lower()).split()
             if len(w) > 2 and not w.isdigit() and w not in ("kg", "gm", "ltr", "litre", "pack", "pcs")]
    if not words:
        return True
    hay = f"{item.get('name', '')} {item.get('category', '')}".lower()
    return any(w in hay for w in words)


def ranked(items: List[Dict[str, Any]], limit: int) -> List[Dict[str, Any]]:
    """Nearest shop first, then the lower price; one shop shows at most 3 rows so many shops get a place."""
    ordered = sorted(items, key=lambda i: (i["km"] if i.get("km") is not None else 999.0, i["price_paise"]))
    per_shop: Dict[str, int] = {}
    out: List[Dict[str, Any]] = []
    for item in ordered:
        key = f"{item['bpp_id']}|{item['provider_id']}"
        if per_shop.get(key, 0) >= 3:
            continue
        per_shop[key] = per_shop.get(key, 0) + 1
        out.append(item)
        if len(out) >= limit:
            break
    return out
