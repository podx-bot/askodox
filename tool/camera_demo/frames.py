"""Camera demo: turn the demo CCTV pictures into short "videos" (one JPEG per second) for each role's camera, the way a
fixed camera would see it: only the part that really changes (goods put down, a man walking with a crate, people
coming to the counter, a drawer, a torch at night) changes; the rest of the picture stays still, with light sensor
noise like a real camera. Writes <out>/<scene>/NNNN.jpg and <out>/scenes.json (frame list + the spots drawn at setup).
"""
import json
import os
import random
import sys

import numpy as np
from PIL import Image, ImageFilter
from scipy import ndimage

W, H = 960, 540
rnd = random.Random(7)


def load(src, name):
    return Image.open(os.path.join(src, name + ".jpg")).convert("RGB").resize((W, H), Image.LANCZOS)


def arr(im):
    return np.asarray(im, dtype=np.float32)


def change_mask(a, b, th=45, min_share=0.002, grow=8):
    d = np.abs(arr(a) - arr(b)).max(axis=2) > th
    d = ndimage.binary_opening(d, iterations=2)
    lab, n = ndimage.label(d)
    keep = np.zeros_like(d)
    for i, s in enumerate(ndimage.sum(d, lab, range(1, n + 1)), 1):
        if s >= min_share * d.size:
            keep |= lab == i
    keep = ndimage.binary_closing(keep, iterations=grow)
    keep = ndimage.binary_fill_holes(keep)
    keep = ndimage.binary_dilation(keep, iterations=grow // 2)
    soft = ndimage.gaussian_filter(keep.astype(np.float32), 3)
    return np.clip(soft, 0, 1)[..., None]


def box_mask(m, pad=0.02, feather=6):
    """The changed area's bounding box (padded, soft edges): keeps a whole person even where the shirt matches the floor."""
    ys, xs = np.nonzero(m[..., 0] > 0.5)
    x0, x1 = max(0, xs.min() - int(pad * W)), min(W, xs.max() + int(pad * W))
    y0, y1 = max(0, ys.min() - int(pad * H)), min(H, ys.max() + int(pad * H))
    b = np.zeros((H, W), np.float32)
    b[y0:y1, x0:x1] = 1
    return np.clip(ndimage.gaussian_filter(b, feather), 0, 1)[..., None]


def rect_mask(box, feather=5):
    b = np.zeros((H, W), np.float32)
    b[int(box[1] * H):int(box[3] * H), int(box[0] * W):int(box[2] * W)] = 1
    return np.clip(ndimage.gaussian_filter(b, feather), 0, 1)[..., None]


def paste(base, top, m):
    return Image.fromarray(np.clip(arr(base) * (1 - m) + arr(top) * m, 0, 255).astype(np.uint8))


def noise(im, amount=3.0):
    a = arr(im) + np.random.default_rng(rnd.randrange(1 << 30)).normal(0, amount, (H, W, 1))
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def shift(m, top, dx, dy, scale=1.0):
    """The masked thing of [top] moved by (dx, dy) shares of the frame (and scaled about its centre)."""
    ys, xs = np.nonzero(m[..., 0] > 0.5)
    cx, cy = xs.mean(), ys.mean()
    thing = Image.fromarray(np.clip(arr(top), 0, 255).astype(np.uint8))
    alpha = Image.fromarray((m[..., 0] * 255).astype(np.uint8))
    if scale != 1.0:
        thing = thing.resize((int(W * scale), int(H * scale)))
        alpha = alpha.resize((int(W * scale), int(H * scale)))
    canvas, a2 = Image.new("RGB", (W, H)), Image.new("L", (W, H))
    ox = int(cx - cx * scale + dx * W)
    oy = int(cy - cy * scale + dy * H)
    canvas.paste(thing, (ox, oy))
    a2.paste(alpha, (ox, oy))
    return canvas, (arr(a2) / 255.0)[..., None]


class Scene:
    def __init__(self, out, name):
        self.dir = os.path.join(out, name)
        os.makedirs(self.dir, exist_ok=True)
        self.frames = []
        self.n = 0

    def add(self, im, secs=1, label=""):
        self.n += 1
        f = f"{self.n:04d}.jpg"
        noise(im).save(os.path.join(self.dir, f), quality=88)
        self.frames.append({"f": f, "secs": secs, "label": label})


def main():
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    scenes = {}

    # 1. CASHIER: the bill counter. Empty, a hand puts 2 tea + Parle-G + Good Day down, they lie still, taken away.
    empty, goods = load(src, "counter_empty"), load(src, "counter_goods")
    m = change_mask(empty, goods)
    s = Scene(out, "counter")
    for _ in range(8):
        s.add(empty, 1, "empty counter")
    for k in (0.25, 0.55, 0.8):  # things arriving: moving, half there
        t, mm = shift(m, goods, 0, 0.12 * (1 - k))
        s.add(paste(empty, t, mm * k), 1, "goods being put down")
    for _ in range(10):
        s.add(goods, 1, "goods lie still")
    for k in (0.7, 0.3):
        t, mm = shift(m, goods, 0, 0.1 * (1 - k))
        s.add(paste(empty, t, mm * k), 1, "goods taken away")
    for _ in range(6):
        s.add(empty, 1, "empty counter")
    scenes["counter"] = {"frames": s.frames, "ref_frame": s.frames[0]["f"],
                         "spot": {"place": "counter_bill", "box": [0.22, 0.40, 0.88, 0.82]},
                         "mask": [0.76, 0.36, 0.86, 0.54]}

    # 2. BOY / GOODS IN: crates of live chickens carried from the van into the chicken shop, 5 trips, across a line.
    e2, c2 = load(src, "unload_empty"), load(src, "unload_carry")
    m2 = rect_mask([0.41, 0.38, 0.61, 1.0])  # the man + crate (his shirt matches the floor, so drawn by hand)
    s = Scene(out, "unload")
    for _ in range(6):
        s.add(e2, 1, "passage empty")
    for trip in range(5):
        for k in range(9):  # far (near the garage) -> near the camera
            f = k / 8
            t, mm = shift(m2, c2, rnd.uniform(-0.01, 0.01), -0.33 * (1 - f), 0.65 + 0.35 * f)
            s.add(paste(e2, t, mm), 1, f"trip {trip + 1}: carrying a crate")
        for _ in range(6):
            s.add(e2, 1, "passage empty")
    scenes["unload"] = {"frames": s.frames, "line": [0.25, 0.42, 0.75, 0.42], "inside": "b"}

    # 3. SCALE (chicken shop counter scale): empty pan 0.000 -> a chicken 1.250 -> empty, twice.
    se, sc = load(src, "scale_empty"), load(src, "scale_chicken")
    s = Scene(out, "scale")
    for rep in range(3):
        for _ in range(5):
            s.add(se, 1, "pan empty 0.000")
        for _ in range(6):
            s.add(sc, 1, "chicken on the pan 1.250")
    for _ in range(25):
        s.add(se, 1, "pan empty 0.000")
    scenes["scale"] = {"frames": s.frames, "ref_frame": s.frames[0]["f"],
                       "spot": {"place": "counter_scale", "box": [0.25, 0.20, 0.72, 0.62],
                                "digits": [0.30, 0.71, 0.80, 0.88], "decimals": 3}}

    # 4. CASH DRAWER: used 3 times.
    dc, do = load(src, "drawer_closed"), load(src, "drawer_open")
    s = Scene(out, "drawer")
    for rep in range(3):  # three cash sales, a minute apart
        for _ in range(35):
            s.add(dc, 1, "drawer")
        for _ in range(12):
            s.add(do, 1, "drawer open, cash taken / given")
    for _ in range(30):
        s.add(dc, 1, "drawer")
    scenes["drawer"] = {"frames": s.frames, "ref_frame": s.frames[0]["f"],
                        "spot": {"place": "drawer", "box": [0.36, 0.55, 0.70, 0.82]}}

    # 5. QUEUE: cashier at the counter, nobody waiting -> cashier gone, 3 people wait with baskets for 6 minutes.
    qq, qw = load(src, "queue_quiet"), load(src, "queue_waiting")
    s = Scene(out, "queue")
    for _ in range(20):
        s.add(qq, 2, "cashier at the counter, nobody waiting")
    for k in range(200):  # 400 s
        s.add(qw, 2, "3 people wait, nobody at the counter")
    scenes["queue"] = {"frames": s.frames, "ref_frames": {"counter": s.frames[0]["f"], "staff": s.frames[-1]["f"]},
                       "spots": [{"place": "counter", "box": [0.04, 0.12, 0.40, 1.0]},
                                 {"place": "staff", "box": [0.40, 0.28, 0.50, 0.70]}]}

    # 6. NIGHT GUARD: closed shop at 2 am, a person with a torch walks in the aisle.
    ne, npp = load(src, "night_empty"), load(src, "night_person")
    m6 = change_mask(ne, npp, th=40)
    s = Scene(out, "night")
    for _ in range(20):
        s.add(ne, 2, "shop closed, empty")
    for k in range(10):
        t, mm = shift(m6, npp, -0.03 + 0.006 * k, 0.02 * k, 1.0 + 0.04 * k)
        s.add(paste(ne, t, mm), 2, "a person with a torch inside")
    for _ in range(10):
        s.add(ne, 2, "shop closed, empty")
    scenes["night"] = {"frames": s.frames}

    # 7-9: single pictures the server reads (sales floor rack camera, delivery packing photo, cash drawer photo)
    for name in ("rack_full", "rack_empty", "rack_shelf_empty", "packing", "drawer_open", "counter_goods", "cashier_present",
                 "queue_waiting", "unload_carry", "scale_chicken", "night_person", "counter_empty"):
        load(src, name).save(os.path.join(out, name + ".jpg"), quality=90)
    json.dump(scenes, open(os.path.join(out, "scenes.json"), "w"), indent=1)
    for k, v in scenes.items():
        print(k, len(v["frames"]), "frames")


if __name__ == "__main__":
    main()
