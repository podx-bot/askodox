"""Shops directory (owner 2026-12-11, marketplace wave 2B, Justdial style): ASKODOX shops by kind and area, nearest
first, with distance, "open now" and the stars buyers gave (when any). EVERY kind of shop is in it: the kinds are the
Business Kit categories / sub-categories (``business_kit``), so a new kind added in the Command Center shows here with
no code. Only the shop's own public details are shown (name, address, kind, distance, open, stars) -- never the
owner's phone or any person's data. Shops the owner marked closed are left out; paused shops show as "closed now".
"""
from __future__ import annotations

import json
import math
import re
import sqlite3
from typing import Any, Dict, List, Optional, Tuple

from app.services.pos_store import PosError

MAX_KM = 50.0
MAX_SCAN = 4000
PAGE = 40


def _km(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(h)))


def pin(lat: Any, lng: Any) -> Optional[Tuple[float, float]]:
    try:
        la, lo = float(lat), float(lng)
    except (TypeError, ValueError):
        return None
    if not (-90 <= la <= 90 and -180 <= lo <= 180) or (la, lo) == (0.0, 0.0):
        return None
    return la, lo


def shop_rows(conn: sqlite3.Connection, ids: Optional[List[str]] = None) -> List[Dict[str, Any]]:
    """Every shop that is not closed: id, name, address, owner, open, template, its kit (kind, subs, category) and map
    pin. Shared by the directory and the prescription engine (``rx_orders``)."""
    from app.services import business_kit

    if ids is not None and not ids:
        return []
    sql = "SELECT * FROM pos_businesses"
    args: List[Any] = []
    if ids is not None:
        sql += f" WHERE id IN ({','.join('?' for _ in ids)})"
        args = list(ids)
    rows = conn.execute(sql + f" ORDER BY created_at LIMIT {MAX_SCAN}", args).fetchall()
    profiles: Dict[str, Dict[str, Any]] = {}
    try:
        marks = ",".join("?" for _ in rows)
        if rows:
            for r in conn.execute(f"SELECT business_id, data FROM shop_profiles WHERE business_id IN ({marks})",
                                  [r["id"] for r in rows]):
                try:
                    profiles[r["business_id"]] = json.loads(r["data"] or "{}")
                except ValueError:
                    pass
    except sqlite3.OperationalError:
        profiles = {}
    out: List[Dict[str, Any]] = []
    for r in rows:
        status = (r["status"] if "status" in r.keys() else "open") or "open"
        if status == "closed":
            continue
        prof = profiles.get(r["id"], {})
        kit = business_kit.shop_kit(str(prof.get("category") or ""), str(prof.get("subcategory") or ""),
                                    prof.get("more") or "", r["template"] or "")
        cat = business_kit.category(str(prof.get("category") or ""))
        out.append({"id": r["id"], "name": r["name"], "address": str(prof.get("address") or r["address"] or ""),
                    "landmark": str(prof.get("landmark") or ""), "hours": str(prof.get("hours") or ""),
                    "owner": r["owner_user_id"], "open": status == "open", "template": r["template"] or "general",
                    "kind": kit["kind"], "subs": kit["subs"], "names": kit["names"],
                    "category": cat["key"] if cat else "", "pin": pin(prof.get("lat"), prof.get("lng"))})
    return out


class ShopDirectory:
    def __init__(self, store: Any) -> None:
        self.store = store

    @staticmethod
    def kinds() -> List[Dict[str, Any]]:
        from app.services import business_kit

        return [{"key": c["key"], "en": c["en"], "te": c["te"],
                 "subs": [{"key": s["key"], "en": s["en"], "te": s["te"]} for s in c["subs"]]}
                for c in business_kit.categories()]

    def find(self, *, kind: str = "", lat: Any = None, lng: Any = None, km: float = 10.0, q: str = "",
             open_now: bool = False, offset: int = 0) -> Dict[str, Any]:
        from app.services import business_kit
        from app.services.pos_ratings import PosRatings

        kind = str(kind or "").strip().casefold()[:60]
        if kind and business_kit.category(kind) is None and business_kit.sub(kind) is None:
            raise PosError(400, "kind", "Pick a kind of shop from the list.")
        near = pin(lat, lng)
        km = max(0.5, min(MAX_KM, float(km or 10)))
        words = [w for w in re.sub(r"\s+", " ", str(q or "")).strip().lower().split(" ") if w][:4]
        found: List[Dict[str, Any]] = []
        with self.store._connect() as conn:
            for shop in shop_rows(conn):
                if kind and kind != shop["category"] and kind not in shop["subs"] and kind != shop["template"]:
                    continue
                if open_now and not shop["open"]:
                    continue
                if words:
                    hay = " ".join([shop["name"], shop["address"], shop["landmark"]]
                                   + [n["en"] + " " + n["te"] for n in shop["names"]]).lower()
                    if not all(w in hay for w in words):
                        continue
                distance = round(_km(near, shop["pin"]), 1) if near and shop["pin"] else None
                if near and (distance is None or distance > km):
                    continue
                found.append({**shop, "distance_km": distance})
            found.sort(key=lambda s: (s["distance_km"] if s["distance_km"] is not None else 1e9, not s["open"],
                                      s["name"].lower()))
            total = len(found)
            page = found[max(0, int(offset or 0)): max(0, int(offset or 0)) + PAGE]
            out = []
            for s in page:
                try:
                    stars = PosRatings.summary(conn, s["id"])
                except sqlite3.OperationalError:
                    stars = {"average": None, "count": 0}
                out.append({"id": s["id"], "name": s["name"], "address": s["address"], "landmark": s["landmark"],
                            "hours": s["hours"], "open_now": s["open"], "distance_km": s["distance_km"],
                            "kinds": s["names"], "rating": stars["average"], "ratings": stars["count"],
                            "code": f"ASKODOX-ORDER:{s['id']}"})
        reply = (f"{total} షాపులు దొరికాయి." if total else
                 "ఈ దగ్గర్లో ఇంకా ఈ రకం షాపులు ASKODOX లో లేవు. దూరం పెంచి చూడండి.")
        return {"shops": out, "total": total, "km": km, "near": bool(near), "reply": reply}
