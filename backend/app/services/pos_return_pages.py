"""HTML for returns asked from a bill link (customer without the ASKODOX app). Plain forms, NO script: works on any
phone browser. The unguessable bill token in the address is the proof that this person got the bill."""
from __future__ import annotations

import html
from typing import Any, Dict, Optional

from app.services.pos_returns import PosError, reason_text

esc = html.escape
REASONS_TE = (("damaged", "పాడైంది / విరిగింది"), ("wrong_item", "వేరే ఐటమ్ వచ్చింది"),
              ("looks_different", "ఫోటోలో ఉన్నట్లు లేదు (రంగు / డిజైన్)"), ("size", "సైజు సరిపోలేదు"),
              ("fit", "ఫిట్ కాలేదు (ఒంటికి సరిపోలేదు)"),
              ("quality", "నాణ్యత బాగాలేదు"), ("not_needed", "అవసరం లేదు"), ("other", "ఇంకేదో"))
WHEN_TE = (("now", "వీలైనంత త్వరగా"), ("evening", "ఈ రోజు సాయంత్రం"), ("night", "ఈ రోజు రాత్రి"),
           ("morning", "రేపు ఉదయం"), ("tomorrow_evening", "రేపు సాయంత్రం"))
STATUS_TE = {"asked": "షాపు యజమాని చూస్తున్నారు", "accepted": "ఒప్పుకున్నారు ✓ — షాపు తీసుకెళ్తుంది / మీరు ఇవ్వండి",
             "declined": "తీసుకోలేము", "pickup": "పికప్ కోసం వస్తున్నారు — ఐటమ్ సిద్ధం చేయండి",
             "received": "షాపుకు చేరింది", "refunded": "డబ్బు తిరిగి ఇచ్చారు ✓", "cancelled": "రద్దు చేశారు"}
CSS = ("body{font-family:system-ui,sans-serif;background:#FFF6E8;margin:0;padding:12px;color:#2B1A0B}"
       ".p{background:#fff;border:1px solid #EBD9BF;border-radius:20px;max-width:460px;margin:8px auto;padding:16px}"
       "h1{font-size:20px;margin:0 0 6px;color:#0F5E63}label{display:block;margin:8px 0;font-size:15px}"
       "fieldset{border:1px solid #EBD9BF;border-radius:14px;margin:10px 0;padding:8px 12px}"
       "legend{font-weight:700;color:#0F5E63}input[type=text],textarea,select{width:100%;box-sizing:border-box;"
       "padding:12px;border:1px solid #EBD9BF;border-radius:12px;font-size:15px}"
       "button{width:100%;background:#FF8A3D;color:#2B1A0B;border:0;border-radius:16px;padding:16px;font-size:17px;"
       "font-weight:800;margin-top:12px}.m{color:#6B5640;font-size:13px}.e{background:#FDECEC;color:#8A1F1F;"
       "padding:10px;border-radius:12px}a{color:#0F5E63}")


def _page(title: str, body: str) -> str:
    return ('<!doctype html><html lang="te"><head><meta charset="utf-8"><meta name="viewport" '
            'content="width=device-width,initial-scale=1"><title>' + esc(title) + '</title><style>' + CSS
            + '</style></head><body><div class="p">' + body + '</div></body></html>')


def message(text: str) -> str:
    return _page("ASKODOX", f"<p>{esc(text)}</p>")


def error_text(exc: PosError) -> str:
    return {
        "open": "ఈ బిల్లుకు ఇప్పటికే ఒక రిటర్న్ నడుస్తోంది.",
        "lines": "ఏ ఐటమ్ తిరిగి ఇవ్వాలో టిక్ చేయండి.",
        "reason": "ఎందుకో ఎంచుకోండి.",
        "address": "ఎక్కడ తీసుకెళ్లాలో చిరునామా రాయండి, లేదా 'నేనే తెచ్చిస్తాను' టిక్ చేయండి.",
        "photo": "ఫోటో మాత్రమే పంపండి (JPEG / PNG / WebP, 6 MB లోపు).",
        "photos": "3 ఫోటోల వరకే.",
        "bill": "ఈ బిల్లుకు రిటర్న్ అడగలేరు (రద్దు అయిన బిల్లు / లింక్ సరైనది కాదు).",
    }.get(exc.code, str(exc.message))


