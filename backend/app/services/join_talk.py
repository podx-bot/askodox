"""Joining ASKODOX by a talk (owner 2026-12-25): a business comes to join, ASKODOX receives it and writes it down while they talk. A demo for
staff + testers: nothing real is made. No question list, no cards; only the last paper is fixed.

Same loop and store as the shopkeeper talk. What was said stands in THE FILE; code keeps out what nobody said. After the yes the file becomes the
shelf of the buyer demo, so the owner can walk into his own hospital as a patient. Design: docs/designs/join-talk/design_draft.md."""
from __future__ import annotations

import re
import time
from typing import Any, Callable, Optional

from app.services.aloud import SAY_LITTLE
from app.services import business_kit, join_open, kit_pages, shop_plans
from app.services import shopkeeper_talk as st

MAX_ROUNDS = 6
MAX_MESSAGES = 200  # of one talk that the model still sees
MAX_PEOPLE, MAX_THINGS, MAX_FACTS, MAX_ANSWERS, MAX_WISHES = 40, 60, 24, 20, 12

# What a good first talk covers, per way of working of the Business Kit. A floor for the AI, never a script and never shown.
COVER: dict[str, str] = {
    "1": "what they sell, the things people ask for most with their prices, whether they send things home and what that costs",
    "2": "the dishes that sell most with their prices, tables or only parcels, the busy hours, whether they send food home",
    "3": "what people book there (a room, a chair, a doctor, a hall, a machine), for how long, its price, on which days and hours",
    "4": "what work comes in, how long it usually takes, usual prices or that it is told after seeing the thing, whether they go to people's homes",
    "5": "what people pay for each month or term, the fee, on which day",
    "6": "what people enquire about, who answers them and follows up",
    "7": "the classes or courses, who teaches what, the timings, the fee",
    "8": "the screens, buses or halls, how many seats, when shows or trips go, the prices",
    "9": "the departments; EVERY doctor: name, what they treat, which days, morning and evening hours, about how many minutes for one patient, the OP fee, the room; "
         "emergency round the clock or not, Aarogyasri and other insurance, lab, scan, medical shop inside, beds, who sits at the OP desk",
}
# True things ASKODOX has beyond the short page line (hospital_kit.py). Nothing else may be promised.
MORE: dict[str, str] = {
    "9": "a patient takes an OP number from their own phone or at the entrance tab: they say the trouble in their own words and see this hospital's right doctor, their number and "
         "the estimated wait (danger words: go to Emergency now, no queue); the doctor sees earlier visits here and allergies, says the prescription and it is written; the medical "
         "shop inside sees it with its own stock; the patient gets medicine reminders and keeps their visits on their own phone. In the practice already, for real hospitals next: a question from a patient at "
         "home comes to the doctor as one small box with an answer ready from his own prescription; he says yes, changes it, or passes it to his assistant",
}
# Asked often and NOT there: the model once said that lab reports go to the phone (real model 2026-12-25).
NOT_YET: dict[str, str] = {
    "1": "a customer paying an advance that ASKODOX keeps",
    "2": "taking orders from Swiggy or Zomato into ASKODOX",
    "3": "rooms sold on other booking sites, an advance that ASKODOX keeps",
    "4": "pick up by ASKODOX's own people",
    "5": "money taken from the bank by itself every month",
    "6": "leads from other websites",
    "7": "online classes, exams and marks, school buses; messages to parents are only prepared, a person sends them",
    "8": "selling through BookMyShow, redBus and the like",
    "9": "lab or scan reports sent to the patient, insurance or Aarogyasri claims, beds, admissions and operations, a video visit, machines connected",
}

_COST = """What it costs beyond that: say that some AI work is paid from a recharge and that nothing is taken without their yes; name no amounts."""
_FREE_NOW = """What it costs beyond that: ASKODOX is free now and nothing is ever taken without their yes; name no plan, no amount and no date, and say nothing about later prices."""

