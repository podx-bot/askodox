"""The live map page in a real browser at phone size (owner 2026-12-30). `--real` = the true OpenFreeMap pictures (GitHub's
machine: .github/workflows/track-map-check.yml); without it a made-up plain map, for a place without that site.

A pretend delivery drives in Vijayawada; checks: the map is drawn, the person moves, no error, and without the map site the
page still tells everything. Pictures go to build/web_map/."""
import json
import os
import sys
import threading
import time

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path.insert(0, os.path.join(ROOT, "backend"))
import uvicorn  # noqa: E402
from fastapi import FastAPI  # noqa: E402
from fastapi.responses import HTMLResponse, JSONResponse  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

from app.api.routes.pos_delivery import map_file  # noqa: E402
from app.services import live_map  # noqa: E402
from app.services.delivery_track_page import render  # noqa: E402
from app.services.trip_share_page import render_map  # noqa: E402

REAL = "--real" in sys.argv
OUT = os.path.join(ROOT, "build", "web_map")
os.makedirs(OUT, exist_ok=True)
at = {"lat": 16.5062, "lng": 80.6300}
TOKEN = "demoTracking1"
state = {"status": "picked"}


def data():
    return {"shop": "నమూనా షాప్", "order_no": 7, "item": "కేక్", "to": "బెంజ్ సర్కిల్", "status": state["status"], "person": "రవి", "minutes": 18,
            "collect_paise": 25000, "map": {"at": dict(at), "shop": {"lat": 16.5115, "lng": 80.6200}, "minutes": 6}}


ride = {"from": "బస్టాండ్", "to": "బెంజ్ సర్కిల్", "step": 2, "how": "", "driver": "రవి", "vehicle_number": "AP 00 XX 0000", "minutes": 5, "sos": None,
        "point": {**at, "at": time.strftime("%Y-%m-%dT%H:%M:%S+00:00", time.gmtime())}}
app = FastAPI()
app.get("/t/static/map/{version}/{name}")(map_file)
app.get("/t/{token}/live")(lambda token: JSONResponse(live_map.answer(data(), at, 5)))
app.get("/t/{token}")(lambda token: HTMLResponse(render(data(), token), headers={"Content-Security-Policy": live_map.CSP}))
app.get("/r/{token}/live")(lambda token: JSONResponse(live_map.answer(ride, at, 5)))
app.get("/r/{token}/map")(lambda token: HTMLResponse(render_map(ride, token), headers={"Content-Security-Policy": live_map.CSP}))
threading.Thread(target=lambda: uvicorn.run(app, port=8765, log_level="warning"), daemon=True).start()
time.sleep(2)
PLAIN = {"version": 8, "sources": {"b": {"type": "geojson", "attribution": "sample", "data": {"type": "FeatureCollection", "features": []}}},
         "layers": [{"id": "bg", "type": "background", "paint": {"background-color": "#E3EFE0"}}]}
bad = []


def check(ok, words):
    print("OK  " if ok else "BAD ", words)
    if not ok:
        bad.append(words)


with sync_playwright() as p:
    browser = p.chromium.launch(args=["--use-gl=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"])

    def phone(tiles=True, width=390):
        page = browser.new_context(viewport={"width": width, "height": 844}, device_scale_factor=2, is_mobile=True, has_touch=True,
                                   permissions=["geolocation"], geolocation={"latitude": 16.4980, "longitude": 80.6530}).new_page()
        page.said = []
        page.on("console", lambda m: page.said.append(m.text) if m.type == "error" else None)
        page.on("pageerror", lambda e: page.said.append(str(e)))
        if not tiles:
            page.route("https://tiles.openfreemap.org/**", lambda r: r.abort())
        elif not REAL:
            page.route("https://tiles.openfreemap.org/**", lambda r: r.fulfill(body=json.dumps(PLAIN), content_type="application/json", headers={"Access-Control-Allow-Origin": "*"}))
        return page

    page = phone()
    page.goto(f"http://127.0.0.1:8765/t/{TOKEN}")
    try:
        page.wait_for_selector("#live[data-ready='1']", timeout=60000)
        check(True, "delivery: the map is drawn")
    except Exception:
        check(False, "delivery: the map is drawn")
    page.wait_for_timeout(4000)
    page.screenshot(path=f"{OUT}/1_delivery.png", full_page=True)
    signs = lambda: page.locator(".maplibregl-marker").evaluate_all("els => els.map(e => e.textContent + e.style.transform)")  # noqa: E731
    before = signs()
    check(len(before) == 2, f"the person and the shop are on it {before}")
    at.update(lat=16.5040, lng=80.6380)
    page.wait_for_timeout(16000)
    check([s for s in signs() if "🛵" in s] != [s for s in before if "🛵" in s], "the person moved without a new page")
    check(page.locator("#mins").inner_text() == "5", "the minutes changed too")
    page.locator("#live-me").tap()
    page.wait_for_timeout(3000)
    check("🏠" in "".join(signs()), "one tap shows where I am, on this phone only")
    page.screenshot(path=f"{OUT}/2_delivery_me.png", full_page=True)
    check(not page.said, f"no error {page.said[:4]}")
    state["status"] = "done"
    page.wait_for_timeout(14000)
    check(page.locator("#live").count() == 1 and page.locator(".s.on").count() == 4, "a step taken = the page says it by itself")
    state["status"] = "picked"

    page = phone(tiles=False)
    page.goto(f"http://127.0.0.1:8765/t/{TOKEN}")
    page.wait_for_timeout(4000)
    check(not page.locator("#live").is_visible() and not page.locator("#live-note").is_visible() and page.locator("#live-other").is_visible() and page.locator(".s.on").count() == 3, "map site down: the page says everything, a map link stays")
    page.screenshot(path=f"{OUT}/3_without_map.png", full_page=True)

    page = phone(width=320)
    page.goto(f"http://127.0.0.1:8765/r/{TOKEN}/map")
    try:
        page.wait_for_selector("#live[data-ready='1']", timeout=60000)
        check(True, "ride: the map is drawn")
    except Exception:
        check(False, "ride: the map is drawn")
    page.wait_for_timeout(4000)
    check(page.evaluate("document.documentElement.scrollWidth") <= 320, "a 320 px phone: nothing sticks out")
    check(not page.said, f"no error {page.said[:4]}")
    page.screenshot(path=f"{OUT}/4_ride.png", full_page=True)
    browser.close()
print("bad:", len(bad))
sys.exit(1 if bad else 0)
