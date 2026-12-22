# Event clips for cameras that do not record (owner 2026-12-22, "అవును, కట్టు")

## 0. The ask
Owner: an AI look every ~10 s keeps cost low, but a camera with NO 24/7 recording (this phone's own camera, old phones
used as cameras, IP cameras with no SD card / NVR) loses what happened between two looks. With a DVR the owner opens the
recording at the event's time; without one there is nothing to open. Approved design (picture + 5 points):
1. The ASKODOX phone keeps the last ~20 s of each such camera in memory; older pictures drop off by themselves.
2. Every look is checked on the phone for free (movement / people / stock change) -- no AI cost.
3. On a change: save a short EVENT CLIP = ~10 s before + ~10 s after; only then ONE photo goes to the AI.
4. IP camera with no storage: the ASKODOX phone pulls its pictures and does the same; the camera's own ONVIF motion
   event is a trigger too.
5. Quiet time: one small picture every 2 s kept on the phone 2 days, so gaps can be scrubbed fast.
DVRs / NVRs record 24/7 themselves: left as they are. Alerts only inside ASKODOX. Answers only అవును / సరిచెయ్యి / కాదు.

## 1. What exists (build on it, never duplicate)
- `eyes_runner.dart`: 600 ms loop; phone cameras (0 back, 20 front, 21+ old phones) looked at EVERY tick, DVR / ONVIF /
  RTSP cameras one per tick by `AskodoxEyesBudget`. Movement = blobs vs a slow background (`_CamState.lastMove`).
  This is point 2 already (free, on the phone).
- `eyes_source.dart` `AskodoxEyesSources`: `motionAt[cam]` = grid movement for phone cams / old phones / RTSP grey looks,
  plus ONVIF events (`AskodoxOnvifEvents` -> `sources.motionAt`). `colorPicture(cam)` = small colour JPEG, phone cams
  + old phones only.
- `eyes_recorder.dart` `AskodoxEyesRecorder`: the MAIN phone records phone cameras only, 1 picture/s while moving
  (motion < 5 s old), 1/min when still; `recordDays` (0/1/2/3/7, default 2), cap = half free space 300 MB..8 GB,
  oldest hour first, `squeezedAt` line. `eyes_recordings.dart` plays an hour back (1x/4x/16x, drag).
- Server `camera_eyes.py`: device-only calls (`X-Eyes-Device`), `ask` = one AI Credits `photo_read` per scale crop,
  released when unread; daily caps per shop in `camera_eye_usage`; `no_guess` plans (health / education) never send a
  picture to an AI. `askodoxEyesBlurForGuess` pixelates faces on the phone (null = nothing leaves).

Gaps vs the ask: (a) no pre-roll -- a change after a still minute has only the 1-minute picture before it; (b) quiet
time 1 picture / minute, not 2 s; (c) IP cameras with no storage are never recorded; (d) no event clip, no event list,
no AI look tied to an event.

## 2. Which cameras are recorded on this phone (`askodoxEyesRecordHere`)
- Phone cams (0, 20, 21+): always (as today).
- DVR channels 1..16 (ISAPI / CGI): never -- the DVR records.
- ONVIF (1000+100*i+ch): a device that reports MORE than one channel (`chans.length > 1`) is an NVR -> no; a single
  channel camera -> yes by default.
- RTSP (1800+64*i+ch): source whose brand is a `recorder` or with channels > 1 -> no; single camera -> yes.
- The owner can change it per camera: `AskodoxEyesCam.recordHere` (`'' `= the guess above, `'yes'`, `'no'`), saved with
  the camera (json key `record_here`, old saves = '').
- Run card, once per phone while at least one IP camera is guessed "record here" and not answered
  (prefs `askodox.eyes.recordHereAsk.v1`): "<names>: SD కార్డ్ / DVR లేదు అనుకుని ఈ ఫోన్‌లో రికార్డ్ చేస్తున్నాను."
  అవును = keep (answered); సరిచెయ్యి = per-camera chips "ఈ ఫోన్‌లో రికార్డ్" on/off for each IP camera (real edit);
  కాదు = all IP cameras not recorded here (`recordHere: 'no'` on each).
- `AskodoxEyesSources.colorPicture` gains ONVIF (`onvif[i].picture(ch, sub: true)`) and RTSP (`rtsp.picture(cam)`,
  kept cameras only) so the recorder can fetch them. A JPEG wider than 480 px is NOT re-encoded on the phone (CPU);
  sub streams are small already.

