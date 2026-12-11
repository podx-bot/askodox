# Fast app open (owner 2026-12-10, speed fix 1 of 9)

Owner ask (Telugu, 2026-12-10): make existing ASKODOX features faster and more automatic, app size must not grow.
He picked "all 9 in order"; this is fix 1 ("open the app in one call, show saved Home at once").

## 1. What is slow (measured)
- Production (Railway http log, sfo): on app open the phone sends ~16 signed GETs together. 2026-12-10 23:13:48 every
  one took 1.49-1.64 s, `/health` included; seconds later the same routes took 30-75 ms. Over 3 days the routes asked
  only at app open (test-mode, staff/me, conversations, guide-reminders, morning-brief) have a median of 540-640 ms;
  routes asked alone (orders/mine, businesses, dispatch/me) 30-55 ms.
- Local copy of the server (empty data, one uvicorn worker), the same 16 GETs: one after another 389 ms in total,
  all together 715 ms (the first answer only after 431 ms).
- py-spy during the burst: most thread time sat in `deleted_before` (account_privacy.py) and `logged_out`
  (auth_session.py). These are the session revocation checks that run on EVERY signed request, twice: once in the
  outermost `AiUsageUserMiddleware` (on the event loop, so every request, /health too, waited) and once in the route.
  Each opened a NEW SQLite connection; a new connection parses the whole schema (291 tables, 695 objects, ~3 ms of
  CPU) before its first statement. Under the GIL, 16 requests doing that at once share one CPU.

## 2. The change (server only)
1. `app/database/reader.py` (new): `read_conn(path)` keeps one autocommit connection per worker thread per database
   file. If the file was replaced (restore, test reset: different device/inode) it reconnects. At most 4 files are
   kept per thread (tests make a new file per test). Autocommit + WAL = every SELECT sees the newest data, so a
   logout or a deletion takes effect on the very next request, as before.
2. `deleted_before` and `logged_out` use it. Their `CREATE TABLE IF NOT EXISTS` runs only when the SELECT says the
   table is missing (a new or restored file), not on every request.
3. `verify_token(..., check_revoked=False)`: signature + age only. Used ONLY by `AiUsageUserMiddleware`, which just
   labels the request for the AI usage meter. A revoked session still gets 401 from the route (the route calls
   `verify_token` with the full check), so nothing is metered for it. The event loop no longer touches the database
   for any request.

Result on the local copy: one after another 157-176 ms (was 389), all together 247-315 ms (was 715). About 2.3-2.8x
faster for the whole app-open burst, and every other signed request in the app gets the same saving.

## 3. Dropped after review (Goldfish reviewers A and B, 2026-12-10)
The first draft was a `POST /api/me/start` bundle (the phone learns its start GETs, sends them as one call, the
server runs them in-process). Both reviewers found it would NOT cut the server time (same handlers, same process),
would make every screen wait for the slowest part, could serve old money / order numbers to a refresh, could
answer the session check from a cache (breaking 401 renewal), needed rules for non-read-only and paid GETs, link
hosts, rate-limit keys, account switches and memory on small phones. Reviewer A also showed /health was slow too,
so the cause was the process stalling, not per-request cost. Measuring found that cause (section 1); fixing it is
smaller, safer and faster. The bundle is not built.
- "Show the saved Home before the server answers" is also not built: old order, money and payment numbers could
  show for a moment, and the owner's rule is to tell and show only what is true now.

## 4. Size, release, cost
- App size: no change (server only). No Shorebird patch and no .aab: Railway deploys it on merge.
- Cost: none.

## 5. Tests
`backend/tests/test_fast_app_open.py`: signed-out and deleted sessions are still refused while the thread's
connection is reused; a replaced database file gets a new connection and its tables again; another connection's
write is seen at once; each thread has its own connection and keeps at most 4; the middleware path never calls the
revocation hook while the route path still does.

## 6. Every business / yes-no
Nothing is asked of anyone and no screen changes. Every person (shop owner, buyer, driver, staff) and every signed
request gets the saving.

## 7. Next (not in this change)
Many repositories still open a new connection per call (order_repository, pos_store, command_center_repository,
platform_repository, guide_session, conversation_backup ...), ~3 ms each. Moving them to `read_conn` is a wider
change (transactions, row_factory), left for a later piece with its own review.
