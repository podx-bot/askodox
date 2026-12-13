# Camera eyes phase 3 -- review A (fresh "goldfish" read)
## Findings

1. **HIGH -- A: stride scheduling breaks the line tracker.** `AskodoxEyesTracker` counts by FRAMES, not time (`unseen++`,
   `askodoxEyesMaxJump` per frame, eyes_logic.dart:137-171). With uneven gaps (up to 30 s starve) a person crosses between
   two looks and is never counted, or a different person on the other side within maxJump is counted as a crossing. Same for
   `askodoxEyesBackground`. Fix: cameras with a `line` or a scale spot are PINNED to a fixed cadence (>= 1 look / 1.2 s);
   only spot-only cameras share the stride pool; `tracker.reset()` whenever a camera's gap > 2 s (as `_fresh` does).
2. **HIGH -- A: `slots` looks inside one tick slow everything.** Today one DVR look per 600 ms tick (eyes_runner.dart:214);
   `_busy` (191) skips ticks while a tick runs. 4 sequential DVR snapshots (300-800 ms each on cheap DVRs) make a tick
   1.5-3 s, so the phone's OWN camera and old phones (looked at every tick, 212-213) also slow down -- a regression for the
   one-phone shop. The setup estimate `pool / slots x 0.6 s` is then wrong. Fix: keep one live look per tick (or run DVR
   looks on their own timer), and compute `gapOf` / the setup estimate from MEASURED look times.
3. **MED -- A: the too-many line is not yes/no/stop.** "Tap opens the camera list" makes the person choose which cameras
   to switch off. Also on a 2 GB phone (`liveCams`=1) any 4-channel DVR crosses 2 s at once, so most small shops see it
   daily. Fix: only line / scale cameras count toward the 2 s rule; the line ends with one proposal "Camera 5, 7 (staff,
   floor) ఆపనా?" అవును / కాదు / ఆపు (ఆపు = never say this again).
4. **HIGH -- D: non-meat shops never get an arrival card.** `_arrival` is created ONLY from a scale weighing
   (`_readScale` eyes_runner.dart:449-456, `_sale` 337-345). A kirana / pharmacy / hardware shop with an unload line but
   no scale spot counts `_trips` and never seals an `arrival` box. Fix: a trips-only arrival (>= N unload `in` crossings
   within 10 min, closed after `askodoxEyesArrivalGap`) sealed as `t: arrival` with `kg` absent; test it.
5. **HIGH -- D: kirana sales get swallowed as stock.** `askodoxEyesIsArrival` = unloading in last 10 min AND kg >= 5
   (eyes_spots.dart:374). A 5/10/25 kg rice or atta sale is normal in kirana / wholesale; and where the unload line is
   the only door, every customer makes `_unloadingRecently` true (runner 274-275). D extends unload lines to all shop
   kinds, so the misclassification grows. Fix: per shop kind threshold (meat only uses 5 kg), ignore unload crossings
   during open-hours customer flow unless >= 3 in 2 min, and never drop a sale silently (keep it as "sale?" row).
6. **HIGH -- B: one-phone shops break.** The camera phone writes the same `askodoxEyesKeyPrefs` key
   (eyes_camera_phone.dart:1211-1213), so B's "eyes key in prefs" passes there, but `/pos/:id/camera-eyes` opens the
   CAMERA side when `phone.registered` (camera_eyes_screen.dart:91-98) -- no F1 card. The route also drops the query
   (pos_routes.dart:414). The one-phone shop is the standing-rule default. Fix: an owner-card view usable on the camera
   phone (`?card=sales` forces the owner fills view), pass `state.uri.queryParameters` in the route.
7. **HIGH -- B: wrong answer codes.** Learning chips are `'ok'` / `'notok'` (camera_eyes_screen.dart:549-551); `'no'`
   means "leave this day" in offer mode (576). Using `'no'` from day close would silently mark the day left. Fix: reuse
   the exact codes via one shared `askodoxEyesSalesAnswer(book, card, code)`.
8. **MED -- B: cash bill count does not exist.** `reports/day` returns `sales.bills` only (pos_reports.py:292); `day()`
   `payments` by method has `net_paise`, `cashier_confirmed_paise`, no count (pos_store.py:2004-2009). The drawer line
   would always fall back. Fix: add `count` per method in `pos_store.day` (backend change, say so; tests).
