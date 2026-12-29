"""What the ITEM pages of a shop need, from its Business Kit picks (owner 2026-12-29: "a chicken shop must show kilos by
itself and ask kilos or packs; why does a clothes size chart stand in it? set every inner page by the kit; keep a ready
products list for every kit").

ONE table for all kits, never per-category code:
* ``WAYS`` -- a way of selling: its units (the first one is what a new item starts with), the ready packs, the
  quantities people buy, and which boxes of the new-item page fit (barcode, batch / expiry, serial / IMEI).
* ``assets/kit_details.txt`` -- the details each kind of item is asked for (a chicken: cut, skin; a saree: cloth,
  blouse piece), each ready answer in Telugu, Hindi and English, only for items in the units it is about.
* ``assets/kit_items.txt`` -- every sub-category -> its way + its ready items (te + en, unit). No brand, no price.
* ``CHARTS`` -- ready size charts, only for kits whose goods have sizes (``CHART_SUBS``). Usual sizes, for the owner to check.

``forms(picks)`` goes to the app inside the shop's ``kit``. A sub-category staff add in the Command Center without a row
here takes the way of its kind (``KIND_WAY``)."""
from __future__ import annotations

import re
from functools import lru_cache
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Tuple

_ASSETS = Path(__file__).resolve().parents[1] / "assets"
_FILE = _ASSETS / "kit_items.txt"
_DETAILS = _ASSETS / "kit_details.txt"
KEY = "kit."  # "kit.chicken.eggs": the catalogue of a shop with these picks (catalogue_templates.template / attributes)


def _packs(*rows: str) -> List[Dict[str, Any]]:
    """"box 12 పెట్టె" = one box holds 12 of the unit, called పెట్టె."""
    out = []
    for row in rows:
        name, factor, te = row.split("/")
        out.append({"name": name, "factor_milli": round(float(factor) * 1000), "te": te})
    return out


_KILO = _packs("250 g/0.25/పావు కేజీ", "500 g/0.5/అర కేజీ", "packet 1 kg/1/1 కేజీ ప్యాకెట్", "bag 5 kg/5/5 కేజీల సంచి", "bag 10 kg/10/10 కేజీల సంచి")
_BAGS = _packs("bag 10 kg/10/10 కేజీల సంచి", "bag 25 kg/25/25 కేజీల బస్తా", "bag 50 kg/50/50 కేజీల బస్తా", "quintal/100/క్వింటా")
_LITRE = _packs("250 ml/0.25/పావు లీటర్", "500 ml/0.5/అర లీటర్", "bottle 1 l/1/1 లీటర్ బాటిల్", "can 5 l/5/5 లీటర్ల క్యాన్", "tin 15 l/15/15 లీటర్ల టిన్")
_PIECES = _packs("pack of 3/3/3 పీసుల ప్యాక్", "pack of 6/6/6 పీసుల ప్యాక్", "dozen/12/డజన్", "box of 10/10/10 పీసుల బాక్స్", "box of 24/24/24 పీసుల బాక్స్")
_FEW = _packs("set of 2/2/2 సెట్", "set of 4/4/4 సెట్")
# The ready packs by the item's own unit, whatever the shop sells (a chicken shop's eggs are counted).
PACKS: Dict[str, List[Dict[str, Any]]] = {
    "kg": _KILO, "l": _LITRE, "pcs": _PIECES, "dozen": _packs("tray/2.5/ట్రే (30)", "box/10/10 డజన్ల బాక్స్"),
    "m": _packs("cut piece/2.5/2.5 మీటర్ల ముక్క", "piece 5 m/5/5 మీటర్ల ముక్క", "roll/50/50 మీటర్ల రోల్"),
    "pack": _packs("box of 10/10/10 ప్యాక్‌ల బాక్స్", "case of 24/24/24 ప్యాక్‌ల కేస్"),
    "plate": _packs("half plate/0.5/హాఫ్ ప్లేట్", "family pack/3/ఫ్యామిలీ ప్యాక్"),
    "box": _packs("5 boxes/5/5 బాక్సులు", "10 boxes/10/10 బాక్సులు"),
    "g": _packs("8 g/8/8 గ్రాములు", "10 g/10/10 గ్రాములు"),
}
STEPS: Dict[str, List[int]] = {  # quantities people buy, for "rate by quantity" (x1000)
    "kg": [250, 500, 1000, 5000, 10_000], "l": [250, 500, 1000, 5000], "g": [1000, 8000, 10_000], "ml": [100_000, 250_000, 500_000],
    "pcs": [2000, 3000, 6000, 12_000], "dozen": [1000, 5000, 10_000], "m": [1000, 5000, 10_000], "pack": [2000, 5000, 10_000],
    "plate": [2000, 5000, 10_000], "box": [2000, 5000, 10_000], "hour": [2000, 4000, 8000], "service": [2000, 5000, 10_000],
}

