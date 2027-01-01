"""The page of ONE item, as its buyer sees it (owner 2026-12-31, docs/designs/item-page/design_draft.md).

* CHOICES: a shop's item may ask its buyer up to 4 things (size, cut, extras). An answer costs 0 or more ON TOP of the item's
  own price. What it costs is the shop's word; the ready questions of every kind of shop are data (``assets/kit_choices.txt``)
  and never hold a price.
* AN ANSWER WITH A PRICE IS ITS OWN LINE OF THE BILL: a hidden item of the shop (``ADD_SKU``), as its delivery charge is.
  So GST, table bills, returns and the day close need nothing new, and the price a buyer said yes to is the price billed.
* PHOTOS: the item's photo (``pos_product_photos``) and up to 4 more (``pos_item_photos``).
"""
from __future__ import annotations

import hashlib
import json
import re
import sqlite3
from functools import lru_cache
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

from app.services import business_kit, kit_items, small_picture
from app.services.pos_store import PosError, _clean, _id

ADD_SKU = "ASKODOX-ADD"
MAX_GROUPS, MAX_ANSWERS, MAX_ADD_PAISE, MAX_PHOTOS = 4, 8, 50_000_00, 4
_FILE = Path(__file__).resolve().parents[1] / "assets" / "kit_choices.txt"
# How much of a thing sold by weight or length people usually ask for (shown as "½ kilo, 1 kilo, 2 kilos").
AMOUNTS = {"kg": (0.5, 1, 2), "l": (0.5, 1, 2), "m": (1, 2, 5)}
_COUNTED_ONCE = ("kg", "l", "m", "g", "ml")

SCHEMA = (
    "CREATE TABLE IF NOT EXISTS pos_item_choices (product_id TEXT PRIMARY KEY, business_id TEXT NOT NULL, groups_json TEXT NOT NULL,"
    " updated_by TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_item_choices_shop ON pos_item_choices(business_id)",
    "CREATE TABLE IF NOT EXISTS pos_item_photos (id TEXT PRIMARY KEY, business_id TEXT NOT NULL, product_id TEXT NOT NULL,"
    " image BLOB NOT NULL, mime TEXT NOT NULL, at TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS idx_pos_item_photos_item ON pos_item_photos(business_id, product_id, at)",
)


def ensure_schema(conn: sqlite3.Connection) -> None:
    for statement in SCHEMA:
        conn.execute(statement)


# ------------------------------------------------------------------------------------ the ready questions of a kind --
@lru_cache(maxsize=1)
def _ready() -> Tuple[Dict[str, Dict[str, Any]], Dict[str, List[str]], Dict[str, List[str]]]:
    groups: Dict[str, Dict[str, Any]] = {}
    ways: Dict[str, List[str]] = {}
    subs: Dict[str, List[str]] = {}
    for line in _FILE.read_text("utf-8").splitlines():
        head, _, rest = line.strip().partition(" ")
        if head in ("ONE", "MANY"):
            key, en, te, hi, answers = (p.strip() for p in rest.split("|"))
            options = []
            for answer in answers.split(","):
                a_en, a_te, a_hi = (p.strip() for p in answer.split("/"))
                options.append({"id": kit_items.slug(a_en) or str(len(options)), "name": a_en, "name_te": a_te, "name_hi": a_hi, "add_paise": 0})
            groups[key] = {"id": key, "name": en, "name_te": te, "name_hi": hi, "many": head == "MANY", "options": options}
        elif head in ("WAY", "SET"):
            names, _, ids = rest.partition("=")
            asked = [i for i in ids.split() if i != "-"]
            for name in names.split():
                (ways if head == "WAY" else subs)[name] = asked
    return groups, ways, subs


def ready(picks: Iterable[Dict[str, Any]], unit: str = "") -> List[Dict[str, Any]]:
    """The questions a shop of these kinds usually asks about an item (no price in them). An item in another unit than its kind's
    own (eggs in a meat shop) is asked nothing by itself."""
    groups, ways, subs = _ready()
    asked: List[str] = []
    for pick in picks:
        key = str(pick.get("key") or "")
        way = kit_items._row(pick)["way"]
        units = kit_items.WAYS[way]["units"]
        if unit and unit != units[0] and not (unit in ("plate", "pcs") and way in ("dish", "glass")):
            continue
        for g in subs.get(key, ways.get(way, [])):
            if g not in asked:
                asked.append(g)
    return [json.loads(json.dumps(groups[g])) for g in asked[:MAX_GROUPS]]


