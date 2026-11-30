"""ASKODOX సలహాలు (owner 2026-11-30): one tip a day for a business, chosen by HOW it works (its kit's ways of
working and kinds), and every tip comes WITH its setup -- the button opens the page where it is set up in one go.

* General know-how, plus ONE peer count when it is safe: "of N shops like yours, M use this" -- counts only, never a
  shop's name or numbers, and only when N >= ``MIN_PEERS`` and M >= ``MIN_USERS`` (same shop kind = same template).
* Same tip all day (by day + shop), a different one tomorrow; a tip is never invented per call (no AI).
* Add a tip = add one entry here; ``for_flows`` / ``for_subs`` decide who sees it (empty = everyone).
"""
from __future__ import annotations

import hashlib
from datetime import date
from typing import Any, Dict, Iterable, List, Optional

MIN_PEERS = 5
MIN_USERS = 3

# Tip -> the table whose rows show a shop USES it (one business_id column). Tips without a row have no peer count.
USAGE_TABLES = {"shop_link": "shop_links", "attendance": "pos_attendance", "online_booking": "pos_bookings",
                "job_ready": "pos_jobs", "renewals": "pos_term_members", "table_qr": "pos_tables"}

TIPS: List[Dict[str, Any]] = [
    {"id": "dues_date", "for_flows": (), "for_subs": (),
     "te": "బాకీ ఉన్నవాళ్ళకి ఒక pay date పెట్టి, ఆ రోజు ముందు గుర్తు పంపితే డబ్బులు త్వరగా వస్తాయి.",
     "en": "Give every pending customer a pay date and a reminder before it: money comes in sooner.",
     "button_te": "బాకీ గుర్తులు రెడీ చేయి", "button_en": "Set up reminders", "route": "/pos/{id}/dues"},
    {"id": "shop_link", "for_flows": (), "for_subs": (),
     "te": "మీ షాప్ link ని WhatsApp status లో పెడితే కస్టమర్లు మెనూ చూసి నేరుగా ఆర్డర్ చేస్తారు.",
     "en": "Put your shop link on your WhatsApp status: customers see the menu and order directly.",
     "button_te": "షాప్ link రెడీ చేయి", "button_en": "Make the shop link", "route": "/pos/{id}/link"},
    {"id": "staff_sound", "for_flows": (), "for_subs": (),
     "te": "కౌంటర్ స్టాఫ్ ఫోన్‌కీ పేమెంట్ సౌండ్ పెడితే, మీరు లేకపోయినా డబ్బులు వచ్చాయో వాళ్ళకి తెలుస్తుంది.",
     "en": "Turn on payment sound for counter staff: they know money came in even when you are away.",
     "button_te": "స్టాఫ్‌కి సౌండ్ పెట్టు", "button_en": "Add staff sound", "route": "/payment-voice?shop={id}"},
    {"id": "flash_offer", "for_flows": ("1", "2"), "for_subs": (),
     "te": "అమ్మకాలు తక్కువ ఉండే సమయంలో ఒక చిన్న flash offer దగ్గర ఉన్నవాళ్ళకి పంపితే రద్దీ పెరుగుతుంది.",
     "en": "Send a small flash offer to people nearby in your quiet hours to bring footfall.",
     "button_te": "offer రెడీ చేయి", "button_en": "Prepare an offer", "route": "/notices/new?shop={id}"},
    {"id": "table_qr", "for_flows": ("2",), "for_subs": (),
     "te": "టేబుల్ మీద QR పెడితే కస్టమర్లే ఆర్డర్ ఇస్తారు; వెయిటర్ పని, తప్పులు తగ్గుతాయి.",
     "en": "A QR on each table lets customers order themselves: less waiter work, fewer mistakes.",
     "button_te": "టేబుల్ QR రెడీ చేయి", "button_en": "Set up table QR", "route": "/desk/{id}/settings"},
    {"id": "online_booking", "for_flows": ("3",), "for_subs": (),
     "te": "ఖాళీ స్లాట్లు యాప్‌లో చూపిస్తే ఫోన్ కాల్స్ తగ్గుతాయి, బుకింగ్స్ మిస్ అవ్వవు.",
     "en": "Show free slots in the app: fewer phone calls, no missed bookings.",
     "button_te": "బుకింగ్స్ రెడీ చేయి", "button_en": "Set up bookings", "route": "/biz/{id}/bookings"},
    {"id": "job_ready", "for_flows": ("4",), "for_subs": (),
     "te": "జాబ్ కార్డ్ పెడితే పని రెడీ అయినప్పుడు కస్టమర్‌కి దానంతటదే మెసేజ్ వెళ్తుంది; 'ఎప్పుడు?' కాల్స్ తగ్గుతాయి.",
     "en": "Job cards tell the customer when the work is ready: fewer 'when?' calls.",
     "button_te": "జాబ్ కార్డులు రెడీ చేయి", "button_en": "Set up job cards", "route": "/biz/{id}/jobs"},
    {"id": "renewals", "for_flows": ("5",), "for_subs": (),
     "te": "నెల ముగిసే 5 రోజుల ముందే రిన్యూవల్ గుర్తు పంపితే సభ్యులు వదిలేయడం తగ్గుతుంది.",
     "en": "Send renewal reminders 5 days before the month ends: fewer members drop off.",
     "button_te": "రిన్యూవల్స్ చూడు", "button_en": "See renewals", "route": "/biz/{id}/members"},
    {"id": "yield_cost", "for_flows": (), "for_subs": ("chicken", "mutton", "fish", "prawns", "country_chicken"),
     "te": "కొన్నది, కట్ తర్వాత మిగిలింది ఒక్కసారి చెప్తే కేజీ అసలు ఖర్చు తెలుస్తుంది; రేటు పెరిగితే లాభం తగ్గడం వెంటనే కనిపిస్తుంది.",
     "en": "Tell what you bought and what was left after cutting once: you see the real cost of a kg and when profit drops.",
     "button_te": "కేజీ ఖర్చు రెడీ చేయి", "button_en": "Set up cost per kg", "route": "/pos/{id}/yield"},
    {"id": "bulk_price", "for_flows": ("1",), "for_subs": (),
     "te": "హోల్‌సేల్ రేటు పెరిగినప్పుడు అన్ని ఐటమ్స్ ధర ఒకేసారి మార్చొచ్చు, ఒక్కొక్కటి కాదు.",
     "en": "When wholesale rates rise, change all item prices at once, not one by one.",
     "button_te": "ధరలు ఒకేసారి మార్చు", "button_en": "Change prices at once", "route": "/pos/{id}/prices"},
    {"id": "attendance", "for_flows": (), "for_subs": (),
     "te": "స్టాఫ్ హాజరు యాప్‌లో పెడితే నెల జీతం లెక్క దానంతటదే వస్తుంది.",
     "en": "Staff attendance in the app gives the month's salary sum by itself.",
     "button_te": "హాజరు రెడీ చేయి", "button_en": "Set up attendance", "route": "/biz/{id}/staff/today"},
]


