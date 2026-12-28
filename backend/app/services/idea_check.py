"""Idea check (owner 2026-12-03, after the "Founder skill" video): before someone starts a business, test the idea --
with REAL local data first (ASKODOX searches in that area, shops nearby from Places), then a simulated panel of 100
buyers, the money sum, a verdict and a 30-day launch plan, and a PDF of it all. Cheap: two Haiku calls.

Honest by design: the panel is an AI estimate (best case), never a forecast; every money figure comes from the
person's own numbers or is marked as an assumption; the answer always says to test on real people. Any business,
any place -- no per-category rules."""
from __future__ import annotations

import json
import re
from datetime import datetime, timedelta, timezone
from typing import Any

_WANTS = re.compile(
    r"\b(start(ing)?\s+(a|my|an?\s+own)\s+(business|shop|store|startup|company|venture)|open(ing)?\s+a\s+\w+(\s+\w+)?"
    r"\s+(shop|store|centre|center|restaurant|hotel|cafe|point|business)|business\s+idea|idea\s+(test|check)|"
    r"will\s+(this|it|my\s+\w+)\s+(work|run|succeed)|is\s+it\s+profitable|pedadamanukuntunna|pettalanukuntunna|"
    r"business\s+pettali|shop\s+pettali|start\s+cheyyali|workout\s+avutunda|labham\s+vastunda)\b|"
    r"పెడదామనుకుంటున్న|పెట్టాలనుకుంటున్న|మొదలుపెట్టాలనుకుంటున్న|మొదలు\s?పెట్టాలని|వ్యాపారం\s?పెడ|షాప్\s?పెడ|"
    r"బిజినెస్\s?పెడ|లాభం\s?వస్తుందా|వర్కౌట్\s?అవుతుందా|ఐడియా\s?(టెస్ట్|ఎలా)|నడుస్తుందా|"
    r"बिजनेस\s?शुरू|दुकान\s?खोल|शुरू\s?करना\s?चाहत|चलेगा\s?क्या|फायदा\s?होगा",
    re.IGNORECASE)

_EXTRACT = """Read the person's message (and the conversation) about a business idea. Return ONLY one JSON object:
{"idea": "short name of the business, in the person's language", "kind": "2-4 English words for a map search of
similar places, e.g. biryani restaurant", "place": "town / area if they said one, else \\"\\"",
"price": "their selling price if said", "investment": "their investment if said", "monthly_cost": "their monthly
cost if said", "online": true|false (an online-only business)}
If the message is not about starting / testing a business idea, return {"idea": ""}.

MESSAGE:
%(user)s

CONVERSATION (latest last):
%(context)s
"""

_ANALYSE = """You test a business idea for a person in India BEFORE they start it. Use the REAL DATA below first; it
is more trustworthy than your guesses. Return ONLY one JSON object, every text in %(language)s (the person's language
and script), short:
{"score": {"offer": [1-10, "one line: is the offer hard to refuse"], "edge": [1-10, "one line: what makes it different
from the nearby ones"], "product": [1-10, "one line: is the thing itself good enough"]},
 "panel": {"bought": 0-100, "who_buys": "one line", "doubts": ["three short buyer doubts in their own words"]},
 "money": {"investment": "Rs figure", "monthly_cost": "Rs figure", "per_sale_profit": "Rs figure",
           "breakeven": "sales a day to cover costs", "payback": "months to get the investment back",
           "assumed": ["each figure you had to assume (not given by the person)"]},
 "verdict": "go" | "change" | "wait", "verdict_line": "one line why", "change_tip": "the ONE change that helps most",
 "launch": [{"day": 30, "do": "cheap test"}, {"day": 14, "do": "tease"}, {"day": 7, "do": "list / pre-orders"},
            {"day": 0, "do": "launch"}]}
Rules: the panel = 100 imagined buyers of that town with their own budget, habits and a reason to say no, each hearing
the same one-line pitch; "bought" is a best-case count. Use the person's own numbers exactly; anything else is an
assumption listed in "assumed". Sums must be correct. Never promise profit.

IDEA: %(idea)s
PERSON'S NUMBERS: price %(price)s, investment %(investment)s, monthly cost %(monthly)s
REAL DATA:
%(data)s
"""

