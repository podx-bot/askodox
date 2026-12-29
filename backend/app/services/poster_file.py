"""Posters the chat makes (owner phone test 2026-12-04 00:05: "na shop ki poster design chayandi chicken 220 mutton
900 ..." -> the brain said "the poster is shown below" (log action=create_poster) and NOTHING came: no maker existed).

ONE poster engine for ANY business or occasion -- a price board, today's rates, an offer / sale, a festival greeting,
an opening, staff wanted, admissions, an event, a menu card, a WhatsApp status: one small model call writes the
poster's WORDS as JSON (only the facts the person gave: names, prices, phone, dates), ``poster_draw`` draws the PNG
with its own pictures (no image AI, so it always works and costs one cheap text call). Sizes: square (WhatsApp share, default),
story (WhatsApp / Instagram status), a4 (print). Kept 24 h under an unguessable token (same store as diagram_file),
opened by the card's button; newer apps show it inside the answer. The shop's own name, phone, address and prices come from
its records and the last poster is kept a day so talk can change it (``poster_shop``)."""
from __future__ import annotations

import json
import re
from datetime import datetime, timedelta, timezone
from typing import Any

from app.services import diagram_file, poster_draw, poster_shop

IST = timezone(timedelta(hours=5, minutes=30))

# Words that ask for a poster-like picture of words (any main language; English letters too).
_POSTER = re.compile(
    r"\b(poster|postar|flyer|flier|banner|pamphlet|brochure|handbill|price\s*list|rate\s*list|rate\s*card|"
    r"price\s*board|rate\s*board|menu\s*card|greeting\s*card|wishes\s*card|invitation|invite\s*card|"
    r"whats\s*app\s*status|wa\s*status|status\s*(?:image|pic|post|design)|offer\s*(?:design|post|card|image)|"
    r"shop\s*post|board\s*design|signboard|sign\s*board|notice\s*board)\b|"
    r"పోస్టర్|పోస్టరు|ఫ్లయర్|బ్యానర్|కరపత్రం|ధరల\s*పట్టిక|ధరల\s*లిస్ట్|రేట్\s*లిస్ట్|రేటు\s*లిస్ట్|రేట్ల\s*లిస్ట్|"
    r"మెనూ\s*కార్డ్|మెనూ\s*కార్డు|శుభాకాంక్షల\s*కార్డ్|ఆహ్వాన\s*పత్రిక|ఆహ్వాన\s*పత్రం|ఇన్విటేషన్|"
    r"వాట్సాప్\s*స్టేటస్|స్టేటస్\s*కోసం|బోర్డు|"
    r"पोस्टर|बैनर|पर्चा|पैम्फलेट|रेट\s*लिस्ट|भाव\s*सूची|मेनू\s*कार्ड|निमंत्रण|शुभकामना\s*कार्ड",
    re.IGNORECASE)
# "design" / "image" only counts with a shop / offer / price / festival word next to it.
_DESIGN = re.compile(r"\b(design|designm|dizain|image|post)\b|డిజైన్|डिज़ाइन|डिजाइन", re.IGNORECASE)
_DESIGN_FOR = re.compile(
    r"\b(shop|store|offer|sale|discount|price|prices|rate|rates|festival|diwali|sankranti|ugadi|dasara|christmas|"
    r"ramzan|eid|holi|new\s*year|opening|launch|admission|hiring|wanted|event|birthday|wedding)\b|"
    r"షాప్|కొట్టు|ఆఫర్|ధర|ధరలు|రేటు|రేట్లు|పండుగ|దీపావళి|సంక్రాంతి|ఉగాది|దసరా|ప్రారంభ|ఓపెనింగ్|అడ్మిషన్|"
    r"దుకాణ|दुकान|ऑफर|दाम|भाव|त्योहार|दिवाली",
    re.IGNORECASE)
# The brain's own action name ("create_poster", "make_flyer", "design_banner" ...).
_ACTION = re.compile(r"poster|flyer|banner|pamphlet|price_?list|rate_?list|menu_?card|greeting|invitation|status_?(?:image|post)",
                     re.IGNORECASE)
