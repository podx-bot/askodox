"""The copy of a complaint: one page to read (``/t/care/<token>``) and the same as a PDF to keep or print (care_ticket.py holds the data).

No script, no button that changes anything: the customer may show it to the shop, a consumer forum or anybody. te / hi / en; what the
customer said stands exactly as it came, in any script."""
from __future__ import annotations

import html
import io
import os
import re
from typing import Any, Dict, List, Tuple

from app.services import care_ticket, data_notices
from app.services.care_ticket import moment

CSP = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
LANGS = (("te", "తెలుగు"), ("hi", "हिंदी"), ("en", "English"))
_W: Dict[str, Dict[str, str]] = {
    "te": {"title": "మీ ఫిర్యాదు కాపీ", "sub": "మీరు చెప్పింది చెప్పినట్టే", "no": "టికెట్ నంబర్", "received": "అందింది", "order": "ఆర్డర్", "told_on": "పెట్టింది", "bill": "బిల్లు", "things": "సరుకు",
           "shop": "షాపు", "kind": "సమస్య", "said": "మీరు చెప్పిన మాట", "none": "మాటలు రాయలేదు, సమస్య రకం మాత్రమే ఎంచుకున్నారు.", "photos": "జత చేసిన ఫోటోలు", "now": "ఇప్పుడు", "steps": "ఎక్కడి వరకు వచ్చింది",
           "came": "ఫిర్యాదు అందింది, ఈ కాపీ ఇచ్చాం", "ours": "ఏం తేలిందో ఈ రోజులోపు చెప్పాలన్నది మా లక్ష్యం", "law": "చట్టం ప్రకారం ఆఖరి రోజు", "ended": "ముగిసింది", "answer": "ఇంకో మాట చేర్చాలంటే మీ ఆర్డర్ పేజీలో చెప్పండి.", "asks": "ఇప్పుడు మీ జవాబు కావాలి. మీ ఆర్డర్ పేజీలో చెప్పండి.", "ends": "{days} రోజుల్లో జవాబు రాకపోతే ఇది ముగుస్తుంది. తర్వాత కూడా మళ్ళీ చెప్పవచ్చు.",
           "money": "డబ్బు ఇవ్వాల్సి వస్తే ఇచ్చేది షాపు. ASKODOX దగ్గర డబ్బు ఉండదు; షాపుని అడిగి, జవాబు రాకపోతే మా మనిషి చూస్తారు.", "officer": "ఫిర్యాదుల అధికారి (Grievance Officer)", "where": "పేరు, అడ్రస్", "unhappy": "తేలకపోతే",
           "nch": "జాతీయ వినియోగదారుల హెల్ప్‌లైన్", "pdf": "PDF గా దాచుకోండి", "gone": "ఈ కాపీ ఇప్పుడు లేదు.", "made": "ఈ కాపీ తీసిన సమయం"},
    "hi": {"title": "आपकी शिकायत की कॉपी", "sub": "जैसा आपने कहा, वैसा ही", "no": "टिकट नंबर", "received": "मिली", "order": "ऑर्डर", "told_on": "दिया", "bill": "बिल", "things": "सामान",
           "shop": "दुकान", "kind": "समस्या", "said": "आपने जो कहा", "none": "शब्द नहीं लिखे, सिर्फ़ समस्या चुनी।", "photos": "साथ में फ़ोटो", "now": "अभी", "steps": "कहाँ तक पहुँचा",
           "came": "शिकायत मिली, यह कॉपी दी", "ours": "इस दिन तक नतीजा बताना हमारा लक्ष्य है", "law": "क़ानून के अनुसार आख़िरी दिन", "ended": "पूरा हुआ", "answer": "कुछ और जोड़ना हो तो अपने ऑर्डर पेज पर बताइए।", "asks": "अब आपका जवाब चाहिए। अपने ऑर्डर पेज पर बताइए।", "ends": "{days} दिन में जवाब न आए तो यह बंद हो जाएगा। बाद में भी फिर बता सकते हैं।",
           "money": "पैसे लौटाने हों तो दुकान लौटाती है। ASKODOX के पास पैसे नहीं होते; हम दुकान से पूछते हैं, जवाब न आए तो हमारा व्यक्ति देखता है।", "officer": "शिकायत अधिकारी (Grievance Officer)", "where": "नाम, पता", "unhappy": "न सुलझे तो",
           "nch": "राष्ट्रीय उपभोक्ता हेल्पलाइन", "pdf": "PDF रख लीजिए", "gone": "यह कॉपी अब नहीं है।", "made": "यह कॉपी निकाली गई"},
    "en": {"title": "Copy of your complaint", "sub": "Exactly as you told it", "no": "Ticket number", "received": "Received", "order": "Order", "told_on": "placed", "bill": "Bill", "things": "Goods",
           "shop": "Shop", "kind": "Trouble", "said": "What you said", "none": "No words were written, only the kind of trouble was chosen.", "photos": "Photos with it", "now": "Now", "steps": "How far it has come",
           "came": "Complaint received, this copy given", "ours": "We aim to tell you the outcome by", "law": "The last day by law", "ended": "Closed", "answer": "To add something, use your order page.", "asks": "Your answer is needed now. Give it on your order page.", "ends": "With no answer in {days} days this will be closed. You can tell us again later too.",
           "money": "If money is due, the shop returns it. ASKODOX holds no money; we ask the shop, and when no answer comes one of our people looks.", "officer": "Grievance Officer", "where": "Name and address", "unhappy": "Not settled?",
           "nch": "National Consumer Helpline", "pdf": "Keep it as a PDF", "gone": "This copy no longer exists.", "made": "This copy was taken"},
}
_STYLE = ("body{margin:0;font-family:system-ui,'Noto Sans Telugu',sans-serif;background:#FFF6E8;color:#2B1A0B;font-size:17px;line-height:1.45}"
          ".w{max-width:480px;margin:0 auto;padding:12px}.t{background:#0B3F43;color:#fff;border-radius:16px 16px 0 0;padding:14px 16px}.t h1{font-size:21px;margin:0}.t p{color:#F0BC3F;margin:2px 0 0}"
          ".p{background:#fff;border:1px solid #EBD9BF;border-top:0;border-radius:0 0 16px 16px;padding:14px 16px}.h{display:flex;justify-content:space-between;gap:12px;border-bottom:1px solid #EBD9BF;padding-bottom:10px}"
          ".h b{display:block;color:#0B3F43}.n b{font-size:24px;white-space:nowrap}.r{text-align:right}small,.m{color:#6B5A45;font-size:15px}.l{display:flex;gap:10px;padding:7px 0;border-bottom:1px dashed #EBD9BF}"
          ".l span:first-child{width:110px;flex:none;color:#6B5A45;font-size:15px}.l b{overflow-wrap:anywhere}.q{background:#FFF6E8;border-radius:12px;padding:10px 12px;margin:8px 0;overflow-wrap:anywhere}"
          ".q div{white-space:pre-wrap}h2{font-size:17px;color:#0B3F43;margin:16px 0 4px}.s{display:flex;gap:12px;padding:5px 0}.s i{width:14px;height:14px;border-radius:50%;border:2px solid #0B3F43;flex:none;margin-top:4px}"
          ".s.on i{background:#0B3F43}.s small{display:block}.b{display:block;background:#F0BC3F;color:#2B1A0B;text-align:center;text-decoration:none;font-weight:700;border-radius:14px;padding:15px 8px;margin:14px 0 4px}"
          ".g{display:flex;gap:14px;justify-content:flex-end;padding:4px 2px 10px}a{color:#0B3F43}.e{font-weight:700;background:#F3FAF9;border-radius:12px;padding:10px 12px;margin:10px 0}"
          "@media print{.b,.g{display:none}body{background:#fff}}")


