"""A shop's incoming order: AUTO-ACCEPT when in stock and inside the owner's own rules (owner 2026-12-01).

* The owner sets the rules by SAYING them in the chat ("రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు", "no orders after 10 pm",
  "minimum 200", "5 km దాటితే delivery వద్దు", "delivery ఆపేయి", "auto accept off") -> ``parse_said`` -> one row per
  shop. Nothing is guessed: a sentence with no rule changes nothing and says so.
* ``decide`` (pure): every item in stock + every rule kept -> accept; a rule broken or nothing in stock -> reject
  with a REASON, an ALTERNATIVE (another time, takeaway, an in-stock item of the same shop) and the REFUND line
  (desk orders take no money before acceptance, so the line says so); a few items short -> left for the owner (a
  judgement, never automatic).
* The owner overrides with one tap (``pos_frontdesk.override``): an auto-accepted order can be turned down, an
  auto-rejected one accepted within ``OVERRIDE_MINUTES``.
* Default: auto-accept ON (the owner's decision); a shop switches it off by saying so or with the switch.
* Owner 2026-12-12: only an order PAID UP FRONT (safe pay) or a cash / pay-later order from a KNOWN buyer (one who has
  collected an order from this shop before, or who is standing in the shop: table QR, the shop's desk phone) is
  accepted by itself. A cash order from a NEW buyer rings the shop by voice and waits for its one-tap yes / no
  (``new_cash``), so a buyer who never comes costs the shop nothing.
* Owner 2026-12-12: after the yes the steps move by themselves (``auto_steps``, see pos_frontdesk ``_auto_steps``);
  the owner can say "status nene marustha" / "auto steps off" to do them by hand.
"""
from __future__ import annotations

import re
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

IST = timezone(timedelta(hours=5, minutes=30))
OVERRIDE_MINUTES = 15
SCHEMA = ("CREATE TABLE IF NOT EXISTS pos_order_rules (business_id TEXT PRIMARY KEY, auto_accept INTEGER NOT NULL"
          " DEFAULT 1, close_after TEXT NOT NULL DEFAULT '', open_from TEXT NOT NULL DEFAULT '', min_order_paise INTEGER"
          " NOT NULL DEFAULT 0, max_km REAL, no_delivery INTEGER NOT NULL DEFAULT 0, said TEXT NOT NULL DEFAULT '',"
          " updated_by TEXT NOT NULL DEFAULT '', updated_at TEXT NOT NULL, auto_steps INTEGER NOT NULL DEFAULT 1)")
DEFAULTS = {"auto_accept": True, "close_after": "", "open_from": "", "min_order_paise": 0, "max_km": None,
            "no_delivery": False, "auto_steps": True, "pay_first": [], "delivery_fee_paise": 0}

_NIGHT = r"రాత్రి|night|pm|p\.m|సాయంత్రం|evening|shaam|raat|रात|शाम"
_MORNING = r"ఉదయం|పొద్దున|morning|am|a\.m|subah|सुबह"
_AFTER = r"తర్వాత|తరువాత|after|ke baad|के बाद|baad|దాటాక|దాటిన"
_BEFORE = r"ముందు|లోపు|before|se pehle|से पहले|pehle"
_NO = r"వద్దు|తీసుకోను|తీసుకోవద్దు|ఆపు|ఆపేయి|బంద్|no|stop|don'?t|nahi|नहीं|band|बंद|off"  # heard-word: ఆపు is still heard (= కాదు)


def _hour(num: str, text_after: str, text_before: str) -> Optional[str]:
    try:
        h = int(num.split(":")[0].split(".")[0])
        m = int(num.split(":")[1]) if ":" in num else (int(num.split(".")[1]) if "." in num else 0)
    except (ValueError, IndexError):
        return None
    near = f"{text_before} {text_after}".lower()
    if re.search(_NIGHT, near) and h < 12:
        h += 12
    if not 0 <= h <= 23 or not 0 <= m <= 59:
        return None
    return f"{h:02d}:{m:02d}"


