"""The saree view in a real browser at phone size: a drawn saree photo (border, body, pallu with a letter to see left and right) goes through the
true picture work with corners that are a little wrong, as an AI's are, and is looked at from four sides. Pictures: build/saree_360/."""
import base64
import io
import json
import os
import sys
import threading
import time

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path.insert(0, os.path.join(ROOT, "backend"))
import uvicorn  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from fastapi.responses import FileResponse, HTMLResponse, Response  # noqa: E402
from PIL import Image, ImageDraw, ImageFont  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

from app.services import cloth_view as cv  # noqa: E402

OUT = os.path.join(ROOT, "build", "saree_360")
FILES = os.path.join(ROOT, "backend", "app", "assets", "app_files")
FONT = os.path.join(ROOT, "backend", "app", "assets", "fonts", "NotoSansTelugu-Bold.ttf")
GOLD, GREEN, RED = (214, 172, 74), (18, 104, 74), (150, 22, 44)


def saree_photo() -> Image.Image:
    """Spread open on a floor: 115 cm = 1150 px. Borders above and below, the body in the middle, the pallu at the right end."""
    p = Image.new("RGB", (2000, 1500), (206, 198, 186))
    d = ImageDraw.Draw(p)
    x0, y0, x1, y1 = 100, 170, 1900, 1320
    d.rectangle((x0, y0, x1, y1), fill=GREEN)
    for y in range(y0 + 170, y1 - 130, 90):
        for x in range(x0 + 40 + (y // 90 % 2) * 45, 1100, 90):
            d.ellipse((x - 11, y - 16, x + 11, y + 16), fill=GOLD)
    d.rectangle((1150, y0, x1, y1), fill=RED)
    for x in range(1190, x1 - 20, 110):
        d.rectangle((x, y0 + 100, x + 26, y1 - 100), fill=GOLD)
    d.text((1330, 560), "ఆ", font=ImageFont.truetype(FONT, 380), fill=(250, 240, 210))
    for top, inner in ((y0, 1), (y1 - 100, -1)):
        d.rectangle((x0, top, x1, top + 100), fill=RED)
        d.rectangle((x0, top + (0 if inner == 1 else 86), x1, top + (14 if inner == 1 else 100)), fill=GOLD)
        for x in range(x0 + 10, x1 - 60, 80):
            d.polygon([(x, top + 80), (x + 30, top + 24), (x + 60, top + 80)], fill=GOLD)
    return p


def mil(p, *points):
    return [[round(x / p.width * 1000), round(y / p.height * 1000)] for x, y in points]


def read_of(p, off=0):
    return {"cloth": True, "corners": mil(p, (130, 330), (1080, 330), (1080, 1180), (130, 1180)), "height_cm": 85, "clear": True, "name": "x", "about": "", "highlights": [],
            "voice": "", "label": {}, "border": {"corners": mil(p, (150, 170 + off), (1100, 170 + off), (1100, 270 + off), (150, 270 + off)), "wide_cm": 10},
            # The end is at the right of the photo: the picture is turned so that the end is the bottom side.
            "pallu": {"corners": mil(p, (1155, 1320), (1155, 170), (1900, 170), (1900, 1320)), "long_cm": 75, "full": True}}


def main() -> int:
    os.makedirs(OUT, exist_ok=True)
    photo, box = saree_photo(), io.BytesIO()
    photo.save(box, "JPEG", quality=92)
    photo.save(os.path.join(OUT, "photo.jpg"))
    made = cv.cloth_from(box.getvalue(), read_of(photo, off=22))
    for part in ("cloth", "border", "pallu"):
        open(os.path.join(OUT, part + ".webp"), "wb").write(made[part])
    app = FastAPI()
    app.get("/api/app-files/{name}")(lambda name: FileResponse(os.path.join(FILES, os.path.basename(name))))
    app.get("/api/cloth-view/{view}/{part}.webp")(lambda view, part: Response(made[part], media_type="image/webp"))
    app.get("/v/{view}")(lambda view: HTMLResponse(cv.page(view, {k: v for k, v in made.items() if view == "new" or k not in ("border", "pallu")})))
    threading.Thread(target=lambda: uvicorn.run(app, port=8791, log_level="error"), daemon=True).start()
    time.sleep(1.5)
    bad = 0
    with sync_playwright() as pw:
        opts = {"executable_path": os.environ["CHROME"]} if os.environ.get("CHROME") else {}
        b = pw.chromium.launch(args=["--no-sandbox", "--use-gl=angle", "--use-angle=swiftshader", "--enable-unsafe-swiftshader"], **opts)
        shots = []
        for view in ("new", "old", "wine"):
            page = b.new_page(viewport={"width": 390, "height": 700})
            page.goto(f"http://127.0.0.1:8791/v/{view}")
            page.wait_for_function("window.askodoxReady||window.askodoxFailed", timeout=90000)
            failed = page.evaluate("window.askodoxFailed||''")
            print("OK " if not failed else "BAD", view, failed)
            bad += bool(failed)
            for i, yaw in enumerate((0, 1.6, 3.14, 4.7)):
                page.evaluate(f"askodoxTurn({yaw})")
                page.wait_for_timeout(700)
                shots.append(Image.open(io.BytesIO(page.screenshot())))
            page.close()
        sheet = Image.new("RGB", (390 * 4, 700 * 3))
        for i, s in enumerate(shots):
            sheet.paste(s, (i % 4 * 390, i // 4 * 700))
        sheet.save(os.path.join(OUT, "sides.png"))
    print("bad", bad)
    return bad


if __name__ == "__main__":
    sys.exit(main())
