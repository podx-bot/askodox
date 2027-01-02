"""A made-up town as vector tiles (the same kind the real map sends), so that the toy town can be tried without the internet.

Streets cross WITHOUT a shared point (as in real tiles), one street goes over a canal by a bridge, a park, houses along every
street. ``tile(x, y)`` -> bytes of the z14 tile; ``AT`` = the town's middle."""
from __future__ import annotations

import json
import math
import random
import struct
from typing import Any, Dict, List, Tuple

AT = (16.3667, 80.8467)
Z = 2 ** 14
_K = 40075016.686 * math.cos(math.radians(AT[0]))
Point = Tuple[float, float]


def _mx(lng: float) -> float:
    return (lng + 180) / 360


def _my(lat: float) -> float:
    return 0.5 - math.log(math.tan(math.pi / 4 + math.radians(lat) / 2)) / (2 * math.pi)


def spot(east: float, south: float) -> Dict[str, float]:
    """Metres from the middle -> a place on earth."""
    x, y = _mx(AT[1]) + east / _K, _my(AT[0]) + south / _K
    return {"lat": math.degrees(2 * math.atan(math.exp((0.5 - y) * 2 * math.pi)) - math.pi / 2), "lng": x * 360 - 180}


def _n(v: int) -> bytes:
    out = b""
    while True:
        v, low = v >> 7, v & 127
        out += bytes([low | (128 if v else 0)])
        if not v:
            return out


def _part(field: int, data: bytes) -> bytes:
    return _n(field << 3 | 2) + _n(len(data)) + data


def _zig(v: int) -> int:
    return v * 2 if v >= 0 else -v * 2 - 1


def _shape(kind: int, parts: List[List[Tuple[int, int]]]) -> bytes:
    out, x, y = b"", 0, 0
    for p in parts:
        for i, (a, b) in enumerate(p):
            if i == 0:
                out += _n(1 << 3 | 1)
            elif i == 1:
                out += _n((len(p) - 1) << 3 | 2)
            out += _n(_zig(a - x)) + _n(_zig(b - y))
            x, y = a, b
        if kind == 3:
            out += _n(1 << 3 | 7)
    return out


def _layer(name: str, rows: List[Tuple[int, Dict[str, Any], List[List[Tuple[int, int]]]]]) -> bytes:
    keys: List[str] = []
    values: List[Any] = []
    body = _n(15 << 3) + _n(2) + _part(1, name.encode())
    for kind, tags, parts in rows:
        pairs = b""
        for k, v in tags.items():
            if k not in keys:
                keys.append(k)
            if v not in values:
                values.append(v)
            pairs += _n(keys.index(k)) + _n(values.index(v))
        body += _part(2, _part(2, pairs) + _n(3 << 3) + _n(kind) + _part(4, _shape(kind, parts)))
    for k in keys:
        body += _part(3, k.encode())
    for v in values:
        body += _part(4, _part(1, v.encode()) if isinstance(v, str) else (_n(3 << 3 | 1) + struct.pack("<d", v) if isinstance(v, float) else _n(4 << 3) + _n(v)))
    return _part(3, body + _n(5 << 3) + _n(4096))


def _town() -> Dict[str, List[Tuple[int, Dict[str, Any], List[List[Point]]]]]:
    r = random.Random(4)
    roads, houses = [], []
    canal = 260.0
    for i in range(-9, 10):
        e = i * 95.0 + (18 if i % 2 else 0)
        kind = "primary" if i == 0 else "minor"
        for a, b, over in ((-900, canal - 14, ""), (canal - 14, canal + 14, "bridge"), (canal + 14, 900, "")):
            if i % 3 == 0:
                roads.append((2, {"class": kind, **({"brunnel": over} if over else {})}, [[(e + a * .02, a), (e + b * .02, b)]]))
            elif not over:
                roads.append((2, {"class": kind}, [[(e, a), (e, b)]]))
    for j in range(-9, 10):
        s = j * 90.0
        if abs(s - canal) < 30:
            continue
        roads.append((2, {"class": "secondary" if j == -2 else "minor"}, [[(-900, s), (-300, s + 12), (300, s - 6), (900, s)]]))
    for i in range(-9, 9):
        for j in range(-9, 9):
            x0, y0 = i * 95.0 + 20, j * 90.0 + 14
            if (i, j) in ((1, -1), (1, -2)) or abs(y0 + 30 - canal) < 60:
                continue
            for k in range(4):
                for m in range(2):
                    if r.random() < .15:
                        continue
                    w, h = r.uniform(8, 15), r.uniform(9, 20)
                    x, y = x0 + k * 17 + r.uniform(0, 3), y0 + m * 30 + r.uniform(0, 5)
                    ring = [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
                    if r.random() < .15:
                        ring = [(x, y), (x + w, y), (x + w, y + h * .5), (x + w * .5, y + h * .5), (x + w * .5, y + h), (x, y + h)]
                    houses.append((3, {"render_height": 5.0 if r.random() < .8 else 18.0}, [ring]))
    return {"transportation": roads, "building": houses,
            "water": [(3, {"class": "river"}, [[(-1200, canal - 12), (1200, canal - 9), (1200, canal + 11), (-1200, canal + 9)]]),
                      (3, {"class": "ocean"}, [[(-3000, 1100), (3000, 1150), (3000, 3000), (-3000, 3000)]])],
            "landuse": [(3, {"class": "residential"}, [[(-920, -920), (920, -920), (920, 240), (-920, 240)]])],
            "landcover": [(3, {"class": "sand"}, [[(-3000, 950), (3000, 980), (3000, 1160), (-3000, 1110)]])],
            "park": [(3, {"class": "park"}, [[(112, -170), (180, -170), (180, -20), (112, -20)]])]}


TOWN = _town()


def tile(x: int, y: int) -> bytes:
    ox, oy, k = _mx(AT[1]), _my(AT[0]), 4096
    out = b""
    for name, rows in TOWN.items():
        here = []
        for kind, tags, parts in rows:
            laid = [[(round(((ox + e / _K) * Z - x) * k), round(((oy + s / _K) * Z - y) * k)) for e, s in p] for p in parts]
            flat = [q for p in laid for q in p]
            if max(q[0] for q in flat) < -64 or min(q[0] for q in flat) > k + 64 or max(q[1] for q in flat) < -64 or min(q[1] for q in flat) > k + 64:
                continue
            here.append((kind, tags, laid))
        if here:
            out += _layer(name, here)
    return out


def serve(route: Any) -> None:
    """For Playwright: answers what the page asks the map service for."""
    url = route.request.url
    if url.endswith("/planet"):
        return route.fulfill(content_type="application/json", headers={"Access-Control-Allow-Origin": "*"},
                             body=json.dumps({"tiles": ["https://tiles.openfreemap.org/planet/made-up/{z}/{x}/{y}.pbf"]}))
    x, y = url.removesuffix(".pbf").split("/")[-2:]
    return route.fulfill(content_type="application/x-protobuf", headers={"Access-Control-Allow-Origin": "*"}, body=tile(int(x), int(y)))
