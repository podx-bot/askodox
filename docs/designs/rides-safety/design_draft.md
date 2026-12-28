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

## V2 -- BINDING (after 2 fresh reviews, 2026-12-22). Where this differs from above, this wins.

Build in 3 PRs: PR1 = A1-A4 (prices, heat, double booking, cancel fee, words); PR2 = A5-A8 (SOS, share, check,
ratings); PR3 = Phase B.

Prices / heat
- Heat is worked out ONCE in `request_trip` and stored on the job: `details["heat"]` = {level, requests, free, at};
  `details["prices"]` = the suggest() result at that moment. `_prices(job)` returns the stored prices (old jobs:
  calm, worked out as before). Only `/api/mobility/estimate` works heat out live (optional pickup lat/lng in `FareIn`;
  no point = calm).
- Requests = DISTINCT requesters of `delivery_jobs` created in the last 15 min, same family (`dj.RIDE_KINDS` /
  `dj.GOODS_KINDS` / everything else), pickup within 3 km (Python filter on `pickup`), not this requester, not
  cancelled within 60 s of creation. Free = partners ACTIVE + available + no `docs_missing` + base point
  (`data.latitude/longitude`) within 3 km + no LIVE job (either engine). Thin data = calm, no hint.
- Each price is capped AFTER rounding: `min(round5(x), floor5(2 x base))`; `max` = floor5(2 x base) (never above the
  legal 2x even by rounding). Base = ASKODOX's own estimate, said so ("అంచనా").
- Accept = p1 always (server ignores a different amount on accept); anything else is a quote.
- If the booking amount is above the p1 the customer saw, the customer card says it before the driver comes
  (quote rows already show the amount; lowest wins as today).
- Words: no "సరైన / మధ్యస్థ / ఎక్కువ / రద్దీలో / పీక్" anywhere -- offer card, fare card and `estimate()` text show
  numbers: "₹p1 · ₹p2 · ₹p3 (కనీసం ₹min, గరిష్ఠం ₹max)". Old app fields fair / medium / high stay (numbers only).
- App keys: `askodoxOfferPrice-0|1|2-<id>` (the duplicate quote key goes), `askodoxOfferHint-<id>`,
  `askodoxOfferMap-<id>`; hint words come from the server.

Double booking
- Customer: a new passenger ride (`dj.RIDE_KINDS`) while one of theirs is OPEN (REQUESTED / PARTNER_SEARCH / LIVE)
  = 409 `one_ride` (Telugu words).
- Partner: busy = a LIVE network job as partner OR a running shop delivery job. Refused in `answer` (accept + quote,
  409 `busy_trip`), left out of `partners=[...]` in `request_trip`, and checked AGAIN in `_apply` right before
  `js.book`: busy -> that win is dropped and the loop restarts without them.

Cancel fee
- Free: before accept, within 120 s after accept, partner made no progress (latest trip point not >= 200 m nearer the
  pickup than the first point after accept; mocked points refused by `location` with a `mocked` flag), or partner
  late (now > accepted + first ETA (`details["eta_first"]` minutes) + 10 min).
- `ReasonBody.accept_fee: Optional[bool]`. None (older app) = cancel free (no surprise for old phones). False with a
  fee due = 409 `fee` {amount, message, message_te}. True = cancel + fee row.
- Table `trip_cancel_fees(id, job_id, customer, partner_user, amount, state due|paid|waived, created_at, settled_at)`;
  pay link from `payment_methods` default UPI of the partner when set. Partner answers "₹X వచ్చిందా?" అవును (paid) /
  సరిచెయ్యి (వదిలేయి = waived) / కాదు (still due). Customer sees an unpaid fee once on the next request card. 3+ unpaid =
  one ops alert.
- No-show: partner ARRIVED_PICKUP for 5 min may tap "కస్టమర్ రాలేదు" -> job cancelled as customer no-show with the fee.
- Partner backs out after accept: `POST /api/dispatch/trips/network/{id}/release` = `js.release` + `restart`, no fee.
- Confirm sheet in the app: "₹X డ్రైవర్‌కి ఇవ్వాలి. రద్దు చేయాలా?" అవును / సరిచెయ్యి (= డ్రైవర్ కోసం ఆగుతా) / కాదు.

PR2 decisions (SOS / share / check / ratings)
- SOS: network RIDE jobs while LIVE, requester or partner; one row per trip per 2 min; ops alert red `sos:<job>`
  via a check + `run_soon`, pushed to EVERY staff phone allowed + the owner app user; never the other person. The SOS
  sheet says plainly: "112 + ఇంట్లో వాళ్ళే అసలు సహాయం; ASKODOX స్టాఫ్‌కి కూడా తెలుస్తుంది". Points of that trip kept 7 days:
  consent text v2 (`CONSENT_VERSION` bump) says so, purge / latest skip SOS trips, RETENTION row.
- Share `/r/{token}`: table `trip_shares(token, job_id, created_at, revoked)`; the point hidden once the ride reached
  the drop; page dead at trip end (no extra hour); customer can stop sharing; vehicle number only when stored.
  page_router in routes/dispatch.py, Caddy `/r/*` block without geolocation, CSP `script-src 'none'`.
- Check: in `tick_all` (works when points stop): off-route = point > max(2 km, 35% of trip) from the straight
  pickup-drop line for 2 points; stopped = no move > 50 m for 5 min; no points for 5 min during a ride. Once per 15
  min; card `check` on both sides; no answer 3 min -> ops alert. Table `trip_checks`. Straight line, not the road:
  a false ask costs one tap; Routes polyline later.
- Ratings: `dispatch_ratings.reason` (ALTER), `rating_count`; partner rates the customer `POST
  /trips/network/{id}/rate-customer` after DELIVERED; customer stars shown to a partner only AFTER accept.
- Deleted with the account: fees, SOS rows, shares, checks.

## Build notes PR2
- The partner's low-star reason chips are not in the app yet (server takes `reason`); the customer side has them.
- The phone opens the 112 DIALER (tel:) after the 3 s count: one more tap on the phone to call. A direct call needs the
  native CALL_PHONE change = the next Shorebird release (Phase B).
- SOS icon = warning_amber_rounded (a Shorebird patch cannot add a new icon to the font).
