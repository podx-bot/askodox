# Command Center: new map, usage report, support desk, new Home

Owner, 2026-12-16 (Telugu, shortened): "Who uses it, how much, how; how much for business, which business how much; how
much the daily users use; these analytics, statistics, reports; what we need to know in order to grow; everything about
customer support -- audit the Command Center, rearrange it neatly, look at every option and put it where it belongs. The
design is good." (The design = teal + gold phone-first dashboard pictures: status strip, colour tiles, one button per alert.)

## 1. Map (admin_console_nav.py)
Today: 5 headings (2026-12-01), 105 pages; "డబ్బు & వ్యాపారం" alone holds 37 pages and mixes payments, growth, analytics
and customers' complaints. `_FIVE` re-groups ten old headings. New: seven headings by the QUESTION a person comes with;
every page stays listed exactly once, ids and permissions do not change (old links `#payments` keep working).

1. today "ఈరోజు పని": dashboard, workqueue, approvals, assistant, incidents
2. usage "వాడకం & రిపోర్ట్లు": usage (NEW), shopretention, analytics, outbound, screenguide, events | grow: insights,
   demand, demand_alert_rules, outcomes, featurerequests, automations
3. support "కస్టమర్ సపోర్ట్": supportdesk (NEW), support, feedback_reports, rechargeshops, phonereports | what people could
   not understand: pagefeedback, guidefeedback, answer_corrections, interview_lessons, resultdiag | testers: early_access, eadash
4. money "డబ్బు & Offers": revenue, payments, commissions, plans, ads, offers, referrals, affiliate links
5. catalogue "Items, AI & Videos": items, categories, sources, AI answers, skills, videos
6. people "మనుషులు & Messages": accounts, KYC, delivery, staff, notifications
7. system "System & Settings": apibilling, sourcehealth, readiness, selfheal, connections, settings, testing + testreset, audit
Placement is DATA: `_PLACES` = heading -> [(category, [page ids])]; a page missing from it falls into its old place (never
lost) and a test fails so it gets placed.

## 2. Usage report (services/usage_report.py, GET /admin/cc/usage?days=1|7|30&team=0|1, analytics:view)
CAPTURE: AiUsageUserMiddleware already knows the signed user of each request. After a request it calls
`usage_report.note(user, method, path, status, side)`: memory only, no database on the event loop. A USE = a successful
(status < 400) POST / PUT / PATCH / DELETE that a person makes by hand. `AREAS` = data: path prefix -> (side, area);
`BACKGROUND` = prefixes a phone sends by itself (push tokens, device health, payment-alert events, camera relays, traces,
session checks, client errors, location points) -> not counted. Reads (GET) are not counted: open pages poll.
Shop work `/api/pos/businesses/{id}/...` = side business with the shop id (a successful answer means the person is a
member). Chat has no side in its path: the chat route says it once (`ai_usage_meter.note_side("business")` on the shared
per-request object when the app sent seller mode without buyer mode); otherwise personal.
MINUTES = number of different clock minutes with at least one use, per person per day per side: "at least this long", never
called exact time.
Periodic job `usage_flush` (60 s) writes table `usage_days(day, user_id, business_id, side, area, uses)` and
`usage_minutes(day, user_id, side, minutes)`, India days; purge after 400 days. A restart loses at most the last minute.
No words, amounts, names or pages are kept, only area counts.
REPORT: as_of, since (first counted day, shown on the page: "లెక్క ఈ రోజు నుంచి మొదలైంది"), people (today / 7 / 30; only
own use / only business / both), daily people (used on 5+ of the last 7 days) with average uses + minutes a day, trend by
day split own / business, areas, business kinds (category of the shop from its Business Kit pick: shops, worked in 7 / 30
days, uses, bills -- this part has full history from shop_activity_days), top people (last 4 digits only; shop name + kind
only with users:view), growth questions answered from data (are new people staying? which kind uses most? which area is
unused? who stopped?) each with a button to the page that acts on it. No data = "ఇంకా తెలియదు", never a guess.
Team and testers (staff + tester numbers) left out unless team=1.
DELETE: both tables go with account deletion and with the test reset. RETENTION line + website privacy wording: counts only.

## 3. Support desk (GET /admin/cc/support-desk, support:view)
One page: tickets open / overdue / due soon, wrong answers unread, page advice new, features asked new, recharge tickets
open, phone reports 7 days; each a tile that opens its page; only blocks the staff member may see; then the oldest
waiting tickets first. Read only.

## 4. Home look
Console colours -> cream / teal / gold tokens (one :root block), ASKODOX logo teal tile. Home = greeting, status strip
(existing readiness / incidents data), six colour tiles (urgent, people today, shops this week, support waiting, API quota
lowest %, errors), then today's to-do cards, then the headings. A tile with no permission or no data is not drawn.
Not in this round: bills + GST locker, push alerts, build-failure reading (next round).

## 5. After two fresh reviews (2026-12-16) -- binding
- Calls a phone sends alone, previews and guesses are listed as patterns in `usage_report.BACKGROUND`, each found in the
  app's own callers; a route whose path cannot tell says `note_side("none")` (recharge card refresh, price preview).
- Deleted people: rows go in `erase_account`, unwritten counts in `forget`, and `flush` drops anyone whose sign-in is older
  than `account_deletions.deleted_at`.
- `/api/pos/me/*` is the person's own side (bills, bookings, tickets); only branches, order-rules, advances are shop work.
- "Used" = did something; the page says so. Shop names and kinds per person only with users:view.
- Testers are counted by default (today nearly everyone is a tester) with a switch to leave them out; our staff never.
- Flush also at shutdown. Service made at app start, never on the first request.
- Support: waiting = not resolved / closed and not WAITING_FOR_USER; wrong answers = status NEW.
- Not done here: unsigned voice transcription and browse-only visits are not counted; a desk kiosk counts as its shop.
