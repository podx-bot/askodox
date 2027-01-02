# "Their goods run out this week" (part B of prepared-for-you; owner agreed 2027-01-02)

Owner: a medical shop gives tablets for a month; before they run out the shop should tell the customer. Rule `every-business-ready`: every shop whose goods run out (water cans, pet food, feed, ink, gas,
milk powder, oil ...), never a list of medicines. STATUS: draft, not reviewed, nothing built.

## 1. What the shop owner sees
- Morning talk / first line of My Business: "ఈ వారం ముగ్గురికి సరుకు అయిపోవచ్చు. వాళ్ళకి మెసేజ్ సిద్ధం చేశాను, చూస్తారా?" -> the names and when -> one yes -> each message opens in HIS WhatsApp, he sends it.
- Asked any time: "ఎవరికి అయిపోతున్నాయి?" in the shop talk.
- Told any time: "రాజుకి 30 రోజుల మాత్రలు ఇచ్చాను" -> yes -> kept: Raju, 30 days. No new box on the bill page.

## 2. What the customer gets
"నమస్తే రాజు గారూ, <shop>. మీరు ఎప్పుడూ తీసుకునేవి ఈ వారం అయిపోవచ్చు. కావాలంటే సిద్ధంగా పెడతాను. ఇలాంటి మెసేజ్ వద్దంటే చెప్పండి." Never the name of a medicine or of anything they bought. At most one a month
from one shop. "వద్దు" told to the shop -> `no messages` for that customer, for ever until they say otherwise.

## 3. How it is known (`runs_out.py`, read only, no AI)
For each customer with a phone and each item of the last 200 days of bills (returns taken off): two purchases or more -> days between, divided by the quantity of the earlier one; the median = how long ONE lasts;
last day + that x last quantity = the day it runs out. Left out: fewer than 2 purchases (3 when the gaps differ by more than half), gaps under 5 days (daily shopping: milk, vegetables), items sold by service.
A told number of days (`pos_runs_out`) wins over the rhythm. "Soon" = from 3 days before to 4 days after. Bought again meanwhile = gone from the list by itself. One line per customer, the earliest item.

## 4. Where it joins
`shop_talk.Desk.look` one more line (RUNS OUT SOON, max 10, permission `customers`) + the existing tool `remind` takes these ids (wa.me link, as dues) + kinds `lasts` {customer, days} and `no_messages`;
morning brief task `runs_out` after `dues`; `home_for_you` line. `automation_log` keeps who was told when (60 days). Nothing is sent by ASKODOX itself; the free shop core stays free.

## 5. Questions for the reviewer
Wrong guesses (a one-time big buy, a family buying for two)? Cost of reading 200 days of bills for a busy shop at each look (index, cached per day)? Is a message without the goods' name clear enough? Does it fit
`winback` (a person in both lists gets one message)? DPDP: using bills for reminders, where is the notice?

## 6. V2: BINDING (after one fresh review, 12 findings; where it differs from the sections above, this wins)
- RHYTHM: at least 3 purchase DAYS (bills of one day merged) of one item, every gap within half of the median gap, median 10..120 days; only `doc_kind='invoice'`, not cancelled, returns taken off by
  `original_line_no`; quantity = `base_qty_milli`, else `qty_milli`; the last quantity over twice the usual = nothing is said. Key = phone (`indian_key`) + normalised item name, inactive items out. The
  rhythm itself is the proof that the goods run out: no flag per kind of shop, no list of goods.
- TOLD DAYS (`pos_runs_out`, one row per shop + phone: days, from, by whom) is the main way for a new shop. A bill of that phone from 7 days before to 10 after the end starts the next round by itself; none = the row rests.
- SURFACES: only the shop talk (server only, no app change). `look` line = id, name, day; NEVER the item (a medicine beside a name is health data). Separate tool `running_out` (permission `customers`), not `remind`. Once a day,
  after an answer that asks nothing: "ఇంకోటి: ఈ వారం N మందికి మీ దగ్గర కొన్నవి అయిపోవచ్చు. మెసేజ్‌లు సిద్ధం చేశాను, చూపించనా?" + the three answers; కాదు = quiet 7 days for this shop. No morning brief, no home_for_you hook.
- KINDS in `shop_reach`: `lasts` {name or phone, number_ends, days} and `no_messages` {name, number_ends, on}; two people with the name = ask the last 4 digits; an unknown name with a phone is added as a customer with the same yes.
- NO DOUBLE MESSAGES: "made ready" is what we know (never "sent"): kept per shop + phone, one in 25 days. `winback` leaves out whoever still has goods, was made ready in 25 days, or said no. Phones with an active
  `refill` / `medicine` plan of this shop (`fu_plans`) are left out.
- THE NO: `pos_no_messages` (shop + keyed hash of the phone), stays after the account is deleted; told days and made-ready dates of that phone go (`erase_in`). Dues reminders are not stopped by it.
- COST: worked out once per shop a day, kept in memory of the process only; at look time only the listed people are checked for newer bills.
- No bills with a name and phone yet = the look line says so ("they can tell you: Raju, 30 days"), never "nobody".
- Privacy page line in the same PR; message in te / hi / en; "the shop sends it", not "the owner" (a cashier with `customers` may too).
