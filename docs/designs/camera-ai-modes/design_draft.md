# Camera AI modes (farm, shop, vehicle, home) -- design draft, 2026-12-11

Owner ask (2026-12-11, with 12 reference screenshots from OpenViewer -- reference only, none of their code / art):
"ఫార్మింగ్స్ లో పశువులు తోలేటప్పుడు, గేదెలు తోలేటప్పుడు, ప్రతి విషయంలో కౌంట్ చేసేటప్పుడు, సిగ్నల్ డిటెక్ట్ చేసి
స్పీడ్ వెళ్తున్నారు మీరు తగ్గించుకోండి అని చెప్పడం ... ఈ AI ప్లస్ కెమెరాని వాడుకుంటూ చాలా ఫీచర్స్ చేయొచ్చు."
Screenshots show: depth / distance to the vehicle ahead, traffic sign reading, fish counting, tomato ripeness,
night intrusion, pig farrowing (birth), receipt scan, baby cry, driver drowsiness, rope-skip counter, fall
("stroke") detection, conveyor counting by colour.
Start: after the camera-work PRs are merged (owner: "పైన వర్క్ ఫినిష్ అయిన తర్వాత"). No Play bundle from this work:
the main chat builds ONE bundle after everything.

Owner rules that bind this design: ASKODOX does the work, the person says only yes / no / stop
(`askodox-auto-fill-yes-no`); every feature tells, shows and does (voice + picture + action); ready for every
business, not the one named (`every-business-ready.md`); on the phone where possible, backs off when hot / low
battery; app size must not grow (`docs/designs/app-size`); flows not locked to the literal ask (`flow-not-locked.md`).

## 1. What already exists (reuse, do not rebuild)

- `lib/features/camera_eyes/`: camera phone (`eyes_camera_phone.dart`), YUV frame source 4 fps (`eyes_source.dart`,
  `startImageStream`), moving-blob finder + line tracker + in/out crossings (`eyes_logic.dart`
  `AskodoxEyesBlobs/Tracker/Line`), night guard (`AskodoxEyesNightGuard`), front + back together (`eyes_dual.dart`,
  Android 11+ where supported, else turns), heat / battery rules (`askodoxEyesHeat`, `askodoxEyesLowBattery`),
  screen-off keep service (`AskodoxEyesKeepService`, camera FGS), alarms to the business's owner phones
  (`backend/app/services/camera_eyes.py` `alert` / `_send_alarm`, data push type `alarm`).
- ML Kit (Play services, unbundled): face detection (eye-open probabilities), text recognition.
- `speakReply` on `com.askodox.app/device` with `allowPhoneVoice: true` = offline phone voice.
- Camera work (`/pos/:id/camera-work`): photo of a shelf / bill / menu -> catalog / bill (not repeated here).

Limit of today's eyes: blobs count MOVING THINGS (trips), they do not know a cow from a man. That is the gap.

## 2. The one new engine: an on-phone object finder + sound finder

- **Vision**: EfficientDet-Lite0 int8 (COCO, 90 labels incl. person, car, motorcycle, bus, truck, bicycle,
  traffic light, stop sign, cow, sheep, horse, bird, dog, cat, elephant, banana, apple, orange, carrot,
  broccoli, bottle). File `efficientdet_lite0.tflite` 4.6 MB, MediaPipe model zoo, Apache 2.0. Input 320x320x3
  uint8; output 19206 anchors x 90 sigmoid scores + 4 raw box values (no post-processing op).
  Anchors: levels 3..7 (stride 8..128), ceil(320/stride)^2 cells, 9 per cell in order scale (2^0, 2^1/3, 2^2/3)
  outer x ratio (1, 2, 0.5) inner; base = 4 x stride x scale; w = base*sqrt(r)/320, h = base/sqrt(r)/320.
  Decode: cy = ty*ha + ya, cx = tx*wa + xa, h = e^th * ha, w = e^tw * wa. VERIFIED in Python on a test picture
  (person pasted at x .625-.781 y .469-.781 -> found .65-.77 / .43-.81, score .86). Golden rows go into the Dart test.
