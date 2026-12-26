# Full setup: the five parts still to build (2026-12-26 night)

Reads on top of `brief.md` (what the owner decided) and `../talk-only/brief.md` (cards go, the brain talks). This file says HOW, and the names the
parts use to meet each other. Everything is for staff + testers until the owner has tried it on his phone; nothing old is removed before his ok.
Rules for all parts: prices, sums, taxes, limits and "who may do what" are code; the model only talks and calls tools. Nothing here holds a
customer's money. No new question list, no card per question. Every write is safe to repeat. An estimate is always called an estimate.

## A. A shop joins by a talk, for real (`join_open.py`, `/api/me/join-talk` with `real: true`)
Today `join_talk.py` ends in a practice. With `real` the same talk ends in a shop.
1. The file gets four things more: `state` (the State of India; the AI may know it from the town, the person sees it on the paper), `ways`
   (comes to the shop / sent home, how far in km, fee), `upi` (typed or said id that matches `name@bank`, or the text of the shop's own QR which
   the PHONE reads from the photo), `cash_only` (they said they take no UPI). The rule "never ask bank details" stays; a UPI id is not one.
2. The paper cannot be agreed to in real mode while one of these is open: kind, name, town + State, at least one thing or person with a price
   (or "price is told after seeing"), how people get it, UPI or "only cash". Everything else may stay open and is shown as open.
3. Yes -> `join_open.open_shop(user, talk_id, file)`, once per talk (the talk id is the key): `shop_autosetup.create` -> items with prices
   (`add_product`; no price = `ask_price`) -> doctors of a hospital through `hospital_kit` -> hours, address, map pin -> the answers they gave
   -> `shop_qa` -> the delivery limits -> their UPI as payment method. A part that fails is told in words with what to do; the shop stands.
   The same person with a shop of the same name: that shop is filled further, never a second one.
4. The new shop has status `setup`: not found by anybody, takes no orders, except a TEST ORDER of its own owner.
5. TEST ORDER: the join talk opens the shop's own seller (`counter_talk`, same page) as a customer. The order is marked `test`: it rings the
   shop like a real one, the owner accepts it, sees the bill and the UPI button (the name shown in his UPI app proves the id), and then the
   order closes itself. A test order never makes a bill number, a sale, a due, stock movement or a count in a plan.
6. "Did it all come right?" yes -> status `open`, the trial of part B begins, the shop's link is shown. No -> the talk goes on and repairs.
   Not tested today -> one reminder next day, one after three days, then silence; the shop stays `setup`.
Goes wrong: no items told -> photo or later, stays `setup`; wrong UPI -> name in the UPI app does not match, he says so, changed by talk;
app closed in the middle -> the same talk goes on from THE FILE; two phones -> second answer waits (`_claim`).

## B. Month plans, trial, GST (`shop_plans.py` + `online_plans.py`)
1. Three plans more in `PLANS`, family `online`: `online_100` 2,999 (100 orders, 3,000 credits), `online_300` 7,999 (300, 7,000, camera),
   `online_1000` 24,999 (1,000, 20,000, camera). `camera_addon` 499 for the first. Family `shop` (299 to 1,999) stays; ranks and
   "replaces the smaller plan" work inside one family only. Prices live in `growth_plans` as today and are edited in the Command Center;
   order numbers, credits, the Rs 30 and trial numbers live in the plan settings, also editable. A running month keeps what it was sold with.
2. ONLINE ORDER = a customer's own order from their own phone, takeaway or delivery (link, QR, app, talk). Not counted: table orders, the
   counter, the entrance phone, print, test orders. Counted once, when the shop ACCEPTS; given back when it is then cancelled or refused.
3. Over the number: Rs 30 from the shop owner's recharge (ledger feature `online_order`, ref = order id). No money there: this order still goes
   through and is written as owed; from then on `may_take(business)` is False: customers hear kindly that the shop takes no online orders now
   and how to reach it; the counter and all free work go on. Told at 80%, at 100% and when it pauses; one tap to the plans.
