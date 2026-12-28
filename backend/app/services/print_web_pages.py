"""HTML of QR print for customers WITHOUT the app (design docs/designs/qr-print section 15.7, piece 2 = web).

Three no-script pages under the shop link: ``/s/<slug>/print`` (one file box), ``/s/<slug>/print/<draft>`` (review:
each file's pages / copies / colour / sides / size, "in the shop?", name + phone, the server's total) and the print
part of the order page ``/s/<slug>/o/<token>`` (token, files, steps, the pay box to the OWNER's own UPI with the exact
amount + "కట్టాను"). Plain forms only (CSP script-src 'none'); every total comes from the server quote.
Language: te / hi / en by ``?lang=`` else the browser's Accept-Language (Telugu first)."""
from __future__ import annotations

import html
from typing import Any, Dict, List, Optional

from fastapi import Request

from app.services.shop_link_pages import _foot, _head

esc = html.escape

LANGS = ("te", "hi", "en")

T: Dict[str, Dict[str, str]] = {
    "te": {
        "title": "ప్రింట్ కోసం ఫైల్ పంపండి",
        "sub": "PDF / ఫోటో / Word ఫైల్ పంపండి · షాప్ ప్రింట్ చేస్తుంది",
        "scan": "కెమెరా / Google Lens తో స్కాన్ చేశారా? (PhonePe తో కాదు) — ఈ పేజీ తెరుచుకుంటే సరిగ్గా వచ్చింది.",
        "pick": "ఒక ఫైల్ ఎంచుకోండి",
        "send_file": "పంపు",
        "limits": "ఒక్కసారికి ఒక్క ఫైల్ · 25 MB వరకు · ఒక ఆర్డర్‌లో 10 ఫైళ్ళు · Word / Excel అయితే కౌంటర్‌లో కట్టాలి",
        "rates": "ధరలు (ఒక్క పేజీకి)",
        "closed": "ఈ షాప్ ఇప్పుడు ఆర్డర్లు తీసుకోవడం లేదు.",
        "review": "ఎలా ప్రింట్ చేయాలి?",
        "pages_counted": "పేజీలు",
        "pages_ask": "ఈ ఫైల్‌లో ఎన్ని పేజీలు?",
        "range": "ఏ పేజీలు (ఖాళీ = అన్నీ, ఉదా. 1-3,5)",
        "copies": "కాపీలు",
        "colour": "రంగు",
        "sides": "వైపులు",
        "size": "పేపర్",
        "bw": "B&W (నలుపు)",
        "col": "కలర్",
        "one_side": "ఒక వైపు",
        "two_sides": "రెండు వైపులా",
        "add": "+ ఇంకో ఫైల్",
        "add_send": "కలుపు",
        "here_q": "మీరు ఇప్పుడు షాప్‌లో ఉన్నారా?",
        "here_yes": "అవును — ప్రింట్ అయ్యాక కౌంటర్‌లో కడతా",
        "here_no": "కాదు — ఇప్పుడే UPI లో కడతా (ప్రింట్ రెడీగా ఉంటుంది)",
        "name": "మీ పేరు",
        "phone": "ఫోన్ నంబర్ (10 అంకెలు)",
        "total": "మొత్తం",
        "total_none": "మొత్తం చూడటానికి 'మొత్తం చూడు' నొక్కండి",
        "requote": "మొత్తం చూడు",
        "send": "పంపు",
        "stop": "కాదు (ఫైళ్ళు తీసేయి)",  # owner 2026-12-20: no ఆపు
        "changed": "మొత్తం మారింది. కొత్త మొత్తం చూసి మళ్ళీ 'పంపు' నొక్కండి.",
        "need_here": "మీరు షాప్‌లో ఉన్నారా? అవును / కాదు ఎంచుకోండి.",
        "need_name": "మీ పేరు రాయండి.",
        "need_phone": "మీ ఫోన్ నంబర్ (10 అంకెలు) రాయండి — షాప్ మీకు కాల్ చేస్తుంది.",
        "need_total": "ముందు 'మొత్తం చూడు' నొక్కండి.",
        "stopped": "సరే, మీ ఫైళ్ళు తీసేశాం.",
        "again": "మళ్ళీ ఫైల్ పంపండి",
        "gone": "ఈ ఫైళ్ళు లేవు (1 గంట దాటింది లేదా తీసేశారు). మళ్ళీ పంపండి.",
        "phone_note": "ఫోన్ నంబర్ మీ మాట మీదే (OTP లేదు) — షాప్ అవసరమైతే కాల్ చేస్తుంది.",
        "money_note": "డబ్బు నేరుగా షాప్ UPI కే — ASKODOX పట్టుకోదు.",
        "token": "టోకెన్",
        "files": "ఫైళ్ళు",
        "pay_title": "ఇప్పుడు కట్టండి",
        "pay_exact": "ఈ మొత్తం సరిగ్గా కట్టండి (పైసలతో సహా) — అప్పుడే షాప్‌కి మీ డబ్బు ఏదో తెలుస్తుంది.",
        "payee": "ఎవరికి",
        "upi_id": "UPI ID (కాపీ చేసుకోండి)",
        "pay_btn": "UPI యాప్‌లో కట్టండి",
        "paid_btn": "కట్టాను",
        "said_paid": "మీరు 'కట్టాను' అన్నారు — షాప్ తన UPI లో చూసి ప్రింట్ చేస్తుంది.",
        "money_seen": "డబ్బు వచ్చినట్టు షాప్‌కి తెలిసింది ✓",
        "billed": "డబ్బు అందింది ✓",
        "counter": "ప్రింట్ అయ్యాక కౌంటర్‌లో కట్టండి",
        "wait_accept": "షాప్ తీసుకున్నాక ఇక్కడే కట్టే బటన్ వస్తుంది.",
        "keep_link": "ఈ పేజీ లింక్ దాచుకోండి — ప్రింట్ ఎక్కడుందో ఇక్కడే కనిపిస్తుంది.",
        "cancel": "ఆర్డర్ రద్దు చేయి",
        "call": "షాప్‌కి కాల్",
        "back": "← షాప్ పేజీకి",
        "big_button": "📄 ప్రింట్ కోసం ఫైల్ పంపండి",
        "big_small": "Send a file to print",
        "s_placed": "పంపాం", "s_accepted": "షాప్ తీసుకుంది", "s_preparing": "ప్రింట్ అవుతోంది", "s_ready": "రెడీ",
        "s_handed": "తీసుకున్నారు", "s_rejected": "షాప్ తీసుకోలేదు", "s_cancelled": "రద్దు చేశారు", "s_done": "పూర్తి",
        "copies_word": "కాపీలు",
        "pages_word": "పేజీలు",
        "all": "అన్నీ",
    },
    "hi": {
        "title": "प्रिंट के लिए फ़ाइल भेजें",
        "sub": "PDF / फ़ोटो / Word फ़ाइल भेजें · दुकान प्रिंट करेगी",
        "scan": "कैमरा / Google Lens से स्कैन किया? (PhonePe से नहीं) — यह पेज खुला तो सही है।",
        "pick": "एक फ़ाइल चुनें",
        "send_file": "भेजें",
        "limits": "एक बार में एक फ़ाइल · 25 MB तक · एक ऑर्डर में 10 फ़ाइलें · Word / Excel का पैसा काउंटर पर",
        "rates": "रेट (एक पेज का)",
        "closed": "यह दुकान अभी ऑर्डर नहीं ले रही है।",
        "review": "कैसे प्रिंट करें?",
        "pages_counted": "पेज",
        "pages_ask": "इस फ़ाइल में कितने पेज हैं?",
        "range": "कौन से पेज (खाली = सब, जैसे 1-3,5)",
        "copies": "कॉपी",
        "colour": "रंग",
        "sides": "साइड",
        "size": "पेपर",
        "bw": "B&W (काला)",
        "col": "कलर",
        "one_side": "एक तरफ़",
        "two_sides": "दोनों तरफ़",
        "add": "+ एक और फ़ाइल",
        "add_send": "जोड़ें",
        "here_q": "क्या आप अभी दुकान में हैं?",
        "here_yes": "हाँ — प्रिंट के बाद काउंटर पर पैसे देने हैं",
        "here_no": "नहीं — अभी UPI से पैसे देने हैं (प्रिंट तैयार रहेगा)",
        "name": "आपका नाम",
        "phone": "फ़ोन नंबर (10 अंक)",
        "total": "कुल",
        "total_none": "कुल देखने के लिए 'कुल देखें' दबाएँ",
        "requote": "कुल देखें",
        "send": "भेजें",
        "stop": "नहीं (फ़ाइलें हटाएँ)",
        "changed": "कुल बदल गया। नया कुल देखकर फिर 'भेजें' दबाएँ।",
        "need_here": "क्या आप दुकान में हैं? हाँ / नहीं चुनें।",
        "need_name": "अपना नाम लिखें।",
        "need_phone": "अपना फ़ोन नंबर (10 अंक) लिखें — दुकान कॉल कर सकती है।",
        "need_total": "पहले 'कुल देखें' दबाएँ।",
        "stopped": "ठीक है, आपकी फ़ाइलें हटा दीं।",
        "again": "फिर से फ़ाइल भेजें",
        "gone": "ये फ़ाइलें अब नहीं हैं (1 घंटा हो गया या हटा दी गईं)। फिर से भेजें।",
        "phone_note": "हम फ़ोन नंबर जाँचते नहीं (OTP नहीं) — ज़रूरत हो तो दुकान कॉल करेगी।",
        "money_note": "पैसा सीधे दुकान के UPI में — ASKODOX पैसा नहीं रखता।",
        "token": "टोकन",
        "files": "फ़ाइलें",
        "pay_title": "अभी पेमेंट करें",
        "pay_exact": "यही रकम ठीक-ठीक भेजें (पैसे सहित) — तभी दुकान को पता चलेगा कि पैसा आपका है।",
        "payee": "किसे",
        "upi_id": "UPI ID (कॉपी करें)",
        "pay_btn": "UPI ऐप में पेमेंट करें",
        "paid_btn": "पेमेंट कर दिया",
        "said_paid": "आपने 'पेमेंट कर दिया' कहा — दुकान अपना UPI देखकर प्रिंट करेगी।",
        "money_seen": "दुकान को पैसा आने का पता चल गया ✓",
        "billed": "पैसा मिल गया ✓",
        "counter": "प्रिंट के बाद काउंटर पर पेमेंट करें",
        "wait_accept": "दुकान ऑर्डर ले लेगी, तब पेमेंट का बटन यहीं आएगा।",
        "keep_link": "इस पेज का लिंक सँभालकर रखें — प्रिंट कहाँ तक हुआ, यहीं दिखेगा।",
        "cancel": "ऑर्डर रद्द करें",
        "call": "दुकान को कॉल",
        "back": "← दुकान के पेज पर",
        "big_button": "📄 प्रिंट के लिए फ़ाइल भेजें",
        "big_small": "Send a file to print",
        "s_placed": "भेज दिया", "s_accepted": "दुकान ने लिया", "s_preparing": "प्रिंट हो रहा है", "s_ready": "तैयार",
        "s_handed": "ले लिया", "s_rejected": "दुकान ने नहीं लिया", "s_cancelled": "रद्द", "s_done": "पूरा",
        "copies_word": "कॉपी",
        "pages_word": "पेज",
        "all": "सब",
    },
    "en": {
        "title": "Send a file to print",
        "sub": "Send a PDF / photo / Word file · the shop prints it",
        "scan": "Scanned with the camera / Google Lens? (not PhonePe) — this page opening means it worked.",
        "pick": "Choose one file",
        "send_file": "Send",
        "limits": "One file at a time · up to 25 MB · 10 files an order · Word / Excel are paid at the counter",
        "rates": "Rates (per page)",
        "closed": "This shop is not taking orders now.",
        "review": "How to print?",
        "pages_counted": "pages",
        "pages_ask": "How many pages in this file?",
        "range": "Which pages (blank = all, e.g. 1-3,5)",
        "copies": "Copies",
        "colour": "Colour",
        "sides": "Sides",
        "size": "Paper",
        "bw": "B&W",
        "col": "Colour",
        "one_side": "One side",
        "two_sides": "Both sides",
        "add": "+ Another file",
        "add_send": "Add",
        "here_q": "Are you in the shop now?",
        "here_yes": "Yes — I pay at the counter after printing",
        "here_no": "No — I pay by UPI now (the prints will be ready)",
        "name": "Your name",
        "phone": "Phone number (10 digits)",
        "total": "Total",
        "total_none": "Tap 'See total' to see the total",
        "requote": "See total",
        "send": "Send",
        "stop": "No (delete the files)",
        "changed": "The total changed. Check the new total and tap 'Send' again.",
        "need_here": "Are you in the shop? Choose yes / no.",
        "need_name": "Write your name.",
        "need_phone": "Write your phone number (10 digits) — the shop may call you.",
        "need_total": "Tap 'See total' first.",
        "stopped": "Stopped. Your files are deleted.",
        "again": "Send a file again",
        "gone": "These files are gone (over 1 hour, or deleted). Please send them again.",
        "phone_note": "The phone number is your own word (no OTP) — the shop calls if needed.",
        "money_note": "Money goes straight to the shop's UPI — ASKODOX never holds it.",
        "token": "Token",
        "files": "Files",
        "pay_title": "Pay now",
        "pay_exact": "Pay exactly this amount (with the paise) — that is how the shop knows the money is yours.",
        "payee": "To",
        "upi_id": "UPI ID (copy it)",
        "pay_btn": "Pay in a UPI app",
        "paid_btn": "I paid",
        "said_paid": "You said you paid — the shop checks its UPI and prints.",
        "money_seen": "The shop saw the money ✓",
        "billed": "Paid ✓",
        "counter": "Pay at the counter after printing",
        "wait_accept": "The pay button comes here once the shop takes the order.",
        "keep_link": "Keep this page's link — where your print is shows here.",
        "cancel": "Cancel the order",
        "call": "Call the shop",
        "back": "← Shop page",
        "big_button": "📄 Send a file to print",
        "big_small": "PDF / photo / Word",
        "s_placed": "Sent", "s_accepted": "Shop took it", "s_preparing": "Printing", "s_ready": "Ready",
        "s_handed": "Collected", "s_rejected": "Shop did not take it", "s_cancelled": "Cancelled", "s_done": "Done",
        "copies_word": "copies",
        "pages_word": "pages",
        "all": "all",
    },
}