- **Sound**: YAMNet float32 (`yamnet.tflite` 4.1 MB, Apache 2.0): 15600 samples 16 kHz mono -> 521 AudioSet
  scores. Used classes: 20 Baby cry, 19 Crying/sobbing, 11 Screaming, 393 Smoke alarm, 394 Fire alarm, 435 Glass,
  382 Alarm, 69 Dog (bark at night).
- **Runtime**: `com.google.android.gms:play-services-tflite-java` (the TFLite runtime comes from Play services,
  like the ML Kit models already in use) -> **the app does not grow** beyond a small Kotlin file. Phones without
  Play services: the feature says "ఈ ఫోన్ లో AI కళ్ళు పని చేయవు" and offers the motion-only mode that exists today.
- **Models are downloaded on first use** from `/api/app-files/` (fixed list gains the two files + their sha256
  in the app). Wi-Fi: download at once; mobile data: one yes / no ("4.6 MB దింపనా?"). Checked by sha256, written
  `.part` then renamed; a bad file is deleted.
- **Native part** (`AskodoxVision.kt`, channel `com.askodox.app/vision`):
  - `load(kind, path)` -> ok / reason; `detect(rgb Uint8List 320*320*3, minScore)` -> only anchors whose best
    score >= minScore (default 0.30), as rows `[anchor, label, score, ty, tx, th, tw]` (the 1.7 M floats never
    cross the channel). One interpreter per kind, 2 threads, runs on a background thread, a busy call returns
    `busy` (the frame is skipped, never queued).
  - `listenStart()` / `listenStop()` / `hear(labels)` -> AudioRecord 16 kHz mono (MIC source), a ring of 15600
    samples; `hear` runs YAMNet on the newest window and returns the asked labels' scores + loudness. Sound never
    leaves the phone and is never saved.
- **Dart** (`lib/features/camera_ai/`): `ai_detect.dart` (anchors, decode, class NMS IoU 0.5, letterbox
  un-mapping -- pure, tested), `ai_frames.dart` (YUV -> 320x320 RGB letterboxed, in `compute`, reusing the
  conversion in `eyes_source.dart`), `ai_jobs.dart` (all rules below -- pure, tested), `ai_vision.dart` (channel +
  download), `camera_ai_screen.dart` (one page, all jobs).
- **Pace + back-off**: vehicle 5 looks/s, gate 3/s, pen / night / home 1/s; hot (`askodoxEyesHeat` = 1) or battery
  < 25 % not charging -> half pace; very hot (2) -> 1 look / 3 s and one spoken line; a look that takes > 400 ms
  twice in a row -> the phone is slow: pace halves (low-end phones get ~1-2 looks/s, said on screen).

## 3. Jobs (every job: say what it does, show it on the picture, do it; yes / no / stop only)

A job is `{kind, targets (labels or a colour profile), place (line / zone / whole), rule, who hears}`. The chat AI
picks the job from the person's words ("గేదెలు లెక్క పెట్టు", "car mode", "పాప ఏడిస్తే చెప్పు"); the page also
lists them in 5 groups. Each job opens with ONE spoken + written line, the live picture with boxes, and
అవును / కాదు / ఆపు.

