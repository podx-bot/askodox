# Counter camera: phase 0 + phase 1 (owner 2026-12-18)

Owner: a small shop has no time or people for data entry. The camera watches, ASKODOX writes, the owner only says
అవును / కాదు / ఆపు. Target: 10x faster than a person, NOT proven yet, must be measured. He said "మొదలుపెట్టు" (start) on
the canvas https://claude.ai/artifact/2AH4135mHVmaGbmrQLWCm3 (9 screens + plan P0-P4). This draft is P0 + P1 only.

## P0: how many seconds one bill takes (the baseline)
Today nothing records how long a bill takes or how it was made.

1. Counter page `/pos/:id/sale` (`pos_sale_screen.dart`) keeps `_billStart`: set at the FIRST thing that starts a new
   bill (first `_setQty` / `_addLine` into an empty cart, first pad key, mic opened, Show pressed, a held draft
   restored = its own old start is lost, so restored bills are not timed). Reset in `_newCart()` and when the cart is
   emptied by hand. `way` = the first way used: `tap` | `pad` | `voice` | `photo` (Show).
2. When the bill is saved the phone sends `took_ms` (save tap - start, capped 0..15 min; over = not counted) and `way`
   with the invoice: new optional `InvoiceIn.took_ms` / `InvoiceIn.way` (and on `AskodoxFastBill` -> its `_send` body,
   and the offline queue body). `quickBill` (amount only) gets the same two fields.
3. Server: `PosStore.create_invoice` writes ONE row in new table `pos_bill_timing (business_id, invoice_id PK, way,
   took_ms, local_date, at)` only when `took_ms` is given and the invoice is new (an idempotent replay writes nothing).
   Not in the idempotency digest. Offline bills are counted too (their phone time is still the person's time).
4. `PosStore.bill_speed(business_id, local_date=None, days=7)` -> `{ways: {way: {bills, avg_s, median_s}}, all: {...}}`.
   `day_summary` gets `bill_speed` for that day. Route `GET /businesses/{id}/bill-speed?days=7`.
5. Day close `/pos/:id/day` shows one line: "ఈ రోజు ఒక బిల్లుకు సగటు 12 సెకన్లు (186 బిల్లులు)"; when the camera made
   bills that day too: "కెమెరాతో 1.4 సెకన్లు". Nothing else changes. No bill is ever slowed or blocked by this.

## P1: the counter camera asks "బిల్లు వేయనా?"
### Setup (camera phone, existing Camera eyes setup)
1. New place `counter_bill` in `camera_eyes.PLACES` ("కౌంటర్ కెమెరా: సరుకు ఇచ్చే చోటు" / "Counter camera: hand-over spot",
   pieces `zone`, fills "ఇచ్చిన సరుకు -> బిల్లు వేయనా?") and in EVERY shop kind's plan (all businesses, rule
   every-business-ready). Not on by itself: the owner picks it in setup like any place.
2. The setup guess (`GUESS_PROMPT`) also returns `handover` [l,t,r,b] (where goods are put down for the customer) and
   `pin` [l,t,r,b] (a card machine / PIN pad, or null). The phone uses `handover` as the zone (default box
   (0.15, 0.25, 0.85, 0.95)); the existing per-camera yes / no is the question "సరుకు ఈ గీత లోపలే ఇస్తారా?"
   (కాదు = the owner drags the box, the existing box editor). `pin` is saved on the spot as `mask` and is ALWAYS
   pixelated before any picture leaves the phone; the owner can also mark it by hand ("PIN మెషిన్ ఇక్కడ").
3. Then the empty-counter picture is taken (existing `takeReference`).

### Seeing a hand-over (camera phone, pure logic `AskodoxCounterHandover` in new `eyes_counter.dart`)
- On every look of the spot (existing grey grid + `askodoxEyesSpotDiff` against the empty picture):
  `changed >= 0.10` for 1.2 s AND the last 3 looks differ from each other by < 0.04 (things put down, hands still) ->
  ONE snap. No new snap until the spot is back to `< 0.05` for 2 s (goods taken away) -> armed again.
  Also at most one snap every 4 s and 900 a day per camera phone.
- The snap: one JPEG of that camera -> crop to the zone (+10% margin) -> faces pixelated (`askodoxEyesBlurForGuess`,
  on failure NOTHING is sent) -> `mask` box pixelated -> max 800 px -> `POST /camera-eyes/counter-see` (device
  header, like the other camera-phone calls). Nothing is stored on either phone.
- Works for the phone's own camera and for any old phone / IP camera / DVR channel the runner already looks at.

