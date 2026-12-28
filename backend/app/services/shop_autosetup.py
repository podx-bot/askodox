"""Shop auto-setup (owner 2026-12-04): "99% of our users will not know what to type or do, however well we explain.
They give the shop name -- we do everything else and only take yes / no" (skill askodox-auto-fill-yes-no).

From the shop's name (or a photo of its name board) and where the phone is, ASKODOX fills the whole shop setup:
Business Kit main pick (category + sub-category -> the POS kind, pages and ready catalogue), two other likely picks as
chips, a description, opening hours, the State and the map pin. The person sees ONE preview and says yes or changes a
line by voice. Nothing is created until yes.

Rules:
* the guess is DATA-driven: the Business Kit's own sub-category names (Command Center edits included) + a short list of
  everyday words for each kind ("tiffins" -> hotel / tiffin), never per-category code;
* every filled value is labelled a guess where it is one (``guessed``) so the app can show chips instead of a fact;
* no AI for the guess (instant and free); the board photo is read by one small vision call, and only its name is kept.
"""
from __future__ import annotations

import re
from typing import Any, Dict, List, Optional, Tuple

from app.services import business_kit

# Everyday words people put in a shop's name -> Business Kit sub-category keys (first = most likely). Data only.
NAME_WORDS: Dict[str, Tuple[str, ...]] = {
    "chicken": ("chicken",), "kodi": ("chicken",), "కోడి": ("chicken",), "చికెన్": ("chicken",),
    "mutton": ("mutton",), "మటన్": ("mutton",), "meat": ("chicken", "mutton"), "fish": ("fish",), "చేపల": ("fish",),
    "hotel": ("meals", "tiffin"), "హోటల్": ("meals", "tiffin"), "tiffin": ("tiffin",), "tiffins": ("tiffin",),
    "టిఫిన్": ("tiffin",), "టిఫిన్స్": ("tiffin",), "mess": ("meals",), "bhavan": ("meals", "tiffin"), "restaurant": ("meals",),
    "biryani": ("biryani", "meals"), "బిర్యానీ": ("biryani",), "dhaba": ("meals",), "cafe": ("tea_stall", "fast_food"),
    "tea": ("tea_stall",), "coffee": ("tea_stall",), "juice": ("juice",), "fast": ("fast_food",), "food": ("meals",),
    "bakery": ("bakery",), "బేకరీ": ("bakery",), "sweets": ("sweets",), "స్వీట్స్": ("sweets",), "cake": ("cakes", "bakery"),
    "kirana": ("kirana",), "కిరాణా": ("kirana",), "general": ("kirana",), "stores": ("kirana",), "store": ("kirana",),
    "mart": ("supermarket", "kirana"), "supermarket": ("supermarket",), "provisions": ("kirana",), "traders": ("grocery_wholesale",),
    "medical": ("medical_shop",), "medicals": ("medical_shop",), "pharmacy": ("medical_shop",), "మెడికల్": ("medical_shop",), "chemist": ("medical_shop",),
    "clinic": ("clinic",), "hospital": ("hospital", "clinic"), "dental": ("dental_clinic",), "lab": ("lab",),
    "vegetables": ("vegetables",), "కూరగాయల": ("vegetables",), "fruits": ("fruits",), "fruit": ("fruits",),
    "textiles": ("clothes", "readymade"), "fashion": ("clothes", "readymade"), "garments": ("clothes", "readymade"), "dresses": ("clothes", "readymade"), "saree": ("sarees",),
    "sarees": ("sarees",), "tailor": ("tailor",), "tailors": ("tailor",), "boutique": ("tailor", "boutique_designer"),
    "footwear": ("footwear",), "shoes": ("footwear",),
    "mobile": ("mobile_shop", "mobile_repair"), "mobiles": ("mobile_shop", "mobile_repair"), "electronics": ("electronics",), "computers": ("computer",),
    "xerox": ("printing_xerox",), "printing": ("printing_xerox",), "printers": ("printing_xerox",), "studio": ("photography",), "photo": ("photography",),
    "salon": ("salon",), "saloon": ("salon",), "beauty": ("beauty_parlour",), "parlour": ("beauty_parlour",), "spa": ("salon",),
    "hardware": ("hardware",), "paints": ("hardware",), "electricals": ("electrical",), "electrical": ("electrical",),
    "plumbing": ("plumbing_items",), "steel": ("hardware",), "cement": ("cement_steel",),
    "jewellers": ("gold_jewellery",), "jewellery": ("gold_jewellery",), "gold": ("gold_jewellery",), "furniture": ("furniture",),
    "motors": ("bike_repair", "spare_parts"), "garage": ("bike_repair", "spare_parts"), "auto": ("car_repair",), "service": ("appliance_repair",),
    "repair": ("appliance_repair",), "works": ("appliance_repair",),
    "school": ("school",), "tuition": ("tuition",), "coaching": ("coaching",), "academy": ("coaching",), "college": ("coaching",),
    "gym": ("gym",), "fitness": ("gym",), "yoga": ("yoga_zumba",),
    "lodge": ("hotel_lodge",), "residency": ("hotel_lodge",), "travels": ("travels",), "tours": ("travels",),
    "stationery": ("stationery",), "books": ("stationery",), "gifts": ("gift_shop_toys",), "toys": ("gift_shop_toys",),
    "flowers": ("flowers",), "pet": ("pet_shop_pet_food",), "optical": ("optical",), "opticals": ("optical",),
    "travels": ("travels",), "xerox": ("printing_xerox",), "milk": ("milk",), "dairy": ("milk",), "water": ("water_cans",),
}

