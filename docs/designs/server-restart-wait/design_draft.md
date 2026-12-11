# Keep the app working while the server restarts (speed fix 2 of 9)

Owner ask 2026-12-10: "మొత్తం 9 వరుసగా" (all 9 speed fixes in order). Fix 2 = the app should not break for the
~15-30 s while Railway swaps to a new server version.

## 1. What happens today (measured, Railway logs 2026-12-08 .. 12-11)

- One uvicorn worker on Railway with a volume at /data (SQLite). Railway docs: a service with a volume ALWAYS has
  downtime on redeploy, because the old container must stop before the new one can mount the volume. A healthcheck
  does not remove it.
- Deploy at 00:01 on Dec 11: old app shutdown 00:01:16.7, container stop 21.9, volume mount 22.9, start 24.0, app
  ready 29.9 (~6 s of Python boot). Railway's edge answered 502 ("connection refused" / "connection dial timeout",
  3 x 5 s dial tries) until about 00:01:45. Most 502s in the last week sit exactly on deploys.
- During that window every app request gets a 502 from Railway's EDGE. The edge's body is Railway's own JSON
  (`{"status":"error","code":502,"message":"Application failed to respond",...}`), never FastAPI's `{"detail": ...}`.
  Our own routes that answer 502/503 (TTS off, vision off, billing gateway ...) ALWAYS carry `detail`.
- The app shows these as errors: screens show "failed", the chat shows its generic failure, `pos_repository._send`
  retries only `statusCode == null` (network) after 1.2 s, so a 502 goes straight to the person.

## 2. The change (app only, Dart -> Shorebird patch, no .aab) -- FINAL after 2 fresh reviews

1. `askodoxEdgeDown(status, body)` (lib/core/net/server_restart.dart, pure): true only for 502 / 503 / 504 whose body
   is Railway's own: the words "Application failed to respond", or its JSON `{"status":"error","code":<status>,
   "message":...}` with no `detail`. Positive match, so our own errors (`detail`, `meta_oauth`'s `{"error":...}`, a
   plain-text 503), a carrier proxy or a captive portal page are NOT a restart.
2. ONE shared wait: `AskodoxServerRestart.instance.untilBack(healthy, max:)` runs one `/health` poll (every 2.5 s)
   that every waiting request and the chat await, so ~16 app-open GETs do not each hammer the server while it boots.
   The first 2xx clears the strip and releases everyone; each caller sends its request again once per release.
3. `RestApiClient._requestOnce` (78 files use it): an edge-down answer to a repeat-safe request (GET, or a request
   with an `Idempotency-Key`) waits on the shared poll and is sent again. Budget per request = 3 of its own timeouts,
   10-45 s (a 4 s poller does not wait 45 s); a resend's timeout is cut to what is left (min 5 s), so a request never
   runs a whole extra timeout past its budget. While a restart is known, a TIMEOUT on a repeat-safe request also waits
   (Railway's edge holds a request ~15 s in its dial-timeout phase, the same as our default timeout). These waits do
   not use the caller's `retryCount`. Any real answer from the app clears the strip.
4. A request that is not repeat-safe (plain POST / PATCH / DELETE) is never sent again (it may have reached the old
   server); its error is plain words instead of Railway's JSON: te "ASKODOX కొత్త వెర్షన్‌కి మారుతోంది. ఒక నిమిషంలో
   మళ్లీ ప్రయత్నించండి." / en "ASKODOX is updating. Please try again in a minute."
5. `AskodoxRestartStrip` sits in `MaterialApp.builder` (EVERY screen, not only Home): a small pill at the top, taps go
   through it, the screen under it stays the same element (no lost state). te "ASKODOX కొత్త వెర్షన్‌కి మారుతోంది ·
   ఒక్క క్షణం" / en "ASKODOX is switching to a new version · one moment". It goes at the first real answer or 2xx
   `/health`; a 90 s timer is only a backstop.
6. Net watcher: while the strip is on, a failed `/health` reading is ignored (the edge may hold the probe past its 8 s
   limit) -- a restart is never shown as "no internet" / Lite.
7. Chat (`InAppAssistantService.decide` / `decideStreaming`): an edge-down answer shows the strip; the question is
   sent ONCE more after the shared poll says the server is back, ONLY when that answer came within 3 s (a refused
   connection: the question never reached a server, nothing reserved or charged). A slower 502 may mean the old
   server already reserved AI credits for it, so it is not sent again; the person asks again.

Deferred (reviewer finding, recorded): POS saves carry `client_txn_id` in the body and most POS services replay a
repeated id, but not all (agents, attendance, quick bill, returns, self-shop, shop links have no replay check), so POS
POSTs are NOT made repeat-safe here; they get the plain words. A later branch can audit each route and then pass
`client_txn_id` as `idempotencyKey` in `pos_repository._send`. Also deferred: a newer chat turn started during the
up-to-45 s wait is not cancelled (rare: needs a fast refusal, then a new question within the wait).

Not changed: backend (boot ~6 s), Railway settings (a healthcheck or deploy window would need the owner's yes and does
not remove volume downtime), POST semantics.

## 3. Tests (test/core/net/server_restart_test.dart)

- detection: Railway JSON / HTML yes; `detail` 503, `{"error"}` 503, plain 503, Wi-Fi login page, 500, empty no.
- GET: two edge-down answers, health 502 then 200 -> success, strip on then off.
- our own 503 -> at once, 1 call, no strip.  Plain POST -> 1 call, Telugu words, strip on.
- POST with Idempotency-Key -> sent again.  Server never back -> stops at the 10 s budget floor, nothing resent.
- 16 parallel GETs -> fewer than 6 `/health` calls in all.
- net watcher ignores a failed reading during a restart, not after.
- chat `decide` resent once; `decideStreaming` resent once and never a third time.
- the strip shows on any screen and the page under it stays.

## 4. Every business / every user

All signed screens (shop desk, orders, payments, staff, chat) go through the same client and the same strip, so every
business gets the same wait with no per-screen code. Telugu and English like the Lite strips.
