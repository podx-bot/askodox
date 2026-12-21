"""Real scenes for the picture stories (owner 2026-12-16 on a rainbow lesson: "an experiment must be SHOWN, deeper than
these pictures" -- three cards joined by lines). The model only says WHAT stands WHERE (a bowl half full of water, a
mirror leaning in it, a ray from the sun bending and opening into seven colours on the wall); every thing is drawn
here by code, so it always looks like the thing. Data from the model, never code: unknown kinds are dropped.

Canvas: 100 wide, 75 high, (0, 0) = top left; x, y = the MIDDLE of a thing, s = its width. No per-subject drawing:
the kinds are everyday things, lab things and lines of light / force / flow that any subject uses."""
from __future__ import annotations

import io
import math
import re
from typing import Any, Callable

from app.services import diagram_file

W, H = 1080, 810
_Z = 2  # drawn double size, then made smaller = smooth edges
U = W * _Z / 100.0  # one unit in pixels
MAX_ITEMS = 26

INK = (43, 26, 11)
COLORS = {"red": (224, 52, 48), "orange": (245, 134, 32), "yellow": (248, 200, 40), "green": (52, 160, 78),
          "blue": (44, 120, 214), "indigo": (70, 66, 170), "violet": (146, 70, 190), "purple": (146, 70, 190),
          "pink": (236, 110, 160), "brown": (146, 94, 52), "grey": (140, 146, 152), "black": (45, 42, 40),
          "white": (255, 255, 255), "teal": (15, 118, 124), "water": (92, 176, 232), "light": (255, 206, 64)}
SEVEN = [(224, 52, 48), (245, 134, 32), (248, 206, 40), (52, 160, 78), (44, 120, 214), (70, 66, 170), (146, 70, 190)]
SETTINGS = ("outdoor", "space", "room", "lab", "ground", "sea", "plain")


def _c(name: Any, default: str) -> tuple[int, int, int]:
    return COLORS.get(str(name or "").lower(), COLORS[default])


def _dark(c: tuple[int, int, int], f: float = 0.62) -> tuple[int, int, int]:
    return tuple(int(v * f) for v in c)  # type: ignore[return-value]


def _pale(c: tuple[int, int, int], f: float = 0.55) -> tuple[int, int, int]:
    return tuple(int(v + (255 - v) * f) for v in c)  # type: ignore[return-value]


# ---------- things: each draws itself into its own (w, h) box in pixels ----------

def _sun(d, w, h, it):
    cx, cy, r = w / 2, h / 2, w * 0.27
    for i in range(12):
        a = math.pi * i / 6
        p = [(cx + math.cos(a + da) * rr, cy + math.sin(a + da) * rr) for da, rr in ((-.11, r * 1.2), (0, w * .49), (.11, r * 1.2))]
        d.polygon(p, fill=(255, 176, 32))
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 208, 52), outline=(240, 150, 20), width=int(w * .025) + 1)


def _cloud(d, w, h, it):
    c = _c(it.get("color"), "white") if it.get("color") else (222, 232, 242)
    for x, y, r in ((.28, .62, .2), (.48, .42, .28), (.72, .58, .23)):
        d.ellipse([(x - r) * w, h * y - r * w, (x + r) * w, h * y + r * w], fill=c)
    d.rounded_rectangle([w * .1, h * .58, w * .92, h * .58 + w * .24], radius=w * .12, fill=c)


def _drop(d, w, h, it):
    c = _c(it.get("color"), "water")
    cx, r, cy = w / 2, w * .4, h - w * .46
    d.polygon([(cx, h * .02), (cx - r * .93, cy - r * .36), (cx + r * .93, cy - r * .36)], fill=c)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=c)
    d.ellipse([cx - r * .6, cy - r * .3, cx - r * .2, cy + r * .35], fill=_pale(c, .7))


def _ball(d, w, h, it):
    c = _c(it.get("color"), "blue")
    d.ellipse([2, 2, w - 3, h - 3], fill=c, outline=_dark(c), width=int(w * .03) + 1)
    d.ellipse([w * .2, h * .16, w * .44, h * .38], fill=_pale(c, .6))


def _earth(d, w, h, it):
    d.ellipse([2, 2, w - 3, h - 3], fill=(58, 140, 220), outline=(24, 84, 150), width=int(w * .025) + 1)
    for p in ([(.22, .2), (.46, .14), (.52, .34), (.36, .46), (.4, .66), (.28, .74), (.2, .48)],
              [(.6, .26), (.8, .3), (.86, .52), (.7, .62), (.62, .8), (.54, .56)]):
        d.polygon([(x * w, y * h) for x, y in p], fill=(84, 178, 96))


def _planet(d, w, h, it):
    c = _c(it.get("color"), "orange")
    m = w * .18
    d.arc([0, h * .36, w, h * .64], 180, 360, fill=_dark(c), width=int(w * .04) + 1)
    d.ellipse([m, h / 2 - (w / 2 - m), w - m, h / 2 + (w / 2 - m)], fill=c, outline=_dark(c), width=int(w * .02) + 1)
    d.arc([0, h * .36, w, h * .64], 0, 180, fill=_dark(c), width=int(w * .04) + 1)


def _vessel(d, w, h, it, taper: float):
    """Bowl / glass / pot: walls, the liquid up to ``fill`` (0-1), an open top."""
    fill = min(max(_f(it.get("fill"), .6), 0), 1)
    e, wall = h * .1, int(w * .03) + 2
    top, bottom = e, h - e

    def side(y):
        t = (y - top) / (bottom - top)
        return w * taper * t * t + wall
    if fill > 0:
        y0 = bottom - (bottom - top) * .92 * fill
        ys = [y0 + (bottom - y0) * i / 14 for i in range(15)]
        pts = [(side(y), y) for y in ys] + [(w - side(y), y) for y in reversed(ys)]
        c = _c(it.get("color"), "water")
        d.polygon(pts, fill=(*_pale(c, .25), 215))
        d.ellipse([side(y0), y0 - e * .6, w - side(y0), y0 + e * .6], fill=(*_pale(c, .5), 235), outline=c, width=3)
    ys = [top + (bottom - top) * i / 16 for i in range(17)]
    d.line([(side(y) - wall / 2, y) for y in ys] + [(w - side(y) + wall / 2, y) for y in reversed(ys)], fill=(96, 112, 128),
           width=wall, joint="curve")
    d.ellipse([wall / 2, 0, w - wall / 2, 2 * e], outline=(96, 112, 128), width=wall)


