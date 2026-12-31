"""ASKODOX POS -- the ready-made catalogue for a shop, on the ONE catalogue engine
(``catalogue_templates.py``, the same templates "list my products" uses).

* Each shop has a catalogue template (default from its POS business type; the
  owner can change it). The template brings the category's DETAILS
  (attributes: size, colour, brand, warranty ...) with their groups, choices
  and required flags, and a starting list of GENERIC items (no brands, no
  prices).
* "Add from the ready list": the owner ticks items, picks a size and types
  THEIR price (and, for a GST-registered shop, THEIR GST rate) -- nothing is
  added with an invented price or rate. Items already in the shop (same name)
  are skipped, so a repeat is harmless.
* An item's details are cleaned by the template (options only from the list,
  numbers in range, no contact details) and the REQUIRED ones still missing are
  reported so the app can point at them with a guide.
"""
from __future__ import annotations

import json
from typing import Any, Dict, List, Optional

from app.services import catalogue_templates, kit_items, pos_tax, small_picture
from app.services.pos_store import PosError, PosStore, _clean

# POS business type -> catalogue template (the owner can choose another one).
DEFAULT_TEMPLATE = {
    "kirana": "grocery", "supermarket": "grocery", "bakery": "grocery", "vegetables": "fruits_vegetables",
    "meat_fish": "meat_poultry", "clothing": "fashion", "electronics": "electronics", "jewellery": "jewellery_beauty",
    "pharmacy": "health_wellness", "salon": "services", "repair": "services", "wholesale": "b2b_industrial",
    "hardware": "b2b_industrial",
}

# Catalogue units -> POS units. Area / bulk units (sq ft, quintal) have no POS unit: those items are not offered.
UNIT_MAP = {
    "kg": "kg", "g": "g", "L": "l", "ml": "ml", "dozen": "dozen", "pack": "pack", "piece": "pcs", "pair": "pcs",
    "set": "pcs", "bunch": "pcs", "hour": "hour", "visit": "service", "course": "service", "project": "service",
    "day": "service", "night": "service", "month": "service", "person": "service", "video": "service",
    **{u: u for u in ("pcs", "l", "m", "box", "plate", "service")},  # the kits' own ready items are in shop units already
}


