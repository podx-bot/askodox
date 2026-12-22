"""Share my ride (owner 2026-12-22): askodox.com/r/<token> = the live ride a customer sent to family.

Plain HTML, no script, refreshes every 20 s. Shows ONLY: where the ride is in its steps, the driver's first name,
the vehicle number, the last point as a Google Maps link and the minutes left. No phone numbers, no OTP, no fare.
The link stops showing the ride 1 hour after it ended (``trip_safety.SHARE_AFTER_END``).
"""
from __future__ import annotations

import html
from typing import Any, Dict, Optional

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


def render(data: Optional[Dict[str, Any]]) -> str:
    head = ('<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,'
            'initial-scale=1"><meta http-equiv="refresh" content="20"><title>ASKODOX</title>'
            f'<style>{_STYLE}</style></head><body><div class="w"><div class="b">ASKODOX</div>')
    if not data:
        return head + ('<div class="c"><h1>ఈ ట్రిప్ అయిపోయింది · This ride has ended</h1>'
                       '<p class="m">ఈ లింక్ ఇక పని చేయదు · This link no longer works.</p></div></div></body></html>')
    e = html.escape
    out = [head, f'<div class="c"><h1>{e(str(data.get("from") or ""))} → {e(str(data.get("to") or ""))}</h1>']
    if data.get("cancelled"):
        out.append('<p class="x">ఈ రైడ్ రద్దయింది · This ride was cancelled.</p>')
    else:
        at = int(data.get("step") or 0)
        for i, (te, en) in enumerate(STEPS):
            out.append(f'<div class="s{" on" if i <= at else ""}"><span class="d"></span>{te} · {en}</div>')
        who = " · ".join(x for x in (e(str(data.get("driver") or "")), e(str(data.get("vehicle_number") or ""))) if x)
        if who:
            out.append(f'<p class="m">డ్రైవర్ · Driver: {who}</p>')
        if data.get("minutes") is not None and at < 3:
            out.append(f'<p class="m">సుమారు · About {max(1, int(data["minutes"]))} ని. / min</p>')
        point = data.get("point") or {}
        if point.get("lat") is not None and point.get("lng") is not None:
            url = f"https://www.google.com/maps?q={float(point['lat']):.6f},{float(point['lng']):.6f}"
            out.append(f'<a class="g" href="{e(url)}" rel="noopener noreferrer">ఇప్పుడు ఎక్కడుందో మ్యాప్‌లో చూడండి · '
                       'See where it is now</a>')
        if data.get("sos"):
            out.append('<p class="x">SOS నొక్కారు. 112 కి కాల్ చేశారు. · SOS pressed, 112 was called.</p>')
    out.append('</div><p class="m" style="text-align:center">ASKODOX · askodox.com</p></div></body></html>')
    return "".join(out)