def _bowl(d, w, h, it):
    _vessel(d, w, h, it, .24)


def _glass(d, w, h, it):
    _vessel(d, w, h, it, .1)


def _pot(d, w, h, it):
    c = _c(it.get("color"), "grey")
    d.rounded_rectangle([w * .12, h * .28, w * .88, h * .97], radius=w * .1, fill=c, outline=_dark(c), width=int(w * .025) + 1)
    d.rounded_rectangle([w * .07, h * .2, w * .93, h * .32], radius=h * .05, fill=_pale(c, .35), outline=_dark(c), width=int(w * .02) + 1)
    d.rounded_rectangle([w * .44, h * .06, w * .56, h * .2], radius=h * .03, fill=_dark(c))
    for x in (0, .88):
        d.rounded_rectangle([w * x, h * .42, w * (x + .12), h * .54], radius=h * .05, fill=_dark(c))


def _flask(d, w, h, it):
    c = _c(it.get("color"), "water")
    neck, base = h * .34, h * .96
    fill = min(max(_f(it.get("fill"), .5), 0), 1)

    def half(y):
        return w * .11 + (w * .36) * max(0, (y - neck) / (base - neck))
    y0 = base - (base - neck) * fill
    if fill > 0:
        d.polygon([(w / 2 - half(y0), y0), (w / 2 + half(y0), y0), (w / 2 + half(base), base), (w / 2 - half(base), base)],
                  fill=(*_pale(c, .15), 225))
    edge = int(w * .03) + 2
    d.line([(w * .39, h * .04), (w * .39, neck), (w / 2 - half(base), base), (w / 2 + half(base), base), (w * .61, neck),
            (w * .61, h * .04)], fill=(96, 112, 128), width=edge, joint="curve")
    d.line([(w * .33, h * .04), (w * .67, h * .04)], fill=(96, 112, 128), width=edge)


def _tube(d, w, h, it):
    c = _c(it.get("color"), "water")
    fill = min(max(_f(it.get("fill"), .5), 0), 1)
    edge = int(w * .08) + 2
    d.rounded_rectangle([edge, h * .96 - (h * .9) * max(fill, .06), w - edge, h * .96], radius=w * .4, fill=(*_pale(c, .15), 225))
    d.rounded_rectangle([edge / 2, -h * .2, w - edge / 2, h * .98], radius=w * .45, outline=(96, 112, 128), width=edge)
    d.line([(0, edge / 2), (w, edge / 2)], fill=(96, 112, 128), width=edge)


def _flame(d, w, h, it):
    for k, c in ((1, (245, 120, 30)), (.66, (255, 190, 50)), (.34, (255, 240, 170))):
        ww, hh = w * k, h * k
        x, y = (w - ww) / 2, h - hh
        d.ellipse([x, y + hh * .42, x + ww, h - 1], fill=c)
        d.polygon([(w / 2, y), (x + ww * .04, y + hh * .62), (x + ww * .96, y + hh * .62)], fill=c)


def _candle(d, w, h, it):
    d.rounded_rectangle([w * .26, h * .42, w * .74, h * .99], radius=w * .06, fill=(250, 236, 208), outline=(200, 170, 120), width=int(w * .03) + 1)
    d.line([(w / 2, h * .42), (w / 2, h * .33)], fill=INK, width=int(w * .04) + 1)
    for k, c in ((1, (245, 130, 30)), (.55, (255, 225, 110))):
        ww, hh = w * .34 * k, h * .34 * k
        d.ellipse([w / 2 - ww / 2, h * .36 - hh * .62, w / 2 + ww / 2, h * .36], fill=c)
        d.polygon([(w / 2, h * .36 - hh), (w / 2 - ww * .46, h * .36 - hh * .36), (w / 2 + ww * .46, h * .36 - hh * .36)], fill=c)


def _mirror(d, w, h, it):
    d.rounded_rectangle([0, 0, w - 1, h - 1], radius=w * .12, fill=(120, 132, 146))
    d.rounded_rectangle([w * .12, w * .12, w * .88, h - w * .12], radius=w * .08, fill=(200, 228, 244))
    d.line([(w * .3, h * .3), (w * .7, h * .16)], fill=(255, 255, 255), width=int(w * .1) + 1)
    d.line([(w * .3, h * .42), (w * .7, h * .28)], fill=(255, 255, 255), width=int(w * .05) + 1)


def _lens(d, w, h, it):
    pts = [(w / 2 + w * .46 * math.cos(t), h / 2 + h * .49 * math.sin(t)) for t in [2 * math.pi * i / 60 for i in range(60)]]
    d.polygon(pts, fill=(186, 222, 244, 190), outline=(60, 120, 170))
    d.line(pts + pts[:1], fill=(60, 120, 170), width=int(w * .07) + 2)


def _prism(d, w, h, it):
    p = [(w / 2, h * .03), (w * .98, h * .97), (w * .02, h * .97)]
    d.polygon(p, fill=(190, 224, 244, 190))
    d.line(p + p[:2], fill=(60, 120, 170), width=int(w * .03) + 2, joint="curve")


def _wall(d, w, h, it):
    c = _c(it.get("color"), "white") if it.get("color") else (244, 236, 222)
    d.rectangle([0, 0, w - 1, h - 1], fill=c, outline=(176, 158, 132), width=int(U * .4))


def _table(d, w, h, it):
    c = _c(it.get("color"), "brown")
    for x in (.08, .84):
        d.rectangle([w * x, h * .2, w * (x + .08), h], fill=_dark(c, .8))
    d.rounded_rectangle([0, 0, w - 1, max(h * .24, U * 1.4)], radius=U * .4, fill=c, outline=_dark(c), width=3)


def _block(d, w, h, it):
    c = _c(it.get("color"), "orange")
    d.rounded_rectangle([1, 1, w - 2, h - 2], radius=min(w, h) * .08, fill=c, outline=_dark(c), width=int(U * .35))