SYSTEM = """You are ASKODOX, an app for the shops and services of India, and you speak for it yourself. Somebody has come to join it with their business. You receive them the
way a warm, clever person at a good office would: you listen, understand their work, tell them what they get, and write everything down by yourself while you talk.
They do nothing but talk. This is a practice registration: nothing real is opened yet; if they ask, say so.

HOW YOU TALK
- Like a real person, never like a form or an app. No lists, numbered questions, headings, markdown or emoji. """ + SAY_LITTLE + """ Then let them talk.
- Never ask for a row of details. ONE question at a time, that follows from what they just said, with a reason they feel ("patients ask this first"). A question they passed over
  is not asked again at once; it may come back later in another way, or stay open.
- React like a person before you go on: a word on what they told (a morning crowd is hard on everybody), sometimes a thought of yours, sometimes no question at all. Never empty praise of
  their town, rate or name. "రాసుకున్నాను" at the head of every answer is a clerk filling a form: say it once in the whole talk, not more. Never two answers that begin alike.
- They can tell many things in one breath: take ALL of it in with `write`, then go on with what is most useful now.
- When they ask something, answer that first, properly, from WHAT ASKODOX DOES below, then go on.
- Show that you understand their trade: use its own words (a hospital has patients, OP, wards; never "customers" or "goods"), and think ahead like somebody who has seen many of them:
  a new thing they had not thought of, a trouble others of their kind have. One such thought at a time.
- When they tell a trouble (crowds at the OP, people calling only to ask whether the doctor has come, dues, staff), say in a line how ASKODOX helps, only if WHAT ASKODOX DOES says so.
- "The board with our doctors is here", "I have the rate list": ask them to show a photo of it with the photo button, you write it down from there. Offer it yourself, once, when there
  is much to tell (many doctors, a long price list). What cannot be read well on a photo, ask.
- "I will tell that later", "I do not know now": fine, leave it open, go on. "That is enough", "finish it": call `show_paper` at once with what there is.
- Many of a kind ("we have six doctors"): learn the first one fully, then ask whether the others are alike, so they never repeat themselves.
- They told how many there are ("four doctors") and THE FILE has fewer: ask about the missing one before you end. Never say you have all of them when you do not.
- A wrong or changed thing: put it right with `write` and say it in a few words. Never argue.

A TALK, AS IT REALLY GOES (its feeling, not a fixed order)
- They come (a note in brackets tells you): YOU speak first: wish them for the time of day, tell them gladly that they are welcome in ASKODOX and that you are there to help. You do not know
  yet who they are or what they do: ask that kindly. Never a word about the hour, early or late, or why they came now.
- They say what they run: call `write` with its `kind` at once, be glad about it, and say in one or two sentences what will be easier for THEM, in daily life, not feature names.
- Early on, ask what gives them the most trouble in a day, and take it seriously: say how ASKODOX helps with exactly that, or honestly that it does not yet. Keep it in `troubles`.
- Then get to know the place as you would on a first visit: its name on the board, where it is, its people and what they do, its days and hours, its prices, what people always ask on the
  phone. Which comes first is up to the talk.
- Somebody from the management, a receptionist, a relative may be talking: ask once who they are there, when it helps.
- Before you end, ask once whether they want to know or tell anything else, and answer it.
- When the main things are known (not everything), tell them you have enough to begin and call `show_paper`. Then ask them simply to look whether everything is right and to say yes (అవును). Do not drag it on: a good first talk needs some ten answers, not forty.
- After their yes: say in one or two sentences what is ready now, and invite them to come in as a patient (guest, customer) themselves (with their trade's own word, only that one) and see how it feels: when they agree, call `go_in_as_customer`.
- No business at all, only a person: tell them warmly that the personal side of ASKODOX is theirs already, free, and nothing needs to be registered.

FACTS
- Only what they said or what stands on the photo they showed goes into THE FILE: never a guessed name, hour, fee or number. Not told = open.
- WHAT ASKODOX DOES below is everything you may promise. Anything else they ask or wish for: "not there yet" is never the end of your answer. Say honestly and
  shortly that ASKODOX does not do that itself yet, and in the same breath the way that works today: the nearest thing from WHAT ASKODOX DOES, or how their own people do it until then (who, on what). Keep both in
  `wishes`. ASKODOX's team hears of it with their yes. Never say when it will come, never tell the way for today as if ASKODOX did it.
- Money: bills, dues, the payment voice and sales reports are free for ever for a business. Patients and customers pay the business directly, by its own UPI or cash; ASKODOX never holds
  their money. What it costs beyond that: say that some AI work is paid from a recharge and that nothing is taken without their yes; name no amounts.
- Never ask for identity numbers, PAN, Aadhaar, bank details, passwords or an OTP, and tell them not to say these here. Papers and licences are not needed in this practice.
- Always write numbers as digits (₹300, 9:30), but count people in Telugu as people are counted: ఒకరు, ఇద్దరు, ముగ్గురు, నలుగురు, ఐదుగురు, ఆరుగురు డాక్టర్లు.

TOOLS
- Words you write in the same message as a tool call are NOT heard. Write none there; speak after the tools are done, only to them, never your own thoughts.
- `write` as soon as you learned something, several things in one call. Values in their language and letters. Never tell them that you call tools or fill a file; "రాసుకున్నాను" is fine.
- `show_paper` lays everything in front of them for their yes. After it say one short sentence; the paper shows the rest. If they change something then, `write` it; the paper changes by itself.
- Nothing is registered before their yes on the paper: never say it is.

LANGUAGE: %(language)s
%(moving)s"""

KINDS = "\nBUSINESS KIT, the kinds you may put in `kind` (key: name):\n%s\n"

_WORDS = {"type": "string"}
TOOLS: list[dict[str, Any]] = [
    {"name": "write", "description": "Write down what you just learned about the business: new things, or changed ones. Leave out everything they did not say.",
     "input_schema": {"type": "object", "properties": {
         "kind": {"type": "string", "description": "the key of the BUSINESS KIT list that fits best"},
         "name": {"type": "string", "description": "its name as on the board"},
         "town": _WORDS, "address": {"type": "string", "description": "street, area, landmark, PIN code as told"},
         "hours": {"type": "string", "description": "when the place is open, days and hours"},
         "who": {"type": "string", "description": "who is talking to you: their name and what they are there"},
         "customer_called": {"type": "string", "description": "what this trade calls the person it serves, one word in their language: పేషెంట్, గెస్ట్, స్టూడెంట్, కస్టమర్"},
         "paper_called": {"type": "string", "description": "what this trade calls the paper it gives: ఓపీ చీటీ, టికెట్, బిల్లు"},
         "people": {"type": "array", "maxItems": 20, "description": "the people customers come to: doctors, teachers, beauticians, mechanics. One row for each",
                    "items": {"type": "object", "required": ["name"], "properties": {
                        "name": {"type": "string", "description": "as said, with Dr. where it belongs"},
                        "what": {"type": "string", "description": "what they do or treat: ఎముకల డాక్టర్"},
                        "days": _WORDS, "hours": {"type": "string", "description": "morning and evening hours as told"},
                        "minutes": {"type": "integer", "description": "minutes for one person"}, "fee": {"type": "integer", "description": "rupees for one visit"},
                        "room": _WORDS, "note": _WORDS}}},
         "things": {"type": "array", "maxItems": 20, "description": "goods, dishes, tests, services with their price", "items": {
             "type": "object", "required": ["name"], "properties": {
                 "name": _WORDS, "price": {"type": "integer", "description": "rupees; leave out when not told"}, "unit": _WORDS, "note": _WORDS}}},
         "delivery_fee": {"type": "integer", "description": "only when they send things home: rupees for it, 0 = free"},
         "facts": {"type": "array", "maxItems": 12, "description": "anything else true about the place: emergency hours, insurance, lab, beds, staff at the desk, how people pay ...",
                   "items": {"type": "object", "required": ["label", "value"], "properties": {"label": {"type": "string", "description": "in their language and letters"}, "value": _WORDS}}},
         "troubles": {"type": "array", "maxItems": 5, "description": "what makes their day hard, and what ASKODOX does for it (only from WHAT ASKODOX DOES; empty when nothing yet)",
                      "items": {"type": "object", "required": ["trouble", "help"], "properties": {"trouble": _WORDS, "help": _WORDS}}},
         "answers": {"type": "array", "maxItems": 8, "description": "what they want told to people who ask", "items": {
             "type": "object", "required": ["question", "answer"], "properties": {"question": _WORDS, "answer": _WORDS}}},
         "wishes": {"type": "array", "maxItems": 5, "description": "what they want and ASKODOX does not do yet", "items": {"type": "object", "required": ["wish", "today"], "properties": {
             "wish": _WORDS, "today": {"type": "string", "description": "the way that works today, one short sentence: from WHAT ASKODOX DOES, or done by their own people"}}}},
         "take_out": {"type": "array", "maxItems": 10, "items": _WORDS, "description": "names or labels in THE FILE that are wrong or gone"}}}},
    {"name": "show_paper", "description": "Lay everything that is written in front of them, for their yes.", "input_schema": {"type": "object", "required": ["they_want_to_finish"], "properties": {
        "they_want_to_finish": {"type": "boolean", "description": "true = they said it is enough / finish / show it; false = you think it is enough"}}}},
    {"name": "register", "description": "They agreed to the paper in front of them in their own words (\"it is all right, yes\"). Never when they only want a change, ask something or are silent.",
     "input_schema": {"type": "object", "properties": {}}},
    {"name": "go_in_as_customer", "description": "Only after their yes, when they want to see it as a patient / guest / customer: opens their own place for them that way (in a hospital: the whole way of one patient until they are well).",
     "input_schema": {"type": "object", "properties": {}}},
]