# Not a poster: a real photo / video / reel / logo of something.
_NOT_POSTER = re.compile(r"\b(video|reel|reels|logo)\b|వీడియో|రీల్|లోగో|वीडियो|रील|लोगो", re.IGNORECASE)
# A short follow-up that only changes the poster asked a moment ago ("ok poster please", "simple clean design").
_FOLLOW = re.compile(
    r"\b(ok|okay|yes|please|pls|simple|clean|colou?r|red|green|blue|yellow|black|gold|big|bigger|small|status|"
    r"story|square|a4|print|size|style|bold|festive|again|change|add|remove|font|letters|telugu|english|hindi|"
    r"design|poster|make|do|chey|cheyi|cheyandi|ivvu|ivvandi)\b|సరే|ఓకే|రంగు|పెద్ద|చిన్న|మార్చు|మళ్ళీ|తెలుగు|ఇంగ్లీష్|"
    r"ప్రింట్|సైజు|స్టేటస్|చేయి|చేయండి|ఇవ్వు|ఇవ్వండి|डिज़ाइन|रंग|बड़ा|बदलो|बनाओ|हाँ|ठीक",
    re.IGNORECASE)

FORMATS, THEMES = poster_draw.FORMATS, poster_draw.THEMES
MAX_ITEMS = 14
MAX_LINES = 4
_NAMES = {"te": "Telugu", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "bn": "Bengali",
          "mr": "Marathi", "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu"}

_PROMPT = """The person wants a POSTER (shop price board / offer / greeting / notice / status picture). Write ONLY its
words. Return ONLY one JSON object, no markdown fence:
{"make": true, "format": "square" | "story" | "a4", "theme": "teal" | "saffron" | "red" | "green" | "blue" |
 "purple" | "pink" | "black_gold" | "", "occasion": "", "art": [], "shop": "business or sender name", "tagline": "", "headline": "big top line",
 "items": [{"name": "Chicken", "price": "₹220 / kg", "art": "chicken"}], "lines": ["one short line"], "badge": "",
 "footer": "phone / address / timings", "show_date": false, "for_shop": true, "same": false, "look": "", "photo": "", "leave_out": []}
Rules:
- Use ONLY facts the person gave in USER MESSAGE or CONVERSATION, or that stand in THE PERSON'S OWN SHOP below: names, items, prices, units, phone, address,
  dates, offer numbers. NEVER invent a phone number, address, price, unit, discount or date. If a price unit was
  not said, write the price alone ("₹220"); "220 kg" / "₹220 kg" said for a meat or a vegetable = the rate per kg.
- items = things with a price (at most 14); lines = other short sentences (at most 4, e.g. the offer, "Fresh daily",
  a greeting); badge = at most 3 words for a corner sticker (e.g. "50%% OFF", "NEW"), or "".
- headline: short (max 6 words). For prices of the day: "Today's Prices" in the person's language.
- show_date: true only when the person said today / ఈ రోజు / आज (the server writes the date).
- Language and script: the SAME as the person's own words (Telugu script -> Telugu script; Telugu or Hindi typed in
  English letters -> English; English -> English). Names / brand words may stay as the person wrote them.
- format: "story" when they said status / story / reel size; "a4" when print / A4 / wall / notice board; else "square".
- theme: ONLY the colour they asked for, black_gold for "premium"; nothing said = "" (the occasion decides).
- occasion: the one that fits, or "": %(occasions)s. A price list of the day is "".
- art: the pictures drawn on it. Every item gets its own "art" = the ONE name from PICTURES that truly shows it (the
  item's meaning in any language: "కోడి కూర" -> chicken), or "" when none does -- never a wrong thing. The poster's own
  "art" = up to 3 names that show the business or the greeting (used when there are no items).
- Say each thing ONCE: never repeat the headline, the shop name or an item in tagline, lines, badge or footer. An empty
  field is better than a repeat. Never invented pressure or praise ("grab it now", "hurry", "best in town").
- shop: the NAME on the board. "maa / mana / naa / మా / మన / నా / hamara / mera / our / my" before a kind of business
  means "our", it is not a name: "maa tiffin center ki" -> "Tiffin Center". A real name stays whole ("Maa Durga
  Tiffins", "Amma Hotel"). No name and no kind said = "".
- A wish (festival, New Year, thanks): tagline = who it is for ("To all our customers"), lines = ONE short warm wish
  that fits the occasion, no items and no prices unless they asked for them.
- look: "gold" when they want premium / black and gold, else "" (the app picks the design).
- photo: "new" ONLY when they ask for a real-looking / AI photo on or behind the poster (or another such photo), else "".
- headline carries the occasion or the offer ("Sankranti Offer"), not the item and not the shop name.
- If it is not a poster at all, return {"make": false}.

PICTURES: %(pictures)s
%(shop)s%(last)s
USER MESSAGE:
%(user)s

ANSWER ALREADY GIVEN:
%(reply)s

CONVERSATION (latest last):
%(context)s
"""


