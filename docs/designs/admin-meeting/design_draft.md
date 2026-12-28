# AI team meeting in the Command Center -- design V2 (owner 2026-12-28: "keep these meetings ready for me, the admin, too"; "they must talk by voice")

Picture: `meeting.png`. Brief: `concepts_brief.md`. V1 was read by three fresh readers (about 45 findings, all "not ready"); this text is
the one to build from. Nothing is live; live only after his yes.

## 1. What he gets
Command Center home: a big card "AI టీమ్ మీటింగ్ · మొదలుపెట్టండి", page `/admin/console#meeting`, right under "ఆస్కోడాక్స్ ఈ రోజు". One tap starts it AT ONCE, no
payment first, no waiting for reports: every seat that has something counted by code says it. Six faces ("AI టీమ్" stands under the title: they are AI); the
one who speaks lights up, the words stand below. He may ask in the middle; the one whose facts it is answers, with a chart when code has the rows. At
the end one decision or none. "మీటింగ్ ముగించు" at any time. Nothing is posted, paid, sent or priced from a meeting.

## 2. Seats (data: `company_meeting.PEOPLE`)
| seat | name + title | roles | face (`assets/presenters`, cut by `product_video.FACE_BOX`, 160 px webp, committed) | voice, then its own second voice |
|---|---|---|---|---|
| ceo | విక్రమ్ · CEO | ceo | 12_man_55 | Venky h6DNTHH6IBUH3quMyQDo |
| cfo | జయ్ · CFO | cfo | 08_man_30 | Jayesh VFbICGvBSvKmHwlI9rzA |
| shops | మాధవి · షాపులు | sellers | 07_woman_30 | Madhavi 4XvBGCPMXWyVQa75dbZg |
| marketing | విజయ · మార్కెటింగ్ | marketing | 05_woman_22 | Vijaya 0UUTSkblTNnmKT570N79 |
| quality | రవి · క్వాలిటీ | audit | 10_man_42 | Maddy byBvnAtc0165IHbm4c7a |
| care | చైత్ర · కేర్ | care | 09_woman_42 | the app's own voice |
- A voice for each is the exception to "ONE app voice", for this page of the owner only (his picture was a call with named people; he said "they must talk by
  voice"; one voice for six faces would not be a meeting). Recorded in the `elevenlabs_tts.py` docstring; he hears it in the demo and may say "one voice".
- The meeting has its OWN `ElevenLabsTTS` object (same key and cache folder): a refused voice id never rests the fast model for everybody. A refused
  id is remembered for the day; then that person's words are only written (no other person's voice comes out of that face).
- Social's row (instructions for posts) is not spoken.

## 3. What they say
- Fresh report = `state` ok AND its night is today (India). Else the seat speaks its top one or two FACTS straight from `company_facts.sheet`
  (Telugu sentences counted by code, no AI). At most two lines a person, 1,500 spoken letters a meeting. A seat with neither stays dim and is skipped.
- The CEO opens (date, how many have something; on the first meeting also how to ask, with one example) and closes (his report line, the decision).
- "నిన్న" is the whole India day before today (`ai_usage_meter.report(before=)`, repaired 2026-12-28); a chart and a sentence use the same reader.
- No fresh reports: a small line beside the meeting, not before it: "ఈ రోజు రిపోర్టులు ఇంకా రాలేదు. ఇప్పుడు తయారు చేయించమంటారా? సుమారు ₹N, ఒక నిమిషం పడుతుంది." అవును /
  కాదు. N comes from the price list. His yes = `company_agents.run(asked=True)`: only roles without an answer today, no week of posts, not between
  00:00 and 03:30, in a thread, with its own claim. The page asks every 2 s; when they are ready it offers to begin again. It does not switch `company.on` on.

## 4. His question
- 🎤 "నొక్కి అడగండి": tap to start, tap again (or two seconds of silence) to send; holding works too. The microphone is asked for on the first tap, with a line before it. The
  sound stops first, the tracks are closed before the answer. While recording: "వింటున్నాం… అయిపోతే నొక్కండి". Under half a second = "వినిపించలేదు. ఇంకోసారి చెప్పండి." Typing always works. Two or three ready
  questions as buttons (from the lines said). Address by tapping a face or saying a name. After the answer the meeting goes on with the line it stopped.