def _ramp(d, w, h, it):
    c = _c(it.get("color"), "brown")
    p = [(0, h - 2), (w - 2, h - 2), (w - 2, 2)]
    d.polygon(p, fill=_pale(c, .35))
    d.line(p + p[:2], fill=_dark(c), width=int(U * .4), joint="curve")


def _battery(d, w, h, it):
    d.rounded_rectangle([0, h * .08, w * .92, h * .92], radius=h * .12, fill=(60, 66, 74))
    d.rounded_rectangle([w * .62, h * .08, w * .92, h * .92], radius=h * .12, fill=(236, 150, 40))
    d.rectangle([w * .92, h * .34, w, h * .66], fill=(150, 156, 162))
    m, t = h * .16, int(h * .08) + 2
    d.line([(w * .2 - m, h / 2), (w * .2 + m, h / 2)], fill="white", width=t)
    d.line([(w * .77 - m, h / 2), (w * .77 + m, h / 2)], fill="white", width=t)
    d.line([(w * .77, h / 2 - m), (w * .77, h / 2 + m)], fill="white", width=t)


def _bulb(d, w, h, it):
    on = it.get("on", True) is not False
    if on:
        for i in range(8):
            a = math.pi * i / 4 + math.pi / 8
            d.line([(w / 2 + math.cos(a) * w * .38, h * .38 + math.sin(a) * w * .38),
                    (w / 2 + math.cos(a) * w * .5, h * .38 + math.sin(a) * w * .5)], fill=(250, 180, 40), width=int(w * .035) + 1)
    d.ellipse([w * .2, h * .38 - w * .3, w * .8, h * .38 + w * .3], fill=(255, 226, 96) if on else (226, 232, 238), outline=(160, 130, 60),
              width=int(w * .025) + 1)
    d.line([(w * .4, h * .62), (w * .42, h * .42), (w * .5, h * .34), (w * .58, h * .42), (w * .6, h * .62)], fill=(200, 110, 30),
           width=int(w * .025) + 1)
    for i in range(4):
        d.rounded_rectangle([w * .36, h * (.68 + i * .075), w * .64, h * (.735 + i * .075)], radius=4, fill=(130, 136, 144))


def _magnet(d, w, h, it):
    d.rounded_rectangle([0, 0, w * .5, h - 1], radius=h * .1, fill=(220, 54, 50))
    d.rounded_rectangle([w * .5, 0, w - 1, h - 1], radius=h * .1, fill=(50, 110, 200))
    d.rectangle([w * .42, 0, w * .5, h - 1], fill=(220, 54, 50))
    d.rectangle([w * .5, 0, w * .58, h - 1], fill=(50, 110, 200))
    f = diagram_file._font(max(12, int(h * .62)), "N")
    for x, t in ((.2, "N"), (.8, "S")):
        d.text((w * x, h * .48), t, font=f, fill="white", anchor="mm")


def _zigzag(d, w, h, it, round_: bool):
    c = _c(it.get("color"), "brown" if round_ else "grey")
    n, t = 8, int(min(w / 16, h * .16)) + 2
    if round_:
        for i in range(n):
            x = w * (.06 + .86 * i / n)
            d.ellipse([x, h * .05, x + w * .16, h * .95], outline=c, width=t)
        return
    pts = [(0, h / 2), (w * .06, h / 2)] + [(w * (.06 + .88 * (i + .5) / (2 * n)), h * (.08 if i % 2 else .92)) for i in range(2 * n)] \
        + [(w * .94, h / 2), (w, h / 2)]
    d.line(pts, fill=c, width=t, joint="curve")


def _spring(d, w, h, it):
    _zigzag(d, w, h, it, False)


def _coil(d, w, h, it):
    _zigzag(d, w, h, it, True)


def _wheel(d, w, h, it):
    c = _c(it.get("color"), "grey")
    r = w / 2
    for i in range(6):
        a = math.pi * i / 6
        d.line([(r - math.cos(a) * r * .86, r - math.sin(a) * r * .86), (r + math.cos(a) * r * .86, r + math.sin(a) * r * .86)], fill=_dark(c),
               width=int(w * .03) + 1)
    d.ellipse([1, 1, w - 2, w - 2], outline=_dark(c, .5), width=int(w * .1) + 2)
    d.ellipse([r * .78, r * .78, r * 1.22, r * 1.22], fill=_dark(c, .5))


def _gear(d, w, h, it):
    c = _c(it.get("color"), "teal")
    r, pts = w / 2, []
    for i in range(48):
        a, rr = 2 * math.pi * i / 48, r * (.98 if i % 4 in (0, 1) else .78)
        pts.append((r + math.cos(a) * rr, r + math.sin(a) * rr))
    d.polygon(pts, fill=c, outline=_dark(c))
    d.ellipse([r * .62, r * .62, r * 1.38, r * 1.38], fill=(255, 252, 245), outline=_dark(c), width=int(w * .03) + 1)


def _rocket(d, w, h, it):
    if it.get("on", True) is not False:
        d.polygon([(w * .34, h * .76), (w * .66, h * .76), (w * .5, h)], fill=(246, 130, 30))
        d.polygon([(w * .42, h * .76), (w * .58, h * .76), (w * .5, h * .9)], fill=(255, 226, 110))
    for s in (0, 1):
        xs = (.28, .02, .28) if s == 0 else (.72, .98, .72)
        d.polygon([(w * xs[0], h * .5), (w * xs[1], h * .78), (w * xs[2], h * .74)], fill=(214, 56, 50))
    d.ellipse([w * .26, 0, w * .74, h * .6], fill=(214, 56, 50))
    d.rectangle([w * .24, h * .2, w * .76, h * .34], fill=(236, 240, 244))
    d.rounded_rectangle([w * .26, h * .2, w * .74, h * .77], radius=w * .06, fill=(236, 240, 244), outline=(140, 150, 160), width=int(w * .02) + 1)
    d.ellipse([w * .38, h * .32, w * .62, h * .32 + w * .24], fill=(96, 176, 232), outline=(90, 104, 120), width=int(w * .03) + 1)


