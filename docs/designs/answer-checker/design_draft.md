# The agent that checks the chat's answers (owner 2026-12-29)

Owner: "why can't even small errors be solved ... calculations, answers? Did you put agents for me or not?" Then: "money spent is no problem, I need the result."

## Why
The seven company agents read COUNTS (errors, slow pages, complaints). A wrong sum or a bill nobody asked for ends without an error, so nobody
sees it before him. The correction agent reads only what a person reported.

## What
1. After each chat answer (`/assistant`, `/assistant/stream`, `/calc-bill`) of a STAFF or TESTER number the turn is kept, masked: their words, the
   last turns, a photo's facts, the answer, what the app did (action, card, bill lines). Ordinary people's chats are
   NOT read: that needs the owner's decision and a line in the privacy notice first.
2. By code, free: arithmetic written in the answer (a x b = c, a + b = c, a - b = c) is worked out again; no answer at all.
3. By AI (`anthropic_hard_model`, six turns a call, every 10 minutes when something waits): right / wrong / cannot know. "Cannot know" is its own answer:
   prices, today's facts and the shop's own books are not in front of it. Money: `checker.rupees_a_day` (50), the largest cost is set aside first.
4. A wrong one: the "ASKODOX today" page (what was asked, what was said, why wrong, the right answer) with yes / change / no, one alert to his phone
   (ops alerts), and a line in the quality agent's report.
5. Yes / change = an APPROVED `answer_corrections` row: the brain follows it from the next question. When the APP did the wrong thing (a sum, a bill, a
   page) a lesson is not enough: the row also stays under "code to repair" until it is marked fixed. No = it was fine.

It never changes code and never approves its own finding.

## Limits
A judge can be wrong too: hence his yes. Voice, screens and pages are not read, only the chat. `answer-checker-check.yml` measures it with the real model
on known right and wrong turns.

## Also here
`company.on` is ON by default (his yes 2026-12-29), with one ON / OFF button in the agents' part of the today page.

## V2: at once (owner 2026-12-29 21:14 "when a mistake comes, does it not repair it and answer rightly at once?", plan shown, "Yes")
Same people only: staff and testers.
1. MONEY OR A SUM IN THE ANSWER: held from the first figure on (`Held`; words before it go out as they come), read again, and it goes out repaired. At most
   `HOLD_SECONDS` 12 (a spoken bill 8); then it goes out as it is and 2 applies. A bill two looks call "not asked for" is dropped and the chat's AI answers.
2. ANY OTHER ANSWER goes out as before with `check_id`; the app asks `GET /api/in-app/answer-check/{id}` every 3 s, 14 times, and adds "what I said was wrong,
   this is right" under it (aloud when that turn was spoken, never over the person's own words).
3. WHAT THE PERSON IS TOLD is stricter than what the owner's page shows: two looks that know nothing of each other must both say wrong; a sum only when the
   calculator (`exact_sums`) comes to the same figure from the judge's own rows; never for an answer the calculator itself worked out (kind sum).
4. NEVER changed: an answer while the shop talk waits for a yes (their yes would write the older figure), joining to work, an order's option, words that hid a
   phone number. A turn that drew, opened or wrote something keeps its words; the correction comes under it.
5. A repaired answer still waits on the today page: his yes teaches the brain. The money limit is the same one; when it is used up answers go out unread.

Fresh review (2026-12-29), all repaired: a list cut short is never added up again (`cut`); both looks must come to the SAME figure within one rupee and use no number
that stands nowhere; the correction never takes the place of an open yes / card in the chat (it then stands inside the wrong answer); no voice after Stop or over a newer answer;
a wrong library answer goes also where it was kept in other words; the photo price question is left alone; only that very waiting bill is dropped.
Real model: 8 of 8 wrong turns repaired, 0 of 9 right ones touched; a right answer waits 1 to 3 s, a repaired one 4 to 8 s.

Not done: ordinary people (needs his decision + the privacy line), the page bar's follow-up (a page's answer with money is held and repaired like the chat's).