## 3. Pre-roll + event clips (`eyes_clips.dart`, new, pure where it can be)
- `AskodoxEyesClipMaker` lives INSIDE the recorder (one fetcher; never a second loop fetching the same camera).
  Recorder tick becomes 500 ms. Per camera the recorder fetches:
  - pre-roll cameras: every `askodoxEyesPreRollGap` (500 ms normal, 1 s warm / low battery, none hot or battery < 15 %
    not charging) -> kept in a ring of the last 20 s (`AskodoxEyesRing`, by time, never by count);
  - disk: moving (motion < 5 s) 1/s, quiet every 2 s (was 1/min). A disk picture reuses the newest ring picture
    when it is < 500 ms old (no second fetch).
- Pre-roll cameras (memory): own phone cams first, then the recorded cams with the highest `askodoxEyesCamWeight`, up to
  `askodoxEyesPreRollMax(liveCams)` = 2 (2 GB phone, liveCams <= 1) / 4 / 8 (liveCams >= 4). Other recorded cams have
  no ring: their clip's "before" part is the disk pictures of the last 10 s (2 s apart).
- Trigger (per camera): `moved(cam)` = newest of `sources.motionAt[cam]` (grid / ONVIF event) and
  `runner.movedAt(cam)` (new public getter over `_CamState.lastMove`). A clip OPENS when movement is newer than the
  camera's last clip end and the camera was quiet >= 10 s before it (else the open clip is extended).
- Clip = ring pictures from `start - 10 s` (or disk pictures) + every fetched picture until 10 s after the LAST
  movement; at most 60 s (then it closes and a new one may open after the quiet rule). At most 1 open clip per camera.
