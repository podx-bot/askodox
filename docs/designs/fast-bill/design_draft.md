# One-word bill (owner 2026-12-16)

Owner, on his phone's Counter bill: billing is slower than writing in a cash note book; it must be many times faster,
by voice, by itself. He saw the canvas (artifact 9DZg2XRrhMLT5tRJrKL6M4) and said yes to the first piece below.

## Today
Mic -> Stop -> review sheet -> way of paying -> Issue = 5 taps. Words said on the bottom bar of a bill page went to the
page help, which only talked. Nothing was put on the bill.

## This piece (Dart = Shorebird patch on 2016; one small server field)
1. **Bill page `/me/business/:id/bill`, step 1.** Big hold-to-talk button at the bottom: press, say "one coffee, two tea,
   four biscuits, cash", let go = the bill is made. A short tap (< 350 ms) instead = keeps listening until the next tap.
   Words show on the lines while speaking.
2. **No talking.** Tiles, then Cash / UPI / Due right on step 1. Cash there = the bill is made at once. UPI and Due open
   the steps that exist (QR / name). "More" = the old step 2 (split, app, GST %).
3. **Usual bills.** Up to 3 chips of the bills made most often on this phone (seen 2+ times); one tap = a cash bill.
4. **5 seconds to change.** A cash bill is HELD on the phone for 5 s (Change / Cancel), then sent. The next bill, leaving
   the app, or the 5 s end sends it. So a mistake never uses up a bill number.
5. **No net.** Sent through the counter's existing offline queue (device bill number, `issued_at`), never lost.
6. **Counter bill `/pos/:id/sale` + the bottom bar on both pages.** The page takes the words first; a full order with
   "cash" makes the same fast bill when the cart is empty. Otherwise the cart + review work as before. A question still
   goes to the help.

## When a bill is NOT made by itself (a person taps)
Only `cash` makes a bill by itself. Never when: a phrase was not understood; half a name; "coffee two tea four biscuit"
(two readings -> both are shown, one tap); a price was said; "not / no" was said; two ways of paying; a very short
name (one sound, "tea") with no count; more than 20 of a thing or over Rs 5,000; an item with an offer, rate by quantity,
ask-price, serials, a least quantity, or tax on top; typed lines; a bill being changed.

## Server
`InvoiceIn.pay_full_method` (cash | upi), already understood by `PosStore.create_invoice`: the server works out the
total, so a phone's estimate never makes "paid more than the bill". A resend of the same `client_txn_id` that only adds
the offline number / device is the same sale (today 409 -> the offline copy is marked rejected).

## Later pieces (not now)
UPI QR that closes by the payment message, wall-QR money as a sale, many open bills at once, hands-free listening,
night question, note-book photo.

## Files
`lib/features/fast_bill/fast_bill_logic.dart` (pure), `fast_bill_desk.dart` (hold / send, one per shop, app-wide),
`fast_bill_widgets.dart` (card, hold mic), `bill_steps_screen.dart`, `pos_sale_screen.dart`, `eye_bar.dart`
(`takeQuick`), `ask_everywhere.dart`, `pos_repository.dart` (offline queue: entries added during a sync are kept),
`backend/app/api/routes/pos.py`, `pos_store.py`.

## After the fresh review (12 findings, 2026-12-16) -- binding
1 number words past ten + other scripts, any unexplained word / second count = a tap. 2 no answer = "waiting", same id, never
"not made". 3 written on the phone at `make`, removed only on an answer. 4 the hold pauses while the mic is open; "no" takes it
back; same items with another count at once = asked. 5 sent again every 30 s, on resume, apart from `ensureSeries`; refused
offline bills are counted on the card with a way to them. 6 the page reads the counter's item rows + combos; not read = no
bill by itself. 7 a saved total that differs from the shown one is said. 8 counter: walk-in, no customer / lead / table.
9 items not loaded = words are never an amount (menu cache on the phone: later). 10 tiles already on = Cash is tapped.
11 a broken press bills nothing; the time limit only shows the words; the buzz comes when the mic is open.
12 the exception is in `eye-bar.md`; the bill page is asked before the cursor box.

## Number pad + "Show" (owner 2026-12-16 14:15, "Yes" on the pad sample)
He did not like the typing part: a box brings the phone keyboard up, then it has to be put away. So:
1. The bill page has its own small pad, always there (hidden only while the item search keyboard is open, while a
   question card is open, or on a very short screen). Item then count (coffee, 2) or count then item (2, coffee); only
   an amount (55) + Cash is a bill too. Kg items show a dot; a whole number from 100 = grams. ⌫ after taps = one less.