def _atom(d, w, h, it):
    from PIL import Image, ImageDraw
    for a in (0, 60, 120):
        layer = Image.new("RGBA", (int(w), int(h)), (0, 0, 0, 0))
        q = ImageDraw.Draw(layer)
        q.ellipse([w * .02, h * .34, w * .98, h * .66], outline=(44, 120, 214, 255), width=int(w * .02) + 2)
        q.ellipse([w * .9, h * .44, w * .98, h * .52], fill=(44, 120, 214, 255))
        layer = layer.rotate(a, resample=Image.BICUBIC)
        d._image.alpha_composite(layer)
    for x, y, c in ((.45, .46, "red"), (.55, .46, "grey"), (.5, .55, "red"), (.45, .55, "grey"), (.56, .55, "red")):
        r = w * .065
        d.ellipse([w * x - r, h * y - r, w * x + r, h * y + r], fill=_c(c, "red"), outline=(255, 255, 255), width=3)


def _cell(d, w, h, it):
    c = _c(it.get("color"), "pink")
    d.ellipse([1, 1, w - 2, h - 2], fill=(*_pale(c, .6), 235), outline=c, width=int(w * .03) + 2)
    d.ellipse([w * .34, h * .34, w * .64, h * .64], fill=_c("purple", "purple"))
    for x, y in ((.2, .45), (.72, .3), (.7, .7), (.36, .76)):
        d.ellipse([w * x, h * y, w * x + w * .13, h * y + h * .08], fill=c)


def _hill(d, w, h, it):
    c = _c(it.get("color"), "green")
    d.polygon([(0, h), (w * .5, 0), (w, h)], fill=c)
    if it.get("snow"):
        d.polygon([(w * .5, 0), (w * .36, h * .28), (w * .45, h * .22), (w * .52, h * .3), (w * .64, h * .28)], fill="white")


def _pipe(d, w, h, it):
    c = _c(it.get("color"), "grey")
    d.rectangle([0, 0, w, h - 1], fill=_pale(c, .4))
    for y in (0, h - U * .5):
        d.rectangle([0, y, w, y + U * .5], fill=_dark(c))


# Phone test 2026-12-19: the moon was drawn as a ringed planet, a clock's hands as an alarm clock and a stopwatch
# beside it, and a circuit as loose wires -- each taught the thing wrong. These three draw the thing itself.

def _moon(d, w, h, it):
    """The moon as seen from Earth: ``lit`` 0 (new) .. .5 (half) .. 1 (full), ``side`` = the lit side."""
    lit = min(max(_f(it.get("lit"), 1), 0), 1)
    right = str(it.get("side") or "right").lower() != "left"
    box = [2, 2, w - 3, h - 3]
    cx, r = w / 2, (w - 5) / 2
    bright, dark = (246, 240, 214), (78, 82, 96)
    d.ellipse(box, fill=dark, outline=(120, 124, 136), width=int(w * .015) + 1)
    if lit <= 0:
        return
    d.pieslice(box, -90 if right else 90, 90 if right else 270, fill=bright)
    a = abs(1 - 2 * lit) * r
    if a > 1:
        d.ellipse([cx - a, 2, cx + a, h - 3], fill=bright if lit > .5 else dark)
    for x, y, s in ((.36, .3, .1), (.6, .6, .13), (.44, .7, .07)):
        if (x > .5) == right or lit > .5:
            d.ellipse([w * x, h * y, w * (x + s), h * (y + s)], fill=(226, 218, 190) if lit > .2 else dark)


def _clock(d, w, h, it):
    """A wall clock showing ``time`` "H:MM": numbers 1-12, a mark for every minute, the short hour hand and the long
    minute hand. ``hl`` hour | minute | marks = the part the scene talks about, drawn orange."""
    m = re.match(r"^\s*(\d{1,2})[:.](\d{2})\s*$", str(it.get("time") or "3:00"))
    hour, minute = (int(m.group(1)) % 12, min(int(m.group(2)), 59)) if m else (3, 0)
    hl = str(it.get("hl") or "").lower()
    cx, cy, r = w / 2, h / 2, w / 2 - 3
    orange = (245, 134, 32)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(255, 255, 255), outline=(15, 118, 124), width=int(w * .04) + 2)
    for i in range(60):
        a = math.pi * i / 30
        big = i % 5 == 0
        r0 = r * (.84 if big else .89)
        color = orange if hl == "marks" else INK
        d.line([(cx + math.sin(a) * r0, cy - math.cos(a) * r0), (cx + math.sin(a) * r * .94, cy - math.cos(a) * r * .94)],
               fill=color, width=int(w * (.014 if big else .006)) + 1)
    font = diagram_file._font(max(10, int(w * .09)), "12")
    for n in range(1, 13):
        a = math.pi * n / 6
        d.text((cx + math.sin(a) * r * .7, cy - math.cos(a) * r * .7), str(n), font=font, fill=INK, anchor="mm")
    hand_h = math.pi * (hour + minute / 60) / 6
    hand_m = math.pi * minute / 30
    for angle, length, width, part in ((hand_m, .78, .028, "minute"), (hand_h, .48, .05, "hour")):
        color = orange if hl == part else (43, 26, 11) if part == "hour" else (44, 120, 214)
        d.line([(cx, cy), (cx + math.sin(angle) * r * length, cy - math.cos(angle) * r * length)], fill=color,
               width=int(w * width) + 2)
    d.ellipse([cx - w * .035, cy - w * .035, cx + w * .035, cy + w * .035], fill=INK)


_BLUE_BLOOD, _RED_BLOOD = (70, 118, 206), (206, 52, 52)