# way: (units, ask "how is it sold?" on the page, boxes that fit)
_GOODS = ("barcode",)
WAYS: Dict[str, Dict[str, Any]] = {k: {"units": u.split(), "ask": a, "boxes": list(b), "packs": p} for k, (u, a, b, p) in {
    "weigh": ("kg pack pcs", True, (), {}),
    "live": ("kg pcs", True, (), {}),
    "bags": ("kg pcs pack", True, _GOODS, {"kg": _BAGS}),
    "grocery": ("pcs kg l pack g ml dozen box", True, ("barcode", "batch"), {}),
    "liquid": ("l kg pcs pack ml", True, ("barcode", "batch"), {}),
    "packs": ("pack kg pcs", True, ("barcode", "batch"), {}),
    "tray": ("pcs dozen", True, (), {"pcs": _packs("half dozen/6/అర డజన్", "dozen/12/డజన్", "tray/30/ట్రే (30)", "box/210/పెట్టె (210)")}),
    "piece": ("pcs pack box dozen kg m", False, _GOODS, {}),
    "cake": ("kg pcs", True, (), {}),
    "dish": ("plate pcs pack kg", False, (), {}),
    "glass": ("pcs plate l", False, (), {"pcs": _packs("half/0.5/హాఫ్", "flask of 10/10/ఫ్లాస్క్ (10)")}),
    "wear": ("pcs pack m dozen", False, _GOODS, {"pcs": _packs("set of 2/2/2 సెట్", "pack of 3/3/3 ప్యాక్", "dozen/12/డజన్")}),
    "pair": ("pcs pack", False, _GOODS, {"pcs": _packs("3 pairs/3/3 జతలు", "dozen/12/డజన్ జతలు")}),
    "metre": ("m pcs dozen pack", True, _GOODS, {}),
    "device": ("pcs m service", False, ("barcode", "serial"), {"pcs": _FEW}),
    "vehicle": ("pcs service", False, ("serial",), {"pcs": []}),
    "parts": ("pcs l pack service", False, _GOODS, {"pcs": _FEW}),
    "hardware": ("pcs kg box m l pack", True, _GOODS, {}),
    "paint": ("l pcs kg", True, _GOODS, {"l": _packs("tin 1 l/1/1 లీటర్ టిన్", "tin 4 l/4/4 లీటర్ల టిన్", "bucket 10 l/10/10 లీటర్ల బకెట్", "bucket 20 l/20/20 లీటర్ల బకెట్")}),
    "box": ("box pcs", True, (), {}),
    "cement": ("pcs kg", True, (), {"pcs": _packs("50 bags/50/50 బస్తాలు", "100 bags/100/100 బస్తాలు"), "kg": _packs("quintal/100/క్వింటా", "ton/1000/టన్ను")}),
    "load": ("pcs service", False, (), {"pcs": _packs("half load/0.5/సగం లోడ్", "1000 pieces/1000/వెయ్యి")}),
    "beauty": ("pcs pack dozen", False, ("barcode", "batch"), {}),
    "medicine": ("pcs pack box", False, ("barcode", "batch"), {"pcs": _packs("strip of 10/10/షీట్ (10)", "strip of 15/15/షీట్ (15)", "box/100/బాక్స్ (100)")}),
    "agri": ("pcs kg l pack", True, ("barcode", "batch"), {"kg": _BAGS}),
    "gold": ("g pcs", True, (), {}),
    "case": ("box pcs kg pack", True, _GOODS, {}),
    "fuel": ("l kg", False, (), {"l": []}),
    "laundry": ("pcs kg", True, (), {}),
    "parcel": ("service kg", True, (), {}),
    "stitch": ("service pcs", False, (), {}),
    "repair": ("service pcs l", False, (), {}),
    "service": ("service hour pcs", False, (), {}),
    "monthly": ("service pcs", False, (), {}),
    "hour": ("hour service", False, (), {}),
    **{k: ("service hour", False, (), {}) for k in ("quote", "deal", "day", "visit", "trip", "rent", "night", "hall", "ticket")},
}.items()}
KIND_WAY = {"meat_fish": "weigh", "vegetables": "weigh", "kirana": "grocery", "supermarket": "grocery", "restaurant": "dish", "bakery": "piece",
            "clothing": "wear", "electronics": "device", "jewellery": "gold", "pharmacy": "medicine", "salon": "service", "repair": "repair",
            "wholesale": "case", "hardware": "hardware", "stationery": "piece"}

