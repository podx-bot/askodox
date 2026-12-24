# Goods given, money not in: one gentle message (owner 2026-12-24, picture approved; this is the part WITHOUT a camera)

Owner: chicken shop, scale -> bill -> cash box. "Maybe they forgot to pay" is said to the OWNER and the CASHIER only, never
on a speaker, never to the customer. Every answer is అవును / సరిచెయ్యి / కాదు, by tap or by voice. All kinds of shops.
Reviewed by one fresh reader (12 findings); this is the version that was built.

## 1. What counts (`unpaid_watch.py`, job every 30 s, plain facts, no AI call)
- takeaway / parcel a PERSON marked handed / done and not paid: wait W (2 min, owner 1..60);
- a parcel taken at the counter (counter / desk_phone / reception), ready and unpaid 20 min: asked as "ready for N min";
- a table that asked for the bill 10 min ago.
NEVER: delivery, pay-first, safe-pay, print, a bill put on credit on purpose, a part-paid bill, a bill made on the table page,
money received on the customer's account, a closed day, anything older than 2 h. Job cards (salon, repair) are left out: they
keep no payment record, so "not paid" would be a guess.

## 2. Telling
One row per order (`pos_unpaid_asks`). A push when due, ONE more 5 min later, then quiet: it stays in the day close as
"రాని డబ్బు". People = owner + cashiers who may both sell and collect. The push has no spoken words. Route `/?unpaid=1`.

## 3. Answers (POST `/api/pos/businesses/{id}/unpaid/{ask}`)
- yes = the whole amount in cash, or UPI when ONE free UPI message of exactly this amount is named on the card (a message never
  closes a bill by itself; two open asks of one amount = no name at all);
- edit = UPI / a part and the rest on credit / all on credit / goods not taken (who may cancel only);
- no = still owed, with the polite sentence to say.
The app sends the total it showed; another total now = 409 `price_changed`. One answer wins; the same one twice = once.

## 4. App (`lib/features/unpaid/unpaid_card.dart`)
Card above the Home chat, one line while a chat is open. On the empty Home the other ask cards wait, so a said yes can mean only
this. Words reach the card before the AI only then, or within 3 minutes of its own question; a question ("వచ్చిందా?") or any
unknown word goes to the AI. A name said for the credit is asked back before it is written. The reply is never read aloud.

## 5. Not in this part
Cash-box / scale cameras, job cards, bookings, delivery. The counter camera may ask about the same hand-over (known, not solved).