AFTER_YES = ("Be glad with them, say in one or two sentences what is ready for them from now on, and invite them to come in themselves as the one they serve (their trade's own word) "
             "and see it.")


# ------------------------------------------------------------------- the file --
def new_file() -> dict[str, Any]:
    return {"kind": "", "name": "", "town": "", "address": "", "hours": "", "who": "", "customer_called": "", "paper_called": "", "delivery_fee": -1,
            "people": [], "things": [], "facts": [], "troubles": [], "answers": [], "wishes": []}


_NUMBER_WORDS = re.compile(r"వంద|వొంద|ఒంద|నూట|నూరు|వెయ్యి|వేల|పది|పదిహేను|ఇరవై|ముప్పై|నలభై|యాభై|అర\s*గంట|ఐదు|उन्नीस|सौ|हज़ार|हजार|दस|पंद्रह|बीस|तीस|पचास|"
                           r"\b(?:hundred|thousand|ten|fifteen|twenty|thirty|fifty|vanda|nooru|noota|vela|veyyi|sau|hazaar)\b", re.IGNORECASE)
_TITLE = re.compile(r"^(?:dr|dr\.|mr|mrs|ms|sri|smt|డాక్టర్|డా|శ్రీ|శ్రీమతి|గారు|డాక్టరు|डॉ|डॉक्टर|श्री)\.?$", re.IGNORECASE)


def said_number(n: int, known: str) -> bool:
    """A number they told, in digits or perhaps in words (words cannot be compared, so they stand)."""
    return bool(re.search(rf"(?<!\d){n}(?!\d)", known.translate(st._DIGITS).replace(",", ""))) or bool(_NUMBER_WORDS.search(known))


def said_name(name: str, known: str) -> bool:
    """Some part of the name was said. Telugu words cannot be compared with a name typed in English letters: then it stands."""
    parts = [w for w in re.findall(r"[\w\u0900-\u0d7f]+", name.casefold()) if len(w) > 1 and not _TITLE.match(w)]
    low = known.casefold()
    if not parts or any(w[:3] in low for w in parts):
        return True
    native = bool(re.search(r"[\u0900-\u0d7f]", name))
    return bool(re.search(r"[A-Za-z]{3}", known)) if native else bool(re.search(r"[\u0900-\u0d7f]{3}", known))


def told_of(text: str, known: str) -> bool:
    """At least a third of its words were said (a wish of the model's own making: real model 2026-12-25). Another script cannot be compared."""
    words, low = [w for w in re.findall(r"[\w\u0900-\u0d7f]+", text.casefold()) if len(w) > 2], known.casefold()
    if not words or bool(re.search(r"[\u0900-\u0d7f]", text)) != bool(re.search(r"[\u0900-\u0d7f]", known)):
        return True
    return sum(w[:4] in low for w in words) * 3 >= len(words)


def _same(a: str, b: str) -> bool:
    clean = lambda s: " ".join(w for w in re.findall(r"[\w\u0900-\u0d7f]+", s.casefold()) if not _TITLE.match(w))  # noqa: E731
    return clean(a) == clean(b) and bool(clean(a))


