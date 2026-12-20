"""ONDC retail domains as DATA (design section 8.10). A new domain = one row. ``pick`` reads the brain's own category
(``category_detected`` / ``subcategory_detected`` / the routing domain) first; the subject words are only a fallback.
Nothing matched = the widest domains, never a refusal."""
from __future__ import annotations

import re
from typing import Any, Dict, List

# code, English name, Telugu name, hints (category words the brain uses + common item words, en / te)
DOMAINS: tuple[Dict[str, Any], ...] = (
    {"code": "ONDC:RET10", "en": "Grocery", "te": "కిరాణా",
     "hints": ("grocery", "groceries", "kirana", "atta", "rice", "dal", "oil", "sugar", "salt", "spices", "masala",
               "biscuit", "snacks", "chips", "soap", "detergent", "tea", "coffee", "ghee", "flour", "pulses",
               "కిరాణా", "బియ్యం", "పప్పు", "నూనె", "చక్కెర", "పిండి", "సబ్బు")},
    {"code": "ONDC:RET11", "en": "Food & beverage", "te": "హోటల్ / ఆహారం",
     "hints": ("food", "restaurant", "meal", "meals", "pizza", "burger", "biryani", "cake", "bakery", "juice",
               "tiffin", "sweets", "హోటల్", "భోజనం", "బిర్యానీ", "స్వీట్స్")},
    {"code": "ONDC:RET12", "en": "Fashion", "te": "బట్టలు / ఫ్యాషన్",
     "hints": ("fashion", "clothing", "clothes", "apparel", "saree", "shirt", "kurta", "jeans", "dress", "shoes",
               "footwear", "chappal", "bag", "watch", "చీర", "బట్టలు", "చొక్కా", "చెప్పులు")},
    {"code": "ONDC:RET13", "en": "Beauty & personal care", "te": "అందం / వ్యక్తిగత సంరక్షణ",
     "hints": ("beauty", "cosmetics", "personal care", "shampoo", "cream", "lotion", "perfume", "lipstick",
               "hair oil", "face wash", "షాంపూ", "క్రీమ్")},
    {"code": "ONDC:RET14", "en": "Electronics", "te": "ఎలక్ట్రానిక్స్",
     "hints": ("electronics", "mobile", "phone", "smartphone", "laptop", "earphones", "headphones", "charger",
               "cable", "power bank", "speaker", "tv", "camera", "smartwatch", "mouse", "keyboard", "మొబైల్",
               "ఫోన్", "చార్జర్")},
    {"code": "ONDC:RET15", "en": "Appliances", "te": "గృహోపకరణాలు",
     "hints": ("appliance", "appliances", "fridge", "refrigerator", "washing machine", "mixer", "grinder", "iron",
               "fan", "cooler", "ac", "air conditioner", "microwave", "geyser", "మిక్సీ", "ఫ్యాన్")},
    {"code": "ONDC:RET16", "en": "Home & kitchen", "te": "ఇల్లు / వంటగది",
     "hints": ("home", "kitchen", "cookware", "pressure cooker", "utensils", "plates", "bedsheet", "curtain",
               "furniture", "decor", "bucket", "bottle", "storage", "కుక్కర్", "పాత్రలు", "దుప్పటి")},
    {"code": "ONDC:RET17", "en": "Toys & games", "te": "బొమ్మలు / ఆటలు",
     "hints": ("toy", "toys", "games", "puzzle", "doll", "board game", "బొమ్మలు")},
    {"code": "ONDC:RET18", "en": "Agriculture", "te": "వ్యవసాయం",
     "hints": ("agriculture", "seeds", "fertilizer", "fertiliser", "pesticide", "farm", "sprayer", "విత్తనాలు",
               "ఎరువు", "పురుగుమందు")},
    {"code": "ONDC:RET19", "en": "Health & wellness", "te": "ఆరోగ్యం",
     "hints": ("health", "wellness", "pharmacy", "medical", "vitamin", "supplement", "protein", "sanitizer",
               "mask", "thermometer", "bp machine", "మందులు", "ఆరోగ్యం")},
    {"code": "ONDC:RET1A", "en": "Auto parts", "te": "వాహన విడిభాగాలు",
     "hints": ("auto parts", "spare parts", "bike parts", "car parts", "helmet", "tyre", "engine oil", "battery",
               "హెల్మెట్", "టైర్")},
    {"code": "ONDC:RET1B", "en": "Hardware & industrial", "te": "హార్డ్‌వేర్",
     "hints": ("hardware", "tools", "drill", "hammer", "screw", "pipe", "wire", "switch", "bulb", "paint",
               "electrical", "plumbing", "సుత్తి", "పైపు", "వైర్")},
    {"code": "ONDC:RET1C", "en": "Building supplies", "te": "నిర్మాణ సామగ్రి",
     "hints": ("building", "construction", "cement", "tiles", "bricks", "sand", "steel rod", "sanitaryware",
               "సిమెంట్", "ఇటుకలు")},
    {"code": "ONDC:RET1D", "en": "Chemicals", "te": "రసాయనాలు",
     "hints": ("chemical", "chemicals", "solvent", "acid", "lab")},
)
WIDE = ("ONDC:RET10", "ONDC:RET16", "ONDC:RET14")
BY_CODE = {row["code"]: row for row in DOMAINS}
MAX_DOMAINS = 3


def _norm(text: Any) -> str:
    return " " + re.sub(r"\s+", " ", re.sub(r"[^\w\s&]", " ", str(text or "").lower())).strip() + " "


def _score(text: str, row: Dict[str, Any]) -> int:
    return sum(len(h) for h in row["hints"] if f" {h} " in text)


def pick(demand: Dict[str, Any], *, strict: bool = False) -> List[str]:
    """Up to three domain codes for a product need, most likely first. ``strict``: nothing matched = [] (no wide
    fallback) -- used where a wrong guess would message the wrong shops (nothing_found.py)."""
    constraints = demand.get("constraints") or {}
    brain = _norm(" ".join(str(constraints.get(k) or "") for k in ("category_detected", "subcategory_detected",
                                                                     "category")))
    subject = _norm(" ".join(str(demand.get(k) or "") for k in ("subject", "raw_text")))
    picked: List[str] = []
    for text in (brain, subject):
        if text.strip():
            scored = sorted(((s, row["code"]) for row in DOMAINS if (s := _score(text, row)) > 0), reverse=True)
            for _, code in scored:
                if code not in picked:
                    picked.append(code)
        if picked:
            break
    if strict:
        return picked[:MAX_DOMAINS]
    return (picked or list(WIDE))[:MAX_DOMAINS]


def name(code: str, lang: str = "te") -> str:
    row = BY_CODE.get(code) or {}
    return str(row.get(lang) or row.get("en") or code)
