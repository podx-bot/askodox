# Nothing found: links, nearby shop call, closest item, ask our sellers (design draft v1)

Owner 2026-12-20 ("కట్టు", answering the chain: our sellers → ONDC → affiliate links → nearby shop → closest item →
ask our sellers "someone wants this"). Every product AND service ask, every category, every language on screen.

## 0. What already exists (checked in code, not rebuilt)
- Our sellers, ONDC (`ondc`), staff affiliate catalog (Meesho / Flipkart / Wishlink / Amazon / other; label chip
  "Affiliate" via `paidPlacementLabel`), Command Center partner links, nearby Google Places shops
  (`nearby_external` / `wider_local`, name, distance, rating, open-now, Maps + Directions).
- Section order stays `DEFAULT_ORDER` (local first: owner 2026-11-10 "nearby first"). NOT reordered.
- Every signed-in chat search already creates a deal and `broadcast_need` sends an in-app lead to app sellers whose
  OWN listing names the item (`candidate_providers`, max 25). Sellers see leads in Updates (`/deals/leads`).
- Zero rows today: text-only notice `askodoxNoResultsText`; no closest-item idea, no way to ask other shops.

## 1. New pieces
A. Nearby shop phone + Call. Places field mask adds `places.nationalPhoneNumber` (same Enterprise SKU as rating /
   openNow already requested: no extra cost). Row field `phone` (digits/+ only). App: `UniversalMatch.phone`; card
   button "కాల్" (key `askodoxCall-<id>`) opens `tel:` through `askodoxOpenOutside`. Only external Places rows carry it
   (our sellers' phones stay hidden until consent, unchanged).
B. EarnKaro in the staff catalog: platform `earnkaro` (hosts `ekaro.in`, `earnkaro.com`, no site search). Shows as
   "Affiliate" like the rest.
C. "Nothing to buy" card (app), shown under the results when the search ran and NO row is buyable: no row in
   segments registered / individual / ondc / used / surplus / deals / nearby_external / wider_local / partner and no
   affiliate / staff-catalog / marketplace row. Organic web pages and videos do not count as buyable. Not shown for
   jobs, sell asks, advisor-held results, failed searches, or when a provider outage made the search fail.
   1. App calls `POST /deals/similar {subject, lang}` -> `{for, names: [<=3]}`. Server: one `write_text` call
      (max_tokens 120), prompt asks for up to 3 closest items/services a shop in India sells, one per line, in the
      asked language, no prices / brands invented / links; parse lines, drop empties, duplicates of the subject,
      anything > 40 chars or with digits-only / URLs. Cached 7 days per (subject lower, lang) through
      `external_call_budget.cached_call("similar_items", ...)`. Rate limit 30 / IP / hour. No model / error = names [].
      Public (guests too): it never touches personal data.
   2. Card step 1 (names not empty): "<subject> ఎక్కడా దొరకలేదు. దగ్గరగా ఉండేది: <name1>. అది వెతకనా?" with
      AskodoxYesNoStop (`askodoxSimilar`). Other names shown as small chips (tap = search that one). Yes = a new chat
      search for name1 through the normal send path (`onSearchFor`), so every source runs again for it.
      No (or names empty) -> step 2. Stop -> card hides, nothing sent.
   3. Card step 2 (signed in, deal id present): "మన ASKODOX షాప్‌లకు '<subject> కావాలి' అని అడగనా? మీ పేరు, నంబర్
      వెళ్ళవు." Yes -> `POST /deals/{id}/ask-sellers`. Answer line: "<n> షాప్‌లకు అడిగాను. ఎవరైనా ఉంది అంటే ఇక్కడే
      చెప్తాను." or (n=0) "ఇప్పుడు దగ్గర్లో సరిపోయే ASKODOX షాప్ లేదు. మీ అభ్యర్థన సేవ్ అయింది." No / Stop -> hide.
      Guest: step 2 says sign-in is needed (no button beyond the existing sign-in path).
D. `POST /deals/{id}/ask-sellers` (signed-in owner of an ACTIVE NEED only; 404 otherwise). Targets, max 25, never the
   requester, active shops only:
   - existing `candidate_providers` (listing names it), plus
   - POS shops (`pos_businesses`, status active) whose `template` fits the ask (map below) and whose pin
     (`shop_profiles` lat/lng) is within 15 km of the deal's point, or, with no point on either side, whose address
     shares a place token with the deal's `location_text`. Shop owner = `owner_user_id` (app user).
   - Template map from the ONDC domain picker (`ondc.domains.pick(demand)`, already all-category):
     RET10 grocery -> kirana, supermarket, general, wholesale, vegetables; RET11 food -> restaurant, bakery;
     RET12 fashion -> clothing; RET13 beauty -> general, supermarket, pharmacy; RET14 electronics -> electronics,
     repair; RET15 appliances -> electronics; RET16 home -> general, hardware, supermarket; RET18 health -> pharmacy;
     RET1A auto -> hardware, repair; RET1B hardware -> hardware; RET1C B2B -> wholesale; RET1D agri -> vegetables,
     hardware; meat words -> meat_fish; jewellery words -> jewellery; stationery words -> stationery. Service need ->
     repair / salon by the same picker's hints; nothing fits -> only `candidate_providers` (no blast to every shop).
   - Each target gets a lead row through the same `universal_notifications.reserve_notification` (one per deal +
     seller: a second press never duplicates) with message "ASKODOX: <area> దగ్గర ఒకరికి '<subject>' కావాలి" --
     subject + area only (no name, phone, budget). Plus one push (title "ఒకరికి ఇది కావాలి", body subject + area,
     route `/updates`, event key `want:<deal>:<seller>`).
   - Per buyer: 5 asks a day (429 after). Answer `{sent, already}`.
   - The existing interest -> requester consent -> contact flow is unchanged.

## 2. Flags / cost / privacy
- Feature flag `results.nothing_found` (default on) gates the card server-side endpoints (403 when off).
- Cost: model only when nothing buyable came back, cached a week; Places phone is the same SKU.
- No buyer data leaves: shops see subject + area; contact only after the buyer accepts (existing).

## 3. Tests
- Backend: similar parser (junk / urls / duplicates / cache), endpoint guest ok, rate limit; ask-sellers: owner
  only, template map per domain, 15 km pin filter, address fallback, never requester, idempotent, daily cap, push
  called, message has no price / phone; Places row carries phone; earnkaro platform host detection.
- App: buyable rule (empty / videos-only -> card; any nearby / affiliate row -> no card); card steps yes / no / stop
  with fake repo; Call button shows only with a phone.

## 4. Not built (say so)
- Reordering sections (owner's local-first rule stands). Amazon affiliate API (declined 2026-12-11).
- Similar items are suggestions by the model: the yes runs a real search, nothing is shown as found before that.

## 8. BINDING v2 (after 2 Goldfish reviews, 2026-12-20) -- this section wins over 1-4 where they differ
8.1 Wording (honest): never "ఎక్కడా దొరకలేదు". Card: "'<subject>' ASKODOX లో కొనడానికి దొరకలేదు." Step 1: "ఇలాంటిది:
    <name>. అది వెతకనా?". Step 2: "మన ASKODOX షాప్‌లకు '<subject>' కావాలి అని అడగనా? మీ పేరు, నంబర్ వెళ్ళవు."
    Done: "<n> షాప్‌లకు తెలిసింది. ఎవరైనా 'ఉంది' అంటే మీ అభ్యర్థనలోనే కనిపిస్తుంది." / none: "ఇప్పుడు దగ్గర్లో
    సరిపోయే ASKODOX షాప్ లేదు. మీ అభ్యర్థన సేవ్ అయింది." Strings te / en / hi (other languages fall back to English,
    as the results view already does). No buyer push promised (interest reaches the buyer's request as today).
8.2 Health asks (strict domain RET19, or medicine / tablet / syrup / మందు / दवा words): NO closest-item step (a
    model substitute for a medicine is unsafe); straight to step 2.
8.3 Loop: a search started from the card's step-1 yes never shows step 1 again (screen marks that turn). After a
    step-1 yes the original card stays and moves to step 2 for the ORIGINAL subject.
8.4 Buyable rule (app, pure `askodoxNothingBuyable(results)` in chat_result_policy.dart): a row is buyable when
    `askodoxSegmentOf` is not online / video / jobs, or `paidPlacementLabel != null`, or it has a price (a web store
    row with a price is a place to buy; found by the existing chat tests). Card shows only when searched,
    not failed, no advisor hold, deal intent buy, subject not empty, flag `results.nothing_found` on, and no row is
    buyable.
8.5 `POST /deals/similar` {subject, lang}: lang in (en te hi ta kn ml mr bn gu or pa) else en; subject 2..80 chars;
    `rate_limit.check(request, "similar_items", limit=30, window_seconds=3600)`; flag off -> 403. Health -> names []
    with `skip: "health"`. Cache = DB table `similar_item_names (key TEXT PRIMARY KEY, names TEXT, at TEXT)`, names
    kept 30 days, an empty answer 1 day. Model: `write_text(prompt, max_tokens=120)` in a worker thread with an 8 s
    overall wait (late = [] not cached). Cost row `similar_items` in `DEFAULT_COST_INR`. Parse: lines, strip bullets /
    numbers / quotes, drop URLs, digits-only, > 40 chars, equal to the subject (casefold), keep 3.
8.6 `POST /deals/{deal_id}/ask-sellers`: `_authenticated_app_user`; 404 unless the deal is the caller's, side NEED,
    status ACTIVE; flag off -> 403. Buyer cap 5 asks a day = rows of the small table
    `want_asks (deal_id INTEGER PRIMARY KEY, user_id TEXT, at TEXT, sent INTEGER)` made today by the caller; a second ask of the same deal = same answer,
    nothing new sent (idempotent). Targets (never the requester, owner id starts "app-", shop status 'open'):
    a) `candidate_providers` (their listing names it);
    b) POS shops whose active `pos_products` names are relevant to the subject (`relevant_to`) -- they bill it;
    c) POS shops whose template fits the STRICT domain match (no WIDE fallback; nothing matched = no template
       targets): RET10 kirana / supermarket / general / wholesale / vegetables; RET11 restaurant / bakery; RET12
       clothing; RET13 general / supermarket / pharmacy; RET14 electronics / repair; RET15 electronics; RET16 general /
       hardware / supermarket; RET17 general / stationery; RET18 vegetables / hardware; RET19 pharmacy; RET1A
       hardware / repair; RET1B hardware; RET1C hardware / wholesale; RET1D hardware; plus word lists meat / chicken /
       fish / mutton / చికెన్ / మటన్ -> meat_fish, gold / silver / jewellery / నగలు -> jewellery, book / pen / notebook ->
       stationery, haircut / salon / beauty parlour -> salon, repair / service / fix -> repair.
    b and c need nearness: both pins (shop_profiles lat/lng, deal latitude/longitude) within 15 km, else the shop
    address shares a place token with the deal's location_text; neither = not a target. Order b, then c by distance;
    max 25 total. Per shop cap 10 want-leads a day (count `universal_notifications` rows for that target with
    provider_message_id LIKE 'want:%' created today).
    Each target: `reserve_notification(deal, requester, seller, 1, km, None, message)` then `mark_sent(id,
    f"want:{deal}:{seller}")` (so the existing interest button works). Message: "ASKODOX: <area> దగ్గర ఒకరికి
    '<subject>' కావాలి / Someone near <area> wants '<subject>'" (no name / phone / budget in the message; the
    existing leads list may still show the deal's qty / budget as it does today for every lead). Push through
    `push_service(container).notify_async(seller, title, body, route="/updates", event_key=
    f"order:want-{deal}-{seller}:request")` (= the seller's "leads" switch), only 08:00-21:00 India time.
    Answer `{sent, already, shops}`: sent = new leads now, already = shops told before for this deal (incl. the
    automatic broadcast), shops = sent + already. App says shops.
8.7 App wiring: UniversalMatch.phone (ctor / fromJson / toJson); Call button `askodoxCall-<id>` with
    `Icons.call_rounded` via `askodoxOpenOutside(context, Uri(scheme: 'tel', path: phone), source: 'nearby_call')`.
    New widget `AskodoxNothingFoundCard` (lib/features/home/presentation/chat_nothing_found_card.dart), keys
    `askodoxNothingFound`, `askodoxSimilar{Yes,No,Stop}`, `askodoxAskSellers{Yes,No,Stop}`, `askodoxAskSellersDone`,
    calls through `AskodoxNothingFoundApi` (repository methods on `UniversalMatchRepository`: `similarItems`,
    `askSellers`; fake + mock updated). `_ChatResultsView` gets `onSearchFor(String)` -> screen `_send(text)` with
    a "from similar" mark. Guest: step 2 says to sign in (no call).
8.8 Flag `results.nothing_found` in FEATURE_FLAGS, `_CLIENT_FLAGS`, app defaults. Registry entry
    `nothing_found_card` in docs/approved_features.json (middle of the list). EarnKaro: PLATFORMS + validation
    message + hosts ekaro.in / ekaro.co / earnkaro.com.
8.9 Not built, and why: section reorder (owner's local-first rule 2026-11-10); a per-shop leads on/off switch (the
    existing push "leads" switch mutes the push; caps limit the rest); buyer push on a shop's "ఉంది"
    (existing consent flow unchanged); merging the notify-me chip (kept beside the card).

8.10 Owner 2026-12-20 "ఆపు అనే పదం లేదు" (కాదు already stops): this card, the ONDC cart sheet and the ONDC cancel show
     only అవును / కాదు (`AskodoxYesNoStop(showStop: false)`). Other screens that still show ఆపు are not changed here.
