import json, os, sys, time
sys.path.insert(0, "tool/camera_demo")
from fetch_commons import fetch, get
c = json.load(open("tool/camera_plan_real/shots/credits.json"))
os.makedirs("out/shots", exist_ok=True)
for k in ("kirana-3", "wholesale_distributor-1", "tiffin-2", "medical_shop-1", "fish-3", "salon-2"):
    p = get({"action": "query", "titles": c[k]["title"], "prop": "imageinfo", "iiprop": "url", "iiurlwidth": 960})["query"]["pages"][0]
    fetch(p["imageinfo"][0]["thumburl"], f"out/shots/{k}.jpg"); time.sleep(1)
# again
