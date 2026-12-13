# Camera eyes phase 3: fresh review B (Goldfish)
Each finding: severity, section, problem, evidence (file:line), fix.
1. **HIGH, B / D: one-phone shops never see the day-close line or the purchase card.** Both are built only on the
   "owner side" (paired QR, `_book` from boxes). The camera page picks `_side = 'camera'` first when the phone is
   registered (`camera_eyes_screen.dart:91-97`), so a shop whose ONLY phone is the camera phone (the base case in
   the standing rule "the phone's own camera alone must work") never reads its own boxes. Fix: say what a one-phone
   shop gets. Simplest: the camera phone also keeps an owner book (it holds the same key `_key`) and B / D read it,
   or the runner feeds `AskodoxEyesBook.add` locally for its own boxes. Add a test "one phone, no owner pairing".
2. **HIGH, F: camera conflicts are wider than camera AI.** A background session holds the back camera (`_dualPhone`
   / `_phoneCam`, `eyes_camera_phone.dart:1262-1308`). Every other camera user in the app then fails: staff check-in
   live face (`live_face_screen.dart`, attendance rule), bill photo (`AskodoxPosBillPhotoScreen`, which D itself
   opens!), QR scan (`AskodoxLiveScanScreen`), camera_work, creator camera, camera_study. Fix: a single
   `askodoxCameraClaim()` gate that every camera opener calls. While eyes run on this phone it asks "కెమెరా కళ్ళు
   నడుస్తున్నాయి. 1 నిమిషం ఆపి ఇది తీయనా?" yes, pauses the session's phone lenses (DVR / ONVIF / helpers keep
   running), then resumes on pop. List the openers (grep `CameraController(` / `availableCameras`).
3. **HIGH, F: the session holder lists too few parts.** The run needs more than "runner + sources + recorder +
   keep": `_dualPhone` / `_phoneCam` / `_frontCam`, `_reader` (ML Kit, `eyes_camera_phone.dart:1311`),
   `_nightCheck`, the 5 s `_refresh` timer that runs `_watchHelpers` / `_watchOwnPhone` (offline lines + keep
   renewals, `:1380-1414`), `_savePhone`, `_repo` (a Riverpod `ref` read inside the page), `widget.plan` (night
   window, places), `_stillPlan`, battery checks, and `didChangeAppLifecycleState` (`:251-258`). Also `_screenRun`
   sets `keepScreenOn` + `screenDim` on the whole Activity window (`:242-248`): off the page the WHOLE app stays
   dimmed and awake. Fix: list every field that moves into `AskodoxEyesSession`, give it its own repo
   (`ProviderContainer` read or a passed `AskodoxPosRepository`), its own lifecycle observer, and clear dim / keep-
   on when no eyes page is shown (keep-on only while the keep service is off).
4. **HIGH, F: camera AI listens with the mic.** `AskodoxAiVision.listenStart` (`ai_vision.dart`) is used by camera
   AI (sound jobs). The keep service is `foregroundServiceType="camera"` only (`AndroidManifest.xml:164`) and its
   notification says "camera eyes" (`AskodoxEyesKeepService.kt:203-207`). Android 14 stops mic use from the
   background without the `microphone` type. Fix: state that `AskodoxAiSession` needs a manifest / Kotlin change
   (type `camera|microphone`, its own notification words) = release; or sound jobs stop when the page is left.
5. **HIGH, A: DVR / ONVIF cameras never get `motionAt`.** `sources.motionAt` is stamped only inside `look()`
   (`eyes_source.dart:401-427`), which returns null for DVR / ONVIF cameras; only phone and old-phone cameras get
   it. The runner also has no io hook to read it (`AskodoxEyesRunnerIo`, `eyes_runner.dart:16-62`). Fix: the runner
   stamps its own `_CamState.lastMove` from `blobs.isNotEmpty` in `_dayLook` (`:332`), plus a new optional io
   `DateTime? Function(int cam)? motionAt` for E's events. Name both in the draft.
6. **HIGH, A: "slots looked at one after another inside the tick" changes today's timing.** Today each 600 ms tick
   looks at ALL own-phone + helper cameras in parallel, then ONE DVR camera (`eyes_runner.dart:250-253`), and the
   tick is single-flight (`_busy`, `:235`). Four serial DVR snapshot GETs (each up to the DVR timeout) inside one
   tick slow the phone's own camera (the scale reader) to one look every several seconds. Fix: keep one pool camera
   per tick (stride picks it), or run pool looks on their own loop; the gap estimate must use measured look time,
   not the fixed "pool / slots x 0.6 s".
