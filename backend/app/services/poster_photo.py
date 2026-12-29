"""An AI photo behind the poster (owner 2026-12-29, after one sample beside the drawn poster: "పెట్టండి").

Only the PHOTO is made by an image AI. Every letter, price, phone number and the shop's name is still written by
``poster_draw`` from the shop's own records, so nothing is misspelt or invented. A photo costs money, so it is never made
by itself: the price is told first and a yes makes ONE. The photo is kept as long as the last poster (a day): changing a
word, the size or the design draws the same photo again and costs nothing.

One way for every kind of business: ``subject`` tells the prompt writer what THIS shop sells (its own items, else the ready
items of its kind in the Business Kit), never a list of shops here."""
from __future__ import annotations

import io
import re
from typing import Any

from app.services import poster_draw as d

WAIT_S = 900  # how long the price stands as the open question
_YES = frozenset({"అవును", "అవునండి", "అవును చెయ్యి", "yes", "yes please", "avunu", "हाँ", "हां", "जी हाँ", "haan"})
_NO = frozenset({"కాదు", "వద్దు", "no", "vaddu", "kaadu", "नहीं", "nahi"})

LINES = {
    "te": {"price": "AI ఫోటో పోస్టర్‌కి ₹{rs} అవుతుంది, మీ AI Credits నుంచి. చెయ్యనా?",
           "free": "AI ఫోటో పోస్టర్‌కి ఇప్పుడు మీకు ఖర్చు లేదు. ఈ రోజు ఇంకా {left} చేయొచ్చు. చెయ్యనా?",
           "ready": "AI ఫోటోతో మీ పోస్టర్ సిద్ధం. ఫోటో AI చేసింది, మీ షాప్ అసలు ఫోటో కాదు.",
           "kept": "సరే, ఇప్పటి పోస్టరే ఉంటుంది.",
           "owner": "AI ఫోటో పోస్టర్ షాప్ యజమాని మాత్రమే చేయించగలరు.",
           "sign_in": "AI ఫోటో పోస్టర్ కోసం ముందు సైన్ ఇన్ చేయండి.",
           "limit": "ఈ రోజు AI ఫోటోలు అయిపోయాయి. రేపు మళ్ళీ చేయొచ్చు.",
           "credits": "AI ఫోటోకి మీ AI Credits సరిపోవు. రీఛార్జ్ చేశాక మళ్ళీ చెప్పండి.",
           "failed": "ఇప్పుడు AI ఫోటో రాలేదు, ఖర్చు కూడా పడలేదు. కొంచెం సేపటి తర్వాత మళ్ళీ చెప్పండి."},
    "hi": {"price": "AI फ़ोटो पोस्टर के ₹{rs} लगेंगे, आपके AI Credits से. बनाऊँ?",
           "free": "AI फ़ोटो पोस्टर का अभी आपको कोई खर्च नहीं. आज {left} और बना सकते हैं. बनाऊँ?",
           "ready": "AI फ़ोटो वाला आपका पोस्टर तैयार है. फ़ोटो AI ने बनाई है, आपकी दुकान की असली फ़ोटो नहीं है.",
           "kept": "ठीक है, यही पोस्टर रहेगा.",
           "owner": "AI फ़ोटो पोस्टर सिर्फ़ दुकान के मालिक बनवा सकते हैं.",
           "sign_in": "AI फ़ोटो पोस्टर के लिए पहले साइन इन करें.",
           "limit": "आज की AI फ़ोटो पूरी हो गईं. कल फिर बना सकते हैं.",
           "credits": "AI फ़ोटो के लिए आपके AI Credits कम हैं. रीचार्ज के बाद फिर कहें.",
           "failed": "अभी AI फ़ोटो नहीं बनी, कोई खर्च भी नहीं हुआ. थोड़ी देर बाद फिर कहें."},
    "en": {"price": "The AI photo poster costs ₹{rs}, from your AI Credits. Shall I make it?",
           "free": "The AI photo poster costs you nothing now. You can make {left} more today. Shall I make it?",
           "ready": "Your poster with an AI photo is ready. AI made the photo, it is not a real photo of your shop.",
           "kept": "All right, the poster stays as it is.",
           "owner": "Only the shop's owner can order an AI photo poster.",
           "sign_in": "Please sign in first for an AI photo poster.",
           "limit": "Today's AI photos are used up. You can make one again tomorrow.",
           "credits": "Your AI Credits are not enough for the AI photo. Ask again after a recharge.",
           "failed": "The AI photo did not come now, and nothing was charged. Please ask again in a little while."},
}