4. TRIAL `online_trial`: free, 15 days or 50 orders, whichever is first; once for a shop, a phone, a UPI id and a GSTIN. A total limit in rupees
   for all trials together (orders used x cost of one order); at the limit new shops wait and are told so. Day 1 / 7 / 13 / 15 words.
5. Switch `online.state`: off (default: counts only, stops nobody) / test (billing testers) / on. On is refused while Play billing is not
   ready, as today.
6. GST: 18% on top of a plan at the checkout, shown apart (plan, GST, total), kept with the purchase. FOOD: 5% inside the price of an online food
   order, switch `gst.food_by_app` (default off until the CA says yes): on = taken from the shop's recharge, written in `gst_owed`, never income.
   A shop without GST selling goods: never anything cut. Home service: `open`, never charged.
7. A shopper's talk is free, with a day limit (`talk.free_a_day`, 200 answers); reaching it is told in words, the order page still works.

## C. One page "ఆస్కోడాక్స్ ఈ రోజు" (`company_today.py`, GET `/admin/cc/today?day=`, console view `today`, first in the menu)
Sections, each row marked `measured` or `estimate`: money that came in (plans, recharges; GST kept apart as not ours); cost per service (Haiku, voice,
hearing, camera, SMS, search, maps, images, server) from `ai_usage_daily`, `ai_talk_costs` and the typed month bills; cost of one order =
measured talk cost of the day / orders + the estimated rest; trials (running, days and orders used, rupees used of the limit); the way of a
new shop and of a buyer as steps with how many stopped at each; care waiting and how long; the reports of part E with yes / change / no; and
every price, limit and switch of B, D, E in boxes on the same page. A day with no data says "no data", never 0. No second copy of
`usage_report`, `own_bills`, `ops_alerts`, `support_desk`: their figures are read.

## D. Care by AI for an order (`order_care.py`, `/api/me/order-care`, inside the talks)
1. Any trouble about an order lands in ONE case (table `care_cases`, one open case per order + kind): from `about_order` trouble, the order page,
   "talk to customer care", or the clock (shop silent, late, paid but nobody looked, given but money not back).
2. The judge looks at facts only: order, times, bill, payment words, photos with the existing readers, the shop's own rules. CODE decides which ways are
   open: explain / ask the shop / shop gives part back (`fair_deal`) / goods back (`pos_returns`) / shop cancels and gives money back. The
   model says it kindly and may only propose an open way. It never promises money, never says who lied, never shows one side's marks to the other.
3. Money is given back by the SHOP. It gets the case with yes / change / no, 30 minutes for food, 24 hours otherwise. No answer -> told again ->
   the case goes to an ASKODOX person (existing staff task queue) with everything on one page. Shops that leave cases unanswered are shown
   to staff; hiding a shop is a person's decision.
4. The customer is told at each step, once. The case closes with the customer's "all right" or after 3 days of silence following a solution.
   Danger, abuse, medicine: straight to the emergency words and a person.

## E. ASKODOX's own company agents (`company_agents.py`, night job, Command Center only)
1. ONE engine; ROLES = data: ceo, cfo, sellers, marketing, social, audit, care. Each = {what it reads (functions that already exist), what it is
   asked, how many lines, which proposals it may make}. Facts are counted by code; ONE Haiku call a role a night; a role with no new facts makes
   no call. The night's cost is capped (`company.rupees_a_night`, 10) and shown.
2. A report = at most 3 lines + at most 2 proposals {what, why, prepared text}. Every number in it must stand in its facts, else that line is dropped.
3. A proposal waits for the owner: yes / change / no. Yes only marks it and opens the page or the ready text where he does it himself. Kinds: `post`,
   `call_shop`, `fix`, `price`, `offer`. No kind sends, posts, pays, changes a price or runs code.
