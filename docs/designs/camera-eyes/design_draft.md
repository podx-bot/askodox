# Camera eyes, phase 1: chicken shop pilot, built for every shop (owner 2026-12-10)

Owner's page "ASKODOX కెమెరా కళ్ళు — లోతైన విశ్లేషణ" (Claude Doc Ua5qhSutDHrHwLtUzLMLCb) + his "Start work".
Phase 1 there: DVR connect, line counting (unloading, cutting, door), scale display reading, link to the Chicken
yield guide, night guard. Pilot = his own chicken shop; the engine is the same pieces for every business.
Version 2 (after 2 fresh reviews, `review.md`): every finding is fixed below or listed in section 9.

Builds ON the existing shop CCTV phase (`shop_cameras.py`, `lib/features/shop_cameras/`, owner 2026-12-01/05):
spare phone on the shop Wi-Fi, DVR address / user / password ONLY on that phone (`askodox.shopcam.v1`), still
pictures over HTTP with Digest sign-in, motion grid (`askodoxMotionScore`). Nothing there is removed. Camera eyes
never PUTs `/cameras` (that rewrites the owner's camera list); it only reads it.

## 0. Rules this design keeps
- Video, photos, faces stay on the shop phone / DVR. ASKODOX keeps NO picture. Two pictures may LEAVE the phone, each
  read once and dropped, never logged: the setup "guess" (faces blurred on the phone first) and a doubt crop of the
  scale display (digits only). Words: "ఒక్కసారి చూసి వదిలేస్తాం".
- Counts are numbers only. They go shop phone -> owner phone end-to-end encrypted (AES-GCM 256, key from a pairing
  QR); the server keeps the sealed box 7 days, it cannot read it.
- Every line to the owner ends in అవును / కాదు / ఆపు. Every count says "కెమెరా అంచనా / camera estimate".
- Never "thief", never "missing", never blames a person. Counting staff work is told to staff: the setup page shows a
  shop-sign line "ఈ shop లో CCTV + AI లెక్కింపు ఉంది" to print / show (owner's yes).
- Counting on the phone is free. The doubt crop uses AI Credits of the SIGNED-IN account on the camera phone (the
  owner's or manager's; same as `shop_cameras.read`). The setup guess is paid by ASKODOX (capped).

## 1. Pieces (DATA, `camera_eyes.PIECES`)
`line` (motion crossing a drawn line, in / out), `zone` (moving blobs inside a box now), `display` (scale digits),
`motion` (movement while closed = night guard), `ask` (one doubt crop to the AI), `fill` (rack fullness = existing
`shop_cameras` read), `dwell` (later). Phase 1 RUNS line, zone, display, motion, ask; `fill` already exists;
`dwell` is `ready: false`, shown as "త్వరలో" -- never pretend.

HONEST LIMIT (review #1): phase 1 has NO object detector. ML Kit's on-device object detector knows only 5 coarse
classes (no person, no bird) and max 5 objects, so it is NOT used. A `line` counts MOVING BLOBS crossing the line
(a person, a crate, a man carrying birds): it counts TRIPS, not single birds. The bird number = trips x "birds per
trip" (asked once, yes / no on a guess, default 10; corrected by the learning week). A real person / bird detector
(TFLite COCO model) is phase 2 with its own .aab.

## 2. Plans per business (DATA, `camera_eyes.PLANS`, every kit kind)
Key = the shop's Business Kit kind (`PosStore.business(...)["kit"]["kind"]`, falls back to the template), so a
chicken shop that picked "general" with a meat sub still gets the meat plan. Each plan = places with pieces + words.
EVERY `pos_store.TEMPLATES` key has an explicit row (test checks):
- `meat_fish`: `unload` (line + display "కాటా"), `cut` (line), `door` (line), `night` (motion, default ON).
- `kirana`, `supermarket`, `wholesale`, `vegetables`, `bakery`, `hardware`, `stationery`: `unload` (line
  "బస్తాలు / బాక్సులు"), `door`, `counter` (zone queue), `night`.
- `restaurant`: `door`, `counter`, `kitchen` (motion while closed), `night`.
- `jewellery`, `pharmacy`, `electronics`: `door`, `counter`, `night` (default ON).
- `salon`, `clothing`, `repair`, `general`: `door`, `counter`, `night` (default OFF). Salon / clothing: setup says
  "trial / changing / washroom వైపు కెమెరా ఉంటే ఆపు నొక్కండి" and the guess never runs on a camera the owner marked so.
Night words per item: meat items read from the owner's own latest yield lot (chicken "కోళ్లు", mutton "మేకలు",
fish "చేపలు"), default chicken.
GET `/api/pos/businesses/{id}/camera-eyes/plan` (owner / manager) -> `{kind, places:[{key, te, en, pieces, what_te,
what_en, night_default}], pieces:[{key, ready, te, en}], night:{from, to, source}, server_time}`.
Night hours come from the SERVER: from = the owner's closing time (`pos_closing_time`, read server side, so a
manager's phone never needs that owner-only route) else 22:00; to = 06:00 (no opening time is stored anywhere);
wrap past midnight handled; a 24-hour shop says కాదు to the night card.

## 3. Camera phone flow, app `lib/features/camera_eyes/`
Route `/my-shop/camera-eyes` (shop page names rule) -> `/pos/:id/camera-eyes`. Owner or manager signs in on the spare
phone (same as shop_cameras). The page has two sides: "ఈ phone కెమెరా phone" and "నా phone (owner)".
1. Register as the camera device: POST `.../camera-eyes/device` {push_token} (owner / manager) -> a device secret
   (random, server keeps only its sha256) + `kid`. One camera device per shop; a new one replaces the old (the old
   secret stops working). Every relay / alert / ask / alive call sends `X-Eyes-Device: <secret>`. The camera phone
   NEVER takes relay boxes and its push token is skipped by night alarms (else the alarm would sound in the empty
   shop and warn the intruder).
2. DVR: if `askodox.shopcam.v1` has this shop's DVR, use it (brand now saved there too, falls back to the server's).
   Else "DVR వెతకనా?" yes -> scan the phone's /24 on ports 80, 8080, 81 (`/ISAPI/System/deviceInfo` -> Hikvision,
   `/cgi-bin/magicBox.cgi?action=getDeviceType` -> Dahua / CP Plus; 401 = found), 32 at a time, 300 ms each. Found ->
   address filled; the owner types ONLY the DVR password (`obscureText`, the one unavoidable input). A test picture
   is taken; a wrong password stops at the FIRST 401 and asks again (Hikvision locks an IP after repeated failures).
   No picture -> honest line "ఈ DVR still picture ఇవ్వదు (XMEye / port 34567 రకం). RTSP వచ్చే version లో." + "ఎవరు
   install చేశారో వాళ్ళకి password / ISAPI on చేయమని message రాయనా?" (draft only, owner sends).
