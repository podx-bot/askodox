# "I have prepared this for you" (owner 2027-01-02, after a video of an app full of personal tools)

Owner: "We have such features on the Me side (medicines, hospital, medical shop, saving a warranty bill). By the talk, when something related comes, whether they asked or not, AFTER that talk is
finished say: I have prepared this for you, will you look once? And show it step by step: how to add, how to save." Order agreed with him: right after one-name-on-top; together with it the refill
reminder a medical shop gets from its own bill. STATUS: draft, not reviewed, nothing built.

## 1. What the person sees
Their father's sugar tablets were the matter; it is answered; they say "సరే". The same answer ends: "నాన్నగారి మాత్రలకి గుర్తు సిద్ధం చేశాను: రోజూ ఉదయం 8, రాత్రి 8. ఒకసారి చూస్తారా?"
చూపించు -> the thing itself, filled with THEIR words (three or four lines, like a bill: the only fixed part) -> అవును / సరిచెయ్యి / కాదు -> saved -> "ఇక్కడ ఉంటుంది" opens the page with the saved row lit, and says
in one line how to add the next one by talking.
No list of features, no advert, no fixed sentence: the AI writes the line; the paper is the same for every kind (`label: value` rows chosen by the AI, as on the full bill).

## 2. Who decides
The AI, in the answer it gives anyway (no second call): `prepared` = {kind, title, rows, save} only when ALL hold: the matter they came for is finished (answered, bought, thanked), nothing of ours is open,
one KIND truly fits, every value was said in this talk. Code draws the lines: values must stand in their own words (`my_places._stands`), once per talk, at most two a day, never after "no" for the same
kind within 30 days, never in a sad / urgent / safety talk (crisis block), never for a guest (nothing could be kept).
KINDS = data, a floor (never "disease -> page"): each row = what it is for, which values it needs, where it is kept, the page that shows it.
| kind | needs | kept by | page |
|---|---|---|---|
| reminder | what, when (once / daily at / every N days or months) | skill engine recipe (`notify`), server | /skills |
| warranty | thing, shop, bought on, months | the phone only (`vault`), photo asked after the yes | /me/vault |
| to_pay | what, amount, date | `due_reminders` | /me/due-reminders |
| list | things to buy | family list | /me/family-list |
| refill | what runs out, on which day | reminder | /skills |
A missing value = asked in the paper (one box), never guessed. Medicine: ONLY the times they said, never a dose, never advice.

## 3. Medical shops: refill from the bill
What exists: expiry page, stock answers, prescription photo orders, a refill plan set by hand (`followup_plans` template `refill`).
New: a bill with a tablet strip and the customer's number -> the day it runs out: (a) the customer's own rhythm (bought the same thing twice before: the usual gap), else (b) one tap on the bill card "రోజుకి ఎన్ని?"
1 / 2 / 3, else nothing. Two days before: the shop sees "3 customers run out this week" in the morning talk, one yes sends. The message never names the medicine ("మీ మందులు అయిపోయే రోజు దగ్గరపడింది. మళ్లీ కావాలా?").
ASKODOX users in the app, others = the shop's own WhatsApp draft. Health data: only the day and the bill's id are kept for it, 60 days; the customer can say stop.
Same engine for every shop whose goods run out (pet food, water cans, feed, printer ink): the KIND of goods comes from the kit, not a list of medicines.

## 4. Questions for the fresh reviewer
Is "the matter is finished" something the AI can tell? What if the person shares the phone? Does a warranty paper without a photo help? Cost: no extra AI call in the talk?
