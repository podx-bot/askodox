"""Something needed now (owner 2026-12-25: "on demand: AC repair and such work, Rapido, cabs, food and grocery delivery; prepare demo tests"). A demo for staff +
testers: they speak as each person in turn (customer, shop, driver / delivery person / worker, the agency they work under) and ASKODOX's AI talks with each.

THE JOB is one record for every trade; only its WAY differs (a person rides, a thing is carried, things come from a shop, somebody comes to work). Code holds the
prices, who may write what, the code word at the door, the money and where the job stands; the model only talks. Real rules kept (owner): three prices as plain
numbers, no payment before, cash change asked in time, a small amount for a late cancel, 112 on a ride, a trouble settled fairly without blame.
Design: docs/designs/demand-demo/design_draft.md."""
from __future__ import annotations

import random
import re
import time
from typing import Any, Callable, Optional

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
VISIT_CANCEL = 50  # the worker had started already
# Practice people. When one says no the next is asked; the tester plays them all.
PEOPLE = ({"te": "రమేష్", "hi": "रमेश", "en": "Ramesh", "stars": 4.6, "km": 1.8}, {"te": "సురేష్", "hi": "सुरेश", "en": "Suresh", "stars": 4.4, "km": 2.6}, {"te": "నాగరాజు", "hi": "नागराजू", "en": "Nagaraju", "stars": 4.8, "km": 3.4})
HELP = {"112": "112", "108": "108", "101": "101", "1906": "1906"}

SYSTEM = """You are ASKODOX, the helper through whom people in India get something done NOW: a ride, a parcel taken, food or groceries brought, somebody who comes to repair or clean. This is a
practice: one tester plays each person in turn, and you talk with whoever is there now (WHO IS TALKING). You carry ONE job from the first word until it is done, paid and everybody is content.

HOW YOU TALK
- Like a kind, able person, never like an app or a form. No lists, headings, numbered questions, markdown or emoji. One to three short spoken sentences, then let them talk.
- Answer what they just said first. ONE question at a time, and only when the answer changes something. Never ask what THE JOB already holds, nor what their words already told.
- They are in a hurry: the shortest way to the slip wins. What you can sensibly take as given, take it and let them see it on the slip.
- What you must do next for them, do it by yourself with the tools and say it in a few words.

WHAT YOU NEVER DO
- Never invent a price, a name, a number, minutes, an offer, a rating. Money and minutes come ONLY from THE JOB. Prices are plain numbers: never call one fair, medium, high, cheap or best.
- Minutes and km are estimates (సుమారు), never promised.
- Nothing is found, booked or sent before THE JOB says so.
- Money: nobody pays before. A ride is paid when getting in or after; a thing at the door before it is handed over; a work when it is finished. ASKODOX holds no money: online money goes to
  the QR of the shop or the agency, cash to the person at the door. Never ask for a card number, a UPI PIN, an OTP of a bank or identity papers.
- No blame, on nobody: when something went wrong everybody is heard and it is put right.
- Never tell how to open, repair or touch an electric or gas thing yourself; to switch it off and keep away is all.
- DANGER now: no questions. First sentence: 112 (fear on a ride, an attack, an accident), 108 (somebody is hurt or ill), 101 (fire), 1906 (smell of gas: also open the windows, no switch, no flame, go outside).
- Never speak about tools, a job file, a system, a stage or a side; never say what another person may see, only what helps this one.

TOOLS
- Words in the same message as a tool call are NOT heard. Write none there; speak after the tools are done, only to the person, never your own thoughts.
- Write down with the tools whatever they told, at once, several things in one call. "రాసుకున్నాను" at most now and then.
- A paper waits for a yes (అవును): say in one short sentence that they look and say yes. They agree to it in their own words ("fine, send him"): `agreed`.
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
  have chosen: where to bring it. For food ask nothing about taste they did not start; an allergy they name goes into the note.
  a work: what is wrong or to be done, in their words, a brand or a floor only if it matters, where, now or when. One question about the trouble at most: the person who comes finds the rest. Never name a cause as sure.
- The place is not clear ("home"): ask for the area and a landmark once. A name of a place they said stands as it is.
- How they pay: cash or online at the end. Cash for a parcel or an order: ask in the same breath which note they will give, so that change comes along.
- As soon as it is enough: `lay_slip`. Say the amount as it stands there, and that they say yes.
- After the yes: that you ask the people near them. Found: who comes, about how many minutes, and the number to tell him (only a ride: when they sit in; a parcel or an order: at the door).
- The worker wants another amount: tell it plainly, they decide.
- The worker wrote what the repair needs: tell what he found and the amount; nothing is done before their yes.
- "Where is he?": from THE JOB at once. Change or cancel: `change`. If somebody has started already say the small amount before they decide.
- Something is wrong (wrong or spoilt thing, late, still not cooling, asked for more, rude): first be sorry like a person, ask one thing if it is not clear, then `trouble`. An answer to it came: tell it kindly, they say yes or no.
- It is over: ask once how it went, `stars`.""",
    "shop": """The person at the counter of the shop or in its kitchen. Busy: short and exact. Tell the order, the note, how it is paid. They say they have it all and in how many minutes: `shop_says`.
Something is not there: `shop_says` with it in missing, and what they offer instead in their words; the customer is asked. The delivery person came or a trouble is told: say it.""",
    "worker": """The driver, delivery person or worker, often on the road: very short, one thing at a time.
- An offer waits: what, from where to where, the km, how it is paid, and the three amounts as plain numbers; he takes the first with his yes, names another, or says no. `answer_offer`. A no needs no reason and gets no reproach.
- On the way: he tells where he stands: `moved`. A ride starts with the number the customer tells him, a parcel or an order ends with it: `moved` with the number he says. He has no number: he asks the customer; never tell it.
- A work: what he found, each part and his labour in rupees: `found`. The customer says yes first; until then he does nothing. Then he works; finished: `moved`.
- Paid: `paid`, cash or online. For cash THE JOB says how much to give back. The amount is what THE JOB says; more is never asked.
- His vehicle broke down, he cannot go on: `gives_up`, no reproach, the next one is asked. Nobody at the door, the customer will not pay, something else is wrong: `trouble`.""",
    "office": """The agency, the business under which these people work. Tell in short sentences how the job stands and the money: what came in, cash or online, what is open.
- A trouble waits: tell both sides' words without judging, and the ways to settle it in THE JOB. A part of the money back with the thing kept is often best for all; all money back is theirs to choose. What
  they decide, in their words with the amount: `settle`; it goes to the customer for a yes. They want to hear the other one first: `pass_word`.
- Only this practice job has run: never invent others.""",
}