3. Cameras 1..N from the shop_cameras list (else 1..4). One still picture each.
4. Guess: "ASKODOX ఈ ఫోటోలు ఒక్కసారి చూసి ఏ కెమెరా ఏ పని చేయాలో చెప్పనా?" yes -> faces blurred on the phone (ML Kit
   face detector already in the app), picture scaled to 640 px, POST `.../camera-eyes/guess` -> `{place, line, inside,
   display}` clamped to the plan. Cap 24 a shop a day + 48 an account a day. No / failure -> place by camera role
   (door->door, counter->counter, rack->unload, other->night).
5. Per camera one card: picture + drawn line (arrow = inside) / box + "ఇది కాటా + బండి దించే చోటు. trips, కాటా అంకె
   లెక్కపెట్టనా?" అవును / కాదు (another place from chips) / ఆపు. Line ends / box can be dragged (optional).
6. Display card (display places): reads it once and shows "కాటా 2.35 kg అని చదివాను. సరేనా?" yes = decimals fixed
   to what was read; no -> chips 0 / 1 / 2 / 3 decimals. Weight window only (rate / amount windows ignored).
7. Birds per trip (unload in meat shops): "ఒక్కో trip లో సుమారు 10 కోళ్లు. సరేనా?" yes / no (chips 5 / 8 / 10 / 12
   / 15 / 20) / ఆపు.
