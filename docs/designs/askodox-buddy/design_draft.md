# ASKODOX Buddy (నా బొమ్మ) -- design draft

Brief: `concepts_brief.md`. Owner 2026-12-12. Target: Dart + backend only = Shorebird patch (no android/, no pubspec,
no new asset, no new Icons glyph: only icons already used in the release).

## 1. Characters and pictures
| id | default name (te / en / hi) | voice pitch fun / shop / kids | foods (3 chips) |
|---|---|---|---|
| chick | చిట్టి / Chitti / चिट्टी | 1.60 / 1.30 / 1.45 | గింజలు, పుచ్చకాయ, మొక్కజొన్న |
| calf | బుజ్జి / Bujji / बुज्जी | 1.25 / 1.12 / 1.20 | పచ్చగడ్డి, పాలు, అరటిపండు |
| puppy | బంటి / Banti / बंटी | 1.40 / 1.18 / 1.30 | బిస్కెట్, పాలు, అన్నం |
| elephant | గజ్జు / Gajju / गज्जू | 0.85 / 0.92 / 0.90 | అరటిపండు, చెరకు, పుచ్చకాయ |

The person may rename it (max 16 letters, trimmed; empty = default). Six poses per animal: idle, talk, eat, laugh,
sleepy, cheer -> 24 files `buddy-<id>-<pose>-v1.webp` (512 px square, cream background #FEFDF8, ~13 KB each, 310 KB
total), made with the owner's ElevenLabs flow from the owner-picked 3D-animal sheets, ORIGINAL characters.
Served by `/api/app-files/<name>` (fixed list, image/webp, 30-day cache). The phone downloads only the picked
animal's 6 files (all 4 idle files for the picker) into app-support `askodox_buddy/`, keeps them, and shows the
animal's emoji (🐥 🐮 🐶 🐘) inside a cream circle until a file is there. A changed picture = new `-v2` name.

## 2. Backend `/api/buddy/*` (signed in, `_authenticated_app_user`)
- `POST /api/buddy/voice` `{audio_b64 (m4a/aac/ogg/wav <= 600 KB), mime, character, mode}` -> `{audio_b64 (mp3),
  levels: [0..1 every 60 ms], seconds}`. ffmpeg `asetrate=44100*p,aresample=44100,atempo=1/p` (pitch up, same speed),
  max 8 s. The audio is processed in a temp dir and deleted; nothing is kept or transcribed. Rate: 30 / minute,
  300 / day per user. Too short / silent / bad file -> 422 `{"code": "NO_VOICE"}`.
- `GET /api/buddy/line/{character}/{mode}/{line_id}?lang=te|en|hi` -> mp3 + `X-ASKODOX-Buddy-Levels` header
  (comma list). Only FIXED lines from `buddy.LINES` (hello, full, yum, giggle1..3, enough, morning, cheer, rest,
  bye) -- no free text reaches the voice engine. ElevenLabs `keep=True, model_override=KEEP_MODEL` (recorded once
  for everyone), then the same pitch; pitched mp3 cached on disk next to tts_cache keyed by sha256(line, lang,
  character, mode, voice id). No voice engine -> 503; the phone then shows the line as a bubble only (no phone TTS:
  a funny line in a plain phone voice is worse than silence). Rate 60 / minute.
- `POST /api/buddy/video` `{audio_b64, mime, character, mode, band (<= 40 chars, shop mode only), lang}` -> `{video_b64
  (mp4 720x1280, <= 15 s, H.264 + AAC, faststart), seconds}`. Frames: cream background, the character big in the
  middle, idle / talk picked per 60 ms level (mouth moves with the words), small bounce, name at the top, optional
  shop band, small "ASKODOX" at the bottom. Rendered under the shared `_RENDER` lock (one ffmpeg job at a time).
  Not kept (made in a temp dir, returned, deleted). Rate 6 / 10 minutes, 30 / day. Free: no AI model is called, only
  ffmpeg on our server (~2-4 s CPU per video).
- Pictures for the video come from the same app_files webp files.

## 3. Page `/me/buddy` (`AskodoxBuddyScreen`)
Top: the character on a cream stage (~55% of the height, scales on small phones), its name, a belly bar.
Mode chips: సరదా / షాప్ / పిల్లలు (default సరదా; shop owners default షాప్).
Bottom buttons (above the eye bar, never inside it): మాట్లాడు, తినిపించు, గిలిగింత, వీడియో చెయ్.
- మాట్లాడు: mic on (`askodoxFreeMicForRecording`, `startVoiceRecording`), the character leans in ("చెప్పు, వింటున్నా"
  bubble), stops itself after 1.2 s quiet or 8 s (or ఆపు), sends to `/voice`, plays the funny clip with the talk /
  idle pose following the levels by the player's real position (`replyAudioProgress`). Offline: bubble "నెట్
  లేదు" and no sound. Mic denied: one line with "మళ్ళీ ప్రయత్నించు".