### 3.1 Count at a gate / door / line (farm, shop, godown, conveyor)
- Targets: cattle & buffalo (`cow`), goats & sheep (`sheep`), horse, birds/chickens (`bird`), dogs, people,
  vehicles, bottles; anything else -> moving-blob mode (today's tracker) honestly labelled "కదిలేవి".
- Line: ASKODOX places it itself. It watches 20 s, finds the main path of the tracked things, puts the line across
  the middle of that path, shows it and asks "ఈ గీత దాటితే లెక్క పెట్టనా?" -- no = the person drags it (the only
  manual step, optional). Inside / outside side: the side the first things go to in the morning = "బయటకు".
- Counting: tracks per label (centre match within 0.25 of the frame + IoU > 0.2, dropped after 4 missed looks);
  a track crossing the line (with the `askodoxEyesBand` dead zone) counts once per direction. Herd crossing in a
  bunch: boxes that merge are kept apart by NMS per label; when the per-look count jumps by > 3 the screen says
  "గుంపుగా వస్తున్నాయి, లెక్క తక్కువ రావచ్చు".
- Out / back check: "ఉదయం 42 గేదెలు బయటకు, సాయంత్రం 41 తిరిగి వచ్చాయి. ఒకటి తక్కువ. చూస్తారా?" -- yes opens
  the last pictures of the line; the alert goes to the owner phones (camera eyes alarm) at the "back by" time the
  AI learnt (median return of the last 5 days, default 19:00), never earlier.
- Conveyor / packing line: same rule, targets = items; colour split (red / gold / silver like the reference) via
  the colour profile in 3.2 on each counted box -> "ఎరుపు 2, బంగారం 1".
- Result saved as a dated line in the business's camera eyes day (same store as arrivals), shown in day close.

### 3.2 Sort and count produce (tomato, mango, banana, chilli, lemon, eggs, fish in a tub ...)
- On-phone first: a colour profile per crop (hue ranges for ripe / half / raw / spoiled-dark) over a still picture;
  connected regions of each colour, size-filtered by the median region, give "పండినవి ~23, సగం ~8, పచ్చివి ~12".
  Banana / apple / orange also use the detector's boxes. Shown as coloured rings on the picture.
- Then one yes: "AI తో సరిగ్గా లెక్క పెట్టించనా? (1 credit)" -> the picture goes to the existing vision service
  (`vision_inspection.py`), which returns counts per grade + damaged; the AI's numbers replace the estimate.
  A crop with no profile goes straight to this AI count (asked once).
- Fish in a pond / tub (reference koi): on-phone = moving-blob count in the zone (median of 10 looks, "సుమారు");
  exact count = the AI picture count.
- Price follow-up (flow, not locked): the grade counts can open the sell sheet / bill with ripe-only quantity.

### 3.3 Shop / godown / farm at night (intrusion) -- improves today's night guard
- Night guard stays the trigger. When the AI eyes are loaded, an alert needs a `person` (or vehicle) box in 2 of
  the last 3 looks inside the guarded zone; cats, dogs, rats, lights, rain -> no alarm (counted in the morning
  report instead: "రాత్రి 2 సార్లు కుక్క వచ్చింది"). Phones without the AI keep today's motion rule.
- Alarm = today's camera eyes alarm push + the picture, plus (owner choice, asked once) a loud siren + voice on the
  camera phone: "మిమ్మల్ని కెమెరా చూస్తోంది".
- Extra (sound): glass breaking or a smoke / fire alarm sound at night also raises the alarm.

### 3.4 Animal birth watch (cow / buffalo / goat / sheep / pig in a pen)
- Pen zone (ASKODOX takes the whole picture; the person may draw a box). Every look: each animal box's
  standing / lying shape (h / w), position. Restlessness = lie-down / get-up switches + moves per 10 minutes,
  compared with that pen's own first 2 hours (baseline). 3x baseline for 20 minutes, or an animal lying on its
  side (very wide box) for > 15 min after restlessness -> "ఈ జంతువు చాలా అశాంతిగా ఉంది, ఈనే సమయం కావచ్చు. చూస్తారా?"
  push with the picture to the owner phones (once per 30 minutes).
- Optional AI picture check on yes (1 credit). Pig: COCO has no pig, so pigs use the moving-blob restlessness
  alone (said plainly).
- In the app: "ఇది సహాయం మాత్రమే, పశువైద్యుడి సలహా తీసుకోండి" (an aid, not a vet).

### 3.5 Vehicle mode (bike, car, auto, tractor, lorry; phone on the dashboard / handlebar mount)
- Back camera road, front camera driver. Both at once on phones that support it (`eyes_dual`), else the person's
  pick (default: road for bikes, driver for cars at night).
- Speed: GPS (`geolocator`, speed m/s). Limit = the last speed sign read (below) for 2 km / 5 min, else the
  vehicle's default (bike 60, car 80, auto 50, tractor 30, lorry 60, set once by voice; a city default is not
  invented). Over limit + 5 for 4 s -> phone voice "స్పీడ్ తగ్గించండి, 72, లిమిట్ 60" (once per 30 s).
