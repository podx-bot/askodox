"""CAMERA DEMO report: one picture per role -- the demo camera's frame (with the spot / line the owner drew) beside
what ASKODOX did with it (the real app screen when there is one, else the push / answer words the server sent) --
plus report.json with the facts per role. Telugu words, Noto Sans Telugu from the app's own assets.

  python tool/camera_demo/report.py --out OUT --frames FRAMES [--screens OUT/screens] --dest REPORT
"""
from __future__ import annotations

import argparse
import json
import os
import textwrap

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
FONT = os.path.join(ROOT, "assets", "fonts", "noto", "NotoSansTelugu-Regular.ttf")
BOLD = os.path.join(ROOT, "assets", "fonts", "noto", "NotoSansTelugu-Bold.ttf")
# The Telugu font has no capital Latin letters (DVR, ASKODOX) and no tick marks: those runs use DejaVu Sans.
LATIN = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
LATIN_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
SYMBOLS = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(BOLD if bold else FONT, size, layout_engine=ImageFont.Layout.RAQM)


def _kind(ch: str) -> str:
    o = ord(ch)
    if 0x0C00 <= o <= 0x0C7F or o in (0x200C, 0x200D):
        return "te"
    if ch.isspace() or ch.isdigit() or ch in ".,:;!?()'\"/-+=×%&₹·":
        return ""
    if o < 0x2000:
        return "la"
    return "sy"


def say(d: ImageDraw.ImageDraw, xy, text: str, size: int, bold: bool = False, fill=(0, 0, 0)) -> None:
    """Draw mixed Telugu / Latin / symbol text, one font per run."""
    runs, cur, kind = [], "", "te"
    for ch in text:
        k = _kind(ch) or kind
        if k != kind and cur:
            runs.append((kind, cur))
            cur = ""
        kind, cur = k, cur + ch
    if cur:
        runs.append((kind, cur))
    x, y = xy
    for k, t in runs:
        if k == "te":
            f = font(size, bold)
        elif k == "la":
            f = ImageFont.truetype(LATIN_BOLD if bold else LATIN, size, layout_engine=ImageFont.Layout.RAQM)
        else:
            f = ImageFont.truetype(SYMBOLS, size)
        d.text((x, y), t, font=f, fill=fill)
        x += d.textlength(t, font=f)


def load_json(path: str, default=None):
    try:
        return json.load(open(path, encoding="utf-8"))
    except Exception:
        return default


def draw_marks(im: Image.Image, scene: dict) -> Image.Image:
    im = im.copy()
    d = ImageDraw.Draw(im)
    W, H = im.size
    boxes = []
    if isinstance(scene.get("spot"), dict):
        boxes.append(scene["spot"]["box"])
        if scene["spot"].get("digits"):
            boxes.append(scene["spot"]["digits"])
    for s in scene.get("spots") or []:
        boxes.append(s["box"])
    for b in boxes:
        d.rectangle([b[0] * W, b[1] * H, b[2] * W, b[3] * H], outline=(255, 214, 0), width=4)
    if scene.get("line"):
        x1, y1, x2, y2 = scene["line"]
        d.line([x1 * W, y1 * H, x2 * W, y2 * H], fill=(0, 230, 120), width=6)
    return im


def wrap(text: str, width: int) -> list:
    out = []
    for para in text.split("\n"):
        out += textwrap.wrap(para, width) or [""]
    return out


def card(lines: list, w: int, h: int, title: str) -> Image.Image:
    im = Image.new("RGB", (w, h), (18, 30, 38))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([12, 12, w - 12, h - 12], 28, outline=(90, 200, 190), width=3)
    say(d, (40, 36), title, 30, True, fill=(120, 230, 215))
    y = 96
    for ln in lines:
        for part in wrap(ln, 34):
            say(d, (40, y), part, 26, False, fill=(235, 240, 240))
            y += 40
        y += 10
        if y > h - 60:
            break
    # Trim the empty bottom so the card is only as tall as its words.
    bottom = min(h, max(y + 40, 260))
    im = im.crop((0, 0, w, bottom))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([12, 12, w - 12, bottom - 12], 28, outline=(90, 200, 190), width=3)
    return im


