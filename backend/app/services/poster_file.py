"""Posters the chat makes (owner phone test 2026-12-04 00:05: "na shop ki poster design chayandi chicken 220 mutton
900 ..." -> the brain said "the poster is shown below" (log action=create_poster) and NOTHING came: no maker existed).

ONE poster engine for ANY business or occasion -- a price board, today's rates, an offer / sale, a festival greeting,
an opening, staff wanted, admissions, an event, a menu card, a WhatsApp status: one small model call writes the
poster's WORDS as JSON (only the facts the person gave: names, prices, phone, dates), the server draws the PNG with
Pillow (no image AI, so it always works and costs one cheap text call). Sizes: square (WhatsApp share, default),
story (WhatsApp / Instagram status), a4 (print). Kept 24 h under an unguessable token (same store as diagram_file),
opened by the card's button; newer apps show it inside the answer. Nothing about the person is stored."""
from __future__ import annotations

import json
import os
import re
from datetime import datetime, timedelta, timezone
from typing import Any

from app.services import diagram_file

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

FORMATS = {"square": (1080, 1080), "story": (1080, 1920), "a4": (1240, 1754)}
# name -> (deep band, page, accent, ink on the page)
THEMES = {
    "teal": ((15, 94, 99), (255, 246, 232), (255, 138, 61), (43, 26, 11)),
    "saffron": ((214, 92, 20), (255, 248, 236), (15, 94, 99), (43, 26, 11)),
    "red": ((178, 34, 34), (255, 245, 240), (240, 180, 30), (50, 20, 15)),
    "green": ((22, 110, 60), (244, 252, 244), (240, 170, 30), (20, 45, 25)),
    "blue": ((30, 70, 150), (242, 246, 255), (255, 140, 40), (20, 30, 60)),
    "purple": ((96, 46, 140), (248, 243, 255), (240, 170, 40), (40, 20, 60)),
    "black_gold": ((28, 24, 20), (250, 244, 230), (201, 150, 40), (28, 24, 20)),
}
MAX_ITEMS = 14
MAX_LINES = 4

