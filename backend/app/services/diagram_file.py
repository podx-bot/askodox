"""Pictures the chat CAN make with Claude (owner 2026-12-03: "house plan image ivvu" got "I cannot give an image";
Claude makes no photos, but on the design canvas it draws plans as code). One extra model call writes the drawing as
JSON shapes (boxes with labels / sizes, arrows, marks) and Pillow draws a PNG -- a floor plan, shop / rack layout,
seating plan, garden plot, flow chart, process steps, org chart, comparison blocks: ANY topic that is boxes + lines,
never a per-category drawer. Real-looking photos (3D house, poster, product photo) stay with the photo studio.
The PNG is kept 24 h under an unguessable token and the card gets an "open picture" button. Nothing about the
person is stored."""
from __future__ import annotations

import io
import json
import os
import re
import secrets
import time
from typing import Any

from app.services import volume

# A word that asks for a picture (a plan alone is answered in text) (any main language; English letters too).
_DRAW = re.compile(
    r"\b(image|picture|pic|drawing|draw|sketch|diagram|flow\s?chart|chart|graph|blueprint|map|bomma|chitram)\b|"
    r"బొమ్మ|ఇమేజ్|చిత్రం|గీయ|గీసి|డ్రాయింగ్|డయాగ్రామ్|గ్రాఫ్|చార్ట్|"
    r"चित्र|तस्वीर|डायग्राम|नक्शा|ड्रॉइंग|ग्राफ|चार्ट|படம்|ವರೈ|ಚಿತ್ರ|ചിത്രം|ছবি|नकाशा",
    re.IGNORECASE)
# A thing that is boxes + lines, so a plain drawing does it.
_PLANNABLE = re.compile(
    r"\b(plan|layout|floor|house|home|room|rooms|bhk|shop|store|office|kitchen|hall|plot|site|garden|seating|"
    r"rack|flow|process|steps|chart|graph|org|diagram|blueprint|map|sketch|vastu|duplex|villa|building|sales|"
    r"expenses?|income|profit|marks|votes|share|budget|month|monthly|week|weekly|year)\b|అమ్మకాలు|ఖర్చు|ఆదాయం|లాభం|బడ్జెట్|నెల|"
    r"ఇల్లు|ఇంటి|గది|గదుల|ప్లాన్|షాప్|కొట్టు|ఆఫీస్|వంటగది|హాల్|స్థలం|వాస్తు|లేఅవుట్|అంతస్తు|"
    r"घर|कमरा|प्लान|दुकान|नक्शा|वास्तु|मंजिल|बिक्री|खर्च|मुनाफा|बजट|महीना",
    re.IGNORECASE)
# Places / flows that read better as a picture (the chip offer; numbers need the person's own figures, so not here).
_PLANNABLE_STRONG = re.compile(
    r"\b(floor\s?plan|house\s?plan|home\s?plan|layout|bhk|seating|vastu|duplex|flow\s?chart|org\s?chart|"
    r"process\s?flow|site\s?plan|room\s?plan)\b|ఇంటి\s?ప్లాన్|ఇల్లు\s?ప్లాన్|ప్లాన్|లేఅవుట్|వాస్తు|గదుల|"
    r"घर\s?का\s?नक्शा|नक्शा|प्लान|वास्तु",
    re.IGNORECASE)
_TOKEN = re.compile(r"^[0-9a-f]{32}$")
KEEP_SECONDS = 24 * 3600
MAX_BOXES = 40
MAX_ARROWS = 40
MAX_MARKS = 20
WIDTH_PX = 1080