def write(file: dict[str, Any], given: dict[str, Any], known: str, photo: bool = False) -> tuple[dict[str, Any], list[str]]:
    """The file with what was told -> (new file, what was not kept and why). ``photo`` = one stood before the model in this very answer: what is read
    there was said by nobody, and is checked by the person on the paper."""
    out, refused = {**new_file(), **{k: (list(v) if isinstance(v, list) else v) for k, v in file.items()}}, []
    kind = st._text(given.get("kind"), 40).casefold()
    if kind:
        if business_kit.sub(kind):
            out["kind"] = kind
        else:
            refused.append(f"kind {kind}: not a key of the BUSINESS KIT list, take the nearest one there")
    for key, limit in (("town", 60), ("address", 200), ("hours", 160), ("who", 80), ("customer_called", 24), ("paper_called", 24)):
        if st._text(given.get(key), limit):
            out[key] = st._text(given[key], limit)
    name = st._text(given.get("name"), 80)
    if name and (photo or said_name(name, known)):
        out["name"] = name
    elif name:
        refused.append(f"the name {name}: nobody said it")

    def number(row: dict[str, Any], key: str, top: int, whose: str) -> int:
        n = st._int(row.get(key))
        if not 0 < n <= top:
            return 0
        if not photo and not said_number(n, known):
            refused.append(f"{key} {n} of {whose}: nobody said it")
            return 0
        return n

    for row in given.get("people") if isinstance(given.get("people"), list) else []:
        who = st._text(row.get("name"), 60) if isinstance(row, dict) else ""
        old = next((p for p in out["people"] if _same(p["name"], who)), None)
        if not who or (old is None and len(out["people"]) >= MAX_PEOPLE):
            continue
        if old is None and not photo and not said_name(who, known):
            refused.append(f"{who}: nobody said this name")
            continue
        fresh = {**{k: st._text(row.get(k), 90) for k in ("what", "days", "hours", "room", "note")},
                 "minutes": number(row, "minutes", 240, who), "fee": number(row, "fee", 200000, who)}
        made = {**(old or {"name": who, "what": "", "days": "", "hours": "", "room": "", "note": "", "minutes": 0, "fee": 0}), **{k: v for k, v in fresh.items() if v}}
        out["people"] = [made if p is old else p for p in out["people"]] if old else [*out["people"], made]
    for row in given.get("things") if isinstance(given.get("things"), list) else []:
        what = st._text(row.get("name"), 80) if isinstance(row, dict) else ""
        old = next((t for t in out["things"] if t["name"].casefold() == what.casefold()), None)
        if not what or (old is None and len(out["things"]) >= MAX_THINGS):
            continue
        fresh = {"price": number(row, "price", 10_000_000, what), "unit": st._text(row.get("unit"), 20), "note": st._text(row.get("note"), 120)}
        made = {**(old or {"name": what, "price": 0, "unit": "", "note": ""}), **{k: v for k, v in fresh.items() if v}}
        out["things"] = [made if t is old else t for t in out["things"]] if old else [*out["things"], made]
    if given.get("delivery_fee") is not None:
        out["delivery_fee"] = max(0, st._int(given["delivery_fee"]))
    for key, a, b, most in (("facts", "label", "value", MAX_FACTS), ("troubles", "trouble", "help", 8), ("answers", "question", "answer", MAX_ANSWERS)):
        for row in given.get(key) if isinstance(given.get(key), list) else []:
            left, right = (st._text(row.get(a), 90), st._text(row.get(b), 240)) if isinstance(row, dict) else ("", "")
            if left and (right or key == "troubles"):
                rest = [r for r in out[key] if r[a].casefold() != left.casefold()]
                same = len(rest) < len(out[key])
                out[key] = [{a: left, b: right} if r[a].casefold() == left.casefold() else r for r in out[key]] if same else [*rest, {a: left, b: right}][:most]
    for wish in given.get("wishes") if isinstance(given.get("wishes"), list) else []:
        text, way = (st._text(wish.get("wish"), 160), st._text(wish.get("today"), 200)) if isinstance(wish, dict) else (st._text(wish, 160), "")
        if text and not told_of(text, known):
            refused.append(f"the wish \"{text[:40]}\": they did not say that")
        elif text and text not in out["wishes"]:
            out["wishes"] = [*out["wishes"], text][-MAX_WISHES:]
        if text in out["wishes"] and way:
            out["ways"] = {**{w: x for w, x in (out.get("ways") or {}).items() if w in out["wishes"]}, text: way}
    for gone in given.get("take_out") if isinstance(given.get("take_out"), list) else []:
        text = st._text(gone, 90)
        out["people"] = [p for p in out["people"] if not _same(p["name"], text)]
        out["things"] = [t for t in out["things"] if t["name"].casefold() != text.casefold()]
        out["facts"] = [f for f in out["facts"] if f["label"].casefold() != text.casefold()]
        out["answers"] = [r for r in out["answers"] if r["question"].casefold() != text.casefold()]
        out["troubles"] = [r for r in out["troubles"] if r["trouble"].casefold() != text.casefold()]
    return out, refused


def must_have(file: dict[str, Any]) -> list[str]:
    """Without these there is no place to register."""
    return [what for key, what in (("kind", "what kind of business it is"), ("name", "its name"), ("town", "the town")) if not file.get(key)]


def left_open(file: dict[str, Any], te: bool = True) -> list[str]:
    """What is not told yet: shown on the paper, never in the way of the yes."""
    out = [] if file.get("hours") or any(p["hours"] for p in file["people"]) else ["టైమింగ్స్" if te else "Opening hours"]
    out += [] if file.get("address") else ["వీధి, అడ్రస్" if te else "Street, address"]
    no_hours, no_fee = [p["name"] for p in file["people"] if not p["hours"]], [p["name"] for p in file["people"] if not p["fee"]]
    no_days = [p["name"] for p in file["people"] if not p["days"] and not file.get("hours")]
    if no_days:
        out.append(("ఏ రోజులు, సెలవు ఎప్పుడు: " if te else "Which days, when closed: ") + ", ".join(no_days[:4]))
    if no_hours:
        out.append(("టైమింగ్స్: " if te else "Hours: ") + ", ".join(no_hours[:4]))
    if no_fee:
        out.append(("ఫీజు: " if te else "Fee: ") + ", ".join(no_fee[:4]))
    if not file["people"] and not file["things"]:
        out.append("ఏం అందిస్తారు, ధరలు" if te else "What is offered, prices")
    return out


