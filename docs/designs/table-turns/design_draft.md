# Table turns: dirty tables, waiting list, day report (owner 2026-12-09)

Owner sent an "AI restaurant camera" reel (tables red / green, wait timer, "T03 DIRTY", "NEXT" for waiting people,
busiest-hours chart, end-of-day report) and asked what ASKODOX misses. Table watch (QR, `pos_table_watch.py`) already
has free / seated / unseen (5 min push) / waiting / eating. He said "123 do" = build the three FREE pieces now
(camera table watch later):

1. Dirty table: after people leave, the table must be cleaned before it shows free.
2. Waiting list: people waiting for a table are told when one is free.
3. Day-end table report: average sitting time, turns per table, busiest hour.

No camera, no AI, no AI Credits, nothing moves money. Ready for every dine-in business (restaurant, hotel, cafe,
dhaba, bar, food court, tea stall with tables) because it hangs on `pos_tables`, not on a category.

## Data
### `pos_table_turns` (one row per finished sitting)
`id, business_id, table_id, source UNIQUE per business ('order:<pos_order id>' | 'desk:<desk order id>' | 'sit:<sit id>'),
sat_at, ended_at, ordered (0/1), needs_clean (0/1), cleaned_at, cleaned_by, clean_alerted_at`.
- Finished ORDER: `pos_orders.status = 'billed'` with a table (ended = `updated_at`), or a desk order with a table
  in stage `done` that has no `pos_order_id` (a linked desk order is covered by its pos order). `void` / `merged` /
  `rejected` / `cancelled` make no turn. `sat_at` = the sitting that started on that table before the order (within
  `SIT_HOURS`), else the order's own start. `ordered` 1, `needs_clean` 1.
- "They left" (`free`) on a sitting with no order: a turn with `ordered` 0, `needs_clean` 0 (nothing was served).
- Turns are written lazily by `_sync_turns` (look back `TURN_LOOKBACK_HOURS` 12) at `watch`, `report` and the
  periodic job -- never inside the billing code (no change to money paths). INSERT OR IGNORE on the unique source.
- Kept 90 days, then deleted by the periodic job (report needs at most 7 days).

### `pos_table_waitlist`
`id, business_id, name, people (1..30), phone ('' or 10 digits, for the owner's own WhatsApp draft), added_by,
added_at, state (waiting | called | seated | left), table_id, called_at, done_at`.
- Rows older than 24 h are deleted (a phone number is never kept longer). Deleted with the shop like other pos rows.

## States on the floor view (`watch`)
- New state `dirty`: no open order, no live sitting, and the table's newest turn has `needs_clean` 1, `cleaned_at`
  empty, `ended_at` within `CLEAN_HOURS` 6. `minutes` = since it ended. A turn older than 6 h is treated as cleaned
  (a forgotten tap never blocks a table for ever).
- A QR sitting on a dirty table still starts (customers already sat); the item carries `dirty: true` so the floor
  sees "clean first". An order on it closes the dirty mark (they are eating there now).
- `counts` gets `dirty`; `waitlist` = waiting + called rows (oldest first, `waited` minutes); `next` = suggestions:
  each FREE table (state empty, not dirty) paired greedily with the oldest waiting party whose `people <= seats`
  (biggest-fit never skips the queue: a party that fits no free table waits; the next party may take it -- said on
  screen as "fits").

## Actions (floor permission, same as `seen` / `free`)
- `clean(table)` -> every open turn of that table gets `cleaned_at` / `cleaned_by`. Reply carries `next` for that
  table (who is waiting and fits), so the app asks at once: "రవి (4) వేచి ఉన్నారు — పిలవాలా? అవును / కాదు / ఆపు".
- `wait_add(name, people, phone)` (name blank = "వేచి ఉన్నవారు <n>"), `wait_call(id, table)` -> state called +
  table; reply gives `whatsapp_text` (Telugu + English, table name, no shop number) and the phone so the app opens the
  owner's OWN WhatsApp with the draft (free, owner sends; method A); `wait_seat(id)` -> seated + a sitting started on
  its table with `seen_at` now (staff are there, no unseen push); `wait_left(id)` -> left.
- Nothing is sent by ASKODOX by itself to a customer.