# ------------------------------------------------------------------------------------------ what the shop has chosen --
def clean_groups(raw: Any) -> List[Dict[str, Any]]:
    """What the owner sends, as it is kept. Two answers of one name, an answer without a name or a wrong price are refused."""
    if not isinstance(raw, list) or len(raw) > MAX_GROUPS:
        raise PosError(400, "choices", f"Up to {MAX_GROUPS} questions for one item.")
    out: List[Dict[str, Any]] = []
    for n, g in enumerate(raw):
        if not isinstance(g, dict):
            raise PosError(400, "choices", "A question could not be read.")
        options, seen = [], set()
        for o in (g.get("options") or [])[: MAX_ANSWERS + 1]:
            name, name_te = _clean(o.get("name"), 40), _clean(o.get("name_te"), 40)
            name = name or name_te
            if not name:
                continue
            try:
                add = int(o.get("add_paise") or 0)
            except (TypeError, ValueError):
                raise PosError(400, "choices", f"{name}: the price must be a number.")
            if not 0 <= add <= MAX_ADD_PAISE:
                raise PosError(400, "choices", f"{name}: the price must be between 0 and {MAX_ADD_PAISE // 100}.")
            oid = kit_items.slug(str(o.get("id") or name))[:24] or hashlib.sha256(name.encode()).hexdigest()[:8]
            if oid in seen:
                raise PosError(400, "choices", f"{name} is there twice.")
            seen.add(oid)
            options.append({"id": oid, "name": name, "name_te": name_te, "name_hi": _clean(o.get("name_hi"), 40), "add_paise": add})
        if len(options) > MAX_ANSWERS:
            raise PosError(400, "choices", f"Up to {MAX_ANSWERS} answers for one question.")
        if not options:
            continue
        gid = kit_items.slug(str(g.get("id") or ""))[:24] or f"q{n}"
        if any(x["id"] == gid for x in out):
            gid = f"{gid}{n}"
        many = bool(g.get("many"))
        if not many and len(options) == 1:  # one answer is no choice: it can only be wanted or not
            many = True
        out.append({"id": gid, "name": _clean(g.get("name"), 60) or "Choose", "name_te": _clean(g.get("name_te"), 60),
                    "name_hi": _clean(g.get("name_hi"), 60), "many": many, "options": options})
    return out


def of_shop(conn: sqlite3.Connection, business_id: str) -> Dict[str, List[Dict[str, Any]]]:
    out = {}
    for r in conn.execute("SELECT product_id, groups_json FROM pos_item_choices WHERE business_id = ?", (business_id,)):
        try:
            out[r[0]] = json.loads(r[1])
        except ValueError:
            continue
    return out


def photos_of_shop(conn: sqlite3.Connection, business_id: str) -> Dict[str, List[str]]:
    out: Dict[str, List[str]] = {}
    for r in conn.execute("SELECT product_id, id FROM pos_item_photos WHERE business_id = ? ORDER BY at, rowid", (business_id,)):
        out.setdefault(r[0], []).append(r[1])
    return out


def save(store: Any, business_id: str, user: str, product_id: str, groups: Any, about: Optional[str] = None) -> Dict[str, Any]:
    kept = clean_groups(groups) if groups is not None else None
    with store._tx() as conn:
        store._require(conn, business_id, user, "products")
        row = conn.execute("SELECT attributes FROM pos_products WHERE id = ? AND business_id = ? AND active = 1", (product_id, business_id)).fetchone()
        if row is None:
            raise PosError(404, "product", "Item not found.")
        now = store.clock().isoformat()
        if kept is not None:
            if kept:
                conn.execute("INSERT INTO pos_item_choices (product_id, business_id, groups_json, updated_by, updated_at) VALUES (?, ?, ?, ?, ?)"
                             " ON CONFLICT(product_id) DO UPDATE SET groups_json = excluded.groups_json, updated_by = excluded.updated_by,"
                             " updated_at = excluded.updated_at", (product_id, business_id, json.dumps(kept, ensure_ascii=False), user, now))
            else:
                conn.execute("DELETE FROM pos_item_choices WHERE product_id = ? AND business_id = ?", (product_id, business_id))
        if about is not None:
            have = _attributes(row["attributes"])
            text = _clean(about, 200)
            have.pop("about", None)
            if text:
                have["about"] = text
            conn.execute("UPDATE pos_products SET attributes = ?, updated_at = ? WHERE id = ?", (json.dumps(have, ensure_ascii=False), now, product_id))
        store._audit(conn, business_id, user, "product.choices", product_id,
                     {"questions": len(kept) if kept is not None else None, "about": about is not None}, now)
    return setup(store, business_id, user, product_id)


