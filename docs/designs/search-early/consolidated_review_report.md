# Consolidated review: search-early (speed fix 6)

Two fresh reviewers (code/threading, product/operations). Both: **go with changes**.

| # | Sev | Finding | Decision |
|---|---|---|---|
| 1 | Medium | Waiters become leaders one by one when the answer is not kept (stale copy during an outage) | Taken (A) |
| 2 | Medium | 15 min too long for scores, share prices, results, launches | Taken (B), 90 s |
| 3 | Low | "today" key has no date | Taken (C) |
| 4 | Low | Raw user words kept as keys | Taken (D), sha256 |
| 5 | Low | PAN / vehicle numbers not filtered | Taken (D) |
| 6 | Low | Shallow copies | Taken (E) |
| 7 | Low | Counters outside lock | Taken (E) |
| 8 | Low | Design said deep path unchanged, but cache covers it | Taken (F), doc fixed |
| 9 | Low | Phrase-only queries share one result set | Accepted: existing behaviour; short TTL covers live kinds |
| 10 | Low | `_REQUEST` thread-local not seen in early thread | Accepted: fetch path never reads it (both reviewers checked) |
| 11 | Low | `early is None` always true there | Accepted: kept as a guard |
| 12 | Low | "retrieved at" time in evidence | Deferred (G) |
| 13 | Medium (scope) | Phrase-less questions (gold rate) not started early | Deferred (G); cache covers repeats |

Checked correct by both: early spec always equals final spec when a phrase exists; no extra "let me check"
line; stale flag read in the same thread; no deadlock.