9. **MED -- B: day keys and closed days.** Camera day = night-window business day (`askodoxEyesBusinessDay`); POS day =
   calendar date (`askodoxPosToday`, pos_common.dart:43). Shops closing after midnight (bar, wine shop, dhaba) compare
   the wrong days. `_fills` may pick an EARLIER day's card (camera_eyes_screen.dart:204), but the line says "ఈ రోజు".
   Bills made after close are accepted with only an `after_day_close` audit (pos_store.py:1563-1567), so "make cash bill"
   from the card after ③ changes a closed day silently. Fix: map camera day -> POS local_date explicitly; show the card's
   own date; hide B lines (or route bills to today) once `closed != null`.
10. **MED -- B: two pages race one book.** `_sync` reads `_book` once, mutates, writes prefs at the end (122-164). Day
   close + the camera page both syncing / answering overwrite each other's `salesAnswers` / cursor. `Future.timeout(6 s)`
   does not cancel the sync. Fix: one app-level `AskodoxEyesBookStore` (single in-memory book + lock) used by both.
11. **HIGH -- E: one refusal kills the whole source, and lockouts.** `_ask` sets `state = wrongPassword` on ANY
   refusal incl. "Sender not Authorized" (eyes_onvif.dart:180-183, 306-309). Many installers create a media-only ONVIF
   user: PTZ (`SetPreset`) or Events then refuse with a valid password. Also the WS digest uses a clock skew measured once
   (294); after hours of drift a correct password is refused, and each retry counts toward Hikvision's 5-try IP lock.
   Fix: own client/state per feature; an events/PTZ refusal disables only that feature; re-read the clock and retry ONCE
   before calling it a wrong password; never loop on 401.
12. **HIGH -- E: event -> channel mapping has nothing to map with.** Saved sources keep only snapshot URIs
   (`AskodoxOnvifSource.toJson`, eyes_onvif.dart:401-407); no profile / source tokens. And `askodoxOnvifProfiles` keeps
   `SourceToken`, while events usually carry `VideoSourceConfigurationToken` (the config token, a different value).
   Fix: save per channel {profile, vsc, source tokens}; map by any; old sources re-read profiles once (rule 11).