8. Night card: "రాత్రి 10:00 నుండి ఉదయం 6:00 వరకు కాపలా పెట్టనా? మొదటి రాత్రి practice (alert రాదు)." yes / no (chips
   of other hours) / ఆపు (no guard).
9. Start: keeps the screen on with the existing `keepScreenOn` device call and dims it (new `screenDim` call); text
   "charging లో పెట్టి ఈ page తెరిచే ఉంచండి". No background service in phase 1 (section 9).
10. Pairing: shows a QR `askodox-eyes:1:<business_id>:<kid>:<base64url 32-byte key>` only for 2 minutes after a yes
    ("మీ phone చూపించనా?"), never left on the always-on screen. Key in `askodox.eyes.key.v1` = ONE JSON map
    {business_id: {key, kid}} (account-scoped list; sign-out stashes it, same as the DVR password). "కొత్త key"
    makes a new key + kid (every owner phone must scan again; old boxes stay unreadable, said plainly).

### Runner (pure logic `eyes_logic.dart`, loop `eyes_runner.dart`)
- One `EyesDvr` client per DVR: keeps the HTTP client and the Digest nonce (no 401 round trip per picture), sub-
  stream first (Hikvision `/ISAPI/Streaming/channels/{n}02/picture`, Dahua / CP Plus `snapshot.cgi?channel={n}
  &subtype=1`), falls back to main once and remembers. A DISPLAY is always read from the MAIN stream crop.
- Live cameras (line / zone / display) in turns; target 2 pictures a second each; start 2 live cameras, a round >
  1.5 s drops to 1, < 0.4 s allows up to 4.
- Line: picture -> grey 48x32 grid -> changed cells vs the slow BACKGROUND of THAT camera (not the last picture: that would mark where a thing was AND is) -> blobs (connected cells,
  ignore < 2 cells or > 85% of the grid) -> one `EyesTracker` PER CAMERA (nearest centre, max jump 45% of the frame,
  drop after 3 unseen). A crossing = the track's centre moves from > 4% on one side to > 4% on the other side of the
  line AND the crossing point lies on the drawn segment; once per track per direction. `in` = owner's inside side.
- Zone: blobs whose centre is inside the box; max per 5 minutes kept.
- Display: main-stream crop -> ML Kit Latin text recognition (Play services variant, like face) -> `askodoxScaleValue`
  (digits only, decimal placed by the fixed decimals, 0.05..500). A WEIGHING = same value (+-0.02 x the step) three
  reads in a row, after near 0 or a change > 0.5 kg, AND the place's line saw a crossing in the last 10 minutes
  (else it is a sale on the counter scale, ignored). Weighings with gaps < 15 min form ONE arrival (sum kg, trips).
  Unreadable 3 times while unloading -> ONE crop to POST `.../camera-eyes/ask` (AI Credits image, released when
  nothing read; cap 60 a shop a day); the answer is marked "AI చదివింది" and never saves without a yes.
- Night guard: inside tonight's hours, every night camera looked at every 5 s on the sub-stream. Movement =
  `askodoxMotionScore` >= 0.06 in 3 of 4 looks. Ignored: a whole-picture brightness jump (IR day/night switch), and
  any movement while an unload line crossed in the last 10 minutes (supplier van at 4 am -> it becomes an arrival).
  Practice night: alerts only listed on the camera phone; next day "నిన్న రాత్రి 2 కదలికలు (practice). రేపటి నుండి
  alert పంపనా?" yes arms. Armed: POST `.../camera-eyes/alert` {cam_name, at}; that camera quiet 10 min; server caps.
- Alive: POST `.../camera-eyes/alive` every 2 min {guard_from, guard_to (epoch, when armed)} -> server time back
  (the phone keeps the offset: old phones have wrong clocks). Day keys use India time from the corrected clock;
  `night_day` = the date the night started.