- తినిపించు: 3 food chips (emoji + word). Tap = eat pose 1.2 s, belly +25 (max 100), "యమ్మీ!" line. At 100: sleepy-
  full pose and "కడుపు నిండింది, తర్వాత!" -- chips disabled until the belly drops below 80. The belly falls 4 per hour
  of real time, never below 20 (it never "starves", no sad face, no notification about hunger).
- గిలిగింత: button or tapping the character. Taps within 2 s escalate giggle1 -> giggle2 -> giggle3 (laugh pose);
  after 6 quick taps "చాలు చాలు!" and a 5 s rest.
- వీడియో చెయ్: card "నీ మాటను 10 సెకన్ల వీడియో చేయనా?" అవును / కాదు. అవును -> record (same mic, max 10 s) -> "వీడియో
  తయారవుతోంది" -> preview (the made mp4 plays inside the page with `video_player`, already in the app) -> "WhatsApp స్టేటస్‌లో పెట్టనా?"
  అవును / కాదు / ఆపు. అవును -> `shareFile` (cache dir, video/mp4, packages [com.whatsapp, com.whatsapp.w4b]) and the
  line "WhatsApp లో 'My status' ఎంచుకోండి". కాదు -> "ఫోన్‌లో ఉంచనా?" is NOT offered (no gallery write without native
  work); the file is deleted when the page closes. Kids mode: no share step at all, the video only plays.
- Every card ends with అవును / కాదు / ఆపు; nothing is posted by itself.
- Kids mode: after 20 minutes of play in one sitting the character yawns: "చాలా ఆడాం, కళ్ళకి విశ్రాంతి ఇద్దాం" with
  సరే (closes the page) / ఇంకా 5 నిమిషాలు (once).
- Rename: tap the name -> small text field + అవును / కాదు. Change animal: "వేరే బొమ్మ" opens the picker sheet.
- Status line under the stage tells what is happening ("వింటున్నా", "నవ్వుతున్నా", "తయారవుతోంది") so it is told, shown
  and done.

## 4. Chat-page corner face + payment cheer
`AskodoxBuddyCorner`: 34 px circle with the idle picture, in the app header right before the new-chat button, only
on the chat tab (`shell.currentIndex == 0`) and only after a buddy is picked. Tap -> `/me/buddy`.
Payment cheer: on app resume and every 60 s while the chat tab is visible, read
`askodoxPaymentAlertsBridgeProvider.localEvents()` (never touch `onEvent`, which the payment page owns). A new money-
in event = direction 'in', positive amount, not test / excluded / suspect_sender / moved_to_shop / due, at_ms within
5 minutes and newer than the last cheered at_ms (kept in prefs; first run only records the newest without cheering).
Then the face shows the cheer picture for 4 s with a bubble "₹500 వచ్చాయి!" (amount in the person's language
digits as the payment page shows it). NO voice: one payment = one voice, the payment voice already spoke.

## 5. Picker, Profile, morning hello
- Picker sheet "నీ బొమ్మను ఎంచుకో": 4 idle pictures with names; tap one -> it says hello (line) and "ఇదేనా?"
  అవును / కాదు. Shown ONCE, on the chat page, the first time it opens after sign-in on a phone with no buddy;
  "వద్దు" closes it for good (Profile row still opens the page).
- Profile -> Everyday section row "నా బొమ్మ" (id `buddy`) -> `/me/buddy`; Money home buyer launch tile `b.buddy`.
- Morning hello: on the first open of the chat page after 5 am each day, if a buddy is picked and the person did not
  turn hellos off, the corner face shows a small card under the header: "శుభోదయం! చిట్టికి తినిపిస్తావా?" అవును (opens
  the page with the food chips up) / కాదు (hides for today) / ఆపు (no more morning hellos; Profile row brings back).
  No push notification, no sound.

