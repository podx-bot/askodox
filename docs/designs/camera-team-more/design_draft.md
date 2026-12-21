# Camera team, the rest (boards 20-31): more checks, gate, expiry, staff questions, all-shops view

Owner 2026-12-18 13:18: "build all of it before the trial version". Follows docs/designs/camera-jobs and
docs/designs/camera-team (slices 2 and 3a, shipped as Shorebird patches 35 and 38). Wholesale stock (supplier bill,
stock, reorder) is another thread's work: not touched here.

Rules that never change (coordinator + owner): every Business Kit; phone camera alone works, CCTV / DVR and old
phones are extras; any number of cameras; the owner only says yes / no / stop; every feature tells, shows, does; NO
face identification; DVR read-only, only after the shop's yes; money amounts are settings, never fixed; an alert means
"please look", never blame.

## Slice 4: more checks on every camera picture (boards 22-25, 29)

Where: `shop_cameras.read` already sends ONE still per camera every few minutes (DVR cameras, and old phones that
act as cameras through the same spare-phone page) to one cheap vision call. The same call now also answers:

| key | asked on | answer | job / level |
| --- | --- | --- | --- |
| `smoke_fire` | every camera | true / false / null | RED to everyone with a job in the shop + bosses (alarm push) |
| `fight` | every camera except kitchen | people pushing or hitting each other | RED to `security` + bosses |
| `floor` | every camera | "spill", "broken", "boxes", "none", null | ORANGE to `floor` (housekeeping) |
| `bin_full` | every camera | true / false / null | ORANGE to `floor` |
| `queue` | counter cameras | people standing in the bill line (number) | ORANGE to `bill` (open another counter) |
| `drawer_open` | counter / cash cameras | cash drawer open while no customer stands at the counter | RED to owner + managers (money) |
| `spoiled` | rack cameras | rotten / damaged fruit, vegetables, bread on a named rack | ORANGE to `stock` |
| `tables` | tables cameras | {table name: "free", "people", "left_dirty"} | feeds the existing table watch |

* New camera roles (the spare-phone page): `gate`, `cash`, `kitchen`, `tables`, `store_room` beside door / rack /
  counter / other. Old rows keep their role.
* New jobs in camera jobs: `floor` (cleaning) and `security` (gate, fights, night). The boss gives them on the same
  one-question page (yes / no / stop). Offered only when the shop has a DVR camera (any role).
* Two readings in a row decide for ORANGE kinds (a spill seen twice, a queue of 4+ seen twice). RED kinds open on ONE
  reading (missing a fire costs more than a false look) and the reply tells the phone to look again in 2 minutes
  (`next_in_min: 2`, inside the existing motion floor); a later reading that does not see it closes the item by the
  camera ("camera no longer sees it"), so a false alarm ends itself.
