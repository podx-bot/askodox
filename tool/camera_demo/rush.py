"""Camera demo, RUSH (owner 2026-12-20: "ఫాస్ట్ మూవింగ్ కెమెరాలో నడిపారా? crowd rush camera chesra"). Moving crowds drawn
over the demo CCTV backgrounds, one JPEG every 0.6 s (the camera phone's look rate), with the TRUE numbers kept beside
them, so every count the phone makes can be checked: people crossing the door line in groups and running, a bunch at
the counter, two boys unloading at once, a runner at night, vehicles passing on the road.

People are simple drawn figures (head, shirt, trousers, random colours, some close to the floor colour) that grow as
they come nearer the camera. The phone's counting looks at a 48 x 32 grey grid, so what matters is size, speed,
contrast and people overlapping -- not faces.

  python tool/camera_demo/rush.py SRC OUT      (SRC = fetch_images.py output)
Writes OUT/<scene>/NNNN.jpg and OUT/rush.json (frames, the line / boxes the owner would draw, and the truth).
"""
import json
import math
import os
import random
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

W, H = 960, 540
DT = 0.6  # seconds between two looks of one camera
rnd = random.Random(20261220)

SHIRTS = [(200, 40, 40), (30, 90, 200), (240, 240, 235), (40, 40, 40), (230, 180, 40), (60, 150, 80), (150, 140, 130),
          (170, 160, 150), (120, 60, 140), (250, 120, 30)]
SKIN = [(150, 100, 70), (120, 80, 55), (175, 125, 90), (95, 65, 45)]


def bg(src, name):
    return Image.open(os.path.join(src, name + ".jpg")).convert("RGB").resize((W, H), Image.LANCZOS)


def noise(im, amount=3.0):
    a = np.asarray(im, dtype=np.float32) + np.random.default_rng(rnd.randrange(1 << 30)).normal(0, amount, (H, W, 1))
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


class Person:
    """A walker: x, y = feet (0..1 of the frame); size grows with y (nearer = bigger)."""

    def __init__(self, path, t0, speed, carry=False, wide=1.0):
        self.path, self.t0, self.speed, self.carry, self.wide = path, t0, speed, carry, wide
        self.shirt = rnd.choice(SHIRTS)
        self.pants = rnd.choice([(40, 40, 60), (70, 60, 50), (30, 30, 30), (180, 170, 150)])
        self.skin = rnd.choice(SKIN)
        segs = [math.dist(path[i], path[i + 1]) for i in range(len(path) - 1)]
        self.length = sum(segs)
        self.segs = segs
        self.wait = [0.0] * len(path)  # seconds standing at each point

    def at(self, t):
        """Feet position at time t, or None before start / after the end."""
        if t < self.t0:
            return None
        d = (t - self.t0) * self.speed
        for i, s in enumerate(self.segs):
            w = self.wait[i]
            if d <= w * self.speed:
                return self.path[i]
            d -= w * self.speed
            if d <= s:
                f = d / s if s else 0
                return (self.path[i][0] + f * (self.path[i + 1][0] - self.path[i][0]),
                        self.path[i][1] + f * (self.path[i + 1][1] - self.path[i][1]))
            d -= s
        if self.wait[-1] and d <= self.wait[-1] * self.speed:
            return self.path[-1]
        return None


def height_at(y, near=0.62, far=0.16, y_far=0.3, y_near=1.0):
    f = max(0.0, min(1.0, (y - y_far) / (y_near - y_far)))
    return far + f * (near - far)


def draw_person(d, p, x, y, hfun, t):
    h = hfun(y) * H
    w = h * 0.32 * p.wide
    cx, fy = x * W, y * H
    step = math.sin(t * 6 + p.t0) * w * 0.15
    # legs, body, head
    d.rectangle([cx - w * 0.3 + step, fy - h * 0.45, cx - w * 0.05 + step, fy], fill=p.pants)
    d.rectangle([cx + w * 0.05 - step, fy - h * 0.45, cx + w * 0.3 - step, fy], fill=p.pants)
    d.rounded_rectangle([cx - w / 2, fy - h * 0.82, cx + w / 2, fy - h * 0.42], radius=int(w * 0.2), fill=p.shirt)
    r = h * 0.09
    d.ellipse([cx - r, fy - h * 0.82 - 2 * r, cx + r, fy - h * 0.82], fill=p.skin)
    if p.carry:  # a crate on the head
        d.rectangle([cx - w * 0.7, fy - h * 0.82 - 2 * r - h * 0.18, cx + w * 0.7, fy - h * 0.82 - 2 * r + 2],
                    fill=(40, 110, 200))