_FIRST = (r"ముందే\s*(?:డబ్బు|పేమెంట్|payment|pay|కట్ట|కడితే|కడితేనే|చెల్లి)|ముందు(?:గా)?\s*(?:డబ్బు|పేమెంట్|payment|కట్ట)|"
          r"(?:డబ్బు|payment|పేమెంట్)\s*ముందే|అడ్వాన్స్|advance|pay\s*first|payment\s*first|prepaid|pre-?pay|"
          r"mund(?:e|u|hu|uga)\s*(?:dabbu|payment|pay|katt|kad)|pehle\s*(?:payment|paisa|pay)|पहले\s*(?:पेमेंट|पैसा|पैसे|भुगतान)|एडवांस")
_ARRIVAL = (r"అంద(?:ినప్పుడే|ినప్పుడు|ిన\s*తర్వాత|ాక)\s*(?:డబ్బు|పేమెంట్|payment|కట్ట)|(?:వచ్చాక|ఇంటికి వచ్చాక|డెలివరీ అప్పుడు)\s*(?:డబ్బు|పేమెంట్|కట్ట)|"
            r"cash on delivery|\bcod\b|pay on (?:delivery|arrival)|క్యాష్ ఆన్ డెలివరీ|कैश ऑन डिलीवरी")
_NOT = r"వద్దు|అక్కర్లేదు|కట్టక్కర్లేదు|లేదు|తీసుకో(?:ను|ము|వద్దు)|ఆఫ్|\boff\b|\bno\b|\bnot\b|don'?t|vaddu|akkar?ledu|nahi|नहीं|मत"


def _pay_clause(clause: str) -> Optional[tuple]:
    """(kinds, pay first yes / no) this clause states; None = it says nothing about when the money is paid."""
    first, arrival = re.search(_FIRST, clause), re.search(_ARRIVAL, clause)
    if not first and not arrival:
        return None
    wants = bool(re.search(_NOT, clause)) if not first else not re.search(_NOT, clause)
    delivery = re.search(r"delivery|డెలివరీ|కొరియర్|courier|डिलीवरी|కూరియర్", re.sub(_ARRIVAL, "", clause))
    parcel = re.search(r"takeaway|parcel|పార్సిల్|పార్సెల్|టేక్\s*అవే|पार्सल", clause)
    kinds = ["delivery"] if delivery and not parcel else ["takeaway"] if parcel and not delivery else ["delivery", "takeaway"]
    return kinds, wants


