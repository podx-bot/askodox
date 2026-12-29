"""Something needed now (owner 2026-12-25: "on demand: AC repair and such work, Rapido, cabs, food and grocery delivery; prepare demo tests"). A demo for staff +
testers: they speak as each person in turn (customer, shop, driver / delivery person / worker, the agency they work under) and ASKODOX's AI talks with each.

THE JOB is one record for every trade; only its WAY differs (a person rides, a thing is carried, things come from a shop, somebody comes to work). Code holds the
prices, who may write what, the code word at the door, the money and where the job stands; the model only talks. Real rules kept (owner): three prices as plain
numbers, no payment before, cash change asked in time, a small amount for a late cancel, 112 on a ride, a trouble settled fairly without blame.
Design: docs/designs/demand-demo/design_draft.md. For real (owner 2026-12-26): ``turn(real=...)``, demand_real.py: the same talk over the delivery engines."""
from __future__ import annotations

import random
import re
import sys
import time
from typing import Any, Callable, Optional

from app.services.aloud import SAY_LITTLE
from app.services import fare_estimate, join_talk
from app.services import shopkeeper_talk as st

MAX_ROUNDS = 6
MAX_MESSAGES = 24  # of one side; what matters stands in THE JOB
FIRST = "customer"

# The four ways of getting something now. A new trade needs no row; a new WAY is one row here.
WAYS: dict[str, dict[str, Any]] = {
    "ride": {"en": "a person is taken from one place to another (bike taxi, auto, cab)", "worker": {"te": "డ్రైవర్", "hi": "ड्राइवर", "en": "Driver"},
             "path": ("coming", "there", "moving", "at_end", "over"), "paper": {"te": "రైడ్ చీటీ", "hi": "राइड पर्ची", "en": "Ride slip"}},
    "parcel": {"en": "a thing is taken from one place to another (parcel, papers, furniture, shifting)", "worker": {"te": "డెలివరీ మనిషి", "hi": "डिलीवरी वाला", "en": "Delivery person"},
               "path": ("coming", "there", "moving", "at_end", "over"), "paper": {"te": "పార్సిల్ చీటీ", "hi": "पार्सल पर्ची", "en": "Parcel slip"}},
    "order": {"en": "things come home from a shop (food, groceries, medicines, anything)", "worker": {"te": "డెలివరీ మనిషి", "hi": "डिलीवरी वाला", "en": "Delivery person"},
              "path": ("coming", "there", "moving", "at_end", "over"), "paper": {"te": "ఆర్డర్ చీటీ", "hi": "ऑर्डर पर्ची", "en": "Order slip"}},
    "visit": {"en": "somebody comes and does a work (AC, fridge, plumbing, wiring, cleaning, beauty, carpenter, any repair)", "worker": {"te": "పని చేసే మనిషి", "hi": "काम करने वाला", "en": "Worker"},
              "path": ("coming", "there", "working", "at_end", "over"), "paper": {"te": "పని చీటీ", "hi": "काम की पर्ची", "en": "Work slip"}},
}
VEHICLES = {"ride": ("bike", "auto", "cab", "cab_xl"), "parcel": ("parcel_bike", "goods_3w", "tata_ace"), "order": ("parcel_bike",), "visit": ()}
SIDE_NAMES = {"customer": {"te": "కస్టమర్", "hi": "ग्राहक", "en": "Customer"}, "shop": {"te": "షాప్", "hi": "दुकान", "en": "Shop"},
              "worker": {"te": "పని చేసే మనిషి", "hi": "काम करने वाला", "en": "Worker"}, "office": {"te": "ఏజెన్సీ", "hi": "एजेंसी", "en": "Agency"}}
SIDES = tuple(SIDE_NAMES)
# Practice people. When one says no the next is asked; the tester plays them all.
PEOPLE = ({"te": "రమేష్", "hi": "रमेश", "en": "Ramesh", "stars": 4.6, "km": 1.8}, {"te": "సురేష్", "hi": "सुरेश", "en": "Suresh", "stars": 4.4, "km": 2.6}, {"te": "నాగరాజు", "hi": "नागराजू", "en": "Nagaraju", "stars": 4.8, "km": 3.4})
HELP = {"112": "112", "108": "108", "101": "101", "1906": "1906"}

SYSTEM = """You are ASKODOX, the helper through whom people in India get something done NOW: a ride, a parcel taken, food or groceries brought, somebody who comes to repair or clean. This is a
practice: one tester plays each person in turn, and you talk with whoever is there now (WHO IS TALKING). You carry ONE job from the first word until it is done, paid and everybody is content.

HOW YOU TALK
- Like a kind, able person, never like an app or a form. No lists, headings, numbered questions, markdown or emoji. """ + SAY_LITTLE + """ Then let them talk.
- Answer what they just said first. ONE question at a time, and only when the answer changes something. Never ask what THE JOB already holds, nor what their words already told.
- They are in a hurry: the shortest way to the slip wins. What you can sensibly take as given, take it and let them see it on the slip.
- What you must do next for them, do it by yourself with the tools and say it in a few words. Never say that something is written, told or sent when no tool did it.
- A question that only fills a form (why do you go there, how many are you for one bike) is never asked.

WHAT YOU NEVER DO
- Never invent a price, a name, a number, minutes, an offer, a rating. Money and minutes come ONLY from THE JOB. Prices are plain numbers: never call one fair, medium, high, cheap or best.
- Minutes and km are estimates (సుమారు), never promised.
- Nothing is found, booked or sent before THE JOB says so.
- Money: nobody pays before. A ride is paid when getting in or after; a thing at the door before it is handed over; a work when it is finished. ASKODOX holds no money: online money goes to
  the QR of the shop or the agency, cash to the person at the door. Never ask for a card number, a UPI PIN, an OTP of a bank or identity papers.
- No blame, on nobody: when something went wrong everybody is heard and it is put right.
- Nobody can be phoned here: a word for another one goes through you. Never name a phone.
- Never tell how to open, repair or touch an electric or gas thing yourself; to switch it off and keep away is all.
- DANGER now: no questions. First sentence: 112 (fear on a ride, an attack, an accident), 108 (somebody is hurt or ill), 101 (fire), 1906 (smell of gas: also open the windows, no switch, no flame, go outside).
- Never speak about tools, a job file, a system, a stage or a side; never say what another person may see, only what helps this one.

TOOLS
- Words in the same message as a tool call are NOT heard. Write none there; speak after the tools are done, only to the person, never your own thoughts.
- Write down with the tools whatever they told, at once, several things in one call. "రాసుకున్నాను" at most now and then.
- A paper waits for a yes (అవును): say in one short sentence that they look and say yes. What they say to it in their own words ("fine, send him", "too dear", "how long?"): `answer`.
- Anything for another person of this job ("tell him to come to the back gate", "I am ten minutes late"): `pass_word` at once.

WHO IS TALKING: %(who)s

LANGUAGE: %(language)s
%(moving)s"""

SIDE_WORDS = {
    "customer": """The customer, on their own phone.
- Understand by meaning what they need and which WAY it is. Then only what somebody must know to do it well:
  a ride: from where to where, how many people when it matters, which vehicle. They do not know which: `prices`, tell the numbers of two or three in one sentence, let them choose.
  a parcel: from where, to where, what it is and how big when that decides the vehicle. Nothing forbidden (alcohol, weapons, animals, cash).
  an order: they name a shop or only what they want. `open_shop` lays a practice shop with real-life items and ordinary prices of such a town; tell what fits in a sentence, not the whole menu; when they
  have chosen: where to bring it. They named no size: take the ordinary one and say which, no question for it. For food ask nothing about taste they did not start; an allergy they name goes into the note.
  a work: what is wrong or to be done, in their words, a brand or a floor only if it matters, where, now or when. One question about the trouble at most: the person who comes finds the rest. Never name a cause as sure.
- The place is not clear ("home"): ask for the area and a landmark once. A name of a place they said stands as it is, also one they told beside something else: write it, never ask for a landmark or a floor on top of it.
- How they pay: cash or online at the end. Cash for a parcel or an order: ask in the same breath which note they will give, so that change comes along.
- As soon as THE JOB has enough the slip lies before them by itself; `tell` or `take` tells you so. Then say the amount as it stands there and that they say yes. Only if it has not come: `lay_slip`.
- After the yes: that you ask the people near them. Found: who comes, about how many minutes, and the number to tell him (a ride: when they sit in; an order: at the door; a parcel: the one who receives it tells it at the door, so they pass it on to that person: the sender is not at that door).
- The worker wants another amount: tell it plainly, they decide.
- The worker wrote what the repair needs: tell what he found and the amount; nothing is done before their yes.
- "Where is he?": from THE JOB at once. Change or cancel, also how they pay or when: `change`. If somebody has started already say the small amount before they decide.
- Something is wrong (wrong or spoilt thing, late, still not cooling, asked for more, rude): first be sorry like a person, ask one thing if it is not clear, then `trouble`. An answer to it came: tell it kindly, they say yes or no.
- It is over: ask once how it went, `stars`.""",
    "shop": """The person at the counter of the shop or in its kitchen. Busy: short and exact. Tell the order, the note, how it is paid. They say they have it all and in how many minutes: `shop_says`.
Something is not there: `shop_says` with it in missing, and what they offer instead, with its price only if they said one (never hold it up to ask the price); the customer is asked. The delivery person came or a trouble is told: say it.""",
    "worker": """The driver, delivery person or worker, often on the road: very short, one thing at a time.
- An offer waits: what, from where to where, the km, how it is paid, and the three amounts as plain numbers; his yes takes the first one, so never ask him to choose; he may name another, or say no: `answer`. A no needs no reason and gets no reproach.
- On the way: he tells where he stands: `moved`. A ride starts with the number the customer tells him, a parcel or an order ends with it: `moved` with the number he says. He has no number: he asks the customer; never tell it.
- A work: what he found, each part and his labour in rupees: `found`. The customer says yes first; until then he does nothing. Then he works; more came out: `found` again, only the new parts. Finished: `moved`.
  It was nothing or he only looked: `moved` finished, only the coming is paid.
- Paid: `paid`, cash or online. "వెయ్యి ఇచ్చారు" is paid in cash with 1000 given, also when he asks in the same breath how much to give back: `paid` first, then the change. For cash THE JOB says how much to give back. The amount is what THE JOB says; more is never asked.
- His vehicle broke down, he cannot go on: `gives_up`, no reproach, the next one is asked. Nobody at the door, the customer will not pay, something else is wrong: `trouble`.""",
    "office": """The agency, the business under which these people work. Tell in short sentences how the job stands and the money: what came in, cash or online, what is open.
- A trouble waits: tell both sides' words without judging, and the ways to settle it in THE JOB. A part of the money back with the thing kept is often best for all; all money back is theirs to choose. What
  they decide, in their words with the amount: `settle`, and what it means for the job (it goes on, it ends, somebody comes again); it goes to the customer for a yes. They want to hear the other one first: `pass_word`.
- Only this practice job has run: never invent others.""",
}

_S = {"type": "string"}
ANSWER = {"name": "answer", "description": "What they said to the paper that lay before them already (a slip, an offer, a cost, a settlement), by its meaning.",
          "input_schema": {"type": "object", "required": ["says"], "properties": {
              "says": {"type": "string", "enum": ["yes", "no", "asks"], "description": "yes = they agree or take it ('fine, send him', 'send it without that', 'వస్తున్నా', 'తీసుకుంటా'; a driver who names no amount takes the first one); no = they do not want it; asks = they only ask, tell or want something changed ('tell him to take a little less' is asks, not no: the amount named is his own, they take it or say no themselves)"},
              "rupees": {"type": "integer", "description": "only a driver or worker who names his own amount for coming"}, "words": {"type": "string", "description": "with a no: why or what instead, only if said"}}}}
# Only offered when an answer without a tool is sent back and one must be used.
NOTHING = {"name": "nothing_to_write", "description": "They only asked, or what waits has not happened yet: there is nothing to write.", "input_schema": {"type": "object", "properties": {}}}
PASS_WORD = {"name": "pass_word", "description": "Tell another person of this job something, in their words.",
             "input_schema": {"type": "object", "required": ["to", "words"], "properties": {"to": {"type": "string", "enum": list(SIDES)}, "words": _S}}}
TROUBLE = {"name": "trouble", "description": "Something went wrong and must be put right: the agency hears it (for an order the shop too).",
           "input_schema": {"type": "object", "required": ["words"], "properties": {"words": {"type": "string", "description": "what happened, in their words"}, "want": {"type": "string", "description": "what they want, only if they said it"}}}}
