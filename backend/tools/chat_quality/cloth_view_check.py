"""Does the real model find the border and the pallu of a saree? Drawn sarees (tool/saree_360/look.py), laid straight, turned and seen aslant, one
without a pallu; the pieces are compared with where they truly are. Pictures of the pieces: build/saree_360/real/. About Rs 5 a run."""
import io
import math
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..")
sys.path[:0] = [os.path.join(ROOT, "backend"), os.path.join(ROOT, "tool", "saree_360")]
from PIL import Image  # noqa: E402

import look  # noqa: E402
from app.services import cloth_view as cv  # noqa: E402
from app.services.universal_image_service import UniversalImageService  # noqa: E402

OUT = os.path.join(ROOT, "build", "saree_360", "real")


def near(piece: bytes, colour, at=(0.5, 0.5)) -> bool:
    p = Image.open(io.BytesIO(piece)).convert("RGB").resize((40, 40), Image.Resampling.BOX)
    return math.dist(p.getpixel((round(39 * at[0]), round(39 * at[1]))), colour) < 75


def share(piece: bytes, colour) -> float:
    p = Image.open(io.BytesIO(piece)).convert("RGB").resize((60, 60))
    return sum(math.dist(c, colour) < 60 for c in p.getdata()) / 3600


def main() -> int:
    os.makedirs(OUT, exist_ok=True)
    service = UniversalImageService(api_key="", model="", pending_repository=None, live_capture_service=None, client=object(),
                                    anthropic_api_key=os.environ["ANTHROPIC_API_KEY"])
    flat = look.saree_photo()
    aslant = flat.transform(flat.size, Image.Transform.PERSPECTIVE, cv._solve(
        *(lambda pairs: ([r for (x, y), (u, v) in pairs for r in ([x, y, 1, 0, 0, 0, -u * x, -u * y], [0, 0, 0, x, y, 1, -v * x, -v * y])],
                         [t for _, uv in pairs for t in uv]))([((180, 90), (0, 0)), ((1820, 0), (2000, 0)), ((2000, 1500), (2000, 1500)), ((0, 1410), (0, 1500))])),
        Image.Resampling.BICUBIC, fillcolor=(206, 198, 186))
    cases = {"straight": (flat, True), "aslant": (aslant, True), "turned": (flat.rotate(90, expand=True), True), "no_pallu": (flat.crop((0, 0, 1120, 1500)), False)}
    bad = 0
    for name, (picture, has_pallu) in cases.items():
        box = io.BytesIO()
        picture.save(box, "JPEG", quality=90)
        small = picture.copy()
        small.thumbnail((1500, 1500))
        sent = io.BytesIO()
        small.save(sent, "JPEG", quality=88)
        read = cv.reader(service, "te")(sent.getvalue(), "image/jpeg")
        parts = cv.parts_reader(service)(sent.getvalue(), "image/jpeg")
        print(name, "cloth", read.get("cloth"), read.get("corners"), "parts", parts, flush=True)
        try:
            made = cv.cloth_from(box.getvalue(), read, parts)
        except cv.Refused as why:
            print("BAD", name, "refused", why)
            bad += 1
            continue
        for part in ("cloth", "border", "pallu"):
            if made.get(part):
                open(os.path.join(OUT, f"{name}-{part}.webp"), "wb").write(made[part])
        checks = {"body is the body": any(near(made["cloth"], look.GREEN, at) for at in ((.5, .5), (.3, .4), (.2, .7))), "no red in the body": share(made["cloth"], look.RED) < .04, "border found": "border" in made, "pallu as it is": ("pallu" in made) == has_pallu}
        if "border" in made:
            checks["border holds no body"] = near(made["border"], look.RED, (.5, .95)) or near(made["border"], look.RED, (.5, .85))
        if "pallu" in made and has_pallu:
            checks["pallu is the pallu"] = near(made["pallu"], look.RED, (.2, .3)) or near(made["pallu"], look.RED, (.3, .8))
            checks["no body in the pallu"] = share(made["pallu"], look.GREEN) < .12
        for what, ok in checks.items():
            print("OK " if ok else "BAD", name, what, flush=True)
            bad += not ok
    print("bad", bad)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
