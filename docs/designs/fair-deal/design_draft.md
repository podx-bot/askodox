# Fair deal: change money, compensation, orange mark (owner 2026-12-25)

Owner's words (21:17, 22:22, 22:29, "Yes" 22:30): nobody is blamed, customer / shop / delivery person are equal, none of them
loses. Pictures he approved: canvas T5RurPJEbGRDue6kYaKkLw. ASKODOX never holds money: every rupee below is a RECORD
between the people. Answers are అవును / సరిచెయ్యి / కాదు; the word ఆపు is never shown.

## Phase A -- change (చిల్లర). THIS BUILD
Only a delivery order with money still due in cash. Everything is optional: no step here may block an order or a delivery.

Table `pos_change` (one row per desk order): business_id, note_paise (what the customer will hand over, 0 = not said),
said_at, has ('' | yes | shop | no), given_paise, change_paise (frozen when the person at the door said it), door
('' | asked | agreed | not_yet | owed | settled), door_at, by_user, updated_at.

1. ORDER TIME. Order page, delivery: "క్యాష్ అయితే ఎంత నోటు ఇస్తారు?" chips made by code from the total: exact, then the next
   round amounts over it (100 / 200 / 500 / 1000 steps), and "UPI". Sent as `cash_note_paise`; a wrong value is dropped, the
   order still goes. Not said = asked again on the customer's order page and on the tracking link until delivered.
2. THE DELIVERY PERSON is told at once (push + on the job): bill, the note, change to carry. Answers: I have it / I take
   it from the shop / nowhere. "Nowhere" -> the customer hears "చిల్లర లేదు, యూపీఐ చేస్తారా?". The others -> "₹600 చిల్లర తెస్తున్నారు".
   The due is read live: when the bill changes, the change follows; a note now smaller than the due counts as not said.
3. AT THE DOOR. Cash -> "ఎంత ఇచ్చారు?" (the note said earlier is offered first). given == due -> finish as today. given > due
   -> the customer's phone asks the same second: bill, gave, back to you -> "₹600 మీ చేతికి వచ్చాయా?" yes -> agreed.
   No -> not_yet: the person sees "ఇంకా రాలేదంటున్నారు" and may give it now and ask again, or "చిల్లర లేదు, షాప్ తర్వాత ఇస్తుంది"
   -> owed: shop owner + customer both see "షాప్ మీకు ₹600 ఇవ్వాలి"; the owner taps "ఇచ్చేశాను", the customer may say no (owed again).
   సరిచెయ్యి on the customer's side = "I gave another amount" (chips) -> the person sees it and says it again.
   No answer (no phone): the person may finish; the row stays `asked` = not agreed, nobody is accused.
4. NO APP: the tracking page `/t/<token>` shows the same two questions as plain forms.
5. The person who carries never sees the tracking link (they could answer for the customer).

Routes: POST `/order-desk/mine/{oid}/cash-note` {note_paise}; POST `/order-desk/mine/{oid}/change` {answer, given_paise};
POST `/api/me/delivery-jobs/{jid}/change` {has}; POST `/api/me/delivery-jobs/{jid}/door` {given_paise, owed}; POST
`/api/pos/businesses/{bid}/desk/orders/{oid}/change-paid`; POST `/t/{token}/cash`. Order view + job view carry `change`.

## Phase B -- compensation (NEXT, not in this build)
A report on an order (late / leaned / bad / broken / refused) with a live-camera photo beside the packing photo. The shop
sets once how much it gives (percent, cap); the brain offers inside it, the owner says yes. The customer keeps the goods and
pays less at the door, or the shop returns part by UPI. "No" = the shop decides about the full money. The rules (E-Commerce
Rules 2020) do not let a shop refuse the money for a defective or late order, so an offer is never "final".

## Phase C -- orange mark (NEXT)
Staff-only. Same phone + same place + same kind of report. 1st = trusted, 2nd = orange (live video first), 3rd = no
automatic money, prepaid only, staff look. Place alone never marks. Same rule for shops and delivery people. Five clean
orders clear it.

## V2 -- BINDING for phase A (after 1 fresh review, 2026-12-25). Wins over everything above.
1. ONE DUE: `change_money.due(conn, order)` = live balance of the bill, else `bill_paise`, else the items' sum. Used by chips,
   order view, job view, `/t`. "Exact" is stored as a choice (`note_paise` = -1), not a number.