def bill_block(token: str, status: Optional[Dict[str, Any]]) -> str:
    """Shown on the bill page: the return's status, or the button to ask one."""
    if status is None:
        return (f'<a class="b" id="return" href="/b/{esc(token)}/return" style="background:#0F5E63">↩️ రిటర్న్ అడగండి'
                ' · Ask a return</a><p class="m">ఏ టైమ్‌లోనైనా అడగొచ్చు — రాత్రి అయినా సరే.</p>')
    word = STATUS_TE.get(status["status"], status["status"])
    why = f'<br>{esc(status["why_te"])}' if status.get("why_te") else ""
    money = (f'<br>₹{status["refund_paise"] / 100:,.0f} · {esc(str(status["refund_method"]).upper())}'
             if status["status"] == "refunded" else "")
    when = (f'<br>పికప్: {esc(status["pickup_at"][:16].replace("T", " "))}'
            if status.get("pickup_at") and status["status"] in ("accepted", "pickup") else "")
    again = (f'<br><a href="/b/{esc(token)}/return">మళ్లీ అడగండి</a>'
             if status["status"] in ("declined", "cancelled", "refunded") else "")
    return (f'<div class="pay" id="return"><b>↩️ రిటర్న్:</b> {esc(word)}{why}{when}{money}{again}'
            '<br><span class="m">ఈ పేజీ మళ్లీ తెరిచి స్థితి చూడండి.</span></div>')


def form(token: str, options: Dict[str, Any], error: str = "", before: Optional[Dict[str, Any]] = None) -> str:
    before = before or {}
    chosen = {int(l.get("line_no") or 0) for l in before.get("lines") or []}
    items = "".join(
        f'<label><input type="checkbox" name="line" value="{l["line_no"]}"'
        f'{" checked" if l["line_no"] in chosen else ""}{" disabled" if l.get("never") else ""}> {esc(l["name"])}'
        f' · {l["qty_milli"] / 1000:g} {esc(str(l.get("unit") or ""))}'
        f'{" — ఈ షాపు దీన్ని తిరిగి తీసుకోదు" if l.get("never") else ""}</label>' for l in options["lines"])
    reasons = "".join(
        f'<label><input type="radio" name="reason" value="{k}"{" checked" if before.get("reason") == k else ""}> {v}</label>'
        for k, v in REASONS_TE)
    whens = "".join(f'<option value="{k}"{" selected" if before.get("when") == k else ""}>{v}</option>'
                    for k, v in WHEN_TE)
    rules = options.get("rules") or {}
    rule_line = ""
    if rules.get("enabled") is False:
        rule_line = reason_text("no_returns", True)
    elif rules.get("days"):
        rule_line = reason_text(f"days:{rules['days']}", True)
    body = (
        f'<h1>↩️ రిటర్న్ అడగండి</h1><p class="m">{esc(options.get("shop") or "")} · బిల్లు {esc(str(options["number"]))}'
        + (f'<br>{esc(rule_line)}' if rule_line else '') + '</p>'
        + (f'<p class="e">{esc(error)}</p>' if error else '')
        + f'<form method="post" action="/b/{esc(token)}/return" enctype="multipart/form-data">'
        + f'<fieldset><legend>ఏ ఐటమ్?</legend>{items}</fieldset>'
        + f'<fieldset><legend>ఎందుకు?</legend>{reasons}</fieldset>'
        + '<fieldset><legend>📷 ఫోటో (ఉంటే మంచిది)</legend><input type="file" name="photo" accept="image/*" multiple>'
        + '<p class="m">3 ఫోటోల వరకు. పాడైన / వేరే ఐటమ్ అయితే ఫోటో చూసి షాపు త్వరగా నిర్ణయిస్తుంది.</p></fieldset>'
        + f'<fieldset><legend>ఎప్పుడు తీసుకెళ్లాలి?</legend><select name="when">{whens}</select>'
        + '<label>చిరునామా<input type="text" name="address" maxlength="200" value="'
        + esc(str(before.get("address") or ""), quote=True) + '"></label>'
        + '<label><input type="checkbox" name="bring_self" value="1"'
        + (' checked' if before.get("bring_self") else '') + '> నేనే షాపుకు తెచ్చిస్తాను</label></fieldset>'
        + '<label>ఇంకా చెప్పాలంటే<textarea name="note" maxlength="200" rows="2">'
        + esc(str(before.get("note") or "")) + '</textarea></label>'
        + '<button type="submit">పంపు · Send</button></form>'
        + '<p class="m">డబ్బు షాపే నేరుగా తిరిగి ఇస్తుంది; ASKODOX పట్టుకోదు.</p>')
    return _page("రిటర్న్", body)
