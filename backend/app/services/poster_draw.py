"""How a chat poster LOOKS (owner phone test 2026-12-16: the Sankranti tiffin poster had the right price but was an
empty page with two bands -- "what kind of poster is that"). ``poster_file`` writes the words, this draws them.

ONE design for any business and any occasion, no image AI, no cost: a rich colour ground with rays and a rangoli ring,
a garland / flags / lights on top, big display letters, and real pictures (``assets/poster_art``, 190 of them) of the
things on sale and of the festival. One item = a big picture + a big price; two to four = picture cards; more = a rate
board with a small picture on every row. A new occasion = one row in ``OCCASIONS``; a new picture = one file.
"""
from __future__ import annotations

import io
import math
import os
import threading
from contextlib import contextmanager
from functools import lru_cache
from typing import Any, Iterator

FORMATS = {"square": (1080, 1080), "story": (1080, 1920), "a4": (1240, 1754)}
# name -> ground top, ground bottom, gold (headline / rays), dark band, price pill
THEMES = {
    "teal": ((17, 122, 124), (6, 58, 66), (255, 206, 92), (4, 40, 46), (226, 78, 24)),
    "saffron": ((250, 140, 34), (196, 48, 24), (255, 232, 128), (116, 22, 18), (20, 110, 76)),
    "red": ((214, 40, 46), (122, 10, 34), (255, 214, 96), (72, 4, 22), (16, 112, 84)),
    "green": ((44, 148, 74), (8, 76, 48), (255, 222, 98), (5, 48, 32), (214, 62, 26)),
    "blue": ((38, 112, 214), (16, 38, 116), (255, 216, 92), (10, 22, 72), (226, 74, 30)),
    "purple": ((138, 62, 190), (66, 18, 108), (255, 214, 104), (40, 8, 68), (222, 60, 92)),
    "black_gold": ((58, 48, 38), (16, 13, 11), (236, 190, 92), (6, 5, 4), (150, 30, 36)),
    "pink": ((240, 92, 146), (150, 22, 92), (255, 232, 150), (90, 8, 56), (92, 34, 140)),
}
# occasion -> theme when the person named no colour, what hangs on top, the pictures beside the words
OCCASIONS: dict[str, dict[str, Any]] = {
    "sankranti": {"theme": "saffron", "top": "garland", "art": ["pongal_pot", "rice_sheaf", "cow"], "sky": "kite"},
    "diwali": {"theme": "purple", "top": "garland", "art": ["lamp", "firecracker", "lamp"], "sky": "star"},
    "ugadi": {"theme": "green", "top": "garland", "art": ["mango", "coconut", "marigold"], "sky": ""},
    "dasara": {"theme": "red", "top": "garland", "art": ["trident", "marigold", "coconut"], "sky": ""},
    "ganesh": {"theme": "saffron", "top": "garland", "art": ["laddu", "hibiscus", "elephant"], "sky": ""},
    "rakhi": {"theme": "pink", "top": "garland", "art": ["gift", "rakhi", "laddu"], "sky": "heart"},
    "holi": {"theme": "pink", "top": "flags", "art": ["colours", "confetti", "drum"], "sky": "balloon"},
    "krishnashtami": {"theme": "blue", "top": "garland", "art": ["lotus", "cow", "lassi"], "sky": ""},
    "shivaratri": {"theme": "blue", "top": "garland", "art": ["trident", "temple", "moon"], "sky": ""},
    "puja": {"theme": "red", "top": "garland", "art": ["temple", "lamp", "coconut"], "sky": ""},
    "onam": {"theme": "green", "top": "garland", "art": ["marigold", "coconut", "elephant"], "sky": ""},
    "ramzan": {"theme": "teal", "top": "lights", "art": ["mosque", "lantern", "moon"], "sky": "star"},
    "christmas": {"theme": "red", "top": "lights", "art": ["christmas_tree", "santa", "gift"], "sky": "star"},
    "new_year": {"theme": "blue", "top": "lights", "art": ["party", "cake", "gift"], "sky": "star"},
    "independence": {"theme": "blue", "top": "flags", "art": ["flag_india", "medal", "flag_india"], "sky": "balloon"},
    "valentine": {"theme": "pink", "top": "lights", "art": ["rose", "gift", "chocolate"], "sky": "heart"},
    "womens_day": {"theme": "pink", "top": "flags", "art": ["bouquet", "gift", "rose"], "sky": ""},
    "teachers_day": {"theme": "blue", "top": "flags", "art": ["book", "pencil", "bouquet"], "sky": ""},
    "birthday": {"theme": "purple", "top": "flags", "art": ["cake", "gift", "party"], "sky": "balloon"},
    "wedding": {"theme": "red", "top": "garland", "art": ["ring", "bouquet", "lotus"], "sky": ""},
    "opening": {"theme": "red", "top": "flags", "art": ["party", "gift", "confetti"], "sky": "balloon"},
    "sale": {"theme": "red", "top": "flags", "art": ["gift", "megaphone", "cart"], "sky": ""},
    "hiring": {"theme": "blue", "top": "flags", "art": ["worker", "handshake", "megaphone"], "sky": ""},
    "admission": {"theme": "blue", "top": "flags", "art": ["graduation", "book", "school"], "sky": ""},
    "event": {"theme": "purple", "top": "lights", "art": ["microphone", "ticket", "party"], "sky": "star"},
    "thanks": {"theme": "green", "top": "garland", "art": ["folded_hands", "bouquet", "heart"], "sky": ""},
    "notice": {"theme": "blue", "top": "", "art": ["megaphone", "bell", "document"], "sky": ""},
}
PLAIN = {"theme": "teal", "top": "flags", "art": [], "sky": ""}
WHITE, CREAM, INK = (255, 255, 255), (255, 250, 238), (52, 24, 12)

