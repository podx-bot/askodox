"""Real model check for the counter camera (owner 2026-12-25): can it read notes lying on a counter from a phone above
it, and does ONLY the one hand sign count? Pictures come from public repositories cloned next to this file by the
workflow (never committed here). Prints counts, never fails the build on a wrong read: the numbers decide what we build.
"""
from __future__ import annotations

import io
import os
import random
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from PIL import Image, ImageFilter, ImageOps  # noqa: E402

from app.services import camera_view, counter_cash, hand_sign  # noqa: E402
from app.services.universal_image_service import UniversalImageService  # noqa: E402

DATA = Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/eyes")
NOTES = DATA / "notes" / "test_images"
SIGNS = DATA / "hagrid" / "images" / "gestures.png"
MIXED = {
    "test3_m1": (100, 50, 20), "test3_m2": (100, 50, 10), "test3_m3": (500, 100, 50), "test3_m4": (2000, 200, 100),
    "test3_m5": (2000, 500, 200), "test3_m6": (2000, 100, 50), "test3_m7": (2000, 200, 100),
    "test4_m1": (2000, 200, 100, 50), "test4_m10": (500, 200, 100, 50), "test4_m11": (2000, 100, 50, 20),
    "test4_m12": (2000, 200, 100, 50), "test4_m13": (2000, 500, 200, 100), "test4_m2": (2000, 100, 50, 20),
    "test4_m3": (500, 200, 100, 50), "test4_m4": (2000, 50, 20, 10), "test4_m5": (500, 50, 20, 10),
    "test4_m6": (100, 50, 20, 10), "test4_m7": (2000, 500, 200, 100), "test4_m8": (100, 50, 20, 10),
    "test4_m9": (500, 50, 20, 10)}
FLAT = {500: ("500Rupees/500_2.jpg", "500Rupees/500_8.jpg", "500Rupees/500_4.jpg"),
        200: ("200Rupees/200_7.jpg", "200Rupees/200_8.jpg"), 100: ("100Rupees/100_6.jpg",),
        50: ("50Rupees/50_10.jpg", "50Rupees/50_2.jpg"), 20: ("20Rupees/20_1.jpg", "20Rupees/20_2.jpg"),
        10: ("10Rupees/10_1.jpg", "10Rupees/10_6.jpg")}
ROWS = [("call dislike fist four like mute grabbing grip", 52), ("ok one palm peace peace_inv rock point pinkie", 254),
        ("stop stop_inv three three2 two_up two_up_inv mid three3", 457)]
COLS = (95, 260, 425, 590, 755, 920, 1085, 1250)
LAST = ("gun thumb_index thumb_index2 holy timeout take_photo xsign heart heart2", 659,
        (14, 178, 343, 508, 673, 838, 1003, 1168, 1333))


def jpeg(im: Image.Image, quality: int = 80) -> bytes:
    out = io.BytesIO()
    im.convert("RGB").save(out, "JPEG", quality=quality)
    return out.getvalue()