def lang_of(value: Any) -> str:
    return value if value in _W else "te"


def officer_phone() -> str:
    """A number of ours for complaints, only when the owner has given one for everybody to see."""
    digits = re.sub(r"\D", "", os.getenv("ASKODOX_GRIEVANCE_PHONE") or "")[-10:]
    return digits if len(digits) == 10 else ""


def _rupees(paise: int) -> str:
    return f"₹{paise // 100}" if paise % 100 == 0 else f"₹{paise / 100:.2f}"


def rows(copy: Dict[str, Any], lang: str) -> List[Tuple[str, str]]:
    w, order, shop = _W[lang], copy["order"], copy["shop"]
    out = [(w["order"], f"#{order['no']}" + (f" · {moment(order['placed_at'], lang)}" if order["placed_at"] else "")),
           (w["things"], ", ".join(order["items"])),
           (w["bill"], " · ".join(x for x in (order["bill"], _rupees(order["total_paise"]) if order["total_paise"] else "") if x)),
           (w["shop"], "\n".join(x for x in (shop["name"], shop["address"], shop["phone"]) if x)), (w["kind"], copy["kind"][lang])]
    return [(a, b) for a, b in out if b]


def said(copy: Dict[str, Any], lang: str) -> List[Tuple[str, str]]:
    """(time, words) of everything they told."""
    return [(moment(s["at"], lang), s["words"]) for s in copy["said"] if s["words"]]