def render(base, people, t, hfun, vehicles=(), grey=False):
    im = base.copy()
    d = ImageDraw.Draw(im)
    drawn = [(p, p.at(t)) for p in people]
    for veh in vehicles:
        v = veh(t)
        if v:
            d.rounded_rectangle(v[0], radius=12, fill=v[1])
    for p, pos in sorted([x for x in drawn if x[1]], key=lambda x: x[1][1]):  # far first, near on top
        draw_person(d, p, pos[0], pos[1], hfun, t)
    if grey:  # night (IR) picture
        im = im.convert("L").convert("RGB")
    return noise(im.filter(ImageFilter.GaussianBlur(0.6)))


def crossings(people, line, t_end):
    """TRUE in / out crossings of the line y = line (feet), sampled finely."""
    ins = outs = 0
    for p in people:
        prev = None
        t = p.t0
        while t <= t_end:
            pos = p.at(t)
            if pos is not None and prev is not None:
                if prev[1] < line <= pos[1]:
                    outs += 1  # walking towards the camera = going out of the shop
                elif prev[1] >= line > pos[1]:
                    ins += 1
            if pos is not None:
                prev = pos
            t += 0.05
    return ins, outs


def walkway(y):
    """The walkway's left / right edge (0..1) at height y in the entrance picture."""
    f = (y - 0.3) / 0.7
    return 0.40 - 0.12 * f, 0.56 + 0.12 * f


def scene_door(src, out):
    """Entrance: 40 people in 90 s, groups of 1-4 side by side, some running; in and out."""
    base = bg(src, "unload_empty")
    people, t = [], 1.0
    while len(people) < 40:
        group = rnd.choice([1, 1, 2, 2, 3, 4])
        going_in = rnd.random() < 0.65
        run = rnd.random() < 0.2
        speed = (0.75 if run else 0.25) * rnd.uniform(0.9, 1.1)  # frame-heights per second
        for k in range(group):
            off = (k - (group - 1) / 2) * 0.05
            lo, hi = walkway(1.0)
            near = (0.5 * (lo + hi) + off * 2.2, 1.05)
            lo2, hi2 = walkway(0.32)
            far = (0.5 * (lo2 + hi2) + off * 0.6, 0.32)
            path = [near, far] if going_in else [far, near]
            people.append(Person(path, t + rnd.uniform(0, 0.3), speed))
        t += rnd.uniform(0.8, 3.2)
    end = t + 6
    line = 0.62
    return write(out, "door", base, people, end, height_at, truth={"in_out": crossings(people, line, end)},
                 setup={"line": [0.25, line, 0.75, line], "inside": "a"})


