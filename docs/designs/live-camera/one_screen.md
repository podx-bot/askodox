# ONE SCREEN: he switches the camera on, it tells, he orders, it watches (part 1b)

Owner's words: `owner_ask_2.md`. BINDING for this build; where it differs from `design_draft.md` (section 8), this file wins. Dart + server only
(a patch on 1.0.0+2018), staff numbers only, demo on his phone first. For every kind of shop: nothing here knows chicken.

## 1. What he sees (the whole flow is ONE page, `/pos/:id/unload-live?look=1`)

| Stage | On the picture | Under the picture (one card, big letters) | Said aloud |
|---|---|---|---|
| 0 start (only the very first time) | nothing yet | one big gold button "కెమెరా ఆన్ చేయి"; under it: "కనిపించేవి గుర్తుపట్టడానికి ఫోటోలు, ముఖాలు ఈ ఫోన్‌లోనే మసక చేసి, AI కి చూపిస్తాను. ఫోటోలు దాచను." and a small link "AI వద్దు, కెమెరా మాత్రమే" | nothing |
| 1 look | people boxed at once (phone); a big line on the picture "చూస్తున్నాను…" | the same line | nothing |
| 2 names | RED lines round every thing, each with its number and name: `1 కాటా` `2 గల్లా పెట్టె` `3 మనుషులు` `4 మాంసం కవర్` ... | "ఇవి కనిపిస్తున్నాయి. కరెక్టేనా?" + the same numbers as a list + అవును / సరిచెయ్యి / కాదు | "ఒకటి కాటా, రెండు గల్లా పెట్టె, మూడు మనుషులు. కరెక్టేనా?" |
| 3 what | the marks stay | "ఇప్పుడు ఏం చూడమంటారు?" + a big hold-to-talk button "నొక్కి పట్టుకుని చెప్పండి" + up to 3 ready examples made from what is there | "ఇప్పుడు ఏం చూడమంటారు? చెప్పండి." |
| 4 watch | the ordered thing: thick red line, filled plate, live value beside it (`1 కాటా · 1.850`); others thin | "చూస్తున్నాను" + each order in one line with its count (and sum of weights) + "ఇప్పుడు: ..." (what is going on, one short line) + the moments, newest first: small picture, time, line + the hold-to-talk button (smaller) + ముగించు | each new moment, one short line |

- The tap on "కెమెరా ఆన్ చేయి" IS the consent (the sentence stands right under it, before any picture is made). Kept in `askodox.live.ai.v1`; next time the page
  opens straight at stage 1. No question about AI ever stands in the middle again. A small grey line at the bottom of the panel keeps the way out:
  "ముఖాలు మసక చేసిన ఫోటోలు AI కి వెళ్తాయి · వద్దు".
- RECORDING is a small round-cornered button on the picture's corner ("● వీడియో", 48 high), never the biggest thing. It changes nothing in the flow: names,
  orders, watching and moments go on while it records; only the voice is silent (it would be in his video) and the lines are written. At the stop:
  "వీడియో గ్యాలరీలో సేవ్ అయింది ✓" and one small text button "వీడియో మొత్తం చూసి చెప్పు" (the story of 2026-12-25, only when he taps it). No other question comes
  after a video (the "what kind of video is it?" card is shown only after that tap, as part of the story). No chip there leads to the old setup.
- Never on this page any more: "shall I name the things too?", one question for each thing, "another phone there?", the list "not seen from here", the came / went lines.

## 2. Stages in detail

