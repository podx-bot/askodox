# Camera phone: which camera, screen-off recording, preview off, night light (design draft)

Owner 2026-12-11 (Telugu, his own words, summarised): on the camera phone the shop person turns on the camera they
want: back only, front only, or both (dual). Recording must go on when the screen goes dark or the phone locks.
Showing the camera picture on screen is not needed: give an option to hide it, to save battery. The battery must not
drain fast. At night the flash light comes on and the camera keeps recording.

Standing rules that shape this: every feature ends with the user's yes / no / stop; ready for crores of different
phones (small to big, every maker, Android 8 to 16); tell + show + do; the in-app chat can explain and open it; the
owner merges on green; Dart-only = Shorebird patch, native = one new Play bundle.

## 1. What exists (main cfad4e0)

- `lib/features/camera_eyes/eyes_camera_phone.dart`: setup steps and the run card. Run = `_start()`: camera 0
  (back) through `AskodoxEyesPhoneCamera` (plugin `camera_android` 0.10.10), or, when camera 20 (front) is set up,
  `AskodoxEyesDualPhone` (`eyes_dual.dart`) which picks together (native `AskodoxEyesDual.kt`, Camera2 concurrent,
  Android 11+) / turns (plugin, 30 s slots) / back only (very hot). `_screen(true)` keeps the screen on and dim
  (`keepScreenOn` + `screenDim` on channel `com.askodox.app/device`). The run card line says "the phone camera
  watches only while the screen is on".
- `eyes_helper_phone.dart`: an old phone serving its plugin camera on port 47800, same keep-screen-on.
- Runner (`eyes_runner.dart`) resets a camera's tracks and night baseline when its lens `generation` changes.
- The plugin streams every frame (about 30 a second; its fps setting is used only for video recording) through the
  platform channel into Dart, which keeps one frame every 250 ms. That copy is the main heat on a phone that runs
  all day.
- Android: an app in the background cannot use the camera (Android 9+) unless it runs a foreground service of
  type `camera` (Android 10+ type, Android 14+ also needs `FOREGROUND_SERVICE_CAMERA` and must start it while the
  app is in front). Without a wake lock the CPU sleeps when the screen is off.

## 2. What changes

### A. Which camera: back / front / both (user's choice)

- Run card (before and while running), only when this phone's own camera is used (camera 0 or 20 set up):
  one row "కెమెరా: వెనుక / ముందు / రెండూ" (chips `askodoxEyesSide-back|front|both`). The selected chip is what is
  on now. Saved as the `on` flag of camera 0 and camera 20 in `AskodoxEyesPhone.cams` (nothing new stored).
