"""Share my ride (owner 2026-12-22): askodox.com/r/<token> = the live ride a customer sent to family.

Plain HTML, no script, refreshes every 20 s: it must work when nothing else does. The live map is a page of its own (/map). Shows ONLY: where the ride is in its steps, the driver's first name,
the vehicle number, the last point as a Google Maps link and the minutes left. No phone numbers, no OTP, no fare.
After the end the passenger's own link says for an hour how it ended (``trip_safety.SHARE_AFTER_END``); the last place is
shown with its time, never as "now".
"""
from __future__ import annotations

import html
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional

from app.services import live_map

_STYLE = ("body{margin:0;font-family:system-ui,'Noto Sans Telugu',sans-serif;background:#FFF6E8;color:#2B1A0B}"
          ".w{max-width:440px;margin:0 auto;padding:20px}.c{background:#fff;border:1px solid #EBD9BF;border-radius:20px;"
          "padding:18px;margin-top:12px}h1{font-size:20px;margin:0}.m{color:#6B5A47;font-size:14px}"
          ".s{display:flex;gap:10px;align-items:center;padding:8px 0}.d{width:22px;height:22px;border-radius:50%;"
          "border:2px solid #EBD9BF;flex:none}.on .d{background:#0F5E63;border-color:#0F5E63}.on{font-weight:600}"
          ".b{display:inline-block;background:#0B3F43;color:#F0BC3F;border-radius:6px;padding:2px 8px;font-size:13px}"
          "a.g{display:block;text-align:center;background:#0F5E63;color:#fff;border-radius:16px;padding:16px;"
          "font-weight:700;text-decoration:none;margin-top:12px}.x{color:#9b1c1c;font-weight:600}")

STEPS = [("డ్రైవర్ వస్తున్నారు", "Driver coming"), ("ఎక్కారు", "Picked up"), ("దారిలో", "On the way"),
         ("చేరారు", "Reached")]

SOS = '<p class="x">SOS నొక్కారు. వెంటనే కాల్ చేయండి. ప్రమాదం అయితే 112. · SOS was pressed. Call them now. In danger: 112.</p>'

# How it ended, in the passenger's word when they gave one.
HOW_IT_ENDED = {
    "cancelled": "ఈ రైడ్ రద్దయింది. · This ride was cancelled.",
    "out": "దిగానని వాళ్ళే చెప్పారు. · They told us they got down.",
    "there": "చేరాల్సిన చోట రైడ్ ముగిసింది. · The ride ended at the place they were going to.",
    "open": "రైడ్ ముగిసిందని డ్రైవర్ చెప్పారు. మీ వాళ్ళు ఇంకా చెప్పలేదు. ఒకసారి కాల్ చేసి చూడండి. · "
            "The driver says the ride has ended. Your person has not told us yet. Please give them a call.",
    "in": "డ్రైవర్ రైడ్ ముగించారు, కానీ ఇంకా బండిలోనే ఉన్నానని మీ వాళ్ళు చెప్పారు. వెంటనే కాల్ చేయండి. ప్రమాదం అయితే 112. · "
          "The driver ended the ride, but your person says they are still in the vehicle. Call them now. In danger: 112.",
}
OLD_POINT_SECONDS = 180


def _clock(at: Any) -> tuple:
    """(the India time of the point, whether it is old). A place without its time reads as "now", which it may not be."""
    try:
        when = datetime.fromisoformat(str(at))
    except ValueError:
        return "--:--", True
    when = when if when.tzinfo else when.replace(tzinfo=timezone.utc)
    return (when.astimezone(timezone(timedelta(hours=5, minutes=30))).strftime("%H:%M"),
            (datetime.now(timezone.utc) - when).total_seconds() > OLD_POINT_SECONDS)


def _has_place(data: Dict[str, Any]) -> bool:
    point = data.get("point") or {}
    return point.get("lat") is not None and point.get("lng") is not None


def render_map(data: Dict[str, Any], token: str) -> str:
    """The ride on a live map. It goes back to the page itself the moment that has something to say (SOS, a step, the end)."""
    old = _clock(data["point"].get("at"))[1]
    return ('<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
            f'<meta http-equiv="refresh" content="300;url=/r/{token}"><title>ASKODOX</title><style>{_STYLE}</style></head><body><div class="w">'
            '<div class="b">ASKODOX</div>' + (SOS if data.get("sos") else "")
            + live_map.box(data, data["point"], url=f"/r/{token}/live", home=f"/r/{token}", sign="🚕", old=old, whole=True)
            + f'<a class="g" href="/r/{token}">రైడ్ వివరాలు · Ride details</a></div></body></html>')


def render(data: Optional[Dict[str, Any]], token: str = "") -> str:
    head = ('<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,'
            'initial-scale=1"><meta http-equiv="refresh" content="20"><title>ASKODOX</title>'
            f'<style>{_STYLE}</style></head><body><div class="w"><div class="b">ASKODOX</div>')
    if not data:
        return head + ('<div class="c"><h1>ఈ ట్రిప్ అయిపోయింది · This ride has ended</h1>'
                       '<p class="m">ఈ లింక్ ఇక పని చేయదు · This link no longer works.</p></div></div></body></html>')
    e = html.escape
    out = [head, f'<div class="c"><h1>{e(str(data.get("from") or ""))} → {e(str(data.get("to") or ""))}</h1>']
    how = str(data.get("how") or "")
    if how:
        out.append(f'<p class="{"x" if how in ("in", "open") else "m"}">{HOW_IT_ENDED[how]}</p>')
        if data.get("sos") and how != "in":
            out.append(SOS)
    if how in ("", "in", "open"):
        at = int(data.get("step") or 0)
        for i, (te, en) in enumerate(STEPS if not how else ()):
            out.append(f'<div class="s{" on" if i <= at else ""}"><span class="d"></span>{te} · {en}</div>')
        who = " · ".join(x for x in (e(str(data.get("driver") or "")), e(str(data.get("vehicle_number") or ""))) if x)
        if who:
            out.append(f'<p class="m">డ్రైవర్ · Driver: {who}</p>')
        if data.get("minutes") is not None and at < 3 and not how:
            out.append(f'<p class="m">సుమారు · About {max(1, int(data["minutes"]))} ని. / min</p>')
        point = data.get("point") or {}
        if _has_place(data):
            url = f"https://www.google.com/maps?q={float(point['lat']):.6f},{float(point['lng']):.6f}"
            clock, old = _clock(point.get("at"))
            if token and not how and live_map.on():
                out.append(f'<a class="g" href="/r/{token}/map">🗺️ లైవ్ మ్యాప్ చూడండి · See the live map</a>')
            out.append(f'<a class="g" href="{e(url)}" rel="noopener noreferrer">{clock} కి ఎక్కడుందో మ్యాప్‌లో చూడండి · '
                       f'See where it was at {clock}</a>')
            if old and not how:
                out.append('<p class="m">కొత్త చోటు ఇంకా రాలేదు. సిగ్నల్ లేకపోయినా ఇలా అవుతుంది. ఆందోళనగా ఉంటే కాల్ చేయండి. · '
                           'No newer place yet. It happens without a signal too. If you are worried, call them.</p>')
        if data.get("sos") and how != "open":
            out.append(SOS)
    out.append('</div><p class="m" style="text-align:center">ASKODOX · askodox.com</p></div></body></html>')
    return "".join(out)