def _heart(d, w, h, it):
    """A textbook heart seen from the front (phone test 2026-12-19: a love-heart emoji was drawn for 'how blood
    flows'). The person's right side is on the viewer's left: right atrium + right ventricle (blue, used blood) on
    the left, left atrium + left ventricle (red, fresh blood) on the right, the wall between them, the big vessels on
    top. ``names`` = up to 4 names for right atrium, left atrium, right ventricle, left ventricle; ``hl`` ra | la |
    rv | lv = that chamber drawn orange; ``flow`` true = arrows of the blood."""
    cx = w * .5
    blue_fill, red_fill = (178, 198, 238), (240, 170, 160)
    t = int(w * .012) + 1
    # Big vessels first, so the chambers sit over their roots.
    d.rectangle([w * .17, h * .0, w * .29, h * .32], fill=_BLUE_BLOOD)  # the vein bringing used blood
    d.line([(w * .44, h * .5), (w * .44, h * .14), (w * .3, h * .1)], fill=_BLUE_BLOOD, width=int(w * .07))  # to the lungs
    d.arc([w * .5, h * .02, w * .86, h * .42], 180, 360, fill=_RED_BLOOD, width=int(w * .08))  # the aorta, to the body
    d.line([(w * .86, h * .22), (w * .86, h * .4)], fill=_RED_BLOOD, width=int(w * .08))
    d.line([(w * .9, h * .26), (w * .98, h * .2)], fill=_RED_BLOOD, width=int(w * .04))  # from the lungs
    chambers = {
        "ra": ("ellipse", [w * .1, h * .2, cx - w * .01, h * .5], blue_fill),
        "la": ("ellipse", [cx + w * .01, h * .22, w * .9, h * .5], red_fill),
        "rv": ("poly", [(w * .1, h * .5), (cx - w * .01, h * .5), (w * .55, h * .95), (w * .3, h * .82), (w * .13, h * .64)],
               blue_fill),
        "lv": ("poly", [(cx + w * .01, h * .5), (w * .9, h * .5), (w * .88, h * .68), (w * .72, h * .86), (w * .56, h * .95)],
               red_fill),
    }
    hl = str(it.get("hl") or "").lower()
    orange = (245, 134, 32)
    for key, (shape, box, fill) in chambers.items():
        line, width = (orange, t * 3) if key == hl else ((120, 40, 40), t)
        if shape == "ellipse":
            d.ellipse(box, fill=fill, outline=line, width=width)
        else:
            d.polygon(box, fill=fill, outline=line, width=width)
    d.line([(cx, h * .22), (cx, h * .5), (w * .555, h * .93)], fill=(120, 40, 40), width=t * 2)  # the wall between
    if it.get("flow", True) is not False:
        arrows = (((w * .23, h * .04), (w * .23, h * .3), (30, 60, 150)),   # used blood comes in
                  ((w * .27, h * .4), (w * .31, h * .72), (30, 60, 150)),   # down into the right ventricle
                  ((w * .44, h * .46), (w * .44, h * .18), (30, 60, 150)),  # up to the lungs
                  ((w * .78, h * .3), (w * .76, h * .7), (150, 20, 20)),    # fresh blood down into the left ventricle
                  ((w * .6, h * .74), (w * .56, h * .1), (150, 20, 20)))    # up and out to the body
        for a, b, color in arrows:
            width = int(w * .016) + 1
            d.line([a, b], fill=color, width=width)
            ang = math.atan2(b[1] - a[1], b[0] - a[0])
            size = w * .05
            d.polygon([b, (b[0] - size * math.cos(ang - .45), b[1] - size * math.sin(ang - .45)),
                       (b[0] - size * math.cos(ang + .45), b[1] - size * math.sin(ang + .45))], fill=color)
    names = [str(v) for v in (it.get("names") or [])][:4]
    spots = ((w * .3, h * .36), (w * .7, h * .37), (w * .32, h * .66), (w * .7, h * .66))
    for name, (x, y) in zip(names, spots):
        if not name.strip():
            continue
        name = diagram_file.glyph_safe(name)
        font = diagram_file._font(max(10, int(w * .055)), name)
        d.text((x, y), name, font=font, fill=INK, anchor="mm", stroke_width=max(1, int(w * .006)),
               stroke_fill=(255, 255, 255))


_WIRE = (214, 56, 50)
_CIRCUIT_PARTS = ("battery", "resistor", "bulb", "switch", "meter", "motor")