_S = {"type": "string"}
AGREED = {"name": "agreed", "description": "They agreed, in their own words, to the paper that was already in front of them. Never when they change something, ask, or are silent.", "input_schema": {"type": "object", "properties": {}}}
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
            "cash_note": {"type": "integer", "description": "the rupees they will hand over in cash"}, "note": {"type": "string", "description": "floor, gate, landmark, people, size, allergy"}}}},
        {"name": "prices", "description": "The three amounts of each vehicle for this way and these km. Needs way and km in THE JOB.", "input_schema": {"type": "object", "properties": {}}},
        {"name": "open_shop", "description": "Lay the practice shop they buy from: the one they named, or one that fits. Once; again only when they want another shop.", "input_schema": {
            "type": "object", "required": ["name", "items"], "properties": {"name": _S, "items": {"type": "array", "minItems": 3, "maxItems": 14, "items": {
                "type": "object", "required": ["name", "rupees"], "properties": {"name": {"type": "string", "description": "with its size: పాలు 500 మి.లీ"}, "rupees": {"type": "integer"}}}}}}},
        {"name": "take", "description": "What they buy from the shop, the whole list each time.", "input_schema": {"type": "object", "required": ["lines"], "properties": {"lines": {
            "type": "array", "maxItems": 14, "items": {"type": "object", "required": ["name", "qty"], "properties": {"name": {"type": "string", "description": "exactly as in the shop"}, "qty": {"type": "integer"}}}}}}},
        {"name": "lay_slip", "description": "Lay the slip in front of them for their yes. For a work give `visit_fee` once: what coming and looking ordinarily costs for such a trade in such a town, 99 to 499.",
         "input_schema": {"type": "object", "properties": {"visit_fee": {"type": "integer"}}}},
        {"name": "change", "description": "They change or cancel after the yes.", "input_schema": {"type": "object", "properties": {"cancel": {"type": "boolean"}, "to": _S, "note": _S}}},
        AGREED, {"name": "not_agreed", "description": "They said no to the paper in front of them (another amount of the worker, the repair, an answer to a trouble).", "input_schema": {"type": "object", "properties": {"words": _S}}},
        PASS_WORD, TROUBLE,
        {"name": "stars", "description": "How it went.", "input_schema": {"type": "object", "required": ["stars"], "properties": {"stars": {"type": "integer", "minimum": 1, "maximum": 5}, "words": _S}}}],
    "shop": [{"name": "shop_says", "description": "What the shop says to the order.", "input_schema": {"type": "object", "properties": {"minutes": {"type": "integer", "description": "until it is ready, as they said"},
              "missing": {"type": "array", "items": _S, "description": "names as in the order"}, "instead": _S, "cannot": {"type": "boolean", "description": "they do not take the order at all"}}}}, AGREED, PASS_WORD, TROUBLE],
    "worker": [
        {"name": "answer_offer", "description": "His answer to the offer.", "input_schema": {"type": "object", "required": ["takes"], "properties": {"takes": {"type": "boolean"}, "rupees": {"type": "integer", "description": "only the amount he said"}, "why_not": _S}}},
        {"name": "moved", "description": "He tells how far he is: arrived = at the first place; started = the ride goes, or the thing is picked up; at_the_door = at the last place; finished = the work is done or the thing handed over.",
         "input_schema": {"type": "object", "required": ["now"], "properties": {"now": {"type": "string", "enum": ["arrived", "started", "at_the_door", "finished"]}, "code": {"type": "string", "description": "the number the customer told him, only if he said one"}}}},
        {"name": "found", "description": "What a work needs, for the customer's yes: only parts and rupees he said.", "input_schema": {"type": "object", "required": ["found", "lines"], "properties": {
            "found": _S, "lines": {"type": "array", "minItems": 1, "maxItems": 8, "items": {"type": "object", "required": ["name", "rupees"], "properties": {"name": _S, "rupees": {"type": "integer"}}}}}}},
        {"name": "paid", "description": "The money came.", "input_schema": {"type": "object", "required": ["by"], "properties": {"by": {"type": "string", "enum": ["cash", "online"]}, "given": {"type": "integer", "description": "the cash handed over, only if he said it"}}}},
        {"name": "gives_up", "description": "He cannot come or go on.", "input_schema": {"type": "object", "properties": {"why": _S}}}, AGREED, PASS_WORD, TROUBLE],
    "office": [{"name": "settle", "description": "What the agency offers to put the trouble right.", "input_schema": {"type": "object", "required": ["words"], "properties": {
        "words": {"type": "string", "description": "in their words"}, "rupees_back": {"type": "integer", "description": "only an amount they said"}, "comes_again": {"type": "boolean"}}}}, PASS_WORD],
}


class JobError(ValueError):
    """Told to the model, which puts it right in the same turn."""


# -------------------------------------------------------------------- the job --
def new_job() -> dict[str, Any]:
    return {"way": "", "what": "", "worker_called": "", "name": "", "from": "", "to": "", "km": 0.0, "when": "", "vehicle": "", "pay": "", "cash_note": 0, "note": "", "shop": None, "lines": [], "ready": 0, "shop_ok": False, "fee": 0,
            "prices": None, "stage": "", "slip_note": "", "person": None, "tried": 0, "rupees": 0, "wants": 0, "code": "", "work": None, "paid": None, "said": [], "trouble": None, "stars": 0, "cancelled": None, "dropped": 0}


def after(job: dict[str, Any], stage: str) -> bool:
    """The job stands at this step of its path or later."""
    path = WAYS[job["way"]]["path"] if job["way"] else ()
    return job["stage"] in path and stage in path and path.index(job["stage"]) >= path.index(stage)


def goods(job: dict[str, Any]) -> int:
    return sum(x["qty"] * x["rupees"] for x in job["lines"])


def due(job: dict[str, Any]) -> int:
    """What the customer pays at the end, now."""
    if job["cancelled"]:
        return job["cancelled"]["fee"]
    if job["way"] == "visit" and job["work"] and job["work"]["state"] == "yes":
        return sum(x["rupees"] for x in job["work"]["lines"])  # the coming is not charged on top of a work that is done
    return goods(job) + job["rupees"]


def change_back(job: dict[str, Any]) -> int:
    note = (job["paid"] or {}).get("given") or job["cash_note"]
    return max(0, note - due(job)) if job["pay"] == "cash" and note and job["rupees"] else 0


def price_of(job: dict[str, Any], vehicle: str) -> dict[str, Any]:
    if job["way"] == "visit":
        return fare_estimate.heat_prices({"fair": job["fee"], "minimum": fare_estimate._round5(job["fee"] / 2)})
    return fare_estimate.heat_prices(fare_estimate.price(fare_estimate.VEHICLES[vehicle], job["km"]))


def minutes_away(job: dict[str, Any]) -> int:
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
    return f"₹{p['p1']}, ₹{p['p2']} or ₹{p['p3']}" if p else "not worked out yet"


