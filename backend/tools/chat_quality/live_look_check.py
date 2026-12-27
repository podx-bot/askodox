"""Real model check for the live look (owner 2026-12-27): does ONE picture tell where the scale is, never call a clock, a
thermostat or a kitchen "the scale, for sure", and box the digits? The pictures are the Open Images set (CC BY), fetched
for the run only and never committed. Prints counts; it never fails the build on a wrong read: the numbers decide."""
from __future__ import annotations

import io
import json
import os
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
from PIL import Image, ImageDraw, ImageFilter  # noqa: E402

from app.services import ai_usage_meter, camera_eyes, camera_live_look as live  # noqa: E402
from app.services.universal_image_service import UniversalImageService  # noqa: E402

URL = "https://open-images-dataset.s3.amazonaws.com/%s.jpg"
# id: the scale's box in the picture (0..1), and where its digits are (None = a dial or no digits)
SCALES = {
    "test/0ea6259f51481beb": ([0.03, 0.0, 0.94, 1.0], [0.22, 0.80, 0.60, 0.97]),
    "test/2dc9ca49a8c790ba": ([0.23, 0.23, 0.85, 0.93], [0.46, 0.67, 0.59, 0.80]),
    "test/36d96475a9b13a97": ([0.0, 0.0, 0.97, 1.0], [0.27, 0.68, 0.68, 0.87]),
    "test/434ff01fd28bcc13": ([0.02, 0.13, 1.0, 1.0], None),
    "test/4ebfa52f6d06a18c": ([0.09, 0.1, 0.96, 0.9], None),
    "test/523e30caf4d5141c": ([0.2, 0.2, 1.0, 1.0], [0.47, 0.32, 0.62, 0.46]),
    "test/944bc7fef241507d": ([0.04, 0.02, 0.95, 0.95], [0.32, 0.66, 0.54, 0.84]),
    "test/a5caa7cff0aa4033": ([0.26, 0.17, 0.84, 0.98], [0.40, 0.66, 0.69, 0.82]),
    "test/d050aee7060513bb": ([0.07, 0.04, 0.95, 0.9], None),
    "test/dba694b701c70b02": ([0.05, 0.03, 0.97, 0.97], [0.21, 0.70, 0.54, 0.80]),
    "test/e7079743549aa686": ([0.11, 0.1, 0.89, 0.83], [0.62, 0.23, 0.78, 0.35]),
    "validation/355bbd10b3bb3358": ([0.22, 0.12, 0.84, 1.0], [0.24, 0.73, 0.60, 0.88]),
    "validation/7dbfe112f2cb5c28": ([0.01, 0.0, 0.99, 0.98], [0.25, 0.68, 0.60, 0.80]),
    "validation/9e5910be48010369": ([0.0, 0.1, 1.0, 0.94], [0.10, 0.74, 0.60, 0.90]),
}
# a timer, a clock part, a calculator, a thermostat, a mixer, a barometer, kitchens and bars: no shop scale in them
OTHERS = ("test/24ea4d959e0f3053", "test/3b9052dc52241009", "test/5e885dac746e3603", "test/ba117ba69b6e04a3",
          "test/f8c3c17f36b5e432", "validation/528e4bb2e6fda83a",
          "validation/05042cfa44abe4f6", "validation/091af8d4a3c6c6f1", "validation/0b6227bb06345402",
          "validation/0e2868759e7a615c", "validation/10c183f776fe5e73", "validation/1347925c9c5e401d",
          "validation/198a4e01ffd2ba24", "validation/1ead457c867be1cd", "validation/2523ac25dfbfa2f8",
          "validation/2ebea253f54ba55f")


def picture(key: str) -> Image.Image:
    with urllib.request.urlopen(URL % key, timeout=40) as r:  # noqa: S310 - fixed public host
        return Image.open(io.BytesIO(r.read())).convert("RGB")


def jpeg(im: Image.Image) -> bytes:
    im = im.copy()
    im.thumbnail((720, 1280))
    out = io.BytesIO()
    im.save(out, "JPEG", quality=80)
    return out.getvalue()


def small(im: Image.Image, share: float) -> tuple[Image.Image, list[float]]:
    """The same scale standing far away on a brown table: ``share`` of the picture's width."""
    page = Image.new("RGB", (720, 1280), (118, 86, 58))
    ImageDraw.Draw(page).rectangle([0, 0, 720, 560], fill=(176, 168, 150))
    w = int(720 * share)
    im = im.resize((w, int(im.height * w / im.width)))
    x, y = 200, 560 - im.height // 3
    page.paste(im, (x, y))
    return page, [x / 720, y / 1280, (x + w) / 720, (y + im.height) / 1280]


