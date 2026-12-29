"""ASKODOX Mentor (owner 2026-12-07, after the Founder OS plugin): a mentor for EVERY person, inside ASKODOX --
someone starting a business, a shop owner, a job seeker, a job giver, anyone planning their own money.

How it works (one engine, topics are DATA -- add a topic = add one entry to ``TOPICS``, never per-category code):

* SEE: the person's real facts are read first -- the shop's own week (bills this week vs last week, the agents
  meeting lines: baaki, stock, orders, staff), what they told ASKODOX about themselves (``memory_facts``), and the page
  they were on when they asked (the eye bar sends it).
* ADVISE: ONE short model call writes at most four lines + at most five steps in the person's language, and picks ONE
  ready setup from the topic's own list (never a route the model invents). No model = the topic's fixed lines, so the
  page still works.
* DO: every answer ends with the setup and three answers only -- అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు).
  అవును (API "yes") opens the page where it is ready; సరిచెయ్యి (API "no") shows the other ways; కాదు (old API value
  "stop") closes it. Nothing is sent, paid or changed here.
* MAINTAIN: every answer and the person's choice is kept (``mentor_notes``); a week after a yes, the mentor asks how
  it went, beside the shop's numbers of that week.

Owner rules kept: caution, never blame ("ఇలా చేస్తే బాగుంటుంది", never "you are wrong"); never name or count other
shops; never promise profit; the Me / job side is free, a shop's advice takes one AI Credits ``chat`` use (given back
when no model answered).
"""
from __future__ import annotations

import json
import re
import sqlite3
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional

IST = timezone(timedelta(hours=5, minutes=30))
MAX_LINES = 4
MAX_STEPS = 5
FOLLOW_UP_DAYS = 7
KEEP_NOTES = 60  # per person; older notes are removed
SIDES = ("start", "business", "job", "me")
CHOICES = ("yes", "no", "stop")


class MentorError(Exception):
    def __init__(self, status: int, code: str, message: str = "") -> None:
        super().__init__(message or code)
        self.status, self.code, self.message = status, code, message or code


def _s(te: str, en: str, *, route: str = "", ask: str = "") -> Dict[str, str]:
    """One ready setup: a page (``route``, ``{id}`` = the shop) or words handed to the Home chat (``ask``)."""
    out = {"te": te, "en": en}
    if route:
        out["route"] = route
    if ask:
        out["ask"] = ask
    return out