def scene_queue(src, out):
    """Counter: people pile up to 8 in a bunch (shoulder to shoulder), then the cashier clears them."""
    base = bg(src, "queue_quiet")
    people = []
    slots = [(0.10 + 0.075 * (i % 4) + 0.035 * (i // 4), 0.62 + 0.12 * (i // 4)) for i in range(8)]
    for i, s in enumerate(slots):
        start = (0.05 + 0.08 * (i % 4), 1.1)
        arrive = 2 + i * 3.0
        p = Person([start, s, (0.02, 1.1)], arrive, 0.35)
        p.wait = [0.0, 40 - i * 3.0 + i * 4.0, 0.0]
        people.append(p)
    end = 75
    hf = lambda y: height_at(y, near=0.75, far=0.3, y_far=0.4)
    box = [0.0, 0.3, 0.42, 1.0]
    truth = []
    t = 0.0
    while t <= end:
        n = sum(1 for p in people if (pos := p.at(t)) and box[0] <= pos[0] <= box[2] and box[1] <= pos[1] <= box[3]
                and pos[1] < 1.0)
        truth.append(n)
        t += DT
    return write(out, "queue", base, people, end, hf, truth={"in_box": truth, "peak": max(truth)},
                 setup={"zone": box})


def scene_unload(src, out):
    """Two boys unloading at once, fast: 12 trips in about 60 s (crates on their heads)."""
    base = bg(src, "unload_empty")
    people = []
    t = 1.0
    for trip in range(6):
        for boy in range(2):
            x0 = 0.42 + 0.06 * boy
            p = Person([(0.25, 0.95), (x0, 0.55), (0.48, 0.33)], t + boy * 0.8, 0.45, carry=True)
            people.append(p)
            back = Person([(0.48, 0.33), (x0 + 0.04, 0.55), (0.25, 0.95)], t + boy * 0.8 + 2.4, 0.55)
            people.append(back)
        t += 5.0
    end = t + 6
    line = 0.42
    ins, outs = crossings(people, line, end)
    return write(out, "unload", base, people, end, height_at, truth={"trips_in": ins, "back_out": outs},
                 setup={"line": [0.25, line, 0.75, line], "inside": "a"})


def night_scene(name, path, t0, speed, wait=None):
    def make(src, out):
        base = bg(src, "night_empty")
        p = Person(path, t0, speed)
        if wait:
            p.wait = wait
        hf = lambda y: height_at(y, near=0.55, far=0.2)
        return write(out, name, base, [p], 40, hf, truth={"people": 1, "from": t0}, setup={}, grey=True)
    return make


# Night (the shop is shut): a man runs across in about 1.2 s; one walks across in about 6 s; one comes in and stands.
scene_night_run = night_scene("night_run", [(0.05, 0.85), (0.95, 0.80)], 10.0, 0.75)
scene_night_walk = night_scene("night_walk", [(0.05, 0.85), (0.95, 0.80)], 10.0, 0.15)
scene_night_stay = night_scene("night_stay", [(0.05, 0.85), (0.45, 0.75), (0.05, 0.85)], 10.0, 0.2, [0.0, 20.0, 0.0])


def scene_road(src, out):
    """Entrance with the road in view: bikes / an auto pass along the road (never into the shop), 3 people walk in."""
    base = bg(src, "unload_empty")
    people = [Person([(0.5, 1.05), (0.48, 0.32)], 4 + 6 * i, 0.3) for i in range(3)]

    def vehicle(t0, speed, w, h, y, color):
        def f(t):
            x = (t - t0) * speed - w
            if x < -w or x > 1.0:
                return None
            return ([x * W, (y - h) * H, (x + w) * W, y * H], color)
        return f

    vehicles = [vehicle(2 + 3 * i, rnd.choice([0.5, 0.9, 1.4]), rnd.choice([0.12, 0.2, 0.3]), rnd.choice([0.12, 0.2]),
                        0.5 + rnd.uniform(-0.05, 0.05), rnd.choice(SHIRTS)) for i in range(8)]
    line = 0.62
    end = 30
    return write(out, "road", base, people, end, height_at, truth={"in_out": crossings(people, line, end)},
                 setup={"line": [0.3, line, 0.7, line], "inside": "a"}, vehicles=vehicles)


def write(out, name, base, people, end, hfun, truth, setup, vehicles=(), grey=False):
    d = os.path.join(out, name)
    os.makedirs(d, exist_ok=True)
    frames = []
    t, i = 0.0, 0
    while t <= end:
        i += 1
        f = f"{i:04d}.jpg"
        render(base, people, t, hfun, vehicles, grey).save(os.path.join(d, f), quality=88)
        frames.append({"f": f, "t": round(t, 2)})
        t += DT
    print(name, len(frames), "frames", truth if name != "queue" else {"peak": truth["peak"]})
    return name, {"frames": frames, "dt": DT, "truth": truth, **setup}


def main():
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    scenes = dict(f(src, out) for f in (scene_door, scene_queue, scene_unload, scene_night_run, scene_night_walk, scene_night_stay, scene_road))
    json.dump(scenes, open(os.path.join(out, "rush.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
