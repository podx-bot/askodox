# The agent that checks the chat's answers (owner 2026-12-29)

Owner: "why can't even small errors be solved ... calculations, answers? Did you put agents for me or not?" Then: "money spent is no problem, I need the result."

## Why
The seven company agents read COUNTS (errors, slow pages, complaints). A wrong sum or a bill nobody asked for ends without an error, so nobody
sees it before him. The correction agent reads only what a person reported.

## What
1. `note`: after each chat answer (`/assistant`, `/assistant/stream`, `/calc-bill`) of a STAFF or TESTER number the turn is kept, masked: their words, the
   last turns, a photo's facts, the answer, what the app did (action, card, bill lines). In a thread: the answer never waits. Ordinary people's chats are
   NOT read: that needs the owner's decision and a line in the privacy notice first.
2. By code, free: arithmetic written in the answer (a x b = c, a + b = c, a - b = c) is worked out again; no answer at all.
3. By AI (`anthropic_hard_model`, six turns a call, every 10 minutes when something waits): right / wrong / cannot know. "Cannot know" is its own answer:
   prices, today's facts and the shop's own books are not in front of it. Money: `checker.rupees_a_day` (50), the largest cost is set aside first.
4. A wrong one: the "ASKODOX today" page (what was asked, what was said, why wrong, the right answer) with yes / change / no, one alert to his phone
   (ops alerts), and a line in the quality agent's report.
5. Yes / change = an APPROVED `answer_corrections` row: the brain follows it from the next question. When the APP did the wrong thing (a sum, a bill, a
   page) a lesson is not enough: the row also stays under "code to repair" until it is marked fixed. No = it was fine.

It never changes code, never answers a customer, never approves its own finding.

## Limits
A judge can be wrong too: hence his yes. Voice, screens and pages are not read, only the chat. `answer-checker-check.yml` measures it with the real model
on known right and wrong turns.

## Also here
`company.on` is ON by default (his yes 2026-12-29), with one ON / OFF button in the agents' part of the today page.
