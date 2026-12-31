# One counter: one AI seller behind the three doors, and CEO + CFO over it

Owner 2026-12-26: "join the CEO / CFO agents. There is self ordering, there is ordering on the desk phone, there are the
offline shops who order in it: join all three, everything must come on the phone." Before it: "I add AI to the existing
e-commerce to make it simple, and AI to offline shops."

## What is there
- Demo seller (`shopkeeper_talk.py`): talks well, but only invented goods, no order.
- Three doors that already make a REAL desk order (`pos_frontdesk.place`), each with its own small receptionist:
  the customer's phone (`/order-desk`, QR), the desk phone (`/pos/:id/desk-phone`), the shop's own counter (shop talk bill).
- Agents meeting (`agents_meeting.py`), free, facts only.

## What is built
1. `services/counter_talk.py`: ONE seller over the shop's OWN menu. `door` = `phone` (customer, by the shop's code) or
   `desk` (the shop's own entrance phone, a member of the shop signed in). The counter door stays the shop talk; all
   three end in the same Live orders.
   - Goods, prices, stock left, offers, address, delivery rule, the owner's own answers = read fresh from the shop at
     every turn. Unknown = `ask_shop` (the existing `_shop_qa`: owner is told once a day per question), never a guess.
   - The bill is worked out by the shop's own bill engine (`_bill_total`), the model never writes a price.
   - Bargain = the existing `PosBargain.offer` (the owner's rule decides, or the owner is asked). Not at the desk door.
   - NOTHING goes to the shop before the yes on the bill on the screen. Yes = code, not the model: `place()` with a
     `client_txn_id` made of the talk + the bill number, so a lost answer never makes a second order. Price changed since the bill was
     shown = the new bill is shown and asked again. "Pay first" shops: their own words are said and asked once more.
   - After it: the shop's REAL stage, told when it changes (no model call). Never the demo's clock.
   - The welcome is a fixed line (no model call), with "the same as last time?" for a returning customer.
2. `POST /api/me/counter-talk`, the answer has the same shape as the demo talk, so the same page draws it.
3. App: `AskodoxShopkeeperTalkScreen(code: | desk:)`; doors: a button on the order page and in the chat's shop menu card
   ("talk to the shop"), a mic button on the desk phone's welcome (comes back with the placed order to its own pay step).
4. Meeting of a shop: `cfo` (yesterday: sales, money in by way, given on due; all dues to come in; GST on the bills) and
   `ceo` (today's orders by door + the ONE thing to do first), only for those who may see reports. Free, no AI, no guess.

## Who
Staff and tester numbers only (`who_tests`), as the demo. Real orders though: the page says so before the yes.

## Not in it
Online payment through a gateway, home delivery fee (the desk has none), the "for searching" discount, ASKODOX's own
(company) CEO / CFO, other languages than te / hi / en for the fixed lines (English then).

## Review questions kept in mind
A stranger's shop id / closed shop / empty menu; item without price (`ask_price`); weighed goods in part; "for ₹100";
two taps on yes; a table's QR; the owner buying in his own shop; a shared desk phone never knows the person before.

## 2026-12-31: what the practice shop had comes into the real one
Owner: "every flow we settled in the demos comes into the real app, then we test it for real." First of five (buying, joining, rides / parcels / work, hospital, restaurant).
- `can` (sent by the app: see, turn, paper) = what this app can draw. The model hears of a tool only when the app has it, and only on the customer's own phone; the desk phone is shared, so it hands out nobody's papers.
- `see_on`: only a thing with a photo, never food. Same engine, limits and consent as the try-on page. `turn` = the seller's own video round the thing (turn-view), no saree-only page.
- The bill holds the shop's phone, the buyer's name and number (before the yes). After the yes it is kept (180 days, sealed) for orders that are fetched or sent, not for a table's.
- Shown later it carries what is true NOW (`paper_facts` from the order: shop's bill number, paid, due, taken off, cancelled), never what was true on the day. It says it is no tax invoice.
- No practice words on a real bill; paise are not rounded on paper.
Not in it: the packet's label for the shop (Live orders), a GSTIN on this paper (the shop's own invoice has it).
