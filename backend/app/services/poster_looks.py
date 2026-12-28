"""The looks of a poster (owner phone test 2026-12-28: "even when I ask for a good one it makes some small thing").

``poster_file`` writes the words, ``poster_draw`` holds the letters and the shapes, this file puts them together as
finished pictures -- still no image AI and no cost:
- ``royal``: a wish. A night sky / a festive scene, gold letters with depth, a gold frame, the shop's own name plate.
- ``bright``: things on sale. A strong colour on top, the goods on a light sheet with big prices.
- ``gold``: the same two on black and gold, for "premium" or a second try.
- ``classic``: the older one (``poster_draw._classic``).
Any look takes any words, any kind of business and any size. "Make it better / another one" = the next look
(``after``). A new scene = one row in ``SCENES``."""
from __future__ import annotations

import io
import math
import random
from datetime import date
from typing import Any

from app.services import poster_draw as d

LOOKS = ("royal", "bright", "gold", "classic")
_WITH_GOODS, _WORDS_ONLY = ("bright", "gold", "classic"), ("royal", "gold", "bright")
# What stands behind a wish: fireworks in the sky, and the ground under the pictures.
SCENES: dict[str, tuple[bool, str]] = {
    "new_year": (True, "city"), "diwali": (True, "lamps"), "opening": (True, "stage"), "birthday": (True, "stage"),
    "independence": (True, "city"), "event": (True, "stage"), "sankranti": (False, "hills"), "onam": (False, "hills"),
    "ugadi": (False, "hills"), "ramzan": (False, "city"), "christmas": (False, "snow"), "wedding": (True, "stage"),
}
GOLD = ((255, 247, 200), (255, 214, 98), (222, 146, 30), (255, 226, 130))
SILVER = ((255, 255, 255), (244, 246, 252), (206, 214, 232), (255, 255, 255))


def look_of(poster: dict[str, Any]) -> str:
    """The look asked for, when it can show these words; else goods with a price = bright, words only = royal."""
    fits = _WITH_GOODS if poster.get("items") else _WORDS_ONLY
    asked = str(poster.get("look") or "")
    return asked if asked in fits else fits[0]


def after(poster: dict[str, Any]) -> str:
    """The next look, for "better" / "another one"."""
    fits = _WITH_GOODS if poster.get("items") else _WORDS_ONLY
    return fits[(fits.index(look_of(poster)) + 1) % len(fits)]


# ---------------------------------------------------------------- paint


def _fade(width: int, height: int, stops) -> Any:
    from PIL import Image

    strip = Image.new("RGB", (1, 96))
    for y in range(96):
        t = y / 95 * (len(stops) - 1)
        i = min(int(t), len(stops) - 2)
        strip.putpixel((0, y), d._mix(stops[i], stops[i + 1], t - i))
    return strip.resize((max(1, width), max(1, height)), Image.BICUBIC)


def _lit(width: int, height: int, inner, outer, centre: tuple[float, float], reach: float) -> Any:
    """A ground that is light at ``centre`` and deep at the edges."""
    from PIL import Image

    w, h = 72, max(8, int(72 * height / width))
    small = Image.new("RGB", (w, h))
    for y in range(h):
        for x in range(w):
            far = math.hypot((x / w - centre[0]), (y / h - centre[1]) * height / width) / reach
            small.putpixel((x, y), d._mix(inner, outer, min(1.0, far) ** 1.15))
    return small.resize((width, height), Image.BICUBIC)


