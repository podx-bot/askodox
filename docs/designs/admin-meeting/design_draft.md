# AI team meeting in the Command Center -- design draft (owner 2026-12-28: "they must talk by voice")

Picture: `meeting.png`. Brief: `concepts_brief.md`. Nothing is live; live only after his yes.

## 1. What the owner gets
Command Center -> "AI టీమ్ మీటింగ్" (right under "ఆస్కోడాక్స్ ఈ రోజు"). He taps **మొదలుపెట్టు**. Six faces; each says one to three lines in
their own voice; the one who speaks lights up and the words stand below. He may talk in the middle (hold the button, or type): they stop,
the one whose facts it is answers, with a chart when code has a row of numbers for it. At the end at most ONE decision: అవును / సరిచెయ్యి /
కాదు. Then "మీటింగ్ ముగించు". Nothing is posted, paid, sent or priced from a meeting.

## 2. Who speaks (data, one row a person: `company_meeting.PEOPLE`)
| seat | roles of company_agents | face (`assets/presenters`) | voice |
|---|---|---|---|
| CEO | ceo | 12_man_55 | Venky (h6DNTHH6IBUH3quMyQDo), refused -> Jayesh |
| CFO | cfo | 08_man_30 | Jayesh M (VFbICGvBSvKmHwlI9rzA) |
| షాపులు | sellers | 07_woman_30 | Madhavi (4XvBGCPMXWyVQa75dbZg) |
| మార్కెటింగ్ | marketing + social | 05_woman_22 | Vijaya (0UUTSkblTNnmKT570N79) |
| క్వాలిటీ | audit | 10_man_42 | Maddy (byBvnAtc0165IHbm4c7a) |
| కేర్ | care | 09_woman_42 | the app's own voice |
Order of speaking: CEO opens with one fixed line (date + how many have something), then CFO, shops, marketing, quality, care, and the CEO
closes with his report lines + the decision. A person with nothing new is not heard; the seat stays dim with "కొత్తగా ఏమీ లేదు".

## 3. What they say
- Lines = the newest report of each role (`company_agents.latest`), not older than 36 hours. They were written at night (one Haiku call a
  role, numbers checked by code). The meeting itself makes no model call for them.
- No fresh report (agents off, or first day): the page says so and offers **"ఇప్పుడు రిపోర్ట్‌లు తయారు చేయమనండి (సుమారు ₹5)"** అవును / కాదు. The yes runs
  the same engine once for today (`run(..., asked=True)`: same money cap a night, same claim so two taps make one night, outside the
  03:00 hours allowed only because he asked). It does not switch `company.on` on.
- A shop's name is spoken only when he may see names (owner: yes).

## 4. His question
`POST /admin/cc/company-meeting/ask` {question, talk (last 6 turns)} -> one Haiku call that gets every role's fact sheet
(`company_facts.sheet`, made once a meeting, kept 10 minutes in the server's memory by meeting id), the lines already said and the names of
the charts code can draw. It returns {who, lines (max 3), chart}. Same checks as a report line (`clean`): a number that is not in the facts,
a link, a phone number or a promise is dropped; nothing left = "ఆ లెక్క నా దగ్గర లేదు. దాన్ని రోజూ లెక్కపెట్టమనాలా?" (honest, no invented number).
- Charts = data in code (`CHARTS`): `ai_cost` AI cost a day, `orders` orders a day, `shops` shops in use a day, `people` new people a day;
  last 7 India days, each with measured / estimate said under it. The model only names one.
- Voice question: the page records (MediaRecorder), `POST .../hear` (audio, max 60 s, 2 MB) -> the server's usual speech reader -> words
  shown in the bubble first, then asked. Typing always works (no mic, mic refused).

## 5. The voice
`POST /admin/cc/company-meeting/voice` {line} where `line` is the id of a line THIS meeting made (kept in the meeting's memory) -> MP3. Free
text is never spoken, so nobody can use it as a voice machine. `ElevenLabsTTS.synthesize(voice_id_override=...)`, guide-quality off (fast
model). Made once, kept in the voice cache: hearing the same meeting again costs nothing. The next line is fetched while one plays.
- Money: a setting `company.meeting_rupees_a_day` (default 25, he can change it on the today page). Asked before a line is made
  (`before_paying`): over it = the words go on without voice and one line says why.
- A line without voice (ElevenLabs down, limit) stays on screen for a reading time (0.06 s a letter, at least 2.5 s) and the meeting goes on.
- One `Audio` element for the whole meeting, started by his tap (phones refuse sound without a tap).

## 6. Rights and privacy
Page and every route: the owner only (`governance.is_super`), because CFO / CEO lines hold money and shops' names are spoken. Audit rows:
meeting opened, question asked (its length, not its words), decision. Voice of his question is not stored. `Permissions-Policy` of the
console page alone becomes `microphone=(self)`; camera and place stay closed.

## 7. Where it lives
- `backend/app/services/company_meeting.py`: PEOPLE, CHARTS, `open_meeting`, `ask`, `line_voice`, money check. Meeting memory = `shared_memory`
  (works with more than one server process), 2 hours.
- `backend/app/api/routes/company_meeting.py` prefix `/admin/cc/company-meeting`; faces `GET /admin/console/face/{seat}.webp` (fixed names,
  160 px, cached a day, no secret in them).
- Page part = its own file `backend/app/api/routes/admin_meeting_page.py` (one JS + CSS string joined into the console page), view id
  `meeting`, one entry in `admin_console_nav.py`.
- No app (Dart) change, no Play file, no patch: the Command Center page is opened in the browser.

## 8. Tests
Rights (staff without owner = 403 on each route), a line id of another meeting = 404, free text never spoken, limit reached = words go on,
no fresh report = offer and no cost, `asked=True` twice = one night, a made-up number in an answer is dropped, chart sums equal the usage
meter's, page script runs in Chromium: start -> six speak -> question -> chart -> decision -> end, at 360 px and 1200 px.

## 9. Cost (estimate, the repo's price list)
Voice ~1,500 letters = ~₹5 the first time a day, ₹0 again; a question ~₹0.6 words + ~₹0.7 voice; the night's reports ₹5 to ₹10 as today.

## 10. Open for him (asked after he has tried it)
Every morning by itself with a notification, or only when he taps (built: only when he taps).
