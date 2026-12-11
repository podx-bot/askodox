# Consolidated review: server restart wait (speed fix 2)

Two fresh general-purpose reviewers read only `design_draft.md` (first version) and the code paths it names.
Both: "go with changes".

| # | Finding | Outcome |
|---|---------|---------|
| 1 | "No `detail`" is too loose: `meta_oauth.py` `{"error":...}` 503, a plain "temporary" 503 in an existing test, proxies / captive portals | Fixed: positive match on Railway's words / JSON only |
| 2 | Railway's dial-timeout phase holds a request ~15 s = our default timeout, so it shows as a timeout; the `/health` probe (8 s) would turn Lite "offline" on | Fixed: while a restart is known a timeout waits too; the net watcher ignores failed readings while the strip is on |
| 3 | 16 independent retry loops at app open hit the server as it boots | Fixed: one shared `/health` poll every caller awaits |
| 4 | Timeouts stack past the 60 s cap; short-timeout callers would wait 45 s | Fixed: budget = 3 timeouts clamped 10-45 s; resend timeout cut to what is left |
| 5 | Chat resend can charge AI credits twice | Fixed: resent only when the edge refused within 3 s (never reached a server), and only once |
| 6 | Strip only above the Home chat | Fixed: in `MaterialApp.builder`, every screen |
| 7 | Strip "lies" up to 90 s | Fixed: cleared by the first real answer or 2xx `/health`; 90 s only as backstop |
| 8 | POS saves (client_txn_id) not covered | Deferred, recorded in the design: not every POS route replays a repeated id yet |
| 9 | 90 s timer leaks in tests | Fixed: `reset()` cancels it; tests call it in setUp / tearDown |
| 10 | No caller sets `Idempotency-Key` today | Noted: kept (cheap, tested) so a later POS audit can use it |
