"""Download the demo CCTV pictures (images.json) as JPEGs (1280 px wide) into <out>/<name>.jpg."""
import io
import json
import os
import sys
import urllib.request

from PIL import Image

here = os.path.dirname(os.path.abspath(__file__))
cfg = json.load(open(os.path.join(here, "images.json")))
out = sys.argv[1]
os.makedirs(out, exist_ok=True)
for name, tail in cfg["images"].items():
    raw = urllib.request.urlopen(urllib.request.Request(cfg["base"] + tail, headers={"User-Agent": "askodox-camera-demo"}), timeout=120).read()
    im = Image.open(io.BytesIO(raw)).convert("RGB")
    print(name, im.size)
    if im.width > 1280:
        im = im.resize((1280, round(im.height * 1280 / im.width)), Image.LANCZOS)
    im.save(os.path.join(out, name + ".jpg"), quality=92)