# The data note (15.11): te / en from data_notices (one place); hi said here.
_NOTE_HI = ("फ़ाइल सिर्फ़ दुकान के प्रिंट के लिए। ASKODOX में: लेने के 2 घंटे में, या 24 घंटे में हटा देते हैं। AI नहीं पढ़ता, "
            "किसी को नहीं देते। दुकान अपने फ़ोन / कंप्यूटर में जो कॉपी रखे, वह दुकान की ज़िम्मेदारी।")

OTHER_ACCEPT = ".pdf,.jpg,.jpeg,.png,.webp,image/jpeg,image/png,image/webp,.doc,.docx,.xls,.xlsx,.ppt,.pptx,.odt,.ods,.odp,.txt"


def lang_of(request: Request) -> str:
    """``?lang=`` te / hi / en, else the first of them in the browser's Accept-Language, else Telugu."""
    asked = str(request.query_params.get("lang") or "").lower()[:2]
    if asked in LANGS:
        return asked
    header = str(request.headers.get("accept-language") or "").lower()
    found = [(header.find(code), code) for code in LANGS if header.find(code) >= 0]
    return min(found)[1] if found else "te"


def data_note(lang: str) -> str:
    if lang == "hi":
        return _NOTE_HI
    from app.services.data_notices import ITEMS

    item = next(i for i in ITEMS if i["id"] == "print_files")
    return item["short"]["te" if lang == "te" else "en"]