def panel(frame: Image.Image, right: Image.Image, title: str, result: str, level: str) -> Image.Image:
    fw = 960
    frame = frame.resize((fw, int(frame.height * fw / frame.width)))
    rh = 860
    right = right.copy()
    right.thumbnail((480, rh))
    H = max(frame.height + 170, right.height + 170)
    W = fw + 520 + 60
    im = Image.new("RGB", (W, H), (245, 243, 236))
    d = ImageDraw.Draw(im)
    say(d, (24, 18), title, 38, True, fill=(20, 40, 50))
    im.paste(frame, (24, 90))
    say(d, (24, 90 + frame.height + 14), "డెమో కెమెరా చూసింది", 24, False, fill=(90, 90, 90))
    im.paste(right, (fw + 60, 90))
    y = 90 + frame.height + 54
    for part in wrap(result, 60):
        say(d, (24, y), part, 26, False, fill=(20, 40, 50))
        y += 38
    color = {"పూర్తి ఆటోమేటిక్": (20, 140, 80), "సెమీ ఆటోమేటిక్": (200, 130, 0), "మాన్యువల్": (190, 50, 40)}.get(level, (60, 60, 60))
    d.rounded_rectangle([fw + 60, H - 70, W - 24, H - 20], 18, fill=color)
    say(d, (fw + 80, H - 66), f"ఇప్పుడు: {level}", 28, True, fill=(255, 255, 255))
    return im


LEVEL_COLOR = {"పూర్తి ఆటోమేటిక్": (20, 140, 80), "సెమీ ఆటోమేటిక్": (200, 130, 0), "మాన్యువల్": (190, 50, 40)}


def summary(roles: list, frames_dir: str, dest: str) -> str:
    """One picture with every role: small camera frame, the role, its level today, what full automatic still needs."""
    row, W = 132, 1540
    im = Image.new("RGB", (W, 100 + row * len(roles)), (245, 243, 236))
    d = ImageDraw.Draw(im)
    say(d, (24, 22), "ప్రతి కెమెరా ఇప్పుడు ఏ స్థాయిలో ఉంది", 40, True, fill=(20, 40, 50))
    for i, r in enumerate(roles):
        y = 100 + i * row
        if i % 2 == 0:
            d.rectangle([0, y, W, y + row], fill=(236, 233, 224))
        th = Image.open(os.path.join(frames_dir, r["frame"])).convert("RGB")
        th.thumbnail((200, row - 16))
        im.paste(th, (16, y + 8))
        say(d, (236, y + 14), r["title"], 28, True, fill=(20, 40, 50))
        say(d, (236, y + 62), "కావాలి: " + r.get("need", ""), 24, False, fill=(70, 70, 70))
        c = LEVEL_COLOR.get(r["level"], (60, 60, 60))
        d.rounded_rectangle([W - 330, y + 34, W - 20, y + 94], 18, fill=c)
        say(d, (W - 310, y + 44), r["level"], 28, True, fill=(255, 255, 255))
    path = os.path.join(dest, "0_summary.jpg")
    im.save(path, quality=88)
    return "0_summary.jpg"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--frames", required=True)
    ap.add_argument("--screens", default="")
    ap.add_argument("--roles", required=True, help="roles.json written by judge.py")
    ap.add_argument("--dest", required=True)
    a = ap.parse_args()
    os.makedirs(a.dest, exist_ok=True)
    scenes = load_json(os.path.join(a.frames, "scenes.json"), {})
    screens = load_json(os.path.join(a.screens, "screens.json"), {}) if a.screens else {}
    roles = load_json(a.roles, [])
    made = []
    for r in roles:
        frame = Image.open(os.path.join(a.frames, r["frame"])).convert("RGB")
        if r.get("scene") in scenes:
            frame = draw_marks(frame, scenes[r["scene"]])
        right = None
        shot = screens.get(r.get("screen") or "", {}).get("shot") if r.get("screen") else None
        if shot and os.path.exists(os.path.join(a.screens, "shots", shot)):
            right = Image.open(os.path.join(a.screens, "shots", shot)).convert("RGB")
        if right is None and r.get("extra") and os.path.exists(os.path.join(a.out, r["extra"])):
            right = Image.open(os.path.join(a.out, r["extra"])).convert("RGB")
        if right is None:
            right = card(r.get("card") or [r["result"]], 480, 860, r.get("card_title") or "ASKODOX చేసింది")
        im = panel(frame, right, r["title"], r["result"], r["level"])
        name = f"{r['key']}.jpg"
        im.save(os.path.join(a.dest, name), quality=85)
        made.append(name)
    if roles and all(r.get("need") for r in roles):
        made.insert(0, summary(roles, a.frames, a.dest))
    json.dump({"panels": made}, open(os.path.join(a.dest, "panels.json"), "w"))
    print("panels", made)


if __name__ == "__main__":
    main()