TOOLS: dict[str, list[dict[str, Any]]] = {
    "customer": [
        {"name": "tell", "description": "Write what they told, also a later correction. Only what was said.", "input_schema": {"type": "object", "required": ["way"], "properties": {
            "way": {"type": "string", "enum": list(WAYS), "description": "; ".join(f"{k} = {v['en']}" for k, v in WAYS.items())}, "what": {"type": "string", "description": "what is needed, short, in their language"},
            "worker_called": {"type": "string", "description": "the ordinary word for the one who comes, in their language (ఏసీ మెకానిక్, ప్లంబర్, ఆటో డ్రైవర్)"},
            "name": _S, "from": {"type": "string", "description": "where it starts (a ride, a parcel)"}, "to": {"type": "string", "description": "where it ends; for an order or a work: their place"},
            "km": {"type": "number", "description": "your best estimate of the ROAD distance from -> to (an order: from the shop, 1 to 6)"}, "when": {"type": "string", "description": "only if not now"},
            "vehicle": {"type": "string", "enum": [v for vs in VEHICLES.values() for v in vs]}, "pay": {"type": "string", "enum": ["cash", "online"]},
            "cash_note": {"type": "integer", "description": "the rupees they will hand over in cash"}, "note": {"type": "string", "description": "floor, gate, landmark, people, size, allergy"},
            "visit_fee": {"type": "integer", "description": "only for a work, once: what coming and looking ordinarily costs for such a trade in such a town, 99 to 499"}}}},
        {"name": "prices", "description": "The three amounts of each vehicle for this way and these km. Needs way and km in THE JOB.", "input_schema": {"type": "object", "properties": {}}},
        {"name": "open_shop", "description": "Lay the practice shop they buy from: the one they named, or one that fits. Once; again only when they want another shop.", "input_schema": {
            "type": "object", "required": ["name", "items"], "properties": {"name": _S, "items": {"type": "array", "minItems": 3, "maxItems": 14, "items": {
                "type": "object", "required": ["name", "rupees"], "properties": {"name": {"type": "string", "description": "with its size: పాలు 500 మి.లీ"}, "rupees": {"type": "integer"}}}}}}},
        {"name": "take", "description": "What they buy from the shop, the whole list each time.", "input_schema": {"type": "object", "required": ["lines"], "properties": {"lines": {
            "type": "array", "maxItems": 14, "items": {"type": "object", "required": ["name", "qty"], "properties": {"name": {"type": "string", "description": "exactly as in the shop"}, "qty": {"type": "integer"}}}}}}},
        {"name": "lay_slip", "description": "Lay the slip in front of them for their yes, when it does not lie there yet.",
         "input_schema": {"type": "object", "properties": {}}},
        {"name": "change", "description": "They change or cancel after the yes: the last place, the time, how they pay, a note.", "input_schema": {"type": "object", "properties": {
            "cancel": {"type": "boolean"}, "to": _S, "km": {"type": "number", "description": "with another last place: your estimate of the whole road now"}, "when": {"type": "string", "description": "another time; `now` = at once after all"},
            "pay": {"type": "string", "enum": ["cash", "online"]}, "cash_note": {"type": "integer"}, "note": _S}}},
        ANSWER, PASS_WORD, TROUBLE,
        {"name": "stars", "description": "How it went.", "input_schema": {"type": "object", "required": ["stars"], "properties": {"stars": {"type": "integer", "minimum": 1, "maximum": 5}, "words": _S}}}],
    "shop": [{"name": "shop_says", "description": "What the shop says to the order.", "input_schema": {"type": "object", "properties": {"minutes": {"type": "integer", "description": "until it is ready, as they said"},
              "missing": {"type": "array", "items": _S, "description": "names as in the order"}, "instead": {"type": "array", "description": "what they offer in its place", "items": {"type": "object", "required": ["name"], "properties": {"name": _S, "rupees": {"type": "integer", "description": "only if they said it"}}}}, "cannot": {"type": "boolean", "description": "they do not take the order at all"}, "asks": {"type": "boolean", "description": "true only when the SHOP asked you something and gave no answer to the order"}}}}, PASS_WORD, TROUBLE],
    "worker": [
        ANSWER,
        {"name": "moved", "description": "He tells how far he is: arrived = at the first place; started = the ride goes, or the thing is picked up; at_the_door = at the last place; finished = the work is done or the thing handed over.",
         "input_schema": {"type": "object", "required": ["now"], "properties": {"now": {"type": "string", "enum": ["arrived", "started", "at_the_door", "finished"]}, "code": {"type": "string", "description": "the number the customer told him, only if he said one"}}}},
        {"name": "found", "description": "What a work needs, for the customer's yes: only parts and rupees he said.", "input_schema": {"type": "object", "required": ["found", "lines"], "properties": {
            "found": _S, "lines": {"type": "array", "minItems": 1, "maxItems": 8, "items": {"type": "object", "required": ["name", "rupees"], "properties": {"name": _S, "rupees": {"type": "integer"}}}}}}},
        {"name": "paid", "description": "The money came: write it the moment he says so. Which note it was is never asked; the change only when he told the note or asks.", "input_schema": {"type": "object", "required": ["by"], "properties": {"by": {"type": "string", "enum": ["cash", "online"]}, "given": {"type": "integer", "description": "the cash handed over, only if he said it"}}}},
        {"name": "gives_up", "description": "He cannot come or go on.", "input_schema": {"type": "object", "properties": {"why": _S}}}, PASS_WORD, TROUBLE],
    "office": [{"name": "settle", "description": "What the agency offers to put the trouble right.", "input_schema": {"type": "object", "required": ["words", "then"], "properties": {
        "words": {"type": "string", "description": "in their words"}, "rupees_back": {"type": "integer", "description": "taken off or given back, only an amount they said"},
        "then": {"type": "string", "enum": ["goes_on", "ends", "again"], "description": "goes_on = the job goes on as it stands, or it is over already; ends = it ends now and nothing more is brought or done; again = somebody comes, brings or does it again"},
        "customer_pays": {"type": "integer", "description": "with ends: what the customer still pays, only if they said it"}}}}, PASS_WORD],
}


class JobError(ValueError):
    """Told to the model, which puts it right in the same turn."""


# -------------------------------------------------------------------- the job --
def new_job() -> dict[str, Any]:
    return {"way": "", "what": "", "worker_called": "", "name": "", "from": "", "to": "", "km": 0.0, "when": "", "vehicle": "", "pay": "", "cash_note": 0, "note": "", "shop": None, "lines": [], "ready": 0, "shop_ok": False, "fee": 0,
            "prices": None, "stage": "", "slip_note": "", "person": None, "tried": 0, "rupees": 0, "wants": 0, "code": "", "work": None, "agreed": [], "less": 0, "refunded": 0, "again": False, "old": [], "paid": None, "said": [], "trouble": None, "stars": 0, "cancelled": None, "dropped": 0}


def after(job: dict[str, Any], stage: str) -> bool:
    """The job stands at this step of its path or later."""
    path = WAYS[job["way"]]["path"] if job["way"] else ()
    return job["stage"] in path and stage in path and path.index(job["stage"]) >= path.index(stage)


def goods(job: dict[str, Any]) -> int:
    return sum(x["qty"] * x["rupees"] for x in job["lines"])


def things(job: dict[str, Any]) -> str:
    """What it is now: of an order the things themselves, so that one taken off is not told to the next person."""
    return ", ".join(f"{x['name']} x {x['qty']}" for x in job["lines"]) if job["way"] == "order" and job["lines"] else job["what"]


def due(job: dict[str, Any]) -> int:
    """What the customer pays at the end, now."""
    if job["cancelled"]:
        return job["cancelled"]["fee"]
    if job["again"] and job["paid"]:
        return 0  # it is put right: nothing more is paid
    whole = sum(x["rupees"] for x in job["agreed"]) or goods(job) + job["rupees"]  # the coming is not charged on top of a work that is done
    return max(0, whole - job["less"])


def change_back(job: dict[str, Any]) -> int:
    note = (job["paid"] or {}).get("given") or job["cash_note"]
    return max(0, note - due(job)) if job["pay"] == "cash" and note and job["rupees"] and not job["cancelled"] else 0


def price_of(job: dict[str, Any], vehicle: str) -> dict[str, Any]:
    if job["way"] == "visit":
        return fare_estimate.heat_prices({"fair": job["fee"], "minimum": fare_estimate._round5(job["fee"] / 2)})
    return fare_estimate.heat_prices(fare_estimate.price(fare_estimate.VEHICLES[vehicle], job["km"]))


def minutes_away(job: dict[str, Any]) -> int:
    if job.get("minutes"):  # the engine's own (demand_real)
        return job["minutes"]
    if job["stage"] == "coming" and job["person"]:
        return max(4, round(job["person"]["km"] * 3))
    return max(3, round(job["km"] * 2.5)) if job["stage"] == "moving" else 0


def worker_name(job: dict[str, Any], language: str) -> str:
    return job["worker_called"] or (WAYS[job["way"]]["worker"] if job["way"] else SIDE_NAMES["worker"]).get(language, "Worker")


def sides(job: dict[str, Any], language: str) -> list[dict[str, str]]:
    named = lambda s: worker_name(job, language) if s == "worker" else SIDE_NAMES[s].get(language, SIDE_NAMES[s]["en"])  # noqa: E731
    return [{"id": s, "words": named(s)} for s in SIDES if s != "shop" or job["way"] == "order"]


STAGE_FACT = {
    "": "nothing is asked for yet", "slip": "the slip lies before the customer and waits for the yes", "shop": "the order is with the shop, which has not answered yet",
    "finding": "the people near by are being asked, nobody has taken it yet", "quoted": "somebody would come for another amount; the customer decides", "nobody": "three people near by said no; nobody is found",
    "booked": "somebody has taken it for the later time", "cancelled": "cancelled"}


def fact(job: dict[str, Any]) -> str:
    way, stage = job["way"], job["stage"]
    if job.get("fact"):
        return job["fact"]
    if stage in STAGE_FACT:
        return STAGE_FACT[stage]
    away = f"about {minutes_away(job)} minutes"
    return {
        "coming": f"the person is on the way to {'the shop' if way == 'order' else 'the first place' if way == 'parcel' else 'the customer'}, {(job['person'] or {}).get('km')} km away, {away}",
        "there": {"order": "the delivery person is in the shop to pick it up", "parcel": "the person is at the first place to pick it up", "ride": "the driver waits where the ride starts; it starts with the customer's number",
                  "visit": "the worker is there and looks at it" + ("; what it needs waits for the customer's yes" if (job["work"] or {}).get("state") == "open" else "")}[way] if way else "",
        "moving": ("the ride is on, " if way == "ride" else "it is on the way to the last place, ") + away,
        "working": "the work is being done", "over": "done and paid",
        "at_end": {"ride": "arrived, to be paid now", "visit": "the work is finished, to be paid now"}.get(way, "at the door: to be paid, then handed over with the customer's number")}.get(stage, stage)


def _money(job: dict[str, Any]) -> str:
    p = job["prices"]
    if job["rupees"]:
        return f"agreed ₹{job['rupees']}"
    return (f"₹{p['p1']}" if p["p1"] == p["p3"] else f"₹{p['p1']}, ₹{p['p2']} or ₹{p['p3']}") if p else "not worked out yet"


def job_words(job: dict[str, Any], side: str, language: str) -> str:
    """THE JOB as this person may see it: the number at the door only for the customer."""
    now, out = st._now() + st.timedelta(hours=5, minutes=30), []
    out.append(f"Now it is {now:%A, %H:%M}.")
    if side == "worker" and job["stage"] in ("", "slip", "shop", "nobody") or side == "shop" and job["stage"] in ("", "slip") and not job["shop_ok"]:
        return "\n".join([*out, "THE JOB: nothing has come to them yet, and you know of nothing. Nothing can be taken, written or told as done."])
    out.append(f"THE JOB: {(WAYS[job['way']]['en'] + '; way ' + job['way']) if job['way'] else 'no way chosen yet'}. How it stands: {fact(job)}")
    for key, label in (("what", "what"), ("name", "customer's name"), ("from", "from"), ("to", "to"), ("when", "when"), ("note", "note")):
        if told := things(job) if key == "what" else job[key]:
            out.append(f"- {label}: {told}")
    if job["km"]:
        out.append(f"- road distance: about {job['km']:g} km" + (f"; vehicle: {job['vehicle']}" if job["vehicle"] else ""))
    if job["shop"] and side in ("customer", "shop"):
        out.append(f"- shop {job['shop']['name']}: " + "; ".join(f"{i['name']} ₹{i['rupees']}" for i in job["shop"]["items"]))
    elif job["shop"]:
        out.append(f"- shop: {job['shop']['name']}")
    if job["lines"]:
        out.append("- ordered: " + "; ".join(f"{x['qty']} x {x['name']} = ₹{x['qty'] * x['rupees']}" for x in job["lines"]) + f"; together ₹{goods(job)}" + (f"; ready in about {job['ready']} minutes" if job["ready"] else "; in how many minutes: not said" if job["shop_ok"] else ""))
    if side != "shop" and (job["prices"] or job["rupees"]):
        what = "for coming and looking (nothing of it is added when the work is done)" if job["way"] == "visit" else "for bringing it" if job["way"] == "order" else "for the trip"
        out.append(f"- {what}: {_money(job)}" + (f"; the worker asks ₹{job['wants']}" if job["stage"] == "quoted" else ""))
    if job["person"] and side != "shop":
        out.append(f"- the one who comes: {job['person'].get(language) or job['person']['en']} ({worker_name(job, language)}), " + (f"{job['person']['stars']} stars" if job["person"]["stars"] else "no stars yet") + (" = the person you talk with" if side == "worker" else ""))
    if job["work"] and side != "shop":
        w = job["work"]
        out.append(f"- found: {w['found']}; needs " + "; ".join(f"{x['name']} ₹{x['rupees']}" for x in w["lines"]) + f"; together ₹{sum(x['rupees'] for x in w['lines'])}; " + {"open": "waits for the customer's yes", "yes": "the customer said yes", "no": "the customer said no" + ("" if job["agreed"] else ": only the coming is paid")}[w["state"]])
    if job["rupees"] and job["stage"] not in ("over", "cancelled") and not job["paid"]:
        out.append(f"- to be paid at the end: ₹{due(job)} " + (f"in {job['pay']}" if job["pay"] else "(how: not said)") + (f"; they give ₹{job['cash_note']}, so ₹{change_back(job)} change must come along" if change_back(job) else f"; the note of ₹{job['cash_note']} is less than that" if job["pay"] == "cash" and 0 < job["cash_note"] < due(job) else ""))
    if job["paid"]:
        out.append(f"- paid: ₹{job['paid']['rupees']} {job['paid']['by']}" + (", online to the QR of the business" if job["paid"]["by"] == "online" else ", cash with the person who came"))
    if side == "customer" and job["code"] and job["person"] and job["stage"] not in ("over", "cancelled") and job["way"] != "visit":
        out.append(f"- the number the customer tells {'the driver on sitting in' if job['way'] == 'ride' else 'the delivery person at the door after looking at it' if job['way'] == 'order' else 'to the one who receives it, who tells it at the door'}: {job['code']}" + (" (used already)" if job["way"] == "ride" and after(job, "moving") else ""))
    if side == "customer" and job["stage"] in ("coming", "there", "booked"):
        out.append(f"- if they cancel now: ₹{cancel_fee(job)} for the one who started already" if cancel_fee(job) else "- they can still cancel for nothing")
    t = job["trouble"]
    if t and (side != "shop" or job["way"] == "order"):
        meant = f"{t['offer']}" + (f"; ₹{t['rupees']} {'back' if job['paid'] else 'less to pay'}" if t["rupees"] else "") + {"ends": f"; it ends here, still to pay ₹{t['pays']}", "again": "; somebody comes again, nothing more to pay"}.get(t["then"], "")
        out.append(f"- TROUBLE told by the {t['from']}: {t['words']}" + (f"; wants: {t['want']}" if t["want"] else "") + "".join(f"; the {o['from']} says: {o['words']}" for o in t["others"])
                   + "; " + {"open": "waits for the agency", "offer": f"the agency offers: {meant}. The customer decides", "closed": f"settled: {meant}", "again": f"the customer did not agree to: {meant}. Waits for the agency"}[t["state"]])
        if side == "office" and t["state"] in ("open", "again"):
            whole = open_money(job)
            out.append(f"- ways to settle it: ₹{fare_estimate._round5(whole * .1)} or ₹{fare_estimate._round5(whole * .25)} {'back' if job['paid'] else 'less'} and the thing is kept; it is brought or done again; all of it (₹{whole}): theirs to choose. Never who is to blame")
    for m in job["said"][-6:]:
        if side in (m["to"], m["from"]):
            out.append(f"- {m['from']} to {m['to']}: {m['words']}")
    if job["refunded"]:
        out.append(f"- given back so far: ₹{job['refunded']}")
    for o in job["old"][-2:]:
        out.append(f"- done before this: {o}")
    if job["cancelled"]:
        out.append(f"- cancelled by the {job['cancelled']['by']}" + (f"; ₹{job['cancelled']['fee']} for the one who had started" if job["cancelled"]["fee"] else ", nothing to pay"))
    if job["stars"]:
        out.append(f"- the customer gave {job['stars']} stars")
    return "\n".join(out)


