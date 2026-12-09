# Interview opens the pages each person needs (owner 2026-12-09, "Yes")

## 1. The ask (owner's words, short)
Early Access keeps payment voice open and every other page 🚧. After the introduction + interview, open ONLY the pages
that fit what THIS person said, already filled from the interview, switched on, and SHOW them. Agreed with the owner:
(a) the other pages stay visible as 🚧 with the page interview (never hidden), (b) only pages that really work are
opened this way.

## 2. What exists (do not rebuild)
- `lib/core/flags/early_access.dart`: ONE list `askodoxEarlyAccessOpen`, `askodoxEarlyAccessSoon(route)` used by the
  router (`/soon?to=`) and by side-page tiles (🚧). Staff = `askodoxEarlyAccessFull` from `/api/me/tester`.
- `signup_interview.confirm` already makes the shop (name, kind, hours, address, pin, delivery, extra, owner's answers,
  closing time), fills the personal profile, and returns `features` = FEATURES rows that fit + `_solutions` (problems
  the person said -> a page from `chat_actions`, phase 1). The done screen shows each with tell / show / open.
- Gap: those feature routes (`/desk/<id>/menu`, `/pos/<id>/dues`, `/me/vault` ...) are NOT in the open list, so for a
  normal person every "open" button lands on 🚧. That is the bug this design closes.
- `askodoxShopPagePlace(route)` (shop_page_names.dart) turns `/pos/A/dues` or `/my-shop/dues` into the template
  `/pos/<id>/dues` -- used for matching.

## 3. Design
### 3.1 Server: `early_access_unlocks.py` + table `early_access_unlocks`
- Row: `id`, `user_id`, `page` (a TEMPLATE: shop id replaced by `<id>`; `/my-shop/<tool>` kept as is; query dropped),
  `route` (the real route to open, with the shop id), `name`, `why`, `how` (from the feature row, in the interview
  language), `source` (`interview`), `state` `new` | `yes` | `no`, `created_at`, `answered_at`. UNIQUE(user_id, page).
- `READY` (data, one place): the page templates that may be opened for a person = every FEATURES route template +
  a short list of finished shop pages the interview's `_solutions` may point at (`/pos/<id>/sale`, `/pos/<id>/dues`,
  `/desk/<id>`, `/pos/<id>/invoices`, `/pos/<id>/customers`, `/pos/<id>/items`, `/biz/<id>/staff/today`, `/me/bills`).
  A feature whose template is not READY is still shown on the done screen (tell only) but never unlocked.
  Comment: a page becomes READY when it really works (owner's rule 3.b) -- add its template here, nothing else.
- `record(user, features)` called at the END of `confirm` (best effort, never fails the confirm): one row per READY
  feature (existing rows untouched -- a `no` stays `no`). Max 8 rows from one interview.
- `for_user(user)`: the rows; when the person has a DONE interview from before this round and NO rows, rows are made
  once from the stored `result_json.features` (backfill, so the owner's earlier testers get it too).
- `answer(user, id, yes|no)`: sets state. `no` = the page goes back to 🚧 for that person. Never deletes.
- Deleted with the account (`account_privacy.erase_account` list) + test reset (not in KEEP_TABLES).

### 3.2 Routes (`routes/early_access.py`, signed-in, own rows only)
- `GET /api/me/early-access` -> `{staff: bool, pages: [{id, page, route, name, why, how, state}]}`.
- `POST /api/me/early-access/{id}` `{answer: "yes"|"no"}` -> the row. 404 for another person's id.

### 3.3 App
- `early_access.dart`: `askodoxEarlyAccessUnlocked` (set of templates with state != no), loaded at start next to the
  staff check (`_earlyAccessWho` in app_shell) and right after the interview yes; kept in prefs
  `askodox.earlyaccess.unlocked.v1`. Both this key and `askodox.earlyaccess.full.v1` join `askodoxAccountScopedKeys`
  (today the staff flag survives a sign-out to another account -- fixed here).
- `askodoxEarlyAccessSoon(route)` returns false also when `askodoxShopPagePlace(route).page` (or the path, or a prefix
  for non-shop pages) is unlocked. Same function feeds router + 🚧 tiles, so both follow.
- READY FOR YOU card (`AskodoxReadyForYouCard`, `lib/features/early_access/ready_for_you.dart`) above the Home chat
  while any page is `new`: ONE page at a time -- name, why, 🔊 (how, spoken in the app voice), buttons
  అవును (= open it now + state yes) / కాదు (= state no, back to 🚧) / ఆపు (= hide the card for today; pages stay open).
  The interview done screen "open" button opens the page directly (now unlocked) and marks it yes.
- "Filled": shop pages read the shop the interview made; personal pages get the eye bar's page-open prefill
  (`form_fill want: records`) that already exists. Nothing new is filled by this design.
- "Switched on": payment voice already opens for all; no extra switch is flipped by this design (a switch the person
  did not see = surprise). The card's అవును is the switch.

## 4. Not done here (say so)
- No per-page readiness test; READY is the owner's / Claude's judgement written as data.
- Pages opened from the `/soon` page interview: no (that interview collects wishes for unfinished pages).
- Other languages: name / why / how come from the interview's language (te / en / hi as the interview already does).

## 5. Checks
- yes / no / stop only: card buttons అవును / కాదు / ఆపు. ✔
- Every business: rows come from the generic FEATURES + `_solutions`, no per-category code. ✔
- Cost: no model call; one small GET at start. ✔
- Tests: backend `test_early_access_unlocks.py` (record READY only, no keeps no, backfill, other user 404, erase);
  app `early_access_test.dart` (unlocked template opens `/pos/X/dues` and `/my-shop/dues`, `no` goes back to soon,
  staff full unchanged), card widget test.

## 6. Fresh review (one Goldfish reviewer, 14 findings) -- what changed
- `/my-shop/<tool>` and every `/pos|/biz|/desk/<x>/...` route: ONE generic template rule on both sides
  (`template_of` / `askodoxPageTemplate`, second segment -> `<id>`, `/my-shop/x` via the shop-tool map); the server
  keeps a copy of the app's `askodoxShopToolPages`. Not the names table (many pages are not in it).
- Sub-pages: a template opens itself AND every page under it (`/pos/<id>/yield/...`); the yield page's `/trend` and
  `/weekly` are listed as companions in the app. `/desk/<id>` therefore opens the orders page's settings / QR too
  (they belong to that page).
- Sign-out: both globals reset (`askodoxResetEarlyAccess`) and both prefs keys + the card's stop key are
  account-scoped. Start-up reads both prefs keys (small, unawaited; a tapped notification opens later in the shell).
- After the interview yes the app reads the opened pages BEFORE any "Open" / "Show" is pressed; both buttons count as
  the person's yes for that page.
- Payment voice pages are open for everyone, so they are not in READY (they would use up the 8 rows).
- Backfill skips features of a shop the person no longer belongs to (`pos_members`).
- A template unlock applies to every shop the person belongs to -- intended: the person can only reach their own
  shops, and staff permissions still apply on each page.
- Registry entry `early_access_interview_unlocks`; erase on account delete added; test reset already scans user_id.
- Card: "తర్వాత" (later) instead of "కాదు"; the 🚧 page offers "made ready for you -- open it" for such a page; one line
  "free, nothing is sent without your yes" (also spoken with 🔊). Card language = screen language for the buttons, the
  page's name / why / how in the interview's language. The card sits first above the chat (before the about-you,
  morning-brief and reminder chips).
- Not done: awaiting the prefs read before the very first redirect (main stays synchronous; the reads are ms).
