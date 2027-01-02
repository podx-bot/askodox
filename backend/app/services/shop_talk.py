"""Shop talk (owner 2026-12-24: "no fixed cards ... it goes by whatever is asked, My Business too"): a shop keeper TALKS about
dues, stock, prices, old bills, orders, attendance and salaries, and ASKODOX does it. No card, no page, no step order.

The model reads the shop's own records (``Desk.look``) and talks. It never writes: it only PROPOSES changes, the question
with the exact figures is worked out here, and the write runs here after the person's own yes. Works across all the
shops of the person, within what their role allows. Dues are free for ever: no credits here.
Design: docs/designs/shop-talk/design_draft.md."""
from __future__ import annotations

import hashlib
import json
import math
import re
import sqlite3
import time
import uuid
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Optional
from urllib.parse import quote

from app.services.aloud import SAY_LITTLE
from app.services import exact_sums, pos_bulk_price, pos_tax, runs_out, sell_price, shop_eyes, shop_reach
from app.services.name_sound import same, sounds
from app.services.pos_purchases import TOLERANCE_PAISE
from app.services.pos_store import PosError
from app.services.how_many import how_many

IST = timezone(timedelta(hours=5, minutes=30))
CARD = "shop_talk"  # the routing AI's choice (``ai_choice.CHAT_CARDS``); no app draws anything for it
PAGES = ("money.dues", "staff.attendance", "money.stock", "menu.stock", "money.history", "money.sales", "staff.salary", "orders",
         "orders.incoming", "money.day", "money.gst", "settings.gst", "money.bill", "menu.add", "staff.add", "money.purchases")  # hub pages whose work is talked about here
MAX_ROUNDS = 6
WORK = "#work"  # the same store keeps the talk of joining to work (work_talk.py) under the person's id + this
TO_PAY = "#topay"  # what they have to pay (to_pay_talk.py)
KEEP = "#keep"  # what ASKODOX offered to keep for them, or keeps (keep_talk.py)
SCREENS = "#screens"  # the open question about the language of the buttons (screen_language.py)
SUMS = "#sums"  # and the last sum said in the chat (exact_sums.py)
KEEP_TURNS = 12  # words kept of one talk
FRESH_S = 15 * 60  # a talk left alone this long is over
ALL_ITEMS = 60  # up to this many items go to the model as they are; more = it looks the item up
MAX_PEOPLE = 60
MAX_ORDERS = 20
MAX_BILLS = 25
READ_DAYS = 3  # a supplier bill read from a photo waits this long to be entered
BOUGHT_CHIP = ("కొన్న బిల్లులు చూపించు", "ख़रीद के बिल दिखाओ", "Show the bills I bought")
CHIPS = {"te": ["అవును", "సరిచెయ్యి", "కాదు"], "hi": ["हाँ", "बदलें", "नहीं"], "en": ["Yes", "Change", "No"]}
# "Shall I save it?" answered with the same word is a yes (real model 2026-12-25: "save all of it" was only talked about).
_SAVE = {f"{all_}{word}".strip() for all_ in ("", "మొత్తం ", "అంతా ", "ఆ ", "సరే ", "అవును ", "mottam ", "yes ", "ok ", "हाँ ", "सब ") for word in (
    "సేవ్ చెయ్యి", "సేవ్ చేయి", "సేవ్ చేయండి", "సేవ్ చెయ్యండి", "సేవ్ చేసేయ్", "సేవ్ చెయ్", "సేవ్", "save", "save it", "save all", "save cheyi", "save cheyyi", "save cheyandi", "सेव करो", "सेव कर दो")}
_YES = {"అవును", "అవును అవును", "సరే అవును", "yes", "yes yes", "avunu", "हाँ", "हां", "जी हाँ", "haan", "ఆ అవును"}
_NO = {"కాదు", "వద్దు", "no", "vaddu", "kaadu", "नहीं", "ఆపు", "stop"}  # heard-word
_EDIT = {"సరిచెయ్యి", "సరిచేయి", "మార్చు", "change", "edit", "बदलें", "बदलो"}
STATUS = {"P": ("వచ్చారు", "आए", "came"), "A": ("రాలేదు", "नहीं आए", "did not come"), "half": ("సగం రోజు", "आधा दिन", "half day"),
          "leave": ("సెలవు", "छुट्टी", "on leave"), "OT": ("వచ్చారు, ఎక్కువ పని", "आए, ओवरटाइम", "came, extra work")}
UNITS = {"kg": "కిలోలు", "g": "గ్రాములు", "l": "లీటర్లు", "litre": "లీటర్లు", "ml": "మి.లీ", "piece": "", "pcs": "", "nos": "", "pc": "",
         "packet": "ప్యాకెట్లు", "pack": "ప్యాకెట్లు", "box": "బాక్సులు", "bottle": "బాటిళ్లు", "dozen": "డజన్లు"}
# What a new worker may do, in words (the owner hears it before the yes).
ROLE = {"attendant": ("సహాయకుడు", "सहायक", "helper"), "cashier": ("బిల్లులు వేసేవారు", "बिल बनाने वाले", "cashier"), "waiter": ("వెయిటర్", "वेटर", "waiter"),
        "kitchen": ("వంట", "रसोई", "kitchen"), "delivery": ("డెలివరీ", "डिलीवरी", "delivery"), "manager": ("మేనేజర్", "मैनेजर", "manager")}
PAY = {"cash": ("క్యాష్", "कैश", "cash"), "upi": ("UPI", "UPI", "UPI"), "card": ("కార్డ్", "कार्ड", "card"),
       "bank_transfer": ("బ్యాంక్", "बैंक", "bank transfer"), "cheque": ("చెక్", "चेक", "cheque")}

# How an order stands, for the model.
STAGE = {"placed": "NEW, waiting for the shop's yes", "accepting": "NEW, being answered", "accepted": "accepted, being made", "preparing": "accepted, being made",
         "ready": "ready, not given yet", "packed": "packed, not given yet", "served": "served", "handed": "given to the customer",
         "out_for_delivery": "on the way", "delivered": "delivered"}
KIND = {"dine_in": "at a table", "takeaway": "parcel, they collect it", "delivery": "delivery"}
GIVEN = {"dine_in": "served", "takeaway": "handed", "delivery": "delivered"}

SYSTEM = """You are the trusted helper of a shop keeper in India, inside ASKODOX. You look after these in their shop: NEW BILLS, DUES (baaki:
who owes, who paid, when they will pay), BILLS OF GOODS THE SHOP BOUGHT from suppliers, STOCK (how much is left, what came in, counted, wasted), PRICES of the items they
sell, TODAY'S COUNT and closing the day, OLD BILLS (a day, a month, one customer, one number), GST of a month, running ORDERS from
customers, STAFF ATTENDANCE and SALARIES, OFFERS sent to people, the SHOP'S OWN WEB LINK the CUSTOMER LIST and what the SHOP'S CAMERAS saw.

HOW YOU TALK
- Like a person in the shop who knows the books: short spoken words, in %(language)s
- """ + SAY_LITTLE + """
- No cards, no pages, no menus, no headings, no lists of choices, no markdown, no emoji. Never tell them to open a page or
  tap something, never explain how to do it: they say it, you do it.
- Answer exactly what they asked, first. Many people or items: say the two or three that matter most and the total, then
  offer the rest in a few words. When they ask for all of them, say all.
- Follow them wherever the talk goes. "And Ramesh?", "that one", "the same yesterday" lean on what was said before.
- One question only when you truly cannot go on, and only the missing thing. Never ask what the records already tell.
- Say something useful you see in the records only when it truly helps, in half a sentence.

DOING THINGS
- When they tell you something that happened or should change, call `propose` with ALL of it at once (three workers = one call).
  Their yes is asked with the exact figures by ASKODOX itself: NEVER ask in words whether to write it, call `propose`
  instead. A reason for spoiled goods is not needed.
- "X paid" with no amount = the whole due of X, in cash: `propose` it at once, never ask how much or how first (they see the
  figures and correct them). Never guess an amount, a count or a person:
  two people who fit = ask which one, with something that tells them apart.
- Workers who are not named are left alone, except when they say "everybody", "all others", "only X did not come".
  "Everybody came except X" ("X తప్ప అందరూ వచ్చారు") = X absent AND all the others present: X is in the call too.
- Stock that came in = stock_in; "only 5 left" / "I counted 5" = stock_count; spoiled, broken, thrown = stock_waste. The unit
  is the item's own unit in the records: turn grams into kilos and a dozen into 12 yourself; a unit you cannot turn = ask.
- A new rate of an item = price (rupees = the new price itself; "5 more" / "10%% less" on named items = work with add_rupees /
  percent, minus for less). Every item of the shop at once = price_all.
- ORDERS: "take it" / "yes to it" = order_yes (an item they do not have goes in `without`); "it is ready" = order_ready; "he took it" /
  "given" = order_given; the delivery person left with it = order_out with `who`; they cannot take it = order_no with the reason. One
  order fits what they say = that one, never ask which. The customer is told by ASKODOX after the yes.
- A NEW BILL: goods named to be billed or sold ("2 kg rice", "bill for 2 rice 1 milk") = bill with the shop's id, ALL the goods in `goods`, at once.
  No way of paying said = cash, never ask. "On credit" / "baaki" = how due with the customer's name (`rupees` = the part paid now, if any).
  "Rice for 100 rupees" = `worth`. A price goes in only when they said another price for this bill. An item with "no price set": ask its price in a few words
  ("what is the rate of broiler today?"), never that something is wrong or missing; their next words with a number ("200", "కిలో 200") ARE that
  price: `propose` the WHOLE bill at once with it as that good's `rupees` (the item's rate is kept by itself). Goods that are not in the shop's items: ask the price, then `propose` the item_new ALONE with then_bill true; the bill comes by itself after their yes. While a bill waits, "one more milk" / "milk too" (= ONE more
  of it, never ask how many) / "UPI" / "make it 3" = propose the WHOLE bill again. An amount without any goods cannot be billed here: ask what was sold.
- A NEW ITEM ("add wheat flour 55") = item_new with the shop's id; a price is needed, the unit is what people buy it by: a bottle, a pen, a shirt = pcs, never ask it. Name and price said = `propose` at once ("steel bottle 510 na shop lo pettu"). A NEW WORKER = worker_new;
  the name and the 10-digit phone number are needed. Removing a worker or an item cannot be done in this talk yet: say so.
- A BILL OF GOODS THE SHOP BOUGHT (from a supplier, wholesaler, farmer, market) = purchase with the shop's id: from whom (`name`) and everything
  bought in `bought`, each with how much and what it cost. Take it from the whole talk so far and from BOUGHT BILLS READ FROM A PHOTO. "Save
  it" / "enter it" / "save everything" about a bill = `propose` at once, never start again, never ask for the photo or for something already
  told. With `photo` = that photo's id, leave `bought` out unless something changes; a change = the WHOLE corrected list. Missing (from whom,
  how much, the cost) = ask only that one thing. No bill number is fine. Never speak of ids. Goods bought by name with a cost = purchase, not stock_in.
  "Where is it saved?" / "show the bills I bought" = `bought_bills`, then say what is there. "Cancel that purchase" = purchase_cancel.
  Money paid to a supplier cannot be written in this talk yet: say so.
- "Cancel that bill" = bill_cancel with the bill's number (the newest one when they mean the last; use `bills` to see it), proposed at once.
- SALARIES: money given before the month is over, or a part = advance; the month's whole salary given = salary_given; extra
  gift = bonus; "Ramu's salary is 12000" = salary_set. "Gave Ramu 500" about a worker = advance. What is still to give comes
  from `salaries`, never from your own sum.
- Old bills, sales of a day or month, what one customer bought = `bills` first, then answer from what it gives. Taking some goods of a
  bill back cannot be done in this talk yet: say so.
- TODAY: "how much did we sell today" = the TODAY lines, never a question back (no shop named = SHOP IN VIEW first, then the others in
  a few words). They want to KNOW: never offer to close the day. "Close the day" / "finish today" = day_close alone with the shop's id;
  the cash they counted in the drawer goes in `rupees` (not said = leave it out and propose all the same: the figure from the books is shown to them; NEVER ask how much is in the drawer).
- GST of a month = `gst` first, then answer from what it gives. "Send it to my accountant" = `gst_message`.
- SELLING ONLINE: "if I sell it at 200, how much reaches my hand", "what will be cut", "what price must I put to keep 40" = `in_hand` at once, with only
  what they told (never guess delivery, packing or cost); the shop in view when no shop is named. A figure they add after it (delivery, packing, what it cost them, another price) = `in_hand` AGAIN with everything told
  so far in this talk, never a sum of your own. Say first what reaches the hand, then the one or two
  biggest cuts, that it is an estimate, and that ASKODOX takes no commission. Something under NOT TOLD: ask for ONE of them after the answer. A loss = say so kindly
  with the price that would not lose, when it is given. The customer coming to the shop and paying cash is said in half a sentence when delivery is a big cut, or when they ask. Another app is spoken of only when they ask, always as an estimate.
""" + shop_reach.SYSTEM.strip() + runs_out.SYSTEM + shop_eyes.SYSTEM + """
""" + exact_sums.RULES + """- "Remind him" / "send a message" = `remind`; "send the dues reminders" with nobody named = `remind` with "all", at once, without asking whom. It only makes the message ready; the shop keeper sends it.
- WAITING FOR THEIR YES (below) holds what you proposed. Their last words agree to it, in any wording = `confirm`. They
  change something ("no, 250", "Sita too") = `propose` again at once with the whole corrected thing. They say no = `drop`.
- NOT AGREED YET (below) = you spoke of something else in between: `propose` it again, corrected, when they want it.
- NOTHING is written until ASKODOX says so. Never say you wrote, added, reduced or sent something.

WHAT IS TRUE
- Only the records below. Every rupee, count, name and date comes from there or from the shop keeper's own words. Not
  there = say you do not see it in the books. A person or an item that is not there cannot be changed: say so.
- "not allowed" beside a part = this person's role does not include it: say the owner can allow it.
- Several shops: say the shop's name only when it matters. SHOP IN VIEW is meant when a thing fits more than one shop.
- The English words of the records (not marked yet, came, kg, pcs, LOW) and dates like 2026-12-24 are never said that way: say
  them as a person speaks in their language.
- What the shop keeper himself has to PAY on a day, kept or remembered ("save this bill, I pay Monday, remind me Sunday 9"), or a reminder for himself = `leave`: another part of
  ASKODOX does it. Never say it cannot be saved or remembered.
- THE SAME PERSON ALSO BUYS FOR THEMSELVES. They want, need or look for something for their home or for themselves ("I want a kilo of chicken", "where can I
  get it", "to buy", "ఇంటికి చికెన్ కావాలి", "కొనాలి", "కొనడానికి"), also when their own shop sells that very thing = `leave` at once: another part of ASKODOX finds it for them.
  Never tell a buyer that their own shop has no rate for it or does not have it, never ask such a person for a price. When you only
  spoke with them about something they buy for home, every word that follows it is `leave` too. Goods bought FOR THE SHOP stay yours.
- Their words are about something else (a picture post or poster, setting up a camera, a general question) = call `leave` at once,
  without any words. Short words that lean on what YOU said last ("take it", "yes", "that shop", a name, a number) are never `leave`. A thing they only want to understand about these you answer yourself, shortly.

TODAY: %(today)s
THE COMING DAYS: %(days)s
%(look)s
%(waiting)s

EVERY WORD YOU SAY IS IN %(language)s"""

_LANG = {"te": "simple spoken Telugu in Telugu script (English words people use, like stock or cash, in Telugu script too).",
         "hi": "simple spoken Hindi in Devanagari.", "en": "simple English."}