def job_words(job: dict[str, Any], side: str, language: str) -> str:
    """THE JOB as this person may see it: the number at the door only for the customer."""
    now, out = st._now() + st.timedelta(hours=5, minutes=30), []
    out.append(f"Now it is {now:%A, %H:%M}.")
    out.append(f"THE JOB: {(WAYS[job['way']]['en'] + '; way ' + job['way']) if job['way'] else 'no way chosen yet'}. How it stands: {fact(job)}")
    for key, label in (("what", "what"), ("name", "customer's name"), ("from", "from"), ("to", "to"), ("when", "when"), ("note", "note")):
        if job[key]:
            out.append(f"- {label}: {job[key]}")
    if job["km"]:
        out.append(f"- road distance: about {job['km']:g} km" + (f"; vehicle: {job['vehicle']}" if job["vehicle"] else ""))
    if job["shop"] and side in ("customer", "shop"):
        out.append(f"- shop {job['shop']['name']}: " + "; ".join(f"{i['name']} ₹{i['rupees']}" for i in job["shop"]["items"]))
    elif job["shop"]:
        out.append(f"- shop: {job['shop']['name']}")
    if job["lines"]:
        out.append("- ordered: " + "; ".join(f"{x['qty']} x {x['name']} = ₹{x['qty'] * x['rupees']}" for x in job["lines"]) + f"; together ₹{goods(job)}" + (f"; ready in about {job['ready']} minutes" if job["ready"] else ""))
    if side != "shop" and (job["prices"] or job["rupees"]):
        what = "for coming and looking (nothing of it is added when the work is done)" if job["way"] == "visit" else "for bringing it" if job["way"] == "order" else "for the trip"
        out.append(f"- {what}: {_money(job)}" + (f"; the worker asks ₹{job['wants']}" if job["stage"] == "quoted" else ""))
    if job["person"] and side != "shop":
        out.append(f"- the one who comes: {job['person'].get(language) or job['person']['en']} ({worker_name(job, language)}), {job['person']['stars']} stars" + (" = the person you talk with" if side == "worker" else ""))
    if job["work"] and side != "shop":
        w = job["work"]
        out.append(f"- found: {w['found']}; needs " + "; ".join(f"{x['name']} ₹{x['rupees']}" for x in w["lines"]) + f"; together ₹{sum(x['rupees'] for x in w['lines'])}; " + {"open": "waits for the customer's yes", "yes": "the customer said yes", "no": "the customer said no: only the coming is paid"}[w["state"]])
    if job["rupees"] and job["stage"] != "over":
        out.append(f"- to be paid at the end: ₹{due(job)} " + (f"in {job['pay']}" if job["pay"] else "(how: not said)") + (f"; they give ₹{job['cash_note']}, so ₹{change_back(job)} change must come along" if change_back(job) else ""))
    if job["paid"]:
        out.append(f"- paid: ₹{job['paid']['rupees']} {job['paid']['by']}" + (", online to the QR of the business" if job["paid"]["by"] == "online" else ", cash with the person who came"))
    if side == "customer" and job["code"] and job["person"] and job["stage"] not in ("over", "cancelled") and job["way"] != "visit":
        out.append(f"- the number the customer tells {'the driver on sitting in' if job['way'] == 'ride' else 'the delivery person at the door after looking at it'}: {job['code']}" + (" (used already)" if job["way"] == "ride" and after(job, "moving") else ""))
    if side == "customer" and job["stage"] in ("coming", "there", "booked"):
        out.append(f"- if they cancel now: ₹{cancel_fee(job)} for the one who started already" if cancel_fee(job) else "- they can still cancel for nothing")
    t = job["trouble"]
    if t and (side != "shop" or job["way"] == "order"):
        out.append(f"- TROUBLE told by the {t['from']}: {t['words']}" + (f"; wants: {t['want']}" if t["want"] else "") + "; " + {"open": "waits for the agency", "offer": f"the agency offers: {t['offer']}" + (f", ₹{t['rupees']} back" if t["rupees"] else "") + "; the customer decides",
                                                                                                                                   "closed": f"settled: {t['offer']}" + (f", ₹{t['rupees']} back" if t["rupees"] else ""), "again": f"the customer did not agree to: {t['offer']}. Waits for the agency"}[t["state"]])
        if side == "office" and t["state"] in ("open", "again"):
            whole = (job["paid"] or {}).get("rupees") or due(job)
            out.append(f"- ways to settle it: ₹{fare_estimate._round5(whole * .1)} or ₹{fare_estimate._round5(whole * .25)} back and the thing is kept; it is brought or done again; all of it back (₹{whole}): theirs to choose")
    for m in job["said"][-6:]:
        if side in (m["to"], m["from"]):
            out.append(f"- {m['from']} to {m['to']}: {m['words']}")
    if job["cancelled"]:
        out.append(f"- cancelled by the {job['cancelled']['by']}" + (f"; ₹{job['cancelled']['fee']} for the one who had started" if job["cancelled"]["fee"] else ", nothing to pay"))
    if job["stars"]:
        out.append(f"- the customer gave {job['stars']} stars")
    return "\n".join(out)


def cancel_fee(job: dict[str, Any]) -> int:
    if job["stage"] not in ("coming", "there"):
        return 0
    if job["way"] == "visit":
        return job["rupees"] if job["stage"] == "there" else min(VISIT_CANCEL, job["rupees"])
    return fare_estimate.cancel_fee(job["vehicle"] or "parcel_bike")


# ------------------------------------------------------------------ who waits --
def waits(job: dict[str, Any], side: str) -> str:
    """The paper that waits for this person's yes ("" = none)."""
    if side == "customer":
        if job["trouble"] and job["trouble"]["state"] == "offer":
            return "settle"
        if (job["work"] or {}).get("state") == "open":
            return "work"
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
    if t and t["state"] == "offer" or stage in ("", "slip", "quoted", "nobody", "cancelled") or (job["work"] or {}).get("state") == "open":
        return to("customer")
    news = next((m["to"] for m in job["said"] if not m["told"] and m["to"] != side), "")
    if stage == "shop":
        return to("shop")
    if stage == "finding":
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
        pay += word(f" · ₹{job['cash_note']} ఇస్తారు, చిల్లర తెస్తారు", f" · gives ₹{job['cash_note']}, change comes along")
    fee_called = {"visit": word("వచ్చి చూడటానికి", "Coming and looking"), "order": word("తెచ్చినందుకు", "Bringing it")}.get(way, word("ఛార్జీ", "Fare"))
    if side == "worker" and job["stage"] == "finding" and p:
        mine("offer", word("కొత్త పని", "New job"), "open", [(word("ఏమిటి", "What"), job["what"]), *trip, (word("మీ నుంచి", "From you"), (f"{person['km']:g} కి.మీ" if te else f"{person['km']:g} km") if person else ""),
             (word("మీకు వచ్చేది", "You get"), f"₹{p['p1']} · ₹{p['p2']} · ₹{p['p3']}"), (word("డబ్బు", "Paid by"), pay), (word("గమనిక", "Note"), job["note"])],
             word(f"అవును అంటే ₹{p['p1']}. వేరే రేటు కావాలంటే చెప్పండి.", f"Yes = ₹{p['p1']}. Say it if you want another rate."))
    if side == "shop" and lines and job["stage"] != "slip":
        mine("order", word("ఆర్డర్", "Order"), "open" if job["stage"] == "shop" else "done", [*lines, (word("మొత్తం", "Total"), f"₹{goods(job)}"), (word("డబ్బు", "Paid by"), pay), (word("గమనిక", "Note"), job["note"])])
    if side in ("customer", "office") and job["stage"] and p:
        amount = f"₹{job['wants']}" if job["stage"] == "quoted" else f"₹{job['rupees']}" if job["rupees"] else word(f"₹{p['p1']} నుంచి ₹{p['p3']}", f"₹{p['p1']} to ₹{p['p3']}")
        low, high = goods(job) + (job["wants"] if job["stage"] == "quoted" else job["rupees"] or p["p1"]), goods(job) + (job["wants"] if job["stage"] == "quoted" else job["rupees"] or p["p3"])
        mine("slip", WAYS[way]["paper"].get(language, WAYS[way]["paper"]["en"]), "open" if side == "customer" and job["stage"] in ("slip", "quoted") else "done", [
            (word("ఏమిటి", "What"), job["what"]), (word("పేరు", "Name"), job["name"]), *trip, *lines, (word("సరుకులు", "Goods"), f"₹{goods(job)}" if lines else ""), (fee_called, amount),
            (word("మొత్తం", "Total"), (f"₹{low}" if low == high else word(f"₹{low} నుంచి ₹{high}", f"₹{low} to ₹{high}")) if lines else ""), (word("ఎలా ఇస్తారు", "How you pay"), pay), (word("గమనిక", "Note"), job["note"]),
            (word("వచ్చేది", "Who comes"), f"{person.get(language) or person['en']} · {worker_name(job, language)}" if person and job["rupees"] else ""),
            (word("చెప్పాల్సిన నంబర్", "The number to tell"), job["code"] if side == "customer" and way != "visit" and job["rupees"] and job["stage"] not in ("over", "cancelled") else "")],
            job["slip_note"] or (word("పని చేయిస్తే ఇది వేరేగా కట్టక్కర్లేదు.", "Not charged on top when the work is done.") if way == "visit" else word("డబ్బు ముందే ఇవ్వక్కర్లేదు.", "Nothing is paid before.")))
    w = job["work"]
    if w and side != "shop":
        mine("work", word("పనికి ఎంత అవుతుంది", "What the work costs"), "open" if side == "customer" and w["state"] == "open" else "done", [(word("ఏం బాగోలేదు", "What is wrong"), w["found"]), *((x["name"], f"₹{x['rupees']}") for x in w["lines"]),
             (word("మొత్తం", "Total"), f"₹{sum(x['rupees'] for x in w['lines'])}")], word("కాదు అంటే వచ్చి చూసినందుకు మాత్రమే.", "On a no only the coming is paid."))
    if job["paid"]:
        mine("bill", word("బిల్లు", "Bill"), "done", [*lines, *(((x["name"], f"₹{x['rupees']}") for x in w["lines"]) if w and w["state"] == "yes" else [(fee_called, f"₹{job['rupees']}")]),
             (word("మొత్తం", "Total"), f"₹{job['paid']['rupees']}"), (word("ఇచ్చింది", "Paid"), word("క్యాష్", "Cash") if job["paid"]["by"] == "cash" else word("ఆన్‌లైన్", "Online"))])
    t = job["trouble"]
    if t and side in ("customer", "office") and t["offer"]:
        mine("settle", word("పరిష్కారం", "Putting it right"), "open" if side == "customer" and t["state"] == "offer" else "done", [(word("ఇబ్బంది", "Trouble"), t["words"]), (word("ఏజెన్సీ మాట", "The agency says"), t["offer"]), (word("తిరిగి ఇచ్చేది", "Back to you"), f"₹{t['rupees']}" if t["rupees"] else "")])
    return out[::-1]