def parse_said(text: str) -> Dict[str, Any]:
    """The owner's sentence -> the rule fields it states (only those). ``found`` lists them; empty = no rule heard."""
    raw = re.sub(r"\s+", " ", str(text or "")).strip()[:300]
    low = raw.lower()
    out: Dict[str, Any] = {}
    # Owner 2026-12-22: WHEN the money is paid is read first and its clause is taken out, so "5 km దాటితే ముందే కట్టాలి" never
    # becomes a distance limit and "delivery no advance" never switches delivery off.
    rest = []
    for clause in re.split(r"[;,\n]|\.\s|\s(?:మరియు|and|aur|और)\s", low):
        said = _pay_clause(clause)
        if said is None:
            rest.append(clause)
        elif said[1]:
            out["pay_first"] = said[0]
        elif len(said[0]) == 2:
            out["pay_first"] = []
        else:  # "no advance for delivery" says nothing about takeaways: only that kind goes back to arrival
            out["pay_first_off"] = said[0]
    if "pay_first" in out or "pay_first_off" in out:
        low = " , ".join(rest)
    if re.search(r"(?:status|స్టేటస్|steps?|స్టెప్స్?)\s*(?:ఆటో|auto)|auto\s*(?:status|steps?)|ఆటో\s*(?:స్టేటస్|స్టెప్స్?)", low):
        if re.search(r"\b(?:off|ఆపు|ఆపేయి|వద్దు|band|stop)|నేనే", low):  # heard-word
            out["auto_steps"] = False
        elif re.search(r"\b(?:on|పెట్టు|కావాలి|start|చేయి)", low):
            out["auto_steps"] = True
    elif re.search(r"(?:status|స్టేటస్)\s*(?:నేనే|nene|i will)", low):
        out["auto_steps"] = False
    if re.search(r"auto\s*accept|ఆటో\s*(?:యాక్సెప్ట్|అంగీకారం)|ఆటోమేటిక్", low):
        if re.search(r"\b(?:off|ఆపు|ఆపేయి|వద్దు|band|stop|నేనే చూస్తా)", low):  # heard-word
            out["auto_accept"] = False
        elif re.search(r"\b(?:on|పెట్టు|కావాలి|start|చేయి)", low):
            out["auto_accept"] = True
    elif re.search(r"నేనే చూస్తా|i will (?:check|accept) (?:myself|each)|మాన్యువల్|manual", low):
        out["auto_accept"] = False
    for m in re.finditer(r"(?<![\d.:])(\d{1,2}(?:[:.]\d{2})?)(?![\d])\s*(?:గంటల?|గం\.?|o'?clock|baje|बजे|hrs?)?", low):
        before, after = low[max(0, m.start() - 25):m.start()], low[m.end():m.end() + 30]
        if re.search(r"^\s*(?:km|కి\.?\s*మీ|కిలోమీటర్|rs\b|₹|రూపాయ)", after) or \
                re.search(r"(?:minimum|min\.?|కనీసం|₹|\brs\.?)\s*$", before):
            continue
        hhmm = _hour(m.group(1), after, before)
        if not hhmm:
            continue
        said_no = re.search(_NO + r"|ఆర్డర్|order", low)
        if said_no and (re.search(_AFTER, after[:20]) or re.search(r"after|baad", before[-12:])):
            out["close_after"] = hhmm
        elif said_no and (re.search(_BEFORE, after[:20]) or re.search(r"before|pehle", before[-12:])):
            out["open_from"] = hhmm
    m = re.search(r"(?:minimum|min\.?|కనీసం|kam se kam|कम से कम)\s*(?:order\s*)?(?:₹|rs\.?)?\s*(\d{2,5})", low) or \
        re.search(r"(\d{2,5})\s*(?:రూపాయల?|rs|₹)?\s*(?:కంటే|kante|से)\s*(?:తక్కువ|takkuva|less|कम)", low)
    if m:
        out["min_order_paise"] = int(m.group(1)) * 100
    m = re.search(r"(\d{1,3}(?:\.\d)?)\s*(?:km|కి\.?\s*మీ|కిలోమీటర్)", low)
    if m and re.search(r"దాటితే|దాటి|మించి|beyond|more than|above|over|ke bahar|se zyada|దూరం", low):
        out["max_km"] = float(m.group(1))
    if re.search(r"(?:delivery|డెలివరీ|डिलीवरी)\s*(?:" + _NO + ")", low) and "max_km" not in out:
        out["no_delivery"] = True
    elif re.search(r"(?:delivery|డెలివరీ)\s*(?:మళ్ళీ|again|restart|పెట్టు|start|on)\b", low):
        out["no_delivery"] = False
    return {**out, "found": sorted(out)}


