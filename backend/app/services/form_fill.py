"""Speak-to-fill (owner 2026-11-16: ONE mic at the bottom of a page; what is said fills the page's boxes).

The phone sends the page's boxes (key, label, kind) and the words the person said. This returns {key: value} for the
boxes the words actually state. Nothing is invented: a box the words do not mention is absent, and every value is
checked against its box (numbers only digits / decimal point, phone = 10 digits, choice = one of its options). The
model only maps words onto boxes; without a model a rule-based pass still fills phone numbers, one number box, and
"name <words>" style statements.
"""
from __future__ import annotations

import json
import re
from typing import Any, Callable, Dict, List, Optional

KINDS = ("text", "number", "phone", "choice")
_DIGIT_WORDS = {"zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
                "eight": "8", "nine": "9", "సున్నా": "0", "ఒకటి": "1", "రెండు": "2", "మూడు": "3", "నాలుగు": "4",
                "ఐదు": "5", "ఆరు": "6", "ఏడు": "7", "ఎనిమిది": "8", "తొమ్మిది": "9"}
_TE_DIGITS = str.maketrans("౦౧౨౩౪౫౬౭౮౯", "0123456789")


def _clean_fields(fields: List[Dict[str, Any]]) -> List[Dict[str, Any]]:
    out = []
    for raw in fields[:40]:
        key = str(raw.get("key") or "")[:60]
        if not key:
            continue
        kind = str(raw.get("kind") or "text")
        if kind == "search":  # the person's own question box (shop finder, page search): never filled
            continue
        out.append({"key": key, "label": str(raw.get("label") or key)[:80], "kind": kind if kind in KINDS else "text",
                    "options": [str(o)[:40] for o in (raw.get("options") or [])][:20]})
    return out


def _digits(text: str) -> str:
    text = text.translate(_TE_DIGITS)
    spoken = " ".join(_DIGIT_WORDS.get(w, w) for w in re.split(r"\s+", text.lower()))
    return re.sub(r"[^0-9]", "", spoken)


def _number(value: Any) -> Optional[str]:
    text = str(value).translate(_TE_DIGITS).replace(",", "").strip()
    match = re.search(r"\d+(?:\.\d+)?", text)
    return match.group(0) if match else None


def _validate(fields: List[Dict[str, Any]], values: Dict[str, Any]) -> Dict[str, str]:
    by_key = {f["key"]: f for f in fields}
    out: Dict[str, str] = {}
    for key, value in values.items():
        field = by_key.get(key)
        if field is None or value is None or str(value).strip() == "":
            continue
        if field["kind"] == "number":
            number = _number(value)
            if number:
                out[key] = number
        elif field["kind"] == "phone":
            digits = _digits(str(value))
            if len(digits) >= 10:
                out[key] = digits[-10:]
        elif field["kind"] == "choice":
            wanted = str(value).strip().lower()
            for option in field["options"]:
                if option.lower() == wanted:
                    out[key] = option
                    break
        else:
            out[key] = str(value).strip()[:200]
    return out


def _rules(fields: List[Dict[str, Any]], text: str) -> Dict[str, Any]:
    values: Dict[str, Any] = {}
    phones = [f for f in fields if f["kind"] == "phone"]
    match = re.search(r"(?<!\d)(?:\d[\s-]?){10,12}(?!\d)", text.translate(_TE_DIGITS))
    if phones and match:
        values[phones[0]["key"]] = match.group(0)
    numbers = [f for f in fields if f["kind"] == "number"]
    if len(numbers) == 1:
        rest = re.sub(r"(?:\d[\s-]?){10,12}", " ", text.translate(_TE_DIGITS))
        found = _number(rest)
        if found:
            values[numbers[0]["key"]] = found
    texts = [f for f in fields if f["kind"] == "text"]
    if len(texts) == 1 and not values:
        values[texts[0]["key"]] = text
    return values


