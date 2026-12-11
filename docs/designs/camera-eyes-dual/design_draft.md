# Camera eyes: front + back phone cameras together (design draft v1)

Owner ask (2026-12-11, Telugu): "a phone has a front and a back camera; when needed, can it record from both?" ->
"అవును, add చేయి". Standing rules that shape it: ASKODOX decides, the person only says yes / no / stop; every
business, not just the chicken shop; tell, show and do; a native change = a new Shorebird release (.aab).

## 1. What the person gets
- On the camera phone setup, after the back camera is placed, ONE card: "ఈ phone ముందు కెమెరా కూడా వాడాలా?"
  with a live (1 picture a second) front picture, the same stand hint as the back (dark / bright / shaking / ok,
  spoken once per change), and a line saying WHICH MODE this phone got (ASKODOX found it, nobody picks):
  - **together**: "ఈ phone లో రెండు కెమెరాలు ఒకేసారి పని చేస్తాయి." (Android 11+ phones whose maker lists a
    back + front pair in `CameraManager.getConcurrentCameraIds()`.)
  - **turns**: "ఈ phone లో ఒకేసారి రెండూ రావు. ASKODOX 10 సెకన్లకు ఒకసారి వెనుక ↔ ముందు మారుస్తుంది; మారే
    ఒక్క సెకను చూడదు." (every other phone with a front camera.)
  - no front camera: card not shown.
- Why both (said on the card, spoken on tap): one phone in the middle of the shop watches two sides, no second
  camera to buy. Example chips per side are drawn from the shop's own plan places (back: door / unloading path,
  front: counter / scale / cash) so every template gets its own words.
- Privacy line on the card: the front camera sees faces close up at the counter; the AI setup guess still blurs
  faces on this phone first; recording stays on this phone only, same days as the back.
- yes = front picture becomes camera **20** and goes through the same place guess / spots / line steps as every
  camera; no = skip; stop = back to the start step (same as the back camera card).
- Shops already set up: before Start, a chip "+ ముందు కెమెరా కూడా" (only when the phone has a front camera and
  camera 20 is not set up) opens the same card.
- Run card line: "వెనుక + ముందు: ఒకేసారి" / "వెనుక + ముందు: మార్చి మార్చి (10 సె.)" / heat line below.

## 2. Camera numbers
- 0 = this phone's back camera (unchanged), **20 = this phone's front camera** (new, `askodoxEyesFrontCam`),
  1..16 DVR, 21..275 old phones, 1000+ ONVIF. 17..20 were unused; `AskodoxEyesCam.fromJson` already accepts 20.
- `askodoxEyesIsOwnPhone(no)` = 0 or 20. Every place that meant "this phone's camera" uses it: runner `_fast`
  (looked at every tick), `_live` excludes it, recorder `_recordCams`, the night "leave a small light on" line,
  `_toCams` removal when not used, labels ("ఫోన్ ముందు కెమెరా" / "Phone front camera").

## 3. Native (new Kotlin `AskodoxEyesDual.kt`, channel `com.askodox.app/eyes_dual`)
The `camera` plugin cannot open two cameras at once (and `camera_android_camerax` does not compile here), so a
small Camera2 piece of our own, used ONLY when camera 20 is on. Back-only shops keep the plugin path unchanged.
- `support` -> `{sdk, back, front, together, feature}`: first back / front ids by LENS_FACING; `together` = API
  30+ and some set in `getConcurrentCameraIds()` holds a back id AND a front id (that pair is used); `feature` =
  `FEATURE_CAMERA_CONCURRENT` (logged, not trusted alone).
- `open {sides, low}` -> `{ok, open:[...], error}`: each side = `CameraDevice` + `ImageReader` YUV_420_888, size
  = the YUV output size nearest 640x480 not above 1280x720 (low-memory phones: nearest 320x240), 2 images max,
  repeating TEMPLATE_PREVIEW at the lowest AE fps range whose top is >= 10. With two sides on API 30+ it first
  asks `isConcurrentSessionConfigurationSupported`; false -> `{ok:false, error:'not_together'}` and nothing open.
  A side already open is left open (turns = close one, open the other).
- Frames: the reader callback copies the planes at most every 200 ms into a per-side "latest" slot (Y, U, V,
  strides, pixel stride, size, `rotate` = sensor orientation, `at`), then closes the image. Nothing written to disk.
- `frame {side, uv}` -> latest slot (U / V only when `uv` true) or null; `{error}` once the device errored or was
  disconnected (another app took the camera, phone too hot).
- `close {side?}`; everything closed on activity destroy. Callbacks on one HandlerThread.
- Camera permission: already asked by the back camera step; `open` returns `error:'permission'` without it.

