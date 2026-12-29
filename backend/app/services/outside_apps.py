"""Nobody found on ASKODOX -> say so honestly and open an OUTSIDE app (owner 2026-12-01).

Owner rules:
* NO Ola / Uber / Rapido API, never scraping. Uber's universal link with pickup / drop is OFFICIAL and public
  (developer.uber.com "Ride Requests -- deep links"); Ola, Rapido, Namma Yatri and Porter publish no route format, so
  the button only OPENS the app (its launcher), else its Play Store page.
* Every hand-off is COUNTED (``outside_demand``: day, kind, ~10 km area, shown / tapped per app) for the Command Center:
  where ASKODOX needs its own partners. No name, number or exact place is kept.
* After a hand-off the person can send the JOIN link to their own auto / bike driver (``invite``). ASKODOX never
  targets drivers of other apps.

The list is DATA: add an app = add one row (kinds it serves, package, optional official link builder).
"""
from __future__ import annotations

import sqlite3
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, List, Optional
from urllib.parse import quote, urlencode

IST = timezone(timedelta(hours=5, minutes=30))
RIDE = {"ride_bike", "ride_auto", "ride_taxi", "ride_outstation", "ride_airport", "driver_only"}
GOODS = {"parcel", "documents", "goods_tempo", "goods_mini_truck", "goods_lorry", "packers_movers", "pickup_drop",
         "courier_intercity", "local_delivery"}

APPS: List[Dict[str, Any]] = [
    {"id": "uber", "name": "Uber", "package": "com.ubercab", "kinds": RIDE, "link": "uber"},
    {"id": "ola", "name": "Ola", "package": "com.olacabs.customer", "kinds": RIDE},
    {"id": "rapido", "name": "Rapido", "package": "com.rapido.passenger", "kinds": RIDE | {"parcel", "documents"}},
    {"id": "nammayatri", "name": "Namma Yatri", "package": "in.juspay.nammayatri", "kinds": {"ride_auto", "ride_taxi",
                                                                                               "ride_bike"}},
    {"id": "porter", "name": "Porter", "package": "com.theporter.android.customerapp", "kinds": GOODS},
]

JOIN_PLAY = "https://play.google.com/store/apps/details?id=com.askodox.askodox&referrer=" + quote(
    "utm_source=partner_invite&utm_campaign=join")


def _uber_link(pickup: Dict[str, Any], drop: Dict[str, Any]) -> str:
    """https://m.uber.com/ul/ -- Uber's own universal link (opens the app when installed, the mobile site if not)."""
    q: Dict[str, str] = {"action": "setPickup"}
    if pickup.get("latitude") is not None and pickup.get("longitude") is not None:
        q.update({"pickup[latitude]": f"{float(pickup['latitude']):.6f}", "pickup[longitude]":
                  f"{float(pickup['longitude']):.6f}", "pickup[nickname]": str(pickup.get("label") or "")[:60]})
    else:
        q["pickup"] = "my_location"
    if drop.get("latitude") is not None and drop.get("longitude") is not None:
        q.update({"dropoff[latitude]": f"{float(drop['latitude']):.6f}", "dropoff[longitude]":
                  f"{float(drop['longitude']):.6f}", "dropoff[nickname]": str(drop.get("label") or "")[:60]})
    return "https://m.uber.com/ul/?" + urlencode(q)


def buttons(kind: str, pickup: Dict[str, Any], drop: Dict[str, Any]) -> List[Dict[str, Any]]:
    out = []
    for app in APPS:
        if kind not in app["kinds"]:
            continue
        row = {"id": app["id"], "name": app["name"], "package": app["package"],
               "store": f"https://play.google.com/store/apps/details?id={app['package']}",
               "url": _uber_link(pickup, drop) if app.get("link") == "uber" else "",
               "route_filled": app.get("link") == "uber"}
        out.append(row)
    return out


def honest_line(kind: str, te: bool) -> str:
    ride = kind in RIDE
    if te:
        return ("ఇప్పుడు ASKODOX లో దగ్గర్లో ఖాళీగా ఉన్న డ్రైవర్ ఎవరూ దొరకలేదు. కింది యాప్‌లో బుక్ చేసుకోవచ్చు — ధర ఆ యాప్‌దే."
                if ride else "ఇప్పుడు ASKODOX లో దగ్గర్లో ఖాళీగా ఉన్న డెలివరీ పార్ట్‌నర్ ఎవరూ దొరకలేదు. "
                             + ("కింది యాప్‌లో బుక్ చేసుకోవచ్చు." if kind in GOODS else "కాసేపు ఆగి మళ్ళీ నొక్కండి లేదా షాప్‌కి కాల్ చేయండి."))
    return ("Nobody free nearby on ASKODOX right now. You can book in one of these apps -- the price is theirs."
            if ride else "No delivery partner free nearby on ASKODOX right now. "
                         + ("You can book in one of these apps." if kind in GOODS else "Try again in a while or call the shop."))