4. SOCIAL: on Sunday night the plan of the week: day, time, page (YouTube / Facebook / Instagram / WhatsApp status), words, picture idea from a shop's
   photos only with that shop's yes. Each morning today's posts with "copy". Pictures are drawn only after a tap (they cost).
5. GET `/admin/cc/company-agents` {roles, reports, week}, POST `/admin/cc/company-agents/proposals/{id}` {answer, words}, PUT `.../settings`.
   No menu entry of its own: part C draws it.

## F. Rides, parcels, a delivery person, repair at home: the practice becomes real (`demand_real.py`)
`demand_talk.py` stays the talk. With `real: true` (staff + testers) its steps write into what exists: ride / parcel -> `delivery_jobs` with
`dispatch`; repair or work at home -> `service_orders` / the shop engines; order brought -> `pos_delivery_jobs`. The person speaks as the CUSTOMER only;
the other side is a real worker's phone: the offer, yes / other price / no by talk in the same page when he opens it from the push. The
customer's 4-digit number, prices, minimum, cancel rules and location sharing are those of the engines. Nobody found -> said honestly, tried again
for 10 minutes if they want, then the outside app link. A worker joins by the join talk (kind = his work): papers are asked by the existing
paper page, staff check them, until then no work is given. Insurance = the existing advisor desk. Loans: explained, never a lead.

## Meeting points (names are binding)
- `shop_plans(container)` gets `online_ok(business_id) -> {"ok": bool, "why": str}`, `count_order(order_row)`, `give_back_order(order_id)`,
  `start_trial(business_id, *, phone, upi) -> dict`. Part A calls `start_trial`; the order engine calls the other three. Test orders never.
- `pos_desk_orders.is_test INTEGER DEFAULT 0` (part A) is read by B, C, D: never counted, never a case.
- `ai_usage_meter.talk_report(db, days, kind)` is the measured cost of talks.
- `order_care.waiting(db) -> list` and `company_agents.latest(db) -> dict` are read by part C; part C shows "not yet" when they are missing.

# BINDING after the first fresh review of D, E, F (wins over the text above)

## D
- The truth stays in the rows that exist (`pos_desk_orders`, `pos_fair`, `pos_returns`, payment requests). `care_cases` keeps only: order, kind, opened by, next
  action time, staff step, closed. State is worked out on every read and tick, so a shop's answer on an old screen closes or moves the case by itself.
- Money said but not confirmed (`pay_said_at` or a matched request) is never lost: `reject` / cancel first asks the shop "did it come?"; without an
  answer the order is closed with `refund_state = 'claimed'` and the care case stays open.
- One clock: `order_care` owns the reminders of orders it holds; `fair_tick` and the others leave those alone. A shop gets at most: at once, one
  reminder, "now a person of ASKODOX looks".
- Silence closes a case only when nothing is owed: never while `agreed`, `take_back`, refund `owed` / `claimed` or a return is open.
- A table stage x bill x kind -> open ways in code; "none: a person" is a way. "Take it back" said in the talk makes the return itself.
- A customer from the shop link (no sign-in) has the same care on their order page: a plain form and the state, by the page's token.
- To a person: the staff task holds the case id only (kind support, role customer_support); the case opens on an audited page, numbers masked; fixed outcomes
  (shop gives back / customer was wrong / closed with an explanation / shop hidden from new customers), each told to the customer. Account deletion and
  retention (180 days after closing) cover the table.

## E
- Text of customers or shops goes to the model only through `pii_mask`, shortened, without names. An answered or refused proposal has a key and is not made again
  for 14 days. "Change" + words = one redraft inside the night's cap. Shop photos: a yes per photo with withdrawal (table `company_photo_ok`); without one
  the plan says "own drawing" or words only. No new consent page tonight: until a shop has given it, no shop photo is used.

## F
- The offer to a worker is drawn at once by code (what, how far, price; yes / other price / no), no model call; a direct answer. 20 seconds for rides stay; a
  visit at home gets 3 minutes (`offer_seconds` per kind).