def line(key: str, lang: str, **facts: Any) -> str:
    return (LINES.get(lang) or LINES["en"])[key].format(**facts)


def answer(words: str) -> str:
    """"yes" / "no" when the whole message is only that, else "". Counts only while the price is the open question."""
    said = " ".join(re.sub(r"[.,!?।]+", " ", str(words or "")).split()).casefold()
    return "yes" if said in _YES else "no" if said in _NO else ""


def price_line(paise: int, left: int, lang: str) -> str:
    if paise <= 0:
        return line("free", lang, left=left)
    return line("price", lang, rs=paise // 100 if paise % 100 == 0 else f"{paise / 100:.2f}")


# ---------------------------------------------------------------- what the photo shows

_PROMPT = """Write ONE English prompt (90 to 130 words) for a photorealistic advertising PHOTO that stands behind the words
of a poster. Facts about the poster:
%(facts)s
Rules for the prompt:
- Say first what is in the photo: the real goods or the real work of THIS kind of business, fresh and appealing, as its
  customers love to see them. When the poster names items, show those. An occasion adds its own light and decoration
  (lamps, flowers, kites, rangoli, fireworks), never the wrong occasion.
- Show only what this business really sells or does. A food only when it sells food or its goods are cooked at home; never
  meat or fish for a shop that does not sell it. A shop for liquor, tobacco or medicines: only lights and decoration, no goods.
- Composition: a square. All objects stand in the LOWER half, whole and not cut. The upper half is only a calm, dark, softly
  out of focus backdrop with a few lights. The lowest tenth is plain and dark.
- Always end with: no text, no letters, no numbers, no logo, no brand, no watermark, no people, no hands, no gods, no flags,
  no border.
- Never write a shop's name, a person's name, a phone number, a place or a price in it.
Return only the prompt."""

_END = (" All objects stand in the lower half of the square picture, whole and not cut; the upper half is only a calm, dark, "
        "softly blurred backdrop with a few warm lights; the lowest tenth is plain and dark. No text, no letters, no numbers, "
        "no logo, no brand, no watermark, no people, no hands, no gods, no flags, no border.")


def kind_of(profile: dict[str, Any], template: str) -> dict[str, Any]:
    """{"name": the kind of business in English, "goods": [its ready items]} from the Business Kit; never empty."""
    from app.services import business_kit, catalogue_templates, kit_items
    from app.services.shop_links import KIND_LABELS

    found = business_kit.sub(str(profile.get("subcategory") or ""))
    if found is None:
        return {"name": KIND_LABELS.get(template, KIND_LABELS["general"])[0], "goods": []}
    goods = [i["name"]["en"] for i in kit_items.starters(found)] or [  # a store with a whole catalogue: what stands on its shelves
        c["name"]["en"] for key in kit_items.templates(found) for c in (catalogue_templates.TEMPLATES.get(key) or {}).get("categories") or []]
    return {"name": str(found.get("en") or found["key"]), "goods": goods[:6]}


def subject(poster: dict[str, Any], shop: dict[str, Any] | None) -> str:
    """The facts the prompt writer gets: what is sold and why the poster is made. No name, phone, address or price."""
    also = {i["name"]: i["also"] for i in (shop or {}).get("items") or []}
    items = [also.get(i["name"], i["name"]) for i in poster.get("items") or []][:6]
    mine = shop if shop and poster.get("shop") else None
    goods = items or [i["also"] for i in (mine or {}).get("items") or []][:6] or (mine or {}).get("goods") or []
    private = [str(v) for v in (poster.get("shop"), (shop or {}).get("name")) if v]
    words = " / ".join(str(poster.get(k) or "") for k in ("headline", "tagline") if poster.get(k))
    for name in private:
        words = words.replace(name, "")
    words = re.sub(r"[\d₹%]+", "", words)
    out = [f"- kind of business: {mine['kind']}" if mine and mine.get("kind") else "- not for a shop",
           f"- goods or work: {', '.join(goods)}" if goods else "", f"- the poster says: {words.strip(' /')}" if words.strip(" /") else "",
           f"- occasion: {poster['occasion'].replace('_', ' ')}" if poster.get("occasion") else "",
           f"- pictures on it: {', '.join(poster['art'])}" if poster.get("art") and not goods else ""]
    return "\n".join(x for x in out if x)


def prompt_for(writer: Any, poster: dict[str, Any], shop: dict[str, Any] | None) -> str:
    facts = subject(poster, shop)
    text = ""
    if writer is not None:
        try:
            text = " ".join(str(writer(_PROMPT % {"facts": facts}) or "").split())
        except Exception:  # noqa: BLE001 - the plain prompt below always works
            text = ""
    if len(text) < 40 or text.startswith("{"):
        text = "Photorealistic advertising photograph for a festive poster. " + facts.replace("\n", " ").replace("- ", "")
    for name in (poster.get("shop"), (shop or {}).get("name")):  # even when the writer slipped one in
        if name:
            text = text.replace(str(name), "the shop")
    return text[:1100] + _END


# ---------------------------------------------------------------- the poster with the photo


def _backdrop(photo: Any, width: int, height: int, top: int, low: int) -> Any:
    """The photo between ``top`` and ``low``, its own first and last colours carried on above and below, no seam."""
    from PIL import Image

    side = max(width, low - top)
    pic = photo.resize((side, side), Image.LANCZOS)
    left = (side - width) // 2
    pic = pic.crop((left, 0, left + width, side))
    top = low - side
    img = Image.new("RGB", (width, height))
    rows = ((0, 14, 0, max(0, top) + 160, 1.0), (side - 10, side, low - 40, height, .7))
    for a, b, y0, y1, dim in rows:
        if y1 > y0:
            band = pic.crop((0, a, width, b)).resize((12, 1), Image.BOX).resize((width, y1 - y0), Image.BICUBIC)
            img.paste(band.point(lambda v, dim=dim: int(v * dim)), (0, y0))
    mask = Image.new("L", (1, side), 255)
    for y in range(side):
        up = 1.0 if top <= 0 else min(1.0, y / (side * .15))
        mask.putpixel((0, y), int(255 * min(up, 1.0 if low >= height else (side - 1 - y) / 40)))
    img.paste(pic, (0, top), mask.resize((width, side)))
    return img


def _shade(img: Any, colour: tuple[int, int, int], strength) -> None:
    from PIL import Image

    mask = Image.new("L", (1, img.height))
    for y in range(img.height):
        mask.putpixel((0, y), int(max(0, min(255, strength(y)))))
    img.paste(Image.new("RGB", img.size, colour), (0, 0), mask.resize(img.size))


def _rows(img: Any, items: list[dict[str, Any]], box: tuple[float, float, float, float], theme, unit: float, tall: bool) -> None:
    """Names with prices on a dark sheet over the foot of the photo: gold prices, one letter size for all."""
    from PIL import ImageDraw

    x0, y0, x1, y1 = box
    layer_box = (x0, y0, x1, y1)
    d._card(img, layer_box, 26 * unit, d._mix(theme[3], (0, 0, 0), .25), theme[2], 3 * unit)
    dr = ImageDraw.Draw(img)
    cols = 1 if len(items) <= (5 if tall else 3) else 2
    n, gap = -(-len(items) // cols), 34 * unit
    cw = (x1 - x0 - 56 * unit - gap * (cols - 1)) / cols
    rh = (y1 - y0 - 28 * unit) / n
    prices = [str(i.get("price") or "") for i in items]
    p_size = min([d._fit(dr, p, cw * .46, rh * .6, 14) for p in prices if p] or [int(rh * .5)])
    p_w = max([d._bounds(dr, p, p_size)[0] for p in prices if p] or [0])
    room = cw - p_w - 22 * unit
    n_size = max(15, min(d._block(dr, i["name"], room, rh * .56, 1 if rh < 104 * unit else 2, 15)[0] for i in items))
    _, high, deep = d._bounds(dr, "కిలో", n_size)  # one line for all: a letter with a sign below never lifts its row
    for index, item in enumerate(items):
        x, y = x0 + 28 * unit + (index // n) * (cw + gap), y0 + 14 * unit + (index % n) * rh
        if index % n:
            dr.line([x, y, x + cw, y], fill=d._mix(theme[2], theme[3], .6), width=max(1, int(2 * unit)))
        rows = d._wrap(dr, item["name"], n_size, room)[:1 if rh < 104 * unit else 2]
        ty = y + (rh - len(rows) * n_size * 1.08) / 2
        for row in rows:
            top = d._bounds(dr, row, n_size)[1]
            d._text(dr, x, ty + (n_size * 1.08 - (deep - high)) / 2 + top - high, row, n_size, d.WHITE)
            ty += n_size * 1.08
        if prices[index]:
            _, t, b = d._bounds(dr, "₹7", p_size)
            own = d._bounds(dr, prices[index], p_size)[1]
            d._text(dr, x + cw, y + (rh - (b - t)) / 2 + own - t, prices[index], p_size, theme[2], anchor="r")


def build(poster: dict[str, Any], photo: bytes) -> bytes:
    """Any words, any size, over any photo. Two designs: gold letters in a gold frame, or cream letters on a colour band."""
    from PIL import Image, ImageDraw

    from app.services import poster_looks as looks

    _, theme, unit, tall = looks._parts(poster)
    plain = looks.look_of(poster) in ("bright", "classic")
    width, height = d.FORMATS[poster.get("format") if poster.get("format") in d.FORMATS else "square"]
    grow, inner, cx = 1.18 if tall else 1.0, width - 170 * unit, width / 2
    scratch = ImageDraw.Draw(Image.new("RGB", (8, 8)))
    gold, dark = theme[2], d._mix(theme[3], (0, 0, 0), .35)
    shop, head = poster.get("shop") or "", poster.get("headline") or ""
    if not head:
        head, shop = shop, ""
    contacts = bool(looks._strip_rows(poster))
    strip = looks._strip_height(poster, unit, tall) if contacts else 0
    floor = height - strip

    # words, from the top down
    marks: list[tuple[str, float, int, str]] = []
    y = (62 if not tall else 120) * unit
    if poster.get("tagline"):
        with d.quiet():
            size = d._fit(scratch, poster["tagline"], inner, 40 * unit * grow)
            _, t, b = d._bounds(scratch, poster["tagline"], size)
        marks.append((poster["tagline"], y, size, "soft"))
        y += (b - t) + 24 * unit
    items = list(poster.get("items") or [])
    size, rows = d._block(scratch, head, inner, (96 if items else 116) * unit * grow, 2 if not tall else 3)
    for row in rows:
        _, t, b = d._bounds(scratch, row, size)
        marks.append((row, y, size, "big"))
        y += (b - t) + 20 * unit
    year = looks._year(poster)
    if year:
        y_size = d._fit(scratch, year, width * .5, 132 * unit * grow)
        _, t, b = d._bounds(scratch, year, y_size)
        marks.append((year, y, y_size, "big"))
        y += (b - t) + 16 * unit
    if poster.get("date"):
        marks.append((poster["date"], y, int(36 * unit * grow), "soft"))
        y += 46 * unit

    # from the bottom up: the shop's name, the short lines, the goods
    edge = 46 * unit if not contacts else 26 * unit
    low = floor - (edge if not (tall and not contacts) else 80 * unit)
    plate_h = looks._plate_size(scratch, shop, width * .86, 62 * unit * grow, unit)[3] + 14 * unit if shop else 0
    plate_y = low - plate_h
    low = plate_y - (18 * unit if shop else 0)
    with d.quiet():
        words = [d._block(scratch, text, inner, 42 * unit * grow, 2, 20) for text in poster.get("lines") or []]
    lines_h = sum(len(r) * s * 1.3 for s, r in words)
    lines_y = low - lines_h
    low = lines_y - (14 * unit if words else 0)
    board = None
    if items:
        cols = 1 if len(items) <= (5 if tall else 3) else 2
        n = -(-len(items) // cols)
        want = n * (92 if tall else 78) * unit + 28 * unit
        board_h = min(want, max(n * 44 * unit + 28 * unit, (low - y) * (.55 if not tall else .6)))
        board = (60 * unit, low - board_h, width - 60 * unit, low)
        low = board[1] - 6 * unit

    # the photo: its goods (the lower half) end where the words of the foot begin; when the words leave little room they
    # start under the headline and the sheet covers their foot
    pic = Image.open(io.BytesIO(photo)).convert("RGB")
    side = min(pic.size)
    pic = pic.crop(((pic.width - side) // 2, pic.height - side, (pic.width - side) // 2 + side, pic.height))
    foot = int(min(height, max(low + 46 * unit, y + width * .5)))
    img = _backdrop(pic, width, height, foot - width, foot)
    _shade(img, dark, lambda at: 165 * max(0.0, 1 - max(0.0, at - y * .75) / max(1.0, y * .55)))
    _shade(img, dark, lambda at: 225 * max(0.0, (at - (low - 50 * unit)) / (100 * unit)))
    dr = ImageDraw.Draw(img)
    if plain:  # the second design: the words on a band of the poster's own colour
        band = Image.new("L", (1, height))
        for at in range(height):
            band.putpixel((0, at), int(232 * max(0.0, 1 - max(0.0, at - y + 20 * unit) / (90 * unit))))
        img.paste(Image.new("RGB", img.size, d._mix(theme[1], dark, .2)), (0, 0), band.resize(img.size))
        dr = ImageDraw.Draw(img)
    for row, at, size, kind in marks:
        if kind == "soft":
            with d.quiet():
                d._text(dr, cx, at, row, size, gold if plain else d.CREAM, anchor="m", shadow=dark)
        elif plain:
            d._text(dr, cx, at, row, size, d.CREAM, anchor="m", shadow=dark)
        else:
            looks._metal(img, cx, at, row, size, looks.GOLD, (134, 66, 10), d._mix(dark, (60, 28, 6), .6))
    if board:
        _rows(img, items, board, theme, unit, tall)
    at = lines_y
    for size, rows in words:
        for row in rows:
            with d.quiet():
                d._text(ImageDraw.Draw(img), cx, at, row, size, d.WHITE, anchor="m", shadow=dark)
            at += size * 1.3
    if shop:
        looks._plate(img, cx, plate_y, shop, width * .86, 62 * unit * grow, theme, unit)
    if contacts:
        looks._strip(img, poster, theme, unit, tall)
    if not plain:
        looks._frame_above(img, d._mix(gold, (190, 120, 30), .25), unit, floor)
    if poster.get("badge"):
        looks._badge(img, poster["badge"], width - 140 * unit, max(y + 70 * unit, low - 330 * unit), 84 * unit, theme)
    out = io.BytesIO()
    img.save(out, format="JPEG", quality=90)
    return out.getvalue()