_PROMPT = """The person wants a PICTURE. Draw it as simple shapes. Return ONLY one JSON object, no markdown fence:
{"draw": true, "title": "short title", "kind": "plan" | "diagram" | "chart",
 "unit": "ft" or "m" or "" , "width": 40, "height": 30,
 "boxes": [{"label": "Hall", "x": 0, "y": 0, "w": 15, "h": 12, "size": "15 x 12 ft", "color": "blue"}],
 "arrows": [{"from": 0, "to": 1, "label": ""}],
 "marks": [{"label": "Main door", "x": 7, "y": 30}],
 "north": "up" | "down" | "left" | "right" | "",
 "note": "one short line",
 "chart": "bar" | "pie", "items": [{"label": "Jan", "value": 12000}], "value_unit": "₹"}
Rules:
- "plan" = a real place drawn to scale (house / floor / shop / office / plot / garden / seating / racks): width and
  height = the whole plot in the unit; every box = a room / area with x, y = its top-left corner from the plot's
  top-left; boxes must fit inside the plot and must NOT overlap; together they should fill the plot (corridor /
  open space / parking / sit-out are boxes too). Use the sizes the person gave; when none, use common sensible sizes
  and say "approx" in note. Put marks for doors / gate / stairs; "north" only when the person said a facing.
- "diagram" = steps / flow / org chart / comparison / idea map: width 100, height 100, unit "", boxes placed in a
  clear grid (no overlap, room for arrows between), arrows from box index to box index.
- "chart" = numbers to compare (sales by month, expenses by type, marks, shares): fill "chart" (bar for
  values over time / between things, pie for parts of a whole) and "items" with the person's OWN numbers (never
  invent numbers -- if they gave none, return {"draw": false}); boxes may be [] for a chart.
- color = one of blue, green, yellow, orange, pink, purple, grey, teal (same kind of room = same colour).
- label = 1-3 words in the SAME language and SCRIPT as the USER MESSAGE; size as "12 x 10 ft".
- At most 40 boxes. Use the details already worked out in the conversation (ANSWER and CONVERSATION).
- If it cannot be drawn as boxes and lines (a real photo, a person, a product picture, a 3D look, a poster), return
  {"draw": false}.

USER MESSAGE:
%(user)s

ANSWER ALREADY GIVEN:
%(reply)s

CONVERSATION (latest last):
%(context)s
"""

_COLORS = {
    "blue": ((219, 234, 254), (37, 99, 235)), "green": ((220, 252, 231), (22, 163, 74)),
    "yellow": ((254, 249, 195), (202, 138, 4)), "orange": ((255, 237, 213), (234, 88, 12)),
    "pink": ((252, 231, 243), (219, 39, 119)), "purple": ((243, 232, 255), (147, 51, 234)),
    "grey": ((241, 245, 249), (100, 116, 139)), "teal": ((204, 251, 241), (15, 94, 99)),
}
_ORDER = list(_COLORS)


def wanted(user_text: str, context: str = "") -> bool:
    """A drawing word in the person's own words, about something that is boxes + lines (the plannable thing may be
    in the earlier conversation: "ippudu image ivvu" after a house-plan talk)."""
    words = str(user_text or "")
    if not _DRAW.search(words):
        return False
    return bool(_PLANNABLE.search(words) or _PLANNABLE.search(str(context or "")[-3000:]))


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


def _num(value: Any, default: float = 0.0) -> float:
    try:
        out = float(value)
    except (TypeError, ValueError):
        return default
    return out if out == out and abs(out) < 1e6 else default


def clean(data: dict[str, Any] | None) -> dict[str, Any] | None:
    """The drawing, checked: sizes positive, boxes clipped to the plot, bad rows dropped. None = nothing to draw."""
    if not data or data.get("draw") is False:
        return None
    if str(data.get("kind") or "") == "chart":
        return _clean_chart(data)
    width = _num(data.get("width"), 100.0)
    height = _num(data.get("height"), 100.0)
    if width <= 0 or height <= 0:
        return None
    boxes: list[dict[str, Any]] = []
    for raw in (data.get("boxes") or [])[:MAX_BOXES]:
        if not isinstance(raw, dict):
            continue
        x, y = max(0.0, _num(raw.get("x"))), max(0.0, _num(raw.get("y")))
        w, h = _num(raw.get("w")), _num(raw.get("h"))
        if w <= 0 or h <= 0 or x >= width or y >= height:
            continue
        w, h = min(w, width - x), min(h, height - y)
        color = str(raw.get("color") or "").lower()
        boxes.append({"label": str(raw.get("label") or "").strip()[:40], "x": x, "y": y, "w": w, "h": h,
                      "size": str(raw.get("size") or "").strip()[:30],
                      "color": color if color in _COLORS else _ORDER[len(boxes) % len(_ORDER)]})
    if not boxes:
        return None
    kind = "plan" if str(data.get("kind") or "") == "plan" else "diagram"
    if kind == "diagram":  # no empty band under the last row of boxes
        height = min(height, max(b["y"] + b["h"] for b in boxes) + 5)
    arrows = []
    for raw in (data.get("arrows") or [])[:MAX_ARROWS]:
        if not isinstance(raw, dict):
            continue
        a, b = int(_num(raw.get("from"), -1)), int(_num(raw.get("to"), -1))
        if 0 <= a < len(boxes) and 0 <= b < len(boxes) and a != b:
            arrows.append({"from": a, "to": b, "label": str(raw.get("label") or "").strip()[:30]})
    marks = []
    for raw in (data.get("marks") or [])[:MAX_MARKS]:
        if isinstance(raw, dict) and str(raw.get("label") or "").strip():
            marks.append({"label": str(raw["label"]).strip()[:30],
                          "x": min(max(_num(raw.get("x")), 0.0), width), "y": min(max(_num(raw.get("y")), 0.0), height)})
    north = str(data.get("north") or "").lower()
    return {"title": str(data.get("title") or "").strip()[:80], "kind": kind,
            "unit": str(data.get("unit") or "").strip()[:4], "width": width, "height": height,
            "boxes": boxes, "arrows": arrows, "marks": marks,
            "north": north if north in {"up", "down", "left", "right"} else "",
            "note": str(data.get("note") or "").strip()[:120]}