def setup(store: Any, business_id: str, user: str, product_id: str) -> Dict[str, Any]:
    """The owner's side of the page: what is kept, and the ready questions of his kind of shop."""
    with store._connect() as conn:
        store._require(conn, business_id, user, "view")
        row = conn.execute("SELECT id, unit, attributes FROM pos_products WHERE id = ? AND business_id = ?", (product_id, business_id)).fetchone()
        if row is None:
            raise PosError(404, "product", "Item not found.")
        business = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        picks = [p for p in (business_kit.sub(k) for k in store.kit_of(business, conn).get("subs") or []) if p]
        kept = of_shop(conn, business_id).get(product_id, [])
        photos = photos_of_shop(conn, business_id).get(product_id, [])
    have = {g["id"] for g in kept}
    return {"product_id": product_id, "about": _attributes(row["attributes"]).get("about", ""), "choices": kept,
            "ready": [g for g in ready(picks, row["unit"]) if g["id"] not in have], "photos": photos, "most_photos": MAX_PHOTOS}


def _attributes(text: Any) -> Dict[str, Any]:
    try:
        have = json.loads(text or "{}")
    except (TypeError, ValueError):
        have = {}
    return have if isinstance(have, dict) else {}


def amounts(unit: str) -> List[float]:
    return list(AMOUNTS.get(unit, ()))


# What a photo or video SHOWS ("Meat carcass cuts hanging on the right", kept from shop videos until 2027-01-01) is no word for a buyer.
_OF_PICTURE = re.compile(r"\b(?:hanging|hung|displayed|visible|shown|seen|pictured|stacked|arranged|placed|lying|laid out)\b.{0,60}\b(?:on|in|at|from|behind|front|left|right|background|rack|hook|tray|shelf|basin|table|counter)\w*"
                         r"|\b(?:in the (?:background|foreground|video|image|photo|frame)|on the (?:left|right)(?: side)?\b)|\bwearing\b", re.IGNORECASE)


def for_buyers(about: Any) -> str:
    """The lines about an item as a buyer may read them; a description of its picture is none."""
    text = str(about or "").strip()[:200]
    return "" if _OF_PICTURE.search(text) else text


def dress(menu: List[Dict[str, Any]], conn: sqlite3.Connection, business_id: str) -> None:
    """Puts what the page needs on the rows of a buyer's menu, in place."""
    choices, photos = of_shop(conn, business_id), photos_of_shop(conn, business_id)
    about = {r[0]: _attributes(r[1]).get("about", "") for r in conn.execute(
        "SELECT id, attributes FROM pos_products WHERE business_id = ? AND attributes LIKE '%about%'", (business_id,))}
    least = {r[0]: r[1] for r in conn.execute("SELECT id, min_qty_milli FROM pos_products WHERE business_id = ? AND min_qty_milli > 0", (business_id,))}
    for m in menu:
        if m["id"] in choices:
            m["choices"] = choices[m["id"]]
        if m["id"] in photos:
            m["photos"] = photos[m["id"]]
        if for_buyers(about.get(m["id"])):
            m["about"] = for_buyers(about[m["id"]])
        offered = [a for a in amounts(m.get("unit") or "") if a * 1000 >= least.get(m["id"], 0)]
        if offered:
            m["amounts"] = offered


# ------------------------------------------------------------------------------------------------- an ordered line --
def pick(groups: Sequence[Dict[str, Any]], wanted: Any, name: str) -> List[Dict[str, Any]]:
    """The chosen answers ("size.full", "extra.egg") in the shop's order. Nothing is guessed: an answer the shop no longer has
    stops the order, so nobody pays for something else than what they saw."""
    if not wanted:
        return []
    asked = [str(w) for w in wanted][: MAX_GROUPS * MAX_ANSWERS] if isinstance(wanted, (list, tuple)) else []
    left = set(asked)
    out: List[Dict[str, Any]] = []
    for g in groups:
        got = [o for o in g["options"] if f"{g['id']}.{o['id']}" in left]
        if len(got) > 1 and not g["many"]:
            raise PosError(409, "choice", f"{name}: choose one ({g['name']}).")
        for o in got:
            left.discard(f"{g['id']}.{o['id']}")
            out.append({**o, "key": f"{g['id']}.{o['id']}", "many": g["many"]})
    if left:
        raise PosError(409, "choice", f"{name}: the shop has changed its choices. Please choose again.")
    return out


def words(chosen: Sequence[Dict[str, Any]]) -> str:
    return ", ".join(o["name_te"] or o["name"] for o in chosen)


