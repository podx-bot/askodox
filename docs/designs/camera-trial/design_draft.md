# Camera trial: 3-day look, report, estimate, setup plan (owner 2026-12-18)

Canvas "counter camera" boards 20-37 (big shop team, camera roles, instant alerts, trial, report, estimate, every
business, setup plan). This draft builds **slice 1: the camera trial** (boards 32-37). Slices 2 and 3 are planned at
the end and get their own drafts.

## 1. What the owner asked (his words, short)

* 08:01 "First, at the introduction, ask THEIR permission; if they have no DVR, set up cameras; read 2-3 days; give a
  detailed report with pictures and graphs, and a monthly cost estimate up front."
* 08:03 "After they accept, give the whole setup plan: what they have, what to buy, we connect, about 10 days, how the
  work flows -- pre-planned for every Business Kit."
* Standing rules: every feature for ALL Business Kits; the phone camera alone must work (CCTV / DVR / old phones are
  extras, any number); the owner only says yes / no / stop; tell, show and do.

## 2. Hard rules (binding)

1. **Permission first, by the shop's owner or manager themselves**, in the app, on their own phone (role owner or
   manager). ASKODOX staff or a salesperson can never start a trial for a shop. The consent text version is stored.
2. **No face identification of any person, ever.** Counts and spot states only. Pictures kept for the report are
   face-blurred on the phone BEFORE they leave it (ML Kit face *detection* -> blur; no recognition).
3. **DVR / CCTV read only.** The DVR password stays on the shop phone (as today in shop cameras). We change nothing on
   the DVR.
4. **No alerts during the trial** (board 33): the trial adds no push to anyone except "your report is ready" to the
   person who said yes. Alarms the shop ALREADY had on (camera eyes night guard) keep working unchanged.
5. **"No" deletes what was seen** (board 32): trial pictures, readings taken since the trial began on cameras that
   were set up FOR the trial, and the camera phone registered for the trial. The small numbers summary (no pictures)
   stays with the owner as his own record (board 36 "keep the report"). If the shop already used cameras before the
   trial, only the trial's extras (pictures, report) are deleted: their own daily counts are theirs.
6. **No invented money.** Fees and prices are Command Center settings; 0 = not decided -> the app says
   "ఇంకా నిర్ణయించలేదు / not decided yet". No "hours saved" or rupee value is claimed from 3 days; findings show
   what was SEEN (minutes, counts, hours), and the report says the 30 days after setup measure the change.
7. **Private rooms** (salon, clothing: `private_rooms` in camera eyes plans): the consent card and the setup plan say
   "never a camera in a trial / changing room".
8. Buying cameras / phones, paying, signing a contract are the owner's own decisions: the app only lists them.

## 3. Flow (yes / no / stop)

```
owner opens Camera eyes (or the trial link)            state: none
  card "3 days look, free report"  [అనుమతి ఇస్తున్నా] [కాదు] [ఆపు]
     yes -> consented+watching (ends_at = now + kit days)    no -> card hides for 7 days    stop -> never again
watching: progress card (cameras joined, day x of y, readings so far) [కెమెరాలు కలపండి] [ఆపు = end + delete]
ends_at passed (periodic job) -> state report, ONE push "your camera report is ready" to the consenting person
report: graphs, findings, moment pictures, estimate with 3 plans
     [అవును + plan] -> state yes: setup plan (have / buy / we do / days / flow)
     [కాదు] -> state no: delete (rule 5)            [ఆపు] -> state stopped: delete (rule 5), card never again
```

The owner can open the report early ("so far") while watching; the final one comes at the end.

## 4. Per Business Kit data (board 36) -- `KIT_TRIAL`, one row for EVERY camera-eyes plan kind

| kind | cameras (min-max) | trial days | setup days | what the report looks at first |
|---|---|---|---|---|
| kirana, general, stationery, vegetables, bakery, meat_fish | 1-4 | 1 | 1 | counter wait, scale sold vs billed, stock arrival |
| restaurant | 2-6 | 3 | 3 | tables, kitchen, counter wait |
| pharmacy, salon, repair, clothing, electronics, jewellery, hardware | 2-6 | 3 | 3 | counter wait, people vs bills |
| supermarket | 10-70 | 3 | 10 | queues, empty racks, counters staffed |
| wholesale | 4-20 | 3 | 7 | unloading, scale, gate |

A test checks every `camera_eyes.PLANS` key (which already covers every `pos_store.TEMPLATES` key) has a row.
Unknown kinds fall back to `general`.

## 5. Where the report's numbers come from (nothing new is watched)

* **Shop cameras (DVR still pictures, server numbers)** `shop_camera_reads` for the trial days: people seen per hour
  (peak), rack empty readings x every_min = empty minutes per rack, counter seen unstaffed while people were seen.
