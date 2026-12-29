"""Full listing from photos (owner 2026-12-11, marketplace gap 1: "video/photo nunchi full listing").

The seller shows 1-8 photos of ONE item (front, back label, size tag) and may say a line. ASKODOX fills the whole
listing for an అవును / సరిచెయ్యి / కాదు card:

* the item's name (English + Telugu), unit, brand, MRP printed on the pack;
* this shop's own template details (catalogue_templates: size, colour, material, warranty, expiry, ...) -- every value
  passes ``clean_attributes`` (only the template's keys, choices from its options, numbers in range, no contact
  details); what the photo does not show stays EMPTY and is listed as "missing" (never guessed);
* a price only as ASKODOX's ESTIMATE (``rate_estimate``: 3+ shops, rounded, never one shop's rate; never saved by itself).

Saving (after the owner's yes) goes through the same import as the menu photo / video, and the details are merged
into the item's own details: a value the owner typed earlier is never overwritten, extra keys are never dropped.

Buyer Q&A (``item_qa``): answers built at read time from the item's own facts, the shop's own answers first. A fact
that is missing means no question, so a buyer never sees an invented answer.
"""
from __future__ import annotations

import base64
import json
import re
import sqlite3
from typing import Any, Dict, List, Optional, Tuple

from app.services import catalogue_templates
from app.services.pos_store import PosError

MAX_PHOTOS = 8
PER_CALL = 4  # photos per model look
FALLBACK_TEMPLATE = "product_base"

PROMPT = """These photos show ONE item a shop sells. Read ONLY what is visible (printed label, tag, the item itself).
Reply with JSON only:
{{"name": "short item name in English", "name_te": "the same in Telugu", "unit": "pcs|kg|g|l|ml|pack|dozen|pair",
 "brand": "", "mrp_rupees": null, "about": "one plain line about the item (no claims)",
 "details": {{{keys}}}}}
Detail keys and what each may be:
{specs}
Rules: leave a detail "" when it is not clearly visible; a choice must be one of its listed options; numbers only for
number details; never invent a warranty, an expiry or a size; no phone numbers or links."""


def template_key(business: Any, store: Any = None) -> str:
    """The shop's catalogue template (its chosen one, else its kind's default), else the general product one."""
    from app.services.pos_catalogue import DEFAULT_TEMPLATE, PosCatalogue

    if store is not None:
        own = PosCatalogue(store)._template_key(business)
        if own and catalogue_templates.attributes(own):
            return own
    keys = business.keys() if hasattr(business, "keys") else []
    chosen = business["catalogue_template"] if "catalogue_template" in keys else None
    key = chosen or DEFAULT_TEMPLATE.get(business["template"] if "template" in keys else "")
    if key and catalogue_templates.template(key):
        return key
    return FALLBACK_TEMPLATE if catalogue_templates.attributes(FALLBACK_TEMPLATE) else (key or "")


def _spec_lines(specs: List[Dict[str, Any]]) -> Tuple[str, str]:
    keys = ", ".join(f'"{s["key"]}": ""' for s in specs)
    lines = []
    for s in specs:
        label = (s.get("label") or {}).get("en") or s["key"]
        if s.get("kind") == "choice" and s.get("options"):
            lines.append(f'- {s["key"]} ({label}): one of {", ".join(map(str, s["options"][:30]))}')
        elif s.get("kind") == "number":
            lines.append(f'- {s["key"]} ({label}): a number{(" in " + s["unit"]) if s.get("unit") else ""}')
        else:
            lines.append(f'- {s["key"]} ({label}): short text')
    return keys, "\n".join(lines)


def prompt_for(template: str) -> str:
    specs = catalogue_templates.attributes(template)[:40]
    keys, lines = _spec_lines(specs)
    return PROMPT.format(keys=keys, specs=lines or "- (none)")


def _look(image_service: Any, prompt: str, photos: List[Tuple[bytes, str]]) -> Dict[str, Any]:
    if image_service is None or not photos:
        return {}
    try:
        if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude_many"):
            out = image_service._analyze_claude_many(prompt, list(photos))
        elif hasattr(image_service, "analyze_with_prompt"):
            out, _ = image_service.analyze_with_prompt(list(photos), prompt, fast=True)
        else:
            return {}
    except Exception:
        return {}
    return out if isinstance(out, dict) else {}


