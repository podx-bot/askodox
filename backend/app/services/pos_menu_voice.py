"""Spoken menu + the front-desk "receptionist" brain (pure functions, no database, no model call).

Two jobs, one vocabulary (owner 2026-11-15: "the owner says the menu by voice; the customer asks the AI like a
receptionist"):

* ``parse_menu(text)``  -- "chicken biryani 160, fry 300, today only: mutton biryani 250" (Telugu / English / mixed,
  Telugu digits too) -> items with price, unit and daily vs today-only. The owner always reviews the result before
  anything is saved; nothing here writes.
* ``assist(text, menu, ...)`` -- one customer sentence ("2 biryani", "price of fry", "for 4 people", "same as last
  time", "that's all") -> a short reply + what to add to the cart. The answer comes ONLY from the shop's own menu
  (never invented); a sentence it cannot read returns ``intent: "unknown"`` so the app can say so honestly.

Cheap on purpose: no AI credit is spent here. A model may re-word a reply later; it never decides prices or items.
"""

from __future__ import annotations

import re
from typing import Any, Dict, List, Optional, Sequence, Tuple

_TELUGU_DIGITS = {ord(c): str(i) for i, c in enumerate("౦౧౨౩౪౫౬౭౮౯")}
_WORD = re.compile(r"[A-Za-z0-9ఀ-౿]+")


def normalize(text: str) -> str:
    """Lower-case, ASCII digits, one space between words; letters of every script are kept."""
    plain = str(text or "").translate(_TELUGU_DIGITS).lower().replace("₹", " ").replace("'", "").replace("\u2019", "")
    return " ".join(_WORD.findall(plain))


def tokens(text: str) -> List[str]:
    return normalize(text).split()


def _decimal_tokens(text: str) -> str:
    return str(text or "").translate(_TELUGU_DIGITS)


# --------------------------------------------------------------------------------------------- number words
NUMBER_WORDS: Dict[str, int] = {
    "ఒకటి": 1, "ఒక": 1, "ఒక్క": 1, "ఒక్కటి": 1, "one": 1, "a": 1, "an": 1,
    "రెండు": 2, "రెండ": 2, "two": 2, "ఇద్దరు": 2, "ఇద్దరికి": 2,
    "మూడు": 3, "three": 3, "ముగ్గురు": 3, "ముగ్గురికి": 3,
    "నాలుగు": 4, "four": 4, "నలుగురు": 4, "నలుగురికి": 4,
    "ఐదు": 5, "five": 5, "ఐదుగురు": 5, "ఐదుగురికి": 5,
    "ఆరు": 6, "six": 6, "ఆరుగురు": 6, "ఆరుగురికి": 6,
    "ఏడు": 7, "seven": 7, "ఏడుగురు": 7,
    "ఎనిమిది": 8, "eight": 8, "ఎనిమిదిమంది": 8,
    "తొమ్మిది": 9, "nine": 9,
    "పది": 10, "ten": 10,
}
_UNIT_WORDS = {"plate", "plates", "ప్లేట్", "ప్లేట్లు", "ప్లేటు", "ప్లేట్ల", "pcs", "piece", "pieces", "ముక్క", "ముక్కలు",
               "kg", "కేజీ", "కిలో", "కేజీలు", "glass", "గ్లాస్", "cup", "కప్పు", "packet", "ప్యాకెట్", "full", "ఫుల్", "of", "please"}
_FILLER = {"ధర", "రేటు", "రేట్", "price", "rate", "is", "are", "ఉంది", "ఉన్నాయి", "and", "మరియు", "ఇంకా", "అలాగే", "then",
           "next", "item", "items", "ఐటమ్", "ఐటమ్స్", "menu", "మెనూ", "add", "చేయండి", "ఇవ్వండి", "కావాలి", "కావాలి", "ప్లీజ్",
           "rs", "inr", "రూ", "రూపాయలు", "రూపాయి", "rupees", "rupee"}

UNIT_OF = {"plate": "plate", "plates": "plate", "ప్లేట్": "plate", "ప్లేట్లు": "plate", "ప్లేటు": "plate",
           "kg": "kg", "కేజీ": "kg", "కిలో": "kg", "pcs": "pcs", "piece": "pcs", "pieces": "pcs", "ముక్క": "pcs",
           "dozen": "dozen", "డజన్": "dozen", "డజను": "dozen", "మూర": "moora", "moora": "moora", "కట్ట": "bunch", "bunch": "bunch",
           "జత": "pair", "pair": "pair",
           "glass": "pcs", "గ్లాస్": "pcs", "cup": "pcs", "కప్పు": "pcs", "packet": "pack", "ప్యాకెట్": "pack"}

_TODAY = r"(?:ఈ ?రోజు(?:\s+(?:మాత్రమే|స్పెషల్))?|ఈరోజు(?:\s+(?:మాత్రమే|స్పెషల్))?|today'?s?\s+(?:only|special|menu)|today\s+only|స్పెషల్|special)"
_DAILY = r"(?:ప్రతి ?రోజు|రోజూ|రోజు ?వారీ|ఎప్పుడూ|daily|always|every ?day|regular)"
_MARKER = re.compile(rf"({_TODAY}|{_DAILY})", re.IGNORECASE)
_TODAY_RE = re.compile(rf"^{_TODAY}$", re.IGNORECASE)


def _paise(raw: str) -> Optional[int]:
    try:
        value = float(raw)
    except ValueError:
        return None
    paise = int(round(value * 100))
    return paise if 0 < paise <= 10_00_00_000_00 else None