def pixels(prompt: str) -> str:
    """The same question with boxes in pixels of a picture whose size is told."""
    return prompt.replace("(0..1 of width / height)", "in pixels of this %(w)s x %(h)s picture").replace(
        "ONE still picture", "ONE still picture of %(w)s x %(h)s pixels", 1)


def shares(raw, w: int, h: int):
    def box(b):
        return [b[0] / w, b[1] / h, b[2] / w, b[3] / h] if isinstance(b, list) and len(b) == 4 else None

    for row in [*(raw.get("places") or []), *(raw.get("others") or [])]:
        if isinstance(row, dict):
            row["box"] = box(row.get("box"))
            if "digits" in row:
                row["digits"] = box(row["digits"])
    return raw


def main() -> None:
    rows = live.things_of(camera_eyes.plan_for("meat_fish", ["1"], ["chicken"]))
    prompt = live.prompt_for(rows)
    model = UniversalImageService(api_key="", model="", pending_repository=None, live_capture_service=None, client=None,
                                  anthropic_api_key=os.environ["ANTHROPIC_API_KEY"], anthropic_model="claude-haiku-5-5")

    jobs = []
    for key, (box, digits) in SCALES.items():
        im = picture(key)
        jobs.append((key, "near", im, box, digits))
        far, at = small(im.crop((int(box[0] * im.width), int(box[1] * im.height), int(box[2] * im.width), int(box[3] * im.height))), 0.15)
        jobs.append((key, "far", far, at, None))
        jobs.append((key, "blurred", im.filter(ImageFilter.GaussianBlur(max(im.size) / 90)), box, None))
    for key in OTHERS:
        im = picture(key)
        jobs.append((key, "other", im, None, None))
    jobs.append(("dark", "dark", picture("test/dba694b701c70b02").point(lambda v: v // 14), [0.05, 0.03, 0.97, 0.97], None))

    # which way of telling a place does the model get right: shares of the picture, or its pixels?
    jobs = [("shares", *j) for j in jobs] + [("pixels", *j) for j in jobs if j[1] in ("near", "far")]

    def look(job):
        way, key, how, im, box, digits = job
        data = jpeg(im)
        w, h = Image.open(io.BytesIO(data)).size
        text = prompt if way == "shares" else pixels(prompt).replace("%(w)s", str(w)).replace("%(h)s", str(h))
        start = time.time()
        with ai_usage_meter.collect() as used:
            raw, _ = model.analyze_with_prompt([(data, "image/jpeg")], text, fast=True, think=False)
        if way == "pixels":
            raw = shares(raw, w, h)
        out = live.clean(raw, rows)
        return job, out, time.time() - start, used, raw

    tally: dict = {}
    took, tokens = [], [0, 0]
    with ThreadPoolExecutor(4) as pool:
        for (way, key, how, im, box, digits), out, secs, used, raw in pool.map(look, jobs):
            how = how if way == "shares" else f"{how} in pixels"
            scale = next(p for p in out["places"] if p["key"] == "scale")
            took.append(secs)
            for r in used:
                tokens[0] += int(r["input_tokens"])
                tokens[1] += int(r["output_tokens"])
            t = tally.setdefault(how, {"n": 0, "found": 0, "sure": 0, "fit": 0.0, "box ok": 0, "digits ok": 0, "digits": 0, "state": {}})
            t["n"] += 1
            t["found"] += scale["box"] is not None
            t["sure"] += scale["box"] is not None and scale["sure"]
            t["state"][scale["state"]] = t["state"].get(scale["state"], 0) + 1
            fit = live._overlap(scale["box"], box) if scale["box"] and box else 0.0
            t["box ok"] += fit >= 0.5
            t["fit"] = round(t["fit"] + fit, 2)
            if digits:
                t["digits"] += 1
                d = scale["display"]
                cover = 0.0
                if d:
                    cover = max(0.0, min(d[2], digits[2]) - max(d[0], digits[0])) * max(0.0, min(d[3], digits[3]) - max(d[1], digits[1]))
                    cover /= (digits[2] - digits[0]) * (digits[3] - digits[1])
                t["digits ok"] += cover >= 0.6
            print(json.dumps({"key": key, "how": how, "state": scale["state"], "sure": scale["sure"], "fit": round(fit, 2),
                              "box": scale["box"], "display": scale["display"], "secs": round(secs, 1),
                              "seen": [f"{p['key']}{'' if p['sure'] else '?'}" for p in out["places"] if p["box"]],
                              "others": [f"{o['te']} / {o['en']}" for o in out["things"]]}, ensure_ascii=False), flush=True)
    print("\nRESULT")
    for how, t in tally.items():
        print(how, json.dumps(t, ensure_ascii=False))
    took.sort()
    print(f"seconds: middle {took[len(took) // 2]:.1f}, slowest {took[-1]:.1f}; tokens a look: in {tokens[0] // len(jobs)}, out {tokens[1] // len(jobs)}")


if __name__ == "__main__":
    main()
