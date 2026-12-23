# Kit camera tasks: every Business Kit's camera work as data, one plan card for all cameras

Owner 2026-12-22. Source of the data: his Sheet "ASKODOX కిట్ కెమెరా మ్యాప్" (213 kits; 27 marked "do first"; all 213
names match `business_kit.DEFAULT_CATEGORIES` sub keys exactly). Status: V2 after 2 fresh reviews; SECTION 13 WINS over the rest.

## 0. The ask
1. Cameras connected (DVR / NVR / IP, any number): one small picture of each, faces blurred on the phone, the AI says
   which place it is and which of THIS kit's tasks fits. ONE card: "16 cameras seen, this is the plan": yes / change / no.
2. Something seen that the kit does not list (fridge, safe, machine): one question "I see this, watch it?" and
   "any other idea?" by voice. What the owner says is saved as a new task.
3. The same when a phone camera is opened: say what is seen, ask the task.
4. A camera that was turned or moved is noticed and asked about again.
5. Tasks are data: one kit = one row, one new task = one row. Never code.
Rules that bind: money, bills, attendance only after yes; no camera work inside salon rooms, spa, clinic, toilets;
pictures stay on the shop's phone / DVR; the phone camera alone must work; plan per task joined to `shop_plans.py`; the
place guess runs once; daily work on the phone's free AI, Haiku only when needed; daily cost measured per shop. Answers
are అవును / సరిచెయ్యి / కాదు. No face identification. Staff only until opened.

## 1. What exists and is reused (nothing here is rebuilt)
| Piece | Where |
|---|---|
| Finding cameras, one picture each, blur | `eyes_dvr / onvif / rtsp / helper`, `askodoxEyesBlurForGuess` |
| Place guess for one camera | `camera_eyes.guess`, cap 24 a shop a day |
| Lines, spots, scale, people, night, clips, look budget | `eyes_logic / spots / runner / people / clips / budget` |
| Counter -> "make the bill?" | `counter_camera.py` + `bill_goods.py` (another session works here: called, never edited) |
| Racks, smoke, floor, queue | `shop_cameras.py`, routed by `camera_jobs.py` |
| Photo -> item / shelf / bill / return | `camera_work.py`; count in a photo: `photo_count` |
| Herd, birth, reps, driver, falls | `camera_ai` (runs only while its page is open) |
| Job card, monthly, attendance, school, table watch, yield | `pos_work`, `pos_attendance`, `pos_school`, `pos_table_watch`, `yield_math` |

Gap: `camera_eyes.PLANS` has 16 rows by POS type, so 100+ kits get "door, counter, night"; cameras are asked about
one card at a time; nothing notices a turned camera; no task can be added without code.

## 2. Data
Name: `camera_jobs` is taken (routed alerts), so this is **camera tasks** (`camera_tasks.py`).
Defaults: `backend/app/assets/camera_tasks.json`, seeded into two Command Center resources with the
`business_kit` pattern (`set_source`, `seed_defaults`, `seed_missing`; staff edits are never overwritten).

- `camera_tasks` (the library, one row a task): `key, label_te, label_en, way, place, look_en, look_te, fills_te,
  fills_en, writes, ready, consent, phone_ok`.
  `way` = one of the engines in section 3 (code; a closed list). `place` = the spot it is done at.
  `writes` = `none | alert | report | ask` : `ask` means a yes is needed before anything is written. A task that
  touches money, stock, bills, job cards or attendance MUST be `ask`; a test enforces it.
  `ready` = `yes | part | no`. `no` is never offered as working; it shows "రాబోతుంది" and is not in the plan card.