### Server
- `CameraEyes.counter_see(device, picture)`: device check (`_device`), the shop's place `counter_bill` must be on,
  own daily cap 1,500 a shop (`counter_sees` count in `camera_eye_counter_daily`), then `bill_goods.see` with the
  shop's active sellable items (the same list `camera_work.goods` uses). The picture is never written anywhere.
- Nothing read (`read` false) or only `others` -> nothing happens (no row, no push).
- Else ONE row in new table `camera_eye_counter_asks (id, business_id, at, items_json, asks_json, others_json,
  total_paise, status, answer_by, answered_at, invoice_id)`; `status` pending | billed | no | stopped | expired.
  `total_paise` = sum of count x the item's price (weighed items or count 0 = no total, the card says "తూకం చెప్పండి").
  Same items again within 20 s of a pending row = the same ask (a customer still standing there).
- Push (`send_data`, type `counter_ask`, ask id, words "2 కాఫీ, 3 టీ, ₹60. బిల్లు వేయనా?") to the owner and the
  shop's people with `sell`, at most one push per 10 s (later asks wait in the list). Push words are in the person's
  language when known, else Telugu.
- `GET /businesses/{id}/counter-asks` (people with `sell`): pending rows of the last 30 min, newest first, each with
  items (name, count, price), asks (name, choices), total, and `upi`: the newest `pos_payment_events` row of the same
  amount from 2 min before to 10 min after the ask that no other ask / bill has taken (amount + app + time only).
- `POST /businesses/{id}/counter-asks/{ask_id}` `{answer: yes|no|stop, picks: {ask_index: product_id}, counts:
  {product_id: n}, pay: cash|upi, shown_ms}`:
  - yes: every ask must have a pick and every weighed item a count, else 409 `needs_pick`. Creates the invoice through
    `store.create_invoice` (`client_txn_id = counter-<ask_id>`, `pay_full_method` = upi when a UPI event was matched
    and the person did not change it, else cash; walk-in), marks the UPI event taken, writes `pos_bill_timing` way
    `camera`, took_ms = `shown_ms` (time from the card shown to the yes, measured on the phone). Twice = same bill.
  - no: status `no`; the app opens the counter page with these lines in the cart (the person fixes and bills there;
    P2 adds the voice fix "ఒక టీ తీసేయి").
  - stop: status `stopped` and the counter camera asks nothing more today (shop's local day); camera phone keeps
    snapping only after midnight. Settings page has "మళ్ళీ అడుగు" to turn it back on now.
  - Rows still pending after 30 min become `expired`; never billed by themselves (P1 never bills without a yes).
- All money / bill rules stay in `create_invoice` (day closed, stock, GST, permissions).

### Owner phone
- Counter page `/pos/:id/sale` and Home: while open, read `counter-asks` every 5 s (and at once on the push). The newest
  pending ask shows as a card on top: "2 కాఫీ, 3 టీ — ₹60. బిల్లు వేయనా?", a line "₹60 UPI వచ్చింది · PhonePe · 10:42"
  when matched, and three big buttons అవును / కాదు / ఆపు. Voice: the existing mic words అవును / కాదు / ఆపు answer it.
- A doubt (asks): the card first asks "టీనా, కాఫీనా?" with the choices as buttons (one tap each), then the yes. Never
  billed on a guess. Weighed item: "చికెన్ ఎన్ని కిలోలు?" with the pad.
- More than one pending: "ఇంకా 2 అడగాలి" under the card; each is answered in turn (batch yes is P2).
- The push opens `/pos/:id/sale?ask=<id>`.

## What is NOT in P1
Voice fix sentence on కాదు, learning lookalikes after 2 answers, rush batch yes, night list of unanswered sales,
trust / auto-bill, CCTV-only shops with many counters at once (works per camera already, but not tested), and the
10x number itself (needs a week of P0 numbers + the pilot).

## Next phases after P1 (owner 2026-12-18, PLAN ONLY, not built; needs its own design + review before building)
From the owner's supermarket-checkout reel (tracked numbered boxes, a counting line, barcodes, teach from one marked
photo) and his words "one reading when bought wholesale, one when sold" + "inventory, stock analysis, purchasing,
selling". Canvas board 10 shows it in Telugu.
- P5 moving goods: every item gets a track number on the camera phone (blobs on the 48x32 grid followed frame to
  frame); it joins the bill only after it crosses a counting line and is seen for ~12 looks, so nothing is counted
  twice. For belts / busy counters where goods come one by one (the P1 single still snap stays for "put down, still").
  Done = 0 double counts in 100 pilot bills.