- `POST .../hear`: the app's own speech reader as ONE shared function (same names, same off switch), 60 s, 2 MB; `rec.mimeType` as it is.
- `POST .../ask` {meeting, question, seat?}. The talk is kept on the server, never taken from the page. One Haiku call with facts MADE FOR ASKING: each seat's sheet;
  every chart's seven days as lines; AI cost of yesterday and the day before by service (so "why did it rise?" has a true answer); the lines said so far.
- Shops are letters for the model: ONE letters map a meeting; a shop he names becomes its letter by code (two match = "ఏ షాపు?" with buttons), letters
  become names only on the screen; phone numbers are masked before the call.
- Check of the answer (`company_agents.clean`, against the seat's own sheet + the asking facts): counts in digits; number words are read, not dropped ("రెండు", "సగం"); a figure that
  is not in the facts drops its sentence. Three honest endings: not counted ("ఆ లెక్క మనం ఇంకా తీయడం లేదు."), no data yet ("ఇంకా డేటా లేదు."), AI did not answer ("ఇప్పుడు జవాబు రాలేదు. ఇంకోసారి అడగండి.").
- Charts (`CHARTS`, code draws, the model only names one; last seven India days before today; a day before counting began = "డేటా లేదు", under three days = the number instead):
  `ai_cost` (usage meter x price list, "అంచనా"), `orders` (desk + online orders by India day, no test orders, no testers), `shops` (`shop_retention` trend),
  `people` ("రోజూ వాడినవాళ్లు", `usage_report` trend).

## 5. The voice
- `POST .../voice` {meeting, line}: `line` = the id of a line this meeting made; ids can be worked out again from the kept meeting, so a restart does not
  break it. Free text is never spoken. Spoken words = `aloud(for_voice(line))`, screen as written. `voice.elevenlabs_tts` switch obeyed.
- Kept on disk (`keep=True`) only when no shop's name is in it; a line with a shop's name says "ఒక షాపు" aloud and shows the name on the screen; answers are not stored.
- One line is made once: `shared_memory.one_at_a_time("meeting-" + id)`, one promise a line on the page, the next line fetched while one plays.
- iPhone: a silent clip is started inside his tap, then the same `Audio` element is used for all. Leaving the page, a call, the locked phone = pause; back = "కొనసాగించు". A second
  tab pauses the first (BroadcastChannel). A line without voice stands 0.06 s a letter (2.5 s at least) and the meeting goes on.
- MONEY: one limit a day for listening + answers + voice, `company.meeting_rupees_a_day` (25; `platform_schema` SETTING_BOUNDS + `company_today.OTHER_SETTINGS`), kept as a row per India day; the
  largest cost of a call is set aside before it and settled after. Over it: written words go on, one line says why. At the end "ఈ మీటింగ్ ఖర్చు సుమారు ₹N" in small letters.
- Times to reach: first voice within 3 s of the tap, his words within 2 s of his second tap, an answer within 6 s; each has its own waiting line ("వింటున్నాం…", "చూస్తున్నాం…").

## 6. The decision
The CEO's newest waiting proposal of tonight, else the newest waiting `fix` / `call_shop` of tonight, else none ("ఈ రోజు నిర్ణయం ఏమీ లేదు."). అవును = marked, he stays in the meeting, and a button opens
its page afterwards; సరిచెయ్యి = the speak-or-type box, then the card shows the changed words; కాదు = gone. The existing `company-agents/proposals/{id}` route, `r.open.view` / `r.open.text`
(the today page read a field that never came: one shared function repairs both).

## 7. Rights and privacy
Owner only on every route (`governance.is_super`); the menu entry needs `staff:manage`. Audit: opened, question (length only), decision. His recording is not
stored. `microphone=(self)` on the console page alone. A meeting's memory = plain JSON in one row of `company_meetings_open`, two hours, facts and letters with it (letters and masked words, never a name or a number;
deleted at the next opening and by `tidy_up`). Not `shared_memory`: that one is new at every start, and a new version must not end his meeting (found in the whole walk, 2026-12-28).