LABELS = {
    "te": {"title": "ఐడియా టెస్ట్", "near": "దగ్గర్లో ఇలాంటివి", "near_none": "మ్యాప్‌లో దగ్గర్లో ఇలాంటివి కనిపించలేదు",
           "demand": "ASKODOX లో ఈ ఏరియా డిమాండ్ (30 రోజులు)", "searched": "వెతికారు", "missed": "దొరకలేదు",
           "demand_none": "ఈ ఏరియాలో ఇంకా సరిపడా డేటా లేదు", "panel": "100 మంది కొనేవాళ్ల ప్యానెల్ (AI అంచనా)",
           "buy": "కొంటాం", "no": "వద్దు", "doubts": "టాప్ సందేహాలు", "money": "లెక్క", "investment": "పెట్టుబడి",
           "monthly": "నెల ఖర్చు", "per_sale": "ఒక్క అమ్మకంపై లాభం", "breakeven": "Break-even",
           "payback": "డబ్బు తిరిగి", "assumed": "ఊహించినవి", "score": "మార్కులు", "offer": "Offer",
           "edge": "తేడా", "product": "Product", "verdict": "తీర్పు", "go": "చేయండి", "change": "మార్చి చేయండి",
           "wait": "ఇప్పుడు వద్దు", "tip": "ముఖ్యమైన మార్పు", "launch": "30 రోజుల launch", "day": "రోజు",
           "honest": "ఇది AI అంచనా, ఇలాగే జరుగుతుందని కాదు. పెట్టుబడి పెట్టే ముందు నిజమైన మనుషులతో చిన్న టెస్ట్ చేయండి.",
           "pdf": "PDF plan", "chip": "నిజమైన మనుషులతో టెస్ట్ ఎలా?"},
    "en": {"title": "Idea check", "near": "Similar places nearby", "near_none": "No similar places found nearby",
           "demand": "ASKODOX demand in this area (30 days)", "searched": "searched", "missed": "found nothing",
           "demand_none": "Not enough data for this area yet", "panel": "Panel of 100 buyers (AI estimate)",
           "buy": "Would buy", "no": "Would not", "doubts": "Top doubts", "money": "The money", "investment": "Investment",
           "monthly": "Monthly cost", "per_sale": "Profit per sale", "breakeven": "Break-even",
           "payback": "Money back in", "assumed": "Assumed", "score": "Score", "offer": "Offer", "edge": "Edge",
           "product": "Product", "verdict": "Verdict", "go": "Go", "change": "Change, then go", "wait": "Not yet",
           "tip": "The one change", "launch": "30-day launch", "day": "Day",
           "honest": "This is an AI estimate, not a forecast. Test it on real people before you put money in.",
           "pdf": "PDF plan", "chip": "How do I test it on real people?"},
}


def wanted(user_text: str) -> bool:
    return bool(_WANTS.search(str(user_text or "")))


def _json(raw: Any) -> dict[str, Any] | None:
    text = str(raw or "")
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        return None
    try:
        data = json.loads(text[start:end + 1], strict=False)
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def _s(value: Any, limit: int = 160) -> str:
    return " ".join(str(value or "").split())[:limit]


def _int(value: Any, low: int, high: int, default: int) -> int:
    try:
        return max(low, min(high, int(float(value))))
    except (TypeError, ValueError):
        return default


def nearby(maps: Any, kind: str, place: str) -> list[dict[str, Any]]:
    if maps is None or not kind or not place or not getattr(maps, "enabled", False):
        return []
    try:
        return list(maps.search_places(f"{kind} in {place}", limit=10) or [])[:10]
    except Exception:
        return []


def demand(repo: Any, kind: str, place: str, days: int = 30) -> dict[str, int]:
    """Searches in the last [days] whose subject shares a word with [kind] (and the area, when given)."""
    if repo is None or not kind:
        return {"searched": 0, "missed": 0}
    from app.services import demand_insights as di

    words = {w for w in re.findall(r"[a-z]{4,}", kind.lower())}
    since = (datetime.now(timezone.utc) - timedelta(days=days)).isoformat()
    try:
        rows = di._search_rows(repo, since)
    except Exception:
        return {"searched": 0, "missed": 0}
    area = di.area_key(place) if place else ""
    hit = [r for r in rows if words & set(re.findall(r"[a-z]{4,}", r["subject"])) and (not area or r["area"] == area)]
    return {"searched": len(hit), "missed": sum(1 for r in hit if r["local"] == 0)}


def run(writer: Any, user_text: str, context: str, language: str, *, maps: Any = None,
        repo: Any = None) -> dict[str, Any] | None:
    """The whole check, or None (not an idea / nothing came back). Two model calls."""
    if writer is None:
        return None
    try:
        facts = _json(writer(_EXTRACT % {"user": str(user_text or "")[:1500], "context": str(context or "")[-2500:]}))
    except Exception:
        facts = None
    if not facts or not _s(facts.get("idea")):
        return None
    kind, place = _s(facts.get("kind"), 60), _s(facts.get("place"), 60)
    places = [] if facts.get("online") else nearby(maps, kind, place)
    seen = demand(repo, kind, place)
    rated = [p for p in places if isinstance(p.get("rating"), (int, float))]
    data = [f"Similar places near {place or 'them'} (Google Maps): {len(places)}"
            + (f", average rating {sum(p['rating'] for p in rated) / len(rated):.1f}" if rated else "")
            + "".join(f"\n- {p['name']} ({p.get('rating') or '-'}, {p.get('rating_count') or 0} reviews)"
                      for p in places[:5]),
            f"ASKODOX searches for this in the area, last 30 days: {seen['searched']} "
            f"({seen['missed']} found no local shop)"]
    lang_name = {"te": "Telugu", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam"}.get(
        language[:2], "the person's language")
    try:
        result = _json(writer(_ANALYSE % {
            "language": lang_name, "idea": _s(facts.get("idea")), "price": _s(facts.get("price")) or "not said",
            "investment": _s(facts.get("investment")) or "not said",
            "monthly": _s(facts.get("monthly_cost")) or "not said", "data": "\n".join(data)}))
    except Exception:
        result = None
    if not result or not isinstance(result.get("panel"), dict):
        return None
    return {"idea": _s(facts.get("idea"), 80), "place": place, "places": places[:5], "demand": seen,
            "result": result}