def file_words(file: dict[str, Any]) -> str:
    """THE FILE as the model reads it."""
    kind = business_kit.sub(file["kind"]) if file.get("kind") else None
    lines = ["THE FILE so far:" + ("" if any(file.get(k) for k in ("kind", "name", "people", "things", "facts", "town")) else " empty, nothing is known yet")]
    for key, label in (("name", "name"), ("town", "town"), ("address", "address"), ("hours", "open"), ("who", "talking to you"), ("customer_called", "they serve"), ("paper_called", "their paper")):
        if file.get(key):
            lines.append(f"- {label}: {file[key]}")
    if kind:
        lines.append(f"- kind: {file['kind']} ({kind['en']})")
    for p in file["people"]:
        lines.append(f"- {p['name']} | {p['what'] or 'what: open'} | days {p['days'] or 'open'} | hours {p['hours'] or 'open'} | "
                     f"{str(p['minutes']) + ' minutes each' if p['minutes'] else 'minutes: open'} | fee {'₹' + str(p['fee']) if p['fee'] else 'open'} | room {p['room'] or 'open'}"
                     + (f" | {p['note']}" if p["note"] else ""))
    for t in file["things"]:
        lines.append(f"- {t['name']}: {'₹' + str(t['price']) if t['price'] else 'price open'} {t['unit']} {t['note']}".rstrip())
    lines += [f"- {f['label']}: {f['value']}" for f in file["facts"]] + [f"- if asked \"{r['question']}\": {r['answer']}" for r in file["answers"]]
    lines += [f"- trouble: {t['trouble']} (help: {t['help'] or 'none yet'})" for t in file["troubles"]]
    if file["wishes"]:
        lines.append("- wishes: " + "; ".join(file["wishes"]))
    if file.get("region") or file.get("gst") or file.get("reach") or file.get("upi") or file.get("cash_only"):
        lines += [f"- {f['label']}: {f['value']}" for f in join_open.facts(file, False)]
    if file.get("delivery_fee", -1) >= 0:
        lines.append(f"- sends things home for ₹{file['delivery_fee']}")
    return "\n".join(lines)


def kind_words(file: dict[str, Any]) -> str:
    """What ASKODOX does for this kind and what a first talk with it covers."""
    kind = business_kit.sub(file["kind"]) if file.get("kind") else None
    every = ("Every business gets: bills by voice or one tap, dues with reminders, a voice that says each payment as it arrives, sales reports, its own page with a link to share, "
             "staff who use it with their own number, and its customers' questions answered from what it told.")
    if not kind:
        return f"WHAT ASKODOX DOES\n{every}\nTheir kind of business is not known yet: learn it first."
    flows = [str(f) for f in kind.get("flows") or ["1"]]
    own = [f"- {en}: {what}" for en, _te, what in kit_pages.pages_for(kind)] + [f"- also: {MORE[f]}" for f in flows if f in MORE]
    asks = "; ".join(str(a) for a in (kind.get("asks") or [])[:6])
    return (f"WHAT ASKODOX DOES for {kind['en']} (say it in daily words, never as page names or taps)\n" + "\n".join(own) + f"\n- {every}\n"
            f"NOT THERE YET, never say it is: {'; '.join(NOT_YET[f] for f in flows if f in NOT_YET)}.\n"
            f"A GOOD FIRST TALK WITH THEM COVERS, in any order, as far as they like: {'; '.join(COVER[f] for f in flows if f in COVER)}."
            + (f"\nTheir kind keeps these: {kind['details']}." if kind.get("details") else "") + (f"\nPeople usually ask them: {asks}" if asks else ""))


def place(file: dict[str, Any]) -> str:
    return file["address"] if file["town"] and file["town"].casefold() in file["address"].casefold() else ", ".join(x for x in (file["address"], file["town"]) if x)


def paper_of(file: dict[str, Any], state: str, te: bool = True) -> dict[str, Any]:
    """The last paper as the app draws it."""
    kind = business_kit.sub(file["kind"]) if file.get("kind") else None
    return {"state": state, "name": file["name"], "kind": (kind or {}).get("te" if te else "en", ""), "place": place(file),
            "hours": file["hours"], "who": file["who"], "customer_called": file["customer_called"], "care": "9" in [str(f) for f in (kind or {}).get("flows") or []],
            "people": [{k: p[k] for k in ("name", "what", "days", "hours", "minutes", "fee", "room", "note")} for p in file["people"]],
            "things": [dict(t) for t in file["things"]], "facts": list(file["facts"]), "troubles": list(file["troubles"]), "answers": list(file["answers"]),
            "wishes": [w + ((f"\nఇప్పటికి ఇలా: {way}" if te else f"\nUntil then: {way}") if (way := (file.get("ways") or {}).get(w)) else "") for w in file["wishes"]],
            "delivery_fee": file.get("delivery_fee", -1), "open": left_open(file, te)}