def _metal(img, cx: float, y: float, text: str, size: int, stops=GOLD, side=(120, 60, 8), dark=(20, 8, 4), depth: float = .06) -> int:
    """One line of big letters that look cut out of metal: depth below, a dark edge, a shine from the top. Returns the ink height."""
    from PIL import Image, ImageDraw, ImageFilter

    probe = ImageDraw.Draw(Image.new("L", (4, 4)))
    w, top, bottom = d._bounds(probe, text, size)
    pad = int(size * .3) + 8
    box = (w + 2 * pad, bottom - top + 2 * pad)

    def mask(stroke: int):
        layer = Image.new("L", box, 0)
        md, at = ImageDraw.Draw(layer), float(pad)
        for part, face in d._runs(text):
            font = d._font(size, face)
            md.text((at, pad - top), part, font=font, fill=255, anchor="ls", stroke_width=stroke, stroke_fill=255)
            at += md.textlength(part, font=font)
        return layer

    ink, edge = mask(0), mask(max(2, size // 22))
    x0, y0, deep = int(cx - box[0] / 2), int(y - pad), max(2, int(size * depth))
    soft = edge.filter(ImageFilter.GaussianBlur(size * .07)).point(lambda v: int(v * .6))
    img.paste(Image.new("RGB", box, dark), (x0, y0 + deep + int(size * .05)), soft)
    for step in range(deep, 0, -1):
        img.paste(Image.new("RGB", box, d._mix(side, dark, step / deep * .55)), (x0, y0 + step), edge)
    img.paste(Image.new("RGB", box, d._mix(side, dark, .25)), (x0, y0), edge)
    face_ = Image.new("RGB", box)
    face_.paste(_fade(box[0], bottom - top, stops), (0, pad))
    img.paste(face_, (x0, y0), ink)
    return bottom - top


def _burst(img, cx: float, cy: float, r: float, colour, rnd: random.Random) -> None:
    """One firework, drawn double size so its lines are smooth."""
    from PIL import Image, ImageDraw, ImageFilter

    s = int(r * 2) + 8
    layer = Image.new("L", (s * 2, s * 2), 0)
    ld = ImageDraw.Draw(layer)
    for ring, count in ((1.0, 26), (.68, 18), (.38, 12)):
        for i in range(count):
            a = 2 * math.pi * (i + rnd.random() * .5) / count
            end, start = r * ring * (.86 + rnd.random() * .14) * 2, r * ring * .45 * 2
            x, y = s + end * math.cos(a), s + end * math.sin(a) + end * .05
            ld.line([(s + start * math.cos(a), s + start * math.sin(a)), (x, y)], fill=int(150 * ring + 60), width=max(2, int(r * .022)))
            dot = max(3, r * .036)
            ld.ellipse([x - dot, y - dot, x + dot, y + dot], fill=255)
    small = layer.resize((s, s), Image.LANCZOS)
    at = (int(cx - s / 2), int(cy - s / 2))
    glow = small.filter(ImageFilter.GaussianBlur(r * .1)).point(lambda v: min(255, int(v * 1.5)))
    img.paste(Image.new("RGB", (s, s), colour), at, glow)
    img.paste(Image.new("RGB", (s, s), d._mix(colour, d.WHITE, .55)), at, small)


def _sparkle(img, colour, rnd: random.Random, count: int, top: float, bottom: float, big: float) -> None:
    """Soft round lights far away and small sharp ones."""
    from PIL import Image, ImageDraw, ImageFilter

    w, h = img.size
    far = Image.new("L", (w // 4, h // 4), 0)
    fd = ImageDraw.Draw(far)
    for _ in range(count):
        x, y, r = rnd.random() * w / 4, (top + rnd.random() * (bottom - top)) / 4, (big * (.4 + rnd.random() * .6)) / 4
        fd.ellipse([x - r, y - r, x + r, y + r], fill=rnd.randint(22, 62))
    img.paste(Image.new("RGB", img.size, colour), (0, 0), far.filter(ImageFilter.GaussianBlur(1.2)).resize((w, h), Image.BICUBIC))
    near = Image.new("L", (w, h), 0)
    nd = ImageDraw.Draw(near)
    for _ in range(count * 3):
        x, y, r = rnd.random() * w, top + rnd.random() * (bottom - top), 1 + rnd.random() * big * .05
        nd.ellipse([x - r, y - r, x + r, y + r], fill=rnd.randint(110, 240))
    img.paste(Image.new("RGB", img.size, d._mix(colour, d.WHITE, .5)), (0, 0), near)


def _ground_line(img, kind: str, y: float, theme, unit: float, rnd: random.Random) -> None:
    """What the pictures stand on, from ``y`` down to the bottom."""
    from PIL import Image, ImageDraw, ImageFilter

    top, bottom, gold, dark, _ = theme
    w, h = img.size
    dr = ImageDraw.Draw(img)
    if kind == "city":
        for depth, tall, shade in ((0, 230, .34), (1, 150, .72)):
            x, colour = -20 * unit, d._mix(d._mix(top, bottom, .5), dark, shade)
            while x < w:
                bw, bh = (56 + rnd.random() * 74) * unit, (tall * .45 + rnd.random() * tall * .55) * unit
                dr.rectangle([x, y - bh, x + bw, h], fill=colour)
                if rnd.random() < .3:
                    dr.rectangle([x + bw * .46, y - bh - 26 * unit, x + bw * .54, y - bh], fill=colour)
                step = 17 * unit
                for col in range(1, int(bw / step)):
                    for row in range(1, int(bh / step)):
                        if rnd.random() < (.34 if depth else .2):
                            wx, wy = x + col * step - 3 * unit, y - bh + row * step
                            dr.rectangle([wx, wy, wx + 6 * unit, wy + 8 * unit], fill=d._mix(colour, gold, .75 if depth else .4))
                x += bw + rnd.random() * 10 * unit
    elif kind == "hills":
        for lift, colour in ((120, d._mix(bottom, (40, 120, 60), .5)), (56, d._mix(dark, (30, 96, 44), .55))):
            pts = [(0, h)] + [(x, y - lift * unit * (.55 + .45 * math.sin(x / w * math.pi * 2.3 + lift))) for x in range(0, w + 12, 12)] + [(w, h)]
            dr.polygon(pts, fill=colour)
    elif kind == "snow":
        pts = [(0, h)] + [(x, y - 40 * unit * (1 + math.sin(x / w * math.pi * 2))) for x in range(0, w + 12, 12)] + [(w, h)]
        dr.polygon(pts, fill=(236, 242, 252))
    else:  # a lit stage
        disc = Image.new("L", (w // 4, h // 4), 0)
        ImageDraw.Draw(disc).ellipse([w * .06 / 4, (y - 70 * unit) / 4, w * .94 / 4, (y + 90 * unit) / 4], fill=170)
        img.paste(Image.new("RGB", img.size, d._mix(top, gold, .55)), (0, 0), disc.filter(ImageFilter.GaussianBlur(6 * unit)).resize((w, h), Image.BICUBIC))
    if kind == "lamps":
        n = 7
        for i in range(n):
            d._put(img, "lamp", (i + .5) * w / n, y + 6 * unit, 118 * unit)


def _frame(img, colour, unit: float) -> None:
    """Two thin gold lines with a flower in each corner."""
    from PIL import Image, ImageDraw

    w, h = img.size
    layer = Image.new("RGBA", (w * 2, h * 2), (0, 0, 0, 0))
    dr = ImageDraw.Draw(layer)
    a, b, corner = 26 * unit * 2, 38 * unit * 2, 92 * unit * 2
    dr.rounded_rectangle([a, a, w * 2 - a, h * 2 - a], radius=26 * unit * 2, outline=(*colour, 255), width=int(5 * unit) * 2)
    dr.rounded_rectangle([b, b, w * 2 - b, h * 2 - b], radius=18 * unit * 2, outline=(*colour, 150), width=max(2, int(1.6 * unit) * 2))
    for cx, sx in ((a, 1), (w * 2 - a, -1)):
        for cy, sy in ((a, 1), (h * 2 - a, -1)):  # a curl of leaves along both edges, a small diamond in the corner
            for i in range(1, 5):
                long, thin = corner * (.3 - i * .045), corner * (.1 - i * .012)
                for ex, ey, turn in ((cx + sx * corner * .36 * i, cy + sy * corner * .1, 0), (cx + sx * corner * .1, cy + sy * corner * .36 * i, 1)):
                    lw, lh = (long, thin) if not turn else (thin, long)
                    dr.ellipse([ex - lw, ey - lh, ex + lw, ey + lh], fill=(*d._mix(colour, d.WHITE, .3 if i % 2 else 0), 255))
            r, ox, oy = corner * .2, cx + sx * corner * .1, cy + sy * corner * .1
            dr.polygon([(ox - r, oy), (ox, oy - r), (ox + r, oy), (ox, oy + r)], fill=(*d._mix(colour, d.WHITE, .45), 255))
    small = layer.resize((w, h), Image.LANCZOS)
    img.paste(small, (0, 0), small)


# ---------------------------------------------------------------- the shop


def _contacts(poster: dict[str, Any]) -> list[tuple[str, str]]:
    """(picture, words) of the shop's own phone, place and link; the free footer words when there are none."""
    out = [("mobile_phone", poster.get("phone") or ""), ("location", poster.get("address") or ""), ("globe", poster.get("link") or "")]
    kept = [(k, v) for k, v in out if v]
    if poster.get("footer"):
        kept.append(("", poster["footer"]))
    return kept


def _strip_height(poster: dict[str, Any], unit: float, tall: bool) -> float:
    rows = len(_strip_rows(poster))
    return ((62 if tall else 56) * rows + 46) * unit if rows else 50 * unit


def _strip_rows(poster: dict[str, Any]) -> list[list[tuple[str, str]]]:
    """Short ones share a line, a long address has its own."""
    rows: list[list[tuple[str, str]]] = []
    for one in _contacts(poster):
        if rows and len(rows[-1]) == 1 and len(rows[-1][0][1]) + len(one[1]) <= 34:
            rows[-1].append(one)
        else:
            rows.append([one])
    return rows[:3]


def _strip(img, poster: dict[str, Any], theme, unit: float, tall: bool) -> None:
    from PIL import ImageDraw

    w, h = img.size
    dr = ImageDraw.Draw(img)
    gold, dark = theme[2], theme[3]
    high = _strip_height(poster, unit, tall)
    dr.rectangle([0, h - high, w, h], fill=dark)
    dr.rectangle([0, h - high, w, h - high + max(2, 5 * unit)], fill=gold)
    step, y = (62 if tall else 56) * unit, h - high + 12 * unit
    for row in _strip_rows(poster):
        cell = (w - 90 * unit) / len(row)
        for i, (key, words) in enumerate(row):
            with d.quiet():
                size = d._fit(dr, words, cell - 76 * unit, 42 * unit, 18)
                wide, t, b = d._bounds(dr, words, size)
                icon = 40 * unit if d.art(key) else 0
                x = 45 * unit + cell * i + (cell - wide - icon * 1.25) / 2
                if icon:
                    d._put(img, key, x + icon / 2, y + step / 2, icon)
                d._text(dr, x + icon * 1.25, y + (step - (b - t)) / 2, words, size, d.WHITE)
        y += step
    with d.quiet():
        d._text(dr, w / 2, h - 28 * unit, "Made with ASKODOX", int(18 * unit), d._mix(dark, gold, .75), anchor="m")


def _rows_high(scratch, rows: list[str], size: int) -> list[float]:
    """The real height of each line (a Telugu letter with a sign below it is much taller than its size says)."""
    return [max(size * 1.02, d._bounds(scratch, r, size)[2] - d._bounds(scratch, r, size)[1] + size * .12) for r in rows]


def _plate_size(scratch, name: str, max_w: float, start: float, unit: float) -> tuple[int, list[str], list[float], float]:
    size, rows = d._block(scratch, name, max_w - 150 * unit, start, 2, 22)
    highs = _rows_high(scratch, rows, size)
    return size, rows, highs, sum(highs) + 30 * unit


def _plate(img, cx: float, y: float, name: str, max_w: float, start: float, theme, unit: float) -> float:
    """The shop's name on a cream ribbon with folded ends. Returns its height."""
    from PIL import Image, ImageDraw

    scratch = ImageDraw.Draw(img)
    size, rows, highs, high = _plate_size(scratch, name, max_w, start, unit)
    wide = max(d._bounds(scratch, r, size)[0] for r in rows)
    half, fold = wide / 2 + 52 * unit, 46 * unit
    s = 2
    layer = Image.new("RGBA", (int((half + fold) * 2 * s) + 4, int((high + 20 * unit) * s) + 4), (0, 0, 0, 0))
    ld, mid = ImageDraw.Draw(layer), layer.width / 2
    red, deep = theme[4], d._mix(theme[4], (0, 0, 0), .35)
    drop, hh = 14 * unit * s, high * s
    for side in (-1, 1):
        inner, outer = mid + side * (half - 26 * unit) * s, mid + side * (half + fold) * s
        ld.polygon([(inner, drop), (outer, drop), (outer - side * 22 * unit * s, drop + hh / 2), (outer, drop + hh), (inner, drop + hh)], fill=red)
        ld.polygon([(mid + side * half * s, hh), (inner, hh), (inner, hh + drop)], fill=deep)
    ld.rounded_rectangle([mid - half * s, 0, mid + half * s, hh], radius=16 * unit * s, fill=theme[2])
    b = 4 * unit * s
    ld.rounded_rectangle([mid - half * s + b, b, mid + half * s - b, hh - b], radius=13 * unit * s, fill=d.CREAM)
    small = layer.resize((layer.width // s, layer.height // s), Image.LANCZOS)
    shadow = small.getchannel("A").point(lambda v: int(v * .4))
    at = (int(cx - small.width / 2), int(y))
    img.paste(Image.new("RGB", small.size, (20, 6, 2)), (at[0], at[1] + int(8 * unit)), shadow)
    img.paste(small, at, small)
    ty = y + 15 * unit
    for row, step in zip(rows, highs):
        _, t, bt = d._bounds(scratch, row, size)
        d._text(ImageDraw.Draw(img), cx, ty + (step - (bt - t)) / 2, row, size, d._mix(theme[3], (30, 10, 6), .4), anchor="m")
        ty += step
    return high + 14 * unit


# ---------------------------------------------------------------- the looks


def _parts(poster: dict[str, Any]) -> tuple[dict[str, Any], tuple, float, bool]:
    width, height = d.FORMATS[poster.get("format") if poster.get("format") in d.FORMATS else "square"]
    scene = d.OCCASIONS.get(str(poster.get("occasion") or ""), d.PLAIN)
    theme = d.THEMES["black_gold" if look_of(poster) == "gold" else poster.get("theme") if poster.get("theme") in d.THEMES
                     else scene["theme"]]
    return scene, theme, width / 1080, height / width > 1.2


def _year(poster: dict[str, Any]) -> str:
    """The big year on a New Year wish; "" when the words already say one."""
    if poster.get("occasion") != "new_year":
        return ""
    words = " ".join([poster.get("headline") or "", poster.get("tagline") or "", *(poster.get("lines") or [])])
    if any(str(y) in words for y in range(2020, 2100)):
        return ""
    today = date.today()
    return str(today.year + 1 if today.month >= 7 else today.year)


def _royal(poster: dict[str, Any]) -> Any:
    from PIL import Image, ImageDraw

    look, theme, unit, tall = _parts(poster)
    width, height = d.FORMATS[poster.get("format") if poster.get("format") in d.FORMATS else "square"]
    top, bottom, gold, dark, _ = theme
    rnd = random.Random(f"{poster.get('headline')}{poster.get('occasion')}")
    fire, ground = SCENES.get(str(poster.get("occasion") or ""), (False, "stage"))
    grow = 1.18 if tall else 1.0
    scratch = ImageDraw.Draw(Image.new("RGB", (8, 8)))
    shop, head = poster.get("shop") or "", poster.get("headline") or ""
    if not head:
        head, shop = shop, ""
    strip_h = _strip_height(poster, unit, tall)
    floor = height - strip_h
    inner = width - 190 * unit

    img = _lit(width, height, d._mix(top, d.WHITE, .1), d._mix(bottom, dark, .75), (.5, .44), .8 if not tall else 1.1)
    _sparkle(img, d._mix(gold, d.WHITE, .2), rnd, 22 if not tall else 34, 0, floor * .8, 74 * unit)

    # words, top down
    y = ((78 if fire or not look["top"] else 104) if not tall else 130) * unit
    marks: list[tuple[str, float, int, str]] = []
    if poster.get("tagline"):
        with d.quiet():
            size = d._fit(scratch, poster["tagline"], inner, 42 * unit * grow)
            _, t, b = d._bounds(scratch, poster["tagline"], size)
        marks.append((poster["tagline"], y, size, "soft"))
        y += (b - t) + 20 * unit
    size, rows = d._block(scratch, head, inner, 124 * unit * grow, 2 if not tall else 3)
    for row in rows:
        _, t, b = d._bounds(scratch, row, size)
        marks.append((row, y, size, "gold"))
        y += (b - t) + 26 * unit
    if poster.get("date"):
        marks.append((poster["date"], y, int(36 * unit * grow), "soft"))
        y += 44 * unit

    # from the bottom up: the name plate, the short lines
    plate_h = 0.0
    if shop:
        plate_h = _plate_size(scratch, shop, width * .86, 62 * unit * grow, unit)[3] + 14 * unit
    low = floor - (54 * unit if not tall else 90 * unit) - plate_h
    with d.quiet():
        words = [d._block(scratch, line, inner, 44 * unit * grow, 2, 20) for line in poster.get("lines") or []]
    lines_h = sum(len(r) * s * 1.32 for s, r in words)
    mid_top, mid_bottom = y + 8 * unit, low - lines_h - (22 if words else 8) * unit
    room = max(90 * unit, mid_bottom - mid_top)
    own = [a for a in (d.art(k) for k in poster.get("art") or []) if a]
    festive = [a for a in look["art"] if d.art(a)]
    show = list(dict.fromkeys(own + festive))[:3]
    year = _year(poster)
    if not show and not year:  # words alone: they stand together in the middle, never at the two ends of an empty page
        gap = room - 40 * unit
        marks = [(row, at + gap * .45, size, kind) for row, at, size, kind in marks]
        low -= gap * .55

    if fire:
        spots = ((.16, .3, 120), (.85, .26, 132), (.3, .55, 84), (.72, .5, 92)) if not tall else ((.18, .36, 150), (.82, .3, 160), (.28, .56, 110), (.76, .52, 120))
        colours = ((255, 196, 80), (255, 110, 120), (120, 220, 255), (160, 255, 170))
        for (sx, sy, r), colour in zip(spots, colours):
            _burst(img, sx * width, sy * height, r * unit, colour, rnd)
    _ground_line(img, ground, mid_bottom - room * .08 if ground != "city" else mid_bottom, theme, unit, rnd)
    # everything under the pictures is quiet and dark, so the plate and the lines read well
    shade = Image.new("L", (1, height), 0)
    for yy in range(height):
        shade.putpixel((0, yy), int(215 * min(1.0, max(0.0, (yy - mid_bottom + 60 * unit) / (170 * unit)))))
    img.paste(Image.new("RGB", img.size, dark), (0, 0), shade.resize(img.size))
    framed = fire or not look["top"]  # a string on top or a frame around it, never both
    if not framed:
        d._top_line(img, look["top"], theme, unit)

    # the picture of the day
    cx = width / 2
    if year and room > 150 * unit:
        y_size = d._fit(scratch, year, width * .72, min(room * .92, 330 * unit * grow))
        _, t, b = d._bounds(scratch, year, y_size)
        at = mid_top + (room - (b - t)) * .42
        _metal(img, cx, at, year, y_size, GOLD, (150, 76, 10), dark, .09)
        side = min(room * .62, 210 * unit * grow)
        for key, sx in zip(show, (.13, .87)):
            d._put(img, key, width * sx, mid_bottom - side * .42, side, flip=sx > .5)
    elif show:
        big = min(room * 1.04, width * .56)
        side = min(big * .66, width * .3)
        for key, sx, flip in zip(show[1:], (.19, .81), (False, True)):
            d._put(img, key, width * sx, mid_bottom - side * .47, side, flip=flip)
        d._put(img, show[0], cx, mid_bottom - big * .5, big)
    if look["sky"] and not fire:
        d._put(img, look["sky"], 132 * unit, mid_top + 40 * unit, 128 * unit, 12)
        d._put(img, look["sky"], width - 132 * unit, mid_top + 10 * unit, 104 * unit, -14, True)

    dr = ImageDraw.Draw(img)
    for row, at, size, kind in marks:
        if kind == "gold":
            _metal(img, cx, at, row, size, GOLD, (134, 66, 10), dark)
        else:
            with d.quiet():
                d._text(dr, cx, at, row, size, d.CREAM, anchor="m", shadow=dark)
    at = low - lines_h - 4 * unit
    for size, rows in words:
        for row in rows:
            with d.quiet():
                d._text(dr, cx, at, row, size, d.WHITE, anchor="m", shadow=dark)
            at += size * 1.32
    _strip(img, poster, theme, unit, tall)
    if shop:
        _plate(img, cx, floor - (54 * unit if not tall else 90 * unit) - plate_h + 14 * unit, shop, width * .86, 62 * unit * grow, theme, unit)
    if framed:
        _frame_above(img, d._mix(gold, (190, 120, 30), .25), unit, floor)
    if poster.get("badge"):
        _badge(img, poster["badge"], width - 150 * unit, mid_top + 60 * unit, 88 * unit, theme)
    return img


def _frame_above(img, colour, unit: float, floor: float) -> None:
    """The gold frame around the picture, ending where the shop's strip begins."""
    part = img.crop((0, 0, img.width, int(floor)))
    _frame(part, colour, unit)
    img.paste(part, (0, 0))


def _badge(img, words: str, cx: float, cy: float, r: float, theme) -> None:
    from PIL import ImageDraw

    dr = ImageDraw.Draw(img)
    d._seal(img, cx, cy, r, theme[4], d.WHITE)
    size, rows = d._block(dr, words, r * 1.42, r * .5, 2, 14)
    ty = cy - len(rows) * size * .52
    for row in rows:
        _, t, b = d._bounds(dr, row, size)
        d._text(dr, cx, ty + (size * 1.04 - (b - t)) / 2, row, size, d.WHITE, anchor="m")
        ty += size * 1.04


def _goods_card(img, item: dict[str, Any], box, theme, unit: float) -> None:
    """One thing on sale: its picture on a coloured disc, its name, its price on a full-width band."""
    from PIL import ImageDraw

    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    top, bottom, gold, dark, pill = theme
    dr = ImageDraw.Draw(img)
    d._card(img, box, 30 * unit, d.WHITE, d._mix(gold, d.WHITE, .25), 3 * unit, 60)
    key, price = d.art(item.get("art")), str(item.get("price") or "")
    if h < w * .8:  # a wide, low card: picture left, words right
        disc = min(h * .8, w * .4)
        if key:
            _disc(img, x0 + 20 * unit + disc / 2, y0 + h / 2, disc / 2, theme)
            d._put(img, key, x0 + 20 * unit + disc / 2, y0 + h / 2, disc * .86)
        tx = x0 + (disc + 40 * unit if key else 24 * unit)
        tw = x1 - 20 * unit - tx
        band = min(h * .44, 140 * unit) if price else 0
        size, rows = d._block(dr, item["name"], tw, min(h * .3, 88 * unit), 2, 16)
        while size > 16 and len(rows) * size * 1.12 + band + 10 * unit > h * .92:
            size -= 2
            rows = d._wrap(dr, item["name"], size, tw)[:2]
        total = len(rows) * size * 1.12 + band + (10 * unit if price else 0)
        ty = y0 + (h - total) / 2
    else:
        band = min(h * .24, 108 * unit) if price else 0
        size, rows = d._block(dr, item["name"], w - 28 * unit, min(h * .15, 60 * unit), 2, 16)
        names = len(rows) * size * 1.12
        disc = min(h - band - names - 52 * unit, w * .82) if key else 0
        if key:
            _disc(img, (x0 + x1) / 2, y0 + 18 * unit + disc / 2, disc / 2, theme)
            d._put(img, key, (x0 + x1) / 2, y0 + 18 * unit + disc / 2, disc * .9)
        tx, tw = x0 + 14 * unit, w - 28 * unit
        ty = y0 + 18 * unit + disc + (h - 18 * unit - disc - names - band - 24 * unit) / 2 if key else y0 + (h - names - band) / 2
    for row in rows:
        _, t, b = d._bounds(dr, row, size)
        d._text(dr, tx + tw / 2, ty + (size * 1.12 - (b - t)) / 2, row, size, d.INK, anchor="m")
        ty += size * 1.12
    if price:
        ty += 10 * unit
        d._card(img, (tx, ty, tx + tw, ty + band), band * .34, pill, shade=0)
        d._price(dr, tx + tw / 2, ty + band / 2, price, tw * .88, band * .72, d.WHITE)


def _disc(img, cx: float, cy: float, r: float, theme) -> None:
    from PIL import Image, ImageDraw

    s = int(r * 2)
    if s < 8:
        return
    mask = Image.new("L", (s * 2, s * 2), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, s * 2 - 1, s * 2 - 1], fill=255)
    img.paste(_fade(s, s, (d._mix(theme[2], d.WHITE, .55), d._mix(theme[0], d.WHITE, .55))), (int(cx - r), int(cy - r)), mask.resize((s, s), Image.LANCZOS))


def _bright(poster: dict[str, Any]) -> Any:
    from PIL import Image, ImageDraw

    look, theme, unit, tall = _parts(poster)
    width, height = d.FORMATS[poster.get("format") if poster.get("format") in d.FORMATS else "square"]
    top, bottom, gold, dark, pill = theme
    grow = 1.18 if tall else 1.0
    items = list(poster.get("items") or [])
    scratch = ImageDraw.Draw(Image.new("RGB", (8, 8)))
    shop, head = poster.get("shop") or "", poster.get("headline") or ""
    if not head:
        head, shop = shop, ""
    strip_h = _strip_height(poster, unit, tall)
    floor, pad, cx = height - strip_h, 48 * unit, width / 2

    y = (100 if look["top"] else 44) * unit + (30 * unit if tall else 0)
    plate_y = y
    if shop:
        y += _plate_size(scratch, shop, width * .88, 58 * unit * grow, unit)[3] + 34 * unit
    start = (122 if len(items) <= 4 else 92) * unit * grow
    side_w = 232 * unit if poster.get("badge") else 0
    size, rows = d._block(scratch, head, width - 2 * pad - side_w, start, 2)
    one = d._fit(scratch, head, width - 2 * pad - side_w, start)
    if len(rows) > 1 and one >= start * .62:
        size, rows = one, [head]
    head_marks = []
    for row in rows:
        _, t, b = d._bounds(scratch, row, size)
        head_marks.append((row, y))
        y += (b - t) + 22 * unit
    under = [w for w in (poster.get("tagline") or "", poster.get("date") or "") if w]
    under_marks = []
    with d.quiet():
        for words_ in under:
            u_size = d._fit(scratch, words_, width - 2 * pad, 38 * unit * grow)
            _, t, b = d._bounds(scratch, words_, u_size)
            under_marks.append((words_, y, u_size))
            y += (b - t) + 16 * unit
        lines = [d._block(scratch, line, width - 2 * pad - 40 * unit, 42 * unit * grow, 2, 20) for line in poster.get("lines") or []]
    lines_h = sum(len(r) * s * 1.36 for s, r in lines) + (12 * unit if lines else 0)
    sheet = y + 26 * unit

    img = d._ground(width, height, theme, (cx, sheet * .62), max(260 * unit, sheet * .7))
    # the light sheet the goods stand on: its top edge is one soft curve
    curve = Image.new("L", (width * 2, height * 2), 0)
    ImageDraw.Draw(curve).ellipse([-width * .5, (sheet - 26 * unit) * 2, width * 2.5, (sheet + height * 1.6) * 2], fill=255)
    ImageDraw.Draw(curve).rectangle([0, (sheet + 130 * unit) * 2, width * 2, height * 2], fill=255)
    curve = curve.resize((width, height), Image.LANCZOS)
    gold_edge = Image.new("RGB", img.size, gold)
    img.paste(gold_edge, (0, -int(9 * unit)), curve)
    rich = look_of(poster) == "gold"
    sheet_ink = d._mix(gold, d.WHITE, .3) if rich else d._mix(bottom, dark, .6)
    img.paste(_fade(width, height, (top, bottom, dark) if rich else (d.CREAM, d.CREAM, d._mix(d.CREAM, gold, .35))), (0, 0), curve)
    if look["top"]:
        d._top_line(img, look["top"], theme, unit)
    dr = ImageDraw.Draw(img)
    if shop:
        _plate(img, cx, plate_y, shop, width * .88, 58 * unit * grow, theme, unit)
    for row, at in head_marks:
        _metal(img, cx - side_w * .5, at, row, size, SILVER if d._mix(top, gold, .5)[0] > 235 else GOLD, d._mix(dark, (0, 0, 0), .2), dark, .05)
    with d.quiet():
        for words_, at, u_size in under_marks:
            d._text(dr, cx, at, words_, u_size, d.WHITE, anchor="m", shadow=dark)

    mid_top, mid_bottom = sheet + (42 if len(items) > 1 else 20) * unit, floor - lines_h - 26 * unit
    room = max(80 * unit, mid_bottom - mid_top)
    own = [a for a in (d.art(k) for k in poster.get("art") or []) if a]
    if len(items) == 1:
        _one_item(img, items[0], own, (pad, mid_top, width - pad, mid_bottom), theme, unit, tall, [a for a in look["art"] if d.art(a)],
                  sheet_ink)
    elif 2 <= len(items) <= 4:
        cols = 1 if tall and len(items) == 3 else len(items) if len(items) <= 3 and not tall else 2
        rows_n, gap = -(-len(items) // cols), 24 * unit
        cw = (width - 2 * pad - gap * (cols - 1)) / cols
        ch = min((room - gap * (rows_n - 1)) / rows_n, cw * 1.42 if cols > 1 else 360 * unit)
        y0 = mid_top + (room - ch * rows_n - gap * (rows_n - 1)) / 2
        for index, item in enumerate(items):
            col, row = index % cols, index // cols
            in_row = min(cols, len(items) - row * cols)
            x = (width - in_row * cw - (in_row - 1) * gap) / 2 + col * (cw + gap)
            _goods_card(img, item, (x, y0 + row * (ch + gap), x + cw, y0 + row * (ch + gap) + ch), theme, unit)
    elif items:
        _rate_board(img, items, (pad, mid_top, width - pad, mid_bottom), theme, unit, tall)
    else:
        show = list(dict.fromkeys(own + [a for a in look["art"] if d.art(a)]))[:3]
        if show:
            big = min(room * 1.0, width * .5)
            for key, sx, flip in zip(show[1:], (.18, .82), (False, True)):
                d._put(img, key, width * sx, mid_bottom - big * .34, big * .66, flip=flip)
            _disc(img, cx, mid_bottom - big * .52, big * .5, theme)
            d._put(img, show[0], cx, mid_bottom - big * .52, big * .9)
    at = mid_bottom + 18 * unit
    for l_size, l_rows in lines:
        for row in l_rows:
            with d.quiet():
                d._text(dr, cx, at, row, l_size, sheet_ink, anchor="m")
            at += l_size * 1.36
    _strip(img, poster, theme, unit, tall)
    if poster.get("badge"):
        _badge(img, poster["badge"], width - 128 * unit, (head_marks[0][1] + sheet) / 2 - 14 * unit, 104 * unit, theme)
    return img


def _one_item(img, item, own, box, theme, unit: float, tall: bool, festive: list[str],
              ink) -> None:
    """One thing on sale fills the sheet: a big picture on a disc, its name and a big price."""
    from PIL import ImageDraw

    x0, y0, x1, y1 = box
    dr = ImageDraw.Draw(img)
    hero = d.art(item.get("art")) or (own[0] if own else "")
    price, name, w, h = str(item.get("price") or ""), item["name"], x1 - x0, y1 - y0
    if tall:
        disc = min(h * .56, w * .8) if hero else 0
        cx, cy, tx, tw, ty = x0 + w / 2, y0 + disc / 2, x0, w, y0 + disc + 24 * unit
        th = y1 - ty
    else:
        disc = min(h * .98, w * .47) if hero else 0
        cx, cy = x0 + 20 * unit + disc / 2, y0 + h / 2
        tx = x0 + (disc + 56 * unit if hero else 0)
        tw, ty, th = x1 - tx, y0, h
    if hero:
        _disc(img, cx, cy, disc / 2, theme)
        d._put(img, hero, cx, cy, disc * .92)
    size, rows = d._block(dr, name, tw, (92 if tall else 84) * unit, 2, 24)
    names = len(rows) * size * 1.14
    seal = min((th - names - 20 * unit) / 2.05, tw * .42, 200 * unit) if price else 0
    at = ty + (th - names - seal * 2.05) / 2
    for row in rows:
        _, t, b = d._bounds(dr, row, size)
        d._text(dr, tx + tw / 2, at + (size * 1.14 - (b - t)) / 2, row, size, ink, anchor="m")
        at += size * 1.14
    if price:
        sy = at + seal * 1.05 + 10 * unit
        d._seal(img, tx + tw / 2, sy, seal, theme[4], d.WHITE)
        d._price(dr, tx + tw / 2, sy, price, seal * 1.5, seal * .86, d.WHITE)
        for key, side in zip([a for a in festive if a != hero][:2], (-1, 1)):
            room = tw / 2 - seal * 1.1
            if room > 120 * unit:
                d._put(img, key, tx + tw / 2 + side * (seal * 1.1 + room * .5), sy + seal * .45, min(room * .95, 170 * unit), flip=side > 0)


def _rate_board(img, items, box, theme, unit: float, tall: bool) -> None:
    """Five or more: a rate board. The same letters on every row, dots from the name to the price."""
    from PIL import ImageDraw

    x0, y0, x1, y1 = box
    dr = ImageDraw.Draw(img)
    cols = 2 if len(items) > (9 if tall else 6) else 1
    rows_n, gap, cg = -(-len(items) // cols), (10 if len(items) > 9 else 14) * unit, 20 * unit
    cw = (x1 - x0 - cg * (cols - 1)) / cols
    rh = min((y1 - y0 - gap * (rows_n - 1)) / rows_n, (150 if tall else 116) * unit)
    prices = [str(i.get("price") or "") for i in items]
    stacked = cols == 2 and rh > 62 * unit  # "₹30" with "/ kg" under it: more room for the name
    heads = [p.partition("/")[0].strip() if stacked else p for p in prices]
    p_size = min(d._fit(dr, p, cw * (.36 if cols == 1 else .3), rh * .44, 14) for p in heads)
    p_w = max(d._bounds(dr, p, p_size)[0] for p in heads) + (6 * unit if stacked else 0)
    start = y0 + max(0, (y1 - y0 - rh * rows_n - gap * (rows_n - 1)) / 2)
    pictured = any(d.art(i.get("art")) for i in items)
    room = cw - p_w - (rh * .96 if pictured else 0) - 74 * unit
    n_size = max(16, min(d._block(dr, i["name"], room, rh * .44, 1 if rh < 70 * unit else 2, 16)[0] for i in items))
    for index, item in enumerate(items):
        x, y = x0 + (index // rows_n) * (cw + cg), start + (index % rows_n) * (rh + gap)
        d._card(img, (x, y, x + cw, y + rh), rh * .28, d.WHITE, d._mix(theme[2], d.WHITE, .35), 2 * unit, 40)
        nx = x + 22 * unit
        if pictured:
            key = d.art(item.get("art"))
            _disc(img, x + rh * .55, y + rh / 2, rh * .42, theme)
            d._put(img, key, x + rh * .55, y + rh / 2, rh * .74)
            nx = x + rh * 1.12
        price = prices[index]
        if price:
            bx = x + cw - p_w - 40 * unit
            d._card(img, (bx, y + rh * .13, x + cw - 12 * unit, y + rh * .87), rh * .22, theme[4], shade=0)
            if stacked:
                d._price(dr, (bx + x + cw - 12 * unit) / 2, y + rh / 2, price, p_w + 8 * unit, p_size, d.WHITE)
            else:
                _, t, b = d._bounds(dr, price, p_size)
                d._text(dr, (bx + x + cw - 12 * unit) / 2, y + (rh - (b - t)) / 2, price, p_size, d.WHITE, anchor="m")
        rows = d._wrap(dr, item["name"], n_size, room)[:2]
        ty = y + (rh - len(rows) * n_size * 1.06) / 2
        for row in rows:
            wide, t, b = d._bounds(dr, row, n_size)
            d._text(dr, nx, ty + (n_size * 1.06 - (b - t)) / 2, row, n_size, d.INK)
            ty += n_size * 1.06
        if price and len(rows) == 1:
            for dot in range(int(nx + wide + 16 * unit), int(bx - 12 * unit), max(8, int(14 * unit))):
                dr.ellipse([dot, y + rh * .6, dot + 4 * unit, y + rh * .6 + 4 * unit], fill=d._mix(theme[2], d.INK, .25))


def build_png(poster: dict[str, Any]) -> bytes:
    img = (_bright if poster.get("items") or look_of(poster) == "bright" else _royal)(poster)
    out = io.BytesIO()
    img.convert("RGB").save(out, format="PNG")
    return out.getvalue()