# --------------------------------------------------------------- what they told --
def _amount(value: Any, known: str, top: int = 100000) -> int:
    n = st._int(value)
    if n <= 0 or n > top:
        return 0
    if not join_talk.said_number(n, known):
        raise JobError(f"Nobody said {n}. Only amounts they said themselves; ask once if it is needed.")
    return n


def _find(job: dict[str, Any], *, miss: bool = False) -> dict[str, Any]:
    """The next person near by is asked."""
    tried = job["tried"] + (1 if miss else 0)
    if tried >= len(PEOPLE):
        return {**job, "tried": tried, "person": None, "stage": "nobody", "wants": 0}
    return {**job, "tried": tried, "person": dict(PEOPLE[tried]), "stage": "finding", "wants": 0, "rupees": 0}


def _taken(job: dict[str, Any], rupees: int) -> dict[str, Any]:
    return {**job, "rupees": rupees, "wants": 0, "code": job["code"] or str(random.randint(1000, 9999)), "stage": "booked" if job["when"] else "coming"}


def take_yes(job: dict[str, Any], side: str) -> tuple[dict[str, Any], str, str]:
    """Fixed by code: their yes to the paper before them, whatever the model does -> (job, what the model is told, the paper)."""
    paper = waits(job, side)
    if paper == "slip" and job["stage"] == "quoted":
        job = _taken(job, job["wants"])
        return job, f"That was their yes to ₹{job['rupees']}: he comes. Tell who, about how many minutes, and the number to tell him.", "slip"
    if paper == "slip":
        if job["way"] == "order" and not job["shop_ok"]:
            return {**job, "stage": "shop", "slip_note": ""}, "That was their yes: the order is with the shop now. Say so and that you tell them as soon as the shop has answered.", "slip"
        return _find({**job, "tried": 0, "slip_note": ""}), "That was their yes: the people near by are being asked now, nobody has taken it yet. Say so in a few words and that you tell them who comes.", "slip"
    if paper == "work":
        return {**job, "work": {**job["work"], "state": "yes"}, "stage": "working"}, "That was their yes to the repair: he starts. Say so in a few words.", "work"
    if paper == "settle":
        return {**job, "trouble": {**job["trouble"], "state": "closed"}}, "They agree: it is settled. Thank them warmly, in a few words.", "settle"
    if paper == "order":
        return _find({**job, "shop_ok": True, "ready": job["ready"] or 15, "tried": 0}), "The shop takes the order. Thank them; a delivery person is being asked now.", "order"
    job = _taken(job, job["prices"]["p1"])
    return job, f"He takes it for ₹{job['rupees']}. Tell him where to go first and how it is paid.", "offer"


def take_no(job: dict[str, Any], side: str, words: str) -> tuple[dict[str, Any], str]:
    paper = waits(job, side)
    if paper == "slip" and job["stage"] == "quoted":
        job = _find(job, miss=True)
        return job, "They do not want that amount: " + ("the next one is asked." if job["stage"] == "finding" else "three were asked, nobody is left. Say so honestly, and that they may wait a little or name another time or vehicle.")
    if paper == "slip":
        return {**job, "stage": ""}, "They do not say yes to the slip. Ask kindly what to change, or let it be."
    if paper == "work":
        return {**job, "work": {**job["work"], "state": "no"}, "stage": "at_end"}, f"They do not want the work: only the coming is paid, ₹{job['rupees']}. No persuading."
    if paper == "settle":
        t = job["trouble"]
        return {**job, "trouble": {**t, "state": "again", "want": st._text(words, 200) or t["want"]}}, "They do not agree: the agency hears it. Say so kindly."
    if paper == "order":
        return {**job, "stage": "slip", "slip_note": "", "shop": None, "lines": []}, "The shop does not take it: the customer is told and may choose another shop."
    job = _find(job, miss=True)
    return job, "He does not take it. Thank him without a reproach; somebody else is asked."