2. Tiles are two flat columns (one line each), the question moved to the line above the pad.
3. An amount with no item uses ONE quiet server item per GST rate ("Amount"), never on a menu, never online.
4. "Show": one photo -> `POST .../camera-work/goods` -> the shop's own items + counts. Lookalikes (tea / coffee in one cup)
   are asked, weights and unseen counts are typed, things not on the menu are named. Never billed by the camera: the
   person taps Cash / UPI / Due. Same daily cap as camera work; no AI credits; photo not kept.
Next: the counter camera (a fixed phone / CCTV that asks "2 coffee, 3 tea given, Rs 60 -- make the bill?").

## The counter page gets the same (owner 2026-12-16 16:02: "I see no change")
The pad was built on `/me/business/:id/bill` while he bills on `/pos/:id/sale`. Rule: a page change is checked on the page
the owner opens (server log of his calls), not the one with the nearer name. Counter page now: flat tiles, pad, Show, Cash /
UPI / Due in one row, boxes behind search (kept open on a counter screen >= 1100 high). Long press = exact weight / tare /
scale. Delivery: `desk/receivers` (earlier customers + customer list), map pin -> desk order `lat` / `lng` -> the delivery
job's km, `maps_url` and trip target; the person who takes the job shows on the order. Parcel = token. Tables made in place.
Not built: many open bills, UPI QR closing by the payment message, the fixed counter camera.

## Parcel, delivery and orders as fast as Cash (owner 2026-12-16 18:51)
Found: a counter order stayed "new" until somebody accepted it on another page; it was billed there; the delivery person's taps
never moved the order. So every order was 6-10 taps. Now `fast_order.run` does place + accept + bill + delivery in one call,
the same id again = the same order. Taps: parcel 2 (Parcel, Cash), delivery to a known customer 3, a new one = number + 1.
Who decides: ASKODOX asks the shop's own people; nobody = Porter / Rapido (open + address copied; no API, never booked by us).
The place: the customer marks it on the tracking link, so the shop never types an address. `/t/*` may read the location only
after the customer's tap (one same-origin script; Caddy `geolocation=(self)` for that path only).
Minutes are said once (`not_ready` = "ready in N"): customer page, customer push and the delivery person follow it.
Not built: a delivery person's own phone voice "ready", UPI QR closing by the payment message, dues / stock / attendance by voice.

## Delivery in two taps + a live card (owner 2026-12-17, "Yes" on the shown design)
His words: typing a number, searching and pinning stops the counter; 5-10x faster than by hand. So:
1. Delivery -> Cash / UPI / Collect there IN the page. One tap sends (3 s to take it back), the bill is empty at once.
   "Near the bus stand, cash" on the row's mic or the bottom bar does the same. The old sheet stays behind "Number / map".
2. The rest is on a live card (`delivery_live.dart`, GET `desk/deliveries`, every 4 s while asked, 8 s while going, nothing when
   none is open): asked + countdown -> who goes + minutes + map -> delivered + cash with them. Nobody = Rapido / Porter / again.
3. Said once each: taking it, delivered (+ cash taken), nobody free. What happened before the page opened is not said.
Limits: the person's point only while their ASKODOX is open on this trip and they agreed (a point older than 5 minutes is not
shown); minutes are "about" (straight line x 1.3, no paid map call); a free person's distance is not known (no tracking off
duty), so nearest = the first free one; Rapido / Porter are booked by the person, then one Yes marks them as gone.
A said place is kept as words, never made a pin by guess (the trip target is a best-effort look-up for the map only).

## Outside delivery apps on this phone (owner 2026-12-17 23:53, "Ok" on the shown design)

- Nobody of the shop is free: one question, "Shall I open Rapido?", yes / no / ask again. Only delivery apps that are on
  this phone are offered; the one a parcel was last booked in comes first. No = the next app.
- Back from the app: "Is it booked in Rapido?" (shown and said). Yes = out for delivery with that app's name.
- None on the phone: "Shall I install Rapido?" yes / no / stop. Its ordinary store page, no commission link until the
  affiliate network allows one inside an app.
- The list of apps on the phone never leaves the phone.