def describe(rules: Dict[str, Any], te: bool = True) -> str:
    bits: List[str] = []
    if not rules.get("auto_accept", True):
        first = " ముందే డబ్బు ఆన్." if te else " Payment first is on."
        return ("ఆర్డర్లు మీరే ఒప్పుకుంటారు (ఆటో యాక్సెప్ట్ ఆఫ్)." if te else "You accept orders yourself (auto-accept off).") \
            + (first if rules.get("pay_first") else "")
    if rules.get("close_after"):
        bits.append(f"{rules['close_after']} తర్వాత ఆర్డర్లు వద్దు" if te else f"no orders after {rules['close_after']}")
    if rules.get("open_from"):
        bits.append(f"{rules['open_from']} ముందు ఆర్డర్లు వద్దు" if te else f"no orders before {rules['open_from']}")
    if rules.get("min_order_paise"):
        bits.append(f"కనీసం ₹{rules['min_order_paise'] // 100}" if te else f"minimum ₹{rules['min_order_paise'] // 100}")
    if rules.get("max_km"):
        bits.append(f"{rules['max_km']:g} km దాటితే డెలివరీ వద్దు" if te else f"no delivery beyond {rules['max_km']:g} km")
    if rules.get("delivery_fee_paise"):
        bits.append(f"డెలివరీ ఛార్జ్ ₹{rules['delivery_fee_paise'] / 100:g}" if te else f"delivery charge ₹{rules['delivery_fee_paise'] / 100:g}")
    if rules.get("no_delivery"):
        bits.append("డెలివరీ ఆపారు" if te else "delivery off")
    head = ("స్టాక్ ఉన్న ఆర్డర్లు ASKODOX తనే ఒప్పుకుంటుంది (ముందే డబ్బు కట్టినవి, పాత కస్టమర్ల క్యాష్ ఆర్డర్లు; కొత్త కస్టమర్ క్యాష్"
            " ఆర్డర్ అయితే మిమ్మల్ని వాయిస్‌తో అడుగుతుంది)" if te else
            "ASKODOX accepts in-stock orders by itself (paid up front, or cash from a buyer who came before; a cash order"
            " from a new buyer asks you by voice)")
    first = list(rules.get("pay_first") or [])
    if first:
        names = {"delivery": ("ప్రతి డెలివరీకి", "every delivery"), "takeaway": ("ప్రతి పార్సిల్‌కి", "every takeaway")}
        which = (", ".join(names[k][0 if te else 1] for k in first))
        head += (f". {which} ముందే డబ్బు (మీరు ఒప్పుకున్నాక కస్టమర్ కడతారు)" if te else
                 f". Payment first for {which} (the customer pays after you accept)")
    steps = ("" if rules.get("auto_steps", True) is False else
             (" ఒప్పుకున్నాక తయారవుతోంది / సిద్ధం / అందజేశారు ఆటోగా మారుతాయి." if te else
              " After your yes, Preparing / Ready / Handed over move by themselves."))
    return head + (": " + ", ".join(bits) if bits else "") + "." + steps


def _minutes(hhmm: str) -> int:
    h, m = hhmm.split(":")
    return int(h) * 60 + int(m)