def steps(copy: Dict[str, Any], lang: str) -> List[Tuple[bool, str, str]]:
    """(behind us, what, when)."""
    w = _W[lang]
    out = [(True, w["came"], moment(copy["told_at"] or copy["received_at"], lang))] + [(True, s[lang], moment(s["at"], lang)) for s in copy["steps"]]
    if copy["closed_at"]:
        return out + [(True, f"{w['ended']}: {copy['now'][lang]}", moment(copy["closed_at"], lang))]
    return out + [(False, w["ours"], care_ticket.day(copy["our_day"], lang)), (False, w["law"], care_ticket.day(copy["law_day"], lang))]


def asks(copy: Dict[str, Any], lang: str) -> str:
    """Their answer is waited for: where to give it, and what silence does."""
    w = _W[lang]
    return w["asks"] + (" " + w["ends"].format(days=copy["close_days"]) if copy["silence_ends_it"] else "")


def officer(lang: str) -> List[Tuple[str, str]]:
    who = data_notices.GRIEVANCE
    return [(_W[lang]["officer"], " · ".join(x for x in (who["name"], who["email"], officer_phone()) if x)), (_W[lang]["where"], "askodox.com/privacy"),
            (_W[lang]["unhappy"], f"{_W[lang]['nch']}: 1915 · consumerhelpline.gov.in")]


def render(copy: Dict[str, Any], token: str, lang: str) -> str:
    e, w = html.escape, _W[lang]
    head = (f'<!doctype html><html lang="{lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'
            f'<title>{e(w["title"])}</title><style>{_STYLE}</style></head><body><div class="w">')
    if not copy:
        return head + f'<div class="t"><h1>{e(w["gone"])}</h1></div></div></body></html>'
    here = f"/t/care/{e(token, quote=True)}"
    photos = sum(int(s["photos"] or 0) for s in copy["said"])
    told = "".join(f'<div class="q"><div>“{e(words)}”</div><small>{e(at)}</small></div>' for at, words in said(copy, lang)) or f'<p class="m">{e(w["none"])}</p>'
    return "".join([
        head, '<div class="g">', *(f'<a href="{here}?lang={k}">{name}</a>' for k, name in LANGS if k != lang), "</div>",
        f'<div class="t"><h1>{e(w["title"])}</h1><p>{e(w["sub"])}</p></div><div class="p"><div class="h"><div class="n"><small>{e(w["no"])}</small><b>{e(copy["no"])}</b></div>'
        f'<div class="r"><small>{e(w["received"])}</small><b>{e(moment(copy["received_at"], lang))}</b></div></div>',
        *(f'<div class="l"><span>{e(a)}</span><b>{e(b).replace(chr(10), "<br>")}</b></div>' for a, b in rows(copy, lang)),
        f'<h2>{e(w["said"])}</h2>{told}', f'<p class="m">{e(w["photos"])}: {photos}</p>' if photos else "",
        "" if copy["closed_at"] else f'<div class="e">{e(w["now"])}: {e(copy["now"][lang])}' + (f'<br>{e(asks(copy, lang))}' if copy["asks"] else "") + "</div>",
        f'<p class="m">{e(w["money"])}</p>',
        f'<h2>{e(w["steps"])}</h2>', *(f'<div class="s{" on" if done else ""}"><i></i><div><b>{e(what)}</b><small>{e(at)}</small></div></div>' for done, what, at in steps(copy, lang)),
        f'<a class="b" href="{here}/copy.pdf?lang={lang}">{e(w["pdf"])}</a><p class="m">{e(w["answer"])}</p>',
        *(f'<p class="m"><b>{e(a)}:</b> {e(b)}</p>' for a, b in officer(lang)), "</div></div></body></html>"])