- A chip for a side that is not set up yet opens that side's setup card first (front: `_openFrontCam(fromRun:
  true)`, which already returns to the cameras step and then the run card), and the choice is applied after it
  is placed. "ముందు" / "రెండూ" are not shown on a phone with no front lens (`_dual.hasFront` false AND the plugin
  lists no front camera); "వెనుక" is not shown when camera 0 is not set up and the phone has no back lens.
- At least one side stays on: the selected chip alone cannot be turned off (the row is a choice, not switches).
- Changing it while running = stop and start the run again (`_stop()` then `_start()`): tracks and the night
  baseline start fresh, which is right because the picture changed. ASKODOX still picks together / turns itself
  for "both" (unchanged rule from camera_eyes_front_back).
- Spoken once when changed (tell + show): "ఇప్పుడు వెనుక కెమెరా మాత్రమే చూస్తోంది" etc.

### B. Recording goes on with the screen dark or locked

- New native `AskodoxEyesKeepService` (Kotlin, `android:foregroundServiceType="camera"`, `exported=false`,
  `stopWithTask=true`): ongoing low-importance notification "ASKODOX కెమెరా కళ్ళు చూస్తున్నాయి" (en text by app
  language), tap opens the app; holds a PARTIAL wake lock and a Wi-Fi lock (high-perf where the phone has it) with
  a 30-minute timeout that Dart renews every 5 minutes (`eyesKeep` {on:true} on an already running service only
  renews, never a second `startForegroundService` from the background); `onTaskRemoved` stops it. If the Flutter
  side dies, the lock lapses within 30 minutes on its own.
- Manifest: `FOREGROUND_SERVICE_CAMERA`, `WAKE_LOCK` permissions; the service. Guard test: the service is type
  camera, not exported, and the permission is declared (no other FGS type added).
- `_start()` (tapped, so the app is in front) asks `eyesKeep` {on:true}. Result:
  - `true` -> the screen is NOT kept on any more; it sleeps on the phone's own timer; the card says "screen ఆఫ్
    అయినా, ఫోన్ lock అయినా చూస్తూనే ఉంటాను."
  - `false` / error / old app (no method) -> today's behaviour (screen on + dim) and today's line. Nothing breaks.
- `_stop()` / `dispose()` -> `eyesKeep` {on:false}. Helper (old) phones use the same service while serving.
- Phone makers that kill apps with the screen off (Xiaomi, Vivo, Oppo, Realme, Samsung, OnePlus, Honor ...):
  `deviceHealth` gains `batteryFree` (`isIgnoringBatteryOptimizations`). When it is false and the keep service is
  on, the run card shows ONE yes / no card: "స్క్రీన్ ఆఫ్ అయినప్పుడు Android ASKODOX ని ఆపేయకుండా బ్యాటరీ
  పరిమితి తీసేయనా?" yes -> the existing `payment_alerts` method `openBatterySettings` (Android's own Allow dialog
  on Play builds, the battery list otherwise) and, when `hasAutostartSettings`, the same card once more for the
  maker's Autostart page (`openAutostartSettings`). No -> not asked again for 7 days (prefs per phone). The person
  taps Allow in Android's own dialog; ASKODOX changes nothing by itself.
- A side that stops giving pictures is reopened (existing 30 s rule in `AskodoxEyesDualPhone.minute`).

### C. Preview on / off

- The run card's live picture becomes a small still per running side (`colorPicture(outW: 240)` every 2 s) shown
  only while the app is in front (`AppLifecycleState.resumed`) and the preview is on. Works the same for the
  plugin, the native single side and both-at-once (today both-at-once shows nothing).
- Chip `askodoxEyesPreview` "బొమ్మ చూపించు / దాచు", saved as `AskodoxEyesPhone.preview` (default true). Off =
  no picture made and nothing drawn; the card says the screen can be left dark. The honest line: the big saving
  is the screen being off (B); hiding the picture saves a little more.

### D. Night light (flash) automatically

- Chip row "రాత్రి లైట్: ఆటో / ఆఫ్" (`askodoxEyesLight-auto|off`), saved `AskodoxEyesPhone.light` ('auto' default).
  Shown only when the back camera is chosen and its lens has a flash (native support gives `flash` per camera id;
  on old apps the plugin's torch is tried once at start and a failure means "no flash").
- Pure class `AskodoxEyesTorch` (testable): fed every 10 s with the back picture's brightness (mean of a 16 x 12
  grid, only while the torch is off), the light sensor's lux (null when the phone has none / old app), the night
  window flag, heat level, now. Rules:
  - ON when mode auto, back side running, heat < 2, and the back picture stayed dark (mean < 30) for 60 s.
    Any time of day (a power cut at 3 PM is also dark), not only inside the night window.
  - OFF when mode off, back side stops, very hot (heat 2: torch off + line "ఫోన్ బాగా వేడెక్కింది: లైట్ ఆపాను, షాప్
    లో చిన్న లైట్ ఉంచండి"), the light sensor says the room is lit (lux >= 15 for 2 min), or (no sensor) the
    night window has just ended, or (no sensor, outside the night window) a 30-minute check: light off, and the
    dark rule turns it on again after 60 s if it is still dark.
  - At least 5 minutes between two changes, except the heat cut.
  - Every change bumps the back side's generation, so the runner starts a fresh night baseline (a light coming on
    is never "movement" and never rings the alarm).
- Native: `AskodoxEyesDual` gets `torch` {on} (sets FLASH_MODE_TORCH on the back side's repeating request) and
  `light` (one light-sensor reading within 1 s, else null). Plugin: `setFlashMode(FlashMode.torch / off)`.
- "Both" in turns mode: while the back torch is needed and the front picture was dark at its last turn, the front
  turn is skipped for 15 minutes (a dark front sees nothing; switching would also blink the light every 30 s).
  Line: "చీకటి: ముందు కెమెరా చూడలేదు, వెనుక కెమెరా లైట్ తో చూస్తోంది".
- Front only at night: no flash there; the existing line "leave one small light on" is shown when its picture is
  dark.

### E. Less battery and heat

- New native SINGLE-side mode in `AskodoxEyesDual.kt` (`open` with one side: no concurrency check, any Android
  version with Camera2 = 5.0+): no preview surface, the lowest frame rate range that reaches 10 fps, a copy kept
  only every 300 ms (600 ms while warm), frames pulled when a look needs one. `AskodoxEyesDualPhone` uses it for
  back only / front only and for "back only (very hot)"; if it fails or the app has no native part, the plugin
  camera as today. `AskodoxEyesDualPhone` now runs every own-phone case (camera 0 only, camera 20 only, both);
  `_start()` no longer has a separate plugin-only branch.
- Shapes: the single side opens at the same picture shape saved at setup (`_backShape` / `_frontShape`; learned
  once with the plugin when missing, as today).
- Existing: warm -> turns, hot -> back only, low battery off the charger -> turns, not-charging line.

### F. Chat can explain and open it

- `chat_actions.py` `shop_camera_eyes` description gains: phone back / front / both camera, recording with the
  screen off / locked, hide the picture, night light auto. The chat answers questions in its own words (chat brain
  rule) and its button opens the page where the person taps the chip.
- Registry: new entry `camera_eyes_phone_keep` with the Dart tests.

## 3. Builds

Native changes (service, manifest, Camera2 single side, torch, light) -> a NEW Play bundle. Play bundle 2012 is not
uploaded yet, and the payment-voice thread (PR #889) also needs a new bundle: ONE bundle after both merge, so the
owner uploads one. Play Console will ask for the new "camera" foreground service declaration at upload (Policy ->
App content -> Foreground service permissions): text given in the hand-over; a short screen video is the owner's.
The Dart parts also work on older apps (they fall back to today's behaviour), but they reach phones only through
the new release.

## 4. Tests

- `test/features/camera_eyes/eyes_keep_test.dart`: torch rules (dark 60 s on, 5 min gap, heat cut, lux off, night
  end off, 30 min check, generation bump callback), side choice -> cams on flags (at least one on, unset side asks
  setup), dual mode with useFront false (back only -> single), turns skip of a dark front, keep fallback (channel
  missing -> screen on).
- `backend/tests/test_android_manifest_play_policy.py`: camera FGS service + permission guard.
- CI: flutter analyze + tests, Kotlin compile (android build), backend tests.

## 5. Not in this change

- Video files (still 1 picture a second / a minute, as today); old phones' front cameras; a screen flash for the
  front camera; changing the choice by voice without opening the page.

## 6. Binding changes after 2 fresh reviews (this section wins over sections 2-5)

1. Front / both chips only when `_dual.hasFront` (native support); old apps show only today's texts. The
   `askodoxEyesFrontMore` key stays (the ముందు chip while camera 20 is not set up). Registry `camera_eyes_front_back`
   text: the person picks WHICH sides; ASKODOX picks HOW (together / turns / back only when hot).
2. `askodoxEyesDualMode` gains `useFront`; new mode `backChosen` ("వెనుక కెమెరా మాత్రమే" / "Back camera only").
3. Side chips set `on` AND `night: _nightOn && on` for cams 0 and 20. ముందు / రెండూ before the front is set up:
   `_pendingSide`, applied after `_frontPlaced`, dropped on `_frontOff`.
4. `preview` (bool, default true) and `light` ('auto' | 'off', default 'auto') live in `askodoxEyesDualPrefs`
   (this phone's own settings), never in AskodoxEyesPhone (the runner's copy would overwrite them).
5. Flash only from native `support` (`flash` per camera id); the plugin silently "succeeds" on lenses with no
   flash, so with no native part there is no light row and no torch. The torch is tied to the capture request
   only (never `CameraManager.setTorchMode`, which can stay on after a crash).
6. Torch rules (`AskodoxEyesTorch`, fed every 10 s from the dual phone's tick):
   - ON: auto, back side open, heat 0, back picture mean < 30 for 60 s, lux (if any) < 10, runner not busy, not
     in a covered hold, under 10 torch hours today.
   - Covered: 20 s after ON the picture is still near black (mean < 12) -> OFF, line "కెమెరా మూసుకుపోయిందా?", no
     ON for 30 min.
   - OFF: mode off; heat 2 (cut at once, line); lux >= lux-at-ON + 20 for 2 min; (no sensor) the night window
     ended; 10 torch hours today. Day check (no sensor, outside the night window, every 30 min): a check-OFF; the
     dark rule then turns it on after 60 s (the 5-minute gap does not apply to a check or to the camera closing).
   - At least 5 min between two other changes. No change while `runner.busy(back)`.
   - Each change: back side generation +1 and looks return nothing for 2 s (exposure settles) -> fresh baseline,
     never an alarm from the light itself. The wanted torch state is re-applied after every open (turns, reopen,
     mode change). Insects near the light: left to the night guard's own rules and the practice night (noted).
7. Turns: every turn opens the native SINGLE side when `support.single` (the plugin only as a fallback). A dark
   front (look mean < 30 at the end of its slot) while the back torch is on skips front turns for 15 min, then
   gets one turn to check again.
8. Native single side: `open` with 1 side on Android 6+ (API 23-27 `createCaptureSession(List<Surface>)`, 28+
   `SessionConfiguration`); 2 sides keep every old check. First frame within 5 s else plugin. Copy every 300 ms
   (`everyMs` arg; 600 while warm); two reused buffers per side (no new arrays per frame).
9. Keep service: started only AFTER the camera gave its first frame; `eyesKeep` lives on channel
   `com.askodox.app/eyes_dual` (`keep` {on, te}); renew = direct call on the running instance; no renewal for 30
   min -> stopForeground + stopSelf; START_NOT_STICKY; startForeground in try/catch -> false; API < 26
   startService; channel `askodox_eyes_keep` IMPORTANCE_LOW; PendingIntent FLAG_IMMUTABLE; wake lock
   `setReferenceCounted(false)`; Wi-Fi lock LOW_LATENCY on 29+, HIGH_PERF below (best effort only);
   MainActivity.onDestroy stops it; `_stop()` / `dispose()` stop it in `finally`.
   Screen: keep on -> keepScreenOn false, screenDim true (still dim while the card shows). Fallback -> today.
   Pure `askodoxEyesKeepPlan(result)` decides screen on / dim / line (tested).
10. Silent stop: running with keep, every own-phone side without a picture for 3 min -> one sealed `offline` box
    with `why: 'stopped'` (owner line "... నుండి చూడటం లేదు: ఫోన్ లో ASKODOX తెరవండి"), at most once an hour.
11. Battery card: reuse `payment_alerts` `status`.`batteryUnrestricted`, `openBatterySettings`,
    `hasAutostartSettings`, `openAutostartSettings`. yes / no (7 days, prefs `askodox.eyes.batteryAsk.v1`) / stop
    (never on this phone).
12. Leaving the page stops watching: the run card says "ఈ page తెరిచే ఉంచండి, screen ఆఫ్ అయినా పర్వాలేదు. Recent apps
    నుండి ASKODOX ని తీసేయకండి."
13. Builds: never cherry-picked to old releases; ships only in the new release. `FOREGROUND_SERVICE_CAMERA` added to
    `tool/apk_audit/audit.py` SPECIAL. Play Console declaration text in the hand-over.

## 7. Build notes (2026-12-11)

- Point 8 of section 6 (two reused buffers per side) is not built: each copy still makes a new array, because a reused buffer could be read half-written by the next picture. Garbage stays small at 3 pictures a second; revisit only if a phone test shows pauses.
- Not phone-tested: MIUI / ColorOS per-app battery savers and autostart pages are not handled beyond Android's own battery limit card.