def wanted(user_text: str, context: str = "", action: str = "") -> bool:
    """A poster asked in the person's own words; or the brain chose a poster action; or a short follow-up ("ok poster
    please", "simple clean design", "status size") right after a poster talk."""
    words = str(user_text or "")
    if not words.strip():
        return False
    if _NOT_POSTER.search(words) and not _POSTER.search(words):
        return False
    if _POSTER.search(words):
        return True
    if _DESIGN.search(words) and _DESIGN_FOR.search(words):
        return True
    if _ACTION.search(str(action or "")):
        return True
    recent = str(context or "")[-2500:]
    short = len(re.findall(r"\S+", words)) <= 8
    return bool(short and _FOLLOW.search(words) and _POSTER.search(recent))


def _parse(raw: str) -> dict[str, Any] | None:
    text = str(raw or "")
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(text[start:end + 1], strict=False)
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def _s(value: Any, limit: int) -> str:
    return re.sub(r"\s+", " ", str(value or "")).strip()[:limit]


def _list(value: Any) -> list[Any]:
    return value if isinstance(value, list) else [value] if value else []


_OUR = re.compile(r"^(?:maa|ma|mana|naa|na|hamara|hamari|mera|meri|our|my|మా|మన|నా|हमारा|हमारी|मेरा|मेरी)\s+(?=\S)", re.I)


def _board_name(name: str) -> str:
    """"maa tiffin center" = "our tiffin centre" (owner phone test 2026-12-16): the "our" goes when only a KIND of
    business is left; a real name ("Maa Durga Tiffins") is never touched."""
    rest = _OUR.sub("", name)
    if rest == name:
        return name
    from app.services import signup_interview

    if signup_interview.is_real_name(rest):
        return name
    return rest if rest[:1] != rest[:1].lower() or not rest.isascii() else rest.title()


def _words(text: str) -> set[str]:
    return {w for w in re.findall(r"[^\W_]+(?:[\u0900-\u0dff]+[^\W_]*)*", str(text or "").casefold()) if w}


def _say_once(poster: dict[str, Any]) -> None:
    """The same words never stand twice on one poster ("Sankranti Offer" came four times on 2026-12-16)."""
    items = [f"{i['name']} {i['price']}" for i in poster["items"]]
    said = _words(" ".join([poster["shop"], poster["headline"], *items]))
    if poster["shop"] and _words(poster["shop"]) == _words(poster["headline"]):
        poster["headline"] = ""
    kept = []
    for line in poster["lines"]:
        if _words(line) - said:
            kept.append(line)
            said |= _words(line)
    poster["lines"] = kept
    for key in ("footer", "tagline", "badge"):
        new = _words(poster[key])
        if new and not new - said:
            poster[key] = ""
        said |= new


def clean(data: dict[str, Any] | None, now: datetime | None = None) -> dict[str, Any] | None:
    """The poster's words, checked. None = nothing to draw."""
    if not isinstance(data, dict) or data.get("make") is False:
        return None
    items = []
    for row in data.get("items") or []:
        if not isinstance(row, dict):
            continue
        name, price = _s(row.get("name"), 40), _s(row.get("price"), 24)
        if name:
            items.append({"name": name, "price": price, "art": poster_draw.art(row.get("art"))})
        if len(items) >= MAX_ITEMS:
            break
    lines = [_s(x, 90) for x in (data.get("lines") or []) if _s(x, 90)][:MAX_LINES]
    poster = {
        "format": data.get("format") if data.get("format") in FORMATS else "square",
        # no colour asked = "" -> the occasion's own colour
        "theme": data.get("theme") if data.get("theme") in THEMES else "",
        "occasion": data.get("occasion") if data.get("occasion") in poster_draw.OCCASIONS else "",
        "art": [a for a in (poster_draw.art(x) for x in _list(data.get("art"))) if a][:3],
        "shop": _board_name(_s(data.get("shop"), 60)), "tagline": _s(data.get("tagline"), 70),
        "headline": _s(data.get("headline"), 60), "items": items, "lines": lines,
        "badge": _s(data.get("badge"), 18), "footer": _s(data.get("footer"), 110), "date": "",
        "phone": "", "address": "", "link": "", "look": "",  # poster_shop.settle fills them from the shop's records
    }
    _say_once(poster)
    if data.get("show_date"):
        poster["date"] = (now or datetime.now(IST)).strftime("%d-%m-%Y")
    if not (poster["shop"] or poster["headline"] or items or lines):
        return None
    return poster