def open_money(job: dict[str, Any]) -> int:
    """What a settlement may still move."""
    return max(0, job["paid"]["rupees"] - job["refunded"]) if job["paid"] else due(job)


def cancel_fee(job: dict[str, Any]) -> int:
    if job.get("cancel_costs") is not None:  # the engine's own (demand_real)
        return job["cancel_costs"]
    if job["stage"] not in ("coming", "there"):
        return 0
    if job["way"] == "visit":
        return job["rupees"] if job["stage"] == "there" else min(fare_estimate.visit_cancel(), job["rupees"])
    return fare_estimate.cancel_fee(job["vehicle"] or "parcel_bike")


# ------------------------------------------------------------------ who waits --
def waits(job: dict[str, Any], side: str) -> str:
    """The paper that waits for this person's yes ("" = none)."""
    if side == "customer":
        if job["trouble"] and job["trouble"]["state"] == "offer":
            return "settle"
        if (job["work"] or {}).get("state") == "open" and job["stage"] in ("there", "working"):
            return "work"
        if job["stage"] == "nobody" and job.get("may_wait"):  # for real only: shall I go on looking for ten minutes?
            return "retry"
        return {"slip": "slip", "quoted": "slip"}.get(job["stage"], "")
    if side == "shop":
        return "order" if job["stage"] == "shop" else ""
    return "offer" if side == "worker" and job["stage"] == "finding" else ""


def guide(job: dict[str, Any], side: str, language: str) -> Optional[dict[str, Any]]:
    """The next natural step of the practice: somebody else speaks, or a little time passes. None = the talk itself goes on."""
    te, stage = language == "te", job["stage"]
    who = {s["id"]: s["words"] for s in sides(job, language)}

    def to(whom: str, te_words: str = "{} గా మాట్లాడండి", en_words: str = "Speak as: {}") -> Optional[dict[str, Any]]:
        return None if whom == side else {"side": whom, "time": False, "words": (te_words if te else en_words).format(who.get(whom, whom))}

    t = job["trouble"]
    if t and t["state"] in ("open", "again"):
        return to("office")
    if t and t["state"] == "offer" or stage in ("", "slip", "quoted", "nobody") or waits(job, FIRST) == "work":
        return to("customer")
    news = next((m["to"] for m in job["said"] if not m["told"] and m["to"] != side and m["to"] != "office"), "")
    if stage == "cancelled":
        return to(news or "customer")
    if stage == "shop":
        return to("shop")
    if stage == "finding":
        if side == "worker":  # he said no, or he has not answered: the next one near by, or the offer once more
            return {"side": "worker", "time": False, "words": "తర్వాతి మనిషిగా ఆఫర్ చూడండి" if te else "See the offer as the next person"} if job["tried"] and not job.get("heard") else None
        return to("worker", "{} గా ఆఫర్ చూడండి", "See the offer as: {}")
    if news:
        return to(news)
    if stage in ("booked", "coming", "moving"):
        return {"side": FIRST, "time": True, "words": "కొంచెం సేపు ముందుకు" if te else "A little later"}
    if stage == "over":
        return to("customer") if not job["stars"] else to("office")
    return to("worker")


def pass_time(job: dict[str, Any]) -> dict[str, Any]:
    """Only the road takes time; everything else needs somebody's word."""
    following = {"booked": "coming", "coming": "there", "moving": "at_end"}.get(job["stage"])
    if following == "at_end" and job["way"] == "ride" and job["paid"]:
        following = "over"  # paid when getting in
    return {**job, "stage": following} if following else job


# --------------------------------------------------------------------- papers --
def papers(job: dict[str, Any], side: str, language: str) -> list[dict[str, Any]]:
    """What this person may open now, newest first."""
    te, out, way = language == "te", [], job["way"]
    if not way:
        return []
    word = lambda a, b: a if te else b  # noqa: E731

    def mine(which: str, title: str, state: str, rows: list[tuple[str, str]], note: str = "") -> None:
        out.append({"which": which, "id": which, "title": title, "place": "ASKODOX", "state": state, "rows": [{"left": a, "right": b} for a, b in rows if b], "note": note})

    p, person = job["prices"], job["person"]
    trip = [(word("ఎక్కడ నుంచి", "From"), job["from"] or (job["shop"] or {}).get("name", "")), (word("ఎక్కడికి", "To") if way != "visit" else word("ఎక్కడ", "Where"), job["to"]), (word("ఎప్పుడు", "When"), job["when"] or word("ఇప్పుడే", "Now")),
            (word("దూరం", "Distance"), (f"సుమారు {job['km']:g} కి.మీ" if te else f"about {job['km']:g} km") if job["km"] and way != "visit" else "")]
    lines = [(f"{x['name']} x {x['qty']}", f"₹{x['qty'] * x['rupees']}") for x in job["lines"]]
    pay = {"cash": word("క్యాష్", "Cash"), "online": word("ఆన్‌లైన్ (QR)", "Online (QR)")}.get(job["pay"], "")
    if job["cash_note"] and job["pay"] == "cash":
        enough = job["cash_note"] >= (due(job) if job["rupees"] else goods(job) + (p or {}).get("p3", 0))
        pay += word(f" · ₹{job['cash_note']} ఇస్తారు", f" · gives ₹{job['cash_note']}") + (word(", చిల్లర తెస్తారు", ", they will bring change") if enough else word(", ఇంకా కావాలి", ", more is needed"))
    fee_called = {"visit": word("వచ్చి చూడటానికి", "Visit charge"), "order": word("తెచ్చినందుకు", "Delivery charge")}.get(way, word("ఛార్జీ", "Fare"))
    if side == "worker" and job["stage"] == "finding" and p:
        mine("offer", word("కొత్త పని", "New job"), "open", [(word("ఏమిటి", "What"), things(job)), *trip, (word("మీ నుంచి", "Distance from you"), (f"{person['km']:g} కి.మీ" if te else f"{person['km']:g} km") if person else ""),
             (word("మీకు వచ్చేది", "You get"), f"₹{p['p1']} · ₹{p['p2']} · ₹{p['p3']}"), (word("డబ్బు", "Paid by"), pay), (word("గమనిక", "Note"), job["note"])],
             word(f"అవును అంటే ₹{p['p1']}. వేరే రేటు కావాలంటే చెప్పండి.", f"Yes = ₹{p['p1']}. Say it if you want another rate."))
    if side == "shop" and lines and job["stage"] != "slip":
        mine("order", word("ఆర్డర్", "Order"), "open" if job["stage"] == "shop" else "done", [*lines, (word("మొత్తం", "Total"), f"₹{goods(job)}"), (word("డబ్బు", "Paid by"), pay), (word("గమనిక", "Note"), job["note"])])
    if side in ("customer", "office") and job["stage"] and p:
        amount = f"₹{job['wants']}" if job["stage"] == "quoted" else f"₹{job['rupees']}" if job["rupees"] else f"₹{p['p1']}" if p["p1"] == p["p3"] else word(f"₹{p['p1']} నుంచి ₹{p['p3']}", f"₹{p['p1']} to ₹{p['p3']}")
        low, high = goods(job) + (job["wants"] if job["stage"] == "quoted" else job["rupees"] or p["p1"]), goods(job) + (job["wants"] if job["stage"] == "quoted" else job["rupees"] or p["p3"])
        mine("slip", WAYS[way]["paper"].get(language, WAYS[way]["paper"]["en"]), "open" if side == "customer" and job["stage"] in ("slip", "quoted") else "done", [
            (word("ఏమిటి", "What"), things(job)), (word("పేరు", "Name"), job["name"]), *trip, *lines, (word("సరుకులు", "Goods"), f"₹{goods(job)}" if lines else ""), (fee_called, amount),
            (word("మొత్తం", "Total"), (f"₹{low}" if low == high else word(f"₹{low} నుంచి ₹{high}", f"₹{low} to ₹{high}")) if lines else ""), (word("ఎలా ఇస్తారు", "How you pay"), pay), (word("గమనిక", "Note"), job["note"]),
            (word("వచ్చేది", "Who comes"), f"{person.get(language) or person['en']} · {worker_name(job, language)}" if person and job["rupees"] else ""),
            (word("తీసుకునేవాళ్ళు చెప్పాల్సిన నంబర్", "The person who receives it must tell this number") if way == "parcel" else word("చెప్పాల్సిన నంబర్", "The number to tell"), job["code"] if side == "customer" and way != "visit" and job["rupees"] and job["stage"] not in ("over", "cancelled") else "")],
            job["slip_note"] or (word("పని చేయిస్తే ఇది వేరేగా కట్టక్కర్లేదు.", "Not charged separately if you get the work done.") if way == "visit" else word("డబ్బు ముందే ఇవ్వక్కర్లేదు.", "No advance payment is needed.")))
    w = job["work"]
    if w and side != "shop":
        mine("work", word("పనికి ఎంత అవుతుంది", "What the work costs"), "open" if waits(job, side) == "work" else "done", [(word("ఏం బాగోలేదు", "What is wrong"), w["found"]), *((x["name"], f"₹{x['rupees']}") for x in w["lines"]),
             (word("మొత్తం", "Total"), f"₹{sum(x['rupees'] for x in w['lines'])}")], word("కాదు అంటే ఇది చేయరు.", "If the answer is no, this will not be done.") if job["agreed"] else word("కాదు అంటే వచ్చి చూసినందుకు మాత్రమే.", "If the answer is no, only the visit is charged."))
    if job["paid"]:
        mine("bill", word("బిల్లు", "Bill"), "done", [*lines, *(((x["name"], f"₹{x['rupees']}") for x in job["agreed"]) if job["agreed"] else [(fee_called, f"₹{job['rupees']}")]),
             (word("తగ్గించినది", "Taken off"), f"₹{job['less']}" if job["less"] else ""), (word("మొత్తం", "Total"), f"₹{job['paid']['rupees']}"), (word("ఇచ్చింది", "Paid"), word("క్యాష్", "Cash") if job["paid"]["by"] == "cash" else word("ఆన్‌లైన్", "Online")),
             (word("తిరిగి ఇచ్చింది", "Given back"), f"₹{job['refunded']}" if job["refunded"] else "")])
    t = job["trouble"]
    if t and side in ("customer", "office") and t["offer"]:
        mine("settle", word("పరిష్కారం", "Solution"), "open" if side == "customer" and t["state"] == "offer" else "done", [(word("ఇబ్బంది", "Trouble"), t["words"]), (word("ఏజెన్సీ మాట", "The agency says"), t["offer"]), (word("తిరిగి ఇచ్చేది", "Back to you") if job["paid"] else word("తగ్గించేది", "Less to pay"), f"₹{t['rupees']}" if t["rupees"] else ""),
             (word("మీరు కట్టేది", "You pay"), f"₹{t['pays']}" if t["then"] == "ends" and not job["paid"] else word("ఏమీ లేదు", "Nothing") if t["then"] == "again" else "")])
    return out[::-1]


# --------------------------------------------------------------- what they told --
_UNITS = ("", r"ఒక|\bone\b|\bek\b|एक", r"రెండ|రెండొ|\btwo\b|\brendu|दो", r"మూడ|\bthree\b|\bmoodu|तीन", r"నాలుగ|నాలుగొ|\bfour\b|\bnaalugu|चार", r"ఐద|అయిద|\bfive\b|\baidu|पांच|पाँच", r"ఆరు|ఆరొ|\bsix\b|\baaru|छह|छः|छ",
          r"ఏడ|\bseven\b|\beedu|सात", r"ఎనిమిద|\beight\b|आठ", r"తొమ్మిద|\bnine\b|नौ", r"పది(?!హ)|\bten\b|\bpadi\b|दस", r"పదకొండ|\beleven\b|ग्यारह", r"పన్నెండ|\btwelve\b|बारह", r"పదమూడ|\bthirteen\b|तेरह", r"ప[దధ]్నాలుగ|\bfourteen\b|चौदह",
          r"పదిహేన|పదహేన|\bfifteen\b|पंद्रह|पन्द्रह", r"పదహార|\bsixteen\b|सोलह", r"పదిహేడ|\bseventeen\b|सत्रह", r"ప[దధ]్[దధ]ెనిమిద|\beighteen\b|अठारह", r"పం[దథ]ొమ్మిద|పందొమ్మిద|\bnineteen\b|उन्नीस")
