"""Pictures of the toy town (docs/designs/toy-town-map) in a phone-size browser, from our real server routes.

  python tool/town_map/look.py          the made-up town of backend/tests/town_tiles.py (no internet)
  python tool/town_map/look.py --real   real towns from OpenFreeMap, as a phone sees them
Pictures + what the page said go to build/town_map/. A page that fails is an error."""
from __future__ import annotations

import json
import os
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path[:0] = [os.path.join(ROOT, "backend"), os.path.join(ROOT, "backend", "tests")]
import town_tiles  # noqa: E402
from app.services import live_map  # noqa: E402

OUT = os.path.join(ROOT, "build", "town_map")
# name: shop, home (public places, nobody's address)
REAL = {
    "vuyyuru": ((16.3646, 80.8425), (16.3702, 80.8510)),
    "vijayawada": ((16.5150, 80.6270), (16.5060, 80.6480)),
    "visakhapatnam": ((17.7096, 83.3175), (17.7205, 83.3340)),
    "hyderabad-old-town": ((17.3616, 78.4747), (17.3700, 78.4850)),
    "village-near-vuyyuru": ((16.4012, 80.8560), (16.3900, 80.8530)),
    "munnar-hills": ((10.0889, 77.0595), (10.0790, 77.0640)),
}


def page_of(route):
    path = route.request.url.split("town.local", 1)[1]
    if path == "/api/town-map":
        return route.fulfill(content_type="text/html", body=live_map.town_page(), headers={"Content-Security-Policy": live_map.TOWN_CSP})
    if "/said/" in path:
        return route.fulfill(status=204)
    tag, name = path.split("/")[-2:]
    body = live_map.town_file(tag, name, False)
    return route.fulfill(content_type="text/javascript", body=body) if body else route.fulfill(status=404)


def until(page, asks, seconds=120):
    """wait_for_function needs eval, which the page's own rules refuse (and that is what we want to see here)."""
    end = time.time() + seconds
    while time.time() < end:
        if page.evaluate(asks):
            return
        page.wait_for_timeout(150)
    raise TimeoutError(asks)


def shoot(browser, name, shop, home, real, *, big, width=390, height=780):
    page = browser.new_page(viewport={"width": width, "height": height}, device_scale_factor=1)  # GitHub draws without a graphics card: a phone's sharpness would only be slow
    wrong = []
    page.on("pageerror", lambda e: wrong.append(str(e)[:400]))
    page.on("console", lambda m: wrong.append(m.text[:400]) if m.type == "error" else None)
    page.route("https://town.local/**", page_of)
    if not real:
        page.route("https://tiles.openfreemap.org/**", town_tiles.serve)
    page.goto("https://town.local/api/town-map")
    until(page, "typeof window.askodoxTown === 'function'", 30)
    began = time.time()
    say = {"state": "picked", "shop": dict(zip(("lat", "lng"), shop)), "drop": dict(zip(("lat", "lng"), home)), "big": big,
           "words": {"shop": "షాపు", "home": "మీ ఇల్లు"}}
    for i, part in enumerate((0.0, 0.5, 0.97)):
        # he rides on the way the page itself found
        rider = page.evaluate("p => window.townWay ? window.townWay(p) : null", part) or say["shop"]
        page.evaluate("d => askodoxTown(d)", {**say, "rider": rider})
        until(page, "townSaid.some(e => e.event === 'ready' || e.event === 'failed')")
        if i == 0:
            took = round(time.time() - began, 1)
        page.wait_for_timeout(9000)
        page.screenshot(path=os.path.join(OUT, f"{name}-{'big' if big else 'card'}-{i}.png"))
    said = page.evaluate("townSaid")
    print(name, "big" if big else "card", f"{took}s", "houses", page.evaluate("window.townHouses"), "metres", page.evaluate("window.townMetres"),
          "a second", page.evaluate("window.townFps"), json.dumps(said), wrong, flush=True)
    page.close()
    return not wrong and not any(e["event"] == "failed" for e in said)


def main() -> int:
    from playwright.sync_api import sync_playwright

    real = "--real" in sys.argv
    os.makedirs(OUT, exist_ok=True)
    places = REAL if real else {"made-up": tuple(tuple(town_tiles.spot(*p).values()) for p in ((-330, -560), (410, 640)))}
    fine = True
    with sync_playwright() as p:
        kind = {"executable_path": "/usr/bin/google-chrome"} if os.path.exists("/usr/bin/google-chrome") and not real else {}
        browser = p.chromium.launch(args=["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist"], **kind)
        for name, (shop, home) in places.items():
            fine = shoot(browser, name, shop, home, real, big=True) and fine
        first = next(iter(places.items()))
        fine = shoot(browser, first[0], *first[1], real, big=False, width=360, height=270) and fine
        browser.close()
    return 0 if fine else 1


if __name__ == "__main__":
    raise SystemExit(main())