* Night (outside opening hours = camera eyes' own night window for the shop, else 22:00-06:00): a person seen on a
  `door`, `gate`, `cash` or `store_room` camera opens `night_person` RED to owner + managers + `security`; the camera
  eyes "quiet tonight" switch also stops it.
* RED push = the existing alarm data push (`type: alarm`, rings like the night alarm), max 1 per kind per camera per
  10 minutes, inside the existing shop / person hour caps. ORANGE = the existing camera-jobs push.
* Queue threshold `team.queue_people` (2-20, default 4) and night window are settings, not fixed.
* Kitchen cameras: fire is asked as "fire OUTSIDE a stove, or smoke filling the room" so normal cooking flames do not
  ring. Incense / steam: same words, and the 2-minute re-look closes a one-off.
* Tables cameras: a table seen with people twice opens a camera sitting through `PosTableWatch.sat(source="cam")`, a
  camera sitting seen free twice ends through `cam_left` (exactly what the phone camera eyes already do); dirty-table
  and unseen-table alerts are the existing table watch's own, so no new job.
* Words (te first, en after), never a person's name or face: "ఆయిస్లె 6 కెమెరా: నేల మీద ఒలికింది. తుడిచి వెళ్ళిపోండి,
  కెమెరానే ✓ పెడుతుంది." / "Drawer open with no customer at counter 2: please look. Not a blame."
* `shop_camera_reads` gains `checks TEXT '{}'` (the flags only; the picture is still dropped at once).
* Team report rows: `floor` (cleaned by camera / by hand / open), `security` (red today), queue count.
* The phone-camera path (camera eyes, on-phone counting) is unchanged in this slice: a shop with only phones gets these
  checks by putting an old phone as a camera on the spare-phone page (it already sends stills). Said on the page.

## Slice 5: gate check, expiry and slow goods, staff questions (boards 21, 26, 29)

Gate check (security job's page, any phone):
* The guard takes ONE photo with the cart and the bill in it. One vision call: items in the cart (a number), the bill
  number and the item count printed on the bill. When the number is an ASKODOX bill of this shop from the last 2
  hours, its own quantity total is used instead of the printed count.
* Answer: "సరిపోయింది ✓" or "బండిలో 14, బిల్లులో 12: ఒకసారి చూడండి (ఉచిత సరుకులు ఉండొచ్చు)". Never "thief".
  The guard's tap "సరే, సరిగానే ఉంది" or "తేడా ఉంది" is only counted.
* Kept: per day counts (checked, same, different, guard said fine). The photo is never stored.
* Cost: one AI-Credits image use per photo (same rules as other photo reads).

Expiry and slow goods (night summary, GREEN):
* "N items expire within 7 days" from the existing `expiry_report`, and "N items sold nothing in 14 days but still
  have stock" from bills + stock. Only counts in the push; the list opens in the app.

Staff questions (boards 29: "where is sunflower oil 1L?"):
* A box on the camera jobs page (typed, or the keyboard's own voice typing): item name -> stock count from POS, which
  rack names carry that word on which camera, and that rack's last state ("ఆయిస్లె 4 కెమెరా ర్యాక్ 'నూనె': సగం, 9
  ఉన్నాయి"). No AI call; plain search. Any member of the shop can ask.

## Slice 6: all my shops (board 30)

* `GET /api/pos/camera-chain`: every shop where the person is owner or manager, today's camera numbers: red today,
  open now, done by camera, done by hand, average minutes to finish, bills, readings. Sorted with the shop that needs
  help first, and one line naming it. Shops grouped by an area name the owner sets per shop (free text, 40 chars).
* A CEO = owner of many shops sees all; an area manager = manager of some shops sees only those. Staff see nothing.
* App: a button on the camera jobs page "నా అన్ని షాపులు" shown when the person has 2+ shops.

## Not built (said plainly)

* A separate edge computer box: the main phone already does that work.
* Face recognition of any kind: never, until the owner decides later.
* Cart vs bill from a ceiling camera without the guard's photo: one still every few minutes cannot follow every cart.

## 7. Binding decisions after 2 reviews (these win over the sections above)

Slice 4, cut to what one still picture can say honestly:
1. CUT: `fight`, `drawer_open` (camera eyes' counter phone keeps its own opt-in drawer check), `spoiled`, `bin_full`,
   floor `boxes`, DVR `tables` (restaurants already have camera-eyes tables + the table watch). They stay in the
   "not built" list with the reason (one still cannot tell a hug from a fight; a ceiling camera cannot see a drawer).
2. `smoke` (any camera; kitchen cameras get the cooking words): its OWN path, called straight from the route, never
   behind job routing, a camera trial, the hour caps or `NO_REOPEN_MIN`. Only `timer` / `motion` / `relook` readings
   (never `manual`). First sighting = no push, the reply carries `relook: true`; the phone sends that camera again
   after 2 minutes (`trigger=relook`, allowed once per suspicion inside the 2-minute floor). Seen again -> RED alarm
   push (`send_data type=alarm`) to the owner, managers and every active member with an app login; one per shop per
   10 minutes. Place = `shop` (another camera only joins). Closed only after two clear readings, `done_how='gone'`
   (never counted as "done by camera"). The prompt names aarti, diyas, agarbatti, camphor, candles, mosquito coils,
   stove / tandoor / kadai flames, steam and a wet mopped floor as NOT smoke. Words: "కెమెరాలో పొగ / మంట లాగా ఉంది:
   వెంటనే చూడండి. నిజమైన మంట అయితే 101 కి కాల్ చేయండి. ఇది ఫైర్ అలారం కాదు." On the item: "కాదు" = fine, that
   camera's smoke check sleeps 60 minutes (puja time); a boss's "ఆపు" turns the smoke check off for the shop (on again
   from the page).
3. `floor` (spill / broken only, two readings in a row, wet mopping excluded) -> ORANGE `floor` job, the camera's own
   name in the words, no "go away" wording: "తుడిచాక కెమెరానే ✓ పెడుతుంది".
4. `queue` only in a shop with 2+ counter cameras, two readings, skipped while `counter_empty` is open; the number is
   per shop (`camera_job_routing.queue_people`, 2-20, default 4), changed by a boss on the page.
5. `night_person` is OFF until a boss turns it on and sets the shop's opening and closing time (no silent default).
   The switch question says "someone stays in the shop at night? then say no". `door` / `gate` / `store_room` cameras,
   two readings, `timer` / `motion` / `relook` only, the camera-eyes "quiet tonight" also stops it, skipped when camera
   eyes rang for this shop in the last 10 minutes, max 6 a night. Not stored as a flag in readings.
6. New roles: `gate`, `kitchen`, `store_room`. New jobs: `floor` (offered with any DVR camera), `security` (offered to
   every shop: night person + the gate check of slice 5). `JOBS`, `item_level` (smoke / night kinds = red), the route
   regex and the app list grow together; `NOT_YET` keeps only what is really not built.
7. `shop_camera_reads.checks` is added by ALTER and holds only smoke / floor / queue answers. Readings older than 30
   days are deleted by the camera-jobs tick (they were kept forever before).
8. data_notices `camera_jobs` and `shop_cameras` lines grow in the same PR.
9. Phone-only shops: said plainly on the page: these checks need a DVR / IP camera; camera eyes on a phone already
   counts the counter, arrivals, tables and the night.

Slice 5:
10. Gate check: only a `security` job holder or a boss. The phone blurs faces before sending (the trial's moment
    blur). The vision call returns item count (or "can't count"), bill number, printed item count. ASKODOX bill of
    the last 2 hours: pieces = sum of quantities of piece items + 1 per loose / weighed line. A difference of 2+ ->
    "ఒకసారి చూడండి (ఉచిత సరుకులు ఉండొచ్చు)", else "సరిపోయింది ✓". Never a customer name or phone on the guard's
    screen; the result never stops anyone leaving; the page tells the shop to keep a notice at the gate. No photo kept,
    only day counts.
11. Expiry and slow goods go into the team report rows (page), not a push: expired already (separate), within 7
    days, "no expiry dates entered" when no batch has one; slow goods only after 14 days of bills, window 14 / 30 / 60
    days by kit (fast: grocery, vegetables, bakery, dairy, meat, restaurant; 60: jewellery, hardware, electronics,
    furniture, clothes; else 30). Internal read, no user permission needed for the boss's own report.
12. Staff questions: rack names that share a word with the item's name or category, and that rack's last state;
    exact stock count only for people with `stock` permission, others see "ఉంది / కొంచెం / లేదు".

Slice 6:
13. No area grouping (over-built). Per shop at request time: the person's `reports` permission there. Shops the person
    owns under "నా షాపులు", the others under "నేను చూసే షాపులు". One GROUP BY over `camera_job_items` for all shops.
