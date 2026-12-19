"""Contact sheets (one jpg per folder, numbered tiles) so a person can pick demo footage at a glance."""
import os
import subprocess
import sys

from PIL import Image, ImageDraw

root, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
for slug in sorted(os.listdir(root)):
    d = os.path.join(root, slug)
    if not os.path.isdir(d):
        continue
    tiles = []
    for name in sorted(os.listdir(d), key=lambda s: int(s.split('.')[0]) if s.split('.')[0].isdigit() else 0):
        p = os.path.join(d, name)
        try:
            if name.endswith(("mp4", "webm")):
                still = p + ".still.jpg"
                subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-ss", "2", "-i", p, "-frames:v", "1", still], check=False)
                im = Image.open(still)
            else:
                im = Image.open(p)
            im = im.convert("RGB")
            im.thumbnail((400, 300))
            tiles.append((name, im))
        except Exception:
            continue
    if not tiles:
        continue
    cols = 4
    rows = (len(tiles) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * 410, rows * 320), "white")
    for i, (name, im) in enumerate(tiles):
        x, y = (i % cols) * 410, (i // cols) * 320
        sheet.paste(im, (x + 5, y + 5))
        ImageDraw.Draw(sheet).rectangle([x + 5, y + 5, x + 60, y + 30], fill="black")
        ImageDraw.Draw(sheet).text((x + 10, y + 10), name, fill="yellow")
    sheet.save(os.path.join(out, f"{slug}.jpg"), quality=80)