- Speed sign: ML Kit text on the right half of the road picture every 1 s; a number in {20,25,30,...,120} seen in
  2 of 3 reads with a red-ring hint (red pixels around the digits) = the new limit. Stop sign / red traffic light
  (detector box + red share) while moving > 20 km/h -> "ముందు రెడ్ సిగ్నల్".
- Vehicle / person / animal ahead: boxes in the lane band (centre x .3-.7, lower 70 %). Distance estimate from
  box width (car 1.8 m, bus / truck 2.5 m, bike 0.8 m, person 0.5 m, cow 0.8 m) and the camera's view angle (65 deg
  if unknown) -- shown as "~8 m". Alert on time-to-collision, which needs no calibration: TTC = width / (d width /
  dt) over the last 1 s; TTC < 2.0 s and own speed > 15 km/h -> beep + "జాగ్రత్త, ముందు బండి దగ్గరగా". Cow / person
  in the lane at > 30 km/h -> "రోడ్డుపై పశువు".
- Drowsiness (front): ML Kit face (classification on): both eyes open-probability < 0.25 for >= 1.2 s, or head
  down (Euler X < -25) for >= 2 s, at speed > 20 km/h (or always when the person picks "test") -> alarm tone +
  "నిద్ర వస్తోంది, బండి పక్కకి ఆపండి". 3 alerts in 30 min -> "టీ బ్రేక్ తీసుకోండి" once. Night: front screen light
  stays dim (no blinding).