def _whole_sentence(value: str, said: str) -> bool:
    """Owner 2026-12-07 phone video: "ఈ పేజీ దేనికి సంబంధించింది? నా బుకింగ్స్ అంటే ఏంటి?" was put into the page's
    search box. A box value that is the person's whole longer sentence is their question / talk, not a value."""
    def norm(t: str) -> str:
        return re.sub(r"[\s?.!,।]+", " ", str(t)).strip().lower()

    return len(norm(said).split()) >= 5 and norm(value) == norm(said)


# Owner 2026-12-08 ("ఆ బాక్స్ ఫిల్ చేయండి" got "say it in the chat"): when the person asks ASKODOX to fill the page,
# ASKODOX fills it from what it already knows about them and offers a few choices for the rest -- the person only
# says yes / no / stop. The words below only decide whether to ATTACH the person's own records to the model call
# (the model still reads the meaning); they never fill a box by themselves.
_FILL_ASK = re.compile(
    r"(fill|ఫిల్|నింపు|నింపండి|నింపి|నింపేయ|నింపెయ|నింపాలి|पूरा कर|भर\s?(दो|दें|दीजिए|ो)|भरो|भरें|भर दे|"
    r"நிரப்ப|ತುಂಬ|നിറയ്ക്ക|ভরে|भरा|ਭਰ|ભરો|ଭର)", re.IGNORECASE)


def asks_to_fill(text: str) -> bool:
    """Short words that ask ASKODOX to fill the page for them ("ఆ బాక్స్ ఫిల్ చేయండి", "fill it for me")."""
    said = str(text or "").strip()
    return bool(said) and len(said.split()) <= 14 and bool(_FILL_ASK.search(said))


# What a box is about, read from its label (any of the main scripts). Order matters: shop name before person name.
_TOPICS = (
    ("upi", r"upi"),
    ("gstin", r"gst"),
    ("email", r"e-?mail|ఈమెయిల్|ఇమెయిల్|ईमेल"),
    ("phone", r"phone|mobile|ఫోన్|మొబైల్|నంబర్|నెంబర్|फ़ोन|फोन|मोबाइल|नंबर"),
    ("shop_address", r"(shop|business|store|దుకాణ|షాప్|బిజినెస్|వ్యాపార|दुकान|बिज़नेस|व्यापार).*(address|అడ్రస్|చిరునామా|पता)"
                     r"|(address|అడ్రస్|చిరునామా|पता).*(shop|business|దుకాణ|షాప్|బిజినెస్|दुकान)"),
    ("shop_name", r"(shop|business|store|board|దుకాణ|షాప్|బిజినెస్|వ్యాపార|బోర్డు|दुकान|बिज़नेस|व्यापार)"
                  r".*(name|పేరు|नाम)|(name|పేరు|नाम).*(shop|business|store|దుకాణ|షాప్|బిజినెస్|दुकान)"),
    ("shop_kind", r"kind|type|category|రకం|కేటగిరీ|ఏ వ్యాపారం|प्रकार|श्रेणी"),
    ("hours", r"hours|timing|time|సమయం|టైమ్|వేళలు|समय"),
    ("address", r"address|అడ్రస్|చిరునామా|पता"),
    ("town", r"town|city|village|place|ఊరు|పట్టణం|గ్రామం|నగరం|ప్రాంతం|शहर|गांव|गाँव"),
    ("person_name", r"name|పేరు|नाम"),
)
# Boxes ASKODOX never guesses for (only the person's records or words fill them).
# A shop name MAY get name ideas (the owner picks one); a person's name, numbers, ids and addresses never.
_NO_GUESS = {"phone", "upi", "gstin", "email", "person_name", "address", "shop_address"}


def topic_of(label: str, kind: str = "text") -> str:
    if kind == "phone":
        return "phone"
    text = str(label or "").lower()
    for topic, pattern in _TOPICS:
        if re.search(pattern, text):
            return topic
    return ""