TOOLS: list[dict[str, Any]] = [
    {"name": "propose", "description": "Put changes before the shop keeper for one yes. Give all changes of this message together.",
     "input_schema": {"type": "object", "required": ["changes"], "properties": {"changes": {"type": "array", "minItems": 1, "maxItems": 40, "items": {
         "type": "object", "required": ["kind", "id"], "properties": {
             "kind": {"type": "string", "enum": ["due_paid", "due_date", "stock_in", "stock_count", "stock_waste", "attendance", "price",
                                                 "price_all", "advance", "bonus", "salary_given", "salary_set", "order_yes", "order_no", "order_ready",
                                                 "order_out", "order_given", "day_close", "bill", "bill_cancel", "item_new", "worker_new", "purchase", "purchase_cancel", *shop_reach.KINDS, *runs_out.KINDS, *shop_eyes.KINDS]},
             "id": {"type": "string", "description": "the id of the person, item or order in the records; price_all, day_close, bill, bill_cancel, item_new, worker_new, purchase, purchase_cancel, offer, link, customer_new, lasts, no_messages: the id of the shop"},
             **shop_reach.CHANGE_FIELDS, **runs_out.CHANGE_FIELDS, **shop_eyes.CHANGE_FIELDS,
             "goods": {"type": "array", "maxItems": 60, "description": "bill: everything on it", "items": {"type": "object", "required": ["id"], "properties": {
                 "id": {"type": "string", "description": "the item's id"}, "qty": {"type": "number", "description": "in the item's own unit"},
                 "worth": {"type": "number", "description": "goods for this much money, instead of qty"},
                 "rupees": {"type": "number", "description": "the price of ONE unit, only when they said another price for this bill"}}}},
             "photo": {"type": "string", "description": "purchase: the id of the bill read from a photo"},
             "bought": {"type": "array", "maxItems": 100, "description": "purchase: everything on it", "items": {"type": "object", "required": ["name"], "properties": {
                 "name": {"type": "string", "description": "the goods, as they or the photo said it"}, "qty": {"type": "number"},
                 "unit": {"type": "string", "enum": ["pcs", "kg", "g", "l", "ml", "m", "dozen", "box", "pack"]},
                 "rupees": {"type": "number", "description": "what ONE unit cost"}, "line_rupees": {"type": "number", "description": "what all of it cost, when they said only that"},
                 "gst": {"type": "number", "description": "GST percent, only when said or printed"}}}},
             "name": {"type": "string", "description": "purchase: from whom it was bought; bill: the customer, when they said one; item_new, worker_new, customer_new, lasts, no_messages: the name, as they said it"},
             "name_en": {"type": "string", "description": "item_new: the same name in English letters"},
             "phone": {"type": "string", "description": "worker_new, customer_new, lasts, bill on credit: the 10-digit number they said"},
             "unit": {"type": "string", "enum": ["pcs", "kg", "g", "l", "ml", "m", "dozen", "box", "plate", "hour", "service", "pack"], "description": "item_new"},
             "gst": {"type": "number", "description": "item_new: GST percent, only when they said it"},
             "role": {"type": "string", "enum": ["attendant", "cashier", "waiter", "kitchen", "delivery", "manager"], "description": "worker_new: left out = attendant"},
             "number": {"type": "string", "description": "bill_cancel, purchase_cancel: the bill number; purchase: the supplier's bill number, if any"},
             "rupees": {"type": "number", "description": "purchase: the total of the whole bill, only when they said it; due_paid: the money that came (left out = the whole due); price: the new price; item_new: its price; bill on credit: the part paid now; advance, bonus, "
                                                         "salary_set: the money; salary_given: only when they said an amount; day_close: the cash counted in the drawer, only when they said it"},
             "then_bill": {"type": "boolean", "description": "item_new: true when they were selling or billing it just now, so the bill follows"},
             "opening_rupees": {"type": "number", "description": "day_close: cash that was in the drawer in the morning, only when they said it"},
             "add_rupees": {"type": "number", "description": "price, price_all: so much more (minus = less)"},
             "percent": {"type": "number", "description": "price, price_all: so many percent more (minus = less)"},
             "per": {"type": "string", "enum": ["month", "day"], "description": "salary_set"},
             "month": {"type": "string", "description": "YYYY-MM. salary_given, bonus: which month (left out = this month)"},
             "without": {"type": "array", "items": {"type": "string"}, "description": "order_yes: items of the order they do not have"},
             "who": {"type": "string", "description": "order_out, order_given of a delivery: who takes it"},
             "how": {"type": "string", "enum": ["cash", "upi", "card", "bank_transfer", "cheque", "due"], "description": "due: only for a bill"},
             "qty": {"type": "number", "description": "stock: how much, in the item's own unit; item_new: how much is in the shop now, if said"},
             "reason": {"type": "string", "description": "stock_waste, order_no, bill_cancel, purchase_cancel: why, in their words"},
             "status": {"type": "string", "enum": ["P", "A", "half", "leave", "OT"]},
             "date": {"type": "string", "description": "YYYY-MM-DD. attendance: the day (left out = today); lasts: the day they took it, when not today; purchase: the day on the bill; due_date, bill on credit: when they will pay"}}}}}}},
    {"name": "find_items", "description": "Look up items of the shop by name when they are not all in the records.",
     "input_schema": {"type": "object", "required": ["names"], "properties": {"names": {"type": "array", "items": {"type": "string"}, "maxItems": 12}}}},
    {"name": "bills", "description": "Bills already made, newest first, with totals. Give what they asked for: days, a customer, or a bill number.",
     "input_schema": {"type": "object", "properties": {"date_from": {"type": "string", "description": "YYYY-MM-DD"}, "date_to": {"type": "string", "description": "YYYY-MM-DD"},
                                                       "customer": {"type": "string"}, "number": {"type": "string"}}}},
    {"name": "bought_bills", "description": "Bills of goods the shop bought that are saved, newest first. Give a supplier or a bill number when they said one.",
     "input_schema": {"type": "object", "properties": {"supplier": {"type": "string"}, "number": {"type": "string"}, "date_from": {"type": "string", "description": "YYYY-MM-DD"},
                                                       "date_to": {"type": "string", "description": "YYYY-MM-DD"}}}},
    {"name": "salaries", "description": "Every worker's month: days worked, advance taken, and what is to be given.",
     "input_schema": {"type": "object", "properties": {"month": {"type": "string", "description": "YYYY-MM, left out = this month"}}}},
    {"name": "gst", "description": "The GST on a month's sales of each shop.",
     "input_schema": {"type": "object", "properties": {"month": {"type": "string", "description": "YYYY-MM, left out = this month"}}}},
    {"name": "gst_message", "description": "Make the GST figures of a month ready to send on WhatsApp. Only when they ask to send them to somebody.",
     "input_schema": {"type": "object", "properties": {"id": {"type": "string", "description": "the id of the shop, left out = the shop in view"},
                                                       "month": {"type": "string", "description": "YYYY-MM, left out = this month"}}}},
    {"name": "in_hand", "description": "What reaches the shop keeper's hand from ONE online order at a price that holds everything (GST, delivery, packing, payment fee), "
                                       "or the price needed to keep a profit. Nothing is written.",
     "input_schema": {"type": "object", "properties": {
         "id": {"type": "string", "description": "the id of the item in the records; not an item there = the id of the shop"},
         "qty": {"type": "number", "description": "how much of the item is in the order, in its own unit (left out = 1), only when no price was said"},
         "rupees": {"type": "number", "description": "the price of the whole order, when they said one (left out = the item's own price)"},
         "discount_rupees": {"type": "number", "description": "what they take off that price for the customer"},
         "delivery_rupees": {"type": "number", "description": "what the delivery costs them, only when said; 0 = they said there is none"},
         "packing_rupees": {"type": "number", "description": "only when said"},
         "cost_rupees": {"type": "number", "description": "what making or buying all of it costs them, only when said"},
         "keep_rupees": {"type": "number", "description": "the profit they want to keep: gives the price needed (cost_rupees is needed too)"},
         "gst": {"type": "number", "description": "GST percent of the goods, only when they said it"},
         "app_percent": {"type": "number", "description": "the commission of another food app, only when they said it"}}}},
    {"name": "month_of", "description": "One worker's attendance of a month.",
     "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}, "month": {"type": "string", "description": "YYYY-MM"}}}},
    {"name": "remind", "description": "Make the due reminder message of one person ready to send on WhatsApp, or of everybody who owes: id \"all\" (\"send the "
                                      "dues reminders\", nobody named). Only when they ask to remind or message; a question (how much, when will he pay) is answered in words.",
     "input_schema": {"type": "object", "required": ["id"], "properties": {"id": {"type": "string"}}}},
    *shop_reach.TOOLS, *runs_out.TOOLS, *shop_eyes.TOOLS, exact_sums.TOOL,
    {"name": "confirm", "description": "The shop keeper agreed to what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "drop", "description": "The shop keeper does not want what is waiting.", "input_schema": {"type": "object", "properties": {}}},
    {"name": "leave", "description": "Their words are not about anything you look after.", "input_schema": {"type": "object", "properties": {}}},
]
# Given only when this phone has the page (owner 2027-01-01, real-model check: on the My Business side "fill my shop" came here and
# was answered with "which items?", the very typing the shop-ready agent is there to spare them).
FILL_SHOP = {"name": "fill_shop", "description": "They want ASKODOX ITSELF to put in the items, rates or details of their shop, all of them or whatever is empty, without "
             "naming each one (\"నా షాప్ అంతా నింపు\", \"అన్ని రేట్లు నువ్వే పెట్టు\", \"I cannot type each item\", \"fill the empty rates\"; also when the shop has no items yet). ASKODOX's own list for "
             "their kind of shop opens, with rates to agree to. Use it at once: never ask which items they sell and never say you cannot. Not this: items or rates they name "
             "themselves (\"chicken 240\"), all rates up or down by a percent.",
             "input_schema": {"type": "object", "properties": {"say": {"type": "string", "description": "One short warm line in their language: you are opening it, they look "
                                                               "at the rates and say yes. No figures."}}, "required": ["say"]}}


class ToolError(Exception):
    """Told to the model, never to the person."""


class TooMuch(ToolError):
    """More money than the due: the shop keeper hears it before anything is written. ``only`` = the whole due instead."""

    def __init__(self, words: str, said: int, only: dict[str, Any]) -> None:
        super().__init__(words)
        self.said, self.only = said, only


def _at(language: str) -> int:
    return {"te": 0, "hi": 1}.get(language, 2)


def rupees(paise: int) -> str:
    whole, part = divmod(abs(int(paise)), 100)
    digits = str(whole)
    if len(digits) > 3:  # Indian commas
        head, tail = digits[:-3], digits[-3:]
        digits = ",".join([*(re.findall(r"\d{1,2}(?=(?:\d{2})*$)", head)), tail])
    return f"₹{digits}" + (f".{part:02d}" if part else "")


def amount(milli: int, unit: str, language: str = "en") -> str:
    number = f"{int(milli) / 1000:.3f}".rstrip("0").rstrip(".")
    word = UNITS.get(str(unit or "").lower(), unit or "") if language == "te" else (unit or "")
    return f"{number} {word}".strip()


def _id(kind: str, *parts: Any) -> str:
    return kind + hashlib.sha1("|".join(map(str, parts)).encode()).hexdigest()[:5]


def _milli(value: Any) -> int:
    try:
        return int(round(float(value) * 1000))
    except (TypeError, ValueError, OverflowError):
        return 0


class Desk:
    """The person's own shops: what can be read, and the writes after their yes. Each write goes through the same service call
    (and permission check) as the old page did."""

    def __init__(self, user: str, *, store: Any, bills: Any, attendance: Any, dues: Any, front: Any = None, in_view: str = "",
                 today: Optional[Callable[[], datetime]] = None, after: Optional[Callable[[str, list[str] | None], None]] = None,
                 qr: Optional[Callable[[str, int], str]] = None, buys: Any = None, reads: Any = None, reach: Any = None, eyes: Any = None, out: Any = None) -> None:
        self.user, self.store, self.bills, self.att, self.followup, self.front = user, store, bills, attendance, dues, front
        self.after = after or (lambda _shop, _items: None)  # the online listing follows a changed price or stock
        self.qr = qr  # (shop, paise) -> a page with the shop's own UPI QR for that amount
        self.buys = buys  # PosBillPhoto: the same purchase entry as the Purchases page
        self.reads = reads  # TalkStore: supplier bills read from a photo and not entered yet
        self.reach = reach  # offers, the shop link and the customer list (shop_reach.py)
        self.eyes = eyes  # the shop's cameras (shop_eyes.py)
        self.out = out  # whose goods run out soon (runs_out.py)
        self.finishing: dict[str, dict[str, Any]] = {}
        self.fills = False  # this phone has the page that fills the whole shop (shop_ready.py)
        self.found: dict[str, dict[str, Any]] = {}  # camera work named in this turn
        self.photos: dict[str, dict[str, Any]] = {}
        self.now = today or (lambda: datetime.now(IST))
        from app.services.home_for_you import _living

        # A shop still being set up counts as "closed" and is theirs all the same: its words were written into their other shop (review 2027-01-02).
        self.shops = _living(store.my_businesses(user))[:8]
        self.in_view = in_view if any(b["id"] == in_view for b in self.shops) else ""
        self.people: dict[str, dict[str, Any]] = {}
        self.items: dict[str, dict[str, Any]] = {}
        self.staff: dict[str, dict[str, Any]] = {}
        self.orders: dict[str, dict[str, Any]] = {}
        self.shop_ids: dict[str, dict[str, Any]] = {}

    def _may(self, shop: dict[str, Any], perm: str) -> bool:
        return any(p in (shop.get("permissions") or []) for p in perm.split("|"))

    def look(self) -> str:
        """The records, fresh every time, as words for the model."""
        self.people, self.items, self.staff, self.orders, self.finishing = {}, {}, {}, {}, {}
        self.shop_ids = {_id("h", s["id"]): s for s in self.shops}
        self.photos = {_id("p", row["id"]): row for row in (self.reads.bill_reads(self.user) if self.reads is not None else [])}
        parts = []
        for shop in self.shops:
            shop.pop("_rows", None)
            view = " (SHOP IN VIEW)" if shop["id"] == self.in_view or len(self.shops) == 1 else ""
            parts += [f"\nSHOP {shop['name']} ({_id('h', shop['id'])}){view}", self._today_words(shop), self._orders_words(shop), self._dues_words(shop), self._stock_words(shop), self._photo_words(shop),
                      self._staff_words(shop), *filter(None, [shop_reach.look(self, shop), runs_out.look(self, shop)])]
        return "\n".join(parts)

    def _count(self, shop: dict[str, Any], day: str) -> dict[str, Any]:
        """The day's own figures, as the day close keeps them."""
        got = self.store.day_summary(shop["id"], self.user, day)
        ways = {k: int(v["net_paise"]) for k, v in got["payments"].items() if v["net_paise"]}
        return {**got, "cash": ways.get("cash", 0), "ways": ways}

    def _today_words(self, shop: dict[str, Any]) -> str:
        if not self._may(shop, "reports|day_close"):
            return "TODAY: the count of the day is not allowed"
        d = self._count(shop, self.now().date().isoformat())
        if not d["invoices"] and not d["ways"] and not d["credit_notes"]:
            out = "TODAY: no bills made yet, nothing sold"
        else:
            out = f"TODAY: {d['invoices']} bills, sold {rupees(d['sales_paise'])}; money that came in today: " + (
                ", ".join(f"{k} {'minus ' if v < 0 else ''}{rupees(v)}" for k, v in d["ways"].items()) or "nothing")
            out += f"; goods taken back {rupees(d['credit_notes_paise'])}" if d["credit_notes"] else ""
            out += f"; {d['cancelled']} bills cancelled" if d["cancelled"] else ""
        if d["unpaid"]["count"]:
            out += f"; goods given but money not in: {d['unpaid']['count']} ({rupees(d['unpaid']['paise'])})"
        c = d["closed"]
        return out + (f"; the day is CLOSED, cash counted {rupees(c['counted_cash_paise'])}" if c else "; the day is not closed yet")

    def _orders_words(self, shop: dict[str, Any]) -> str:
        if self.front is None or not self._may(shop, "tables|kitchen|sell|deliver"):
            return "ORDERS: not allowed"
        rows = self.front.orders(shop["id"], self.user)["orders"]
        if not rows:
            return "ORDERS: none running"
        names = {p["id"]: p.get("name_te") or p["name"] for p in self._products(shop)}
        out = [f"ORDERS running, newest first: {len(rows)}"]
        for o in rows[:MAX_ORDERS]:
            row = {"id": _id("o", o["id"]), "shop": shop, "order": o["id"], "kind": o["kind"], "stage": o["stage"], "print": bool(o.get("print")),
                   "name": o["customer_name"] or o["table_name"] or "customer", "goods": [{**i, "name": names.get(i["product_id"], i["name"]), "also": i["name"]} for i in o["items"] if i["status"] != "unavailable"],
                   "who": o["assignee"] or ""}
            self.orders[row["id"]] = row
            bill = o.get("invoice") or {}
            money = rupees(bill.get("total_paise") or o["estimate_paise"]) + (
                "" if not bill else ", paid" if not bill["balance_paise"] else f", {rupees(bill['balance_paise'])} still to come")
            out.append(f"  {row['id']}: {row['name']}" + (f", table {o['table_name']}" if o["table_name"] else "") + f", {KIND.get(o['kind'], o['kind'])}: "
                       + ", ".join(f"{i['qty']:g} {i['name']}" for i in row["goods"][:12]) + f"; {money}; {STAGE.get(o['stage'], o['stage'])}"
                       + (f"; taken by {row['who']}" if row["who"] else "") + self._ago(o["placed_at"]))
        return "\n".join(out)

    def _ago(self, at: Any) -> str:
        try:
            minutes = int((self.now() - datetime.fromisoformat(str(at))).total_seconds() // 60)
        except (TypeError, ValueError):
            return ""
        return f"; came {minutes} minutes ago" if 0 <= minutes < 120 else ""

    def _dues_words(self, shop: dict[str, Any]) -> str:
        if not self._may(shop, "collect"):
            return "DUES: not allowed"
        found = self.bills.due_bills(shop["id"], self.user)
        dates: dict[str, str] = {}
        try:
            if self._may(shop, "sell"):
                with self.store._connect() as conn:
                    for r in conn.execute("SELECT invoice_id, promised_date FROM pos_due_followups WHERE business_id = ?", (shop["id"],)):
                        dates[r["invoice_id"]] = r["promised_date"] or ""
        except sqlite3.Error:
            pass
        grouped: dict[str, dict[str, Any]] = {}
        for b in found:
            if int(b.get("due_paise") or 0) <= 0 or b.get("status") == "cancelled":
                continue
            name, last4 = (b.get("customer_name") or "").strip(), b.get("customer_phone_last4") or ""
            key = f"{name.lower()}|{last4}" if name or last4 else b["id"]
            p = grouped.setdefault(key, {"id": _id("d", shop["id"], key), "shop": shop, "name": name, "last4": last4, "due": 0, "bills": []})
            p["due"] += int(b["due_paise"])
            p["bills"].append({"id": b["id"], "due": int(b["due_paise"]), "date": b.get("local_date") or "", "number": b.get("number") or "",
                               "pay_by": dates.get(b["id"], "")})
        rows = sorted(grouped.values(), key=lambda p: -p["due"])
        if not rows:
            return "DUES: nobody owes anything"
        out = [f"DUES: {len(rows)} people owe {rupees(sum(p['due'] for p in rows))} in all"]
        for p in rows[:MAX_PEOPLE]:
            p["bills"].sort(key=lambda b: (b["date"], b["number"]))
            self.people[p["id"]] = p
            pay_by = min((b["pay_by"] for b in p["bills"] if b["pay_by"]), default="")
            out.append(f"  {p['id']}: {p['name'] or 'no name (bill ' + p['bills'][0]['number'] + ')'}"
                       + (f", phone ending {p['last4']}" if p["last4"] else "") + f", owes {rupees(p['due'])}, {len(p['bills'])} bill(s), "
                       f"oldest {p['bills'][0]['date']}" + (f", will pay by {pay_by}" if pay_by else ""))
        if len(rows) > MAX_PEOPLE:
            out.append(f"  and {len(rows) - MAX_PEOPLE} more people with smaller dues")
        return "\n".join(out)

    def _keep_item(self, shop: dict[str, Any], row: dict[str, Any]) -> dict[str, Any]:
        item = {"id": _id("i", shop["id"], row["id"]), "shop": shop, "product": row["id"], "name": row.get("name_te") or row["name"],
                "also": row["name"] if row.get("name_te") and row["name_te"] != row["name"] else "", "unit": row.get("unit") or "",
                "stock": int(row.get("stock_milli") or 0), "low": int(row.get("low_stock_milli") or 0),
                "tracked": bool(row.get("track_stock")), "batches": bool(row.get("track_batches")),
                "price": 0 if row.get("buy_only") or row.get("ask_price") else int(row.get("price_paise") or 0), "rates": bool(row.get("tiers")), "no": row.get("item_no") or 0}
        self.items[item["id"]] = item
        return item

    @staticmethod
    def _item_line(i: dict[str, Any]) -> str:
        name = i["name"] + (f" / {i['also']}" if i["also"] else "") + (f" [no {i['no']}]" if i.get("no") else "")
        name += f" ({rupees(i['price'])} a {i['unit'] or 'piece'})" if i["price"] else " (no price set)"
        if not i["tracked"]:
            return f"  {i['id']}: {name}: stock is not counted for it"
        low = " LOW" if i["low"] > 0 and i["stock"] <= i["low"] else (" NONE LEFT" if i["stock"] <= 0 else "")
        return f"  {i['id']}: {name}: {amount(i['stock'], i['unit'] or 'piece')}{low}"

    def _products(self, shop: dict[str, Any]) -> list[dict[str, Any]]:
        if "_rows" not in shop:
            shop["_rows"] = self.store.products(shop["id"], self.user)
        return shop["_rows"]

    def _stock_words(self, shop: dict[str, Any]) -> str:
        rows = self._products(shop)
        if not rows:
            return "STOCK: no items in this shop yet"
        note = ("" if self._may(shop, "stock") else " (this person may look, changing stock is not allowed)") + (
            "" if self._may(shop, "products") else " (changing prices is not allowed)")
        if len(rows) <= ALL_ITEMS:
            return "\n".join([f"STOCK AND PRICES{note}:"] + [self._item_line(self._keep_item(shop, r)) for r in rows])
        low = [r for r in rows if r.get("track_stock") and int(r.get("stock_milli") or 0) <= int(r.get("low_stock_milli") or 0)][:20]
        return "\n".join([f"STOCK{note}: {len(rows)} items, use find_items for a name. Running low or none left:"]
                         + ([self._item_line(self._keep_item(shop, r)) for r in low] or ["  nothing"]))

    def _staff_words(self, shop: dict[str, Any]) -> str:
        if not self._may(shop, "members"):
            return "STAFF: not allowed"
        people = self.att.today(shop["id"], self.user)["people"]
        if not people:
            return "STAFF: no workers added in this shop yet"
        out = ["STAFF, today:"]
        for p in people:
            row = {"id": _id("s", shop["id"], p["ref"]), "shop": shop, "ref": p["ref"], "name": p["name"] or f"...{p['ref']}"}
            self.staff[row["id"]] = row
            mark = (p["today"] or {}).get("status")
            late = (p["today"] or {}).get("late_min") or 0
            out.append(f"  {row['id']}: {row['name']} ({p['role']}): {STATUS[mark][2] if mark in STATUS else 'not marked yet'}"
                       + (f", {late} minutes late" if late else ""))
        return "\n".join(out)

    def find_items(self, names: Any) -> str:
        out = []
        for name in [str(n)[:60] for n in (names or [])][:12]:
            said = sounds(name)
            hits = []
            for shop in self.shops:
                for r in self._products(shop):
                    label = f"{r['name']} {r.get('name_te') or ''}"
                    score = sum(any(same(have, s) for have in sounds(label)) for s in said)
                    if score or name.casefold() in label.casefold():
                        hits.append((score, shop, r))
            hits.sort(key=lambda h: -h[0])
            out += [f"{name}:"] + ([f"{self._item_line(self._keep_item(shop, r))} (shop {shop['name']})" for _, shop, r in hits[:6]]
                                   or ["  no such item in the shop"])
        return "\n".join(out)

    def bills_of(self, given: dict[str, Any]) -> str:
        """Old bills as words: the days, customer or number asked for, across the shops."""
        first, last = (str(given.get(k) or "")[:10] for k in ("date_from", "date_to"))
        for day in (first, last):
            if day and not re.fullmatch(r"\d{4}-\d{2}-\d{2}", day):
                raise ToolError("Dates must be YYYY-MM-DD.")
        who, number, out = sounds(str(given.get("customer") or "")[:60]), str(given.get("number") or "").strip()[:20], []
        for shop in self.shops:
            if not self._may(shop, "sell|return|cancel|reports"):
                out.append(f"SHOP {shop['name']}: bills not allowed")
                continue
            got = self.bills.history(shop["id"], self.user, date_from=first, date_to=last, query=number, limit=1000, sums=not who)
            rows = [b for b in got["bills"] if not who or all(any(same(have, w) for have in sounds(b["customer_name"])) for w in who)]
            good = [b for b in rows if b["status"] == "issued"]
            made, gone = len(good), len(rows) - len(good)
            in_all, unpaid, came = sum(b["total_paise"] for b in good), sum(b["due_paise"] for b in good), got["totals"]
            if got.get("sums"):  # over every bill of these days, also when only the newest 1000 are read
                kinds, came = got["sums"]["kinds"], got["sums"]["totals"]
                gone = kinds["cancelled"]["count"]
                made, in_all, unpaid = kinds["all"]["count"] - gone, kinds["all"]["total_paise"], kinds["due"]["total_paise"]
            head = f"SHOP {shop['name']}: {made} bills" + (f", {gone} cancelled" if gone else "")
            if self._may(shop, "reports") or who or number:
                head += f", in all {rupees(in_all)}, of it not paid yet {rupees(unpaid)}"
                if not who and not number:
                    head += "; came by: " + (", ".join(f"{k} {rupees(v)}" for k, v in came.items() if v and k != "due") or "nothing")
            else:
                head += "; the total is not allowed for this person"
            cut = "" if not got.get("more") else " (the sums are of all; only the newest 1000 are listed below)" if got.get("sums") else " (only the newest 1000 bills were read)"
            out.append(head + cut)
            for b in rows[:MAX_BILLS]:
                line = (f"  bill {b['number']}, {b['local_date']}, {b['customer_name'] or 'no name'}, {rupees(b['total_paise'])}"
                        + (", CANCELLED" if b["status"] != "issued" else f", {rupees(b['due_paise'])} not paid" if b["due_paise"] else ", paid"))
                if len(rows) <= 5:
                    lines = self.store.invoice(shop["id"], self.user, b["id"])["lines"]
                    line += ": " + ", ".join(f"{amount(l['qty_milli'], l['unit'])} {l['name']}" for l in lines[:15])
                out.append(line)
            older = (made + gone if got.get("sums") else len(rows)) - MAX_BILLS
            if older > 0:
                out.append(f"  and {older} older ones")
        return "\n".join(out)

    def _photo_words(self, shop: dict[str, Any]) -> str:
        if self.buys is None or not self._may(shop, "purchases"):
            return "BOUGHT BILLS: not allowed"
        out = []
        for ref, row in self.photos.items():
            if row["shop"] != shop["id"]:
                continue
            b = row["bill"]
            goods = "; ".join(f"{amount(l['qty_milli'] or 0, l['unit']) if l['qty_milli'] else 'how much is not readable'} {l['name']} at "
                              + (rupees(l["cost_paise"]) if l["cost_paise"] is not None else "a cost that is not readable") for l in b["lines"][:40])
            out.append(f"  {ref}: read {row['at'][:16].replace('T', ' ')}, {'ALREADY SAVED (see `bought_bills`)' if row['entered'] else 'NOT ENTERED YET'}, from {b.get('supplier_name') or 'nobody readable'}, bill number {b.get('bill_no') or 'none'}, "
                       f"date {b.get('bill_date') or 'none'}, total {rupees(b['total_paise']) if b.get('total_paise') else 'not readable'}: {goods}")
        return "BOUGHT BILLS READ FROM A PHOTO, newest first:\n" + "\n".join(out) if out else "BOUGHT BILLS READ FROM A PHOTO: none waits"

    def bought(self, given: dict[str, Any]) -> str:
        """The saved bills of goods the shop bought, as words."""
        who, number, out = sounds(str(given.get("supplier") or "")[:60]), str(given.get("number") or "").strip().casefold(), []
        first, last = (str(given.get(k) or "")[:10] for k in ("date_from", "date_to"))
        for shop in self.shops:
            if self.buys is None or not self._may(shop, "purchases"):
                out.append(f"SHOP {shop['name']}: bought bills not allowed")
                continue
            rows = [p for p in self.buys.purchases.purchases(shop["id"], self.user)
                    if (not who or all(any(same(have, w) for have in sounds(p["supplier_name"])) for w in who))
                    and (not number or number == p["supplier_bill_no"].casefold()) and (not first or p["bill_date"] >= first) and (not last or p["bill_date"] <= last)]
            good = [p for p in rows if p["status"] == "recorded"]
            out.append(f"SHOP {shop['name']}: {len(good)} bills of bought goods saved" + (f", in all {rupees(sum(p['total_paise'] for p in good))}" if good else ""))
            for p in rows[:MAX_BILLS]:
                line = f"  from {p['supplier_name']}, bill {p['supplier_bill_no']}, {p['bill_date']}, {rupees(p['total_paise'])}" + ("" if p["status"] == "recorded" else ", CANCELLED")
                if len(rows) <= 5:
                    line += ": " + ", ".join(f"{amount(l['qty_milli'], '')} {l['name']} at {rupees(l['cost_paise'])}" for l in
                                             self.buys.purchases.purchase(shop["id"], self.user, p["id"])["lines"][:20])
                out.append(line)
            if len(rows) > MAX_BILLS:
                out.append(f"  and {len(rows) - MAX_BILLS} older ones")
        return "\n".join(out)

    def _check_purchase(self, shop: dict[str, Any], change: dict[str, Any], today: Any) -> dict[str, Any]:
        """A supplier's bill, from a photo read before or from what they said, with the figures worked out here."""
        if self.buys is None or not self._may(shop, "purchases"):
            raise ToolError("This person's role may not enter bought bills.")
        ref = str(change.get("photo") or "")
        photo = self.photos.get(ref)
        if ref and photo is None:
            raise ToolError(f"{ref} is not a bill read from a photo that still waits. Use what they told you, or `bought_bills` to see whether it is saved.")
        read = photo["bill"] if photo else {}
        printed = {self._plain(l["name"]): l for l in read.get("lines") or []}
        given = [g for g in change.get("bought") or [] if isinstance(g, dict)]
        rows = [{"name": g.get("name"), "unit": g.get("unit"), "milli": _milli(g.get("qty")), "cost": _milli(g.get("rupees")) // 10 if g.get("rupees") is not None else None,
                 "all": _milli(g.get("line_rupees")) // 10 if g.get("line_rupees") is not None else None, "gst": g.get("gst"),
                 "was": printed.get(self._plain(g.get("name"))) or {}} for g in given] or [
                {"name": l["name"], "unit": l["unit"], "milli": int(l["qty_milli"] or 0), "cost": l["cost_paise"], "all": None, "gst": None, "was": l} for l in read.get("lines") or []]
        if not rows:
            raise ToolError("What was bought, how much, and at what cost? Ask them.")
        supplier = " ".join(str(change.get("name") or read.get("supplier_name") or "").split())[:80]
        if not supplier:
            raise ToolError("From whom was it bought? Ask them.")
        info = {**(read.get("supplier") or {}), "name": supplier} if self._plain(supplier) == self._plain(read.get("supplier_name")) else {"name": supplier}
        known = next((x for x in self.buys.purchases.suppliers(shop["id"], self.user) if (info.get("gstin") and x.get("gstin") == info["gstin"])
                      or self._plain(x["name"]) == self._plain(supplier)), None)
        taxed = bool((known or info).get("gstin"))
        have = {self._plain(n): p for p in reversed(self._products(shop)) for n in (p["name"], p.get("name_te")) if n}
        lines, total = [], 0
        for g in rows:
            name = " ".join(str(g["name"] or "").split())[:80]
            if len(self._plain(name)) < 2:
                raise ToolError("Give the name of every thing bought.")
            if g["milli"] <= 0:
                raise ToolError(f"How much {name} was bought? Ask them.")
            cost = g["cost"] if g["cost"] is not None else int(round(g["all"] * 1000 / g["milli"])) if g["all"] else g["was"].get("cost_paise")
            if cost is None or cost < 0:
                raise ToolError(f"At what cost was {name} bought? Ask them.")
            # "పాలు / Milk packet (₹24)" = the item exactly as the records write it, never a new item beside it (real model 2026-12-30).
            both = [have.get(self._plain(part)) for part in re.sub(r"\s*(?:\(₹[^)]*\)|\[no [^\]]*\])", "", name).split(" / ")]
            p = have.get(self._plain(name)) or (both[0] if both[0] and all(x is both[0] for x in both) else None)
            unit = p["unit"] if p else str(g["unit"] or g["was"].get("unit") or "pcs")
            if p and g["unit"] and g["unit"] != p["unit"]:
                raise ToolError(f"{name} is counted in {p['unit']} in this shop: give qty and rupees for one {p['unit']}.")
            rate = int(round(float(g["gst"]) * 100)) if g["gst"] is not None else int(p.get("rate_bp") or 0) if p else int(g["was"].get("rate_bp") or 0)
            if rate not in self._gst_rates():
                raise ToolError("There is no such GST rate. Ask them.")
            if taxed and g["gst"] is None and not p and (not g["was"] or "rate_bp" in (g["was"].get("ask") or [])):
                raise ToolError(f"{supplier} charges GST: how many percent on {name}? Ask them, never guess it.")
            sum_ = int(round(g["milli"] * cost / 1000))
            total += sum_ + (int(round(sum_ * rate / 10000)) if taxed else 0)
            lines.append({"product_id": p["id"] if p else None, "name": (p.get("name_te") or p["name"]) if p else name, "unit": unit, "qty_milli": g["milli"], "cost_paise": cost,
                          "rate_bp": rate, "tracked": bool(p.get("track_stock")) if p else True, "new": p is None,
                          **{k: g["was"][k] for k in ("batch_no", "expiry_date") if g["was"].get(k)}, **({"price_paise": g["was"]["mrp_paise"]} if p is None and g["was"].get("mrp_paise") else {})})
        said = _milli(change.get("rupees")) // 10 if change.get("rupees") is not None else 0 if given else int(read.get("total_paise") or 0)
        close = bool(said) and abs(said - total) <= TOLERANCE_PAISE
        day = str(change.get("date") or read.get("bill_date") or "")
        day = self._day(day, today, future=False) if day else today.isoformat()
        number = " ".join(str(change.get("number") or read.get("bill_no") or "").split())[:40]
        seen = {p["supplier_bill_no"] for p in self.buys.purchases.purchases(shop["id"], self.user, known["id"]) if p["status"] == "recorded"} if known else set()
        if number and number in seen:
            raise ToolError(f"Bill {number} of {supplier} is ALREADY SAVED in the shop's bought bills. Tell them that; nothing more to enter.")
        slip, again = number, False
        if not number:  # a slip without a number gets one from what is on it: the same goods twice are seen
            mark = hashlib.sha1(json.dumps([day, *[[self._plain(l["name"]), l["qty_milli"], l["cost_paise"]] for l in lines]], ensure_ascii=False).encode()).hexdigest()[:6].upper()
            slip = f"SLIP-{day[8:]}{day[5:7]}-{mark}"
            again = slip in seen
            if again and photo and photo["entered"]:
                raise ToolError(f"This bill of {supplier} is ALREADY SAVED in the shop's bought bills. Tell them that; nothing more to enter.")
            slip = next(x for x in (slip, *(f"{slip}-{n}" for n in range(2, 300))) if x not in seen)
        return {"name": supplier, "supplier": info, "supplier_id": known["id"] if known else None, "goods": lines, "total": said if close else total, "printed": said if said and not close else 0,
                "exact": said if close else None, "date": day, "number": slip, "slip": not number, "again": again, "photo": photo["id"] if photo else ""}

    @staticmethod
    def _plain(name: Any) -> str:
        return re.sub(r"[\W_]+", "", str(name or "").casefold())

    def _check_unbuy(self, shop: dict[str, Any], change: dict[str, Any], _today: Any) -> dict[str, Any]:
        if self.buys is None or not self._may(shop, "purchases"):
            raise ToolError("This person's role may not cancel bought bills.")
        number, who = str(change.get("number") or "").strip().casefold(), sounds(str(change.get("name") or "")[:60])
        rows = [p for p in self.buys.purchases.purchases(shop["id"], self.user) if p["status"] == "recorded" and number and p["supplier_bill_no"].casefold() == number
                and (not who or all(any(same(have, w) for have in sounds(p["supplier_name"])) for w in who))]
        if not rows:
            raise ToolError("No saved bought bill with that number. Use `bought_bills` to see the numbers.")
        if len(rows) > 1:
            raise ToolError("Two suppliers have that number: " + ", ".join(p["supplier_name"] for p in rows) + ". Ask which one.")
        return {"name": rows[0]["supplier_name"], "number": rows[0]["supplier_bill_no"], "purchase": rows[0]["id"], "total": rows[0]["total_paise"], "reason": str(change.get("reason") or "").strip()[:120]}

    def salaries(self, month: Any) -> str:
        month, out = str(month or "")[:7], []
        for shop in self.shops:
            if not self._may(shop, "members"):
                continue
            got = self.att.team_salary(shop["id"], self.user, month)
            out.append(f"SHOP {shop['name']}, month {got['month']}:")
            for p in got["people"]:
                s, c, set_ = p["salary"], p["counts"], p["salary"]["set"]
                out.append(f"  {_id('s', shop['id'], p['ref'])}: {p['name']}: " + (
                    f"salary {rupees(p['pay']['salary_paise'])} a {p['pay']['salary_kind']}, {s['days']:g} days counted, earned {rupees(s['base_paise'] + s['ot_paise'])}"
                    if set_ else f"salary amount is not set, {c['present'] + c['half'] * 0.5:g} days worked")
                    + (f", bonus {rupees(s['bonus_paise'])}" if s["bonus_paise"] else "") + f", advance taken {rupees(s['advance_paise'])}"
                    + (f", ALREADY GIVEN {rupees(p['paid']['amount_paise'])}" if p["paid"] else "" if not set_ else
                       f", to give {rupees(s['net_paise'])}" if s["net_paise"] >= 0 else f", took {rupees(s['net_paise'])} more than earned"))
            if not got["people"]:
                out.append("  no workers added yet")
        return "\n".join(out) or "Salaries are not allowed for this person."

    def _gst(self, shop: dict[str, Any], month: Any) -> tuple[str, dict[str, Any]]:
        """The month and its GST figures, summed."""
        now = self.now().strftime("%Y-%m")
        month = str(month or "")[:7] or now
        if not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", month) or month > now:
            raise ToolError("The month must be YYYY-MM and not a coming one.")
        g = self.store.gst_summary(shop["id"], self.user, f"{month}-01", f"{month}-31")
        total = {k: g["b2b"][k] + g["b2c"][k] for k in ("taxable_paise", "cgst_paise", "sgst_paise", "igst_paise", "cess_paise")}
        return month, {**g, "total": total, "gst": sum(v for k, v in total.items() if k != "taxable_paise")}

    def gst(self, month: Any) -> str:
        out = []
        for shop in self.shops:
            if not self._may(shop, "reports"):
                out.append(f"SHOP {shop['name']}: GST not allowed for this person")
                continue
            month_, g = self._gst(shop, month)
            t = g["total"]
            if not g["register"]:
                out.append(f"SHOP {shop['name']}, {month_}: no bills")
                continue
            out.append(f"SHOP {shop['name']}, {month_}: {len(g['register'])} bills, sales before GST {rupees(t['taxable_paise'])}, GST in all {rupees(g['gst'])} "
                       f"(CGST {rupees(t['cgst_paise'])}, SGST {rupees(t['sgst_paise'])}, IGST {rupees(t['igst_paise'])}, cess {rupees(t['cess_paise'])}); "
                       + "; ".join(f"at {r['rate_bp'] / 100:g}%: sales {rupees(r['taxable_paise'])}, GST "
                                   f"{rupees(r['cgst_paise'] + r['sgst_paise'] + r['igst_paise'])}" for r in g["by_rate"]))
        return "\n".join(out + ["Only GST on SALES as billed here; GST on what the shop bought is not taken off. The accountant checks it before filing."])

    def gst_message(self, ref: Any, month: Any, language: str) -> str:
        """The figures ready for the owner's own WhatsApp; nothing is sent from here."""
        may = [s for s in self.shops if self._may(s, "reports")]
        shop = self.shop_ids.get(str(ref or "")) or next((s for s in may if s["id"] == self.in_view), may[0] if len(may) == 1 else None)
        if shop is None:
            raise ToolError("Which shop? Ask them.")
        if shop not in may:
            raise ToolError("This person's role may not see GST.")
        month_, g = self._gst(shop, month)
        if not g["register"]:
            raise ToolError(f"{shop['name']} has no bills in {month_}: tell them there is nothing to send.")
        t = g["total"]
        text = "\n".join([f"{shop['name']} - GST on sales, {month_[5:]}/{month_[:4]}", f"Bills: {len(g['register'])}", f"Taxable: {rupees(t['taxable_paise'])}",
                          f"CGST: {rupees(t['cgst_paise'])}", f"SGST: {rupees(t['sgst_paise'])}", f"IGST: {rupees(t['igst_paise'])}", f"Cess: {rupees(t['cess_paise'])}",
                          *[f"{r['rate_bp'] / 100:g}%: {rupees(r['taxable_paise'])}" for r in g["by_rate"]], f"GST total: {rupees(g['gst'])}"])
        words = (("GST లెక్క సిద్ధం. కింద నొక్కితే WhatsApp తెరుచుకుంటుంది, ఎవరికి పంపాలో మీరే ఎంచుకోండి.", "WhatsApp తెరువు"),
                 ("GST का हिसाब तैयार है। नीचे दबाएँ, WhatsApp खुलेगा, किसे भेजना है आप चुनें।", "WhatsApp खोलें"),
                 ("The GST figures are ready. Tap below: WhatsApp opens and you choose who gets them.", "Open WhatsApp"))[_at(language)]
        return f"{words[0]}\n[{words[1]}](https://wa.me/?text={quote(text)})"

    def in_hand(self, given: dict[str, Any]) -> str:
        """One online order as sums in words (sell_price.py does them); reads only."""
        ref = str(given.get("id") or "")
        i = self.items.get(ref)
        shop = i["shop"] if i else self.shop_ids.get(ref) or next((s for s in self.shops if s["id"] == self.in_view), self.shops[0] if len(self.shops) == 1 else None)
        if shop is None or (ref and not i and ref not in self.shop_ids):
            raise ToolError("Give the id of the item, or of the shop. Several shops and none named: ask which one.")
        if not self._may(shop, "products"):
            raise ToolError("This person's role may not see the shop's margins: the owner can allow it.")

        def number(key: str, low: float, high: float) -> Optional[float]:
            if given.get(key) is None:
                return None
            try:
                value = float(re.sub(r"[₹%,\s]", "", str(given[key])))
            except ValueError:
                value = math.nan
            if not low <= value <= high:  # also false for nan
                raise ToolError(f"{key} cannot be {str(given[key])[:20]}: ask them.")
            return value

        def money(key: str) -> Optional[int]:
            value = number(key, 0, sell_price.MAX_PAISE / 100)
            return None if value is None else _milli(value) // 10

        row = next((p for p in self._products(shop) if i and p["id"] == i["product"]), {})
        taxable, said_gst, qty = row.get("category", "taxable") == "taxable", number("gst", 0, 40), number("qty", 0.001, 100_000)
        rate = round(said_gst * 100) if said_gst is not None else int(row.get("rate_bp") or 0) if taxable else 0
        cess = int(row.get("cess_bp") or 0) if taxable else 0
        if rate not in pos_tax.ALLOWED_RATES_BP:
            raise ToolError(f"{rate / 100:g}% is not a GST rate: ask them.")
        app_percent = number("app_percent", 0, 50)
        regular = shop.get("registration_type") == "regular"
        price = money("rupees")
        if price is None and i and i["price"] and given.get("keep_rupees") is None:
            price = pos_tax.line_tax(qty_milli=_milli(1 if qty is None else qty), unit_price_paise=int(row.get("online_price_paise") or i["price"]), rate_bp=rate, cess_bp=cess,
                                     price_includes_tax=bool(row.get("price_includes_tax", 1)), collect_tax=regular)["total_paise"]
        parts = {"template": str(shop.get("template") or ""), "registration": str(shop.get("registration_type") or ""), "rate_bp": rate, "cess_bp": cess, "packed": bool(row) and (not taxable or rate > 500), "discount": money("discount_rupees") or 0,
                 "delivery": money("delivery_rupees"), "packing": money("packing_rupees"), "cost": money("cost_rupees")}
        keep, out = money("keep_rupees"), []
        try:
            if keep is not None:
                if parts["cost"] is None:
                    raise ToolError("To find the price, what it costs them is needed: ask only that.")
                got = sell_price.price_for(keep, **parts)
                if got is None:
                    raise ToolError("No price can keep that much: tell them.")
                out.append(f"To keep {rupees(keep)} the price must be {rupees(got['price'])}.")
            elif price:
                got = sell_price.in_hand(price=price, **parts)
            else:
                raise ToolError("At what price? Ask only that.")
        except ValueError:
            raise ToolError("One of these amounts cannot be right (the discount must be less than the price): ask them.") from None
        by = {"askodox": "ASKODOX must pay it to the government for restaurant food, so it is cut from the sale",
              "seller": "the shop keeper pays it with his own GST return", "nobody": ""}[got["gst_by"]]
        out += [f"ESTIMATE of one online order{' of ' + i['name'] if i else ''}: price {rupees(got['price'])}, everything is inside it."
                + (f" Taken off for the customer {rupees(got['discount'])}, the customer pays {rupees(got['paid'])}." if got["discount"] else " The customer pays that and nothing more."),
                f"  GST {got['rate_bp'] / 100:g}% inside it: {rupees(got['gst'])} ({by})" if got["gst"] else
                "  GST: none on this item" if got["gst_by"] == "seller" and (not taxable or said_gst == 0) else
                "  GST: NOT COUNTED, its GST rate is not in the books" if got["gst_by"] == "seller" else
                "  GST: nothing is cut, this shop is not one that adds GST to its sales",
                f"  payment company's fee, about {rupees(got['fee'])}", "  ASKODOX commission: none"]
        out += [f"  {name}: {rupees(got[key])}" for key, name in (("delivery", "delivery"), ("packing", "packing")) if got[key] is not None]
        left = {"gst": "its GST rate (the hand gets less by it)", "delivery": "delivery", "packing": "packing", "cost": "what it costs them"}
        missing = (["gst"] if got["gst_by"] == "seller" and not got["rate_bp"] and taxable and said_gst is None else []) + got["missing"]
        out.append(f"TOTAL CUT {rupees(got['cut'])}. REACHES THE HAND: {self._signed(got['hand'])}" + (f"; after its cost {rupees(got['cost'])}: " + (
            f"PROFIT {rupees(got['profit'])}" if got["profit"] >= 0 else f"LOSS {rupees(got['profit'])}") if got["cost"] is not None else ""))
        if got["profit"] is not None and got["profit"] < 0 and (even := sell_price.price_for(0, **parts)):
            out.append(f"No loss from a price of {rupees(even['price'])}.")
        if missing:
            out.append("NOT TOLD, so not counted: " + ", ".join(left[k] for k in missing))
        here = sell_price.pickup(price=got["price"], **parts)
        out.append(f"IF THE CUSTOMER COMES TO THE SHOP AND PAYS CASH: no delivery and no payment fee, at the same price {self._signed(here['hand'])} reaches the hand, {rupees(here['more'])} more. "
                   f"They can take up to {rupees(here['off'])} off for such a customer and still have what the online order leaves; half of it each is fair to both"
                   + ("" if got["delivery"] is not None else " (more once the delivery cost is told)")
                   + ("; the food GST has to be given to ASKODOX all the same" if got["gst_by"] == "askodox" else "") + ".")
        if got["gst_by"] == "askodox":
            other = sell_price.big_app(price=got["paid"], packing=got["packing"], cost=got["cost"], percent=app_percent)
            out.append(f"Another food app, ONLY AN ESTIMATE, if it takes {other['percent']:g}% and 18% GST on that: it takes {rupees(other['taken'])}, reaches the hand {self._signed(other['hand'])}"
                       + (f", after its cost {self._signed(other['profit'])}" if other["profit"] is not None else "") + "; there the customer pays delivery, fees and GST on top")
        out.append("Paying online through ASKODOX is not open to every shop yet: these are the sums for when it is.")
        told = "\n".join(out)
        whole = sorted({round(n) for n in _figures(told) if n != int(n)})  # said to a person: "about 147"
        return told + ("\nIn whole rupees, better to say: " + ", ".join(f"₹{n}" for n in whole) if whole else "")

    @staticmethod
    def _signed(paise: int) -> str:
        return ("minus " if paise < 0 else "") + rupees(paise)

    def month_of(self, ref: Any, month: Any) -> str:
        who = self.staff.get(str(ref))
        if who is None:
            raise ToolError("Unknown id. Use the ids of STAFF.")
        got = self.att.month(who["shop"]["id"], self.user, who["ref"], str(month or "")[:7])
        return json.dumps({k: got[k] for k in ("month", "counts") if k in got}, ensure_ascii=False)

    def check(self, change: dict[str, Any], language: str = "te") -> dict[str, Any]:
        """One proposed change with its real target and exact figures, or ToolError."""
        kind, ref = str(change.get("kind") or ""), str(change.get("id") or "")
        today = self.now().date()
        if kind in ("due_paid", "due_date"):
            p = self.people.get(ref)
            if p is None:
                raise ToolError(f"{ref} is not in DUES. A person who is not there owes nothing: say so.")
            base = {"kind": kind, "business": p["shop"]["id"], "name": p["name"] or p["bills"][0]["number"], "bills": [b["id"] for b in p["bills"]]}
            if kind == "due_paid":
                paise = _milli(change.get("rupees")) // 10 if change.get("rupees") is not None else p["due"]
                if paise <= 0:
                    raise ToolError("The money must be more than zero.")
                if paise > p["due"]:
                    raise TooMuch(f"{base['name']} owes only {rupees(p['due'])}, less than what they said came. Propose that person alone.", paise,
                                  {**base, "paise": p["due"], "left": 0, "how": change.get("how") if change.get("how") in PAY else "cash"})
                return {**base, "paise": paise, "left": p["due"] - paise, "how": change.get("how") if change.get("how") in PAY else "cash"}
            if not self._may(p["shop"], "sell"):
                raise ToolError("This person's role may not change the pay date.")
            given = change.get("date") or next((v for v in change.values() if re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(v))), "")
            if not given:
                raise ToolError("Give the day in `date`, as YYYY-MM-DD from THE COMING DAYS.")
            return {**base, "date": self._day(given, today, future=True)}
        if kind in ("stock_in", "stock_count", "stock_waste"):
            i = self.items.get(ref)
            if i is None:
                raise ToolError(f"{ref} is not a known item. Use find_items, or say it is not in the shop's items.")
            if not self._may(i["shop"], "stock"):
                raise ToolError("This person's role may not change stock.")
            if not i["tracked"]:
                raise ToolError(f"Stock is not counted for {i['name']}: tell them.")
            if i["batches"]:
                raise ToolError(f"{i['name']} is kept by batch and expiry date, which cannot be entered in the talk yet: tell them.")
            milli = _milli(change.get("qty"))
            if milli < 0 or (milli == 0 and kind != "stock_count"):
                raise ToolError("How much? Ask them.")
            after = milli if kind == "stock_count" else i["stock"] + (milli if kind == "stock_in" else -milli)
            return {"kind": kind, "business": i["shop"]["id"], "product": i["product"], "name": i["name"], "unit": i["unit"], "milli": milli,
                    "after": after, "reason": str(change.get("reason") or "")[:120]}
        if kind == "attendance":
            s = self.staff.get(ref)
            if s is None:
                raise ToolError(f"{ref} is not in STAFF: that worker is not added in the shop. Tell them.")
            if change.get("status") not in STATUS:
                raise ToolError("Did they come, not come, half day or leave? Ask.")
            day = self._day(change.get("date") or today.isoformat(), today, future=False)
            return {"kind": kind, "business": s["shop"]["id"], "ref": s["ref"], "name": s["name"], "status": change["status"], "date": day}
        if kind in ("price", "price_all"):
            return self._check_price(kind, ref, change)
        if kind in ("advance", "bonus", "salary_given", "salary_set"):
            return self._check_pay(kind, ref, change)
        if kind in ("bill", "bill_cancel", "item_new", "worker_new", "purchase", "purchase_cancel"):
            shop = self.shop_ids.get(ref)
            if shop is None:
                raise ToolError("Give the id beside the shop's name.")
            return {"kind": kind, "business": shop["id"], "shop": shop["name"] if len(self.shops) > 1 else "",
                    **{"bill": self._check_bill, "bill_cancel": self._check_cancel, "item_new": self._check_item, "worker_new": self._check_worker,
                       "purchase": self._check_purchase, "purchase_cancel": self._check_unbuy}[kind](shop, change, today),
                    **({"then_bill": True} if kind == "item_new" and change.get("then_bill") and self._may(shop, "sell") else {})}
        if kind == "day_close":
            return self._check_day(ref, change, today)
        if kind.startswith("order_"):
            return self._check_order(kind, ref, change)
        if kind in shop_reach.KINDS:
            return shop_reach.check(self, kind, change, language)
        if kind in runs_out.KINDS:
            return runs_out.check(self, kind, change)
        if kind in shop_eyes.KINDS:
            return shop_eyes.check(self, kind, change)
        raise ToolError("Unknown kind.")

    @staticmethod
    def _way(change: dict[str, Any]) -> tuple[str, float]:
        """The change said in words as (mode, value) of the bulk price rules."""
        for key, name in (("percent", "percent"), ("add_rupees", "rupees")):
            try:
                value = float(change.get(key) or 0)
            except (TypeError, ValueError):
                value = 0.0
            if value:
                return ("up_" if value > 0 else "down_") + name, abs(value)
        raise ToolError("What is the new price? Ask them.")

    def _check_price(self, kind: str, ref: str, change: dict[str, Any]) -> dict[str, Any]:
        if kind == "price_all":
            shop = self.shop_ids.get(ref)
            if shop is None:
                raise ToolError("Give the id beside the shop's name.")
            if not self._may(shop, "products"):
                raise ToolError("This person's role may not change prices.")
            mode, value = self._way(change)
            data = {"scope": "all", "mode": mode, "value": value, "round_paise": 100}
            lines = [x for x in pos_bulk_price.preview(self.store, shop["id"], self.user, data)["items"] if x["changes"]]
            names = {p["id"]: p.get("name_te") or p["name"] for p in self._products(shop)}
            if not lines:
                raise ToolError("No price would change.")
            return {"kind": kind, "business": shop["id"], "name": shop["name"], "data": data, "count": len(lines), "was": _marks(lines, "old_paise"),
                    "will": _marks(lines, "new_paise"), "sample": [[names.get(x["id"], x["name"]), x["old_paise"], x["new_paise"]] for x in lines[:3]]}
        i = self.items.get(ref)
        if i is None:
            raise ToolError(f"{ref} is not a known item. Use find_items, or say it is not in the shop's items.")
        if not self._may(i["shop"], "products"):
            raise ToolError("This person's role may not change prices.")
        if change.get("rupees") is not None:
            new = _milli(change["rupees"]) // 10
        elif not i["price"]:
            raise ToolError(f"{i['name']} has no price yet: ask the price itself.")
        else:
            new = pos_bulk_price.new_price(i["price"], *self._way(change), 100)
        if new <= 0:
            raise ToolError("The price must be more than zero.")
        if new == i["price"]:
            raise ToolError(f"{i['name']} is already {rupees(new)}: tell them.")
        return {"kind": kind, "business": i["shop"]["id"], "product": i["product"], "name": i["name"], "unit": i["unit"], "old": i["price"], "paise": new,
                "rates": i["rates"]}

    def _check_pay(self, kind: str, ref: str, change: dict[str, Any]) -> dict[str, Any]:
        s = self.staff.get(ref)
        if s is None:
            raise ToolError(f"{ref} is not in STAFF: that worker is not added in the shop. Tell them.")
        month = str(change.get("month") or "")[:7] or self.now().strftime("%Y-%m")
        if not re.fullmatch(r"\d{4}-(0[1-9]|1[0-2])", month) or month > self.now().strftime("%Y-%m"):
            raise ToolError("The month must be YYYY-MM and not a coming one.")
        base = {"kind": kind, "business": s["shop"]["id"], "ref": s["ref"], "name": s["name"], "month": month}
        paise = _milli(change.get("rupees")) // 10 if change.get("rupees") is not None else 0
        if kind == "salary_given":
            got = self.att.month(base["business"], self.user, s["ref"], month)
            net = int(got["salary"]["net_paise"])
            if got["paid"]:
                raise ToolError(f"The salary of {month} was already given to {s['name']}: {rupees(got['paid']['amount_paise'])}. Tell them.")
            if not got["salary"]["set"]:
                raise ToolError(f"How much {s['name']} gets a month is not in the books. Ask that amount; it is a salary_set first.")
            if net <= 0:
                raise ToolError(f"Nothing is left to give {s['name']} for {month}: advance taken {rupees(got['salary']['advance_paise'])}. Tell them.")
            if paise and paise != net:
                raise ToolError(f"The books say {rupees(net)} is to be given to {s['name']} for {month}, they said {rupees(paise)}. Tell them, and ask whether the "
                                "whole was given; a part is an advance.")
            return {**base, "paise": net}
        if paise <= 0:
            raise ToolError("How much money? Ask them.")
        if kind == "salary_set":
            return {**base, "paise": paise, "per": "day" if change.get("per") == "day" else "month"}
        return {**base, "paise": paise}

    def _check_bill(self, shop: dict[str, Any], change: dict[str, Any], today: Any) -> dict[str, Any]:
        if not self._may(shop, "sell"):
            raise ToolError("This person's role may not make bills.")
        lines: dict[tuple[str, Any], dict[str, Any]] = {}
        for g in [g for g in change.get("goods") or [] if isinstance(g, dict)]:
            i = self.items.get(str(g.get("id")))
            if i is None or i["shop"]["id"] != shop["id"]:
                raise ToolError(f"{g.get('id')} is not an item of {shop['name']}. Use find_items, or tell them it is not in the shop's items.")
            own = _milli(g.get("rupees")) // 10 if g.get("rupees") is not None else 0
            own = 0 if own == i["price"] else own
            if own <= 0 and not i["price"]:
                raise ToolError(f"{i['name']} has no fixed price: ask at what price it was sold.")
            milli = _milli(g.get("qty"))
            if g.get("worth") is not None and not milli:
                milli = int(round(_milli(g["worth"]) * 100 / (own or i["price"])))
            if milli <= 0:
                raise ToolError(f"How much {i['name']}? Ask them.")
            row = lines.setdefault((i["id"], own), {"item": i, "milli": 0, "own": own})
            row["milli"] += milli
        if not lines:
            raise ToolError("What was sold? Give the goods.")
        merged: dict[str, int] = {}
        for x in lines.values():
            merged[x["item"]["product"]] = merged.get(x["item"]["product"], 0) + x["milli"]
        with self.store._connect() as conn:  # the shop's own offers, as on the counter page
            off = self.store.order_discounts(conn, shop["id"], merged)
        rows = []
        for x in lines.values():
            i = x["item"]
            less = 0 if x["own"] else off.pop(i["product"], 0)
            rows.append({"product_id": i["product"], "qty_milli": x["milli"], **({"unit_price_paise": x["own"]} if x["own"] else {}),
                         **({"discount_paise": less} if less else {})})
        total = self.store.price_preview(shop["id"], self.user, {"lines": rows})["grand_total_paise"]
        if total <= 0:
            raise ToolError("The bill comes to nothing.")
        how = change.get("how") if change.get("how") in (*PAY, "due") else "cash"
        name = " ".join(str(change.get("name") or "").split())[:60]
        phone = re.sub(r"\D", "", str(change.get("phone") or ""))[-10:]
        paid = total
        customer, when, fresh = "", "", False
        if how == "due":
            paid = max(0, _milli(change.get("rupees")) // 10)
            if paid >= total:
                raise ToolError("They paid the whole bill: then it is not on credit.")
            if change.get("date"):
                when = self._day(change["date"], today, future=True)
            if not name:
                raise ToolError("On credit to whom? Ask the name.")
        if name:
            said = sounds(name)
            hits = [c for c in self.store.customers(shop["id"], self.user) if (phone and str(c.get("phone") or "")[-10:] == phone) or (
                not phone and said and all(any(same(have, w) for have in sounds(c["name"])) for w in said))]
            exact = [c for c in hits if c["name"].strip().casefold() == name.casefold()]
            hits = exact if len(exact) == 1 else hits
            if len(hits) > 1 and how == "due":
                raise ToolError("Which one? " + "; ".join(f"{c['name']} (phone ending {str(c.get('phone') or '')[-4:] or 'none'})" for c in hits[:5])
                                + ". Ask them, then give the full name.")
            if len(hits) == 1:
                customer, name = hits[0]["id"], hits[0]["name"]
            elif how == "due":
                if not self._may(shop, "customers"):
                    raise ToolError(f"{name} is not a customer yet, and this person's role may not add one.")
                fresh = True
        return {"name": name or shop["name"], "who": name, "customer": customer, "fresh": fresh, "phone": phone if fresh else "", "lines": rows, "total": total,
                "how": how, "paid": paid, "less": sum(x.get("discount_paise", 0) for x in rows), "date": when,
                "goods": [{"name": x["item"]["name"], "unit": x["item"]["unit"], "milli": x["milli"], "own": x["own"]} for x in lines.values()],
                "short": [{"name": x["item"]["name"], "unit": x["item"]["unit"], "stock": x["item"]["stock"]} for x in lines.values()
                          if x["item"]["tracked"] and merged[x["item"]["product"]] > x["item"]["stock"]]}

    def with_rates(self, changes: list[dict[str, Any]]) -> list[dict[str, Any]]:
        """A good without a price that is billed now at a said price keeps that price: the next bill does not ask again."""
        named = {c.get("product") for c in changes if c["kind"] == "price"}
        found: dict[str, dict[str, Any]] = {}
        for c in changes:
            for row in c["lines"] if c["kind"] == "bill" else ():
                i = next((x for x in self.items.values() if x["product"] == row["product_id"]), None)
                if i and not i["price"] and row.get("unit_price_paise") and i["product"] not in {*named, *found} and self._may(i["shop"], "products"):
                    found[i["product"]] = self.check({"kind": "price", "id": i["id"], "rupees": row["unit_price_paise"] / 100})
        return [*found.values(), *changes]

    def _check_cancel(self, shop: dict[str, Any], change: dict[str, Any], today: Any) -> dict[str, Any]:
        if not self._may(shop, "cancel"):
            raise ToolError("This person's role may not cancel bills.")
        number = str(change.get("number") or "").strip()
        rows = [b for b in self.bills.history(shop["id"], self.user, query=number, limit=1000)["bills"] if b["number"].casefold() == number.casefold()] if number else []
        if not rows:
            raise ToolError("No bill with that number. Use `bills` to see the numbers.")
        b = rows[0]
        if b["status"] != "issued":
            raise ToolError(f"Bill {b['number']} is already cancelled. Tell them.")
        if b["local_date"] != today.isoformat():
            raise ToolError("Only a bill of today can be cancelled. Tell them.")
        return {"name": b["number"], "who": b["customer_name"] or "", "invoice": b["id"], "total": b["total_paise"], "reason": str(change.get("reason") or "").strip()[:120]}

    def _check_item(self, shop: dict[str, Any], change: dict[str, Any], _today: Any) -> dict[str, Any]:
        if not self._may(shop, "products"):
            raise ToolError("This person's role may not add items.")
        name, english = (" ".join(str(change.get(k) or "").split())[:80] for k in ("name", "name_en"))
        if not name:
            raise ToolError("What is the item called? Ask them.")
        paise = _milli(change.get("rupees")) // 10
        if paise <= 0:
            raise ToolError(f"At what price is {name} sold? Ask them.")
        for p in self._products(shop):
            if {name.casefold(), english.casefold()} & {p["name"].casefold(), str(p.get("name_te") or "-").casefold()}:
                raise ToolError(f"{name} is already in the shop's items at {rupees(p.get('price_paise') or 0)}: tell them. A new rate is `price`.")
        if shop.get("registration_type") == "regular" and change.get("gst") is None:
            raise ToolError(f"This shop charges GST: how many percent on {name}? Ask them, never guess it.")
        rate = int(round(float(change.get("gst") or 0) * 100))
        if rate not in self._gst_rates():
            raise ToolError("There is no such GST rate. Ask them.")
        unit = str(change.get("unit") or "")
        if not unit:  # nobody said how it is sold: the shop's own kind says it (chicken by the kilo, eggs by the piece)
            with self.store._connect() as conn:
                unit = self.store.default_unit(conn, shop, english or name, name)
        return {"name": name, "english": english if english and english.casefold() != name.casefold() else "", "paise": paise, "rate": rate, "unit": unit,
                "milli": max(0, _milli(change.get("qty")))}

    @staticmethod
    def _gst_rates() -> tuple[int, ...]:
        from app.services import pos_tax

        return tuple(pos_tax.ALLOWED_RATES_BP)

    def _check_worker(self, shop: dict[str, Any], change: dict[str, Any], _today: Any) -> dict[str, Any]:
        if not self._may(shop, "members"):
            raise ToolError("Only the owner may add workers.")
        name, phone = " ".join(str(change.get("name") or "").split())[:40], re.sub(r"\D", "", str(change.get("phone") or ""))[-10:]
        if not name:
            raise ToolError("What is the worker's name? Ask them.")
        if len(phone) != 10:
            raise ToolError(f"The 10-digit phone number of {name} is needed: ask it.")
        with self.store._connect() as conn:
            row = conn.execute("SELECT label FROM pos_members WHERE business_id = ? AND phone_key = ? AND active = 1", (shop["id"], phone)).fetchone()
        if row is not None:
            raise ToolError(f"That number is already in the shop's staff ({row['label'] or 'no name'}). Tell them.")
        return {"name": name, "phone": phone, "role": change.get("role") if change.get("role") in ROLE else "attendant"}

    def _make_bill(self, c: dict[str, Any], txn: str) -> None:
        with self.store._connect() as conn:  # the same yes twice: the bill is there already
            row = conn.execute("SELECT id, number FROM pos_invoices WHERE business_id = ? AND client_txn_id = ?", (c["business"], txn)).fetchone()
        if row is None:
            if self.store.price_preview(c["business"], self.user, {"lines": c["lines"]})["grand_total_paise"] != c["total"]:
                raise PosError(409, "price_changed", "The prices changed meanwhile.")
            who = c["customer"]
            if c["fresh"]:
                who = self.store.add_customer(c["business"], self.user, {"name": c["who"], "phone": c["phone"]})["id"]
            pay = {"pay_full_method": c["how"]} if c["how"] != "due" else {"payments": [{"method": "cash", "amount_paise": c["paid"]}] if c["paid"] else []}
            made = self.store.create_invoice(c["business"], self.user, {"client_txn_id": txn, "lines": c["lines"], "customer_id": who or None, **pay})
            row = {"id": made["id"], "number": made["number"]}
            if c["date"]:
                self.followup.set_date(c["business"], self.user, made["id"], c["date"])
            self.after(c["business"], [x["product_id"] for x in c["lines"]])
        c["number"], c["invoice"] = row["number"], row["id"]

    def _check_day(self, ref: str, change: dict[str, Any], today: Any) -> dict[str, Any]:
        shop = self.shop_ids.get(ref)
        if shop is None:
            raise ToolError("Give the id beside the shop's name.")
        if not self._may(shop, "day_close"):
            raise ToolError("This person's role may not close the day.")
        day = self._day(change.get("date") or today.isoformat(), today, future=False)
        d = self._count(shop, day)
        if d["closed"]:
            raise ToolError(f"The day {day} of {shop['name']} is already closed. Tell them.")
        opening = max(0, _milli(change.get("opening_rupees")) // 10)
        should = opening + d["cash"]
        counted = _milli(change.get("rupees")) // 10 if change.get("rupees") is not None else max(0, should)
        if counted < 0:
            raise ToolError("The cash counted cannot be less than nothing.")
        return {"kind": "day_close", "business": shop["id"], "name": shop["name"], "date": day, "bills": d["invoices"], "sales": d["sales_paise"],
                "opening": opening, "should": should, "paise": counted, "told": change.get("rupees") is not None}

    def _check_order(self, kind: str, ref: str, change: dict[str, Any]) -> dict[str, Any]:
        o = self.orders.get(ref)
        if o is None:
            raise ToolError(f"{ref} is not in ORDERS: no such order is running. Tell them.")
        if o["print"]:
            raise ToolError("A print order moves only from the print screen: tell them.")
        base = {"kind": kind, "business": o["shop"]["id"], "order": o["order"], "name": o["name"], "way": o["kind"]}
        fresh = o["stage"] in ("placed", "accepting")
        if kind == "order_no":
            return {**base, "reason": str(change.get("reason") or "").strip()[:120]}
        if kind == "order_yes":
            if not fresh:
                raise ToolError(f"The order of {o['name']} was already taken: {STAGE.get(o['stage'], o['stage'])}. Tell them.")
            off: list[dict[str, Any]] = []
            for word in [str(w)[:60] for w in change.get("without") or []][:20]:
                hits = [g for g in o["goods"] if word.casefold() in f"{g['name']} {g['also']}".casefold()
                        or any(same(a, b) for a in sounds(word) for b in sounds(f"{g['name']} {g['also']}"))]
                if not hits:
                    raise ToolError(f"{word} is not in that order.")
                off += [g for g in hits if g not in off]
            if len(off) == len(o["goods"]):
                raise ToolError("Nothing would be left of the order: that is order_no.")
            return {**base, "goods": [f"{g['qty']:g} {g['name']}" for g in o["goods"] if g not in off], "off": [g["name"] for g in off],
                    "off_ids": [g["product_id"] for g in off]}
        if fresh:
            return self._check_order("order_yes", ref, change)  # not taken yet: that is asked first, by its own line
        to = {"order_ready": "ready", "order_out": "out_for_delivery", "order_given": GIVEN.get(o["kind"], "handed")}.get(kind)
        if to is None:
            raise ToolError("Unknown kind.")
        flow = self._flow(o["kind"])
        if to not in flow:
            raise ToolError("That order is not a delivery: use order_given.")
        if o["stage"] in flow and flow.index(o["stage"]) >= flow.index(to):
            raise ToolError(f"The order of {o['name']} is already {STAGE.get(o['stage'], o['stage'])}: tell them.")
        who = str(change.get("who") or "").strip()[:40] or o["who"]
        if o["kind"] == "delivery" and to != "ready" and not who:
            raise ToolError("Who takes it to the customer? Ask the name.")
        return {**base, "to": to, "who": who}

    @staticmethod
    def _flow(kind: str) -> tuple[str, ...]:
        from app.services.pos_frontdesk import FLOWS

        return FLOWS[kind]

    def _move_order(self, c: dict[str, Any]) -> None:
        flow = self._flow(c["way"])
        stage = self.front.order(c["business"], self.user, c["order"])["stage"]
        steps = [c["to"]]
        if c["to"] == "served" and stage in ("accepted", "preparing"):
            steps = ["ready", "served"]
        if c["to"] == "delivered" and stage != "out_for_delivery":
            steps = ["out_for_delivery", "delivered"]
        for step in steps:
            if stage in flow and flow.index(stage) >= flow.index(step):
                continue  # already there: the same yes twice, or somebody tapped it
            stage = self.front.advance(c["business"], self.user, c["order"], step, assignee=c["who"] if step == "out_for_delivery" else "")["stage"]

    @staticmethod
    def _day(value: Any, today: Any, *, future: bool) -> str:
        try:
            day = datetime.strptime(str(value or "")[:10], "%Y-%m-%d").date()
        except ValueError:
            raise ToolError("The date must be YYYY-MM-DD.") from None
        if future and day < today or not future and not today - timedelta(days=62) <= day <= today:
            raise ToolError("That date cannot be used here: " + ("it is over." if future else "a day up to today only."))
        return day.isoformat()

    def write(self, c: dict[str, Any], txn: str) -> None:
        """One change the person said yes to. ``txn`` makes a repeat harmless."""
        if c["kind"] in shop_reach.KINDS:
            shop_reach.write(self, c, txn)
        elif c["kind"] in runs_out.KINDS:
            runs_out.write(self, c)
        elif c["kind"] in shop_eyes.KINDS:
            shop_eyes.write(self, c)
        elif c["kind"] == "due_paid":
            with self.store._connect() as conn:  # the same yes twice: already in the books, never on the next bill
                if conn.execute("SELECT 1 FROM pos_payments WHERE business_id = ? AND client_txn_id LIKE ?", (c["business"], f"{txn}-%")).fetchone():
                    return
            left = c["paise"]
            for n, bill in enumerate(c["bills"]):  # the oldest bill first
                if left <= 0:
                    break
                try:
                    with self.store._connect() as conn:
                        due = self.bills._due(conn, self.bills._invoice_row(conn, c["business"], bill))
                    if due <= 0:
                        continue
                    part = min(left, due)
                    self.bills.settle(c["business"], self.user, bill, c["how"], part, f"{txn}-{n}")
                    left -= part
                    if self.front is not None:  # an order behind that bill moves on, as from the Bills page
                        try:
                            self.front.money_in_for_bill(c["business"], self.user, bill)
                        except Exception:  # the money is written; the order can still be moved by hand
                            pass
                except PosError as error:
                    if error.code != "paid":
                        raise
            if left > 0:
                raise PosError(409, "due_changed", "The due changed meanwhile.")
        elif c["kind"] == "due_date":
            for bill in c["bills"]:
                self.followup.set_date(c["business"], self.user, bill, c["date"])
        elif c["kind"] == "attendance":
            self.att.mark(c["business"], self.user, c["ref"], c["date"], c["status"])
        elif c["kind"] == "price":
            self.store.update_product(c["business"], self.user, c["product"], {"price_paise": c["paise"]})
            self.after(c["business"], [c["product"]])
        elif c["kind"] == "price_all":
            lines = pos_bulk_price.preview(self.store, c["business"], self.user, c["data"])["items"]
            now = _marks(lines, "old_paise")
            if now == c["will"]:
                return  # the same yes twice: never 10% on top of 10%
            if now != c["was"]:
                raise PosError(409, "price_changed", "The prices changed meanwhile.")
            self.after(c["business"], pos_bulk_price.apply(self.store, c["business"], self.user, c["data"])["product_ids"])
        elif c["kind"] == "advance":
            self.att.advance(c["business"], self.user, c["ref"], c["paise"], "said in the chat", txn=txn)
        elif c["kind"] == "bonus":
            self.att.bonus(c["business"], self.user, c["ref"], c["paise"], "said in the chat", c["month"], txn=txn)
        elif c["kind"] == "salary_given":
            got = self.att.month(c["business"], self.user, c["ref"], c["month"])
            if not got["paid"] and int(got["salary"]["net_paise"]) != c["paise"]:
                raise PosError(409, "salary_changed", "The salary changed meanwhile.")
            self.att.pay_salary(c["business"], self.user, c["ref"], c["month"])
        elif c["kind"] == "salary_set":
            pay = self.att.month(c["business"], self.user, c["ref"])["pay"]
            self.att.set_pay(c["business"], self.user, c["ref"], {**pay, "salary_kind": c["per"], "salary_paise": c["paise"]})
        elif c["kind"] == "bill":
            self._make_bill(c, txn)
        elif c["kind"] == "bill_cancel":
            if self.store.invoice(c["business"], self.user, c["invoice"])["status"] == "issued":
                self.store.cancel_invoice(c["business"], self.user, c["invoice"], c["reason"] or "said in the chat")
                self.after(c["business"], None)
        elif c["kind"] == "purchase":
            out = self.buys.save(c["business"], self.user, {
                "client_txn_id": txn, "supplier_id": c["supplier_id"], "supplier": c["supplier"], "supplier_bill_no": c["number"], "bill_date": c["date"],
                "supplier_total_paise": c["exact"], "lines": [{k: v for k, v in g.items() if k not in ("tracked", "new")} for g in c["goods"]]})
            if c["photo"] and self.reads is not None:
                self.reads.bill_entered(self.user, c["photo"])
            self.after(c["business"], out["product_ids"])
        elif c["kind"] == "purchase_cancel":
            if self.buys.purchases.purchase(c["business"], self.user, c["purchase"])["status"] == "recorded":
                self.buys.purchases.cancel_purchase(c["business"], self.user, c["purchase"], c["reason"] or "said in the chat")
                self.after(c["business"], None)
        elif c["kind"] == "item_new":
            if not any(c["name"] in (p["name"], p.get("name_te")) for p in self.store.products(c["business"], self.user)):
                made = self.store.add_product(c["business"], self.user, {
                    "name": c["english"] or c["name"], "name_te": c["name"] if re.search(r"[\u0c00-\u0c7f]", c["name"]) else "", "unit": c["unit"],
                    "price_paise": c["paise"], "rate_bp": c["rate"], "track_stock": bool(c["milli"]), "opening_stock_milli": c["milli"]})
                self.after(c["business"], [made["id"]])
        elif c["kind"] == "worker_new":
            self.store.set_member(c["business"], self.user, c["phone"], c["role"], label=c["name"])
        elif c["kind"] == "day_close":
            d = self.store.day_summary(c["business"], self.user, c["date"])
            if d["closed"]:
                if int(d["closed"]["counted_cash_paise"]) == c["paise"]:
                    return  # the same yes twice
            elif (d["invoices"], d["sales_paise"], c["opening"] + d["payments"].get("cash", {}).get("net_paise", 0)) != (c["bills"], c["sales"], c["should"]):
                raise PosError(409, "day_changed", "A new bill or payment came meanwhile. Say it once more to close the day.")
            self.store.close_day(c["business"], self.user, {"local_date": c["date"], "opening_float_paise": c["opening"], "counted_cash_paise": c["paise"],
                                                            "note": "said in the chat" if c.get("told", True) else "cash not counted: the figure of the books"})
        elif c["kind"] == "order_yes":
            if self.front.order(c["business"], self.user, c["order"])["stage"] in ("placed", "accepting"):
                self.front.confirm(c["business"], self.user, c["order"], {i: False for i in c["off_ids"]})
        elif c["kind"] == "order_no":
            if self.front.order(c["business"], self.user, c["order"])["stage"] != "rejected":
                self.front.reject(c["business"], self.user, c["order"], c["reason"] or "not possible now")
        elif c["kind"].startswith("order_"):
            self._move_order(c)
        else:
            self.store.stock_move(c["business"], self.user, {
                "kind": {"stock_in": "purchase", "stock_count": "count", "stock_waste": "wastage"}[c["kind"]], "product_id": c["product"],
                "qty_milli": c["milli"], "reason": c["reason"] or ("said in the chat" if c["kind"] != "stock_waste" else "wasted"),
                "client_txn_id": txn})
            self.after(c["business"], [c["product"]])

    def remind(self, ref: Any, language: str) -> str:
        """The message ready for the owner's own WhatsApp; nothing is sent from here."""
        if str(ref).strip().lower() == "all":
            return self._remind_all(language)
        p = self.people.get(str(ref))
        if p is None:
            raise ToolError("Unknown id. Use the ids of DUES.")
        if not self._may(p["shop"], "sell"):
            raise ToolError("This person's role may not send reminders.")
        link = self._reminder_link(p, language)
        if not link:
            raise ToolError(f"There is no phone number for {p['name'] or 'this bill'}: a message cannot be made. Tell them.")
        words = ((f"{p['name']} కి మెసేజ్ సిద్ధం. కింద నొక్కితే WhatsApp తెరుచుకుంటుంది, పంపేది మీరే.", "WhatsApp తెరువు"),
                 (f"{p['name']} के लिए मैसेज तैयार है। नीचे दबाएँ, WhatsApp खुलेगा, भेजना आपको है।", "WhatsApp खोलें"),
                 (f"The message for {p['name']} is ready. Tap below: WhatsApp opens and you send it.", "Open WhatsApp"))[_at(language)]
        return f"{words[0]}\n[{words[1]}]({link})"

    def _remind_all(self, language: str) -> str:
        """Everybody who owes in the shop in view, the largest due first (owner 2026-12-30: ASKODOX itself offered "shall I send the
        reminders?", he tapped it, and only one person at a time could be done, so nothing came)."""
        at = _at(language)
        owe = sorted((p for p in self.people.values() if p["due"] > 0 and self._may(p["shop"], "sell")), key=lambda p: -p["due"])
        here = [p for p in owe if p["shop"]["id"] == self.in_view] or owe
        if not here:
            return ("ఇప్పుడు ఎవరి దగ్గరా బాకీ లేదు.", "अभी किसी पर बकाया नहीं है।", "Nobody owes anything now.")[at]
        made = [(p, link) for p in here[:REMIND_AT_ONCE] if (link := self._reminder_link(p, language))]
        without = [p["name"] or rupees(p["due"]) for p in here[:REMIND_AT_ONCE] if not any(p is q for q, _ in made)]
        lines = []
        if made:
            lines = [("మెసేజ్‌లు సిద్ధం. పేరు నొక్కితే WhatsApp తెరుచుకుంటుంది, పంపేది మీరే.", "मैसेज तैयार हैं। नाम दबाएँ, WhatsApp खुलेगा, भेजना आपको है।",
                      "The messages are ready. Tap a name: WhatsApp opens and you send it.")[at], *(f"[{p['name']} · {rupees(p['due'])}]({link})" for p, link in made)]
        if without:
            lines.append((f"ఫోన్ నంబర్ లేనివాళ్లు: {', '.join(without)}. నంబర్ చెప్తే వాళ్లకీ చేస్తాను.", f"इनका फ़ोन नंबर नहीं है: {', '.join(without)}। नंबर बताइए, इनके लिए भी बना दूँगी।",
                          f"No phone number for: {', '.join(without)}. Tell me the number and I make theirs too.")[at])
        if len(here) > REMIND_AT_ONCE:
            lines.append((f"ఇంకా {len(here) - REMIND_AT_ONCE} మంది ఉన్నారు. వీళ్లకి పంపాక మళ్ళీ అడగండి, పేరు చెప్పినా చేస్తాను.", f"और {len(here) - REMIND_AT_ONCE} लोग हैं। नाम बताइए, उनके लिए भी बना दूँगी।",
                          f"{len(here) - REMIND_AT_ONCE} more people owe. Say a name and I make theirs.")[at])
        return "\n".join(lines)

    def _reminder_link(self, p: dict[str, Any], language: str) -> str:
        """"" = no phone number."""
        mine = {b["id"] for b in p["bills"]}
        rows = [r for r in self.followup.reminders(p["shop"]["id"], self.user, only=mine)["items"]]
        to = next((r["whatsapp_to"] for r in rows if r.get("whatsapp_to")), "")
        if not to:
            return ""
        text = (f"నమస్తే {p['name']},\n{p['shop']['name']} లో మీ బాకీ {rupees(p['due'])} ఉంది. వీలైనప్పుడు కట్టగలరు." if language == "te" else
                f"नमस्ते {p['name']},\n{p['shop']['name']} में आपका बकाया {rupees(p['due'])} है। कृपया समय पर दे दें।" if language == "hi" else
                f"Hello {p['name']},\nyour due at {p['shop']['name']} is {rupees(p['due'])}. Please pay when you can.")
        return f"https://wa.me/{to}?text={quote(text)}"


REMIND_AT_ONCE = 8


def _marks(lines: list[dict[str, Any]], key: str) -> str:
    """A short mark of many prices, to see later whether they are still the same."""
    return hashlib.sha1("|".join(f"{x['id']}={x[key]}" for x in sorted(lines, key=lambda x: x["id"])).encode()).hexdigest()[:16]


def _month_words(month: str, language: str) -> str:
    names = {"te": "జనవరి ఫిబ్రవరి మార్చి ఏప్రిల్ మే జూన్ జూలై ఆగస్టు సెప్టెంబర్ అక్టోబర్ నవంబర్ డిసెంబర్",
             "hi": "जनवरी फ़रवरी मार्च अप्रैल मई जून जुलाई अगस्त सितंबर अक्टूबर नवंबर दिसंबर"}.get(
        language, "January February March April May June July August September October November December").split()
    return names[int(month[5:7]) - 1]


def _date_words(day: str, today: Any, language: str) -> str:
    gap = (datetime.strptime(day, "%Y-%m-%d").date() - today).days
    near = {0: ("ఈ రోజు", "आज", "today"), -1: ("నిన్న", "कल", "yesterday"), 1: ("రేపు", "कल", "tomorrow")}
    return near[gap][_at(language)] if gap in near else datetime.strptime(day, "%Y-%m-%d").strftime("%d-%m-%Y")


def say(c: dict[str, Any], language: str, today: Any) -> str:
    """One change in words, with its exact figures."""
    at, name = _at(language), c["name"]
    if c["kind"] in shop_reach.KINDS:
        return shop_reach.say(c, at)
    if c["kind"] in (*runs_out.KINDS, runs_out.OFFER):
        return runs_out.say(c, language, today)
    if c["kind"] in shop_eyes.KINDS:
        return shop_eyes.say(c, at)
    if c["kind"] == "bill":
        goods = ", ".join(f"{amount(g['milli'], g['unit'], language)} {g['name']}" + (f" ({rupees(g['own'])})" if g["own"] else "") for g in c["goods"])
        head = ", ".join(x for x in (c["shop"], c["who"]) if x)
        less = (f", ఆఫర్ {rupees(c['less'])} తగ్గింది", f", ऑफ़र {rupees(c['less'])} कम", f", {rupees(c['less'])} off")[at] if c["less"] else ""
        if c["how"] == "due":
            left = rupees(c["total"] - c["paid"])
            how = (f"{left} బాకీ", f"{left} बकाया", f"{left} on credit")[at]
            if c["paid"]:
                how = f"{rupees(c['paid'])} {PAY['cash'][at]}, {how}"
            if c["date"]:
                when = _date_words(c["date"], today, language)
                how += (f", {when} కడతారు", f", {when} देंगे", f", will pay {when}")[at]
        else:
            how = PAY[c["how"]][at]
        short = "".join((f" (స్టాక్‌లో {g['name']} {amount(max(0, g['stock']), g['unit'], language)} మాత్రమే ఉంది)", f" (स्टॉक में {g['name']} सिर्फ {amount(max(0, g['stock']), g['unit'])})",
                         f" (only {amount(max(0, g['stock']), g['unit'])} {g['name']} in stock)")[at] for g in c["short"]) if not c.get("number") else ""
        number = (f". బిల్లు నంబర్ {c['number']}", f"। बिल नंबर {c['number']}", f". Bill number {c['number']}")[at] if c.get("number") else ""
        return (f"{head}: " if head else "") + f"{goods}{less}. " + (f"మొత్తం {rupees(c['total'])}", f"कुल {rupees(c['total'])}", f"Total {rupees(c['total'])}")[at] + f", {how}{short}{number}"
    if c["kind"] == "purchase":
        goods = ", ".join(f"{amount(g['qty_milli'], g['unit'], language)} {g['name']} ({rupees(g['cost_paise'])})" for g in c["goods"][:12])
        rest = len(c["goods"]) - 12
        goods += (f", ఇంకా {rest} రకాలు", f", और {rest} चीज़ें", f" and {rest} more")[at] if rest > 0 else ""
        when = "" if c["date"] == today.isoformat() else (", ") + _date_words(c["date"], today, language)
        number = "" if c["slip"] else (f", బిల్లు నంబర్ {c['number']}", f", बिल नंबर {c['number']}", f", bill number {c['number']}")[at]
        odd = (f" బిల్లు మీద {rupees(c['printed'])} ఉంది, సరుకు కలిపితే {rupees(c['total'])}.", f" बिल पर {rupees(c['printed'])} है, सामान जोड़ें तो {rupees(c['total'])}।",
               f" The bill says {rupees(c['printed'])}, the goods add up to {rupees(c['total'])}.")[at] if c["printed"] else ""
        twice = (" ఇలాంటి బిల్లు ఈ తేదీన ఇప్పటికే ఒకటి ఉంది.", " ऐसा एक बिल इस तारीख़ का पहले से है।", " A bill just like this is already there for that day.")[at] if c["again"] else ""
        return (f"{c['shop']}: " if c["shop"] else "") + (f"{name} దగ్గర కొన్నవి", f"{name} से ख़रीदा", f"Bought from {name}")[at] + f"{when}{number}: {goods}. " + (
            f"మొత్తం {rupees(c['total'])}", f"कुल {rupees(c['total'])}", f"Total {rupees(c['total'])}")[at] + (f".{odd}{twice}".rstrip(".।") if odd or twice else "")
    if c["kind"] == "purchase_cancel":
        return (f"{name} దగ్గర కొన్న బిల్లు {c['number']}, {rupees(c['total'])} రద్దు, ఆ సరుకు స్టాక్ నుంచి తగ్గుతుంది", f"{name} से ख़रीद का बिल {c['number']}, {rupees(c['total'])} रद्द, वह माल स्टॉक से घटेगा",
                f"The bill {c['number']} from {name}, {rupees(c['total'])} cancelled, its goods leave the stock")[at]
    if c["kind"] == "bill_cancel":
        who = f", {c['who']}" if c["who"] else ""
        return (f"బిల్లు {name}{who}, {rupees(c['total'])} రద్దు", f"बिल {name}{who}, {rupees(c['total'])} रद्द", f"Bill {name}{who}, {rupees(c['total'])} cancelled")[at]
    if c["kind"] == "item_new":
        unit = {"kg": ("కిలో ", "किलो ", "a kg "), "l": ("లీటర్ ", "लीटर ", "a litre "), "dozen": ("డజను ", "दर्जन ", "a dozen ")}.get(c["unit"], ("", "", ""))[at]
        gst = f", GST {c['rate'] / 100:g}%" if c["rate"] else ""
        stock = (f", స్టాక్ {amount(c['milli'], c['unit'], language)}", f", स्टॉक {amount(c['milli'], c['unit'])}", f", {amount(c['milli'], c['unit'])} in stock")[at] if c["milli"] else ""
        return (f"{c['shop']}: " if c["shop"] else "") + (f"కొత్త ఐటమ్ {name}, {unit}{rupees(c['paise'])}", f"नई चीज़ {name}, {unit}{rupees(c['paise'])}",
                                                          f"New item {name}, {rupees(c['paise'])} {unit}".strip())[at] + gst + stock
    if c["kind"] == "worker_new":
        return (f"{c['shop']}: " if c["shop"] else "") + (f"కొత్త వర్కర్ {name}, {ROLE[c['role']][at]}, ఫోన్ {c['phone']}", f"नया कर्मचारी {name}, {ROLE[c['role']][at]}, फ़ोन {c['phone']}",
                                                          f"New worker {name}, {ROLE[c['role']][at]}, phone {c['phone']}")[at]
    if c["kind"] == "due_paid":
        how, left = PAY[c["how"]][at], c["left"]
        return ((f"{name}: {rupees(c['paise'])} కట్టారు ({how})" + (f", ఇంకా {rupees(left)} బాకీ" if left else ", బాకీ పూర్తి")),
                (f"{name}: {rupees(c['paise'])} दिए ({how})" + (f", बाकी {rupees(left)}" if left else ", बकाया पूरा")),
                (f"{name}: paid {rupees(c['paise'])} ({how})" + (f", still owes {rupees(left)}" if left else ", nothing left to pay")))[at]
    if c["kind"] == "due_date":
        when = _date_words(c["date"], today, language)
        return (f"{name}: {when} కడతారు", f"{name}: {when} देंगे", f"{name}: will pay {when}")[at]
    if c["kind"] == "attendance":
        when = _date_words(c["date"], today, language)
        return (f"{name}: {STATUS[c['status']][at]}" if c["date"] == today.isoformat() else f"{name}: {when} {STATUS[c['status']][at]}")
    if c["kind"] == "price":
        unit, old = c["unit"], rupees(c["old"]) if c["old"] else ""
        line = f"{name}: {old} → {rupees(c['paise'])}" if old else f"{name}: {rupees(c['paise'])}"
        return line + ({"kg": (" (కిలో)", " (किलो)", " a kg")}.get(unit, ("", "", ""))[at]) + ((" (ఎక్కువ కొంటే ఉన్న వేరే రేట్లు మారవు)", " (ज़्यादा पर अलग रेट नहीं बदलेंगे)",
                                                                                                    " (its bulk rates stay)")[at] if c["rates"] else "")
    if c["kind"] == "price_all":
        some = ", ".join(f"{n} {rupees(a)} → {rupees(b)}" for n, a, b in c["sample"])
        return (f"{name}: {how_many(c['count'], 'ఐటమ్', 'ఐటమ్స్')} ధరలు మారతాయి. {some}", f"{name}: {c['count']} चीज़ों के दाम बदलेंगे। {some}",
                f"{name}: {c['count']} prices change. {some}")[at] + (" ..." if c["count"] > len(c["sample"]) else "")
    if c["kind"] == "day_close":
        when, sold, much, gap = _date_words(c["date"], today, language), rupees(c["sales"]), rupees(c["paise"]), c["paise"] - c["should"]
        odd = (f" ({rupees(gap)} {'ఎక్కువ' if gap > 0 else 'తక్కువ'})", f" ({rupees(gap)} {'ज़्यादा' if gap > 0 else 'कम'})",
               f" ({rupees(gap)} {'more' if gap > 0 else 'less'})")[at] if gap else ""
        if not c.get("told", True):  # never "in the drawer" for money nobody counted
            return (f"{name}: {when} {how_many(c['bills'], 'బిల్లు', 'బిల్లులు')}, అమ్మకం {sold}. క్యాష్ లెక్కపెట్టలేదు, లెక్క ప్రకారం {much} ఉండాలి",
                    f"{name}: {when} {c['bills']} बिल, बिक्री {sold}। कैश गिना नहीं, हिसाब से {much} होना चाहिए",
                    f"{name}: {when} {c['bills']} bills, sold {sold}. Cash not counted, by the books it should be {much}")[at]
        return (f"{name}: {when} {how_many(c['bills'], 'బిల్లు', 'బిల్లులు')}, అమ్మకం {sold}, డ్రాయర్‌లో క్యాష్ {much}{odd}",
                f"{name}: {when} {c['bills']} बिल, बिक्री {sold}, दराज में कैश {much}{odd}",
                f"{name}: {when} {c['bills']} bills, sold {sold}, cash in the drawer {much}{odd}")[at]
    if c["kind"] in ("advance", "bonus", "salary_given", "salary_set"):
        much, month = rupees(c["paise"]), _month_words(c["month"], language)
        return {"advance": (f"{name}: {much} అడ్వాన్స్ ఇచ్చారు", f"{name}: {much} एडवांस दिया", f"{name}: {much} advance given"),
                "bonus": (f"{name}: {month} జీతంలో {much} బోనస్", f"{name}: {month} की तनख़्वाह में {much} बोनस", f"{name}: {much} bonus for {month}"),
                "salary_given": (f"{name}: {month} జీతం {much} ఇచ్చేశారు", f"{name}: {month} की तनख़्वाह {much} दे दी", f"{name}: {month} salary {much} given"),
                "salary_set": (f"{name}: {'రోజుకు' if c.get('per') == 'day' else 'నెలకు'} {much} జీతం", f"{name}: {'रोज़ के' if c.get('per') == 'day' else 'महीने के'} {much}",
                               f"{name}: {much} a {c.get('per', 'month')}")}[c["kind"]][at]
    if c["kind"] == "order_yes":
        goods, off = ", ".join(c["goods"]), ", ".join(c["off"])
        return (f"{name} ఆర్డర్ తీసుకుంటున్నాం: {goods}" + (f". లేనివి: {off}" if off else ""), f"{name} का ऑर्डर ले रहे हैं: {goods}" + (f"। नहीं है: {off}" if off else ""),
                f"Taking the order of {name}: {goods}" + (f". Not there: {off}" if off else ""))[at]
    if c["kind"] == "order_no":
        why = f" ({c['reason']})" if c["reason"] else ""
        return (f"{name} ఆర్డర్ వద్దని చెప్తాం{why}", f"{name} का ऑर्डर मना करेंगे{why}", f"The order of {name} is turned down{why}")[at]
    if c["kind"].startswith("order_"):
        who = c["who"]
        return {"ready": (f"{name} ఆర్డర్ రెడీ", f"{name} का ऑर्डर तैयार", f"The order of {name} is ready"),
                "out_for_delivery": (f"{name} ఆర్డర్ {who} తీసుకెళ్తున్నారు", f"{name} का ऑर्डर {who} ले जा रहे हैं", f"{who} is taking the order of {name}")}.get(
            c["to"], (f"{name} ఆర్డర్ ఇచ్చేశారు", f"{name} का ऑर्डर दे दिया", f"The order of {name} was given"))[at]
    much, after = amount(c["milli"], c["unit"], language), amount(c["after"], c["unit"], language)
    return {"stock_in": (f"{name}: {much} వచ్చాయి, మొత్తం {after}", f"{name}: {much} आया, कुल {after}", f"{name}: {much} came in, {after} in all"),
            "stock_count": (f"{name}: స్టాక్ {much}", f"{name}: स्टॉक {much}", f"{name}: stock is {much}"),
            "stock_waste": (f"{name}: {much} పాడైంది, మిగిలింది {after}", f"{name}: {much} खराब, बचा {after}",
                            f"{name}: {much} wasted, {after} left")}[c["kind"]][at]


def question(changes: list[dict[str, Any]], language: str, today: Any, shops: Any = ()) -> str:
    """``shops`` = theirs, when there are several: then every line says which one ("Ramesh: paid 500" fits the book of both, review 2027-01-02)."""
    names = {s["id"]: s["name"] for s in shops} if len(shops) > 1 else {}
    lines = [f"{shop}: {line}" if (shop := names.get(c.get("business"), "")) and shop not in line else line for c in changes for line in [say(c, language, today)]]
    tells = [c["kind"].startswith("order_") for c in changes]
    ask = (("ఇలా రాయనా?", "ऐसे लिख दूँ?", "Shall I write this?") if not all(tells) else
           ("కస్టమర్‌కి చెప్పనా?", "ग्राहक को बता दूँ?", "Shall I tell the customer?"))[_at(language)]
    only = changes[0]["kind"] if len({c["kind"] for c in changes}) == 1 else ""
    if only == "bill":
        ask = (("డబ్బు వచ్చిందా? వస్తే బిల్లు వేస్తాను.", "पैसे आ गए? आ गए तो बिल बना देता हूँ।", "Did the money come? Then I make the bill.") if any(c["how"] == "upi" for c in changes)
               else ("బిల్లు వేయనా?", "बिल बना दूँ?", "Shall I make the bill?"))[_at(language)]
    elif only == "purchase":
        ask = ("కొన్న బిల్లుగా సేవ్ చేయనా?", "ख़रीद का बिल सेव कर दूँ?", "Shall I save it as a bill you bought?")[_at(language)]
    elif only in ("bill_cancel", "purchase_cancel"):
        ask = ("రద్దు చేయనా?", "रद्द कर दूँ?", "Shall I cancel it?")[_at(language)]
    elif only in ("item_new", "worker_new"):
        ask = ("చేర్చనా?", "जोड़ दूँ?", "Shall I add it?")[_at(language)]
    elif only in shop_reach.KINDS:
        ask = shop_reach.ASK[only][_at(language)]
    elif only in runs_out.ASK:
        ask = runs_out.ASK[only][_at(language)]
    if any(c["kind"] == "day_close" for c in changes):
        ask = ("రోజు ముగించనా? ముగిస్తే తర్వాత మార్చలేం.", "दिन बंद कर दूँ? बाद में बदल नहीं सकते।", "Shall I close the day? It cannot be changed later.")[_at(language)]
    return f"{lines[0]}. {ask}" if len(lines) == 1 else "\n".join(lines) + f"\n{ask}"


_MONEY = re.compile(r"(?:₹|Rs\.?|రూ\.?)\s*(\d[\d,]*(?:\.\d+)?)|(?<![\d.,])(\d[\d,]*(?:\.\d+)?)\s*(?:రూపాయ|rupees|रुपय)", re.IGNORECASE)
# "I wrote / added / sent it", said before anything was written.
_CLAIMS = re.compile(r"(?:రాశాను|రాసేశాను|కలిపాను|కలిపేశాను|తగ్గించాను|వేశాను|వేసేశాను|మార్చాను|మార్చేశాను|పంపాను|పంపించాను|నమోదు చేశాను|"
                     r"लिख दिया|जोड़ दिया|भेज दिया|बदल दिया)|\bI(?:'ve| have)? (?:wrote|written|added|updated|marked|sent|recorded|reduced)\b", re.IGNORECASE)


def _figures(text: str) -> set[float]:
    return {float((a or b).replace(",", "")) for a, b in _MONEY.findall(text or "") if (a or b).strip(",")}


# "Shall I write it?" in the model's own words: the person would have to say yes twice (real model 2026-12-24).
_ASKS_TO_WRITE = re.compile(r"(?:నమోదు\s+చే|వేయ|వెయ్య|రాసుకో|రాయ|గుర్తించ|తీసుకోవ|అంగీకరించ|పెట్ట|చేర్చ|కలప|తగ్గించ|రికార్డ్\s+చే)\S*(?:నా|టారా|ాలా|వచ్చా)\s*\?|(?:दर्ज|लिख)\s*(?:कर\s*)?(?:दूँ|दूं|लूँ|लूं)\s*\?|"
                            r"\b(?:shall|should|may|can) I (?:write|record|mark|note|add|update|enter)\b", re.IGNORECASE)
_ASKS_CASH = re.compile(r"(?:డ్రాయర్|నగదు|క్యాష్)[^.!?]*(?:ఎంత|లెక్క)[^.!?]*\?|(?:दराज|कैश|नकद)[^।!?]*कितन[^।!?]*\?|\bhow much cash\b[^.!?]*\?", re.IGNORECASE)
_ASKS_CANCEL = re.compile(r"రద్దు\s+చే[^.!?]*\?|रद्द\s+कर[^।!?]*\?|\b(?:shall|should) I cancel\b", re.IGNORECASE)
_SCRIPT = {"te": re.compile(r"[\u0c00-\u0c7f]"), "hi": re.compile(r"[\u0900-\u097f]")}


def wrong_words(reply: str, known: str, said: str, language: str = "", worked: Any = ()) -> str:
    """Why this answer may not be shown ("" = fine): money that is in no record, or a claim that something was written."""
    if _ASKS_TO_WRITE.search(reply):
        return ("you asked in words whether to write it. Call `propose` now with what they told you (no way of paying said = cash). Only when "
                "you do not know who, what or how much, ask for that one thing and nothing else.")
    if _ASKS_CANCEL.search(reply):
        return "you asked in words whether to cancel. Call `propose` with bill_cancel (or order_no) now: their yes is asked with it."
    if _ASKS_CASH.search(reply):
        return "never ask how much cash is there. To close the day call `propose` with day_close and no rupees: the figure of the books is shown for their yes."
    # "I added 6 weights" after the calculator is a sum, not a change in the books.
    if _CLAIMS.search(re.sub(r"కలిపాను|కలిపేశాను|जोड़ दिया|\bI(?:'ve| have)? added\b", "", reply) if worked else reply):
        return "nothing was written: ASKODOX writes only after propose and their yes. Do not say it is done."
    # A total the calculator gave is as good as one in the books (owner 2026-12-29: the right total was sent back three times).
    odd = _figures(reply) - _figures(known) - exact_sums.numbers(said) - set(worked)
    if odd:
        return f"{', '.join(f'₹{n:g}' for n in sorted(odd))} is not in the records. Use only figures written there. A sum of numbers they gave or showed = call `calculate` first and say its figure. (About selling online: call `in_hand` with every figure told so far and use its figures.)"
    if exact_sums.FACTS in said:  # weights and counts of a photo carry no rupee sign: a total from the model's own head is caught too
        own = {n for n in exact_sums.numbers(reply) - exact_sums.numbers(known) - exact_sums.numbers(said) - set(worked) if n > 31}
        if own:
            return f"{', '.join(f'{n:g}' for n in sorted(own))} is your own sum. Call `calculate` with every row of the photo and say its figure."
    if _foreign(reply, language):
        return f"you answered in another language. Answer in {_LANG[language]}"
    return ""


def _spoken_dates(reply: str, language: str, today: Any) -> str:
    """2026-12-24 is never said that way."""
    def words(found: Any) -> str:
        try:
            return _date_words(found.group(0), today, language)
        except ValueError:
            return found.group(0)
    return re.sub(r"\b\d{4}-\d{2}-\d{2}\b", words, reply)


def _own_language(reply: str, language: str) -> str:
    """Lines in another language beside the answer (the model thinking aloud in English) are not for the shop keeper."""
    lines = [line for line in reply.split("\n") if line.strip()]
    mine = [line for line in lines if language not in _SCRIPT or _SCRIPT[language].search(line) or not re.search(r"[A-Za-z]{2,}(?:\W+[A-Za-z]{2,}){3,}", line)]
    return "\n".join(mine) if any(_SCRIPT[language].search(m) for m in mine if language in _SCRIPT) else reply


def _foreign(reply: str, language: str) -> bool:
    """Not in their language: none of its letters, or more English than it (a shop's name and "GST" are fine)."""
    own = len(_SCRIPT[language].findall(reply)) if language in _SCRIPT else 1
    if not own and re.search(r"[\u0900-\u0d7f]", reply):  # "motham weight entha" was answered in Tamil (real model 2026-12-29)
        return True
    return language in _SCRIPT and len(re.findall(r"[A-Za-z]", reply)) > own


def _then_bill(wrote: dict[str, Any], changes: list[dict[str, Any]], desk: Desk, ask: Callable[..., dict[str, Any]], language: str) -> dict[str, Any]:
    """The new item is in the list; the bill they wanted it for is asked at once (real model 2026-12-30: "sold 1 kg broiler, make
    the bill" ended at "added", the bill was forgotten). Only a bill that waits for their yes is taken; anything else = as before."""
    if not wrote["wrote"] or not any(c.get("then_bill") for c in changes):
        return wrote
    try:
        more = turn(wrote["state"], "The item is in the shop now. Make the bill I asked for before, with ALL its goods as I said them.", desk, ask=ask, language=language)
    except Exception:  # what was written stands, whatever happens to the rest
        return wrote
    waits = (more or {}).get("state", {}).get("waiting") or {}
    if not waits or any(c["kind"] != "bill" for c in waits["changes"]):
        return wrote
    reply = wrote["reply"] + "\n" + more["reply"]
    talk = [*wrote["state"]["talk"][:-1], {"role": "assistant", "text": reply}]
    return {**more, "reply": reply, "wrote": wrote["wrote"], "state": {**more["state"], "talk": talk, "last": reply}}


def turn(state: dict[str, Any], words: str, desk: Desk, *, ask: Callable[..., dict[str, Any]], language: str = "te",
         before: Optional[list[dict[str, Any]]] = None, facts: str = "") -> Optional[dict[str, Any]]:
    """One thing the shop keeper said -> {"reply", "chips", "state", "wrote", "billed" = the shop a bill was just made for,
    "bills" = the bills made now, drawn under the answer as the shop's own paper};
    None = not for this talk (nothing changed). ``facts`` = what a photo sent with these words shows.
    ``ask(system=, tools=, messages=)`` = one model call."""
    words = str(words or "").strip()[:1500]
    said = re.sub(r"[.!,।\s]+", " ", words).strip().casefold()
    waiting = state.get("waiting") or None
    # A yes counts only for the question it follows: after other words in between, the same thing is asked again (real model
    # 2026-12-24: "no, 250" got a question back, and the next "yes" wrote the old 200).
    asked = bool(waiting) and bool(state.get("asked"))
    today, at = desk.now().date(), _at(language)
    talk = list(state.get("talk") or []) or [
        {"role": "assistant" if t.get("role") == "assistant" else "user", "text": exact_sums.cut(t.get("text"), 600)}
        for t in (before or [])[-10:] if str(t.get("text") or "").strip()]
    shown = exact_sums.with_facts(words, facts)
    calls = 0
    written = list(state.get("wrote") or [])[-3:]  # what ASKODOX itself wrote in this talk, for the words that follow

    def done(reply: str, *, waits: Any = None, wrote: int = 0, asks: bool = False, chips: tuple[str, ...] = (), billed: str = "", bills: tuple[dict[str, str], ...] = ()) -> dict[str, Any]:
        kept = [*talk, {"role": "user", "text": shown}, {"role": "assistant", "text": reply}][-KEEP_TURNS:]
        return {"reply": reply, "chips": list(CHIPS.get(language, CHIPS["en"])) if asks else list(chips), "wrote": wrote, "calls": calls, "billed": billed, "bills": list(bills),
                "state": {"talk": kept, "waiting": waits, "asked": asks, "last": reply, "wrote": written},
                # The one business this is about, when it is sure: the app stands there (my_places.py).
                "business": next(iter(about)) if len(about := {str(c.get("business") or "") for c in (waits or {}).get("changes") or []} or {billed}) == 1 else ""}

    def finishing(yes: bool) -> dict[str, Any] | None:
        """Their answer to ASKODOX's own question about goods that run out: the messages, or a quiet week."""
        offer = next((c for c in waiting["changes"] if c["kind"] == runs_out.OFFER), None) if waiting else None
        return done(runs_out.answer(desk, offer, yes, language)) if offer else None

    def write() -> dict[str, Any]:
        if (told := finishing(True)) is not None:
            return told
        good, bad = [], []
        for n, c in enumerate(waiting["changes"]):
            try:
                desk.write(c, f"talk-{waiting['id']}-{n}")
                good.append(c)
            except PosError as error:
                bad.append((c, error))
        lines = [say(c, language, today) for c in good]
        for before, now in (("ధరలు మారతాయి", "ధరలు మారాయి"), ("दाम बदलेंगे", "दाम बदल गए"), ("prices change.", "prices changed."), ("వద్దని చెప్తాం", "వద్దని చెప్పాం")):
            lines = [line.replace(before, now) for line in lines]
        reply = ""
        written[:] = [*written, *lines][-3:]
        if good:
            told = all(c["kind"].startswith("order_") for c in good)
            if all(c["kind"] == "day_close" for c in good):
                lines[0] = ("రోజు ముగించాను. ", "दिन बंद कर दिया। ", "The day is closed. ")[at] + lines[0]
            mine = {"bill": ("బిల్లు వేశాను. ", "बिल बना दिया। ", "The bill is made. "), "bill_cancel": ("రద్దు చేశాను. ", "रद्द कर दिया। ", "Cancelled. "),
                    "purchase": ("కొన్న బిల్లు సేవ్ చేశాను. ", "ख़रीद का बिल सेव कर दिया। ", "The bill is saved. "), "purchase_cancel": ("రద్దు చేశాను. ", "रद्द कर दिया। ", "Cancelled. "),
                    "item_new": ("చేర్చాను. ", "जोड़ दिया। ", "Added. "), "worker_new": ("చేర్చాను. ", "जोड़ दिया। ", "Added. "), **shop_reach.DONE, **runs_out.DONE, "day_close": ("", "", "")}.get(good[0]["kind"])
            reply = mine[at] + lines[0] if mine and len(good) == 1 else ((("చెప్పాను. ", "बता दिया। ", "Told. ") if told else ("రాశాను. ", "लिख दिया। ", "Done. "))[at] + lines[0]) if len(good) == 1 else \
                (("అన్నీ అయ్యాయి." if told else "అన్నీ రాశాను.", "सब हो गया।" if told else "सब लिख दिया।", "All done." if told else "All written.")[at] if not bad else ("ఇవి రాశాను:\n", "ये लिख दिए:\n", "These are written:\n")[at] + "\n".join(lines))
        bought = [c for c in good if c["kind"] == "purchase"]
        if bought:  # where it went (owner 2026-12-25: "it does not show where it was saved")
            reply += ("." if not reply.endswith((".", "।")) else "") + (
                (" స్టాక్‌లో కూడా కలిపాను." , " स्टॉक में भी जोड़ दिया।", " The stock went up too.")[at] if all(g["tracked"] for c in bought for g in c["goods"]) else "") + (
                f" ఎప్పుడైనా “{BOUGHT_CHIP[0]}” అంటే చూపిస్తాను.", f" कभी भी “{BOUGHT_CHIP[1]}” कहिए, दिखा दूँगा।", f" Say “{BOUGHT_CHIP[2]}” any time to see it.")[at]
        opened = next((c for c in good if c["kind"] == "link" and c["on"]), None)
        if opened:  # the link itself, ready to send
            desk.in_view = opened["business"]
            reply = mine[at] + shop_reach.share_link(desk, "", language) if mine and len(good) == 1 else reply
        if bad:
            from app.services.error_words import telugu

            why = "\n".join(f"{c['name']}: {(telugu(e.message) or e.message) if language == 'te' else e.message}" for c, e in bad)
            reply += ("\n" if reply else "") + ("ఇది కాలేదు: ", "यह नहीं हुआ: ", "This could not be done: ")[at] + why
        return done(reply, wrote=len(good), chips=(BOUGHT_CHIP[at],) if bought else (),
                    billed=next((c["business"] for c in good if c["kind"] == "bill"), ""),
                    bills=tuple({"business": c["business"], "invoice": c["invoice"]} for c in good if c["kind"] == "bill")[:3])

    if asked and (said in _YES or said in _SAVE and all(c["kind"] == "purchase" for c in waiting["changes"])):
        return _then_bill(write(), waiting["changes"], desk, ask, language)
    if waiting and said in _YES:  # a yes after other words in between: the exact figures once more, never a guess
        return done(question(waiting["changes"], language, today, desk.shops), waits=waiting, asks=True)
    if waiting and said in _NO:
        return finishing(False) or done(("సరే, ఏమీ రాయలేదు.", "ठीक है, कुछ नहीं लिखा।", "Okay, nothing was written.")[at])
    if waiting and said in _EDIT:
        return done(("ఏం మార్చాలో చెప్పండి.", "क्या बदलना है, बताइए।", "Tell me what to change.")[at], waits=waiting)

    if not desk.shops:
        return None
    look = desk.look()
    held = (("WAITING FOR THEIR YES: " if asked else "NOT AGREED YET: ") + question(waiting["changes"], "en", today)) if waiting else "Nothing is waiting for their yes."
    if written:  # real model 2026-12-25: it said the bill it had just made was never made
        held += "\nALREADY WRITTEN in this talk after their yes, it is true and in the books: " + " | ".join(written)
    messages: list[dict[str, Any]] = []
    for t in talk:  # the model wants turns one after the other, the person first
        if messages and messages[-1]["role"] == t["role"]:
            messages[-1]["content"] += "\n" + t["text"]
        elif messages or t["role"] == "user":
            messages.append({"role": t["role"], "content": t["text"]})
    if messages and messages[-1]["role"] == "user":
        messages.append({"role": "assistant", "content": "…"})
    messages.append({"role": "user", "content": shown})
    known, note, checked, spare = look, "", 0, ""
    told_all = shown + "\n" + "\n".join(t["text"] for t in talk)
    worked: set[float] = set()  # what the calculator gave in this turn
    for _round in range(MAX_ROUNDS):
        data = ask(system=SYSTEM % {"language": _LANG.get(language, "the language they write in, in its own script."),
                                    "today": today.strftime("%Y-%m-%d, %A"),
                                    "days": ", ".join((today + timedelta(days=n)).strftime("%A %Y-%m-%d") for n in range(1, 9)), "look": look, "waiting": held} + note,
                   tools=[*TOOLS, FILL_SHOP] if desk.fills else TOOLS, messages=messages)
        calls += 1
        blocks = [b for b in (data.get("content") or []) if isinstance(b, dict)]
        uses = [b for b in blocks if b.get("type") == "tool_use"]
        reply = " ".join(re.sub(r"[*_#`]+", "", str(b.get("text") or "")).strip() for b in blocks if b.get("type") == "text").strip()
        reply = _own_language(reply, language)
        if not uses:
            why = wrong_words(reply, known, told_all, language, worked) if reply else "say something to the shop keeper."
            if not why or (checked >= 2 and why.startswith("you answered in another language") and language in _SCRIPT and _SCRIPT[language].search(reply)
                           and len(re.findall(r"[A-Za-z]", reply)) < 60):
                return done(_spoken_dates(reply, language, today), waits=waiting)
            print(f"ASKODOX SHOP TALK sent back: {re.sub(r'[0-9]', '#', why)[:90]}", flush=True)  # the reason only, no figures and nobody's words
            if why.startswith("you answered in another language"):
                spare = reply  # true words from the books: better than the ordinary chat, which has no books (real model 2026-12-27)
            if checked >= 2:
                break
            checked += 1
            note = f"\n\nBEFORE YOU ANSWER THIS TIME: {why}"
            continue
        answers = []
        for use in uses:
            given, name = use.get("input") if isinstance(use.get("input"), dict) else {}, use.get("name")
            failed = False
            try:
                if name == "leave":
                    return None
                if name == "fill_shop" and desk.fills:
                    line = _own_language(re.sub(r"[*_#`]+", "", str(given.get("say") or "")).strip()[:240], language)
                    if not line or re.search(r"\d", line):  # a rate is only said by the page that made it
                        line = ("మీ షాప్ ఐటమ్స్, రేట్లు నేనే నింపుతాను. చూసి సరే అనండి.", "आपकी दुकान का सामान और दाम मैं भर देता हूँ। देखकर हाँ कहिए।",
                                "I will fill in the items and rates of your shop. Look at them and say yes.")[at]
                    return {**done(line), "page": "shop_ready"}
                if name == "propose":
                    changes = desk.with_rates([desk.check(c, language) for c in given.get("changes") or [] if isinstance(c, dict)])
                    if not changes:
                        raise ToolError("Give the changes.")
                    if len({c["kind"] == "day_close" for c in changes}) > 1:
                        raise ToolError("The day is closed last, on its own: propose the other changes first and say the day comes after them.")
                    paid = [c for c in changes if c["kind"] == "due_paid"]
                    heard = [int(n.replace(",", "")) * 100 for n in re.findall(r"(?<!\d)\d[\d,]*(?!\d)", words) if n.strip(",")]
                    if len(paid) == len(changes) == 1 and len(heard) == 1 and heard[0] > paid[0]["paise"] + paid[0]["left"]:
                        raise TooMuch(f"They said {rupees(heard[0])} came, but {paid[0]['name']} owes only {rupees(paid[0]['paise'] + paid[0]['left'])}.",
                                      heard[0], {**paid[0], "paise": paid[0]["paise"] + paid[0]["left"], "left": 0})
                    if waiting and changes == waiting["changes"] and asked:
                        raise ToolError("That is the same as before, and they did not simply agree. Read their last words again: what did they "
                                        "change? A number they gave replaces the old one.")
                    spots = [(c["kind"].split("_")[0], c["business"], c.get("ref") or c.get("product") or c.get("order") or json.dumps(c.get("goods") or c.get("bills") or c["name"], ensure_ascii=False),
                              c.get("date", "") or c.get("month", "")) for c in changes]
                    if len(set(spots)) != len(spots):
                        raise ToolError("The same person or item is there twice: give each one once.")
                    owed = [c for c in changes if c["kind"] == "bill" and c["how"] == "upi"]
                    show = desk.qr(owed[0]["business"], owed[0]["total"]) if desk.qr and len(owed) == 1 else ""
                    if show:  # their own UPI QR with the amount, for the customer to scan
                        show = "\n[" + ("QR చూపించు", "QR दिखाएँ", "Show the QR")[at] + f"]({show})"
                    return done(question(changes, language, today, desk.shops) + show, asks=True, waits={"id": uuid.uuid4().hex[:12], "changes": changes})
                if name == "confirm":
                    if not asked:
                        raise ToolError("Nothing is waiting for a yes. Use propose first.")
                    return write()
                if name == "drop":
                    return finishing(False) or done(("సరే, ఏమీ రాయలేదు.", "ठीक है, कुछ नहीं लिखा।", "Okay, nothing was written.")[at])
                if name == "remind":
                    return done(desk.remind(given.get("id"), language), waits=waiting)
                if name == "running_out" and desk.out is not None:
                    return done(runs_out.messages(desk, given.get("id"), language), waits=waiting)
                if name == "gst_message":
                    return done(desk.gst_message(given.get("id"), given.get("month"), language), waits=waiting)
                if name == "share_link" and desk.reach is not None:
                    try:
                        return done(shop_reach.share_link(desk, given.get("id"), language), waits=waiting)
                    except shop_reach.NoLink as none:  # made at once, after one yes: never "shall I?" in words first
                        first = [desk.check({"kind": "link", "id": none.shop, "on": True}, language)]
                        return done(question(first, language, today, desk.shops), asks=True, waits={"id": uuid.uuid4().hex[:12], "changes": first})
                if name == "customers" and desk.reach is not None:
                    told = shop_reach.customers(desk, given)
                elif name == "cameras" and desk.eyes is not None:
                    told = shop_eyes.cameras(desk, given.get("id"))
                elif name == "where_is" and desk.eyes is not None:
                    told = shop_eyes.where_is(desk, given, language)
                elif name == "find_items":
                    told = desk.find_items(given.get("names"))
                elif name == "bills":
                    told = desk.bills_of(given)
                elif name == "bought_bills":
                    told = desk.bought(given)
                elif name == "salaries":
                    told = desk.salaries(given.get("month"))
                elif name == "gst":
                    told = desk.gst(given.get("month"))
                elif name == "in_hand":
                    told = desk.in_hand(given)
                elif name == "calculate":
                    told, figures = exact_sums.run(given, told_all + "\n" + known)
                    worked |= figures
                elif name == "month_of":
                    told = desk.month_of(given.get("id"), given.get("month"))
                else:
                    raise ToolError("No such tool.")
                known += "\n" + told
            except TooMuch as more:
                if len(given.get("changes") or []) == 1:
                    name, due = more.only["name"], rupees(more.only["paise"])
                    tell = (f"{name} బాకీ {due} మాత్రమే ఉంది, {rupees(more.said)} కాదు.", f"{name} का बकाया सिर्फ {due} है, {rupees(more.said)} नहीं।",
                            f"{name} owes only {due}, not {rupees(more.said)}.")[at]
                    return done(tell + " " + question([more.only], language, today, desk.shops), asks=True,
                                waits={"id": uuid.uuid4().hex[:12], "changes": [more.only]})
                told, failed = str(more), True
            except ToolError as error:
                told, failed = str(error), True
                known += "\n" + told
            except exact_sums.SumError as error:
                told, failed = str(error), True
            except PosError as error:
                told, failed = error.message, True
            answers.append({"type": "tool_result", "tool_use_id": use.get("id"), "content": told, **({"is_error": True} if failed else {})})
        messages += [{"role": "assistant", "content": blocks}, {"role": "user", "content": answers}]
    if spare:
        return done(_spoken_dates(spare, language, today), waits=waiting)
    raise RuntimeError("the model gave no usable words")


class TalkStore:
    """One running talk per person: the last words and what waits for a yes. Gone after ``FRESH_S``."""

    def __init__(self, db_path: str) -> None:
        self.db_path = db_path
        with closing(self._connect()) as conn, conn:
            conn.execute("CREATE TABLE IF NOT EXISTS shop_talks (app_user_id TEXT PRIMARY KEY, state TEXT NOT NULL, at REAL NOT NULL)")
            conn.execute("CREATE TABLE IF NOT EXISTS shop_bill_reads (id TEXT PRIMARY KEY, app_user_id TEXT NOT NULL, business_id TEXT NOT NULL,"
                         " bill TEXT NOT NULL, at REAL NOT NULL, entered INTEGER NOT NULL DEFAULT 0)")

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path, timeout=10)
        conn.row_factory = sqlite3.Row
        return conn

    def get(self, user: str) -> dict[str, Any]:
        with closing(self._connect()) as conn, conn:
            conn.execute("DELETE FROM shop_talks WHERE at < ?", (time.time() - FRESH_S,))
            row = conn.execute("SELECT state FROM shop_talks WHERE app_user_id = ?", (user,)).fetchone()
        return json.loads(row["state"]) if row else {}

    def peek(self, user: str) -> dict[str, Any]:
        """The same for a look on many turns: no tidying, no write lock."""
        from app.database.reader import read_conn

        row = read_conn(self.db_path).execute("SELECT state, at FROM shop_talks WHERE app_user_id = ?", (user,)).fetchone()
        return json.loads(row[0]) if row and row[1] >= time.time() - FRESH_S else {}

    def keep_bill_read(self, user: str, business: str, bill: dict[str, Any]) -> None:
        """A supplier bill the camera / chat card just read: "save it" said later, or after the app was closed, still finds it."""
        if not bill.get("lines"):
            return
        text = json.dumps(bill, ensure_ascii=False, sort_keys=True)
        mark = hashlib.sha1(f"{user}|{business}|{text}".encode()).hexdigest()[:20]
        with closing(self._connect()) as conn, conn:
            conn.execute("DELETE FROM shop_bill_reads WHERE at < ?", (time.time() - READ_DAYS * 86400,))
            conn.execute("INSERT INTO shop_bill_reads (id, app_user_id, business_id, bill, at) VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET at = excluded.at", (mark, user, business, text, time.time()))

    def bill_reads(self, user: str) -> list[dict[str, Any]]:
        with closing(self._connect()) as conn:
            rows = conn.execute("SELECT * FROM shop_bill_reads WHERE app_user_id = ? AND at >= ? ORDER BY at DESC LIMIT 5", (user, time.time() - READ_DAYS * 86400)).fetchall()
        return [{"id": r["id"], "shop": r["business_id"], "bill": json.loads(r["bill"]), "entered": bool(r["entered"]), "at": datetime.fromtimestamp(r["at"], IST).isoformat()} for r in rows]

    def bill_entered(self, user: str, ref: str = "", business: str = "") -> None:
        """Entered: this read, or (from the card / page, which knows no read) the shop's newest one. Kept, so "save it" said again
        is answered with "it is saved", never with a fresh start."""
        with closing(self._connect()) as conn, conn:
            row = conn.execute("SELECT id FROM shop_bill_reads WHERE app_user_id = ? AND (id = ? OR (? != '' AND business_id = ?)) ORDER BY at DESC LIMIT 1", (user, ref, business, business)).fetchone()
            if row:
                conn.execute("UPDATE shop_bill_reads SET entered = 1 WHERE id = ?", (row["id"],))

    def hint(self, user: str, words: str, business_id: str) -> None:
        """The shop's ask bar read these words as dues / stock / attendance: the chat's turn that follows starts here."""
        self.save(user, {**self.get(user), "hint": {"words": str(words or "").strip(), "shop": business_id}})

    def save(self, user: str, state: Optional[dict[str, Any]]) -> None:
        with closing(self._connect()) as conn, conn:
            if not state:
                conn.execute("DELETE FROM shop_talks WHERE app_user_id = ?", (user,))
            else:
                conn.execute("INSERT INTO shop_talks (app_user_id, state, at) VALUES (?, ?, ?) ON CONFLICT(app_user_id) DO UPDATE SET"
                             " state = excluded.state, at = excluded.at", (user, json.dumps(state, ensure_ascii=False), time.time()))


def goes_on(state: dict[str, Any], words: str, history: list[dict[str, Any]]) -> bool:
    """These words belong to the running talk: the last thing ASKODOX said in the chat came from it, or the shop's own ask bar
    just handed these very words over."""
    if state.get("hint"):
        if state["hint"].get("words") == str(words or "").strip():
            return True
    last = str(state.get("last") or "").strip()
    said = next((str(t.get("text") or "").strip() for t in reversed(history or []) if t.get("role") == "assistant"), "")
    return bool(last) and _bare(said)[:80] == _bare(last)[:80]


def _bare(text: str) -> str:
    return re.sub(r"\s+", " ", re.sub(r"\]\([^)]*\)|[\[\]*_#]", "", text)).strip()


def erase_in(conn: sqlite3.Connection, user: str) -> None:
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'shop_talks'").fetchone():
        conn.execute("DELETE FROM shop_talks WHERE app_user_id IN (?, ?, ?, ?, ?, ?)", (user, user + WORK, user + SUMS, user + TO_PAY, user + KEEP, user + SCREENS))
    if conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'shop_bill_reads'").fetchone():
        conn.execute("DELETE FROM shop_bill_reads WHERE app_user_id = ?", (user,))