# ------------------------------------------------------------------ the same on paper --
_A4, _EDGE = (1240, 1754), 90


def pdf(copy: Dict[str, Any], lang: str, taken: Any) -> bytes:
    """A4, drawn with our own letters so that every Indian script prints the same everywhere."""
    from PIL import Image, ImageDraw

    from app.services import poster_draw as pen

    pages: List[Any] = []
    w, width = _W[lang], _A4[0] - 2 * _EDGE
    at = {"y": 0, "draw": None}

    def page() -> None:
        pages.append(Image.new("RGB", _A4, "white"))
        at["draw"], at["y"] = ImageDraw.Draw(pages[-1]), _EDGE

    def line(text: str, size: int = 26, *, x: int = 0, fill: Any = (43, 26, 11), gap: int = 10, room: int = 0) -> None:
        for para in str(text).split("\n"):
            for part in pen._wrap(at["draw"], para, size, width - x) or [""]:
                while pen._bounds(at["draw"], part, size)[0] > width - x and len(part) > 1:  # one word longer than the paper
                    cut = max(1, int(len(part) * (width - x) / pen._bounds(at["draw"], part, size)[0]) - 1)
                    line(part[:cut], size, x=x, fill=fill, gap=0)
                    part = part[cut:]
                if at["y"] + size * 1.6 + room > _A4[1] - _EDGE:
                    page()
                _width, top, _bottom = pen._bounds(at["draw"], part, size)
                if part:
                    pen._text(at["draw"], _EDGE + x, at["y"] + size + top, part, size, fill)
                at["y"] += int(size * 1.6)
        at["y"] += gap

    teal, grey = (11, 63, 67), (107, 90, 69)
    with pen.quiet():
        page()
        line(w["title"], 44, fill=teal, gap=14)
        line(f"{w['no']}: {copy['no']}", 34, fill=teal)
        line(f"{w['received']}: {moment(copy['received_at'], lang)}", 28, gap=18)
        for a, b in rows(copy, lang):
            line(f"{a}: {b}", gap=6)
        line("", 10)
        line(w["said"], 30, fill=teal, room=60)
        for when, words in said(copy, lang) or [("", w["none"])]:
            line(f"“{words}”" if when else words, x=24, gap=0)
            line(when, 21, x=24, fill=grey)
        photos = sum(int(s["photos"] or 0) for s in copy["said"])
        if photos:
            line(f"{w['photos']}: {photos}", 24)
        if not copy["closed_at"]:
            line(f"{w['now']}: {copy['now'][lang]}" + (f" {asks(copy, lang)}" if copy["asks"] else ""), 26)
        line(w["steps"], 30, fill=teal, room=60)
        for _done, what, when in steps(copy, lang):
            line(f"{when}: {what}", x=24, gap=6)
        line("", 10)
        for a, b in officer(lang):
            line(f"{a}: {b}", 22, fill=grey, gap=2)
        line(w["money"], 22, fill=grey, gap=2)
        line(f"{w['made']}: {moment(taken, lang)}", 22, fill=grey)
        for number, sheet in enumerate(pages, 1):
            draw = ImageDraw.Draw(sheet)
            pen._text(draw, _A4[0] - _EDGE, _A4[1] - 60, f"ASKODOX · {copy['no']} · {number}/{len(pages)}", 20, grey, anchor="r")
    out = io.BytesIO()
    pages[0].save(out, format="PDF", save_all=True, append_images=pages[1:], resolution=150)
    return out.getvalue()