## 6. Chat, help, notices, registry
- `chat_actions` catalog `buddy` -> `/me/buddy` ("talking 3D animal friend: talk and it repeats in a funny voice, feed,
  tickle, make a short video for WhatsApp status, cheers on payments"), in PHASE1_KEYS.
- `app_facts` entry `buddy` (what it does and does NOT do). `data_notices` `buddy`: "Talking friend: your voice is
  changed and sent back, never kept; a made video is not kept on our server."
- `screen_help` `/me/buddy`; `askodoxNoBrandRoutes` gets `^/me/buddy`; `docs/approved_features.json` `askodox_buddy`.

## 7. Safety
- No conversation with the character beyond the fixed lines (no AI chat, no strangers), suitable for under-18 users.
- Recordings and videos are never kept on the server and never transcribed.
- Share only after అవును, and only to apps the person picks; kids mode cannot share.
- No hunger guilt, no streaks, no "come back" notifications, no in-app buying.

## 8. Cost per use
Voice change and video = ffmpeg CPU only (no paid AI). Fixed lines = ElevenLabs ONCE per line x language x animal x
mode (13 x 3 x 4 x 3 = 468 lines max, all short), then cached forever. Pictures = one-time ElevenLabs flow cost
(already spent: 4 sheets).

## 9. Ship
Dart + backend only -> Shorebird patch + Railway deploy; no new .aab. Not phone tested.

## 10. Tests
- Dart: `test/features/buddy/buddy_logic_test.dart` (names, rename limits, belly rise / fall / floor / full lock,
  tickle escalation, payment-cheer filter, morning-hello day rule, kids rest timer, level -> pose at a position,
  file names) and a widget test that the page shows the four buttons and the yes / no card.
- Backend: `tests/test_buddy.py` (pitch keeps length within 10%, levels length, NO_VOICE on silence, line ids fixed /
  unknown line 404, video is mp4 under 15 s, band only in shop mode, rate limit bucket names, app_files serves the
  24 webp files).

## 11. Not in this version
Real 3D model / rotation (pictures with poses only), lip shapes beyond open / closed, saving the video to the gallery,
characters in other chats, a voice for payments.

## 12. Review fixes (2 fresh reviewers, 2026-12-12) -- built this way

1. Pitch: the phone records 16 kHz mono AAC, so the filter resamples to 44.1 kHz FIRST
   (`aresample=44100,asetrate=44100*p,aresample=44100,atempo=1/p`); tested with a 16 kHz m4a (length kept).
2. Uploads: m4a only (`ftyp` checked), ffmpeg `-protocol_whitelist file -f mov`, subprocess timeouts.
3. Pictures: 24 transparent WebP files (cream cut out), `.webp` served, `BUDDY_FILES` in `app_files.py`.
4. Names: "Chitti" (film robot) and "Bujji" (film car) dropped. Defaults: Tittu (chick), Golu (calf), Banti (puppy),
   Gajju (elephant); the person can rename. A test keeps famous names out.
5. Video: own render gate (2 at a time, 15 s wait, else 503 BUSY), never the reel machine's lock; 3 still frames joined
   with the ffmpeg concat list, 540x960 H.264 yuv420p main + AAC, faststart. Poses are not pixel-aligned, so talking =
   the talk pose with a gentle squash / stretch by level (app and video), never a picture swap every 60 ms.
6. Daily caps live in the database (`buddy_uses`, India day), per-minute limits per user; a refused call gives the
   use back; `buddy_uses` rows go with account deletion.
7. Shop band = the shop's own name read on the server after a member check (no client text). The friend's name on a
   video is cleaned (digits, links, bad words -> default name) and never spoken.
8. Kids mode never shows the share step; leaving Kids mode asks "is a grown-up choosing this?" (yes / no). This is a
   speed bump, not a lock.
9. Payment cheer filter uses the real event fields (`direction`, `amount_paise`, `at_ms`, `excluded`, `doubt`, `kind`,
   `test`, `from_summary`, `moved_to_shop`); read on resume + every 5 min, the first look only records; no voice.
10. `/me/buddy` is in `askodoxEarlyAccessOpen`; not in `askodoxNoBrandRoutes`.
11. `askodox.buddy.v1` is in `askodoxAccountScopedKeys`.
12. Recording file deleted on the phone after upload; the video lives in the temp folder, removed when closed / on
    "no" / on the next page open.
13. Own endpointer (0.25 s speech counts, 1.2 s quiet, 8 s max) so a child's short "hi" is heard.
14. The page stops the chat's reply voice on open, stops its own voice on pause / close; eye bar yes / no / stop answers
    the card on screen (`AskodoxEyeBarWords.take` only while a card is up).
15. Picker: no sheet ever opens by itself. Before a pick the header corner is a 🐣 that opens the picker; "No thanks"
    hides it. Corner gets a matching gap on the left on phones >= 360 dp.
16. Icons: only `edit_rounded`, `swap_horiz_rounded`, `pets_outlined` (all drawn by releases 1990 / 2011 / 2012); foods
    and buttons are emoji text.
17. Languages: te / en / hi voice and words; every other language hears and reads English (the server's translate-once
    could add more later).