## Push (periodic job `table_watch`, already 60 s)
- `due_clean_alerts`: a turn needing cleaning, not cleaned `CLEAN_ALERT_MINUTES` 5 after it ended, not yet alerted,
  no newer order / sitting on the table -> ONE push to the same floor people as today (owner, manager, waiter,
  cashier; never kitchen / delivery): "టేబుల్ 3 · శుభ్రం చేయాలి" + if someone waits: "రవి (4) వేచి ఉన్నారు".
  Shares the per-table daily cap with the unseen push (`MAX_ALERTS_PER_TABLE_DAY` 20, counted over both).

## Report (`reports` permission: owner, manager, accountant ...)
`GET .../desk/table-report?days=1|7` (India days, today = so far):
turns (ordered), average sitting minutes (sat -> ended of ordered turns), average cleaning minutes (ended -> cleaned),
left without ordering (turns `ordered` 0), busiest hour (turn starts by hour, 6..23) + the hour list for bars,
per table (name, turns, average minutes) sorted by turns, waiting list (added, seated, left, average wait minutes
added -> called). Every number is a count of what the staff tapped / billed; the page says "QR scan చేయని వాళ్ళు,
టేబుల్ ఆర్డర్ లేకుండా వెళ్ళినవాళ్ళు ఇందులో రారు" (only what the app saw). No money in it.

## App (Flutter)
- `table_watch_screen.dart`: dirty colour + "శుభ్రం అయ్యింది" button; waiting list strip on top (chips name · people
  · minutes, + add sheet: name, people stepper, phone optional); next card yes / no / stop (yes = call -> WhatsApp
  draft when a phone is there, then "కూర్చున్నారు" / "వెళ్ళిపోయారు"); ⋮ / button "రిపోర్ట్" -> `/pos/:id/tables/report`.
- `table_report_screen.dart`: today / 7 days chips, 3 numbers on top, hour bars, per-table list.
- Keys `askodoxTableWatchClean`, `askodoxTableWaitAdd`, `askodoxTableWaitYes|No|Stop`, `askodoxTableReport`.

## Not built (said in the hand-over)
- Camera table watch (owner: later). Customer joining the waiting list from their own phone. Turn counts of tables
  that never had a QR scan or order.

## Checks
- Yes / no / stop: the only taps are clean, call (yes), seated / left; everything else is worked out.
- Every business with tables: yes (no category code).
- Cost: zero AI, a few SQL reads per minute.
- Languages: Telugu + English text from the server like today's push; app strings te + en.

## Goldfish review (1 fresh reviewer) -> decisions (built this way)
1. A billed desk order stays `served`, so the floor shows "eating": dirty shows and the push goes only when the table
   has no open order (`_order_state` None).
2. `desk:` turn source dropped: a desk order is billed through its counter order, so `order:` covers it.
3-5. Moved / merged / voided table orders and counter bills made without the table make no turn: said in the module
   docstring + the report note; the 6-hour limit frees any forgotten table.
6. Clock is UTC: the daily caps, the report days and the hour bars use the INDIA day (`_india_day_start`), bars 0-23.
7. Waiting rows lose name + number after 24 h and stay as bare counts 8 days (the 7-day report).
8. "Call" is claimed with `UPDATE ... WHERE state IN (waiting, called)`; a called table is held 15 min and a table
   booked within 30 min (`pos_table_reservations`) is never offered.
9. A called party whose table gets a QR sitting or an order is marked seated by `sync`.
10. The floor view carries `has_phone` + last 4 only; the full number only in the `call` reply (for the WhatsApp draft).
11. Deletion: rows carry `business_id` like every pos table (test reset / shop delete go by business_id).
12. `watch` (GET, every 30 s) never writes: `sync` runs in the periodic job (60 s), `clean` and the report.
13. Adding to the list = one tap for how many; name / phone optional (normal page boxes, the eye bar fills them).
20. Separate daily caps per kind (nobody-went push vs cleaning push).
21. Cleaning push = waiters / manager only (owner only when there is none), at 10 min, 3 min when someone waits.
22. ONE "call them?" card at a time (oldest party); dirty tables come right after unseen ones.
14 (salons / clinics waiting list) not done: they have no tables; their queue is a different engine (later).
