# Camera eyes phase 2: review of design_draft v1

Two fresh general-purpose reviewers got only `design_draft.md` v1 and the code paths (eyes_logic / eyes_runner /
eyes_store, camera_eyes.py, pos_table_watch.py, pos_store.py, pos_quick_bill.py, pos_attendance / pos_frontdesk,
day_steps). 40 points between them; all are fixed in v2 or listed in its section 9.

| # | Area | Finding | v2 fix |
|---|------|---------|--------|
| 1 | Dwell | A still person melts into the moving background in ~30 s, so dwell from blobs is wrong | Per-spot empty reference grid (owner yes at setup), learned only while free, brightness-normalised (R3) |
| 2 | Dwell | Busy / free in look counts breaks on DVR cameras looked at less often | Busy >= 6 s, free after 20 s, visits < 8 s dropped (R3) |
| 3 | Dwell | Too many cameras for one phone: silent slow-down | Priority order + setup line saying so (R budget) |
| 4 | Tables | Camera writing `sat` on every shadow would make false turns | Opt-in, free >= 2 min -> busy >= 60 s, 15 min after last turn, open hours, shops with table orders (F5) |
| 5 | Tables | `pos_table_sits` has no source: camera could end a QR sitting | `source` column, `left` ends only `cam` sittings, turns `cam:<id>` (F5) |
| 6 | Tables | `free` needs `_floor` permissions, device has none | New device method for cam sittings only (F5) |
| 7 | Tables | Unbounded calls | `camera_eye_table_calls` cap 60 a table a day, 30 days (F5, 5) |
| 8 | F1 | Card on every small difference = nagging | Only > 5% AND > 1 kg (F1) |
| 9 | F1 | Matching tolerance undefined | Nearest bill line -2..+30 min, +-5% (min 0.03 kg) (F1) |
| 10 | F1 | Cancelled bills / own camera bills double count | Cancelled lines returned and matched; `eyes-` txns match by key (F1) |
| 11 | F1 | "All cash" assumed | Per row cash / UPI / not a sale, plus one-tap "all cash" (F1) |
| 12 | F1 | Bill time = now breaks hours and day | `offline: true`, `issued_at` = weighing time (F1) |
| 13 | F1 | Price / tax total by client is unsafe | Server computes with `pos_tax.invoice_totals` (F1) |
| 14 | F1 | WeightIn source rejects a camera value | `camera` source stored as `camera_estimate` (F1) |
| 15 | F1 | Closed day | 409 `day_closed`; card is the first day-close step while unanswered (F1) |
| 16 | F1 | Packed goods on a kirana scale | counter_scale default OFF for kirana / wholesale / bakery + 7-day learning week (F1, 3) |
| 17 | Scale | Phase 1 settle logic counts a top-up twice | Sale mode: LAST settle before back to ~0 (R2) |
| 18 | Scale | One shared scale object per runner | One `AskodoxEyesScale` per display spot (1) |
| 19 | Scale | 50 kg cap wrong for wholesale | Upper limit per template (R2) |
| 20 | Scale | OCR every tick costs battery | <= 1 a second, only while the spot moves, paused after 3 same reads (R2) |
| 21 | Scale | One scale for unload + sales | Arrival vs sale rule (1) |
| 22 | Roles | Routes open to any staff | Owner / manager `_reader` + `sell` (F1) |
| 23 | Boxes | Sales list overflows 16,000 sealed chars | Compact `[sec, grams, ix]`, max 300 a box, size test (2) |
| 24 | Boxes | Non-cumulative sales lost offline | Kept in camera phone prefs until taken (2) |
| 25 | Boxes | Gaps hidden | "కొన్ని లెక్కలు రాలేదు" on cards from a day with a gap (2) |
| 26 | Model | One zone / display per camera | `spots` list + migration, counts `label#spot` (1) |
| 27 | Attendance | Remind could hit people on leave / holiday | After start + grace, working day, roll members with no row (F3) |
| 28 | Attendance | People with no app | Named on the card, not pushed (F3) |
| 29 | Attendance | Remind key collides on short phone | Full `phone_key` (F3) |
| 30 | Hints | Every box makes a tray line | `hint` field + fixed words + event keys per day / hour (5) |
| 31 | ONVIF | No xml package | RegExp on local names + 4 brand fixtures (S1) |
| 32 | ONVIF | Digest with phone clock fails | Device clock from `GetSystemDateAndTime` (S1) |
| 33 | ONVIF | Hikvision locks after bad tries | Stop at first NotAuthorized; installer draft (S1) |
| 34 | ONVIF | Multicast needs MulticastLock / manifest | Probe from socket bound to Wi-Fi address, unicast replies, + HTTP port scan (S1) |
| 35 | ONVIF | Camera numbers collide with helpers 21..275 | ONVIF 1000 + 100 x source + channel (S1) |
| 36 | Night | Night window wrong when closing after midnight | Anchor fix in Dart and server, business day (5) |
| 37 | Privacy | AI guess in classes / clinics / private rooms | `no_guess`, private-room card, no chairs for rooms (0, 3) |
| 38 | Privacy | Staff / drawer watching | Each opt-in, shop numbers only, sign line grows (0) |
| 39 | F4 | Cash picture blocking the free day close / low credits | Optional, hidden when low, filled only on a clean read (F4) |
| 40 | F6 | Comparison with bookings / job cards needs data the day report lacks | Report lines only (F6, 9) |
