# Camera eyes, phase 2: every camera reading fills the shop's own work (owner 2026-12-11)

Owner, on the main chat (2026-12-11), after phase 1 (#856, #858, #871, #873, #875):
- "మొత్తం బిజినెస్ ఆపరేషన్స్ మొత్తం ఈ కెమెరా స్టడీ చేసి మొత్తం అన్నీ యాప్లో ఉన్నవి ఫిల్ చేయటం, అవన్నీ రిపోర్ట్స్ అవన్నీ కూడా ఇచ్చే విధంగా"
- "ఒక్క కెమెరా అని కాదు, ఏ కెమెరాలో రీడ్ అయినా కూడా, అది డివిఆర్ సెటప్ అయినా లేకపోతే ఫోన్ సెటప్ అయినా, ఏది రీడ్ అయినా కూడా
  ఆ రీడింగ్ని బట్టి అక్కడ ఆ పనిని ఇక్కడ సులభతరం చేసి ఇవ్వటం."
- "అవును, మొదలుపెట్టు" (phase 2).

Standing rules applied: every business (not just the chicken shop), the user only says అవును / కాదు / ఆపు, every feature
tells + shows + does, the phone alone must work (DVR / old phones are extras), no camera limit, Shorebird patch when
Dart-only.
Version 2 (after 2 fresh reviews, `review.md`): every finding is fixed below or listed in section 9. Phase 1 design: `docs/designs/camera-eyes/design_draft.md` -- all of it stays; this adds to it.

## 0. Rules this phase keeps (from phase 1 + repo rules)
- No picture is kept by ASKODOX. Readings are numbers; they travel camera phone -> owner / manager phones sealed
  (AES-GCM, pairing key), the server keeps the sealed box 7 days and cannot read it.
- A reading never becomes a record by itself when it touches MONEY (a bill, a purchase, day-close cash): the owner /
  manager says అవును first, and each money card says "కెమెరా అంచనా / camera estimate".
- Floor states the camera phone may set itself (tables, F5) are OPT-IN with one yes at setup, are written with their
  own source `cam` and can only undo what the camera itself started -- never a customer's QR sitting.
- The camera NEVER marks attendance and never says WHICH person (`.claude/rules/attendance.md`). It may only see
  "the shop opened" and, on the owner's yes, REMIND staff to check in.
- Watching staff spots (`staff`) and the cash drawer (`drawer`) is OPT-IN, each with its own yes, and the shop-sign
  line grows to say so: "ఈ shop లో CCTV + AI లెక్కింపు ఉంది (సరుకు, కాటా, counter, drawer)". Their results are shop
  numbers only: never next to a name, never per person.
- Children / patients / private rooms: shops with flow 7 (classes), flow 9 (OP token), templates salon / pharmacy
  with treatment rooms, hotel rooms and play areas: the AI setup guess NEVER runs (boxes are placed by hand with the
  same drag as phase 1), phase 1's main-phone recording defaults to OFF there, and the private-room ఆపు card shows.
- Never "thief", "missing", "cheating"; differences are "లెక్క కలవలేదు, ఒకసారి చూడండి" with numbers only.
- Counting on the phone is free. AI Credits only for an AI picture read (phase 1 scale crop, F4 cash picture); the
  cash picture is optional and never blocks the free day close (`shop-free-core.md`).

## 1. Camera model change: SPOTS (needed by everything below)
`AskodoxEyesCam` today has one `place`, `line`, `zone`, `display`. Phase 2 adds `spots: [{id, place, box:[l,t,r,b],
ref?, table_id?, product_id?, product_name?, decimals?, on}]` (max 12 a camera; `id` = short random). Migration in
`fromJson`: an old `zone` -> a spot with the camera's place (`counter`), an old `display` -> a spot `unload` (or
`counter_scale` when the place is `counter_scale`). `line` stays on the camera (trips). Counts are keyed
`<camera label>#<spot id>`; each display spot has its OWN `AskodoxEyesScale` (the phase 1 runner shared one and the
last display camera won). One physical scale may hold BOTH roles (unload + counter_scale): a weighing is an ARRIVAL
when the unload line crossed in the last 10 minutes AND it is >= 5 kg (or >= 3 weighings in the arrival), else a SALE.

