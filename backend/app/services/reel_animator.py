"""Reel Machine renderer (owner 2026-12-07): an ANIMATED vertical reel in the style of ASKODOX's own feature videos --
dark / cream card scenes, text typed letter by letter, numbers counting up, cards popping in, a voice wave from the
real voice, big captions. Pillow draws each frame and ffmpeg encodes it (720x1280, 25 fps, H.264).

Truth rules live in ``reel_machine.py`` (what the scenes say); this file only draws what it is given. Fonts: Noto Sans
Telugu for Telugu, Noto Sans (Latin + Devanagari) for the rest, both SIL OFL (``assets/fonts/OFL.txt``). No music.
"""
from __future__ import annotations

import math
import os
import re
import subprocess
import unicodedata
from array import array
from dataclasses import dataclass, field
from functools import lru_cache
from typing import Any, Callable, Dict, List, Optional, Tuple

from app.services import video_watermark as wm

ASSETS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets")
FONT_LATIN = os.path.join(ASSETS, "fonts", "NotoSans-Bold.ttf")  # Latin + Devanagari
FONT_TELUGU = os.path.join(ASSETS, "fonts", "NotoSansTelugu-Bold.ttf")
W, H, FPS = 720, 1280, 25
MIN_SECONDS, MAX_SECONDS, NO_VOICE_SECONDS = 25.0, 60.0, 30.0
MIN_SCENE = 2.5
TIMEOUT_S = 420
PCM_RATE = 8000

# The app look (cream + teal) and the explainer-video dark scene.
DARK = (15, 27, 28)
DARK_2 = (22, 44, 46)
CREAM = (255, 246, 232)
CARD = (255, 255, 255)
LINE = (235, 217, 191)
TEAL = (15, 94, 99)
TEAL_SOFT = (204, 230, 228)
SAFFRON = (255, 138, 61)
BROWN = (43, 26, 11)
WHITE = (255, 255, 255)

KINDS = ("hook", "product", "offer", "count", "steps", "end")
DARK_KINDS = ("hook", "count", "end")
_TELUGU = re.compile(r"[ఀ-౿]")
_JOINERS = {"్", "्", "‌", "‍"}  # virama / ZWJ: the next letter belongs to the same cluster


@dataclass
class Scene:
    kind: str
    text: str = ""  # the words drawn on the card
    say: str = ""  # the spoken line, shown as the caption
    photo: Optional[bytes] = None  # product photo (the shop's own)
    price: str = ""  # already formatted from the record, e.g. "₹1,250"
    number: int = 0  # count scene: a REAL number from the facts
    steps: List[str] = field(default_factory=list)
    tag: str = ""  # small pill on the card, e.g. "ఆఫర్" / "కొత్తది"


# ------------------------------------------------------------------ text --
def clean(text: str) -> str:
    """Characters the bundled fonts cannot draw (emoji, symbols) are dropped; ₹ stays."""
    out = []
    for ch in str(text or ""):
        if ch == "₹" or ch in _JOINERS:
            out.append(ch)
            continue
        cat = unicodedata.category(ch)
        if cat in ("So", "Cs", "Co", "Cn") or ord(ch) > 0xFFFF:
            continue
        out.append(ch)
    return " ".join("".join(out).split())


def clusters(text: str) -> List[str]:
    """Letters as the eye sees them (a Telugu consonant + its vowel signs / virama joins stay together), so typing
    never shows half a letter."""
    out: List[str] = []
    for ch in text:
        if out and (unicodedata.category(ch).startswith("M") or out[-1][-1] in _JOINERS or ch in _JOINERS):
            out[-1] += ch
        else:
            out.append(ch)
    return out


@lru_cache(maxsize=96)
def _font_at(path: str, size: int) -> Any:
    from PIL import ImageFont

    try:
        return ImageFont.truetype(path, size, layout_engine=ImageFont.Layout.RAQM)
    except Exception:
        return ImageFont.truetype(path, size)


