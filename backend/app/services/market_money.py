"""One online payment of a customer -> who gets what (owner 2026-12-26: the commission way, service by service, as the known apps do it).

Pure sums, no model, nothing is written and NO MONEY MOVES. Paise in, paise out; the parts always add up to what was paid.

- ``SERVICES`` = data: how the known apps charge for that kind of service ("percent" of the sale, or a "day" fee), the starting figure
  (Command Center ``market.*`` overrides it) and who pays the GST on the service itself.
- GST on commission and on the payment company's fee is 18%. The payment fee comes out of ASKODOX's commission first; what is left of it
  is ASKODOX's own cost and is shown, never hidden in the seller's part.
- GST the app must pay itself (CGST s. 9(5)): restaurant food 5%, rides 5%, delivery by a person who is not registered 5%
  (from 2026-11-01), some home services by a person who is not registered (rate NOT confirmed -> ``open``).
- TCS (CGST s. 52) 0.5% of a registered seller's taxable sale, never on s. 9(5) services. TDS (Income-tax Act 2025 s. 393, earlier
  194-O) 0.1% of the sale; an individual with PAN up to Rs 5 lakh a year none; no PAN 5%. Both are the seller's own credit.
- ``open`` lists what a CA must confirm. ``ready`` is False while anything is open: nothing may be charged for real from such a sum.
"""
from __future__ import annotations

from decimal import ROUND_HALF_UP, Decimal
from typing import Any, Dict, List

from app.services import platform_settings

FEE_GST = Decimal("18")
FOOD_GST = Decimal("5")
RIDE_GST = Decimal("5")
DELIVERY_GST = Decimal("5")
TCS = Decimal("0.5")
TDS = Decimal("0.1")
TDS_NO_PAN = Decimal("5")
TDS_FREE_PAISE = 5_00_000_00
MAX_PAISE = 1_00_00_000_00

# way: "percent" = a share of each sale; "day" = the worker pays a small fee for a day he works, his fare stays whole.
SERVICES: Dict[str, Dict[str, Any]] = {
    "food": {"way": "percent", "setting": "market.food_percent", "gst": "app", "rate": FOOD_GST},
    "goods": {"way": "percent", "setting": "market.goods_percent", "free_below": "market.goods_free_below_inr", "gst": "seller"},
    "home_service": {"way": "percent", "setting": "market.service_percent", "gst": "app_unregistered", "rate": None},
    "ride": {"way": "day", "setting": "market.ride_day_inr", "gst": "app", "rate": RIDE_GST},
    "parcel": {"way": "day", "setting": "market.parcel_day_inr", "gst": "app_unregistered", "rate": DELIVERY_GST},
}


def _round(value: Decimal) -> int:
    return int(value.quantize(Decimal(1), rounding=ROUND_HALF_UP))


def _setting(key: str) -> Decimal:
    return Decimal(str(platform_settings.get(key)))


def _inside(paise: int, rate: Decimal) -> int:
    """The GST that sits inside an amount."""
    return _round(Decimal(paise) * rate / (100 + rate)) if paise > 0 and rate > 0 else 0


