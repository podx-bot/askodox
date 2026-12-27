# Live camera (owner ask 2026-12-27, `owner_ask.md`)

**Section 8 (V2, after three fresh reviewers) is BINDING for P1. Where it differs from sections 1-7, section 8 wins.**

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

## 8. V2 -- BINDING for P1 (after three fresh reviewers, 2026-12-27)

The reviewers read only this file and the code. All blockers are taken in; what was not taken is in 8.12.

### 8.1 Doors
- Step 1 of the one camera page: the link (key `askodoxCameraLookVideo`) is the FIRST full button in every state of the step, also when the step is
  folded ("not needed"). Words: "లైవ్‌లో చూసి చెప్పు" / "Look live and tell me". The trial's own button comes under it.
- The second door, `askodoxEyesMyPhone` in camera eyes, gets the same promise in its words.
- No gate inside the page: `/pos/:id/unload-live` is a staff page by the route gate. A door is not drawn for a person whose page is not open
  (`askodoxEarlyAccessSoon`). After his ok the release step is one line: the page joins the companions of `/pos/<id>/camera`.
- `/unload-live` without `look=1` (the trip pad) stays exactly as it is.

### 8.2 When the live look works
Only when: `look=1`, the pad is not open, not recording for questions / server looks (boxes stay), no finished record on the page, the app in front, no page on top.
- Record: hush, the open question goes back to "not asked", no voice, no server look. Boxes and the running line stay.
- After Stop: today's story and its one question first. The live look stays off until "ఇంకా చూపిస్తాను" / "Show me more" is tapped.
- App in the background, or another page on top: hush, the answer on its way is dropped, a recording is saved as today, the camera is closed, the screen may
  sleep. Back = the camera opens again and everything is looked at afresh (names already answered are kept).
- No frame for 3 s while in front: opened again once; then one line says that the camera stopped.
- 10 minutes without a touch and nobody in the picture = the stream rests, "నొక్కితే మళ్ళీ చూస్తాను".
- Very hot (`askodoxEyesHeat` 2) = the stream rests with its reason; warm / low battery = looks three times slower.
- 2 GB phones: medium picture. Microphone refused = the camera opens without sound and says so.
- Held upright; the lock is taken off in dispose. Phone turned sideways (gravity) = "ఫోన్ నిలువుగా పట్టుకోండి", no server look, no digits.

### 8.3 Consent
Before the FIRST server look one card, once per phone (own key `askodox.live.ai.v1`): "కాటా, గల్లా పెట్టె గుర్తుపట్టడానికి ఒక్కో ఫోటో, ముఖాలు ఈ ఫోన్‌లోనే మసక చేసి, AI కి చూపిస్తాను. ఫోటో దాచను. సరేనా?"
అవును = kept for ever; సరిచెయ్యి = "this time only" / "always" / "never"; కాదు = the phone's own boxes only, a small button keeps the way back. The help of the page and
`askodoxClipHint` are rewritten in the same change. Test: no live-look before the yes.

### 8.4 Things, not camera jobs (`camera_live_look.THINGS`, data)
| key | te | en | from the plan's place | least width |
|---|---|---|---|---|
| scale | కాటా | scale | `counter_scale`, or any place with a `display` piece | 0.22 |
| cashbox | గల్లా పెట్టె | cash box | `drawer` | 0.12 |
| counter | కౌంటర్ | counter | `counter` | 0 |
| cutting | కోసే చోటు | cutting place | `cut` | 0 |
| stove | పొయ్యి | stove | `kitchen` | 0 |
| table | టేబుల్ | table | `table` | 0 |
| chair | కుర్చీ | chair | `chair` | 0 |
| bay | బండి పని చేసే చోటు | work bay | `bay` | 0 |
| door | తలుపు | door | `door` | 0 |
A shop gets the rows whose place is in ITS plan (`plan['places']`, opt-in ones too), in this order. `night`, `staff`, `counter_bill`, `queue`, `floor`, plain `unload` are never asked. One thing =
one question; two answers on one box (overlap over 0.6) keep the first. A new thing = one row.

### 8.5 The server look
`POST .../camera-eyes/live-look` {data, mime, want} -> {read, dark, places: [{key, te, en, ask_te, ask_en, state, box, sure, moves, display, say_te, say_en}], things: [{te, en, box}]}
- `state`: clear | far | blurred | dark | hidden | not_seen. `far` and `moves` are worked out in code from the box; `clear` with a far box becomes far.
- `display` = the box of the lit weight digits only (scale). `say_*` = the one what-to-do line, made in code. `ask_*`: sure "ఇది కాటా కదా?", not sure "ఇది కాటానా?".
- `things`: at most 5 others, a name of 1-3 words, never a person, body, name or number.
- The picture: colour, the part HE SEES (the preview is cut to fill the screen), 720 wide, faces blurred on the phone first; blur failed = not sent.
- 12 looks an opening by itself, at least 6 s apart, then a written line + "మళ్ళీ చూడు". 80 a shop a day (`lives`), then "ఈ రోజుకి AI చూపులు అయిపోయాయి. మనుషుల బాక్సులు మాత్రం వస్తాయి."
- Thinking off: an argument of `analyze_with_prompt` that only this look passes (`think=False`), with the 400 fallback. Every other caller is unchanged.