def poster_from_model(writer: Any, user_text: str, reply: str, context: str = "", *, shop: dict[str, Any] | None = None,
                      last: dict[str, Any] | None = None, said: str = "") -> dict[str, Any] | None:
    """``shop`` = the open shop's own records, ``last`` = the poster made a moment ago, ``said`` = only the person's words
    of this talk (what the chat itself wrote is no proof of a price)."""
    if writer is None:
        return None
    # Phone test 2026-12-17: asked in Telugu script with a few English words in it ("tiffin center", the mic writes them
    # so) -> the whole poster came in English. The letters of most of the person's own words decide.
    from app.services import romanized_language

    own = str(user_text or "")
    native = romanized_language.script_language(own) if len(re.findall(r"[^\x00-\x7f]", own)) >= len(
        re.findall(r"[A-Za-z]", own)) else ""
    rule = (f"\nTHE POSTER'S LANGUAGE: {_NAMES.get(native, native)}, in its own script. Write EVERY word so -- items, headline, "
            "badge, and the shop name too, spelled as it sounds (English only when they ask for English).\n" if native else "")
    try:
        raw = writer(rule + _PROMPT % {"occasions": ", ".join(poster_draw.OCCASIONS),
                                "pictures": ", ".join(poster_draw.art_keys()), "shop": poster_shop.shop_block(shop),
                                "last": poster_shop.last_block(last), "user": str(user_text or "")[:1500], "reply": str(reply or "")[:2000],
                                "context": str(context or "")[-3000:]})
    except Exception:
        return None
    data = _parse(raw)
    poster = clean(data)
    return poster_shop.settle(poster, data or {}, said or f"{context}\n{user_text}", shop, last) if poster else None


def build_png(poster: dict[str, Any], database_path: str = "") -> bytes:
    """The drawn poster (PNG); with an AI photo kept for it, the same words over that photo (JPEG)."""
    photo = diagram_file.read(database_path, str(poster.get("photo") or "")) if database_path and poster.get("photo") else None
    if photo:
        from app.services import poster_photo

        return poster_photo.build(poster, photo)
    return poster_draw.build_png(poster)


def make_poster(writer: Any, database_path: str, base_url: str, user_text: str, reply: str, context: str = "",
                *, telugu: bool = False, user: str = "", shop: dict[str, Any] | None = None, said: str = "",
                better: bool = False, photo: str = "") -> dict[str, Any] | None:
    """A card action {kind, label, value, format, poster} that opens the poster, or None when nothing could be made.
    ``better`` = the person tapped "make it better": the same words in the next look, no AI asked. ``photo`` = the AI photo
    just made for the last poster: the same words over it."""
    last = poster_shop.last(database_path, user)
    if photo and last:
        poster: dict[str, Any] | None = {**last, "photo": photo}
    elif better and last:
        poster = {**last, "look": next_look(last)}
    else:
        poster = poster_from_model(writer, user_text, reply, context, shop=shop, last=last, said=said)
    if poster is None:
        return None
    wanted_photo = poster.pop("photo_wanted", False)
    try:
        data = build_png(poster, database_path)
    except Exception:
        return None
    token = diagram_file.store(database_path, data)
    poster_shop.keep(database_path, user, poster, (shop or {}).get("id") or "")
    return {"kind": "open_url", "label": "పోస్టర్ చూడు" if telugu else "Open poster",
            "value": diagram_file.url_for(base_url, token), "format": poster["format"], "poster": poster,
            **({"photo_wanted": True} if wanted_photo else {})}


def next_look(poster: dict[str, Any]) -> str:
    from app.services import poster_looks

    return poster_looks.after(poster)


def as_post(picture: bytes, most: int = 1_900_000) -> bytes:
    """The picture for the followers' feed: a PNG that is small enough. A photo keeps its colours and gets fewer pixels."""
    import io

    from PIL import Image

    if picture.startswith(b"\x89PNG"):
        return picture if len(picture) <= most else lighter(picture)
    whole = Image.open(io.BytesIO(picture)).convert("RGB")
    for part in (1, .86, .74, .64):
        out = io.BytesIO()
        whole.resize((int(whole.width * part), int(whole.height * part)), Image.LANCZOS).save(out, "PNG", optimize=True)
        if out.tell() <= most:
            return out.getvalue()
    return lighter(out.getvalue())


def lighter(png: bytes) -> bytes:
    """The same picture with fewer colours, for a place that takes only a small PNG."""
    import io

    from PIL import Image

    out = io.BytesIO()
    Image.open(io.BytesIO(png)).convert("RGB").quantize(256).save(out, "PNG", optimize=True)
    return out.getvalue()
