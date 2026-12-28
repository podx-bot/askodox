"""Money study library (owner 2026-12-07, after an insurance explainer reel: "study for every policy, loans, credit
cards, and for real estate / policy / loan agents -- what they need, what to ask, how a loan is processed, comparison").

The library is a HELPER, never a lock (owner 2026-12-07: "don't lock the chat to fixed questions like a chatbot;
whatever is asked, answer it correctly, as far as you know"):
  * The chat brain answers EVERY money question from its own full knowledge. When the words touch a topic, the
    topic's checked rules + worked pictures are added to the prompt as facts to use -- the answer is never limited
    to them and never says "not in the library".
  * The app page shows topics to read (sections, rule sources, pictures); any typed / spoken question there goes to
    the chat, not to a word match.

Free: no AI call here. Pictures are numbers worked out in code (claim ratios, EMI, flat vs reducing rate, the
minimum-due trap, gold loan value). A company's own numbers (claim ratio, rate) change every year: the brain looks
them up live and names the year + source; this file names no company as good or bad.
"""
from __future__ import annotations

import re
from typing import Any, Dict, List, Optional

from app.services.money_library_data import GROUPS, SECTION_ORDER, SECTION_TITLES, TOPICS

NOTE = {
    "te": "ఇది అవగాహన కోసం మాత్రమే, సలహా కాదు. తీసుకునే ముందు కంపెనీ / బ్యాంక్ పత్రాలు పూర్తిగా చదవండి. "
          "రేట్లు, నియమాలు మారవచ్చు.",
    "en": "For learning only, not advice. Read the company / bank papers fully before you take anything. "
          "Rates and rules can change.",
}
HELP = [
    {"id": "cyber", "number": "1930", "te": "సైబర్ మోసం (డబ్బు పోతే వెంటనే)", "en": "Cyber fraud (call at once)"},
    {"id": "rbi", "number": "14448", "te": "RBI ఫిర్యాదు (బ్యాంక్ / లోన్ / కార్డు)", "en": "RBI complaints (bank / loan / card)"},
    {"id": "irdai", "number": "155255", "te": "IRDAI ఫిర్యాదు (ఇన్సూరెన్స్)", "en": "IRDAI complaints (insurance)"},
    {"id": "consumer", "number": "1915", "te": "వినియోగదారు హెల్ప్‌లైన్", "en": "Consumer helpline"},
]
GROUP_HELP = {"insurance": ["irdai", "cyber"], "loans": ["rbi", "cyber"], "cards": ["rbi", "cyber"],
              "score": ["rbi"], "safety": ["cyber", "rbi", "irdai", "consumer"], "savings": ["cyber"],
              "agents": ["rbi", "irdai", "consumer"]}

_BY_ID = {t["id"]: t for t in TOPICS}
_GROUP_IDS = [g["id"] for g in GROUPS]

MAX_OFFERS = 4
MAX_AMOUNT = 100_000_000  # ₹10 crore
MAX_MONTHS = 480


def _lang(lang: str) -> str:
    return "te" if str(lang or "").lower().startswith("te") else "en"


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", str(text or "").lower()).strip()


def side_of(topic: Dict[str, Any]) -> str:
    return str(topic.get("side") or "me")


# ------------------------------------------------------------------------------------------------ maths (pictures)

def emi(amount: float, rate_pct: float, months: int) -> float:
    """Monthly instalment of a reducing-balance loan."""
    if months <= 0:
        return 0.0
    r = rate_pct / 1200.0
    if r <= 0:
        return amount / months
    grow = (1 + r) ** months
    return amount * r * grow / (grow - 1)


def reducing_rate_for(amount: float, instalment: float, months: int) -> float:
    """The yearly reducing-balance rate (%) that gives this instalment (bisection)."""
    if instalment * months <= amount:
        return 0.0
    low, high = 0.0, 400.0
    for _ in range(80):
        mid = (low + high) / 2
        if emi(amount, mid, months) > instalment:
            high = mid
        else:
            low = mid
    return round((low + high) / 2, 1)


def min_due_path(balance: float, monthly_rate_pct: float, min_pct: float, floor: float) -> Dict[str, int]:
    """Pay only the minimum due every month (no new spending): months to clear it and the interest paid."""
    bal, months, interest = float(balance), 0, 0.0
    while bal > 0.5 and months < 1200:
        charge = bal * monthly_rate_pct / 100.0
        interest += charge
        bal += charge
        pay = min(bal, max(bal * min_pct / 100.0, floor))
        bal -= pay
        months += 1
    return {"months": months, "interest": int(round(interest))}


def _rupees(n: float) -> int:
    return int(round(n))


