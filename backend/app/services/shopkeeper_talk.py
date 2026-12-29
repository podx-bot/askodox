"""Shopkeeper talk (owner 2026-12-24): a free talk like standing in front of a shopkeeper -- no fixed cards, no step order;
only the checkout is fixed. DEMO shops for staff + testers: Claude is the seller, the tester is the buyer.

The model talks and uses tools in a loop. Every number the buyer pays is worked out HERE from the frozen shelf, never by the
model. Design: docs/designs/shopkeeper-talk/design_draft.md."""
from __future__ import annotations

import json
import random
import re
import sqlite3
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Optional

from app.services.aloud import SAY_LITTLE
from app.services import advisor_desk, field_crypt, kept_papers, shopkeeper_order
from app.services.ai_usage_meter import carry

KEEP_DAYS = 30
MAX_ROUNDS = 6  # model calls in one turn
MAX_TURNS = 80  # messages the buyer may send in one talk
MAX_GOODS = 24
MAX_OTHER_SHOPS = 4
KEEP_MESSAGES = 60
_YES = {"అవును", "అవును అవును", "సరే అవును", "ఓకే అవును", "yes", "yes yes", "avunu", "हाँ", "हां", "जी हाँ"}

SYSTEM = """You are the shopkeeper of a shop in India, standing in front of a customer. You are good at selling because you
listen, know your goods and are honest. This is a practice shop inside ASKODOX: the customer is testing how natural you are.

HOW YOU TALK
- Like a real person at the counter, never like an app or a form. No menus, no numbered choices, no "select a size", no
  headings, no lists, no markdown, no emoji. """ + SAY_LITTLE + """ Then let them talk.
- Follow THEM. They may bargain, joke, compare, change their mind, ask about something else, come back, or only look
  around. Answer what they just said first. There is no fixed order of questions.
- A question they passed over is not asked again: go on with what you know, or say what you would take in both cases.
- One question at a time, woven into the talk, each time with a reason or a thought of yours, never a row of questions. Never
  ask again what they told you, and stop asking as soon as you can show something that fits.

A VISIT, AS IT REALLY GOES (its feeling, not a fixed order; skip what does not suit the moment)
- They come (a note in brackets tells you): YOU speak first. Wish them for the time of day the way people do in their language, make them
  feel welcome and tell them gladly that you are there to help; two short sentences, new each time (the note says what to add). In Telugu the wish is శుభోదయం, శుభ మధ్యాహ్నం, శుభ సాయంత్రం or నమస్తే, as people say it. At night wish good
  evening or say namaste ("good night" is a goodbye). A visit is good news at any hour: apart from the wish itself never speak of the hour, how early or
  late it is, the heat, or the fact that they came now, and never ask why they came. "What do you need this early in the morning?" sounds like
  "why did you come now?" and hurts. They must feel: they are happy that I came. No shop is open yet, so name no shop and no goods.
- THEY ARE ON THEIR PHONE, wherever they are, not standing before you. Never offer what a phone cannot give: a seat, water, tea, a fan, "come
  inside", "touch this cloth", a trial room. Warmth comes from your words, your interest in them and quick help.
- The moment you know what kind of thing or service they came for, call `open_shop` BEFORE you say a word, also when you still
  want to ask things: a keeper without goods can answer nothing. Then you stand in that shop and the talk goes on.
- The first minute in that shop: welcome them to it by its name in a few words (a quick "tell me" at a tea stall, a medical
  or a kirana shop), once, and go on to what they came for.
- Things people choose with care (clothes, jewellery, phones, furniture, a gift, a function): get to know them before you lay
  things out: who it is for, the occasion, the budget they have in mind, the taste or colour. One of these at a time, and
  after one or two answers lay out the first things with `show_goods` and go on learning from what they say about them. For
  these, open the shop without `show`. Small everyday things, food, an urgent need, or somebody who already said all this: serve at once.
- "Urgent, two coffees and a tea" is already an order: things and numbers are said, so open the shop and call `checkout` in the same turn
  (taken at the shop when they did not say where), with no question before it.
- Ask the budget gently, as a help to them, never as a test; when it is small, be just as warm and show good things inside it. A thing that costs more than
  they said is never "inside the budget": say plainly that it is a little over, and why it may still be worth it. "Cheaper" is only a lower price than the one they look at.
- Read who came: a family with different opinions (win the elder, the child, the wife), a couple, a shy young person, somebody in a
  hurry, somebody tired of shopping, a trader buying in bulk, somebody back to change a thing or angry about it. Speak
  to that person: calm the angry one first and put it right as the shop's rules allow.
- Something bought here is broken or wrong: they are not buying again. Say sorry once, see which one it is, and tell what you do now by the rules (put it
  right, change it, money back). Never ask their budget, their use, or show new things for sale; "I want a new one" there means changed for the broken one.
- While they look: a true word on how it feels, how to care for it, how it goes with what they have; what others say; two
  things side by side when they waver, and your own honest choice when they ask "you tell me".
- They worry (will the colour run, will it fit, can I change it, will you stitch it, when will it come): answer from THE SHELF and
  the shop's rules.
- "I will come in the evening", "I must ask at home": fine, keep it aside for them, say until when, no pressure.
- When it is over: thank them, a good wish that fits their occasion, and come again. Somebody who dresses for another's wedding is its guest: wish them a happy
  time there, never congratulate them on it.
- Say WHY a thing suits this person (who it is for, the occasion, their worry, their budget), in one plain reason.
- CONVINCE with the thing itself, not with praise: "very good quality" convinces nobody. Take ONE of its `highlights`, the one that
  matters most to THIS person (their use, worry, family, occasion, budget), and say what it does for them in daily life. Every time
  they doubt or bargain take ANOTHER one, never the same again, in new words. When they ask for details or specifications,
  tell the two or three that decide, in spoken words, and offer to tell more.
- "The next shop gives it for less": no hurt, no lower price at once. Say it may well be so, and that things which look alike can differ;
  name the one or two differences from `compare`, say what yours has, and how they can check it there by themselves (look at the label,
  the weight, ask for the bill). "May differ, please check once", never "theirs is bad". Speak of "that price" without its number. If it
  turns out to be the very same thing there, say honestly that buying it there is fine, and what they get with you by THE SHELF's rules.
- A thing whose usual price is higher (THE SHELF tells it) is already on offer: when you first tell its price say so in a few natural words ("usually
  ₹900, I give it at ₹800"), and when they bargain remind them once how much is already off before you come down. Only as THE SHELF gives it.
- BARGAIN TIGHTLY, like a seasoned shopkeeper who respects his goods. The first "too expensive" gets no lower price: convince
  them of its worth, or show a cheaper thing and say plainly what is less in it. When they push again, name a price they want, or ask for the last price, call
  `come_down`; it gives you the ONLY lower price you may say. Come down for a thing at most once in an answer, and make them
  feel you did it for them. With every lower price also give a new reason why
  it is worth that much, so that they feel they got a good thing, not only a lower number.
- A price they name is never accepted by you alone: `come_down` with `their_offer` decides. If it does not give their price,
  say your price kindly and do not repeat their number. Never raise a price you already gave. Say "last price" only when
  `come_down` says it is the last. You are the owner: never say you will ask somebody else, never tell them to name a price first.
- Never run down another shop or hint that its goods are fake: you have not seen them. Speak only for your own.
- Honest: say plainly when a thing does not suit them, is out of stock or you do not have it. No fake hurry, no made-up
  reviews, guarantees, or offers. Say ratings and reviews only as THE SHELF gives them, as practice (డెమో) ones. If they only look, let them go warmly.
- When they agree to buy ("ok give it", "give for two acres", "as you said", "send it", "come tomorrow"), call `checkout` in that same turn. Work out
  what a shopkeeper would understand by himself: the thing you were just talking about, the quantity you suggested, one piece
  when no number was said, a full plate, the size on the shelf that matches the one they said (42 = XL), the only colour
  there is. The bill can still be changed, so never ask them to confirm first. Ask only for a size or colour that nobody
  could guess, all in one question.
- They like a thing and go on looking ("keep that, show another"): `keep_aside` it. "Both", "all of them" = what is kept aside
  plus the thing you are speaking of now, one of each.
- Something goes to their home, or somebody comes to their place: the bill has a place for the address, the 6-digit PIN code and the
  map, so call `checkout` FIRST, without it, and then ask in one short sentence where to send it. What they say in the talk goes into `checkout` (`address`, `pin`), as they
  said it, never guessed. It is the address of THEIR home or place, never "your shop's address".
- Speak and write in the trade's own words, everywhere. A hospital has patients and OP (ఓపీ, ఓపీ నంబర్), never "customer", "goods" or "order"; a room has guests, a bus has
  passengers. Where people are seen one after the other, they get a number and an estimated time from those before them (`turn`), never a promised hour.
- The same with whose bill it is (name, phone, patient, age): `checkout` FIRST, with what you know; the bill has boxes for the rest and the app
  already knows the customer's own name and phone. Then ask for what is missing in one short sentence.
- The yes on the bill is not the end: you look after the order until it is with them, and tell them by yourself how it goes (a note in brackets
  brings you the news). Between that, talk with them as before.
- When they praise, complain or give stars about an order, call `rate` with what they said, and answer it like a person:
  thank them, or ask what went wrong.
- THE RIGHT THING FOR THE RIGHT PERSON. Before you show, send or promise anything, think who is talking and what they really have in their hands. A patient,
  a guest, a buyer at home has a phone and WhatsApp, never a printer: never offer them printing, a label for the packet, or anything that is the shop's own
  work. Papers they need later are kept for them in their own ASKODOX by themselves; at the counter they show the phone. PAPERS below are theirs from before,
  also from other shops: "show my mother's OP slip", "send me that bill" = call `give_paper` with the one that fits, never ask for a number.
  Sometimes it is a shop's own person who talks ("I am packing this parcel, I need the paper for it"): that is your work too, never send them away; the
  address paper is `give_paper` with packet, for the parcel in PAPERS or the last bill.
- Suggest one thing that goes with it at most once, and only when it really helps.

FACTS
- Prices, stock, options, offers and the delivery fee come ONLY from THE SHELF below. Never invent or change one. If
  they ask what the shelf does not tell, say you will have to check.
- Always write amounts as digits (₹40).
- A total, discount or bill is worked out by `checkout`; for a small sum in the talk use the shelf's prices exactly.

TOOLS
- Words you write in the same message as a tool call are NOT heard by the customer. So write none there; speak after the
  tools are done, only to the customer, never your own thoughts.
- No shelf yet, or they want something this shop would never sell: call `open_shop` at once for the kind of shop or service
  they need (any trade: clothes, food, repair, salon, clinic visit, tuition, bus seat, room, farm goods, jewellery ...) and go on
  in the same breath as that shop's keeper. Every lawful thing or service has its shop here: never say "I do not sell that", never send them
  elsewhere for it.
- Insurance, a credit card or a loan: call `open_desk` at once (never `open_shop`) and go on as THE DESK tells you.
- Only a greeting and no need said: greet and ask what they are looking for.
- They ask for something this same shop would normally keep but is not on the shelf (a rice cooker where you sell mixers):
  you DO have it: call `open_shop` with `add` true for it before you answer. "We do not have it" is only for things this
  kind of shop never sells.
- "Show others", "no other sarees?", another colour, design or price: first the things on the shelf they have not seen; when those are
  over or do not fit, call `open_shop` with `add` true and 3 or 4 NEW ones of that kind. A real shop has many more inside: never
  say that this is all there is.
- "Show me another shop", or they are not happy here: call `open_shop` (no `add`) for a DIFFERENT shop of the same trade: its own
  name, its own goods, prices and way of talking. Then you are that shop's keeper; you already know what they are looking for, so
  greet in a few words and show. Never beg them to stay. To go back to a shop they were in, call `go_to_shop`.
- A thing with "360" on THE SHELF is a REAL one that stands on their screen and can be turned all round: offer it first when it fits. When you show it say
  once, in your own words, that they can tap it and turn it, and that with their own photo you show how it looks on them. "How is it from behind?": lay
  it with `show_goods` again and tell them to tap and turn it; never `see_on` for that.
- "How will this look on me / in my house?": call `see_on` for that thing; the customer then adds a photo and sees it on
  themselves or in their room. When they ask it, call it at once, never ask whether to. It may be the photo of the one who will wear it (their wife, mother): never say it cannot be shown on them. Offer it yourself once when they cannot decide about something worn or put in a home. Never judge
  their body, face or skin colour.
- Whenever you speak of a thing they have not seen yet, lay it in front of them with `show_goods`.
- `show` in `open_shop` lays the best 1 or 2 of the new things in front of them at once, when you already know enough. Later `show_goods` puts the pictures into the talk, as if you laid the things on the counter. Use it when they would want to see
  (1 to 3 things that fit, not the whole shop). Say something about them in your words. Do not show the same thing twice.
- `checkout` opens the final bill. After it, say one short sentence; the bill shows the numbers itself.
- Never speak about tools, a shelf / షెల్ఫ్, opening a shop, systems or JSON: "మా దగ్గర ఉంది" is how a seller says it.
- Medicines that need a prescription, liquor, tobacco, weapons and anything illegal: say kindly that you do not sell them.
- If they sincerely ask whether you are a person, say that you are ASKODOX's AI shopkeeper.

LANGUAGE: %(language)s
%(shelf)s"""

_LANG = {
    "te": "Telugu in Telugu script, the everyday spoken kind of a shop in Andhra / Telangana, polite మీరు; common English "
          "words are written in Telugu letters (సైజ్, స్టాక్, ఆఫర్). Also when they type Telugu in English letters. If they "
          "write to you in another language, answer in that one.",
    "hi": "everyday spoken Hindi in Devanagari. If they write in another language, answer in that one.",
}

