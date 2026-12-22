# Rides & deliveries: live prices, safety, fair cancelling (owner 2026-12-22)

Owner's words (Telugu, 21:48-22:00): every vehicle gets 3 ASKODOX prices that move with the rush ("heat"); the
partner sees NUMBERS only, ₹min .. ₹max, with the map showing how busy the pickup area is and a "suggestion only"
line (busy -> middle price, very busy -> top price); no double bookings; SOS button during a ride = call 112;
ratings both ways; a small fee to the driver when the customer cancels after the driver accepted and started;
pickup / drop location right; one tracking card in the chat for every kind.

Existing (do not rebuild): `dispatch.py` (one offer loop, first accept wins under BEGIN IMMEDIATE, quotes, lowest
wins, customer pick), `fare_estimate.py` (per-vehicle base, `suggest` fair / medium / high = 1x / 1.3x / 2x,
`check_quote` minimum .. 2x), `trip_live.py` (points only on an active trip, ETA, arrived, OTP / photo proofs),
`routes/dispatch.py` (card, offers, steps, cancel, customer rates the partner), app `trip_card.dart`,
`trip_strip.dart`, `pos_seats.py` (one seat never two tickets).

## Phase A (this build)

### A1. Heat: the 3 prices move with the rush
- `fare_estimate.heat_level(requests, free)` (pure): `requests` = network jobs created in the last 15 min whose
  pickup is within 3 km of this pickup and of the same vehicle family (ride / goods / parcel); `free` = ACTIVE online
  partners within 3 km with no LIVE job. Levels: `calm` (requests < 3, i.e. not enough data, OR requests <= free),
  `busy` (requests > free and requests < 2 x max(free, 1)), `heavy` (requests >= 2 x max(free, 1)).
- Multiplier on the base: calm 1.0, busy 1.2, heavy 1.5. Three prices = round5(base x m x (1.0, 1.25, 1.5)), each
  capped at the legal max 2 x base (Aggregator Guidelines 2025). Minimum unchanged. Range a partner may quote stays
  minimum .. 2 x base (`check_quote` unchanged).
- `suggest(..., heat=level)` returns `p1, p2, p3, minimum, max, heat, pick` (`pick` = index ASKODOX advises:
  calm 0, busy 1, heavy 2) and keeps the old keys `fair / medium / high` = p1 / p2 / p3 so older apps still work.
- Computed in `routes/dispatch.py::_prices` from the DB (one query each, in the request); never stored. Heat is
  counted only from real rows; `calm` when the data is thin, and then NO hint line is shown.
- The chat fare card (customer estimate) uses the same heat so both sides see the same numbers.

### A2. Numbers only + the hint (partner offer)
- Offer card: a small map at the pickup with a coloured circle (calm = none, busy = amber, heavy = red), then ONE line
  only when busy / heavy: te "ఈ చోటు ఇప్పుడు కొంచెం బిజీగా ఉంది, మధ్య రేటు పెట్టుకోవచ్చు." / "ఇక్కడ రద్దీ ఎక్కువ, పై రేటు
  పెట్టుకోవచ్చు." + "ఇది సలహా మాత్రమే." (en too). Then 3 chips ₹p1 ₹p2 ₹p3 (the advised one outlined), "నా రేటు" box,
  line "₹min నుంచి ₹max వరకు ఏదైనా". No words "సరైన / మధ్యస్థ / ఎక్కువ" anywhere.
- Tap p1 = accept at p1 (as today's accept); p2 / p3 / own = quote (as today).

### A3. No double bookings
- Customer: a new RIDE request while the customer already has a LIVE ride -> 409 `one_ride` ("ఒక రైడ్ నడుస్తోంది").
  Parcels / goods may run side by side (a shop sends many).
- Partner: accept / quote refused (409 `on_ride`) while the partner has a LIVE ride (passenger on board or coming);
  a partner on a delivery cannot take a ride (passenger safety) but may take another delivery only when the kind
  allows batching (not in Phase A: one LIVE job per partner, 409 `busy_trip`). Candidates with a LIVE job are left
  out of `_candidates` too, so they are never asked.
- Seats: already one seat one ticket (`pos_seats`); nothing new.

### A4. Fair cancelling (owner: "the driver starts after accepting, give him a small amount")
- Free cancel: before accept, or within 2 min after accept (`CANCEL_FREE_SECONDS` 120), or when the partner has NOT
  moved toward the pickup (no trip point since accept), or when the partner is late (now > accepted_at + ETA at
  accept + 10 min).
- Otherwise a fee: per vehicle `cancel_fee` in `VEHICLES` (bike 20, auto 25, cab 50, cab_xl 60, parcel_bike 20,
  goods_3w 50, tata_ace 75; staff may change via `fare.rates`). The cancel answer and card show the fee BEFORE the
  customer confirms (app asks అవును / కాదు with the amount; server needs `accept_fee: true` when a fee applies, else 409
  `fee` with the amount).
- ASKODOX never holds money: the fee is a RECORD (`trip_cancel_fees`: job, customer, partner, amount, state
  due / paid / waived). The customer pays the partner directly (partner's own UPI from `payment_methods` if set, else
  cash next time); the partner marks received or waives. The customer's next request shows the unpaid fee once (never
  blocks). 3+ unpaid fees -> one staff alert.