# id, side, labels, the question a tap asks, the fixed lines when no model answers, ready setups (first = usual).
TOPICS: List[Dict[str, Any]] = [
    # -- starting a business (anyone; a shop owner can open a second one too)
    {"id": "start_idea", "side": "start", "te": "కొత్త బిజినెస్ ఐడియా", "en": "New business idea",
     "q_te": "నేను కొత్త బిజినెస్ పెట్టాలనుకుంటున్నా. ఏది బాగుంటుంది, ఎంత పెట్టుబడి కావాలి?",
     "q_en": "I want to start a new business. What would work and how much money do I need?",
     "lines_te": ["మీకు తెలిసిన పని, మీ ఊరిలో రోజూ అవసరమయ్యే వస్తువు -- ఈ రెండూ కలిసే బిజినెస్ ముందు చూడండి.",
                  "పెట్టుబడి మొత్తం ఒకేసారి పెట్టకుండా, ముందు చిన్నగా ఒక నెల ప్రయత్నించండి.",
                  "ఐడియా టెస్ట్ చేస్తే దగ్గర ఉన్న షాపులు, కొనేవాళ్ళ డిమాండ్, లాభం లెక్క తెలుస్తాయి."],
     "lines_en": ["Look first at work you know that meets a daily need in your town.",
                  "Do not put all the money in at once: try small for one month first.",
                  "An idea check shows nearby shops, buyer demand and the profit sum."],
     "setups": [_s("ఐడియా టెస్ట్ చేయి", "Test my idea", ask="నా బిజినెస్ ఐడియా టెస్ట్ చేయి"),
                _s("షాప్ సెటప్ చేయి", "Set up my shop", route="/me/auto-setup")]},
    {"id": "licences", "side": "start", "te": "లైసెన్సులు (GST, Udyam, FSSAI)", "en": "Licences (GST, Udyam, FSSAI)",
     "q_te": "బిజినెస్‌కి ఏ లైసెన్సులు, రిజిస్ట్రేషన్లు కావాలి?",
     "q_en": "Which licences and registrations does my business need?",
     "lines_te": ["Udyam రిజిస్ట్రేషన్ ఉచితం, చిన్న బిజినెస్‌కి ముందు అదే చేసుకోండి.",
                  "ఆహారం అమ్మితే FSSAI కావాలి; అమ్మకాలు GST పరిమితి దాటితే GST తీసుకోవాలి.",
                  "మీ బిజినెస్ రకాన్ని బట్టి ఏవి కావాలో ఒకసారి సరిచూసుకోండి; నియమాలు రాష్ట్రాన్ని బట్టి మారతాయి."],
     "lines_en": ["Udyam registration is free: do it first for a small business.",
                  "Selling food needs FSSAI; GST is needed once sales cross the GST limit.",
                  "Check which ones your kind of business needs; rules differ by State."],
     "setups": [_s("నా బిజినెస్‌కి ఏవి కావాలో చెప్పు", "Tell me which ones I need",
                   ask="నా బిజినెస్‌కి కావాల్సిన లైసెన్సులు, రిజిస్ట్రేషన్లు చెప్పు"),
                _s("షాప్ సెటప్ చేయి", "Set up my shop", route="/me/auto-setup")]},
    {"id": "first_customers", "side": "start", "te": "మొదటి కస్టమర్లు", "en": "First customers",
     "q_te": "నా బిజినెస్‌కి మొదటి కస్టమర్లు ఎలా వస్తారు?", "q_en": "How do I get my first customers?",
     "lines_te": ["మొదట మీకు తెలిసిన 20 మందికి మీ షాప్ లింక్ పంపండి.",
                  "WhatsApp స్టేటస్‌లో రోజూ ఒక ఫోటో / ఆఫర్ పెట్టండి.",
                  "మొదటి కస్టమర్ల మాట విని, వాళ్ళు అడిగింది ముందు పెట్టండి."],
     "lines_en": ["Send your shop link to 20 people you know first.",
                  "Put one photo or offer on your WhatsApp status every day.",
                  "Listen to your first customers and add what they ask for first."],
     "setups": [_s("షాప్ లింక్ రెడీ చేయి", "Make the shop link", route="/pos/{id}/link"),
                _s("దగ్గర వాళ్ళకి ఆఫర్ పంపు", "Send an offer nearby", route="/notices/new?shop={id}"),
                _s("షాప్ సెటప్ చేయి", "Set up my shop", route="/me/auto-setup")]},
    # -- a running shop (needs a shop; the shop's own numbers are read)
    {"id": "weekly_review", "side": "business", "te": "ఈ వారం review", "en": "This week's review",
     "q_te": "ఈ వారం నా షాప్ ఎలా ఉంది? ఏం చేస్తే బాగుంటుంది?", "q_en": "How did my shop do this week? What should I do next?",
     "lines_te": ["ఈ వారం అమ్మకాలు, బాకీలు, తక్కువైన స్టాక్ ఒకసారి చూడండి.",
                  "బాకీ ఉన్నవాళ్ళకి గుర్తు పంపితే డబ్బులు త్వరగా వస్తాయి.",
                  "రాని పాత కస్టమర్లకి ఒక చిన్న ఆఫర్ పంపండి."],
     "lines_en": ["Look at this week's sales, pending dues and low stock once.",
                  "A reminder to people who owe brings money sooner.",
                  "Send a small offer to regulars who stopped coming."],
     "setups": [_s("బాకీ గుర్తులు రెడీ చేయి", "Set up dues reminders", route="/pos/{id}/dues"),
                _s("ఈ రోజు మీటింగ్ చూడు", "Open today's meeting", route="/pos/{id}/meeting"),
                _s("రాని కస్టమర్లు చూడు", "See regulars who stopped", route="/pos/{id}/automations")]},
    {"id": "more_sales", "side": "business", "te": "అమ్మకాలు పెంచడం", "en": "More sales",
     "q_te": "నా షాప్ అమ్మకాలు ఎలా పెంచాలి?", "q_en": "How can my shop sell more?",
     "lines_te": ["అమ్మకాలు తక్కువ ఉండే సమయంలో దగ్గర వాళ్ళకి చిన్న ఫ్లాష్ ఆఫర్ పంపండి.",
                  "మీ షాప్ లింక్ WhatsApp స్టేటస్‌లో పెడితే కస్టమర్లు నేరుగా ఆర్డర్ చేస్తారు.",
                  "ఎక్కువ అమ్ముడయ్యే వస్తువు ఎప్పుడూ స్టాక్‌లో ఉండేలా చూడండి."],
     "lines_en": ["Send a small flash offer nearby in your quiet hours.",
                  "Your shop link on WhatsApp status lets customers order directly.",
                  "Keep your best seller always in stock."],
     "setups": [_s("ఆఫర్ రెడీ చేయి", "Prepare an offer", route="/notices/new?shop={id}"),
                _s("షాప్ లింక్ రెడీ చేయి", "Make the shop link", route="/pos/{id}/link"),
                _s("ఈ రోజు మీటింగ్ చూడు", "Open today's meeting", route="/pos/{id}/meeting")]},
    {"id": "pricing", "side": "business", "te": "ధర ఎంత పెట్టాలి", "en": "Setting prices",
     "q_te": "నా వస్తువులకి ధర ఎంత పెట్టాలి?", "q_en": "What price should I set for my items?",
     "lines_te": ["కొన్న ధర + రవాణా + మీ ఖర్చు కలిపి అసలు ఖర్చు ముందు లెక్కపెట్టండి.",
                  "దగ్గర షాపుల ధర కంటే చాలా తక్కువ పెడితే లాభం పోతుంది; సేవతో గెలవండి.",
                  "హోల్‌సేల్ రేటు పెరిగినప్పుడు అన్ని ధరలు ఒకేసారి మార్చండి."],
     "lines_en": ["Add buying price, transport and your costs to get the real cost first.",
                  "Pricing far below nearby shops kills profit: win with service.",
                  "When wholesale rates rise, change all prices at once."],
     "setups": [_s("ధరలు ఒకేసారి మార్చు", "Change prices at once", route="/pos/{id}/prices"),
                _s("కేజీ ఖర్చు లెక్క", "Cost of a kg", route="/pos/{id}/yield")]},
    {"id": "dues", "side": "business", "te": "బాకీలు వసూలు", "en": "Collecting dues",
     "q_te": "బాకీలు త్వరగా ఎలా వసూలు చేయాలి?", "q_en": "How do I collect pending dues faster?",
     "lines_te": ["ప్రతి బాకీకి కట్టే తేదీ ఒకటి పెట్టండి.",
                  "ఆ తేదీకి ముందు మర్యాదగా గుర్తు పంపండి, UPI లింక్‌తో.",
                  "కొత్తవాళ్ళకి పెద్ద బాకీ ఇవ్వకండి; చిన్నగా మొదలుపెట్టండి."],
     "lines_en": ["Give every due a pay date.", "Send a polite reminder before it, with a UPI link.",
                  "Do not give big credit to new people: start small."],
     "setups": [_s("బాకీ గుర్తులు రెడీ చేయి", "Set up dues reminders", route="/pos/{id}/dues")]},
    {"id": "staff", "side": "business", "te": "స్టాఫ్ నిర్వహణ", "en": "Managing staff",
     "q_te": "నా స్టాఫ్‌ని ఎలా నడిపించాలి? హాజరు, జీతం ఎలా చూసుకోవాలి?",
     "q_en": "How do I manage my staff, attendance and salary?",
     "lines_te": ["హాజరు యాప్‌లో పెడితే నెల జీతం లెక్క దానంతటదే వస్తుంది.",
                  "ప్రతి ఒక్కరికి రోజు పని స్పష్టంగా చెప్పండి.",
                  "బాగా చేసినవాళ్ళని అందరి ముందు మెచ్చుకోండి."],
     "lines_en": ["Attendance in the app gives the month's salary by itself.",
                  "Give each person a clear job for the day.", "Praise good work in front of everyone."],
     "setups": [_s("హాజరు రెడీ చేయి", "Set up attendance", route="/biz/{id}/staff/today"),
                _s("స్టాఫ్ పని చూడు", "See the team", route="/pos/{id}/team")]},
    # -- jobs (job seekers and job givers)
    {"id": "job_find", "side": "job", "te": "పని / ఉద్యోగం వెతకడం", "en": "Finding work",
     "q_te": "నాకు పని / ఉద్యోగం ఎలా దొరుకుతుంది?", "q_en": "How do I find work or a job?",
     "lines_te": ["మీకు వచ్చిన పనులు ఒక లిస్ట్ రాసుకోండి; అదే మీ బలం.",
                  "ASKODOX లో వర్కర్ కార్డ్ పెడితే దగ్గర ఉన్న బిజినెస్‌లు మిమ్మల్ని చూస్తాయి.",
                  "ముందే డబ్బు అడిగే 'ఉద్యోగ' ఆఫర్లు నమ్మకండి."],
     "lines_en": ["Write down the work you can do: that is your strength.",
                  "A worker card on ASKODOX lets nearby businesses find you.",
                  "Never trust 'job' offers that ask for money first."],
     "setups": [_s("నా worker card", "My worker card", route="/me/work"),
                _s("నా రెజ్యూమ్ తయారు చేయి", "Make my resume", ask="నా రెజ్యూమ్ PDF గా తయారు చేయి")]},
    {"id": "resume", "side": "job", "te": "రెజ్యూమ్", "en": "Resume",
     "q_te": "నా రెజ్యూమ్ ఎలా ఉండాలి?", "q_en": "What should my resume look like?",
     "lines_te": ["ఒక్క పేజీ చాలు: పేరు, ఫోన్, చేసిన పని, నేర్చుకున్నవి.",
                  "చేసిన పనిని అంకెలతో చెప్పండి (ఉదా: రోజుకి 50 బిల్లులు).",
                  "ప్రతి ఉద్యోగానికి దానికి తగ్గట్టు కొంచెం మార్చండి."],
     "lines_en": ["One page is enough: name, phone, work done, skills.",
                  "Say what you did with numbers (e.g. 50 bills a day).", "Change it a little for each job."],
     "setups": [_s("నా రెజ్యూమ్ తయారు చేయి", "Make my resume", ask="నా రెజ్యూమ్ PDF గా తయారు చేయి")]},
    {"id": "interview", "side": "job", "te": "ఇంటర్వ్యూ ప్రాక్టీస్", "en": "Interview practice",
     "q_te": "ఇంటర్వ్యూకి ఎలా సిద్ధం కావాలి?", "q_en": "How do I get ready for an interview?",
     "lines_te": ["ఆ కంపెనీ / షాప్ ఏం చేస్తుందో ముందే తెలుసుకోండి.",
                  "'మీ గురించి చెప్పండి' కి ఒక నిమిషం జవాబు ప్రాక్టీస్ చేయండి.",
                  "జీతం అడిగితే మీకు కావాల్సింది స్పష్టంగా, మర్యాదగా చెప్పండి."],
     "lines_en": ["Learn what the company or shop does first.", "Practise a one-minute 'tell me about yourself'.",
                  "If asked about salary, say what you need clearly and politely."],
     "setups": [_s("ఇంటర్వ్యూ ప్రాక్టీస్ చేద్దాం", "Practise with me", ask="నాతో ఇంటర్వ్యూ ప్రాక్టీస్ చేయి")]},
    {"id": "hire", "side": "job", "te": "సరైన వర్కర్‌ని ఎంచుకోవడం", "en": "Hiring the right worker",
     "q_te": "నా పనికి సరైన వర్కర్‌ని ఎలా ఎంచుకోవాలి, ఎంత జీతం ఇవ్వాలి?",
     "q_en": "How do I pick the right worker and what should I pay?",
     "lines_te": ["ముందు ఒక రోజు ట్రయల్ పని ఇచ్చి చూడండి.",
                  "జీతం, పని గంటలు, సెలవులు మొదటి రోజే స్పష్టంగా చెప్పండి.",
                  "చేరిన తర్వాత హాజరు యాప్‌లో పెట్టండి; లెక్కలు గొడవ కావు."],
     "lines_en": ["Give a one-day trial first.", "Say salary, hours and leave clearly on day one.",
                  "Put attendance in the app after joining: no fights over the sums."],
     "setups": [_s("దగ్గర వర్కర్స్ చూడు", "See workers nearby", route="/hire"),
                _s("హాజరు రెడీ చేయి", "Set up attendance", route="/biz/{id}/staff/today")]},
    # -- the person's own money (free)
    {"id": "money_plan", "side": "me", "te": "నెల ఖర్చు, పొదుపు", "en": "Monthly spending and saving",
     "q_te": "నా నెల ఖర్చు ఎలా తగ్గించాలి, ఎలా పొదుపు చేయాలి?", "q_en": "How do I cut my monthly spending and save?",
     "lines_te": ["జీతం / ఆదాయం రాగానే ముందు కొంచెం పక్కన పెట్టండి, తర్వాత ఖర్చు చేయండి.",
                  "ఒక నెల ఖర్చులు రాసుకుంటే ఎక్కడ ఎక్కువ పోతుందో తెలుస్తుంది.",
                  "ఎక్కువ లాభం గ్యారంటీ అనే స్కీముల్ని నమ్మకండి."],
     "lines_en": ["Put a little aside as soon as money comes in, then spend.",
                  "Write one month's spending: you will see where most of it goes.",
                  "Never trust schemes that guarantee high returns."],
     "setups": [_s("నా డబ్బు చూడు", "See my money", route="/money"),
                _s("నెల బడ్జెట్ చేద్దాం", "Make a month budget", ask="నా నెల బడ్జెట్ తయారు చేయి")]},
]
_BY_ID = {t["id"]: t for t in TOPICS}

