"""ASKODOX సలహాలు (owner 2026-11-30): one tip a day for a business, chosen by HOW it works (its kit's ways of
working and kinds), and every tip comes WITH its setup -- the button opens the page where it is set up in one go.

* Owner 2026-12-01: NO counts of other shops ("of N shops like yours...") -- the tip follows how THIS person talks:
  a tip whose ``words`` appear in their own recent chats comes first; otherwise the day's rotation.
* Same tip all day (by day + shop), a different one tomorrow; a tip is never invented per call (no AI).
* Add a tip = add one entry here; ``for_flows`` / ``for_subs`` decide who sees it (empty = everyone).
* Owner 2026-12-17 ("Fix"): every tip takes three answers; owner 2026-12-20: they are అవును / సరిచెయ్యి / కాదు (no ఆపు
  word anywhere). API values (kept for older phones): ``yes`` (opens its setup; that tip is not shown again for the
  shop), ``no`` (that tip is not shown again; the next one comes), ``stop`` (no tips for ``STOP_DAYS``; the old long
  quiet, still accepted). ``choices`` keeps them per shop (``business_tip_choices``).
"""
from __future__ import annotations

import hashlib
import sqlite3
from contextlib import closing
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, Iterable, List, Optional, Set, Tuple

CHOICES = ("yes", "no", "stop")
STOP_DAYS = 30

