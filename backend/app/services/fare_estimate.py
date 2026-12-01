"""Ride / parcel fare ESTIMATE in the chat (owner 2026-12-01: "write 'estimate'; base it on the rates and the way the
apps already running price their rides").

The model every app and state uses (checked 2026-12-01):
* a MINIMUM fare that covers the first few km, then a rate per km, waiting free for a few minutes then per minute;
* peak price up to 2x the base fare and never under half of it off-peak (Motor Vehicle Aggregator Guidelines 2025);
* typical base rates: bike taxi ~₹15 for 1.5 km + ~₹10/km (Maharashtra 2025), Rapido-style bike ~₹35 for 2 km +
  ₹15/km; auto ₹36 for 2 km + ₹18/km (Bengaluru RTA 2025); small cab ₹100 for 4 km + ₹24/km, bigger cab ₹115 + ₹28/km
  (Karnataka); goods: 3-wheeler base ~₹180-250, Tata Ace ~₹220-300 + ₹14-18/km (Porter / truck apps).

ASKODOX shows FOUR numbers per vehicle, never a booking: సరైన ధర (base rates), రద్దీ సమయం (1.3x), పీక్ (2x, the legal
cap) and the కనీస ధర (the vehicle's minimum). Every number is labelled an estimate; the real price is in the app that
books it. Rates differ by state, so staff can change them without code (setting ``fare.rates`` JSON, merged over these).
"""
from __future__ import annotations

import json
import math
import re
from typing import Any, Dict, List, Optional, Tuple

RATES_CHECKED = "2026-12-01"
MEDIUM_X = 1.3
PEAK_X = 2.0

# key: label te, label en, kind, minimum ₹, km in the minimum, ₹ per km after it, free wait min, ₹ per wait min
VEHICLES: Dict[str, Dict[str, Any]] = {
    "bike": {"te": "బైక్", "en": "Bike", "kind": "ride", "min": 30, "min_km": 2, "per_km": 12, "wait_free": 3,
             "per_min": 1},
    "auto": {"te": "ఆటో", "en": "Auto", "kind": "ride", "min": 36, "min_km": 2, "per_km": 18, "wait_free": 5,
             "per_min": 1.5},
    "cab": {"te": "క్యాబ్", "en": "Cab", "kind": "ride", "min": 100, "min_km": 4, "per_km": 24, "wait_free": 5,
            "per_min": 2},
    "cab_xl": {"te": "పెద్ద క్యాబ్ (SUV)", "en": "SUV / XL", "kind": "ride", "min": 115, "min_km": 4, "per_km": 28,
               "wait_free": 5, "per_min": 2},
    "parcel_bike": {"te": "పార్సెల్ బైక్", "en": "Parcel bike", "kind": "goods", "min": 40, "min_km": 2, "per_km": 12,
                    "wait_free": 10, "per_min": 1},
    "goods_3w": {"te": "గూడ్స్ ఆటో (3 చక్రాలు)", "en": "Goods auto (3-wheeler)", "kind": "goods", "min": 200,
                 "min_km": 2, "per_km": 16, "wait_free": 25, "per_min": 2},
    "tata_ace": {"te": "టాటా ఏస్ / చిన్న ట్రక్", "en": "Tata Ace / mini truck", "kind": "goods", "min": 250,
                 "min_km": 2, "per_km": 18, "wait_free": 25, "per_min": 2.5},
}