def money(paise: int) -> str:
    """₹96.37 (paise shown) / ₹96 (round)."""
    paise = int(paise or 0)
    return f"₹{paise // 100:,}" if paise % 100 == 0 else f"₹{paise / 100:,.2f}"


_CSS = (
    '<style>.fl{margin:10px 12px;border:1px solid #e5e7eb;border-radius:14px;padding:12px}'
    '.fl b{font-size:15px;word-break:break-all}.fl label{display:block;font-size:13px;color:#4b5563;margin-top:8px}'
    '.fl input,.fl select,.who select{font-size:16px;padding:8px;border:1.5px solid #d1d5db;border-radius:10px;'
    'width:100%;box-sizing:border-box;font-family:inherit;background:#fff}'
    '.g2{display:grid;grid-template-columns:1fr 1fr;gap:8px}.big{font-size:30px;font-weight:900;margin:4px 0}'
    '.tok{font-size:44px;font-weight:900;letter-spacing:.02em;margin:2px 0}'
    '.up{margin:12px;border:2px dashed #94a3b8;border-radius:16px;padding:16px;text-align:center}'
    '.up input[type=file]{font-size:16px;width:100%;margin:10px 0}'
    '.payid{font-size:17px;font-weight:800;width:100%;box-sizing:border-box;padding:10px;border:1.5px solid #d1d5db;'
    'border-radius:10px;font-family:inherit}.ok{color:#166534;font-weight:800}</style>'
)


