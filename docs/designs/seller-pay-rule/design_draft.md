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
