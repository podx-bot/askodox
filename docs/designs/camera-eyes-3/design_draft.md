# Camera eyes, phase 3: what phases 1 and 2 left (owner 2026-12-13)

Owner, market channel (2026-12-13): "కెమెరా సంబంధించి ఇంకా 2-3 ఫేసులు ఉన్నాయి అన్నారే, చూడండి." then "ఫోన్ టెస్ట్
తర్వాత చేద్దాం. ముందు వర్క్స్ ఏమున్నాయో ఫినిష్ చేయండి". So: build every item the phase 2 report (CLAUDE.md, `main`
#877..#882 line) and the phase 1 / camera AI lines called "not done", phone testing later.

Standing rules applied (CLAUDE.md, `.claude/rules/`, owner memory): the phone's own camera alone must work, CCTV / DVR /
IP cameras / old phones are extras; any number of cameras; whatever a camera reads fills the app's entries and reports,
the person says only అవును / కాదు / ఆపు; ready for EVERY business, not only the chicken shop; tell + show + do; money
never becomes a record without the owner's yes; no picture kept by ASKODOX; app size must not grow (no new big
library); Dart-only = Shorebird patch, native = one new release (.aab) asked about only at the very end.

Version 2 (after 2 fresh reviews, `review_a.md` + `review_b.md`, 47 findings): section V2 at the end is BINDING
where it differs from the sections above.

Phases 1 / 2 designs stay binding: `docs/designs/camera-eyes/`, `docs/designs/camera-eyes-2/`,
`docs/designs/camera-phone-keep/`, `docs/designs/camera-ai-modes/`. This adds to them.

## 0. The "not done" list, and what this phase does with each