def _head2(page: Dict[str, Any], title: str, lang: str, refresh: bool = False) -> str:
    head = _head(f"{page['name']} · {title}", page["color"]).replace('<html lang="te">', f'<html lang="{lang}">', 1)
    if refresh:
        head = head.replace("<title>", '<meta http-equiv="refresh" content="20"><title>', 1)
    return head.replace("</style>", "</style>" + _CSS, 1)


def _q(lang: str) -> str:
    return f"?lang={lang}"


def _err(text: str) -> str:
    return f'<div class="err">{esc(text)}</div>' if text else ""


def _honeypot() -> str:
    return ('<input name="website" tabindex="-1" autocomplete="off" style="position:absolute;left:-5000px" '
            'aria-hidden="true">')


def start_html(page: Dict[str, Any], info: Dict[str, Any], lang: str, error: str = "") -> str:
    """Step 1: the shop, the data note, the scan line and ONE file box."""
    t = T[lang]
    slug = esc(page["slug"])
    parts = [_head2(page, t["title"], lang),
             f'<div class="top"><h1>{esc(page["name"])}</h1><div class="k">{esc(t["title"])} · {esc(t["sub"])}</div></div>',
             f'<p class="note">{esc(t["scan"])}</p>', _err(error)]
    if not info.get("open", True):
        parts.append(f'<div class="closed">{esc(t["closed"])}</div>')
    else:
        parts.append(
            f'<form class="up" method="post" action="/s/{slug}/print{_q(lang)}" enctype="multipart/form-data">'
            f'<b>{esc(t["pick"])}</b><input type="file" name="file" accept="{OTHER_ACCEPT}" required>'
            f'{_honeypot()}<button class="btn app">{esc(t["send_file"])}</button>'
            f'<p class="note">{esc(t["limits"])}</p></form>')
    rates = info.get("rates") or []
    if rates:
        rows = "".join(f'<div class="row"><span>{esc(str(r.get("name_te") if lang == "te" else r.get("name")))}</span>'
                       f'<span>{money(int(r.get("price_paise") or 0))}</span></div>' for r in rates)
        parts.append(f'<div class="card"><b>{esc(t["rates"])}</b>{rows}</div>')
    parts.append(f'<div class="card"><p>🔒 {esc(data_note(lang))}</p><p>{esc(t["money_note"])}</p></div>')
    parts.append(_langs(f"/s/{slug}/print", lang))
    parts.append(f'<p class="foot"><a href="/s/{slug}">{esc(t["back"])}</a></p>')
    parts.append(_foot(page) + "</div></body></html>")
    return "".join(parts)