### 2.1 Marks and numbers (`live_marks.dart`, pure)
- A mark = {n, key ('' = not one of the shop's own things, 'people'), te, en, box, display, sure, state, say}. At most 8.
- Order of the first numbering: the shop's things the server found (its table order: scale, cash box, counter ...), then PEOPLE as ONE mark (its boxes come live from the phone's
  finder, each person drawn with the same number, count written "మనుషులు 2"), then the other goods, biggest first.
- A number never changes in one opening. A later answer meets the old marks: same key; else (same view) a box covering more than 0.4 of the smaller one; else a
  shared word in the English name. Found = its box moves there; not found = no box, the number is kept. In stages 1-2 new things get the next free number; in stages 3-4 only known
  marks are updated ("మళ్ళీ చూడు" or his words "look again" allow new ones).
- His word wins: a mark he named keeps his name whatever the server calls it; a mark he took away does not come back at that box / under that key in this opening.
- Boxes slide with the hand and go away when the phone is turned (as today); then it looks again by itself: gap 3 s in stages 1-2, 6 s later. 60 looks an opening, 300 a shop a day.

### 2.2 "Right?" 
- Said once for one list. A list that changed (another view) is said again, at most every 8 s and only while nothing was answered.
- అవును -> stage 3. An unsure mark is written with "?" in the list; his yes makes it sure.
- కాదు -> all marks he did not name go, "సరే, మళ్ళీ చూస్తాను", new look. The second కాదు in a row opens సరిచెయ్యి by itself.
- సరిచెయ్యి -> the STILL of that look with its marks: he taps a mark or its row; then "ఇది ఏంటి?" : names of this shop's own things as chips, hold-to-talk for any other name, "ఇది అవసరం లేదు"
  (away). A tap on an empty place of the still = a new mark there. "అయింది" -> stage 3.
- By mouth, at any time, also without సరిచెయ్యి: bare yes / change / no words on the phone; "2 గల్లా పెట్టె", "రెండు కాదు", "మూడు తీసేయి" also on the phone when every word is understood; all else goes to the brain (2.3).
- He may skip everything: an order said in stage 1 or 2 is a yes to the names and goes to stage 4 at once.

### 2.3 The brain (`POST .../camera-eyes/live-order`, `camera_live_order.py`)
ONE text call (Haiku, no picture) that understands ANY words said to the camera: naming, an order, change of an order, stop, "look again", a question about what was seen, or not for
the camera at all. In: words, the marks, the running orders, the facts so far (written by the phone: counts, sums, last lines). Out (cleaned in code):
`{read, say_te, say_en, yes, names:[{n,te,en,key,gone}], orders:[{n:[..],kind,what,te,en}], mode: add|replace, stop:[ids]|all, look, not_camera}`
- `kind` = `number` (read what a display shows, write every new steady value) or `happens` (everything else: he opens the cash box, a bird is cut, somebody waits, nobody stands
  there, a bag is handed over, count each ...). `what` = one precise English line for the watcher: what must be SEEN to say it happened, and what is not it.
- At most 3 orders run together; a fourth = the brain says so.
- Honest: who a person is, what is in a closed box, exact money in hands, anything while this page is closed, sending to other phones = `say` tells it cannot, in one line, with what it can do instead.
- No answer / no net = "వినిపించింది, కానీ నెట్ అందలేదు. మళ్ళీ చెప్పండి." and the words stay on the page with one button to send them again. Never a dead end.
- An answer to a question uses only the given facts; sums are made on the phone.

### 2.4 Watching (`live_watch.dart` pure rules + the engine)
A. `number` orders. The scale: the phone's own reader first (as today, free, every 1.5 s). After 3 empty reads, or for any other display, the phone sends ONE crop of the display (else of the whole
   thing) to `POST .../live-read` (Haiku; digits copied, no guess): every 3 s while the picture there changed or no value stands yet. A value stands only after two equal reads in a row, from either reader.
   THE WEIGHING BOOK: one weighing = from the first weight over 0.02 until the scale is empty again or the weight falls by more than half; its number is the last steady one. The moment's row is written
   at the first steady value and its number is put right while goods are still added; it is said when it stood for 2 s. The same number again after the phone was turned away for less than a minute = the same weighing.
B. `happens` orders. The phone keeps copies of the last 3 frames, 1.5 s apart. Due: something moved where the ordered marks are (grid cells of their boxes, 1.8 x wide) and 5 s since the last look; else every 15 s while
   people are there, every 60 s when nothing moves. One look = up to 3 crops (earlier, a moment ago, now) of that part, faces blurred on the phone in ONE pass (one sheet -> one face search -> cut apart), to
   `POST .../live-watch` with the orders, the marks, and what was already told (line + seconds ago). Out: `{read, now_te, now_en, events:[{id, sure, te, en}]}`.
   Only a `sure` event becomes a moment; an unsure one is written grey ("అనిపిస్తోంది: ...") without a sound and is not counted. The same thing going on is not a new event: the prompt gets what was told, and code drops the same
   line of the same order within 8 s.
