"""The customer's order tracking page (/t/<token>): plain HTML, refreshes every 30 s, te + en words.
An order with no address yet asks the customer for their place first (one tap, or the address in words)."""
from __future__ import annotations

import html
from datetime import datetime, timedelta, timezone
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
          "padding:2px 8px;font-size:13px}button{width:100%;min-height:56px;border:0;border-radius:16px;background:#FF8A3D;"
          "color:#2B1A0B;font-size:18px;font-weight:700}textarea{width:100%;box-sizing:border-box;min-height:64px;"
          "border:1.5px solid #EBD9BF;border-radius:12px;padding:10px;font:inherit;margin:8px 0}.g{background:#0F5E63;color:#fff}")


def _ready_words(iso: str) -> str:
    """"2026-12-16T13:30:00+00:00" -> "7:00 PM" in India."""
    try:
        at = datetime.fromisoformat(iso).astimezone(timezone(timedelta(hours=5, minutes=30)))
    except (TypeError, ValueError):
        return ""
    return at.strftime("%I:%M %p").lstrip("0")


def _place_form(token: str, again: bool) -> str:
    sorry = '<p class="x">చోటు రాలేదు. మళ్ళీ చెప్పండి · Please mark the place again.</p>' if again else ""
    return (f'<div class="c"><h1>మీ చోటు ఎక్కడ? · Where should we bring it?</h1>{sorry}'
            f'<form id="place" method="post" action="/t/{token}/where"><input type="hidden" name="lat" id="lat">'
            '<input type="hidden" name="lng" id="lng"><p><button type="button" id="here" data-wait="చూస్తున్నాం… · Looking…"'
            ' data-no="లొకేషన్ రాలేదు. కింద చిరునామా రాయండి · No location. Write the address below.">'
            '📍 నేను ఇక్కడే ఉన్నాను · I am here</button></p><p class="m" id="msg"></p>'
            '<label class="m" for="ad">లేదా చిరునామా రాయండి · Or write the address</label>'
            '<textarea id="ad" name="address" maxlength="240"></textarea>'
            '<button type="submit" class="g">పంపు · Send</button></form></div>'
            '<script src="/t/static/where.js" defer></script>')


