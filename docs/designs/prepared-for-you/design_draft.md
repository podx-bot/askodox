# "I have prepared this for you" (owner 2027-01-02, after a video of an app full of personal tools)

Owner: "We have such features on the Me side (medicines, hospital, medical shop, saving a warranty bill). By the talk, when something related comes, whether they asked or not, AFTER that talk is
finished say: I have prepared this for you, will you look at it once? And show it step by step: how to add, how to save." Agreed order: right after one-name-on-top (live, PR 1270), together with it the
refill reminder a medical shop gets from its own bill (part B, built after A).

Standing rules that bind it: no fixed cards / sentences in the talk, only the last paper may be fixed; the AI decides, code only stops; three answers అవును / సరిచెయ్యి / కాదు; every language; nothing is
saved before a yes; never an advert; health words never leave the person's own account; no extra AI call per answer (cost).

## A. What the person sees
1. Their father's tablets were the matter ("ఉదయం 8, రాత్రి 8 వేసుకోవాలి, మర్చిపోతున్నారు"); ASKODOX answers it. The same answer ends with the AI's own line: "నాన్నగారి మాత్రలకి గుర్తు సిద్ధం చేశాను: రోజూ ఉదయం 8,
   రాత్రి 8. ఒకసారి చూస్తారా?" At the side of the chat: చూపించు / వద్దు.
2. చూపించు -> the paper in the talk: title + 2-5 rows (label: value), filled with THEIR words; a value ASKODOX had to choose itself (a time nobody said) says "మార్చొచ్చు". అవును / సరిచెయ్యి / కాదు.
3. సరిచెయ్యి -> "ఏం మార్చాలి?" and their next words (typed or spoken) bring the corrected paper. No form.
4. అవును -> kept; one line says where it lives and how to add the next by talking ("గుర్తులు & దాచినవి లో ఉంది. ఇంకోటి కావాలంటే చాట్‌లో చెప్పండి చాలు"), one button opens that page.
Warranty: after the yes the paper asks for the bill's photo (one button, camera), because a warranty without its bill is worth little.

## B. Who decides (server `prepared.py`, capability `prepared`, signed-in people only)
The answering AI gets one short block (KINDS = data rows) and may return, in the JSON it gives anyway, `prepared` = {kind, line, title, fields}. Told: only when this answer settles their matter or their
words have just closed it; nothing of yours is still asked; exactly one fits; it is worth keeping for THIS person; never for something in ALREADY (what they have, what was offered); never in a sad,
urgent, angry or safety talk; never as an advert; if nothing fits leave it out, that is the normal case.
| kind | fields | kept by | page |
|---|---|---|---|
| reminder | what, at [HH:MM], every day / week / month / once, on (date) | skill engine recipe, `notify` block, one per time (max 4) | /skills |
| to_pay | what, rupees, pay_on, every | `due_reminders` | /me/due-reminders |
| warranty | item, shop, bought_on, months | the PHONE only (`vault`): the app saves it | /me/vault |
| list | items [] | the home's `family_lists` | /me/family-list |
Code (STOPS only, `take`): unknown kind / empty what / a past date -> dropped; every number, date and name in the fields must stand in the person's own words of this talk (times: the hour; a weekday word gives its
date), else that field is emptied and, for a time, filled with a plain default marked `chosen`; the reply asks something, `next_question`, `ask_side`, an open search (`search_ready`), `unsafe`, a crisis line, a
shop-talk answer, a guest -> dropped; at most 2 offers a day, the same thing never twice in 90 days, a kind said no to is quiet 30 days (table `prepared_offers`: user, kind, a hash of the title, day, answer;
no words). `line` is appended to the reply by code (the advice path writes its own reply), also when spoken.
Changing: the app sends the open paper back (`work.paper`), the block then says PAPER ON THE SCREEN and the AI returns it whole, corrected.
Routes: POST /api/me/prepared/keep {kind, fields, lang} (server checks again, writes, answers {line, route}), POST /api/me/prepared/no {kind}. Account deletion removes the table rows; the kept things are in
their own stores, which are deleted already.
Older apps: nothing changes (no capability).

## C. App
`decision.prepared` -> kept with the turn; side chips; `AskodoxPreparedPaper` (one widget for every kind: rows only). Said / typed answers go the same way as the other yes rows (`_confirmByTurn`). Snapshot keeps
an unanswered paper so an old talk still shows it. In the history of the talk the paper is words, so the AI knows it was offered.

## D. Part B: refill from the shop's bill (after A)
A bill with the customer's number and goods that run out -> the day: (a) the customer's own rhythm (the same item bought twice or more: median gap), else (b) one tap on the bill card ("రోజుకి ఎన్ని?" 1 / 2 / 3), else
nothing. Two days before, the shop's morning talk says "3 customers run out this week", one yes sends. The message never names the medicine. ASKODOX users in the app, others = the shop's own WhatsApp draft.
Kept for it: bill id, day, 60 days; the customer can say stop. Every shop whose goods run out (water cans, pet food, feed, ink): the kit says so, never a list of medicines.

## E. Checks
Real model `prepared_check.py` (25 talks, 5 languages): offers where a thing was settled (tablets, EMI day, fridge bought with a shop and date, groceries, exam date, vehicle service, school fee); silent where nothing fits
(match score, a joke, a loss in the family, an unfinished question, already has one, said no). Target: 0 offers in the silent ones, 80% right in the others. Tests + pictures of the real app.
