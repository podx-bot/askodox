"""Real-AI check of the camera plan look (owner 2026-12-22: real shop photos of each kit, each at least 3 times).
Freely licensed Wikimedia photos, faces blurred, sent exactly as the app sends them (640 wide), 3 cameras a kit in ONE
call, the call repeated 3 times. Writes result.json, credits.json and one contact sheet a kit. Never merged."""
import io
import json
import os
import sys
import time

sys.path.insert(0, "backend")
sys.path.insert(0, "tool/camera_demo")
import cv2  # noqa: E402
import numpy as np  # noqa: E402
from fetch_commons import clean, fetch, get  # noqa: E402
from PIL import Image, ImageDraw  # noqa: E402

from app.services import ai_usage_meter, business_kit, camera_eyes, camera_plan_look as cpl  # noqa: E402
from app.services.universal_image_service import UniversalImageService  # noqa: E402

SHOTS = {
    "chicken": ["chicken shop India", "butcher weighing scale meat market India", "poultry crates truck unloading"],
    "fish": ["fish market India stall", "fish market weighing scale", "fish market crates"],
    "kirana": ["kirana store India interior", "grocery shop counter India", "grocery shop shelves India"],
    "supermarket": ["supermarket checkout queue", "supermarket aisle shelves India", "supermarket entrance India"],
    "grocery_wholesale": ["wholesale market sacks India", "loading sacks truck India market", "rice sacks godown India"],
    "vegetables": ["vegetable shop India weighing", "vegetable market stall India", "vegetable shop crates India"],
    "bakery": ["bakery shop India display", "bakery counter customers", "bakery showcase cakes India"],
    "tea_snacks": ["tea stall India counter", "samosa shop India counter", "tea shop India tables"],
    "tiffin": ["idli dosa restaurant India counter", "restaurant tables India interior", "food stall queue India"],
    "meals": ["Indian restaurant dining hall tables", "restaurant kitchen India", "restaurant entrance India"],
    "biryani": ["biryani shop India counter", "biryani restaurant interior", "restaurant kitchen biryani cooking"],
    "tea_stall": ["chai stall India", "tea vendor glasses India", "tea shop counter India"],
    "clothes": ["saree shop India interior", "clothing store counter India", "garment shop India entrance"],
    "mobile_shop": ["mobile phone shop India", "mobile store counter", "mobile shop entrance India"],
    "cement_steel": ["cement bags warehouse India", "steel bars shop India", "unloading cement bags truck"],
    "building_contractor": ["building construction site workers India", "construction site gate India", "construction workers concrete India"],
    "salon": ["barber shop India chairs", "hair salon interior chairs", "salon reception waiting"],
    "medical_shop": ["pharmacy India counter", "medical store India", "pharmacy shelves India"],
    "gym": ["gym interior equipment", "gym entrance reception", "gym India people training"],
    "dairy_farm": ["dairy farm India cows shed", "buffalo shed India", "cattle farm gate"],
    "poultry_farm": ["poultry farm India broiler shed", "poultry house chickens", "poultry farm feed sacks"],
    "gold_jewellery": ["jewellery shop India interior", "gold shop counter India", "jewellery showcase India"],
    "wholesale_distributor": ["warehouse boxes loading truck India", "distribution warehouse cartons", "godown boxes India"],
}
RUNS = 3
OUT = "out"


def picture(words, seen, path):
    for query in (words, " ".join(words.replace(" India", "").split()[:3])):
        try:
            res = get({"action": "query", "generator": "search", "gsrnamespace": 6, "gsrlimit": 8,
                       "gsrsearch": f"{query} filetype:bitmap", "prop": "imageinfo", "iiprop": "url|extmetadata|size|mime",
                       "iiurlwidth": 1280, "iiextmetadatafilter": "LicenseShortName|Artist"})
        except Exception as error:
            print("search failed", query, error)
            continue
        for p in sorted((res.get("query") or {}).get("pages") or [], key=lambda x: x.get("index", 99)):
            info = (p.get("imageinfo") or [{}])[0]
            meta = info.get("extmetadata") or {}
            lic = (meta.get("LicenseShortName") or {}).get("value", "")
            if (p["title"] in seen or not lic or "fair" in lic.lower() or info.get("mime") != "image/jpeg"
                    or info.get("width", 0) < info.get("height", 1)):
                continue
            try:
                fetch(info.get("thumburl") or info["url"], path)
                Image.open(path).load()
            except Exception as error:
                print("download failed", p["title"], error)
                continue
            seen.add(p["title"])
            time.sleep(0.5)
            return {"title": p["title"], "license": lic, "artist": clean((meta.get("Artist") or {}).get("value", ""))}
    return None


