# Chat live search: start early + 15-minute shared memory (speed fix 6)

Owner ask (2026-12-10): make existing features faster and more automatic without growing the app.
Analysis item 6: "Chat: search ని ముందే మొదలుపెట్టడం + ఒకే ప్రశ్నకి cache".

## Problem
- A chat question that needs the live web (a product's price, "is X released", today's rate) waits for the
  planner call (~0.5-1 s) and only then starts the web search (1.5-3 s). The two run one after the other.
- The same public search ("Oppo Find X10", "gold rate today") asked by many shops within minutes pays for and
  waits on the same Serper/Brave call every time.

## Change (backend only, no app change, no new .aab)
1. `_live_grounding` is split into `_grounding_spec` (what to search, no network) and `_grounding_fetch`
   (the search). Behaviour of `_live_grounding` is unchanged.
2. In `decide`'s routed path, when the user's own words already need a lookup (`_needs_lookup`) AND they name
   the thing to search (a model / product phrase, from the message or recent user turns), the search starts in
   a background thread (`_EarlyLook`, request contextvars copied) beside the planner. With a phrase the
   planner cannot change the query (phrase always wins in `_grounding_spec`), so the early search is never
   wasted. After the planner, the final spec is computed as before; if it equals the early spec the early
   result is used, else a normal fetch runs. The "let me check" hold line is sent at the early start.
3. `SearchCache` wraps the live-research provider in `app_factory`:
   - key = (normalised lower-case query, limit); TTL 15 min; max 400 items (LRU).
   - single-flight: the same search at the same moment runs once; others wait up to 12 s, then search themselves.
   - never kept: queries with a 6+ digit number, an email, or a phone-like number (private); empty answers;
     answers served from Brave/Serper's stored old copy (`last_stale_at` set on the chain right after the call,
     same thread).
   - callers always get copies.

## Not changed
- Deep research path, the late product-name search (`f"{named} {user_text}"`), the universal external result
  service (its own provider), the routing prompt and answer text.

## Risks
- Prices that move inside 15 minutes: acceptable for chat evidence; answers already carry dates/sources.
- Memory: 400 x 5 rows, small.
- Thread leak: early thread is a daemon, joined only when used; when unused (planner says the question is
  about the app etc.) it finishes on its own and its result is dropped (search cost already capped by cache).

## Tests
`backend/tests/test_search_early.py`: cache hit/expiry/limit key, private never kept, empty and stale not kept,
single-flight, early search overlaps the planner and runs once, no early search without a named thing,
a failing early search still answers.

## Change (FINAL after 2 fresh reviews)
A. Single-flight: a waiter waits once; if the leader's answer was not kept (empty, old copy, error) it searches
   at once itself, so identical searches never run one after another (review 1, medium).
B. Minute-by-minute kinds (score, live, results, sensex/nifty/stock/crypto, launch/release, IPL/match,
   election/counting, PNR/running status, Telugu ఫలితాలు/లైవ్/స్కోర్) are kept 90 s, not 15 min (review 2, medium).
C. The cache key carries India's date, so "today" searches never get yesterday's answer after midnight.
D. Keys are sha256 hashes: the user's words are never kept as text. PAN-like and vehicle-number-like queries
   are also never kept.
E. Rows are deep-copied in and out; counters are updated under the lock.
F. Correction to "Not changed": the cache sits on the shared live-research provider, so deep research
   sub-queries and the live-research-aware conversation service also benefit from it (same rules apply).
G. Deferred: a "retrieved at" time in the evidence block, and starting phrase-less searches early (gold rate,
   petrol, news). Not needed for v1.
