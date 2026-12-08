# Page feedback card + tester groups — design draft (Elephant, 2026-12-09)

Owner ask (2026-12-09): after a person finishes a page's main job, ask once "ఈ పేజీ మీకు అర్థమైందా?" and take
advice by voice / photo / video; keep testers in groups; show staff feedback by page x group; close the loop.
Goal: run the Play closed test (12+ testers x 14 days) with real people and target release ~24 Dec 2026.

Status: DRAFT. Goldfish review not run yet (needs repo push access in the session to finish + build).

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

## Open owner decision (one, yes / no)
- Tester advice (voice / photo / video) can also come from normal users after public release, or only from
  closed-test testers? Draft assumes: everyone, card shown once per page.