_PROMPT = """You are ASKODOX Mentor: a kind, practical mentor for a person in India (small shop owners, people
starting a business, job seekers, families). Answer in %(language)s (the person's language and script), plain words a
person with little schooling understands.

Return ONLY one JSON object:
{"lines": ["at most 4 short lines: the advice itself, most useful first, using THEIR facts below"],
 "steps": ["at most 5 short steps they can do this week, or [] when not needed"],
 "setup": "the id of ONE ready setup from SETUPS that fits best, or \\"\\"",
 "ask_back": "ONE short question when an important fact is missing, else \\"\\""}

Rules:
- Use the person's real facts first; never invent numbers. When you use a figure, it must come from the facts.
- Caution, never blame: say "ఇలా చేస్తే బాగుంటుంది" style, never "you are wrong".
- Never name or count other shops or people. Never word a figure as a shop's experience ("a shop told us", "other
  shops get"); a starting figure is only an estimate ("అంచనా"). Never promise profit, income or a job.
- Money / legal / health: general guidance only; say to confirm with an expert for big decisions.
- No phone numbers, no links.
- Never write the word "ఆపు"; the answers are అవును / సరిచెయ్యి / కాదు (కాదు already means stop).

TOPIC: %(topic)s
QUESTION: %(question)s
PAGE THEY WERE ON: %(page)s
FACTS:
%(facts)s
EARLIER ADVICE AND WHAT THEY CHOSE:
%(history)s
SETUPS:
%(setups)s
"""