* **Bills** `pos_invoices` (doc_kind invoice, not cancelled) per hour from `issued_at` for the same days.
* **Camera eyes** (phone camera / old phones / DVR, on-device, sealed): the owner phone already opens the day boxes
  (`book.reports[day]`) -- the trial screen shows those lines for the trial days next to the server numbers.

Findings are rules as data (thresholds in code, words te/en), each with the number that triggered it:

| rule | when | finding |
|---|---|---|
| busy_no_bills | hour with people peak >= 4 and bills that hour < peak/2 | "At 6-7 pm up to N people, only M bills: an extra billing hand at that hour" |
| rack_empty | a rack empty >= 30 min in a day | "Rack X empty about N minutes: refill earlier" |
| counter_alone | counter unstaffed >= 3 readings while people were seen | "Counter empty N times while customers were in" |
| eyes lines | from camera eyes day boxes | shown as they are (queue peaks, scale sold vs billed, drawer) |

## 6. Moment pictures (board 34)

While a trial is **watching**, the server's shop-camera `read` answer adds `trial_moment: "<reason>"` when that
reading is notable (the day's people peak for that camera, or a rack turning empty) and the trial still has room.
The shop phone then face-blurs the SAME picture (`askodoxEyesBlurForGuess`, already in the app) and posts it to
`/camera-trial/moment`. Limits: 8 pictures per trial, 400 KB each, JPEG only, owner/manager only can see them,
deleted on no / stop, and 30 days after the trial ends whatever the answer. If blurring fails the picture is not sent.

## 7. Estimate (board 35)

Three plans from the kit row and what is joined now:

1. **ఇప్పుడున్నవాటితో / With what you have**: cameras joined now (at least 1 = this phone).
2. **సరిపడా / Enough**: the kit's `min` (or joined+1 if that is more).
3. **పూర్తిగా / Full**: the kit's `max`.

Each plan: cameras, how many to buy (plan - joined), one-time range = to_buy x `trial.cam_price_low_inr` ..
`_high_inr` (0 = "price at your local shop"), monthly = `trial.fee_base_inr` + cameras x `trial.fee_per_camera_inr`
(both 0 = "not decided yet"), setup days. Old phones count as cameras (the app's helper phones). Prices are
settings in the Command Center (`platform_settings` bounds), never fixed in code or the app.

## 8. Setup plan after yes (board 37)

Built from the chosen plan and kit: **have** (cameras joined, this phone), **buy** (count + "your CCTV person or any
local shop"), **we do** (connect, give each camera its job, staff phones, first night report). Day steps scale with
the kit's setup days: 1 day -> one-day list; 3 -> 3 steps; 7-10 -> the board's 10-day list (buy/install, connect +
jobs, staff phones + 5-min voice intro, alerts test, gate/dock, full on). Flow line: camera -> right person's phone ->
done tick -> night report. Each step has a button to the existing page that does it (cameras page, camera eyes, staff
members) -- the plan does not invent pages that are not built (roles + routed alerts come in slice 2 and the plan
says "coming").

## 9. Server

`backend/app/services/camera_trial.py`, table:

```
camera_trials(business_id PK, state TEXT, consent_by, consent_at, consent_version, had_cameras INT,
  had_eyes INT, kind, days INT, started_at, ends_at, ready_pushed INT, answer, plan, answered_by, answered_at,
  summary_json, hide_until, updated_at)
camera_trial_moments(id PK, business_id, at, reason, mime, data BLOB, created_at)
```

Routes (`/api/pos/businesses/{id}/camera-trial`): `GET` state + kit row + progress; `POST /consent`;
`POST /not-now`; `POST /stop`; `GET /report`; `POST /answer {answer: yes|no|stop, plan}`; `POST /moment`
(any member phone that sends shop-camera pictures; only while watching; caps); `GET /moment/{id}` (owner / manager).
Owner / manager only for consent, report, answer (`_require(... "reports")` + role in owner/manager).
Periodic job (`camera_trial_tick`, every 5 min): watching -> report when `ends_at` passed, one push, and moments
older than 30 days after `ends_at` deleted. Shop-cameras `read` asks the trial service whether to want a moment.

## 10. App (Dart, Shorebird patch)

* `lib/features/camera_trial/camera_trial_screen.dart` (`/pos/:id/camera-trial`) with the states above; graph is
  plain bars (people vs bills per hour), no new package.
* Camera eyes screen: a trial card at the top (owner side and the first choice screen) when state is none/watching/
  report; hidden when no / stop / yes.
* Shop cameras screen `_send`: if the answer has `trial_moment`, blur and post it.
* Repo methods in the POS repository.

## 11. What slice 1 does NOT do (said plainly in the report)

* Spill, smoke, fight, best-seller empty on shelf by camera, cart vs bill (slice 2+).
* Camera jobs (roles) and routing alerts to the right staff phone (slice 2).
* Small "edge box" computer: not built; extra cameras = old phones or DVR.

## 12. Later slices

* **Slice 2 (boards 15-17, 21-25):** a job group per camera (bill, stock, gate, cash, scale, kitchen, tables, queue,
  night) and red / orange / green alerts to the phones of staff with that job; 3 cameras seeing one thing = one alert;
  the camera ticks it done when it sees the fix; night report green.
* **Slice 3 (boards 18-19, 26-31):** manager's team report, cross-checks (stock counted vs camera), staff questions,
  chain view.

## 13. Review questions

* yes / no / stop only? (consent card, report answer, stop)
* works for every Business Kit? (`KIT_TRIAL` test over PLANS)
* cost: no new AI calls (uses shop-camera reads already paid per picture); pictures capped 8.
* languages: te / en words on server; app shows te or en like the rest of camera eyes.

## 14. Review (2 fresh reviewers, 2026-12-18) -- findings and decisions (BINDING, wins over sections 1-13)

1. **One-phone shop got an empty report** (shop_camera_reads only come from the DVR flow; eyes day box had no hours).
   -> The report is put together on the OWNER PHONE: server numbers (bills per hour, DVR readings) + the phone's own
   camera-eyes book for the trial days. The sealed day box gets `hours: {door_in[24], visits[24], peak[24]}` so the
   graph works with the phone camera alone. The trial screen syncs the book whenever the key is on the phone,
   whatever side the phone is.
2. **Pushes during the trial**: camera eyes `relay_put` news / hints and night / down alarms are held back while a
   trial is watching for a camera phone registered after consent (`created_at >= consent_at`). Alarms of a phone the
   shop had before stay on.
3. **Time zones**: bills per hour = `issued_at` parsed and converted to IST, filtered on `local_date` and
   `status = 'issued'`, `doc_kind = 'invoice'`. Times compared as parsed datetimes, never as strings across sources.
4. **The clock starts at the first data** (a DVR reading or a sealed box after consent), not at consent. Trial ends at
   the shop's closing time (`pos_closing_time`, else 22:00) of the Nth day (a start after 18:00 counts from the next
   day). No data in 48 h -> the card says "no camera joined yet" with the buttons to join; no "ready" push.
5. **What "no" deletes**: at consent the trial stores the DVR camera numbers that already existed and whether a camera
   phone was registered (and when). On no / stop: readings since consent from DVR cameras ADDED for the trial, those
   camera rows, and -- only when there was no camera phone before -- the trial's camera phone and its boxes since
   consent. The app then clears that phone's camera-eyes book (`forget_eyes`). A shop's own earlier cameras and
   counts are never touched.
6. **Kit table**: trial at least 2 days (owner said 2-3); small kits 2-4 cameras (this phone + one old phone) so the
   three plans differ; equal plans are merged. Private rooms and no-picture kinds come from `CameraEyes._plan()`
   (`private_rooms`, `no_guess`), not the kind alone.
7. **Money**: `trial.fees_decided` and `trial.prices_decided` (0 / 1) say whether the amounts are real; the monthly
   estimate (or "not decided yet") is shown on the consent card too.
8. **Free trial really free**: DVR readings during a watching trial do not reserve AI Credits, up to
   `trial.free_reads_day` (default 300) a shop a day; after that the normal credits apply.
9. **Pictures (section 6) move to slice 1b** with stronger rules: one-time token from the read answer, body cap,
   JPEG check, cap 8 in one transaction, whole picture coarsened to 320 px after face blur, PIN pad masked, none for
   private / no-guess kinds or hand photos, data notice updated. Slice 1a ships graphs + findings + estimate + plan.
10. **busy_no_bills** only when the shop billed in ASKODOX on the trial days (avg >= 5 bills a day) and never for
    restaurant / salon (bills per group / waiting customers); one camera's count per minute, never a sum of cameras.
    Words say "seen", never "missed sales". **Empty-rack minutes** = time between readings, each gap capped at
    every_min.
11. **Consent**: owner or manager; when a manager says yes the owner gets one push and can stop. Consent card and
    plan carry a staff-notice line ("tell your staff; put up the 'AI camera watching' board").
12. **Periodic job** claims a row with one `UPDATE ... WHERE state='watching'` and pushes only when it changed a row.
    A report never answered becomes `expired` after 30 days (summary kept). Re-trial after no / stop / expired is a
    new consent that overwrites the row. Stop can be undone by a new consent from the trial page.
13. **App**: `/pos/:id/camera-trial` and `/my-shop/camera-trial` (page names list, so chat and pins can open it); the
    card on camera eyes (every side) and the shop cameras page. Early access: same as camera eyes (not open yet).
14. **Data notice** `camera_trial`: what is kept, for how long, what no deletes.