def _clean_name(raw: str) -> Tuple[str, str]:
    """(name, unit) from the words before a price: filler / unit words leave the name, the unit is remembered."""
    words = [w for w in _WORD.findall(raw.translate(_TELUGU_DIGITS))]
    unit = ""
    kept: List[str] = []
    for w in words:
        low = w.lower()
        if low in _FILLER:
            continue
        if low in UNIT_OF:
            unit = UNIT_OF[low]
            continue
        if low in ("of", "please", "full", "ఫుల్"):
            continue
        kept.append(w)
    name = " ".join(kept).strip()
    if name and name.isascii():
        name = name[0].upper() + name[1:]
    return name[:80], unit


def parse_menu(text: str, default_unit: str = "plate") -> List[Dict[str, Any]]:
    """Spoken / typed menu -> [{name, price_paise, unit, today_only}] (later words for the same name win).

    "today only" / "ఈ రోజు స్పెషల్" before items makes the following items today-only until "daily" / "ప్రతి రోజు"; the same
    words right after a price (no colon) mean just that item.
    """
    source = _decimal_tokens(str(text or ""))
    parts = _MARKER.split(source)
    out: List[Dict[str, Any]] = []
    mode_today = False
    for index, part in enumerate(parts):
        if index % 2 == 1:  # a marker
            is_today = bool(_TODAY_RE.match(part.strip()))
            before = parts[index - 1].rstrip() if index > 0 else ""
            after = parts[index + 1].lstrip() if index + 1 < len(parts) else ""
            if is_today and out and re.search(r"\d\s*(?:/-|రూ\w*|rs\.?|rupees?)?$", before, re.IGNORECASE) and not after.startswith(":"):
                out[-1]["today_only"] = True  # "...250 today only" -> just that item
                continue
            mode_today = is_today
            continue
        # entries: words then a number (the price). Separators only help; "biryani 160 fry 300" works too.
        cleaned = re.sub(r"[,;\n।|]+", " , ", part)
        for m in re.finditer(r"([^\d,]+?)\s*(?:₹|rs\.?|రూ\.?|inr)?\s*(\d{1,6}(?:\.\d{1,2})?)\s*(?:/-|రూపాయలు|రూపాయి|rupees?)?", cleaned,
                             re.IGNORECASE):
            name, unit = _clean_name(m.group(1))
            price = _paise(m.group(2))
            if not name or price is None or not any(ch.isalpha() for ch in name):
                continue
            out.append({"name": name, "price_paise": price, "unit": unit or default_unit, "today_only": mode_today})
    seen: Dict[str, int] = {}
    unique: List[Dict[str, Any]] = []
    for item in out:
        key = normalize(item["name"])
        if key in seen:
            unique[seen[key]] = item
        else:
            seen[key] = len(unique)
            unique.append(item)
    return unique


def parse_menu_words(text: str, phrase: Any, default_unit: str = "plate") -> List[Dict[str, Any]]:
    """Owner 2026-12-08 (phone): names typed / said WITHOUT rates and without commas ("చికెన్ స్కిన్లెస్ ... మటన్ కీమా
    మటన్ లివరు") -> one item each, read by the model. A rate only when the person said one (else 0 = "రేటు?" on the
    preview). Every name must be made of the person's own words -- the model only splits, never adds items."""
    import json

    said = str(text or "").strip()[:2000]
    if not said or phrase is None:
        return []
    prompt = ("A shop owner listed the items they sell (Telugu, English, Hindi or mixed; often no commas and no "
              "prices). Split it into separate items, keeping the owner's own words for each name (do not translate, "
              "do not add items). A price only when they said a number for that item. Unit: kg for meat / fish / "
              "vegetables / grains sold by weight, else plate for cooked food, else pcs. Answer ONE JSON list only: "
              '[{"name": "...", "price": number or null, "unit": "kg|plate|pcs"}]\n'
              f"They wrote: {said}")
    try:
        raw = phrase(prompt) or ""
        match = re.search(r"\[.*\]", raw, re.DOTALL)
        rows = json.loads(match.group(0)) if match else []
    except Exception:
        return []
    words = set(normalize(said).split())
    out: List[Dict[str, Any]] = []
    for row in rows if isinstance(rows, list) else []:
        if not isinstance(row, dict):
            continue
        name = re.sub(r"\s+", " ", str(row.get("name") or "")).strip()[:80]
        parts = normalize(name).split()
        if not parts or not all(w in words for w in parts):
            continue  # a word the person never said = not their item
        price = _paise(str(row.get("price"))) if row.get("price") not in (None, "", 0) else None
        unit = str(row.get("unit") or "").lower()
        out.append({"name": name, "price_paise": price or 0, "unit": unit if unit in ("kg", "plate", "pcs") else default_unit,
                    "today_only": False})
    seen: set = set()
    return [i for i in out if not (normalize(i["name"]) in seen or seen.add(normalize(i["name"])))][:200]


# ------------------------------------------------------------------------------------------- the receptionist
CONFIRM_PHRASES = ("thats all", "that is all", "place order", "place the order", "confirm", "order it",
                   "అంతే", "ఇంతే", "చాలు", "కన్ఫర్మ్", "ఆర్డర్ చేయండి", "ఆర్డర్ చెయ్యండి", "ఆర్డర్ చేయి", "ఆర్డర్ పెట్టండి")
CLEAR_PHRASES = ("cancel", "clear", "start again", "క్యాన్సిల్", "అంతా తీసేయండి", "అన్నీ తీసేయండి", "మళ్ళీ మొదలు")
REMOVE_WORDS = {"remove", "delete", "తీసేయండి", "తీసేయి", "వద్దు", "తీసివేయండి"}
SPECIAL_WORDS = {"special", "specials", "స్పెషల్", "స్పెషల్స్"}
MENU_PHRASES = ("menu", "మెనూ", "ఏమున్నాయి", "ఏం ఉన్నాయి", "ఏమి ఉన్నాయి", "what do you have", "what's available", "show items",
                "list")