- `camera_kits` (one row a kit): `key` (= business_kit sub key), `tasks` (ordered keys), `plan`, `first`, `see_te`,
  `do_te` (the owner's own words from the Sheet, kept for the page and for checking).
- `camera_shop_tasks` (SQL, one row a shop's own task): `id, business_id, name, look, way, place, cam_no, writes, on_,
  created_by, at`. From the owner's spoken idea. `writes` is `alert` or `report` only.

`plan_for()` keeps its answer shape. Order: kit rows of all the shop's picks (union, main first) -> places from their
tasks -> what flows add today -> today's `PLANS` row when a kit has no row. So an unknown kit and older phones work as
before. The new fields (`tasks`, `plan_needed`) are additive.

## 3. Ways (engines)
| way | does | engine today | ready |
|---|---|---|---|
| `line` | trips / things / vehicles over a line | eyes line | yes |
| `scale` | weight from a display | ML Kit on the phone | yes |
| `counter` | goods put down -> "bill?" | counter camera | yes |
| `spot` | table / chair / bay / seat taken, how long | eyes spots | yes |
| `queue` | people waiting | eyes people | yes |
| `rack` | shelf / showcase / tray empty | shop_cameras (DVR), photo (phone) | yes |
| `night` | movement after closing | eyes night | yes |
| `herd` | animals / birds over a line or in view | camera_ai | part |
| `label` | serial, IMEI, batch, expiry, size, plate from one photo | item photo / ML Kit text | part |
| `condition` | photo on arrival, photo on return, compare | NEW `condition_check.py` | no |
| `count` | pieces in one photo (clothes, sacks, bars, crates) | photo_count | part |
| `progress` | same spot, one picture a day -> what changed | NEW, on `condition` | no |
| `paper` | document / slip -> filled form | camera_work / form_fill | part |
| `show` | item / design photo -> catalogue / listing | camera_work | yes |

A new WAY needs code; a new TASK never does.

## 4. The 27 first kits (task -> way; * = to be built)
| Kit | Tasks |
|---|---|
| chicken | selling scale, live birds unloading (line + scale), cutting trips -> yield, night |
| fish | selling scale, fish kind (count), trays (count) |
| kirana | counter bill, rack empty, unloading |
| supermarket | queue, rack empty, night (never "theft") |
| grocery_wholesale | lorry unloading (line), sacks (count), big scale, load check* |
| vegetables | selling scale, produce grade, wilted (rack photo) |
| bakery | counter bill, showcase empty, oven batch (count) |
| tea_snacks, tea_stall | cups on the counter -> bill / day's sale |
| tiffin | plates on the counter, tables, queue |
| meals | tables, kitchen after closing, queue |
| biryani | parcels (counter), leftover pots (photo, evening) |
| clothes | tag label, counter, OUTSIDE the trial room only (people count) |
| mobile_shop | IMEI label, counter |
| mobile_repair | phone condition on arrival*, on return*, job card |
| cement_steel | lorry unloading, sacks / bars (count), load check* |
| building_contractor | workers on site (count, never names), material, site progress* |
| salon | chairs taken, queue (hall only) |
| medical_shop | pack label (batch, expiry), prescription (paper), counter |
| gym | people in (line), busy hours, reps (member's own phone) |
| bike_repair | number plate (label), bike condition*, job card |
| dairy_farm | cattle count, milking count, birth watch |
| poultry_farm | flock estimate, dead birds (photo count), feed sacks |
| laundry | clothes count, stains*, check on return* |
| school | gate in / out count, bus on / off count |
| gold_jewellery | mg scale, hallmark label, tray count morning / night |
| wholesale_distributor | lorry load / unload, boxes (count), load check* |

`condition` and `load check` are ONE engine each and serve every kit that lists them (27 or not): repairs, rentals,
laundry, hotels, packers, tent house.

### condition_check (new)
Phone photo(s) on arrival -> Haiku lists visible marks (place, kind) -> card "ఈ గీతలు ఉన్నాయి, జాబ్ కార్డ్‌లో రాయనా?" ->
yes makes / updates the `pos_jobs` row through `PosJobs.create`. On return: a new photo is compared with the first;
"new mark at the left corner?" is a question, never a verdict and never a charge. Photos stay ON THE PHONE that took them
(app folder, kept until the job is done + 30 days); the server keeps the text only. Another phone without the photo says so and
compares by the text list.

### load check (new)
Count over the line, or a count photo of the vehicle, beside the bill's / order's quantity. Different -> "bill 40, seen 38,
please look". Never stops the vehicle.

## 5. The one plan card
Phone:
1. After cameras are found, take one picture each (`AskodoxEyesSources.picture`), four at a time.
2. `askodoxEyesBlurForGuess` on each. Failed blur = that picture never leaves; that camera is "you choose".
3. POST `/api/pos/businesses/{id}/camera-eyes/plan-look` `{cams: [{no, name, data}]}`, 8 pictures a call. The prompt
   lists the kit's ready tasks and the answers of the earlier calls, so four counters are not all given the same work.
4. Answer per camera: `task` (or null), `line / inside / display / handover / pin / box`, `empty` (is that spot free now),
   `sure`, `extra` (at most 2 things the kit does not list, from a fixed word list), `private` (a trial room, bed, treatment room,
   toilet: that camera is set OFF and no other field is used).
5. One card: count, a small picture and task name per camera (scrolls sideways), one line on cost and plan.
   అవును = all saved and started. సరిచెయ్యి = the same list opens; tap a camera -> its next fitting task, or say it. కాదు = nothing
   saved. Not-sure cameras are marked "?" and are off until chosen.
6. `empty: true` spots take their empty picture at once; others say "when it is empty I will learn it" and use the first look
   the owner confirms (today's flow).
`no_guess` kits (school, clinic): NO picture goes to any AI. The same card is filled from the recorder's own channel names
(Hikvision / Dahua / ONVIF names: "GATE", "OP") matched on the phone; the rest are "?" for the owner to choose.
One phone camera = the same call with one picture: "I see a counter. Shall I ask to bill goods put here?"

## 6. "I see this too" and the owner's idea
`extra` words: fridge, freezer, safe, machine, generator, gas cylinder, water tank, parking, gate, animal shed, store room.
After the plan card, ONE question for the first thing not covered; others wait for the next day. Then one line "ఇంకేదైనా
ఆలోచన ఉందా?" with the mic. Words -> server `idea` (Haiku, text only) -> `{name, look, way, place, writes}` checked against
the closed `way` list; no fitting way -> an honest "I cannot do this yet, I noted it" + a Command Center knowledge
gap. An idea to identify or follow a person, watch a private room, or listen to people is refused with the reason.

## 7. A camera that moved
Per camera the phone keeps a scene print taken at yes: the edge map of the grey grid, one for day and one for IR night. Every 10 min, only on
a quiet look (no movement), it compares; under 0.45 match for 3 looks in a row, with brightness in the same band = moved. Counting on
that camera pauses (a wrong line gives wrong numbers), and the owner gets ONE card "కెమెరా 5 తిరిగింది, మళ్ళీ చూడనా?".
అవును = one new look (section 5, one camera). సరిచెయ్యి = draw it. కాదు = the new view is the print, counting goes on.
PTZ cameras that ASKODOX turns back itself are left out. 0.45 / 3 are settings, tuned on recorded clips.

## 8. Plans
`shop_plans.py` today: camera only in Platinum / Diamond. The Sheet: 105 kits Silver, 80 Gold, 24 Platinum, 4 Diamond.
The Sheet is the owner's newer word: `camera_kits.plan` = the lowest plan that opens that kit's camera tasks.
`ShopPlans.camera_open(business_id, kit)` compares ranks; lower plan -> the task shows "ఈ పని గోల్డ్‌లో ఉంది" and is not started. Several
kits in one shop: a task needs the lowest plan among the picks that list it. Plans OFF (today) = everything open.
OWNER QUESTION (before plans are switched on): does Silver / Gold give the camera without a daily limit? See 9.

## 9. Cost
Haiku 5.5: $0.10 in / $0.50 out per million tokens (Anthropic price page, 2026-12-22; same in `ai_usage_meter`).
Estimate, a 640 px picture + prompt ~900 in, ~120 out, Rs 88, +18% GST: about Rs 0.016 a look.
| Use | looks | Rs a day |
|---|---|---|
| Setup, 16 cameras | once | 0.25 once |
| Counter camera, busy tea stall | 800 | 12.5 (Rs 375 a month, MORE than Silver's 299) |
| Counter camera, usual shop | 150 | 2.4 |
| DVR racks every 15 min, 4 cameras, 12 h | 192 | 3.0 |
| Event clips at the cap | 300 | 4.7 |
So for cups / plates the phone counts by itself and Haiku is asked only when the phone is unsure; target under Rs 3 a shop a
day. Every call is logged by `ai_usage_meter` with the shop's id and way; the shop's camera page (staff) shows "today Rs X".

## 10. Privacy and limits
- `private_rooms` and `no_guess` keep their meaning; `private: true` from the AI also switches that camera off.
- Counts only. "Attendance" from a camera = how many, set beside the register; names come from the person's own phone or the
  teacher's tap. No faces, ever.
- Said plainly and not built as promises: drowning, theft, a guard or driver asleep, falls. These are aids, "please look".
- Children: school pictures never go to an AI. Parent notices keep using the existing gate register.
- Nothing of a picture is stored on the server or logged.

## 11. Tests
- Backend: every business_kit sub key has a row; keys / ways / plans valid; money tasks are `ask`; no "theft" / ఆపు words; older
  `plan_for` answers unchanged for all 16 kinds; `plan-look` never calls the AI for no_guess; private -> off; caps.
- App: card yes / change / no; blur failure; not sure; one phone camera; moved rule on recorded grids; plan lock line.
- REAL AI (counts, fakes do not): workflow `kit-camera-real.yml` on a `claude/diag-*` branch, free-licence shop photos (Wikimedia Commons,
  `fetch_commons.py`), at least 3 photos a kit x 3 runs, 27 kits = 243 calls (about Rs 4). At most 100 real questions a day is his
  chat rule, so it runs over 3 days. Pass = right task in 3 of 3 for at least 90% of photos, and no private room ever given a task.

## 12. Build order
A data + `plan_for` (server). B `plan-look` + card. C extra + idea. D moved. E condition + load check. F the rest of the 27 and
real-AI runs. Each is a PR; Dart + server only, no new icon or plugin = Shorebird patch on 2016. Early access (staff) throughout.

## 13. Binding decisions after 2 fresh reviews (these win over the sections above)
Data (step A, built)
1. Today's `plan_for` answer is the base and does not change: same places, order, defaults and privacy flags for all 213 kits (a test
   holds the snapshot from main 3c2b388). Kit work comes only in the new `tasks` field; new places are appended by step B, before `night`.
2. Resources: `camera_task_library` + `camera_kits`. `ready` comes from code only, never from a stored row. The least `writes` comes from
   code: a staff row can make a task stricter, never looser. A `way` ASKODOX lacks, or an eyes `place` the runner does not know, is dropped.
3. A task says where it `runs`: eyes / rack / ai_page / hand / none. "One new task = one row" is true only for a way that exists. `look` is
   read by the plan look (step B) and by no other engine; an idea nothing can run is refused honestly and noted, never saved as if it worked.
4. `counter_bill` is not offered in no-guess or private shops, so medical and clothes shops get `counter_wait`. One such kit closes the
   whole mixed shop (fails closed). no-guess = every health and education kit, medical shop and stationery too.

Pictures (step B0, BEFORE the plan card)
5. `/camera-eyes/guess` lets private-room shops send pictures today, and `shop_cameras_screen._send` sends the raw picture (faces NOT blurred) with no
   no-guess check in `ShopCameras.read` / `find_racks`. Fix first: blur before `_send` (failed blur = not sent), server refuses no-guess.
6. Private-room shops: nothing is sent by default. The owner ticks the hall / counter / door cameras on the phone first; only those go. The server
   takes a private shop's picture only with that tick. `private: true` from the AI stays as a second net.

The plan card (step B)
7. Pictures already taken by the search are reused; one request at a time to one recorder (parallel digest sign-in reads as a wrong password and
   can lock the DVR). Only different devices run side by side.
8. అవును saves the plan and starts only what needs no further answer. Never set by itself: which item a scale sells, which table, any `opt_in`
   place (bill counter, staff, drawer). Each is ONE later question, off until answered. Decimals are read and shown; per-trip is asked at the
   first unloading; the QR pairing stays the one real step. The card says "plan saved", and "running" only after pairing.
9. Marks (line, box) are drawn on each small picture; a tap opens it with today's editor. No line / box from the AI = "?" and off, never a default.
10. A spot waits for the owner's "empty now" as today; the card shows "waiting for one empty look". The AI's `empty` is not trusted.
11. `rack`, `herd`, `hand` tasks are shown as rows "open this page", not as started.
12. Above the buttons: faces are blurred on this phone; one picture a camera goes to the AI; not kept; no bill without your yes.
13. `plan-look`: permission `reports`; at most 8 pictures a call, 200 KB each; its own cap 64 pictures a shop a day (8 held for moved cameras); a setup id
    so a retry is not counted twice; 90 s; finished batches kept on the phone, the rest "?". ASKODOX pays, as for `guess`.
14. More than 16: the search skips dead channels and pages on, and says how many it could not see. Fast tasks (line, scale, table, counter)
    are limited to what one phone can pace (0.6 s a look; a line needs a look every 3 s); the rest: "needs one more old phone".
15. Channel names for no-guess shops are NEW work (Hikvision / Dahua / ONVIF, one sign-in try); "Camera 01" = "?".

Moved camera (step D)
16. `askodoxEyesTurned` is the fast sign: counting pauses at once, prints confirm over 2-3 minutes with line / spot areas masked. The night print
    is learned on the first quiet night. PTZ is left out only while its own return works. One card a camera a day.
17. కాదు keeps line and spot counting paused (night watch goes on) and asks next day: an old line on a new view counts wrong. The old empty
    pictures, hand-over box and PIN mask are cleared at once.

New engines (step E)
18. Load check extends `askodoxEyesBillMatch` (trips x per trip, its tolerance), never raw line counts against pieces.
19. Condition check reuses the reference-photo compare in `pos_returns.read_photos`; an existing job is changed by `PosJobs.update`, appended, under 600
    letters; writing is blurred too; the card asks for the screen to be off.
20. Not offered as working until proven on real photos: flock count, dead birds, milking count. Stacked goods: "only what is seen".

Plans and cost
21. One gate, `ShopPlans.camera_open`, decides everywhere (`plan-look`, `guess`, counter `see`, rack `read`, `can.camera`); a trial maps to its plan
    and keeps its minutes. Plans off = open. Not built until the owner answers the question in section 8.
22. Section 9 is too low for racks (up to 8 close-ups a read: about Rs 9.5 a day) and for a counter with 200 items (about Rs 11-12 at 150 looks).
    All are estimates. A table (day, business, way, calls, tokens, cost) comes with step B; numbers are told only from it.
23. "Phone counts cups, Haiku when unsure" needs `counter_camera.see`, which the other session is changing: agreed there first, not edited here.

Every PR: registry entry, data notice line, app words, purge / shop-delete for new tables, no new icon.
Order: A data -> B0 blur / refuse -> B card -> C extra + idea -> D moved -> E engines -> F the 27 one by one + real-AI runs.

Later on 2026-12-22
24. Step B0 built: rack and rack-finding pictures are blurred on the phone (1280 wide), a failed blur is not sent; the server refuses `read` /
    `find-racks` in no-guess shops and `guess` in no-guess AND private-room shops (the owner sets those cameras by hand until 13.6 is built).
    An app without the patch still sends unblurred rack pictures: the page is staff only.
25. Owner's answer to section 8: "okay" to a daily limit for the camera in Silver / Gold. The number is not decided: it is set from measured
    cost (13.22), then shown to him before plans are switched on.

## 14. Step B as built (2026-12-23)
- Built: 13.6-13.14 and the cost table of 13.22. A place of the plan that no kit task covers is offered too (`place_<key>`), so shops without a kit row
  still get a card.
- The counter's waiting place is watched only when the AI saw one; the hand-over box is used only by "bill it?".
- Not built: 13.15 (channel names for no-guess shops: they keep today's hand cards); recorders with more than 16 channels (the card says so);
  the counter camera's own calls in the cost book (its code belongs to the other work, agree first).