def counter(rng: random.Random, values, how: str) -> Image.Image:
    """Notes on a dark counter seen from about two feet above: a note is a fifth of the picture's width."""
    s = 1.5 if how != "small" else 1.0  # 1500 wide; "small" = the 1000 wide picture of the first run
    im = Image.new("RGB", (int(1000 * s), int(750 * s)), (92, 74, 58))
    for i, v in enumerate(values):
        note = ImageOps.exif_transpose(Image.open(NOTES / rng.choice(FLAT[v]))).convert("RGBA").resize((int(210 * s), int(96 * s)))
        if how == "folded":  # half the note is folded under
            note = note.crop((0, 0, int(118 * s), note.height)) if rng.random() < .5 else note.crop((int(92 * s), 0, note.width, note.height))
        note = note.rotate(rng.uniform(0, 360), expand=True, resample=Image.BICUBIC)
        x, y = (60 + i % 3 * 300 + rng.randint(0, 50), 60 + i // 3 * 320 + rng.randint(0, 60))
        if how == "overlap":
            x, y = 330 + i * 85, 250 + i * 55
        im.paste(note, (int(x * s), int(y * s)), note)
    if how == "dim":
        im = im.point(lambda p: int(p * .4)).filter(ImageFilter.GaussianBlur(1.0))
    return im


def main() -> int:
    svc = UniversalImageService(api_key="", model="", pending_repository=None, live_capture_service=None,
                                anthropic_api_key=os.environ["ANTHROPIC_API_KEY"])

    def notes(job):
        kind, name, data, truth = job
        got = counter_cash.clean(svc._analyze_claude(counter_cash.PROMPT, data, "image/jpeg"))
        want = Counter(v for v in truth if v != 2000)  # 2000 is always a question
        return kind, name, Counter(got["notes"]) == want, not got["doubt"], dict(want), got["notes"], f"doubt {got['doubt']}"

    jobs = []
    for name, truth in MIXED.items():
        im = ImageOps.exif_transpose(Image.open(NOTES / "MixedImages" / f"{name}.jpg")).convert("RGB")
        im.thumbnail((1100, 1100))
        jobs.append(("real", name, jpeg(im), truth))
    rng = random.Random(26)
    for how in ("flat", "small", "folded", "overlap", "dim"):
        for n in range(12):
            values = [rng.choice(list(FLAT)) for _ in range(rng.choice((1, 2, 3)))]
            jobs.append((how, f"{how}{n}", jpeg(counter(rng, values, how)), values))
    with ThreadPoolExecutor(4) as pool:
        rows = list(pool.map(notes, jobs))
    for kind in ("real", "flat", "small", "folded", "overlap", "dim"):
        part = [r for r in rows if r[0] == kind]
        right, wrong_sure = sum(r[2] for r in part), sum(not r[2] and r[3] for r in part)
        print(f"NOTES {kind}: right {right}/{len(part)}, wrong and said sure {wrong_sure}")
    for r in rows:
        if not r[2]:
            print("  MISS", r[1], "want", r[4], "got", r[5], r[6])

    sheet = Image.open(SIGNS).convert("RGB")
    k = sheet.width / 1500
    tiles = [(n, (x, y)) for names, y in ROWS for n, x in zip(names.split(), COLS)]
    tiles += [(n, (x, LAST[1])) for n, x in zip(LAST[0].split(), LAST[2])]
    looks = []
    for n, (x, y) in tiles:
        t = sheet.crop(tuple(int(v * k) for v in (x, y, x + 154, y + 153)))
        looks += [(n, "big", t.resize((400, 400)))]
        room = Image.new("RGB", (800, 600), (120, 110, 100))
        room.paste(t.resize((150, 150)), (420, 210))
        looks += [(n, "far", room), (n, "mirror", ImageOps.mirror(t).rotate(20, fillcolor=(190, 190, 190)).resize((300, 300)))]

    def sign(job):
        n, how, im = job
        return n, how, hand_sign.clean(svc._analyze_claude(hand_sign.PROMPT, jpeg(im), "image/jpeg"))["done"]

    with ThreadPoolExecutor(4) as pool:
        seen = list(pool.map(sign, looks))
    print("SIGN shown and seen:", [(h, d) for n, h, d in seen if n == "call"])
    wrong = [(n, h) for n, h, d in seen if n != "call" and d]
    print(f"SIGN other hands taken for it: {len(wrong)}/{sum(n != 'call' for n, _, _ in seen)}", wrong)

    # the view talk: money wanted from above a table of notes fits; the same from a picture of one far person does not
    want = {"way": "counter", "en": "Money on the counter", "look": "the counter top from above, notes and goods on it"}
    far = Image.open(DATA / "hagrid" / "images" / "example.jpeg").convert("RGB")
    table = ImageOps.exif_transpose(Image.open(NOTES / "MixedImages" / "test4_m1.jpg")).convert("RGB")
    for name, im in (("table", table), ("person", far)):
        im.thumbnail((640, 640))
        for w in (None, want):
            out = camera_view.clean(svc._analyze_claude(camera_view.prompt_for(w), jpeg(im), "image/jpeg"), w)
            print("SIGN VIEW", name, "want" if w else "none", out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