_HERE = os.path.join(os.path.dirname(os.path.dirname(__file__)), "assets")
_ART = os.path.join(_HERE, "poster_art")
# Letters by script: the display face where it has the letters, else the Noto face the app already serves.
_FONTS = (
    (0x0C00, 0x0C7F, "fonts/BalooTammudu2-ExtraBold.ttf"), (0x0900, 0x097F, "fonts/Baloo2-ExtraBold.ttf"),
    (0x0980, 0x09FF, "app_files/NotoSansBengali-Bold.ttf"), (0x0A00, 0x0A7F, "app_files/NotoSansGurmukhi-Bold.ttf"),
    (0x0A80, 0x0AFF, "app_files/NotoSansGujarati-Bold.ttf"), (0x0B00, 0x0B7F, "app_files/NotoSansOriya-Bold.ttf"),
    (0x0B80, 0x0BFF, "app_files/NotoSansTamil-Bold.ttf"), (0x0C80, 0x0CFF, "app_files/NotoSansKannada-Bold.ttf"),
    (0x0D00, 0x0D7F, "app_files/NotoSansMalayalam-Bold.ttf"), (0x0600, 0x06FF, "app_files/NotoSansArabic-Bold.ttf"),
)
_LATIN = "fonts/Baloo2-ExtraBold.ttf"
# The quiet letters (a wish, an address): a plainer face, so the big display letters stand out.
_QUIET = {"fonts/BalooTammudu2-ExtraBold.ttf": "app_files/AnekTelugu-Bold.ttf", _LATIN: "app_files/AnekTelugu-Bold.ttf"}
_MODE = threading.local()


@contextmanager
def quiet() -> Iterator[None]:
    """Everything measured and written inside uses the quiet letters."""
    before = getattr(_MODE, "quiet", False)
    _MODE.quiet = True
    try:
        yield
    finally:
        _MODE.quiet = before


@lru_cache(maxsize=1)
def art_keys() -> tuple[str, ...]:
    try:
        return tuple(sorted(f[:-5] for f in os.listdir(_ART) if f.endswith(".webp")))
    except OSError:
        return ()


def art(key: Any) -> str:
    name = str(key or "").strip().lower().replace(" ", "_")
    return name if name in art_keys() else ""


def _picture(key: str, size: int):
    from PIL import Image

    img = Image.open(os.path.join(_ART, key + ".webp")).convert("RGBA")
    return img.resize((size, size), Image.LANCZOS)


# ---------------------------------------------------------------- letters


@lru_cache(maxsize=256)
def _font(size: int, face: str):
    from PIL import ImageFont

    path = os.path.join(_HERE, *face.split("/"))
    try:
        return ImageFont.truetype(path, size, layout_engine=ImageFont.Layout.RAQM)
    except Exception:
        try:
            return ImageFont.truetype(path, size)
        except Exception:
            return ImageFont.load_default()


def _face(ch: str) -> str:
    code = ord(ch)
    for low, high, face in _FONTS:
        if low <= code <= high:
            return face
    return _LATIN


def _runs(text: str) -> list[tuple[str, str]]:
    """Parts of one line by script; a space and a joiner stay with the part before them."""
    out: list[tuple[str, str]] = []
    soft = getattr(_MODE, "quiet", False)
    for ch in str(text or ""):
        face = out[-1][1] if out and ch in " ‌‍" else _face(ch)
        face = _QUIET.get(face, face) if soft else face
        if out and out[-1][1] == face:
            out[-1] = (out[-1][0] + ch, face)
        else:
            out.append((ch, face))
    return out