def picture(spec: Dict[str, Any], lang: str = "en") -> Dict[str, Any]:
    """A picture with its numbers worked out (the app only draws them)."""
    lg = _lang(lang)
    kind = spec["kind"]
    out: Dict[str, Any] = {"kind": kind, "caption": spec.get(lg) or spec.get("en", "")}
    if kind == "ratio":
        num, den = int(spec["num"]), int(spec["den"])
        out.update(num=num, den=den, pct=round(num * 100.0 / den, 1))
    elif kind == "split":
        total, part = int(spec["total"]), int(spec["part"])
        out.update(total=total, part=part, pct=round(part * 100.0 / total, 1))
    elif kind == "ltv":
        value, pct = int(spec["value"]), float(spec["pct"])
        out.update(total=value, part=_rupees(value * pct / 100.0), pct=pct)
    elif kind == "emi":
        amount, months = int(spec["amount"]), int(spec["months"])
        rows = []
        for rate in spec["rates"]:
            m = emi(amount, float(rate), months)
            rows.append({"rate": rate, "emi": _rupees(m), "interest": _rupees(m * months - amount)})
        out.update(amount=amount, months=months, rows=rows)
    elif kind == "flat":
        amount, months, rate = int(spec["amount"]), int(spec["months"]), float(spec["rate"])
        flat_emi = (amount + amount * rate / 100.0 * months / 12.0) / months
        out.update(amount=amount, months=months, rate=rate, emi=_rupees(flat_emi),
                   interest=_rupees(flat_emi * months - amount), real_rate=reducing_rate_for(amount, flat_emi, months))
    elif kind == "min_due":
        path = min_due_path(float(spec["balance"]), float(spec["monthly_rate"]), float(spec["min_pct"]),
                            float(spec.get("min_floor") or 0))
        out.update(balance=int(spec["balance"]), monthly_rate=spec["monthly_rate"], min_pct=spec["min_pct"], **path)
    return out


def compare_loans(offers: List[Dict[str, Any]], lang: str = "en") -> Dict[str, Any]:
    """Total cost of up to four loan offers (EMI, interest, fee) -- cheapest marked. Bad rows are left out."""
    lg = _lang(lang)
    rows: List[Dict[str, Any]] = []
    for i, offer in enumerate(list(offers or [])[:MAX_OFFERS]):
        try:
            amount = float(offer.get("amount") or 0)
            rate = float(offer.get("rate") or 0)
            months = int(float(offer.get("months") or 0))
            fee = float(offer.get("fee") or 0)
        except (TypeError, ValueError):
            continue
        if not (0 < amount <= MAX_AMOUNT and 0 <= rate <= 100 and 0 < months <= MAX_MONTHS and 0 <= fee <= amount):
            continue
        flat = str(offer.get("rate_type") or "").lower() == "flat"
        if flat:
            m = (amount + amount * rate / 100.0 * months / 12.0) / months
        else:
            m = emi(amount, rate, months)
        interest = m * months - amount
        rows.append({
            "label": str(offer.get("label") or "")[:40] or (f"ఆఫర్ {i + 1}" if lg == "te" else f"Offer {i + 1}"),
            "amount": _rupees(amount), "rate": rate, "rate_type": "flat" if flat else "reducing", "months": months,
            "fee": _rupees(fee), "emi": _rupees(m), "interest": _rupees(interest),
            "total_cost": _rupees(interest + fee), "real_rate": reducing_rate_for(amount - fee, m, months),
        })
    if rows:
        best = min(rows, key=lambda r: r["total_cost"])
        for r in rows:
            r["cheapest"] = r is best
    line = ""
    if len(rows) >= 2:
        best = next(r for r in rows if r["cheapest"])
        worst = max(rows, key=lambda r: r["total_cost"])
        gap = worst["total_cost"] - best["total_cost"]
        line = (f"{best['label']} మొత్తం ఖర్చు తక్కువ: ₹{best['total_cost']:,} (తేడా ₹{gap:,}). EMI ఒక్కటే కాదు, "
                "ఫీజులు, ఇన్సూరెన్స్ కూడా KFS లో చూడండి." if lg == "te" else
                f"{best['label']} costs least in total: ₹{best['total_cost']:,} (₹{gap:,} less). Check fees and insurance "
                f"in the KFS too, not only the EMI.")
    return {"rows": rows, "line": line, "note": NOTE[lg]}


# ------------------------------------------------------------------------------------------------ reading

# Words that only say the AREA (any card / loan / policy question has them): they count little, so the specific words
# ("minimum due", "close", "gold") pick the topic.
GENERIC = frozenset({"credit card", "క్రెడిట్ కార్డ్", "క్రెడిట్ కార్డు", "loan", "లోన్", "insurance", "ఇన్సూరెన్స్", "policy",
                     "పాలసీ", "బీమా", "insurence", "bima", "emi", "ఈఎంఐ"})