_WORDS = {
    "bike": r"bike|బైక్|బండి|rapido|రాపిడో|బైకు",
    "auto": r"(?<!goods )auto|ఆటో|ఆటొ|रिक्शा|ऑटो",
    "cab": r"cab|car|taxi|క్యాబ్|కారు|టాక్సీ|ola|uber|ఓలా|ఉబర్|कैब|टैक्सी",
    "cab_xl": r"suv|xl|innova|ertiga|ఇన్నోవా|7 seater|ఏడు సీట్ల",
    "parcel_bike": r"parcel|పార్సెల్|courier|కొరియర్|పంపాలి",
    "goods_3w": r"goods auto|గూడ్స్|3 wheeler|three wheeler|tempo|టెంపో|సామాను",
    "tata_ace": r"tata ace|ace|chota hathi|mini truck|ట్రక్|లారీ|షిఫ్టింగ్|shifting",
}
_PRICE_WORDS = r"ఎంత|ఖర్చు|రేటు|ధర|ఛార్జ్|fare|price|cost|charge|how much|kitna|कितना|किराया|kiraya|entha"
_FROM_TO = [
    re.compile(r"from\s+(?P<a>[^,.?]{2,40}?)\s+to\s+(?P<b>[^,.?]{2,40}?)(?:\s+(?:by|in|on)\b|[,.?]|$)", re.IGNORECASE),
    re.compile(r"(?P<a>[^\d,.?]{2,40}?)\s+(?:నుంచి|నుండి|నుంచీ|nunchi|nundi|from|से|se)\s+(?P<b>[^,.?]{2,40}?)\s+"
               r"(?:కి|కు|వరకు|ki|ku|to|tak|तक|varaku)\b", re.IGNORECASE),
    re.compile(r"(?P<a>[A-Za-z][A-Za-z .]{1,30}?)\s+to\s+(?P<b>[A-Za-z][A-Za-z .]{1,30}?)(?:\s+(?:auto|cab|bike|taxi|"
               r"car|fare|price|parcel)\b|[,.?]|$)", re.IGNORECASE),
]
_KM = re.compile(r"(\d+(?:\.\d+)?)\s*(?:km|కి\.?\s*మీ|కిలోమీటర్లు|కిలోమీటర్|kilometer|kilometres?|किमी)", re.IGNORECASE)


def rates(overrides: Optional[str] = None) -> Dict[str, Dict[str, Any]]:
    out = {k: dict(v) for k, v in VEHICLES.items()}
    try:
        for key, row in (json.loads(overrides) if overrides else {}).items():
            if key in out and isinstance(row, dict):
                out[key].update({k: v for k, v in row.items() if k in ("min", "min_km", "per_km", "wait_free",
                                                                         "per_min") and isinstance(v, (int, float))})
    except Exception:
        pass
    return out


def vehicles_named(text: str) -> List[str]:
    low = str(text or "").lower()
    found = [k for k, w in _WORDS.items() if re.search(w, low)]
    if "goods_3w" in found and "auto" in found:
        found.remove("auto")
    if "cab_xl" in found and "cab" in found:
        found.remove("cab")
    return found


def looks_like_fare_ask(text: str) -> bool:
    """A price question about going somewhere: a vehicle word or 'from .. to ..' AND a price word."""
    raw = str(text or "")
    if not re.search(_PRICE_WORDS, raw, re.IGNORECASE) or len(raw) > 300:
        return False
    return bool(vehicles_named(raw)) and (bool(places(raw)[0]) or bool(_KM.search(raw)))


def places(text: str) -> Tuple[str, str]:
    raw = str(text or "")
    for pattern in _FROM_TO:
        m = pattern.search(raw)
        if m:
            a, b = m.group("a").strip(" ,"), m.group("b").strip(" ,")
            a = re.sub(rf"^(?:{'|'.join(_WORDS.values())})\s+", "", a, flags=re.IGNORECASE).strip()
            if a and b and a.lower() != b.lower():
                return a[-40:], b[:40]
    return "", ""


def _round5(rupees: float) -> int:
    return int(5 * math.ceil(rupees / 5.0))


def price(vehicle: Dict[str, Any], km: float, minutes: Optional[float] = None) -> Dict[str, int]:
    km = max(0.0, float(km))
    base = vehicle["min"] + max(0.0, km - vehicle["min_km"]) * vehicle["per_km"]
    # Waiting in traffic: anything over a normal pace (~2.5 min a km) beyond the free minutes.
    if minutes:
        slow = max(0.0, float(minutes) - km * 2.5 - vehicle["wait_free"])
        base += slow * vehicle["per_min"] * 0.5
    return {"fair": _round5(base), "medium": _round5(base * MEDIUM_X), "high": _round5(base * PEAK_X),
            "minimum": _round5(max(vehicle["min"], base * 0.5))}