# Words for a unit on the screen: never "pcs" to somebody who reads only Telugu.
UNIT_WORDS = {
    "kg": ("కేజీ", "kilo"), "g": ("గ్రాము", "gram"), "l": ("లీటర్", "litre"), "ml": ("మి.లీ.", "ml"), "m": ("మీటర్", "metre"),
    "pcs": ("పీస్", "piece"), "dozen": ("డజన్", "dozen"), "box": ("బాక్స్", "box"), "plate": ("ప్లేట్", "plate"),
    "hour": ("గంట", "hour"), "service": ("పని", "job"), "pack": ("ప్యాక్", "pack"),
}


def _chart(key: str, te: str, en: str, unit: str, measures: str, rows: str) -> Dict[str, Any]:
    names = measures.split()
    return {"key": key, "te": te, "en": en, "unit": unit, "measures": names,
            "rows": [{"size": size, "values": dict(zip(names, map(float, nums)))}
                     for size, *nums in (row.split() for row in rows.split(";"))]}


# Usual Indian ready-made sizes (body / garment, rounded): a start for the owner to check against his own goods.
CHARTS: Dict[str, Dict[str, Any]] = {c["key"]: c for c in (
    _chart("mens_shirt", "మగవారి చొక్కాలు", "Men's shirts", "in", "chest length shoulder", "S 38 27 17;M 40 28 17.5;L 42 29 18;XL 44 30 18.5;XXL 46 31 19"),
    _chart("mens_pant", "మగవారి ప్యాంట్లు", "Men's pants", "in", "waist length", "28 28 39;30 30 40;32 32 41;34 34 41;36 36 42;38 38 42"),
    _chart("ladies_kurti", "ఆడవారి కుర్తీలు", "Ladies kurtis", "in", "bust waist hip", "S 34 28 36;M 36 30 38;L 38 32 40;XL 40 34 42;XXL 42 36 44"),
    _chart("blouse", "జాకెట్లు", "Blouses", "in", "bust waist length", "32 32 26 14;34 34 28 14.5;36 36 30 15;38 38 32 15;40 40 34 15.5"),
    _chart("kids", "పిల్లల బట్టలు", "Kids wear", "in", "chest length", "1-2Y 20 14;3-4Y 22 17;5-6Y 24 19;7-8Y 26 21;9-10Y 28 23;11-12Y 30 25"),
    _chart("uniform", "స్కూల్ యూనిఫాం", "School uniform", "in", "chest waist length", "24 24 22 17;26 26 23 19;28 28 24 21;30 30 26 23;32 32 28 25;34 34 30 26"),
    _chart("innerwear", "బనియన్లు, డ్రాయర్లు", "Vests and briefs", "cm", "chest waist", "S 85 80;M 90 85;L 95 90;XL 100 95;XXL 105 100"),
    _chart("mens_footwear", "మగవారి చెప్పులు, షూస్", "Men's footwear", "cm", "foot", "6 24.5;7 25.5;8 26.5;9 27.5;10 28.5;11 29.5"),
    _chart("ladies_footwear", "ఆడవారి చెప్పులు", "Ladies footwear", "cm", "foot", "3 22;4 23;5 24;6 25;7 25.5;8 26.5"),
    _chart("kids_footwear", "పిల్లల చెప్పులు, షూస్", "Kids footwear", "cm", "foot", "6 14.5;8 16;10 17.5;12 19;13 20;1 20.5;2 21.5"),
)}
_WEAR = ("mens_shirt", "mens_pant", "ladies_kurti", "kids")
CHART_SUBS: Dict[str, Tuple[str, ...]] = {
    "clothes": (*_WEAR, "mens_footwear", "ladies_footwear"), "readymade": _WEAR, "kids_wear": ("kids", "uniform"),
    "footwear": ("mens_footwear", "ladies_footwear", "kids_footwear"), "tailor": ("mens_shirt", "mens_pant", "uniform"),
    "ladies_tailor_maggam_work": ("blouse", "ladies_kurti"), "boutique_designer": ("blouse", "ladies_kurti"), "sarees": ("blouse",),
    "uniforms": ("uniform", "mens_shirt", "mens_pant"), "innerwear_hosiery": ("innerwear",), "dress_rental": ("mens_shirt", "ladies_kurti", "kids"),
    "sports_shop": ("mens_shirt", "mens_footwear"),
}
# Old item taken back against a new one: goods people really bring back.
EXCHANGE_SUBS = ("mobile_shop", "electronics", "computer", "small_appliances", "inverter_battery_solar", "furniture", "mattresses", "bike_car_showroom",
                 "used_vehicles", "tyres", "gold_jewellery", "silver", "watches", "kitchenware_steel_utensils", "motors_pumps")