## 2. Readings (camera phone; any source: phone camera 0, old phones 21+, DVR channels 1..16, ONVIF 1000+)
Pure Dart in `eyes_logic.dart` / new `eyes_spots.dart` (tests) + `eyes_runner.dart` (loop).
- R1 `line` trips: phase 1, unchanged.
- R2 SALE weighings at `counter_scale` spots: `AskodoxEyesScale(mode: sale)` records the LAST settled value before
  the display goes back near 0 (a top-up 1.0 -> 1.3 is one 1.3 sale; live bird then dressed meat with no zero between
  them is one sale of the last value). Thresholds are parameters: zero below 0.02 kg in sale mode, upper limit per
  template (50 kg; wholesale 500 kg). The display is read only while that spot's box (or the camera's counter spot)
  moved in the last 20 s, at most 1 OCR a second, paused after 3 identical reads until the box moves again. Crop from
  the sub-stream picture when the digits box is >= 20 px tall there, else the main stream. No AI for sales.
- R3 OCCUPANCY (`dwell`) for spots, NOT from the moving background (a sitting person becomes background in ~30 s):
  each spot keeps an EMPTY REFERENCE grid (the camera's 48x32 cells inside the box), taken at setup on the owner's yes
  "ఇప్పుడు ఈ చోటు ఖాళీగా ఉందా?" and learned again only while the spot is FREE and its difference is small (slow 2%
  update, so day light changes follow). Both grids are brightness-normalised (mean subtracted) before comparing.
  Spot BUSY when >= 12% of its cells differ by >= 28 from the reference for >= 6 s; FREE after 20 s below 6%.
  Busy..free = one VISIT {from, to, peak} (peak = phase-1 moving blobs inside the box, a rough "how many"). Visits
  < 8 s are dropped. Times in SECONDS, not looks (DVR cameras are looked at less often). A spot with no reference yet
  says so on the run card and gives nothing.
- R4 day open / close: the first and the last minute of the BUSINESS DAY (from the night window's end to its start;
  the night window is fixed for closing times after midnight, section 5) when any day camera saw movement ->
  `{t:'open', day, at}` sent once (for F3) and `opened` / `closed` in the day report. 24-hour shops (night = no) skip it.
- R5 `drawer` spot (opt-in): visits counted, day total only.
- R6 cash notes picture: section F4.
- R7 night guard + R8 rack fill: unchanged.
- Camera budget: phone camera 0 every tick; old phones in batches (#875); DVR / ONVIF channels in turns, capped by RAM
  (1 / 2 / 4); priority counter_scale > table > queue / chair / bay > door / counter / staff. Setup says plainly when a
  camera's spots get looked at less than every 2 s ("ఈ phone కి ఎక్కువ cameras; కొన్ని నెమ్మదిగా చూస్తుంది").

Box payloads (sealed, one JSON each, each < 16,000 sealed chars -- tested):
- `{t:'counts', day, cams:{"<label>#<spot>": {place, in, out, zone, busy_s, visits}}}` cumulative (as phase 1).
- `{t:'sales', day, from_seq, s:[[sec_of_day, grams, spot_ix], ...]}` max 300 a box; NOT cumulative, so unsent sales
  are kept in the camera phone's prefs (`askodox.eyes.phone.v1` -> `pending_sales`, max 3000) until the server took
  them; `spots:[{ix, product_id, product_name}]` names the spot's item.
- `{t:'open', day, at}` once a day. `{t:'day', day, opened, closed, visits:{place: [count, avg_s, max_s, busy_s]},
  tables:[{table_id, visits, busy_s}], drawer, door_in, sales_n, sales_g}` once at closing (hint `day_report`).
- phase 1 `arrival` / `practice` / `offline` unchanged.
The owner phone shows "కొన్ని లెక్కలు రాలేదు" on any card built from a day with a `gap`.

S1 ONVIF (pure Dart, `eyes_onvif.dart`, NO new package): discovery = WS-Discovery probe sent twice from a
`RawDatagramSocket` BOUND TO THE Wi-Fi ADDRESS (`askodoxEyesOwnAddress()`), replies are unicast (no MulticastLock, no
manifest change), plus a unicast POST of `GetSystemDateAndTime` to `/onvif/device_service` on ports 80, 8000, 8080,
8899, 2020 inside the existing /24 scan. Sign-in: first the unauthenticated `GetSystemDateAndTime` -> device clock;
WS-UsernameToken PasswordDigest = base64(sha1(nonceBytes + created + password)) with `Created` from the DEVICE clock;
stop at the FIRST NotAuthorized (Hikvision locks). XML read with RegExp on local names (any prefix: tt / trt / wsdd /
d / s / env) -- fixtures from four brands in tests. `GetProfiles` -> per profile `GetSnapshotUri`; the smaller
profile = sub-stream. Stored as a SOURCE list on the camera phone: `AskodoxEyesPhone.sources: [{id, brand:'onvif',
host, user, pass, uris:{"<ch>": {sub, main}}}]` (prefs, never the server); channels become camera numbers 1000 + 100 x
source index + channel; `AskodoxEyesDvr` gets a `pictureUri` path (digest code takes the HTTP method). The DVR
password stays the one typed input; for Hikvision the card says "ONVIF on చేసి ONVIF user పెట్టమని installer కి
message రాయనా?" (draft only).

## 3. Plans for every business (server DATA, `camera_eyes.PLACES` / `PLANS` + kit places)
New places: `counter_scale` (display + dwell), `staff` (dwell, opt-in), `drawer` (dwell, opt-in, default off),
`queue` (dwell), `table` (dwell, many spots), `chair` (dwell, many), `bay` (dwell, many), `floor` (dwell + zone).
`counter` gains dwell. `PIECES`: `dwell` ready, new `occupy`. Places per shop = template row (phase 1) + places from
the shop's kit (`PosStore._kit`: flows + sub-category), in `plan_for(kind, flows, sub, has_weighed)`:
- every shop: `staff`, `drawer`. Flow 1: `counter`.
- `counter_scale`: meat_fish and vegetables ON by default; kirana / wholesale / bakery / any shop with an active kg / g
  product: offered, default OFF (packed goods are common) and money cards only after the learning week (F1).
- Flow 2: `table`, `kitchen`. Flow 3: `chair` for beauty / health / fitness sub-categories, nothing extra for rooms,
  turfs and rentals (privacy; `door` + `counter` only). Flow 4: `bay`. Flow 5: `floor` for fitness, else nothing.
  Flow 6: `door` + `counter`. Flow 7: `floor` (count only, no AI guess). Flow 8: `floor` + `queue`. Flow 9: `queue`
  (no AI guess).
- `no_guess: true` for flows 7, 9 and health / education sub-categories; `private_rooms` also for flow 3 beauty /
  health and flow 9.
A backend test walks EVERY `business_kit` default sub-category and asserts its place list (no `chair` for rooms,
`floor` for gyms and classes, `door` + `counter` for flow 6, no guess where children / patients are).
`plan` adds `fills: {place: {te, en}}` (what each place will fill; shown on the setup card), `tables: [{id, name}]`,
`products_kg: [{id, name, unit}]` (active kg / g products, for the scale item chips), `no_guess`, `business_day`.

## 4. Fills (owner / manager phone; every card = అవును / కాదు / ఆపు; eye-bar words too)
Pure `eyes_fill.dart` (tests) builds cards from the local book + today's records; the screen only draws them. Cards
are built on page open and when a `news` box arrives. The book keeps raw sales only until their day's F1 card is
answered, then day totals (book size). Pushes and entry points follow early access (`askodoxEarlyAccessSoon`,
phase 1 rule): a person who cannot open a target page is not sent there.

- F1 COUNTER SALES. Owner phone asks `GET .../camera-eyes/weighed?day=` (owner / manager): that business day's
  weighed bill lines `[{at, kg, product_id, txn}]` (unit kg -> qty, g -> qty / 1000, pack / weight lines by their
  `weight` grams; cancelled bills INCLUDED and marked, so their weighings count as matched; `txn` = the client txn id
  so camera-made bills are recognised). Matching: each camera sale to the nearest unmatched bill line from 2 min
  before to 30 min after, kg within +-5% (min 0.03 kg), closest first; camera-made bills (`txn` starts `eyes-`) match
  their own weighings by key.
  The card shows only when camera kg exceeds billed kg by > 5% AND > 1 kg. The FIRST 7 days with a counter scale are a
  learning week: the card only reports ("కెమెరా 241 kg, bills 225 kg") and asks "సరైనదేనా?" -- no billing offer -- and
  the money offer starts after that week only if the owner said అవును to at least 3 of those days.
  After the learning week: "ఈ రోజు సేల్స్ కాటా సుమారు 241 kg చూసింది, bills లో 225 kg. 14 కాటాలు (16.2 kg) bill లో
  కనబడలేదు. చూపించనా?" అవును -> the list (one row each: time, kg, item, ≈₹) where each row has the same three buttons
  "cash bill" / "UPI bill" / "sale కాదు" and the top has "అన్నీ cash bills" (the one-tap yes). కాదు -> "సరే, ఈ రోజు
  వదిలేస్తాను" (saved, no bill). ఆపు -> sales cards off. With 2+ items at one scale the rows ask the item (chips).
  Shown BEFORE the day is closed: it is also the first line of the day-close steps when unanswered; after the day is
  closed the card only reports.
  Bills: `POST .../camera-eyes/sales-bills` {day, rows:[{key, at, kg, product_id, method: cash|upi}]} max 200, owner /
  manager only (`_reader`) + `sell`. Server per row: line from the product (kg -> qty_milli = kg x 1000, g -> grams x
  1000), `pos_tax.invoice_totals` for the grand total, `create_invoice` with `offline: true`, `issued_at` = the
  weighing time (so hours and the day stay right), weight `{gross_milli, source:'camera'}` stored as
  `camera_estimate` (WeightIn and the store's allowed sources gain it; the bill shows "కెమెరా కాటా"), payment
  [{method, grand}], `client_txn_id` "eyes-<key>", notes "కెమెరా కాటా". 409 same txn -> `already`. A closed day ->
  409 `day_closed` (nothing made). Not kg / g -> 400. Returns {made, already, failed:[{key, reason}]}.
- F2 ARRIVALS. Meat: phase 1 yield-lot card. Other kinds: "సరుకు సుమారు N trips వచ్చింది. Purchase రాయనా?" అవును opens
  the purchase steps (`/pos/:id/purchase/new`, which gains `?note=` shown as the first line); never written blind.
- F3 OPEN + ATTENDANCE (shops with staff). Card time: after the `open` box AND after `start_time + grace_min`
  (attendance settings) AND only on a working day (not a holiday in `pos_att_holidays`). Reads `/attendance/today`;
  "expected" = members on the roll with `today == null` (not on leave / half / paused). "ఈ రోజు shop 8:52 కి
  తెరిచారు. Check-in 1 మంది. ఇంకా check-in చేయనివాళ్లు 2 (ఒకరికి ASKODOX app లేదు: మీరే చెప్పండి). గుర్తుచేయనా?"
  అవును -> `POST /api/pos/businesses/{id}/attendance/remind` (pos_frontdesk, role owner / manager checked directly):
  one push per member with `app_user_id` and no row today, at most once a person a day (`pos_att_reminders
  (business_id, phone_key, day)` -- the FULL phone key), route = their check-in step; returns {sent, already, no_app}.
  Day report: opened vs start time.
- F4 CASH. Day close (`day_steps_screen.dart`), counted-cash step: an optional line "notes ని కెమెరాతో లెక్కపెట్టనా?"
  (hidden when AI Credits are low) -> one picture with this phone's camera (existing cash count read) -> filled ONLY
  when the read has no `hints` / `unclear` / `looks_odd`; otherwise "notes విడివిడిగా పరచి మళ్ళీ" and the box stays
  for typing. The person's own Close button is the yes. On the camera phone the run screen's "💵" button takes
  `AskodoxEyesPhoneCamera.picture(sub:false)` (the runner already holds the camera) and shows the total; that phone
  is often the owner's / manager's sign-in at the counter, so it can also open the day-close step.
  Drawer (opt-in): day report "drawer సుమారు 46 సార్లు, cash bills 38" as shop numbers.
- F5 TABLES (flow 2, opt-in "టేబుల్స్ కెమెరాతో చూడనా?" at setup). The camera phone, device secret, only while the
  business is open and inside the business day, and only in shops with a table order in the last 14 days:
  - spot FREE >= 2 min -> BUSY >= 60 s, no open order, no live sitting, not within 15 min of the table's last turn ->
    `POST .../camera-eyes/table/{table_id}/sat` -> new `PosTableWatch.sat(..., source='cam')`.
  - a `cam` sitting whose spot is FREE >= 3 min with no order -> `.../table/{id}/left` -> ends ONLY a `cam` sitting
    (new device method, no `_floor` user check) and writes the turn with source `cam:<sit id>`, `ordered = 0`.
  - billed table turning free: nothing (the existing turn sync makes it dirty).
  `pos_table_sits` gains `source TEXT DEFAULT 'qr'`; the table report counts `cam` turns apart; caps 60 calls a table a
  day (`camera_eye_table_calls (business_id, table_id, day, n)`, 30 days).
- F6 QUEUE / CHAIRS / BAYS / FLOOR: report lines only (no comparison card: the day report has no bookings / job cards
  data): "OP వేచి ఉండే చోట సగటు 18 నిమిషాలు (ఎక్కువ 11-12)", "chair 1 busy 5 గం 20 ని", "floor లో ఒకేసారి ఎక్కువ సుమారు 14".
- F7 DAILY CAMERA REPORT: the camera phone's `day` box at the end of the business day (hint `day_report`, once a day)
  -> one card on the camera eyes page with every number above + `say_te` / `say_en` for the voice. Kept 30 days in the
  book as totals.
- F8 LIVE NUDGE (opt-in): counter spot busy >= 4 min with peak >= 3 while the `staff` spot is FREE -> hint
  `counter_wait` (max 1 an hour) -> fixed tray words "కెమెరా కళ్ళు: counter దగ్గర వేచి ఉన్నారు".

## 5. Server (`camera_eyes.py`, `routes/camera_eyes.py`, small hooks)
- Plans as section 3 (`plan_for` signature grows; registry keys stay, new ones are additive).
- Guess: `GUESS_PROMPT` + `clean_guess` gain `boxes: [{place, box}]` (max 12, 0..1, at least 0.04 wide / tall); never
  called when `no_guess` (server refuses 403 `no_guess`).
- `GET .../camera-eyes/weighed?day=` and `POST .../camera-eyes/sales-bills` as F1.
- `POST .../camera-eyes/table/{table_id}/sat|left` (device secret) as F5.
- `POST /api/pos/businesses/{id}/attendance/remind` as F3.
- Relay: `BoxIn.hint: Optional[Literal['arrival','practice','offline','day_report','counter_wait']]`; tray
  `event_key = camera_eyes:{hint}:{biz}:{day or hour}` with fixed te / en words per hint (phase 1 `news` without a hint
  keeps its hourly key).
- Night window fix (phase 1 bug, server `guard_window` + Dart `askodoxEyesNightWindow`): a FROM time before 12:00
  (closing after midnight) belongs to night_day + 1; `business_day` = from the night's end to its start.
- Registry `camera_eyes_phase2`; tables `pos_att_reminders` and `camera_eye_table_calls` purged after 30 days by
  `camera_eyes_watch`; retention row grows one line.

## 6. Cost, phones, languages, release
- On-phone and free except the optional cash picture (AI Credits) and phase 1's scale crop.
- 2 GB phones: one grid per camera serves all its spots; sales OCR at most 1 a second only while the counter moves.
- Words te + en (other app languages fall back to en through the existing text helper, as phase 1); voice via the
  eye-bar speaker.
- Release: camera eyes is NOT in Shorebird release 1.0.0+1990; it reaches phones with the next release (the .aab
  2011 being built from main). Phase 2a adds NO native code, icon or package, so after that release it goes out as a
  Shorebird patch of it. Only new icons the release already draws are used.

## 7. Phase 2b (native, needs a new .aab; only after 2a is merged; ONE .aab ask at the very end)
- Screen-off running: a foreground service (`FOREGROUND_SERVICE_CAMERA` + `_DATA_SYNC`, Play declarations).
- On-phone person detector through the Google Play services TFLite runtime (app-size rule), model downloaded on first
  use -> real headcounts; counts only.
- RTSP for XMEye / RTSP-only cameras.

## 8. Tests
- Dart: spots migration; occupancy (reference, brightness normalising, busy 6 s / free 20 s, 8 s drop, sitting still
  stays busy); sale mode scale (last value before zero, top-up, live then dressed, limits); arrival vs sale on one
  scale; day open / close incl. after-midnight closing; box sizes < 16,000; pending sales kept; ONVIF digest, clock,
  XML fixtures, probe match; F1 matching (window, 5%, cancelled, own `eyes-` bills, learning week, gap threshold,
  day closed); F3 rules (start time, holiday, no app); F5 gating; F7 text.
- Backend: plans for every template + every kit sub-category; weighed lines (kg / g / weight / cancelled / other
  shop); sales-bills (idempotent, roles, price + tax total, time, closed day, non-kg); table sat / left (device auth,
  source, only cam sittings, caps, other shop); attendance remind (once a day, no app, roles); hints + event keys;
  night window after midnight.

## 9. Not in phase 2a (said plainly)
No identity / face recognition, no individual people or bird counts (2b), no screen-off running (2b), no RTSP /
XMEye (2b), no automatic purchases (a supplier bill is needed), no automatic day close, no comparison of chairs /
bays with bookings / job cards (the day report has no such data yet). Typed inputs that stay: the DVR / ONVIF
password, a real count on "కాదు" (phase 1), the item chips when a scale sells 2+ items.
Review findings not taken: none dropped; F6 comparison removed instead of building a new report.