def _langs(path: str, lang: str) -> str:
    names = {"te": "తెలుగు", "hi": "हिंदी", "en": "English"}
    links = " · ".join(f'<a href="{esc(path)}?lang={code}">{names[code]}</a>' if code != lang else f"<b>{names[code]}</b>"
                       for code in LANGS)
    return f'<p class="foot">{links}</p>'


def _select(name: str, current: Any, choices: List[tuple]) -> str:
    opts = "".join(f'<option value="{esc(str(v), quote=True)}"{" selected" if str(v) == str(current) else ""}>{esc(label)}</option>'
                   for v, label in choices)
    return f'<select name="{esc(name, quote=True)}">{opts}</select>'


def review_html(page: Dict[str, Any], info: Dict[str, Any], draft: str, files: List[Dict[str, Any]],
                values: Dict[str, Any], quote: Optional[Dict[str, Any]], lang: str, error: str = "") -> str:
    """Step 2: per-file options, "in the shop?", name + phone, the server total, re-quote / send / stop."""
    t = T[lang]
    slug = esc(page["slug"])
    d = esc(draft, quote=True)
    planned = {f["token"]: f for f in (quote or {}).get("files") or []}
    colours = [(c, t["bw"] if c == "bw" else t["col"]) for c in info.get("colours") or ["bw"]]
    sides = [(s, t["one_side"] if int(s) == 1 else t["two_sides"]) for s in info.get("sides") or [1]]
    sizes = [(s, s) for s in info.get("sizes") or ["A4"]]
    parts = [_head2(page, t["review"], lang),
             f'<div class="top"><h1>{esc(t["review"])}</h1><div class="k">{esc(page["name"])}</div></div>', _err(error),
             f'<form method="post" action="/s/{slug}/print/{d}{_q(lang)}">']
    for f in files:
        fid = str(f["id"])
        e = esc(fid, quote=True)
        plan = planned.get(fid, {})

        def pick(key: str, default: Any) -> Any:
            return plan.get(key) or values.get(f"{key}_{fid}") or default

        if f["kind"] == "other":
            pages_box = (f'<label>{esc(t["pages_ask"])}<input type="number" name="pages_{e}" min="1" max="500" '
                         f'inputmode="numeric" value="{esc(str(values.get(f"pages_{fid}") or ""), quote=True)}" required></label>')
        else:
            pages_box = (f'<p class="note">{int(f["pages"])} {esc(t["pages_counted"])}</p>'
                         f'<label>{esc(t["range"])}<input name="range_{e}" maxlength="120" '
                         f'value="{esc(str(values.get(f"range_{fid}") or ""), quote=True)}"></label>')
        parts.append(
            f'<div class="fl"><b>📄 {esc(str(f["name"] or "file"))}</b>{pages_box}'
            f'<div class="g2"><label>{esc(t["copies"])}<input type="number" name="copies_{e}" min="1" max="50" '
            f'inputmode="numeric" value="{esc(str(values.get(f"copies_{fid}") or plan.get("copies") or 1), quote=True)}"></label>'
            f'<label>{esc(t["colour"])}{_select(f"colour_{fid}", pick("colour", colours[0][0]), colours)}</label>'
            f'<label>{esc(t["sides"])}{_select(f"sides_{fid}", pick("sides", sides[0][0]), sides)}</label>'
            f'<label>{esc(t["size"])}{_select(f"size_{fid}", pick("size", "A4" if ("A4", "A4") in sizes else sizes[0][0]), sizes)}</label>'
            '</div></div>')
    here = str(values.get("here") or "")
    v = {k: esc(str(values.get(k) or ""), quote=True) for k in ("name", "phone")}
    total = (f'<div class="row tot"><span>{esc(t["total"])}</span><span class="big">{money(quote["total_paise"])}</span></div>'
             f'<input type="hidden" name="seen_total" value="{int(quote["total_paise"])}">'
             if quote else f'<p class="note">{esc(t["total_none"])}</p>')
    parts.append(
        '<div class="who">'
        f'<h2 style="margin:6px 0 2px">{esc(t["here_q"])}</h2>'
        f'<label class="pick"><input type="radio" name="here" value="yes"{" checked" if here == "yes" else ""}> {esc(t["here_yes"])}</label>'
        f'<label class="pick"><input type="radio" name="here" value="no"{" checked" if here == "no" else ""}> {esc(t["here_no"])}</label>'
        f'<input name="name" maxlength="40" placeholder="{esc(t["name"], quote=True)}" value="{v["name"]}">'
        f'<input name="phone" type="tel" inputmode="numeric" maxlength="13" placeholder="{esc(t["phone"], quote=True)}" value="{v["phone"]}">'
        f'{_honeypot()}<p class="note">{esc(t["phone_note"])}</p></div>'
        f'<div class="card">{total}<p>{esc(t["money_note"])}</p></div>'
        '<div style="display:flex;gap:8px;padding:0 12px">'
        f'<button class="btn ghost" name="do" value="quote" formnovalidate>{esc(t["requote"])}</button>'
        f'<button class="btn app" name="do" value="send">{esc(t["send"])}</button></div>'
        f'<div style="padding:10px 12px"><button class="btn ghost" name="do" value="stop" formnovalidate>{esc(t["stop"])}</button></div>'
        '</form>')
    if len(files) < 10:
        parts.append(
            f'<form class="up" method="post" action="/s/{slug}/print/{d}/file{_q(lang)}" enctype="multipart/form-data">'
            f'<b>{esc(t["add"])}</b><input type="file" name="file" accept="{OTHER_ACCEPT}" required>{_honeypot()}'
            f'<button class="btn ghost">{esc(t["add_send"])}</button></form>')
    parts.append(f'<div class="card"><p>🔒 {esc(data_note(lang))}</p></div>')
    parts.append(_foot(page) + "</div></body></html>")
    return "".join(parts)