def render(check: dict[str, Any], language: str) -> str:
    """The check as chat text the app already draws: headings, points, '%%' bars, a '>>' flow, a meaning tag."""
    t = LABELS["te" if language.startswith("te") else "en"]
    r = check["result"]
    lines = [f"## {t['title']}: {check['idea']}" + (f" ({check['place']})" if check["place"] else "")]
    if check["places"]:
        lines.append(f"**{t['near']}: {len(check['places'])}**")
        lines += [f"- {p['name']}" + (f" ({p['rating']}★)" if p.get("rating") else "") for p in check["places"][:3]]
    else:
        lines.append(f"- {t['near_none']}")
    d = check["demand"]
    lines.append(f"**{t['demand']}:** " + (f"{d['searched']} {t['searched']}, {d['missed']} {t['missed']}"
                                             if d["searched"] else t["demand_none"]))
    panel = r.get("panel") or {}
    bought = _int(panel.get("bought"), 0, 100, 0)
    lines += ["", f"## {t['panel']}", f"%% {t['buy']}: {bought}", f"%% {t['no']}: {100 - bought}"]
    if _s(panel.get("who_buys")):
        lines.append(_s(panel.get("who_buys"), 200))
    doubts = [_s(x, 120) for x in (panel.get("doubts") or []) if _s(x)][:3]
    if doubts:
        lines.append(f"**{t['doubts']}:**")
        lines += [f"- “{x}”" for x in doubts]
    money = r.get("money") or {}
    lines += ["", f"## {t['money']}"]
    for key, label in (("investment", "investment"), ("monthly_cost", "monthly"), ("per_sale_profit", "per_sale"),
                       ("breakeven", "breakeven"), ("payback", "payback")):
        if _s(money.get(key)):
            lines.append(f"- {t[label]}: {_s(money.get(key), 80)}")
    assumed = [_s(x, 100) for x in (money.get("assumed") or []) if _s(x)][:4]
    if assumed:
        lines.append(f"- {t['assumed']}: " + "; ".join(assumed))
    score = r.get("score") or {}
    marks = []
    for key in ("offer", "edge", "product"):
        item = score.get(key)
        if isinstance(item, list) and item:
            marks.append(f"- {t[key]}: {_int(item[0], 1, 10, 5)}/10" + (f" — {_s(item[1], 120)}" if len(item) > 1 else ""))
    if marks:
        lines += ["", f"## {t['score']}", *marks]
    verdict = str(r.get("verdict") or "").lower()
    verdict = verdict if verdict in {"go", "change", "wait"} else "change"
    tag = {"go": "[ok]", "change": "[caution]", "wait": "[risk]"}[verdict]
    lines += ["", f"{tag} **{t['verdict']}: {t[verdict]}** — {_s(r.get('verdict_line'), 200)}"]
    if _s(r.get("change_tip")):
        lines.append(f"**{t['tip']}:** {_s(r.get('change_tip'), 200)}")
    steps = [s for s in (r.get("launch") or []) if isinstance(s, dict) and _s(s.get("do"))][:5]
    if steps:
        lines += ["", f"## {t['launch']}",
                  ">> " + " -> ".join(f"{t['day']} {_int(s.get('day'), 0, 90, 0)}: {_s(s.get('do'), 40)}" for s in steps)]
    lines += ["", t["honest"]]
    return "\n".join(lines)


def pdf_doc(check: dict[str, Any], language: str) -> dict[str, Any]:
    """The same check as document_file blocks (no extra model call)."""
    blocks: list[dict[str, Any]] = []
    for line in render(check, language).splitlines():
        text = line.strip()
        if not text:
            continue
        if text.startswith("## "):
            blocks.append({"h": text[3:]})
        elif text.startswith("%% "):
            blocks.append({"p": text[3:]})
        elif text.startswith(">> "):
            blocks.append({"list": [part.strip() for part in text[3:].split("->")]})
        elif text.startswith("- "):
            if blocks and "list" in blocks[-1]:
                blocks[-1]["list"].append(text[2:])
            else:
                blocks.append({"list": [text[2:]]})
        else:
            blocks.append({"p": re.sub(r"\[(ok|caution|risk)\]\s*|\*\*", "", text)})
    return {"title": "", "file_name": "askodox-idea-check", "blocks": blocks}
