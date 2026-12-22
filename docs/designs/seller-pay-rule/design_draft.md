# When the money is paid: the seller decides, the buyer says yes or no (owner 2026-12-22)

Owner's words (22:38, 22:47): cash or the shop's QR at the door, THEN hand over the parcel; rides: collect before
boarding or after getting down. Paying up front brings refunds and payment-company trouble. "Pay first, only then
the courier comes" is the SELLER's choice, never forced by the app; the buyer pays first only if they like it,
otherwise no.

## Rules
1. Default for every shop and driver: money on arrival. No row = arrival.
2. A shop may say "ముందే కట్టాలి" (pay first), separately for delivery / courier / takeaway. A driver may pick
   "ఎక్కే ముందు" or "దిగిన తర్వాత" (default after).
3. The buyer sees it BEFORE sending the order (total + "pay first" line) with అవును / సరిచెయ్యి / కాదు.
   సరిచెయ్యి = change the way (takeaway, another shop, fewer items). కాదు = nothing is sent.
4. Money always goes straight to the seller's own UPI or cash. ASKODOX never holds it. Safe Pay (escrow) retires.
5. Pay first is asked only AFTER the shop accepts (stock is sure), so a refused order never needs a refund.
6. Paid = the shop's payment alert matched, or the shop confirms. Never the buyer's screenshot or their tap.

## Existing (reuse)
`shop_order_rules.py` + `pos_order_rules` (rules said in chat), `pos_frontdesk` place / advance / rider_moved /
`_paid_up` / `pay_to`, `pos_delivery_jobs.step` (money cash / upi / prepaid), `payment_methods.pay_to`, order track page.

## Build
- `pos_order_rules`: column `pay_first` = JSON list of kinds (delivery, courier, takeaway), default []. `describe`
  says it. PUT order-rules + the chat sentence set it.
- Menu payload + order view: `pay_when` arrival | first. `place`: pay first and no `pay_first_ok` -> 409 `pay_first`
  with amount + te / en words; the app asks and resends. Older apps: the order goes in, the track page shows the link.
- `advance` / `rider_moved` / courier: a pay-first order cannot leave until `_paid_up` -> 409 `not_paid`.
- Arrival delivery: `step(done)` with balance > 0 asks for cash / upi. upi while no matching notice was seen ->
  "డబ్బు వచ్చిన సౌండ్ వినిపించిందా?" yes / change / no. `prepaid` is offered only on an order already paid.
- Rides: partner setting `pay_when` before | after, shown on the trip card when they accept; the customer who does not
  like it cancels free (no fee for this reason).
- Escrow: flag stays off, cart option removed, registry entry deprecated, open sandbox holds closed. Tables are kept.
- Recharge, print, seats and shop advance keep today's order of steps until each seller changes it.

## Open checks for the reviewers
Orders with a due (baaki) customer; part payment; a bill that changes after paying first; shop with no UPI saved
(pay first cannot be switched on); shop-link orders with no app; ONDC orders (pay on delivery only); old apps.

## V2 -- BINDING (after 2 fresh reviews, 2026-12-22). Wins over everything above.
1. PAID. On accept, a pay-first order gets a `pos_payment_requests` row `order:<id>` for the INVOICE balance (unique
   paise, 24 h match, the QR print pattern). Notice matched = one shop card "₹X వచ్చాయా?" yes / change / no; yes records it
   through `desk.bill(...)`, capped at the due. A match alone never releases goods.
2. FROZEN. Column `pos_desk_orders.pay_when` ('' = arrival | first) set in `place`; every gate reads it, never the
   shop's current rule and never `pay_choice`.
3. ONE GATE `_must_be_paid(conn, row)` in `advance`, `set_courier`, `received_mine`, and `PosDeliveryJobs.step` BEFORE
   its write. `_auto_steps` holds a pay-first order at `accepted` until paid. Owner / cashier action "డబ్బు తర్వాత, పంపు"
   turns that order to arrival (audited): credit customers, part payment, a bill that grew.
4. `_money_in` never moves a pay-first takeaway to handed: only the shop's tap or the buyer's "అందింది".
5. ENDING. Unpaid: reminder at 15 min, lapses at 60 min; the buyer may cancel free until paid. Cancel / lapse / reject
   voids the bill (`cancel_invoice`), so it is never chased as a due.
6. REJECT AFTER PAYMENT: the shop is asked "₹X తిరిగి ఇచ్చారా?" and the buyer is told the shop owes ₹X. (Rule 5's "never
   needs a refund" is withdrawn.)
7. OLD APPS / OTHER CALLERS. The 409 `pay_first` only when the client sends header `X-Askodox-Pay-First: 1`; otherwise the
   order goes in and the track page shows it. Never for staff-made, print or table orders. Cart: `pay_when` per shop in
   the preview + `totals_hash`. Shop link and prescription pages: the line stands above their send button.
8. KINDS: delivery and takeaway only (courier is not known at order time; it follows delivery).
9. SETUP: row "డబ్బు ఎప్పుడు?" on `/desk/:id/settings`; chat sentence too. No UPI saved = cannot switch on; UPI removed
   later = arrival. `parse_said` reads the pay-first clause first ("5 km దాటితే ముందే కట్టాలి" must not set max_km).
10. BUYER WORDS before the yes: the shop asks for payment first; you pay the shop directly, only after it accepts;
    ASKODOX does not hold this money; if the shop cannot send it, the shop must return it. Cash is hidden there.
11. DOOR: `prepaid` refused while the live balance > 0; the amount to collect is read live, not frozen on the job.
    `/api/dispatch/trips/shop/{id}/step` must call `rider_step` (bug today: cash taken there never closes the bill).
    UPI at the door = the shop confirms; the rider sees "waiting for the shop".
12. RIDES: own small route for the driver's `pay_when`; shown on the offer before the customer chooses, frozen on the job,
    shown on the trip card. No new free-cancel reason (it would dodge the #1127 fee).
13. SAFE PAY: hidden and deprecated last, after the owner's explicit yes; old rows keep working. ONDC, recharge, seats,
    print, bookings, job cards, advance: unchanged in this build.

Build order: A (1-8 server) -> B (9, 10 app) -> C (11 door) -> D (12 rides) -> E (13).