_FONTS_DIR = os.path.join(ASSETS, "fonts")
# Unicode block -> its Noto font (all SIL OFL, the same fonts the app bundles). Devanagari is inside Noto Sans.
SCRIPT_FONTS = (
    (0x0C00, 0x0C80, FONT_TELUGU), (0x0B80, 0x0C00, os.path.join(_FONTS_DIR, "NotoSansTamil-Bold.ttf")),
    (0x0C80, 0x0D00, os.path.join(_FONTS_DIR, "NotoSansKannada-Bold.ttf")),
    (0x0D00, 0x0D80, os.path.join(_FONTS_DIR, "NotoSansMalayalam-Bold.ttf")),
    (0x0980, 0x0A00, os.path.join(_FONTS_DIR, "NotoSansBengali-Bold.ttf")),
    (0x0A80, 0x0B00, os.path.join(_FONTS_DIR, "NotoSansGujarati-Bold.ttf")),
    (0x0A00, 0x0A80, os.path.join(_FONTS_DIR, "NotoSansGurmukhi-Bold.ttf")),
    (0x0B00, 0x0B80, os.path.join(_FONTS_DIR, "NotoSansOriya-Bold.ttf")),
)


def _path_of(ch: str) -> Optional[str]:
    """The font for one character; None = it follows its neighbour (spaces, joiners)."""
    if ch.isspace() or ch in _JOINERS:
        return None
    code = ord(ch)
    for lo, hi, path in SCRIPT_FONTS:
        if lo <= code < hi:
            return path if os.path.exists(path) else FONT_LATIN
    return FONT_LATIN


def runs(text: str) -> List[Tuple[str, str]]:
    """Split a line into pieces drawn with one font each (a Bengali word, then '₹240', then Latin...)."""
    out: List[Tuple[str, str]] = []
    for ch in text:
        path = _path_of(ch)
        if out and (path is None or path == out[-1][1]):
            out[-1] = (out[-1][0] + ch, out[-1][1])
        else:
            out.append((ch, path or FONT_LATIN))
    return out


def text_length(text: str, size: int) -> float:
    return sum(_font_at(path, size).getlength(seg) for seg, path in runs(text))


def draw_text(draw: Any, xy: Tuple[float, float], text: str, size: int, fill: Any) -> None:
    x, y = xy
    for seg, path in runs(text):
        f = _font_at(path, size)
        draw.text((x, y), seg, font=f, fill=fill)
        x += f.getlength(seg)


def font(text: str, size: int) -> Any:
    """One font for a short single-script piece (a letter, a number)."""
    for ch in text or "":
        path = _path_of(ch)
        if path:
            return _font_at(path, size)
    return _font_at(FONT_LATIN, size)


def wrap(draw: Any, text: str, size: int, width: int, lines: int) -> Tuple[List[str], int]:
    """Wrap into at most ``lines`` lines, shrinking the size (down to 60%) before cutting with an ellipsis.
    Returns (lines, size)."""
    text = text.strip()
    out: List[str] = []
    for step in range(0, 5):
        now = max(18, int(size * (1 - 0.1 * step)))
        out, line = [], ""
        for word in text.split():
            trial = f"{line} {word}".strip()
            if not line or text_length(trial, now) <= width:
                line = trial
            else:
                out.append(line)
                line = word
        if line:
            out.append(line)
        if len(out) <= lines:
            return out, now
    out = out[:lines] or [""]
    out[-1] = out[-1].rstrip(".,") + "…"
    return out, now


# --------------------------------------------------------------- motion --
def ease_out(t: float) -> float:
    t = min(1.0, max(0.0, t))
    return 1 - (1 - t) ** 3


def ease_back(t: float) -> float:
    """Overshoot a little then settle: the 'pop'."""
    t = min(1.0, max(0.0, t))
    c1, c3 = 1.70158, 2.70158
    return 1 + c3 * (t - 1) ** 3 + c1 * (t - 1) ** 2


def scene_times(scenes: List[Scene], total: float) -> List[Tuple[float, float]]:
    """Each scene's share of the total by the letters of its spoken line, never shorter than MIN_SCENE."""
    weights = [max(8, len(s.say or s.text)) for s in scenes]
    n = len(scenes)
    base = MIN_SCENE * n
    spare = max(0.0, total - base)
    whole = float(sum(weights)) or 1.0
    out, at = [], 0.0
    for w in weights:
        length = MIN_SCENE + spare * w / whole
        out.append((at, at + length))
        at += length
    if out:  # rounding: the last scene ends exactly at the end
        out[-1] = (out[-1][0], total)
    return out