def decide(rules: Dict[str, Any], order: Dict[str, Any], now: datetime, *, short: List[str],
           alternatives: List[str], km: Optional[float] = None, paid: bool = True,
           known: bool = True) -> Dict[str, Any]:
    """order: kind, total_paise, item names; short = names NOT in stock; alternatives = in-stock items of this shop
    that could stand in. paid = the money is already held (safe pay); known = the buyer collected an order from this
    shop before, or is in the shop. Returns {"action": accept | reject | owner, "code", "te", "en", "alternative",
    "refund"}."""
    refund_te = "మీ దగ్గర డబ్బులు తీసుకోలేదు — రీఫండ్ అవసరం లేదు."
    refund_en = "No money was taken from you -- nothing to refund."
    if not rules.get("auto_accept", True):
        return {"action": "owner", "code": "manual"}
    local = now.astimezone(IST)
    mins = local.hour * 60 + local.minute

    def reject(code: str, te: str, en: str, alt_te: str, alt_en: str) -> Dict[str, Any]:
        return {"action": "reject", "code": code, "te": te, "en": en, "alternative_te": alt_te, "alternative_en": alt_en,
                "refund_te": refund_te, "refund_en": refund_en}

    close, open_ = rules.get("close_after") or "", rules.get("open_from") or ""
    if close and mins >= _minutes(close):
        when = open_ or "రేపు"
        return reject("closed_time", f"షాప్ {close} తర్వాత ఆర్డర్లు తీసుకోదు.", f"This shop takes no orders after {close}.",
                      f"రేపు {when if open_ else ''} తర్వాత మళ్ళీ ఆర్డర్ చేయండి.".replace("  ", " "),
                      f"Please order again tomorrow{(' after ' + open_) if open_ else ''}.")
    if open_ and mins < _minutes(open_):
        return reject("before_open", f"షాప్ {open_} ముందు ఆర్డర్లు తీసుకోదు.", f"This shop takes orders from {open_}.",
                      f"{open_} తర్వాత ఆర్డర్ చేయండి.", f"Please order after {open_}.")
    kind = order.get("kind") or ""
    if kind == "delivery" and rules.get("no_delivery"):
        return reject("no_delivery", "ఈ షాప్ ఇప్పుడు డెలివరీ చేయడం లేదు.", "This shop is not delivering right now.",
                      "టేక్‌అవే (మీరే వచ్చి తీసుకోవడం) ఎంచుకోండి.", "Choose takeaway (pick it up yourself).")
    if kind == "delivery" and rules.get("max_km") and km is not None and km > float(rules["max_km"]):
        return reject("too_far", f"మీ చోటు {km:g} km — ఈ షాప్ {rules['max_km']:g} km లోపే డెలివరీ చేస్తుంది.",
                      f"You are {km:g} km away -- this shop delivers within {rules['max_km']:g} km.",
                      "టేక్‌అవే ఎంచుకోండి లేదా దగ్గర్లోని షాప్ చూడండి.", "Choose takeaway or a shop nearer to you.")
    if kind == "delivery" and rules.get("max_km") and km is None:  # a place nobody could measure is never taken by itself (2026-12-26)
        return {"action": "owner", "code": "distance_unknown", "te": f"ఎంత దూరమో తెలియదు (మీ రూల్ {rules['max_km']:g} km). అడ్రస్ చూసి చెప్పండి: అవును / కాదు",
                "en": f"The distance is not known (your rule: {rules['max_km']:g} km). Look at the address and answer: Yes / No"}
    minimum = int(rules.get("min_order_paise") or 0)
    if minimum and int(order.get("total_paise") or 0) < minimum:
        gap = (minimum - int(order.get("total_paise") or 0) + 99) // 100
        return reject("below_minimum", f"కనీస ఆర్డర్ ₹{minimum // 100}.", f"The minimum order is ₹{minimum // 100}.",
                      f"ఇంకా ₹{gap} ఐటమ్స్ కలిపి మళ్ళీ పంపండి.", f"Add ₹{gap} more and send it again.")
    items = list(order.get("items") or [])
    if short and len(short) >= len(items):
        alt = ", ".join(alternatives[:3])
        return reject("out_of_stock", "ఈ ఐటమ్స్ ఇప్పుడు స్టాక్‌లో లేవు: " + ", ".join(short[:4]) + ".",
                      "Not in stock right now: " + ", ".join(short[:4]) + ".",
                      (f"ఇవి ఉన్నాయి: {alt}." if alt else "కాసేపాగి మళ్ళీ చూడండి లేదా దగ్గర్లోని షాప్ చూడండి."),
                      (f"In stock instead: {alt}." if alt else "Try again later or a shop nearby."))
    if short:
        return {"action": "owner", "code": "partly_short", "short": short}
    if not paid and not known:  # owner 2026-12-12: a new buyer's cash order -> the shop's one-tap yes / no
        return {"action": "owner", "code": "new_cash", "te": "కొత్త కస్టమర్ క్యాష్ ఆర్డర్ — ఒప్పుకుంటారా? అవును / కాదు",
                "en": "A new buyer's cash order -- accept it? Yes / No"}
    return {"action": "accept", "code": "in_stock_rules_ok"}


_QUESTION = re.compile(r"\?\s*[\"'”’]?\s*$|(?<![\w\u0C00-\u0C7F])(?:ఎలా|ఏమిటి|ఎందుకు|ఏంటి)(?![\u0C00-\u0C7F])|"
                       r"(?<![\u0900-\u097F])(?:कैसे|क्या|क्यों)(?![\u0900-\u097F])|\b(?:how|what|why|ela|enti|emiti|kaise|kya)\b",
                       re.IGNORECASE)


def is_question(text: str) -> bool:
    """A question about a rule, not a rule (this list may only STOP the card)."""
    return bool(_QUESTION.search(str(text or "")))