- Written to `<noBackup>/askodox_eyes_clips/<cam>/<day>/<HHMMSS>/NNN_<ms>.jpg` + `clip.json`
  {cam, start, end, trigger: 'move'|'event', people (on-phone AI peak, optional), label: {te, en}, ai: 'yes'|'no'|
  'off'|'cap'|'low'|'skip'}. Separate folder from the hour recording (the recorder's trim parses its tree).
- Storage: clips may use a quarter of the record cap (recorder keeps three quarters); same `recordDays`; trim = days
  older first, then oldest clip; `squeezedAt` -> one run-card line. `recordDays == 0` = no recording AND no clips.
- Heat / battery: health read once a minute (`deviceHealth`, existing); hot (heat 2) -> no ring, disk quiet gap 4 s;
  warm (1) or low battery (< 25 % not charging) -> ring 1 s; < 15 % not charging -> no ring. One run-card line while
  backing off: "ఫోన్ వేడిగా ఉంది: ఈవెంట్ క్లిప్ తక్కువ ఫోటోలతో".

## 4. One AI look per clip (point 3)
- When a clip has run 2 s, the picture closest to start+2 s is the clip's AI picture (the change in progress).
- Sent only when ALL hold: AI looks on for this phone (§4.1), plan not `no_guess`, faces blurred OK
  (`askodoxEyesBlurForGuess`; null = nothing sent, ai 'skip'), last AI look of this camera >= 10 s ago (never more than
  the old 10 s plan), phone not hot.
- Server `POST .../camera-eyes/event-look` {data, mime, place} -- device only, `no_guess` 403, credits reserve
  `photo_read` (402 AI_CREDITS_LOW -> ai 'low', phone stops asking until next IST day), `_use(..., "events")` cap
  `EVENTS_A_SHOP_DAY = 300` (429 -> ai 'cap' till next day), prompt asks for one short neutral line te + en + `kind`
  (person / goods / vehicle / animal / light / nothing), never a person's look / gender / age / identity; empty /
  unreadable answer -> credits released. Picture dropped (never stored). Column `events` added to `camera_eye_usage`
  (ALTER on start when missing).
- No answer / offline -> label stays the phone's own ("కదలిక", or "N మంది" from the people AI when it ran).

### 4.1 Asking once (AI Credits = the owner's money)
Run card, once per phone (prefs `askodox.eyes.eventAi.v1`: 'yes' | 'no' | number = daily limit; '' = not asked):
"ఏదైనా మారినప్పుడు ఒక ఫోటో AI కి పంపి ఏం జరిగిందో రాయనా? ఒక్కో ఈవెంట్‌కి ఒక ఫోటో, AI Credits నుండి."
అవును = on (limit 100 a day on this phone); సరిచెయ్యి = limit chips 20 / 50 / 100 / 300; కాదు = off (clips still saved,
phone label only). Until answered: off. Plans with `no_guess`: card never shown, always off.

## 5. Seeing it (camera page)
- Recordings screen gets two tabs: "ఈవెంట్లు" (default when any clip exists) and "గంటల వారీగా" (today's hour view).
- Event row: time, camera name, label (AI line or phone line), length; tap = play the clip (pictures at their own
  times, 1x / 4x), "ముందు వెనుక చూడు" = open that hour of the hour recording at the clip start.
- Hour playback steps through pictures by their real time gaps (2 s quiet / 1 s moving), fast scrub stays.
- Run card line: "ఈ రోజు ఈవెంట్లు: N" with the newest label.
- Nothing leaves the phone except the one blurred AI picture per clip (dropped by the server). No push per event (the
  night guard keeps its own alarms).

## 6. Every business / every phone
- Not tied to a kit: any camera place. 2 GB phones: 2 ring cams, 1 s gap when warm. Many old phones: ring only for the
  top weights, the rest use 2 s disk pictures as "before".
- te / en words via `askodoxWords`; other languages through the app-words service.

## 7. Release
Dart + server only -> Shorebird patch on 1.0.0+2016 from `claude/patch-2016-p1` (cherry-pick). No new icon (reuse
icons the release draws). Registry entry `camera_eyes_event_clips`. Not phone-tested until the owner tries it.

## 8. Not in this build
Event lines to the owner's OTHER phone (sealed box, text only) -- next if he wants; real MP4 clips (needs native
MediaCodec = new .aab); old phones keeping their own ring (they would need their own recorder).

## V2 -- binding, after 2 fresh reviews (2026-12-22)
Fixed from the reviews (this section wins over 1-8 where they differ):
- Clocks: the recorder never reads the runner's `lastMove` (shifted IST clock). Movement = the recorder's OWN free check
  (24x16 grey grid of each picture it fetches, at most 1/s per camera, `askodoxEyesGridMoved`) or `sources.motionAt`
  (phone grid looks, ONVIF events), both `DateTime.now()`. So cameras the runner never looks at (no line / spot) make
  clips too.
- Busy shop: no "quiet 10 s" rule. A clip closes 10 s after the last movement or at 60 s; movement after a clip's end
  opens the next one at once. AI looks per camera >= 30 s apart (`askodoxEyesEventAiGap`), a missed turn = 'skip'.
- Fetching: no global busy flag; each camera has its own in-flight guard, at most 2 (small phone) / 4 fetches at
  once; tick 500 ms. ONVIF pictures for the runner and the recorder share one request and a 400 ms cache in
  `AskodoxEyesSources` (shared digest sign-in state).
- Sizes: quiet pictures 160 px (ring pictures shrunk on the phone before saving), IP pictures shrunk to 320 px before
  the ring / disk / AI. Ring = `Uint8List`, total memory 16 MB (small phone) / 48 MB.
- Disk: running byte counts; full tree walk every 10 min, or at most once a minute while over the cap. Clips: own
  folder `askodox_eyes_clips` beside the recording, a quarter of the cap, `clip.json` written when the clip OPENS,
  the open clip never trimmed, `AskodoxEyesRecorder.clear()` removes both, the cap counts both.
- IP guess by CHANNEL COUNT, not brand: ONVIF `AskodoxOnvifSource.uris.length == 1`, RTSP `channels.length == 1`; an
  unknown count = not recorded. RTSP only for the cameras this phone keeps open.
- Server: per-kind caps (events 300), `events` column added by `PRAGMA table_info` + ALTER, route copies `ask`
  (device check first, `photo_read` reserve, release on error / empty answer), `no_guess` OR `private_rooms` = 403.
  Credits are the signed-in camera-phone user's (owner's plan first), as for the scale asks.
- Privacy: the AI picture goes through `askodoxTrialMomentPicture` (faces AND writing blurred, 320 wide; null =
  nothing leaves). The setup line "no photos go to ASKODOX" changes when the owner turned event AI on.
- Health: `askodoxEyesHeat` / `askodoxEyesLowBattery` from the existing `deviceHealth` map, refreshed once a minute.
- UI: cards reuse `AskodoxEyesAsk` + `_chip`; tabs are ChoiceChips; no new icons (Shorebird patch safe).

Not fixed, on purpose:
- Release 2016 has no camera foreground service: clips are made only while camera eyes runs with the screen on (dimmed)
  -- the same as all camera eyes on that release.
- The event-AI answer lives in this phone's prefs per business (a reinstall asks again).
- DVRs with no / a dead hard disk are still treated as recording (needs an ISAPI HDD check -- next).
- Event lines on the owner's OTHER phone (text in a sealed box) -- next if the owner wants.
- Clip pictures duplicate some hour pictures (simple and safe; the clip quarter of the space covers it).
