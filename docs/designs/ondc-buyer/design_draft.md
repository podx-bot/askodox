# ONDC buyer side in ASKODOX chat (owner 2026-12-19 "ONDC పని మొదలుపెట్టు")

## 0. Why
ASKODOX has few sellers at the start. The owner saw a video of an AI that taps another shopping app and asked whether
ASKODOX can order like that. Tapping other apps (Accessibility) risks Play rejection. ONDC (the government's open
network) lets ASKODOX join as a BUYER APP: any ONDC seller's items, prices and delivery come into ASKODOX, and orders
go through the network legally. Order of sources stays: ASKODOX's own sellers first, then ONDC, then affiliate links.

## 1. What the user sees (yes / no / stop only)
1. User says "2 kg atta కావాలి" (any category). Chat results: our local sellers first, then an "ONDC షాప్‌లు" section
   (shop name, item, price, delivery time, distance), then online / affiliate rows as today.
2. Tap "కార్ట్" on an ONDC card -> sheet: the item with - / + (other items of the same shop can be added from the same
   search), the shop, then ASKODOX asks the seller for the real price (select -> on_select): item total, delivery,
   packing, tax, total, delivery time. Out of stock / changed price is said plainly.
3. Address: the user's saved delivery address (or GPS + typed house/street once); name + phone from the account.
4. ONE card: "₹424 కి ఆర్డర్ చేయనా? డబ్బు సరుకు వచ్చినప్పుడు (Cash/UPI on delivery). మీ పేరు, ఫోన్, అడ్రస్ ఈ షాప్‌కి
   వెళ్తాయి." అవును / కాదు / ఆపు. అవును -> init (if not yet) + confirm -> order id + state.
5. "నా ONDC ఆర్డర్లు" page: order, state (Created / Accepted / In-progress / Completed / Cancelled), refresh (status),
   cancel while the seller allows it.

## 2. Payment (owner rule: ASKODOX never holds money)
- v1 = ONLY pay on delivery (ON-FULFILLMENT, collected_by BPP) and only for items whose
  `@ondc/org/available_on_cod` is true. Prepaid items show "ముందే కట్టాలి -- త్వరలో" and no order button.
- ASKODOX earns the buyer-app finder fee (`@ondc/org/buyer_app_finder_fee_amount`, setting `ondc.finder_fee_percent`,
  default 3) which the seller side settles to ASKODOX. No money passes through ASKODOX in v1.
- Prepaid (ON-ORDER collected_by BAP) means ASKODOX collects and settles to sellers (RSF) through a payment partner =
  an OWNER DECISION later (escrow / nodal account), not built.

## 3. Modes (nothing changes for users until the owner says)
Env `ASKODOX_ONDC_MODE` = `off` (default) | `mock` | `preprod` | `prod`; env `ASKODOX_ONDC_AUDIENCE` = `staff` (default)
| `everyone`. `staff` = owner / staff / testers (`who_tests`). `mock` is ALWAYS staff-only and every mock shop/item
says "పరీక్ష" (test) in its name: a mock order never reaches anyone.
- `mock`: an in-process seller network (`ondc_mock.py`, data rows across RET domains) answers search / select / init /
  confirm / status / cancel through the SAME signed callback path as the real network (its own throwaway key pair),
  so the whole flow can be tried on a phone today.
- `preprod` / `prod`: real gateway + registry URLs (data `ENVIRONMENTS`); needs keys + subscriber domain (section 6).

## 4. Server
`app/services/ondc/` (dependency-free except `cryptography`, already in requirements):
- `crypto.py`: ed25519 sign / verify, BLAKE2b-512 digest, `Authorization: Signature keyId="<sub>|<ukid>|ed25519",
  algorithm="ed25519",created,expires,headers="(created) (expires) digest",signature` build + parse, x25519 + AES-256-ECB
  challenge decrypt for `/on_subscribe`, site-verification html.
- `domains.py`: DATA rows for every retail domain (RET10 grocery, RET11 food, RET12 fashion, RET13 beauty, RET14
  electronics, RET15 appliances, RET16 home & kitchen, RET17 toys, RET18 health & wellness, RET1A auto parts, RET1B
  hardware, RET1C building, RET1D agri inputs, RET1E chemicals) with words (en + te) + Telugu name. `pick(subject,
  category)` -> up to 3 domains; nothing matched -> the 3 widest (RET10, RET16, RET14). A new domain = one row.
- `store.py` (sqlite, `read_conn` not used: these are writes): `ondc_txns` (txn id, user, domain, bpp, stage, json),
  `ondc_callbacks` (message_id, action, bpp_id, body, at; 2 days), `ondc_orders` (id, user, txn, bpp, provider, state,
  quote, address (sealed with `field_crypt`), created, updated), `ondc_keys` (ukid, public keys, private keys sealed).