_LINK = re.compile(r"https?://\S+|www\.\S+", re.IGNORECASE)
_PHONE = re.compile(r"(?<!\d)(?:\+?91[\s-]?)?\d[\d\s-]{8,13}\d(?!\d)")


def _clean(value: Any, limit: int = 220) -> str:
    text = re.sub(r"\s+", " ", str(value or "")).strip()
    text = _LINK.sub("", text)
    text = _PHONE.sub("", text)
    return text.strip()[:limit]


def _json(raw: Any) -> Optional[Dict[str, Any]]:
    text = str(raw or "").strip()
    match = re.search(r"\{.*\}", text, re.DOTALL)
    if not match:
        return None
    try:
        data = json.loads(match.group(0))
    except (TypeError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def _rupees(paise: int) -> str:
    return f"₹{int(paise) // 100:,}"


def _te(language: str) -> bool:
    return (language or "").lower().startswith("te")


def topic(topic_id: str) -> Optional[Dict[str, Any]]:
    return _BY_ID.get(topic_id or "")


def setups_for(topic_row: Dict[str, Any], shop: str) -> List[Dict[str, str]]:
    """The topic's setups this person can open: a ``{id}`` page only with a shop chosen."""
    out: List[Dict[str, str]] = []
    for index, item in enumerate(topic_row.get("setups") or ()):
        route = item.get("route", "")
        if "{id}" in route:
            if not shop:
                continue
            route = route.replace("{id}", shop)
        row = {"id": f"{topic_row['id']}.{index}", "te": item["te"], "en": item["en"]}
        if route:
            row["route"] = route
        if item.get("ask"):
            row["ask"] = item["ask"]
        out.append(row)
    return out


def guess_topic(text: str, shop: str) -> str:
    """Words without a tapped topic: the closest topic by simple words (no model); a shop = weekly review default."""
    said = (text or "").lower()
    words = (
        ("licences", ("license", "licence", "gst", "udyam", "fssai", "లైసెన్స", "రిజిస్ట్రేషన్", "లైసెన్సు")),
        ("start_idea", ("start", "idea", "ఐడియా", "పెట్టాల", "మొదలు", "కొత్త బిజినెస్", "కొత్త షాప్")),
        ("first_customers", ("first customer", "మొదటి కస్టమర్", "customers raavali", "కస్టమర్లు రావాల")),
        ("more_sales", ("sales", "అమ్మకాలు", "sell more", "ఎక్కువ అమ్మ")),
        ("pricing", ("price", "ధర", "rate", "రేటు")),
        ("dues", ("baaki", "బాకీ", "dues", "credit", "అప్పు")),
        ("staff", ("staff", "స్టాఫ్", "attendance", "హాజరు", "జీతం", "salary")),
        ("resume", ("resume", "cv", "రెజ్యూమ్", "బయోడేటా", "biodata")),
        ("interview", ("interview", "ఇంటర్వ్యూ")),
        ("hire", ("hire", "worker", "పని వాళ్ళ", "వర్కర్")),
        ("job_find", ("job", "ఉద్యోగం", "పని కావాలి", "naukri", "नौकरी")),
        ("money_plan", ("save", "saving", "పొదుపు", "budget", "బడ్జెట్", "ఖర్చు తగ్గ")),
    )
    for topic_id, keys in words:
        if any(k in said for k in keys):
            if _BY_ID[topic_id]["side"] == "business" and not shop:
                continue
            return topic_id
    return "weekly_review" if shop else "start_idea"


class Mentor:
    def __init__(self, db_path: str, *, write_text: Optional[Callable[[str], str]] = None,
                 clock: Optional[Callable[[], datetime]] = None) -> None:
        self.db_path = db_path
        self.write_text = write_text
        self.clock = clock or (lambda: datetime.now(timezone.utc))
        with closing(self._connect()) as conn, conn:
            conn.execute("CREATE TABLE IF NOT EXISTS mentor_notes (id TEXT PRIMARY KEY, user_id TEXT NOT NULL,"
                         " business_id TEXT NOT NULL DEFAULT '', topic TEXT NOT NULL, question TEXT NOT NULL,"
                         " lines TEXT NOT NULL, steps TEXT NOT NULL DEFAULT '[]', setup TEXT NOT NULL DEFAULT '{}',"
                         " source TEXT NOT NULL DEFAULT 'model', choice TEXT NOT NULL DEFAULT '',"
                         " created_at TEXT NOT NULL, choice_at TEXT NOT NULL DEFAULT '',"
                         " followed_up TEXT NOT NULL DEFAULT '')")
            conn.execute("CREATE INDEX IF NOT EXISTS idx_mentor_notes_user ON mentor_notes(user_id, created_at)")
            conn.execute("CREATE TABLE IF NOT EXISTS mentor_weekly_pushes (user_id TEXT NOT NULL, week TEXT NOT NULL,"
                         " business_id TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (user_id, week))")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    # ---------------------------------------------------------------- facts --
    @staticmethod
    def week_sales(store: Any, business_id: str, user: str, today: datetime) -> Optional[Dict[str, int]]:
        """This 7 days vs the 7 before, for a member who may read the shop's reports (else None, never 0)."""
        day = today.astimezone(IST).date()
        lo_this, lo_last = (day - timedelta(days=6)).isoformat(), (day - timedelta(days=13)).isoformat()
        try:
            with store._connect() as conn:
                store._require(conn, business_id, user, "reports")
                rows = conn.execute("SELECT local_date, totals FROM pos_invoices WHERE business_id = ? AND local_date >= ?"
                                    " AND doc_kind = 'invoice' AND status != 'cancelled'", (business_id, lo_last)).fetchall()
        except Exception:
            return None
        out = {"this_paise": 0, "this_bills": 0, "last_paise": 0, "last_bills": 0}
        for row in rows:
            try:
                totals = json.loads(row["totals"] or "{}")
                paise = int(totals.get("grand_total_paise") or totals.get("total_paise") or 0)
            except (TypeError, ValueError):
                continue
            side = "this" if row["local_date"] >= lo_this else "last"
            out[f"{side}_paise"] += paise
            out[f"{side}_bills"] += 1
        return out

    @staticmethod
    def facts_lines(*, shop: Optional[Dict[str, Any]] = None, week: Optional[Dict[str, int]] = None,
                    meeting: Optional[Dict[str, Any]] = None, about: Iterable[Dict[str, Any]] = ()) -> List[str]:
        lines: List[str] = []
        if shop:
            kit = shop.get("kit") or {}
            kind = ", ".join(str(x) for x in (kit.get("subs") or [])[:3]) or str(shop.get("template") or "")
            lines.append(f"Shop: {shop.get('name') or ''} ({kind})".strip())
        if week is not None:
            lines.append(f"Sales this week: {_rupees(week['this_paise'])} in {week['this_bills']} bills; "
                         f"week before: {_rupees(week['last_paise'])} in {week['last_bills']} bills.")
        for agent in (meeting or {}).get("agents") or ():
            report = _clean(agent.get("report_en"), 200)
            if report:
                lines.append(f"{agent.get('name_en') or agent.get('id')}: {report}")
        for fact in list(about)[:10]:
            lines.append(f"They said: {fact.get('label')}: {fact.get('value')}")
        return lines or ["No facts known yet."]

    # ------------------------------------------------------------------ ask --
    def history(self, user: str, limit: int = 5) -> List[Dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT id, business_id, topic, question, lines, setup, choice, created_at FROM"
                                " mentor_notes WHERE user_id = ? ORDER BY created_at DESC LIMIT ?",
                                (user, limit)).fetchall()
        out = []
        for row in rows:
            item = dict(row)
            item["lines"] = json.loads(item["lines"] or "[]")
            item["setup"] = json.loads(item["setup"] or "{}")
            out.append(item)
        return out

    def ask(self, user: str, *, text: str = "", topic_id: str = "", shop: str = "", language: str = "te",
            page: str = "", facts: Iterable[str] = ()) -> Dict[str, Any]:
        question = _clean(text, 600)
        if not topic_id:
            topic_id = guess_topic(question, shop)
        row = topic(topic_id)
        if row is None:
            raise MentorError(400, "topic", "Unknown topic.")
        if row["side"] == "business" and not shop:
            raise MentorError(400, "shop", "Choose a shop for this topic.")
        te = _te(language)
        if not question:
            question = row["q_te"] if te else row["q_en"]
        setups = setups_for(row, shop)
        past = self.history(user, 4)
        history = "\n".join(f"- {h['topic']}: {' '.join(h['lines'])[:160]} -> chose {h['choice'] or 'nothing yet'}"
                            for h in past) or "none"
        data = None
        if self.write_text is not None:
            prompt = _PROMPT % {
                "language": language or "te", "topic": row["en"], "question": question,
                "page": _clean(page, 80) or "-", "facts": "\n".join(f"- {f}" for f in facts) or "- none",
                "history": history,
                "setups": "\n".join(f"- {s['id']}: {s['en']}" for s in setups) or "- none"}
            try:
                data = _json(self.write_text(prompt))
            except Exception:
                data = None
        lines = [_clean(x) for x in (data or {}).get("lines") or [] if _clean(x)][:MAX_LINES]
        source = "model"
        if not lines:
            source = "fixed"
            lines = list(row["lines_te"] if te else row["lines_en"])[:MAX_LINES]
            steps: List[str] = []
            ask_back = ""
            picked = setups[0] if setups else None
        else:
            steps = [_clean(x, 160) for x in (data or {}).get("steps") or [] if _clean(x, 160)][:MAX_STEPS]
            ask_back = _clean((data or {}).get("ask_back"), 200)
            wanted = str((data or {}).get("setup") or "")
            picked = next((s for s in setups if s["id"] == wanted), setups[0] if setups else None)
        others = [s for s in setups if picked is None or s["id"] != picked["id"]]
        note_id = uuid.uuid4().hex[:16]
        now = self.clock().isoformat()
        with closing(self._connect()) as conn, conn:
            conn.execute("INSERT INTO mentor_notes (id, user_id, business_id, topic, question, lines, steps, setup,"
                         " source, created_at) VALUES (?,?,?,?,?,?,?,?,?,?)",
                         (note_id, user, shop or "", row["id"], question, json.dumps(lines, ensure_ascii=False),
                          json.dumps(steps, ensure_ascii=False), json.dumps(picked or {}, ensure_ascii=False),
                          source, now))
            conn.execute("DELETE FROM mentor_notes WHERE user_id = ? AND id NOT IN (SELECT id FROM mentor_notes WHERE"
                         " user_id = ? ORDER BY created_at DESC LIMIT ?)", (user, user, KEEP_NOTES))
        speak = " ".join(lines + ([ask_back] if ask_back else []))
        return {"id": note_id, "topic": row["id"], "side": row["side"], "question": question, "lines": lines,
                "steps": steps, "ask_back": ask_back, "setup": picked, "others": others, "source": source,
                "speak": speak}

    def choose(self, user: str, note_id: str, choice: str) -> Dict[str, Any]:
        if choice not in CHOICES:
            raise MentorError(400, "choice", "Say yes, no or stop.")
        with closing(self._connect()) as conn, conn:
            row = conn.execute("SELECT * FROM mentor_notes WHERE id = ? AND user_id = ?", (note_id, user)).fetchone()
            if row is None:
                raise MentorError(404, "not_found", "That advice is not here.")
            conn.execute("UPDATE mentor_notes SET choice = ?, choice_at = ? WHERE id = ?",
                         (choice, self.clock().isoformat(), note_id))
        setup = json.loads(row["setup"] or "{}")
        out: Dict[str, Any] = {"id": note_id, "choice": choice}
        if choice == "yes":
            out["setup"] = setup or None
        elif choice == "no":
            topic_row = topic(row["topic"])
            out["others"] = [s for s in setups_for(topic_row, row["business_id"]) if s["id"] != setup.get("id")] \
                if topic_row else []
        return out

    # ------------------------------------------------------------ maintain --
    def follow_up(self, user: str) -> Optional[Dict[str, Any]]:
        """A week after a yes: ask how it went (once). The newest such note only."""
        before = (self.clock() - timedelta(days=FOLLOW_UP_DAYS)).isoformat()
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT id, business_id, topic, lines, setup, choice_at FROM mentor_notes WHERE"
                               " user_id = ? AND choice = 'yes' AND followed_up = '' AND choice_at != '' AND"
                               " choice_at <= ? ORDER BY choice_at DESC LIMIT 1", (user, before)).fetchone()
        if row is None:
            return None
        topic_row = topic(row["topic"]) or {"te": row["topic"], "en": row["topic"]}
        setup = json.loads(row["setup"] or "{}")
        return {"id": row["id"], "business_id": row["business_id"], "topic": row["topic"],
                "topic_te": topic_row["te"], "topic_en": topic_row["en"],
                "chose_te": setup.get("te", ""), "chose_en": setup.get("en", ""),
                "q_te": f"గత వారం '{setup.get('te') or topic_row['te']}' మొదలుపెట్టారు. ఎలా ఉంది? ఇంకేం చేస్తే బాగుంటుంది?",
                "q_en": f"Last week you started '{setup.get('en') or topic_row['en']}'. How did it go? What next?"}

    def followed(self, user: str, note_id: str) -> bool:
        with closing(self._connect()) as conn, conn:
            done = conn.execute("UPDATE mentor_notes SET followed_up = ? WHERE id = ? AND user_id = ?",
                                (self.clock().isoformat(), note_id, user)).rowcount
        return bool(done)

    def forget(self, user: str) -> int:
        with closing(self._connect()) as conn, conn:
            gone = conn.execute("DELETE FROM mentor_notes WHERE user_id = ?", (user,)).rowcount
            conn.execute("DELETE FROM mentor_weekly_pushes WHERE user_id = ?", (user,))
        return int(gone)

    def overview(self, user: str, shops: List[Dict[str, Any]]) -> Dict[str, Any]:
        """Topics by side (business topics only when the person has a shop), the follow-up, the last answers."""
        has_shop = bool(shops)
        topics = [{"id": t["id"], "side": t["side"], "te": t["te"], "en": t["en"], "q_te": t["q_te"], "q_en": t["q_en"]}
                  for t in TOPICS if t["side"] != "business" or has_shop]
        sides = [s for s in SIDES if s != "business" or has_shop]
        return {"sides": sides, "topics": topics,
                "shops": [{"id": s["id"], "name": s.get("name") or ""} for s in shops],
                "follow_up": self.follow_up(user), "history": self.history(user, 5)}

    # -------------------------------------------------------------- weekly --
    def weekly_due(self, store: Any, now: Optional[datetime] = None, limit: int = 300) -> List[Dict[str, str]]:
        """Monday from 09:00 IST: one push a week to each shop OWNER whose shop billed in the last 14 days."""
        now = now or self.clock()
        local = now.astimezone(IST)
        if local.weekday() != 0 or local.hour < 9:
            return []
        week = f"{local.isocalendar()[0]}-W{local.isocalendar()[1]:02d}"
        since = (local.date() - timedelta(days=14)).isoformat()
        try:
            with store._connect() as conn:
                rows = conn.execute(
                    "SELECT m.app_user_id AS user_id, b.id AS business_id, b.name AS name FROM pos_businesses b JOIN"
                    " pos_members m ON m.business_id = b.id AND m.role = 'owner' AND m.active = 1 WHERE"
                    " COALESCE(m.app_user_id, '') != '' AND EXISTS (SELECT 1 FROM pos_invoices i WHERE i.business_id ="
                    " b.id AND i.local_date >= ?) ORDER BY b.created_at LIMIT ?", (since, limit * 3)).fetchall()
        except sqlite3.Error:
            return []
        out: List[Dict[str, str]] = []
        with closing(self._connect()) as conn, conn:
            for row in rows:
                if len(out) >= limit:
                    break
                taken = conn.execute("INSERT OR IGNORE INTO mentor_weekly_pushes (user_id, week, business_id, at)"
                                     " VALUES (?,?,?,?)", (row["user_id"], week, row["business_id"],
                                                          now.isoformat())).rowcount
                if taken:
                    out.append({"user": row["user_id"], "business_id": row["business_id"], "name": row["name"] or "",
                                "week": week})
        return out


def weekly_text(item: Dict[str, str]) -> Dict[str, str]:
    return {"title": "ASKODOX Mentor",
            "body": f"{item['name']}: ఈ వారం రివ్యూ రెడీ. ఒక్క నిమిషం చూడండి.".strip(": "),
            "route": f"/pos/{item['business_id']}/mentor?topic=weekly_review",
            "key": f"mentor_weekly:{item['user']}:{item['week']}"}