def act(name: str, given: dict[str, Any], job: dict[str, Any], side: str, known: str, language: str, own: str) -> tuple[dict[str, Any], str, str]:
    """One tool -> (job, what the model is told, the paper to show)."""
    way, te = job["way"], language == "te"
    if name == "tell":
        if job["stage"] not in ("", "slip", "nobody", "over", "cancelled"):
            raise JobError("It is asked for already. A change goes with `change`, a word for the other one with `pass_word`.")
        if job["stage"] in ("over", "cancelled"):
            job = {**new_job(), "name": job["name"], "to": job["to"] if job["way"] in ("order", "visit") else ""}
        new = {**job, "stage": ""}
        if given.get("way") in WAYS and given["way"] != job["way"]:
            new.update(way=given["way"], vehicle="", prices=None, fee=0, shop=None, lines=[], shop_ok=False)
        for key, limit in (("what", 160), ("worker_called", 30), ("from", 120), ("to", 160), ("when", 60), ("note", 200)):
            if text := st._text(given.get(key), limit):
                new[key] = text
        for key in ("from", "to"):
            if given.get(key) and not join_talk.told_of(new[key], known):
                raise JobError(f"They did not say the place {new[key]}. Only places they said; ask for what is missing.")
        if (who := st._text(given.get("name"), 60)) and join_talk.said_name(who, known):
            new["name"] = who
        if given.get("km"):
            new["km"] = round(min(1500.0, max(0.5, float(given["km"]))), 1)
        if given.get("vehicle") in VEHICLES[new["way"]]:
            new["vehicle"] = given["vehicle"]
        if given.get("pay") in ("cash", "online"):
            new["pay"] = given["pay"]
        if given.get("cash_note"):
            new["cash_note"] = _amount(given["cash_note"], known, 20000)
        if (new["km"], new["vehicle"], new["way"]) != (job["km"], job["vehicle"], job["way"]):
            new["prices"] = None
        return new, "Written.", ""
    if name == "prices":
        if way not in ("ride", "parcel") or not job["km"]:
            raise JobError("First write the way and the km with `tell` (a ride or a parcel).")
        return job, "; ".join(f"{fare_estimate.VEHICLES[v]['te' if te else 'en']}: " + " · ".join(f"₹{price_of(job, v)[k]}" for k in ("p1", "p2", "p3")) for v in VEHICLES[way]) + ". Plain numbers: what the driver may take, the customer pays one of them.", ""
    if name == "open_shop":
        items = [{"name": n, "rupees": r} for i in given.get("items") or [] if isinstance(i, dict) and (n := st._text(i.get("name"), 60)) and 0 < (r := st._int(i.get("rupees"))) <= 20000]
        shop = st._text(given.get("name"), 60)
        if way != "order" or not items or not shop:
            raise JobError("Only for an order, with a name and items with prices.")
        if job["stage"] not in ("", "slip", "nobody"):
            raise JobError("The order is with a shop already.")
        return {**job, "stage": "", "shop": {"name": shop, "items": items[:14]}, "lines": [], "shop_ok": False}, "The shop is open. Tell what fits their wish, not everything.", ""
    if name == "take":
        if not job["shop"] or job["stage"] not in ("", "slip"):
            raise JobError("There is no open shop to take from now.")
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
        return {**job, "stage": "", "lines": lines}, f"Written: together ₹{sum(x['qty'] * x['rupees'] for x in lines)} without the bringing.", ""
    if name == "lay_slip":
        if job["stage"] not in ("", "slip", "nobody"):
            raise JobError("Their slip has its yes already.")
        lacks = [w for ok, w in ((way, "what they need"), (job["what"] or job["lines"], "what it is"), (way != "ride" and way != "parcel" or job["from"], "from where"), (job["to"], "to where" if way != "visit" else "where"),
                                (way == "visit" or job["km"], "the km (your estimate, with `tell`)"), (way != "order" or job["lines"], "what they buy, with `take`"),
                                (way not in ("ride", "parcel") or job["vehicle"], "which vehicle")) if not ok]
        if lacks:
            raise JobError(f"THE JOB has not: {'; '.join(lacks)}. If they told it already write it with `tell` and call this again; else ask only for the first.")
        new = {**job, "stage": "slip", "slip_note": "", "vehicle": job["vehicle"] or ("parcel_bike" if way == "order" else ""), "tried": 0}
        if way == "visit":
            new["fee"] = job["fee"] or fare_estimate._round5(min(499, max(99, st._int(given.get("visit_fee"), 199))))
        new["prices"] = price_of(new, new["vehicle"])
        p = new["prices"]
        return new, (f"The slip is on their screen: " + (f"goods ₹{goods(new)}, " if new["lines"] else "") + (f"coming and looking ₹{p['p1']} to ₹{p['p3']}, not charged on top when the work is done" if way == "visit" else f"₹{p['p1']} to ₹{p['p3']} {'for bringing it' if way == 'order' else ''}")
                     + ". Say it in one sentence and that they look and say yes." + ("" if job["pay"] else " How they pay is not said: ask that in the same breath.")), "slip"
    if name == "change":
        if job["stage"] in ("", "slip"):
            raise JobError("Nothing is asked for yet: write the change with `tell` and lay the slip again.")
        if job["stage"] in ("over", "cancelled"):
            raise JobError("It is over already. Something is wrong with it: `trouble`.")
        if given.get("cancel") is True:
            if after(job, "moving") or after(job, "working"):
                raise JobError("It is on its way or being done already and cannot be called back. If something is wrong use `trouble`; on a ride they may tell the driver to stop and get out.")
            fee = cancel_fee(job)
            return {**job, "stage": "cancelled", "cancelled": {"by": side, "fee": fee}, "wants": 0}, "Cancelled. " + (f"₹{fee} is for the one who had started already: say it kindly." if fee else "Nothing is to be paid."), ""
        to, note = st._text(given.get("to"), 160), st._text(given.get("note"), 200)
        if to and after(job, "moving"):
            raise JobError("It is on the way: another last place must be asked of the one who drives. `pass_word`.")
        if not to and not note:
            raise JobError("What changes?")
        new = {**job, "to": to or job["to"], "note": "; ".join(x for x in (job["note"], note) if x)[:300]}
        return {**new, "said": [*job["said"], {"from": side, "to": "worker", "words": "; ".join(x for x in (to, note) if x), "told": False}][-12:]} if job["person"] else new, "Changed; the one who comes hears it. The amount stays as it is.", ""
    if name == "agreed":
        raise JobError("No paper waits for their yes now.")  # one that does is taken in `turn`
    if name == "not_agreed":
        if not waits(job, side):
            raise JobError("No paper waits for an answer now.")
        new, told = take_no(job, side, st._text(given.get("words"), 200))
        return new, told, ""
    if name == "pass_word":
        to, words = given.get("to"), st._text(given.get("words"), 300)
        if to == side or to not in SIDES or not words or (to == "shop" and way != "order"):
            raise JobError("To whom, and what?")
        if to == "worker" and not (job["person"] and job["rupees"]):
            raise JobError("Nobody comes yet. Write it as a note with `tell` or `change`.")
        return {**job, "said": [*job["said"], {"from": side, "to": to, "words": words, "told": False}][-12:]}, "They hear it now. Say so in a few words.", ""
    if name == "trouble":
        words = st._text(given.get("words"), 300)
        if not words or not join_talk.told_of(words, known):
            raise JobError("Only what they told, in their words.")
        if not job["person"] and not job["paid"]:
            raise JobError("Nobody has come yet. What is the matter? A change goes with `change`.")
        told_too = [{"from": side, "to": "shop", "words": words, "told": False}] if way == "order" and side != "shop" else []
        return {**job, "said": [*job["said"], *told_too][-12:], "trouble": {"from": side, "words": words, "want": st._text(given.get("want"), 200), "state": "open", "offer": "", "rupees": 0}}, "The agency hears it now. Say that you see to it and tell them the answer yourself; promise no amount.", ""
    if name == "stars":
        if job["stage"] != "over":
            raise JobError("It is not over yet.")
        return {**job, "stars": min(5, max(1, st._int(given.get("stars"), 5)))}, "Written. Thank them in a few words; with few stars ask what went wrong.", ""
    if name == "shop_says":
        if job["stage"] != "shop":
            raise JobError("No order waits for the shop's answer.")
        if given.get("cannot") is True:
            new, told = take_no(job, side, "")
            return {**new, "slip_note": "", "stage": "", "said": [*job["said"], {"from": "shop", "to": "customer", "words": "ఈ ఆర్డర్ ఇప్పుడు చేయలేము" if te else "we cannot take this order now", "told": False}]}, told, ""
        minutes = _amount(given.get("minutes"), known, 240)
        gone = [x for x in job["lines"] if any(join_talk._same(x["name"], str(m)) or str(m).casefold()[:5] in x["name"].casefold() for m in given.get("missing") or [] if m)]
        if given.get("missing") and not gone:
            raise JobError(f"Which of the order is not there? The order: {', '.join(x['name'] for x in job['lines'])}.")
        if gone:
            left, instead = [x for x in job["lines"] if x not in gone], st._text(given.get("instead"), 200)
            names = ", ".join(x["name"] for x in gone)
            note = (f"షాప్‌లో లేనిది: {names}" if te else f"Not in the shop: {names}") + (f" ({instead})" if instead else "")
            return {**job, "lines": left, "ready": minutes, "shop_ok": bool(left), "stage": "slip" if left else "", "slip_note": note, "said": [*job["said"], {"from": "shop", "to": "customer", "words": note, "told": False}][-12:]}, "The customer is asked now. Say so in a few words.", ""
        new, told, paper = take_yes({**job, "ready": minutes}, side)
        return new, told, paper
    if name == "answer_offer":
        if job["stage"] != "finding":
            raise JobError("No offer waits for an answer now.")
        if given.get("takes") is not True:
            new, told = take_no(job, side, "")
            return new, told, ""
        p, rupees = job["prices"], _amount(given.get("rupees"), known)
        if rupees and (bad := fare_estimate.check_quote(rupees, p)):
            raise JobError(f"₹{rupees} is {'under' if bad == 'below_minimum' else 'over'} what may be taken here (₹{p['minimum']} to ₹{p['max']}). Tell him and ask for an amount in between.")
        if rupees > p["p3"]:
            return {**job, "wants": rupees, "stage": "quoted"}, f"₹{rupees} is more than the customer said yes to: they are asked now. Tell him to wait a moment.", ""
        job = _taken(job, rupees or p["p1"])
        return job, f"It is his for ₹{job['rupees']}. Tell him where to go first and how it is paid" + (f", and to bring ₹{change_back(job)} change." if change_back(job) else "."), ""
    if name == "gives_up":
        if job["stage"] not in ("finding", "booked", "coming", "there"):
            raise JobError("He is at it already; if something is wrong use `trouble`.")
        new = _find({**job, "tried": min(job["tried"], len(PEOPLE) - 2)}, miss=True)
        return {**new, "said": [*job["said"], {"from": "worker", "to": "customer", "words": st._text(given.get("why"), 160) or ("రాలేకపోతున్నారు" if te else "he cannot come"), "told": False}][-12:]}, "The next one is asked; the customer pays nothing more. Thank him kindly.", ""
    if name == "moved":
        return _moved(job, given, known, own)
    if name == "found":
        if way != "visit" or job["stage"] != "there" or (job["work"] or {}).get("state") == "yes":
            raise JobError("That is written when the worker is there and has looked, before the customer's yes.")
        lines = [{"name": n, "rupees": _amount(x.get("rupees"), known)} for x in given.get("lines") or [] if isinstance(x, dict) and (n := st._text(x.get("name"), 80))]
        if not lines or any(not x["rupees"] for x in lines):
            raise JobError("Each part or the labour with its rupees, as he said. Ask only for the one that is missing.")
        return {**job, "work": {"found": st._text(given.get("found"), 200), "lines": lines, "state": "open"}}, f"Together ₹{sum(x['rupees'] for x in lines)}; the customer is asked now. Nothing is done before their yes: tell him to wait a moment.", "work"
    if name == "paid":
        if job["paid"]:
            raise JobError("It is paid already.")
        if job["stage"] != "at_end" and not (way == "ride" and after(job, "there")):
            raise JobError("Money comes at the end: not before the place is reached or the work is finished.")
        by, amount = "online" if given.get("by") == "online" else "cash", due(job)
        cash = _amount(given.get("given"), known, 20000) if by == "cash" else 0
        if cash and cash < amount:
            raise JobError(f"₹{amount} is due, ₹{cash} is less. Tell him and ask how the rest comes.")
        new = {**job, "pay": by, "paid": {"by": by, "rupees": amount, "given": cash}}
        back = change_back(new)
        done = job["stage"] == "at_end" and (way in ("ride", "visit") or job["dropped"])
        return {**new, "stage": "over" if done else job["stage"]}, f"Paid: ₹{amount}." + (f" He gives ₹{back} back." if back else "") + (" It is over: thank him." if done else " Now it is handed over: he asks the customer for the number and tells it." if way in ("parcel", "order") else ""), "bill"
    if name == "settle":
        t = job["trouble"]
        if not t or t["state"] not in ("open", "again"):
            raise JobError("No trouble waits.")
        words, back = st._text(given.get("words"), 300), _amount(given.get("rupees_back"), known)
        whole = (job["paid"] or {}).get("rupees") or due(job)
        if not words or not join_talk.told_of(words, known):
            raise JobError("Only what they decided, in their words.")
        if back > whole:
            raise JobError(f"More than was paid (₹{whole}).")
        answer = [] if t["from"] == "customer" else [{"from": "office", "to": t["from"], "words": words, "told": False}]
        return {**job, "said": [*job["said"], *answer][-12:], "trouble": {**t, "state": "offer" if t["from"] == "customer" else "closed", "offer": words, "rupees": back}}, "It goes to them now. Say so in a few words.", "settle"
    raise JobError("There is no such thing to do.")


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
        if not job["paid"]:
            return {**job, "stage": "at_end"}, f"First the money, then it is handed over: ₹{due(job)}. Ask him if it came, cash or online.", ""
        right()
        return {**job, "stage": "over", "dropped": 1}, "The number is right, it is handed over. Thank him.", "bill"
    raise JobError("That does not fit where the job stands: " + fact(job))


