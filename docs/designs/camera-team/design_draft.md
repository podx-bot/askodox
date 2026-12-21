# Camera team report (canvas boards 18, 19, 26-31) -- slice 3a

Owner 2026-12-18 (big shop, staff, cameras): "make work easier, not cut jobs; checks 10x faster;
instant alerts for everyone from the CEO to the sweeper". Boards 18/19: each camera is like an
employee; the manager cross-checks the cameras against the books and asks the owner ONE question
at a time; the owner only says yes / no / stop. Board 29: a doubt is never blame -- ask a person to
look. Board 30: no face ID, no per-person watching.

## What the owner / manager sees (top of the existing Camera jobs page, bosses only)

Card "Today's team" (key `askodoxTeamReport`):

1. One row per camera "employee" (Board 18):
   - Bill helper (counter camera asks): "today 40 billed by yes, 3 no, 2 nobody answered" or
     "not set up -- set up" (opens /pos/:id/camera-eyes).
   - Goods-in helper: unloads seen today (camera job items job=goods_in) + supplier bills entered.
   - Stock helper: racks empty now (shop_cameras racks) + stock items fixed today.
   - Cash drawer helper: drawer opens YESTERDAY (phone eyes day box) vs cash bills yesterday.
   - Scale helper: weighings YESTERDAY (eyes day box sales_n) vs weighed bills yesterday.
   - Night summary: on / off (existing switch).
   - Gate, kitchen, tables, floor, fire: "not yet" (existing NOT_YET list, unchanged).
   A row with nothing set up says what it needs in one line and has one "Set up" tap; never empty.
2. "Fix speed": avg minutes from a camera job opening to done today (existing avg_fix_min), and
   "camera did N of M" -- the honest 10x line (Board 26): only what was really done.
3. Cross-check questions, ONE at a time (Board 19), yes / no / stop:
   - Q_scale (yesterday): eyes sales_n > weighed bills + slack ->
     "Yesterday the scale weighed N times, M bills had weighed items. Open yesterday's sales to look?"
     yes -> /pos/:id/day?date=Y ; no -> hidden for today ; stop -> no more questions on this phone.
   - Q_drawer (yesterday): drawer opens > cash payments + slack -> same shape, opens the day page.
   - Q_goods (today): goods_in items made today >= 1 and supplier bills today = 0 ->
     "Goods came in today, no supplier bill yet. Enter the bill now?" yes -> /pos/:id/purchase/new.
   - Q_racks (now): racks empty now >= 1 -> "N racks look empty. Make an order?" yes -> /pos/:id/purchase-orders.
   - Q_asks (today): counter asks nobody answered >= 3 -> "N counter asks had no answer. See them?"
     yes -> /pos/:id/sale.
   Order: today's money items first (goods, asks), then yesterday's, then racks.
   Wording never says "missing", "theft" or a person's name: "the numbers differ, please look".
   slack = max(2, 10% of the bigger number) -- a platform setting `team.check_slack_pct` (0..100,
   default 10) and `team.check_slack_min` (0..50, default 2), never a fixed rule.

## Why yesterday for the phone numbers
The phone camera's day box (eyes_runner `_dayEnd`) is sealed and sent only when the working day
ends; there is no live box. So drawer and scale checks are always about the finished day, and the
card says "yesterday" plainly. Server numbers (bills, purchases, counter asks, job items, racks)
are live for today.

## Server
`CameraJobs.view` for bosses adds `team`:
  { day, yesterday,
    bills: {today: {all, cash, upi, weighed}, yesterday: {...}},  # pos_invoices + pos_payments + lines.weight
    supplier_bills_today,                                          # pos_purchases created today (IST)
    asks_today: {yes, no, none},                                   # CounterCamera.day_counts
    jobs_today: {bill:{made,camera,hand,open}, goods_in:{...}, stock:{...}},
    racks_empty_now,                                               # shop_cameras latest rack states today
    slack: {pct, min} }
Only shop totals, no per-person data. Tables may be missing (new shop) -> zeros, never an error.
Staff (non-boss) never get `team`.

