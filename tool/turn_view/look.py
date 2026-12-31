"""The view of a thing from all sides in a real browser at phone size: drawn videos (drawn.py) go through the true picture work, then the page is
turned, zoomed and moved about with fingers. Pictures: build/turn_view/. The words OK / BAD say whether the page did it."""
import os
import sys
import threading
import time

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path[:0] = [os.path.join(ROOT, "backend"), os.path.dirname(os.path.abspath(__file__))]
import uvicorn  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from fastapi.responses import HTMLResponse, Response  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

import drawn  # noqa: E402
from app.services import turn_view as tv  # noqa: E402
from app.services.video_on_disk import OnDisk  # noqa: E402

OUT = os.path.join(ROOT, "build", "turn_view")
drawn.make(OUT)
made = {name: tv.pictures_from(OnDisk(f"{OUT}/{name}.mp4")) for name in ("round", "half", "pot")}
app = FastAPI()


@app.get("/{name}")
def page(name: str):
    m = made[name]
    row = {"places": tv.PLACES, "closed": m["closed"], "w": m["w"], "h": m["h"]}
    return HTMLResponse(tv.page(row, "/" + name), headers={"Content-Security-Policy": tv.CSP})


@app.get("/{name}/{part}.webp")
def picture(name: str, part: str):
    return Response(made[name]["all"] if part == "all" else made[name]["each"][int(part)], media_type="image/webp")


server = uvicorn.Server(uvicorn.Config(app, port=8791, log_level="error"))
threading.Thread(target=server.run, daemon=True).start()
time.sleep(1.5)
bad = 0


def say(what, ok):
    global bad
    bad += not ok
    print("OK  " if ok else "BAD ", what)


with sync_playwright() as pw:
    browser = pw.chromium.launch(args=["--no-sandbox"])
    for name in made:
        tab = browser.new_page(viewport={"width": 360, "height": 640}, device_scale_factor=2, has_touch=True)
        wrong, asked = [], []
        tab.on("pageerror", lambda e: wrong.append(str(e)))
        tab.on("console", lambda m: wrong.append(m.text) if m.type == "error" and "favicon" not in m.text and "404" not in m.text else None)
        tab.on("request", lambda r: asked.append(r.url))
        tab.goto(f"http://127.0.0.1:8791/{name}")
        tab.wait_for_timeout(600)
        tab.screenshot(path=f"{OUT}/{name}-1.png")
        tab.mouse.move(300, 300)
        tab.mouse.down()
        tab.mouse.move(120, 300, steps=8)
        tab.mouse.up()
        place = tab.evaluate("now()")
        say(f"{name}: a finger turns it (place {place}, closed {made[name]['closed']})", tab.evaluate("spin") == 0 and (place != 0 or name == "half"))
        before = [u for u in asked if not u.endswith("all.webp") and ".webp" in u]
        tab.wait_for_timeout(900)
        say(f"{name}: sharp only at rest", tab.evaluate("!!sharp.im"))
        tab.screenshot(path=f"{OUT}/{name}-2.png")
        tab.mouse.dblclick(180, 320)
        tab.wait_for_timeout(200)
        say(f"{name}: two taps zoom", tab.evaluate("zoom") == 2.5)
        tab.click("#i")
        tab.mouse.move(180, 320)
        tab.mouse.down()
        tab.mouse.move(230, 300, steps=4)
        tab.mouse.up()
        say(f"{name}: zoomed, the finger moves it and does not turn it", tab.evaluate("now()") == place and tab.evaluate("ox") != 0)
        tab.wait_for_timeout(500)
        tab.screenshot(path=f"{OUT}/{name}-3.png")
        if name == "half":
            tab.evaluate("zoom=1;for(let k=0;k<60;k++)turn(1)")
            tab.wait_for_timeout(100)
            say("half: it stops at the end, no jump", tab.evaluate("now()") == tv.PLACES - 1 and tab.evaluate("document.getElementById('r').disabled"))
        say(f"{name}: no error {wrong[:2]} (sharp asked while turning: {len(before)})", not wrong)
        tab.close()
    browser.close()
sys.exit(1 if bad else 0)