## 8. Where it lives
`services/company_meeting.py`, `routes/company_meeting.py` (`/admin/cc/company-meeting/open|state|hear|ask|voice|reports`, `/admin/console/face/{seat}.webp`), `routes/admin_meeting_page.py` (JS + CSS, no
`<script>` tag, names begin with `mt`), nav: `_v("meeting", ...)`, `_HEADINGS`, the console's view map, SEARCH_WORDS; registry entry `admin_ai_team_meeting`. The day's money row is on
`tidy_up`'s list. No app change, no Play file, no patch.

### 8.1 The routes' answers (server and page are built from this)
All under `/admin/cc/company-meeting`, owner only, JSON, Telugu ready to show.
- `POST /open {}` -> `{id, day, title, ai_note, seats: [{key, name, title, face, state: "speaks"|"quiet"}], lines: [{id, seat, text, spoken: bool}], questions: ["..."], decision: null | {id, role, text, words, state}, reports:
  {state: "fresh"|"offer"|"making", offer_text}, voice: {on: bool, why}, cost: {rupees, text}}`. `lines` stand in speaking order, the CEO first and last. No model call, no payment, under a second.
- `POST /voice {meeting, line}` -> MP3 bytes, or `409 {detail, code: "no_voice"|"day_limit"|"voice_off"}` (the page goes on in writing). Any line id not of this meeting = 404.
- `POST /hear` (multipart `audio`, `meeting`) -> `{words}`; nothing heard = 422 with its line; over the day's money = 409 `day_limit`.
- `POST /ask {meeting, question, seat: ""}` -> `{question, seat, lines: [{id, seat, text}], chart: null | {key, title, basis, unit, days: [{day, label, value: number|null}]}, which: [] | [{key, name}] ("ఏ షాపు?"), cost}`.
  With `which` filled, `lines` is empty and nothing was paid; the page asks the same question again with `shop: <key>` (built 2026-12-28: `/ask {meeting, question, seat, shop: ""}`).
  Over the day's money = 409 `day_limit`, like `/voice` and `/hear`.
- `POST /reports {}` (his yes) -> `{state: "making"}`; `GET /state?meeting=` -> `{reports: {state, done: ["cfo", ...]}, cost}` every 2 s while making.
  `fresh` also stands for "nothing to offer": between 00:00 and 03:30, or no AI key. `done` holds seat keys. `/reports` in those hours = 409 `hours`; all there already = `{state: "fresh"}`.
- The decision goes to the existing `POST /admin/cc/company-agents/proposals/{id}` `{answer: yes|change|no, words}`.
- `GET /admin/console/face/{seat}.webp` (six fixed names, a day in the browser's cache, no sign-in: they are drawn people).
- `spoken: false` = only written (the letters of the meeting are used up, that voice was refused today, or the voice is off): `/voice` answers 409 for it at once, unpaid.
- Errors: `{detail, code}`, `detail` in Telugu; 404 "ఈ మీటింగ్ అయిపోయింది. మళ్ళీ మొదలుపెట్టండి." when the two hours are over.
- Server functions: `company_meeting.open_meeting(container, now)`, `line_voice(container, meeting, line)`, `ask(container, meeting, question, seat, writer, model)`, `asked_reports(container)`, `Money(db, now)` with
  `allow(paise) -> bool`, `settle(set_aside, real)`, `spent()`.

## 9. Tests
Staff = 403 on each route; another meeting's line = 404; free text is never spoken; a refused voice leaves the app's voice on the fast model; over the limit = words go on; no
report = facts are said and nothing was paid; two taps = one run; "why did it rise" with the picture's own words passes the check, a made-up number does not; spoken yesterday = yesterday's bar at
03:10 and 14:00; a shop's name never in a prompt; the page in Chromium at 360 and 1200 px: start, six speak, question, chart, decision, end, no console error.

## 10. Cost (from the price list at build time, shown to him as an estimate)
Voice about 1,500 letters once a day, a question about a rupee with its voice, asked reports about a rupee.

## 11. Not in it
A notification every morning (his to say after the demo), a longer sign-in on his own phone (his to say), the same page inside the app.