- Repair at home = `home_service` of the dispatcher for the coming + ONE new kept estimate on that job (lines, visit fee, total; the customer's yes; then work;
  more work = a new yes). The visit fee comes from the worker's saved rate, else staff's table; no booking without an amount the customer accepted.
- In real mode the tools `open_shop`, `visit_fee`, made-up people and the model's `km` do not exist: shops are found by the desk's own search and ordered from by
  `counter_talk`; both places need a pin or a geocoded address before the slip; km and fare come from the engine.
- Audience: real mode for staff + testers only, jobs carry `is_test`, a test job goes only to workers who are testers, and is in no figure. The flag for everybody
  stays off.
- Nobody found: the job keeps `retry_until` (10 minutes, only when the customer wants), a fresh list each round, nobody asked twice; the customer sees "still
  looking" and can stop it.

# BINDING after the first fresh review of A, B, C (wins over the text above)

## A
- No new status word: a shop in setup = `status = 'closed'` + `status_note = 'setup'` (every finder hides closed shops already). One helper
  `pos_store.in_setup(row)`. `set_status` to open is refused for it (`setup_test_first`); only the join talk opens it. Its owner alone may order there.
- `is_test` goes through `place`, `_announce` (the owner IS told, although he ordered), `confirm` (waits for his tap; no kitchen ticket, no stock) and `bill` (refused).
  The bill is a quote; the UPI link asks Rs 1. When he says it went right, or after a day, the order closes as cancelled, "test".
- The test fits the way of working: goods and dishes = the test order; hospital, booking, job card, monthly, classes, seats = they walk in as their own customer
  (the practice that exists) and say it is right; then it opens too.
- GST is on the paper: `gst` none / composition / regular + GSTIN (checked by `validate_gstin`). A regular shop's things need a rate they told
  (dishes of a restaurant: 5); without rates the shop stays in setup and the talk asks for them.
- "No, change this": after the first yes a changed file is shown again; the next yes runs `join_open.fill(shop, file)`, which finds each thing by name and
  changes or adds, never doubles. Same owner + same name + same town = the same shop.
- UPI: saved or found again, then set as THIS shop's collect method; pay links of an order use the shop's method first.
- The file's new field is `reach` {comes, home, km, fee}. The fee goes into the order rules (`delivery_fee_paise`) and onto every delivery bill of a customer
  as its own line, so the total they agree to is the total they pay.

## B
- Terms keep a snapshot of limits, credits, orders and price at the start. `online_trial` honours `ends_at`, its 500 credits are spendable like a plan's.
- The Rs 30 and the food GST come ONLY from the live recharge balance (new `AiCredits.take_live`), never plan or TEST credits, also when AI charging is off.
  Owed amounts are taken first at the next top-up; the shop then takes online orders again by itself. Rs 30 is without GST; 18% is shown and taken on top.
- Food GST switch stays OFF and cannot be put on until the shop's own invoice of an online food order carries no shop GST and says who pays it: built together
  or not at all. Tonight: the sums, `gst_owed` and the invoice change behind the switch, with tests; else the switch answers "not built".
- An order count goes back only when the order ends before `handed` / `out_for_delivery`, or when the customer's money is confirmed given back.
- Bookings, tokens, job cards and enquiries are not counted as online orders (owner to decide later); said on the plan page.
- `_unused` counts orders too. Unknown keys in the settings are kept. GST is added after every deduction, shown on page and checkout alike.
- Trial cost = measured `ai_talk_costs` of that shop + the estimated rest per order; the total cap uses that. Voice has its own day limit for a shopper
  (`talk.voice_free_a_day`, 60 spoken answers), then the words are written.
- `start_trial(business_id, *, phone, upi, gstin)`; a shop that never had a trial or plan gets the trial at its first online order. One name: `online_ok`.

## C
- `talk_report` gets `day=` (India day). Every figure of the page is of one India day or the month so far.