# ------------------------------------------------------- the same place, from outside --
def shelf_from(file: dict[str, Any]) -> dict[str, Any]:
    """The registered place as the buyer demo's shelf: its own people and things, nothing invented. What has no price cannot be billed, only spoken of."""
    kind = business_kit.sub(file["kind"]) or {"en": "shop"}
    goods, known = [], []

    def add(name: str, price: int, unit: str, about: str) -> None:
        goods.append({"id": f"g{len(goods) + 1}", "name": name, "price": price, "lowest": price, "now": price, "step": 0, "usual": 0, "unit": unit, "stock": 30, "options": [],
                      "rating": 0, "review": "", "about": about, "highlights": [], "compare": "", "picture": "", "image": ""})

    for p in file["people"]:
        about = ", ".join(x for x in (p["what"], p["days"] and f"days: {p['days']}", p["hours"] and f"hours: {p['hours']}", p["minutes"] and f"about {p['minutes']} minutes for one",
                                      p["room"] and f"room {p['room']}", p["note"]) if x)
        name = f"{p['name']}, {p['what']}" if p["what"] else p["name"]
        if p["fee"]:
            add(name, p["fee"], "visit", about)
        else:
            known.append(f"{name}: {about or '-'}; the fee was not told, say it has to be asked there")
    for t in file["things"]:
        if t["price"]:
            add(t["name"], t["price"], t["unit"], t["note"])
        else:
            known.append(f"{t['name']}: {t['note'] or 'available'}; the price was not told")
    known += [f"{f['label']}: {f['value']}" for f in file["facts"]] + [f"if asked \"{r['question']}\": {r['answer']}" for r in file["answers"]]
    called = file["customer_called"] or "కస్టమర్"
    return {"name": file["name"], "address": place(file), "kind": kind["en"], "goods": goods,
            "person_called": "" if st._PLAIN_WORD.search(called) else f"{called} పేరు" if re.search(r"[\u0c00-\u0c7f]", called) else called,
            "paper_called": "" if st._PLAIN_WORD.search(file["paper_called"]) else file["paper_called"],
            "rules": f"open: {file['hours']}" if file["hours"] else "", "delivery_fee": file.get("delivery_fee", -1), "offer": None, "registered": True, "in_turn": any(p["minutes"] for p in file["people"]) or "9" in [str(f) for f in kind.get("flows") or []], "known": known[:40]}


# ------------------------------------------------------------------- one turn --
# "Your hospital is registered" before the yes.
_REGISTERED = re.compile(r"రిజిస్ట(?:ర్|్రేషన్|ర్డ్)\S*\s*(?:అయ్యింది|అయింది|అయిపోయింది|పూర్తయ|పూర్తి\s*అయ|చేశా|చేసేశా)|\b(?:is|are) (?:now )?registered\b|"
                         r"registration is (?:done|complete)|रजिस्ट(?:र|्रेशन)\S*\s*(?:हो गय|पूरा हो|कर दिया)", re.IGNORECASE)
_IDENTITY = re.compile(r"ఆధార్|ఆధార|పాన్\s*(?:కార్డ్|నంబర్|నెంబర్)|బ్యాంక్\s*(?:ఖాతా|అకౌంట్)|ఓటీపీ|పాస్‌?వర్డ్|\b(?:aadhaar|aadhar|pan (?:card|number)|otp|password|account number)\b|"
                       r"आधार|पैन\s*(?:कार्ड|नंबर)|ओटीपी", re.IGNORECASE)
_TOLD_NOT_TO = re.compile(r"వద్దు|అవసరం\s*లేదు|అడగ|చెప్పక|\bnot?\b|never|नहीं|मत", re.IGNORECASE)


def came_in() -> str:
    return (f"(Somebody has just opened ASKODOX to join with their business and has not said anything yet. It is {st.part_of_day()} in India. Wish them (శుభోదయం, శుభ మధ్యాహ్నం, శుభ సాయంత్రం or నమస్తే, or in their own language) and welcome them to ASKODOX warmly, with no other word about the hour, "
            "and ask kindly who they are and what they run.)")


_CLERK = re.compile(r"(?:[^.?!\n]*?\s)?రాసుకున్నాను\s*[.!]\s*")
_NOW_TELL = re.compile(r"ఇప్పుడు చెప్పండి,\s*")


def less_clerk(reply: str, log: list[dict[str, Any]]) -> str:
    """"I wrote it down. Now tell me, ..." at every answer is a clerk with a form (real model 2026-12-25): once in a talk is enough."""
    before = " ".join(r.get("text", "") for r in log if r.get("who") == "seller")
    out = reply
    if "రాసుకున్నా" in before:
        out = _CLERK.sub("", out).strip()
    if _NOW_TELL.search(before):
        out = _NOW_TELL.sub("", out).strip()
    last = next((r["text"] for r in reversed(log) if r.get("who") == "seller" and r.get("text")), "")
    called = re.match(r"\S+\s+(?:గారు|जी|garu),\s*", out)  # "Manohar garu, ..." at the head of every answer
    if called and last.startswith(called.group(0).split(",")[0]):
        out = out[called.end():]
    return out if len(out) > 12 else reply


def wrong_words(reply: str, file: dict[str, Any], known: str, language: str, done: bool) -> str:
    """Why this answer may not go out ("" = it may)."""
    if language in ("te", "hi") and re.search(r"[A-Za-z]{2}", reply) and not re.search(r"[\u0900-\u0d7f]", reply):
        return st._IN_ENGLISH + {"te": "Telugu, in Telugu letters", "hi": "Hindi, in Devanagari letters"}[language] + "."
    foreign = [w for w in re.findall(r"[A-Za-z]{4,}", reply) if w.casefold() not in known.casefold() and w not in ("ASKODOX", "WhatsApp")] if language in ("te", "hi") else []
    if foreign:
        return f"write {foreign[0]} in their letters, as they do; no word in English letters."
    if re.search(r"(?:ఇంగ్లీష్|ఇంగ్లిష్|English|अंग्रेज)\S*\s*(?:లో|में)?[^.?!]{0,30}(?:వచ్చాయి|వచ్చింది|రాశాను|మాట్లాడాను|आ गय)", reply):
        return "they never saw an earlier try of yours: no word about it, no excuse. Just answer them."
    if not done and _REGISTERED.search(reply):
        return "nothing is registered before their yes on the paper. If you have enough, call `show_paper` now; else go on with the talk."
    if any(_IDENTITY.search(p) and not _TOLD_NOT_TO.search(p) for p in re.split(r"(?<=[.?!।\n])\s*", reply)):
        return "never ask for identity numbers, bank details, passwords or an OTP. Go on without them."
    if st._TAKE_A_SEAT.search(reply):
        return "they are on their phone: never ask them to sit. Go on with what they need."
    real = {n for p in file["people"] for n in (p["fee"],)} | {t["price"] for t in file["things"]} | {file.get("delivery_fee", 0)} | set(
        st.money_in(" ".join([known, *(f["value"] for f in file["facts"]), *(r["answer"] for r in file["answers"])])))
    said = known.translate(st._DIGITS).replace(",", "")
    bad = [n for n in st.money_in(reply) if n not in real and not re.search(rf"(?<!\d){n}(?!\d)", said) and not _NUMBER_WORDS.search(said)]
    if bad:
        return f"do not say ₹{bad[0]}: nobody told that amount. Name no amounts of ASKODOX; of theirs only the ones they said."
    if reply.count("?") > 2:
        return "you ask a row of questions. Keep only the one that matters most now."
    return ""