def split(*, service: str, sale: int, delivery: int = 0, registered: bool = False, seller_gst: float = 0, person: bool = True,
          pan: bool = True, year_sales: int = 0, own_delivery: bool = False, rider_registered: bool = False,
          cash: bool = False) -> Dict[str, Any]:
    """``sale`` = the food / goods / work / fare, ``delivery`` = the bringing; both as the customer pays them, GST inside.
    ``seller_gst`` = the rate of a registered seller's own goods. ``own_delivery`` = the seller's own people bring it (part of his sale).
    ``cash`` = the seller took the money himself: then ``owes`` is what he has to pay in."""
    kind = SERVICES.get(service)
    if kind is None:
        raise ValueError("service")
    if any(not isinstance(v, int) or isinstance(v, bool) for v in (sale, delivery, year_sales)) or not 0 < sale <= MAX_PAISE \
            or not 0 <= delivery <= MAX_PAISE or year_sales < 0 or not 0 <= seller_gst <= 40:
        raise ValueError("amount")
    if own_delivery:
        sale, delivery = sale + delivery, 0
    paid, open_ = sale + delivery, []  # type: ignore[var-annotated]
    by_app = kind["gst"] == "app" or (kind["gst"] == "app_unregistered" and not registered)
    if by_app and kind["rate"] is None:
        open_.append("service_gst_rate")
    app_gst = _inside(sale, kind["rate"]) if by_app and kind["rate"] else 0
    own_gst = _inside(sale, Decimal(str(seller_gst))) if registered and not by_app else 0
    if registered and not by_app and not seller_gst:
        open_.append("seller_gst_rate")
    before_tax = sale - app_gst - own_gst
    delivery_gst = 0 if rider_registered else _inside(delivery, DELIVERY_GST)

    commission = 0
    if kind["way"] == "percent":
        below = _setting(kind["free_below"]) * 100 if kind.get("free_below") else Decimal(0)
        if sale >= below:
            commission = _round(Decimal(before_tax) * _setting(kind["setting"]) / 100)
    commission_gst = _round(Decimal(commission) * FEE_GST / 100)
    tcs = _round(Decimal(before_tax) * TCS / 100) if registered and not by_app and seller_gst and not cash else 0
    if not pan:
        tds = _round(Decimal(before_tax) * TDS_NO_PAN / 100)
    elif person and year_sales + before_tax <= TDS_FREE_PAISE:
        tds = 0
    else:
        tds = _round(Decimal(before_tax) * TDS / 100)

    seller = sale - app_gst - commission - commission_gst - tcs - tds
    rider = delivery - delivery_gst
    fee = 0 if cash else _round(Decimal(paid) * _setting("price.gateway_percent") / 100 * (100 + FEE_GST) / 100)
    government = app_gst + delivery_gst + commission_gst + tcs + tds
    out = {"service": service, "paid": paid, "seller": seller, "rider": rider, "government": government, "gateway": fee,
           "askodox": commission - fee, "commission": commission, "commission_gst": commission_gst, "app_gst": app_gst,
           "delivery_gst": delivery_gst, "own_gst": own_gst, "tcs": tcs, "tds": tds,
           "day_fee": int(_setting(kind["setting"]) * 100) if kind["way"] == "day" else 0,
           "owes": commission + government if cash else 0, "open": open_, "ready": not open_}
    assert seller + rider + government + fee + out["askodox"] == paid
    return out


def give_back(parts: Dict[str, Any], amount: int, *, fault: str) -> Dict[str, Any]:
    """Money back to the customer, by whose fault it is: that one bears it. The payment company keeps its fee."""
    if fault not in ("seller", "rider", "askodox") or not isinstance(amount, int) or not 0 < amount <= parts["paid"]:
        raise ValueError("refund")
    if fault == "askodox":
        return {"customer": amount, "from_seller": 0, "from_rider": 0, "from_askodox": amount}
    whole = amount == parts["paid"]
    held = parts["seller"] if fault == "seller" else parts["rider"]
    # a full refund undoes the sale: commission and taxes of it come back too, so nobody pays for a sale that is not there
    from_one = min(held, amount)
    return {"customer": amount, "from_seller": from_one if fault == "seller" else 0, "from_rider": from_one if fault == "rider" else 0,
            "from_askodox": amount - from_one, "undone": whole}


def words(parts: Dict[str, Any], language: str = "te") -> List[str]:
    """The same sum in plain lines for the seller; only lines that are not zero."""
    te = language == "te"
    rupees = lambda p: f"₹{p / 100:,.2f}".replace(".00", "")  # noqa: E731
    rows = (("paid", "కస్టమర్ ఇచ్చింది", "The customer paid"), ("commission", "ASKODOX కమీషన్", "ASKODOX commission"),
            ("commission_gst", "కమీషన్ మీద GST", "GST on the commission"), ("app_gst", "ASKODOX కట్టే GST", "GST that ASKODOX pays"),
            ("tcs", "TCS (మీ GST లెక్కలో తిరిగి వస్తుంది)", "TCS (your GST credit)"),
            ("tds", "TDS (మీ ఆదాయపు పన్ను లెక్కలో తిరిగి వస్తుంది)", "TDS (your income tax credit)"),
            ("rider", "డెలివరీ మనిషికి", "To the delivery person"), ("seller", "మీ చేతికి", "Reaches your hand"))
    return [f"{a if te else b}: {rupees(parts[k])}" for k, a, b in rows if parts[k]]

