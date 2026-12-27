# Live camera (owner ask 2026-12-27, `owner_ask.md`)

Facts under this draft come from four readers + one critic over the code at e03aac01 (nothing was run on a phone).
Rule for every part: Dart + server only = a patch on 1.0.0+2018, seen first by staff numbers only (`askodoxEarlyAccessFull`),
a demo on the owner's phone, his ok, then everybody. Every kind of shop, never chicken-shop code: places, jobs and questions are data.

## 1. The parts, in the order they are built

| Part | His points | What he sees on his phone | Needs |
|---|---|---|---|
| P1 Live look | 1, 3 | the picture live, boxes with names round people and things, "this is the scale, right?", "I cannot see the digits, come closer" | patch |
| P2 The order as it goes | 2 | one phone at his scale: "weighing", the weight, "weighed", "money came / bill made", "order over" | patch + his scale read at 0.000 |
| P3 After a video | 6 | "what do you want from here, which alert?" -- only alerts that can really ring | patch |
| P4 Cameras linked | 4 | he says "this phone the scale, the old phone the cash box, the back one the cutting"; one sale told by all | patch; count of birds cut: see 6 |
| P5 One camera agent | 5 | one card and one voice over all cameras, answers "what happened so far?", tells when a camera stopped | patch; with the SCREEN OFF only with a new Play file |

P1 is written here so that it can be built from this file alone. P2-P5 fix the shape so that P1 does not have to be thrown away;
each gets its own binding section after the owner saw the part before it.

## 2. What exists and is used (never a second copy)
- Recording page `/pos/:id/unload-live?look=1` (`lib/features/yield/unload_live.dart`): bright preview with the right fit, the
  person detector already running every 3 s (boxes thrown away), then "what happened in this video". It is opened from step 1 of the
  one camera page. **P1 lives on this page.** No new button, no new page.
- Detector `AskodoxAiVision.instance.detect` (80 things; person, knife, bird, bottle, bowl, fridge ... NOT scale, cash box, money,
  cut meat). Boxes are 0..1 shares of the upright picture. On the phone, free.
- Digits `AskodoxEyesDisplayReader.read` (on the phone, free). Dark / shaking `askodoxEyesStandHint` (free).
- Server looks: `CameraEyes._ask` (one model, cost book, caps), `camera_view.moves` (which way to move: code decides from the box).
- Places and their names: `PLACES` in `camera_eyes.py`; spots on a camera `AskodoxEyesSpot`.
- Fixed spoken lines fetched once and kept: the pattern of `ai_voice.dart`.

## 3. Repairs that come first (inside P1 / P2, each with a test that fails today)
- R1 (P2) an EMPTY scale: `askodoxScaleValue` answers "nothing" for 0.000, so "the pan is empty again" is never seen, a sale is written
  only when watching ends, and two crates of the same weight count once. New: a clean zero is 0, unreadable stays "nothing".
- R2 (P1) pictures sent to the AI from the phone's own camera are GREY. New looks send colour.
- R3 (P1) `_analyze_claude_many` never says that the model need not think: every camera look pays and waits for thinking. Same switch-off
  with the 400 fallback as the chat photo reader.
- R4 (P1) the camera phone page promises "I keep watching with the screen off". On the Play build that is false (the service is taken
  out of the file). The words follow what the phone really can do.
- R5 (P5) the smoke / night-person alarm uses a key that the ordinary "notices" switch silences.

## 4. P1 -- the live look (binding for the build)

### 4.1 What happens, step by step (one phone, held or on a stand)
1. Step 1 of the camera page: the link "I take a video now, look and tell me" becomes "Show me live now" / "ఇప్పుడే లైవ్‌గా చూపిస్తాను".
2. The page opens and LOOKS AT ONCE, without recording. Full-width picture; under it one line (what I see now) and the record button.
3. BOXES: round every person ("మనిషి"), round the other things the phone knows with a score of 0.5 or more, by their Telugu / English
   name; a thin ring with "కదలిక" round something that moves and has no name. Boxes follow by themselves (see 4.3).
