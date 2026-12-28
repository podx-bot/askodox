# Two fresh reviews of kit-camera-tasks V1 (2026-12-22)
Neither reviewer saw the chat. 30 findings; every must-fix is answered in section 13 of the draft.

| Finding | Answer |
|---|---|
| Kit rows would drop privacy flags of 11 clothing kits, and door / counter / night places | 13.1 (snapshot test) |
| Private-room pictures reach the AI before "private" can stop them (existing hole in `guess`) | 13.5, 13.6 |
| Rack pictures go unblurred, no no-guess check (existing, seen in code) | 13.5 |
| One yes would bill weighings to the wrong item, link the wrong table, switch the counter camera on | 13.8 |
| Four calls at once look like a wrong DVR password | 13.7 |
| `counter_bill` impossible for medical / clothes | 13.4 |
| `way` / `place` do not map to what the runner acts on; "never needs code" overstated | 13.2, 13.3 |
| No on a moved camera kept a wrong count; rule slow and misfiring | 13.16, 13.17 |
| Trips are not boxes; a bill match exists already | 13.18 |
| Plan gate clashes with `can.camera`, trials have no rank | 13.21 |
| Costs too low, meter has no shop / way | 13.22 |
| Caps, retries, sizes, more than 16 cameras | 13.13, 13.14 |
| Seeded `ready` goes stale; staff edit could weaken money rules | 13.2 |
| `PosJobs.create` does not update; screens and plates in photos | 13.19 |
| Registry, notices, words, retention missing | last lines of 13 |
Not fixed on purpose: none.