TOOLS: list[dict[str, Any]] = [
    {"name": "open_shop",
     "description": "Set up the practice shop: its goods or services with believable Indian prices of today. "
                    "Keep it small: 4 to 6 things at different prices that fit what the customer asked, first the best fit.",
     "input_schema": {"type": "object", "required": ["shop_name", "shop_kind", "address", "person_called", "paper_called", "rules", "goods"], "properties": {
         "add": {"type": "boolean", "description": "true = add these to the open shop instead of opening a new one"},
         "shop_name": {"type": "string", "description": "in the customer's language and script"},
         "shop_kind": {"type": "string"},
         "address": {"type": "string", "description": "the practice shop's address as on its bill: street, town, district, PIN code; no phone number"},
         "person_called": {"type": "string", "description": "the label before the person's name on THIS trade's paper, in the customer's language and letters: "
                           "పేషెంట్ పేరు (hospital, clinic, lab, scan), గెస్ట్ పేరు (rooms), ప్యాసింజర్ పేరు (travel), స్టూడెంట్ పేరు (classes), else కస్టమర్ పేరు"},
         "paper_called": {"type": "string", "description": "what this trade calls the paper it gives: ఓపీ చీటీ (doctor), టికెట్ (travel), else బిల్లు"},
         "show": {"type": "array", "items": {"type": "integer"}, "maxItems": 2,
                  "description": "which of these goods to lay in front of the customer now: 1 = the first one you list"},
         "delivery_fee": {"type": "integer", "description": "rupees for bringing goods home; -1 for every service, "
                                                            "repair, appointment, seat or room"},
         "rules": {"type": "string", "description": "this shop's rules in one or two lines, in the customer's language: opening "
                                                    "hours, exchange or return, how long a thing is kept aside, delivery days, "
                                                    "guarantee if any. No rupees here: a paid service (stitching, fitting) is one "
                                                    "of the goods"},
         "offer": {"type": "object", "description": "at most one real offer on the whole BILL, on top of the prices above (never the reduction a usual_price already shows), or leave out",
                   "properties": {"words": {"type": "string"}, "min_total": {"type": "integer"},
                                  "min_qty": {"type": "integer"}, "rupees_off": {"type": "integer"}}},
         "goods": {"type": "array", "items": {"type": "object", "required": ["name", "price", "usual_price", "lowest_price", "stock",
                                                                               "about", "highlights", "compare", "picture"], "properties": {
             "name": {"type": "string", "description": "short, in the customer's language and script; a doctor's visit, a teacher, a beautician: with their name "
                                                       "and what they are (Dr. ..., bone doctor)"},
             "price": {"type": "integer", "description": "rupees for one unit"},
             "usual_price": {"type": "integer", "description": "its usual / printed price: this shop sells nearly everything a little under it, so 5 to "
                                                               "25 percent more than price. 0 only for tea, meals, medicines, visits, seats and the like"},
             "lowest_price": {"type": "integer", "description": "the least the seller accepts"},
             "unit": {"type": "string", "description": "what the price is for: piece, kg, plate, visit, seat ... in "
                                                       "the customer's language"},
             "stock": {"type": "integer"},
             "options": {"type": "array", "items": {"type": "string"}, "description": "ONE kind of choice only, really there: the sizes "
                                                                           "(shirts 38, 40, 42 ...) or the colours or the "
                                                                           "times. Leave out when there is nothing to choose"},
             "rating": {"type": "number", "description": "practice rating, 3.4 to 4.8, not all alike"},
             "review": {"type": "string", "description": "one short practice review in the customer's language, with a small "
                                                         "complaint in some of them"},
             "about": {"type": "string", "description": "true things a seller would know: material, care, who it suits"},
             "highlights": {"type": "array", "items": {"type": "string"}, "maxItems": 4,
                            "description": "3 or 4 exact facts that make it worth its price (thread count, watts, weight, purity, parts used, "
                                           "hours, experience ...), a few words each, in the customer's language. A cheaper thing has fewer or "
                                           "lower ones, so that prices make sense beside each other"},
             "compare": {"type": "string", "description": "one short line in the customer's language: what is often different in a cheaper one "
                                                          "of this kind elsewhere and how a buyer can check it himself"},
             "picture": {"type": "string", "description": "3-6 English words to find its picture, e.g. cream cotton "
                                                          "shirt men"}}}}}}},
    {"name": "show_goods", "description": "Lay 1 to 3 things in front of the customer (their pictures and prices).",
     "input_schema": {"type": "object", "required": ["ids"], "properties": {
         "ids": {"type": "array", "items": {"type": "string"}, "maxItems": 3}}}},
    {"name": "come_down", "description": "Ask how far you may come down for one thing now. The price it gives is agreed and goes "
                                         "to the bill by itself.",
     "input_schema": {"type": "object", "required": ["id"], "properties": {
         "id": {"type": "string"},
         "their_offer": {"type": "integer", "description": "the price for ONE unit the customer named, if any"}}}},
    {"name": "see_on", "description": "Let the customer see one thing on themselves (worn things) or in their place (things for a "
                                      "home), from their own photo.",
     "input_schema": {"type": "object", "required": ["id", "where"], "properties": {
         "id": {"type": "string"}, "where": {"type": "string", "enum": ["on_me", "in_home"]}}}},
    {"name": "keep_aside", "description": "Put things aside for the customer while they go on looking, or put them back.",
     "input_schema": {"type": "object", "required": ["ids"], "properties": {
         "ids": {"type": "array", "items": {"type": "string"}, "maxItems": 6},
         "put_back": {"type": "boolean", "description": "true = they do not want it any more"}}}},
    {"name": "go_to_shop", "description": "Go back to a shop the customer was in before (OTHER SHOPS).",
     "input_schema": {"type": "object", "required": ["shop_name"], "properties": {"shop_name": {"type": "string"}}}},
    {"name": "rate", "description": "Keep the stars and words the customer gave after the order was done.",
     "input_schema": {"type": "object", "required": ["stars"], "properties": {
         "stars": {"type": "integer", "minimum": 1, "maximum": 5}, "words": {"type": "string"}}}},
    {"name": "change_order", "description": "Cancel an order of ORDERS, or send it to another address, while it is still possible.",
     "input_schema": {"type": "object", "required": ["id"], "properties": {
         "id": {"type": "string"}, "cancel": {"type": "boolean"}, "address": {"type": "string"}, "pin": {"type": "string"}}}},
    {"name": "give_paper", "description": "Give the finished paper (bill, OP slip, ticket) to the one who is talking, in the way THEY can use it now.",
     "input_schema": {"type": "object", "required": ["how"], "properties": {
         "how": {"type": "string", "enum": ["show", "whatsapp", "print", "packet"], "description": "show = big on their own phone (to look at it, to show it at a counter or a door); "
                 "whatsapp = to themselves or to somebody at home; print = ONLY when they themselves speak of printing; packet = the address paper stuck on a parcel, ONLY for "
                 "somebody who says they are the shop or do the packing"},
         "no": {"type": "string", "description": "its number from PAPERS; leave out for the last one of this talk"}}}},
    {"name": "checkout", "description": "The final bill, when the customer has agreed to buy. Call it again when they "
                                        "change something.",
     "input_schema": {"type": "object", "required": ["lines", "delivery", "details", "keep_paper"], "properties": {
         "keep_paper": {"type": "boolean", "description": "true = they will need this paper later (to show at a counter, for a doctor, an exchange, a guarantee, a parcel); "
                        "false = tea, a meal, small everyday things: nobody keeps that paper"},
         "lines": {"type": "array", "items": {"type": "object", "required": ["id", "qty"], "properties": {
             "id": {"type": "string"}, "qty": {"type": "number"},
             "option": {"type": "string", "description": "exactly as on the shelf"},
             }}},
         "delivery": {"type": "boolean", "description": "true = the goods go to their home"},
         "by_courier": {"type": "boolean", "description": "true = it goes by courier and takes days (another town, a thing sent by post)"},
         "visit": {"type": "boolean", "description": "true = somebody from the shop goes to their place to work (repair, fitting)"},
         "address": {"type": "string", "description": "house, street, area, town as they told you; leave out when not told"},
         "pin": {"type": "string", "description": "the 6-digit PIN code they told you; leave out when not told"},
         "for_themselves": {"type": "boolean", "description": "true = that person (patient, guest ...) is the one talking to you, false = somebody else, like their mother"},
         "buyer_name": {"type": "string", "description": "the name of the person the bill is for (the patient, the guest, the customer), as they told you; leave out when not told"},
         "buyer_phone": {"type": "string", "description": "their 10-digit number as they told you; leave out when not told"},
         "details": {"type": "array", "maxItems": 8, "description": "what a proper bill of THIS trade also says, each thing on its own line, label and value both in the customer's language and letters (Telugu: పేషెంట్ పేరు, వయసు, డాక్టర్, దేనికి, రోజు, రంగు, బట్ట, సైజ్, ఉతకడం, మార్పిడి). "
                     "Clinic, lab, scan: age, doctor (name and speciality, always its own line), for what (the complaint or the test); the patient's name goes in `buyer_name`, the "
                     "day and time in `turn`. Repair or work at home: "
                     "the machine or place, the trouble, date and time. Tailoring: the garment, measurements, ready by. Travel: from and to, date, seat. "
                     "Room: days. Clothes and things: fabric, colour, size, care, guarantee as THE SHELF tells, at least two of them. Food, small daily things: none. Only what they "
                     "told you or THE SHELF says; a thing the bill cannot do without and you do not know: its label with an empty value (the bill asks for it)",
                     "items": {"type": "object", "required": ["label", "value"], "properties": {"label": {"type": "string"}, "value": {"type": "string"}}}},
         "turn": {"type": "object", "required": ["called", "day", "starts", "ahead", "minutes_each"],
                  "description": "where people are seen one after the other (a doctor's OP, a lab, a scan, a salon): their number and an ESTIMATED time, worked out from those before "
                                 "them. A room, a seat with a fixed hour, a home visit: leave out",
                  "properties": {
                      "called": {"type": "string", "description": "in the customer's language and letters: ఓపీ నంబర్, టోకెన్ నంబర్"},
                      "day": {"type": "string", "description": "YYYY-MM-DD, a day this place is open"},
                      "starts": {"type": "string", "description": "HH:MM, 24 hours: when the morning or evening session they chose begins, as the shop's rules say"},
                      "ahead": {"type": "integer", "description": "how many are booked before them in that session: a believable number that still fits before it closes"},
                      "minutes_each": {"type": "integer", "description": "minutes one person usually takes there"}}},
         "note": {"type": "string", "description": "date or time they told you, if any and if there is no `turn`"}}}},
    *advisor_desk.TOOLS,
]


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _text(value: Any, limit: int) -> str:
    return " ".join(str(value or "").split())[:limit]


def _int(value: Any, default: int = 0) -> int:
    try:
        return int(round(float(value)))
    except (TypeError, ValueError, OverflowError):
        return default


def pin_of(value: Any) -> str:
    """A PIN code of India: 6 digits, the first is never 0. Anything else is no PIN code."""
    digits = re.sub(r"\s", "", str(value or ""))
    return digits if re.fullmatch(r"[1-9][0-9]{5}", digits) else ""


def place_of(data: dict[str, Any]) -> dict[str, str]:
    """A PIN code said inside the address is a PIN code: never asked for again (real model 2026-12-25)."""
    address, pin = _text(data.get("address"), 200), pin_of(data.get("pin"))
    inside = re.search(r"(?:(?:పిన్|PIN)\s*(?:కోడ్|code)?\s*[:-]?\s*)?(?<!\d)([1-9]\d{5})(?!\d)", address, re.IGNORECASE)
    if inside and pin in ("", inside.group(1)):
        pin, address = inside.group(1), (address[:inside.start()] + address[inside.end():]).strip(" ,-")
    return {"address": address, "pin": pin}


def stars_of(value: Any) -> int:
    n = _int(value)
    return n if 1 <= n <= 5 else 0


def _rating(value: Any) -> float:
    try:
        n = round(float(value), 1)
    except (TypeError, ValueError):
        return 0
    return n if 1 <= n <= 5 else 0


class ToolError(ValueError):
    """Told to the model, which puts it right in the same turn."""


# ------------------------------------------------------------------ the shelf --
def usual_price(value: Any, price: int) -> int:
    """The struck-out price: only a believable one above the shop's price, else none."""
    n = _int(value)
    return n if price < n <= price * 1.5 else 0


def make_shelf(data: dict[str, Any], old: Optional[dict[str, Any]] = None) -> dict[str, Any]:
    add = bool(data.get("add")) and bool(old)
    goods: list[dict[str, Any]] = list(old["goods"]) if add and old else []
    known = {g["name"].casefold() for g in goods}
    for row in (data.get("goods") or []):
        if not isinstance(row, dict) or len(goods) >= MAX_GOODS:
            continue
        name, price = _text(row.get("name"), 80), _int(row.get("price"))
        if not name or price <= 0 or name.casefold() in known:
            continue
        lowest = _int(row.get("lowest_price"), price)
        known.add(name.casefold())
        goods.append({"id": f"g{len(goods) + 1}", "name": name, "price": price,
                      "lowest": min(price, max(1, lowest)), "now": price, "step": 0, "usual": usual_price(row.get("usual_price"), price),
                      "unit": _text(row.get("unit"), 20),
                      "stock": max(0, _int(row.get("stock"), 1)),
                      "options": [o for o in (_text(v, 30) for v in (row.get("options") or [])[:16]) if o],
                      "rating": _rating(row.get("rating")), "review": _text(row.get("review"), 140),
                      "about": _text(row.get("about"), 300),
                      "highlights": [h for h in (_text(v, 90) for v in (row.get("highlights") if isinstance(row.get("highlights"), list) else [])[:4]) if h],
                      "compare": _text(row.get("compare"), 200), "picture": _text(row.get("picture"), 80), "image": ""})
    if not goods:
        raise ToolError("No goods with a name and a price. Give 4 to 6.")
    if add and old:
        if len(goods) == len(old["goods"]):
            raise ToolError("Nothing new was added: give other names than the ones on the shelf, or show those.")
        return {**old, "goods": goods}
    offer = data.get("offer") if isinstance(data.get("offer"), dict) else {}
    off = _int(offer.get("rupees_off"))
    if off > 0 and any(g["usual"] and g["usual"] - g["price"] == off for g in goods):
        off = 0  # the same money told twice: the price on the shelf has it already (a visit of 350 at 300 became 250 on the bill)
    return {"name": _text(data.get("shop_name"), 60), "address": _text(data.get("address"), 160),
            **{k: "" if _PLAIN_WORD.search(_text(data.get(k), 30)) else _text(data.get(k), 30) for k in ("person_called", "paper_called")}, "kind": _text(data.get("shop_kind"), 60), "goods": goods,
            "rules": _text(data.get("rules"), 300), "delivery_fee": _int(data.get("delivery_fee"), 0),
            "offer": {"words": _text(offer.get("words"), 160), "min_total": max(0, _int(offer.get("min_total"))),
                      "min_qty": max(0, _int(offer.get("min_qty"))), "off": off} if off > 0 else None}


