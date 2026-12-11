# Live refresh for shop pages (speed fix 5 of 9)

Owner ask 2026-12-10 ("ఇంకా ఆటోమేటిక్‌గా స్పీడ్‌గా", then "మొత్తం 9 వరుసగా"). Analysis doc item 5:
"Orders / desk / delivery pages: polling బదులు push".

## Problem
Shop staff pages ask the server again and again: desk kiosk every 3 s, orders desk 6 s, order steps 6 s,
front desk / table requests 8-10 s, kitchen 10 s, service shop 10 s. A new customer order can take up to
10 s to show, and every open page costs data, battery and server time on the single uvicorn worker, even
when nothing changed.

## Why not FCM data pushes (the analysis doc's first idea)
- A data push to a phone where ASKODOX is in the background starts a headless Flutter engine for the
  registered background handler. A busy shop makes hundreds of changes a day; that is a real battery cost
  on staff phones, and the native service that could skip those pushes needs a new .aab.
- The refresh only matters while a shop page is OPEN. FCM also adds delivery delay (often 1-5 s, worse
  with Doze) and per-device token fan-out on the server.
So: a long-poll "something changed" channel, used only by open pages. No new package, no native code,
Shorebird patch + backend deploy. Alerts that must reach a closed app (new order sound, payment voice)
keep using the existing pushes, unchanged.

## Design
### Backend
1. `app/services/shop_changes.py`: `ShopChanges`, in memory, one per process (one uvicorn worker today).
   - `boot`: random id made at start; a restart changes it.
   - `bump(business_id)`: version += 1, wakes waiters. Event-loop only (called from middleware).
   - `async wait(business_id, since, timeout)`: returns the version at once if it is > since, else waits up
     to `timeout` for a bump. Bounded: at most 5,000 businesses kept (oldest idle dropped).
2. `ShopChangesMiddleware` (pure ASGI, passes every byte through untouched, never raises):
   - After a non-GET request finishes with status < 400:
     - path `/api/pos/businesses/{id}/...` or `/api/pos/payment-webhooks/{provider}/{id}` -> bump(id);
     - other non-GET under `/api/pos/` or `/api/me/` (customer order, pay choice, cancel, service
       request, rating, booking/reservation/ticket cancel, bill paid/promise, selfshop, returns, pack
       answer): read the JSON response (only if <= 256 KB, copy kept while streaming out) and bump every
       `business_id` string value found up to depth 4, at most 5 ids.
   - Background jobs that change orders with no request are not bumped; the slow poll (below) covers them.
3. `GET /api/pos/businesses/{id}/changes?since=N&boot=B&wait=25` (async route):
   - only a member of that business (owner / staff) may watch; membership checked in a thread pool and
     cached 5 min per (user, business). Rate bucket `changes` 120/min per user.
   - answers `{boot, v}` at once when `boot` differs or `v > since`, else after a bump or `wait` seconds
     (max 25, under the Railway / phone timeouts).
   - no order data is sent; the page still loads its data through its own existing call.

### App (Dart only)
4. `lib/core/net/shop_changes_watch.dart`: `AskodoxShopWatch(businessId, onChange)`.
   - loop: ask `/changes` with a 35 s timeout; on `boot` change or `v > since` -> `onChange()`.
   - first answer only records `boot`/`v` (the page already loaded once).
   - errors: back off 2, 4, 8 ... 30 s, `healthy = false` (page goes back to its old interval).
     404 (old server) -> stops for good, old polling stays.
   - `bool pollDue()`: true when not healthy, or when the page has not loaded for 30 s. Pages call it from
     their existing timer, so a healthy watch cuts a 6 s poll to one safety load every 30 s.
   - stops on page dispose and while the app is paused (lifecycle), restarts on resume.
5. Wire into staff pages: desk kiosk, orders desk, table requests panel, order steps, kitchen steps,
   kitchen screen, service shop. Customer pages (track my order) are unchanged in this step.

## Every business / every user
The channel is per business, the bump is for any write under that business, so restaurant, salon, clinic,
shop, service desk all get it with no per-business code. Pages that never wire the watch keep working.

## Gain (estimate)
New order / payment / request shows in under 1 s instead of up to 10 s; open-page requests drop about 80%
(one waiting call per 25 s plus a 30 s safety load, instead of 4-20 loads a minute).

## Risks
- More than one worker later: versions are per process; a page can miss a bump -> the 30 s safety load
  covers it. Noted in code.
- Many open pages: each is one idle async connection; no thread is held.
- Response sniffing reads only small JSON bodies of non-GET calls; it never changes them.

## Tests
Backend: bump/wait/boot, middleware paths (business path, webhook, sniffed body, GET ignored, 4xx ignored,
big body ignored), endpoint auth (non-member 403), immediate answer, wakes on bump.
Dart: watcher fires on change and boot change, not on the first answer, backs off and is unhealthy on
errors, stops on 404, pollDue behaviour.

## Change (FINAL after 2 fresh reviews)
Both reviewers: go with changes. What changed from the draft above (details in consolidated_review_report.md):
A. Bumps come from where the change is written, not from reading responses. Generic response sniffing is gone
   (it missed table requests, missed shop-link web orders, and let any signed-in user wake any shop).
   - `PosFrontDesk._event` (every desk order step: placed, accepted, ready, cancelled, billed, assigned, late),
     `PosFrontDesk._push` for any `/desk/{id}` push (table requests, cash choice, late alerts),
     `set_pay_choice`, a customer cancelling a table request, `PosPaymentAlerts._match_request` (money seen).
   - The middleware bumps only staff writes under `/api/pos/businesses/{id}/...` and signed payment webhooks,
     and skips read-only POSTs (desk assist, menu photo / video / parse, agent and shop questions).
B. One process-wide counter that only goes up; a dropped shop answers the highest dropped number, so a page's
   version never goes backwards. Bumps are thread safe and wake waiters on the loop ~150 ms later (after the
   commit; close bumps become one wake).
C. `/changes` checks sign-in + membership in the thread pool (`_require(..., "view")`, 404 for non-members),
   cached 5 minutes; the route itself stays async so a waiting page holds no thread.
D. App: the watcher calls the API directly (35 s timeout, no POS retry, no "server refused" nudge); 401/403/404
   stop it until the app resumes; at least 1 s between asks; reloads are debounced (500 ms) and one at a time;
   a restart reload is spread over 0-3 s; nothing loads while the app is in the background, one reload on
   resume; off until `main()` turns it on (tests and previews unchanged). Safety load every 15 s, not 30 s.
E. Phase 0 from review: a shop push that arrives while ASKODOX is open (`/desk/{id}`) wakes that shop's open
   pages at once, with no server round trip.
F. Pages wired: orders desk, orders steps, kitchen steps, KOT kitchen page (relaxed timer), desk kiosk (extra
   trigger only, its 3 s payment check stays). Not wired: service shop (other API, many shops), the customer's
   table requests panel, home kitchen stock page (no server).
G. Shutdown answers all waiting pages. During a deploy a page can still be up to 25 s behind (it is waiting on
   the old server); its next ask sees the new boot and reloads.