7. **HIGH, B: `sales.by_method.cash.count` does not exist.** `reportDay` gives `sales.bills` + `money.cash_paise`
   (`backend/app/services/pos_reports.py:150-171, 292`); day close gives `payments[method].net_paise` only
   (`pos_store.py:2004-2021`). No cash BILL count exists, so the drawer line would always be drawer-only. Fix: add
   `cash_bills` (count of invoices with a cash payment) to `_day()` in `pos_store.py` (server deploy, still no
   .aab), and read it in `day_steps_screen.dart` from the `_day` map it already loads.
8. **MEDIUM, B: wrong answer codes and missing mode.** Learning chips answer `'ok'` / `'notok'`, not `'ok'` / `'no'`
   (`camera_eyes_screen.dart:549-555`); `'no'` is the OFFER mode's "leave this day". The card also has a `report`
   mode (closed day, answer `'seen'`, `:557-566`). Fix: day-close line per mode: learn = chips ok / notok; offer =
   "చూపించు"; report (day already closed, step ③) = text only, no button.
9. **MEDIUM, B: which day.** `_fills` picks the FIRST unanswered of up to 3 days
   (`camera_eyes_screen.dart:202-220`), which may be yesterday; the day-close screen uses the calendar date
   `askodoxPosToday()` (`day_steps_screen.dart:30`) while camera eyes uses the business day from the night window
   (`camera_eyes_screen.dart:180-186`). Fix: day close shows only the card whose `day ==
   askodoxEyesBusinessDay(...)` of `_date`; an after-midnight close uses the business day. `askodoxEyesSync` needs
   `eyesPlan` (night window) too: say it returns `(book, plan, otherKey)`.
10. **MEDIUM, B: `_sync` is not a free function.** It mutates `_book`, `_note`, `_alerts`, `_quietTonight`,
   `_bills`, calls `_fills()` (`camera_eyes_screen.dart:122-166`). Fix: define `askodoxEyesSync(repo, businessId,
   {timeout})` -> `AskodoxEyesSyncResult {book, otherKey, alerts, quiet, bills}` and
   `askodoxEyesSalesCardToday(repo, book, plan)`; the page keeps only setState. Also a single-flight lock so the
   page and day close don't both pull boxes.
11. **MEDIUM, B: route `?card=sales` is not read.** `/pos/:id/camera-eyes` passes only the id
   (`pos_routes.dart:414`); `AskodoxCameraEyesScreen` has no query field. Fix: add `openCard` param, set
   `_salesShowing = true` after the first `_fills`; return to day close with `push().then((_) => _load())`
   (`day_steps_screen.dart:50`). Also `/my-shop/camera-eyes` forwards the query (`pos_routes.dart:223`): keep it.
12. **HIGH, D: arrivals need a scale.** An arrival starts only from a scale weighing (`_readScale` / `_sale`,
   `eyes_runner.dart:425-433, 590-597`); trips alone only add to `_trips`. `AskodoxEyesBookArrival.fromJson` drops a
   box with no `kg` (`eyes_store.dart:404-407`) and keeps no end time (`last` is in the box, `eyes_logic.dart:331`,
   but not in the book). So a kirana `unload` line with no scale never makes a card, and "(9:40 - 10:05)" has no
   data. Fix: the runner opens / extends an arrival on unload-line trips too (gap `askodoxEyesArrivalGap`), kg may
   be 0; the book keeps `last`; card wording without kg when 0.
13. **MEDIUM, D: meat vs not, and "done".** Say how the owner phone knows meat: `eyesPlan` `kind == 'meat_fish'`
   (`backend/app/services/camera_eyes.py:310, 127`), not the arrival `item` (defaults 'chicken',
   `eyes_store.dart:412`). "When a purchase is saved that day the arrival is marked done": nothing tells the eyes
   book about a purchase. Fix: route `/pos/:id/purchase/new?eyes=<arrivalId>` (route builder ignores queries today,
   `pos_routes.dart:455`); `purchase_steps_screen._save` (`:247`) marks that arrival `done` in
   `askodoxEyesBookPrefs`; the note line is built in the screen from the arrival, not URL-encoded words. "Start on
   the bill photo step": photo is an action of step 1 (`_photo`, `:116`), not a step: say "open `_photo` once".
14. **HIGH, E / H: camera number clash.** `askodoxOnvifSplit` has no upper bound (`eyes_onvif.dart:20-24`): RTSP
   1801 reads as ONVIF source 8 ch 1, and `sources.picture` returns null before any RTSP branch
   (`eyes_source.dart:392`). `AskodoxEyesCam.fromJson` drops numbers > 275 unless ONVIF (`eyes_store.dart:223`), so
   saved RTSP cameras vanish; `label()` (`:148`) names them "Camera 1801". Fix: bound the split at `< 1800`, add
   `askodoxEyesIsRtsp` to fromJson, label, `_runner` pool filter, setup `_pictures` (`eyes_camera_phone.dart:554,
   593, 987`), and wire RTSP `grey` into `sources.look` (today null for non-phone cameras) so the runner skips JPEG
   decoding.
