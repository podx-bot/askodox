"""Real model check (owner's phone 2026-12-31): the photos a shop shows for "put my menu in" -- a rate board, a banner
without prices, loose goods -- must come back as a list, prices only where written; things that are no goods stay
"unclear". Pictures are drawn here or fetched from Wikimedia Commons for the run only. Prints; never fails the build."""
from __future__ import annotations

import io
import json
import os
import sys
import tempfile
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "backend"))
from PIL import Image, ImageDraw, ImageFont  # noqa: E402

from app.services import pos_menu_photo  # noqa: E402
from app.services.camera_work import CameraWork  # noqa: E402
from app.services.pos_store import PosStore  # noqa: E402
from app.services.universal_image_service import UniversalImageService  # noqa: E402

FONT = str(ROOT / "assets/fonts/noto/NotoSansTelugu-Bold.ttf")
AGENT = {"User-Agent": "ASKODOX-check/1.0 (admin@askodox.com)"}


def drawn(lines, bg, ink, size=(1000, 1300)) -> bytes:
    im = Image.new("RGB", size, bg)
    d, y = ImageDraw.Draw(im), 50
    for text, px in lines:
        d.text((60, y), text, font=ImageFont.truetype(FONT, px), fill=ink)
        y += int(px * 1.7)
    out = io.BytesIO()
    im.rotate(2, fillcolor=(90, 90, 90)).save(out, "JPEG", quality=80)
    return out.getvalue()


def commons(words: str, n: int = 3):
    q = urllib.parse.urlencode({"action": "query", "format": "json", "generator": "search", "gsrnamespace": 6, "gsrlimit": n,
                                "gsrsearch": words + " filetype:bitmap", "prop": "imageinfo", "iiprop": "url", "iiurlwidth": 960})
    try:
        with urllib.request.urlopen(urllib.request.Request("https://commons.wikimedia.org/w/api.php?" + q, headers=AGENT), timeout=40) as r:
            pages = json.load(r)["query"]["pages"].values()
        for p in pages:
            with urllib.request.urlopen(urllib.request.Request(p["imageinfo"][0]["thumburl"], headers=AGENT), timeout=60) as r:
                im = Image.open(io.BytesIO(r.read())).convert("RGB")
            out = io.BytesIO()
            im.save(out, "JPEG", quality=80)
            yield p["title"], out.getvalue()
    except Exception as error:  # noqa: BLE001 - a missing picture is told, not hidden
        print("NO PICTURES", words, repr(error)[:160], flush=True)


def main() -> None:
    store = PosStore(os.path.join(tempfile.mkdtemp(), "pos.db"))
    owner = "app-phone-9300000011"
    biz = store.create_business(owner, {"name": "Test Meat Shop", "phone": "9300000011", "registration_type": "unregistered",
                                        "state_code": "37", "template": "meat_fish", "invoice_prefix": "TM"})["id"]
    camera = CameraWork(store)
    model = UniversalImageService(api_key="", model="", pending_repository=None, live_capture_service=None, client=None,
                                  anthropic_api_key=os.environ["ANTHROPIC_API_KEY"], anthropic_model="claude-haiku-5-5")
    readers = {k: (lambda imgs, g=(k == "goods"): pos_menu_photo.read_menu(model, imgs, "kg", goods=g))
               for k in ("menu_board", "goods")}
    readers["shelf"] = lambda imgs: pos_menu_photo.read_shelf(model, imgs)
    board = [("ఈ రోజు రేట్లు", 80), ("చికెన్ కిలో  240", 64), ("స్కిన్‌లెస్ కిలో  260", 64), ("మటన్ కిలో  900", 64), ("లివర్ కిలో  180", 64)]
    banner = [("టెస్ట్ మీట్ మార్కెట్", 80), ("బ్రాయిలర్ చికెన్", 64), ("నాటు కోడి", 64), ("మటన్", 64), ("బోన్‌లెస్ చికెన్", 64),
              ("హోల్‌సేల్ మరియు రిటైల్", 44), ("ఫోన్ 93000 00011", 44)]
    jobs = [("board", "rate board", drawn(board, (20, 60, 40), "white")), ("banner", "banner, no prices", drawn(banner, (200, 30, 30), "yellow"))]
    for words in ("raw chicken", "chicken meat market", "mutton shop", "butcher India", "vegetable market India"):
        jobs += [("goods", *p) for p in commons(words)]
    jobs += [("goods", *p) for p in commons("Indian sweets shop display")]
    jobs += [("nothing", *p) for p in commons("empty office desk")]
    jobs += [("nothing", *p) for p in commons("mountain lake")]
    good = 0
    for want, name, photo in jobs:
        out = camera.read(biz, owner, [(photo, "image/jpeg")], model, readers=readers)
        items = [(i["name"], i["price_paise"] // 100) for i in (out.get("read") or {}).get("items") or []]
        priced = [i for i in items if i[1]]
        ok = {"board": len(priced) == 4, "banner": len(items) >= 4 and not priced, "goods": bool(items),
              "nothing": not items}[want]
        good += ok
        print("OK " if ok else "BAD", want, "|", name, "|", out["kind"], "|", items[:14], flush=True)
    print(f"RESULT {good} of {len(jobs)}")


if __name__ == "__main__":
    main()