4. The picture is still for 2 seconds -> ONE server look names what the phone cannot: the places this kind of shop works with (scale,
   cash box, counter, cutting place, goods ...) with a box each, and up to 6 other things worth naming.
5. ONE QUESTION AT A TIME, spoken and written, with the box lit: "ఇది కాటానే కదా?" / "This is the scale, right?"
   - అవును: the box keeps its name in gold ("the place you showed"), kept on this phone for this shop.
   - సరిచెయ్యి: names as chips (the shop's places) + "tap the right place on the picture" (two taps = the box). Then it is kept.
   - కాదు: the box goes, not asked again in this look.
   At most 4 questions in one look, in the order of the shop's own jobs (scale, cash box, counter, cutting place). Never a question
   about a person.
6. NOT SEEN: a place the shop works with and that was not found, or was found far / dark / blurred / half hidden: said ONCE, with
   what to do: "కాటా దూరంగా ఉంది. కొంచెం దగ్గరగా రండి." / "ఇక్కడ చీకటిగా ఉంది. లైట్ వేయండి." / "అంకెలు మసకగా ఉన్నాయి ..." . The direction comes from
   `camera_view.moves` (code). When the picture was moved and is still again it looks again by itself.
   After the second time still not good: "ఇంకో పాత ఫోన్ అక్కడ పెడదామా?" yes = the old-phone page that exists, change = "I try again",
   no = quiet about that place for this look.
7. The scale was confirmed and its digits have a box: the phone reads them itself about once a second and writes the number beside
   the box. It is SHOWN, never spoken in P1, never a bill.
8. Record works as today. While recording the boxes stay. After it, the story of the video as today.

### 4.2 What is said aloud
The owner asked for it ("say it"), so this ONE page is the written exception to "nothing speaks by itself" (`eye-bar.md` gets one line).
Fixed lines only (questions + what-to-do lines, about 30, fetched once and kept). A round "voice" chip on the picture turns it off and is
remembered; X / కాదు / any answer / leaving the page silences at once. Never while recording (the voice would be in his video) and never the
same line twice in one look. Names of other things are only written. If the net is gone the page still works: boxes from the phone,
no names from the server, one written line says so.

### 4.3 The live loop (Dart, `lib/features/camera_live/`)
- `live_boxes.dart` (pure): `AskodoxLiveTrack` = boxes joined from look to look by overlap and label (keeps an id, moves half way to the new
  place, disappears after 2 misses); `askodoxLiveNames` label -> te / en for the things worth showing (a thing without a Telugu name is
  not drawn); which boxes are drawn when there are many (people first, then named places, at most 12).
- `live_painter.dart`: one shared painter (name plate, colour per kind: person / thing / place asked / place confirmed / movement);
  repainted by a `ValueNotifier`, never by rebuilding the page. The Camera AI page uses the same painter afterwards.
- Frames: `startImageStream` as soon as the camera is open; `startVideoRecording(onAvailable:)` while recording; the stream again after it.
  One detector run at a time, a pause of 200 ms after each, `askodoxAiBackOff` for heat / low battery (3x slower, very hot = pause and say so).
  Phones without the AI runtime: movement rings and the server's names still work; one line says that people are not boxed on this phone.
- The overlay sits INSIDE the same fitted box as the preview, so a box can never drift from the picture. The page is held upright
  (portrait) while it is open.
- "Still" and "moved": the 48 x 32 grey grid that is made anyway. More than 45 % of the cells different from the grid of the last server look for
  2 s = another view: the place boxes are hidden (never drawn in the wrong place) and it looks again when still.
  Kept places come back only when the picture is the same view again (grid compare); a held phone simply asks the server again.
- Server looks: at most 6 in one opening of the page, at least 6 s apart, 80 a shop a day.

### 4.4 The server look
`POST /api/pos/businesses/{id}/camera-eyes/live-look` {picture} -> {read, things: [{key, te, en, box, sure}], places: [{key, state, box, moves}]}
- Who: as `view-look` (owner / manager; `no_guess` kits, private rooms = 403 and the page says the picture is not sent from such a shop).
- The picture: colour, 768 px wide, faces blurred on the phone first (`askodoxEyesBlurForGuess`); blur failed = not sent.
- `camera_live_look.py`: the prompt gets the places of THIS shop's plan (names + what they look like, data) and answers JSON; `clean()` keeps only
  known place keys, boxes inside 0..1 and not the whole picture, `state` one of clear / far / dark / blurred / hidden / not_seen, at most one
  box a place, at most 6 other things, a `person` never. `moves` are worked out in code from box + state. A place that is not sure
  (`sure` false) is asked as a question too, never drawn as a fact.
- Cost: one Haiku look, estimated 2 paise with thinking off; into the camera cost book as `live`; paid by ASKODOX; cap 80 a day a shop.

### 4.5 Kept on the phone
`askodox.live.places.v1` {business: [{place, box, grid, at}]}, account-scoped, removed with the account. P2 / P4 hand a confirmed place over to the camera phone
setup as an `AskodoxEyesSpot` (same 0..1 shares), so he never answers twice.

### 4.6 What P1 does not claim
It does not know which person, does not follow a person by name, does not say "scale" for a thing nobody confirmed, does not watch when the
page is closed. Boxes trail fast hands. A line on the page (once): put a small board in the shop that a camera looks here.

### 4.7 Tests that must exist
Pure: tracking (id kept, half way, two misses), names, order of questions, still / moved, what is said once. Server: `clean()` against made-up answers
(whole-picture box, unknown place, a person, two scales), caps, `no_guess` 403, cost book row, thinking off + fallback. Whole page with a fake
camera, a fake detector and a fake server: boxes drawn where the picture is (cover fit), question -> yes / change / no, dark line once, moved -> boxes gone,
recording -> silent, no net, no runtime, leaving in the middle, page used by an ordinary number = exactly today's page.
Real model: a hand-run check with made-up shop pictures (drawn), never his photo in the public repo.

## 5. P2-P5 in short (shape only)
- P2: one small state machine per counter in code: `nobody -> somebody at the counter -> weighing (weight stands) -> weighed (pan empty) ->
  money came (payment notice of that amount / cash box opened / bill made) -> over (left, or the next weighing)`. "Order" is said only when a bill or a payment is
  known; before that the words are about the weighing. Spoken: fixed clips + kilo and gram parts (kept clips, about 300, one time cost for all shops).
  A wrong step is corrected by saying so. Payment voice is never talked over: no camera line within 6 s of a payment row on this phone; a true
  queue needs Kotlin (next Play file).
- P3: the end question of the video story becomes "which alert do you want from here?" with only what can ring: crowd, night movement, people
  waiting, goods came; each opens the setup with that job filled, and says where the phone must stand.
- P4: `CameraEyes.say` answers a LIST of {job, camera}; cash box and counter become task rows of the meat kits (data); the runner that already holds all
  cameras joins scale + cash box + payment for one sale on the ONE counter card. "The cash box was not opened after this sale" is a fact, never
  "money missing".
- P5: one card over all cameras (built on the camera team report), its live numbers answer the bar, "the camera phone stopped" also by day.

## 6. Honest limits to tell him
- Counting birds being cut needs an own-trained model or him saying the number; today only movement at the cutting place can be counted.
- Money inside the cash box is not read (he removed camera cash counting on 2026-12-07); opened / not opened can be seen.
- Screen off / phone locked: not on today's Play file. A new file + Google's declaration + a demo video bring it back; no new code.
- One phone must stay on the charger, ASKODOX open in front, on the shop's Wi-Fi.

## 7. Owner decisions (asked only when their part comes)
P2: does the phone at the counter speak in front of customers, or only his own phone? (demo: the phone that looks.) P5: a new Play file for
screen-off watching: yes / no.