def known_facts(profile: Optional[Dict[str, Any]] = None, shops: Optional[List[Dict[str, Any]]] = None,
                memory: Optional[List[Dict[str, Any]]] = None, te: bool = True) -> Dict[str, str]:
    """What ASKODOX already knows about the signed-in person, by topic (their own profile, their shops, what they
    said in chat). Pure: the route reads the records and passes them in."""
    p = profile or {}
    out: Dict[str, str] = {}

    def put(key: str, value: Any) -> None:
        text = str(value or "").strip()
        if text and key not in out:
            out[key] = text[:200]

    name = " ".join(x for x in (str(p.get("name") or "").strip(), str(p.get("last_name") or "").strip()) if x)
    put("person_name", name)
    mobile = re.sub(r"[^0-9]", "", str(p.get("mobile") or ""))
    if len(mobile) >= 10:
        put("phone", mobile[-10:])
    put("email", p.get("email") or p.get("business_email"))
    put("upi", p.get("upi_id"))
    put("gstin", p.get("gstin"))
    put("address", p.get("address"))
    put("shop_address", p.get("business_address"))
    put("shop_name", p.get("business_name"))
    put("shop_kind", p.get("business_subcategory") or p.get("business_category"))
    seller = ((p.get("role_details") or {}).get("seller") or {}) if isinstance(p.get("role_details"), dict) else {}
    put("hours", seller.get("working_hours"))
    for shop in shops or []:
        put("shop_name", shop.get("name"))
        names = (shop.get("kit") or {}).get("names") or []
        if names:
            put("shop_kind", names[0].get("te" if te else "en") or names[0].get("en"))
    for fact in memory or []:
        kind = str(fact.get("kind") or "")
        if kind == "place":
            put("town", fact.get("value"))
    return out


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", str(text or "")).strip().lower()


def _from_records(value: str, known: Dict[str, str]) -> bool:
    v = _norm(value)
    return bool(v) and any(v == _norm(k) or (len(v) >= 3 and v in _norm(k)) for k in known.values())


def from_known(fields: List[Dict[str, Any]], known: Dict[str, str]) -> Dict[str, str]:
    """Empty boxes filled from the person's own records by what the box is about (no model needed)."""
    out: Dict[str, str] = {}
    for f in fields:
        if str(f.get("value") or "").strip():
            continue
        topic = topic_of(f["label"], f["kind"])
        value = known.get(topic) or (known.get("address") if topic == "town" else None)
        if value:
            out[f["key"]] = value
    return _validate(fields, out)


def _clean_guesses(fields: List[Dict[str, Any]], raw: Any, filled: Dict[str, str]) -> Dict[str, List[str]]:
    """At most 3 short choices per EMPTY box; never for names, phone numbers, ids, amounts; a choice box only its
    own options."""
    out: Dict[str, List[str]] = {}
    if not isinstance(raw, dict):
        return out
    by_key = {f["key"]: f for f in fields}
    for key, items in raw.items():
        f = by_key.get(key)
        if f is None or key in filled or str(f.get("value") or "").strip() or f["kind"] in ("phone", "number"):
            continue
        if topic_of(f["label"], f["kind"]) in _NO_GUESS:
            continue
        picks: List[str] = []
        for item in items if isinstance(items, list) else [items]:
            text = str(item or "").strip()[:40]
            if not text or re.search(r"\d{5,}|https?:|www\.|@", text):
                continue
            if f["kind"] == "choice":
                match = next((o for o in f["options"] if o.lower() == text.lower()), None)
                if match is None:
                    continue
                text = match
            if text not in picks:
                picks.append(text)
            if len(picks) == 3:
                break
        if picks:
            out[key] = picks
    return out


_SEARCH = re.compile(r"search|find|వెతుక|వెదుక|ఖోజ|खोज|ढूंढ|ढूँढ", re.IGNORECASE)


def _search_box(fields: List[Dict[str, Any]], key: str) -> bool:
    """A search / find box is the person's own question, never filled from records."""
    f = next((f for f in fields if f["key"] == key), None)
    return bool(f and _SEARCH.search(str(f.get("label") or "")))


