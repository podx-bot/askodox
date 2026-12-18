# Camera jobs + routed work alerts (slice 2 of the big-shop canvas, boards 16, 17, 21-25)

Owner 2026-12-18 (Telugu, summarised): a big shop (Reliance-Mart size) has many staff and many cameras; ASKODOX must
make each person's work easier (never cut jobs), and the MAIN thing is instant alerts from the cameras they already
have, from the CEO down to the sweeper. Binding: every Business Kit; the phone camera alone must work (CCTV / DVR /
old phones are extras, any number); owner only says yes / no / stop; tell, show, do; NO face identification; DVR
read-only; nothing invented. Slice 1 (camera trial, PR #1042) is trial / report / estimate / setup plan.

Names: the existing "camera work" feature (`camera_work.py`, `/pos/:id/camera-work`, data notice `camera_work`,
tool `camerawork`) is a different feature (do a job by showing the camera). This one is **camera jobs**:
`camera_jobs.py`, `/pos/:id/camera-jobs`, `AskodoxCameraJobsScreen`, tool `camerajobs`, notice `camera_jobs`.

## 1. Signals (only what exists; nothing new is detected)

| Job | Source | Opens | Done |
|---|---|---|---|
| `bill` | camera phone `counter_wait` hint (`_nudge`: counter spot + staff spot + nudge yes) | one item "people wait at the counter" | a person taps అయింది, or closes itself after 20 min |
| `bill` | DVR camera with role `counter`: `counter_staffed == 0` and `people >= 2` in TWO reads in a row | item keyed by that camera | that camera reads `counter_staffed == 1` |
| `goods_in` | camera phone `arrival` hint (app change: `_closeArrival` now sends `hint: 'arrival'`) | "goods arrived, count and put away" | tap, or closes after 20 min |
| `stock` | DVR rack read `empty` in TWO reads in a row of the same camera | item keyed by rack name | every camera in the item's set reads that rack `full` / `half` |

`unknown` / a failed vision call (`counter_staffed` None) never opens and never closes anything.
App change for phone-only shops: the `_nudge` counter list also takes `counter_scale` / `counter_bill` spots (meat /
fish and others have no plain `counter`). The page tells a phone-only shop plainly what the bill alert needs (counter
spot, staff spot, nudge yes) and links to camera eyes.

Not built, said on the page ("రాబోతుంది"), never offered as a job chip: gate, cash drawer, kitchen, tables, floor,
fire / smoke, fight, spill, cart vs bill, expiry. The night alarm keeps its own path (listeners), unchanged.

## 2. Who gets which job (board 21 + 25)

`camera_job_staff (business_id, phone_key, job)`; `camera_job_routing (business_id PK, on_, by_role, at)`.
Members listed = `pos_members` active, `paused = 0`, not owner; each shown by label + last 4 digits + role words, keyed
for the API by an opaque id (`sha1(business_id:phone_key)[:12]`), never the full number; `signed_in` = has
`app_user_id` ("ఇంకా ASKODOX తెరవలేదు" otherwise).
Suggestions by role: cashier -> bill; attendant -> goods_in, stock; others none (manager / owner are the fallback).
The page shows "ఈ పనులు ఇవ్వనా?" with the suggestion; అవును = save exactly what is shown + routing ON (and gives each
assigned member the `camerajobs` tile when the owner ticked tools for them); కాదు = nothing saved, routing stays as it
was; ఆపు = routing OFF (alerts go to owner / manager as before). Changing a person's chips is optional.
Who may: owner = anyone; manager = only non-boss members (a manager never changes an owner's or another manager's).

## 3. Work items

`camera_job_items (id, business_id, job, kind, place, src, status, opened_at, sent_at, done_at, done_how, cams_json,
to_kind, day)`; status `open | going | done | closed`; `done_how` = camera | hand | time (never a person).
Partial unique index `(business_id, job, kind, place) WHERE status IN ('open','going')`; insert with
`INSERT OR IGNORE`, push only when a row was really inserted, after commit. A key done less than 30 min ago is not
reopened. `cams_json` = set of DVR camera numbers seeing it (its length is shown).
Routing: members with the job (active, not paused, signed in, under their cap) -> managers -> owner. When routing is
ON and a hint makes an item, the old reader push for that hint is NOT sent (no double push). Routing OFF: today's
behaviour exactly, no items made.
Caps: at most 6 pushes a person an hour and 30 a shop an hour (a capped person is skipped, the next in the chain gets
it); several racks empty in one read = one push "3 ర్యాక్‌లు ఖాళీ".
Trial: phone hints follow `CameraTrial.quiet`; DVR readings make no items while the shop's trial state is `watching`.
Stale: open phone items close after 20 min, `going` after 60 min, DVR items when none of their cameras has read for
2 x every_min; purge after 30 days (tick every 60 s).
Push words fixed on the server (place + job, no person, no picture); route `/pos/{id}/camera-jobs`.

## 4. Lists (boards 23, 25)

Boss: assignment card, today's items newest first (what, where, when, sent to: "ఆ పని వాళ్ళకు" / "మేనేజర్‌కు" /
"యజమానికి"), day totals (made, done by camera, by hand, closed by time). No per-person times or counts.
Staff (any other member, permission `view`): only open / going items of their own jobs, plus the shop's day total;
buttons వెళ్తున్నా / అయింది; camera-cleared kinds say the camera will mark it.

## 5. Routes

`GET /api/pos/businesses/{id}/camera-jobs`, `POST .../camera-jobs/assign {answer, members:{mid:[jobs]}}`,
`POST .../camera-jobs/{item}/going`, `POST .../camera-jobs/{item}/done` (a member with that job or a boss; update
only `WHERE status IN ('open','going')`). Hooks: `camera_eyes.relay_put` (counter_wait / arrival) and the shop
cameras read route after `read()` returns. Periodic `camera_jobs_tick` 60 s.

## 6. Privacy

No face, no name from a camera, no picture. Items name a place and a job. Who tapped is not stored. Staff see only
their own jobs. Routing is OFF until a boss says yes. 30 days (data notice `camera_jobs`).

## 7. Review findings applied (2 fresh reviews, 2026-12-18)

Rename (collision with camera work); arrival hint missing -> app change; nudge needs counter + staff spot -> page
says so, counter_scale / counter_bill accepted; jobs with no signal not offered; no double push; permissions (manager
limited, no `staff` permission, opaque member id); empty push target / paused / owner key / chain ends at owner;
dedupe race -> partial unique index; cams = camera set not reads; unknown never clears; two-reads hysteresis + 30 min
no-reopen; stale DVR items; trial per source; caps 6 / 30; no per-person tracking.