def _clean_chart(data: dict[str, Any]) -> dict[str, Any] | None:
    items = []
    for raw in (data.get("items") or [])[:24]:
        if isinstance(raw, dict) and str(raw.get("label") or "").strip():
            value = _num(raw.get("value"), -1.0)
            if value >= 0:
                items.append({"label": str(raw["label"]).strip()[:24], "value": value})
    if len(items) < 2 or not any(item["value"] > 0 for item in items):
        return None
    shape = "pie" if str(data.get("chart") or "") == "pie" else "bar"
    return {"kind": "chart", "chart": shape, "title": str(data.get("title") or "").strip()[:80], "items": items,
            "value_unit": str(data.get("value_unit") or "").strip()[:4], "note": str(data.get("note") or "").strip()[:120]}


def _money(value: float, unit: str) -> str:
    whole = int(round(value))
    digits = str(abs(whole))
    if len(digits) > 3:  # Indian grouping 12,34,567
        head, tail = digits[:-3], digits[-3:]
        groups = []
        while len(head) > 2:
            groups.insert(0, head[-2:])
            head = head[:-2]
        if head:
            groups.insert(0, head)
        digits = ",".join(groups) + "," + tail
    text = ("-" if whole < 0 else "") + digits if float(value).is_integer() or abs(value) >= 100 else f"{value:.1f}"
    return f"{unit}{text}" if unit in {"₹", "$", "Rs"} else (f"{text} {unit}".strip())


def build_chart_png(chart: dict[str, Any]) -> bytes:
    from PIL import Image, ImageDraw

    width, height = WIDTH_PX, (700 if chart["chart"] == "pie" else 900)
    image = Image.new("RGB", (width, height), (255, 252, 245))
    draw = ImageDraw.Draw(image)
    title = chart["title"] or "ASKODOX"
    font, tw, _ = _fit(draw, title, width - 100, 50, 40)
    draw.text(((width - tw) / 2, 30), title, font=font, fill=(43, 26, 11))
    items, unit = chart["items"], chart["value_unit"]
    palette = [_COLORS[name][1] for name in _ORDER]
    if chart["chart"] == "pie":
        total = sum(item["value"] for item in items) or 1.0
        box = [80, 140, 560, 620]
        angle = -90.0
        for index, item in enumerate(items):
            sweep = 360.0 * item["value"] / total
            draw.pieslice(box, angle, angle + sweep, fill=palette[index % len(palette)], outline=(255, 252, 245), width=3)
            angle += sweep
        y = 160
        for index, item in enumerate(items[:14]):
            draw.rectangle([600, y + 6, 628, y + 34], fill=palette[index % len(palette)])
            text = f"{item['label']}  {_money(item['value'], unit)}  ({round(100 * item['value'] / total)}%)"
            lf, _, lh = _fit(draw, text, width - 660, 34, 26)
            draw.text((640, y + 4), text, font=lf, fill=(43, 26, 11))
            y += 46
    else:
        top, bottom, left, right = 140, height - 150, 110, width - 50
        peak = max(item["value"] for item in items) or 1.0
        step = (right - left) / len(items)
        bar = step * 0.62
        draw.line([left, bottom, right, bottom], fill=(120, 100, 80), width=3)
        for index, item in enumerate(items):
            x0 = left + index * step + (step - bar) / 2
            bar_h = (bottom - top) * item["value"] / peak
            draw.rectangle([x0, bottom - bar_h, x0 + bar, bottom], fill=_COLORS["teal"][1])
            vf, vw, vh = _fit(draw, _money(item["value"], unit), step - 4, 28, 24)
            draw.text((x0 + bar / 2 - vw / 2, bottom - bar_h - vh - 10), _money(item["value"], unit), font=vf,
                      fill=(43, 26, 11))
            lf, lw, lh = _fit(draw, item["label"], step - 4, 60, 24)
            draw.text((x0 + bar / 2 - lw / 2, bottom + 12), item["label"], font=lf, fill=(43, 26, 11))
    foot = (chart["note"] + " · " if chart["note"] else "") + "ASKODOX"
    ff, fw, _ = _fit(draw, foot, width - 100, 34, 22)
    draw.text(((width - fw) / 2, height - 50), foot, font=ff, fill=(120, 100, 80))
    out = io.BytesIO()
    image.save(out, format="PNG", optimize=True)
    return out.getvalue()


