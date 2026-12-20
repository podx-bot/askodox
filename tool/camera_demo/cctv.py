"""Camera demo, OWNER'S VIDEOS (owner 2026-12-20: "నేను నార్మల్ వీడియోస్ పెడతాను, మీరు దాని తగ్గట్టుగా సీసీ కెమెరాస్ అరేంజ్
చేసి ... ఎలా రీడ్ చేసిద్ది ... టెస్ట్ చేయండి"). Turns an ordinary phone / web video into what a fixed shop CCTV camera
would send the camera phone: one still every 0.6 s (the phone's look rate; --every 5 for a DVR night camera), a fixed
corner view (--crop), 960 x 540, softer, JPEG-compressed, a timestamp in the corner, and optionally the grey IR night
look (--night). A shaky hand video can be steadied first (--steady). Writes OUT/NNNN.jpg, OUT/clip.json and a contact
sheet OUT/sheet.jpg to place the line / boxes on.

  python tool/camera_demo/cctv.py VIDEO OUT [--crop l,t,r,b] [--start S] [--end S] [--every 0.6] [--night] [--steady]
"""
import argparse
import json
import os
import subprocess
import tempfile
from datetime import datetime, timedelta

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 960, 540


def probe(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries",
                          "stream=width,height,r_frame_rate:format=duration", "-of", "json", path],
                         capture_output=True, text=True, check=True).stdout
    d = json.loads(out)
    s = d["streams"][0]
    num, den = s["r_frame_rate"].split("/")
    return {"w": int(s["width"]), "h": int(s["height"]), "fps": float(num) / float(den or 1),
            "duration": float(d["format"]["duration"])}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("video")
    ap.add_argument("out")
    ap.add_argument("--crop", default="", help="l,t,r,b as 0..1 of the video (the CCTV's fixed view)")
    ap.add_argument("--start", type=float, default=0.0)
    ap.add_argument("--end", type=float, default=0.0)
    ap.add_argument("--every", type=float, default=0.6, help="seconds between two looks (0.6 day, 3-5 night)")
    ap.add_argument("--night", action="store_true")
    ap.add_argument("--steady", action="store_true", help="steady a hand-held video first (ffmpeg deshake)")
    ap.add_argument("--clock", default="2026-12-20 10:00:00", help="time shown in the corner at the first look")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    info = probe(a.video)
    end = a.end or info["duration"]
    vf = []
    if a.steady:
        vf.append("deshake")
    if a.crop:
        l, t, r, b = (float(x) for x in a.crop.split(","))
        vf.append(f"crop=iw*{r - l:.4f}:ih*{b - t:.4f}:iw*{l:.4f}:ih*{t:.4f}")
    vf.append(f"fps=1/{a.every}")
    vf.append(f"scale={W}:{H}:force_original_aspect_ratio=increase,crop={W}:{H}")
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(["ffmpeg", "-v", "error", "-ss", str(a.start), "-to", str(end), "-i", a.video, "-vf", ",".join(vf),
                        "-q:v", "3", os.path.join(tmp, "%05d.jpg")], check=True)
        names = sorted(os.listdir(tmp))
        clock = datetime.fromisoformat(a.clock)
        try:
            font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf", 22)
        except OSError:
            font = ImageFont.load_default()
        rng = np.random.default_rng(1)
        frames = []
        for i, n in enumerate(names, 1):
            im = Image.open(os.path.join(tmp, n)).convert("RGB")
            if a.night:  # IR: grey, flat, a little dark
                im = im.convert("L").point(lambda v: int(25 + v * 0.75)).convert("RGB")
            im = im.filter(ImageFilter.GaussianBlur(0.8))
            arr = np.asarray(im, dtype=np.float32) + rng.normal(0, 3.0, (H, W, 1))
            im = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
            t = round((i - 1) * a.every, 2)
            d = ImageDraw.Draw(im)
            d.text((14, 10), (clock + timedelta(seconds=t)).strftime("%Y/%m/%d %H:%M:%S"), font=font, fill=(235, 235, 235))
            f = f"{i:04d}.jpg"
            im.save(os.path.join(a.out, f), quality=70)
            frames.append({"f": f, "t": t})
    # contact sheet: 8 evenly spaced looks, to place the line / boxes
    pick = [frames[int(k * (len(frames) - 1) / 7)] for k in range(8)] if len(frames) >= 8 else frames
    sheet = Image.new("RGB", (4 * 480, 2 * 270))
    for k, fr in enumerate(pick):
        im = Image.open(os.path.join(a.out, fr["f"])).resize((480, 270))
        d = ImageDraw.Draw(im)
        for g in range(1, 10):  # a 10% grid to read places off
            d.line([(g * 48, 0), (g * 48, 270)], fill=(255, 255, 0), width=1)
            d.line([(0, g * 27), (480, g * 27)], fill=(255, 255, 0), width=1)
        d.text((8, 248), f"t={fr['t']}s", fill=(255, 80, 80))
        sheet.paste(im, ((k % 4) * 480, (k // 4) * 270))
    sheet.save(os.path.join(a.out, "sheet.jpg"), quality=85)
    json.dump({"video": os.path.basename(a.video), "source": info, "every": a.every, "night": a.night,
               "crop": a.crop, "frames": frames}, open(os.path.join(a.out, "clip.json"), "w"), indent=1)
    print(f"{len(frames)} looks, every {a.every}s -> {a.out}")


if __name__ == "__main__":
    main()