def invite(te: bool = True, after_handoff: bool = False) -> Dict[str, Any]:
    """The general join card (chat, ☰ menu, shop-link pages) -- 0% commission, never aimed at another app's drivers."""
    share = ("ASKODOX లో డ్రైవర్ / డెలివరీ పార్ట్‌నర్‌గా చేరండి — 0% కమిషన్, మీ రేటు మీరే చెప్పండి. " if te
             else "Join ASKODOX as a driver / delivery partner -- 0% commission, you quote your own rate. ") + JOIN_PLAY
    return {
        "kind": "join_invite",
        "title": "డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి — 0% కమిషన్" if te else "Become a driver / delivery partner — 0% commission",
        "body": ("ఆటో, బైక్, క్యాబ్, గూడ్స్, ఫుడ్ / కిరాణా / మెడికల్ డెలివరీ, ఇంటి పనుల వాళ్ళు — అందరూ చేరవచ్చు. "
                 "ట్రిప్ సమయంలో మాత్రమే లొకేషన్ షేర్ అవుతుంది." if te else
                 "Auto, bike, cab, goods, food / grocery / medical delivery, home-service workers -- everyone can join. "
                 "Location is shared only during trips."),
        "ask_line": ("ఈ లింక్ మీకు తెలిసిన ఆటో / బైక్ డ్రైవర్‌కి పంపండి." if te
                     else "Send this link to your own auto / bike driver.") if after_handoff else "",
        "share_text": share, "link": JOIN_PLAY, "route": "/?say=join_partner", "commission_pct": 0,
    }


class OutsideDemand:
    SCHEMA = ("CREATE TABLE IF NOT EXISTS outside_demand (day TEXT NOT NULL, kind TEXT NOT NULL, area TEXT NOT NULL,"
              " app TEXT NOT NULL, shown INTEGER NOT NULL DEFAULT 0, tapped INTEGER NOT NULL DEFAULT 0,"
              " PRIMARY KEY (day, kind, area, app))")

    def __init__(self, db_path: str, *, clock: Optional[Callable[[], datetime]] = None) -> None:
        self.db_path = db_path
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with self._connect() as conn:
            conn.execute(self.SCHEMA)

    @contextmanager
    def _connect(self):
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        try:
            yield conn
            conn.commit()
        finally:
            conn.close()

    @staticmethod
    def area(point: Dict[str, Any]) -> str:
        try:
            return f"{round(float(point['latitude']), 1)},{round(float(point['longitude']), 1)}"
        except (KeyError, TypeError, ValueError):
            return "unknown"

    def _bump(self, kind: str, area: str, app: str, column: str) -> None:
        day = self.clock().astimezone(IST).date().isoformat()
        with self._connect() as conn:
            conn.execute("INSERT OR IGNORE INTO outside_demand (day, kind, area, app) VALUES (?,?,?,?)",
                         (day, kind[:30], area[:30], app[:20]))
            conn.execute(f"UPDATE outside_demand SET {column} = {column} + 1 WHERE day = ? AND kind = ? AND area = ?"
                         " AND app = ?", (day, kind[:30], area[:30], app[:20]))

    def shown(self, kind: str, point: Dict[str, Any]) -> None:
        self._bump(kind, self.area(point), "-", "shown")

    def tapped(self, kind: str, area: str, app: str) -> None:
        if app not in {a["id"] for a in APPS} | {"invite"}:
            return
        self._bump(kind, area, app, "tapped")

    def summary(self, days: int = 30) -> Dict[str, Any]:
        since = (self.clock().astimezone(IST).date() - timedelta(days=days)).isoformat()
        with self._connect() as conn:
            rows = [dict(r) for r in conn.execute("SELECT * FROM outside_demand WHERE day >= ?", (since,))]
        nobody = sum(r["shown"] for r in rows if r["app"] == "-")
        by_app: Dict[str, int] = {}
        by_kind: Dict[str, int] = {}
        by_area: Dict[str, int] = {}
        for r in rows:
            if r["app"] == "-":
                by_kind[r["kind"]] = by_kind.get(r["kind"], 0) + r["shown"]
                by_area[r["area"]] = by_area.get(r["area"], 0) + r["shown"]
            else:
                by_app[r["app"]] = by_app.get(r["app"], 0) + r["tapped"]
        return {"days": days, "nobody_found": nobody, "taps_by_app": by_app, "by_kind": by_kind,
                "top_areas": dict(sorted(by_area.items(), key=lambda kv: -kv[1])[:15])}