def message_html(page: Dict[str, Any], lang: str, text: str, status_ok: bool = True) -> str:
    t = T[lang]
    slug = esc(page["slug"])
    return "".join([_head2(page, t["title"], lang),
                    f'<div class="top"><h1>{esc(text)}</h1><div class="k">{esc(page["name"])}</div></div>',
                    f'<div style="padding:12px"><a class="btn app" href="/s/{slug}/print{_q(lang)}">{esc(t["again"])}</a></div>',
                    f'<p class="foot"><a href="/s/{slug}">{esc(t["back"])}</a></p>', _foot(page), "</div></body></html>"])


def shop_button(page: Dict[str, Any], lang: str = "te") -> str:
    """The big button on the shop link home page (print shops with rates + owner UPI, flag on)."""
    t = T[lang]
    return (f'<div style="padding:12px 12px 0"><a class="btn app" style="font-size:18px" '
            f'href="/s/{esc(page["slug"])}/print">{esc(t["big_button"])}'
            f'<br><small style="font-weight:600;opacity:.9">{esc(t["big_small"])}</small></a></div>')


def _file_line(f: Dict[str, Any], t: Dict[str, str]) -> str:
    what = [t["bw"] if f.get("colour") == "bw" else t["col"], t["two_sides"] if int(f.get("sides") or 1) == 2 else t["one_side"],
            str(f.get("size") or "A4"), f'{int(f.get("copies") or 1)} {t["copies_word"]}']
    rng = str(f.get("range") or "all")
    pages = f'{int(f.get("pages") or 0)} {t["pages_word"]}' + ("" if rng == "all" else f" ({rng})")
    return (f'<div class="row"><span>📄 {esc(str(f.get("name") or "file"))}<br><small class="note" style="margin:0">'
            f'{esc(pages)} · {esc(" · ".join(what))}</small></span></div>')