15. **HIGH, E: saved ONVIF data cannot map events or drive PTZ.** `AskodoxOnvifSource` saves only `uris`
   (`eyes_onvif.dart:393-437`); the run builds plain `AskodoxEyesDvr` snapshot fetchers, no SOAP client
   (`eyes_camera_phone.dart:1239-1244`). The profile parser keeps the VideoSource `SourceToken` but not the
   VideoSourceConfiguration's own `token` (`:194-206`), which is what most events carry
   (`VideoSourceConfigurationToken`). PTZ `GotoPreset` needs the profile token, never saved. Fix: extend the saved
   source with `events` / `ptz` XAddr and per channel `{sub, main, profile, source, vsc}`; re-ask at setup for old
   saves ("ONVIF మళ్ళీ చూడనా?"), and a run-start `AskodoxOnvifClient` for events.
16. **MEDIUM, E: SOAP envelope.** `askodoxOnvifEnvelope` declares only tds / trt / tt and no WS-Addressing
   (`eyes_onvif.dart:143-147`). PullPoint needs `tev` / `wsnt` and, on many NVRs, `wsa:Action` + `wsa:To` = the
   subscription address from `CreatePullPointSubscription`; PTZ needs `tptz`. Fix: name the extra namespaces and
   headers; XML fixtures must include a Hikvision answer with a `SubscriptionReference/Address`.
17. **MEDIUM, G: wrong file, wrong layer.** `eyes_vision.dart` has no detector (OCR, faces, grey only); the detector
   is `AskodoxAiVision.detect` + `askodoxAiBytesSquare` (`camera_ai/ai_vision.dart:154`, used by
   `AskodoxAiNightCheck`, `ai_runner.dart:396-412`). The runner is pure (no Flutter imports). Fix: new io hook
   `Future<int?> Function(int cam, AskodoxEyesBox box)? people`, wired in `eyes_camera_phone.dart`; feed it into
   `AskodoxEyesSpotWatch` via a new `setPeople(n)` (peak today comes from blobs, `eyes_spots.dart:258, 272`). The
   counter-wait nudge uses `peakNow >= 3` (`:508`): say whether AI counts change it. Server piece `people` is
   `ready: False` (`camera_eyes.py:72`): flip it or the setup still says "soon".
18. **MEDIUM, G / F release: native parts are not on release 2012.** `AskodoxVision.kt` needs the combined bundle
   (CLAUDE.md camera AI line), and the camera AI Dart files may be absent from `claude/patch-2012-p2`. So G as a
   2012 patch either does nothing (MissingPlugin -> fallback) or does not compile. Fix: G goes with the next release
   (like F), or check `git ls-tree origin/claude/patch-2012-p2 lib/features/camera_ai` before cherry-picking.
19. **MEDIUM, H: RTSP details.** (a) LRU closing at `liveCams` + stride over a bigger pool means constant reopen;
   each reopen waits for a key frame (1-4 s GOP): mark RTSP cameras sticky in A or count reopen cost. (b) MediaCodec
   ByteBuffer output is vendor tiled on many Qualcomm / MediaTek decoders: use `getOutputImage()` planes. (c) Scale
   OCR uses `picture(sub: false)` (`eyes_runner.dart:415`); the templates open only sub streams: say main stream for
   a camera with a display spot. (d) The typed generic URL must pass the private-address check
   (`askodoxOnvifPrivate`), as ONVIF does. (e) Never log URLs (XMEye puts the password in the path).
20. **LOW, all patch parts: icon rule.** New buttons / chips (F's "●" chip, B / D lines) must not add an icon the
   2012 release does not draw (`.claude/rules/shorebird-patch.md`). Say "text only, no new Icons" per section.
21. **LOW, A: weights.** `cut` (meat cutting line, `camera_eyes.py:83`) falls to weight 1; give it 6 like `unload`.
   `pool > slots * 3` setup line should exclude night-only cameras (they never join the day pool).
22. **LOW, E: PTZ "moved" false alarms.** Lights on / off also change >= 60 % of cells: require daytime first.
23. **LOW, F: notification tap.** The service's PendingIntent opens `MainActivity` with no route
   (`AskodoxEyesKeepService.kt:198-201`). "Opens the running page" needs an intent extra (Kotlin) or a Dart rule "on
   resume with a session and no eyes page in front, push it": name which.