- `client.py` (`OndcBuyer`): `search(user, subject, category, gps, area_code, wait_ms)` sends to the gateway (or mock)
  and waits up to `wait_ms` (default 2500, setting) for on_search callbacks; `quote()` (select, wait 8 s), `prepare()`
  (init, wait 8 s), `place()` (confirm, wait 10 s, idempotent per client_txn_id), `status()`, `cancel()`. Every
  request is signed; every callback is verified (registry lookup of the BPP key, cached 1 h; mock key in mock mode)
  and answered ACK / NACK synchronously; work happens after the ACK.
- `catalog.py`: on_search catalog -> chat rows (`id` "ondc-<bpp>-<provider>-<item>", `origin`/`source`/`match_source`
  = "ondc", `segment` "ondc", `open_strategy` "ondc_cart", `destination_url` EMPTY, `ondc` = {txn, bpp_id, bpp_uri,
  domain, provider_id, location_id, item_id, fulfillment_id, cod, max_qty, provider_name}). Items disabled / count 0 /
  provider closed are dropped. Max 12 rows (setting), nearest shop first, then price.
- Routes: protocol `POST /ondc/{on_search|on_select|on_init|on_confirm|on_status|on_cancel|on_update|on_track}`,
  `POST /ondc/on_subscribe`, `GET /ondc-site-verification.html`; app `POST /api/ondc/quote`, `POST /api/ondc/orders`
  (prepare), `POST /api/ondc/orders/{id}/confirm` (the yes), `GET /api/ondc/orders`, `GET /api/ondc/orders/{id}`
  (status refresh), `POST /api/ondc/orders/{id}/cancel`; admin `GET /admin/cc/ondc` (mode, keys public part, last
  callbacks, counts), `POST /admin/cc/ondc/keys` (make a key pair; private parts never leave the server).
- Chat: `universal_deals` discovery runs ONDC right after our own sellers (`registered_and_external`) and before the
  web / marketplace / affiliate rows, only for a product need, only with a GPS point, only when the mode lets this user
  see it; a failing ONDC never breaks discovery (`errors.append("ondc:...")`).

## 5. App
`lib/features/ondc/`: `ondc_repository.dart` (pos `_send` pattern), `ondc_order_sheet.dart` (items -/+, quote, address,
`AskodoxYesNoStop`), `ondc_orders_screen.dart` (`/me/ondc-orders`). Chat: `UniversalMatch` keeps `origin` + `ondc`
(fromJson + toJson); `chatResultActionFor` returns `ChatResultAction.ondcCart` when `openStrategy == 'ondc_cart'`;
`_MatchCard` shows one "కార్ట్" button opening the sheet; segment `ondc` placed after our own sellers. Only icons in
`release_icons_2016.txt` (Dart-only = Shorebird patch on 2016).

