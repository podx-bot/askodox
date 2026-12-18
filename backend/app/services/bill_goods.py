"""SHOW IT, BILL IT (owner 2026-12-16): the goods of ONE sale in front of the camera -> this shop's own items + counts.

The photo only FILLS the bill on the cashier's phone; a person always taps the way of paying. Nothing is saved and no
photo is kept. What the photo cannot tell is asked, never guessed: tea or coffee in the same cup comes back as a
question with both items; a thing sold by weight comes back without a weight.
"""
from __future__ import annotations

from typing import Any, Dict, List, Sequence, Tuple

from app.services.camera_work import _ask_model, _clean, match_item

MAX_LISTED = 400  # items written into the question; a bigger shop is matched by the names read
MAX_COUNT = 200
WEIGHED = ("kg", "l", "litre", "liter", "g", "gm", "ml", "gram", "grams")

PROMPT = """A shop's cashier shows the things ONE customer is taking now. Say which of this shop's items they are and how
many of each. Return ONLY JSON:
{"items": [{"no": <number from the list, or null>, "name": "<what you see, 1-4 words>", "count": <int or null>,
  "sure": true | false, "maybe": [<other numbers from the list it could be>]}]}
Rules:
- Count only the things being sold in front (on the tray, counter or in the hand). Never count shelves behind, people,
  the bill book, the phone, or tables.
- Count each piece you can really see. If you cannot count them, count = null. NEVER guess a number.
- sure = true only when the photo itself shows WHICH item it is (a printed name, or a look no other item in the list
  has). Two items of the list that look the same in a photo (tea and coffee in the same cup, two sizes, two flavours):
  sure = false and put the others in maybe.
- A thing that is not in the list: no = null, its common name (like "onion"), and "unit": "kg" when it is sold
  loose by weight, else "pcs".
- Nothing being sold is visible: {"items": []}.
The shop's items:
%s"""


def sellable(conn: Any, business_id: str) -> List[Dict[str, Any]]:
    """The shop's items a camera may name (shared by the Show photo and the counter camera): active, sold (not
    buy-only), not the "Amount" line. ``plain`` = a card may bill it at its own price without asking anything
    (no ask-the-price, no numbered piece / batch, no box / pack size)."""
    from app.services.pos_quick_bill import AMOUNT_ONLY

    packed = {r[0] for r in conn.execute("SELECT DISTINCT product_id FROM pos_product_packs WHERE business_id = ?",
                                         (business_id,))}
    out = []
    for r in conn.execute(
            "SELECT id, name, name_te, unit, price_paise, COALESCE(ask_price, 0) AS ask_price,"
            " COALESCE(track_serials, 0) AS track_serials, COALESCE(track_batches, 0) AS track_batches"
            " FROM pos_products WHERE business_id = ? AND active = 1 AND COALESCE(buy_only, 0) = 0 ORDER BY name, id",
            (business_id,)):
        p = dict(r)
        if AMOUNT_ONLY.match(p["name"] or ""):
            continue
        p["plain"] = bool((p["price_paise"] or 0) > 0 and not p["ask_price"] and not p["track_serials"]
                          and not p["track_batches"] and p["id"] not in packed)
        out.append(p)
    return out


def weighed(unit: Any) -> bool:
    return str(unit or "").lower() in WEIGHED


def prompt_for(products: Sequence[Dict[str, Any]]) -> str:
    if not products or len(products) > MAX_LISTED:
        return PROMPT % "(too many to list: no = null for all, give the exact name, brand and size printed on each)"
    rows = []
    for i, p in enumerate(products, start=1):
        te = _clean(p.get("name_te"), 60)
        rows.append(f"{i}. {_clean(p['name'], 60)}" + (f" / {te}" if te else "") + f" ({p.get('unit') or 'pcs'})")
    return PROMPT % "\n".join(rows)


def clean(payload: Any, products: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
    """The model's answer -> {read, items [{product_id, count, weigh}], asks [{count, name, product_ids}], others}.
    Only this shop's own items come back; a count that was not seen is 0 (asked on the page)."""
    listed = list(products) if len(products) <= MAX_LISTED else []
    by_id = {p["id"]: p for p in products}
    counts: Dict[str, int] = {}
    unseen: set = set()
    asks: List[Dict[str, Any]] = []
    others: List[str] = []
    other_counts: Dict[str, int] = {}  # board 12: a new thing's seen count and unit, for when the owner teaches it
    other_units: Dict[str, str] = {}

    def pick(no: Any) -> str:
        if isinstance(no, bool) or not isinstance(no, (int, float)) or int(no) != no or not 1 <= int(no) <= len(listed):
            return ""
        return listed[int(no) - 1]["id"]

    raw_items = payload.get("items") if isinstance(payload, dict) else None
    for raw in (raw_items if isinstance(raw_items, list) else [])[:60]:
        if not isinstance(raw, dict):
            continue
        name = _clean(raw.get("name"), 60)
        count = raw.get("count")
        ok = isinstance(count, (int, float)) and not isinstance(count, bool) and int(count) == count
        n = int(count) if ok and 1 <= count <= MAX_COUNT else 0
        found, sure = pick(raw.get("no")), raw.get("sure") is True
        if not found:
            product, exact = match_item(list(products), name)
            if product is None:
                if name and name not in others:
                    others.append(name)
                    other_counts[name] = 0 if weighed(raw.get("unit")) else n
                    other_units[name] = "kg" if weighed(raw.get("unit")) else "pcs"
                continue
            found, sure = product["id"], exact and sure
        maybe = [found]
        for no in raw.get("maybe") if isinstance(raw.get("maybe"), list) else []:
            other = pick(no)
            if other and other not in maybe:
                maybe.append(other)
        if not sure or len(maybe) > 1:
            asks.append({"count": n, "name": name, "product_ids": maybe[:4]})
            continue
        if n == 0 or weighed(by_id[found].get("unit")):
            unseen.add(found)
            n = 0
        counts[found] = counts.get(found, 0) + n
    items = [{"product_id": pid, "count": 0 if pid in unseen else n, "weigh": weighed(by_id[pid].get("unit"))}
             for pid, n in counts.items()]
    return {"read": bool(items or asks), "items": items, "asks": asks[:10], "others": others[:6],
            "other_counts": {o: other_counts.get(o, 0) for o in others[:6]},
            "other_units": {o: other_units.get(o, "pcs") for o in others[:6]}}


def see(image_service: Any, images: Sequence[Tuple[bytes, str]], products: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
    out = clean(_ask_model(image_service, images, prompt_for(products)), products)
    print(f"ASKODOX BILL GOODS: items={len(out['items'])} asks={len(out['asks'])} others={len(out['others'])}"
          f" menu={len(products)}", flush=True)
    return out