_REUSED = re.compile(r"^\+(\w+)$")


def slug(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", name.casefold()).strip("_")


@lru_cache(maxsize=1)
def _table() -> Dict[str, Dict[str, Any]]:
    out: Dict[str, Dict[str, Any]] = {}
    for line in _FILE.read_text("utf-8").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        head, _, rest = line.partition(":")
        key, way = head.split()
        row: Dict[str, Any] = {"way": way, "items": [], "templates": [], "same": []}
        for part in (p.strip() for p in rest.split(";")):
            if part.startswith("+"):
                row["templates"].append(part[1:])
            elif part.startswith("="):
                row["same"].append(part[1:])
            elif part:
                en, te, *unit = (x.strip() for x in part.split("|"))
                row["items"].append({"en": en, "te": te, "unit": unit[0] if unit else WAYS[way]["units"][0]})
        out[key] = row
    for row in out.values():
        for other in row["same"]:
            row["items"] += out[other]["items"]
    return out


def _row(pick: Dict[str, Any]) -> Dict[str, Any]:
    found = _table().get(str(pick.get("key") or ""))
    if found:
        return found
    flows = pick.get("flows") or ["1"]
    way = KIND_WAY.get(str(pick.get("kind") or "")) or ("piece" if "1" in flows else "service")
    return {"way": way, "items": [], "templates": [], "same": []}


def forms(picks: Iterable[Dict[str, Any]]) -> Dict[str, Any]:
    """What the shop's item pages show. The MAIN pick (first) gives the first unit and whether to ask; the rest add."""
    picks = list(picks)
    rows = [(p, WAYS[_row(p)["way"]]) for p in picks]
    if not rows:  # no kind of business chosen yet: nothing is hidden, nothing is guessed
        return {"units": [], "ask": False, "exchange": True, "goods": True, "boxes": ["barcode", "batch", "serial"], "packs": PACKS, "steps": STEPS, "charts": [],
                "example": {}, "unit_words": _words()}
    units: List[str] = []
    boxes: set = set()
    packs = dict(PACKS)
    for n, (_, way) in enumerate(rows):
        units += [u for u in way["units"] if u not in units]
        boxes.update(way["boxes"])
        for unit, ready in way["packs"].items():
            if n == 0 or unit not in rows[0][1]["packs"]:
                packs[unit] = ready
    for p in picks:  # an oil shop's ready list also holds ghee by the kilo
        units += [u for u in dict.fromkeys(i["unit"] for i in _row(p)["items"]) if u not in units]
    charts: List[str] = []
    for p in picks:
        charts += [c for c in CHART_SUBS.get(p.get("key") or "", ()) if c not in charts]
    first = next((i for p in picks for i in _row(p)["items"]), None) or _borrowed(picks)
    return {"units": units, "ask": rows[0][1]["ask"], "exchange": any(p.get("key") in EXCHANGE_SUBS for p in picks),
            "goods": any(w["units"][0] not in ("service", "hour") or _row(p)["way"] == "repair" for p, w in rows), "boxes": sorted(boxes), "packs": {u: packs.get(u, []) for u in units},
            "steps": {u: STEPS.get(u, []) for u in units}, "charts": [CHARTS[c] for c in charts],
            "example": {"te": first["te"], "en": first["en"]} if first else {}, "unit_words": _words()}


def _borrowed(picks: List[Dict[str, Any]]) -> Optional[Dict[str, str]]:
    from app.services import catalogue_templates

    for p in picks:
        for key in templates(p):
            for cat in (catalogue_templates.template(key) or {}).get("categories") or []:
                for i in cat["items"]:
                    return {"te": i["name"]["te"], "en": i["name"]["en"]}
    return None


def _words() -> Dict[str, Dict[str, str]]:
    return {k: {"te": te, "en": en} for k, (te, en) in UNIT_WORDS.items()}


def starters(pick: Dict[str, Any]) -> List[Dict[str, Any]]:
    """The ready items of one kind of business: [{key, name{en, te}, unit}]; [] = none written (its catalogue stands in)."""
    key = str(pick.get("key") or "")
    return [{"key": f"kit.{key}.{slug(i['en'])}", "name": {"en": i["en"], "te": i["te"], "hi": i["en"]}, "unit": i["unit"], "sizes": []}
            for i in _row(pick)["items"]]


def templates(pick: Dict[str, Any]) -> List[str]:
    return list(_row(pick)["templates"])


def starter(item_key: str) -> Optional[Dict[str, Any]]:
    parts = str(item_key or "").split(".")
    if len(parts) != 3 or parts[0] != "kit":
        return None
    return next((i for i in starters({"key": parts[1]}) if i["key"] == item_key), None)


def default_unit(picks: Iterable[Dict[str, Any]], name: str = "", name_te: str = "", packed: bool = False) -> str:
    """The unit a NEW item starts with when nobody said one: a packet with a barcode / brand is a piece; the same thing
    in the ready list has its own unit (eggs in a chicken shop); else the first unit of the shop's main way of selling."""
    picks = list(picks)
    if packed or not picks:
        return "pcs"
    said = {slug(name), re.sub(r"\s+", " ", str(name_te or name)).strip()} - {""}
    for p in picks:
        for i in _row(p)["items"]:
            if slug(i["en"]) in said or i["te"] in said:
                return i["unit"]
    return WAYS[_row(picks[0])["way"]]["units"][0]


# ---------------------------------------------------------------- the details of an item
def _detail(line: str) -> Dict[str, Any]:
    ident, en, te, hi, kind, options, flags = (x.strip() for x in line.split("|"))
    spec: Dict[str, Any] = {"key": ident.split("@")[0], "label": {"en": en, "te": te, "hi": hi},
                            "kind": "choice" if kind == "multi" else kind, "options": [], "required": False,
                            "group": "Details", "multi": kind == "multi", "filterable": kind != "text"}
    words = [[w.strip() for w in o.split("/")] for o in options.split(",") if o.strip()]
    spec["options"] = [w[0] for w in words]
    said = {w[0]: {"te": w[1], "hi": w[2]} for w in words if len(w) == 3}
    if said:
        spec["option_words"] = said
    for flag in (f.strip() for f in flags.split(",") if f.strip()):
        name, _, value = flag.partition("=")
        if name == "required":
            spec["required"] = True
        elif name == "many":
            spec["multi"] = True
        elif name == "only":
            spec["units"] = value.split("+")
        elif name in ("min", "max"):
            spec[name] = float(value)
        else:
            spec[name] = value
    return spec


@lru_cache(maxsize=1)
def _detail_table() -> Tuple[Dict[str, Dict[str, Any]], Dict[str, List[str]], Dict[str, List[str]]]:
    specs: Dict[str, Dict[str, Any]] = {}
    subs: Dict[str, List[str]] = {}
    ways: Dict[str, List[str]] = {}
    for line in _DETAILS.read_text("utf-8").splitlines():
        word, _, rest = line.partition(" ")
        if word == "DETAIL":
            specs[rest.split("|")[0].strip()] = _detail(rest)
        elif word in ("SET", "WAY"):
            names, _, ids = rest.partition("=")
            for name in names.split():
                (subs if word == "SET" else ways)[name] = ids.split()
    return specs, subs, ways


def details(sub_keys: Iterable[str]) -> List[Dict[str, Any]]:
    """What is asked about an item of a shop with these picks, in order. The same question of two picks (cut of chicken,
    cut of fish) is asked once with both sets of answers."""
    from app.services import business_kit

    specs, subs, ways = _detail_table()
    out: Dict[str, Dict[str, Any]] = {}
    for key in sub_keys:
        pick = business_kit.sub(key) or {"key": key}
        for ident in subs.get(key) or ways.get(_row(pick)["way"]) or []:
            spec = specs[ident]
            have = out.get(spec["key"])
            if have is None:
                out[spec["key"]] = {**spec, "options": list(spec["options"])}
                continue
            have["options"] += [o for o in spec["options"] if o not in have["options"]]
            have["option_words"] = {**(spec.get("option_words") or {}), **(have.get("option_words") or {})}
            if have.get("units") and spec.get("units"):
                have["units"] = list(dict.fromkeys([*have["units"], *spec["units"]]))
            else:
                have.pop("units", None)
    # How it reaches the customer is asked last, whatever the picks.
    return [v for k, v in out.items() if k != "delivery"] + [v for k, v in out.items() if k == "delivery"]


def facts(kept: Dict[str, Any]) -> List[Dict[str, Any]]:
    """The kept details of an item as a buyer reads them: [{label: {en, te, hi}, value: {en, te, hi}}]. A detail of an
    older list (not in ours) keeps its own words."""
    specs: Dict[str, List[Dict[str, Any]]] = {}
    for spec in _detail_table()[0].values():
        specs.setdefault(spec["key"], []).append(spec)
    out = []
    for key, value in (kept or {}).items():
        values = [str(v).strip() for v in (value if isinstance(value, list) else [value]) if str(v if v is not None else "").strip()]
        if not values:
            continue
        found = specs.get(key) or []
        # One question can have several lists of answers (cut of chicken, cut of fish): the one that knows this answer.
        spec = next((s for s in found if values[0] in s["options"]), found[0] if found else {})
        words = {o: w for s in found for o, w in (s.get("option_words") or {}).items()}
        plain = str(key).replace("_", " ")
        unit = f" {spec['unit']}" if spec.get("unit") else ""
        out.append({"label": spec.get("label") or {"en": plain.capitalize(), "te": plain, "hi": plain},
                    "value": {lang: ", ".join((words.get(v) or {}).get(lang) or v for v in values) + unit for lang in ("en", "te", "hi")}})
    return out


def asked_for(spec: Dict[str, Any], unit: str) -> bool:
    """Is this detail about an item sold in this unit? (the cut of a kilo of chicken, never of an egg)"""
    return not spec.get("units") or not unit or unit in spec["units"]


def catalogue_key(sub_keys: Iterable[str]) -> str:
    return KEY + ".".join(sub_keys)


def picks_of(catalogue_key_: str) -> List[str]:
    key = str(catalogue_key_ or "")
    return [k for k in key[len(KEY):].split(".") if k] if key.startswith(KEY) else []


def template(catalogue_key_: str) -> Optional[Dict[str, Any]]:
    """The shop's own ready list + details, in the shape of a catalogue template."""
    from app.services import business_kit, catalogue_templates

    picks = [p for p in (business_kit.sub(k) for k in picks_of(catalogue_key_)) if p]
    if not picks:
        return None
    categories: List[Dict[str, Any]] = []
    for p in picks:
        name = {"en": p["en"], "te": p["te"], "hi": p["en"]}
        items = starters(p)
        if items:
            categories.append({"key": f"kit_{p['key']}", "name": name, "items": items})
        for other in templates(p) or ([p["catalogue"]] if not items and p.get("catalogue") else []):
            for cat in (catalogue_templates.template(other) or {}).get("categories") or []:
                if cat["key"] not in {c["key"] for c in categories}:
                    categories.append(cat)
    return {"key": catalogue_key(p["key"] for p in picks), "category_tag": picks[0].get("catalogue") or picks[0]["key"], "categories": categories,
            "name": {"en": picks[0]["en"], "te": picks[0]["te"], "hi": picks[0]["en"]}, "items": sum(len(c["items"]) for c in categories),
            "attributes": details(p["key"] for p in picks)}