def lines(store: Any, conn: sqlite3.Connection, business_id: str, product_id: str, unit: str, qty_milli: int,
          chosen: Sequence[Dict[str, Any]], now: str) -> List[Dict[str, Any]]:
    """The priced answers as lines of their own. ``extra_of`` = the item they belong to: it goes, they go."""
    out = []
    for o in chosen:
        if o["add_paise"] <= 0:
            continue
        qty = 1000 if o["many"] and unit in _COUNTED_ONCE else qty_milli
        name = f"+ {o['name_te'] or o['name']}"
        out.append({"product_id": _add_item(store, conn, business_id, product_id, o, now), "name": name, "qty_milli": qty, "note": "",
                    "price_paise": o["add_paise"], "extra_of": product_id})
    return out


def _add_item(store: Any, conn: sqlite3.Connection, business_id: str, product_id: str, option: Dict[str, Any], now: str) -> str:
    parent = conn.execute("SELECT rate_bp, price_includes_tax, hsn_sac, is_service FROM pos_products WHERE id = ?", (product_id,)).fetchone()
    # One item for each answer AND price: an order that waits is billed what its buyer agreed to, also when the price changes.
    mark = hashlib.sha256("|".join(str(x) for x in (option["name"], option["name_te"], parent["rate_bp"], parent["price_includes_tax"],
                                                    parent["hsn_sac"])).encode()).hexdigest()[:10]
    sku = f"{ADD_SKU}-{option['add_paise']}-{mark}"
    row = conn.execute("SELECT id FROM pos_products WHERE business_id = ? AND sku = ?", (business_id, sku)).fetchone()
    if row is not None:
        conn.execute("UPDATE pos_products SET active = 1, price_paise = ? WHERE id = ? AND (active = 0 OR price_paise != ?)",
                     (option["add_paise"], row["id"], option["add_paise"]))
        return row["id"]
    business = conn.execute("SELECT * FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
    fields = store._product_fields({"name": f"+ {option['name']}", "name_te": f"+ {option['name_te']}" if option["name_te"] else "", "sku": sku,
                                    "unit": "service" if parent["is_service"] else "pcs", "price_paise": option["add_paise"],
                                    "is_service": bool(parent["is_service"]), "track_stock": False, "rate_bp": parent["rate_bp"],
                                    "price_includes_tax": bool(parent["price_includes_tax"]), "hsn_sac": parent["hsn_sac"] or ""},
                                   business, partial=False)
    pid = _id("prd")
    cols = ["id", "business_id", *fields.keys(), "created_at", "updated_at"]
    conn.execute(f"INSERT INTO pos_products ({', '.join(cols)}) VALUES ({', '.join('?' for _ in cols)})", (pid, business_id, *fields.values(), now, now))
    return pid


# ------------------------------------------------------------------------------------------------------ the photos --
def add_photo(store: Any, business_id: str, user: str, product_id: str, image: bytes) -> Dict[str, Any]:
    image, mime = small_picture.small(image, side=1000)
    if mime not in ("image/jpeg", "image/png") or len(image) > 400 * 1024:
        raise PosError(400, "photo", "Send a JPEG or PNG photo.")
    with store._tx() as conn:
        store._require(conn, business_id, user, "products")
        if conn.execute("SELECT 1 FROM pos_products WHERE id = ? AND business_id = ? AND active = 1", (product_id, business_id)).fetchone() is None:
            raise PosError(404, "product", "Item not found.")
        have = conn.execute("SELECT COUNT(*) FROM pos_item_photos WHERE business_id = ? AND product_id = ?", (business_id, product_id)).fetchone()[0]
        if have >= MAX_PHOTOS:
            raise PosError(409, "photos_full", f"Up to {MAX_PHOTOS + 1} photos for one item. Take one away first.")
        pid = _id("ipx")
        conn.execute("INSERT INTO pos_item_photos (id, business_id, product_id, image, mime, at) VALUES (?, ?, ?, ?, ?, ?)",
                     (pid, business_id, product_id, sqlite3.Binary(image), mime, store.clock().isoformat()))
    return {"id": pid, "count": have + 1}


def drop_photo(store: Any, business_id: str, user: str, product_id: str, photo_id: str) -> Dict[str, Any]:
    with store._tx() as conn:
        store._require(conn, business_id, user, "products")
        gone = conn.execute("DELETE FROM pos_item_photos WHERE id = ? AND business_id = ? AND product_id = ?", (photo_id, business_id, product_id)).rowcount
    if not gone:
        raise PosError(404, "photo", "No photo.")
    return {"ok": True}


def photo(store: Any, business_id: str, photo_id: str) -> Tuple[bytes, str]:
    with store._connect() as conn:
        row = conn.execute("SELECT f.image, f.mime FROM pos_item_photos f JOIN pos_products p ON p.id = f.product_id AND p.active = 1"
                           " WHERE f.id = ? AND f.business_id = ?", (photo_id, business_id)).fetchone()
    if row is None:
        raise PosError(404, "photo", "No photo.")
    return bytes(row["image"]), row["mime"]
