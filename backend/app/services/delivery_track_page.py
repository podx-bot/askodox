"""The customer's order tracking page (/t/<token>): plain HTML, no script, refreshes every 30 s, te + en words."""
from __future__ import annotations

import html
from typing import Any, Dict, Optional

STEPS = [("asking", "ఆర్డర్ తీసుకున్నాం", "Order received"),
         ("given", "డెలివరీ వ్యక్తి సిద్ధం", "Delivery person ready"),
         ("picked", "దారిలో ఉంది", "On the way"),
         ("done", "అందింది", "Delivered")]
_ORDER = {s[0]: i for i, s in enumerate(STEPS)}

_STYLE = ("body{margin:0;font-family:system-ui,'Noto Sans Telugu',sans-serif;background:#FFF6E8;color:#2B1A0B}"
          ".w{max-width:440px;margin:0 auto;padding:20px}.c{background:#fff;border:1px solid #EBD9BF;border-radius:20px;"
          "padding:18px;margin-top:12px}h1{font-size:20px;margin:0}.m{color:#6B5A47;font-size:14px}"
          ".s{display:flex;gap:10px;align-items:center;padding:8px 0}.d{width:22px;height:22px;border-radius:50%;"
          "border:2px solid #EBD9BF;flex:none}.on .d{background:#0F5E63;border-color:#0F5E63}.on{font-weight:600}"
          ".x{color:#9b1c1c;font-weight:600}.b{display:inline-block;background:#0F5E63;color:#fff;border-radius:6px;"
          "padding:2px 8px;font-size:13px}")


def render(data: Optional[Dict[str, Any]]) -> str:
    head = ('<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,'
            'initial-scale=1"><meta http-equiv="refresh" content="30"><title>ASKODOX</title>'
            f'<style>{_STYLE}</style></head><body><div class="w"><div class="b">ASKODOX</div>')
    if not data:
        return head + ('<div class="c"><h1>ఈ లింక్ పాతది · This link has expired</h1>'
                       '<p class="m">షాప్ వాళ్లను అడగండి · Please ask the shop.</p></div></div></body></html>')
    e = html.escape
    status = str(data.get("status") or "asking")
    title = f"{e(str(data.get('shop') or ''))} · #{int(data.get('order_no') or 0)}"
    item = e(str(data.get("item") or ""))
    out = [head, f'<div class="c"><h1>{title}</h1>', f'<p class="m">{item}' + (" → " if item else "") +
           f'{e(str(data.get("to") or ""))}</p>']
    if status == "cancelled":
        out.append('<p class="x">ఈ డెలివరీ రద్దయింది · This delivery was cancelled.</p>')
    else:
        at = _ORDER.get(status, 0)
        for i, (_key, te, en) in enumerate(STEPS):
            out.append(f'<div class="s{" on" if i <= at else ""}"><span class="d"></span>{te} · {en}</div>')
        person = e(str(data.get("person") or ""))
        if status in ("given", "picked") and person:
            out.append(f'<p class="m">తెచ్చేవారు · Bringing it: {person}</p>')
        if status == "picked" and data.get("minutes"):
            out.append(f'<p class="m">సుమారు · About {int(data["minutes"])} ని. / min</p>')
        if data.get("collect_paise") and status != "done":
            out.append(f'<p class="m">ఇవ్వాల్సింది · To pay: ₹{int(data["collect_paise"]) // 100}</p>')
        if status != "done":
            out.append('<p class="m">సరుకు చేతికి వచ్చాకే డెలివరీ కోడ్ చెప్పండి · Tell the delivery code only after you '
                       'get the parcel.</p>')
    out.append('</div><p class="m" style="text-align:center">ASKODOX · askodox.com</p></div></body></html>')
    return "".join(out)
