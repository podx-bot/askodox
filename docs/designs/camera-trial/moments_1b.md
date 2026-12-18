# Camera trial slice 1b: moment pictures in the report (owner 2026-12-18, board 34)

Owner 08:01: "read everything for 2-3 days, then give a detailed report with pictures and graphs". Slice 1a shipped
graphs, findings, estimate and setup plan (PR #1042). This slice adds the PICTURES, under the binding rules of
`design_draft.md` sections 2, 6 and 14.9. Where this file and 14.9 differ, the stricter one wins.

## 1. Rules (binding)

1. Only while the shop's trial is `watching`, and only for a trial the owner or manager said yes to (existing consent).
2. No face identification. Faces are pixelated ON THE SHOP PHONE (`askodoxEyesBlurForGuess`, ML Kit face DETECTION,
   no recognition) BEFORE anything leaves it; if the face check fails, nothing is sent. Then the WHOLE picture is made
   coarse: resized to 320 px wide, JPEG quality 70. People are shapes, not portraits.
3. Never from: a counter camera (role `counter`: a card PIN pad, cash, a customer's phone may be in view), a shop whose
   camera-eyes plan says `private_rooms` (salon, clothing, flows 9) or `no_guess` (health, education, flows 7), and
   never a counter-camera hand-over photo (those go only to `counter_camera`, never here).
4. The server asks for a picture; the phone never sends one on its own. The read answer carries
   `trial_moment = {token, reason}`. The token: random 32 hex, one use, 10 minutes, tied to business + camera.
5. The moment upload: token consumed and cap checked in ONE transaction (`UPDATE ... WHERE used = 0 AND expires > now`,
   then `INSERT ... SELECT ... WHERE (SELECT COUNT(*)) < 8`). Body cap 400 KB after base64 decode; must start with the
   JPEG marker and open with Pillow as JPEG, width <= 360 (else refused: the phone did not coarsen it).
6. At most 8 pictures per trial, at most 2 per camera, at most 1 per camera per hour.
7. Reasons (data, words te / en): `peak` = the most people this camera saw today so far (>= 2 people, higher than its
   earlier peak today); `rack_empty` = a rack turned empty on this camera (it was not empty in the reading before).
   Nothing else. The words never blame and never name anyone.
8. Who sees: owner and managers only (the same `_boss` check as the report). Staff and the camera phone cannot list or
   open them.
9. Delete: on no / stop (with the rest the trial added), and 30 days after the trial ENDS whatever the answer (yes too).
   Moments of a trial never go into the summary kept after no / stop.
10. Cost: no new AI call. The picture is the one the shop phone already read for numbers.
11. Data notice `camera_trial` updated: up to 8 face-blurred, coarse pictures, owner / manager only, deleted on no /
    stop and 30 days after the trial.

## 2. Phone-only shops

A shop that uses only its own phone camera (camera eyes, no DVR reading) keeps numbers only: camera eyes never sends
a whole picture to the server, and this slice does not change that. The report says so in one line
("ఈ ఫోన్ కెమెరా ఫోటోలు పంపదు, లెక్కలు మాత్రమే"). A spare phone used as a camera through Shop cameras (snapshot read)
does give moments like a DVR.

## 3. Server

* `camera_trial.py`: tables `camera_trial_moment_tokens(token PK, business_id, cam_no, reason, expires_at, used)` and
  `camera_trial_moments(id PK, business_id, cam_no, reason, at, jpeg BLOB)`.
  `moment_ask(business_id, cam_no, role, reading, before)` -> `{token, reason}` or None.
  `moment_put(business_id, user, token, jpeg)` (any shop member: the camera phone; the token is the proof).
  `moments(business_id)` for the report (base64 data, reason words, camera, time). Report gets `moments` and
  `moments_note`. `_forget` deletes moments + tokens; `tick` deletes moments 30 days after `ends_at`.
* `routes/shop_cameras.py read_picture`: after a successful read, `trial_moment` is added from `moment_ask` (errors
  never break the read).
* `routes/camera_trial.py`: `POST .../camera-trial/moment {token, data}`.

## 4. App (Dart only, Shorebird patch on 2016)

* `shop_cameras_screen.dart _send`: when the answer has `trial_moment`, the SAME bytes go through
  `askodoxTrialMomentPicture` (face blur -> 320 px -> q70; null = nothing sent) and `cameraTrialMoment` posts it. Any
  failure is silent (the reading already worked).
* `camera_trial_screen.dart`: a "ఫోటోలు" card in the report: up to 8 small pictures with reason + camera + time, and
  the line that faces are blurred and they are deleted after 30 days. Phone-only line when no DVR camera joined.

## 5. Not in this slice

Video clips, pictures of fights / smoke / spills, a picture in a push, pictures after the trial (camera jobs stay
picture-free).

## 6. Review (2 fresh reviewers, 2026-12-18) -- decisions (BINDING, wins over sections 1-5)

Privacy:
1. Every token and picture carries the trial's tag (`consent_at`). The upload checks, in ONE transaction: token unused,
   not expired, same business, same user who made the read, trial still `watching` with the same tag. A new consent,
   no or stop deletes all old pictures and tokens. A sweep in `tick` deletes, in ANY trial state, pictures whose tag is
   not the trial's current tag, pictures 30 days after the trial's end, and any picture older than 34 days. Deletes run
   with `PRAGMA secure_delete = ON`.
2. Fail closed on kind: pictures only for an ALLOW-LIST of kinds (`MOMENT_KINDS`: kirana, supermarket, wholesale,
   vegetables, bakery, meat_fish, hardware, stationery, electronics, repair, restaurant) AND only when the plan says
   neither `private_rooms` nor `no_guess`. `general` (unknown kind), pharmacy, salon, clothing, jewellery and any
   health / education / private shop get none. Any error = no picture. Checked again at upload.
3. Only automatic DVR / spare-phone rounds (`trigger` timer or motion). A hand photo (`_photoNow`) sends
   `trigger: manual` and never gets a token.
4. The token holds a 64-bit fingerprint (dHash) of the read picture. The upload must match it (Hamming distance <= 14),
   so only the same scene can be sent. The server re-encodes with Pillow (drops EXIF / GPS / comments); width <= 360,
   height <= 480, at most 80 KB.
5. On the phone, before sending: faces pixelated, then EVERY block of text found by ML Kit text recognition pixelated
   (screens, PIN pads, bills, ID cards, number plates), then 320 px wide, JPEG q70. If either check fails, nothing is
   sent. Counter cameras stay excluded.
6. No server face check (no OpenCV in the backend); the data notice says the phone blurs faces by itself and can
   rarely miss one.
7. Pictures are never inside the report JSON (chat / pins can open the report page): the report lists ids and words
   only; each picture comes from `GET .../camera-trial/moment/{id}` (owner / manager only).
8. Data notice `camera_trial` rewritten (section 1.11 + "faces and writing blurred on the shop phone, can rarely miss
   one; none from counter, private, health or education cameras; tell your staff").

Usefulness:
9. Spread: at most `ceil(8 / trial days)` pictures per IST day; per camera per day at most one picture per reason. A
   higher `peak` on the same camera and day REPLACES that picture (no new slot). Reasons: `peak` (>= 2 people, more
   than this camera's best today), `rack_empty` (the reading before said full or half), `counter_alone` (a door / other
   camera says the counter is unstaffed while >= 2 people are seen).
10. At ask time, unused unexpired tokens count toward the caps, and all caps are checked again at upload inside the same
    transaction. Camera number and reason come from the token, never from the phone. Days are IST days from `at`.
11. `read_picture` adds `trial_moment` on BOTH return paths (free trial read and paid read).
12. The report screen shows: camera name, the number behind each picture (people / rack), IST time, "N of 8", tap to
    enlarge, the delete date, and the real reason when there are none (phone camera only, only counter cameras, a kind
    that never gets pictures, nothing notable yet).
13. Phone-only shops: still numbers only (camera eyes never sends whole pictures). Later idea, NOT built: the camera
    phone keeps up to 8 blurred moments inside its sealed day box, opened only on the owner's phone.