PRICE_WORDS = {"ధర", "రేటు", "ఎంత", "price", "cost", "rate", "how", "much", "entha", "enta", "yentha", "kitna", "kitne",
               "कितना", "कितने", "दाम", "daam"}
AVAILABLE_WORDS = {"ఉందా", "ఉన్నాయా", "ఉన్నదా", "available", "have", "stock", "దొరుకుతుందా"}
REPEAT_WORDS = {"మళ్ళీ", "మళ్లీ", "అదే", "same", "repeat", "last", "again", "usual", "ఎప్పటిలాగే", "ఎప్పటిలాగా"}
GREETING_WORDS = {"hi", "hello", "hai", "హాయ్", "హలో", "నమస్తే", "నమస్కారం"}
PEOPLE_WORDS = {"people", "persons", "members", "మందికి", "మంది", "మందిమి", "persons"}
PEOPLE_TOKENS = {"ఇద్దరికి": 2, "ముగ్గురికి": 3, "నలుగురికి": 4, "ఐదుగురికి": 5, "ఆరుగురికి": 6, "ఏడుగురికి": 7}


def _t(te: bool, en: str, tel: str) -> str:
    return tel if te else en


def rupees(paise: int) -> str:
    return f"₹{paise // 100}" if paise % 100 == 0 else f"₹{paise / 100:.2f}"


def _word_matches(query_word: str, item_word: str) -> bool:
    if query_word == item_word:
        return True
    shortest = min(len(query_word), len(item_word))
    if shortest < 3:
        return False
    common = 0
    for a, b in zip(query_word, item_word):
        if a != b:
            break
        common += 1
    if common >= max(3, int(0.75 * shortest)):
        return True
    # said in another script / spelled another way: "బిర్యానీ" = "biryani", "చికెన్" = "chicken" (sound skeletons)
    from app.services.name_sound import latin, same, sound

    a, b = sound(latin(query_word)), sound(latin(item_word))
    return len(a) >= 3 and len(b) >= 3 and (same(a, b) or same(b, a))


def _name_variants(item: Dict[str, Any]) -> List[List[str]]:
    """One word list per language of the item's name (English / Telugu): a sentence matches in either."""
    variants = []
    for key in ("name", "name_te"):
        words = [w for w in dict.fromkeys(tokens(item.get(key, ""))) if w not in _UNIT_WORDS and w not in _FILLER]
        if words:
            variants.append(words)
    return variants


def _alias_variants(item: Dict[str, Any]) -> List[List[str]]:
    """Owner 2026-12-20 ("2 ఛాయ్" = Tea): each name THIS shop taught (``aliases``, `item_names`) is its own variant,
    never merged into the item's name (a merged list would change the score of the real name)."""
    out = []
    for alias in item.get("aliases") or []:
        words = [w for w in dict.fromkeys(tokens(alias)) if w not in _UNIT_WORDS and w not in _FILLER]
        if words:
            out.append(words)
    return out


def _item_words(item: Dict[str, Any]) -> List[str]:
    return [w for words in _name_variants(item) + _alias_variants(item) for w in words]


ALIAS_TOP = 0.98  # an item reached only through a taught name: ties with another item are still asked


def _match_one(query: List[str], item: Dict[str, Any], blocked: Sequence[int] = ()) -> Optional[Tuple[float, List[int]]]:
    """Best (score, query positions) of this item in the sentence, ignoring positions already used by another item."""
    best: Optional[Tuple[float, List[int]]] = None
    own = _name_variants(item)
    for n, words in enumerate(own + _alias_variants(item)):
        used: List[int] = []
        for w in words:
            for i, qw in enumerate(query):
                if qw in _FILLER or qw in NUMBER_WORDS or qw.isdigit() or i in used or i in blocked:
                    continue
                if _word_matches(qw, w):
                    used.append(i)
                    break
        if used:
            score = len(used) / len(words)
            if n >= len(own):
                score = min(score, ALIAS_TOP)
            if best is None or (score, len(used)) > (best[0], len(best[1])):
                best = (score, sorted(used))
    return best