2. THE CUSTOMER IS ALWAYS SHOWN what was written: any cash finish (also exact, also from an older app or the trip strip) with a
   note over the due and no door answer opens `asked` from the note; the customer sees "రాసుకున్నది: ₹X ఇచ్చారు, ₹Y తిరిగి" with
   yes / change / no. The finish is never blocked.
3. OWED needs the customer's own word on the amount. Rider "no change" -> `owed_ask` -> customer yes -> `owed`. The change the
   person still holds is added to their "cash with me" and to the shop's day. Owner: అవును (given back) / కాదు.
   The customer may say no after `settled` -> `owed`.
4. The assignee and everyone asked never get `track_path`; a carrier never gets `track` in the desk view. `say_place` uses
   `_token_of(job_id)`.
5. AFTER THE FINISH the customer can still answer (3 days on `/t`, no limit on their own order page); a "no" then goes to the
   owner and the person.
6. TRANSITIONS in one `_tx`, the answer carries the figures it saw (409 `changed`). After `agreed` only the customer reopens.
7. `cash_note_paise` is `Any`, cleaned in `place`; ignored unless delivery + not pay-first + not escrow + not online. The UPI chip
   sets `pay_choice`.
8. Asked only when the shop's own person can carry it: hidden with courier / outside app. Shop-link page: next build.
9. `/change` and `/door` = the assignee only; offers never show the note; `change-paid` = `collect` permission and never the
   person who carried it. A job given to another person clears `has`.
10. `by_user` is not kept: the person is read from the job. The row goes with the order; purge 180 days after it is closed.

---
# Phase B + C in full (draft 2026-12-26). Replaces the two short sections above
Owner's words: "close with compensation as far as we can", "keep the leaned cake and give less", "look once; the second time an
orange mark; the same order, same mistake, same place again = no refund". Blame nobody.

## B. One case per bill: table `pos_fair`
id, order_id UNIQUE, business_id, customer_user, phone_key, kind, items_json (picked item indexes; [] = whole bill), base_paise,
note, photo_note, photo_verdict ('' | matches | not_seen | unclear), status, by ('' | rule | shop), offer_paise, claim_paise,
less_paise, back_paise, keep (1 = the customer keeps the goods), mark (0 | 1 | 2, never sent to customer / shop / rider), why,
lat, lng, created_at, updated_at, closed_at. Photos: `pos_fair_photos` (90 days, shrunk like returns, max 3).
Kinds (DATA): late (whole bill, no photo) | leaned | broken | bad | missing | wrong. One engine for every shop, every item.
Who reports: the customer, from the order page or the tracking link (link = no photo upload, so the shop decides).
When: an order with a LIVE bill, any order kind; late = from the promised time until 2 days after arrival; the others from
out_for_delivery until 2 days after arrival. Not on escrow, courier-less rule none. One case per bill.

States: asked (the shop decides) -> offered (the customer sees the amount) -> agreed | asked again (change = the customer
names an amount; no = "I give it back, full money": claim = base, keep = 0) ; asked -> declined (the shop says no, with a
reason). agreed with back_paise > 0 -> paid (the shop says it gave it) -> closed (customer: got it) or back to agreed.

Amount: the shop's own rule once (`pos_fair_rules`: late_pct, small_pct (leaned), big_pct (broken / bad / missing / wrong),
max_paise). Page `/pos/:id/fair` + the first case asks it. Rule set = the shop's yes given in advance: `suggest` = pct of base,
whole rupees up, never over max / base. AUTOMATIC offer only when: rule set, mark 0, and (late: the clock says it is late |
others: a photo whose verdict is not `not_seen`). Everything else -> asked, with the suggestion filled in for the owner
(no rule = 10 / 15 / 30 % as a starting figure). Owner answers: yes (this amount) / change / no.