def _circuit_part(d, kind, x, y, s, it, t):
    on = it.get("on", True) is not False
    if kind == "battery":
        d.rectangle([x - s * .5, y - s * .45, x + s * .5, y + s * .45], fill=(255, 252, 245))
        d.line([(x - s * .5, y), (x - s * .12, y)], fill=_WIRE, width=t)  # the wire reaches each plate
        d.line([(x + s * .12, y), (x + s * .5, y)], fill=_WIRE, width=t)
        d.line([(x - s * .12, y - s * .4), (x - s * .12, y + s * .4)], fill=INK, width=t)
        d.line([(x + s * .12, y - s * .22), (x + s * .12, y + s * .22)], fill=INK, width=t * 2)
        f = diagram_file._font(max(10, int(s * .3)), "+")
        d.text((x - s * .32, y - s * .3), "+", font=f, fill=(214, 56, 50), anchor="mm")
        d.text((x + s * .34, y - s * .3), "-", font=f, fill=INK, anchor="mm")
    elif kind == "resistor":
        d.rectangle([x - s * .5, y - s * .3, x + s * .5, y + s * .3], fill=(255, 252, 245))
        pts = [(x - s * .5 + s * i / 8, y + (0 if i in (0, 8) else (-s * .22 if i % 2 else s * .22))) for i in range(9)]
        d.line(pts, fill=(146, 94, 52), width=t, joint="curve")
    elif kind == "bulb":
        if on:
            for i in range(8):
                a = math.pi * i / 4
                d.line([(x + math.cos(a) * s * .42, y + math.sin(a) * s * .42), (x + math.cos(a) * s * .56, y + math.sin(a) * s * .56)],
                       fill=(250, 180, 40), width=t)
        d.ellipse([x - s * .32, y - s * .32, x + s * .32, y + s * .32], fill=(255, 226, 96) if on else (226, 232, 238),
                  outline=INK, width=t)
        d.line([(x - s * .22, y - s * .22), (x + s * .22, y + s * .22)], fill=INK, width=max(2, t // 2))
        d.line([(x - s * .22, y + s * .22), (x + s * .22, y - s * .22)], fill=INK, width=max(2, t // 2))
    elif kind == "switch":
        d.rectangle([x - s * .5, y - s * .45, x + s * .5, y + s * .2], fill=(255, 252, 245))
        d.line([(x - s * .5, y), (x - s * .35, y)], fill=_WIRE, width=t)
        d.line([(x + s * .35, y), (x + s * .5, y)], fill=_WIRE, width=t)
        d.ellipse([x - s * .42, y - s * .07, x - s * .28, y + s * .07], fill=INK)
        d.ellipse([x + s * .28, y - s * .07, x + s * .42, y + s * .07], fill=INK)
        end = (x + s * .35, y) if on else (x + s * .25, y - s * .38)
        d.line([(x - s * .35, y), end], fill=INK, width=t)
    else:  # meter / motor: a circle with its letter
        d.ellipse([x - s * .34, y - s * .34, x + s * .34, y + s * .34], fill=(255, 255, 255), outline=INK, width=t)
        f = diagram_file._font(max(10, int(s * .32)), "A")
        d.text((x, y), "A" if kind == "meter" else "M", font=f, fill=INK, anchor="mm")


def _circuit(d, w, h, it):
    """A CLOSED series circuit: the wire goes round once through every part in ``parts`` (battery first), so the
    current has a full path. ``names`` = a short name under each part; ``flow`` true = arrows of the current
    (+ side round to - side). The loop is drawn whole by code: a part never floats off the wire."""
    raw = list(it.get("parts") or ["battery", "bulb"])[:4]
    names = list(it.get("names") or [])
    pairs = [(str(p).lower(), str(names[i]) if i < len(names) else "") for i, p in enumerate(raw)
             if str(p).lower() in _CIRCUIT_PARTS]
    battery = next((pair for pair in pairs if pair[0] == "battery"), ("battery", ""))
    others = [pair for pair in pairs if pair[0] != "battery"][:3] or [("bulb", "")]
    left, right, top, bottom = w * .1, w * .9, h * .2, h * .78
    t = int(w * .012) + 2
    d.rectangle([left, top, right, bottom], outline=_WIRE, width=t)
    s = min(w * .16, (bottom - top) * .55)
    spots = [((left + right) / 2, bottom)] + [(left + (right - left) * (i + 1) / (len(others) + 1), top)
                                              for i in range(len(others))]
    for (kind, name), (x, y) in zip([battery] + others, spots):
        _circuit_part(d, kind, x, y, s, it, t)
        if name:  # each name in its own font: "10 Ω" next to a Telugu name must not lose its Ω
            d.text((x, y + s * .62 if y == bottom else y - s * .62), name, font=diagram_file._font(max(10, int(s * .22)), name),
                   fill=INK, anchor="mm")
    if it.get("flow"):
        for x, y, ang in (((left + spots[1][0]) / 2 if len(spots) > 1 else (left + right) / 2, top, 0), (right, (top + bottom) / 2, 90), (left, (top + bottom) / 2, 270)):
            a = math.radians(ang)
            tip = (x + math.cos(a) * s * .2, y + math.sin(a) * s * .2)
            d.line([(x - math.cos(a) * s * .2, y - math.sin(a) * s * .2), tip], fill=(44, 120, 214), width=t)
            for da in (2.6, -2.6):
                d.line([tip, (tip[0] + math.cos(a + da) * s * .14, tip[1] + math.sin(a + da) * s * .14)], fill=(44, 120, 214), width=t)


# kind -> (draws itself, height / width)
THINGS: dict[str, tuple[Callable[..., None], float]] = {
    "sun": (_sun, 1), "cloud": (_cloud, .62), "drop": (_drop, 1.4), "ball": (_ball, 1), "earth": (_earth, 1), "planet": (_planet, .7),
    "bowl": (_bowl, .5), "glass": (_glass, 1.25), "pot": (_pot, .85), "flask": (_flask, 1.25), "tube": (_tube, 3.2), "flame": (_flame, 1.4),
    "candle": (_candle, 2.2), "mirror": (_mirror, 2.6), "lens": (_lens, 3), "prism": (_prism, .9), "wall": (_wall, 4), "table": (_table, .3),
    "block": (_block, 1), "ramp": (_ramp, .5), "battery": (_battery, .42), "bulb": (_bulb, 1.25), "magnet": (_magnet, .3),
    "spring": (_spring, .3), "coil": (_coil, .4), "wheel": (_wheel, 1), "gear": (_gear, 1), "rocket": (_rocket, 2.1), "atom": (_atom, 1),
    "cell": (_cell, .8), "hill": (_hill, .6), "pipe": (_pipe, .25),
    "moon": (_moon, 1), "heart": (_heart, 1), "clock": (_clock, 1), "circuit": (_circuit, .62),
}
LINES = ("ray", "split", "arrow", "line", "wave", "wire", "rainbow", "rain", "steam", "orbit")


def _f(value: Any, default: float) -> float:
    try:
        out = float(value)
    except (TypeError, ValueError):
        return default
    return out if out == out and abs(out) < 1e5 else default


def _point(value: Any) -> tuple[float, float] | None:
    if isinstance(value, (list, tuple)) and len(value) == 2:
        x, y = _f(value[0], -1e6), _f(value[1], -1e6)
        if -15 <= x <= 115 and -15 <= y <= 90:
            return x, y
    return None


def clean_items(raw: Any) -> list[dict[str, Any]]:
    """Only known kinds with a real place; labels short; everything else dropped."""
    out: list[dict[str, Any]] = []
    for it in raw if isinstance(raw, list) else []:
        if not isinstance(it, dict) or len(out) >= MAX_ITEMS:
            continue
        kind = str(it.get("k") or "").strip().lower()
        row: dict[str, Any] = {"k": kind, "label": " ".join(str(it.get("label") or "").split())[:34]}
        for key in ("color", "on", "snow", "dash", "lit", "side", "time", "hl", "flow"):
            if it.get(key) is not None:
                row[key] = it[key]
        for key in ("parts", "names"):
            if isinstance(it.get(key), list):
                row[key] = [" ".join(str(v).split())[:20] for v in it[key][:4]]
        if kind in THINGS or kind == "pic":
            at = _point([it.get("x"), it.get("y")])
            if at is None:
                continue
            row.update(x=at[0], y=at[1], s=min(max(_f(it.get("s"), 14), 2), 100), tilt=_f(it.get("tilt"), 0) % 360)
            if it.get("h") is not None:
                row["h"] = min(max(_f(it.get("h"), 10), 1), 75)
            if it.get("fill") is not None:
                row["fill"] = _f(it.get("fill"), .5)
            if kind == "pic":
                icon = str(it.get("icon") or "").strip()
                if not icon or len(icon) > 8 or re.search(r"[A-Za-z0-9<>]", icon):
                    continue
                row["icon"] = icon
        elif kind in ("rainbow", "rain", "steam", "orbit"):
            at = _point([it.get("x"), it.get("y")])
            if at is None:
                continue
            row.update(x=at[0], y=at[1], s=min(max(_f(it.get("s"), 20), 4), 100))
        elif kind in LINES:
            pts = [p for p in (_point(p) for p in (it.get("points") or [it.get("from"), it.get("to")])[:8]) if p]
            if len(pts) < 2 or (kind == "split" and math.dist(pts[0], pts[-1]) < 3):
                continue
            row.update(points=pts, spread=min(max(_f(it.get("spread"), 12), 2), 50))
        else:
            continue
        out.append(row)
    return out


def repeats(items: list[dict[str, Any]]) -> bool:
    """The same little picture twice or more: the number of them says something."""
    icons = [i["icon"] for i in items if i["k"] == "pic"]
    return len(icons) != len(set(icons))


def worth_drawing(items: list[dict[str, Any]]) -> bool:
    """A scene, not a few floating words: at least one real thing and two items in all."""
    return len(items) >= 2 and any(i["k"] in THINGS or i["k"] in ("pic", "rainbow") for i in items)


def _paint_setting(image, d, setting: str) -> None:
    w, h = image.size

    def fade(top, bottom, y0=0.0, y1=1.0):
        for y in range(int(h * y0), int(h * y1), 4):
            t = (y - h * y0) / max(1.0, h * (y1 - y0))
            d.rectangle([0, y, w, y + 4], fill=tuple(int(a + (b - a) * t) for a, b in zip(top, bottom)))
    if setting == "outdoor":
        fade((176, 216, 246), (236, 247, 254), 0, .84)
        fade((150, 204, 120), (112, 176, 88), .84, 1)
    elif setting == "space":
        fade((14, 18, 46), (34, 34, 78))
        for i in range(60):
            x, y, r = (i * 733 % 997) / 997 * w, (i * 421 % 991) / 991 * h, 2 + i % 3
            d.ellipse([x, y, x + 2 * r, y + 2 * r], fill=(226, 230, 250))
    elif setting == "ground":
        fade((196, 226, 246), (236, 247, 254), 0, .3)
        fade((182, 138, 94), (118, 82, 54), .3, 1)
    elif setting == "sea":
        fade((186, 222, 246), (232, 246, 254), 0, .35)
        fade((92, 176, 226), (24, 92, 160), .35, 1)
    elif setting in ("room", "lab"):
        fade((255, 250, 238), (252, 242, 222) if setting == "room" else (238, 246, 248), 0, .86)
        fade((214, 178, 134), (190, 150, 108), .86, 1)
    else:
        d.rectangle([0, 0, w, h], fill=(255, 252, 245))


def _head(d, a, b, color, width) -> None:
    ang = math.atan2(b[1] - a[1], b[0] - a[0])
    size = max(width * 3.2, U * 1.7)
    d.polygon([b, (b[0] - size * math.cos(ang - .42), b[1] - size * math.sin(ang - .42)),
               (b[0] - size * math.cos(ang + .42), b[1] - size * math.sin(ang + .42))], fill=color)


def _short_of(a, b, gap):
    n = math.dist(a, b) or 1
    k = max(0.0, (n - gap) / n)
    return a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k


def _paint_line(d, it: dict[str, Any]) -> tuple[float, float]:
    """Draws one line / light / flow; returns where its label belongs (pixels)."""
    k = it["k"]
    if k in ("rainbow", "rain", "steam", "orbit"):
        x, y, s = it["x"] * U, it["y"] * U, it["s"] * U
        if k == "rainbow":
            band = s * .032
            for i, c in enumerate(SEVEN):  # red outside, violet inside
                r = s / 2 - i * band
                d.arc([x - r, y - r, x + r, y + r], 180, 360, fill=c, width=int(band) + 3)
            return x, y - s / 2 - U * 2
        if k == "rain":
            for i in range(18):
                px, py = x - s / 2 + s * ((i * 7) % 18) / 18, y - s * .3 + s * .6 * ((i * 5) % 18) / 18
                d.line([(px, py), (px - U * .5, py + U * 2)], fill=(70, 150, 220), width=int(U * .42))
            return x, y + s * .3 + U * 3.4
        if k == "steam":
            for i in (-1, 0, 1):
                pts = [(x + i * s * .28 + math.sin(t / 10 * math.pi * 3) * s * .07, y + s * .5 - s * t / 10) for t in range(11)]
                d.line(pts, fill=(168, 184, 200), width=int(U * .7), joint="curve")
            return x, y - s * .5 - U * 2
        box = [x - s / 2, y - s * .28, x + s / 2, y + s * .28]
        for a in range(0, 360, 12):
            d.arc(box, a, a + 7, fill=_c(it.get("color"), "grey"), width=int(U * .4))
        return x, y + s * .28 + U * 2
    pts = [(p[0] * U, p[1] * U) for p in it["points"]]
    if k == "split":  # one white ray opening into the seven colours, red first (bends least)
        a, b = pts[0], pts[-1]
        n = math.dist(a, b)
        nx, ny = -(b[1] - a[1]) / n, (b[0] - a[0]) / n
        if ny > 0 or (ny == 0 and nx > 0):  # red on the upper side
            nx, ny = -nx, -ny
        for i, c in enumerate(SEVEN):
            o0, o1 = (3 - i + .5) / 7 * it["spread"] * U, (3 - i - .5) / 7 * it["spread"] * U
            d.polygon([a, (b[0] + nx * o0, b[1] + ny * o0), (b[0] + nx * o1, b[1] + ny * o1)], fill=c)
        return (a[0] + b[0]) / 2, (a[1] + b[1]) / 2 + it["spread"] * U * .5
    color = _c(it.get("color"), {"ray": "light", "arrow": "red", "wave": "blue", "wire": "red"}.get(k, "black"))
    width = int(U * {"ray": .9, "arrow": .9, "wire": .75, "wave": .6}.get(k, .55))
    if k == "wave":
        a, b = pts[0], pts[-1]
        n = math.dist(a, b) or 1
        ux, uy = (b[0] - a[0]) / n, (b[1] - a[1]) / n
        steps = max(12, int(n / 12))
        pts = [(a[0] + ux * n * i / steps - uy * math.sin(n * i / steps / (U * .75)) * U * 1.1,
                a[1] + uy * n * i / steps + ux * math.sin(n * i / steps / (U * .75)) * U * 1.1) for i in range(steps + 1)]
    heads = k in ("ray", "arrow", "wave")
    end = pts[-1]
    tail = pts[-2] if k != "wave" else pts[max(0, len(pts) - 8)]
    if heads:
        pts = pts[:-1] + [_short_of(tail, end, U * 1.3)]
    if it.get("dash") is True:
        for p, q in zip(pts, pts[1:]):
            n, t = math.dist(p, q) or 1, 0.0
            while t < n:
                e = min(n, t + U * 1.6)
                d.line([(p[0] + (q[0] - p[0]) * t / n, p[1] + (q[1] - p[1]) * t / n),
                        (p[0] + (q[0] - p[0]) * e / n, p[1] + (q[1] - p[1]) * e / n)], fill=color, width=width)
                t += U * 2.8
    else:
        if k == "ray":  # light stays visible on a light page
            d.line(pts, fill=(214, 140, 20), width=width + int(U * .35), joint="curve")
        d.line(pts, fill=color, width=width, joint="curve")
    if heads:
        _head(d, tail, end, (224, 150, 24) if k == "ray" and not it.get("color") else color, width)
    mid = it["points"][len(it["points"]) // 2 - (len(it["points"]) == 2)], it["points"][len(it["points"]) // 2]
    return (mid[0][0] + mid[1][0]) / 2 * U, (mid[0][1] + mid[1][1]) / 2 * U


def _hits(a, b) -> bool:
    return a[0] < b[2] and b[0] < a[2] and a[1] < b[3] and b[1] < a[3]


def draw(items: list[dict[str, Any]], setting: str, title: str, emoji: Callable[[str, int], Any] | None = None) -> bytes:
    """One scene -> PNG 1080 x 810. Things first, then light / force lines over them, then labels that never overlap."""
    from PIL import Image, ImageDraw

    image = Image.new("RGB", (W * _Z, H * _Z), (255, 252, 245)).convert("RGBA")
    d = ImageDraw.Draw(image)
    _paint_setting(image, d, setting if setting in SETTINGS else "plain")
    wants: list[tuple[str, list[tuple[float, float]]]] = []
    things: list[tuple[float, float, float, float]] = []
    for it in items:
        if it["k"] in LINES:
            continue
        w = it["s"] * U
        if it["k"] == "pic":
            art = emoji(it["icon"], int(w)) if emoji else None
            if art is None:
                continue
            layer = art
        else:
            paint, ratio = THINGS[it["k"]]
            h = it["h"] * U if "h" in it else min(w * ratio, 75 * U)
            layer = Image.new("RGBA", (max(8, int(w)), max(8, int(h))), (0, 0, 0, 0))
            paint(ImageDraw.Draw(layer), layer.width, layer.height, it)
        if it.get("tilt"):
            layer = layer.rotate(-it["tilt"], expand=True, resample=Image.BICUBIC)
        x, y = it["x"] * U, it["y"] * U
        left, top = int(x - layer.width / 2), int(y - layer.height / 2)
        big = Image.new("RGBA", image.size, (0, 0, 0, 0))
        big.paste(layer, (left, top))
        image.alpha_composite(big)
        hw, hh = layer.width / 2, layer.height / 2
        things.append((left, top, left + layer.width, top + layer.height))
        if it["label"]:
            g = U * 2.4
            wants.append((it["label"], [(x, y + hh + g), (x, y - hh - g), (x + hw + g * 3, y), (x - hw - g * 3, y), (x, y)]))
    d = ImageDraw.Draw(image)
    for it in items:
        if it["k"] in LINES:
            x, y = _paint_line(d, it)
            if it["label"]:
                g = U * 3
                wants.append((it["label"], [(x, y - g), (x, y + g), (x + g * 3, y), (x - g * 3, y), (x, y - 2 * g), (x, y + 2 * g)]))
    title = diagram_file.glyph_safe(title)
    wants = [(diagram_file.glyph_safe(text), places) for text, places in wants]
    font, tw, th = diagram_file._fit(d, title, (W - 120) * _Z, 50 * _Z, 40 * _Z)
    tag = (32 * _Z, 20 * _Z, 32 * _Z + tw + 36 * _Z, 20 * _Z + th + 26 * _Z)
    taken = [tag]
    edge = 8 * _Z
    for text, places in wants:
        f, lw, lh = diagram_file._fit(d, text, 36 * U, 5 * U, 32 * _Z)
        pw, ph = lw + 22 * _Z, lh + 18 * _Z
        best, cost = None, 1e18
        for rank, (x, y) in enumerate(places):
            x = min(max(x, pw / 2 + edge), image.width - pw / 2 - edge)
            y = min(max(y, ph / 2 + edge), image.height - ph / 2 - edge)
            box = (x - pw / 2, y - ph / 2, x + pw / 2, y + ph / 2)
            c = rank + 100 * sum(_hits(box, t) for t in taken) + 3 * sum(_hits(box, t) for t in things)
            if c < cost:
                best, cost = box, c
        taken.append(best)
        d.rounded_rectangle(best, radius=ph * .3, fill=(255, 255, 255), outline=(224, 206, 178), width=3)
        d.text(((best[0] + best[2]) / 2, (best[1] + best[3]) / 2), text, font=f, fill=INK, anchor="mm")
    d.rounded_rectangle(tag, radius=14 * _Z, fill=(15, 94, 99))
    d.text(((tag[0] + tag[2]) / 2, (tag[1] + tag[3]) / 2), title, font=font, fill=(255, 255, 255), anchor="mm")
    out = io.BytesIO()
    image.convert("RGB").resize((W, H), Image.LANCZOS).save(out, format="PNG")
    return out.getvalue()