def _match_items(query: List[str], menu: Sequence[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Menu items the sentence talks about: each with the query positions it used, best first."""
    hits = []
    for item in menu:
        found = _match_one(query, item)
        if found:
            own = set(_item_words(item))
            hits.append({"item": item, "score": found[0], "matched": len(found[1]), "positions": found[1],
                         "exact": sum(1 for i in found[1] if query[i] in own)})
    # the very word wins over one that only sounds like it: "పాలు" is Milk, not "పాలకూర" (spinach)
    hits.sort(key=lambda h: (-h["score"], -h["matched"], -h["exact"], h["item"].get("price_paise", 0)))
    return hits


def _quantity(query: List[str], positions: List[int]) -> int:
    """The number next to an item's words ("2 biryani", "biryani two", "రెండు ప్లేట్లు బిర్యానీ"); default 1."""
    lo, hi = min(positions), max(positions)
    best: Optional[Tuple[int, int]] = None
    for i, q in enumerate(query):
        value = int(q) if q.isdigit() and len(q) <= 3 else NUMBER_WORDS.get(q)
        if value is None or not 1 <= value <= 50:
            continue
        distance = lo - i if i < lo else (i - hi if i > hi else 0)
        if distance > 3:
            continue
        if best is None or distance < best[0]:
            best = (distance, value)
    return best[1] if best else 1


# --------------------------------------------------------------------------------------------- amounts
# Owner 2026-12-24 (ASKODOX Desk): "అర కిలో చికెన్" became 1 kg; then "not only half kilos: pieces, packets, dozen, half
# dozen, flowers by the మూర -- every way people buy". An amount is read WITH the unit that was said and turned into the
# item's own unit. Only for apps that ask for it (``parts``): older apps round the number.
PART_UNITS = ("kg", "l", "m", "moora", "dozen")  # half / quarter of these is sold; the rest is whole
_MEASURED = ("kg", "l", "m")
_KILO = {"kg", "kgs", "kilo", "kilos", "kilogram", "కేజీ", "కేజీలు", "కేజీల", "కిలో", "కిలోలు", "కిలోల",
         "l", "ltr", "litre", "liter", "litres", "liters", "లీటర్", "లీటరు", "లీటర్లు", "లీటర్ల",
         "m", "metre", "meter", "metres", "meters", "మీటర్", "మీటరు", "మీటర్లు", "మీటర్ల"}
_SMALL = {"g", "gm", "gms", "gram", "grams", "గ్రాము", "గ్రాములు", "గ్రాముల", "గ్రా", "ml", "ఎంఎల్"}
_SAID_UNIT = {**{w: "base" for w in _KILO},
              **{w: "dozen" for w in ("dozen", "dozens", "doz", "డజన్", "డజను", "డజన్లు", "డజన్ల", "డజనులు")},
              **{w: "pair" for w in ("pair", "pairs", "జత", "జతలు", "జతల")},
              **{w: "piece" for w in ("pcs", "pc", "piece", "pieces", "పీస్", "పీసు", "పీసులు", "పీసెస్", "పీసుల", "ముక్క", "ముక్కలు")},
              **{w: "moora" for w in ("మూర", "మూరలు", "మూరల", "మూరెడు", "moora", "mura", "mooralu", "muralu")},
              **{w: "own" for w in ("plate", "plates", "ప్లేట్", "ప్లేట్లు", "ప్లేటు", "pack", "packs", "packet", "packets", "ప్యాకెట్",
                                    "ప్యాకెట్లు", "ప్యాకెట్ల", "box", "boxes", "బాక్స్", "బాక్సు", "బాక్సులు", "bunch", "bunches", "కట్ట",
                                    "కట్టలు", "కట్టల", "bag", "bags", "బస్తా", "బస్తాలు", "సంచి", "సంచులు", "bottle", "bottles", "బాటిల్",
                                    "బాటిల్స్", "బాటిళ్లు", "సీసా", "సీసాలు", "tray", "trays", "ట్రే", "ట్రేలు", "glass", "గ్లాస్", "cup", "కప్పు")}}
_PART = {"అర": 500, "సగం": 500, "ara": 500, "half": 500, "aadha": 500, "adha": 500,
         "పావు": 250, "pavu": 250, "paavu": 250, "quarter": 250, "paav": 250,
         "ముప్పావు": 750, "muppavu": 750, "pauna": 750}
_PART_WHOLE = {"dedh": 1500, "dhai": 2500, "sawa": 1250, "ఒకటిన్నర": 1500, "ఒకటినర": 1500, "రెండున్నర": 2500, "మూడున్నర": 3500,
               "నాలుగున్నర": 4500, "ఐదున్నర": 5500, "ఆరున్నర": 6500, "ఏడున్నర": 7500, "ఎనిమిదిన్నర": 8500,
               "తొమ్మిదిన్నర": 9500, "పదిన్నర": 10500}
_ONE_WORD = {"అరకిలో": (500, "base"), "అరకేజీ": (500, "base"), "అరలీటర్": (500, "base"), "అరలీటరు": (500, "base"),
             "పావుకిలో": (250, "base"), "పావుకేజీ": (250, "base"), "పావులీటర్": (250, "base"), "పావులీటరు": (250, "base"),
             "ముప్పావుకిలో": (750, "base"), "కిలోన్నర": (1500, "base"), "కేజీన్నర": (1500, "base"), "లీటరున్నర": (1500, "base"),
             "లీటర్నర": (1500, "base"), "మీటరున్నర": (1500, "base"), "కిలోంపావు": (1250, "base"), "కిలోంబావు": (1250, "base"),
             "అరడజన్": (500, "dozen"), "అరడజను": (500, "dozen"), "డజనున్నర": (1500, "dozen"), "డజన్నర": (1500, "dozen"),
             "మూరన్నర": (1500, "moora"), "మూరున్నర": (1500, "moora"), "అరమూర": (500, "moora")}
_MORE_NUMBERS = {"పదకొండు": 11, "పన్నెండు": 12, "పదమూడు": 13, "పద్నాలుగు": 14, "పదిహేను": 15, "పదహారు": 16, "పదిహేడు": 17,
                 "పద్దెనిమిది": 18, "పందొమ్మిది": 19, "ఇరవై": 20, "పాతిక": 25, "ముప్పై": 30, "నలభై": 40, "యాభై": 50, "eleven": 11, "twelve": 12,
                 "fifteen": 15, "eighteen": 18, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50}
# Hindi letters are not kept by ``normalize``: the amount words are read before it.
_HINDI = {"आधा": "half", "आधी": "half", "आधे": "half", "पाव": "quarter", "पौना": "pauna", "पौन": "pauna", "डेढ़": "dedh",
          "डेढ़": "dedh", "डेढ": "dedh", "ढाई": "dhai", "सवा": "sawa", "एक": "one", "दो": "two", "तीन": "three", "चार": "four",
          "पांच": "five", "पाँच": "five", "छह": "six", "दस": "ten", "किलो": "kg", "केजी": "kg", "ग्राम": "gram", "लीटर": "litre",
          "मीटर": "metre", "मिली": "ml", "दर्जन": "dozen", "जोड़ी": "pair", "जोड़ी": "pair", "पीस": "piece", "पैकेट": "packet"}
_HINDI_WORD = re.compile(r"[\u0900-\u097F]+")
_GLUED_SMALL = re.compile(r"^(\d{1,5})(g|gm|gms|grams?|ml|గ్రా|గ్రాములు|గ్రాముల)$")
_GLUED_KILO = re.compile(r"^(\d{1,2})(kgs?|kilos?|ltr|l|m|కేజీ|కిలో|కిలోలు)$")
MOST = 50  # of one item in one order (the order itself refuses more from a customer)


def _unit_of(item: Dict[str, Any]) -> str:
    return str(item.get("unit") or "").strip().lower()


def takes_parts(item: Dict[str, Any]) -> bool:
    return _unit_of(item) in PART_UNITS


def part_tokens(text: str) -> List[str]:
    """The sentence's words with a decimal number kept as one word ("1.5" -> "1d5")."""
    plain = _HINDI_WORD.sub(lambda m: _HINDI.get(m.group(0), m.group(0)), _decimal_tokens(text))
    return tokens(re.sub(r"(\d+)\.(\d+)", r"\1d\2", plain))


def _amounts(query: List[str]) -> List[Tuple[int, int, int, str]]:
    """Every amount said, as (first word, last word, thousandths, unit said: base / dozen / pair / piece / moora / own / "")."""
    out: List[Tuple[int, int, int, str]] = []
    i, n = 0, len(query)

    def number(k: int) -> Optional[int]:
        q = query[k] if k < n else ""
        if re.fullmatch(r"\d{1,2}d\d{1,3}", q):
            whole, part = q.split("d")
            return int(whole) * 1000 + int(part.ljust(3, "0"))
        if q.isdigit() and len(q) <= 4:
            return int(q) * 1000
        known = NUMBER_WORDS.get(q) or _MORE_NUMBERS.get(q)
        return known * 1000 if known else None

    while i < n:
        q = query[i]
        start, value, said = i, None, ""
        small, kilo = _GLUED_SMALL.match(q), _GLUED_KILO.match(q)
        if small:
            value, said = int(small.group(1)), "base"
        elif kilo:
            value, said = int(kilo.group(1)) * 1000, "base"
        elif q in _ONE_WORD:
            value, said = _ONE_WORD[q]
        elif q in _PART_WHOLE:
            value = _PART_WHOLE[q]
        elif q == "three" and i + 1 < n and query[i + 1] in ("quarter", "quarters"):
            value, i = 750, i + 1
        elif q in _PART:
            value = _PART[q]
        elif number(i) is not None:
            value = number(i)
            if i + 1 < n and query[i + 1] in _SMALL:  # "250 grams"
                value, said, i = value // 1000, "base", i + 1
            else:  # "two and a half", "one kilo and a quarter"
                k = i + 1
                if k < n and query[k] in _SAID_UNIT:
                    said, k = _SAID_UNIT[query[k]], k + 1
                if k + 1 < n and query[k] in ("and", "n") and value % 1000 == 0:
                    k += 1
                    if query[k] in ("a", "an") and k + 1 < n:
                        k += 1
                    if query[k] in _PART and not (said and k + 1 < n and query[k + 1] in _SAID_UNIT):
                        value, i = value + _PART[query[k]], k
        elif q in _SAID_UNIT and i + 1 < n and query[i + 1] in _PART and not (i + 2 < n and query[i + 2] in _SAID_UNIT):
            value, said, i = 1000 + _PART[query[i + 1]], _SAID_UNIT[q], i + 1  # "కిలో పావు" = one and a quarter
        elif _SAID_UNIT.get(q) in ("dozen", "pair"):  # "డజన్ గుడ్లు" = one dozen
            value, said = 1000, _SAID_UNIT[q]
        if value is not None:
            k = i + 1
            if k + 1 < n and query[k] in ("a", "an", "of") and query[k + 1] in _SAID_UNIT:  # "half a dozen"
                k += 1
            if k < n and query[k] in _SAID_UNIT:
                said, i = _SAID_UNIT[query[k]], k
            out.append((start, i, value, said))
        i += 1
    return out


def _in_item_unit(value: int, said: str, unit: str) -> Optional[int]:
    """Thousandths of the ITEM's unit: "half a dozen" of a pieces item = 6 pieces, "6" of a dozen item = half a dozen.
    None = that amount cannot be sold in this unit (4 pieces of a kilo item, half a packet): the shop's desk asks."""
    if unit in _MEASURED or unit == "moora":
        fits = ("", "own", "base" if unit in _MEASURED else "moora")
        return value if said in fits else None
    if unit == "dozen":
        if said in ("dozen", "own") or (not said and value % 1000):
            return value
        if said in ("", "piece", "pair") and value % 1000 == 0:
            return round(value * (2 if said == "pair" else 1) / 12)
        return None
    if said == "dozen":
        value *= 6 if unit == "pair" else 12
    elif said == "pair" and unit != "pair":
        value *= 2
    elif said == "piece" and unit == "pair":
        value //= 2
    return value if value % 1000 == 0 and said != "moora" else None


def _amount_for(query: List[str], positions: List[int], taken: Sequence[int], unit: str) -> Optional[int]:
    """The amount said for this item, in thousandths of its unit (1000 = nothing was said); None = ask. ``taken`` = the
    words of every item: an amount never crosses another item, and a sentence that starts with an amount ("half kilo
    chicken, 2 kilos mutton") puts each amount before its item."""
    amounts = [a for a in _amounts(query) if not set(range(a[0], a[1] + 1)) & set(positions)]
    lo, hi = min(positions), max(positions)
    others = [t for t in taken if t not in positions]
    near = []
    for first, last, value, said in amounts:
        before = last < lo
        gap = range(last + 1, lo) if before else range(hi + 1, first)
        if value <= 0 or any(o in gap for o in others):
            continue
        far = sum(1 for k in gap if query[k] not in _FILLER and query[k] not in _SAID_UNIT)
        if far <= 3:
            near.append((far, before, value, said))
    if not near:
        return 1000
    starts_with_amount = bool(amounts) and bool(taken) and amounts[0][0] < min(taken)
    near.sort(key=lambda a: (a[1] != starts_with_amount, a[0]))
    return _in_item_unit(near[0][2], near[0][3], unit)


def ask_amount(items: Sequence[Dict[str, Any]], te: bool) -> str:
    """The amount said does not fit how the shop sells it: say the unit and ask, never guess."""
    out = []
    for m in items[:3]:
        unit = _unit_of(m)
        name = (_TE_ONE if te else _EN_ONE).get(unit) or _t(te, "piece", "పీసు")
        out.append(_t(te, f"{m['name']} is sold by the {name}. How many?", f"{m['name']} {name} లెక్కన ఇస్తారు. ఎన్ని కావాలి?"))
    return " ".join(out)


def too_many(te: bool) -> str:
    return _t(te, f" I can take up to {MOST} here; for more, please tell the shop.",
              f" ఇక్కడ {MOST} వరకే తీసుకోగలను; ఇంకా కావాలంటే షాప్ వాళ్లకి చెప్పండి.")


def clean_qty(value: float) -> float:
    """2.0 -> 2, 0.5 -> 0.5."""
    value = round(float(value), 3)
    return int(value) if value == int(value) else value


def money_for(price_paise: Any, qty: Any) -> int:
    """Price x amount in paise, the same rounding as the order itself."""
    return int(price_paise or 0) * int(round(float(qty or 1) * 1000)) // 1000


_TE_PARTS = {250: "పావు", 500: "అర", 750: "ముప్పావు"}
_TE_ONE = {"kg": "కిలో", "l": "లీటరు", "m": "మీటరు", "moora": "మూర", "dozen": "డజను", "pack": "ప్యాకెట్", "box": "బాక్స్",
           "plate": "ప్లేట్", "pcs": "పీసు", "pair": "జత", "bunch": "కట్ట", "bag": "బస్తా", "bottle": "బాటిల్", "tray": "ట్రే"}
_TE_MANY = {"kg": "కిలోలు", "l": "లీటర్లు", "m": "మీటర్లు", "moora": "మూరలు", "dozen": "డజన్లు"}
_EN_ONE = {"kg": "kg", "l": "litre", "m": "metre", "moora": "moora", "dozen": "dozen", "pack": "packet", "box": "box",
           "plate": "plate", "pcs": "piece", "pair": "pair", "bunch": "bunch", "bag": "bag", "bottle": "bottle", "tray": "tray"}


def amount_words(qty: Any, unit: str, te: bool) -> str:
    """An amount as people say it: 0.5 kg -> "అర కిలో" / "half kg", 0.3 kg -> "300 గ్రాములు", 0.25 dozen -> "3 పీసులు"."""
    unit = str(unit or "").strip().lower()
    milli = int(round(float(qty or 1) * 1000))
    whole, part = divmod(milli, 1000)
    one = (_TE_ONE if te else _EN_ONE)[unit]
    if unit == "dozen" and part not in (0, 500):
        return f"{round(milli * 12 / 1000)} {'పీసులు' if te else 'pieces'}"
    if not whole and part in _TE_PARTS:
        names = _TE_PARTS if te else {250: "quarter", 500: "half", 750: "three quarter"}
        return f"{names[part]} {one}"
    if not whole and unit in ("kg", "l"):
        small = ("గ్రాములు", "ఎంఎల్") if te else ("grams", "ml")
        return f"{part} {small[unit == 'l']}"
    return f"{milli / 1000:g} {_TE_MANY[unit] if te and milli != 1000 else one}"


def said_line(line: Dict[str, Any], menu: Sequence[Dict[str, Any]], te: bool, parts: bool) -> str:
    """One order line as the reply says it: "Chicken అర కిలో" for a weighed item, "Tea ×2" for the rest."""
    item = next((m for m in menu if m["id"] == line["product_id"]), {})
    if parts and takes_parts(item):
        return f"{line['name']} {amount_words(line['qty'], item['unit'], te)}"
    return f"{line['name']} ×{line['qty']}"


def _line(item: Dict[str, Any], qty: float) -> Dict[str, Any]:
    return {"product_id": item["id"], "name": item["name"], "qty": qty, "price_paise": int(item.get("price_paise") or 0)}


def _price_of(item: Dict[str, Any], te: bool) -> str:
    """The item's price in words; an item with no fixed price (owner 2026-12-04: shop video "CALL NOW") says so."""
    if item.get("ask_price"):
        return _t(te, "(price on asking)", "(ధర షాప్‌ని అడగండి)")
    return rupees(int(item.get("price_paise") or 0))


def _describe(menu: Sequence[Dict[str, Any]], te: bool, limit: int = 8) -> str:
    shown = [f"{m['name']} {_price_of(m, te)}" for m in menu[:limit]]
    more = len(menu) - limit
    tail = _t(te, f" and {more} more", f" ఇంకా {more}") if more > 0 else ""
    return ", ".join(shown) + tail


def _last_qty(value: Any, parts: bool) -> float:
    """Last time's amount: the same half kilo for an app that knows part amounts, else a whole number (never 0)."""
    qty = clean_qty(value or 1)
    return qty if parts else max(1, int(qty))


def assist(text: str, menu: Sequence[Dict[str, Any]], *, te: bool = True, cart: Optional[Sequence[Dict[str, Any]]] = None,
           last_items: Optional[Sequence[Dict[str, Any]]] = None, popular: Optional[Dict[str, int]] = None,
           parts: bool = False) -> Dict[str, Any]:
    """Reads one sentence. ``menu`` = items {id, name, name_te?, price_paise, today_only?, available?}.

    Returns {intent, reply, add: [{product_id, name, qty, price_paise}], remove: [product_id], suggest: [...],
    confirm: bool, clear: bool, name: str|None, options: [...]}. Never adds an unavailable item.
    """
    raw = str(text or "")
    q = part_tokens(raw) if parts else tokens(raw)
    norm = " ".join(q)
    base: Dict[str, Any] = {"intent": "unknown", "reply": "", "add": [], "remove": [], "suggest": [], "confirm": False,
                            "clear": False, "name": None, "options": []}
    if not q:
        base["reply"] = _t(te, "Please tell me what you would like.", "మీకు ఏం కావాలో చెప్పండి.")
        return base
    live = [m for m in menu if m.get("available", True)]
    popular = popular or {}

    # name: "నా పేరు Ravi" / "my name is Ravi"
    m = re.search(r"(?:నా పేరు|my name is|name is)\s+([A-Za-zఀ-౿ ]{2,30})", raw, re.IGNORECASE)
    if m:
        base.update(intent="name", name=m.group(1).strip().title(),
                    reply=_t(te, f"Nice to meet you, {m.group(1).strip().title()}. What would you like?",
                             f"నమస్తే {m.group(1).strip()}! మీకు ఏం కావాలి?"))
        return base

    if any(p in norm for p in CLEAR_PHRASES):
        base.update(intent="clear", clear=True, reply=_t(te, "Cleared. Tell me again what you want.", "తీసేశాను. మళ్ళీ ఏం కావాలో చెప్పండి."))
        return base
    if any(p in norm for p in CONFIRM_PHRASES):
        if not cart:
            base["reply"] = _t(te, "Your list is empty. Tell me what you would like first.", "మీ లిస్ట్ ఖాళీగా ఉంది. ముందు ఏం కావాలో చెప్పండి.")
            base["intent"] = "confirm_empty"
            return base
        total = sum(money_for(c.get("price_paise"), c.get("qty", 1)) for c in cart)
        base.update(intent="confirm", confirm=True,
                    reply=_t(te, f"Placing your order, total about {rupees(total)}.", f"మీ ఆర్డర్ పెడుతున్నాను, మొత్తం సుమారు {rupees(total)}."))
        return base

    if set(q) & GREETING_WORDS and len(q) <= 3:
        base.update(intent="greeting", reply=_t(te, "Welcome! Ask for the menu, today's special, or just tell me what you want.",
                                               "స్వాగతం! మెనూ, ఈ రోజు స్పెషల్ అడగండి, లేదా ఏం కావాలో చెప్పండి."))
        return base

    hits = _match_items(q, live)
    strong = [h for h in hits if h["score"] >= 0.99]

    # remove
    if set(q) & REMOVE_WORDS and hits:
        base.update(intent="remove", remove=[hits[0]["item"]["id"]],
                    reply=_t(te, f"Removed {hits[0]['item']['name']}.", f"{hits[0]['item']['name']} తీసేశాను."))
        return base

    # specials
    if set(q) & SPECIAL_WORDS or "ఈ రోజు" in norm or "today" in q:
        specials = [m for m in live if m.get("today_only")]
        if specials and not strong:
            base.update(intent="special", options=[_line(m, 1) for m in specials],
                        reply=_t(te, "Today's special: " + _describe(specials, False), "ఈ రోజు స్పెషల్: " + _describe(specials, True)))
            return base
        if not specials and not strong and (set(q) & SPECIAL_WORDS):
            base.update(intent="special", reply=_t(te, "There is no special today. Here is the menu: " + _describe(live, False),
                                                   "ఈ రోజు ప్రత్యేకం ఏదీ లేదు. మెనూ: " + _describe(live, True)))
            return base

    # people: "for 4 people" / "నలుగురికి"
    people = next((PEOPLE_TOKENS[w] for w in q if w in PEOPLE_TOKENS), None)
    if people is None and (set(q) & PEOPLE_WORDS or "for" in q):
        number = next((int(w) for w in q if w.isdigit() and 1 <= int(w) <= 60), None)
        if number is not None and (set(q) & PEOPLE_WORDS or "for" in q):
            people = number
    if people and not strong and live:
        ranked = sorted(live, key=lambda m: (not m.get("today_only"), -popular.get(m["id"], 0), int(m.get("price_paise", 0))))
        k = max(1, min(3, len(ranked), people))
        picks = ranked[:k]
        base_qty, extra = divmod(people, k)
        lines = [_line(m, max(1, base_qty + (1 if i < extra else 0))) for i, m in enumerate(picks)]
        total = sum(l["price_paise"] * l["qty"] for l in lines)
        said = ", ".join(f"{l['name']} ×{l['qty']}" for l in lines)
        base.update(intent="suggest", suggest=lines,
                    reply=_t(te, f"For {people} people I suggest {said}, about {rupees(total)}. Add these?",
                             f"{people} మందికి ఇవి బాగుంటాయి: {said}, సుమారు {rupees(total)}. చేర్చమంటారా?"))
        return base

    # price / availability of a named item
    if hits and (set(q) & PRICE_WORDS or "how much" in norm):
        item = hits[0]["item"]
        if item.get("ask_price"):
            base.update(intent="price", reply=_t(te, f"{item['name']} has no fixed price. Please call or ask the shop.",
                                                 f"{item['name']} ధర షాప్‌ని అడగండి (కాల్ చేయండి)."))
            return base
        base.update(intent="price", options=[_line(item, 1)],
                    reply=_t(te, f"{item['name']} is {rupees(int(item['price_paise']))}.", f"{item['name']} ధర {rupees(int(item['price_paise']))}."))
        return base
    if set(q) & AVAILABLE_WORDS or "do you have" in norm:
        if hits:
            item = hits[0]["item"]
            base.update(intent="available", options=[] if item.get("ask_price") else [_line(item, 1)],
                        reply=_t(te, f"Yes, {item['name']} is available, price {_price_of(item, False)}.",
                                 f"అవును, {item['name']} ఉంది, ధర {_price_of(item, True)}."))
            return base
        wanted = [w for w in q if w not in AVAILABLE_WORDS and w not in _FILLER and not w.isdigit()]
        sold = [m for m in menu if not m.get("available", True) and any(_word_matches(w, x) for w in wanted for x in _item_words(m))]
        if sold:
            base.update(intent="unavailable", reply=_t(te, f"Sorry, {sold[0]['name']} is finished for today.", f"క్షమించండి, {sold[0]['name']} ఈ రోజు అయిపోయింది."))
            return base

    # same as last time
    if set(q) & REPEAT_WORDS and last_items and not strong:
        usable = [l for l in last_items if any(m["id"] == l.get("product_id") for m in live)]
        if usable:
            lines = [_line(next(m for m in live if m["id"] == l["product_id"]), _last_qty(l.get("qty"), parts)) for l in usable]
            said = ", ".join(said_line(l, live, te, parts) for l in lines)
            base.update(intent="repeat", add=lines, reply=_t(te, f"Same as last time: {said}. Anything else?", f"మునుపటిలాగే: {said}. ఇంకేమైనా?"))
            return base

    # menu
    if any(p in norm for p in MENU_PHRASES) and not strong:
        if not live:
            base["reply"] = _t(te, "Nothing is available right now.", "ఇప్పుడు ఏదీ అందుబాటులో లేదు.")
            return base
        base.update(intent="menu", options=[_line(m, 1) for m in live[:12]], reply=_t(te, "We have: " + _describe(live, False), "ఇవి ఉన్నాయి: " + _describe(live, True)))
        return base

    # order: items with quantities (greedy, each query word used once)
    if hits:
        top = hits[0]
        tied = [h for h in hits if h["positions"] == top["positions"] and h["score"] == top["score"]]
        if len(tied) > 1 and top["score"] < 0.99:  # "biryani" matches two different biryanis: ask which
            options = [_line(h["item"], 1) for h in tied[:5]]
            base.update(intent="clarify", options=options,
                        reply=_t(te, "Which one? " + ", ".join(f"{o['name']} {rupees(o['price_paise'])}" for o in options),
                                 "ఏది కావాలి? " + ", ".join(f"{o['name']} {rupees(o['price_paise'])}" for o in options)))
            return base
        consumed: set = set()
        named = sorted({p for h in hits if h["score"] >= 0.99 or h is top for p in h["positions"]})
        add: List[Dict[str, Any]] = []
        asked: List[str] = []
        unsure: List[Dict[str, Any]] = []
        over = False
        for h in hits:
            found = _match_one(q, h["item"], consumed)
            if found is None:
                continue
            score, positions = found
            if score >= 0.99 or (h is top and score >= 0.5):
                consumed |= set(positions)
                if h["item"].get("ask_price"):  # no fixed price: never put in a cart at Rs 0
                    asked.append(h["item"]["name"])
                    continue
                if parts and _unit_of(h["item"]) not in ("g", "ml"):
                    milli = _amount_for(q, positions, named, _unit_of(h["item"]))
                    if milli is None or milli <= 0:
                        unsure.append(h["item"])
                        continue
                    over = over or milli > MOST * 1000
                    add.append(_line(h["item"], clean_qty(min(milli, MOST * 1000) / 1000)))
                    continue
                add.append(_line(h["item"], _quantity(q, positions)))
        if add:
            said = ", ".join(said_line(a, live, te, parts) for a in add)
            more = (too_many(te) if over else "") + (" " + ask_amount(unsure, te) if unsure else "")
            base.update(intent="order", add=add, reply=_t(te, f"Added {said}.{more} Anything else? Say 'that's all' to order.",
                                                          f"చేర్చాను: {said}.{more} ఇంకేమైనా? ఆర్డర్ చేయాలంటే 'అంతే' అనండి."))
            return base
        if unsure:
            base.update(intent="clarify", reply=ask_amount(unsure, te))
            return base
        if asked:
            base.update(intent="price", reply=_t(te, f"{asked[0]} has no fixed price. Please call or ask the shop.",
                                                 f"{asked[0]} ధర షాప్‌ని అడగండి (కాల్ చేయండి)."))
            return base

    # Another name the AI made / other shops taught (``maybe``, `item_names`): ASKED, never added ("ఛాయ్ — టీ నా?").
    maybe = maybe_items(q, live)
    if maybe:
        options = [_line(m, _quantity(q, list(range(len(q))))) for m in maybe[:4] if not m.get("ask_price")]
        if options:
            names = ", ".join(o["name"] for o in options)
            base.update(intent="clarify", options=options,
                        reply=_t(te, f"Do you mean {names}?", f"మీరు అడిగింది {names} నా?"))
            return base

    base["reply"] = _t(te, "I could not find that on our menu. Say 'menu' to hear what we have.",
                       "ఇది మా మెనూలో కనబడలేదు. ఏమున్నాయో వినాలంటే 'మెనూ' అనండి.")
    return base


def maybe_items(query: List[str], menu: Sequence[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """Menu rows one of whose OTHER names (``maybe``) is said whole in the sentence (any script, by sound too)."""
    words = [w for w in query if w not in _FILLER and w not in NUMBER_WORDS and not w.isdigit() and w not in _UNIT_WORDS]
    if not words:
        return []
    out = []
    for item in menu:
        for alias in item.get("maybe") or []:
            parts = [w for w in tokens(alias) if w not in _UNIT_WORDS and w not in _FILLER]
            if parts and all(any(_word_matches(w, p) for w in words) for p in parts):
                out.append(item)
                break
    return out


def people_estimate(text: str) -> Optional[int]:
    """How many people a sentence talks about (for tests / the app), or None."""
    q = tokens(text)
    return next((PEOPLE_TOKENS[w] for w in q if w in PEOPLE_TOKENS), None) or next(
        (int(w) for w in q if w.isdigit() and 1 <= int(w) <= 60 and (set(q) & PEOPLE_WORDS or "for" in q)), None)


__all__ = ["parse_menu", "assist", "normalize", "tokens", "rupees", "people_estimate"]