TIPS: List[Dict[str, Any]] = [
    {"id": "dues_date", "words": ('baaki', 'బాకీ', 'dues', 'credit', 'అప్పు', 'appu', 'బకాయి', 'udhaar', 'उधार'), "for_flows": (), "for_subs": (),
     "te": "బాకీ ఉన్నవాళ్ళకి కట్టే తేదీ ఒకటి పెట్టి, ఆ రోజుకి ముందు గుర్తు పంపితే డబ్బులు త్వరగా వస్తాయి.",
     "en": "Give every customer who owes you a pay date and a reminder before it: money comes in sooner.",
     "button_te": "బాకీ గుర్తులు రెడీ చేయి", "button_en": "Set up reminders", "route": "/pos/{id}/dues"},
    {"id": "shop_link", "words": ('whatsapp', 'status', 'link', 'లింక్', 'customers', 'కస్టమర్లు', 'order', 'ఆర్డర్'), "for_flows": (), "for_subs": (),
     "te": "మీ షాప్ లింక్‌ని WhatsApp స్టేటస్‌లో పెడితే కస్టమర్లు మెనూ చూసి నేరుగా ఆర్డర్ చేస్తారు.",
     "en": "Put your shop link on your WhatsApp status: customers see the menu and order directly.",
     "button_te": "షాప్ లింక్ రెడీ చేయి", "button_en": "Make the shop link", "route": "/pos/{id}/link"},
    {"id": "staff_sound", "words": ('staff', 'స్టాఫ్', 'payment', 'పేమెంట్', 'sound', 'సౌండ్', 'counter', 'కౌంటర్'), "for_flows": (), "for_subs": (),
     "te": "కౌంటర్ స్టాఫ్ ఫోన్‌కీ పేమెంట్ సౌండ్ పెడితే, మీరు లేకపోయినా డబ్బులు వచ్చాయో వాళ్ళకి తెలుస్తుంది.",
     "en": "Turn on payment sound for counter staff: they know money came in even when you are away.",
     "button_te": "స్టాఫ్‌కి సౌండ్ పెట్టు", "button_en": "Add staff sound", "route": "/payment-voice?shop={id}"},
    {"id": "flash_offer", "words": ('offer', 'ఆఫర్', 'sales', 'అమ్మకాలు', 'quiet', 'తక్కువ', 'rush', 'రద్దీ', 'discount'), "for_flows": ("1", "2"), "for_subs": (),
     "te": "అమ్మకాలు తక్కువ ఉండే సమయంలో ఒక చిన్న ఫ్లాష్ ఆఫర్ దగ్గర ఉన్నవాళ్ళకి పంపితే రద్దీ పెరుగుతుంది.",
     "en": "Send a small flash offer to people nearby in your quiet hours to bring in more customers.",
     "button_te": "ఆఫర్ రెడీ చేయి", "button_en": "Prepare an offer", "route": "/notices/new?shop={id}"},
    {"id": "table_qr", "words": ('table', 'టేబుల్', 'waiter', 'వెయిటర్', 'qr'), "for_flows": ("2",), "for_subs": (),
     "te": "టేబుల్ మీద QR పెడితే కస్టమర్లే ఆర్డర్ ఇస్తారు; వెయిటర్ పని, తప్పులు తగ్గుతాయి.",
     "en": "A QR on each table lets customers order themselves: less work for waiters, fewer mistakes.",
     "button_te": "టేబుల్ QR రెడీ చేయి", "button_en": "Set up table QR", "route": "/desk/{id}/settings"},
    {"id": "online_booking", "words": ('booking', 'బుకింగ్', 'slot', 'calls', 'కాల్స్', 'appointment'), "for_flows": ("3",), "for_subs": (),
     "te": "ఖాళీ స్లాట్లు యాప్‌లో చూపిస్తే ఫోన్ కాల్స్ తగ్గుతాయి, బుకింగ్స్ మిస్ అవ్వవు.",
     "en": "Show free slots in the app: fewer phone calls, no missed bookings.",
     "button_te": "బుకింగ్స్ రెడీ చేయి", "button_en": "Set up bookings", "route": "/biz/{id}/bookings"},
    {"id": "job_ready", "words": ('repair', 'రిపేర్', 'job', 'ready', 'రెడీ', 'service', 'సర్వీస్'), "for_flows": ("4",), "for_subs": (),
     "te": "జాబ్ కార్డ్ పెడితే పని రెడీ అయినప్పుడు కస్టమర్‌కి దానంతటదే మెసేజ్ వెళ్తుంది; 'ఎప్పుడు?' కాల్స్ తగ్గుతాయి.",
     "en": "Job cards tell the customer when the work is ready: fewer 'when?' calls.",
     "button_te": "జాబ్ కార్డులు రెడీ చేయి", "button_en": "Set up job cards", "route": "/biz/{id}/jobs"},
    {"id": "renewals", "words": ('renewal', 'రిన్యూ', 'member', 'మెంబర్', 'gym', 'జిమ్', 'fee', 'ఫీజు'), "for_flows": ("5",), "for_subs": (),
     "te": "నెల ముగిసే 5 రోజుల ముందే రిన్యూవల్ గుర్తు పంపితే సభ్యులు వదిలేయడం తగ్గుతుంది.",
     "en": "Send renewal reminders 5 days before the month ends: fewer members drop off.",
     "button_te": "రిన్యూవల్స్ చూడు", "button_en": "See renewals", "route": "/biz/{id}/members"},
    {"id": "yield_cost", "words": ('kg', 'కేజీ', 'cost', 'ఖర్చు', 'rate', 'రేటు', 'profit', 'లాభం', 'cutting', 'కట్'), "for_flows": (), "for_subs": ("chicken", "mutton", "fish", "prawns", "country_chicken"),
     "te": "కొన్నది, కట్ తర్వాత మిగిలింది ఒక్కసారి చెప్తే కేజీ అసలు ఖర్చు తెలుస్తుంది; రేటు పెరిగితే లాభం తగ్గడం వెంటనే కనిపిస్తుంది.",
     "en": "Tell us once what you bought and what was left after cutting: you see the real cost of a kg and when profit drops.",
     "button_te": "కేజీ ఖర్చు రెడీ చేయి", "button_en": "Set up cost per kg", "route": "/pos/{id}/yield"},
    {"id": "bulk_price", "words": ('price', 'ధర', 'dhara', 'wholesale', 'హోల్\u200cసేల్', 'rate', 'రేటు'), "for_flows": ("1",), "for_subs": (),
     "te": "హోల్‌సేల్ రేటు పెరిగినప్పుడు అన్ని ఐటమ్స్ ధర ఒకేసారి మార్చొచ్చు, ఒక్కొక్కటి కాదు.",
     "en": "When wholesale rates rise, change all item prices at once, not one by one.",
     "button_te": "ధరలు ఒకేసారి మార్చు", "button_en": "Change prices at once", "route": "/pos/{id}/prices"},
    {"id": "attendance", "words": ('attendance', 'హాజరు', 'salary', 'జీతం', 'jeetham', 'staff', 'స్టాఫ్'), "for_flows": (), "for_subs": (),
     "te": "స్టాఫ్ హాజరు యాప్‌లో పెడితే నెల జీతం లెక్క దానంతటదే వస్తుంది.",
     "en": "Staff attendance in the app works out the month's salary total by itself.",
     "button_te": "హాజరు రెడీ చేయి", "button_en": "Set up attendance", "route": "/biz/{id}/staff/today"},
]