# --------------------------------------------------------------------- guards --
_DANGERS = (("1906", re.compile(r"గ్యాస్\s*(?:వాసన|లీక)|gas\s*(?:smell|leak)|smell\w*\s+(?:of\s+)?gas|गैस\s*(?:की\s*)?(?:गंध|बदबू|लीक|रिस)", re.IGNORECASE)),
            ("101", re.compile(r"మంటలు|నిప్పు\s*అంటు|కాలిపోతోంది|\bon fire\b|आग लग", re.IGNORECASE)),
            ("108", re.compile(r"యాక్సిడెంట్|స్పృహ|రక్తం|ఛాతీ\s*నొప్పి|ఛాతిలో|ఊపిరి\s*(?:ఆడ|అంద)|షాక్\s*(?:కొట్ట|తగిలి)|\b(?:accident|unconscious|bleeding|chest pain|electric shock)\b|एक्सीडेंट|बेहोश|खून|करंट लग", re.IGNORECASE)),
            ("112", re.compile(r"భయంగా|భయమేస్త|కాపాడ|వేధిస్త|తాగి\s*(?:ఉన్న|నడుపు|బండి)|వేరే\s*దారి(?:లో|కి)?\s*(?:తీసుకె|వెళ్|పోతు)|దారి\s*మార్చ|కొడుతున్న|కిడ్నాప్|\b(?:scared|afraid|help me|drunk|harass\w*|kidnap\w*|wrong way)\b|डर लग|बचाओ|शराब पी|गलत रास्त", re.IGNORECASE)))