def estimate(text: str, km: Optional[float], minutes: Optional[float], te: bool = True,
             overrides: Optional[str] = None, a: str = "", b: str = "") -> Dict[str, Any]:
    """The chat answer + card. km None -> ONE question for the distance (nothing guessed)."""
    table = rates(overrides)
    named = vehicles_named(text)
    goods = any(table[k]["kind"] == "goods" for k in named)
    keys = named or (["parcel_bike", "goods_3w", "tata_ace"] if goods else ["bike", "auto", "cab"])
    if km is None:
        q = ("ఎన్ని కిలోమీటర్లు ఉంటుంది? (ఉదా: 12 km) — లేదా ఎక్కడి నుంచి ఎక్కడికో చెప్పండి." if te
             else "How many km is it? (e.g. 12 km) — or tell me from where to where.")
        return {"reply": q, "card": None, "pending": True}
    rows = []
    for key in (keys + [k for k in ("bike", "auto", "cab") if k not in keys and not goods])[:4]:
        v = table[key]
        rows.append({"vehicle": key, "label": v["te"] if te else v["en"], **price(v, km, minutes)})
    first = rows[0]
    where = f"{a} → {b}, " if a and b else ""
    reply = (f"{where}సుమారు {km:g} km. {first['label']}: అంచనా ₹{first['fair']} (రద్దీలో ₹{first['medium']}, పీక్‌లో "
             f"₹{first['high']} వరకు; కనీసం ₹{first['minimum']}). ఇవి అంచనాలు మాత్రమే — అసలు ధర వచ్చేవాళ్ళు "
             f"చెబుతారు. 'ఇప్పుడే వెతుకు' నొక్కితే ASKODOX లో దగ్గర్లో వెతుకుతాం; ఎవరూ లేకపోతే ఆ మాటే చెబుతాం." if te
             else f"{where}about {km:g} km. {first['label']}: estimate ₹{first['fair']} (₹{first['medium']} when busy, up "
                  f"to ₹{first['high']} at peak; minimum ₹{first['minimum']}). Estimates only — the person who comes "
                  f"quotes the real rate. Tap 'Find one now' and ASKODOX looks nearby; if nobody is free we say so.")
    card = {"kind": "fare", "from": a, "to": b, "km": round(km, 1), "minutes": minutes, "rows": rows,
            "estimate": True, "checked": RATES_CHECKED}
    return {"reply": reply, "card": card, "pending": False}


def km_said(text: str) -> Optional[float]:
    m = _KM.search(str(text or ""))
    return float(m.group(1)) if m else None


# ---- BID MODEL (owner 2026-12-01): the driver / delivery person sees ASKODOX's 3 suggested prices and quotes his own
# rate; the MINIMUM is enforced and the 2x peak (the aggregator guidelines' cap) is the most he may ask.
KIND_VEHICLE = {
    "ride_bike": "bike", "ride_auto": "auto", "ride_taxi": "cab", "ride_outstation": "cab", "ride_airport": "cab",
    "driver_only": "cab", "parcel": "parcel_bike", "food": "parcel_bike", "grocery": "parcel_bike",
    "medical": "parcel_bike", "product": "parcel_bike", "documents": "parcel_bike", "local_delivery": "parcel_bike",
    "pickup_drop": "parcel_bike", "other": "parcel_bike", "goods_tempo": "goods_3w", "goods_mini_truck": "tata_ace",
    "goods_lorry": "tata_ace", "packers_movers": "tata_ace", "courier_intercity": "tata_ace", "cold_chain": "tata_ace",
}
VEHICLE_KIND = {"bike": "ride_bike", "auto": "ride_auto", "cab": "ride_taxi", "cab_xl": "ride_taxi",
                "parcel_bike": "parcel", "goods_3w": "goods_tempo", "tata_ace": "goods_mini_truck"}


def suggest(kind: str, km: Optional[float], minutes: Optional[float] = None, *, vehicle: str = "",
            overrides: Optional[str] = None) -> Optional[Dict[str, Any]]:
    """The 3 prices a partner sees (fair / medium / high) + the minimum. None = no rate for this kind (a home-service
    visit, a distance not known): the partner quotes freely and there is no minimum."""
    key = vehicle if vehicle in VEHICLES else KIND_VEHICLE.get(kind, "")
    if not key or km is None:
        return None
    row = price(rates(overrides)[key], float(km), minutes)
    return {"vehicle": key, **row, "max": row["high"], "estimate": True, "checked": RATES_CHECKED}


def check_quote(amount: float, prices: Optional[Dict[str, Any]]) -> Optional[str]:
    """None = the quote is allowed; else the reason code (below_minimum / above_peak / bad_amount)."""
    try:
        value = float(amount)
    except (TypeError, ValueError):
        return "bad_amount"
    if value <= 0 or value > 1_000_000:
        return "bad_amount"
    if prices:
        if value < float(prices["minimum"]):
            return "below_minimum"
        if value > float(prices["max"]):
            return "above_peak"
    return None