_PROMPT = """The person wants a POSTER (shop price board / offer / greeting / notice / status picture). Write ONLY its
words. Return ONLY one JSON object, no markdown fence:
{"make": true, "format": "square" | "story" | "a4", "theme": "teal" | "saffron" | "red" | "green" | "blue" |
 "purple" | "black_gold", "shop": "business or sender name", "tagline": "", "headline": "big top line",
 "items": [{"name": "Chicken", "price": "₹220 / kg"}], "lines": ["one short line"], "badge": "",
 "footer": "phone / address / timings", "show_date": false}
Rules:
- Use ONLY facts the person gave in USER MESSAGE or CONVERSATION: names, items, prices, units, phone, address,
  dates, offer numbers. NEVER invent a phone number, address, price, unit, discount or date. If a price unit was
  not said, write the price alone ("₹220"); "220 kg" / "₹220 kg" said for a meat or a vegetable = the rate per kg.
- items = things with a price (at most 14); lines = other short sentences (at most 4, e.g. the offer, "Fresh daily",
  a greeting); badge = at most 3 words for a corner sticker (e.g. "50%% OFF", "NEW"), or "".
- headline: short (max 6 words). For prices of the day: "Today's Prices" in the person's language.
- show_date: true only when the person said today / ఈ రోజు / आज (the server writes the date).
- Language and script: the SAME as the person's own words (Telugu script -> Telugu script; Telugu or Hindi typed in
  English letters -> English; English -> English). Names / brand words may stay as the person wrote them.
- format: "story" when they said status / story / reel size; "a4" when print / A4 / wall / notice board; else "square".
- theme: from the colour they asked; else teal for shops, saffron for festivals, black_gold for "premium",
  green for fresh food / farming, else teal. "simple / clean" = teal with few lines.
- If it is not a poster at all, return {"make": false}.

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
            items.append({"name": name, "price": price})
        if len(items) >= MAX_ITEMS:
            break
    lines = [_s(x, 90) for x in (data.get("lines") or []) if _s(x, 90)][:MAX_LINES]
    poster = {
        "format": data.get("format") if data.get("format") in FORMATS else "square",
        "theme": data.get("theme") if data.get("theme") in THEMES else "teal",
        "shop": _s(data.get("shop"), 60), "tagline": _s(data.get("tagline"), 70),
        "headline": _s(data.get("headline"), 60), "items": items, "lines": lines,
        "badge": _s(data.get("badge"), 18), "footer": _s(data.get("footer"), 110), "date": "",
    }
    if data.get("show_date"):
        poster["date"] = (now or datetime.now(IST)).strftime("%d-%m-%Y")
    if not (poster["shop"] or poster["headline"] or items or lines):
        return None
    return poster


def poster_from_model(writer: Any, user_text: str, reply: str, context: str = "") -> dict[str, Any] | None:
    if writer is None:
        return None
    try:
        raw = writer(_PROMPT % {"user": str(user_text or "")[:1500], "reply": str(reply or "")[:2000],
                                "context": str(context or "")[-3000:]})
    except Exception:
        return None
    return clean(_parse(raw))


# ---------------------------------------------------------------- drawing

_INDIC = re.compile(r"[ऀ-෿]")


def _font_path(name: str) -> str:
    return os.path.join(os.path.dirname(os.path.dirname(__file__)), "assets", "fonts", name)


def _font(size: int, telugu: bool):
    from PIL import ImageFont

    path = _font_path("NotoSansTelugu-Bold.ttf" if telugu else "NotoSans-Bold.ttf")
    try:
        return ImageFont.truetype(path, size, layout_engine=ImageFont.Layout.RAQM)
    except Exception:
        try:
            return ImageFont.truetype(path, size)
        except Exception:
            return ImageFont.load_default()


def _runs(text: str) -> list[tuple[str, bool]]:
    """Telugu runs and the rest (the Telugu font has no ₹; the Latin font has no Telugu): drawn one by one."""
    out: list[tuple[str, bool]] = []
    for ch in str(text or ""):
        te = bool(re.match(r"[ఀ-౿]", ch))
        if ch == " " and out:
            te = out[-1][1]
        if out and out[-1][1] == te:
            out[-1] = (out[-1][0] + ch, te)
        else:
            out.append((ch, te))
    return out


def _bounds(draw, text: str, size: int) -> tuple[int, int, int]:
    """(width, top, bottom) of the text on ONE baseline at 0 (Telugu and Latin runs share it)."""
    width, top, bottom = 0, 0, 0
    for part, te in _runs(text):
        font = _font(size, te)
        box = draw.textbbox((0, 0), part, font=font, anchor="ls")
        width += int(draw.textlength(part, font=font))
        top, bottom = min(top, box[1]), max(bottom, box[3])
    return width, top, bottom


def _measure(draw, text: str, size: int) -> tuple[int, int]:
    width, top, bottom = _bounds(draw, text, size)
    return width, bottom - top


def _draw_text(draw, xy: tuple[float, float], text: str, size: int, fill) -> None:
    x, y = xy
    _, top, _ = _bounds(draw, text, size)
    base = y - top
    for part, te in _runs(text):
        font = _font(size, te)
        draw.text((x, base), part, font=font, fill=fill, anchor="ls")
        x += draw.textlength(part, font=font)


def _fit_size(draw, text: str, max_w: float, start: int, low: int = 18) -> int:
    size = start
    while size > low and _measure(draw, text, size)[0] > max_w:
        size -= 2
    return size


def _wrap(draw, text: str, size: int, max_w: float) -> list[str]:
    words, lines, line = str(text or "").split(), [], ""
    for word in words:
        trial = (line + " " + word).strip()
        if line and _measure(draw, trial, size)[0] > max_w:
            lines.append(line)
            line = word
        else:
            line = trial
    if line:
        lines.append(line)
    return lines


def _centred(draw, text: str, y: float, size: int, width: int, fill) -> int:
    w, h = _measure(draw, text, size)
    _draw_text(draw, ((width - w) / 2, y), text, size, fill)
    return h


def build_png(poster: dict[str, Any]) -> bytes:
    from PIL import Image, ImageDraw

    width, height = FORMATS[poster.get("format", "square")]
    band, page, accent, ink = THEMES[poster.get("theme", "teal")]
    white = (255, 255, 255)
    img = Image.new("RGB", (width, height), page)
    draw = ImageDraw.Draw(img)
    unit = width / 1080
    tall = (height / width) ** 0.5  # story / a4 get bigger rows and letters
    pad = int(60 * unit)

    # top band, as tall as its words: the business / sender name (max 2 lines) + tagline
    title = poster.get("shop") or poster.get("headline") or ""
    title_size = int(72 * unit * min(tall, 1.15))
    lines = _wrap(draw, title, title_size, width - 2 * pad) if title else []
    if len(lines) > 2:
        title_size = _fit_size(draw, title, (width - 2 * pad) * 2, title_size)
        lines = _wrap(draw, title, title_size, width - 2 * pad)[:2]
    tag_size = int(34 * unit)
    heights = [_measure(draw, line, _fit_size(draw, line, width - 2 * pad, title_size))[1] for line in lines]
    top_h = int(pad * 1.6 + sum(heights) + 16 * unit * max(0, len(lines) - 1)
                + (tag_size * 1.5 if poster.get("tagline") else 0))
    top_h = max(top_h, int(190 * unit))
    draw.rectangle([0, 0, width, top_h], fill=band)
    draw.rectangle([0, top_h, width, top_h + int(12 * unit)], fill=accent)
    y = pad * 0.8
    for line in lines:
        size = _fit_size(draw, line, width - 2 * pad, title_size)
        y += _centred(draw, line, y, size, width, white) + int(16 * unit)
    if poster.get("tagline"):
        size = _fit_size(draw, poster["tagline"], width - 2 * pad, tag_size)
        _centred(draw, poster["tagline"], y + 4 * unit, size, width, (235, 240, 236))

    # footer band: contact / timings + a small ASKODOX mark
    footer_h = int(150 * unit) if poster.get("footer") else int(70 * unit)
    draw.rectangle([0, height - footer_h, width, height], fill=band)
    fy = height - footer_h + int(24 * unit)
    if poster.get("footer"):
        size = _fit_size(draw, poster["footer"], width - 2 * pad, int(36 * unit))
        _centred(draw, poster["footer"], fy, size, width, white)
    _centred(draw, "Made with ASKODOX", height - int(46 * unit), int(22 * unit), width, (205, 225, 222))

    # the middle is drawn on its own sheet first, then placed in the middle of the free space
    top = top_h + int(12 * unit)
    room = height - footer_h - top
    sheet = Image.new("RGB", (width, room), page)
    sd = ImageDraw.Draw(sheet)
    badge_w = int(200 * unit) if poster.get("badge") else 0
    y = int(30 * unit)
    badge_bottom = 0
    if poster.get("badge"):
        # a round sticker at the top right of the middle part; the headline keeps clear of it
        r = int(88 * unit)
        cx, cy = width - pad - r + int(20 * unit), y + r
        sd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=accent, outline=white, width=int(6 * unit))
        words = _wrap(sd, poster["badge"], int(36 * unit), r * 1.6)[:3]
        step = int(42 * unit)
        by = cy - len(words) * step / 2
        for line in words:
            size = _fit_size(sd, line, r * 1.6, int(36 * unit), 14)
            w, _ = _measure(sd, line, size)
            _draw_text(sd, (cx - w / 2, by), line, size, white)
            by += step
        badge_bottom = cy + r + int(16 * unit)
    head = poster.get("headline") if poster.get("shop") else ""
    if head:
        size = _fit_size(sd, head, width - 2 * pad - 2 * badge_w, int(66 * unit * min(tall, 1.2)))
        y += _centred(sd, head, y, size, width, band) + int(16 * unit)
    if poster.get("date"):
        y += _centred(sd, poster["date"], y, int(32 * unit), width, ink) + int(12 * unit)
    if head or poster.get("date"):
        y += int(24 * unit)
    y = max(y, badge_bottom)

    items = poster.get("items") or []
    extra = poster.get("lines") or []
    line_size = int((44 if items else 60) * unit * min(tall, 1.2))
    line_room = len(extra) * line_size * 1.5
    if items:
        # every price is shown: a long list goes into two columns and the rows shrink, never dropped
        gap = int(18 * unit)
        space = room - y - line_room - 30 * unit
        cols = 2 if len(items) > max(4, int(space // (96 * unit))) else 1
        rows = -(-len(items) // cols)
        row_h = int((space - gap * rows) / max(1, rows))
        row_h = max(int(40 * unit), min(row_h, int(130 * unit * tall)))
        if rows * (row_h + gap) > space:
            gap = int(10 * unit)
            row_h = max(int(30 * unit), int((space - gap * rows) / max(1, rows)))
        col_gap = int(20 * unit)
        col_w = (width - 2 * pad - col_gap * (cols - 1)) / cols
        text_size = max(16, min(int(row_h * 0.42), int((56 if cols == 1 else 40) * unit * tall)))
        for index, item in enumerate(items):
            col, row = (index // rows, index % rows) if cols == 2 else (0, index)
            x0 = pad + col * (col_w + col_gap)
            yy = y + row * (row_h + gap)
            sd.rounded_rectangle([x0, yy, x0 + col_w, yy + row_h], radius=int(row_h * 0.3), fill=white,
                                 outline=band, width=max(2, int(3 * unit)))
            price = item.get("price") or ""
            size = _fit_size(sd, price, col_w * 0.55, text_size, 12)
            pw, ph = _measure(sd, price, size)
            name_size = _fit_size(sd, item["name"], col_w - pw - int(100 * unit), text_size, 12)
            _, nh = _measure(sd, item["name"], name_size)
            _draw_text(sd, (x0 + int(28 * unit), yy + (row_h - nh) / 2), item["name"], name_size, ink)
            if price:
                pill_w = pw + int(36 * unit)
                px = x0 + col_w - pill_w - int(12 * unit)
                sd.rounded_rectangle([px, yy + row_h * 0.16, px + pill_w, yy + row_h * 0.84],
                                     radius=int(row_h * 0.3), fill=band)
                _draw_text(sd, (px + int(18 * unit), yy + (row_h - ph) / 2), price, size, white)
        y += rows * (row_h + gap) + int(10 * unit)
    for line in extra:
        for part in _wrap(sd, line, line_size, width - 2 * pad)[:3]:
            if y + line_size * 1.4 > room:
                break
            y += _centred(sd, part, y, line_size, width, ink) + int(20 * unit)
    used = min(room, int(y + 20 * unit))
    offset = top + max(0, (room - used) // 2)
    img.paste(sheet.crop((0, 0, width, used)), (0, offset))

    out = __import__("io").BytesIO()
    img.save(out, format="PNG", optimize=True)
    return out.getvalue()


def make_poster(writer: Any, database_path: str, base_url: str, user_text: str, reply: str, context: str = "",
                *, telugu: bool = False) -> dict[str, str] | None:
    """A card action {kind, label, value} that opens the poster, or None when nothing could be made."""
    poster = poster_from_model(writer, user_text, reply, context)
    if poster is None:
        return None
    try:
        data = build_png(poster)
    except Exception:
        return None
    token = diagram_file.store(database_path, data)
    return {"kind": "open_url", "label": "పోస్టర్ చూడు" if telugu else "Open poster",
            "value": diagram_file.url_for(base_url, token), "format": poster["format"]}
