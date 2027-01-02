# "I have prepared this for you" (owner 2027-01-02, after a video of an app full of personal tools)

Owner: "We have such features on the Me side (medicines, hospital, medical shop, saving a warranty bill). By the talk, when something related comes, whether they asked or not, AFTER that talk is
finished say: I have prepared this for you, will you look at it once? And show it step by step: how to add, how to save." Agreed order: right after one-name-on-top (live, PR 1270), together with it the
refill reminder a medical shop gets from its own bill (part B, its own design after this one).

STATUS: V2, binding. V1 had one fresh review (14 findings); what changed is in section 6.

Rules that bind it: no fixed cards in the talk; the AI decides, code only stops; three answers అవును / సరిచెయ్యి / కాదు; every language; nothing kept before a yes; never an advert; no extra AI call on an
ordinary answer.

## 1. What the person sees
1. Father's tablets were the matter ("ఉదయం 8, రాత్రి 8 వేసుకోవాలి, మర్చిపోతున్నారు"). ASKODOX answers it. The answer ends with one more line of its own: "నాన్నగారి మాత్రలకి ఉదయం 8, రాత్రి 8 గుర్తు సిద్ధం చేశాను,
   ఒకసారి చూస్తారా?" Choices at the side: చూపించు / వద్దు.
2. చూపించు (tapped), or a bare yes -> it is read out in the talk, as words: what, when, how it comes ("ఫోన్‌కి నోటిఫికేషన్ వస్తుంది"). "ఇలా ఉంచనా?" అవును / సరిచెయ్యి / కాదు.
3. సరిచెయ్యి, or simply the change ("రాత్రి 9 కి") -> read out again. A time nobody told is asked, never guessed.
4. అవును -> kept. It says where it lives and how the next one is added ("ఇంకోటి కావాలంటే చాట్‌లో చెప్పండి చాలు") and one button opens the page.
Asked by the person ("రోజూ 6 కి నీళ్లు గుర్తు చెయ్యి") = straight to step 2, the same words. (Before: a 2,500-token skill draft on a page of its own.)

## 2. Two parts on the server
**The offer.** (V3 after the first real-model run: as a field of the long routing prompt the small model overlooked it, 4 of 11.) The small PLANNER that runs before every answer has one more field,
`keep` = "" / "asked" / "later": did THEIR words hold a fact that matters to them again. No extra call on an ordinary answer. "later" -> `keep_talk.prepare` runs BESIDE the answer: one small call with one tool per
kind (remind / warranty / pay / list / nothing), which also writes the one line; dates and times are checked by code, so what is offered is truly ready and "show" needs no AI. It knows what is kept and what was
offered. Exactly one; `nothing` in a sad, urgent, angry or dangerous talk. "asked" -> the talk below at once, before the long prompt. Code (`prepared.py`) stops it: guest, a page's own bar, no Claude key, a search or a card of this answer, `unsafe` / crisis, a question at the end of the final reply, a running talk, 2 a day, the same kind +
about in 90 days, a kind refused in the last 30 days, 3 offers in a row refused or passed over = 30 days quiet. The line goes in after every other step, before `[[more]]`, in the letters they read; a long answer is asked to end without a question; the
"shall I do it fully?" line is left out of that answer. Kept: `prepared_offers` (user, kind, about sealed, day, answer), 90 days, deleted with the account. An answer with an offer is never kept for others.
**The talk** (`keep_talk.py`, sibling of `to_pay_talk.py`: same shape, same store, its own state key). Starts with the offer's chip, a bare yes right after the offer, `asked`, or when `to_pay_talk.perhaps` found a
reminder that is not about paying. Tools: `remind`, `warranty`, `list`, `say` (only for something missing), `confirm`, `drop`, `stop`, `where`, `pay` (hands over to the older talk), `leave`. Code finds dates, checks
times, writes only after the yes. kind to_pay goes to `to_pay_talk` as it is.

## 3. Where things are kept
| kind | store | page |
|---|---|---|
| reminder | `me_due_reminders`, new kind `remember` + `times` ("08:00,20:00") + `days` ("0,2,4"); `remind_at` = the next moment, moved on by itself after each push; missed by more than 2 h = skipped | /me/due-reminders, now named గుర్తులు / Reminders |
| to_pay | the same table, as today | the same |
| warranty | the PHONE's shelf only; the answer carries `keep` and the app saves it, then offers the bill's photo for THAT paper (no AI read). Only for apps that send `keep_on_phone` | /me/vault |
| list | the home's `family_lists`; the question says how many others will see it; never on the shop's side | /me/family-list |
Why not the skill engine: its push is low priority and can be muted with "notices", it runs 40 a minute for everybody, a judge reads the words to make a public copy, and it has no "every month".
It stays for what needs the web, AI or a condition.

## 4. App (one patch)
`keep` of a decision -> vault -> button; `/me/vault?paper=<id>` adds a photo to a kept paper; the reminders page shows times instead of "Paid" for `remember` rows; the page's new name. An app without the patch
already gets reminders, to-pay and list, because all of it is words + the usual choices.

## 5. Checks
Real model `prepared_check.py`: about 25 talks, 5 languages. Offered: tablets with times, EMI day, a fridge bought with shop and date, groceries, exam date, vehicle service, school fee. Silent: match
score, a joke, a death in the family, chest pain, an unfinished question, already kept, "no" before, a shop's own work. Target 0 in the silent ones, 80% of the others. Then each offer taken to its end: show -> change
-> yes -> what stands in the store. Tests for the clock (`times`, `days`, month ends, late server).

## 6. Review of V1 -> what was done
1 silent carrier, 7 month, 10 judge, 13 page: reminders live in `me_due_reminders` (`must` push), not in skills. 2 older paths, 4 lost fields, 8 two kinds of yes: the offer is only a line; the paper is a talk of
its own with its own state, exactly as `to_pay`. 3 never appears: "ends without a question" is told to the AI, the deep-think line steps back, TELL no longer names these four. 5 own words: no word check in
the offer; in the talk times and dates are code's and a missing one is asked. 6 medicine times: never guessed. 9 repeat guard: kind + about, KEPT goes along with what ASKODOX knows of the person.
11 place of the line. 12 list tells who sees it; the photo joins the kept paper. 14 the checker is told of the offer.
Not taken: a lock-screen text without the matter ("మీ గుర్తు: 8 గంటలు"): a reminder that does not say what is useless, and they hear the exact words before their yes. One a day instead of two: two, but
three unanswered in a row = a month of silence.
