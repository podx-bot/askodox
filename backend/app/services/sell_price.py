"""What reaches the seller's hand from an online sale, at one price that holds everything (owner 2026-12-26).

Pure sums, no model, nothing is written and no money moves. Paise in, paise out.

- The customer pays ONE price: packing, delivery and GST are inside it. ASKODOX takes no commission.
- Who pays the GST on the goods (``goods_gst_by``): restaurant food sold through an app = the app pays it (CGST s. 9(5)), whether or
  not the restaurant is registered; other goods = a regular registered seller pays it himself; an unregistered or composition seller
  may not charge GST, so nothing is ever taken from him in that name.
- The payment company's fee is an ESTIMATE from the Command Center settings (percent + 18% GST on the fee).
- What was not told is listed in ``missing`` and left out of the sum, never guessed.
"""
from __future__ import annotations

from decimal import ROUND_HALF_UP, Decimal
from typing import Any, Dict, Optional

from app.services import platform_settings, pos_tax

FEE_GST = Decimal("0.18")
MAX_PAISE = 10_000_000_00  # Rs 1 crore: above this it is a slip of the tongue


def _setting(key: str) -> Decimal:
    return Decimal(str(platform_settings.get(key)))


def _round(value: Decimal) -> int:
    return int(value.quantize(Decimal(1), rounding=ROUND_HALF_UP))


def goods_gst_by(template: str, registration: str, *, packed: bool = False) -> str:
    """Who pays the GST on what is sold online: "askodox", "seller" or "nobody". ``packed`` = goods a restaurant only passes on (a
    bottle of water at its own rate, an item without GST): not restaurant food."""
    if template == "restaurant" and not packed:
        return "askodox"
    return "seller" if registration == "regular" else "nobody"


def _gst_inside(paise: int, rate_bp: int, cess_bp: int = 0) -> int:
    if paise <= 0 or rate_bp + cess_bp <= 0:
        return 0
    return pos_tax.line_tax(qty_milli=1000, unit_price_paise=paise, rate_bp=rate_bp, cess_bp=cess_bp, price_includes_tax=True)["tax_paise"]


def in_hand(*, price: int, template: str, registration: str, rate_bp: int = 0, cess_bp: int = 0, packed: bool = False,
            pickup_cash: bool = False, discount: int = 0, delivery: Optional[int] = None,
            packing: Optional[int] = None, cost: Optional[int] = None) -> Dict[str, Any]:
    """One online sale at ``price`` (everything inside) -> each part, what reaches the hand, and the profit when the cost is known."""
    if not 0 < price <= MAX_PAISE:
        raise ValueError("price")
    if any(v is not None and not 0 <= v <= MAX_PAISE for v in (discount, delivery, packing, cost)) or discount >= price:
        raise ValueError("amount")
    if pickup_cash:  # they come to the shop and pay there: nobody brings it, no payment company
        delivery = 0
    paid = price - discount
    by = goods_gst_by(template, registration, packed=packed)
    rate = _round(_setting("price.food_gst_percent") * 100) if by == "askodox" else rate_bp if by == "seller" else 0
    gst = _gst_inside(paid, rate, cess_bp if by == "seller" else 0)
    fee = 0 if pickup_cash else _round(Decimal(paid) * _setting("price.gateway_percent") / 100 * (1 + FEE_GST))
    hand = paid - gst - fee - (delivery or 0) - (packing or 0)
    return {"price": price, "discount": discount, "paid": paid, "gst": gst, "gst_by": by, "rate_bp": rate, "fee": fee, "delivery": delivery,
            "packing": packing, "commission": 0, "hand": hand, "cut": paid - hand, "cost": cost, "profit": None if cost is None else hand - cost,
            "missing": [k for k, v in (("delivery", delivery), ("packing", packing), ("cost", cost)) if v is None]}


def price_for(profit: int, **parts: Any) -> Optional[Dict[str, Any]]:
    """The lowest whole-rupee price that leaves ``profit`` after every part; None when no price can."""
    if parts.get("cost") is None:
        raise ValueError("cost")
    low, high = 1, MAX_PAISE // 100
    low = max(low, int(parts.get("discount") or 0) // 100 + 1)

    def left(rupees: int) -> Dict[str, Any]:
        return in_hand(price=rupees * 100, **parts)

    if left(high)["profit"] < profit:
        return None
    while low < high:
        middle = (low + high) // 2
        if left(middle)["profit"] >= profit:
            high = middle
        else:
            low = middle + 1
    while low > 1 and low * 100 - 100 > int(parts.get("discount") or 0) and left(low - 1)["profit"] >= profit:  # rounding of a paisa
        low -= 1
    return left(low)


def pickup(*, price: int, **parts: Any) -> Dict[str, Any]:
    """The same goods when the customer comes and pays at the shop (owner 2026-12-26): what the shop gains at the same price, and the most
    it can take off the price (whole rupees) and still have what an online order leaves."""
    online, here = in_hand(price=price, **parts), in_hand(price=price, pickup_cash=True, **parts)
    off = 0
    while price - (off + 1) * 100 > int(parts.get("discount") or 0) and off < 5000 and \
            in_hand(price=price - (off + 1) * 100, pickup_cash=True, **parts)["hand"] >= online["hand"]:
        off += 1
    return {"hand": here["hand"], "more": here["hand"] - online["hand"], "off": off * 100}


def big_app(*, price: int, packing: Optional[int], cost: Optional[int], percent: Optional[float] = None) -> Dict[str, Any]:
    """The same food price on a big delivery app: its commission + 18% GST on it. An estimate, never a quote; the app keeps the
    delivery and adds the food GST on top of the price."""
    share = Decimal(str(percent)) if percent is not None else _setting("price.food_app_percent")
    taken = _round(Decimal(price) * share / 100 * (1 + FEE_GST))
    hand = price - taken - (packing or 0)
    return {"percent": float(share), "taken": taken, "hand": hand, "profit": None if cost is None else hand - cost}