def _merge_reads(reads: List[Dict[str, Any]]) -> Dict[str, Any]:
    """Several looks (4 photos each) -> one: the first non-empty value of each field wins."""
    merged: Dict[str, Any] = {"details": {}}
    for read in reads:
        for key, value in read.items():
            if key == "details" and isinstance(value, dict):
                for k, v in value.items():
                    if str(v or "").strip() and not str(merged["details"].get(k) or "").strip():
                        merged["details"][k] = v
            elif value not in (None, "") and merged.get(key) in (None, ""):
                merged[key] = value
    return merged


_CONTACT = re.compile(r"(?:\+?\d[\d\s-]{8,}\d)|https?://|www\.|@[A-Za-z0-9-]+\.", re.I)


def _line(value: Any, limit: int) -> str:
    text = " ".join(str(value or "").split())[:limit]
    return "" if _CONTACT.search(text) else text


def clean_read(template: str, raw: Dict[str, Any], said: str = "") -> Dict[str, Any]:
    """The model's answer (+ the seller's own words) -> a draft listing; nothing invented survives."""
    said_fill = catalogue_templates.smart_fill(template, said) if said else {"values": {}, "price": None}
    values = {**{k: v for k, v in (raw.get("details") or {}).items()}, **(said_fill.get("values") or {})}
    kept, missing = catalogue_templates.clean_attributes(template, values)
    unit = str(raw.get("unit") or "pcs").lower()
    if unit not in ("pcs", "kg", "g", "l", "ml", "pack", "dozen", "pair"):
        unit = "pcs"
    mrp = raw.get("mrp_rupees")
    try:
        mrp_paise = int(round(float(mrp) * 100)) if mrp not in (None, "") else None
    except (TypeError, ValueError):
        mrp_paise = None
    if mrp_paise is not None and not 0 < mrp_paise <= 50_00_000_00:
        mrp_paise = None
    said_price = said_fill.get("price")
    specs = {s["key"]: s for s in catalogue_templates.attributes(template)}
    return {"template_key": template, "name": _line(raw.get("name"), 80), "name_te": _line(raw.get("name_te"), 80),
            "unit": "pcs" if unit == "pair" else unit, "brand": _line(raw.get("brand"), 40),
            "about": _line(raw.get("about"), 200), "mrp_paise": mrp_paise,
            "price_paise": int(said_price * 100) if isinstance(said_price, (int, float)) and said_price > 0 else None,
            "details": kept,
            "missing": [{"key": k, "label": (specs.get(k, {}).get("label") or {})} for k in missing]}


def read(image_service: Any, template: str, photos: List[Tuple[bytes, str]], said: str = "") -> Dict[str, Any]:
    prompt = prompt_for(template)
    reads = [_look(image_service, prompt, photos[i:i + PER_CALL]) for i in range(0, len(photos), PER_CALL)]
    return clean_read(template, _merge_reads([r for r in reads if r]), said)


def merge_details(have: Dict[str, Any], new: Dict[str, Any]) -> Dict[str, Any]:
    """The owner's earlier values win; new keys are added; nothing is dropped."""
    return {**new, **{k: v for k, v in (have or {}).items() if v not in (None, "")}}


def item_qa(conn: sqlite3.Connection, business_id: str, product_id: str) -> List[Dict[str, str]]:
    """Buyer questions answered from the item's own facts (shop's own answers first). No fact = no question."""
    row = conn.execute("SELECT p.*, b.template AS biz_template FROM pos_products p JOIN pos_businesses b ON"
                       " b.id = p.business_id WHERE p.id = ? AND p.business_id = ? AND p.active = 1",
                       (product_id, business_id)).fetchone()
    if row is None:
        raise PosError(404, "product", "Item not found.")
    out: List[Dict[str, str]] = []
    try:
        for qa in conn.execute("SELECT question, answer FROM shop_qa WHERE business_id = ? AND answer != '' AND"
                               " qkey LIKE ?", (business_id, f"item:{product_id}:%")):
            out.append({"q": qa["question"], "a": qa["answer"], "from": "shop"})
    except sqlite3.OperationalError:
        pass
    try:
        details = json.loads(row["attributes"] or "{}") or {}
    except (TypeError, ValueError):
        details = {}
    try:
        business = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        specs = {s["key"]: s for s in catalogue_templates.attributes(template_key(business, store))}
    except Exception:
        specs = {}
    asked = {q["q"].casefold() for q in out}
    for key, value in details.items():
        if value in (None, "") or key in ("about",):
            continue
        label = (specs.get(key, {}).get("label") or {})
        te, en = label.get("te") or key.replace("_", " "), label.get("en") or key.replace("_", " ")
        q = f"{te} ఏమిటి? · What is the {en.lower()}?"
        if q.casefold() not in asked:
            out.append({"q": q, "a": str(value)[:120], "from": "listing"})
    if row["price_paise"] and not row["ask_price"]:
        out.append({"q": "ధర ఎంత? · What is the price?", "a": f"₹{row['price_paise'] / 100:g}", "from": "listing"})
    return out[:20]