- Hands-off: starts with one yes before the drive; stops itself after 3 minutes parked with a trip line ("42 km, 3
  స్పీడ్ హెచ్చరికలు, 1 నిద్ర హెచ్చరిక"). Nothing is recorded or sent; screen dims. Shown before the first start:
  "ఇది సహాయం మాత్రమే. బండి నడిపేవారే బాధ్యులు. ఫోన్ ని mount లో పెట్టండి, నడుపుతూ తాకవద్దు."
- Later (not now): dashcam recording of the last minutes on a hard brake (memory `askodox-dashcam`).

### 3.6 Home: baby cry, fall, help sounds
- Baby monitor: a spare phone near the baby; YAMNet "Baby cry" (or Crying) score >= 0.4 in 3 of the last 5
  windows (~2.5 s) -> alert to the paired phones, then quiet 3 min. The camera is optional (shows the picture to the
  parent on the alert). Sound is never sent or saved.
- Fall (camera): a tracked `person` box goes from standing (h/w > 1.2) to lying (h/w < 0.8) within 1.5 s, its
  centre drops > 15 % of the frame, then stays lying >= 10 s -> the phone asks aloud "మీరు బాగున్నారా? అవును అనండి"
  for 20 s; no answer / "కాదు" -> alert to the paired phones with the picture.
- Fall (phone carried, no camera): accelerometer free fall (< 0.4 g for >= 150 ms) then impact (> 2.5 g) then
  still for 10 s -> same ask-aloud, then alert. Uses `sensors_plus` (no new plugin).
- Scream / smoke alarm / glass break sound -> alert (person's choice which, asked once).
- Pairing (home has no business): the watching phone shows a 6-digit code + QR (10 min); the other phone enters it
  in Camera AI -> becomes a listener. Server: `camera_ai_listeners (owner_user, listener_user, created_at)`,
  `POST /api/camera-ai/pair/start` (code, hashed, 10 min, 5 tries), `POST /api/camera-ai/pair/join {code}`,
  `GET/DELETE /api/camera-ai/listeners`, `POST /api/camera-ai/alert {kind, text}` (rate: 1 per kind per 3 min;
  kinds fixed list) -> data push `alarm` to the owner's other devices + listeners. Text is the app's fixed line per
  kind + language, never free text from the phone.
- Words in the app, always: "ఇది సహాయం మాత్రమే, ప్రాణ రక్షణ పరికరం కాదు. అత్యవసరమైతే 112 కి ఫోన్ చేయండి."
  ASKODOX does not call or text anyone by itself.

### 3.7 Exercise counter (gym / Live Work; reference rope skipping)
- A `person` box's vertical bounce (centre y) is counted with peak detection (min height 3 % of frame, min gap
  0.25 s): skipping, squats, jumping jacks. Spoken every 10: "20". Saved to Live Work when open from there.

## 4. Where it lives in the app
- Route `/camera-ai` (personal: vehicle, home, exercise, produce) and `/pos/:id/camera-ai` (business: gate, night,
  birth, conveyor, produce). The camera eyes page gains a row "AI కళ్ళు" opening the business route.
- Chat: action `open_camera_ai {job, target?}` -- the AI decides (rule `ai-decides-actions.md`), no word list.
- Registry entries in `docs/approved_features.json`: `camera_ai_engine`, `camera_ai_gate_count`,
  `camera_ai_produce`, `camera_ai_night`, `camera_ai_birth`, `camera_ai_vehicle`, `camera_ai_home`,
  `camera_ai_exercise`, each with its test files.
- Languages: every line in Telugu + English + Hindi in code; other languages through the app's usual translation
  of UI strings (same as camera eyes).

## 5. PRs (in order; each merged when CI is green)
1. Native + downloads: `AskodoxVision.kt` (+ gradle `play-services-tflite-java`), backend app-files gains the two
   models (+ licence note), Dart `ai_vision.dart` + `ai_detect.dart` with golden decode test. NATIVE.
2. `ai_jobs.dart` rules + tests (gate, produce colour, night filter, birth restlessness, vehicle TTC / speed /
   sign / drowsy, fall, cry, bounce). Dart only.
3. `camera_ai_screen.dart` + routes + chat action + camera eyes row. Dart only.
4. Backend: pairing + alert endpoints + AI picture count (produce / birth / fish) on the vision service. Backend.
5. Memory / CLAUDE.md checkpoint.

## 6. Honest limits (said in the app where it matters)
- Nothing here is phone-tested yet. COCO "cow" is trained on cattle; buffalo usually match, not always.
- A herd crossing in a tight bunch undercounts; the screen says so.
- Distance is an estimate; the TTC warning is the reliable part.
- Fall / baby / birth alerts are aids, not medical or safety devices.
- Low-end phones: 1-2 looks a second; the vehicle mode warns that it is slow there.

## 7. Fixes after the Goldfish review (2 fresh reviewers, 2026-12-11) -- these OVERRIDE the sections above

Running and power
- v1 runs ONLY with the page in front and the screen on (dimmed, on charger for long watches). No new foreground
  service types (no microphone / location / health FGS, no new Play declarations). Said on screen: "ఈ పేజీ తెరిచే
  ఉంచండి, స్క్రీన్ తక్కువ వెలుగులో ఉంటుంది". The business jobs that already run on the camera phone keep its keep
  service. Phone-carried fall detection: only while the page is open (said so).
- Frames: `AskodoxEyesPhoneCamera` gets a `minGap` parameter (default 250 ms as today); camera AI uses 120 ms for
  vehicle / exercise, 330 ms for gate, 1 s for pen / night / home. Real rate is shown ("సెకనుకి 3 చూపులు").
- Vehicle mode never takes turns: phone can't run both together -> road camera only, drowsiness off, said once.
  TTC alert threshold 2.5 s ("దగ్గరగా ఉంది" warning, not a brake system).
- Drowsiness runs only when a face is found with readable eyes (null probabilities never mean "closed"); dark /
  helmet -> "నిద్ర చూడటం ఆఫ్ (ముఖం కనిపించట్లేదు)" once.

Voice
- The phone's own voice is not used for normal lines (owner 2026-12-09). At job start (online) the fixed alert
  lines of that job are fetched once in the ASKODOX voice (`ReplySpeechService.sarvamAudio`) and kept on the phone;
  an alert plays the kept clip (`playReplyAudio`) after a short alarm tone. Lines carry no numbers (numbers are on
  screen). If no clip could be kept (no net at first start), the alarm tone + `speakReply` with
  `allowPhoneVoice: true` (same exception as the creator camera's frame line: safety beats voice quality).
  Bike: "Bluetooth / helmet earphone కలపండి" once.

Vehicle wording / limits
- A default limit is "మీరు పెట్టిన హద్దు" (asked as yes / no per vehicle type: "బైక్: 60 సరేనా?"), only a sign that
  was read is called "బోర్డు మీద లిమిట్". COCO has no auto / tractor / bullock cart / goat: they count as the
  nearest class or blobs; said in section 6. View angle from Camera2 when the native side gives it, else 65 deg.

Night alarm
- Motion still raises the alarm exactly as today. The AI only HOLDS BACK an alarm when, in good light, it sees an
  animal (cat / dog / bird) and no person in 3 of 3 looks. It never needs a person box to alarm.

Server
- Business jobs: `/camera-eyes/alert` gains `kind` (motion | herd_missing | birth | sound) with its own text and
  cap per kind; "quiet tonight" silences only `motion`. Gate counts / herd lines go through the sealed relay as a
  new box `t:'herd'` read into `AskodoxEyesBook`.
- Home pairing (`backend/app/services/camera_ai.py`, routes `backend/app/api/routes/camera_ai.py`,
  `_authenticated_app_user`, mounted in `app_factory.py`, tests `backend/tests/test_camera_ai.py`): QR first (code
  fallback), code hashed, 10 min, 5 tries per code AND 10 joins per user per hour; the watching phone sees each new
  listener and says yes / no (pending until yes); either side removes a pairing; `/alert` kinds fixed
  (baby_cry, fall, scream, smoke_alarm, glass), 1 per kind per 3 min, 40 a day; text = fixed line per kind and
  language; NO picture in v1 (pictures later, sealed like the relay). Push route `/me/camera-ai`.
- AI produce / fish count reuses `photo_count.py` (`/api/me/photo-count/read`, `credits.reserve(user, "image")`),
  extended with grade groups; the AI number is shown next to the on-phone estimate, never silently replacing it.

App plumbing
- Routes: `/me/camera-ai` (shop_follow_routes.dart), `/pos/:id/camera-ai` + `/my-shop/camera-ai` (pos_routes.dart);
  page names, screen help, early access entries as the tests require. Chat: CATALOG rows `camera_ai`,
  `shop_camera_ai` (no arguments; the page asks "ఏ పని?" as yes / no cards ordered by what the person said).
- Every Dart call to the vision channel catches `MissingPluginException` -> "AI కళ్ళు కొత్త యాప్ వెర్షన్ లో" and
  the motion-only modes keep working (Shorebird patches on the old release).
- No new Material icons (Shorebird icon-font rule).
- Registry entries are added in the PR that adds their code and tests.

PR order (replaces section 5)
1. Native + models + engine core: `AskodoxVision.kt` (play-services-tflite-java, TfLite.initialize then
   InterpreterApi FROM_SYSTEM_ONLY; detect returns only rows above the score; hear on AudioRecord MIC; mic busy ->
   "busy"), app-files serve `.tflite` (octet-stream) + licence txt, `ai_vision.dart` (download + sha256),
   `ai_detect.dart` (decode, golden test). NATIVE -> goes in the ONE combined bundle.
2. Rules: `ai_jobs.dart` + tests. Dart only.
3. Backend: camera_ai pairing / alerts, alert kinds, photo_count grades. Backend.
4. Page + routes + chat rows + registry. Dart only.
5. Checkpoint notes.

Findings not taken now (one line each)
- Fleet owners getting driver alerts: later, needs the driver's yes flow; vehicle mode is personal in v1.
- Business kit flows (dairy, fruit shop, poultry) in business_kit.py: after phone testing shows the jobs work.
- Hindi lines: te / en / hi written in code for alert lines only; page text te / en like camera eyes.