def _bounds(draw, text: str, size: int) -> tuple[int, int, int]:
    """(width, top, bottom) on ONE baseline at 0."""
    width, top, bottom = 0.0, 0, 0
    for part, face in _runs(text):
        font = _font(size, face)
        box = draw.textbbox((0, 0), part, font=font, anchor="ls")
        width += draw.textlength(part, font=font)
        top, bottom = min(top, box[1]), max(bottom, box[3])
    return int(width), int(top), int(bottom)


def _fit(draw, text: str, max_w: float, start: float, low: int = 18) -> int:
    size = int(start)
    while size > low and _bounds(draw, text, size)[0] > max_w:
        size -= 2
    return size


def _wrap(draw, text: str, size: int, max_w: float) -> list[str]:
    lines, line = [], ""
    for word in str(text or "").split():
        trial = f"{line} {word}".strip()
        if line and _bounds(draw, trial, size)[0] > max_w:
            lines.append(line)
            line = word
        else:
            line = trial
    return lines + [line] if line else lines


def _block(draw, text: str, max_w: float, start: float, max_lines: int = 2, low: int = 20) -> tuple[int, list[str]]:
    """The biggest size at which the text fits in ``max_lines`` lines."""
    size = int(start)
    while size > low:
        lines = _wrap(draw, text, size, max_w)
        if len(lines) <= max_lines and all(_bounds(draw, x, size)[0] <= max_w for x in lines):
            return size, lines
        size -= 2
    return low, _wrap(draw, text, low, max_w)[:max_lines]