def order_html(page: Dict[str, Any], view: Dict[str, Any], token: str, lang: str = "te") -> str:
    """The order page of a PRINT order: token big, files, steps, the pay box (15.5) and "కట్టాను"."""
    t = T[lang]
    slug = esc(page["slug"])
    tok = esc(token, quote=True)
    pr = view["print"]
    stage = str(view.get("stage") or "placed")
    closed = stage in ("done", "rejected", "cancelled", "handed")
    flow = [st for st in view.get("flow") or [] if st != "done"]
    steps = []
    for i, st in enumerate(flow):
        reached = stage in flow and flow.index(stage) >= i
        mark = "✓" if reached else str(i + 1)
        steps.append(f'<div class="step"><b style="{"" if reached else "background:#cbd5e1"}">{mark}</b>'
                     f'<span>{esc(t.get("s_" + st, st))}</span></div>')
    words = view.get("stage_text") or {}
    said = words.get("te" if lang == "te" else "en", "")
    reason = f'<p class="note">{esc(str(view.get("reason") or ""))}</p>' if stage == "rejected" and view.get("reason") else ""
    files = "".join(_file_line(f, t) for f in pr.get("files") or [])
    total = (f'<div class="row tot"><span>{esc(t["total"])} · {int(pr.get("printed_pages") or 0)} {esc(t["pages_word"])}</span>'
             f'<span>{money(int(pr.get("total_paise") or 0))}</span></div>')
    pay = pr.get("pay") or None
    money_html = ""
    if pr.get("billed"):
        money_html = f'<p class="ok">{esc(t["billed"])}</p>'
    elif pr.get("paid_notice") or (pay and pay.get("status") in ("matched", "confirmed")):
        money_html = f'<p class="ok">{esc(t["money_seen"])}</p>'
    elif pr.get("pay_mode") != "first":
        money_html = f'<p><b>{esc(t["counter"])} · {money(int(pr.get("total_paise") or 0))}</b></p>'
    elif closed:
        money_html = ""
    elif pay and pay.get("status") == "pending":
        amount = int(pay.get("amount_paise") or 0)
        exact = f"₹{amount / 100:,.2f}"  # always with the paise: they make the money this order's
        paid = (f'<p class="ok">{esc(t["said_paid"])}</p>' if pr.get("customer_said_paid") else
                f'<form method="post" action="/s/{slug}/o/{tok}/paid{_q(lang)}" style="margin-top:8px">'
                f'<button class="btn ghost">{esc(t["paid_btn"])}</button></form>')
        money_html = (
            f'<h2 style="margin:4px 0">{esc(t["pay_title"])}</h2>'
            f'<div class="big">{exact}</div>'
            f'<p>{esc(t["pay_exact"])}</p>'
            f'<p>{esc(t["payee"])}: <b>{esc(str(pay.get("payee") or ""))}</b></p>'
            f'<label class="note" style="margin:0">{esc(t["upi_id"])}</label>'
            f'<input class="payid" readonly value="{esc(str(pay.get("upi_id") or ""), quote=True)}">'
            f'<a class="btn app" style="margin-top:10px" href="{esc(str(pay.get("upi_link") or ""), quote=True)}" '
            f'ping="/s/{slug}/c/pay">{esc(t["pay_btn"])} · {exact}</a>'
            f'{paid}<p class="note" style="margin:6px 0 0">{esc(t["money_note"])}</p>')
    elif stage == "placed":
        money_html = f'<p class="note" style="margin:0">{esc(t["wait_accept"])}</p>'
    cancel = (f'<form method="post" action="/s/{slug}/o/{tok}/cancel" style="padding:0 12px">'
              f'<button class="btn ghost">{esc(t["cancel"])}</button></form>' if view.get("can_cancel") else "")
    contact = (f'<div style="padding:10px 12px"><a class="btn ghost" href="tel:+91{esc(page["phone"])}" '
               f'ping="/s/{slug}/c/call">{esc(t["call"])}</a></div>' if page.get("phone") else "")
    return "".join([
        _head2(page, t["token"], lang, refresh=not closed),
        f'<div class="top"><h1>{esc(page["name"])}</h1><div class="k">{esc(t["title"])}</div></div>',
        f'<div class="card"><p style="margin:0">{esc(t["token"])}</p><div class="tok">{int(pr.get("token") or 0)}</div>'
        f'<div class="stage">{esc(t.get("s_" + stage, stage))}</div><p>{esc(said)}</p>{reason}{"".join(steps)}</div>',
        f'<div class="card">{money_html}</div>' if money_html else "",
        f'<div class="card"><b>{esc(t["files"])}</b>{files}{total}</div>',
        cancel, contact,
        f'<p class="note">{esc(t["keep_link"])}</p>',
        f'<div class="card"><p>🔒 {esc(data_note(lang))}</p></div>',
        f'<p class="foot"><a href="/s/{slug}">{esc(t["back"])}</a></p>',
        _foot(page), "</div></body></html>",
    ])