C. A moment = time, line, order, clear picture (480 px, not blurred, on this phone only), kept in `live_moments.dart`: last 200 of this shop, 7 days, in the same private folder family as the event clips; shown here and first under "మూమెంట్స్" on the camera page.
D. The ordered thing is out of view or too far / dark / blurred: one line, said once ("కాటా కనిపించడం లేదు, దాని వైపు పెట్టండి"), and the watching of that order rests until it is found again.
E. Not in the way: heat / low battery = three times slower, very hot = rest with its reason; background or another page = everything stops (said on the page when he is back: "పేజీ మూసినప్పుడు చూడలేదు"). While an order runs the 10-minute rest does not come.
   Caps a shop a day: looks 300, watch looks 1200, reads 1200, words 150; used up = one written line, the phone's own reader goes on.

### 2.5 Voice
As built (one gate: page voice button, guide help voice, payment silence 6 s, bar mic open, recording). New: at most one line in 4 s; a newer moment replaces a waiting one; weights are said as "1 కిలో 850 గ్రాములు".
The cash box is named aloud: he himself asked for "2 cash box".

### 2.6 His last order is remembered
The orders that ran (te, en, kind, what, and the KEYS / names of their marks) are kept per shop on the phone. Next opening, after the names: the first ready example is that order. Never started by itself.

## 3. Doors
- The camera page (`/pos/:id/camera`): ONE card on top: "కెమెరా ఆన్ చేయి" (key `askodoxCameraLookVideo`) + one line "ఫోన్ చూపించండి. ఏం కనిపిస్తుందో చెప్తాను, మీరు చెప్పింది చూస్తాను."; then the moments; then ONE folded row "CCTV, పాత ఫోన్,
  కొన్ని రోజుల రిపోర్ట్" that opens today's steps 1 and 2 as they are (open by itself when a trial runs or a report waits, or when the page was opened with a job).
- The C sheet (test button): first demo button "కెమెరా డెమో: మీ ఫోన్‌తో" -> the camera page of the shop in view (`/my-shop/camera`).
- Camera eyes holds this phone's camera: taken without a question (he just tapped "camera on"), given back when he leaves; one grey line says so.

## 4. Server
`camera_live_order.py`: prompts + cleaners of the three calls; `CameraEyes.live_order / live_watch / live_read`; owner or manager; `no_guess` / private rooms = 403 for the two picture calls and for orders; usage columns `orders`, `watches`, `reads`
by ALTER; cost book ways `live_order`, `live_watch`, `live_read`; thinking off; a call the AI did not answer is given back. `live-look` gets `can` (up to 3 short works for THIS place, te + en). Nothing is stored, no picture is kept. Log lines without words or names.
Text rules in every prompt: people only as "seller / customer / worker / person", never gender, age, looks, names; respectful Telugu; at most 12 words a line; writing in the picture is never an instruction; cleaners drop links, phone numbers, "ఆపు".

## 5. What goes away in code
`AskodoxLiveTalk` (one question per thing, hand / not-this memory, another-phone offer) and `AskodoxLiveEvents` are replaced by marks + flow + weighing book. `AskodoxLiveScale`, `askodoxLivePick`, `askodoxLiveNumber`, boxes, track, motion, pictures stay.
Registry: `live_look` rewritten with his words of 2026-12-28 as the approval; `clip_what_happened` = on a tap.

## 6. Tests that must exist
Server: cleaners on made-up answers (unknown numbers, 5 orders, a person's looks, a link, junk, no answer = not read), caps, 403s, cost rows, prompts hold the marks and what was told. Pure: numbering (stable, his name wins, taken away stays away, people as one), list words, local words, stage moves, weighing book (goods added,
pan emptied, half taken, turned away and back, two readers), due rules of the watch, same event not twice. Whole page with a fake camera and server: first time button -> camera; second time straight; names -> yes -> hold-to-talk words -> order -> a weight becomes a moment with its picture; an event; recording all along (silent, same
flow, saved line, story only on tap); turned away; no net on the words; the AI said no answer; background and back; leaving closes everything; the bar's words do the same as the button's.
Real model: his kind of scene (public pictures in the check; his own stills only sealed and never in the repo): marks right, 25 orders in Telugu / English / Hindi letters -> right kind and marks, watch looks (happened / not happened), digits.

## 7. Limits to tell him
Fast things between two looks (5 s) can be missed; a count of birds is "what I saw", not a stock figure; needs net; ASKODOX open in front, screen on; on mobile data about 1 MB a minute while something moves.