- P6 barcode + teach from one photo: packed goods' barcodes read from the same snap with the pure-Dart zxing reader
  the POS already uses (no new plugin, so a Shorebird patch is enough) and matched to `pos_products.barcode` /
  pack barcodes. Loose / own items: the owner says yes to ONE reference photo per item (kept, product crop only, no
  people), sent with the AI read as examples. Done = 90%+ right names in a kirana pilot.
- P7 both ends: the existing unloading-spot camera (trips / bags) + the supplier bill photo -> a purchase bill draft
  (`pos_purchases.record_purchase`) behind "స్టాక్‌లో వేయనా?"; counter yes-bills already take stock out. Camera count vs
  bill count gaps are told as a caution, never blame. Done = one week in / out matches a hand count.
- P8 stock loop: stock left always; fast / slow movers, days until it runs out, the gap (in - sold - on hand);
  reorder "ఈ వారం N ఆర్డర్ ఇవ్వనా?" (quantity from sales speed) -> a draft PO (`create_po`, builds on the low_stock
  automation), sent to the supplier only on the owner's yes; slow movers -> an offer suggestion. Done = two weeks of
  reorder suggestions the owner accepts or corrects.

## Measuring 10x (the plan, unchanged from the canvas)
Baseline = P0 `took_ms` of tap / pad / voice / photo bills; camera = `shown_ms` of yes answers. Same shop, same kind of
day, at least 100 bills each side. Speed = baseline mean / camera mean; claimed only when >= 10. Errors counted: కాదు
answers and P2's missed sales.

## Privacy and cost
- Unlike other Camera eyes data (sealed, the server cannot read), counter snaps DO reach the server, like the cashier's
  "Show" photo: only the zone crop, faces pixelated and the PIN area pixelated on the phone, never kept, not logged.
  The setup screen says this in one line before the owner says yes to `counter_bill`.
- One AI read per hand-over (Gemini flash via `_ask_model`). No AI Credits are charged in P1 (owner rule: cost must
  not hold the AI back); counted in `camera` plan use only (never refused).

## Files
Server: `camera_eyes.py` (PLACES, PLANS, GUESS_PROMPT, `counter_see`, asks, answer), `routes/camera_eyes.py`,
`pos_store.py` (timing table, `bill_speed`, `InvoiceIn` fields in `routes/pos.py`), `pos_frontdesk.py` (QuickBillIn).
App: `pos_sale_screen.dart`, `fast_bill_desk.dart`, `pos_repository.dart`, `day_steps_screen.dart`,
new `lib/features/camera_eyes/eyes_counter.dart` (pure) + runner hook, setup in `eyes_camera_phone.dart`,
new `lib/features/fast_bill/counter_ask.dart` (card). Tests for each pure part. Dart only (no Kotlin) = Shorebird
patch on 2016 + server deploy.

## After the fresh review (2 reviewers, 32 findings, 2026-12-18) -- BINDING, wins over the sections above
Server
1. New module `backend/app/services/counter_camera.py` (class `CounterCamera(store, eyes)`) in the POS database (same file
   as invoices + payment events, so one transaction can reserve). Tables in its own SCHEMA: `counter_camera_shops
   (business_id PK, on_ INTEGER, stopped_day TEXT, updated_by, updated_at)`, `counter_camera_asks (id PK, business_id, seq
   UNIQUE with business_id, at, local_date, lines_json, asks_json, others_json, total_paise, status, answer_by,
   answered_at, invoice_id, upi_event_id)`, `counter_camera_upi (event_id PK, ask_id UNIQUE)`, `counter_camera_daily
   (business_id, day, sees, PK both)`. Status: pending | answering | billed | no | stopped | expired | by_hand.
2. ON / OFF lives on the server: the camera phone's setup save calls `POST .../counter-camera/state {on}` (owner /
   manager). `counter_bill` is `opt_in: True` (never on by itself) and added for every kind with `add("counter_bill")`
   next to staff / drawer, EXCEPT `no_guess` kinds (health, education) and private-room kinds in P1 (prescriptions,
   children, patients): there the place is not offered; noted as a known gap.
3. `counter-see` (route in `routes/camera_eyes.py`, `PictureIn` + `_secret`, `CameraEyes._device(business_id, ...)`):
   refused quietly (`{"stopped": true}` -> the phone stops snapping until tomorrow) when off, stopped today, the day is
   closed, outside the guard (night) window, or over 1,500 sees a day. One `_ask_model` read (as camera_work: up to 2
   models; wording fixed). Plan use: `shop_plans.allow(bid, "camera", ref, done=True)`, never refused. No AI Credits.
4. Items = a shared `sellable(conn, bid)` (id, name, name_te, unit, price) used by `camera_work.goods` too. Count 0 on ANY
   item = a question (not only weighed). `ask_price` / serial / pack-only items never go on a card: they make the ask
   "open in the bill" only (కాదు path) with the words "ఈ సరుకు బిల్లులో చూడండి".