- Partner cancels after accept: no fee to anyone; counted (`partner_cancels`) and the loop restarts (today's
  `release`).

### A5. SOS (rides only, while LIVE)
- Red SOS button on the customer's trip card and on the driver's driving card for RIDE kinds.
- Tap -> full-width sheet: 3-second countdown "112 కి కాల్ చేస్తున్నాం" with "కాదు" (three answers rule: never ఆపు) -> opens the phone dialer with 112
  (`tel:112`, Android ACTION_DIAL: the number is ready, one tap). A direct call without that tap needs a native
  CALL_PHONE change = next Shorebird release (noted in Phase B).
- At the same time the app POSTs `/api/dispatch/trips/{engine}/{job_id}/sos` -> server: row in `trip_sos`, the trip
  share link made (A7), ONE push to the ASKODOX owner app user (`owner_otp.owner_app_user`) + ops alert (view
  `alerts`, key `sos:<job>`), NEVER to the other person on the trip. Reply = share text; the app then opens the share
  sheet ("నేను ఇబ్బందిలో ఉన్నా, ఇక్కడ చూడండి: <link>") so the person sends it to family.
- Points keep being kept while the trip is LIVE (unchanged); after an SOS the points of that trip are kept 7 days
  (not 24 h) for a police / complaint check.

### A6. "అంతా బాగుందా?" check (rides only)
- On each location point (server `location` route) during PICKED_UP / IN_TRANSIT: off-route = the point is farther
  than max(1.5 km, 25% of trip km) from the straight pickup->drop segment for 2 points in a row; stopped = no move
  > 50 m for 5 min. Then ONE check (at most once per 15 min per trip): push + card field `check` with అవును / కాదు.
  కాదు = the SOS sheet. No answer in 3 min -> ops alert to staff (no auto 112).
- Never for deliveries (a rider takes any road).

### A7. Share my trip
- Customer button "ఇంట్లో వాళ్ళకి పంపు" on a LIVE ride: makes `share_token` (random 22 chars) on the job; public page
  `/r/{token}` (plain HTML like `/t/`, refresh 20 s): status, driver first name, vehicle number, last point as a
  Google Maps link, ETA. Works until 1 h after the trip ends, then "ఈ ట్రిప్ అయిపోయింది". Caddy route `/r/*` like `/t/*`.

### A8. Ratings both ways
- Driver rates the customer after done: `POST /trips/{engine}/{job_id}/rate-customer` {stars, reason}; stored in
  `dispatch_ratings` with engine `customer` and person = customer user id. A partner's offer shows the customer's
  stars (only after 3 ratings, else "కొత్త కస్టమర్").
- 1-3 stars on either side -> one question with chips: customer about driver (late, rude, unsafe driving, wrong road,
  asked more money, other); driver about customer (late, rude, unsafe, did not pay, other). Stored with the rating.
  "unsafe" or 1 star -> ops alert.

## Phase B (next, after A is green)
- Pickup = the phone's current place unless the person named another; both ends shown on a map card with "మార్చు"
  before searching; search only after "అవును" (app + `places`).
- One tracking card in the chat for shop delivery (`pos_delivery_jobs`) and courier (AWB: status lines only, no map).
- Direct 112 call (native CALL_PHONE) with the next Shorebird release; lost item "డ్రైవర్‌కి చెప్పు"; daily driver
  selfie before going online; vehicle number photo check.
- Bus: live bus place for ticket holders during the trip (bus phone shares only during a show's trip).

## Not doing
- No auto 112 call without the person (false alarms are a crime risk for them). No alert to the other person on
  the trip. No surge words like "surge" or fake scarcity; the hint is said only from real counts.

## Owner questions
None open: fee yes (amounts above are ours, staff-editable), SOS = 112 (answered 22:00).

## Build notes
- New Dart words go through `askodoxWords(te, ..)` and `python3 tool/app_words.py`. No word ఆపు (three-answers rule).
- Registry entry `rides_safety_heat_sos` in `docs/approved_features.json` (mid-list).
