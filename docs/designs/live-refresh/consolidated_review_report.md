# Live refresh (speed fix 5): consolidated review

Two fresh general-purpose reviewers, 2026-12-11. Both: **go with changes**. All high findings taken.

| # | Finding | Sev | Taken? | How |
|---|---|---|---|---|
| 1 | Table service requests return no business_id, sniffing never bumps them | high | yes | bump in `_push` for `/desk/{id}` routes + request cancel |
| 2 | Shop-link web orders (`/s/{slug}`) are outside `/api/pos` | high | yes | bump in `PosFrontDesk._event` covers every order placed |
| 3 | Service shop uses `/api/services`, spans many shops | high | yes | not wired, keeps its 10 s poll |
| 4 | Dropping idle shops resets versions to 0, pages miss changes | high | yes | one rising counter + floor for dropped shops |
| 5 | Watcher through `_send`: 15 s default timeout, 1.2 s retry, 403 nudge | high | yes | direct API call, 35 s timeout, no retry |
| 6 | Wrong kitchen file; real KOT page missed | medium | yes | KOT page + kitchen steps wired |
| 7 | Table requests panel is a customer page | medium | yes | not wired |
| 8 | `_user` reads the DB on the event loop | medium | yes | sign-in + membership in thread pool |
| 9 | Read-only AI POSTs bump; any user could bump any shop via sniffing | medium | yes | read-only list in middleware; sniffing removed |
| 10 | Reload storms / overlapping reloads / own write double load | medium | yes | 500 ms debounce, one at a time, restart spread 0-3 s |
| 11 | Rate limit shared by devices on one login | medium | yes | >= 1 s between asks; bumps coalesce in 150 ms |
| 12 | Old loops keep running after pause/resume | medium | yes | generation counter checked after every await |
| 13 | Lifecycle: timers run in background | medium | yes | pollDue false while paused, one reload on resume |
| 14 | Tests would spin / hang | medium | yes | off until `main()` sets `live` |
| 15 | bump from threads not loop safe | low | yes | lock + call_soon_threadsafe |
| 16 | Non-members get 404 not 403 | low | yes | test expects 404 |
| 17 | Kiosk 3 s payment poll should stay | low | yes | extra trigger only |
| 18 | Deploys held by open waits | low | partly | shutdown releases waits; up to 25 s stale during a deploy remains (noted) |
| 19 | Foreground push as phase 0 | low | yes | `AskodoxShopWatch.pushed` from the foreground listener |
| 20 | Safety load 30 s too slow if a bump is missed | low | yes | 15 s |
| 21 | GETs that change state (resolve, escalate) | low | partly | escalation writes `_event` (bumps); table watch page not wired |
| 22 | Pause while offline | low | no | errors already back off to 30 s and the page polls as before |