def _text(draw, x: float, y: float, text: str, size: int, fill, *, anchor: str = "l", shadow=None, width: int = 0,
          edge=None) -> int:
    """One line with its ink top at ``y``. ``anchor`` l / m / r. Returns the ink height."""
    w, top, bottom = _bounds(draw, text, size)
    x = x - w / 2 if anchor == "m" else x - w if anchor == "r" else x
    base = y - top
    drop = max(2, size // 18)
    for dx, dy, colour, stroke, colour_edge in (
            [(drop * .5, drop, shadow, width, shadow)] if shadow else []) + [(0, 0, fill, width, edge)]:
        at = x
        for part, face in _runs(text):
            font = _font(size, face)
            draw.text((at + dx, base + dy), part, font=font, fill=colour, anchor="ls", stroke_width=stroke,
                      stroke_fill=colour_edge if stroke else None)
            at += draw.textlength(part, font=font)
    return bottom - top


# ---------------------------------------------------------------- shapes


def _mix(a, b, t: float):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def _ground(width: int, height: int, theme, centre: tuple[float, float], ring: float):
    """Colour ground + light behind the middle + soft rays + a rangoli ring (drawn at half size: it is all soft)."""
    from PIL import Image, ImageDraw, ImageFilter

    top, bottom, gold, _, _ = theme
    strip = Image.new("RGB", (1, 64))
    for y in range(64):
        strip.putpixel((0, y), _mix(top, bottom, y / 63))
    img = strip.resize((width, height), Image.BICUBIC)
    cx, cy = centre
    rays = Image.new("L", (width, height), 0)
    rd = ImageDraw.Draw(rays)
    reach = width + height
    for i in range(24):
        a = math.radians(i * 15)
        b = a + math.radians(7)
        rd.polygon([(cx, cy), (cx + reach * math.cos(a), cy + reach * math.sin(a)),
                    (cx + reach * math.cos(b), cy + reach * math.sin(b))], fill=26)
    img.paste(Image.new("RGB", img.size, gold), (0, 0), rays)
    glow = Image.new("L", (width // 8, height // 8), 0)
    r = ring * 1.15 / 8
    ImageDraw.Draw(glow).ellipse([cx / 8 - r, cy / 8 - r, cx / 8 + r, cy / 8 + r], fill=120)
    glow = glow.filter(ImageFilter.GaussianBlur(r * .45)).resize((width, height), Image.BICUBIC)
    img.paste(Image.new("RGB", img.size, _mix(top, gold, .75)), (0, 0), glow)
    # rangoli ring: petals and dots
    rings = Image.new("L", (width, height), 0)
    gd = ImageDraw.Draw(rings)
    line = max(2, width // 400)
    for count, inner, outer in ((16, .74, 1.0), (32, 1.0, 1.14)):
        for i in range(count):
            a = 2 * math.pi * i / count
            half = math.pi / count * .92
            pts = [(cx + ring * inner * math.cos(a - half), cy + ring * inner * math.sin(a - half))]
            for s in range(13):
                t = s / 12
                at = a - half + 2 * half * t
                rr = ring * (inner + (outer - inner) * math.sin(math.pi * t) ** .7)
                pts.append((cx + rr * math.cos(at), cy + rr * math.sin(at)))
            gd.line(pts, fill=64, width=line, joint="curve")
    for i in range(48):
        a = 2 * math.pi * i / 48
        x, y, d = cx + ring * 1.22 * math.cos(a), cy + ring * 1.22 * math.sin(a), line * 2.2
        gd.ellipse([x - d, y - d, x + d, y + d], fill=74)
    img.paste(Image.new("RGB", img.size, gold), (0, 0), rings)
    return img


def _top_line(img, kind: str, theme, unit: float) -> int:
    """What hangs from the top edge. Returns the height it takes (drawn at double size, so the edges are smooth)."""
    from PIL import Image, ImageDraw

    if not kind:
        return 0
    width = img.width
    deep = int(112 * unit)
    layer = Image.new("RGBA", (width * 2, deep * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    u, full = unit * 2, width * 2
    swags = 4
    if kind == "garland":
        # mango leaves under a string of marigolds
        step = 33 * u
        count = int(full / step) + 2
        for i in range(count):
            x = i * step
            dip = abs(math.sin(math.pi * x / (full / swags))) * 14 * u
            y = 16 * u + dip
            size = (60 if i % 2 else 48) * u
            for side, colour in ((-1, (46, 130, 58)), (1, (84, 170, 72))):
                d.polygon([(x, y), (x + side * 11 * u, y + size * .4), (x, y + size)], fill=colour)
        for i in range(count * 2):
            x = i * step / 2
            y = 14 * u + abs(math.sin(math.pi * x / (full / swags))) * 14 * u
            colour = ((255, 170, 24), (246, 112, 20), (255, 206, 48))[i % 3]
            r = 12.5 * u
            d.ellipse([x - r, y - r, x + r, y + r], fill=_mix(colour, (120, 40, 0), .35))
            d.ellipse([x - r, y - r, x + r * .8, y + r * .75], fill=colour)
            d.ellipse([x - r * .5, y - r * .55, x + r * .15, y + r * .05], fill=_mix(colour, WHITE, .45))
    else:
        colours = ((255, 206, 74), (240, 84, 70), (80, 190, 140), (92, 160, 240), (250, 250, 250))
        pts = [(x, 8 * u + abs(math.sin(math.pi * x / (full / swags))) * 34 * u) for x in range(0, full + 8, 8)]
        d.line(pts, fill=(255, 255, 255, 170), width=int(3 * u))
        step = (46 if kind == "flags" else 54) * u
        for i in range(int(full / step) + 1):
            x = (i + .5) * step
            y = 8 * u + abs(math.sin(math.pi * x / (full / swags))) * 34 * u
            colour = colours[i % len(colours)]
            if kind == "flags":
                d.polygon([(x - 17 * u, y), (x + 17 * u, y), (x, y + 44 * u)], fill=colour)
                d.polygon([(x, y), (x + 17 * u, y), (x, y + 44 * u)], fill=_mix(colour, (0, 0, 0), .14))
            else:
                glow = Image.new("RGBA", layer.size, (0, 0, 0, 0))
                ImageDraw.Draw(glow).ellipse([x - 24 * u, y - 6 * u, x + 24 * u, y + 42 * u], fill=(*colour, 60))
                layer.alpha_composite(glow)
                d.rectangle([x - 4 * u, y, x + 4 * u, y + 8 * u], fill=(70, 60, 50))
                d.ellipse([x - 10 * u, y + 6 * u, x + 10 * u, y + 32 * u], fill=colour)
                d.ellipse([x - 6 * u, y + 10 * u, x, y + 18 * u], fill=(255, 255, 255, 200))
    small = layer.resize((width, deep), Image.LANCZOS)
    img.paste(small, (0, 0), small)
    return int(84 * unit)


def _card(img, box, radius: float, fill, edge=None, border: float = 0, shade: int = 70) -> None:
    """A rounded card with a soft shadow and smooth edges."""
    from PIL import Image, ImageDraw, ImageFilter

    x0, y0, x1, y1 = [int(v) for v in box]
    w, h = x1 - x0, y1 - y0
    if w < 4 or h < 4:
        return
    if shade:
        pad = int(radius * .8) + 10
        mask = Image.new("L", (w + 2 * pad, h + 2 * pad), 0)
        ImageDraw.Draw(mask).rounded_rectangle([pad, pad, pad + w, pad + h], radius=radius, fill=shade)
        mask = mask.filter(ImageFilter.GaussianBlur(pad * .4))
        img.paste(Image.new("RGB", mask.size, (30, 8, 4)), (x0 - pad, y0 - pad + int(pad * .3)), mask)
    big = Image.new("RGBA", (w * 2, h * 2), (0, 0, 0, 0))
    bd = ImageDraw.Draw(big)
    bd.rounded_rectangle([0, 0, w * 2 - 1, h * 2 - 1], radius=radius * 2, fill=edge if border else fill)
    if border:
        b = border * 2
        bd.rounded_rectangle([b, b, w * 2 - 1 - b, h * 2 - 1 - b], radius=max(1, radius * 2 - b), fill=fill)
    small = big.resize((w, h), Image.LANCZOS)
    img.paste(small, (x0, y0), small)


def _seal(img, cx: float, cy: float, r: float, fill, edge) -> None:
    """The price sticker: a scalloped round seal."""
    from PIL import Image, ImageDraw, ImageFilter

    size = int(r * 2.3)
    big = Image.new("RGBA", (size * 2, size * 2), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)
    for rr, colour in ((r, edge), (r * .95, fill)):
        pts = []
        for i in range(240):
            a = 2 * math.pi * i / 240
            k = rr * 2 * (1 - .045 + .045 * math.cos(a * 22))
            pts.append((size + k * math.cos(a), size + k * math.sin(a)))
        d.polygon(pts, fill=colour)
    d.ellipse([size - r * 1.66, size - r * 1.66, size + r * 1.66, size + r * 1.66], outline=edge, width=int(r * .035) + 1)
    small = big.resize((size, size), Image.LANCZOS)
    shadow = small.getchannel("A").filter(ImageFilter.GaussianBlur(r * .07)).point(lambda v: int(v * .4))
    at = (int(cx - size / 2), int(cy - size / 2))
    img.paste(Image.new("RGB", small.size, (30, 8, 4)), (at[0], at[1] + int(r * .07)), shadow)
    img.paste(small, at, small)


def _put(img, key: str, cx: float, cy: float, size: float, angle: float = 0, flip: bool = False) -> None:
    """One picture with a soft shadow under it, its middle at (cx, cy)."""
    from PIL import Image, ImageFilter, ImageOps

    if not key or size < 8:
        return
    pic = _picture(key, int(size))
    if flip:
        pic = ImageOps.mirror(pic)
    if angle:
        pic = pic.rotate(angle, expand=True, resample=Image.BICUBIC)
    at = (int(cx - pic.width / 2), int(cy - pic.height / 2))
    shadow = pic.getchannel("A").filter(ImageFilter.GaussianBlur(size * .03)).point(lambda v: int(v * .33))
    img.paste(Image.new("RGB", pic.size, (40, 10, 4)), (at[0], at[1] + int(size * .035)), shadow)
    img.paste(pic, at, pic)


# ---------------------------------------------------------------- the poster


def _price(draw, cx: float, cy: float, text: str, max_w: float, start: float, fill) -> None:
    """A price in the middle of its place; a unit after "/" goes small under it when there is room for two lines."""
    main, _, unit_word = str(text).partition("/")
    main, unit_word = main.strip(), unit_word.strip()
    size = _fit(draw, main, max_w, start, 14)
    _, top, bottom = _bounds(draw, main, size)
    h = bottom - top
    if not unit_word:
        _text(draw, cx, cy - h / 2, main, size, fill, anchor="m")
        return
    small = _fit(draw, f"/ {unit_word}", max_w, max(14, size * .42), 12)
    _, st, sb = _bounds(draw, f"/ {unit_word}", small)
    total = h + (sb - st) + size * .12
    _text(draw, cx, cy - total / 2, main, size, fill, anchor="m")
    _text(draw, cx, cy - total / 2 + h + size * .12, f"/ {unit_word}", small, fill, anchor="m")


def build_png(poster: dict[str, Any]) -> bytes:
    """The poster in the look it asks for; ``classic`` is the plain one below."""
    from app.services import poster_looks

    if poster_looks.look_of(poster) != "classic":
        return poster_looks.build_png(poster)
    return _classic(poster)


def _classic(poster: dict[str, Any]) -> bytes:
    from PIL import ImageDraw

    width, height = FORMATS[poster.get("format") if poster.get("format") in FORMATS else "square"]
    look = OCCASIONS.get(str(poster.get("occasion") or ""), PLAIN)
    theme = THEMES[poster.get("theme") if poster.get("theme") in THEMES else look["theme"]]
    _, _, gold, dark, pill = theme
    unit = width / 1080
    tall = height / width > 1.2
    grow = 1.16 if tall else 1.0
    pad = int(56 * unit)
    items = list(poster.get("items") or [])
    extra = list(poster.get("lines") or [])
    own = [a for a in (art(k) for k in poster.get("art") or []) if a]
    festive = [a for a in look["art"] if art(a)]
    shop, head = poster.get("shop") or "", poster.get("headline") or ""
    if not head:
        head, shop = shop, ""

    # --- how tall the fixed parts are (measured on a scratch canvas) ---
    from PIL import Image

    scratch = ImageDraw.Draw(Image.new("RGB", (8, 8)))
    footer = poster.get("footer") or ""
    footer_h = int((118 if footer else 52) * unit)
    line_start = (40 if items else 56) * unit * grow
    line_w = width - 2 * pad - (int(330 * unit) if festive and 1 <= len(items) <= 4 and not tall else 0)
    words = [_block(scratch, line, line_w, line_start, 2, 20) for line in extra]
    step = 1.34
    lines_h = sum(len(rows) * size * step for size, rows in words) + (10 * unit if words else 0)

    top_h = int(84 * unit) if look["top"] else int(30 * unit)
    y = top_h + int((22 if tall else 10) * unit)
    side = int(150 * unit) if look["sky"] else 0
    marks: list[tuple[str, float, int, Any]] = []
    if shop:
        size, rows = _block(scratch, shop, width - 2 * pad - 1.2 * side, 62 * unit * grow, 2)
        for row in rows:
            _, t, b = _bounds(scratch, row, size)
            marks.append((row, y, size, WHITE))
            y += (b - t) + 12 * unit
    if poster.get("tagline"):
        size = _fit(scratch, poster["tagline"], width - 2 * pad - side, 32 * unit * grow)
        _, t, b = _bounds(scratch, poster["tagline"], size)
        marks.append((poster["tagline"], y, size, _mix(gold, WHITE, .5)))
        y += (b - t) + 12 * unit
    if head:
        few = len(items) <= 4
        start = (116 if few else 84) * unit * grow
        size, rows = _block(scratch, head, width - 2 * pad - (side if few else 0), start, 2)
        one = _fit(scratch, head, width - 2 * pad - (1.8 * side if few else 0), start)
        if len(rows) > 1 and one >= start * .6 and not tall:  # one line when the letters stay big
            size, rows = one, [head]
        y += 8 * unit
        for row in rows:
            _, t, b = _bounds(scratch, row, size)
            marks.append((row, y, size, gold))
            y += (b - t) + 14 * unit
    if poster.get("date"):
        size = int(34 * unit * grow)
        marks.append((poster["date"], y, size, WHITE))
        y += size * 1.1
    mid_top = y + 16 * unit
    mid_bottom = height - footer_h - lines_h - 24 * unit
    # pictures of the festival stand under the middle part, beside the sentences
    stand = festive if items and len(items) <= 4 else []
    stand_size = (330 if tall else 190) * unit
    if stand and tall:
        mid_bottom -= stand_size * .95
    elif stand and len(items) > 1:
        mid_bottom = min(mid_bottom, height - footer_h - stand_size * .86)
    room = max(60 * unit, mid_bottom - mid_top)
    centre = (width / 2, mid_top + room / 2)

    img = _ground(width, height, theme, centre, min(width * .44, max(room * .62, 260 * unit)))
    _top_line(img, look["top"], theme, unit)
    draw = ImageDraw.Draw(img)
    if look["sky"]:
        _put(img, look["sky"], 104 * unit, top_h + 92 * unit, 150 * unit, 12)
        if not poster.get("badge"):
            _put(img, look["sky"], width - 104 * unit, top_h + (66 if not tall else 92) * unit, 124 * unit, -14, True)
    for row, at, size, colour in marks:
        big = colour == gold
        _text(draw, width / 2, at, row, size, colour, anchor="m", shadow=dark, width=max(1, size // 34) if big else 0,
              edge=_mix(gold, WHITE, .15) if big else None)

    # --- the middle ---
    if len(items) == 1:
        item = items[0]
        hero = art(item.get("art")) or (own[0] if own else "")
        name_w = width - 2 * pad - 80 * unit - (2 * stand_size if stand and not tall else 0)
        name_size, name_rows = _block(scratch, item["name"], name_w, 74 * unit * grow, 2)
        name_h = len(name_rows) * name_size * 1.16 + 34 * unit
        space = room - name_h - 12 * unit
        price = item.get("price") or ""
        pic = min(space * 1.04, width * .6, 660 * unit)
        seal = min(pic * .42, 190 * unit)
        together = pic + (seal * 1.5 if price else 0)
        left = (width - together) / 2
        cy = mid_top + space / 2
        if hero:
            _put(img, hero, left + pic / 2, cy, pic)
            if price:
                sx, sy = left + pic + seal * .52, cy - pic * .12
                _seal(img, sx, sy, seal, pill, WHITE)
                _price(draw, sx, sy, price, seal * 1.5, seal * .86, WHITE)
        elif price:
            seal = min(space / 2.1, 240 * unit)
            _seal(img, width / 2, cy, seal, pill, WHITE)
            _price(draw, width / 2, cy, price, seal * 1.5, seal * .86, WHITE)
        wide = max(_bounds(scratch, r, name_size)[0] for r in name_rows) + 90 * unit
        y0 = mid_top + space + 12 * unit
        _card(img, (width / 2 - wide / 2, y0, width / 2 + wide / 2, y0 + name_h), 34 * unit, CREAM)
        yy = y0 + (name_h - len(name_rows) * name_size * 1.16) / 2
        for row in name_rows:
            _, t, b = _bounds(scratch, row, name_size)
            _text(draw, width / 2, yy + (name_size * 1.16 - (b - t)) / 2, row, name_size, INK, anchor="m")
            yy += name_size * 1.16
    elif 2 <= len(items) <= 4:
        pictured = [art(i.get("art")) for i in items]
        cols = len(items) if len(items) <= 3 and not tall else 2
        if tall and len(items) == 3:
            cols = 1
        rows_n = -(-len(items) // cols)
        gap = 26 * unit
        cw = (width - 2 * pad - gap * (cols - 1)) / cols
        ch = min((room - gap * (rows_n - 1)) / rows_n, (cw * 1.28 if cols > 1 else 330 * unit))
        y0 = mid_top + (room - ch * rows_n - gap * (rows_n - 1)) / 2
        flat = ch < cw * .86  # a wide, low card: picture left, words right
        for index, item in enumerate(items):
            col, row = index % cols, index // cols
            in_row = min(cols, len(items) - row * cols)
            x = (width - in_row * cw - (in_row - 1) * gap) / 2 + col * (cw + gap)
            yy = y0 + row * (ch + gap)
            _card(img, (x, yy, x + cw, yy + ch), 34 * unit, CREAM, gold, 4 * unit)
            price, key = item.get("price") or "", pictured[index]
            if flat:
                pic = min(ch * .8, cw * .42) if key else 0
                _put(img, key, x + 18 * unit + pic / 2, yy + ch / 2, pic)
                tx, tw = x + pic + 34 * unit, cw - pic - 56 * unit
                size, rows = _block(scratch, item["name"], tw, min(ch * .24, 58 * unit), 2, 16)
                pill_h = min(ch * .38, 96 * unit) if price else 0
                total = len(rows) * size * 1.1 + pill_h + 8 * unit
                ty = yy + (ch - total) / 2
                for r in rows:
                    _text(draw, tx + tw / 2, ty, r, size, INK, anchor="m")
                    ty += size * 1.1
                if price:
                    _card(img, (tx, ty + 8 * unit, tx + tw, ty + 8 * unit + pill_h), pill_h * .4, pill, shade=0)
                    _price(draw, tx + tw / 2, ty + 8 * unit + pill_h / 2, price, tw * .86, pill_h * .58, WHITE)
                continue
            pill_h = min(ch * .25, 104 * unit) if price else 0
            size, rows = _block(scratch, item["name"], cw - 30 * unit, min(ch * .13, 52 * unit), 2, 16)
            name_h = len(rows) * size * 1.12
            pic = min(ch - pill_h - name_h - 44 * unit, cw * .84) if key else 0
            used = pic + name_h + pill_h + 30 * unit
            ty = yy + (ch - used) / 2
            _put(img, key, x + cw / 2, ty + pic / 2, pic)
            ty += pic + 10 * unit
            for r in rows:
                _, t, b = _bounds(scratch, r, size)
                _text(draw, x + cw / 2, ty + (size * 1.12 - (b - t)) / 2, r, size, INK, anchor="m")
                ty += size * 1.12
            if price:
                _card(img, (x + 18 * unit, ty + 12 * unit, x + cw - 18 * unit, ty + 12 * unit + pill_h), pill_h * .4,
                      pill, shade=0)
                _price(draw, x + cw / 2, ty + 12 * unit + pill_h / 2, price, cw - 60 * unit, pill_h * .62, WHITE)
    elif items:
        cols = 2 if len(items) > (9 if tall else 5) else 1
        rows_n = -(-len(items) // cols)
        gap = (12 if rows_n > 5 else 16) * unit
        cg = 18 * unit
        cw = (width - 2 * pad - cg * (cols - 1)) / cols
        rh = min((room - gap * (rows_n - 1)) / rows_n, (170 if tall else 138) * unit)
        # every row in the same letters: the longest price and the longest name decide
        p_size = min([_fit(scratch, str(i.get("price") or ""), cw * (.33 if cols == 1 else .26), rh * .4, 14) for i in items])
        p_w = max(_bounds(scratch, str(i.get("price") or ""), p_size)[0] for i in items)
        y0 = mid_top + max(0, (room - rh * rows_n - gap * (rows_n - 1)) / 2)
        for index, item in enumerate(items):
            col, row = index // rows_n, index % rows_n
            x, yy = pad + col * (cw + cg), y0 + row * (rh + gap)
            _card(img, (x, yy, x + cw, yy + rh), rh * .3, CREAM, shade=45)
            key = art(item.get("art"))
            pic = min(rh * .84, cw * .24) if key else 0
            _put(img, key, x + 14 * unit + pic / 2, yy + rh / 2, pic)
            price = str(item.get("price") or "")
            size = p_size
            pw = p_w + 28 * unit if price else 0
            if price:
                _card(img, (x + cw - pw - 10 * unit, yy + rh * .14, x + cw - 10 * unit, yy + rh * .86), rh * .24, pill,
                      shade=0)
                _, t, b = _bounds(scratch, price, size)
                _text(draw, x + cw - pw / 2 - 10 * unit, yy + (rh - (b - t)) / 2, price, size, WHITE, anchor="m")
            nx = x + pic + (30 if key else 26) * unit
            size, rows = _block(scratch, item["name"], cw - pw - pic - 50 * unit, rh * .36, 2, 14)
            ty = yy + (rh - len(rows) * size * 1.05) / 2
            for r in rows:
                _, t, b = _bounds(scratch, r, size)
                _text(draw, nx, ty + (size * 1.05 - (b - t)) / 2, r, size, INK)
                ty += size * 1.05
    else:
        show = (own or festive)[:3]
        if show:
            big = min(room * .96, width * (.62 if len(show) == 1 else .46), 560 * unit)
            cy = mid_top + room / 2
            if len(show) > 1:
                _put(img, show[1], width / 2 - big * .72, cy + big * .16, big * .62, 6)
            if len(show) > 2:
                _put(img, show[2], width / 2 + big * .72, cy + big * .16, big * .62, -6)
            _put(img, show[0], width / 2, cy, big)

    # --- sentences, the festival beside them, the foot ---
    foot_top = height - footer_h
    if stand:
        low = foot_top - stand_size * .45
        gap_x = stand_size * .5 + 18 * unit
        _put(img, stand[0], gap_x, low, stand_size)
        if len(stand) > 1:
            _put(img, stand[-1], width - gap_x, low, stand_size, flip=True)
        if tall and len(stand) > 2:
            _put(img, stand[1], width / 2, low, stand_size * .92)
    yy = (mid_bottom + 10 * unit) if tall else foot_top - lines_h - 6 * unit
    if tall and not stand:
        yy = foot_top - lines_h - 14 * unit
    if tall and stand:
        yy = foot_top - stand_size * .95 - lines_h - 6 * unit
    for size, rows in words:
        for row in rows:
            _text(draw, width / 2, yy, row, size, WHITE, anchor="m", shadow=dark)
            yy += size * step
    draw.rectangle([0, foot_top, width, height], fill=dark)
    draw.rectangle([0, foot_top, width, foot_top + max(2, int(5 * unit))], fill=gold)
    if footer:
        size, rows = _block(scratch, footer, width - 2 * pad, 38 * unit, 1, 20)
        _, t, b = _bounds(scratch, rows[0] if rows else "", size)
        if rows:
            _text(draw, width / 2, foot_top + 5 * unit + (70 * unit - (b - t)) / 2, rows[0], size, WHITE, anchor="m")
    _text(draw, width / 2, height - 34 * unit, "Made with ASKODOX", int(21 * unit), _mix(gold, WHITE, .4), anchor="m")

    if poster.get("badge"):
        # the sticker keeps to the top corner of the middle, clear of the words above it
        r = 92 * unit
        bx, by = width - r - 12 * unit, mid_top + r * .42
        _seal(img, bx, by, r, gold, WHITE)
        size, rows = _block(scratch, poster["badge"], r * 1.45, 46 * unit, 2, 14)
        ty = by - len(rows) * size * .5
        for row in rows:
            _, t, b = _bounds(scratch, row, size)
            _text(draw, bx, ty + (size - (b - t)) / 2, row, size, dark, anchor="m")
            ty += size
    out = io.BytesIO()
    img.convert("RGB").save(out, format="PNG")
    return out.getvalue()


def picture_list() -> str:
    """The names the model may pick from."""
    return ", ".join(art_keys())