5. The total shown = `PosStore.price_preview(business_id, user, lines)`: the real `_issue` inside a transaction that is
   rolled back (GST on top, tiers, round-off all exact). No total until every question is answered; the card then asks
   the server again (`POST .../counter-asks/{id}/price` with picks + counts) before the yes.
6. Dedupe = the phone's hand-over `seq` (unique), never "same items in 20 s".
7. UPI: GET proposes the unlinked, non-test event of exactly the total, nearest in time (3 min before .. 10 min after
   the ask), not already `matched_event_id` of a payment request and not in `counter_camera_upi`. Shown as
   "నోటిఫికేషన్‌లో ₹60 వచ్చింది" (a notification, not a bank check). Reserved one-to-one in the yes transaction.
8. Yes = compare-and-set `pending -> answering` (rowcount 1, else `already_answered` with who) + UPI reserve in one
   transaction; then `create_invoice` (`client_txn_id counter-<id>`; idempotent); then `billed`. A failure puts the row
   back to `pending` and frees the UPI link. `answering` older than 2 min counts as pending. A second yes on a `billed`
   ask returns that invoice. A total that differs from the last price shown = 409 `price_changed` with the new total.
9. Sold by hand: GET closes a pending ask as `by_hand` when a non-camera invoice of the same grand total was issued
   from 1 min before to 5 min after it (that sale was billed by a person).
10. ఆపు = owner / manager only; staff see అవును / కాదు. Day close shows "కెమెరా: 40 అవును, 3 కాదు, 2 ఎవరూ చెప్పలేదు".
11. Push = `push_service.notify_async(user, title, body, route=/pos/{id}/sale?ask={ask_id}, event_key=counter_ask:{id})`
    to owner + people with `sell` (never the camera phone), at most one per shop per 10 s; `counter_ask:` added to
    `kind_of`. Words = te / en dict like `HINTS`, language = the shop's payment-voice language.
Camera phone
12. `counter_bill` is a SPOT place (in `askodoxEyesDwellPlaces`, pieces `["dwell"]`, gets the empty picture). Spot gets
    `mask` (box, 0..1 of the whole picture). Guess returns `handover` + `pin`; `clean_guess` keeps them.
13. Detector `AskodoxCounterHandover` (pure, `eyes_counter.dart`) fed in `_spotLook` after `w.feed` with the spot's
    cells: a STABLE state = at least 2 looks over >= 1.5 s whose cells differ from each other < 0.04; a snap when a
    stable state differs from the empty picture >= 0.03 AND from the LAST SNAPPED state >= 0.03 (so goods added one at
    a time and a busy counter that never empties still snap). >= 4 s between snaps. `askodoxEyesCamNeedsPace`
    includes `counter_bill`. A warning on the run card when the empty picture is older than 3 h ("ఖాళీ కౌంటర్ ఫోటో
    మళ్ళీ తీయండి").
14. Picture order: full picture -> `askodoxEyesPixelate` the mask -> `askodoxEyesBlurForGuess` on the WHOLE picture
    (null = send nothing) -> crop the zone (+10%) -> send. Size 640 (that function's own). Hook = new optional
    `AskodoxEyesRunnerIo.counterSee(cam, box, mask, seq)`.
Owner phone
15. Only the counter page `/pos/:id/sale` polls (every 5 s, only when GET says `on`), plus `?ask=` from the push (route
    + constructor). No Home polling. The card uses no new icon (text buttons). Bottom-bar words అవును / కాదు / ఆపు answer
    the card first (in `_fromBar`).
16. Yes failing for no net = "ఇంటర్నెట్ లేదు, మళ్ళీ పంపుతున్నా" and the SAME ask id is retried (never the offline queue).
17. Pay: UPI when a payment is shown and not changed; else the card's pay row shows Cash (default) / UPI / బాకీ?
    -> బాకీ goes to the కాదు path (the bill with that customer). Cash stays the default (most counter sales).
Timing
18. Camera time = server `ask.at` -> `answered_at` (includes AI + push delay; honest, not phone-sent). Fast bill
    `took_ms` is measured at `make()` (the hold is not the person's time). The bill page `/me/business/:id/bill`
    (`bill_steps_screen.dart`) is timed too; quick bill passes `took_ms` / `way` through `pos_quick_bill`.
19. Asks that were కాదు / expired / by_hand count as misses in the speed report.
Not fixed in P1 (on purpose): tea handed straight to the hand (never on the counter) is not seen; meat on the scale is
the existing counter_scale F1 path; services with no goods use the chair / bay visit (later); clothing sizes are asked.
