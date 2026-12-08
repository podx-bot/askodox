# Page feedback card + tester groups — design draft (Elephant, 2026-12-09)

Owner ask (2026-12-09): after a person finishes a page's main job, ask once "ఈ పేజీ మీకు అర్థమైందా?" and take
advice by voice / photo / video; keep testers in groups; show staff feedback by page x group; close the loop.
Goal: run the Play closed test (12+ testers x 14 days) with real people and target release ~24 Dec 2026.

Status: DRAFT round 2. Goldfish review done (2 fresh reviewers, `consolidated_review_report.md`); section 10 is BINDING and wins over sections 1-9 where they differ.

## 1. What the person sees (tell + show + do)
- ONE small card above the eye bar (never over the page's own buttons), in the screen language, spoken too:
  "ఈ పేజీ మీకు అర్థమైందా?"  [అవును] [కాదు]  then "మీ సలహా చెప్పండి"  [🎤] [📷] [🎥]  [వద్దు]
- Consent line under the buttons (DPDP): "మీ సలహా ASKODOX మెరుగుపరచడానికే. ఫోటో / వీడియో 90 రోజులు ఉంచి తీసేస్తాం."
- అవును = thanks + card closes (optional 🎤 still offered once). కాదు = the eye opens the page chat room with
  "ఏం అర్థం కాలేదో చెప్పండి" (mic open) — the same room answers the doubt AND files it as feedback.
- Never the words "demo", "not ready", "beta" on the card.

## 2. When it shows (one rule in one place)
- Trigger A (job done): a page reports its main job through ONE call, `AskodoxPageFeedback.jobDone(context)`,
  placed where the page already shows its success (bill saved, order sent, setting saved). No per-page card code.
- Trigger B (no job event on that page): after 90 s of real use on the page (app in foreground, not idle).
- Once per page path per person: stored locally + on server (`page_feedback_seen`). "వద్దు" = never on that page.
- At most ONE card per app session, never within 10 min of another card / guide nudge.
- Never: Home chat, sign-in, OTP, payment / UPI / PIN pages, camera / scanner screens, private routes (same deny list
  the eye bar uses — reuse it, never a second list).

## 3. Data (reuse, no second feedback system)
- Extend the existing `FeatureRequests` store behind `POST /api/me/feature-requests` with
  `kind: page_feedback`, `page` (route path), `understood` (yes / no / null), `text` (typed or transcribed voice),
  `media` (photo / video object keys), `build`, `group` (copied from the person at write time), `lang`.
- Voice: recorded on phone, transcribed server-side with the existing speech path; text kept, audio kept 90 days.
- Video: max 30 s, compressed on phone before upload; photo: normal compression.
- Existing "done" push stays: when staff mark it done the person gets "మీరు చెప్పింది మార్చాం" (one push, in their
  language).

## 4. Tester group
- One field on the person: `tester_group` in {shop_owner, delivery, shop_staff, buyer, tech, low_tech} (or empty).
- Set by (a) the sign-up form row matched by phone or Gmail when the person signs in, or (b) staff in the Command
  Center. The person never types it.
- Each group sees its own work pages first: the chat's first suggestion chips + the eye's first-visit line point to
  the group's pages (delivery -> delivery pages, shop_owner -> bill page, low_tech -> voice-first, fewer chips).
- low_tech: card always spoken, bigger buttons, voice advice offered first.

## 4b. Tester welcome + work interview in chat (owner 2026-12-09)
- When a person with a `tester_group` first opens the app, the chat (not a form) welcomes them:
  "మీరు ASKODOX టెస్టర్ గ్రూప్‌లోకి వచ్చారు. మీ పని అనుభవం చెబితే, అదే ASKODOX మీకు ఆటోమేటిక్‌గా చేసి పెట్టేలా
  మారుస్తాం. దీనికి మీకు 'ASKODOX Founding Member' బ్యాడ్జ్ వస్తుంది."
- Then a short spoken interview, ONE question at a time, answer by voice / tap chips, skip any time (ఆపు):
  1. Introduce yourself: name (already from form, only confirm), work, town, years in this work.
  2. Day's work: what you do from morning to night; which part takes the most time / is most tiring.
  3. Unit economics: how you price, roughly what one item / one trip / one order costs you and earns you, where money
     leaks. Ranges + chips only ("₹10-20 / ₹20-50 ..."), never exact income; optional; never shown to anyone else.
  4. Product yield / wastage: e.g. chicken live weight -> meat, rice bag -> plates, cloth roll -> pieces, fuel ->
     trips; how they measure it today and how much is lost.
  5. Frauds / cheating seen in this work: fake payment screenshots, short weight, credit not paid back, staff cash
     gaps, fake orders, wrong delivery addresses. How they catch it today.
  6. About the app: which ASKODOX page fits their work, what is unclear, what to change, how it could be better.
  7. References: "మీకు తెలిసిన మంచి యాప్ / షాప్ / వీడియో ఏదైనా ఉంటే ఫోటో / చిన్న వీడియో / లింక్ పంపండి".
- Group decides the questions (one question bank per group in one file, not per page): shop_owner -> pricing,
  yield, stock, staff, credit; delivery -> trips, fuel, km, waiting, fake orders; shop_staff -> billing, cash
  handover; buyer -> where they buy, trust, prices; tech -> speed, bugs, ideas; low_tech -> voice only, max 4 questions.
- Answers saved as `kind: tester_interview` in the same feature-requests store (group, build, lang); media kept 90 days.
- Interview can pause and resume later from the chat ("మిగతా ప్రశ్నలు తర్వాత").
- Badge is given for taking part / giving advice, NEVER for Play ratings or reviews (Play policy). Free AI Credits after
  launch on the same rule.
- Command Center: per group summary of answers (common pain points, yield numbers, fraud types) with the raw answers
  below; money answers only as ranges, phones masked.

## 5. Command Center (view `featurerequests`, new tab "పేజీ సలహాలు")
- Table page x group: shown count, అవును %, కాదు %, advice count; sort "ఎక్కువ మందికి ఇబ్బంది ముందు"
  (= no-count x distinct people, then newest).
- Row opens: voice text, photos, videos, group, build, time, phone masked (existing mask helper), status
  new / seen / doing / done.
- Staff set a person's `tester_group` from the person row (permission `analytics:view` to read, staff-edit to write).

## 6. Read route for Claude ("సలహాలు చూడు")
- `GET /admin/cc/page-feedback?since=<iso>&group=&page=` — staff auth, phones masked, media as short-lived links.
- CLAUDE.md gets a 5-line "how to read new feedback" note (route + auth header + what to do with it).

## 7. Privacy
- Retention row: page-feedback media 90 days, text 1 year, all deleted with the account (existing delete path).
- Data registry entry: what, why, who sees, how long, where stored.
- No screenshots taken by the app; photos / videos only when the person taps 📷 / 🎥.

## 8. Fit + cost
- 320 dp phones: card is one row of 2 buttons + one row of 3 icons; tablets: card max width 480 dp, centred.
- Every Indian language: strings through the app's localisation table; speech via the existing voice path.
- Cost: no model call for the card; one transcription per voice advice; media storage bounded by 90 days.

## 9. Guard tests
- No card on denied routes; once per page; "వద్దు" respected; no forbidden words in any language string;
  card layout at 320 dp and 1280 dp; feedback write carries group + build; done -> one push.

## 10. Review fixes (binding)
1. STORE: a NEW table set in a new `page_feedback.py`, never rows in `guide_feature_requests` (that inbox is name-less
   and merges by text). Tables: `page_feedback(id, user_id, kind page|interview_note, page_pattern, understood NULL|0|1,
   text, lang, build, tester_group, status new|seen|doing|done, created_at, updated_at)`,
   `page_feedback_media(id, feedback_id, kind photo|video, mime, data BLOB, bytes, created_at)`,
   `page_feedback_seen(user_id, page_pattern, never, at)`. Same console view area (new view `pagefeedback`,
   "పేజీ సలహాలు", `analytics:view`). అవును / కాదు also add to the existing anonymous `GuideFeedback.record` counts.
2. ROUTES: `POST /api/me/page-feedback` {page, understood, text, lang, build, consent:true}; `POST
   /api/me/page-feedback/{id}/media` (multipart); `GET|POST /api/me/page-feedback/seen`; signed-in + `rate_limit`.
   Staff: `GET /admin/cc/page-feedback`, `POST /admin/cc/page-feedback/{id}` {status}, `GET
   /admin/cc/page-feedback/media/{mid}` (streamed, audited), `PUT /admin/cc/testers/{phone_key}/group`,
   `POST /admin/cc/testers/import` (CSV from the sign-up form). Read route for Claude = `GET /admin/cc/page-feedback?since=`.
3. VOICE: transcript only. The app calls `/voice/transcribe` and posts the text; audio is never kept, so the
   RETENTION row `voice` ("Voice audio: not kept") stays true.
4. MEDIA: SQLite BLOBs like `pos_return_photos`: photo <= 700 KB JPEG, video <= 30 s and <= 8 MB, max 3 per item,
   max 6 media a person a day; video uploads only after the person's yes on mobile data. Periodic job
   `page_feedback_purge`: media 90 days, text 1 year.
5. PEOPLE IN THE CONSOLE: staff see page, group, build, lang, time and the words; no name. The tester's number shows only
   as last 4 (`pii_mask`), and the full number only through a `users:view` link (audited), like `shopretention`.
6. CARD: delivered through the eye's own line slot (`AskodoxGuideNudges`), never a second overlay; it waits while the eye
   line, a walkthrough or the keyboard is up. Switch `askodoxPageFeedbackOn` in `ui_switches.dart` (off in tests, on in
   `askodoxApplyOwnerUi`). Buttons అవును / కాదు / ఆపు (ఆపు = never on this page). After కాదు: 🎤 / 📷 / 🎥 / type.
   Giving advice = the consent; the line above the buttons says so.
7. NEVER-LIST: show only when `askodoxEyeBarShownOn(...)` (Home + private pages out) AND not
   `askodoxBrandHiddenOn(...)` (live camera / face screens, ONE list from the top-bar logo work). OTP / UPI / PIN boxes are
   never on a page with the card (private list). A test per route kind.
8. CLOCK: the eye bar state owns the timer: 90 s on one page, reset on route change and on app pause; idle = no touch
   for 30 s (not counted); last card / nudge time kept in `AskodoxGuideNudges` (10 min gap). "Job done" = ONE call
   `AskodoxPageFeedback.instance.jobDone()` from shared success points (step-kit finish button, `AskodoxPosToast` /
   shared success snack), so pages need no edits; a page with its own success flow adds one line.
9. TESTER GROUP: column `tester_group` on `test_runs.test_testers` (phone key). Matched by PHONE only (accounts are
   phone-keyed); the form's Gmail is only for the Google Group / Play opt-in. Set by staff (console or CSV import),
   never from the app body. The sign-up form carries its own consent line.
10. INTERVIEW: runs through `GuideSessions` (consent, facts list, delete already exist): tester topics added as DATA
   (`work_day`, `pricing`, `yield`, `fraud`, `app_pages`, `references`), chosen and ordered by the AI from the person's
   own Business Kit category (a floor, never a script: flow-not-locked.md). Money = optional RANGES only; the console shows
   money only as group totals with >= 5 people. Fraud answers pass `_safe_text` (names, numbers, links removed).
   Badge = a flag on the guide session when the person finished or gave 3+ advice items; never tied to ratings.
11. LANGUAGES: card, consent line and the done push go through the server's one-time translation (`guide/ask` mode
   `say`, kept per line + language) for languages other than te / en / hi; transcription falls back to typing when speech
   is not supported for that language.
12. COST: card = no model call. Interview = one `write_text` per turn (ASKODOX pays, testers only, max 20 turns).
13. DONE PUSH: `push_service` per row owner, event key `page_feedback_done:<id>`, text in the person's language.
14. PRIVACY WIRING: `erase_account` deletes `page_feedback*` rows + media + the tester group; RETENTION rows
   `page_feedback` (media 90 days, text 1 year); `data_notices` item `feedback`; registry `page_feedback_card`.
   CLAUDE.md names only the env var of the staff key, never a token.
15. TESTS (add): account delete removes feedback + media; staff payload has no user_id / full phone; RETENTION row exists;
   no card with keyboard / walkthrough up; 320 dp Telugu at the largest font.

## Open owner decision (one, yes / no)
- Tester advice (voice / photo / video) can also come from normal users after public release, or only from
  closed-test testers? Draft assumes: everyone, card shown once per page.
