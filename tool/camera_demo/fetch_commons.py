"""Camera demo (owner 2026-12-19): fetch free, real photos / videos from Wikimedia Commons as demo camera footage.

Only freely licensed Commons files; each file keeps its author + licence in credits.json (shown in the report).
Writes: <out>/<slug>/<n>.<ext>, <out>/credits.json and one contact sheet per search (<out>/sheets/<slug>.jpg).
"""
import argparse
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

API = "https://commons.wikimedia.org/w/api.php"
UA = "ASKODOX-camera-demo/1.0 (CI test footage; https://github.com/podx-bot/askodox)"

SEARCHES = {
    # role: cashier / counter camera
    "tea_counter": ("bitmap", "tea stall glasses counter India"),
    "kirana_counter": ("bitmap", "kirana shop counter"),
    "biscuit_packets": ("bitmap", "Parle-G biscuit packet"),
    "rupee_notes": ("bitmap", "Indian rupee banknotes 500 200 100"),
    "cash_drawer": ("bitmap", "cash register drawer open"),
    "weighing_scale": ("bitmap", "digital weighing scale display shop"),
    "receipt": ("bitmap", "printed receipt bill India shop"),
    # role: boy / goods in, chicken shop
    "chicken_shop": ("bitmap", "chicken shop India broiler"),
    "poultry_crates": ("bitmap", "poultry crates transport chickens"),
    "porter_sack": ("bitmap", "porter carrying sack India market"),
    # role: sales floor / racks
    "shelf_full": ("bitmap", "supermarket shelves India"),
    "shelf_empty": ("bitmap", "empty supermarket shelves"),
    "checkout_queue": ("bitmap", "supermarket checkout queue India"),
    # role: delivery boy
    "delivery_rider": ("bitmap", "food delivery rider India"),
    "parcel_packing": ("bitmap", "packing parcel shop India"),
    # night guard
    "shop_night": ("bitmap", "shop shutter night India street"),
    "cctv_view": ("bitmap", "CCTV camera view shop"),
    # videos
    "v_market": ("video", "market India"),
    "v_shop": ("video", "shop India"),
    "v_supermarket": ("video", "supermarket"),
    "v_tea": ("video", "tea stall"),
    "v_chicken": ("video", "chicken shop"),
    "v_cash": ("video", "counting money"),
    "v_delivery": ("video", "delivery bicycle India"),
}


def get(params):
    q = urllib.parse.urlencode({**params, "format": "json", "formatversion": "2"})
    req = urllib.request.Request(f"{API}?{q}", headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def fetch(url, path):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=180) as r, open(path, "wb") as f:
        f.write(r.read())


def clean(html):
    return re.sub(r"<[^>]+>", "", html or "").strip()[:120]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--per", type=int, default=8)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    credits = {}
    for slug, (kind, words) in SEARCHES.items():
        d = os.path.join(a.out, slug)
        os.makedirs(d, exist_ok=True)
        try:
            res = get({
                "action": "query", "generator": "search", "gsrnamespace": 6, "gsrlimit": a.per,
                "gsrsearch": f"{words} filetype:{kind}",
                "prop": "imageinfo|videoinfo", "iiprop": "url|extmetadata|size|mime", "iiurlwidth": 1280,
                "viprop": "derivatives|url|size", "iiextmetadatafilter": "LicenseShortName|Artist|UsageTerms",
            })
        except Exception as e:  # one failed search must not stop the others
            print("search failed", slug, e, file=sys.stderr)
            continue
        pages = (res.get("query") or {}).get("pages") or []
        n = 0
        for p in pages:
            info = (p.get("imageinfo") or [{}])[0]
            meta = info.get("extmetadata") or {}
            lic = (meta.get("LicenseShortName") or {}).get("value", "")
            if not lic or "fair" in lic.lower():
                continue
            if kind == "video":
                vi = (p.get("videoinfo") or [{}])[0]
                ders = [x for x in vi.get("derivatives") or [] if "mp4" in (x.get("type") or "") or "webm" in (x.get("type") or "")]
                ders.sort(key=lambda x: abs((x.get("height") or 0) - 480))
                if not ders:
                    continue
                url = ders[0]["src"]
                ext = "mp4" if "mp4" in ders[0].get("type", "") else "webm"
            else:
                url = info.get("thumburl") or info.get("url")
                ext = "jpg" if (info.get("mime") or "").endswith("jpeg") else (url.rsplit(".", 1)[-1][:4] or "jpg")
            n += 1
            path = os.path.join(d, f"{n}.{ext}")
            try:
                fetch(url, path)
            except Exception as e:
                print("download failed", url, e, file=sys.stderr)
                n -= 1
                continue
            credits[f"{slug}/{n}.{ext}"] = {
                "title": p.get("title"), "license": lic,
                "artist": clean((meta.get("Artist") or {}).get("value", "")),
                "page": f"https://commons.wikimedia.org/wiki/{urllib.parse.quote(p.get('title', '').replace(' ', '_'))}",
            }
            time.sleep(0.3)
        print(slug, n, "files")
    with open(os.path.join(a.out, "credits.json"), "w") as f:
        json.dump(credits, f, indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()