13. **MED -- E: PullPoint hygiene.** Re-create without `Unsubscribe` leaks subscriptions (cheap NVRs allow 2-5; the
   owner's own NVR app then loses events). Most Hikvision / Dahua need WS-Addressing `wsa:To` = subscription address and
   `wsa:Action`. `PullMessages Timeout PT5S` vs the fixed 6 s HTTP timeout (eyes_onvif.dart:276) times out on slow
   devices. Fix: Unsubscribe on stop/re-create, WS-A headers, HTTP timeout = pull timeout + 5 s; XML fixtures with WS-A.
14. **MED -- E: PTZ.** `SetPreset` with a name creates a NEW preset each setup (duplicates, preset slots run out): call
   `GetPresets`, reuse the one named ASKODOX. "Whole picture changed" also fires at IR day/night switch, lights on/off,
   shutter opening, a person close to the lens -> needless returns + learning reset, cap reached by morning. The 10 s rule
   needs regular looks (see 1). When someone turns it on purpose (owner checking via NVR app) ASKODOX fights them. Fix:
   ignore global brightness shifts; after the 2nd return in an hour ask "Camera 3 ని ఎవరో తిప్పుతున్నారు. తిరిగి పెట్టడం
   ఆపనా?" అవును / కాదు / ఆపు instead of a silent stop.
15. **HIGH -- F: DVR / IP / RTSP-only camera phones get no keep service.** The service starts only when an own-phone
   camera is on (`_ownPhoneOn`, eyes_camera_phone.dart:256, 1378) and is `foregroundServiceType="camera"`
   (manifest:164, KeepService.kt:101). A camera-type FGS for a phone that does not use its camera is a Play FGS-policy
   risk and on Android 14+ needs CAMERA permission granted. So F's "survives page leave" with screen off fails for exactly
   the CCTV shops. Fix: decide the FGS type for network-only watching (e.g. `dataSync` has a 6 h/day cap on Android 15;
   `specialUse` needs a Play declaration) or keep-screen-on owned by the session; say which in the design.
16. **HIGH -- F: page state cannot simply move.** The io closures use `_repo` = `ref.read(...)` (eyes_camera_phone.dart:83),
   `_pass.text` (TextEditingController, 88, 436), `mounted`/`setState`, `_savePhone` merging the page's `_phone` (426-432),
   `_watchOwnPhone`/keep renewals on the page's `_refresh` timer (1384-1399). After the page is disposed `ref` throws and
   controllers are disposed. Fix: the session captures the repository instance and plain values, owns the renew timer and
   the save-merge; the page only listens (ValueNotifier/stream).
17. **MED -- F: camera AI and the activity.** Camera AI's binding design says page-in-front only and stops on `paused`
   (camera_ai_screen.dart:241-251); background mic (`listenStart`) needs a microphone-type FGS, the keep service is camera
   only. `MainActivity.onDestroy` disposes `AskodoxVision` / `AskodoxEyesDual` (MainActivity.kt:1320-1324): Back on the
   root route or Android killing the activity ends any "session". The notification intent has no route extra
   (KeepService.kt:198-201) -> native. "One camera user at a time" should only ask when BOTH need this phone's own
   camera (DVR-only eyes + phone camera AI can run together). Fix: state these limits; owner yes for camera AI going
   background (it watches people at home / baby / patient).
18. **MED -- G: plumbing and accuracy.** The runner gets only a 48x32 grey grid (`_look`, runner 258-267); detect needs a
   320x320 RGB letterbox (ai_frames.dart) -> a new io hook and an extra decode per look. A full CCTV frame letterboxed to
   320 makes far people tiny (EfficientDet-Lite0 misses them). The model is downloaded only by camera AI
   (ai_vision.dart:104-139), so eyes-only users never get it. Fix: detect on the spot box crop (expanded 20%); setup asks
   once "people లెక్కకు AI file (X MB) దించనా?" అవును / కాదు; one global budget (2 GB phone: 1 detect / 5 s total); keep
   `peak = max(blob, ai)` and tag the source so day numbers don't jump when the model is missing / phone hot.
19. **HIGH -- H: decoding the "latest frame" means decoding every frame.** P-frames need all frames since the last IDR,
   so an open reader decodes 15-25 fps continuously (heat, battery on a 2 GB phone) though the runner looks every few s;
   closing (LRU / idle 60 s) means each reopen waits for an IDR (GOP 2-10 s+, "smart codec"). Low-end phones often lack
   HEVC hardware and allow few codec instances.
   Fix: prefer the H.264 sub stream; at most 1 open decoder on 2 GB, 2 otherwise; other RTSP cameras = open, first IDR,
   one frame, close; tell + show "DVR లో sub stream H.264 పెట్టండి" when only H.265 is offered; measure in the test.
20. **HIGH -- H: RTSP cameras are dropped on load and can't read a scale.** `AskodoxEyesCam.fromJson` rejects
   `no > 275` unless ONVIF (eyes_store.dart:221-224): 1801-2312 vanish after restart. The runner reads scales with
   `picture(sub:false)` JPEG (runner 368, 443), but the RTSP channel gives only `grey` + a setup `jpeg {w}`. Fix: extend
   fromJson / `label` for the RTSP range; define a main-stream JPEG for OCR (or say RTSP can't read scales).
21. **HIGH -- H: lockouts and passwords.** RTSP digest failures count toward the same device lockout; idle-close/reopen and
   LRU reconnect with a changed password = lockout loop. XMEye puts `password=P` in the URL: `& = @ #` break it unless
   encoded. Fix: same "first 401 stops, tell the owner" rule; percent-encode; never log the URL. ONVIF devices whose
   channels have no snapshot are skipped today (eyes_onvif.dart:337-339): use `GetStreamUri` there instead of brand guesses.
22. **MED -- H: MediaCodec output** colour formats are vendor-tiled (QCOM / MTK): use `getOutputImage()` + row stride.
23. **MED -- all: languages and voice.** Every new line is te / en only (`askodoxPosTe`, pos_common.dart:9); no Hindi /
   Tamil / Kannada etc., and no spoken line for the alerts (tell). Fix: one word table by locale (hi + te + en at
   least); speak the new day-close / arrival / too-many lines with the app voice.
24. **LOW -- misc.** (a) B / D / chip on the 2012 patch branch: no new icons (Shorebird rule, shorebird-patch.md).
   (b) D ఆపు sets `arrivalsOff`, also hiding meat yield cards: use `purchaseOff`. (c) `purchase_opened` with no save
   stays forever (re-offer once); "saved that day -> done" needs a purchases read API on the owner phone -- name it. (d) Drawer line: drawer opens also come from
   UPI change, expenses, float; show "(change, expenses కూడా)" so the number does not read as blame. (e) Tapo needs a
   "camera account" made in the Tapo app, Imou/EZVIZ need the safety code -- tell + show in setup.

## Answers
- yes/no/stop only? Not yet: 3 (list picking), 14 (silent PTZ stop), 18 (model download unasked); H password typing is OK.
- ALL businesses? No: 4 + 5 (no-scale shops get nothing, big sales eaten), 6 (one-phone shops lose B); B is kg-only.
- Cost per use: no new server AI calls; the cost moves to the phone (19 decode, 18 detects) -- needs the caps.
- Small to big phones: 2 GB hits 2, 3, 18, 19; big CCTV setups hit 1, 12, 13. Languages: te / en only, no voice (23).
