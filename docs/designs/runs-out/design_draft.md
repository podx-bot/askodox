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