- Boxes: every 5 minutes, ONLY if something happened (crossings, zone peak, weighings, arrivals, night practice
  events): seal `{v:1, seq, day, from, to, cams:[{cam, place, in, out, zone_max}], arrivals:[{at, kg, trips, cam}],
  weighings:[...], read_fails, practice:[...]}` with AES-GCM, 96-bit random nonce, AAD = `business_id|v|kid|seq`.
  A failed POST keeps the box (max 50) and retries; `seq` lets the owner phone say "కొన్ని లెక్కలు రాలేదు".

## 4. Server (`backend/app/services/camera_eyes.py`, routes `routes/camera_eyes.py`)
Tables (all `business_id`, no `user_id` column; test reset covers them):
`camera_eye_devices (business_id PK, secret_hash, kid, push_token, by_user, created_at, last_seen, guard_from,
guard_to, down_sent_night)`, `camera_eye_relay (id INTEGER PK AUTOINCREMENT, business_id, box TEXT <= 16 KB,
created_at, expires_at)`, `camera_eye_alerts (id, business_id, cam_name, at, night_day)`, `camera_eye_quiet
(business_id, night_day)`, `camera_eye_listeners (business_id, user_id, on)`, `camera_eye_usage (business_id, day,
guesses, asks)`, `camera_eye_account_usage (user_id_hash, day, guesses)`.
- Device calls (`X-Eyes-Device` must match the shop's device AND the caller is still a member with `view`):
  POST relay (store box, 7 days, cap 2100 a shop, oldest dropped), POST alert, POST ask, POST alive.
- Readers (owner / manager by ROLE, never accountant / staff): GET `.../camera-eyes/relay?after=<id>` -> boxes with
  id > after (each phone keeps its own cursor; nothing is deleted on read, so 2 owner phones both get every box).
- POST `.../camera-eyes/device` (owner / manager): register / replace the camera device.
- POST `.../camera-eyes/listen` {on} (owner / manager): who hears night alarms. Default: the owner only.
- POST `.../camera-eyes/quiet` (owner / manager): no more alarms this night ("ఈ రాత్రికి ఆపు").
- Alert: not quiet, max 6 a night -> push `send_data` `type=alarm` (new native branch: own high-importance channel
  with the alarm sound, spoken even when payment voice is off, fresh 10 min) to every listener, SKIPPING the camera
  device's push token; event key `camera_alarm:<id>` = a new push kind `alarms` the "notices" switch does not mute
  (master switch still does). Text Telugu first + English: "కెమెరా కళ్ళు · రాత్రి కాపలా: <cam> దగ్గర కదలిక <time>".
  ONE notification (no second `notify`). Route = the page (early access: staff numbers; others get `/pos/:id/cameras`).
- Phone down: periodic job `camera_eyes_watch` every 5 min: an armed device with no alive for 15 min inside its guard
  hours -> ONE alarm a night to listeners "కెమెరా phone ఆగిపోయింది / DVR కనిపించడం లేదు". Same job purges expired
  boxes, alerts > 30 days, usage > 30 days.
- Guess (owner / manager, `reports`): one picture -> one vision call (`universal_image_service.analyze_with_prompt(...,
  fast=True)`), prompt lists the plan places; answer clamped; picture dropped.
- Ask: one crop -> `{kg}` or null; AI Credits reserve / release like `shop_cameras.read_picture`.
- Owner page push: when a box with an arrival or an alert lands, ONE tray `notify` an hour at most to readers
  ("కెమెరా కళ్ళు: కొత్త కాటా లెక్క") with the route; otherwise boxes are pulled when the page opens.
- Retention row in `data_notices.RETENTION` (en + te): boxes 7 days, alerts 30 days.

## 5. Owner phone ("నా phone" side; plus a card on the yield page when the page is open to that person)
- Pair: "కెమెరా phone QR చూపించండి" -> `AskodoxLiveScanScreen` -> key + kid saved. Each owner / manager phone pairs
  itself. A box with another kid -> "కెమెరా phone key మారింది. QR మళ్ళీ చూపించండి." A seen `seq` is dropped (replay).
- Pulls boxes (own cursor) on page open and on the tray push; adds them to a local day book `askodox.eyes.book.v1`
  (one JSON map, 30 days, account-scoped). Decisions go in the same book (so this phone never asks twice).
- Lines (each yes / no / stop):
  1. Arrival (meat shops): "కాటా 52.4 kg, సుమారు 24 కోళ్లు (కెమెరా అంచనా, 3 trips). Lot రాయనా? రేటు ₹X/kg (మీ
     చివరి lot నుండి)" -> yes saves an `AskodoxYieldBatch` (item from the last lot, liveGrams, count, that rate); no
     opens the yield page with kg + count filled (the owner fixes rate / weight there); stop = arrival lines off. With
     no earlier lot, yes opens the yield page filled (no rate guessed). Bird weight per item outside its range
     (chicken 1.0-4.0, country chicken 0.8-3.0, mutton 8-45 kg; fish: none) -> the line says "లెక్క సరిచూడండి" and
     yes only opens the yield page. Other kinds: "బస్తాలు / బాక్సులు సుమారు N trips" -> yes opens Purchases.
  2. Learning (first 7 days after pairing, at the shop's closing time else 20:00): "ఈ రోజు కెమెరా సుమారు 120 కోళ్లు
     వచ్చినట్టు లెక్కపెట్టింది. సరైనదేనా?" yes / no (-> the real number, the one typed input) / stop. Factor per place
     = median(real / camera) of the last 7 answers (0.5..2.0); shown as "సుమారు".
  3. Night: each alarm listed (time + camera) with "చూశాను, సరే" / "ఈ రాత్రికి ఆపు" (quiet) / "alert లు ఆపు" (listen
     off for me). Phone down lines same.
  4. Door: today's door "in" trips beside today's bill count from `/cameras/today` (existing), as an estimate.

## 6. Defaults chosen (owner can change later; listed in the report)
- Spare phone: Android 8+, 2 GB RAM runs 1 live camera, 3-4 GB runs 2-4 (it adapts by its own speed).
- Night alert: loud alarm + spoken words on the OWNER's phone (managers say yes on their own phone); no phone call
  in phase 1; first night is practice.
- Daily lines: FREE. Only the doubt crop of the scale uses AI Credits.
- DVR: Hikvision / CP Plus / Dahua found by itself; others -> the existing "custom picture address".
- Birds per trip 10; night 22:00 (or the closing time) to 06:00.

## 7. Native / release
- New native pieces: `google_mlkit_text_recognition` (Play services variant: exclude the bundled
  `com.google.mlkit:text-recognition`, add `play-services-mlkit-text-recognition`, manifest DEPENDENCIES `face,ocr`,
  app-size test updated) and the Kotlin `alarm` push branch + `screenDim`. That means a NEW Shorebird release + Play
  .aab (not a patch). `sms-consent-e2e` is run by hand (workflow_dispatch) before merging the app PR.
- Pure Dart: `cryptography` (AES-GCM), `image` (direct dep; already in the lock through `pdf`). No `wakelock_plus`
  (the existing `keepScreenOn` call is used).

## 8. Registry / switches / tests
- Registry `camera_eyes_phase1` (docs/approved_features.json, api rows + response_keys, depends `shop_cameras_ai`).
- Shop page name `camera-eyes` in `askodoxShopPageNames` / `askodoxShopToolPages` + server `SHOP_TOOLS`; chat action
  `camera_eyes` -> `/my-shop/camera-eyes`. Not in the early-access open list (staff numbers see it); the yield-page
  card and the push route follow `askodoxEarlyAccessSoon`.
- Screen help (en + te) for `/pos/:id/camera-eyes`; `askodoxNoBrandRoutes` entry; 0 raw colours (AskodoxLook);
  yes / no / stop also take eye-bar words.
- app_factory router, periodic job `camera_eyes_watch`, retention row, push kind `alarms`.
- Backend tests: plan row for EVERY template + night hours (closing / default / wrap), device register / replace /
  secret check, relay store / read by cursor / cap / expiry / readers' roles, alert caps + quiet + listener push +
  skipped device token + alarms kind not muted by notices, phone-down watch once a night, guess clamp + caps, ask
  credit reserve / release.
- Dart tests: blobs, tracker, crossing (both ways, once per track, segment, band), zone, scale parse with fixed
  decimals + weighing settle + counter-sale ignore + arrival grouping, night hours + brightness jump + unload mute,
  seal / open round trip + wrong key + wrong kid + replay, QR parse, owner lines (arrival / sanity / learning factor),
  plan parse.

## 9. Not in phase 1 (said plainly to the owner)
No person / bird detector (trips, not single birds), no face / staff recognition, no clip saving, no shared
knowledge DB, no purchase-bill compare, no crate tare (the owner fixes kg on "కాదు"), no background service (the page
must stay open; the phone-down alarm tells the owner when it stops), no RTSP (XMEye-type DVRs wait for it), no
ONVIF discovery, no masks for parts of a night picture, no "call a saved person" from the alarm.

## Addendum 2026-12-11: the phone's own camera is the base

Owner: "a phone alone must do this; a CCTV camera is the extra; small shops must get it with just a phone". Camera
number 0 is the camera phone's own back camera, DVR channels stay 1..16, and one source (`AskodoxEyesSources`) serves
every look, so trips, the scale, the yes / no / stop cards and the night guard work the same with a phone alone, a DVR
alone, or both. When no DVR is found, setup opens the phone's camera straight away with a stand guide that says and
shows what is wrong (too dark, too bright, moving) and three tips (high up, unloading path + scale in view, on the
charger). The camera stream is only looked at in memory (latest brightness plane); nothing is recorded or saved. The
phone camera needs the screen on (kept on, dimmed) and cannot see in the dark, so the phone-only night step asks for one
small light.

## Addendum 2026-12-11 (2): many phones, no CCTV budget

Owner: "No budget for cameras. Attach the old phones on the same Wi-Fi; all the recording stays in the main phone, like CCTV."

- **Old phone = one more camera.** On the old phone: Camera eyes -> "This is an old phone: one more camera". It opens its camera (same stand guide), dims the screen and runs a small server on the shop Wi-Fi (port 47800). It saves nothing itself.
- **Finding and pairing.** The main phone looks on every network it is on (the shop Wi-Fi, or its own hotspot when there is no Wi-Fi) and lists the old phones it finds. "Add" asks each one; the person taps yes ON THE OLD PHONE too, so nobody else on the Wi-Fi can attach a phone. Both keep a token. Bluetooth is not used: too slow for pictures.
- **Looking.** The old phone shrinks its own picture (48 x 32 grey grid, 1.5 KB) before sending, so a cheap router and a 2 GB phone keep up. This phone's own camera is looked at on every tick; old phones (no limit on how many, owner 2026-12-11) 2 a tick on a 2 GB main phone, 4 otherwise, the rest taking turns, and the run card says when the space, the Wi-Fi or the turns are stretched. DVR channels stay capped by the main phone's memory. Same trips, scale reading, cards and night guard.
- **Recording on the main phone only.** Small colour pictures: one a second while something moves, one a minute when still. Default 2 days (0 / 1 / 2 / 3 / 7), at most half the free space; the oldest hour goes first. Android's no-backup folder; never sent to ASKODOX. A playback page: camera, hour, play 1x / 4x / 16x, drag to a moment.
- **Drops.** An old phone that stops answering is looked for again by its id (new address from the router). Off the Wi-Fi for 2 minutes: one line for the owner. The run card shows each old phone: watching / off the Wi-Fi since / not charging (battery %).
- **Left for later.** Counting on the old phone while it is off the Wi-Fi; true video (frames are pictures, not a video file); running with the screen off.
