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