## 6. What only the owner can do (told one tap at a time, in Telugu with pictures)
1. Sign up at portal.ondc.org for ASKODOX AI (e-KYC, GSTIN in Bhagya Sri's name), fill the profile 100%.
2. Read and accept the Network Participant Agreement (his / Bhagya Sri's signature).
3. Pick role "Buyer app", domains retail; ask for pre-prod access.
4. Say yes to a subscriber domain (e.g. `ondc.askodox.com` -> DNS record) and to storing keys; then Claude registers
   (`/subscribe`), runs the flows on pre-prod and books the ONDC demo.
Prod later needs: grievance officer details (IGM), a demo pass, the probation checklist.

## 7. Not in v1 (said, not hidden)
Prepaid (BAP collection + settlement), IGM complaints flow (needed before prod go-live), returns, rating, track map,
services domains (rides, logistics, finance) -- each a later step.

## 8. BINDING v1 (after 2 fresh reviews, 2026-12-19; this section wins over 1-7)
Reviews: "what breaks" (25 findings) + "fit / buildability" (25 items). Fixed here; not-fixed ones say why.
1. YES = PII + PRICE IN ONE STEP. Flow: card -> sheet -> select (quote, no PII) -> address -> ONE yes card that shows
   the quote total, "డబ్బు ఇప్పుడు కాదు, సరుకు వచ్చాక", "మీ పేరు, ఫోన్, అడ్రస్ ఈ షాప్‌కి వెళ్తాయి", the seller's
   cancel / return / ship-time terms. On అవును: init (PII leaves only now) -> if on_init total (paise) == the shown total
   AND the quote ttl is alive -> confirm. Else STOP: 409 `changed` + new quote, the user is asked again (second yes =
   confirm with the new hash). Confirm takes `quote_hash` + `client_txn_id` (idempotent; a retry never sends a 2nd
   confirm). Money in integer paise.
2. CONFIRM NEVER "FAILS" SILENTLY: no on_confirm in 10 s -> state `checking` (user: "షాప్ జవాబు కోసం చూస్తున్నాం").
   Job `ondc_tick` (60 s): `status` for `checking` / open orders; `checking` past ttl + 2 min -> `cancel` reason 999 ->
   state `not_placed`, push. A late on_confirm / on_cancel updates that same order only.
3. SERVER TRUSTS ONLY IDS FROM THE APP: quote takes (search_id, bpp_id, provider_id, location_id, [item_id, qty]); bpp_uri,
   price, domain, fulfillment come from the stored on_search rows (`ondc_items`, 2 h). One order = one bpp + provider +
   location (409 `one_shop`).
4. CALLBACKS: `async def`, raw `await request.body()` (cap 4 MB, 413), BLAKE2b digest + ed25519 on those bytes, keyId
   subscriber == context.bpp_id, registry lookup cached 1 h by (subscriber, ukid), misses cached 10 min, rate limit per
   IP; NACK when bap_id is not ours, transaction / message unknown (on_status / on_update / on_cancel may be
   unsolicited but the txn must be ours and its bpp must match). Store, ACK, then act. Raw on_search bodies are NOT kept
   (only parsed item rows); order-stage bodies kept sealed (`field_crypt.seal`) with the order, 180 days.
5. WAITING: app routes stay sync `def` and poll the callback table every 150 ms; at most 16 ONDC waits at once
   (`busy` 429 past that). Outgoing requests are written BEFORE sending. Restart-safe through `ondc_tick`.
6. MOCK: in-process only (`ondc_mock.MockNetwork` called directly, then `handle_callback` with bytes it signed with its
   own throwaway key; the public routes refuse the mock subscriber). Mock rows: names start "పరీక్ష", `test: true`,
   tables have a `mode` column; mock is ALWAYS staff / testers only, whatever the audience env says.
7. WHO SEES IT: env `ASKODOX_ONDC_MODE` (off default) + `ASKODOX_ONDC_AUDIENCE` (staff default). `everyone` is refused in
   code until the IGM complaint flow exists (`IGM_READY = False`). Guests never. `_discover` gets a precomputed
   `ondc_allowed` from its two callers (it has no Request). Old apps never get ONDC rows: only a request carrying header
   `X-Askodox-Ondc: 1` (new app) gets them. Every `/api/ondc/*` route checks the same gate + order ownership (user_id).
8. CHAT SPEED: the ONDC search starts in a thread at the START of `_discover` and is joined at the end with what is left
   of `ondc.wait_ms` (default 2500, `SETTING_BOUNDS`). Late shops = later phase (follow-up "ఇంకా షాప్‌లు"). A local
   catalog index (periodic city search + incremental pushes) = later phase, said in section 7.
9. PLACE: needs a GPS point; pincode = demand pincode or `GoogleMapsService.reverse_geocode` (now also reads
   `postal_code`), cached by `external_call_budget`; GPS sent rounded to 4 decimals; search context city "*" (std code
   table = later; checked on pre-prod). No user id / phone in a search. No point -> source_status `needs_location`.
10. ROWS: only items an ASKODOX user can finish today: enabled, count > 0, cash / UPI on delivery
   (`@ondc/org/available_on_cod`), no customisation group needed, not marked prescription. Others counted in the trace
   (`not_shown`), never dead cards. Row carries mrp (maximum_value), unit / measure, returnable / cancellable /
   return_window / time_to_ship / veg_nonveg / statutory block -> shown on the sheet. Domains: `domains.py` maps the
   brain's own `demand.domain` / subcategory FIRST (data rows), words only as fallback; up to 3 domains per search.
11. RESULT CONTRACT: section kind `ondc` (server `result_orchestrator` + `platform_schema._RESULT_SECTIONS`), second in
   `DEFAULT_ORDER` (after `local`), `SECTION_SOURCES["ondc"]=("ondc",)`, flag `results.ondc` (Command Center
   FEATURE_FLAGS), `source_status["ondc"]` (ok / no_results / needs_location / disabled / error / off), skipped for
   side OFFER, service needs, used asks and channel `local`.
12. STORAGE / PRIVACY: tables use `user_id`; `ondc_orders`, `ondc_txns` erased in `account_privacy.erase_account`;
   address sealed; private keys sealed with `secret_box` (refuses without ASKODOX_SECRETS_KEY); admin key route needs
   `integrations:manage`; admin view shows only action / bpp / state / time.
13. UNSOLICITED UPDATES: on_status / on_update / on_cancel set the order state (newer `updated_at` wins) and push the
   buyer ("ఆర్డర్ ... దారిలో ఉంది"); an amount change is said with the new amount.
14. APP: `UniversalMatch` keeps `origin` + `ondc`; `ChatResultAction.ondcCart` first in `chatResultActionFor`; segment
   `ondc`; card button "కార్ట్" + typed "yes / order it" open the sheet (executor branch); sheet = items -/+ (qty
   prefilled from the ask), quote, address from profile addresses, `AskodoxYesNoStop`; ఆపు after confirm went = "ఆర్డర్
   వెళ్లిపోయింది, రద్దు కావాలంటే రద్దు నొక్కండి". Orders page `/me/ondc-orders` (screen help entry). Section title
   "దగ్గర్లో షాప్‌లు (ప్రభుత్వ ONDC నెట్‌వర్క్)". Only release-2016 icons, `AskodoxLook` colours.
15. NOT FIXED (why): finder-fee settlement / RSF reconciliation, GST / TCS check with a CA, IGM complaints, prepaid,
   food customisation, fashion size pickers, local catalog index -> all needed before `everyone` / prod and listed as
   owner / next steps; v1 is staff-only so none of them can reach a real buyer.