# Page-open prefill (no one asked): only the business's own facts. A person's name / phone / address may belong to a
# CUSTOMER or staff box, so those come only as tap chips (Goldfish review 2026-12-08).
_PAGE_OPEN_TOPICS = {"shop_name", "shop_kind", "hours", "town", "shop_address"}
_NOT_MINE = re.compile(
    r"customer|client|staff|worker|supplier|vendor|delivery|recipient|receiver|guest|patient|student|member|"
    r"కస్టమర్|కొనేవ|సిబ్బంది|పనివా|సప్లయ|డెలివరీ|అందుకునే|अतिथि|ग्राहक|कर्मचारी|सप्लायर|डिलीवरी|"
    r"otp|pin\b|code|password|amount|pay|upi|కోడ్|పిన్|మొత్తం|చెల్లింపు|पासवर्ड|कोड|राशि|भुगतान", re.IGNORECASE)


def _page_open_ok(fields: List[Dict[str, Any]], key: str) -> bool:
    f = next((f for f in fields if f["key"] == key), None)
    if f is None or f["kind"] in ("phone", "number"):
        return False
    label = str(f.get("label") or "")
    return (topic_of(label, f["kind"]) in _PAGE_OPEN_TOPICS and not _SEARCH.search(label)
            and not _NOT_MINE.search(label))


def _clean_hints(fields: List[Dict[str, Any]], raw: Any) -> Dict[str, str]:
    """One plain line per empty box (what to write, how much, one example); no links, no phone numbers."""
    if not isinstance(raw, dict):
        return {}
    keys = {f["key"] for f in fields if not str(f.get("value") or "").strip()}
    # Owner phone 2026-12-24: "tell your shop's address" on a buyer's delivery box, because he also has a shop.
    plain_address = {f["key"] for f in fields if topic_of(f["label"], f["kind"]) == "address"}
    out: Dict[str, str] = {}
    for key, line in raw.items():
        text = re.sub(r"\s+", " ", str(line or "")).strip()[:220]
        if key in keys and text and not re.search(r"https?:|www\.|\d{8,}", text):
            if key in plain_address and re.search(r"shop|business|store|షాప్|షాపు|దుకాణ|బిజినెస్|వ్యాపార|दुकान|व्यापार", text, re.I):
                continue
            out[key] = text
    return out