# Opening hours by POS kind (a guess the person confirms; "Change" takes their own words).
HOURS: Dict[str, str] = {
    "restaurant": "7:00 AM - 10:30 PM", "meat_fish": "6:00 AM - 1:00 PM, 5:00 PM - 9:00 PM", "bakery": "7:00 AM - 10:00 PM",
    "kirana": "7:00 AM - 9:30 PM", "supermarket": "8:00 AM - 10:00 PM", "vegetables": "6:00 AM - 9:00 PM",
    "pharmacy": "8:00 AM - 10:30 PM", "salon": "9:00 AM - 9:00 PM", "repair": "9:30 AM - 8:30 PM",
    "clothing": "10:00 AM - 9:30 PM", "electronics": "10:00 AM - 9:00 PM", "jewellery": "10:00 AM - 8:30 PM",
    "hardware": "9:00 AM - 8:30 PM", "stationery": "8:30 AM - 9:00 PM", "wholesale": "8:00 AM - 8:00 PM",
}
DEFAULT_HOURS = "9:00 AM - 9:00 PM"

BOARD_PROMPT = (
    "This is a photo of a shop's name board in India. Return ONLY JSON: {\"name\": \"<the shop's name exactly as "
    "written, in the script it is written>\", \"words\": \"<other words on the board that say what it sells, max 12 "
    "words>\"}. If no shop name can be read, return {\"name\": \"\", \"words\": \"\"}. Never invent a name.")


def _words(text: str) -> List[str]:
    return [w for w in re.findall(r"[\wఀ-౿ऀ-ॿ]+", str(text or "").casefold()) if len(w) > 1]


def _score_subs(text: str) -> List[Tuple[float, str]]:
    """Each known sub-category with a score from the shop's words: everyday words first, then the kit's own names."""
    words = _words(text)
    subs = {s["key"]: s for c in business_kit.categories() for s in c["subs"]}
    score: Dict[str, float] = {}
    for w in words:
        for rank, key in enumerate(NAME_WORDS.get(w, ())):
            if key in subs:
                score[key] = score.get(key, 0) + (3.0 - rank * 0.5)
    for key, s in subs.items():
        names = set(_words(f"{s.get('en', '')} {s.get('te', '')} {s.get('hi', '')} {key.replace('_', ' ')}"))
        names -= {"and", "shop", "store", "stores", "the", "of", "&", "centre", "center", "point", "house", "sri", "new"}
        hit = len(names & set(words))
        if hit:
            score[key] = score.get(key, 0) + 2.0 * hit
    return sorted(((v, k) for k, v in score.items()), reverse=True)


def _state_from(place: str) -> str:
    from app.services import pos_tax

    low = str(place or "").casefold()
    for code, name in sorted(pos_tax.STATE_CODES.items(), key=lambda kv: -len(kv[1])):
        if name and name.casefold() in low:
            return code
    for word, code in (("andhra", "37"), ("telangana", "36"), ("hyderabad", "36"), ("ఆంధ్ర", "37"), ("తెలంగాణ", "36")):
        if word in low:
            return code
    return ""