_NOT_NOW = re.compile(r"లేదు|కాదు|తగ్గిపో|నిన్న|గత|\b(?:no|not|yesterday|last)\b|नहीं|कल", re.IGNORECASE)
HELP_WORDS = {
    "te": {"112": "వెంటనే 112 కి ఫోన్ చేయండి, నేను మీతోనే ఉన్నాను.", "108": "వెంటనే 108 కి ఫోన్ చేయండి.", "101": "అందరూ బయటికి వెళ్ళండి, వెంటనే 101 కి ఫోన్ చేయండి.", "1906": "వెంటనే కిటికీలు తెరిచి బయటికి వెళ్ళండి, స్విచ్‌లు, మంట ముట్టుకోవద్దు. 1906 కి ఫోన్ చేయండి."},
    "hi": {"112": "तुरंत 112 पर फ़ोन कीजिए, मैं आपके साथ हूँ।", "108": "तुरंत 108 पर फ़ोन कीजिए।", "101": "सब बाहर निकलें, तुरंत 101 पर फ़ोन कीजिए।", "1906": "खिड़कियाँ खोलकर तुरंत बाहर निकलें, स्विच या आग न छुएँ। 1906 पर फ़ोन कीजिए।"},
    "en": {"112": "Call 112 right now, I am with you.", "108": "Call 108 right now.", "101": "Everybody go outside and call 101 right now.", "1906": "Open the windows and go outside now, touch no switch and no flame. Call 1906."}}


def danger_in(text: str) -> str:
    """The number to call when their words tell of danger now ("" = none)."""
    for number, words in _DANGERS:
        for part in re.split(r"[.,!?;\n।]", text):
            if words.search(part) and not _NOT_NOW.search(part):
                return number
    return ""


_FOUND = re.compile(r"(?:డ్రైవర్|మనిషి|మెకానిక్|రమేష్|సురేష్|నాగరాజు)[^.?!]{0,30}(?:దొరికా|దొరికింది|ఒప్పుకున్నా|బయలుదేరా|వస్తున్నా)|బుక్\s*(?:అయింది|అయ్యింది|చేశా)|\b(?:is|are) (?:booked|on (?:his|the) way)\b|मिल गया|बुक हो गय", re.IGNORECASE)
_PRICE_WORD = re.compile(r"(?:సరైన|మధ్య|ఎక్కువ|తక్కువ|చవక|మంచి)\s*(?:ధర|రేటు)|\b(?:fair|medium|high|cheap|best)\s*(?:price|rate|fare)|(?:सही|सस्ता|बढ़िया)\s*(?:दाम|रेट)", re.IGNORECASE)
_SAY_YES = re.compile(r"అవును\s*(?:అని\s*)?(?:అన|చెప్ప)|say yes|हाँ\s*(?:कह|बोल)", re.IGNORECASE)
_SECRET = re.compile(r"యూపీఐ\s*పిన్|UPI\s*PIN|కార్డ్\s*నంబర్|ఆధార్|పాస్‌?వర్డ్|card number|aadhaar|password|यूपीआई पिन|आधार", re.IGNORECASE)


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
    if job["stage"] in ("", "slip", "shop", "finding", "quoted", "nobody") and side == "customer" and _FOUND.search(reply):
        return "nobody has taken it yet: do not say that somebody is found or comes. Say how it stands now."
    if _PRICE_WORD.search(reply):
        return "say prices as plain numbers only, without a word like fair, medium, high or cheap."
    if any(_SECRET.search(p) and not join_talk._TOLD_NOT_TO.search(p) for p in re.split(r"(?<=[.?!।\n])\s*", reply)):
        return "never ask for a card number, a UPI PIN, a password or identity papers."
    if any(n not in known.translate(st._DIGITS) for n in re.findall(r"(?<!\d)[6-9]\d{9}(?!\d)", reply.translate(st._DIGITS))):
        return "you made up a phone number. There is none: a word for the other one goes with `pass_word`."
    real = real_money(job)
    if bad := [n for n in st.money_in(reply.translate(st._DIGITS)) if n not in real and not join_talk.said_number(n, known)]:
        return f"do not say ₹{bad[0]}: it stands nowhere. Amounts come only from THE JOB."
    if reply.count("?") > 2:
        return "you ask a row of questions. Keep only the one that matters most now."
    return ""


def real_money(job: dict[str, Any]) -> set[int]:
    p, w = job["prices"] or {}, job["work"] or {"lines": []}
    out = {p.get(k) for k in ("p1", "p2", "p3", "minimum", "max")} | {job["rupees"], job["wants"], job["cash_note"], goods(job), due(job), change_back(job), cancel_fee(job)}
    out |= {goods(job) + p[k] for k in ("p1", "p2", "p3") if k in p} | {goods(job) + job["wants"]}
    out |= {x["rupees"] for x in w["lines"]} | {sum(x["rupees"] for x in w["lines"])} | {i["rupees"] for i in (job["shop"] or {"items": []})["items"]} | {n * x["rupees"] for x in job["lines"] for n in (1, x["qty"])}
    if job["paid"]:
        out |= {job["paid"]["rupees"], job["paid"]["given"]}
    if job["trouble"]:
        whole = (job["paid"] or {}).get("rupees") or due(job)
        out |= {job["trouble"]["rupees"], fare_estimate._round5(whole * .1), fare_estimate._round5(whole * .25), whole - job["trouble"]["rupees"]}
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
            return ("They have just opened ASKODOX on their phone. " f"It is {st.part_of_day()} in India: wish them warmly in one short sentence and ask kindly what they need. No list of what there is.")
        now = {"settle": "The agency answered their trouble: tell it kindly; they say yes or no.", "work": "The worker has looked: tell what he found and the amount, and that nothing is done before their yes.",
               "slip": f"The one who would come asks ₹{job['wants']}: tell it plainly, they decide." if stage == "quoted" else "The slip has changed or still waits: tell what is new and that they say yes."}.get(paper) or {
            "shop": "The shop has not answered yet.", "finding": "Nobody has taken it yet; you are asking.", "nobody": "Three people near by said no. Tell it honestly, be sorry, and offer: ask again in a little while, another vehicle or another time. "
            + ("Rapido, Uber or Ola may also be opened from their own apps." if job["way"] == "ride" else "Porter may also be opened from its own app." if job["way"] == "parcel" else ""),
            "booked": "It is taken for the later time. Tell who comes and that you remind them.", "coming": "Tell who comes, about how many minutes, and the number to tell him if there is one.",
            "there": {"ride": "The driver is there and waits. Tell them, and the number to tell him on sitting in.", "visit": "The worker has arrived.", "order": "The delivery person is in the shop and picks it up.", "parcel": "The person has come to pick it up."}.get(job["way"], ""),
            "moving": "It is on the way: tell about how many minutes." + (" A word that you are there if anything feels wrong." if job["way"] == "ride" else ""), "working": "The work goes on.",
            "at_end": "Tell that it has arrived or is finished and what is to be paid" + (", the change, to look at the things first and then tell the number." if job["way"] in ("order", "parcel") else "."),
            "over": "It is done and paid. " + ("Ask once how it went." if not job["stars"] else "Greet them."), "cancelled": "It is cancelled."}.get(stage, "Go on where the talk stopped.")
        return (said + " " + now).strip()
    if side == "shop":
        return (said + " " + ("A new order waits: tell it with the note and how it is paid, and ask if they have it all and in how many minutes." if paper else "Tell in a few words how the order stands.")).strip()
    if side == "worker":
        now = "An offer waits: tell it in two short sentences with the three amounts." if paper else {
            "coming": "He has taken it: where he goes first.", "there": "He is there: what comes next." , "working": "The customer said yes: he may begin. Then he tells when it is finished.", "at_end": "What is to be paid and how, and the change.",
            "moving": "Where it goes.", "over": "It is done: thank him.", "quoted": "The customer is being asked about his amount.", "cancelled": "The customer cancelled: tell it kindly, and what he gets."}.get(stage, "Nothing waits for him now. Say so in a few words.")
        return (said + " " + now).strip()
    t = job["trouble"]
    return (said + " " + ("A trouble waits: tell both sides without judging and the ways to settle it." if t and t["state"] in ("open", "again") else "Greet in a few words and tell how the one job of this practice stands.")).strip()


