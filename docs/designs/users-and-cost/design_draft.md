# Users and cost until March: design

## 1. Recording (server only, first, because a day not recorded never comes back)
`ai_usage_meter.record()` writes, with each AI call, two more rows:
- `ai_cost_days(day, place, who, work, uses, calls, cost_paise)`: whose cost. place = own / shopchat / join (who = person), shop / customer
  (who = the shop), none. 400 days (`app_records` of the data notice), a person's rows go with the account.
- `ai_cost_hours(day, hour, place, work, uses, calls, cost_paise)`: nobody in it, 800 days. SUMS ARE READ FROM HERE, so a deleted account
  never changes a past month.
work = chat, reasoning (the bigger job after a yes), voice_out, voice_in, photo (read), picture (made), video, web_search.
A use = one request in which that work came to something, however many calls it took. Rupees = the price table at that moment, with GST.
`usage_report.shop_of(path)` says which shop an address works for; a talk (`in_talk`) says it for buying by talk.
Known limit: which talk a voice belongs to is kept in the memory of one server process (as before for `ai_talk_costs`).

## 2. Page "ఖర్చు, రూపాయల్లో" (`costbook`, finance:view) `GET /admin/cc/cost-report?day=YYYY-MM-DD` or `?month=YYYY-MM`
Service `cost_report.py`, reads only. Our own staff and testers are IN the cost (it is real money), said on the page.
1. Two big numbers: what it cost us; what the same use costs at our rates. The second = uses x the rate of that work
   (`AiCredits.settings()["rates_paise"]` with `MIN_RATE_PAISE`), only for places where a person would pay (own, shopchat, shop); free works
   (hearing, a customer talking with a shop, joining) are told "free", never a rupee.
2. By work: uses, cost, our rate, value.
3. By hour: 24 bars, night (9 PM to 5 AM) shaded, and four parts of the day: morning 5-11, noon 11-4, evening 4-9, night 9-5.
   A month also shows its days as bars.
4. Whose: ordinary people, shops, customers of shops, joining, nobody.
5. Per person, per shop, per online order: cost / how many. Nothing recorded = "no data", never 0.
6. Shops by town: `region(address)`; a town with fewer than 3 shops goes into "other towns".
7. Not AI: sign-in SMS (`signin_trace` code_sent x price, ESTIMATE, ten a day free), Google Maps (count only), the bills typed for the month.
8. "Is it enough for our plan prices?": for each online plan the price without GST beside orders x cost per order; only from 30 real orders on.
Each number carries a mark: measured / estimate / typed. Day and month switch, reads again every minute while open, CSV of the page's rows.

## 3. Page "చేరినవాళ్ళు" (`joined`, analytics:view) `GET /admin/cc/join-report?days=7|30|90&testers=0|1`
Service `join_report.py`. People = `auth_accounts` (no shop), shops = `pos_businesses`. Staff never count; testers by a switch.
1. Joined today / 7 / 30 days and a bar a day, people and shops apart.
2. Ways: opened from a shop's link (`shop_link_counts` install), invited (`growth_referrals` REGISTERED), our staff's calls (joined), the rest = "not known".
   Shop-link installs are counts with no person, so ways are told as counts, never as shares of the joined.
3. Where they stop: asked for the code -> got it -> came in (`signin_trace`), then `company_today.ways` for shops and buyers over the period.
4. Came back: of those who joined 8+ days ago, how many used it on another day within 7 days; of those 31+ days ago, in days 8 to 30.
   Only people who joined on or after the first day of `usage_days`. Fewer than 5 people = numbers only, no percent.
5. What they use: areas of `usage_days` with people and uses; said by mic against typed chat.
6. Online orders of a shop in 30 days: 0, 1-99, 100-299, 300 and more (the plan sizes).
Nobody's name or number is on either page; a shop is only counted.

## 4. Not done here
No new collecting from the app, no paid analytics. Town of ordinary people and the way of installing wait for the owner.