### 8.6 Still, moved, and what is drawn
- Still = the turning sensor under 0.15 rad/s for 1 s. A phone without that sensor: the 48 x 32 grid (average brightness taken out) changed under 12 % between two looks.
- Moved since the last server picture = turned more than 4 degrees in all (small shaking cancels out), or the grid changed 30 %. Then place boxes and digits go AT ONCE.
- Due when nothing was looked at yet, or the phone moved since. Not still within 5 s = looks anyway.
- While a question is open the page shows the STILL that was asked about, with its box, not the live picture. Live again after the answer, or after 25 s without one
  (then it is not counted as asked).
- Boxes are drawn over the visible part only; a phone box whose middle is outside it is left out.
- ONE caller of the on-phone detector (score 0.35; new boxes from 0.5; people for the rush count from 0.4). While recording, one result every 3 s goes to `watch.people`, as today.
  A busy or failed look is no look, never a miss.
- Tracker: joined by overlap or by the nearest box of the same name within one box width; a big step jumps, a small one goes half way; gone after 2 misses.
- Named by the phone: person, bird (కోడి / పక్షి), bottle, cup, bowl, knife, chair, table, fridge, phone, bicycle, motorcycle, car, bus, truck, cat, dog, cow, goat / sheep. Nothing else (no
  microwave, no elephant). A phone box lying on a place box is not drawn. At most 12 boxes, people first.
- Movement rings: only when the whole picture stands still, at most 2, never over a named box.

### 8.7 One thing at a time
1. Questions of this look (at most 4 in one OPENING). A thing answered is not asked again in the opening. A thing he once confirmed on this phone for this shop is drawn gold without asking when the
   server is sure.
   - అవును = gold name; kept; then its what-to-do line if it is far / dark / blurred.
   - సరిచెయ్యి = the still stays; ONE tap puts the box there, "పెద్దది / చిన్నది", names as chips; then అవును. The corrected thing is not guessed again in this opening.
   - కాదు = the box goes.
   Said on the bar too (`AskodoxEyeBarWords.takeQuick`): yes / change / no words, or a thing's name.
2. Spoken what-to-do line: for at most ONE thing a look -- a thing found but far / dark / blurred / hidden (first in the table), else the shop's scale when nothing like it was seen yet in this
   opening. Everything else out of view is one quiet written line, never a fault.
3. A thing still not good at the second look after its line: once per opening "ఇక్కడి నుంచి కాటా సరిగ్గా కనిపించడం లేదు. అక్కడ ఇంకో ఫోన్ పెడదామా? దానిలో ASKODOX, ఇదే Wi-Fi ఉండాలి."
   అవును = the old-phone page; సరిచెయ్యి = old phone / CCTV; కాదు = quiet.

