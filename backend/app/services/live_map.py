"""The live map on link pages: a customer's delivery (/t/<token>) and a shared ride (/r/<token>/map) (owner 2026-12-30:
"keep the free map too, both"). In the app the map is Google's (free there); on a web page Google's costs money, so here
it is OpenFreeMap (streets) drawn by MapLibre, whose files we serve ourselves.

Who sees what: the vehicle's place while it is ON THE WAY, and the shop. The customer's own home is NEVER in the page: a link
can be forwarded. "Show where I am" puts them on the map in their own phone only.
OpenFreeMap has no promise of staying up: without it the page is what it was, with a link to a map.
Off: env ``ASKODOX_FREE_MAP=off``."""
from __future__ import annotations

import hashlib
import html
import json
import os
from typing import Any, Dict, Optional

VERSION = "6.23.1"
TILES = "https://tiles.openfreemap.org"
FILES_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "web_map")
FILES = {"live-map.js": "text/javascript", "maplibre-gl.mjs": "text/javascript", "maplibre-gl-worker.mjs": "text/javascript",
         "maplibre-gl.css": "text/css"}
#: What such a page may load. The website's Caddyfile says the same words (test_live_map.py compares).
CSP = ("default-src 'none'; style-src 'self' 'unsafe-inline'; script-src 'self'; worker-src 'self' blob:; "
       f"connect-src 'self' {TILES}; img-src 'self' data: blob: {TILES}; form-action 'self'")


def on() -> bool:
    return os.getenv("ASKODOX_FREE_MAP", "").strip().lower() not in ("off", "no", "0")


def file_path(version: str, name: str) -> Optional[str]:
    if name not in FILES or version != tag():
        return None
    return os.path.join(FILES_DIR, name if name == "live-map.js" else os.path.join(VERSION, name))


_TAG = ""


def tag() -> str:
    """In the address of the files: phones keep them for a year, so a change needs a new address."""
    global _TAG
    if not _TAG:
        with open(os.path.join(FILES_DIR, "live-map.js"), "rb") as f:
            _TAG = f"{VERSION}-{hashlib.sha256(f.read()).hexdigest()[:8]}"
    return _TAG


def stamp(data: Dict[str, Any]) -> str:
    """Changes when the PAGE has something new to say; a move on the map or a minute less is not that."""
    rest = {k: v for k, v in data.items() if k not in ("map", "minutes", "point")}
    return hashlib.sha256(json.dumps(rest, sort_keys=True, default=str).encode()).hexdigest()[:16]


def answer(data: Dict[str, Any], point: Optional[Dict[str, Any]], minutes: Any, old: bool = False) -> Dict[str, Any]:
    return {"v": stamp(data), "at": {"lat": point["lat"], "lng": point["lng"]} if point else None, "old": bool(old),
            "minutes": max(1, int(minutes)) if minutes else None}


def box(data: Dict[str, Any], point: Dict[str, Any], *, url: str, home: str, sign: str, shop: Optional[Dict[str, Any]] = None,
        old: bool = False, whole: bool = False, ask_me: bool = False) -> str:
    base = f"/t/static/map/{tag()}/"
    say = {"lib": base, "style": f"{TILES}/styles/liberty", "url": url, "home": home, "v": stamp(data), "sign": sign,
           "lat": f"{float(point['lat']):.6f}", "lng": f"{float(point['lng']):.6f}", "is-old": "1" if old else "0",
           "whole": "1" if whole else "0", "shop": "షాప్ · Shop", "me": "మీరు · You",
           "now": "ఇప్పుడు ఇక్కడ ఉంది · It is here now",
           "old": "కొత్త చోటు ఇంకా రాలేదు, ఇది చివరిగా కనిపించిన చోటు · No newer place yet, this is where it was last seen",
           "fingers": "మ్యాప్ జరపడానికి రెండు వేళ్లు వాడండి · Use two fingers to move the map",
           "no": "లొకేషన్ రాలేదు. మళ్ళీ నొక్కండి · No location. Tap again."}
    if shop:
        say.update({"shop-lat": f"{float(shop['lat']):.6f}", "shop-lng": f"{float(shop['lng']):.6f}"})
    words = " ".join(f'data-{k}="{html.escape(v)}"' for k, v in say.items())
    height = "68vh" if whole else "300px"
    maps = f"https://www.google.com/maps?q={say['lat']},{say['lng']}"
    return (f'<link rel="stylesheet" href="{base}maplibre-gl.css">'
            '<style>#live button{min-height:0;height:40px;width:40px;border-radius:0;background-color:#fff}</style>'  # not the page's big buttons
            f'<div id="live" {words} style="height:{height};border-radius:16px;overflow:hidden;background:#EFE7D8;margin-top:12px"></div>'
            f'<p class="m" id="live-note" aria-live="polite">{html.escape(say["old" if old else "now"])}</p>'
            + ('<p><button type="button" class="g" id="live-me" hidden>📍 నేను ఎక్కడ ఉన్నానో చూపు · Show where I am</button></p>' if ask_me else "")
            + f'<p class="m"><a id="live-other" href="{html.escape(maps)}" rel="noopener noreferrer">Google Mapsలో తెరువు · Open in Google Maps</a></p>'
            f'<script src="{base}live-map.js" defer></script>')