def _fits(tip: Dict[str, Any], flows: Iterable[str], subs: Iterable[str]) -> bool:
    flows, subs = set(flows or ()), set(subs or ())
    if tip["for_subs"] and not subs & set(tip["for_subs"]):
        return False
    if tip["for_flows"] and not flows & set(tip["for_flows"]):
        return False
    return True


def _heard(tip: Dict[str, Any], said: str) -> int:
    """How many of the tip's words the person used in their own recent chats."""
    return sum(1 for w in tip.get("words") or () if w.lower() in said)


def tip_for(business_id: str, flows: Iterable[str], subs: Iterable[str], day: date,
            skip: Iterable[str] = (), said: Iterable[str] = ()) -> Optional[Dict[str, Any]]:
    """Today's tip for this business (same all day), with its ready-setup route. ``said`` = the person's own recent
    chat lines: the tip that matches what they talk about comes first; no match = the day's rotation."""
    fitting = [t for t in TIPS if _fits(t, flows, subs) and t["id"] not in set(skip or ())]
    if not fitting:
        return None
    talk = " ".join(said or ()).lower()
    best = max(fitting, key=lambda t: _heard(t, talk)) if talk else None
    if best is not None and _heard(best, talk) > 0:
        t = best
    else:
        # Kind-specific tips first in the rotation, then everyone's.
        fitting.sort(key=lambda t: 0 if (t["for_flows"] or t["for_subs"]) else 1)
        pick = int(hashlib.sha256(f"{business_id}:{day.isoformat()}".encode()).hexdigest(), 16) % len(fitting)
        t = fitting[pick]
    return {"id": t["id"], "te": t["te"], "en": t["en"], "button_te": t["button_te"], "button_en": t["button_en"],
            "route": t["route"].replace("{id}", business_id)}


# ------------------------------------------------------------- the person's answers --
def _connect(db_path: str) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path, timeout=10)
    conn.execute("CREATE TABLE IF NOT EXISTS business_tip_choices (business_id TEXT NOT NULL, tip_id TEXT NOT NULL,"
                 " choice TEXT NOT NULL, user_id TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (business_id, tip_id))")
    return conn


def record(db_path: str, business_id: str, user: str, tip_id: str, choice: str,
           now: Optional[datetime] = None) -> None:
    """Keep the shop's answer to a tip (the last answer per tip wins). Unknown tip / choice = ValueError."""
    if choice not in CHOICES:
        raise ValueError("choice")
    if choice != "stop" and tip_id not in {t["id"] for t in TIPS}:
        raise ValueError("tip")
    at = (now or datetime.now(timezone.utc)).isoformat()
    key = "*stop*" if choice == "stop" else tip_id
    with closing(_connect(db_path)) as conn, conn:
        conn.execute("INSERT OR REPLACE INTO business_tip_choices (business_id, tip_id, choice, user_id, at)"
                     " VALUES (?, ?, ?, ?, ?)", (business_id, key, choice, user, at))


def choices(db_path: str, business_id: str, now: Optional[datetime] = None) -> Tuple[Set[str], bool]:
    """(tips this shop already answered yes / no to, whether tips are stopped right now)."""
    now = now or datetime.now(timezone.utc)
    with closing(_connect(db_path)) as conn:
        rows = conn.execute("SELECT tip_id, choice, at FROM business_tip_choices WHERE business_id = ?",
                            (business_id,)).fetchall()
    done: Set[str] = set()
    stopped = False
    for tip_id, choice, at in rows:
        if choice == "stop":
            try:
                stopped = datetime.fromisoformat(at) > now - timedelta(days=STOP_DAYS)
            except ValueError:
                stopped = False
        else:
            done.add(tip_id)
    return done, stopped