## 4. Dart (`eyes_dual.dart`)
- `AskodoxEyesLens` = what a look needs (`ready`, `grey`, `picture`, `colorPicture`, `firstFrame`).
  `AskodoxEyesPhoneCamera` (plugin) implements it unchanged.
- `AskodoxEyesDualPhone`: `back` and `front` lenses fed by the native slots. A 300 ms pull timer per open side
  fetches Y only; `colorPicture` pulls once with U / V. `grey()` returns null when the side's frame is older than
  2 s, so a switched-off side in turns mode is skipped by the runner (no stale frame fed to trips / background).
- `askodoxEyesDualMode(support, health, current, since, now)` (pure, tested):
  - no front -> `backOnly`;
  - `together` support and healthy -> `together`;
  - hot (thermal >= 3 SEVERE) or battery < 25 % and not charging -> `turns`;
  - very hot (thermal >= 4 CRITICAL) -> `backOnly` (front paused) until thermal <= 2;
  - back to `together` only after 10 minutes in the lower mode AND thermal <= 1 AND (charging or battery >= 40).
  Health = the existing `deviceHealth` call, read once a minute.
- Turns: back 10 s, front 10 s; while the runner reports an unloading / sale in progress on a side, that side
  keeps the camera until it ends (max 60 s) so a trip or a weighing is not cut. Switch = close one, open other.
- together open fails, or no first frame from both within 5 s -> turns for this phone; remembered in prefs
  `askodox.eyes.dual.v1` (`{model, together_failed_at}`), together retried after 7 days.
- A side that errors is reopened on the next minute check; three errors in 10 minutes -> that side off with one
  run-card line ("ముందు కెమెరా ఆగిపోయింది ...").

## 5. Sources / runner / recorder
- `AskodoxEyesSources(phone: lens0, front: lens20, ...)`: `picture`, `colorPicture`, `look` route 20 to `front`.
- `_start()`: cams include 20 on -> `AskodoxEyesDualPhone` (back lens from it too when camera 0 is on, plugin not
  opened, so the two never fight over the back camera); otherwise the plugin as today.
- Run card: the plugin preview only when the plugin is open; with the dual phone a mode line instead (no thumbnail:
  saves battery).

## 6. Not in this round
- Old phones (cameras 21+) using their own front camera too.
- Recording both sides into one split video (pictures are kept per camera, as today).
- Phone tested: nothing; the native part runs only on a real phone.

## 7. Cost / phones
- No server cost, no AI cost beyond the existing one-time place guess for camera 20.
- 2 GB phones: `low` size, and the mode rule drops to turns / back-only on heat or battery.

## 8. Registry
`camera_eyes_front_back`: widget keys `askodoxEyesFrontCam`, `askodoxEyesFrontMore`, symbols
`askodoxEyesFrontCam`, `askodoxEyesIsOwnPhone`, `askodoxEyesDualMode`, `AskodoxEyesDualPhone`, channel
`com.askodox.app/eyes_dual`, tests `test/features/camera_eyes/eyes_dual_test.dart`.

## Review fixes (v2, after 2 fresh reviews)

- A frame older than 2 s, or taken in the first 1.2 s after a side opens, is never used (picture, colour picture and look all return nothing); otherwise a stopped camera would read as a steady weighing.
- Turns: each reopen bumps the side's `generation`; the runner then forgets that camera's tracks and night baseline, and the sources drop its last grid, so the jump is neither a crossing nor movement.
- Together opens the SAME lens ids the setup used (from the camera plugin) at a YUV size with the same aspect, at most 1280 x 720 (the size every concurrent pair must support). `isConcurrentSessionConfigurationSupported` is wrapped in try/catch; any failure means turns.
- The plugin camera is always closed before the native pair opens, and the other way round; the two never hold a lens at once.
- No native channel (a Dart-only patch on an older app) = MissingPluginException = "no front camera": nothing about it is shown.
- ImageReader images are always closed (`finally`); frames are copied at most every 300 ms and pulled on demand on a background channel queue.
- Pause / another app takes the camera: a side with no fresh frame for 30 s is reopened; a native error drops to turns and together is tried again once.
- Heat: thermal status (Android 10+) or, on older phones, battery temperature. Turn slots are 30 s, held up to 60 s more while `runner.busy(cam)`.
- `picture(20)` never reaches a DVR; `sources.close()` closes the lenses.
- Setup: `_Step.frontCam` comes right after the back camera is placed; a chip on the ready card opens it for setups made before; a new camera 20 goes at the END of the cameras list so the others keep their order; its default place comes from the plan (`askodoxEyesFrontPlace`, never the cash drawer).
- Privacy chips: recording stays on the phone; faces blurred before the AI guess (or no AI look where children / patients are: boxes by hand); shops with trial / changing rooms are told never to face them.
- The card says "if that does not work, I switch every 30 s", and the same line is spoken once.