class ListingFill:
    def __init__(self, desk: Any) -> None:
        self.desk = desk
        self.store = desk.store

    def preview(self, business_id: str, user: str, photos: List[Tuple[bytes, str]], image_service: Any,
                said: str = "") -> Dict[str, Any]:
        if not photos or len(photos) > MAX_PHOTOS:
            raise PosError(400, "photos", f"Send 1-{MAX_PHOTOS} photos of one item.")
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
        template = template_key(business, self.store)
        draft = read(image_service, template, photos, said)
        if not draft["name"]:
            draft["read"] = False
            draft["reply"] = "ఫోటోలో ఐటమ్ పేరు కనిపించలేదు. ముందు భాగం దగ్గరగా ఇంకో ఫోటో తీయండి."
            return draft
        if not draft["price_paise"]:
            probe = [{"name": draft["name"], "price_paise": 0}]
            try:
                self.desk._suggest_rates(business_id, probe)
            except Exception:
                pass
            if probe[0].get("suggested_price_paise"):
                draft["suggested_price_paise"] = probe[0]["suggested_price_paise"]
        draft["photo_b64"] = base64.b64encode(photos[0][0]).decode("ascii") if len(photos[0][0]) <= 300_000 else ""
        draft["read"] = True
        filled = len(draft["details"])
        draft["reply"] = (f"{draft['name']}: {filled} వివరాలు ఫోటో నుంచి నింపాను"
                          + (f", {len(draft['missing'])} కనిపించలేదు" if draft["missing"] else "")
                          + ". సేవ్ చేయనా? అవును / సరిచెయ్యి / కాదు")
        return draft

    def save(self, business_id: str, user: str, draft: Dict[str, Any]) -> Dict[str, Any]:
        """The owner said yes (maybe after changing values): one item saved with its details + photo."""
        name = _line(draft.get("name"), 80)
        if not name:
            raise PosError(400, "name", "Give the item's name.")
        price = int(draft.get("price_paise") or 0)
        with self.store._connect() as conn:
            self.store._require(conn, business_id, user, "products")
            business = self.store._business_row(conn, business_id)
        template = template_key(business, self.store)
        kept, _ = catalogue_templates.clean_attributes(template, draft.get("details") or {})
        raw = {"name": name, "price_paise": max(0, price), "ask_price": price <= 0, "unit": draft.get("unit") or "pcs",
               "brand": draft.get("brand") or "", "about": draft.get("about") or "",
               "photo_b64": draft.get("photo_b64") or ""}
        if isinstance(draft.get("mrp_paise"), int) and draft["mrp_paise"] > 0:
            raw["mrp_paise"] = draft["mrp_paise"]
        self.desk.import_menu(business_id, user, [raw])
        with self.store._tx() as conn:
            row = conn.execute("SELECT id, attributes, name_te FROM pos_products WHERE business_id = ? AND lower(name) ="
                               " lower(?)", (business_id, name)).fetchone()
            try:
                have = json.loads(row["attributes"] or "{}") or {}
            except (TypeError, ValueError):
                have = {}
            conn.execute("UPDATE pos_products SET attributes = ? WHERE id = ?",
                         (json.dumps(merge_details(have, kept), ensure_ascii=False), row["id"]))
            name_te = _line(draft.get("name_te"), 80)
            if name_te and not row["name_te"]:
                conn.execute("UPDATE pos_products SET name_te = ? WHERE id = ?", (name_te, row["id"]))
        return {"saved": True, "product_id": row["id"], "details": merge_details(have, kept),
                "reply": f"{name} సేవ్ చేశాను."}
