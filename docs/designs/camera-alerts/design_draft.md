# Camera alerts that do not wait (slice 2b) -- design draft

Canvas "counter camera" boards 21-25 (instant alerts, red / orange / green, "nobody moved -> next person",
night report). Owner 2026-12-18 07:36: "the MAIN thing is instant alerts from the CCTV they already have, for
everyone from the CEO down to sweeping". Slice 2 (camera jobs, `docs/designs/camera-jobs/`) already sends each
camera item to the people holding that job, then managers, then the owner. This slice adds what happens when
nobody moves, how urgent an item is, and the end-of-day summary. Builds on `camera_jobs.py`; no new AI calls.

## 1. Levels (red / orange / green)

* **green** = done (camera saw it fixed, or a person tapped Done). Closed by time = grey, not green.
* **red** = the shop is losing customers now: counter item with `people >= 4` in the last reading, or any item
  that was passed on (section 2) at least once.
* **orange** = everything else that is open / going.
* The level is worked out when the view is read (`level` in `_item_out`), never stored, so it can never be stale.
  The counter people count of the last reading is stored on the item (`people` column, DVR only; phone = NULL).

## 2. Nobody moved -> next person (DVR items only)

* Only items from DVR / IP camera readings (`src = 'dvr'`): only they stay open exactly while the camera still
  sees the problem (the camera clears them). Phone items are NOT passed on: the phone never says "cleared", so
  passing them on would nag about a fixed problem.
* An item still `open` (nobody tapped "On my way") `PASS_MIN` (setting `jobs.pass_min`, default 5) minutes after it
  was sent to the job holders is sent to the managers; still open `PASS_MIN` more minutes after that -> the owner.
  An item first sent to managers goes to the owner after `PASS_MIN`; one already sent to the owner is never resent.
* `going` stops passing on (someone is on it). `going` that the camera still sees after `GOING_MIN` closes by time
  (already built).
* The pass-on push says who it is for in plain words: "కౌంటర్ దగ్గర కస్టమర్లు వేచి ఉన్నారు -- 5 నిమిషాలుగా ఎవరూ
  వెళ్ళలేదు". Same caps as slice 2 (6 a person / 30 a shop an hour); same route `/pos/{id}/camera-jobs`.
* Column `step` (0 = first send, 1 = managers, 2 = owner) and `stepped_at`; one `UPDATE ... WHERE step = ? AND
  status = 'open'` claims the row, so two ticks never send twice. Runs in the existing `camera_jobs_tick` (60 s).
* Trial watching -> nothing (slice 2 rule already: no items open during a trial).

## 3. Night summary (board 25)

* Once a day per shop, at the shop's closing time (`pos_closing_time`, else 22:00 IST), only when routing is on and
  the day had at least one item: one push to the owner and managers:
  "ఈ రోజు కెమెరా పనులు 12: కెమెరా చూసి 7, చేత్తో 3, సమయం అయిపోయి 2. సగటు 6 నిమిషాల్లో పూర్తి."
* Table `camera_job_nights(business_id, day PRIMARY KEY pair)`; `INSERT OR IGNORE` claims the day, push only when
  the insert changed a row.
* Average minutes = done items only (camera + hand), `done_at - opened_at`.
* The same numbers are in the view (`totals.avg_fix_min`, `totals.passed`) so the page shows them any time.

## 4. App

* Item row: a coloured dot + word ("అత్యవసరం" red / "చేయాలి" orange / "అయింది" green / "సమయం అయింది" grey).
* Bosses see "మేనేజర్‌కు పంపాను" / "మీకు పంపాను" when an item was passed on.
* Totals line adds the average minutes.
* Colours from AskodoxLook (warn colours for red / orange, existing green), no new icons (Shorebird patch).

## 5. Every business

* Same three jobs as slice 2 (bill, goods_in, stock) -> works for every kit that has those signals; kits with no
  DVR get no passing on (phone items) and say so on the page: "ఫోన్ కెమెరా పనులు ముందుకు పంపబడవు".

## 6. Privacy / safety

* No faces, no pictures, no names in pushes. Who tapped is still not kept.
* Night summary counts only; no person column.

## 7. Not in this slice

* Gate, cash drawer, kitchen, tables, floor spills, fire / smoke, fights, cart vs bill, expiry -- still "Coming".
* Manager team report and cross-checks (slice 3).

## 8. Review (2 fresh reviewers, 2026-12-18) -- decisions (BINDING, wins over sections 1-7)

1. **Pass on only on fresh proof.** A DVR item is passed on only when a reading NEWER than the last send still sees
   it (`seen_at > COALESCE(stepped_at, sent_at, opened_at)`) AND the job's wait has run out. Every reading of an open
   item updates `seen_at` (the `_open` early return now touches the row).
2. **Wait per job** (staff settings in Command Center, never fixed for the owner): `jobs.pass_min_bill` 10,
   `jobs.pass_min_goods_in` 15, `jobs.pass_min_stock` 30, each at least the shop's camera `every_min`.
   The owner's one yes in Camera jobs covers it; the page says the waits in plain words.
3. **No people-count red.** Counts include staff and passers-by and differ per business. Level: green = done,
   grey = closed by time ("కెమెరా మళ్లీ చూడలేదు, మూసేశాం"), red ("వెంటనే") = open and passed on at least once,
   orange ("చేయాలి") = every other open item and every `going` item. No `people` column.
4. **Next person from `to_kind`**, not a step number: job -> managers -> owner; a level with nobody free is skipped;
   people already pushed for this item are left out (`camera_job_item_sends(item_id, user)`); `event_key` carries
   the step; `to_kind` / `step` / `stepped_at` move ONLY when a push actually went. Item already at owner = never
   resent. Items whose first send was stopped by a cap (`sent_at` NULL) are sent again by the tick, bill first.
5. **Routing off (ఆపు)** closes open items as `time` and the tick sends nothing for that shop.
6. **Schema**: new columns `seen_at`, `step`, `stepped_at` by `PRAGMA table_info` + `ALTER TABLE ADD COLUMN`;
   rows that were open before the columns existed get `stepped_at = now` (no burst at deploy).
7. **No blame words**: pass-on push = "{what}: చివరి కెమెరా చూపులో కూడా అలాగే ఉంది. సహాయం చేయండి." No minutes, no
   "nobody went" (staff may go without tapping).
8. **Night summary**: due from closing + 30 min to closing + 120 min (closing = `pos_closing_time`, else 22:00);
   day key = IST date of (now - 5 h), so a 01:00 closing belongs to the evening before. Counts items opened since the
   last summary (max 36 h back) with SQL, not the view. Says: how many, how many needed passing on, the job that
   needed it most, about how many minutes to finish ("సుమారు"). Owner + active, signed-in, not-paused managers.
   Separate push from the closing-time reminder (30 min later). Owner / manager can stop just the summary on the
   page (yes / stop), stored in `camera_job_routing.night_off`.
9. **Phone items** are not passed on and never red (the phone never confirms). The page line about it shows only
   when the shop has staff.
10. A red colour const is added to AskodoxLook (Dart only, no icon).