def fill(fields: List[Dict[str, Any]], text: str, *, locale: str = "te",
         phrase: Optional[Callable[[str], str]] = None, want: str = "",
         known: Optional[Dict[str, str]] = None) -> Dict[str, Any]:
    """-> {"values": {key: value}, "used_ai": bool, "intent": values | fill_for_me | question,
    "guesses": {key: [choices]}, "from_records": [keys filled from the person's own records]}.

    [want] "fill" = the person tapped "fill it for me" (no words needed). [known] = the person's own records by topic
    (`known_facts`); only those may fill a box the person did not speak about."""
    clean = _clean_fields(fields)
    for f, raw in zip(clean, [r for r in fields[:40] if str(r.get("key") or "")]):
        f["value"] = str(raw.get("value") or "")[:200]
    said = str(text or "").strip()[:600]
    if want == "records":
        # Owner 2026-12-08: a page opens with boxes the person already answered in the sign-up interview -> put
        # THEIR OWN records in, by what each box is about. No model call (runs on every page open), no guesses.
        known = {k: v for k, v in (known or {}).items() if v}
        records = {k: v for k, v in from_known(clean, known).items() if _page_open_ok(clean, k)}
        return {"values": records, "used_ai": False, "intent": "fill_for_me", "guesses": {},
                "from_records": sorted(records), "hints": {}}
    for_me = want == "fill" or asks_to_fill(said)
    known = {k: v for k, v in (known or {}).items() if v} if for_me else {}
    empty = {"values": {}, "used_ai": False, "intent": "values", "guesses": {}, "from_records": [], "hints": {}}
    if not clean or (not said and not for_me):
        return empty
    values: Dict[str, Any] = {}
    guesses_raw: Any = {}
    hints_raw: Any = {}
    used_ai = False
    intent = "fill_for_me" if for_me else "values"
    if phrase is not None:
        listing = "\n".join(f'- key "{f["key"]}": {f["label"]} ({f["kind"]}'
                            + (f'; one of: {", ".join(f["options"])}' if f["options"] else "")
                            + (f'; now: {f["value"]}' if f["value"] else "; now empty") + ")" for f in clean)
        records = "\n".join(f"- {k}: {v}" for k, v in known.items()) or "- (nothing known yet)"
        prompt = ("A person is on a page of the ASKODOX app with these boxes (language may be Telugu, English, Hindi or "
                  "mixed). Decide what they want and answer with ONE JSON object and nothing else:\n"
                  '{"intent": "values" | "fill_for_me" | "question", "values": {key: value}, '
                  '"guesses": {key: [up to 3 short choices]}, "hints": {key: "what to write"}}\n'
                  "- values: they SAID the values. Map ONLY what they actually said onto the boxes. Never invent a "
                  "value. Numbers as digits only. Phone as 10 digits. Names and items as written by the person.\n"
                  "- fill_for_me: they ask you to fill the boxes for them (or do not know what to write). Fill EMPTY "
                  "boxes ONLY from 'Known about this person' below. For an empty box those facts do not cover, give up "
                  "to 3 short likely choices in \"guesses\" (a choice box: only its own options); never guess a name, "
                  "phone number, id, address or amount. For every EMPTY box also give \"hints\": ONE short spoken "
                  "line in the person's language saying what to write there and how much (a few words / one line / "
                  "only digits), with one example that fits what the box asks. Speak of a shop or business "
                  "only when the box's own label does: a plain address box is where THIS person lives or wants it brought.\n"
                  "- question: they are ASKING something (what this page is, what a word means, how to do a thing); a "
                  "question is never a value and is never copied into a search or text box: values {}.\n"
                  + ("They tapped 'fill it for me'.\n" if want == "fill" else "")
                  + f"Boxes:\n{listing}\nKnown about this person (their own records):\n{records}\n"
                  f"They said: {said or '(nothing)'}")
        try:
            raw = phrase(prompt) or ""
            match = re.search(r"\{.*\}", raw, re.DOTALL)
            parsed = json.loads(match.group(0)) if match else {}
            if isinstance(parsed, dict):
                used_ai = True
                if "intent" in parsed or "values" in parsed:
                    said_intent = str(parsed.get("intent") or "")
                    if said_intent in ("values", "fill_for_me", "question"):
                        intent = "fill_for_me" if for_me and said_intent != "values" else said_intent
                    values = parsed.get("values") if isinstance(parsed.get("values"), dict) else {}
                    guesses_raw = parsed.get("guesses") or {}
                    hints_raw = parsed.get("hints") or {}
                else:
                    values = parsed  # older answer shape: {key: value}
        except Exception:
            values = {}
    if intent == "question":
        return {**empty, "used_ai": used_ai, "intent": "question"}
    checked = _validate(clean, values)
    checked = {k: v for k, v in checked.items() if not _whole_sentence(v, said)}
    if intent == "fill_for_me":
        # Without words, a value must come from the person's own records (the model may not make one up).
        by_key = {f["key"]: f for f in clean}
        checked = {k: v for k, v in checked.items()
                   if not str(by_key[k]["value"]).strip()
                   and (_from_records(v, known) or (by_key[k]["kind"] == "choice"
                                                    and _from_records(v, {"x": " ".join(known.values())})))}
        records = from_known(clean, known)
        checked = {**records, **checked}
        guesses = _clean_guesses(clean, guesses_raw, checked)
        if not used_ai:
            for f in clean:
                if f["kind"] == "choice" and f["options"] and f["key"] not in checked and not f["value"]:
                    guesses.setdefault(f["key"], f["options"][:3])
        return {"values": checked, "used_ai": used_ai, "intent": "fill_for_me", "guesses": guesses,
                "from_records": sorted(checked), "hints": _clean_hints(clean, hints_raw)}
    if not checked and not used_ai:
        checked = _validate(clean, _rules(clean, said))
    return {"values": checked, "used_ai": used_ai, "intent": "values", "guesses": {}, "from_records": [], "hints": {}}