def _fits(tip: Dict[str, Any], flows: Iterable[str], subs: Iterable[str]) -> bool:
    flows, subs = set(flows or ()), set(subs or ())
    if tip["for_subs"] and not subs & set(tip["for_subs"]):
        return False
    if tip["for_flows"] and not flows & set(tip["for_flows"]):
        return False
    return True


def tip_for(business_id: str, flows: Iterable[str], subs: Iterable[str], day: date,
            skip: Iterable[str] = ()) -> Optional[Dict[str, Any]]:
    """Today's tip for this business (same all day), with its ready-setup route."""
    fitting = [t for t in TIPS if _fits(t, flows, subs) and t["id"] not in set(skip or ())]
    if not fitting:
        return None
    # Kind-specific tips first in the rotation, then everyone's.
    fitting.sort(key=lambda t: 0 if (t["for_flows"] or t["for_subs"]) else 1)
    pick = int(hashlib.sha256(f"{business_id}:{day.isoformat()}".encode()).hexdigest(), 16) % len(fitting)
    t = fitting[pick]
    return {"id": t["id"], "te": t["te"], "en": t["en"], "button_te": t["button_te"], "button_en": t["button_en"],
            "route": t["route"].replace("{id}", business_id)}


def peer_note(conn: Any, business_id: str, tip_id: str) -> Optional[Dict[str, Any]]:
    """Counts of shops of the same kind (template) that use this tip's tool -- never which shops. None when unsafe."""
    table = USAGE_TABLES.get(tip_id)
    if not table:
        return None
    try:
        row = conn.execute("SELECT template FROM pos_businesses WHERE id = ?", (business_id,)).fetchone()
        if row is None:
            return None
        template = row[0]
        peers = conn.execute("SELECT COUNT(*) FROM pos_businesses WHERE template = ? AND id != ?",
                             (template, business_id)).fetchone()[0]
        if peers < MIN_PEERS:
            return None
        users = conn.execute(f"SELECT COUNT(DISTINCT t.business_id) FROM {table} t JOIN pos_businesses b "
                             f"ON b.id = t.business_id WHERE b.template = ? AND b.id != ?",
                             (template, business_id)).fetchone()[0]
    except Exception:
        return None
    if users < MIN_USERS:
        return None
    return {"shops": int(peers), "using": int(users),
            "te": f"మీలాంటి {peers} షాపుల్లో {users} ఇది వాడుతున్నాయి.",
            "en": f"{users} of {peers} shops like yours use this."}