class PosCatalogue:
    def __init__(self, store: PosStore) -> None:
        self.store = store

    def _template_key(self, business, conn=None) -> Optional[str]:
        """The catalogue of the shop's own Business Kit picks (owner 2026-12-29: every inner page by the kit), unless the
        owner chose another ready catalogue by hand."""
        chosen = business["catalogue_template"] if "catalogue_template" in business.keys() else None
        kit = self.store.kit_of(business, conn)
        if kit.get("subs") and (not chosen or chosen == kit.get("catalogue") or kit_items.picks_of(chosen)):
            return kit_items.catalogue_key(kit["subs"])
        key = chosen or DEFAULT_TEMPLATE.get(business["template"])
        return key if key and catalogue_templates.template(key) else None

    def catalogue(self, business_id: str, user: str) -> Dict[str, Any]:
        """The shop's template: details to fill + ready items (each with its POS unit)."""
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            business = self.store._business_row(conn, business_id)
            names = {r[0].casefold() for r in conn.execute(
                "SELECT name FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))}
            key = self._template_key(business, conn)
        out: Dict[str, Any] = {"template_key": key, "registration_type": business["registration_type"],
                               "choices": self._choices(business), "attributes": [], "categories": []}
        found = catalogue_templates.template(key) if key else None
        if not found:
            return out
        out["name"] = found["name"]
        out["attributes"] = found["attributes"]
        for cat in found["categories"]:
            items = []
            for item in cat.get("items") or []:
                unit = UNIT_MAP.get(item.get("unit"))
                if not unit:
                    continue
                items.append({**item, "pos_unit": unit,
                              "in_shop": any(n.startswith(item["name"]["en"].casefold()) for n in names)})
            if items:
                out["categories"].append({"key": cat["key"], "name": cat["name"], "items": items})
        return out

    def _choices(self, business) -> List[Dict[str, Any]]:
        """The shop's own kind first (its Business Kit picks), then the general catalogues."""
        kit = self.store.kit_of(business)
        own = catalogue_templates.template(kit_items.catalogue_key(kit["subs"])) if kit.get("subs") else None
        first = [{"key": own["key"], "name": own["name"], "categories": len(own["categories"]), "items": own["items"],
                  "attributes": len(own["attributes"])}] if own else []
        return first + catalogue_templates.summaries()

    def set_template(self, business_id: str, user: str, key: Optional[str]) -> Dict[str, Any]:
        if key and not catalogue_templates.template(key):
            raise PosError(400, "template", "Unknown catalogue.")
        if kit_items.picks_of(key or ""):
            key = None  # back to the shop's own kind: it follows the picks from now on
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "settings")
            now = self.store.clock().isoformat()
            conn.execute("UPDATE pos_businesses SET catalogue_template = ?, updated_at = ? WHERE id = ?",
                         (key or None, now, business_id))
            self.store._audit(conn, business_id, user, "catalogue.template", business_id, {"template": key}, now)
        return self.catalogue(business_id, user)

    def set_attributes(self, business_id: str, user: str, product_id: str, values: Dict[str, Any]) -> Dict[str, Any]:
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            row = conn.execute("SELECT id, unit, attributes FROM pos_products WHERE id = ? AND business_id = ?",
                               (product_id, business_id)).fetchone()
            if row is None:
                raise PosError(404, "product", "Item not found.")
            key = self._template_key(business, conn)
            kept, missing = catalogue_templates.clean_attributes(key, values) if key else ({}, [])
            specs = {s["key"]: s for s in catalogue_templates.attributes(key)} if key else {}
            missing = [m for m in missing if kit_items.asked_for(specs[m], row["unit"])]
            try:  # a detail written when the shop had another list is never lost by saving this one
                kept = {**{k: v for k, v in (json.loads(row["attributes"] or "{}") or {}).items() if k not in specs}, **kept}
            except (TypeError, ValueError, AttributeError):
                pass
            now = self.store.clock().isoformat()
            conn.execute("UPDATE pos_products SET attributes = ?, updated_at = ? WHERE id = ?",
                         (json.dumps(kept, ensure_ascii=False), now, product_id))
            self.store._audit(conn, business_id, user, "product.attributes", product_id, kept, now)
        return {"attributes": kept, "missing": missing, "template_key": key}

    def set_online_price(self, business_id: str, user: str, product_id: str, paise: Optional[int]) -> Dict[str, Any]:
        if paise is not None and (int(paise) <= 0 or int(paise) > 10_00_00_000_00):
            raise PosError(400, "online_price", "Enter the online price, or choose the same as the shop price.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "price_override")
            if conn.execute("SELECT 1 FROM pos_products WHERE id = ? AND business_id = ?",
                            (product_id, business_id)).fetchone() is None:
                raise PosError(404, "product", "Item not found.")
            now = self.store.clock().isoformat()
            conn.execute("UPDATE pos_products SET online_price_paise = ?, updated_at = ? WHERE id = ?",
                         (None if paise is None else int(paise), now, product_id))
            self.store._audit(conn, business_id, user, "product.online_price", product_id, {"online_price_paise": paise}, now)
        return self.store.product(business_id, user, product_id)

    def import_items(self, business_id: str, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """Add ticked ready items with the owner's own price (and GST rate when registered)."""
        rows = list(data.get("items") or [])
        if not rows or len(rows) > 200:
            raise PosError(400, "items", "Choose 1-200 items.")
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
            existing = {r[0].casefold() for r in conn.execute(
                "SELECT name FROM pos_products WHERE business_id = ? AND active = 1", (business_id,))}
            key = self._template_key(business, conn)
        if not key:
            raise PosError(400, "template", "Choose a ready-made catalogue for this shop first.")
        registered = business["registration_type"] == "regular"
        added: List[Dict[str, Any]] = []
        skipped: List[Dict[str, Any]] = []
        for raw in rows:
            spec = catalogue_templates.item(key, str(raw.get("item_key") or ""))
            unit = UNIT_MAP.get((spec or {}).get("unit"))
            if not spec or not unit:
                skipped.append({"item_key": raw.get("item_key"), "reason": "not_in_catalogue"})
                continue
            size = _clean(raw.get("size"), 40)
            if size and size not in (spec.get("sizes") or []):
                size = ""
            name = f"{spec['name']['en']}{' ' + size if size else ''}"[:80]
            name_te = f"{spec['name'].get('te') or ''}{' ' + size if size else ''}".strip()[:80]
            price = raw.get("price_paise")
            if price is None or int(price) <= 0:
                skipped.append({"item_key": spec["key"], "name": name, "reason": "price_missing"})
                continue
            rate = int(raw.get("rate_bp")) if raw.get("rate_bp") is not None else None
            if registered and (rate is None or rate not in pos_tax.ALLOWED_RATES_BP):
                skipped.append({"item_key": spec["key"], "name": name, "reason": "gst_rate_missing"})
                continue
            if name.casefold() in existing:
                skipped.append({"item_key": spec["key"], "name": name, "reason": "already_in_shop"})
                continue
            try:
                product = self.store.add_product(business_id, user, {
                    "name": name, "name_te": name_te, "unit": unit, "price_paise": int(price),
                    "rate_bp": rate if registered else 0,
                    "price_includes_tax": True, "track_stock": bool(raw.get("track_stock")),
                    "is_service": unit in ("service", "hour"),
                })
            except PosError as error:
                skipped.append({"item_key": spec["key"], "name": name, "reason": error.code})
                continue
            existing.add(name.casefold())
            added.append({"id": product["id"], "name": product["name"]})
        return {"added": added, "skipped": skipped}


    # ----------------------------------------------------------- quantity pricing
    def set_pricing(self, business_id: str, user: str, product_id: str, data: Dict[str, Any]) -> Dict[str, Any]:
        """Rates by quantity (per base unit, from a minimum quantity upward) and the least a customer may buy.
        An empty list = one rate for any quantity (the item price)."""
        tiers = []
        for t in list(data.get("tiers") or [])[:12]:
            qty, price = int(t.get("min_qty_milli") or 0), int(t.get("price_paise") or 0)
            if qty <= 0 or price <= 0 or price > 10_00_00_000_00:
                raise PosError(400, "tiers", "Each rate needs a quantity and a price above zero.")
            tiers.append((qty, price))
        if len({q for q, _ in tiers}) != len(tiers):
            raise PosError(400, "tiers", "Two rates start at the same quantity.")
        minimum = data.get("min_qty_milli")
        minimum = int(minimum) if minimum not in (None, "", 0) else None
        if minimum is not None and minimum < 0:
            raise PosError(400, "min_qty", "The least quantity cannot be negative.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "price_override")
            if conn.execute("SELECT 1 FROM pos_products WHERE id = ? AND business_id = ?",
                            (product_id, business_id)).fetchone() is None:
                raise PosError(404, "product", "Item not found.")
            conn.execute("DELETE FROM pos_price_tiers WHERE product_id = ? AND business_id = ?", (product_id, business_id))
            for qty, price in tiers:
                conn.execute("INSERT INTO pos_price_tiers (business_id, product_id, min_qty_milli, price_paise)"
                             " VALUES (?, ?, ?, ?)", (business_id, product_id, qty, price))
            now = self.store.clock().isoformat()
            conn.execute("UPDATE pos_products SET min_qty_milli = ?, updated_at = ? WHERE id = ?", (minimum, now, product_id))
            self.store._audit(conn, business_id, user, "product.pricing", product_id,
                              {"tiers": tiers, "min_qty_milli": minimum}, now)
        return self.store.product(business_id, user, product_id)

    # ----------------------------------------------------------------- photos
    # What may come in (a phone's PNG of 480 points is over 300 KB); what is kept is a small JPEG.
    MAX_PHOTO = 2 * 1024 * 1024

    def set_photo(self, business_id: str, user: str, product_id: str, image: bytes) -> Dict[str, Any]:
        if not image or len(image) > self.MAX_PHOTO:
            raise PosError(413 if image else 400, "photo", "The photo must be smaller than 2 MB.")
        if image[:8] != b"\x89PNG\r\n\x1a\n" and image[:3] != b"\xff\xd8\xff":
            raise PosError(400, "photo", "Send a JPEG or PNG photo.")
        # The phones send PNG, 6 to 8 times bigger than the same photo as JPEG (full audit 2026-12-28).
        image, mime = small_picture.small(image, side=1000)  # an item has a page with a big photo (owner 2026-12-31)
        if len(image) > 300 * 1024:
            image, mime = small_picture.small(image, side=800, quality=72)
        if len(image) > 300 * 1024:  # it could not be opened to make it small
            raise PosError(413, "photo", "The photo must be smaller than 2 MB.")
        with self.store._tx() as conn:
            self.store._require(conn, business_id, user, "products")
            if conn.execute("SELECT 1 FROM pos_products WHERE id = ? AND business_id = ?",
                            (product_id, business_id)).fetchone() is None:
                raise PosError(404, "product", "Item not found.")
            now = self.store.clock().isoformat()
            conn.execute("INSERT INTO pos_product_photos (business_id, product_id, image, mime, updated_at) VALUES"
                         " (?, ?, ?, ?, ?) ON CONFLICT(product_id) DO UPDATE SET image = excluded.image,"
                         " mime = excluded.mime, updated_at = excluded.updated_at",
                         (business_id, product_id, image, mime, now))
            conn.execute("UPDATE pos_products SET photo_at = ? WHERE id = ?", (now, product_id))
            self.store._audit(conn, business_id, user, "product.photo", product_id, {"bytes": len(image)}, now)
        return {"photo_at": now}

    def photo(self, business_id: str, user: str, product_id: str) -> tuple:
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "view")
            row = conn.execute("SELECT image, mime FROM pos_product_photos WHERE product_id = ? AND business_id = ?",
                               (product_id, business_id)).fetchone()
        if row is None:
            raise PosError(404, "photo", "No photo.")
        return bytes(row["image"]), row["mime"]