def count_text(price: str, fraction: float) -> str:
    """'₹1,250' counting up: the digits grow, the ₹ and commas stay in place."""
    digits = re.sub(r"[^0-9]", "", price)
    if not digits:
        return price
    value = int(digits)
    now = int(round(value * ease_out(fraction)))
    return price.replace(f"{value:,}", f"{now:,}") if f"{value:,}" in price else price.replace(digits, str(now))


# ----------------------------------------------------------------- voice --
def voice_levels(exe: str, audio: Optional[str], run: Callable[..., Any] = subprocess.run) -> Tuple[float, List[float]]:
    """(seconds, loudness 0..1 per video frame) from the real voice; (0, []) when there is none."""
    if not audio or not os.path.exists(audio):
        return 0.0, []
    try:
        result = run([exe, "-hide_banner", "-loglevel", "error", "-i", audio, "-f", "s16le", "-ac", "1", "-ar",
                      str(PCM_RATE), "-"], capture_output=True, timeout=60)
        raw = result.stdout if getattr(result, "returncode", 1) == 0 else b""
    except Exception:
        raw = b""
    if len(raw) < 2:
        return 0.0, []
    pcm = array("h")
    pcm.frombytes(raw[: len(raw) // 2 * 2])
    seconds = len(pcm) / PCM_RATE
    per = max(1, PCM_RATE // FPS)
    levels = []
    for i in range(0, len(pcm), per):
        chunk = pcm[i:i + per]
        levels.append(math.sqrt(sum(v * v for v in chunk) / len(chunk)) / 32768.0 if chunk else 0.0)
    top = max(levels) or 1.0
    return seconds, [min(1.0, v / top) for v in levels]


# ------------------------------------------------------------------ draw --
def _rounded(size: Tuple[int, int], radius: int, fill: Tuple[int, ...], outline: Optional[Tuple[int, ...]] = None,
             shadow: bool = False) -> Any:
    from PIL import Image, ImageDraw, ImageFilter

    pad = 24 if shadow else 0
    img = Image.new("RGBA", (size[0] + 2 * pad, size[1] + 2 * pad), (0, 0, 0, 0))
    if shadow:
        sh = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle((pad, pad + 10, pad + size[0], pad + size[1] + 10), radius,
                                             fill=(0, 0, 0, 70))
        img = Image.alpha_composite(img, sh.filter(ImageFilter.GaussianBlur(14)))
    ImageDraw.Draw(img).rounded_rectangle((pad, pad, pad + size[0] - 1, pad + size[1] - 1), radius, fill=fill,
                                          outline=outline, width=3 if outline else 0)
    return img


def _background(dark: bool, phase: float) -> Any:
    """Scene background with one soft moving glow, so even a still card feels alive."""
    from PIL import Image, ImageDraw, ImageFilter

    base = DARK if dark else CREAM
    img = Image.new("RGB", (W, H), base)
    glow = Image.new("RGBA", (W // 4, H // 4), (0, 0, 0, 0))
    d = ImageDraw.Draw(glow)
    cx = int(W / 8 + math.sin(phase) * 40)
    cy = int(H / 8 + math.cos(phase * 0.7) * 50)
    color = (*TEAL, 120) if dark else (*TEAL_SOFT, 160)
    d.ellipse((cx - 70, cy - 70, cx + 70, cy + 70), fill=color)
    color2 = (*SAFFRON, 60) if dark else (255, 214, 170, 120)
    d.ellipse((W // 4 - cx // 2 - 50, H // 4 - cy // 2 - 40, W // 4 - cx // 2 + 60, H // 4 - cy // 2 + 70), fill=color2)
    glow = glow.filter(ImageFilter.GaussianBlur(18)).resize((W, H))
    img.paste(glow, (0, 0), glow)
    return img


def _text_img(lines: List[str], size: int, color: Tuple[int, ...], width: int, gap: int = 12,
              center: bool = True) -> Any:
    from PIL import Image, ImageDraw

    line_h = int(size * 1.5)
    rows = lines or [" "]
    img = Image.new("RGBA", (width, line_h * len(rows) + gap * max(0, len(rows) - 1) + 8), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    y = 0
    for line in rows:
        x = (width - text_length(line, size)) / 2 if center else 0
        draw_text(d, (x, y), line, size, color)
        y += line_h + gap
    return img


def _photo_img(data: Optional[bytes], side: int) -> Optional[Any]:
    if not data:
        return None
    try:
        import io

        from PIL import Image, ImageDraw, ImageOps

        photo = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
        photo = ImageOps.fit(photo, (side, side))
        mask = Image.new("L", (side, side), 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, side - 1, side - 1), 28, fill=255)
        out = photo.convert("RGBA")
        out.putalpha(mask)
        return out
    except Exception:
        return None


def _pill(text: str, fill: Tuple[int, int, int], color: Tuple[int, int, int], size: int = 30) -> Any:
    width = int(text_length(text, size)) + 44
    img = _rounded((width, int(size * 1.5) + 14), (int(size * 1.5) + 14) // 2, (*fill, 255))
    from PIL import ImageDraw

    draw_text(ImageDraw.Draw(img), (22, 6), text, size, color)
    return img


# Safe zones (Instagram / YouTube Shorts draw their own buttons over the top ~180 px and the bottom ~320 px).
TOP_Y = 190  # shop name pill, logo, tag
CONTENT_TOP, CONTENT_BOTTOM = 250, 740
CAPTION_TOP, CAPTION_BOTTOM = 760, 940
WAVE_Y, WAVE_H = 984, 48
FADE = 0.25  # scene change: cross-fade + a short slide up
POP = 0.32


def _pop(t: float) -> float:
    """0.85 -> 1.04 -> 1.0 in POP seconds."""
    return 0.85 + 0.15 * ease_back(t / POP)


def _cover(data: Optional[bytes], size: Tuple[int, int], darken: float = 0.0) -> Optional[Any]:
    """A photo filling ``size`` (cropped to fit), optionally darkened for text on top."""
    if not data:
        return None
    try:
        import io

        from PIL import Image, ImageEnhance, ImageOps

        photo = ImageOps.exif_transpose(Image.open(io.BytesIO(data))).convert("RGB")
        photo = ImageOps.fit(photo, size)
        if darken:
            photo = ImageEnhance.Brightness(photo).enhance(1.0 - darken)
        return photo
    except Exception:
        return None


class _Stage:
    """Everything for one reel: layers drawn once per scene, then only the moving parts per frame."""

    def __init__(self, scenes: List[Scene], times: List[Tuple[float, float]], *, shop: str, link: str, end_line: str,
                 end_details: str = "", logo: str = wm.LOGO) -> None:
        from PIL import Image, ImageDraw

        self.scenes, self.times = scenes, times
        self.probe = ImageDraw.Draw(Image.new("RGBA", (4, 4)))
        self.cache: Dict[Any, Any] = {}
        self.backs: Dict[Any, Any] = {}
        self.last_frames: Dict[int, Any] = {}
        self.shop, self.link = clean(shop)[:60], clean(link)[:80]
        self.end_line, self.end_details = clean(end_line)[:90], clean(end_details)[:90]
        self.logo = self.small_logo = None
        if os.path.exists(logo):
            try:
                mark = Image.open(logo).convert("RGBA")
                self.logo = mark.resize((170, max(1, int(mark.height * 170 / mark.width))))
                self.small_logo = mark.resize((90, max(1, int(mark.height * 90 / mark.width))))
            except Exception:
                self.logo = self.small_logo = None
        self.shop_pill = _pill(self.shop[:26], TEAL, WHITE, 26) if self.shop else None
        self.layers = [self._layer(s) for s in scenes]
        self.captions = [self._caption(s.say) for s in scenes]

    # ---------------------------------------------------------- per scene --
    def _layer(self, s: Scene) -> Dict[str, Any]:
        from PIL import ImageDraw

        out: Dict[str, Any] = {}
        if s.kind == "hook":
            cover = _cover(s.photo, (int(W * 1.08), int(H * 1.08)), darken=0.55)
            if cover is not None:
                out["cover"] = cover  # full-bleed photo from frame 0, slowly panning
        elif s.kind == "product":
            photo = _photo_img(s.photo, 420)
            if photo is None:  # no photo: a big first letter in a teal circle, never a stock picture
                photo = _rounded((420, 420), 28, (*TEAL_SOFT, 255))
                letter = clusters(clean(s.text) or "A")[0]
                ImageDraw.Draw(photo).text((210, 210), letter, font=font(letter, 180), fill=TEAL, anchor="mm")
            out["photo"] = photo
            card = _rounded((640, 112), 28, (*CARD, 255), outline=(*LINE, 255), shadow=True)
            lines, f = wrap(self.probe, clean(s.text), 36, 360 if s.price else 560, 2)
            title = _text_img(lines, f, BROWN, 380 if s.price else 580, gap=2, center=False)
            card.paste(title, (24 + 26, 24 + max(0, (112 - title.height) // 2)), title)
            out["card"] = card
        elif s.kind == "offer":
            out["card"] = _rounded((620, 470), 40, (*TEAL, 255), shadow=True)
        elif s.kind == "steps":
            items = [clean(x) for x in s.steps if clean(x)][:3] or [clean(s.text)]
            cards = []
            for i, item in enumerate(items):
                c = _rounded((620, 132), 28, (*CARD, 255), outline=(*LINE, 255), shadow=True)
                d = ImageDraw.Draw(c)
                d.ellipse((50, 51, 118, 119), fill=SAFFRON)
                d.text((84, 85), str(i + 1), font=font("1", 38), fill=WHITE, anchor="mm")
                lines, f = wrap(self.probe, item, 34, 450, 2)
                t = _text_img(lines, f, BROWN, 450, gap=2, center=False)
                c.paste(t, (140, 24 + max(0, (132 - t.height) // 2)), t)
                cards.append(c)
            out["cards"] = cards
            if clean(s.text) and s.steps:
                lines, f = wrap(self.probe, clean(s.text), 44, 620, 1)
                out["title"] = _text_img(lines, f, TEAL, 660)
        elif s.kind == "end":
            lines, f = wrap(self.probe, self.shop or clean(s.text), 62, 620, 2)
            out["name"] = _text_img(lines, f, WHITE, 660)
            lines, f = wrap(self.probe, self.end_line or clean(s.text), 40, 620, 2)
            out["line"] = _text_img(lines, f, SAFFRON, 660)
            if self.end_details:
                lines, f = wrap(self.probe, self.end_details, 30, 620, 2)
                out["details"] = _text_img(lines, f, TEAL_SOFT, 660)
            if self.link:
                out["link"] = _pill(self.link, TEAL, WHITE, 28)
        if s.tag:
            out["tag"] = _pill(clean(s.tag)[:20], SAFFRON, WHITE, 26)
        return out

    def _caption(self, say: str) -> Optional[Any]:
        say = clean(say)
        if not say:
            return None
        lines, f = wrap(self.probe, say, 48, 620, 2)
        text = _text_img(lines, f, WHITE, 640, gap=6)
        box = _rounded((680, min(CAPTION_BOTTOM - CAPTION_TOP, text.height + 40)), 30, (0, 0, 0, 170))
        box.paste(text, (20, 20), text)
        return box

    def _typed(self, key: Any, text: str, size: int, color: Tuple[int, int, int], width: int, lines: int,
               local: float, seconds: float) -> Any:
        """Text typed cluster by cluster (never half a Telugu letter), at least 18 a second."""
        parts = clusters(text)
        speed = max(18.0, len(parts) / max(0.3, seconds))
        shown = min(len(parts), max(0, int(local * speed)))
        k = (key, shown)
        if k not in self.cache:
            full, f = wrap(self.probe, text, size, width, lines)  # wrapped ONCE: lines never jump while typing
            out, left = [], shown
            for line in full:
                c = clusters(line)
                take = min(len(c), left)
                out.append("".join(c[:take]))
                left = max(0, left - take - 1)  # the space between lines
            if shown < len(parts):
                filled = [i for i, x in enumerate(out) if x] or [0]
                out[filled[-1]] += "|"
            self.cache[k] = _text_img(out, f, color, width + 40)
        return self.cache[k]

    def _back(self, s: Scene, layer: Dict[str, Any], t: float, local: float) -> Any:
        cover = layer.get("cover")
        if cover is not None:  # slow pan over the photo (crop only: cheap)
            span = cover.width - W, cover.height - H
            k = min(1.0, local / 6.0)
            x, y = int(span[0] * k), int(span[1] * (1 - k))
            return cover.crop((x, y, x + W, y + H))
        dark = s.kind in DARK_KINDS
        step = int(t * 6)  # the glow moves 6 times a second: smooth enough, much cheaper
        key = (dark, step)
        if key not in self.backs:
            if len(self.backs) > 40:
                self.backs.clear()
            self.backs[key] = _background(dark, step / 6.0)
        return self.backs[key].copy()

    # ---------------------------------------------------------- one frame --
    def scene_at(self, t: float) -> int:
        return next((i for i, (a, b) in enumerate(self.times) if a <= t < b), len(self.times) - 1)

    def frame(self, t: float, total: float, level: float) -> Any:
        from PIL import Image

        idx = self.scene_at(t)
        start, _end = self.times[idx]
        local = t - start
        img = self._draw(idx, t, local, total, level)
        if idx > 0 and local < FADE and (idx - 1) in self.last_frames:
            img = Image.blend(self.last_frames[idx - 1], img, ease_out(local / FADE))
        if self.times[idx][1] - t <= 1.0 / FPS + 1e-6:
            self.last_frames[idx] = img
            self.last_frames.pop(idx - 2, None)
        return img

    def _draw(self, idx: int, t: float, local: float, total: float, level: float) -> Any:
        from PIL import ImageDraw

        s, layer = self.scenes[idx], self.layers[idx]
        start, end = self.times[idx]
        dark = s.kind in DARK_KINDS or "cover" in layer
        img = self._back(s, layer, t, local)
        draw = ImageDraw.Draw(img)
        appear = ease_out(local / FADE)
        dy = int(40 * (1 - appear))  # content slides up 40 px as the scene starts

        def paste(part: Any, x: int, y: int, scale: float = 1.0, alpha: float = 1.0) -> None:
            if part is None or alpha <= 0.01:
                return
            if abs(scale - 1.0) > 0.005:
                w2, h2 = max(1, int(part.width * scale)), max(1, int(part.height * scale))
                x += (part.width - w2) // 2
                y += (part.height - h2) // 2
                part = part.resize((w2, h2))
            if alpha < 0.99:
                part = part.copy()
                part.putalpha(part.getchannel("A").point(lambda v: int(v * alpha)))
            img.paste(part, (x, y), part)

        draw.rectangle((0, 0, int(W * t / max(total, 0.1)), 6), fill=SAFFRON)  # progress line
        if s.kind != "end":
            paste(self.shop_pill, 36, TOP_Y)
            if self.small_logo is not None:
                paste(self.small_logo, W - self.small_logo.width - 36, TOP_Y - 4)
            if "tag" in layer:
                paste(layer["tag"], 36, TOP_Y + 66, alpha=appear)

        if s.kind == "hook":
            typed = self._typed(("hook", idx), clean(s.text), 70, WHITE, 640, 3, local, 1.0)
            paste(typed, 20, 330 + dy)
        elif s.kind == "product":
            p = layer["photo"]
            paste(p, (W - p.width) // 2, CONTENT_TOP - 10 + dy, scale=_pop(local), alpha=min(1.0, local / 0.16))
            if local > 0.25:
                at = local - 0.25
                card = layer["card"]
                paste(card, (W - card.width) // 2, 600 + int(30 * (1 - ease_out(at / 0.3))), alpha=min(1.0, at / 0.16))
                if s.price and at > 0.15:  # the record's price pops in as it is (never counts up)
                    pill = self.cache.get(("price", idx))
                    if pill is None:
                        pill = self.cache[("price", idx)] = _pill(clean(s.price), SAFFRON, WHITE, 38)
                    paste(pill, W - 60 - pill.width, 600 + 24 + (112 - pill.height) // 2, scale=_pop(at - 0.15))
        elif s.kind == "offer":
            card = layer["card"]
            paste(card, (W - card.width) // 2, CONTENT_TOP - 20 + dy, scale=_pop(local), alpha=min(1.0, local / 0.16))
            if local > 0.3:
                typed = self._typed(("offer", idx), clean(s.text), 52, CREAM, 520, 5, local - 0.3, 1.4)
                paste(typed, (W - typed.width) // 2, CONTENT_TOP + 60 + dy)
        elif s.kind == "count":
            k = ("count", idx, int(round(max(0, s.number) * ease_out(local / 0.8))))
            if k not in self.cache:
                self.cache[k] = _text_img([f"{k[2]:,}"], 170, SAFFRON, 700)
            paste(self.cache[k], 10, 300 + dy, alpha=appear)
            if local > 0.5:
                label = self._typed(("countlabel", idx), clean(s.text), 48, WHITE, 620, 3, local - 0.5, 1.2)
                paste(label, 30, 540)
        elif s.kind == "steps":
            if "title" in layer:
                paste(layer["title"], 30, CONTENT_TOP + dy, alpha=appear)
            for i, c in enumerate(layer.get("cards", [])):
                at = local - 0.3 - 0.2 * i
                if at > 0:
                    paste(c, (W - c.width) // 2 - 24, 316 + i * 146 + int(40 * (1 - ease_out(at / 0.3))),
                          scale=_pop(at), alpha=min(1.0, at / 0.16))
        elif s.kind == "end":
            if self.logo is not None:
                paste(self.logo, (W - self.logo.width) // 2, 200, scale=_pop(local))
            paste(layer.get("name"), 30, 330 + dy, alpha=appear)
            if local > 0.4:
                paste(layer.get("line"), 30, 500, alpha=ease_out((local - 0.4) / 0.3))
            if local > 0.6:
                paste(layer.get("details"), 30, 590, alpha=ease_out((local - 0.6) / 0.3))
            if "link" in layer and local > 0.8:
                pill = layer["link"]
                paste(pill, (W - pill.width) // 2, 670, scale=_pop(local - 0.8))

        cap = self.captions[idx]
        if cap is not None:
            paste(cap, (W - cap.width) // 2, CAPTION_TOP + (CAPTION_BOTTOM - CAPTION_TOP - cap.height) // 2,
                  alpha=min(1.0, local / 0.2))

        bars, gap, bw = 30, 8, 12  # voice wave from the real loudness (a soft sine without a voice)
        x0 = (W - (bars * bw + (bars - 1) * gap)) // 2
        for i in range(bars):
            shape = 0.45 + 0.55 * abs(math.sin(i * 0.9 + t * 5.5))
            hgt = max(6, int(WAVE_H * level * shape))
            x = x0 + i * (bw + gap)
            draw.rounded_rectangle((x, WAVE_Y - hgt // 2, x + bw, WAVE_Y + hgt // 2), 5,
                                   fill=SAFFRON if dark else TEAL)
        return img


def _nice() -> None:  # pragma: no cover - runs in the child process
    try:
        os.nice(10)
    except OSError:
        pass


def render(scenes: List[Scene], out: str, *, shop: str = "", link: str = "", end_line: str = "",
           end_details: str = "", audio: Optional[str] = None, poster: Optional[str] = None,
           exe: Optional[str] = None, run: Callable[..., Any] = subprocess.run,
           popen: Callable[..., Any] = subprocess.Popen) -> Dict[str, Any]:
    """Write the reel to ``out`` (and a JPEG ``poster`` of an early frame). Returns {"ok": True, "seconds", "frames",
    "voice", "draw_ms"} or {"ok": False, "reason"}; never raises. Audio is never cut: a longer voice makes a longer
    reel (the caller keeps scripts short)."""
    import time as _time

    scenes = [s for s in scenes if s.kind in KINDS]
    if not scenes:
        return {"ok": False, "reason": "no_scenes"}
    exe = exe or wm.ffmpeg_exe()
    if not exe:
        return {"ok": False, "reason": "ffmpeg_missing"}
    voice_s, levels = voice_levels(exe, audio, run)
    has_voice = voice_s > 0.5
    if has_voice:
        total = max(MIN_SECONDS, voice_s + 1.5)
    else:
        total = NO_VOICE_SECONDS
    total = min(total, MAX_SECONDS + 15) if has_voice else total
    times = scene_times(scenes, total)
    tmp = out + ".part.mp4"
    try:
        stage = _Stage(scenes, times, shop=shop, link=link, end_line=end_line, end_details=end_details)
        args = [exe, "-hide_banner", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24",
                "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-"]
        if has_voice:
            args += ["-i", audio]
        else:
            args += ["-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo"]
        args += ["-map", "0:v", "-map", "1:a", "-af", f"apad,atrim=0:{total:.2f}", "-t", f"{total:.2f}",
                 "-c:v", "libx264", "-preset", "veryfast", "-crf", "26", "-threads", "2", "-pix_fmt", "yuv420p",
                 "-c:a", "aac", "-b:a", "96k", "-movflags", "+faststart", tmp]
        extra = {"preexec_fn": _nice} if os.name == "posix" and popen is subprocess.Popen else {}
        proc = popen(args, stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **extra)
        frames = int(total * FPS)
        poster_at = int(min(1.8, total / 2) * FPS)
        spent = 0.0
        try:
            for n in range(frames):
                t = n / FPS
                level = (levels[n] if n < len(levels) else 0.0) if has_voice else 0.25 + 0.15 * math.sin(t * 2.0)
                began = _time.perf_counter()
                img = stage.frame(t, total, level)
                spent += _time.perf_counter() - began
                if poster and n == poster_at:
                    try:
                        img.save(poster, "JPEG", quality=80)
                    except Exception:
                        pass
                proc.stdin.write(img.tobytes())
            proc.stdin.close()
            proc.wait(timeout=TIMEOUT_S)
        except Exception:
            proc.kill()
            raise
        if proc.returncode != 0 or not os.path.exists(tmp) or os.path.getsize(tmp) == 0:
            return {"ok": False, "reason": "ffmpeg_error"}
        os.replace(tmp, out)
        return {"ok": True, "seconds": round(total, 1), "frames": frames, "voice": has_voice,
                "draw_ms": round(1000 * spent / max(1, frames), 1)}
    except subprocess.TimeoutExpired:
        return {"ok": False, "reason": "timeout"}
    except Exception:
        return {"ok": False, "reason": "error"}
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass


def render_job(spec: Dict[str, Any]) -> Dict[str, Any]:
    """The same as ``render`` from a JSON-able spec (photos as file paths). The Reel Machine runs this in a SEPARATE
    low-priority process so drawing frames never slows the chat (``python -m app.services.reel_animator spec.json``)."""
    scenes = []
    for raw in spec.get("scenes") or []:
        photo = None
        path = str(raw.get("photo_path") or "")
        if path and os.path.exists(path):
            with open(path, "rb") as handle:
                photo = handle.read()
        scenes.append(Scene(kind=str(raw.get("kind") or ""), text=str(raw.get("text") or ""),
                            say=str(raw.get("say") or ""), photo=photo, price=str(raw.get("price") or ""),
                            number=int(raw.get("number") or 0), steps=[str(x) for x in raw.get("steps") or []],
                            tag=str(raw.get("tag") or "")))
    return render(scenes, str(spec["out"]), shop=str(spec.get("shop") or ""), link=str(spec.get("link") or ""),
                  end_line=str(spec.get("end_line") or ""), end_details=str(spec.get("end_details") or ""),
                  audio=spec.get("audio") or None, poster=spec.get("poster") or None)


if __name__ == "__main__":  # pragma: no cover - the child process
    import json
    import sys

    _nice()
    with open(sys.argv[1], encoding="utf-8") as handle:
        result = render_job(json.load(handle))
    print(json.dumps(result))