## Phone
camera_jobs_screen: when `team` is present, read the eyes book for `yesterday`
(AskodoxEyesBookStore.sync/load + key, same as the camera eyes page; any error -> eyes rows say
"phone camera numbers come after the day ends"), build rows + questions in a pure function
`askodoxTeamChecks(team, eyesBox, te)` (unit-tested), show the first unanswered question.
no -> SharedPreferences `askodoxTeamNo:<biz>:<day>:<q>`; stop -> `askodoxTeamStop:<biz>` with a
small "questions off -- turn on" link to undo.

## Every kit / every setup
- Phone camera only: bill-helper + scale + drawer rows work (eyes box); goods/stock rows show
  "add a camera at the back / at the racks" (Board 28 suggestion) with Set up.
- DVR only: goods / stock / racks rows work; scale and drawer rows say they need the phone at the counter.
- No cameras at all: the card shows one line "no camera yet -- set up" and no questions.
- Kits with no weighing (salon, clothing...): Q_scale never shows (sales_n absent / 0).
- Restaurants: same rows; kitchen / tables stay "not yet".

## Not in this slice (said on the card's not-yet list)
Gate in/out counts vs bills, item-level stock in - sold vs seen (Board 29), staff voice
questions, chain / region views (Board 30), edge box for 40+ cameras (Board 31).

## Tests
Backend: team block present for owner/manager, absent for staff; zeros on a fresh shop; bills split
cash / upi / weighed; supplier bills today; racks empty now; settings read.
Widget: rows for phone-only / DVR-only / none; Q_goods shows, no hides it for today, stop hides all;
pure-function tests for slack and order.

## 6. Binding decisions after 2 reviews (these override the sections above)
1. The phone DOES send live boxes (counts every 5 min, one box per sale), but only a paired phone
   holds the eyes key; a manager's phone usually can't read them, and the server must never get
   decrypted eyes numbers. So this card does NOT read the eyes book. Scale-vs-bills and drawer are
   already done well by the camera eyes day close (kg vs bill kg, missing list, learning mode,
   salesOff, answers). The card shows ONE row "Scale and cash drawer" that opens
   /pos/:id/camera-eyes?card=sales. No Q_scale, no Q_drawer (drawer opens include change and
   expenses -- a question would fire every day).
2. Q_asks counts only `expired` counter asks (by_hand = billed by hand = work done; stopped = owner
   said stop). day_counts gains `expired` separately. Telugu: "కెమెరా అడిగిన N కి జవాబు రాలేదు".
   It opens the Camera jobs bill list? No -- /sale doesn't list expired asks; so Q_asks is shown as
   an info line with the number, not a question with a link.
3. Q_goods is tied to camera arrivals (camera_job_items job=goods_in, any src) made in the last 2
   days with no non-cancelled purchase created (IST) since that arrival. yes -> /pos/:id/purchase/new;
   "later" = no = asked again tomorrow. Supplier bills that come days later are normal, so the
   question waits 3 hours after the arrival before it shows.
4. Q_racks dropped: rack_empty already opens a stock job and pushes it to staff. Instead the stock
   row shows "racks empty now" and "stock jobs that closed by time without a fix today" (done_how=time).
5. Racks are read straight from shop_camera_reads (no `reports` permission call inside view()).
6. Rows come from `_offered()` jobs/needs; a row whose job the kit doesn't offer is left out (a salon
   gets no goods-in row, no nag). Cash drawer leaves NOT_YET only when the eyes row exists... kept on
   NOT_YET as "cash drawer by the shop's CCTV" (the DVR drawer detector is still not built); the eyes
   row is "scale and drawer (counter phone)".
7. Wording: "camera spotted N, cleared by camera M, by hand K" -- never "camera did the work".
8. Questions state is server-side per person: table camera_job_team_answers(business_id, user,
   day, q, answer) ; stop = a row with q='*'. Settings: `team.goods_wait_min` (platform, 0..1440,
   default 180). No slack settings needed now (no count-vs-count questions).
9. All rows and questions in Telugu first (te) with en beside, buttons అవును / కాదు / ఆపు.
10. No cash/UPI split in this slice (needs payment joins and split rules) -- bills today = count of
   non-cancelled invoices only. Day = IST calendar day for every server number (the eyes night-window
   day is used only inside the camera eyes page).
