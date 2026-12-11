# Consolidated review: fast app open (2026-12-10)

Two fresh reviewers (no chat context) read the first draft (the `/api/me/start` bundle) and the code it touched.

## Reviewer A (what breaks)
1. One slow part holds back every screen (bundle waits for all parts; 24/4 x 8 s worst case).
2. "Any write clears the bundle" fires at once (push-token, test-events, session renew POSTs) and misses raw-http writes.
3. A refresh within 20 s would show the app-open snapshot (old money / orders).
4. The 401 renewer's session check could be answered from the cache.
5. In-process ASGI: one crashing part fails all, thread-pool exhaustion, timed-out sync parts keep their threads.
6. Links built from request.base_url would carry the wrong host.
7. Rate-limit keys collapse to 127.0.0.1; one POST = 24 GETs of work.
8. Header allowlists needed on both sides.
9. Some GETs write or call paid APIs.
10. Saved list per phone, not per account; private values in prefs.
11. Up to ~9.6 MB of JSON decoded on the UI isolate on small phones.
12. Root cause not proven: /health was slow too, so the process stalls.

## Reviewer B (fit and buildability)
1. The bundle runs the same handlers in the same process: server time will not drop; head-of-line blocking.
2. Reuse window serves stale data; shared mutable maps.
3. Write invalidation too blunt / ambiguous.
4. 401 on the bundle would loop through renew.
5. Cache key underspecified (base query, page params, extra headers, demo tokens).
6. Learning / invalidating the saved list unspecified.
7. List per phone, not per account.
8. "Run" lifecycle undefined (resume, hot restart, patch, web).
9. Trigger and wait rules vague (2x timeout worst case).
10. /health goes through its own http client, not RestApiClient; no language header exists.
11. Server spec loose ends (request.app, test imports, 204 sentinel, size cap).
12. Test file location.

## Outcome
Accepted A12 / B1: measured first. py-spy showed the stall in the per-request revocation lookups (new SQLite
connection = full schema parse, twice per request, once on the event loop). The bundle was dropped; all of its
findings fall away with it. The built change is in design_draft.md sections 2 and 5.