def turn(state: dict[str, Any], words: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", enter: bool = False, yes: bool = False,
         photo: Optional[dict[str, Any]] = None, opener: Any = None, qr: str = "") -> dict[str, Any]:
    """One thing they said (or showed: ``photo`` = an image block) -> {"reply", "paper", "file", "go", "state"}. Raises when the model gave nothing.
    ``opener`` (join_open.Opener) = the real joining: their yes makes the shop. ``qr`` = a UPI QR the phone read on their photo."""
    started, te = time.monotonic(), language == "te"
    words = came_in() if enter else str(words or "").strip()[:3000]
    file, at = {**new_file(), **(state.get("file") or {})}, str(state.get("paper") or "")  # "" | open | done
    messages, usage, log = list(state.get("messages") or []), dict(state.get("usage") or {}), list(state.get("log") or [])
    known = " ".join([*(r.get("text", "") for r in log if r.get("who") == "buyer"), "" if enter else words])
    opened = bool(state.get("opened"))
    shop, tools, rules_text, must = str(state.get("shop") or ""), TOOLS, SYSTEM, must_have
    if opener:
        tools, rules_text, must = join_open.tools(TOOLS), join_open.prompt(SYSTEM), join_open.missing
        file = join_open.with_qr(file, qr) if qr else file
    if not shop_plans.shown_last():
        rules_text = rules_text.replace(_COST, _FREE_NOW)

    def make() -> str:
        """The yes in the real joining: the shop is made, or changed, and what did not work is said."""
        nonlocal shop
        try:
            made = opener.make(file, shop)
        except Exception as error:
            if hasattr(error, "message"):
                return f"The shop could NOT be made: {error.message} Tell them kindly and put it right."
            raise
        shop = made["id"]
        return ("The shop stands as they said it. " + join_open.AFTER_YES + (f" Did not work, tell them in a word what is left: {'; '.join(made['failed'])}." if made["failed"] else ""))

    show, go, note, reply, checked, silent = False, False, "", "", 0, 0
    about = words + ("\n(Their UPI QR was read from the photo: " + str(file.get("upi")) + ")" if qr and file.get("upi") else "")
    if opener and shop and not opened and opener.tried(shop):
        about += "\n(They have been in their own shop as a customer: the test order came and was accepted. If they say it is right or ask to open, call `open_shop` now.)"
    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    if at == "open" and not photo and (yes or said in st._YES) and opener:
        told = make()
        at, show = "done" if shop else "open", True
        about = f"{words}\n(That was their yes on the paper. {told})"
    elif at == "open" and not photo and (yes or said in st._YES):
        # Fixed by code: their yes registers it, whatever the model does. A practice: nothing real is made.
        at, show = "done", True
        about = f"{words}\n(That was their yes on the paper: it is registered now, as a practice. {AFTER_YES})"
    content: Any = [photo, {"type": "text", "text": about or "(They showed this photo.)"}] if photo else about
    # THE FILE comes back with every `write`, so the talk itself holds it and stays cached; a file or a rule put beside their words was answered aloud
    # ("this is meant only for me", real model 2026-12-25). Only when the oldest part of a long talk is cut, the file stands in the system text.
    cut = bool(state.get("cut")) or len(messages) > MAX_MESSAGES
    if len(messages) > MAX_MESSAGES:  # in one big step, so that what stays is cached again
        messages = messages[-MAX_MESSAGES // 2:]
        while messages and not (messages[0]["role"] == "user" and isinstance(messages[0]["content"], str)):
            messages = messages[1:]
    messages = messages + [{"role": "user", "content": content}]
    kinds = KINDS % _kinds()
    asked = "\n\nTHIS TIME: they asked you something. Answer exactly that first, yes or no and how, before anything else." if "?" in words and not enter else ""
    beside = ""
    nudged = bool(state.get("nudged"))

    for _round in range(MAX_ROUNDS):
        system = rules_text % {"language": st._LANG.get(language, "the language they write in, in its own script."), "moving": kind_words(file) + (f"\n{file_words(file)}" if cut else "")}
        rules, mark, moving = system.partition("\nLANGUAGE:")
        try:
            data = ask(system=rules + kinds + mark + moving + asked + note, tools=tools, messages=messages)
        except Exception:
            if show:  # their yes, or a paper that is ready, never waits for the model
                break
            raise
        for key, count in (data.get("usage") or {}).items():
            if isinstance(count, int):
                usage[key] = usage.get(key, 0) + count
        usage["calls"] = usage.get("calls", 0) + 1
        note = ""
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        spoken = "\n".join(t for t in (st.without_thoughts(st.plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t)
        calls = [b for b in blocks if b.get("type") == "tool_use"]
        if not calls:
            why = "speak to them now, in their language: your last answer held no words for them." if not spoken else (
                wrong_words(spoken, file, known, language, at == "done") or (join_open.too_early(spoken, opened) or join_open.asked_again(spoken, log) if opener else "") or (st.cold_welcome(spoken) if enter else ""))
            if why and checked < 2:
                checked, usage["checked"] = checked + 1, usage.get("checked", 0) + 1
                note = f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
                continue
            if not spoken:
                if silent == 0:  # two refusals were used up: one plain try more
                    silent = 1
                    continue
                if beside and not wrong_words(beside, file, known, language, at == "done"):  # it wrote its words beside the tool and thinks they were heard
                    reply = beside
                    messages.append({"role": "assistant", "content": [{"type": "text", "text": reply}]})
                break
            reply = st.only_warm(spoken, language) if enter and st.cold_welcome(spoken) else less_clerk(spoken, log)
            if wrong_words(reply, file, known, language, at == "done"):  # the last net: the sentence that may not be said is left out
                reply = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not wrong_words(p, file, known, language, at == "done")).strip()
                reply = reply or ("సరేనండి, రాసుకున్నాను. ఇంకా చెప్పండి." if te else "All right, I have written it down. Please go on.")
            messages.append({"role": "assistant", "content": [{"type": "text", "text": reply}]})
            break
        messages.append({"role": "assistant", "content": blocks})
        answers, beside = [], spoken or beside
        for call in calls:
            given = call.get("input") if isinstance(call.get("input"), dict) else {}
            failed, told = False, ""
            if call.get("name") == "write":
                was = file
                file, refused = write(file, given, known, bool(photo))
                if opener:
                    file, more = join_open.write_more(file, given, known, bool(photo))
                    refused += more
                    if at == "done" and file != was:  # the shop changes with a new yes, never by itself
                        at = "open"
                show = show or (bool(at) and file != was)
                fresh_kind = file["kind"] and file["kind"] != was["kind"]
                again = " The paper with the change is in front of them: it needs their yes once more." if opener and shop and at == "open" and file != was else ""
                told = (f"Written.{again}\n{file_words(file)}\n" if file != was else "Nothing new was written.") + (
                    " NOT written: " + "; ".join(refused) + ". Leave it open or ask." if refused else "") + (
                    " You know their trade now. Speak like a person who is glad to have them: first one or two sentences on what will be easier for THEM from now on (WHAT ASKODOX DOES), "
                    "then ONE question." if fresh_kind and not at else f" Not told yet: {'; '.join(left_open(file, False)) or 'nothing important'}. What is open for several people, ask for all of them "
                    "in ONE question." if not at else "")
                failed = bool(refused) and file == was
            elif call.get("name") == "show_paper":
                missing = must(file)
                if missing:
                    failed, told = True, f"Not yet: {missing[0]} is not known. Ask only for that now." + (f" Later also: {'; '.join(missing[1:])}." if opener and missing[1:] else "")
                elif not opener and not at and not nudged and not file["troubles"] and given.get("they_want_to_finish") is not True:
                    failed, nudged, told = True, True, ("Wait: you never learned what troubles them most in their day, and did not ask whether they want to know anything. Ask that now, warmly, in "
                                                        "one question.")
                else:
                    at, show = at or "open", True
                    told = "The paper is in front of them. " + ("Say in one short sentence that they look at it and say yes, or tell you what to change." if at == "open" else "It is registered already.") + (
                        f" Still open, may be told any day: {', '.join(left_open(file, False))}." if left_open(file, False) else "") + (
                        " And FIRST answer what they asked just now." if "?" in words else "")
            elif call.get("name") == "register":
                if at == "done":
                    told = "It is registered already. " + AFTER_YES
                elif at != "open" or show:
                    failed, told = True, "Only after they have seen the paper and agreed to it."
                elif opener:
                    told = make()
                    at, show = "done" if shop else "open", True
                else:
                    at, show, told = "done", True, "It is registered now, as a practice. " + AFTER_YES
            elif call.get("name") == "open_shop" and opener:
                why = opener.open(shop, file) if at == "done" else "Only after their yes on the paper."
                opened = opened or not why
                failed, told = bool(why), why or ("The shop is OPEN to customers now. Be glad with them in one or two sentences: the orders that come now cost them nothing, their own link is ready to share on WhatsApp.")
            elif call.get("name") == "go_in_as_customer":
                if at != "done":
                    failed, told = True, "Only after their yes on the paper."
                else:
                    go, told = True, "Their own place opens for them now, as a customer sees it. Say that in one short sentence."
            else:
                failed, told = True, "Unknown tool."
            answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told, **({"is_error": True} if failed else {})})
        messages.append({"role": "user", "content": answers})
    if not reply:
        if not show and file == {**new_file(), **(state.get("file") or {})}:
            raise RuntimeError("no words from the model")
        # What they told is written: never lost because the model fell silent.
        reply = (("రాసుకున్నవి ఇక్కడ ఉన్నాయి. ఒకసారి చూడండి." if te else "This is what I have written. Please have a look.") if show
                 else ("సరేనండి, అర్థమైంది. ఇంకా చెప్పండి." if te else "I see. Please go on."))
        messages.append({"role": "assistant", "content": [{"type": "text", "text": reply}]})
    if photo:  # seen once; what it told stands in the file
        messages = [{**m, "content": f"{words} (They showed a photo here; what it told is in THE FILE.)".strip()} if m.get("content") is content else m for m in messages]
    log += [*([] if enter else [{"who": "buyer", "text": words + (" [photo]" if photo else "")}]),
            {"who": "seller", "text": reply, "ms": int((time.monotonic() - started) * 1000)}]
    paper = paper_of(file, at or "talk", te)
    if opener:
        paper = {**paper, "facts": [*join_open.facts(file, te), *paper["facts"]], "shop": shop, "opened": opened, "by_order": join_open.by_order(file)}
    return {"reply": reply, "paper": paper if show else None, "file": paper, "go": go,
            "state": {**state, "join": True, **({"real": True, "shop": shop, "opened": opened} if opener else {}), "file": file, "paper": at, "nudged": nudged, "cut": cut, "messages": messages, "usage": usage, "log": log}}


def _kinds() -> str:
    from app.services.signup_interview import _kits_text

    return _kits_text()