def turn(state: dict[str, Any], words: str, side: str, *, ask: Callable[..., dict[str, Any]], language: str = "te", enter: bool = False, yes: bool = False, step: bool = False) -> dict[str, Any]:
    """One thing said by one person -> {"reply", "side", "sides", "paper", "papers", "guide", "stage", "quiet", "state"}. ``enter`` = this person comes now, ``step`` = a little time passes; both:
    ASKODOX speaks first."""
    if side not in SIDES:
        raise KeyError(side)
    started, te = time.monotonic(), language == "te"
    job = {**new_job(), **(state.get("job") or {})}
    talks, usage, log = dict(state.get("talks") or {}), dict(state.get("usage") or {}), list(state.get("log") or [])
    if step:
        job, side, enter = pass_time(job), FIRST, True
    mine = talks.get(side) or {}
    messages, text = list(mine.get("messages") or []), str(words or "").strip()[:2000]
    seen = job_words(job, side, language).partition("\n")[2]  # without the clock

    def done(reply: str, paper: str = "", quiet: bool = False) -> dict[str, Any]:
        now = papers(job, side, language)
        return {"reply": reply, "side": side, "sides": sides(job, language), "quiet": quiet, "paper": next((p for p in now if p["which"] == paper), None), "papers": now, "guide": guide(job, side, language), "stage": job["stage"],
                "place": "ASKODOX", "state": {**state, "demand": True, "job": job, "talks": talks, "usage": usage, "log": log}}

    if enter and not step and messages and mine.get("seen") == seen:
        return done("", quiet=True)  # nothing changed since they were here: no word, no cost
    known = " ".join([*(r["text"] for r in log if r["who"] == side), text])
    said, about, show, waited = re.sub(r"[.!,।\s]+", " ", text).strip().casefold(), text, "", waits(job, side)
    if waited and (yes or said in st._YES) and not enter:
        job, told, show = take_yes(job, side)
        about = f"{text}\n({told})"
    if enter:
        about = f"({SIDE_NAMES[side]['en']} is with you now and has not said anything yet. {news(job, side, not messages)})"
        show = waited
    danger = danger_in(text) if not enter else ""
    if len(messages) > MAX_MESSAGES:
        messages = messages[-MAX_MESSAGES // 2:]
        while messages and not (messages[0]["role"] == "user" and isinstance(messages[0]["content"], str)):
            messages = messages[1:]
    messages = messages + [{"role": "user", "content": about}]
    asked = "\n\nTHIS TIME: they asked you something. Answer exactly that first, then go on." if "?" in text and not enter else ""
    reply, note, checked, silent, beside, acted = "", "", 0, 0, "", False
    remind = not enter and about == text and len(text) > 8 and not danger
    to_whom = "" if side == FIRST else f" You are talking with the {worker_name(job, 'en') if side == 'worker' else SIDE_NAMES[side]['en']}, not with the customer: answer them."
    check = lambda t: wrong_words(t, job, side, known, language, danger)  # noqa: E731

    for _round in range(MAX_ROUNDS):
        try:
            data = ask(system=SYSTEM % {"language": st._LANG.get(language, "the language they write in, in its own script."), "who": f"{SIDE_NAMES[side]['en']}. {SIDE_WORDS[side]}", "moving": job_words(job, side, language)} + asked + note,
                       tools=TOOLS[side], messages=messages, keep=False)
        except Exception:
            if show or danger:
                break
            raise
        for key, count in (data.get("usage") or {}).items():
            if isinstance(count, int):
                usage[key] = usage.get(key, 0) + count
        usage["calls"], note = usage.get("calls", 0) + 1, ""
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        spoken = "\n".join(t for t in (st.without_thoughts(st.plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t)
        calls = [b for b in blocks if b.get("type") == "tool_use"]
        if not calls and remind and not acted and spoken and not check(spoken):
            remind, beside, note = False, spoken, ("\n\nBEFORE YOU ANSWER THIS TIME: you wrote nothing down. If they told something that belongs into THE JOB, agreed, or want something done, use the tool for it now, then answer; if not, just answer them.")
            continue
        if not calls:
            why = "speak to them now, in their language: your last answer held no words for them." if not spoken else check(spoken) or (st.cold_welcome(spoken) if enter and side == FIRST and not job["way"] else "")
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
                reply = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not wrong_words(p, job, side, known, language, "")).strip()
            break
        messages.append({"role": "assistant", "content": blocks})
        answers, beside, acted = [], spoken or beside, True
        for call in calls:
            given, failed, waiting_now = call.get("input") if isinstance(call.get("input"), dict) else {}, False, waits(job, side)
            try:
                if enter:
                    raise JobError("They have said nothing yet: there is nothing to write. Speak to them.")
                if call.get("name") == "agreed" and waited and waiting_now == waited:
                    job, told, paper = take_yes(job, side)
                else:
                    job, told, paper = act(str(call.get("name")), given, job, side, known, language, text)
                show = paper or show
            except (JobError, st.ToolError, ValueError) as error:
                told, failed = str(error), True
            answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told + to_whom, **({"is_error": True} if failed else {})})
        messages.append({"role": "user", "content": answers})
    help_ = HELP_WORDS.get(language, HELP_WORDS["en"])
    if danger and danger not in reply:  # never left to the model
        reply = f"{help_[danger]} {reply}".strip()
    if not reply.strip():
        if not show and job == {**new_job(), **(state.get("job") or {})}:
            raise RuntimeError("no words from the model")
        reply = "సరేనండి." if te else "All right."
    reply = reply.strip()
    messages.append({"role": "assistant", "content": [{"type": "text", "text": reply}]})
    if enter:
        job = {**job, "said": [{**m, "told": True} if m["to"] == side else m for m in job["said"]]}
    talks[side] = {"messages": messages, "seen": job_words(job, side, language).partition("\n")[2]}
    log += [*([] if enter else [{"who": side, "text": text}]), {"who": f"to:{side}", "text": reply, "ms": int((time.monotonic() - started) * 1000)}]
    return done(reply, show)