def drawing_from_model(writer: Any, user_text: str, reply: str, context: str) -> dict[str, Any] | None:
    if writer is None:
        return None
    try:
        raw = writer(_PROMPT % {"user": str(user_text or "")[:1500], "reply": str(reply or "")[:4000],
                                "context": str(context or "")[-3000:]})
    except Exception:
        return None
    return clean(_parse(raw))


# Fonts for Indian scripts we draw on pictures / reel frames / PDFs (all Noto, OFL -- assets/fonts/OFL.txt).
_SCRIPT_FONTS = (
    (r"[\u0C00-\u0C7F]", "NotoSansTelugu-Bold.ttf"),
    (r"[\u0900-\u097F]", "NotoSansDevanagari-Bold.ttf"),
)


# Symbols the Indian-script fonts do not carry (phone test 2026-12-19: "10 Ω రెసిస్టర్" drew a box for Ω): said in
# the line's own letters instead.
_SYMBOL_WORDS = ((r"[\u0C00-\u0C7F]", {"Ω": " ఓమ్"}), (r"[\u0900-\u097F]", {"Ω": " ओम"}))


def glyph_safe(text: str) -> str:
    out = str(text or "")
    for pattern, words in _SYMBOL_WORDS:
        if re.search(pattern, out):
            for sign, word in words.items():
                out = out.replace(" " + sign, word).replace(sign, word)
            break
    return out


def _font(size: int, text: str):
    from PIL import ImageFont

    here = os.path.join(os.path.dirname(os.path.dirname(__file__)), "assets", "fonts")
    name = "NotoSans-Bold.ttf"
    for pattern, file_name in _SCRIPT_FONTS:
        if re.search(pattern, text or ""):
            name = file_name
            break
    path = os.path.join(here, name)
    try:
        return ImageFont.truetype(path, size, layout_engine=ImageFont.Layout.RAQM)
    except Exception:
        try:
            return ImageFont.truetype(path, size)
        except Exception:
            return ImageFont.load_default()


def _fit(draw, text: str, max_w: float, max_h: float, start: int) -> tuple[Any, int, int]:
    size = start
    while size > 9:
        font = _font(size, text)
        box = draw.textbbox((0, 0), text, font=font)
        if box[2] - box[0] <= max_w and box[3] - box[1] <= max_h:
            return font, box[2] - box[0], box[3] - box[1]
        size -= 2
    font = _font(9, text)
    box = draw.textbbox((0, 0), text, font=font)
    return font, box[2] - box[0], box[3] - box[1]