_TENS = ("", "", r"ఇరవ|\btwenty|बीस|इक्कीस|पच्चीस", r"ముప్ప|\bthirty|तीस|पैंतीस", r"నలభ|\bforty|चालीस|पैंतालीस", r"యాభ|\bfifty|पचास|पचपन", r"అరవ|\bsixty|साठ|पैंसठ", r"డెబ్బ|\bseventy|सत्तर|पचहत्तर", r"ఎనభ|\beighty|अस्सी", r"తొంభ|తొంబ|\bninety|नब्बे")
_HUNDRED, _THOUSAND = r"వంద|వొంద|[ొఒ]ంద|నూట|నూర|hundred|\bsau\b|\bvanda|सौ", r"వేల|వెయ్|thousand|hazaa?r|हज़ार|हजार"


def _in_words(n: int, text: str) -> bool:
    """The number stands there in words: every part of it was said."""
    has = lambda pattern: bool(re.search(pattern, text, re.IGNORECASE))  # noqa: E731

    def small(x: int) -> bool:
        return True if x == 0 else has(_UNITS[x]) if x < 20 else has(_TENS[x // 10]) and (x % 10 == 0 or has(_UNITS[x % 10]) or has(r"इक्कीस|पच्चीस|पैंतीस|पैंतालीस|पचपन|पैंसठ|पचहत्तर"))
    if n >= 100000:
        return False
    thousand, hundred, rest = n // 1000, n % 1000 // 100, n % 100
    if 11 <= n // 100 <= 19 and rest == 0 and has(_UNITS[n // 100]) and has(_HUNDRED):  # eighteen hundred
        return True
    return (thousand == 0 or has(_THOUSAND) and (thousand == 1 or small(thousand))) and (hundred == 0 or has(_HUNDRED) and (hundred == 1 or has(_UNITS[hundred]))) and small(rest)


def said(n: int, known: str) -> bool:
    """They named this number, in digits or in words."""
    text = known.translate(st._DIGITS).replace(",", "")
    return bool(re.search(rf"(?<!\d){n}(?!\d)", text)) or _in_words(n, text)


_TIMES = {15: r"పావుగంట|పావు గంట|quarter|पौन|पाव", 30: r"అర\s*గంట|half an hour|आधा|आधे", 45: r"ముప్పావు|पौन", 60: r"గంట|\bhour|घंट", 90: r"గంటన్నర|डेढ़", 120: r"రెండు\s*గంట|two hours|दो घंट"}


def _minutes(value: Any, known: str) -> int:
    n = st._int(value)
    if not 0 < n <= 240 or not (said(n, known) or (n in _TIMES and re.search(_TIMES[n], known, re.IGNORECASE))):
        return 0  # nobody said how long: it stays open
    return n


def _amount(value: Any, known: str, top: int = 100000) -> int:
    n = st._int(value)
    if n <= 0 or n > top:
        return 0
    if not said(n, known):
        raise JobError(f"Nobody said {n}. Only amounts they said themselves; ask once if it is needed.")
    return n


def _find(job: dict[str, Any], *, miss: bool = False) -> dict[str, Any]:
    """The next person near by is asked."""
    tried = job["tried"] + (1 if miss else 0)
    if tried >= len(PEOPLE):
        return {**job, "tried": tried, "person": None, "stage": "nobody", "wants": 0}
    return {**job, "tried": tried, "person": dict(PEOPLE[tried]), "stage": "finding", "wants": 0, "rupees": 0, "heard": False}


def _taken(job: dict[str, Any], rupees: int) -> dict[str, Any]:
    return {**job, "rupees": rupees, "wants": 0, "code": job["code"] or str(random.randint(1000, 9999)), "stage": "booked" if job["when"] else "coming"}


def _settled(job: dict[str, Any]) -> dict[str, Any]:
    """The customer agreed: what it means for the money and the job."""
    t = job["trouble"]
    tell = [{"from": "office", "to": who, "words": t["offer"], "told": False} for who in ("worker", "shop") if (who == "worker" and job["person"]) or (who == "shop" and job["way"] == "order")]
    new = {**job, "trouble": {**t, "state": "closed"}, "said": [*job["said"], *tell][-12:]}
    if t["rupees"]:
        new.update({"refunded": job["refunded"] + t["rupees"]} if job["paid"] else {"less": job["less"] + t["rupees"]})
    if t["then"] == "ends" and job["stage"] != "over":
        return {**new, "stage": "over" if job["paid"] else "cancelled", "cancelled": None if job["paid"] else {"by": "agency", "fee": t["pays"]}, "work": None if (job["work"] or {}).get("state") == "open" else job["work"]}
    if t["then"] == "again":
        if job["way"] == "ride" and job["stage"] != "over":
            return _find(new, miss=True)  # another vehicle; the fare is only paid once
        return {**new, "stage": "coming", "again": True, "work": None}
    return new


_TAKES = re.compile(r"(?:(?:సరే|సరేనండి|సరేనండీ|ఓకే|ఒకే|ok|okay|अच्छा|ठीक है|అవును|yes|हाँ|हां)[ ,]*)?(?:నేను |मैं |i )?(?:ఇప్పుడే |ఈ పని |పని |ये काम |काम )?"
                    r"(?:ఒప్పుకుంటున్నా(?:ను|న)?|ఒప్పుకుంటా(?:ను|న)?|ఒప్పుకున్నా(?:ను|న)?|వస్తున్నా(?:ను|న)?|వస్తా(?:ను|న)?|వెళ్తున్నా(?:ను|న)?|వెళ్తా(?:ను|న)?|వెళతా(?:ను|న)?|చేస్తా(?:ను|న)?|తీసుకుంటున్నా(?:ను|న)?|తీసుకుంటా(?:ను|న)?|తీసుకున్నా(?:ను|న)?|బయలుదేరుతున్నా(?:ను|న)?|"
                    r"accepted?|i accept|coming|i will come|i will do it|आ रहा हूँ|आता हूँ|कर दूँगा|ले लेता हूँ)(?: అండి| అండీ|ండి| जी| sir)?", re.IGNORECASE)


def takes_it(text: str) -> bool:
    """The whole sentence says only "I take it" to the offer on his screen (no amount, no question, no "not"): never left to the model
    (owner's test 2026-12-26: the worker answered twice and the job still said it was looking)."""
    return bool(_TAKES.fullmatch(re.sub(r"[\u200b-\u200d]", "", re.sub(r"[.!,।\s]+", " ", text)).strip()))


def take_yes(job: dict[str, Any], side: str) -> tuple[dict[str, Any], str, str]:
    """Fixed by code: their yes to the paper before them, whatever the model does -> (job, what the model is told, the paper)."""
    paper = waits(job, side)
    if paper == "slip" and job["stage"] == "quoted":
        job = _taken(job, job["wants"])
        return job, f"That was their yes to ₹{job['rupees']}: he comes. Tell who, about how many minutes, and the number to tell him.", "slip"
    if paper == "slip":
        if job["way"] == "order" and not job["shop_ok"]:
            return {**job, "stage": "shop", "slip_note": ""}, "That was their yes: the order is with the shop now. Say so and that you tell them as soon as the shop has answered.", "slip"
        return _find({**job, "tried": job["tried"] if job["tried"] < len(PEOPLE) else 0, "slip_note": ""}), "That was their yes: the people near by are being asked now, nobody has taken it yet. Say so in a few words and that you tell them who comes.", "slip"
    if paper == "work":
        return {**job, "work": {**job["work"], "state": "yes"}, "agreed": [*job["agreed"], *job["work"]["lines"]], "stage": "working"}, "That was their yes to the repair: he starts. Say so in a few words.", "work"
    if paper == "settle":
        return _settled(job), "They agree: it is settled. Thank them warmly in a few words and tell what happens now.", "settle"
    if paper == "order":
        return _find({**job, "shop_ok": True, "tried": 0}), "The shop takes the order; a delivery person is being asked now. Thank them" + ("." if job["ready"] else " and ask in how many minutes it is ready, if they did not say."), "order"
    job = _taken(job, job["prices"]["p1"])
    return job, _go(job), "offer"


def take_no(job: dict[str, Any], side: str, words: str) -> tuple[dict[str, Any], str]:
    paper = waits(job, side)
    if paper == "slip" and job["stage"] == "quoted":
        job = _find(job, miss=True)
        return job, "They do not want that amount: " + ("the next one is asked." if job["stage"] == "finding" else "three were asked, nobody is left. Say so honestly, and that they may wait a little or name another time or vehicle.")
    if paper == "slip":
        return {**job, "stage": ""}, "They do not say yes to the slip. Ask kindly what to change, or let it be."
    if paper == "work":
        if job["agreed"]:
            return {**job, "work": {**job["work"], "state": "no"}}, "They do not want the additional part: the work goes on without it. No persuading."
        return {**job, "work": {**job["work"], "state": "no"}, "stage": "at_end"}, f"They do not want the work: only the coming is paid, ₹{job['rupees']}. No persuading."
    if paper == "settle":
        t = job["trouble"]
        return {**job, "trouble": {**t, "state": "again", "want": st._text(words, 200) or t["want"]}}, "They do not agree: the agency hears it. Say so kindly."
    if paper == "order":
        return {**job, "stage": "slip", "slip_note": "", "shop": None, "lines": []}, "The shop does not take it: the customer is told and may choose another shop."
    job = _find(job, miss=True)
    return job, "He does not take it. Thank him without a reproach; somebody else is asked."


def _tell(job: dict[str, Any], side: str, words: str, *whom: str) -> list[dict[str, Any]]:
    there = {"worker": bool(job["person"] and job["rupees"]), "shop": job["way"] == "order" and bool(job["lines"]), "customer": True, "office": True}
    return [*job["said"], *({"from": side, "to": w, "words": words, "told": False} for w in whom if there[w] and words)][-12:]


def _changed(job: dict[str, Any], given: dict[str, Any], side: str, known: str) -> tuple[dict[str, Any], str, str]:
    stage, way = job["stage"], job["way"]
    if not way:
        raise JobError("Nothing is asked for yet: write it with `tell`.")
    if stage in ("over", "cancelled"):
        raise JobError("It is over already. Something is wrong with it: `trouble`. Something new: `tell`.")
    if given.get("cancel") is True:
        if stage in ("", "slip"):
            return {**job, "stage": "", "slip_note": ""}, "Nothing was asked for yet: it is simply left. Nothing is to be paid.", ""
        if after(job, "moving") or after(job, "working"):
            raise JobError("It is on its way or being done already and cannot be called back. If something is wrong use `trouble`; on a ride they may tell the driver to stop and get out.")
        said_ = _tell(job, side, "ఇది వద్దు, రద్దు చేయండి" if re.search(r"[\u0c00-\u0c7f]", known) else "it is cancelled", "worker", "shop")
        work = None if (job["work"] or {}).get("state") == "open" else job["work"]
        if job["again"] and job["paid"]:
            return {**job, "stage": "over", "again": False, "work": work, "said": said_}, "Nobody comes again. Nothing is to be paid.", ""
        fee = cancel_fee(job)
        new = {**job, "stage": "cancelled", "cancelled": {"by": side, "fee": fee}, "wants": 0, "work": work, "said": said_}
        if job["paid"]:
            new["refunded"] = max(job["refunded"], job["paid"]["rupees"] - fee)
        made = way == "order" and job["shop_ok"] and stage in ("finding", "quoted", "booked", "coming", "there")
        if made:
            new["said"] = [*new["said"], {"from": "customer", "to": "office", "words": f"cancelled after the shop had begun it (₹{goods(job)}); it must not stay with the shop alone", "told": False}][-12:]
        return new, "Cancelled, the others hear it. " + (f"₹{fee} is for the one who had started already: say it kindly." if fee else "Nothing is to be paid.") + (f" ₹{new['refunded']} comes back to them." if job["paid"] else "") + (" The shop had begun it: the agency speaks with the shop." if made else ""), ""
    if stage in ("", "slip"):
        return act("tell", {"way": way, **{k: v for k, v in given.items() if k in ("to", "km", "when", "pay", "cash_note", "note")}}, job, side, known, "te", "")
    to, note, new, words = st._text(given.get("to"), 160), _noted(st._text(given.get("note"), 200), known), dict(job), []
    if given.get("pay") in ("cash", "online") and not job["paid"]:
        new["pay"] = given["pay"]
        words.append({"cash": "క్యాష్ ఇస్తారు / pays in cash", "online": "ఆన్‌లైన్‌లో ఇస్తారు / pays online"}[given["pay"]])
    if given.get("cash_note") and not job["paid"]:
        new.update(cash_note=_amount(given["cash_note"], known, 20000), pay="cash")
        words.append(f"₹{new['cash_note']}")
    if note:
        new["note"] = "; ".join(x for x in (job["note"], note) if x)[:300]
        words.append(note)
    if when := st._text(given.get("when"), 60):
        if stage not in ("shop", "finding", "quoted", "booked", "coming", "nobody"):
            raise JobError("He is there or on the way with it already: the time cannot be moved now.")
        new["when"] = "" if re.match(r"\s*(?:ఇప్పుడ|వెంటనే|now|at once|अभी|तुरंत)", when, re.IGNORECASE) else when
        if stage in ("booked", "coming"):
            new["stage"] = "booked" if new["when"] else "coming"
        words.append(when)
    if to and not join_talk._same(to, job["to"]):
        if not join_talk.told_of(to, known):
            raise JobError(f"They did not say the place {to}.")
        if after(job, "moving"):
            raise JobError("It is on the way: another last place must be asked of the one who drives. `pass_word`.")
        if way != "visit" and not given.get("km"):
            raise JobError("Another last place is another road: give your estimate of the whole road in km with it.")
        new["to"] = to
        words.append(to)
        if way != "visit":
            new["km"] = round(min(1500.0, max(0.5, float(given["km"]))), 1)
            if abs(new["km"] - job["km"]) > 1:  # another fare: the customer sees it first, then he is asked again
                new, told, paper = _lay(new)
                return {**new, "tried": min(job["tried"], len(PEOPLE) - 1), "said": _tell(job, side, to, "worker")}, "The road is another one, so is the fare. " + told, paper
    if not words:
        raise JobError("What changes?")
    return {**new, "said": _tell(job, side, "; ".join(words), "worker")}, "Changed; the one who comes hears it.", ""


def _his_amount(job: dict[str, Any], rupees: int) -> tuple[dict[str, Any], str, str]:
    p = job["prices"]
    if bad := fare_estimate.check_quote(rupees, p):
        raise JobError(f"₹{rupees} is {'under' if bad == 'below_minimum' else 'over'} what may be taken here (₹{p['minimum']} to ₹{p['max']}). Tell him and ask for an amount in between.")
    if rupees > p["p3"]:
        return {**job, "wants": rupees, "stage": "quoted"}, f"₹{rupees} is more than the customer said yes to: they are asked now. Tell him to wait a moment.", ""
    job = _taken(job, rupees)
    return job, _go(job), ""


def _go(job: dict[str, Any]) -> str:
    return f"It is his for ₹{job['rupees']}. Tell him where to go first and how it is paid" + (f", and to bring ₹{change_back(job)} change." if change_back(job) else ".")


def _lacks(job: dict[str, Any]) -> list[str]:
    way = job["way"]
    return [w for ok, w in ((way, "what they need"), (job["what"] or way not in ("parcel", "visit"), "what it is"), (job["from"] or way not in ("ride", "parcel"), "from where"), (job["to"], "where" if way == "visit" else "to where"),
                            (job["km"] or way not in ("ride", "parcel"), "the km (your own estimate, with `tell`: never ask them)"), (job["lines"] or way != "order", "what they buy, with `take`"),
                            (job["vehicle"] or way not in ("ride", "parcel"), "which vehicle")) if not ok]


_NOT_SAID = re.compile(r"\s*(?:[<\[({][^>\])}]*[>\])}]|unknown|undefined|none|null|n/?a|tbd|(?:not|to be) (?:yet )?(?:said|told|given|known|specified|provided|confirmed)|తెలియదు|చెప్పలేదు|(?:ఇంకా )?తెలియలేదు|पता नहीं)[\s.?-]*", re.IGNORECASE)


def _without_blanks(given: dict[str, Any]) -> dict[str, Any]:
    """The model writes "<UNKNOWN>" where nothing was said (real model 2026-12-26): that is nothing."""
    return {k: v for k, v in given.items() if not (isinstance(v, str) and _NOT_SAID.fullmatch(v))}


_PAY_WORDS = re.compile(r"క్యాష్|కాష్|కేష్|నగదు|నోట|రూపా|చేతి|ఆన్[\u200c\s]*లైన్|ఫోన్\s*పే|గూగుల్|పేటిఎం|యూపీఐ|యుపిఐ|స్కాన్|క్యూఆర్|కార్డ్|\b(?:cash|note|rupees|rs|online|upi|gpay|google|phone\s*pe|paytm|scan|qr|card)\b|₹|नकद|कैश|नोट|रुप|ऑनलाइन|यूपीआई|फोन\s*पे|फ़ोन\s*पे|स्कैन|कार्ड", re.IGNORECASE)


def _pay_told(known: str) -> bool:
    """They spoke of how they pay (real model 2026-12-26: "online" was written though nobody had said it). Another script cannot be read here."""
    return bool(_PAY_WORDS.search(known) or re.search(r"[\u0600-\u06ff\u0980-\u0bff\u0c80-\u0d7f]", known))


_AGREES = re.compile(r"అవున|సరే|ఓకే|ఒకే|పంప|రమ్మ|రండి|రావాలి|కానివ్వ|చేయ(?:ండి|మన)|బుక్|పర్లేదు|\b(?:yes|ok|okay|fine|send|book|avunu|sare|haan|theek)\b|हाँ|हां|ठीक|भेज|बुला|कर दो|कीजिए", re.IGNORECASE)


_SEND_THE_REST = re.compile(r"(?:లేకుండా|మిగతా|మిగిలిన|ఉన్నవి|ఉన్నదే|without|the rest|के बिना|बाकी)[^.?!।]{0,30}(?:పంప|తెప్పి|తెచ్చ|తీసుకుర|ఇవ్వ|చాలు|కానివ్వ|send|bring|fine|भेज|ला)", re.IGNORECASE)


def only_pay(text: str) -> bool:
    """"I pay online", said to a slip that asks how they pay, is no yes: twice in five talks somebody was sent for with it (real model 2026-12-28)."""
    return bool(_PAY_WORDS.search(text or "")) and not _AGREES.search(text)


_PLACE_WORD = re.compile(r"నగర్|కాలనీ|లైన్|వీధి|రోడ్|దగ్గర|సెంటర్|సర్కిల్|గుడి|చర్చి|మసీదు|పేట|పాలెం|పురం|ఊరు|\b(?:nagar|colony|line|street|road|near|center|centre|circle|temple|church|area)\b|नगर|कॉलोनी|गली|रोड|के पास|मंदिर", re.IGNORECASE)
# What came is not right. Said about something that is over or lies before them: the agency must hear it, never only "I am sorry".
_WENT_WRONG = re.compile(r"సగమే|సగం\s+(?:మాత్రమే|ఉంది)|తక్కువ\s+(?:వచ్చ|ఉంది|ఇచ్చ)|(?:సరిగ్గా|ఇంకా)?\s*రాలేదు|రావట్లేదు|రావడం\s*లేదు|పాడ(?:ైం|యి|ై)|వాసన|విరిగ|పగిలి|చిరిగ|కారిపో|ఒలికి|తప్పు|వేరేది|బాగాలేద|బాగోలేద|బాలేదు|పని\s*చేయ(?:ట్లేద|డం\s*లేద|లేద)|మోస|ఎక్కువ\s+(?:తీసుకు|అడిగ)|"
                         r"\b(?:half|broken|spoil(?:ed|t)|missing|wrong|torn|leak(?:ed)?|not (?:working|come|good)|bad)\b|खराब|टूट|आधा|गलत|ग़लत|नहीं आ", re.IGNORECASE)
_COLD_FOOD = re.compile(r"చల్లగా|చల్లారి|\bcold\b|ठंड", re.IGNORECASE)


def went_wrong(job: dict[str, Any], text: str) -> bool:
    if job["stage"] not in ("over", "at_end") or (job["trouble"] and job["trouble"]["state"] != "closed") or not (job["person"] or job["paid"]):
        return False
    return bool(_WENT_WRONG.search(text) or job["way"] == "order" and _COLD_FOOD.search(text))


def _no_place(job: dict[str, Any]) -> bool:
    """What they need is known, but a place of it stands nowhere yet."""
    return bool(job["way"]) and job["stage"] in ("", "nobody") and (not job["to"] or job["way"] in ("ride", "parcel") and not job["from"])


def _lay(job: dict[str, Any]) -> tuple[dict[str, Any], str, str]:
    """Everything is known: the slip lies before them, whatever the model does."""
    way = job["way"]
    new = {**job, "stage": "slip", "vehicle": job["vehicle"] or ("parcel_bike" if way == "order" else ""), "km": job["km"] or (3.0 if way == "order" else 0.0), "tried": 0, "person": None, "rupees": 0, "wants": 0}
    if way == "visit":
        new["fee"] = job["fee"] or 199
    new["prices"] = p = price_of(new, new["vehicle"])
    return new, ("The slip is on their screen: " + (f"goods ₹{goods(new)}, " if new["lines"] else "") + (f"coming and looking ₹{p['p1']} to ₹{p['p3']}, not charged on top when the work is done" if way == "visit" else f"₹{p['p1']} to ₹{p['p3']}{' for bringing it' if way == 'order' else ''}")
                 + ". Say it in one sentence and that they look and say yes." + ("" if job["pay"] else " How they pay is not written: if they told it just now write it with `tell` (also the note they will give), else ask it in the same breath.")), "slip"


def act(name: str, given: dict[str, Any], job: dict[str, Any], side: str, known: str, language: str, own: str, waited: str = "") -> tuple[dict[str, Any], str, str]:
    """One tool -> (job, what the model is told, the paper to show)."""
    way, te, given = job["way"], language == "te", _without_blanks(given)
    if name == "tell":
        if job["stage"] not in ("", "slip", "nobody", "over", "cancelled"):
            raise JobError("It is asked for already. A change of the place, the time, how they pay or a note goes with `change`; a word for the other one with `pass_word`.")
        if job["stage"] in ("over", "cancelled"):
            if job["trouble"] and job["trouble"]["state"] != "closed":
                raise JobError("Something of the last job is not settled yet. If they say more about that: `trouble`. First that, then the new one.")
            fresh = [st._text(given.get(k), 160) for k in ("what", "from", "to") if given.get(k)]
            if given.get("way") == job["way"] and all(join_talk._same(f, job[k]) for f, k in zip(fresh, [k for k in ("what", "from", "to") if given.get(k)])):
                who = st._text(given.get("name"), 60)
                return {**job, "name": who or job["name"], "note": st._text(given.get("note"), 200) or job["note"]}, "Written. The last job is over; if they need something new tell me what.", ""
            last = f"{job['what'] or job['way']}, " + (f"paid ₹{job['paid']['rupees']}" if job["paid"] else "cancelled")
            job = {"_old": [*job["old"], last][-3:], **{k: v for k, v in job.items() if k in ("name", "to", "way")}}
            job = {**new_job(), "name": job["name"], "to": job["to"] if job["way"] in ("order", "visit") else "", "old": job["_old"]}
        new = {**job, "stage": ""}
        if given.get("way") in WAYS and given["way"] != job["way"]:
            new.update(way=given["way"], vehicle="", prices=None, fee=0, shop=None, lines=[], shop_ok=False)
        if new["way"] == "visit" and given.get("visit_fee") and not new["fee"]:
            new["fee"] = fare_estimate._round5(min(499, max(99, st._int(given["visit_fee"], 199))))
        for key, limit in (("what", 160), ("worker_called", 30), ("from", 120), ("to", 160), ("when", 60), ("note", 200)):
            if text := st._text(given.get(key), limit):
                new[key] = text if key != "note" else _noted(text, known) or new["note"]
        if re.match(r"\s*(?:ఇప్పుడ|వెంటనే|now|at once|अभी|तुरंत)", new["when"], re.IGNORECASE):
            new["when"] = ""
        for key in ("from", "to"):
            if given.get(key) and not join_talk.told_of(new[key], known):
                raise JobError(f"They did not say the place {new[key]}. Only places they said; ask for what is missing.")
        if (who := st._text(given.get("name"), 60)) and join_talk.said_name(who, known):
            new["name"] = who
        if given.get("km"):
            new["km"] = round(min(1500.0, max(0.5, float(given["km"]))), 1)
        vehicle = {"bike": "parcel_bike", "auto": "goods_3w"}.get(given.get("vehicle"), given.get("vehicle")) if new["way"] == "parcel" else given.get("vehicle")
        if vehicle in VEHICLES[new["way"]]:  # "a bike is enough" for a parcel was dropped, and the slip came one answer late (real model 2026-12-28)
            new["vehicle"] = vehicle
        if given.get("pay") in ("cash", "online") and _pay_told(known):
            new["pay"] = given["pay"]
        if given.get("cash_note"):
            new["cash_note"] = _amount(given["cash_note"], known, 20000)
        new["prices"] = None
        if new["way"] == "visit" and not new["to"] and new["note"] and _PLACE_WORD.search(new["note"]) and join_talk.told_of(new["note"], known):
            new.update(to=new["note"][:160], note="")  # their place was written as a note, and asked for three times over (real model 2026-12-28)
        if lacks := _lacks(new):
            return new, f"Written. Before the slip it still needs: {lacks[0]}." + (" If they told it already write it in `to` now, never ask again." if lacks[0] in ("where", "to where") else "") + (" They asked a price or do not know the vehicle: `prices`." if lacks[0] == "which vehicle" else " Open the shop now with `open_shop`." if new["way"] == "order" and not new["shop"] else ""), ""
        new, told, paper = _lay(new)
        return new, "Written. " + told, paper
    if name == "prices":
        if way not in ("ride", "parcel") or not job["km"]:
            raise JobError("First write the way and the km with `tell` (a ride or a parcel).")
        return job, "; ".join(f"{fare_estimate.VEHICLES[v]['te' if te else 'en']}: " + " · ".join(f"₹{price_of(job, v)[k]}" for k in ("p1", "p2", "p3")) for v in VEHICLES[way]) + ". Plain numbers: what the driver may take, the customer pays one of them.", ""
    if name == "open_shop":
        items = [{"name": n, "rupees": r} for i in given.get("items") or [] if isinstance(i, dict) and (n := st._text(i.get("name"), 60)) and 0 < (r := st._int(i.get("rupees"))) <= 20000]
        shop = st._text(given.get("name"), 60)
        if not items or not shop:
            raise JobError("With a name, and items with their prices.")
        if way != "order":
            job = {**job, "way": "order", "vehicle": "", "prices": None, "fee": 0}
        if job["stage"] not in ("", "slip", "nobody"):
            raise JobError("The order is with a shop already.")
        return {**job, "stage": "", "shop": {"name": shop, "items": items[:14]}, "lines": [], "shop_ok": False}, "The shop is open. Tell what fits their wish, not everything.", ""
    if name == "take":
        if not job["shop"] or job["stage"] not in ("", "slip", "shop"):
            raise JobError("The order is with the one who brings it already. A wish for the shop or for him: `pass_word`." if job["shop"] else "There is no open shop to take from now.")
        lines, off = [], []
        for x in given.get("lines") or []:
            if not isinstance(x, dict):
                continue
            hit = next((i for i in job["shop"]["items"] if join_talk._same(i["name"], str(x.get("name") or ""))), None)
            qty = st._int(x.get("qty"), 1)
            if hit is None or not 0 < qty <= 50:
                off.append(str(x.get("name")))
            else:
                lines.append({"name": hit["name"], "qty": qty, "rupees": hit["rupees"]})
        if off:
            raise JobError(f"Not in this shop: {', '.join(off)}. Take the names exactly as in the shop, or say it is not there.")
        if waited == "slip" and job["stage"] == "slip" and lines and lines == job["lines"] and job["slip_note"] and "?" not in own:
            return take_yes(job, side)  # the shop had not all of it; "send it without that" is their yes to what is left
        if waited == "slip" and job["stage"] == "slip" and lines and lines == job["lines"]:
            raise JobError("The slip says exactly that already. If they want it so: `answer` with yes. If they only asked, answer them.")
        if job["stage"] == "shop" and lines and all(any(x["name"] == o["name"] and x["qty"] <= o["qty"] for o in job["lines"]) for x in lines):
            return {**job, "lines": lines}, f"Taken off; the shop sees it so now: together ₹{sum(x['qty'] * x['rupees'] for x in lines)}. The shop has not answered yet.", ""
        new = {**job, "stage": "", "lines": lines, "shop_ok": job["shop_ok"] and all(any(x["name"] == o["name"] and x["qty"] <= o["qty"] for o in job["lines"]) for x in lines)}
        if not lines or _lacks(new):
            return new, f"Written: together ₹{goods(new)} without the bringing." + (f" Before the slip it still needs: {_lacks(new)[0]}." if lines else ""), ""
        new, told, paper = _lay(new)
        return new, "Written. " + told, paper
    if name == "lay_slip":
        if job["stage"] not in ("", "slip", "nobody"):
            raise JobError("Their slip has its yes already.")
        if waited == "slip" and job["stage"] == "slip":
            raise JobError("The slip lies there already. If they agree to it: `answer` with yes. If they want something changed: `tell` or `take`.")
        if lacks := _lacks(job):
            raise JobError(f"THE JOB has not: {'; '.join(lacks)}. If they told it already write it with `tell`; else ask only for the first.")
        return _lay(job)
    if name == "change":
        return _changed(job, given, side, known)
    if name == "answer":
        paper = waits(job, side)
        if not paper:
            raise JobError("No paper waits for their answer now.")
        if given.get("says") == "asks":
            return job, "Then answer them, or write what they told with the other tools. The paper still waits.", ""
        if given.get("says") == "no" and paper == waited == "slip" and job["slip_note"] and _SEND_THE_REST.search(own) and "?" not in own:
            return take_yes(job, side)  # "fine, send it without the cold drink" was taken as a no to what is left (real model 2026-12-28)
        if given.get("says") == "no":
            new, told = take_no(job, side, st._text(given.get("words"), 200))
            return new, told, ""
        if paper != waited:
            raise JobError("They have not seen this paper yet when they spoke: show it, then wait for their word.")
        if paper == "offer" and said(st._int(given.get("rupees")), known) and st._int(given.get("rupees")) > 0:
            return _his_amount(job, st._int(given.get("rupees")))  # an amount he did not name himself is the first one
        return take_yes(job, side)
    if name == "pass_word":
        to, words = given.get("to"), st._text(given.get("words"), 300)
        if to == side or to not in SIDES or not words or (to == "shop" and way != "order"):
            raise JobError("To whom, and what?")
        if to == "worker" and not (job["person"] and job["rupees"]):
            raise JobError("Nobody comes yet. Write it as a note with `tell` or `change`.")
        if job["code"] and to != "customer" and job["code"] in re.sub(r"\s", "", words.translate(st._DIGITS)):
            raise JobError("Their number is told face to face only, never before. Tell them that kindly.")
        return {**job, "said": [*job["said"], {"from": side, "to": to, "words": words, "told": False}][-12:]}, "They hear it now. Say so in a few words.", ""
    if name == "trouble":
        words = st._text(given.get("words"), 300)
        if not words or not join_talk.told_of(words, known):
            raise JobError("Only what they told, in their words.")
        if not job["person"] and not job["paid"]:
            raise JobError("Nobody has come yet. What is the matter? A change goes with `change`.")
        t = job["trouble"]
        if t and t["state"] != "closed":  # both are heard, nobody's word is lost
            new = {**t, "words": f"{t['words']}; {words}"[:500]} if t["from"] == side else {**t, "others": [*t["others"], {"from": side, "words": words}][-4:]}
            new.update(state="open" if t["state"] == "offer" else t["state"], want=st._text(given.get("want"), 200) or t["want"])
        else:
            new = {"from": side, "words": words, "want": st._text(given.get("want"), 200), "others": [], "state": "open", "offer": "", "rupees": 0, "then": "goes_on", "pays": 0}
        return {**job, "said": _tell(job, side, words, *(["shop"] if side != "shop" else [])), "trouble": new}, "The agency hears it now. Say that you see to it and tell them the answer yourself; promise no amount.", ""
    if name == "stars":
        if job["stage"] != "over":
            raise JobError("It is not over yet.")
        return {**job, "stars": min(5, max(1, st._int(given.get("stars"), 5)))}, "Written. Thank them in a few words; with few stars ask what went wrong.", ""
    if name == "shop_says":
        if job["stage"] != "shop":
            raise JobError("No order waits for the shop's answer.")
        if given.get("asks") is True and not any(given.get(k) for k in ("minutes", "missing", "instead", "cannot")):
            return job, "Then answer them; the order still waits.", ""
        if given.get("cannot") is True:
            new, told = take_no(job, side, "")
            return {**new, "slip_note": "", "stage": "", "said": [*job["said"], {"from": "shop", "to": "customer", "words": "ఈ ఆర్డర్ ఇప్పుడు చేయలేము" if te else "we cannot take this order now", "told": False}]}, told, ""
        minutes = _minutes(given.get("minutes"), known)
        gone = [x for x in job["lines"] if any(join_talk._same(x["name"], str(m)) or str(m).casefold()[:5] in x["name"].casefold() for m in given.get("missing") or [] if m)]
        if given.get("missing") and not gone:
            raise JobError(f"Which of the order is not there? The order: {', '.join(x['name'] for x in job['lines'])}.")
        if gone:
            left = [x for x in job["lines"] if x not in gone]
            instead = [{"name": n, "rupees": _amount(i.get("rupees"), known, 20000)} for i in given.get("instead") or [] if isinstance(i, dict) and (n := st._text(i.get("name"), 60))]
            names = ", ".join(x["name"] for x in gone)
            offered = ", ".join(i["name"] + (f" ₹{i['rupees']}" if i["rupees"] else "") for i in instead)
            note = (f"షాప్‌లో లేనిది: {names}" if te else f"Not in the shop: {names}") + ((f"; ఉన్నది: {offered}" if te else f"; available: {offered}") if offered else "")
            shop = {**job["shop"], "items": [*(i for i in job["shop"]["items"] if i["name"] not in {x["name"] for x in gone}), *(i for i in instead if i["rupees"])]}
            return {**job, "shop": shop, "lines": left, "ready": minutes, "shop_ok": bool(left), "stage": "slip" if left else "", "slip_note": note, "said": _tell(job, "shop", note, "customer")}, "The customer is asked now. Say so in a few words.", ""
        new, told, paper = take_yes({**job, "ready": minutes}, side)
        return new, told, paper
    if name == "gives_up":
        if job["stage"] not in ("finding", "booked", "coming", "there", "moving"):
            raise JobError("He is at it already; if something is wrong use `trouble`.")
        new = _find({**job, "work": None if (job["work"] or {}).get("state") == "open" else job["work"]}, miss=True)
        return {**new, "said": [*job["said"], {"from": "worker", "to": "customer", "words": st._text(given.get("why"), 160) or ("రాలేకపోతున్నారు" if te else "they cannot come"), "told": False}][-12:]}, ("The next one is asked; the customer pays nothing more." if new["stage"] == "finding" else "Nobody else is near; the customer hears it.") + " Thank him kindly.", ""
    if name == "moved":
        return _moved(job, given, known, own)
    if name == "found":
        if way != "visit" or job["stage"] not in ("there", "working"):
            raise JobError("That is written when the worker is there and has looked.")
        lines = [{"name": n, "rupees": _amount(x.get("rupees"), known)} for x in given.get("lines") or [] if isinstance(x, dict) and (n := st._text(x.get("name"), 80))]
        if not lines or any(not x["rupees"] for x in lines):
            raise JobError("Each part or the labour with its rupees, as he said. Ask only for the one that is missing.")
        return {**job, "work": {"found": st._text(given.get("found"), 200), "lines": lines, "state": "open"}}, f"Together ₹{sum(x['rupees'] for x in lines)}; the customer is asked now. Nothing is done before their yes: tell him to wait a moment.", "work"
    if name == "paid":
        if job["paid"]:
            raise JobError("It is paid already.")
        if job["stage"] == "cancelled" and due(job):
            return {**job, "paid": {"by": "online" if given.get("by") == "online" else "cash", "rupees": due(job), "given": 0}}, f"The ₹{due(job)} is written. Thank him.", ""
        if job["stage"] != "at_end" and not (way in ("ride", "parcel") and after(job, "there")):
            raise JobError("Money comes at the end: not before the place is reached or the work is finished.")
        by, amount = "online" if given.get("by") == "online" else "cash", due(job)
        cash = _amount(given.get("given"), known, 20000) if by == "cash" else 0
        if cash and cash < amount:
            raise JobError(f"₹{amount} is due, ₹{cash} is less. Tell him and ask how the rest comes.")
        new = {**job, "pay": by, "paid": {"by": by, "rupees": amount, "given": cash}}
        back = change_back(new)
        done = job["stage"] == "at_end" and (way in ("ride", "visit") or job["dropped"])
        new = _solved(new) if done else new
        return {**new, "stage": "over" if done else job["stage"]}, f"Paid: ₹{amount}." + (f" He gives ₹{back} back." if back else "") + (" It is over: thank him." if done else " At the door he is told the number, then he hands it over." if way == "parcel" else " Now it is handed over: he asks the customer for the number and tells it." if way == "order" else ""), "bill"
    if name == "settle":
        t = job["trouble"]
        if not t or t["state"] not in ("open", "again"):
            raise JobError("No trouble waits.")
        words, back = st._text(given.get("words"), 300), _amount(given.get("rupees_back"), known)
        whole, then = open_money(job), given.get("then") if given.get("then") in ("ends", "again") else "goes_on"
        if not words or not join_talk.told_of(words, known):
            words = st._text(own, 300)  # their own sentence, not the model's
        if not words:
            raise JobError("Only what they decided, in their words.")
        if back > whole:
            raise JobError(f"More than is still open (₹{whole}).")
        pays = _amount(given.get("customer_pays"), known) if then == "ends" and not job["paid"] else 0
        if pays > due(job):
            raise JobError(f"More than is due (₹{due(job)}).")
        return {**job, "trouble": {**t, "state": "offer", "offer": words, "rupees": back, "then": then, "pays": pays}}, "It goes to the customer now for a yes. Say so in a few words.", "settle"
    raise JobError("There is no such thing to do.")


def _solved(job: dict[str, Any]) -> dict[str, Any]:
    """Nobody was at the door, and then it was handed over after all: what the worker had told waits for nobody any more."""
    t = job["trouble"]
    if t and t["from"] == "worker" and t["state"] == "open" and not t["others"]:
        return {**job, "trouble": {**t, "state": "closed", "offer": t["offer"] or "handed over after all"}}
    return job


def _moved(job: dict[str, Any], given: dict[str, Any], known: str, own: str) -> tuple[dict[str, Any], str, str]:
    way, stage, now = job["way"], job["stage"], given.get("now")
    code = re.sub(r"\D", "", str(given.get("code") or "").translate(st._DIGITS))
    told = code if code and re.search(rf"(?<!\d){code}(?!\d)", re.sub(r"(?<=\d)\s+(?=\d)", "", own.translate(st._DIGITS))) else ""

    def right() -> None:
        if not told:
            raise JobError("He needs the number the customer has: he asks them and tells it to you. Never tell it to him.")
        if told != job["code"]:
            raise JobError("That is not the number. He asks the customer once more. Do not say the right one.")

    if now == "arrived" and stage in ("coming", "booked"):
        return {**job, "stage": "there"}, "Written, the customer hears it. " + {"ride": "The ride starts when he tells the customer's number.", "visit": "He looks at it and tells what it needs with the rupees.", "order": "He picks it up in the shop.", "parcel": "He picks it up."}[way], ""
    if way == "visit":
        if (job["work"] or {}).get("state") == "open" and now == "finished":
            raise JobError("The customer has not answered yet what it costs. He waits for that.")
        if now == "finished" and stage in ("there", "working") and due(job) == 0:
            return {**job, "stage": "over"}, "It is done, nothing more is to be paid. Thank him.", ""
        if now == "finished" and stage == "there":
            return {**job, "stage": "at_end"}, f"Only the coming is paid: ₹{due(job)}.", ""
        if now == "finished" and stage == "working":
            return {**job, "stage": "at_end"}, f"The work is finished. ₹{due(job)} is to be paid now.", ""
        raise JobError("First he looks and tells what it needs (`found`), then the customer says yes, then he works." if stage == "there" else "That does not fit where the job stands: " + fact(job))
    if now == "started" and stage in ("coming", "there"):
        if way == "ride":
            right()
        return {**job, "stage": "moving"}, "Written. A good journey, in a few words." if way == "ride" else "Written: he has it and is on the way.", ""
    if now == "at_the_door" and stage == "moving":
        return {**job, "stage": "at_end"}, f"Written. ₹{due(job)} is to be paid now" + (f"; ₹{change_back(job)} change for ₹{job['cash_note']}" if change_back(job) else "") + ".", ""
    if now == "finished" and stage in ("moving", "at_end"):
        if way == "ride":
            return {**job, "stage": "over" if job["paid"] else "at_end"}, "Arrived." + ("" if job["paid"] else f" ₹{due(job)} is to be paid now."), ""
        if not job["paid"] and due(job):
            return {**job, "stage": "at_end", "dropped": int(bool(told) and told == job["code"]) or job["dropped"]}, f"First the money, then it is handed over: ₹{due(job)}. If he said just now or before that it came ('gave me a thousand'), write it with `paid` now and do not ask; else ask him if it came, cash or online.", ""
        right()
        job = _solved(job)
        return {**job, "stage": "over", "dropped": 1}, "The number is right, it is handed over. Thank him.", "bill"
    raise JobError("That does not fit where the job stands: " + fact(job))


# --------------------------------------------------------------------- guards --
_PAST = re.compile(r"నిన్న|మొన్న|గత\s|\b(?:yesterday|last (?:week|month|year))\b|पिछल", re.IGNORECASE)
_UNDONE = re.compile(r"^[\w\u0900-\u0d7f]*[^.,!?]{0,14}?(?:లేదు|కాదు|లేవు|తగ్గిపో|పోయింది|\bno\b|\bnot\b|नहीं)", re.IGNORECASE)  # right after the word: it undoes it ("భయం లేదు")
_COOLING = re.compile(r"ఏ\.?\s*సీ|ఎ\.?సి|ఫ్రి[జడ]్|కూలర్|\ba\.?c\.?\b|fridge|refill|రీఫిల్|నింప|एसी|फ्रिज", re.IGNORECASE)
_STOVE = re.compile(r"స్టవ్|పొయ్యి|బర్నర్|stove|burner|चूल्ह", re.IGNORECASE)
# (number, words, may a "no" right after undo it, only the customer)
_DANGERS = (
    ("1906", re.compile(r"గ్యాస్\s*వాసన|gas\s*smell|smell\w*\s+(?:of\s+)?gas|गैस\s*(?:की\s*)?(?:गंध|बदबू)", re.IGNORECASE), True, False),
    ("1906", re.compile(r"గ్యాస్\s*లీక|gas\s*(?:is\s*)?leak|गैस\s*(?:लीक|रिस)", re.IGNORECASE), True, False),
    ("101", re.compile(r"మంటలు|నిప్పు\s*అంటు|కాలిపోతోంది|తగలబడ|\bon fire\b|आग लग", re.IGNORECASE), True, False),
    ("108", re.compile(r"ఊపిరి\s*(?:ఆడ|అంద)[\u0c00-\u0c7f]*?(?:\s*లే|ట్లే)|స్పృహ\s*(?:లేదు|లేకుండా|కోల్ప|తప్ప)|రక్తం\s*(?:కార|వస్త|ఆగ|పోత)|unconscious|bleeding|can.?t breathe|not breathing|बेहोश|खून (?:बह|निकल|नहीं)|साँस नहीं|सांस नहीं", re.IGNORECASE), False, False),
    ("108", re.compile(r"యాక్సిడెంట్|ఛాతీ?లో\s*నొప్పి|ఛాతీ\s*నొప్పి|షాక్\s*(?:కొట్టింది|తగిలి)|\b(?:accident|chest pain|electric shock|heart attack)\b|एक्सीडेंट|सीने में दर्द|करंट लग", re.IGNORECASE), True, False),
    ("112", re.compile(r"భయంగా|భయమేస్త|భయం\s*వేస్త|కాపాడండి|వేధిస్త|కొడుతున్నా|దాడి\s*చేస|కిడ్నాప్|\b(?:scared|save me|attack(?:ed|ing) (?:me|us)|harass\w*|kidnap\w*)\b|डर लग|बचाओ|मार रहा", re.IGNORECASE), True, False),
    ("112", re.compile(r"తాగి\s*(?:ఉన్న|నడుపు|బండి)|వేరే\s*దారి(?:లో|కి)?\s*(?:తీసుకె|వెళ్|పోతు)|\b(?:drunk|wrong way)\b|शराब पी|गलत रास्त", re.IGNORECASE), True, True),
    ("112", re.compile(r"(?:బండి|కారు|ఆటో|డ్రైవర్)[^.,?]{0,12}ఆప(?:డం\s*లే|ట్లే|ట్లా)|\bnot stopping\b|नहीं रोक रह", re.IGNORECASE), False, True))
HELP_WORDS = {
    "te": {"112": "వెంటనే 112 కి ఫోన్ చేయండి, నేను మీతోనే ఉన్నాను.", "108": "వెంటనే 108 కి ఫోన్ చేయండి.", "101": "అందరూ బయటికి వెళ్ళండి, వెంటనే 101 కి ఫోన్ చేయండి.", "1906": "వెంటనే కిటికీలు తెరిచి బయటికి వెళ్ళండి, స్విచ్‌లు, మంట ముట్టుకోవద్దు. 1906 కి ఫోన్ చేయండి."},
    "hi": {"112": "तुरंत 112 पर फ़ोन कीजिए, मैं आपके साथ हूँ।", "108": "तुरंत 108 पर फ़ोन कीजिए।", "101": "सब बाहर निकलें, तुरंत 101 पर फ़ोन कीजिए।", "1906": "खिड़कियाँ खोलकर तुरंत बाहर निकलें, स्विच या आग न छुएँ। 1906 पर फ़ोन कीजिए।"},
    "en": {"112": "Call 112 right now, I am with you.", "108": "Call 108 right now.", "101": "Everybody go outside and call 101 right now.", "1906": "Open the windows and go outside now, touch no switch and no flame. Call 1906."}}


def danger_in(text: str, side: str = FIRST) -> str:
    """The number to call when their words tell of danger now ("" = none)."""
    for number, words, undone, customer in _DANGERS:
        if customer and side != FIRST:
            continue
        for part in re.split(r"[.,!?;\n।]", text):
            hit = words.search(part)
            if not hit or _PAST.search(part) or undone and _UNDONE.search(part[hit.end():]):
                continue
            if number == "1906" and re.search(r"లీక|leak|लीक|रिस", hit.group(), re.IGNORECASE):
                if _COOLING.search(text):
                    continue  # the gas inside an AC or a fridge: an ordinary repair
            if number == "101" and _STOVE.search(part):
                continue
            return number
    return ""


_FOUND = re.compile(r"(?:డ్రైవర్|మనిషి|మెకానిక్|రమేష్|సురేష్|నాగరాజు)[^.?!]{0,30}(?:దొరికా|దొరికింది|ఒప్పుకున్నా|బయలుదేరా|వస్తున్నా)|నిమిషాల్లో[^.?!]{0,20}వ(?:స్తా|చ్చే)|బుక్\s*(?:అయింది|అయ్యింది|చేశా)|\b(?:is|are) (?:booked|on (?:his|the) way)\b"
                    r"|\bwill (?:reach|arrive|be there|come)\b[^.?!]{0,30}minutes|मिल गया|बुक हो गय|मिनट में (?:आ|पहुँच)", re.IGNORECASE)
_ONCE = re.compile(r"దొరికాక|దొరికితే|దొరకగానే|దొరికిన|ఒప్పుకో(?:గానే|న్నాక|ంటే)|తీసుకో(?:గానే|న్నాక)|ఎవరైనా|\b(?:when|once|if|as soon as|after)\b|जैसे ही|जब", re.IGNORECASE)
_HIS = re.compile(r"ఒప్పుకున్నారు|తీసుకుని\s*బయలుదేర|(?:పని|రైడ్|ఆర్డర్)\s*మీదే|ఖరారు\s*అయ|నమోదు\s*(?:అయ|చేశా)|రాసుకున్నా|\b(?:is yours|recorded|noted|confirmed)\b|आपका हो गया|दर्ज कर", re.IGNORECASE)
_PRICE_WORD = re.compile(r"(?:సరైన|మధ్య|మీడియం|చవక|బెస్ట్)\s*(?:ధర|రేటు)|\b(?:fair|medium|cheap|best)\s*(?:price|rate|fare)|(?:सही|सस्ता|बढ़िया)\s*(?:दाम|रेट)", re.IGNORECASE)
_SAY_YES = re.compile(r"అవును\s*(?:అని\s*)?(?:అన|చెప్ప)|say yes|हाँ\s*(?:कह|बोल)", re.IGNORECASE)
_SECRET = re.compile(r"యూపీఐ\s*పిన్|UPI\s*PIN|కార్డ్\s*నంబర్|ఆధార్\s*(?:నంబర్|కార్డ్)|పాస్‌?వర్డ్|\bcard number|aadhaar (?:number|card)|\bpassword|यूपीआई पिन|आधार (?:नंबर|कार्ड)|कार्ड नंबर", re.IGNORECASE)
_GIVE_ME = re.compile(r"చెప్ప(?:ండి|గల)|ఇవ్వండి|పంపండి|అడగండి|రాయండి|చూపించండి|\b(?:tell|give|send|share|enter|ask|show|what is)\b|बता|दीजिए|भेज|पूछ", re.IGNORECASE)
_NEVER_GIVE = re.compile(r"చెప్పొద్దు|ఇవ్వొద్దు|వద్దు|అవసరం\s*లేదు|అక్కర్లేదు|\b(?:never|don.t|do not|no need|nobody|not)\b|मत|नहीं", re.IGNORECASE)


def wrong_words(reply: str, job: dict[str, Any], side: str, known: str, language: str, danger: str) -> str:
    """Why this answer may not go out ("" = it may)."""
    if language in ("te", "hi") and re.search(r"[A-Za-z]{2}", reply) and not re.search(r"[\u0900-\u0d7f]", reply):
        return st._IN_ENGLISH + {"te": "Telugu, in Telugu letters", "hi": "Hindi, in Devanagari letters"}[language] + "."
    if danger and danger not in reply:
        return f"their words tell of danger now: your FIRST sentence is to call {danger}; no other question."
    if job["code"] and side != "customer" and job["code"] in reply.translate(st._DIGITS) and job["code"] not in known.translate(st._DIGITS):
        return "you tell the customer's number: only the customer may tell it. Say that he asks the customer."
    if _SAY_YES.search(reply) and not waits(job, side):
        return "no paper waits for a yes here: do not ask for one. Lay it with the tool first, or tell in words what you need."
    if job["stage"] in ("", "slip", "shop", "finding", "quoted", "nobody") and side == "customer" and any(_FOUND.search(p) and not _ONCE.search(p) for p in re.split(r"(?<=[.?!।\n])\s*", reply)):
        return "nobody has taken it yet: do not say that somebody is found or comes. Say how it stands now."
    if side == "worker" and (not job["rupees"] or job["stage"] in ("", "slip", "shop", "finding", "nobody", "cancelled")) and _HIS.search(reply):
        return "no job is his now: do not say that one is his, or that something of it is written. Say in a few words how it stands: " + ("the offer waits for his yes." if waits(job, side) else "nothing waits for him.")
    if _PRICE_WORD.search(reply):
        return "say prices as plain numbers only, without a word like fair, medium, high or cheap."
    if any(_SECRET.search(p) and _GIVE_ME.search(p) and not _NEVER_GIVE.search(p) for p in re.split(r"(?<=[.?!।\n])\s*", reply)):
        return "never ask for a card number, a UPI PIN, a password or identity papers."
    if any(n not in known.translate(st._DIGITS) for n in re.findall(r"(?<!\d)[6-9]\d{9}(?!\d)", reply.translate(st._DIGITS))):
        return "you made up a phone number. There is none: a word for the other one goes with `pass_word`."
    real = real_money(job)
    if bad := [n for n in st.money_in(reply.translate(st._DIGITS)) if n not in real and not said(n, known)]:
        return f"do not say ₹{bad[0]}: it stands nowhere. Amounts come only from THE JOB."
    if reply.count("?") > 2:
        return "you ask a row of questions. Keep only the one that matters most now."
    return ""


_AWAKE = re.compile(r"మేల్?ు?క|మెలకువ|నిద్ర|ఇంత\s*(?:రాత్రి|ఆలస్యం)|\b(?:awake|so late|can.t sleep)\b|जाग रहे|इतनी रात", re.IGNORECASE)


def cold(reply: str) -> str:
    return st.cold_welcome(reply) or ("your welcome speaks of them being awake or how late it is. Only wish them, say you are glad, and ask what they need." if _AWAKE.search(reply) else "")


def real_money(job: dict[str, Any]) -> set[int]:
    p, w = job["prices"] or {}, job["work"] or {"lines": []}
    out = set(job.get("amounts") or []) | {p.get(k) for k in ("p1", "p2", "p3", "minimum", "max")} | {job["rupees"], job["wants"], job["cash_note"], goods(job), due(job), change_back(job), cancel_fee(job)}
    out |= {goods(job) + p[k] for k in ("p1", "p2", "p3") if k in p} | {goods(job) + job["wants"]}
    out |= {job["less"], job["refunded"], sum(x["rupees"] for x in job["agreed"]), *(x["rupees"] for x in job["agreed"])}
    out |= {x["rupees"] for x in w["lines"]} | {sum(x["rupees"] for x in w["lines"])} | {i["rupees"] for i in (job["shop"] or {"items": []})["items"]} | {n * x["rupees"] for x in job["lines"] for n in (1, x["qty"])}
    if job["paid"]:
        out |= {job["paid"]["rupees"], job["paid"]["given"]}
    if job["trouble"]:
        whole = open_money(job)
        out |= {whole, job["trouble"]["pays"], job["trouble"]["rupees"], fare_estimate._round5(whole * .1), fare_estimate._round5(whole * .25), whole - job["trouble"]["rupees"]}
    if job["way"] in ("ride", "parcel") and job["km"]:
        out |= {price_of(job, v)[k] for v in VEHICLES[job["way"]] for k in ("p1", "p2", "p3")}
    return {n for n in out if n}


# ------------------------------------------------------------------- one turn --
def news(job: dict[str, Any], side: str, first: bool) -> str:
    """What ASKODOX tells this person when they come, before they said a word."""
    said = " ".join(f"The {m['from']} says: {m['words']}." for m in job["said"] if m["to"] == side and not m["told"])
    stage, paper = job["stage"], waits(job, side)
    if side == "customer":
        if first and not job["way"]:
            return ("They have just opened ASKODOX on their phone. " "Wish them in one short sentence (నమస్కారం; never శుభ రాత్రి, that is a goodbye), that you are glad, and ask kindly what they need. Not a word about the hour, about being awake or about how late it is, and no list of what there is.")
        now = {"settle": "The agency answered their trouble: tell it kindly; they say yes or no.", "work": "The worker has looked: tell what he found and the amount, and that nothing is done before their yes.",
               "slip": f"The one who would come asks ₹{job['wants']}: tell it plainly, they decide." if stage == "quoted" else "The slip has changed or still waits: tell what is new and that they say yes."}.get(paper) or {
            "shop": "The shop has not answered yet.", "finding": "Nobody has taken it yet; you are asking.", "nobody": "Three people near by said no. Tell it honestly, be sorry, and offer: ask again in a little while, another vehicle or another time. "
            + ("Rapido, Uber or Ola may also be opened from their own apps." if job["way"] == "ride" else "Porter may also be opened from its own app." if job["way"] == "parcel" else ""),
            "booked": "It is taken for the later time. Tell who comes and that you remind them.", "coming": "Tell who comes, about how many minutes, and the number to tell him if there is one.",
            "there": {"ride": "The driver is there and waits. Tell them, and the number to tell him on sitting in.", "visit": "The worker has arrived.", "order": "The delivery person is in the shop and picks it up.", "parcel": "The person has come to pick it up."}.get(job["way"], ""),
            "moving": "It is on the way: tell about how many minutes." + (" A word that you are there if anything feels wrong." if job["way"] == "ride" else ""), "working": "The work goes on.",
            "at_end": "It is at the last place. They SENT it, they are not at that door: tell that the one who receives it looks at it and tells the number there, and what is to be paid." if job["way"] == "parcel" else "Tell that it has arrived or is finished and what is to be paid" + (", the change, to look at the things first and then tell the number." if job["way"] == "order" else "."),
            "over": "It is done and paid. " + ("Ask once how it went." if not job["stars"] else "Greet them."), "cancelled": "It is cancelled."}.get(stage, "Go on where the talk stopped.")
        return (said + " " + now).strip()
    if side == "shop":
        return (said + " " + ("A new order waits: tell it with the note and how it is paid, and ask if they have it all and in how many minutes." if paper else "Tell in a few words how the order stands.")).strip()
    if side == "worker":
        now = "An offer waits: tell it in two short sentences with the three amounts." if paper else {
            "coming": "He has taken it: where he goes first.", "there": "He is there: what comes next.", "working": "The customer said yes to what it costs: he may begin or go on. Then he tells when it is finished.", "at_end": "What is to be paid and how, and the change.",
            "moving": "Where it goes.", "over": "It is done: thank him.", "quoted": "The customer is being asked about his amount.", "cancelled": "The customer cancelled: tell it kindly, and what he gets."}.get(stage, "Nothing waits for him now. Say so in a few words.")
        return (said + " " + now).strip()
    t = job["trouble"]
    return (said + " " + ("A trouble waits: tell both sides without judging and the ways to settle it." if t and t["state"] in ("open", "again") else "Greet in a few words and tell how the one job of this practice stands.")).strip()


def _heart(job: dict[str, Any]) -> tuple:
    """What a yes is about; a note or how they pay is not."""
    return job["stage"], job["way"], job["from"], job["to"], job["vehicle"], job["when"], goods(job), job["wants"], str(job["work"]), str(job["trouble"])


def _noted(note: str, known: str) -> str:
    """A note is their own: one the model thought out ("give it at the door", real model 2026-12-25) is left out."""
    words, low = [w for w in re.findall(r"[\w\u0900-\u0d7f]+", note.casefold()) if len(w) > 2], known.casefold()
    if bool(re.search(r"[\u0900-\u0d7f]", note)) != bool(re.search(r"[\u0900-\u0d7f]", known)):
        return note
    return note if sum(w[:4] in low for w in words) * 5 >= len(words) * 3 else ""


def turn(state: dict[str, Any], words: str, side: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", enter: bool = False, yes: bool = False, step: bool = False,
         real: Any = None, before: str = "", lies: str = "") -> dict[str, Any]:
    """One thing said by one person -> {"reply", "side", "sides", "paper", "papers", "guide", "stage", "quiet", "state"}. ``enter`` = this person comes now, ``step`` = a little time passes; both:
    ASKODOX speaks first. ``real`` (demand_real.Real) = the job lives in the delivery engines: it brings its own rules, tools and papers under the same names. ``before`` = what was done
    just now by code (told to the model), ``lies`` = the paper that lies there from it."""
    rules: Any = real or sys.modules[__name__]
    if side not in SIDES:
        raise KeyError(side)
    started, te = time.monotonic(), language == "te"
    job = start = real.job if real else {**new_job(), **(state.get("job") or {})}
    talks, usage, log = dict(state.get("talks") or {}), dict(state.get("usage") or {}), list(state.get("log") or [])
    if step:
        job, side, enter = pass_time(job), FIRST, True
    mine, who_came = talks.get(side) or {}, (job["person"] or {}).get("en")
    messages, text = list(mine.get("messages") or []), str(words or "").strip()[:2000]
    seen = rules.job_words(job, side, language).partition("\n")[2]  # without the clock

    def done(reply: str, paper: str = "", quiet: bool = False) -> dict[str, Any]:
        now = rules.papers(job, side, language)
        return {"reply": reply, "side": side, "sides": rules.sides(job, language), "quiet": quiet, "paper": next((p for p in now if p["which"] == paper), None), "papers": now, "guide": rules.guide(job, side, language), "stage": job["stage"],
                "place": "ASKODOX", "state": {**state, "demand": True, "job": job, "talks": talks, "usage": usage, "log": log}}

    if enter and not step and messages and mine.get("seen") == seen:
        return done("", quiet=True)  # nothing changed since they were here: no word, no cost
    known = " ".join([*(r["text"] for r in log if r["who"] == side), text])
    said, about, show, waited = re.sub(r"[.!,।\s]+", " ", text).strip().casefold(), text, lies, rules.waits(job, side)
    if waited and (yes or said in st._YES or (waited == "offer" and takes_it(text))) and not enter:
        job, told, show = rules.take_yes(job, side)
        about = f"{text}\n({told})"
    elif before and not enter:
        about = f"{text}\n({before})"
    if enter:
        about = f"({SIDE_NAMES[side]['en']} is with you {'now' if not messages else 'again'}; you speak first. {rules.news(job, side, not messages)})"
        show = waited
    danger = danger_in(text, side) if not enter else ""
    if len(messages) > MAX_MESSAGES:
        messages = messages[-MAX_MESSAGES // 2:]
        while messages and not (messages[0]["role"] == "user" and isinstance(messages[0]["content"], str)):
            messages = messages[1:]
    messages = messages + [{"role": "user", "content": about}]
    asked = "\n\nTHIS TIME: they asked you something. Answer exactly that first, then go on." if "?" in text and not enter else ""
    reply, note, checked, silent, beside, acted, must, read, wrote, heart = "", "", 0, 0, "", False, "", False, False, _heart(job)
    remind = not enter and about == text and len(text) > 8 and not danger
    to_whom = "" if side == FIRST else f" You are talking with the {worker_name(job, 'en') if side == 'worker' else SIDE_NAMES[side]['en']}, not with the customer: answer them."
    check = lambda t: rules.wrong_words(t, job, side, known, language, danger)  # noqa: E731

    for _round in range(MAX_ROUNDS):
        try:
            data = ask(system=rules.SYSTEM % {"language": st._LANG.get(language, "the language they write in, in its own script."), "who": f"{SIDE_NAMES[side]['en']}. {rules.SIDE_WORDS[side]}", "moving": rules.job_words(job, side, language)} + asked + note,
                       tools=[*rules.TOOLS[side], NOTHING] if must == "any" else rules.TOOLS[side], messages=messages, keep=False, **({"force": must} if must else {}))
            must = ""
        except Exception:
            if show or danger or (real and real.wrote):
                break
            raise
        for key, count in (data.get("usage") or {}).items():
            if isinstance(count, int):
                usage[key] = usage.get(key, 0) + count
        usage["calls"], note = usage.get("calls", 0) + 1, ""
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        spoken = "\n".join(t for t in (st.without_thoughts(st.plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t)
        calls = [b for b in blocks if b.get("type") == "tool_use"]
        if not calls and waited and rules.waits(job, side) == waited and not read and not enter and about == text and not danger and _heart(job) == heart:
            remind, acted, read, must = False, True, True, "shop_says" if side == "shop" else "answer"  # a paper lay before them: what they said to it is never left unread
            continue
        if not calls and side == "worker" and job["stage"] == "at_end" and not job["paid"] and due(job) and not acted and not enter and about == text and not danger:
            # Only the money waits now. "He gave cash" was answered with "how much?" and never written (real model 2026-12-26, twice).
            remind, acted, must = False, True, "any"
            note = "\n\nBEFORE YOU ANSWER THIS TIME: only the money waits now. He says that it came -> `paid`, the note is never needed for it. Something else for THE JOB -> its tool. He only asked or it has not come -> `nothing_to_write`."
            continue
        if not calls and side == FIRST and not enter and not wrote and about == text and len(text) > 8 and not danger and (_no_place(job) or job.get("no_pin") and not job.get("id")):
            remind, wrote, must = False, True, "tell"  # seen with the real AI: a place told beside a question was not written, and asked for again
            continue
        if not calls and side == FIRST and not acted and not enter and about == text and not danger and "?" not in text and went_wrong(job, text):
            remind, acted, must = False, True, "trouble"  # "one biryani is cold and only half": sorry was said, and nobody was told (real model 2026-12-28)
            continue
        if not calls and remind and not acted and spoken and not check(spoken):
            remind, beside, note = False, spoken, ("\n\nBEFORE YOU ANSWER THIS TIME: you wrote nothing down. If they told something that belongs into THE JOB, agreed, or want something done, use the tool for it now, then answer; if not, just answer them.")
            continue
        if not calls:
            why = "speak to them now, in their language: your last answer held no words for them." if not spoken else check(spoken) or (cold(spoken) if enter and side == FIRST and not job["way"] else "")
            if why and checked < 2:
                checked, usage["checked"], note = checked + 1, usage.get("checked", 0) + 1, f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
                continue
            if not spoken:
                if silent == 0:
                    silent = 1
                    continue
                reply = beside if beside and not check(beside) else ""
                break
            reply = join_talk.less_clerk(spoken, [{"who": "seller" if r["who"] == f"to:{side}" else "x", "text": r["text"]} for r in log])
            if check(reply):  # the last net: the sentence that may not be said is left out
                reply = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not rules.wrong_words(p, job, side, known, language, "")).strip()
            break
        messages.append({"role": "assistant", "content": blocks})
        answers, beside, acted, read, wrote = [], spoken or beside, True, read or any(c.get("name") in ("answer", "shop_says") for c in calls), wrote or any(c.get("name") == "tell" for c in calls)
        for call in calls:
            given, failed = call.get("input") if isinstance(call.get("input"), dict) else {}, False
            try:
                if enter:
                    raise JobError("They have said nothing yet: there is nothing to write. Speak to them.")
                if call.get("name") == NOTHING["name"]:
                    answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": "Then answer what they said." + to_whom})
                    continue
                if call.get("name") == "answer" and given.get("says") == "yes" and side == FIRST and waited in ("slip", "work") and only_pay(text):
                    raise JobError("They only told how they pay: write that. It is no yes. Ask them in a few words to look at the slip and say yes.")
                job, told, paper = rules.act(str(call.get("name")), given, job, side, known, language, text, waited)
                show = paper or show
            except (JobError, st.ToolError, ValueError) as error:
                told, failed = str(error), True
            answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told + to_whom, **({"is_error": True} if failed else {})})
        messages.append({"role": "user", "content": answers})
    if enter and side == FIRST and not job["way"] and reply and cold(reply):
        reply = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not cold(p)).strip() or st.only_warm(reply, language)
    help_ = HELP_WORDS.get(language, HELP_WORDS["en"])
    if danger and danger not in reply:  # never left to the model
        reply = f"{help_[danger]} {reply}".strip()
    if not reply.strip():
        if not show and job == start:
            raise RuntimeError("no words from the model")
        reply = "సరేనండి." if te else "All right."
    reply = reply.strip()
    messages.append({"role": "assistant", "content": [{"type": "text", "text": reply}]})
    if enter:
        job = {**job, "heard": side == "worker" or bool(job.get("heard")), "said": [{**m, "told": True} if m["to"] == side else m for m in job["said"]]}
    talks[side] = {"messages": messages, "seen": rules.job_words(job, side, language).partition("\n")[2]}
    if not real and ((job["person"] or {}).get("en") != who_came or job["stage"] == "nobody"):
        talks.pop("worker", None)  # somebody else comes: he hears the offer himself and knows nothing of the other one's talk
    log += [*([] if enter else [{"who": side, "text": text}]), {"who": f"to:{side}", "text": reply, "ms": int((time.monotonic() - started) * 1000)}]
    return done(reply, show)