def guess(name: str, *, place: str = "", words: str = "") -> Dict[str, Any]:
    """The whole setup from a name (+ the area label + other words from a board photo). Never raises."""
    clean_name = " ".join(str(name or "").split())[:80]
    ranked = _score_subs(f"{clean_name} {words}")
    picks: List[Dict[str, Any]] = []
    for _score, key in ranked[:3]:
        s = business_kit.sub(key)
        if s:
            picks.append(s)
    sure = bool(ranked) and (len(ranked) == 1 or ranked[0][0] >= ranked[1][0] + 1.0)
    main = picks[0] if picks else None
    from app.services.pos_store import TEMPLATES

    kind = main["kind"] if main and main.get("kind") in TEMPLATES else "general"
    area = " ".join(str(place or "").split())[:80]
    town = area.split(",")[0].strip() if area else ""
    sub_en = main["en"] if main else "Shop"
    sub_te = main["te"] if main else "షాప్"
    where_en = f" in {town}" if town else ""
    where_te = f"{town} లో " if town else ""
    description_en = (f"{clean_name} -- {sub_en}{where_en}. Order on ASKODOX, pay by UPI or cash, "
                      "and get updates on your phone.")[:300]
    description_te = (f"{clean_name} -- {where_te}{sub_te}. ASKODOX లో ఆర్డర్ చేయండి, UPI లేదా క్యాష్‌తో కట్టండి, "
                      "అప్‌డేట్స్ మీ ఫోన్‌కే వస్తాయి.")[:300]
    return {
        "name": clean_name,
        "category": (main or {}).get("parent", ""),
        "subcategory": (main or {}).get("key", ""),
        "subcategory_en": sub_en,
        "subcategory_te": sub_te,
        "template": kind,
        "choices": [{"key": s["key"], "parent": s.get("parent", ""), "en": s["en"], "te": s["te"]} for s in picks],
        "sure": sure,
        "description_en": description_en,
        "description_te": description_te,
        "hours": HOURS.get(kind, DEFAULT_HOURS),
        "state_code": _state_from(area),
        "place": area,
        "guessed": ["category", "description", "hours"] + ([] if _state_from(area) else ["state_code"]),
    }


def read_board(image_service: Any, photo: Tuple[bytes, str]) -> Dict[str, str]:
    """A photo of the shop's name board -> {name, words}. One small vision call; nothing is kept. Never raises."""
    data, mime = photo
    empty = {"name": "", "words": ""}
    if not data or image_service is None:
        return empty
    raw: Any = None
    try:
        if getattr(image_service, "anthropic_api_key", "") and hasattr(image_service, "_analyze_claude"):
            raw = image_service._analyze_claude(BOARD_PROMPT, data, mime)
        elif hasattr(image_service, "analyze_with_prompt"):
            raw, _calls = image_service.analyze_with_prompt([(data, mime)], BOARD_PROMPT, max_models=1)
    except Exception as error:
        print(f"ASKODOX AUTO SETUP: board read failed error={type(error).__name__}", flush=True)
        return empty
    if not isinstance(raw, dict):
        return empty
    name = " ".join(str(raw.get("name") or "").split())[:80]
    words = " ".join(str(raw.get("words") or "").split())[:120]
    print(f"ASKODOX AUTO SETUP: board read name={'yes' if name else 'no'}", flush=True)
    return {"name": name, "words": words}


def create(store: Any, follows: Any, user: str, data: Dict[str, Any]) -> Dict[str, Any]:
    """The person said yes: make the shop and save its details in one go. Returns the new shop id."""
    from app.services.pos_store import PosError

    name = " ".join(str(data.get("name") or "").split())[:80]
    state = str(data.get("state_code") or "").zfill(2) if data.get("state_code") else ""
    if not name:
        raise PosError(400, "name", "Say the shop's name.")
    sub = business_kit.sub(str(data.get("subcategory") or ""))
    from app.services.pos_store import TEMPLATES

    template = sub["kind"] if sub and sub.get("kind") in TEMPLATES else "general"
    shop = store.create_business(user, {"name": name, "state_code": state, "gstin": str(data.get("gstin") or ""),
                                        "registration_type": str(data.get("registration_type") or "unregistered"),
                                        "template": template})
    profile = {
        "category": (sub or {}).get("parent", "") or str(data.get("category") or ""),
        "subcategory": (sub or {}).get("key", ""),
        "description": str(data.get("description") or "")[:600],
        "hours": str(data.get("hours") or "")[:120],
        "address": str(data.get("address") or data.get("place") or "")[:200],
        "lat": str(data.get("lat") or "")[:12],
        "lng": str(data.get("lng") or "")[:12],
        "delivery": str(data.get("delivery") or "")[:120],
        "extra": str(data.get("extra") or "")[:600],
    }
    try:
        follows.save_profile(shop["id"], user, profile)
        if data.get("not_here"):
            follows.ask_first(shop["id"], user)
    except Exception as error:  # the shop exists; its details can be filled again from its page
        print(f"ASKODOX AUTO SETUP: profile save failed error={type(error).__name__}", flush=True)
    return {"id": shop["id"], "name": shop.get("name", name), "template": template, "profile": profile}