### 8.8 The weight
Read on the phone from the `display` box, at most every 1.5 s, only while not moved. A number is shown only when its point was read and two reads agree ("3.605" is shown as read). After the
point was seen twice, a read without it is placed by the same count of digits. 0.000 is an EMPTY scale. Six reads without a number = once "అంకెలు ఇంకా సరిగ్గా చదవలేకపోతున్నాను".
Shown, never spoken, never a bill. (R1 for the camera phone's own reader stays with P2, where its runner is changed.)

### 8.9 The running line (his point 2, written, in P1)
Under the picture, newest first, at most 3: "ఒకరు వచ్చారు" / "ముగ్గురు ఉన్నారు" / "ఇప్పుడు ఎవరూ లేరు" / "కాటా మీద సరుకు ఉంది · 3.605" / "తూచడం అయింది, కాటా ఖాళీ". A change is written only when seen twice
and the phone did not move ("came" is never said because the phone was turned).

### 8.10 Voice
`askodoxGuideSpeakerProvider`; obeys `askodoxGuideHelpProvider.voice`; a voice button on the picture is remembered. Spoken: questions (not the cash box one: written only) and the one
what-to-do line. A payment row on this phone hushes at once and nothing is said for 6 s. Never while recording. `eye-bar.md` names this one page.

### 8.11 After a video (small half of P3)
The end question becomes "ఇక్కడి నుంచి మీకు ఏ అలర్ట్ కావాలి?" when a work that can ring is among the jobs (`rings`), those first; else today's words.

### 8.12 Not taken, with the reason
- Rest after 3 minutes without a touch: 10 minutes and nobody in view, because he will leave the phone on the counter to see it work.
- Kept places never carry their box to another opening or another phone; only THAT the shop has the thing.
- R4 (words of the camera phone page) and R5 (smoke alarm switch) are small and go in with P1 only if their tests stay small; else P2 / P5.

### 8.13 The message with the demo (Telugu, sent with the patch)
"లైవ్ కెమెరా మొదటి భాగం మీ ఫోన్‌లో వచ్చింది. కెమెరా పేజీ తెరిచి 'లైవ్‌లో చూసి చెప్పు' నొక్కండి. మనుషుల చుట్టూ బాక్సులు వస్తాయి, కాటా, గల్లా పెట్టె చూపిస్తే 'ఇది కాటా కదా?' అని అడుగుతుంది, దూరంగా ఉంటే దగ్గరగా రమ్మంటుంది.
ఇంకా చేయనివి: ఆర్డర్ అయ్యేవరకు మాటలతో చెప్పడం, కెమెరాలు కలిపి చూడటం, మీరు లేనప్పుడు చూడటం. అవి తర్వాతి భాగాలు.
రెండు నిజాలు: కోసిన కోళ్ళని కెమెరా ఇంకా లెక్కపెట్టలేదు. ఫోన్ స్క్రీన్ ఆఫ్‌లో ఉంటే చూడటానికి ప్లే స్టోర్‌కి కొత్త ఫైల్, గూగుల్‌కి ఒక వీడియో కావాలి."
Then the two questions, one at a time: the Play file (yes / no), and whether the phone at the counter may speak in front of customers.

### 8.14 Paperwork in the same change
Registry entry `live_look` + `clip_what_happened` updated; `tool/app_words.py`; `screen_help.dart`; `eye-bar.md` line; the two prefs keys account-scoped; the `lives` column by ALTER.

### 8.15 As built (wins over the lines above where they differ)
- 20 looks an opening, 25 s for an answer. A failed look backs off and is not counted.
- "Moved" is 8 degrees, not 4: until then the boxes SLIDE with the hand (`AskodoxLiveMotion.slid`), so a small shake does not wipe them. With the turning sensor the grid rule is 50 %.
- Not sure = "ఇది కాటా అనుకుంటున్నాను, అవునా?". Two more states: `half` (part of it is out of the picture) and `no_digits` (the scale is clear, its digits are not).
- THE WEIGHT: the real model's box of the digits held them whole in only 3 of 11 public pictures, so it is a hint. The phone reads the WHOLE scale: a line that is only a number, as tall as the
  digits the server saw, never the small print ("Max 30kg e=0.005kg"); between windows of one size (weight / rate / amount) the one where the server saw the weight; not clear = nothing shown.
- REAL MODEL CHECK (`live-look-check.yml`, 14 scales near / far / blurred, 16 other pictures, one dark; last run of 2026-12-27 on Haiku, commit 5eb853dc): near 14 of 14 found (13 boxed right), far
  14 of 14 and always told "far", blurred 13 of 14 (12 told "blurred"); other things: none wrongly certain, 1 of 16 asked as unsure (a calculator's lit digits filling the picture; the run before had it
  as certain once). About 1 second a look. European kitchen and laboratory scales, not an Indian shop: his shop is the real test. The cash box was NOT checked with real pictures.
- AFTER FOUR FRESH REVIEWERS (30 findings, all taken in, each with a test):
  - no answer from the AI is not "I cannot see the scale": `read` false = nothing is claimed, the look is given back, five tries, then it waits for him;
  - the old boxes stay away (`_old`) from a turn of the phone until the next answer; from the same spot they go along with the hand;
  - "no" is about ONE object in ONE view; what he put by hand wins over the server as long as the view is the same;
  - the bar takes only words it understands whole (`askodoxLiveSaid`): "కాటా లేదు" = no, "ఈ రోజు క్యాష్ ఎంత" = the bar's own answer;
  - "came" / "gone" go by the last turn of the phone, not by the server's looks; a movement ring only where nothing like it stood within two cells;
  - the weight: digits without a point beat the rate window (then nothing is shown); below zero = an empty scale; the count of digits after the point is learnt anew after a turn;
  - too dark = said also in a shop without a scale; the light put on = looked at again;
  - camera eyes' "pause it?" is asked once an opening; a camera that another app holds, or a recorder that broke, is told / opened again; a rest lets the screen sleep;
  - one voice gate for the whole page, also after a video; a refused microphone is not asked again at every return;
  - at most about six squares across a face; his yes can be taken back; the yes for videos is kept per account.
- AFTER TWO MORE FRESH READERS over those repairs (11 findings, all true, each with a test):
  - a scale with rate and amount: the weight is the ONE window with three digits after the point, never "the nearest one"; a number with two
    digits counts only where the server's box is that one window; nothing sure = nothing shown;
  - his yes is about what he saw: from another view an unsure guess is only a guess (no gold, no digits), and gone when he said no to such a one
    before; "కాటా కాదు" also works when nothing was asked (`refuse`);
  - his words: only real endings may be joined to a name ("కాటన్", "కాటానా?" are no yes; "కాటాకాదు" is a no);
  - the page is silent while the bar's mic is open (`AskodoxPageChatBar.listening`) and for 6 s after a payment, also a video's story; behind
    another app every voice stops;
  - a broken recording: a line that stays on the page (`askodoxUnloadLost`), the camera is opened again, also on the trip pad;
  - camera eyes: only a real answer is remembered; "look again" lifts a rest, drops a look on its way and keeps his wish;
  - chicks, goat kids, cats and pillows are goods, not people.
- While a question is open the page's other words step aside, a new question scrolls into view, the question is in big letters; recording is a dark button, only the answer is gold.