def build_png(drawing: dict[str, Any]) -> bytes:
    from PIL import Image, ImageDraw

    margin, top, bottom = 50, 110, 110
    plot_w = WIDTH_PX - 2 * margin
    scale = plot_w / drawing["width"]
    plot_h = drawing["height"] * scale
    if plot_h > 1500:  # a tall plot: fit the height instead
        scale = 1500 / drawing["height"]
        plot_h = 1500
        plot_w = drawing["width"] * scale
    left = (WIDTH_PX - plot_w) / 2
    image = Image.new("RGB", (WIDTH_PX, int(top + plot_h + bottom)), (255, 252, 245))
    draw = ImageDraw.Draw(image)

    title = drawing["title"] or "ASKODOX"
    font, tw, _ = _fit(draw, title, WIDTH_PX - 2 * margin, 50, 40)
    draw.text(((WIDTH_PX - tw) / 2, 30), title, font=font, fill=(43, 26, 11))

    def px(x: float, y: float) -> tuple[float, float]:
        return left + x * scale, top + y * scale

    if drawing["kind"] == "plan":
        x0, y0 = px(0, 0)
        x1, y1 = px(drawing["width"], drawing["height"])
        draw.rectangle([x0, y0, x1, y1], outline=(43, 26, 11), width=6)
    centers = []
    for item in drawing["boxes"]:
        fill, line = _COLORS[item["color"]]
        bx0, by0 = px(item["x"], item["y"])
        bx1, by1 = px(item["x"] + item["w"], item["y"] + item["h"])
        if drawing["kind"] == "plan":
            draw.rectangle([bx0, by0, bx1, by1], fill=fill, outline=(43, 26, 11), width=3)
        else:
            pad = min(bx1 - bx0, by1 - by0) * 0.06
            bx0, by0, bx1, by1 = bx0 + pad, by0 + pad, bx1 - pad, by1 - pad
            draw.rounded_rectangle([bx0, by0, bx1, by1], radius=18, fill=fill, outline=line, width=3)
        centers.append(((bx0 + bx1) / 2, (by0 + by1) / 2, bx0, by0, bx1, by1))
        inner_w, inner_h = (bx1 - bx0) - 10, (by1 - by0) - 6
        label, size = item["label"], item["size"]
        lf, lw, lh = _fit(draw, label, inner_w, inner_h * (0.55 if size else 0.9), 34)
        sf, sw, sh = (_fit(draw, size, inner_w, inner_h * 0.35, 24) if size else (None, 0, 0))
        total = lh + (sh + 6 if size else 0)
        cy = (by0 + by1) / 2 - total / 2
        draw.text(((bx0 + bx1) / 2 - lw / 2, cy), label, font=lf, fill=(43, 26, 11))
        if size:
            draw.text(((bx0 + bx1) / 2 - sw / 2, cy + lh + 6), size, font=sf, fill=line)

    for arrow in drawing["arrows"]:
        ax, ay, *_ = centers[arrow["from"]]
        bx, by, b0x, b0y, b1x, b1y = centers[arrow["to"]]
        # end at the target box edge
        dx, dy = bx - ax, by - ay
        length = max((dx * dx + dy * dy) ** 0.5, 1.0)
        ux, uy = dx / length, dy / length
        hw, hh = (b1x - b0x) / 2, (b1y - b0y) / 2
        t = min(hw / abs(ux) if ux else 1e9, hh / abs(uy) if uy else 1e9)
        ex, ey = bx - ux * t, by - uy * t
        _, _, a0x, a0y, a1x, a1y = centers[arrow["from"]]
        aw, ah = (a1x - a0x) / 2, (a1y - a0y) / 2
        s = min(aw / abs(ux) if ux else 1e9, ah / abs(uy) if uy else 1e9)
        sx, sy = ax + ux * s, ay + uy * s
        draw.line([sx, sy, ex, ey], fill=(15, 94, 99), width=4)
        head = 16
        draw.polygon([(ex, ey), (ex - ux * head - uy * head * 0.6, ey - uy * head + ux * head * 0.6),
                      (ex - ux * head + uy * head * 0.6, ey - uy * head - ux * head * 0.6)], fill=(15, 94, 99))
        if arrow["label"]:
            af, aw2, ah2 = _fit(draw, arrow["label"], 200, 30, 20)
            mx, my = (sx + ex) / 2, (sy + ey) / 2
            draw.rectangle([mx - aw2 / 2 - 4, my - ah2 / 2 - 2, mx + aw2 / 2 + 4, my + ah2 / 2 + 6], fill=(255, 252, 245))
            draw.text((mx - aw2 / 2, my - ah2 / 2), arrow["label"], font=af, fill=(15, 94, 99))

    for mark in drawing["marks"]:
        mx, my = px(mark["x"], mark["y"])
        draw.ellipse([mx - 9, my - 9, mx + 9, my + 9], fill=(255, 138, 61), outline=(43, 26, 11), width=2)
        mf, mw, mh = _fit(draw, mark["label"], 260, 28, 20)
        tx = min(max(mx - mw / 2, 4), WIDTH_PX - mw - 4)
        ty = my + 12 if my + 12 + mh < image.height - bottom + 40 else my - 14 - mh
        draw.rectangle([tx - 4, ty - 2, tx + mw + 4, ty + mh + 6], fill=(255, 252, 245))
        draw.text((tx, ty), mark["label"], font=mf, fill=(194, 65, 12))

    if drawing["north"]:
        cx, cy = WIDTH_PX - 60, 70
        vec = {"up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)}[drawing["north"]]
        tip = (cx + vec[0] * 26, cy + vec[1] * 26)
        draw.line([cx - vec[0] * 20, cy - vec[1] * 20, tip[0], tip[1]], fill=(43, 26, 11), width=4)
        nf = _font(22, "N")
        draw.text((tip[0] + 6, tip[1] - 12), "N", font=nf, fill=(43, 26, 11))

    if drawing["kind"] == "plan" and drawing["unit"]:
        scale_note = f"{_short(drawing['width'])} x {_short(drawing['height'])} {drawing['unit']}"
        note = f"{scale_note} · {drawing['note']}" if drawing["note"] else scale_note
    else:
        note = drawing["note"]
    foot = (note + " · " if note else "") + "ASKODOX"
    ff, fw, _ = _fit(draw, foot, WIDTH_PX - 2 * margin, 34, 22)
    draw.text(((WIDTH_PX - fw) / 2, image.height - 44), foot, font=ff, fill=(120, 100, 80))
    out = io.BytesIO()
    image.save(out, format="PNG", optimize=True)
    return out.getvalue()


def _short(value: float) -> str:
    return str(int(value)) if float(value).is_integer() else f"{value:.1f}"


def folder(database_path: str) -> str:
    base = os.path.join(os.path.dirname(os.path.abspath(str(database_path or "."))), "answer_pictures")
    os.makedirs(base, exist_ok=True)
    return base


def kept_folder(database_path: str) -> str:
    """Owner 2026-12-04: picture stories are KEPT (no 24 h purge) so the same question shows the same pictures
    again at no cost. Only story pictures go here; other answer pictures still go after 24 h."""
    base = os.path.join(folder(database_path), "kept")
    os.makedirs(base, exist_ok=True)
    return base


def store(database_path: str, data: bytes, *, keep: bool = False) -> str:
    base = folder(database_path)
    now = time.time()
    for name in os.listdir(base):
        full = os.path.join(base, name)
        try:
            if os.path.isfile(full) and now - os.path.getmtime(full) > KEEP_SECONDS:
                os.remove(full)
        except OSError:
            pass
    token = secrets.token_hex(16)
    volume.save_whole(os.path.join(kept_folder(database_path) if keep else base, token + ".png"), data)
    return token


def read(database_path: str, token: str) -> bytes | None:
    if not _TOKEN.match(str(token or "")):
        return None
    kept = os.path.join(kept_folder(database_path), token + ".png")
    try:
        with open(kept, "rb") as handle:
            data = handle.read()
        os.utime(kept)  # looked at now: a story somebody still opens is the last to go (explainer.trim_kept)
        return data
    except OSError:
        pass
    full = os.path.join(folder(database_path), token + ".png")
    try:
        if time.time() - os.path.getmtime(full) > KEEP_SECONDS:
            return None
        with open(full, "rb") as handle:
            return handle.read()
    except OSError:
        return None


def make_picture(writer: Any, database_path: str, base_url: str, user_text: str, reply: str, context: str = "",
                 *, telugu: bool = False) -> dict[str, str] | None:
    """A card action {kind, label, value} that opens the picture, or None when nothing could be drawn."""
    drawing = drawing_from_model(writer, user_text, reply, context)
    if drawing is None:
        return None
    try:
        data = build_chart_png(drawing) if drawing.get("kind") == "chart" else build_png(drawing)
    except Exception:
        return None
    token = store(database_path, data)
    base = str(base_url or "").rstrip("/")
    if base.startswith("http://") and "localhost" not in base and "127.0.0.1" not in base:
        base = "https://" + base[len("http://"):]
    return {"kind": "open_url", "label": "బొమ్మ చూడు" if telugu else "Open picture",
            "value": f"{base}/api/in-app/files/png/{token}", "drawn": drawing.get("kind", "diagram")}


def url_for(base_url: str, token: str) -> str:
    base = str(base_url or "").rstrip("/")
    if base.startswith("http://") and "localhost" not in base and "127.0.0.1" not in base:
        base = "https://" + base[len("http://"):]
    return f"{base}/api/in-app/files/png/{token}"


def offer_picture(user_text: str, reply: str) -> bool:
    """A text answer about something drawable (a plan / layout / flow) when no picture was asked: offer one chip."""
    return bool(_PLANNABLE_STRONG.search(str(user_text or ""))) and len(str(reply or "")) >= 120