def match(text: str, side: str = "") -> Optional[str]:
    """Best topic id for the person's own words (most word hits wins; longer, specific words weigh more), else None."""
    said = _norm(text)
    if not said:
        return None
    best, score = None, 0.0
    for t in TOPICS:
        if side and side_of(t) != side:
            continue
        hits = 0.0
        for w in t["words"]:
            if not w:
                continue
            found = re.search(rf"(?<!\w){re.escape(w)}", said) if w.isascii() else w in said
            if found:
                hits += 0.3 if w in GENERIC else 1 + len(w) / 20.0
        if hits > score:
            best, score = t["id"], hits
    return best


def groups(lang: str = "en", side: str = "") -> List[Dict[str, Any]]:
    lg = _lang(lang)
    out = []
    for g in GROUPS:
        if side and g["side"] != side:
            continue
        topics = [{"id": t["id"], "title": t[lg]} for t in TOPICS if t["group"] == g["id"]]
        out.append({"id": g["id"], "title": g[lg], "side": g["side"], "topics": topics})
    return out


def card(topic_id: str, lang: str = "en") -> Optional[Dict[str, Any]]:
    t = _BY_ID.get(topic_id)
    if not t:
        return None
    lg = _lang(lang)
    sections = []
    for sid in SECTION_ORDER:
        points = t["sections"].get(sid)
        if points:
            sections.append({"id": sid, "title": SECTION_TITLES[sid][lg],
                             "points": [{"text": p[lg], "src": p.get("src", "")} for p in points]})
    help_ids = GROUP_HELP.get(t["group"], [])
    return {
        "topic": t["id"], "title": t[lg], "group": t["group"], "side": side_of(t), "sections": sections,
        "pictures": [picture(p, lg) for p in t.get("pictures", [])],
        "related": [{"id": r, "title": _BY_ID[r][lg]} for r in t.get("related", []) if r in _BY_ID],
        "help": [{"id": h["id"], "number": h["number"], "label": h[lg]} for h in HELP if h["id"] in help_ids],
        "loan_compare": t["group"] == "loans" or t["id"] == "agent_loan",
        "note": NOTE[lg],
    }


def find(text: str, lang: str = "en", topic: str = "", side: str = "") -> Dict[str, Any]:
    tid = topic if topic in _BY_ID else match(text, side)
    if not tid:
        return {"matched": False, "groups": groups(lang, side), "note": NOTE[_lang(lang)]}
    return {"matched": True, **(card(tid, lang) or {}), "groups": groups(lang, side)}


# ------------------------------------------------------------------------------------------------ chat brain

def prompt_block(user_text: str) -> str:
    """Checked rules + worked numbers for the brain when the words touch a money topic (never sent otherwise).
    The brain still answers from its full knowledge: this block adds facts, it never limits the answer."""
    tid = match(user_text)
    if not tid:
        return ""
    t = _BY_ID[tid]
    lines = []
    for sid in SECTION_ORDER:
        for p in t["sections"].get(sid, []):
            src = f" ({p['src']})" if p.get("src") else ""
            lines.append(f"- [{sid}] {p['en']}{src}")
    for spec in t.get("pictures", []):
        pic = picture(spec, "en")
        if pic["kind"] == "emi":
            lines.append("- [numbers] " + pic["caption"] + ": " + "; ".join(
                f"{r['rate']}% -> EMI Rs {r['emi']:,}, interest Rs {r['interest']:,}" for r in pic["rows"]))
        elif pic["kind"] == "flat":
            lines.append(f"- [numbers] flat {pic['rate']}% on Rs {pic['amount']:,} for {pic['months']} months = EMI "
                         f"Rs {pic['emi']:,}, about {pic['real_rate']}% reducing")
        elif pic["kind"] == "min_due":
            lines.append(f"- [numbers] {pic['caption']}: about {pic['months']} months, interest about "
                         f"Rs {pic['interest']:,}")
    return ("MONEY STUDY LIBRARY (checked Indian rules + worked numbers; topic: " + t["en"] + "). Answer the person's "
            "ACTUAL question fully from everything you know -- these points are facts to weave in where they fit, "
            "NOT a limit: never refuse or shorten because a detail is not listed here, never say 'not in the library'. "
            "Explain simply, with a small worked example when it helps. A company's / bank's own current numbers "
            "(claim ratio, interest rate, fees) change every year: if asked, look them up live and give the year and "
            "the source, never from memory, never call one company the best. Education, not advice: one short line "
            "saying so. The ASKODOX page /learn/money?topic=" + t["id"] + " shows this topic with pictures:\n"
            + "\n".join(lines) + "\n")