| # | Left by | Item | This phase |
|---|---|---|---|
| A | phase 2 | camera priority when there are many cameras + a "too many cameras" line | build (Dart) |
| B | phase 2 | sales line inside day close | build (Dart) |
| C | phase 2 | cash drawer: picture count of the notes | NOT built: the owner removed camera cash counting on 2026-12-07 ("hand counting is faster", CLAUDE.md interview line). Built instead: the drawer-opened count vs cash bills as a day-close line (B) |
| D | phase 2 | purchases for non-meat shops | build (Dart, tiny server-free) |
| E | phase 2 | ONVIF events + PTZ | build (Dart) |
| F | phase 1 / camera AI | camera eyes and camera AI stop when their page is closed | build (Dart; uses the keep service already on main, so it reaches phones with the next release) |
| G | phase 1 | on-phone people / bird detector | people: build with the on-phone AI engine already on main (`AskodoxVision`, EfficientDet-Lite0 COCO); birds in crates: NOT built (a general COCO model cannot count packed birds; needs an own-trained model, same "not done" as camera AI) |
| H | phase 1 / 2b | RTSP-only cameras (XMEye and other DVR brands without picture URLs) | build (Kotlin, own small RTSP reader + Android's MediaCodec, NO new library) |

## A. Camera priority + too-many-cameras line (`eyes_runner.dart`, new pure `eyes_budget.dart`)
Today `_live` = the first `phone.liveCams` (1 / 2 / 4 by RAM) DVR / ONVIF cameras; every other DVR camera is NEVER
looked at, and nothing says so. New:
- ALL enabled day DVR / ONVIF / RTSP cameras join a pool. Each camera gets a weight from its best place / spot:
  `counter_scale` 8, `unload` line 6, `table` 4, `queue` / `chair` / `bay` 3, `door` / `counter` / `floor` / `kitchen` 2,
  `staff` / `drawer` / anything else 1. A camera that is [busy] (unloading, weighing, a scale spot moved in 20 s) or
  had movement in the last 10 s (`sources.motionAt`, includes ONVIF events, E) gets x4 while that lasts.
- Stride scheduling (pure `AskodoxEyesBudget.pick(n, now)`): every camera has a `pass`; each tick picks the
  `slots` cameras with the lowest pass and adds `1 / weight` to each. `slots` = `phone.liveCams` (1 / 2 / 4), looked at
  ONE AFTER ANOTHER inside the tick (memory holds one decoded picture at a time, as today). A camera never waits more
  than `starve` = 30 s (forced in). Phone cameras (0, 20) and old phones keep their own paths (unchanged).
- Each look stamps `seen[cam]`. `gapOf(cam)` = the average time between this camera's last 5 looks.
- TOO MANY line on the camera phone's run card (`askodoxEyesLoadLines` grows `slow: [(label, gapS)]`): when any
  camera with a line or spots averages more than 2 s between looks for 2 minutes:
  te "ఈ ఫోన్ కి cameras ఎక్కువయ్యాయి: N cameras ప్రతి X సెకన్లకు ఒకసారే చూస్తోంది (కాటా, టేబుల్ cameras ముందు). ఇంకో పాత
  ఫోన్ ని camera ఫోన్ గా పెట్టండి, లేదా తక్కువ అవసరమైన cameras ఆపండి." en likewise. With the slow camera names (max 4).
  Setup's camera list shows the same line BEFORE start when `pool > slots * 3` (estimate gap = pool / slots x 0.6 s).
  Tap on the line opens the camera list (show), where each camera already has its on / off switch (do).
- Night: unchanged (every night camera every 5 s), plus E's events.
- Tests: weights, busy boost, starve cap, 40 cameras on a 2 GB phone, slow line threshold and words.

## B. Camera lines inside day close (`day_steps_screen.dart`, new `eyes_sync.dart`)
Only on a phone paired as the owner / manager side (eyes key in prefs) and a shop whose plan has camera eyes. The
day-close steps open with up to 2 camera lines above step ①, each one line + one button, never blocking the close:
- SALES (F1): the box sync (the owner page's `_sync`, moved to `askodoxEyesSync(repo, businessId)` and used by both)
  runs first (6 s timeout, offline = skip). If today's F1 card (`askodoxEyesSalesCardFor`, learning week included) is
  unanswered: te "కెమెరా: ఈ రోజు కాటా 241 kg, bills 225 kg · 14 కాటాలు bill లో లేవు" + button "చూపించు" -> the camera
  eyes page with the card open (`/pos/:id/camera-eyes?card=sales`); the camera page answers it as today (cash / UPI
  bill / not a sale). Learning week: the same line with "సరైనదేనా?" chips అవును / కాదు answered right there
  (same `_salesAnswer` codes 'ok' / 'no'). After a bill is made there, coming back refreshes the cash expected.
- DRAWER (opt-in place `drawer` only): from today's camera report box or the live `counts` box:
  "కెమెరా: drawer సుమారు 46 సార్లు తెరిచారు · cash bills 38" -- shop numbers, no person, no blame words. Shown only
  when both numbers exist; cash bills = the day summary's cash bill count (`reportDay` `sales.by_method.cash.count`
  when present, else the line shows only the drawer number).
- Neither line ever fills the counted cash: the person types it as today (owner decision C).

## D. Purchases for non-meat shops (`camera_eyes_screen.dart`, `purchase_steps_screen.dart`)
Phase 1's arrival card turns into a yield lot only for meat. For every other shop kind (kirana, vegetables, bakery,
wholesale, pharmacy, hardware ... any `unload` line), the arrival card says: te "సరుకు సుమారు N trips వచ్చింది
(9:40 - 10:05). Purchase bill రాయనా?" with అవును / కాదు / ఆపు:
- అవును -> `/pos/:id/purchase/new?note=<words>`; the purchase steps show the note as their first line ("కెమెరా: సరుకు
  సుమారు 6 trips, 9:40 - 10:05") and start on the bill photo step (the supplier bill fills the rows, as today). The
  arrival is marked `purchase_opened`; when a purchase is saved that day, the arrival is marked `done`. Never written
  blind (no supplier bill = no purchase).
- కాదు -> marked `no` (not stock). ఆపు -> arrival cards off for this shop (existing `arrivalsOff`).
- With a scale read during the arrival, the note adds "సుమారు 42.5 kg".
- Meat shops keep the yield-lot card; a meat shop also gets the purchase line UNDER the yield card ("supplier bill
  ఉంటే రాయండి"), because meat purchases are records too.

## E. ONVIF events + PTZ (`eyes_onvif.dart`, `eyes_runner.dart`, setup in `eyes_camera_phone.dart`)
EVENTS: after `channels()`, `GetCapabilities` Category All -> Events XAddr (and PTZ XAddr). `AskodoxOnvifEvents`
(one per ONVIF source, while running): `CreatePullPointSubscription` (InitialTerminationTime PT10M) -> loop
`PullMessages` (Timeout PT5S, MessageLimit 20), `Renew` every 5 min, re-create on any fault (back-off 30 s .. 5 min),
stop at the first NotAuthorized (Hikvision lockout rule, same as phase 2). A message is MOTION when its topic ends
with `CellMotionDetector/Motion` (`IsMotion` true) or `VideoSource/MotionAlarm` (`State` true) or
`RuleEngine/FieldDetector/ObjectsInside` / `LineDetector/Crossed`. Its `VideoSourceConfigurationToken` /
`VideoSourceToken` / `Source` item maps to the channel by the profiles' `source` token. Effect: `sources.motionAt[cam]
= now` -> (A) boost; at night the runner looks at that camera on the next tick (not after its 5 s turn), so a camera
that is not decoded at all still raises the night guard's look. A device with no Events service = no change.
PTZ: when the PTZ XAddr exists and `GetNodes` answers, setup shows one card per moving camera: "ఈ camera తిరుగుతుంది.
ఇప్పుడు చూపిస్తున్న చోటే ASKODOX చోటుగా పెట్టనా?" అవును -> `SetPreset` (PresetName "ASKODOX") -> token saved on the
camera (`AskodoxEyesCam.ptz = {profile, preset}`, prefs). Run: a PTZ camera whose whole picture changed (>= 60% of
cells differ from the background for 10 s, no spot busy) is "moved": `GotoPreset` ASKODOX, wait 6 s, reset its
background / tracker / spot references' learning (refs are kept), one run-card note "Camera 3 తిప్పారు, తిరిగి
పెట్టాను". Also `GotoPreset` once when the run starts. Max 6 returns an hour per camera (then a note: "camera ని
ఎవరో తిప్పుతున్నారు, auto-return ఆపాను" and it stops trying until restart). No patrols, no manual joystick.

## F. Keep watching when the page is left (`eyes_camera_phone.dart`, camera AI screen, new `eyes_session.dart`)
Today the camera phone's runner and the camera AI runner live inside their page widgets: leaving the page stops them.
- New app-level holder `AskodoxEyesSession` (one per app process): owns the camera eyes runner + sources + recorder +
  keep service renewals (moved out of the page state, same objects). The page becomes a VIEW that attaches to the
  running session (run card, notes, preview) and detaches on leave. Stop only by the person's Stop button, sign-out,
  or the keep service ending (Android / 30 quiet min). Same holder for camera AI's one job (`AskodoxAiSession`).
- Only one camera user at a time: starting camera AI while camera eyes runs on this phone asks "కెమెరా కళ్ళు
  నడుస్తున్నాయి. ఆపి ఇది మొదలుపెట్టనా?" అవును / కాదు.
- The keep service notification already opens the app; tapping it now opens the running page.
- A small "కెమెరా చూస్తోంది ●" chip in the eye bar area (existing banner slot) while a session runs and its page is not
  shown; tap = open the page; long words none.
- Needs the keep service (main only, not in release 2012): on 2012 / 2011 phones the session still survives page
  changes while the screen is on (Dart), and screen-off behaves as those releases do today.

## G. People counts with the on-phone AI (`eyes_vision.dart`, runner)
Camera AI's native `detect` (EfficientDet-Lite0, COCO, on main) is used by camera eyes for spots of kind `queue`,
`floor`, `chair`, `table`, `door` (count only): once every 10 s per such camera while it moved, one detect on the
sub picture, persons with score >= 0.5 whose box centre is inside the spot -> `peak` = max(people). Replaces the blob
guess for peaks when available; the blob guess stays the fallback (old releases / model not downloaded / hot phone).
Never names, faces or who; counts only. Children / patients rule (`no_guess`) still: counting allowed, no AI setup
guess. Hot / low battery: skipped (camera AI's `deviceHealth` rule).

## H. RTSP cameras (`AskodoxEyesRtsp.kt`, `eyes_rtsp.dart`) -- built on branch claude/camera-eyes3-rtsp
Many cheap DVRs (XMEye / "NetSurveillance", Godrej, Zebronics, unbranded NVRs) and Wi-Fi cameras (TP-Link Tapo /
VIGI, Imou, EZVIZ in LAN mode) give no picture URL, only RTSP on port 554. No new library (app size rule): a small
Kotlin RTSP-over-TCP client (OPTIONS / DESCRIBE / SETUP interleaved / PLAY / TEARDOWN, Basic + Digest auth, RTP
H.264 single NAL + FU-A + STAP-A, H.265 single + FU (49) + AP (48), SPS / PPS / VPS from the SDP or the stream) into
Android `MediaCodec` (hardware, ByteBuffer output, no surface) -> the latest frame's Y plane downscaled to the grid
the runner asks for. One `AskodoxEyesRtspReader` per camera, at most `liveCams` open at once (least-recently-used
closed), idle 60 s -> closed. Channel `com.askodox.app/rtsp`: `open {id, url, user, pass}`, `grey {id, w, h}` ->
bytes or null, `jpeg {id, w}` (for the setup preview, via YuvImage), `close {id}`.
Dart: brand URL templates (`askodoxEyesRtspUrl(brand, host, ch, sub)`): xmeye
`rtsp://H:554/user=U&password=P&channel=C&stream=1.sdp?real_stream` (main stream 0), hikvision
`/Streaming/Channels/C02`, dahua / cpplus `/cam/realmonitor?channel=C&subtype=1`, uniview `/unicast/cC/s1/live`,
tapo / vigi `/stream2`, imou / ezviz `/cam/realmonitor?channel=1&subtype=1` / `/h264/ch1/sub/av_stream`, generic =
the installer types the URL. Setup: the existing /24 scan also checks ports 554 and 34567 (XMEye); a host with 554 and
no picture URL is offered as "RTSP camera" with brand chips (auto-picked by 34567 -> XMEye) + user / password (the one
typed input, as the DVR password). Cameras 1800 + 64 x source + channel (`askodoxEyesIsRtsp`), max 8 sources.
Old releases (no native part) say "ఈ camera కి కొత్త ASKODOX version కావాలి" and skip. Native -> next release.

## Release
A, B, D, E, G (Dart) -> Shorebird patches on the patch branches that hold camera eyes phase 2 (2012 `claude/patch-
2012-p2`; 2011 `claude/patch-2011-p3` only if phase 2 is on it; 1990 has no camera eyes). F and H need the next
release (main already needs one for #889 / #890 / #906): asked once, at the very end.

## Tests
Dart: budget (weights, boost, starve, slots, slow line), day-close lines (sales, learning chips, drawer, offline),
purchase note route + arrival marks, ONVIF event XML fixtures (Hikvision, Dahua, Uniview, generic) + token mapping +
PullPoint fault loop, PTZ moved rule + return cap, session survives page detach (fake runner), vision peaks inside
spot, RTSP URL templates. Kotlin: RTP depacketize (FU-A / STAP-A / FU 49) unit-free but exercised by the Dart contract
test through a fake channel. Registry entries `camera_eyes_phase3_*`.

## Not in phase 3 (said plainly)
Note picture counting in day close (owner removed it 12-07), bird counts in crates (needs own-trained model), PTZ
patrols / joystick, face or person identity (never), RTSP audio, cloud-only cameras (no LAN access).

## V2. Changes after the reviews (binding)
A. (a1, b5, b6, b21) Phone camera 0 / 20 and old phones keep today's path (every tick, in parallel). The POOL is only
DVR / ONVIF / RTSP day cameras, still ONE pool look per 600 ms tick (no serial looks inside a tick). Stride picks it.
Weights as A plus `cut` 6. Movement boost from the runner's own `_CamState.lastMove` (stamped in `_dayLook` when blobs
are seen) and from a new optional io `DateTime? Function(int cam)? motionAt` (E's events). Gap = MEASURED time between
a camera's looks. A camera whose gap since its last look is > 3 s gets `tracker.reset()` + its background kept (a
jump is not a crossing; same as `_fresh`). Starve cap 30 s. (a3) The too-many line counts only cameras with a line,
a scale spot or table spots, needs 2 minutes over 3 s, and ends with ONE proposal: the 1-3 lowest-weight cameras
"Camera 5, 7 (staff, floor) ని ఆపనా? మిగతావి వేగంగా చూస్తాయి" అవును (those cameras off) / కాదు (quiet today) /
ఆపు (never again on this phone). Setup line only counts day-pool cameras (night-only excluded).
B. (a6, b1) Works on ANY phone holding the eyes key, the one-phone camera phone included: shared
`askodoxEyesSync(repo, businessId)` (single-flight, one in-memory book per business in `AskodoxEyesBookStore`, a6/a10)
-> `AskodoxEyesSyncResult {book, plan, otherKey, alerts, quiet}`; the camera eyes page and day close both use it.
`/pos/:id/camera-eyes?card=sales` (route passes query, `/my-shop/...` forwards it) opens the owner fills view even on
the camera phone. (a7, b8) one shared answer helper with the page's exact codes: learn = 'ok' / 'notok' chips in day
close; offer = "చూపించు" -> the page; report mode / day already closed = no line. (a9, b9) only the card whose day =
`askodoxEyesBusinessDay` of now; lines hidden once the day is closed. (a8, b7) server: `pos_store` day summary gains
`cash_bills` (invoices with a cash payment), test; until then (old server) the drawer line shows the drawer number
only. (a24d) drawer words add "(చిల్లర, ఖర్చులు కూడా కలిపి)". Lines are te / hi / en (a23) and have a "చెప్పు"
text button that speaks them with the app voice. No new icon (patch rule).
D. (a4, b12) The runner opens / extends an arrival on unload-line `in` trips too (>= 2 trips, `askodoxEyesArrivalGap`),
kg 0 allowed; the book keeps `last` and accepts kg 0. (a5) A weighing during unloading is stock only when >= 5 kg AND
(meat shop, or >= 3 unload crossings in the last 2 minutes); otherwise it stays a sale. (b13) Meat = plan `kind ==
'meat_fish'`. Route `/pos/:id/purchase/new?eyes=<arrival id>`; the purchase screen builds the note from the book,
opens the photo action once, and on save marks the arrival `done` through `AskodoxEyesBookStore`. `purchase_opened`
re-offered once the next day. (a24b) ఆపు = new `purchaseOff` (meat yield cards untouched).
E. (a11) Events and PTZ use their OWN client state: a refusal there turns only that feature off for the run; before
any "wrong password" verdict the clock is read again and the call retried ONCE; never a loop on refusals. (a12, b15)
Saved ONVIF sources gain `events`, `ptz` addresses and per channel `{sub, main, profile, source, vsc}`; an old save is
read again ONCE at run start with the saved password (one refusal -> events / PTZ off, snapshots keep working).
(a13, b16) Envelopes add tev / wsnt / tptz namespaces and WS-Addressing (`wsa:Action`, `wsa:To` = subscription
address, `wsa:MessageID`); `Unsubscribe` on stop / re-create; HTTP timeout = pull timeout + 5 s. (a14, b22) PTZ:
`GetPresets` first and reuse a preset named ASKODOX; "moved" = >= 60% of cells differ AFTER brightness normalising, in
daytime only, for 10 s of looks; after the 2nd return in one hour the run card asks "Camera 3 ని ఎవరో తిప్పుతున్నారు.
తిరిగి పెట్టడం ఆపనా?" అవును / కాదు / ఆపు.
F. (a15-17, b2-4, b23) Scope cut, said plainly: camera AI keeps its binding rule (page in front only) -- running it
in the background (camera + microphone, people at home / babies / patients) is a privacy and Play-policy change that
needs the owner's yes and a manifest change: asked as the ONE owner question at the end, not built now. Camera eyes:
`AskodoxEyesSession` (app-level) owns runner, sources, lenses, reader, night check, recorder, keep service, the 5 s
watch timer, its own repository instance and save-merge; the page only listens (ValueNotifier). Leaving the page keeps
it running; the whole-window keep-on / dim is applied only while the eyes page is shown, and while it is not shown the
keep service (own-camera runs) or a plain keep-on without dim (DVR-only runs, no new service type) holds it. Other
camera openers (live face check-in, bill photo, QR scan, camera work, creator camera, cash / note screens) call
`askodoxCameraClaim(context)`: when the session holds this phone's own camera it asks "కెమెరా కళ్ళు ఈ ఫోన్ కెమెరా వాడుతున్నాయి.
కాసేపు ఆపి ఇది తీయనా?" అవును (session pauses phone lenses, DVR / old phones keep going, resumes on return) / కాదు.
Notification tap: Dart rule -- on resume with a running session and no eyes page shown for 10 s, a "కెమెరా కళ్ళు
నడుస్తున్నాయి" text chip on Home opens it (no Kotlin change). Stop = Stop button, sign-out, or the keep service ending.
G. (a18, b17, b18) Io hook `people(cam, box)` -> int?; detect on the spot crop (+20%), via `AskodoxAiVision.detect`;
setup asks once "మనుషుల లెక్కకు AI file దించనా?" అవును / కాదు; budget 1 detect / 5 s total on 2 GB, 1 / 2 s otherwise,
skipped when warm / low battery; `peak = max(blob, ai)`; nudge rule unchanged; server piece `people` -> ready. Goes
with the next release only (native vision is not in 2012).
H. (a19-22, b14, b19) Camera numbers: `askodoxOnvifSplit` bounded < 1800; `askodoxEyesIsRtsp` (1800 + 64 x source +
channel, 8 sources) in `fromJson`, `label` ("RTSP 2 · ch 3"), the pool, setup lists and `sources.look` (RTSP gives
grey directly). Decoders: at most 1 kept open on 2 GB phones, 2 otherwise (the highest-weight RTSP cameras); every
other RTSP camera is opened, waits for one key frame (max 8 s), gives one frame, closed. Output read with
`getOutputImage()` planes (row / pixel stride). H.264 preferred; an H.265-only camera on a phone without an HEVC decoder
says "DVR లో sub stream ని H.264 పెట్టండి" (show the setting name). First 401 = stop that source and tell the owner;
the password is percent-encoded in XMEye URLs; URLs never logged; typed URLs must be private addresses. RTSP cameras
cannot hold scale spots in phase 3 (grey only): setup says so. ONVIF channels with no snapshot use `GetStreamUri` ->
the RTSP reader. Tapo / VIGI need a "camera account" made in their app, Imou / EZVIZ the safety code: setup tells +
shows. Native -> next release.
Languages (a23): every new line is te / hi / en (other languages fall back to en, as the camera pages do today).