def _change_part(token: str, c: Optional[Dict[str, Any]], again: bool) -> str:
    """The same two questions as the app: which note will you give, and did the change come."""
    if not token or not c:
        return ""
    from app.services.change_money import EXACT, rupees

    def form(act: str, words: str, value: int = 0, css: str = "") -> str:
        return (f'<form method="post" action="/t/{token}/cash"><input type="hidden" name="act" value="{act}">'
                f'<input type="hidden" name="value" value="{value}"><input type="hidden" name="given" value="{c["given_paise"]}">'
                f'<input type="hidden" name="back" value="{c["back_paise"]}"><p><button type="submit"{css}>{words}</button></p></form>')

    door, back = c["door"], rupees(c["back_paise"])
    sorry = '<p class="x">లెక్క మారింది, మళ్ళీ చూడండి · The amounts changed, look once more.</p>' if again else ""
    if door in ("", "exact", "agreed") and not c["can_note"]:
        return (f'<div class="c">{sorry}<p class="m">రాసుకున్నది: {rupees(c["given_paise"])} ఇచ్చారు · Written: you gave '
                f'{rupees(c["given_paise"])}</p>' + '<details><summary>సరిచెయ్యి · Change</summary>'
                + "".join(form("change", f"నేను {rupees(p)} ఇచ్చాను · I gave {rupees(p)}", p) for p in c["chips"])
                + '</details></div>') if door == "exact" else ""
    if c["can_note"]:
        if c["note_paise"]:
            said = (f'<p>మీరు ఇచ్చేది {rupees(c["note_paise"])}, మీకు తిరిగి వచ్చేది {rupees(c["carry_paise"])} · You give '
                    f'{rupees(c["note_paise"])}, you get back {rupees(c["carry_paise"])}</p>')
        else:
            said = '<p class="m">ముందే చెబితే చిల్లర తెస్తారు · Say it now and they bring the change</p>'
        more = "".join(form("note", rupees(p), p) for p in c["chips"])
        return (f'<div class="c"><h1>క్యాష్ ఎంత ఇస్తారు? · How much cash will you give?</h1>{sorry}{said}'
                + form("note", f'సరిగ్గా · Exactly {rupees(c["due_paise"])}', EXACT) + more + '</div>')
    lines = (f'<p>బిల్లు · Bill <b>{rupees(c["due_paise"])}</b><br>మీరు ఇచ్చింది · You gave <b>{rupees(c["given_paise"])}</b><br>'
             f'మీకు రావాల్సింది · Back to you <b>{back}</b></p>')
    if door == "not_yet":
        return f'<div class="c">{sorry}{lines}<p class="m">డెలివరీ మనిషికి, షాప్‌కి చెప్పాం · The delivery person and the shop are told.</p>' + \
            form("yes", "వచ్చాయి · I got it", css=' class="g"') + '</div>'
    if door == "owed":
        return f'<div class="c">{sorry}{lines}<p><b>షాప్ మీకు {back} ఇవ్వాలి · The shop owes you {back}</b></p>' + form("yes", "వచ్చాయి · I got it", css=' class="g"') + '</div>'
    ask = (f"{back} షాప్ తర్వాత ఇస్తుంది, సరేనా? · The shop gives {back} later, ok?" if door == "owed_ask" else
           f"{back} మీ చేతికి వచ్చాయా? · Is {back} in your hand?" if c["back_paise"] else "ఈ లెక్క సరిగ్గా ఉందా? · Is this right?")
    other = "".join(form("change", f"నేను {rupees(p)} ఇచ్చాను · I gave {rupees(p)}", p)
                    for p in [c["due_paise"], *c["chips"]] if p != c["given_paise"])
    return (f'<div class="c">{sorry}{lines}<h1>{ask}</h1>' + form("yes", "అవును · Yes", css=' class="g"') + form("no", "కాదు · No")
            + f'<details><summary>సరిచెయ్యి · Change</summary>{other}</details></div>')


def render(data: Optional[Dict[str, Any]], token: str = "", again: bool = False, cash_again: bool = False) -> str:
    asks = bool(token and data and data.get("ask_place"))  # being filled in: never refreshed away
    head = ('<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,'
            'initial-scale=1">' + ("" if asks else '<meta http-equiv="refresh" content="' + ("10" if data and (data.get("change") or {}).get("door") in ("asked", "owed_ask", "not_yet") else "30") + '">') + '<title>ASKODOX</title>'
            f'<style>{_STYLE}</style></head><body><div class="w"><div class="b">ASKODOX</div>')
    if not data:
        return head + ('<div class="c"><h1>ఈ లింక్ పాతది · This link has expired</h1>'
                       '<p class="m">షాప్ వాళ్లను అడగండి · Please ask the shop.</p></div></div></body></html>')
    e = html.escape
    status = str(data.get("status") or "asking")
    title = f"{e(str(data.get('shop') or ''))} · #{int(data.get('order_no') or 0)}"
    item = e(str(data.get("item") or ""))
    out = [head, _place_form(token, again) if asks else "", _change_part(token, data.get("change"), cash_again) if status != "cancelled" else "", f'<div class="c"><h1>{title}</h1>', f'<p class="m">{item}' + (" → " if item else "") +
           f'{e(str(data.get("to") or ""))}</p>']
    if status == "cancelled":
        out.append('<p class="x">ఈ డెలివరీ రద్దయింది · This delivery was cancelled.</p>')
    else:
        at = _ORDER.get(status, 0)
        for i, (_key, te, en) in enumerate(STEPS):
            out.append(f'<div class="s{" on" if i <= at else ""}"><span class="d"></span>{te} · {en}</div>')
        ready = _ready_words(str(data.get("ready_by") or ""))
        if ready and status in ("asking", "given"):
            out.append(f'<p class="m">తయారవుతోంది, సుమారు {ready} కి రెడీ · Being made, ready about {ready}</p>')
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