Money (ASKODOX holds none): on agreed, less = min(amount, due) comes off THIS bill: `PosBills._settled` adds
`pos_fair.less_paise`, so every due (order page, tracking link, change at the door, delivery person's collect) follows by
itself; customer account = one `allowance` ledger credit. back = amount - less = the shop returns it itself (UPI / cash).
No payment row is written: it is not money received. Bill and GST stay as issued; the shop's day report shows "తగ్గించి
ఇచ్చింది". The delivery person gets a push "₹540 మాత్రమే తీసుకోండి".
A bill with an agreed case cannot also be returned by itself (409 `already_fair` -> talk to the shop), and an open return
blocks a new case.

The law line, shown to the OWNER when he taps no on a kind that is not late: "పాడైన / తప్పు సరుకుకి డబ్బు తిరిగి ఇవ్వనని
చట్టం ప్రకారం చెప్పకూడదు". To the customer after a no: the shop's reason + National Consumer Helpline 1915.

## C. Orange mark (staff only)
Computed when a case is opened (`mark_for`): earlier cases of the SAME phone + SAME kind in 180 days that ended with money
(agreed / paid / closed), any shop. Not counted: late cases the clock confirmed; cases at a shop where 3+ OTHER people had the
same kind in 30 days (that is the shop's trouble); cases older than the last five clean finished orders. 0 = trusted, 1 =
orange, 2+ = again. Same place (150 m) + same kind under another phone = never a mark, only "not automatic".
Orange or more: no automatic offer; the shop reads only "ఈసారి మీరే చూసి చెప్పండి". 2+: suggestion is 0 and the shop decides;
staff see it. Nobody ever reads "orange" or an accusation. No cash block in this build.
The same count for shops (3+ people, same kind, 30 days) and delivery people (3+ leaned / broken, 30 days).
Staff page `fairdesk` (support:view): cases, marks, shops, delivery people; one button "clear the mark" (support:manage).

## Routes
GET/POST `/api/pos/order-desk/mine/{oid}/fair` ({kind, items, note, photos}); POST `.../fair/answer` {answer yes|change|no,
seen_paise, amount_paise}; POST `.../fair/got` {yes}; shop: GET `/api/pos/businesses/{b}/fair` (rule + open cases), PUT
`.../fair/rule`, POST `.../fair/{id}/decide` {answer, amount_paise, reason}, POST `.../fair/{id}/paid`, GET
`.../fair/{id}/photo/{pid}`; POST `/t/{token}/fair`. Permission `return`. Purge: photos 90 days, cases 400 days.

## V2 -- BINDING for B + C (after 1 fresh review, 12 findings, 2026-12-26). Wins over the draft above
1. NO = goods back: the case waits as `asked` with `want_back`; the shop's yes = `take_back`, and the customer's ordinary Return
   (goods, credit note, refund) is then accepted by itself. `pos_fair` itself only ever lowers the price of goods that are kept.
2. A bill cancelled later: the allowance leaves the customer's account again, the case closes. A credit note never gives back
   more than the customer really paid: `max refund = bill - earlier credit notes - what was taken off / given back`.
3. Money on its way (a payment request open, "I paid" said, the door sum written, the delivery finished) = everything becomes
   `back`, nothing comes off the due.
4. `_settled` stays money only. `pos_fair.allowed(conn, invoice)` is its own figure, taken off in `_due`, `due_paise`, `_view`,
   `_paid_up`; `received_paise` leaves it out; the bill shows "తగ్గించింది" as its own line.
5. Money the shop gives back = a negative payment row (kind `allowance`, cash / UPI, the day it was given), so the drawer is right.
6. Automatic only when the photo `matches`; no answer / dark picture = the shop looks. At most 10 automatic a shop a day.
7. Late by the clock only for `promise_how = delivery`, 10 min grace, arrival known (or still on the way). Start: delivery =
   out_for_delivery, parcel = handed, table = served; until 2 days after arrival.
8. UNIQUE (order_id, kind), 3 cases an order, together never more than bill - credit notes.
9. The mark hangs on the signed-in account (`customer_user`), never on a typed phone. Link / counter customers: never marked, never
   automatic. `pos_fair_clears` = staff cleared it. A clean order = arrived, no case; five after the last counted case clear it.
10. ONE line for every case the shop must decide: "ఫోటో చూసి మీరే చెప్పండి". Marked twice or more = no figure filled in, staff see it.
11. The link has report / answer / got as plain forms, open until 2 days after arrival. Shop silent: reminded at 2 h and 24 h, then
    the customer also sees 1915. The customer names another amount once. `got`: yes / change (how much came) / no.
12. Items = bill lines (`line_no`, `total_paise`). Every answer carries the figure it saw (409 `changed`), one `_tx`. The law line shows
    for every kind, late too.
No new page: customer = order page, chat order card, link; shop = strip on top of Live orders + the rule in Desk settings.