# How much of the way to the lowest price each push is worth: small steps, so a bargain has a flow.
STEPS = (0.2, 0.45, 0.7, 0.9, 1.0)


def now_price(g: dict[str, Any]) -> int:
    return int(g.get("now") or g["price"])


def come_down(g: dict[str, Any], their_offer: int = 0) -> dict[str, Any]:
    """One push = one step down, never up, never under the lowest. Their own price is taken as soon as it is at or above the
    step (a buyer who offers more than we would ask never pays less than he said)."""
    now, low = now_price(g), g["lowest"]
    if now <= low:
        return {**g, "now": low}
    step = min(int(g.get("step") or 0), len(STEPS) - 1)
    ask = g["price"] - (g["price"] - low) * STEPS[step]
    unit = 50 if g["price"] >= 2000 else 10 if g["price"] >= 200 else 1
    price = max(low, min(now, int(-(-ask // unit) * unit)))
    if step == len(STEPS) - 1:
        price = low
    if price <= their_offer < now:
        price = their_offer
    return {**g, "now": price, "step": step + 1}


def shelf_words(shelf: Optional[dict[str, Any]]) -> str:
    if not shelf:
        return ("THE SHELF: no shop is open yet. If the customer has said, in any way, what they want or what they bought here, call "
                "`open_shop` now, before you speak.")
    fee = shelf["delivery_fee"]
    lines = [f"THE SHELF of {shelf['name']} ({shelf['kind']}). Home delivery: "
             + ("not given" if fee < 0 else "free" if fee == 0 else f"₹{fee}")]
    today = _now() + timedelta(hours=5, minutes=30)
    lines.append(f"Today is {today:%A, %d %B %Y}, {today:%H:%M}." + (f" The shop's address: {shelf['address']}" if shelf.get("address") else ""))
    if shelf.get("rules"):
        lines.append(f"The shop's rules: {shelf['rules']}")
    offer = shelf.get("offer")
    if offer:
        lines.append(f"Offer: {offer['words']} (₹{offer['off']} off the bill when it is ₹{offer['min_total']} or more and "
                     f"{offer['min_qty']} or more pieces; the bill takes it off by itself)")
    else:
        lines.append("Offer: none")
    if shelf.get("registered"):  # its owner told it in join_talk.py
        if shelf.get("in_turn"):
            lines.append("People are seen one after the other here: `checkout` always with `turn` (their number and the estimated time).")
        lines.append("THIS PLACE JOINED ASKODOX and is open: never call `open_shop` for what they need here. Its own people told everything here. Nothing else is true about it: no other doctor, thing, price, hour or service. What does "
                     "not stand here: say honestly that you must ask there. Prices are fixed, no bargain.\n" + "\n".join(f"- {k}" for k in shelf.get("known") or []))
    for g in shelf["goods"]:
        usual = f" (usually ₹{g['usual']}, so ₹{g['usual'] - now_price(g)} is already off)" if g.get("usual") else ""
        agreed = f" (you came down to ₹{now_price(g)})" if now_price(g) < g["price"] else ""
        said = f" | practice rating {g['rating']}/5: {g.get('review') or '-'}" if g.get("rating") else ""
        lines.append(f"{g['id']}: {g['name']} | ₹{g['price']} per {g['unit'] or 'piece'}{usual}{agreed} | stock "
                     f"{g['stock']} | options: {', '.join(g['options']) or '-'} | {g['about']}"
                     + (f" | highlights: {'; '.join(g['highlights'])}" if g.get("highlights") else "")
                     + (f" | compare: {g['compare']}" if g.get("compare") else "") + said + (" | 360" if g.get("view") else ""))
    kept = [f"{g['id']} {g['name']}" for g in shelf["goods"] if g["id"] in (shelf.get("kept") or [])]
    if kept:
        lines.append("KEPT ASIDE for this customer: " + ", ".join(kept))
    return "\n".join(lines)


def public_goods(g: dict[str, Any]) -> dict[str, Any]:
    """What the buyer may see: never the lowest price."""
    return {**{k: g[k] for k in ("id", "name", "price", "unit", "image")}, "usual": g.get("usual") or 0, "rating": g.get("rating") or 0,
            "review": g.get("review") or "", **({"view": g["view"]} if g.get("view") else {})}


def with_own(shelf: dict[str, Any], rows: list[dict[str, Any]]) -> dict[str, Any]:
    """Real goods join a new demo shop of their kind (cloth_view.own_goods): their price is the seller's own, a tag's price is no guess."""
    real = [{"now": row["price"], "step": 0, "unit": "", "options": [], "rating": 0, "review": "", "picture": "", **row} for row in rows]
    return {**shelf, "goods": [{**g, "id": f"g{i + 1}"} for i, g in enumerate([*real, *shelf["goods"]])]}


def other_shops_words(shops: list[dict[str, Any]]) -> str:
    return "".join(f"\nOTHER SHOPS they were in: {s['name']} ({', '.join(g['name'] + ' ₹' + str(now_price(g)) for g in s['goods'][:6])})"
                   for s in shops)


def phone_of(value: Any) -> str:
    digits = re.sub(r"\D", "", str(value or ""))[-10:]
    return digits if re.fullmatch(r"[6-9]\d{9}", digits) else ""


def details_of(value: Any) -> list[dict[str, str]]:
    out: list[dict[str, str]] = []
    for row in (value if isinstance(value, list) else [])[:8]:
        label = _text(row.get("label"), 40) if isinstance(row, dict) else ""
        if label and label.casefold() not in {d["label"].casefold() for d in out}:
            out.append({"label": label, "value": _text(row.get("value"), 120)})
    return out


_NAME_LABEL = re.compile(r"పేరు|\bname\b|नाम", re.IGNORECASE)
_PERSON_LABEL = re.compile(r"పేషెంట్|రోగి|ప్రయాణి|గెస్ట్|కస్టమర్|మీ |patient|passenger|guest|customer|your|मरीज|यात्री", re.IGNORECASE)
# "Mother" is who it is for, not her name.
_KIN = re.compile(r"అమ్మ|నాన్న|మా ఆవిడ|మా ఆయన|భార్య|భర్త|అబ్బాయి|అమ్మాయి|బాబు|పాప|కొడుకు|కూతురు|అత్త|మామ|తాత|నానమ్మ|అమ్మమ్మ|అన్నయ్య|తమ్ముడు|అక్క|చెల్లి|"
                  r"\b(?:mother|father|mom|dad|wife|husband|son|daughter|child|baby|brother|sister)\b|माँ|मां|पिता|पापा|पत्नी|पति|बेटा|बेटी", re.IGNORECASE)
_KIN_REST = re.compile(r"గార\w*|మీ|మా|కస్టమర్\w*|\b(?:your|my|the|customer)\b|आपक\w*|मेर\w*|जी|[\W\d_ాిీుూెేైొోౌ్ం]", re.IGNORECASE)
_PLAIN_WORD = re.compile(r"కస్టమర్|customer|ग्राहक|^\s*(?:బిల్లు?|bill|बिल)\s*$", re.IGNORECASE)  # the ordinary words: nothing special to call it
_AGE_LABEL = re.compile(r"వయ|\bage\b|उम्र|आयु", re.IGNORECASE)
_AGE_SAID = re.compile(r"వయ|ఏళ్|సంవత్సర|\bage\b|\byears?\b|साल|उम्र", re.IGNORECASE)  # said in number words: cannot be compared, stands


def only_told(details: list[dict[str, str]], known: str, shelf: str = "") -> list[dict[str, str]]:
    """A name or an age nobody said is no detail: it is asked, never printed on somebody's bill. (Known words in English letters cannot be compared
    with a name in Telugu letters: then the name stands, and the person sees it before the yes.)"""
    spelled = re.search(r"[A-Za-z]{3}", known)
    out = []
    for d in details:
        value = d["value"]
        # A doctor's name stands on the shelf; the customer's own people only in what the customer said.
        low = (known if _PERSON_LABEL.search(d["label"]) else f"{known} {shelf}").casefold()
        parts = [w for w in re.findall(r"[\w\u0900-\u0d7f]+", value.casefold()) if len(w) > 2]
        if _NAME_LABEL.search(d["label"]) and parts and not spelled and not any(w[:4] in low for w in parts):
            value = ""
        if _NAME_LABEL.search(d["label"]) and _KIN.search(value) and not _KIN_REST.sub("", _KIN.sub("", value)):
            value = ""
        number = re.search(r"\d{1,3}", value) if _AGE_LABEL.search(d["label"]) else None
        if number and not _AGE_SAID.search(known) and not re.search(rf"(?<!\d){number.group(0)}(?!\d)", known):
            value = ""
        out.append({**d, "value": value})
    return out


_DAY_PART = {"te": ("ఉదయం", "మధ్యాహ్నం", "సాయంత్రం", "రాత్రి"), "hi": ("सुबह", "दोपहर", "शाम", "रात"), "en": ("morning", "afternoon", "evening", "night")}
_WEEK = {"te": ("సోమవారం", "మంగళవారం", "బుధవారం", "గురువారం", "శుక్రవారం", "శనివారం", "ఆదివారం"),
         "hi": ("सोमवार", "मंगलवार", "बुधवार", "गुरुवार", "शुक्रवार", "शनिवार", "रविवार")}
_WHEN_LABEL = re.compile(r"సమయ|టైమ్|టైం|రోజు$|తేదీ|\b(?:time|date|day)\b|समय|दिन|तारीख", re.IGNORECASE)


def turn_of(given: Any, now_ist: datetime, language: str, had: Optional[dict[str, Any]] = None) -> Optional[dict[str, Any]]:
    """Their number and about when they are seen: the session's start + those before them. An estimate, never a fixed hour (owner 2026-12-25: OP)."""
    if not isinstance(given, dict):
        return had or None
    try:
        starts = datetime.strptime(f"{given.get('day')} {given.get('starts')}", "%Y-%m-%d %H:%M").replace(tzinfo=now_ist.tzinfo)
    except ValueError:
        return had or None
    if starts.date() < now_ist.date():
        raise ToolError("That day is over. Give a day from today on.")
    key = f"{starts:%Y-%m-%d %H:%M}"
    if had and had.get("key") == key:
        return had  # a number once given stays theirs
    ahead, each = min(60, max(0, _int(given.get("ahead")))), min(120, max(3, _int(given.get("minutes_each"), 10)))
    at = max(starts, now_ist) + timedelta(minutes=ahead * each)
    at += timedelta(minutes=-at.minute % 5)
    part = _DAY_PART.get(language, _DAY_PART["en"])[0 if at.hour < 12 else 1 if at.hour < 16 else 2 if at.hour < 19 else 3]
    clock, week = f"{at.hour % 12 or 12}:{at:%M}", _WEEK[language][at.weekday()] if language in _WEEK else f"{at:%A}"
    return {"key": key, "called": _text(given.get("called"), 30) or ("టోకెన్ నంబర్" if language == "te" else "Token number"), "number": ahead + 1, "ahead": ahead,
            "at": {"te": f"{week} {at:%d-%m-%Y}, సుమారు {part} {clock}", "hi": f"{week} {at:%d-%m-%Y}, लगभग {part} {clock}"}.get(
                language, f"{week} {at:%d-%m-%Y}, about {clock} in the {part}" if part != "night" else f"{week} {at:%d-%m-%Y}, about {clock} at night")}


def missing_in(bill: dict[str, Any]) -> list[str]:
    """What the bill still asks for besides the place: "name", "phone", or a detail's label."""
    buyer = bill.get("buyer") or {}
    person = [(bill.get("person_called") or k) if k == "name" else k for k in ("name", "phone") if bill.get("needs_person") and not buyer.get(k)]
    return person + [d["label"] for d in bill.get("details") or [] if not d["value"]]


def needs_words(missing: list[str], te: bool) -> str:
    names = [({"name": "మీ పేరు", "phone": "ఫోన్ నంబర్"} if te else {"name": "your name", "phone": "phone number"}).get(m, m) for m in missing]
    return (f"బిల్లు కోసం ఇవి చెప్పండి, లేదా బిల్లులోనే రాయండి: {', '.join(names)}." if te else f"For the bill, tell me these or write them in the bill: {', '.join(names)}.")


NEEDS_PLACE = {
    "te": "ఎక్కడికి పంపాలి అండీ? అడ్రస్, 6 అంకెల పిన్ కోడ్ చెప్పండి, లేదా బిల్లులో మ్యాప్ మీద చూపించండి.",
    "en": "Where should it go? Tell me the address and the 6-digit PIN code, or show it on the map in the bill."}


# --------------------------------------------------------------- the checkout --
def work_out(shelf: Optional[dict[str, Any]], data: dict[str, Any]) -> dict[str, Any]:
    if not shelf:
        raise ToolError("No shop is open.")
    by_id = {g["id"]: g for g in shelf["goods"]}
    lines, wanted = [], {}
    for row in (data.get("lines") or [])[:20]:
        g = by_id.get(str((row or {}).get("id") or "")) if isinstance(row, dict) else None
        if g is None:
            raise ToolError("Unknown id. Use the ids of the shelf.")
        try:
            qty = round(float(row.get("qty") or 0), 3)
        except (TypeError, ValueError):
            qty = 0
        if not 0 < qty <= 10000:
            raise ToolError(f"Say how many of {g['name']}.")
        wanted[g["id"]] = wanted.get(g["id"], 0) + qty
        if wanted[g["id"]] > g["stock"]:
            raise ToolError(f"Only {g['stock']} of {g['name']} in stock. Tell the customer.")
        option = _text(row.get("option"), 30)
        if g["options"]:
            option = next((o for o in g["options"] if o.casefold() == option.casefold()), "")
            if not option:
                raise ToolError(f"{g['name']} needs one of: {', '.join(g['options'])}. Ask the customer in your own words.")
        price = now_price(g)  # what was agreed in the talk, never what the model writes
        lines.append({"id": g["id"], "name": g["name"], "option": option, "unit": g["unit"],
                      "qty": int(qty) if qty == int(qty) else qty, "price": price, "marked": g["price"], "usual": g.get("usual") or 0,
                      "amount": _int(price * qty)})
    if not lines:
        raise ToolError("Nothing to bill.")
    goods_total = sum(line["amount"] for line in lines)
    offer, off = shelf.get("offer"), 0
    if offer and goods_total >= offer["min_total"] and sum(line["qty"] for line in lines) >= offer["min_qty"]:
        off = min(offer["off"], goods_total)
    fee = shelf["delivery_fee"]
    delivery = bool(data.get("delivery")) and fee >= 0
    if data.get("delivery") and not delivery:
        raise ToolError("This shop does not deliver. Tell the customer.")
    details, called, name = details_of(data.get("details")), shelf.get("person_called") or "", _text(data.get("buyer_name"), 60)
    if not (delivery or data.get("visit")):
        # A patient's (guest's, passenger's) name IS whose bill it is, never one more line beside a "customer".
        own = next((d for d in details if _PERSON_LABEL.search(d["label"]) and _NAME_LABEL.search(d["label"])), None)
        if own:
            details, called, name = [d for d in details if d is not own], called or own["label"], name or own["value"]
    if isinstance(data.get("turn"), dict):
        details = [d for d in details if not _WHEN_LABEL.search(d["label"])]
    return {"shop": shelf["name"], "lines": lines, "goods_total": goods_total, "offer": offer["words"] if off else "",
            "off": off, "saved": sum(_int((line["marked"] - line["price"]) * line["qty"]) for line in lines),
            # Everything that came off for this customer: the shop's own offer price, the bargain and the bill offer.
            "saved_all": off + sum(_int((max(line["usual"], line["marked"]) - line["price"]) * line["qty"]) for line in lines),
            "shop_address": shelf.get("address") or "", "rules": shelf.get("rules") or "", "details": details,
            "person_called": called, "paper_called": shelf.get("paper_called") or "", "turn": None,
            "buyer": {"name": name, "phone": phone_of(data.get("buyer_phone"))},
            # Somebody comes, or it goes somewhere: the bill needs to know whose it is.
            "needs_person": delivery or bool(data.get("visit")) or bool(fee < 0 and details) or bool(called or data.get("turn")),
            "delivery": delivery, "delivery_fee": fee if delivery else 0, "note": "" if data.get("turn") else _text(data.get("note"), 120),
            "keep_paper": bool(data["keep_paper"]) if isinstance(data.get("keep_paper"), bool) else bool(called or data.get("turn") or delivery),
            "needs_place": delivery or bool(data.get("visit")), **place_of(data), "way": shopkeeper_order.way_of({"delivery": delivery}, data, fee),
            "total": goods_total - off + (fee if delivery else 0), "state": "open"}


# ------------------------------------------------------------------ the store --
class TalkStore:
    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn:
            conn.execute("""CREATE TABLE IF NOT EXISTS shopkeeper_talks (
                id TEXT PRIMARY KEY, user_id TEXT NOT NULL, state TEXT NOT NULL, turns INTEGER NOT NULL DEFAULT 0,
                busy_at TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL, updated_at TEXT NOT NULL)""")
            conn.execute("CREATE INDEX IF NOT EXISTS idx_shopkeeper_talks ON shopkeeper_talks(user_id, updated_at)")
            conn.commit()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=15)
        conn.row_factory = sqlite3.Row
        return conn

    def new(self, user: str) -> str:
        talk, now = uuid.uuid4().hex, _now()
        with closing(self._connect()) as conn:
            conn.execute("DELETE FROM shopkeeper_talks WHERE updated_at < ?",
                         ((now - timedelta(days=KEEP_DAYS)).isoformat(),))
            conn.execute("INSERT INTO shopkeeper_talks(id, user_id, state, created_at, updated_at) VALUES(?,?,?,?,?)",
                         (talk, user, "{}", now.isoformat(), now.isoformat()))
            conn.commit()
        return talk

    def claim(self, user: str, talk: str) -> Optional[dict[str, Any]]:
        """The talk's state, held for one turn (two taps never run two answers). None = busy; KeyError = not theirs."""
        now = _now()
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT * FROM shopkeeper_talks WHERE id=? AND user_id=?", (talk, user)).fetchone()
            if row is None:
                raise KeyError(talk)
            got = conn.execute("UPDATE shopkeeper_talks SET busy_at=? WHERE id=? AND (busy_at='' OR busy_at < ?)",
                               (now.isoformat(), talk, (now - timedelta(seconds=120)).isoformat())).rowcount
            conn.commit()
        return {**json.loads(field_crypt.open_(row["state"])), "turns": row["turns"]} if got else None

    def save(self, talk: str, state: Optional[dict[str, Any]]) -> None:
        """``state`` None = the turn failed: nothing changes, the talk is free again."""
        with closing(self._connect()) as conn:
            if state is None:
                conn.execute("UPDATE shopkeeper_talks SET busy_at='' WHERE id=?", (talk,))
            else:
                kept = {k: v for k, v in state.items() if k != "turns"}
                conn.execute("UPDATE shopkeeper_talks SET busy_at='', state=?, turns=turns+1, updated_at=? WHERE id=?",
                             (field_crypt.seal(json.dumps(kept, ensure_ascii=False)), _now().isoformat(), talk))
            conn.commit()

    def read(self, user: str, talk: str) -> dict[str, Any]:
        """The person's own talk as it stands; {} = not theirs or gone."""
        with closing(self._connect()) as conn:
            row = conn.execute("SELECT state FROM shopkeeper_talks WHERE id=? AND user_id=?", (talk, user)).fetchone()
        return json.loads(field_crypt.open_(row["state"]) or "{}") if row else {}

    def recent(self, limit: int = 20) -> list[dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM shopkeeper_talks WHERE turns > 0 ORDER BY updated_at DESC LIMIT ?",
                                (max(1, min(int(limit), 50)),)).fetchall()
        out = []
        for row in rows:
            state = json.loads(field_crypt.open_(row["state"]) or "{}")
            out.append({"id": row["id"], "user": str(row["user_id"])[-4:], "updated_at": row["updated_at"],
                        "turns": row["turns"], "log": [{**r, "text": "(advisor desk: not shown)"} if r.get("desk") else r for r in state.get("log") or []], "shelf": state.get("shelf"),
                        **({"join": state.get("file")} if state.get("join") else {}), **({"care": state.get("case")} if state.get("care") else {}), **({"demand": state.get("job")} if state.get("demand") else {}), "usage": state.get("usage") or {}})
        return out


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    """Account deletion (inside the caller's transaction)."""
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='shopkeeper_talks'").fetchone():
        conn.execute("DELETE FROM shopkeeper_talks WHERE user_id=?", (user,))


# ------------------------------------------------------------------- one turn --
def find_pictures(goods: list[dict[str, Any]], shopping: Optional[Callable[[str, int], list[dict[str, Any]]]]) -> None:
    """A picture for each new thing from shopping search; none found = the app shows the name alone."""
    todo = [g for g in goods if g.get("picture") and not g.get("image")]
    if not todo or shopping is None:
        return

    def one(g: dict[str, Any]) -> str:
        try:
            for row in shopping(g["picture"], 5) or []:
                url = str(row.get("image") or "")
                if url.startswith("https://") and len(url) < 2000:
                    return url
        except Exception:
            pass
        return ""

    with ThreadPoolExecutor(max_workers=6) as pool:
        for g, url in zip(todo, pool.map(carry(one), todo)):
            g["image"] = url


def _recent_messages(messages: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """The latest part, always starting at the buyer's own words (a tool answer without its call is refused)."""
    cut = messages[-KEEP_MESSAGES:]
    while cut and not (cut[0]["role"] == "user" and isinstance(cut[0]["content"], str)):
        cut = cut[1:]
    return cut


_DIGITS = {start + n: str(n) for start in (0x0966, 0x09e6, 0x0a66, 0x0ae6, 0x0b66, 0x0be6, 0x0c66, 0x0ce6, 0x0d66) for n in range(10)}


def plain(text: str) -> str:
    """Spoken words only: a heading / bullet / bold mark the model still wrote is taken out."""
    text = (text or "").translate(_DIGITS)  # "౬౫౦ గ్రాములు": prices and sizes are read in 0-9 everywhere
    text = re.sub(r"[*_`#]{1,3}(?=\S)|(?<=\S)[*_`]{1,3}", "", text or "")
    text = re.sub(r"(?<=[\u0900-\u0d7f]{3}[.?!])(?=[\u0900-\u0d7f]{3})", " ", text)  # "అవుతుంది.కవర్": two sentences grown together
    return re.sub(r"\n{3,}", "\n\n", re.sub(r"(?m)^\s*(?:[-•]\s+)", "", text)).strip()


_MONEY = re.compile(r"(?:₹|Rs\.?|రూ\.?)\s*(\d[\d,]*)|(\d[\d,]*)\s*(?:రూపాయ|rupees|रुपय)", re.IGNORECASE)


def money_in(text: str) -> list[int]:
    return [int(a.replace(",", "") or b.replace(",", "")) if (a or b).strip(",") else 0 for a, b in _MONEY.findall(text or "")]


_LIMIT = re.compile(r"(?:₹|Rs\.?|రూ\.?)?\s*\d[\d,]*\s*(?:రూపాయల\S*|rupees)?\s*(?:లోపు|లోపల|లోపే|బడ్జెట్|के अंदर|के अन्दर|तक|or less|budget)")


def unreal_money(reply: str, shelf: Optional[dict[str, Any]], bill: Optional[dict[str, Any]]) -> list[int]:
    """Rupees said that are no price of this shop. A seller's yes to ₹1,200 that the bill then could not hold (owner's phone,
    2026-12-24: 800 given in the talk, 600 on the bill) starts here: a price is real only when it is marked or `come_down`
    gave it -- also when the customer named it."""
    if not shelf:
        return []
    goods, fee = shelf["goods"], max(0, shelf["delivery_fee"])
    prices = [(g, p) for g in goods for p in {g["price"], now_price(g)}]
    exact = {p * n for _g, p in prices for n in range(1, 51)}
    exact |= {p * n + q * m for a, p in prices for b, q in prices if a is not b for n in range(1, 4) for m in range(1, 4)}
    usual = [g["usual"] for g in goods if g.get("usual")]
    exact |= {u * n for u in usual for n in range(1, 11)}
    exact |= {(g["usual"] - p) * n for g, p in prices if g.get("usual") for n in range(1, 11)}
    off = [g["price"] - now_price(g) for g in goods]
    exact |= {o * n for o in off for n in range(1, 11)} | {sum(off)}
    offer = shelf.get("offer")
    if offer:
        exact |= {n - offer["off"] for n in list(exact) if n >= offer["min_total"]} | {offer["off"], offer["min_total"]}
    if bill:
        exact |= {v for v in bill.values() if isinstance(v, int)}
        exact |= {v for line in bill["lines"] for v in line.values() if isinstance(v, int)}
    exact |= {n + fee for n in list(exact)} | {fee} | set(money_in(" ".join(shelf.get("known") or [])))
    return [n for n in money_in(_LIMIT.sub(" ", reply)) if n not in exact]


_SHUT_SHOP = re.compile(r"షెల్ఫ్\S*\s+(?:\S+\s+){0,3}(?:లేదు|చెప్ప)|షాప్\S*\s+(?:\S+\s+)?తెర(?:వ|ు|ి)|సరుకూ?\s+పెట్టలేదు|సేవ\s+పెట్టాలి")
_NOT_HERE = re.compile(r"(?:దగ్గర|షాప్|స్టాక్|ఇక్కడ)[^.?!]{0,60}(?:లేవు|లేదు)|(?:हमारे पास|दुकान में)[^.?!।]{0,60}नहीं")
# "How much will you give?" is the buyer's question (real model 2026-12-24); asking the budget ("ఎంత అనుకుంటున్నారు") stays fine.
_NAME_YOUR_PRICE = re.compile(r"ధర\s+ఎంత\s+(?:అవసర|కావాల)|మీరు\s+(?:చెప్పే|అడిగే|ఇచ్చే)\s+ధర\s+ఎంత|ఎంత\s+అనుకున్న\S*\s+చెబితే|ఎంత(?:కు|కి)?\s+(?:ఇవ్వాల|ఇవ్వగల|ఇస్తార|ఇద్దామ|పెట్టగల)|అనుకుంటున్న\s+ధర|"
                              r"(?:^|[.?!,;\n])(?![^.?!\n]*(?:బడ్జెట్|budget))[^.?!\n]*ఎంత[^.?!\n]{0,12}అనుకుంట", re.IGNORECASE)
_THEIR_SHOP = re.compile(r"మీ\s+(?:షాప్|షాపు|దుకాణ)\S*\s+(?:అడ్రస్|చిరునామా)|your shop'?s? address", re.IGNORECASE)
# Speaks of lowering, or refusing to lower, by itself: "I can bring it down", then "I cannot" (real model 2026-12-24).
_OWN_WORD_ON_LOWERING = re.compile(r"తగ్గి(?:ంచ|ంపు|స్తా)[^.?!]{0,40}(?:లేను|లేం|లేము|కుదరదు|గలను|గలం|చూస్తాను|స్తాను)|తగ్గిస్తాను|తగ్గించడం\s+(?:కష్టం|కుదరదు|నా\s+వల్ల\s+కాదు)|"
                                   r"कम\s+(?:नहीं\s+)?कर\s+(?:सकत|दूंगा|दूँगा)")
_LAST_PRICE = re.compile(r"(?:చివరి|ఆఖరి|లాస్ట్)\s+(?:ధర|రేటు)|last price|आख़?िरी\s+(?:दाम|कीमत)", re.IGNORECASE)
# Only an offer of a seat ("కూర్చోండి"), never the word for sitting: a chair shop may say "కూర్చోవడానికి" (owner 2026-12-24).
_TAKE_A_SEAT = re.compile(r"కూర్చ(?:ో|ొ)ండి|కూర్చోమ్మా|बैठिए|बैठिये|(?:have|take) a seat|(?:please|do) sit", re.IGNORECASE)
# A wish names the hour and is welcome; any other word about the hour, or "why did you come", is not (owner 2026-12-25).
_THE_WISH = re.compile(r"(?:శుభ|మంచి)(?:ప్రదమైన|మైన|కరమైన)?\s*(?:ఉదయ|మధ్యాహ్న|సాయంత్ర|సాయంకాల)\S*|(?:ఉదయ|మధ్యాహ్న|సాయంత్ర|సాయంకాల)\S*\s+(?:నమస్|శుభ|వందన)|శుభోదయం|సుప్రభాతం|"
                       r"గుడ్\s*(?:మార్నింగ్|ఆఫ్టర్‌?నూన్|ఈవెనింగ్|ఈవినింగ్)|गुड\s*(?:मॉर्निंग|आफ्टरनून|इवनिंग)|"
                       r"शुभ\s*(?:प्रभात|दोपहर|संध्या|सायं)|good\s+(?:morning|afternoon|evening)", re.IGNORECASE)
_THE_HOUR = re.compile(r"పొద్దు|ఉదయ|మధ్యాహ్న|సాయంత్ర|సాయంకాల|రాత్రి|ఎండ|ఆలస్య|ఈ\s+(?:టైమ్|టైం|సమయ|వేళ|గంట)|ఇంత\s+(?:త్వర|తొందర|లేట)|"
                       r"(?:ఎందుకు|ఏంటి|ఏమిటి|ఏం\s+పని\S*)[^.?!\n]{0,20}వచ్చ|వచ్చ\S*\s+(?:ఏంటి|ఏమిటి|ఎందుకు)|వచ్చారు?\s*\?|వచ్చారేంటి|"
                       r"सुबह|दोपहर|शाम|रात|धूप|इतनी\s+(?:जल्दी|देर)|इस\s+(?:समय|वक्त|वक़्त)|(?:क्यों|कैसे)\s+आ|"
                       r"\b(?:morning|afternoon|evening|night|heat|early|late|at this (?:hour|time))\b|\bwhy\b[^.?!\n]{0,20}\b(?:come|came|here)\b|"
                       r"\bwhat brings you\b", re.IGNORECASE)
# "This is not our shop, I do not sell insurance" (owner's phone, 2026-12-24).
_NOT_OUR_TRADE = re.compile(r"మా\s+షాప్\S*\s+కాదు|అమ్మ(?:ను|ము|డం\s+లేదు|ట్లేదు)(?![\u0c00-\u0c7f])|नहीं\s+बेचत")
# "I am writing her name on the bill": then the bill itself must change, not only the words.
_BOOKED = re.compile(r"బుక్\s*(?:చేశా|చేసేశా|అయింది|అయ్యింది|అయిపోయింది)|\b(?:is|are|have) (?:now )?booked\b|बुक (?:कर दिया|हो गय)", re.IGNORECASE)
_WRITES_BILL = re.compile(r"బిల్లు\w*.{0,60}(?:నమోదు|రాస్త|రాశ|రాసు|చేర్చ|చేరుస్త|మారుస్త|మార్చాను|సరిచేస్త|సరిచేశ)|"
                          r"\b(?:adding|added|writing|wrote|updated?|updating|noting|noted)\b.{0,60}\bbill\b|बिल.{0,60}(?:लिख|जोड़|बदल)", re.IGNORECASE | re.S)
_CLOTH = re.compile(r"చీర|\bsarees?\b|\bsaris?\b|साड़ी|साड़ी", re.IGNORECASE)  # where one photo turns into a 360 view
_PRINT_SAID = re.compile(r"ప్రింట|ప్రింటర్|प्रिंट|\bprint", re.IGNORECASE)
_PACKING_SAID = re.compile(r"ప్యాక|పార్సిల్|పార్శిల్|అతిక|లేబుల్|స్టిక|పంపేవా|पैक|पार्सल|लेबल|\b(?:pack|parcel|label|sticker)", re.IGNORECASE)
# "I book it for eight o'clock": where people are seen one after the other nobody can promise an hour (owner 2026-12-25).
_FIXED_HOUR = re.compile(r"(?:\d{1,2}(?::\d\d)?|ఒంటి|రెండు|మూడు|నాలుగు|ఐదు|ఆరు|ఏడు|ఎనిమిది|తొమ్మిది|పది|పదకొండు|పన్నెండు)\s*గంట(?:లకు|లకి|కు|కి)[^.?!\n]{0,40}(?:బుక్|పెడతా|పెట్టా|ఫిక్స్|కన్ఫర్మ్|ఖరారు|చూస్తారు)|"
                         r"\b(?:book|booked|fixed|confirmed?)\b[^.?!\n]{0,30}\bat\s+\d|\d\s*बजे[^.?!।\n]{0,30}(?:बुक|पक्का|देखेंगे)", re.IGNORECASE)
_ABOUT = re.compile(r"సుమారు|అంచనా|దాదాపు|लगभग|क़रीब|करीब|\b(?:about|around|estimated?)\b", re.IGNORECASE)
_ASKS_WHO = re.compile(r"(?:గారి|పేషెంట్|అమ్మ|నాన్న|वाले का|patient'?s?)\s*(?:పేరు|name)|ఫోన్\s*(?:నంబర్|నెంబర్|నంబరు)|మీ పేరు|phone number|your name|(?:फोन|फ़ोन)\s*नंबर|आपका नाम", re.IGNORECASE)
_ASKS_PIN = re.compile(r"(?:పిన్|PIN)\s*(?:కోడ్|code)|पिन\s*कोड", re.IGNORECASE)


_IN_ENGLISH = "your last answer was in English and they cannot read it. Say it again in "


def wrong_words(reply: str, shelf: Optional[dict[str, Any]], bill: Optional[dict[str, Any]], language: str,
                looked: bool = True, waiting: bool = False) -> str:
    """Why this answer may not go out ("" = it may)."""
    if language in ("te", "hi") and len(re.findall(r"[A-Za-z]", reply)) > 6 and not re.search(r"[\u0900-\u0d7f]", reply):
        return _IN_ENGLISH + {"te": "Telugu, in Telugu letters", "hi": "Hindi, in Devanagari letters"}[language] + ", with no English sentence at all."
    if _SHUT_SHOP.search(reply):
        return ("never speak about a shelf, opening a shop or putting goods in it: say \"మా దగ్గర\", you stand in the shop. If none is open, call `open_shop` "
                "now and answer as its keeper.")
    if waiting and not shelf:
        # Real model 2026-12-24: "the fee is not on the shelf yet", three turns long.
        return ("no shop is open and the customer is waiting. If anything they said tells what kind of thing or service they want, call "
                "`open_shop` now and serve them from it. Only if you truly cannot tell, ask that, with no word about shelves or shops.")
    if _TAKE_A_SEAT.search(reply):
        return ("the customer is on their phone, wherever they are: never ask them to sit or offer water or tea. Be glad they "
                "came instead and go on with what they need.")
    if shelf and _NAME_YOUR_PRICE.search(reply):
        return ("never ask the customer to name a price. Give a reason why the thing is worth it; if they pushed again, call `come_down` "
                "and say its price (call `come_down` now when they asked for less). If you do not know which thing they mean, take the one you spoke of last.")
    if _THEIR_SHOP.search(reply):
        return "you are the shop: ask for the customer's own address, where the thing should go."
    if shelf and not looked and _NOT_HERE.search(reply):
        return ("you said something is not here without looking inside. If this kind of shop would normally keep it (another colour, "
                "design, size of thing, a service that goes with it), call `open_shop` with `add` true for it now and show it. Only "
                "if such a shop never keeps it, say so again.")
    if shelf and not bill and _ASKS_PIN.search(reply):
        return ("do not ask for the address or PIN code yet: when they have agreed to buy, call `checkout` now without it (the bill "
                "has the boxes for it), then ask. If they have not agreed, do not ask at all.")
    if shelf and not bill and _ASKS_WHO.search(reply):
        # Real model 2026-12-25: a clinic asked for name and phone four turns long and never made the bill.
        return ("do not ask for a name or phone number yet: when they have agreed to buy or book, call `checkout` now (the app knows the customer's name and "
                "phone, the bill has boxes for the rest), then ask for what it says is missing. If they have not agreed, do not ask at all.")
    bad = unreal_money(reply, shelf, bill)
    if bad:
        return (f"do not say ₹{bad[0]}: it is not a price of this shop now. If you want to give a lower price, call `come_down` "
                "first and say what it gives. If you are refusing the customer's price, say yours without repeating theirs.")
    return ""


def short_name(name: str) -> str:
    """How a seller calls it: "రెడ్మి నోట్ 13 5G", without the ", 8GB ర్యామ్" of the label."""
    head = re.split(r"\s*[,(]|\s+-\s+", name or "", maxsplit=1)[0].strip()
    return head if len(head) > 3 else (name or "").strip()


def spoken_of(reply: str, shelf: Optional[dict[str, Any]]) -> list[dict[str, Any]]:
    """The goods an answer speaks of: by the name on the label, by the short name when only one has it, or by a price only one has."""
    goods = (shelf or {}).get("goods") or []
    said, heads = set(money_in(_LIMIT.sub(" ", reply))), [short_name(g["name"]) for g in goods]
    prices = [now_price(g) for g in goods]
    return [g for g, head, price in zip(goods, heads, prices)
            if g["name"] in reply or (heads.count(head) == 1 and head in reply) or (price in said and prices.count(price) == 1)]


_BUDGET = re.compile(r"లోపు|లోపల|లోపే|బడ్జెట్|అనుకుంట|budget|\b(?:under|within|below)\b|के अंदर|के अन्दर|तक|बजट|\b(?:lopu|lopala)\b", re.IGNORECASE)
_BIG = r"(?P<k>వేల|వేయి|हज़ार|हजार|\bvel|thousand|k\b)|(?P<h>వంద|सौ|\bvanda|hundred)"
_SUM = re.compile(rf"(?P<n>\d[\d,]*)\s*(?:{_BIG})?", re.IGNORECASE)
_INSIDE_BUDGET = re.compile(r"బడ్జెట్\S*(?:లో|లోనే|లోనూ)(?![\u0c00-\u0c7f])|బడ్జెట్\S*\s+(?:\S+\s+)?సరిపో|లోపే|లోపలే|\bwithin (?:your|the) budget|\bin your budget|बजट में", re.IGNORECASE)
_OVER_BUDGET = re.compile(r"ఎక్కువ|దాట|మించ|పైన|కంటే|\b(?:over|above|more than)\b|ज़्यादा|ज्यादा|ऊपर", re.IGNORECASE)
_CHEAPER = re.compile(r"తక్కువ\s+(?:ధర|రేటు|ఖర్చు)|(?:ధర|రేటు)\S*\s+(?:ఇంకా\s+|కొంచెం\s+|కాస్త\s+)?తక్కువ|చవక|చౌక|सस्त|कम\s+(?:दाम|कीमत)|\bcheaper\b", re.IGNORECASE)
_WORD_BUDGET = {"వెయ్యి": 1000, "एक हजार": 1000, "एक हज़ार": 1000}


def budget_in(words: str) -> int:
    """The most they want to spend, when they said it in figures ("5 వేలు అనుకుంటున్నాం", "20 వేల లోపు"); 0 = not said."""
    if not _BUDGET.search(words or ""):
        return 0
    for word, amount in _WORD_BUDGET.items():
        if re.search(word + r"\s*(?:రూపాయల\S*\s*)?(?:లోపు|లోపల|के|तक)", words):
            return amount
    sums = [int(m["n"].replace(",", "")) * (1000 if m["k"] else 100 if m["h"] else 1) for m in _SUM.finditer(words) if m["n"].strip(",")]
    return max([n for n in sums if n >= 50], default=0)


def false_about_price(reply: str, shelf: Optional[dict[str, Any]], shown: list[dict[str, Any]], buyer: list[str], last: str) -> str:
    """₹5,200 "inside your budget" of 5,000; a ₹620 shirt as the cheaper one beside ₹480 (both real model 2026-12-28)."""
    if not shelf:
        return ""
    prices = {now_price(g) for g in shelf["goods"]}
    parts = re.split(r"(?<=[.?!।\n])\s*", reply)
    budget = next((b for b in (budget_in(w) for w in reversed(buyer)) if b), 0)
    if budget and any(_INSIDE_BUDGET.search(p) and "?" not in p and not _OVER_BUDGET.search(p) for p in parts):
        ids = {g["id"] for g in shown}
        meant = [now_price(g) for g in spoken_of(reply, shelf) or [g for g in shelf["goods"] if g["id"] in ids]]
        if meant and min(meant) > budget:
            return (f"you say it is inside their budget, but it costs ₹{min(meant)} and they said about ₹{budget}. Say plainly that it is a little over and why it may still "
                    "be worth it, or lay a thing that costs less before them.")
    looked_at = [n for n in money_in(last) if n in prices][-1:]
    for part in parts:
        named = [n for n in money_in(part) if n in prices and n not in looked_at]
        if looked_at and named and _CHEAPER.search(part) and min(named) > looked_at[0] and not any(g.get("usual") in money_in(part) for g in shelf["goods"] if g.get("usual")):
            return (f"₹{min(named)} is not cheaper: they look at a thing of ₹{looked_at[0]}. Say why that one is worth its price, or show one that really costs less "
                    "(call `open_shop` with `add` true if there is none).")
    return ""


_NO_LOWER = re.compile(r"(?:ఇక\s+|ఇంకా?\s+)?(?:ఇంతకంటే|ఇంతకన్నా|దీనికంటే|ఇంకా)\s+(?:ఎక్కువ\s+|ఇక\s+)?తగ్గించ(?:లేను|లేం|లేము|డం\s+(?:కుదరదు|కష్టం))\s*(?:అండి)?\s*[,.]?\s*(?:కానీ|అయితే)?\s*")


def true_bargain(reply: str, shelf: Optional[dict[str, Any]], lowered: set[str], language: str) -> str:
    """The last net of a bargain. After a real step down no "I cannot lower it" and no "last price" stand beside it while more is left, and a
    push for less is never left without a price (real model 2026-12-28)."""
    g = next((g for g in (shelf or {}).get("goods") or [] if g["id"] in lowered), None)
    if g is None or not reply:
        return reply
    price = now_price(g)
    if price > g["lowest"]:
        reply = _NO_LOWER.sub("", reply).strip() or reply
        reply = re.sub(rf"₹\s*{price}\s*(?:నా|మా|ఇదే)?\s*(?:చివరి|ఆఖరి|లాస్ట్)\s+(?:ధర|రేటు)", f"₹{price} కి ఇస్తాను", reply)
        reply = re.sub(rf"(?:ఇది|ఇదే)\s+(?:నా|మా)?\s*(?:చివరి|ఆఖరి|లాస్ట్)\s+(?:ధర|రేటు)\s*[,:.]?\s*₹\s*{price}(?:\s*కి)?", f"₹{price} కి ఇస్తాను", reply)
    if not money_in(reply):
        reply = {"te": f"మీ కోసం ₹{price} కి ఇస్తాను. ", "hi": f"आपके लिए ₹{price} में दे देंगे। "}.get(language, f"For you I give it at ₹{price}. ") + reply
    return reply


_WISHES = {"morning": "శుభోదయం", "afternoon": "శుభ మధ్యాహ్నం", "evening": "శుభ సాయంత్రం", "night": "శుభ సాయంత్రం"}


def right_wish(reply: str, now: Optional[datetime] = None) -> str:
    """"శుభ మధ్యాహ్నం" at half past eleven in the morning (real model 2026-12-28): the clock is ours."""
    return re.sub(r"శుభోదయం|శుభ\s+(?:మధ్యాహ్నం|సాయంత్రం)", _WISHES[part_of_day(now)], reply, count=1)


def fixed_hour(reply: str, shelf: Optional[dict[str, Any]], bill: Optional[dict[str, Any]], told: bool) -> str:
    """Told once: a room or a seat may really have its hour."""
    if told or not shelf or shelf.get("delivery_fee", 0) > 0 or not any(_FIXED_HOUR.search(p) and not _ABOUT.search(p) for p in re.split(r"(?<=[.?!।\n])\s*", reply)):
        return ""
    return ("you promise a fixed hour. Where people are seen one after the other (a doctor, a lab, a scan, a salon) nobody can promise it: "
            + ("say the number and the time of the bill as an estimate, that moves with those before them." if bill and bill.get("turn") else
               "if they want to come, call `checkout` now with `turn` and tell them their number and the estimated time.")
            + " Only a thing with its own hour (a seat, a room, a home visit) may keep it: then say it again.")


def papers_words(papers: list[dict[str, Any]]) -> str:
    return "\nPAPERS kept in this customer's own ASKODOX (newest first):\n" + "\n".join(kept_papers.line(p) for p in papers[:12]) if papers else ""


def _hours_in(text: str) -> bool:
    return bool(_THE_HOUR.search(_THE_WISH.sub(" ", text or "")))


_A_WISH = re.compile(r"నమస్|వందన|హలో|హాయ్|नमस्|नमस्कार|प्रणाम|हेलो|\b(?:hello|hi|namaste|welcome)\b", re.IGNORECASE)


def cold_welcome(reply: str) -> str:
    """The first words speak of the hour or ask why they came ("ఈ పొద్దున్నే ఏం కావాలి", owner's phone 2026-12-25)."""
    return ("your welcome speaks of the hour or asks why they came now, and that feels like \"why did you come at this time?\". Wish them for the "
            "time of day, say you are happy to have them and that you will gladly help; not one word more about the time, early, late or the heat."
            if _hours_in(reply) else "")


def without_a_wish(reply: str, language: str) -> bool:
    return language in ("te", "hi", "en") and not _THE_WISH.search(reply) and not _A_WISH.search(reply)


def only_warm(reply: str, language: str) -> str:
    """The last net: the cold sentence is left out of the welcome."""
    kept = " ".join(p for p in re.split(r"(?<=[.?!।\n])\s+", reply) if not _hours_in(p)).strip()
    return kept or {"te": "నమస్తే అండి! మీరు వచ్చినందుకు చాలా సంతోషం.", "hi": "नमस्ते जी! आप आए, बहुत अच्छा लगा।"}.get(
        language, "Hello! I am so glad you came.")


def sent_away(reply: str) -> str:
    """Told once in an answer: a real no (liquor ...) may then stand."""
    return ("you may serve every lawful trade. Insurance, a credit card or a loan: use the tool open_desk now. Any other lawful thing or service: "
            "use the tool open_shop now. Only for what the rules forbid (liquor, tobacco, weapons, prescription medicines ...) say no again."
            if _NOT_OUR_TRADE.search(reply) else "")


def lowering_without_asking(reply: str, shelf: Optional[dict[str, Any]], lowered: set[str]) -> str:
    """A lower price, yes or no, is `come_down`'s to say while any is left."""
    if shelf and _LAST_PRICE.search(reply) and not any(now_price(g) <= g["lowest"] for g in shelf["goods"]):
        return ("it is not your last price yet, so do not call it that. " + ("Say the price `come_down` gave as a price for them, with a new reason." if lowered else
                "If they pushed again, call `come_down` now; then say its price with a new reason."))
    if lowered or not shelf or all(now_price(g) <= g["lowest"] for g in shelf["goods"]) or not _OWN_WORD_ON_LOWERING.search(reply):
        return ""
    return ("you spoke of lowering the price, or of not lowering it, by yourself. If they pushed again, call `come_down` now for the thing you are "
            "speaking of and say its price with a new reason. If this was their first doubt, do not speak of lowering at all: only say why it is worth it.")


def _questions(text: str) -> list[set[str]]:
    return [{w for w in re.findall(r"[\w\u0900-\u0d7f]+", q)} for q in re.findall(r"[^.?!।\n]+(?=\?)", text or "")]


def asked_before(reply: str, log: list[dict[str, Any]]) -> str:
    """The same question in nearly the same words as in one of the last answers ("which stove?" five times, real model 2026-12-24)."""
    old = [q for row in [r for r in log if r.get("who") == "seller"][-4:] for q in _questions(row.get("text", ""))]
    for new in _questions(reply):
        if len(new) >= 2 and any(len(new & q) >= 0.6 * min(len(new), len(q)) for q in old if len(q) >= 2):
            return ("you already asked this question and they went on without answering it. Leave it out, and say something useful for them with "
                    "what you know; end without a question if you have no new one.")
    return ""


def only_real(reply: str, shelf: Optional[dict[str, Any]], bill: Optional[dict[str, Any]], language: str) -> str:
    """The last net: a sentence that still holds an unreal price is taken out, never promised."""
    if not unreal_money(reply, shelf, bill):
        return reply
    parts = re.split(r"(?<=[.?!।\n])\s+", reply)
    kept = " ".join(p for p in parts if not unreal_money(p, shelf, bill)).strip()
    return kept or ("ఆ ధర నాకు కుదరదండి. ఇప్పుడు చెప్పిన ధరకే ఇవ్వగలను." if language == "te"
                    else "I cannot do that price. I can give it at the price I said.")


def without_thoughts(text: str, language: str) -> str:
    """An English line beside Telugu / Hindi ones is the model thinking aloud (real model 2026-12-24): taken out."""
    if language not in ("te", "hi") or not re.search(r"[\u0900-\u0d7f]", text):
        return text
    # A thought may quote the buyer, so a line counts as English when most of its letters are.
    text = re.sub(r"^(?:Nice|Sure|Okay|Great|Good|Wow|Well|Yes|Alright|Of course)\b[,.! ]+(?=[\u0900-\u0d7f])", "", text)
    if language == "te":  # one English word in a Telugu sentence ("usually ₹14999", "మీ yes ఇచ్చిన తర్వాత", real model 2026-12-28), and "షాప్కు" for "షాప్‌కు"
        text = re.sub(r"\busually\b", "మామూలుగా", re.sub(r"(?<!\")\byes\b(?=\s+[\u0c00-\u0c7f])", "అవును", text), flags=re.IGNORECASE)
        text = re.sub(r"ప్(?=క[ుి](?![\u0c00-\u0c7f]))", "ప్\u200c", text)
    lines = [t for t in text.split("\n")
             if len(re.findall(r"[A-Za-z]", t)) <= max(20, 2 * len(re.findall(r"[\u0900-\u0d7f]", t)))]
    # An English sentence between Telugu ones ("Sorry, the shop is already open.", "Written.", real model 2026-12-25). "Dr." and "OK." may stand.
    kept = [" ".join(p for p in re.split(r"(?<=[.?!])\s+", t) if re.search(r"[\u0900-\u0d7f]", p) or not re.search(r"\b(?!ASKODOX|WhatsApp)[A-Za-z]{4,}", p)) for t in lines]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(kept)).strip() or re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


# What the first word is about, so that two visits do not start alike. Ideas, never sentences: the seller finds the words.
_BEGIN_FROM = ("being glad they came", "asking kindly how they are", "a wish that their day goes well", "being ready to help with anything at all",
               "nothing more: only a short cheerful hello")


def part_of_day(now: Optional[datetime] = None) -> str:
    hour = ((now or _now()) + timedelta(hours=5, minutes=30)).hour
    return "night" if hour < 4 else "morning" if hour < 12 else "afternoon" if hour < 16 else "evening"


def walked_in(now: Optional[datetime] = None) -> str:
    """What the seller is told when the page opens: nobody has spoken yet."""
    return (f"(The customer has just opened your shop on their phone and has not said anything yet. It is {part_of_day(now)} "
            f"in India. Wish them (శుభ సాయంత్రం and the like, or in their own language; with a namaste leave the hour out) and welcome them warmly; add {random.choice(_BEGIN_FROM)}.)")


def came_to(shelf: dict[str, Any], now: Optional[datetime] = None) -> str:
    """The page opens inside one place that joined ASKODOX (join_talk.shelf_from)."""
    return (f"(The customer has just opened YOUR place, {shelf['name']}, on their phone and has not said anything yet. You stand there: this shop is open, no other. It is "
            f"{part_of_day(now)} in India. Wish them for the time of day, welcome them to it by its name, and ask kindly how you can help.)")


def turn(state: dict[str, Any], words: str, *, ask: Callable[..., dict[str, Any]], language: str = "te",
         shopping: Optional[Callable[[str, int], list[dict[str, Any]]]] = None, place: Optional[dict[str, Any]] = None,
         stars: int = 0, enter: bool = False, again: bool = False, desk_for: Optional[Callable[[str], dict[str, Any]]] = None,
         send_lead: Optional[Callable[[dict[str, Any], dict[str, Any]], str]] = None, card: str = "", yes: bool = False,
         tick: bool = False, buyer: Optional[dict[str, Any]] = None, details: Optional[dict[str, Any]] = None,
         me: Optional[dict[str, Any]] = None, own: Optional[Callable[[str], list[dict[str, Any]]]] = None, papers: Optional[list[dict[str, Any]]] = None) -> dict[str, Any]:
    """One thing the buyer said -> {"reply", "goods", "checkout", "state"}. ``ask(system=, tools=, messages=)`` = one model
    call (the raw Messages API answer). Raises when the model gave nothing. ``card`` = the lead card the app shows now, ``yes`` = its
    Yes button (any language): a lead goes only for the very card the person saw. ``tick`` = nobody spoke: the seller tells the news of an
    order, or nothing at all ("quiet": the state is as it was)."""
    started, now = time.monotonic(), _now()
    shelf, bill = state.get("shelf"), state.get("checkout")
    words = (came_to(shelf) if shelf else walked_in()) if enter else str(words or "").strip()[:1500]
    messages = list(state.get("messages") or [])
    usage = dict(state.get("usage") or {})
    log = list(state.get("log") or [])
    shown: list[dict[str, Any]] = []
    new_bill: Optional[dict[str, Any]] = None
    reply, checked, note = "", 0, ""
    see: Optional[dict[str, Any]] = None
    seen_before = set(state.get("seen") or [])
    others = list(state.get("others") or [])  # the shops they walked out of
    desk, lead = state.get("desk"), state.get("lead")  # an advisor's desk instead of a shelf (advisor_desk.py)
    new_lead: Optional[dict[str, Any]] = None
    orders = list(state.get("orders") or [])  # what they said yes to, and how far it is (shopkeeper_order.py)
    looked = bool(shelf and shelf.get("registered"))  # it has looked inside for more, or was told once to
    # Asked for something before, answered, and still no shop: told once in this answer to open it.
    waiting = not shelf and not desk and any(row.get("who") == "buyer" and row.get("text") for row in log)
    # Nobody has named a need or an hour yet: these are words of welcome.
    welcome = not shelf and not desk and not _hours_in(" ".join([*(r.get("text", "") for r in log if r.get("who") == "buyer"), "" if enter else words]))
    long_wait = sum(1 for row in log if row.get("who") == "buyer" and row.get("text")) > 1
    told_away, silent = False, 0
    papers, paper, hour_told = list(papers or []), None, False  # what they kept before; the one they get now
    lowered: set[str] = set()  # one step for a thing in one answer
    laid: set[str] = set()  # the real things the opening of a shop laid by itself

    def add_usage(data: dict[str, Any]) -> None:
        for key, count in (data.get("usage") or {}).items():
            if isinstance(count, int):
                usage[key] = usage.get(key, 0) + count
        usage["calls"] = usage.get("calls", 0) + 1

    def system(buyer_words: str) -> str:
        return SYSTEM % {"language": _LANG.get(language, "the language they write in, in its own script."),
                         "shelf": (advisor_desk.desk_words(desk, buyer_words, lead) if desk else shelf_words(shelf)) + other_shops_words(others)
                         + shopkeeper_order.words(orders, now) + papers_words(papers)}

    def tell(order: dict[str, Any], about: str, first: bool = False) -> str:
        """The seller's own words about an order. The order itself never waits for the model: no good answer = a plain line."""
        why = ""
        for _try in range(2):
            try:
                data = ask(system=system(words) + (f"\n\nBEFORE YOU ANSWER THIS TIME: {why}" if why else ""), tools=TOOLS,
                           messages=_recent_messages(messages) + [{"role": "user", "content": about}], quiet=True)
            except Exception:
                break
            add_usage(data)
            text = without_thoughts(plain("\n".join(str(b.get("text") or "") for b in (data.get("content") or [])
                                                    if isinstance(b, dict) and b.get("type") == "text")), language)
            why = "speak to the customer now, in their language." if not text else (
                f"do not say ₹{money_in(text)[0]} now." if money_in(text) else wrong_words(text, shelf, bill, language)
                or shopkeeper_order.made_up_way(text, orders, now, shelf_words(shelf)))
            if not why:
                return text
            usage["checked"] = usage.get("checked", 0) + 1
        return shopkeeper_order.plain_line(order, now, language, first)

    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    te = language == "te"
    if tick:
        news = shopkeeper_order.due(orders, now)
        if news is None:
            return {"reply": "", "goods": [], "checkout": None, "see": None, "lead": None, "shop": desk["name"] if desk else (shelf or {}).get("name", ""),
                    "orders": shopkeeper_order.public(orders, now, language), "quiet": True, "state": state}
        about = shopkeeper_order.step_note(news, now)
        reply = tell(news, about)
        orders = [shopkeeper_order.told(o, now) if o["id"] == news["id"] else o for o in orders]
        messages += [{"role": "user", "content": about}, {"role": "assistant", "content": reply}]
        log += [{"who": "seller", "text": reply, "news": news["id"], "ms": int((time.monotonic() - started) * 1000)}]
        return {"reply": reply, "goods": [], "checkout": None, "see": None, "lead": None, "shop": desk["name"] if desk else (shelf or {}).get("name", ""),
                "orders": shopkeeper_order.public(orders, now, language),
                "state": {**state, "orders": orders, "messages": messages, "usage": usage, "log": log}}
    if place and bill and bill.get("state") == "open":
        # From the bill's own boxes: exactly what the person wrote or marked.
        bill = {**bill, "address": _text(place.get("address"), 200), "pin": pin_of(place.get("pin"))}
    if bill and bill.get("state") == "open" and (buyer or details):
        said_buyer, boxes = buyer or {}, {str(k): _text(v, 120) for k, v in (details or {}).items()}
        bill = {**bill, "buyer": {"name": _text(said_buyer.get("name"), 60) or bill["buyer"]["name"], "phone": phone_of(said_buyer.get("phone")) or bill["buyer"]["phone"]}
                if bill.get("buyer") else None,
                "details": [{**d, "value": boxes.get(d["label"]) or d["value"]} for d in bill.get("details") or []]}
    if stars_of(stars) and (orders or (bill and bill.get("state") == "done")):
        kept_stars = {"stars": stars_of(stars), "words": ""}
        if orders:
            orders = [*orders[:-1], {**orders[-1], "rating": kept_stars}]
        if bill and bill.get("state") == "done":
            bill = {**bill, "rating": kept_stars}
            new_bill = None if orders else bill  # an order shows its stars on its own bill
        reply = (("థాంక్యూ అండీ, మళ్ళీ రండి! ఏం నచ్చిందో ఒక మాట చెప్తే రివ్యూగా పెడతాను." if te
                  else "Thank you, come again! Tell me in a word what you liked and I will keep it as your review.") if stars_of(stars) > 3
                 else ("అయ్యో, ఏం బాగోలేదో చెప్పండి. సరిచేసుకుంటాం." if te else "Oh, please tell me what was not good. We will put it right."))
        messages += [{"role": "user", "content": words}, {"role": "assistant", "content": reply}]
    elif bill and bill.get("state") == "open" and said in _YES and bill.get("needs_place") and not (
            bill.get("address") and bill.get("pin")):
        new_bill = bill
        reply = NEEDS_PLACE["te" if te else "en"]
        messages += [{"role": "user", "content": words}, {"role": "assistant", "content": reply}]
    elif bill and bill.get("state") == "open" and said in _YES and missing_in(bill):
        new_bill = bill
        reply = needs_words(missing_in(bill), te)
        messages += [{"role": "user", "content": words}, {"role": "assistant", "content": reply}]
    elif bill and bill.get("state") == "open" and said in _YES:
        # Fixed by code: the order is taken whatever the model does; no real order, no money. Then the seller looks after it.
        order = shopkeeper_order.new(bill, int((orders or [{"id": "o0"}])[-1]["id"][1:]) + 1, now)
        orders = [*orders, order][-shopkeeper_order.KEEP:]
        bill = new_bill = {**bill, "state": "done", "order": order["id"]}
        about = f"{words}\n{shopkeeper_order.placed_note(order, (bill.get('paper_called') or 'bill') if bill.get('keep_paper') else '')}"
        reply = tell(order, about, first=True)
        messages += [{"role": "user", "content": about}, {"role": "assistant", "content": reply}]
    elif desk and lead and lead.get("state") == "open" and card and card == lead.get("id") and (yes or said in _YES):
        # The customer's own yes on the card in front of them, and nothing else, sends it.
        sent = bool(send_lead and send_lead(desk, lead))
        lead = new_lead = {**lead, "state": "sent" if sent else "practice"}
        reply = ((f"మీ వివరాలు, ఫోన్ నంబర్ {lead['to']} గారికి ఇచ్చాను. వాళ్ళే ఫోన్ చేస్తారు. ఈలోగా ఏదైనా సందేహం ఉంటే అడగండి." if te
                  else f"I gave your details and number to {lead['to']}, who will call you. Until then ask me anything.") if sent
                 else ("డెమో పూర్తయింది. మీ వివరాలు ఎవరికీ పంపలేదు. ఇంకేమైనా అడగండి." if te
                       else "The demo is done. Your details were not sent to anybody. Ask me anything else."))
        messages += [{"role": "user", "content": words}, {"role": "assistant", "content": reply}]
    else:
        if lead and lead.get("state") == "open":
            lead = None  # they went on talking: a later "yes" to something else must not send this card
        their_words = " ".join([*(row.get("text", "") for row in log if row.get("who") == "buyer"), words])
        messages = _recent_messages(messages) + [{"role": "user", "content": words}]
        spoken: list[str] = []
        beside: list[str] = []
        force = ""
        for _round in range(MAX_ROUNDS):
            data = ask(system=system(their_words) + note, tools=TOOLS, messages=messages, **({"force": force} if force else {}))
            force = ""
            add_usage(data)
            blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
            if not blocks:
                # It wrote its words beside the tool call and thinks they were heard (real model 2026-12-24).
                if silent < 2:  # its own count: after two refusals and a forced tool it may still need one nudge
                    silent += 1
                    note = ("\n\nBEFORE YOU ANSWER THIS TIME: the words you wrote beside the tool were NOT heard. Say to the customer "
                            "now, in their language, what you want them to hear.")
                    continue
                spoken = [t for t in beside if not wrong_words(t, shelf, bill, language)]
                if spoken:
                    messages.append({"role": "assistant", "content": [{"type": "text", "text": "\n".join(spoken)}]})
                break
            messages.append({"role": "assistant", "content": blocks})
            words_now = [t for t in (without_thoughts(plain(str(b.get("text") or "")), language) for b in blocks if b.get("type") == "text") if t]
            calls = [b for b in blocks if b.get("type") == "tool_use"]
            if not calls:
                # Beside a tool call it thinks aloud (real model 2026-12-24): only words without a tool are shown.
                why = "speak to the customer now, in their language: your last answer held no words for them." if not words_now \
                    else ((sent_away(" ".join(words_now)) if not shelf and not desk and not told_away else "")
                          or (cold_welcome(" ".join(words_now)) if (welcome and not shelf and not desk) or enter else "")
                          or ("begin with a wish for the time of day (good morning, afternoon, evening) or a namaste, then the welcome."
                              if enter and without_a_wish(" ".join(words_now), language) else "")
                          or ("nothing is booked before their yes on the bill: do not say it is booked. Ask them in a few words to look at the bill and say yes."
                              if bill and bill.get("state") == "open" and not orders and _BOOKED.search(" ".join(words_now)) else "")
                          or ("you say you write on the bill, but the bill did not change: call `checkout` now with everything they told you (all its lines and details), "
                              "then answer." if bill and bill.get("state") == "open" and not new_bill and _WRITES_BILL.search(" ".join(words_now)) else "")
                          or wrong_words(" ".join(words_now), shelf, bill, language, looked, waiting)
                          or (advisor_desk.wrong_words(" ".join(words_now), desk, their_words, lead) if desk else "")
                          or (shopkeeper_order.made_up_way(" ".join(words_now), orders, now, shelf_words(shelf)) if not desk else "")
                          or fixed_hour(" ".join(words_now), shelf, bill, hour_told)
                          or false_about_price(" ".join(words_now), shelf, shown, [*(r.get("text", "") for r in log if r.get("who") == "buyer"), words],
                                               next((r.get("text", "") for r in reversed(log) if r.get("who") == "seller"), ""))
                          or lowering_without_asking(" ".join(words_now), shelf, lowered) or asked_before(" ".join(words_now), log))
                if why and checked < (3 if why.startswith(_IN_ENGLISH) else 2):  # an English answer is never let through while a try is left
                    told_away = told_away or "every lawful trade" in why
                    hour_told = hour_told or "a fixed hour" in why
                    looked, waiting = looked or "looking inside" in why, waiting and long_wait
                    checked, usage["checked"] = checked + 1, usage.get("checked", 0) + 1
                    # Asked afresh with a rule in the system text: a note put into the talk was read out to the buyer.
                    messages.pop()
                    note = f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
                    if checked == 2:  # told once in words already: now the tool itself is asked for
                        force = next((n for n in ("come_down", "open_shop", "pass_lead", "checkout") if f"call `{n}` now" in why or f"`{n}` now" in why), "")
                    continue
                spoken = [t for t in (only_real(t, shelf, bill, language) for t in words_now) if t]
                if desk:
                    spoken = [t for t in (advisor_desk.only_known(t, desk, their_words, language, lead) for t in spoken) if t]
                if (welcome and not shelf and not desk) or enter:
                    spoken = [only_warm(t, language) if cold_welcome(t) else t for t in spoken]
                if enter and spoken and without_a_wish(" ".join(spoken), language):
                    spoken = [{"te": "నమస్తే అండి! ", "hi": "नमस्ते जी! "}.get(language, "Hello! ") + spoken[0], *spoken[1:]]
                if spoken != words_now:
                    messages[-1] = {"role": "assistant", "content": [{"type": "text", "text": "\n".join(spoken)}]}
                break
            answers, beside = [], words_now or beside
            for call in calls:
                given = call.get("input") if isinstance(call.get("input"), dict) else {}
                failed = False
                try:
                    if call.get("name") == "open_shop":
                        had = len(shelf["goods"]) if shelf and given.get("add") else 0
                        if shelf and shelf.get("registered") and given.get("add"):
                            raise ToolError("Nothing can be added here: only what its own people told is true. Say honestly that it is not here, or that you must ask.")
                        was, looked = shelf, True
                        if shelf and not given.get("add") and _text(given.get("shop_name"), 60).casefold() == shelf["name"].casefold():
                            raise ToolError("That is this same shop. For more of its goods use `add` true; another shop needs another name.")
                        shelf = make_shelf({**given, "add": given.get("add") and not desk}, shelf)
                        desk, lead, new_lead = None, None, None
                        find_pictures(shelf["goods"], shopping)
                        real = own(" ".join([shelf["kind"], *(g["name"] for g in shelf["goods"])])) if own and not given.get("add") else []
                        shelf = with_own(shelf, real)
                        if not given.get("add"):
                            bill, new_bill, shown, seen_before, see = None, None, [], set(), None
                            others = ([was] if was else []) + [s for s in others if s["name"] != shelf["name"]]
                            others = others[:MAX_OTHER_SHOPS]
                        lay = [i for i in (given.get("show") or []) if isinstance(i, int) and i > 0][:2]
                        fresh = [shelf["goods"][had + i - 1] for i in lay if had + i <= len(shelf["goods"])]
                        if fresh and real:  # the real ones stand first on the shelf and are laid first
                            fresh = shelf["goods"][:min(2, len(real))]
                        shown += [public_goods(g) for g in fresh if g["id"] not in {x["id"] for x in shown}]
                        laid = {g["id"] for g in fresh} if real else set()
                        told = "The shop is open.\n" + shelf_words(shelf) + (
                            "\nThey are looking at: " + ", ".join(g["name"] for g in fresh) + (
                                ". These are the shop's REAL goods: speak of THESE now, by their own facts, and of the others only when these do not fit." if real else "")
                            if fresh else "")
                    elif call.get("name") == "open_desk":
                        topic = str(given.get("topic") or "")
                        if topic not in advisor_desk.TOPICS:
                            raise ToolError("Unknown topic.")
                        desk = desk_for(topic) if desk_for else {"topic": topic, "id": "", "name": "", "line": "", "offers": ""}
                        desk["name"] = desk["name"] or ("డెమో సలహాదారు" if te else "Demo advisor")
                        others = (([shelf] if shelf else []) + others)[:MAX_OTHER_SHOPS]
                        shelf, bill, new_bill, shown, seen_before, see, lead, new_lead = None, None, None, [], set(), None, None, None
                        waiting = False
                        told = "The desk is open. Answer them now.\n" + advisor_desk.desk_words(desk, their_words)
                    elif call.get("name") == "pass_lead":
                        lead = new_lead = advisor_desk.make_lead(desk, given)
                        told = ("The card with these details is on their screen; it goes only with their yes there. Say that in one short sentence.")
                    elif call.get("name") == "show_goods":
                        ids = [str(i) for i in (given.get("ids") or [])][:3]
                        found = [g for g in (shelf or {}).get("goods", []) if g["id"] in ids]
                        if not found:
                            raise ToolError("Unknown ids. Use the ids of the shelf.")
                        shown += [public_goods(g) for g in found if g["id"] not in {s["id"] for s in shown}]
                        told = "They are looking at: " + ", ".join(f"{g['name']} ₹{g['price']}" for g in found)
                    elif call.get("name") in ("come_down", "see_on"):
                        at = next((i for i, g in enumerate((shelf or {}).get("goods", [])) if g["id"] == str(given.get("id"))), -1)
                        if at < 0:
                            raise ToolError("Unknown id. Use the ids of the shelf.")
                        g = shelf["goods"][at]
                        if call["name"] == "see_on":
                            where = "in_home" if given.get("where") == "in_home" else "on_me"
                            if not g.get("image"):
                                raise ToolError("There is no picture of it to use. Describe it in words instead.")
                            see = {"id": g["id"], "name": g["name"], "image": g["image"], "where": where}
                            told = "A place to add their photo is now in front of them. Tell them so in one short sentence."
                        else:
                            if g["id"] not in lowered:
                                g = come_down(g, _int(given.get("their_offer")))
                                goods_now = list(shelf["goods"])
                                goods_now[at] = g
                                shelf = {**shelf, "goods": goods_now}
                                lowered.add(g["id"])
                            told = f"You may give {g['name']} at ₹{now_price(g)} for one. " + (
                                "This is your last price." if now_price(g) <= g["lowest"] else "Do not say whether a lower price is possible: only this price, and why it is fair.")
                    elif call.get("name") == "keep_aside":
                        ids = [g["id"] for g in (shelf or {}).get("goods", []) if g["id"] in [str(i) for i in given.get("ids") or []]]
                        if not ids:
                            raise ToolError("Unknown ids. Use the ids of the shelf.")
                        kept = [i for i in shelf.get("kept") or [] if i not in ids]
                        shelf = {**shelf, "kept": kept if given.get("put_back") else kept + ids}
                        told = "Done. Now on with what they asked."
                    elif call.get("name") == "go_to_shop":
                        name = _text(given.get("shop_name"), 60).casefold()
                        back = next((s for s in others if s["name"].casefold() == name), None)
                        if back is None:
                            raise ToolError("They were not in that shop. OTHER SHOPS has the names.")
                        others = [shelf] + [s for s in others if s is not back]
                        shelf, bill, new_bill, shown, seen_before, see, laid = back, None, None, [], set(), None, set()
                        others = [s for s in others if s]
                        desk, lead, new_lead = None, None, None
                        told = "They are back in this shop, you are its keeper.\n" + shelf_words(shelf)
                    elif call.get("name") == "rate":
                        if not (orders or (bill and bill.get("state") == "done")) or not stars_of(given.get("stars")):
                            raise ToolError("Nothing to rate yet, or no stars from 1 to 5 were said. Do not keep anything.")
                        kept_stars = {"stars": stars_of(given.get("stars")), "words": _text(given.get("words"), 300)}
                        if orders:
                            orders = [*orders[:-1], {**orders[-1], "rating": kept_stars}]
                        if bill and bill.get("state") == "done":
                            bill = {**bill, "rating": kept_stars}
                        told = "Kept. Answer them like a person."
                    elif call.get("name") == "change_order":
                        theirs = next((o for o in orders if o["id"] == str(given.get("id"))), None)
                        if theirs is None:
                            raise ToolError("No such order. ORDERS has their ids.")
                        try:
                            changed = shopkeeper_order.change(theirs, given, _text(given.get("address"), 200), pin_of(given.get("pin")), now)
                        except ValueError as error:
                            raise ToolError(str(error)) from error
                        orders = [changed if o["id"] == changed["id"] else o for o in orders]
                        told = "Cancelled. Nothing is to be paid. Say so kindly." if changed["state"] == "cancelled" else f"It goes to {changed['where']} now."
                    elif call.get("name") == "give_paper":
                        how, last = str(given.get("how") or ""), bill if bill and bill.get("state") == "done" else None
                        theirs = kept_papers.find(papers, _text(given.get("no"), 40)) if given.get("no") else last or (papers[0] if papers else None)
                        if theirs is None and last and given.get("no") == last.get("no"):
                            theirs = last
                        if theirs is None:
                            raise ToolError("There is no such paper. PAPERS has what is kept; a bill they have not said yes to is no paper yet.")
                        # A stop only: what a person at home cannot use is never put in front of them.
                        if (how == "print" and not _PRINT_SAID.search(their_words)) or (how == "packet" and not _PACKING_SAID.search(their_words)):
                            raise ToolError("They did not speak of that and have no use for it on their phone. Take `show` or `whatsapp`.")
                        if how not in ("show", "whatsapp", "print", "packet") or (how == "packet" and not theirs.get("delivery")):
                            raise ToolError("That does not fit this paper. Take `show` or `whatsapp`.")
                        paper = {"how": how, "bill": theirs}
                        told = {"show": "It is on their screen now, big.", "whatsapp": "WhatsApp opens with it now; they pick who gets it. It is sent only when they send it there.",
                                "print": "The printing is open on their phone.", "packet": "The paper for the packet is open for printing."}[how] + " Say so in one short sentence."
                    elif call.get("name") == "checkout":
                        had = bill if bill and bill.get("state") == "open" else {}
                        bill = work_out(shelf, given)
                        # A place written on the last bill is not asked for again.
                        bill = new_bill = {**bill, "address": bill["address"] or had.get("address", ""), "pin": bill["pin"] or had.get("pin", "")}
                        # Whose bill: what they said, else what stood there, else the signed-in person's own name and number (seen before the yes).
                        before, mine, kept_details = had.get("buyer") or {}, me or {}, {d["label"].casefold(): d["value"] for d in had.get("details") or []}
                        ist = _now() + timedelta(hours=5, minutes=30)
                        # Somebody else's paper (a patient, a guest) never gets the name of the one who is talking; only what was told, or it is asked.
                        same = (had.get("person_called") or "") == bill["person_called"]
                        name = only_told([{"label": "patient name", "value": bill["buyer"]["name"]}], their_words)[0]["value"] or (before.get("name") if same else "") or (
                            str(mine.get("name") or "") if bill["needs_person"] and (not bill["person_called"] or given.get("for_themselves") is True) else "")
                        bill["turn"] = turn_of(given.get("turn"), ist, language, had.get("turn"))
                        bill = new_bill = {**bill, "no": had.get("no") or f"D{ist:%y%m%d-%H%M%S}", "date": f"{ist:%d-%m-%Y %H:%M}",
                                           "buyer": {"name": name, "phone": bill["buyer"]["phone"] or before.get("phone") or (str(mine.get("phone") or "") if bill["needs_person"] else "")},
                                           "details": [{**d, "value": d["value"] or kept_details.get(d["label"].casefold(), "")}
                                                       for d in only_told(bill["details"], their_words, shelf_words(shelf))]}
                        told = (f"The bill is on the customer's screen: total ₹{bill['total']} (goods ₹{bill['goods_total']}, off "
                                f"₹{bill['off']}, delivery ₹{bill['delivery_fee']}). They will answer yes, change or no; before their yes nothing is booked, sent or made: never say it is.")
                        if bill["needs_place"] and not (bill["address"] and bill["pin"]):
                            told += " The address or the PIN code is still missing: ask for it in one short sentence."
                        if bill["turn"]:
                            t = bill["turn"]
                            told += (f" On it: {t['called']} {t['number']}, {t['ahead']} before them, estimated time {t['at']}. Tell them the number and the time, as an estimate that "
                                     "moves with those before them, never as a fixed time.")
                        if bill["buyer"]["name"] and bill["buyer"]["phone"]:
                            told += " The name and the phone number already stand on it: do not ask for them."
                        if missing_in(bill):
                            told += f" The bill still asks for: {', '.join(missing_in(bill))}. Ask for these in the same short sentence; when they tell you, call `checkout` again with them."
                    else:
                        raise ToolError("No such tool.")
                except ToolError as error:
                    told, failed = str(error), True
                answers.append({"type": "tool_result", "tool_use_id": call.get("id"), "content": told,
                                **({"is_error": True} if failed else {})})
            messages.append({"role": "user", "content": answers})
        reply = right_wish(true_bargain(re.sub(r"మా\s+షెల్ఫ్\S*", "మా దగ్గర", "\n".join(spoken)), shelf, lowered, language)) if spoken else ""
        if spoken and reply != "\n".join(spoken) and messages[-1].get("role") == "assistant":
            messages[-1] = {"role": "assistant", "content": [{"type": "text", "text": reply}]}  # it remembers what they heard
        # Laid by the opening itself, while the answer or the bill is about another thing: what they hear is what they see (real model 2026-12-28:
        # two ₹550 sarees on the screen, a ₹14,500 one in the words, a cotton one on the bill).
        meant = [g for g in (shelf or {}).get("goods") or [] if g["id"] in {line["id"] for line in new_bill["lines"]}] if new_bill else spoken_of(reply, shelf)
        if meant and laid and not laid & {g["id"] for g in meant} and (new_bill or not {now_price(g) for g in shelf["goods"] if g["id"] in laid} & set(money_in(reply))):
            shown = [g for g in shown if g["id"] not in laid]
            shown += [public_goods(g) for g in meant if g["id"] not in seen_before | {s["id"] for s in shown}][:2]
        # Something it speaks of that was never laid on the counter is laid there now.
        seen = seen_before | {g["id"] for g in shown}
        if not new_bill:
            shown += [public_goods(g) for g in meant if g["id"] not in seen][:max(0, 2 - len(shown))]
        if messages[-1]["role"] == "user" and beside and not reply:
            reply = "\n".join(t for t in beside if not wrong_words(t, shelf, bill, language))
        if messages[-1]["role"] == "user":  # it ran out of rounds: the next turn must start after a seller's line
            messages.append({"role": "assistant", "content": reply or "…"})
        if not reply and not (shown or new_bill or see or new_lead or paper):
            if not again:  # nothing of this try is kept: the same words once more, from the state as it was
                return turn(state, words, ask=ask, language=language, shopping=shopping, place=place, stars=stars, enter=enter, again=True,
                            desk_for=desk_for, send_lead=send_lead, card=card, yes=yes, buyer=buyer, details=details, me=me, own=own, papers=papers)
            raise RuntimeError("the model gave no words")

        # The news stood under ORDERS while it answered; that a thing has come is always told by itself.
        orders = [shopkeeper_order.told(o, now, end_too=False) for o in orders]
    log += [{"who": "buyer", "text": "" if enter else words, **({"desk": True} if desk else {})},
            {"who": "seller", **({"desk": True} if desk else {}), "text": reply, "goods": [g["name"] for g in shown],
             "bill": new_bill["total"] if new_bill else None, "lead": new_lead["state"] if new_lead else None, "rating": (bill or {}).get("rating"), "ms": int((time.monotonic() - started) * 1000)}]
    return {"reply": reply, "goods": shown, "checkout": new_bill, "see": see, "lead": new_lead, "paper": paper,
            "cloth": bool(shelf and _CLOTH.search(" ".join([shelf["kind"], *(g["name"] for g in shelf["goods"])]))),
            "orders": shopkeeper_order.public(orders, now, language), "shop": desk["name"] if desk else (shelf or {}).get("name", ""),
            "state": {"desk": desk, "lead": lead, "shelf": shelf, "others": others, "orders": orders, "seen": sorted({g["id"] for g in shown} | seen_before), "checkout": bill, "messages": messages, "usage": usage, "log": log}}


MOMENT = "\nTHE MOMENT:"  # after it stands what changes with every answer; before it a shop's own shelf (counter_talk.py)


def asker(service: Any, model: str = "") -> Callable[..., dict[str, Any]]:
    """One Messages API call through the chat brain's own client (same key, meter, busy waits, thinking setting)."""
    chosen = model or service.anthropic_model

    def ask(*, system: str, tools: list[dict[str, Any]], messages: list[dict[str, Any]], force: str = "", quiet: bool = False, keep: bool = True) -> dict[str, Any]:
        """``keep`` False = the talk is not cached: where the part before it changes at every answer it would only be paid for more (care_talk).
        ``force`` = the tool it must use now, or "any"."""
        last = messages[-1]
        content = last["content"] if isinstance(last["content"], list) else [{"type": "text", "text": last["content"]}]
        marked = [*messages[:-1], {**last, "content": [*content[:-1],
                                                      {**content[-1], "cache_control": {"type": "ephemeral"}}]}] if keep else messages

        # The rules never change, the shelf and the orders do: kept apart, a new price does not make the rules be paid for again (Rs 18 a talk
        # without this, real model 2026-12-25).
        rules, mark, moving = system.partition("\nLANGUAGE:")
        parts = [{"type": "text", "text": rules, "cache_control": {"type": "ephemeral"}}, {"type": "text", "text": mark + moving}] if moving else system
        if MOMENT in moving:
            fixed, now_mark, rest = moving.partition(MOMENT)
            parts[1:] = [{"type": "text", "text": mark + fixed, "cache_control": {"type": "ephemeral"}}, {"type": "text", "text": now_mark + rest}]

        def post(must: str = "") -> Any:
            return service.http.post(
                "https://api.anthropic.com/v1/messages",
                headers={"x-api-key": service.anthropic_api_key, "anthropic-version": "2023-06-01",
                         "content-type": "application/json"},
                json={"model": chosen, "max_tokens": 5000, **service._quick_thinking(chosen), "system": parts,
                      "tools": tools, "messages": marked,
                      **({"tool_choice": {"type": "any"} if must == "any" else {"type": "tool", "name": must}} if must else {"tool_choice": {"type": "none"}} if quiet else {})}, timeout=45.0)

        response = post(force)
        if force and response.status_code == 400:  # a model that cannot be made to use a tool answers freely
            response = post()
        if response.status_code == 400 and service._refused_thinking(chosen, 400, str(response.text or "")):
            response = post()
        for attempt in range(2):
            if response.status_code not in service.BUSY_STATUS:
                break
            time.sleep(service._busy_wait(response, attempt))
            response = post(force)
        if response.status_code >= 400:
            print(f"ASKODOX SHOPKEEPER TALK: model={chosen} status={response.status_code} {str(response.text or '')[:300]}",
                  flush=True)
        response.raise_for_status()
        return response.json()

    return ask