def safe(path):
    im = cv2.imread(path)
    im = cv2.resize(im, (640, round(im.shape[0] * 640 / im.shape[1])), interpolation=cv2.INTER_AREA)
    grey = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY)
    for (x, y, w, h) in cv2.CascadeClassifier(cv2.data.haarcascades + "haarcascade_frontalface_default.xml").detectMultiScale(grey, 1.1, 5):
        im[y:y + h, x:x + w] = cv2.resize(cv2.resize(im[y:y + h, x:x + w], (6, 6)), (w, h), interpolation=cv2.INTER_NEAREST)
    return cv2.imencode(".jpg", im, [cv2.IMWRITE_JPEG_QUALITY, 80])[1].tobytes()


def sheet(kit, pics, runs):
    W, H = 420, 300
    im = Image.new("RGB", (W * len(pics), H + 130), "white")
    d = ImageDraw.Draw(im)
    for i, jpg in enumerate(pics):
        p = Image.open(io.BytesIO(jpg)).convert("RGB")
        s = min(W / p.width, H / p.height)
        p = p.resize((int(p.width * s), int(p.height * s)))
        first = runs[0][i]
        q = ImageDraw.Draw(p)
        at = lambda b: [b[0] * p.width, b[1] * p.height, b[2] * p.width, b[3] * p.height]  # noqa: E731
        if first["line"]:
            q.line(at(first["line"]), fill="orange", width=5)
        for b, c in [(first["display"], "lime"), (first["handover"], "magenta"), *[(b, "cyan") for b in first["boxes"]]]:
            if b:
                q.rectangle(at(b), outline=c, width=4)
        im.paste(p, (W * i, 0))
        for r, run in enumerate(runs):
            row = run[i]
            d.text((W * i + 6, H + 6 + r * 30), f"{r + 1}: {'PRIVATE' if row['private'] else row['task']} {'SURE' if row['sure'] else '?'}"
                   f" {','.join(e['key'] for e in row['extra'])}", fill="black", font_size=18)
        d.text((W * i + 6, H + 100), f"{kit} cam {i + 1}", fill="red", font_size=18)
    im.save(f"{OUT}/sheets/{kit}.jpg", quality=80)


def main():
    os.makedirs(f"{OUT}/sheets", exist_ok=True)
    os.makedirs(f"{OUT}/src", exist_ok=True)
    ai_usage_meter.install(f"{OUT}/meter.db")
    service = UniversalImageService("", "", None, None, client=None, anthropic_api_key=os.environ["ANTHROPIC_API_KEY"])
    result, credits, seen = {}, {}, set()
    for kit, words in SHOTS.items():
        sub = business_kit.sub(kit)
        plan = camera_eyes.plan_for(sub.get("kind") or "general", sub["flows"], [kit])
        opts = cpl.options(plan)
        pics = []
        for i, w in enumerate(words):
            path = f"{OUT}/src/{kit}-{i + 1}.jpg"
            info = picture(w, seen, path)
            if info:
                credits[f"{kit}-{i + 1}"] = info
                pics.append(safe(path))
        if not pics:
            print(kit, "no pictures")
            continue
        runs, cost, secs = [], [], []
        for _ in range(RUNS):
            t = time.monotonic()
            with ai_usage_meter.collect() as rows:
                payload, _n = service.analyze_with_prompt([(p, "image/jpeg") for p in pics], cpl.prompt_for(len(pics), opts, []))
            secs.append(round(time.monotonic() - t, 1))
            cost += [{k: r[k] for k in ("model", "input_tokens", "output_tokens")} for r in rows]
            runs.append(cpl.clean_look(payload, list(range(1, len(pics) + 1)), opts))
        result[kit] = {"options": [o["key"] for o in opts], "runs": runs, "cost": cost, "seconds": secs}
        sheet(kit, pics, runs)
        print(kit, [[r["task"] if r["sure"] else f"?{r['task']}" for r in run] for run in runs], cost[-1:], secs, flush=True)
    json.dump(result, open(f"{OUT}/result.json", "w"), indent=1)
    json.dump(credits, open(f"{OUT}/credits.json", "w"), indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()
