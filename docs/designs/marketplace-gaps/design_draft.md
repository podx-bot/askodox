# Marketplace gaps: listing from photo, stock truth, delivery promise, returns, due reminders, one cart, escrow (design draft v1, 2026-12-11)

## 1. Owner's ask (2026-12-11, his words summarised)
After the comparison doc ("Amazon, PhonePe, PolicyBazaar ఇంకా ఇతర apps లో ఉండి ASKODOX లో లేనివి"): build what is
missing and keep it ready for users. ASKODOX itself will not hold payments, so add an ESCROW option through a payment
partner. Claude tests both sides (buyer, seller) first; then the owner and Claude test together (Claude person 1, owner
person 2). Standing rules: every flow ends with the user's yes / no / stop; ready for every business; payments are
always the user's own yes; do not sign up for or accept any partner's terms (the owner does that).

## 2. What exists (checked in code, 2026-12-11)
- Items: `pos_products` (attributes JSON, online price, sold_out_on, track_stock, low_stock_milli), photos, clips.
  Video / photo / shelf import -> `PosFrontDesk.import_menu` (always `track_stock` 0). Attribute specs per catalogue
  template: `catalogue_templates.attributes / clean_attributes / smart_fill`. No per-item Q&A for shop items.
- Stock: `pos_stock_moves` log, `_stock_map`. `_menu` marks `available` false when tracked stock <= 0 or sold out
  today. `_items_from` refuses unavailable items but never compares the ORDERED QTY with stock, and open (placed, not
  billed) orders hold nothing. Camera counts never write stock. Marketplace search shows OUT_OF_STOCK items.
- Orders: `pos_desk_orders` per shop (sources table_qr, shop_qr, counter, reception, shop_link, desk_phone). Cart is
  client side, one shop. Delivery / takeaway orders are billed on accept and the bill is shared to the customer
  (`pos_bill_shares`), so `PosReturns` already works on them by invoice id.
- Delivery: own riders `pos_delivery_jobs` (tracking link `/t/{token}` + drop code), `trip_live` ETA, courier AWB link.
  NO delivery-date promise anywhere.
- Returns: `PosReturns` (rules, up to 3 photos read by AI, owner decides on doubt, pickup job, credit note). The photo
  reference is the shop's listing photo; the PACKING photo (`pos_pack_photos`) is not used.
- Money: ASKODOX never collects order money (`orders._online_payment` refuses). No escrow code. Razorpay Orders exist
  (billing); no Razorpay Route. Flags in `command_center_repository.FLAG_DEFAULTS`; hard gates are env vars.
- Papers: `paper_vault.read_paper` reads bill / warranty, stores nothing. No due-date reminders for policies, EMIs,
  electricity / phone / gas bills.

## 3. Design (binding)

### 3.1 Full listing from a photo / video (seller)  -- `services/listing_fill.py`
- `preview(business_id, user, product_ids)` (products permission): for each item (max 20 a call) returns
  `{product_id, name, template, attributes: {key: value}, missing: [keys], price_suggest_paise, qa: [{q_te, q_en,
  a_te, a_en}], stock_seen: int|null}`. Nothing is saved.
  - attributes: the item's own photo (`pos_product_photos`) read ONCE with a prompt that lists ONLY the shop's
    catalogue template attribute specs (key, kind, options, unit); answer passes `clean_attributes`. Values already
    in the item's attributes JSON are kept (never overwritten). No photo / no image service -> `smart_fill` on the
    item's name + about words only.
  - price: the existing rate suggester (`PosFrontDesk._suggest_rates`) on items with no price; an MRP read from the
    label is shown as MRP only (never set as the price by itself).
  - Q&A: BUILT FROM FACTS ONLY, no model: delivery (shop delivers? promise rule 3.3), returns (the shop's return
    rules `PosReturns.rules`; none -> "షాప్‌ని అడగండి"), each filled attribute (warranty, size, colour, expiry, brand),
    price includes tax, cash / UPI. A fact that is missing -> no question for it. Max 6.
  - stock_seen: the video / shelf read's counted quantity when the import carried one (`qty` on the import row), else null.
- `save(business_id, user, rows)`: the seller's yes. Writes attributes (merge), Q&A rows (`pos_item_qa`: business_id,
  product_id, q_te, q_en, a_te, a_en, source 'facts', updated_at; replaced per item), price only where the item had
  none, and when `stock` is given: `track_stock = 1` + one stock move kind `count` to that number.
- Buyer side: `ShopLinks.public` items carry `qa` (first 3) and the chat's shop answer (`_shop_qa`) also searches
  item Q&A. Routes: `POST /api/pos/businesses/{id}/listing/preview`, `POST .../listing/save`.
- App: after a menu / video / shelf import, ONE card "ఈ N ఐటమ్స్‌కి వివరాలు, Q&A నింపనా?" అవును / కాదు / ఆపు; yes
  shows the filled rows (one line each) with the same yes / no / stop; nothing is typed.

### 3.2 Camera stock = online stock
- HELD stock: qty of the shop's open desk orders not yet billed (stage placed / accepted, no invoice, not cancelled /
  rejected) is subtracted in `_menu` (`left = stock - held`); `available` uses `left` for tracked items.
- `_items_from` compares the ordered qty with `left` for tracked items: more than left -> 409 `short` with
  `left` (whole units) and words "ఇంకా N మాత్రమే ఉన్నాయి (Only N left)". Real numbers only; no "few left" badge.
- Menu item `left` (int) is sent ONLY for tracked items and only to the shop's own pages; buyers see `available` and,
  when tracked and 1..5 left, `left` (true count, needed so they do not order more than exists).
- Shelf / video count -> stock: `listing_fill.stock_preview(business_id, user, counted: [{product_id|name, qty}])`
  matches names to items and returns "now N, camera saw M" rows; `stock_save` = the owner's yes writes one `count`
  move per row (difference) and sets `track_stock = 1`. Camera Work's shelf read result carries `stock_rows` so the
  owner gets ONE yes card. Camera eyes' sealed counts stay on the phones (not wired here).
- Marketplace search (`/api/products/search`): OUT_OF_STOCK rows go last (not hidden; a buyer may still want to ask).

### 3.3 Delivery promise + tracking  -- `services/delivery_promise.py`
- `promise(business_row, kind, now_utc, buyer_pin=None, shop_pin=None, riders_free=0)` -> `{by: ISO, day: today |
  tomorrow | later, text_te, text_en, how: own_rider | pickup | courier | ask_shop}`; always worded as an estimate
  ("సుమారు", "about").
  - prep minutes by template: food 30, grocery / meat / bakery 20, others 45. Travel: straight km x 1.4 at 18 km/h,
    min 10 min. Opening / closing from the shop's `pos_closing_time` / opening time settings, else 09:00-21:00 IST.
  - pickup: now + prep. delivery within 15 km and (riders_free > 0 or the shop delivers itself): now + prep + travel.
  - past closing - 15 min -> next opening + prep (+ travel); "tomorrow" / weekday name.
  - farther than 15 km or no delivery way -> `courier` "2-5 రోజులు, షాప్ చెప్తుంది" with no time; unknown pins -> ask_shop.
- Stored at place time on the desk order (`promise_by`, `promise_how`); `_view` returns `promise` {by, text_te,
  text_en, how}. Accept refreshes it once. Delivery orders with an own-rider job add `track` {url, eta_min, drop_code
  only for the customer}. Shop link page and chat shop card show the promise line before the buyer says yes.
- Route: `GET /api/pos/order-desk/promise?business_id&kind&lat&lng` (any signed-in user; public shop data only).

### 3.4 Photo-proof returns for online orders
- Customer `_view` of a delivered / handed / done order with an invoice returns `return_invoice_id` + `can_return`
  (bill shared to them and no open return). The app opens the existing returns flow pre-filled.
- `PosReturns._ask` reference photo: the order's PACKING photo (`pos_pack_photos` of the desk order that billed this
  invoice) first, else the listing photo. The reader prompt says "the shop's packing photo" vs "listing photo".
  The AI still never declines (doubt -> owner).
- Web shop-link orders: the order page links to the bill page's return form when the bill was shared to the web user.

### 3.5 Due-date reminders from a paper photo  -- `services/due_reminders.py`
- Read: `read_due(image_service, photos)` with a prompt returning ONLY printed facts: kind (insurance, loan_emi,
  credit_card, electricity, water, gas, phone, internet, rent, vehicle_rc, puc, licence, school_fee, property_tax,
  warranty, other), title (company + product), number (we keep LAST 4 only), due_on, renews_on, amount, every
  (monthly / quarterly / half_yearly / yearly / once). Nothing guessed; photos not stored.
- Table `me_due_reminders` (id, user_id, kind, title, last4, due_on, every_months, amount_paise, days_before
  '30,7,1,0', status on / off, last_sent_key, created_at, updated_at). Max 60 a user.
- `preview` -> a row for the yes card; `save` = yes; `stop` / `remove`; `list` (next due first).
- Periodic job `due_reminders` (hourly): at >= 09:00 IST, a reminder whose due is in one of its day marks gets ONE
  push "{title}: {date} న కట్టాలి / renew (₹amount)" with route `/me/due`; when the due day passes and `every_months`
  > 0, `due_on` rolls forward. Kinds insurance / vehicle / licence default 30,7,1; bills default 3,1,0.
- No advice, no buying: the push says the date; insurance renewal adds "కంపెనీ సైట్‌లో / agent దగ్గర".
- Routes `/api/me/due` GET, `/read` POST (photo), `""` POST (save), `/{id}/stop`, DELETE `/{id}`.

### 3.6 One cart from many shops  -- `services/buyer_cart.py`
- Table `buyer_cart_items` (user_id, business_id, product_id, qty_milli, note, added_at; PK user+business+product),
  max 15 shops / 60 lines. `view(user, pin)` groups by shop with live menu price / availability / left (3.2) and each
  shop's promise (3.3); unavailable lines are marked, never silently dropped.
- `checkout_preview(user, data)` = one summary: per shop items, total, promise, pay way; refusals (closed shop,
  short stock, ask-price) are listed per shop BEFORE the yes.
- `checkout(user, data)` = the buyer's ONE yes: places one desk order per shop through `PosFrontDesk.place(...,
  source="cart")` with `client_txn_id = f"{basket_txn}:{business_id}"` (idempotent re-try), saves
  `buyer_baskets` (id, user_id, client_txn_id unique, order_ids JSON, total_paise, pay_way direct | escrow, escrow_id,
  created_at). A shop that refuses at that moment is reported; the others stand (they are independent orders, nothing
  is paid yet). Cart lines of placed shops are removed.
- Pay way `direct` (default, always available): each shop's own UPI / cash, exactly like today (one order card per
  shop with its Pay). Pay way `escrow`: only when 3.7 is enabled; one payment for the whole basket.
- 'cart' added to `SOURCES`; desk staff see it like a shop_qr order ("ASKODOX cart").
- Routes `/api/me/cart` GET, POST `/items` (set qty, 0 = remove), DELETE, POST `/checkout/preview`, POST `/checkout`,
  GET `/baskets/{id}`.

### 3.7 Escrow through a payment partner  -- `services/escrow.py`
- ASKODOX never holds the money: a licensed partner (Razorpay Route "on hold" transfers, or a similar marketplace
  escrow) collects, holds per shop and releases. Until the owner signs up with a partner, only the SANDBOX works.
- Gates: flag `payments.escrow` (Command Center, default OFF) AND env `ASKODOX_ESCROW_PROVIDER` = `sandbox` |
  `razorpay_route`. `razorpay_route` in live mode also needs `ASKODOX_ESCROW_LIVE_APPROVED=yes` + `RAZORPAY_KEY_ID /
  _KEY_SECRET` + each shop's linked account id (`escrow_account` in the shop settings; a shop without it cannot take
  escrow -> that shop stays direct, said before the yes). Sandbox: no money moves; every screen says "TEST".
- Table `escrow_holds` (id, basket_id, order_id, business_id, buyer_user, amount_paise, status CREATED | HELD |
  RELEASED | REFUNDED | PART_REFUNDED | CANCELLED, provider, provider_order, provider_transfer, release_after,
  refunded_paise, created_at, updated_at) + `escrow_events` (audit).
- Flow: checkout with pay_way escrow -> `start(basket)` creates one provider order with one split per shop -> app gets
  `pay` (sandbox: a TEST pay sheet with yes / no; razorpay: checkout options) -> buyer's yes pays -> `confirm`
  (sandbox: signed test token; razorpay: signature verify + webhook) -> every split HELD.
- Release: order delivered / handed / done AND the shop's return window over (return rules days, default 2) with no
  open return -> periodic job `escrow_release` releases the split (provider release; sandbox marks). Accepted +
  received return -> refund of the returned lines' amount from that split (PART_REFUNDED). Order rejected / cancelled
  before handing over -> full refund of that split. The buyer never pays twice: one basket = one provider order.
- Seller sees "₹X హోల్డ్‌లో, డెలివరీ తర్వాత వస్తుంది"; buyer sees "డబ్బు <partner> దగ్గర ఉంది, ASKODOX దగ్గర కాదు".
- Routes `/api/me/escrow/{basket_id}` GET, `/pay` POST (sandbox yes/no), `/confirm` POST (razorpay), webhook
  `POST /api/escrow/webhook/razorpay` (signature checked). Admin `/admin/cc/escrow` list (payments:view).

### 3.8 The rest of the comparison's ⚡ rows (wave 2, after 3.1-3.7 merge)
Price-drop watch in chat, gift / other address on the cart (name + phone of the receiver), account health score for
sellers, before / after work proof for jobs, bulk price slabs check (pos_price_tiers exists), seller daily report
line. Each is small and gets its own PR; the ones needing a partner / licence (courier booking, BBPS, ONDC,
insurance quotes, loans, credit score, tickets) stay out and are listed for the owner with what account is needed.

## 4. Every business, yes / no / stop
- 3.1-3.7 are keyed by the shop's template / catalogue, never by one category; promise prep times cover every
  template; due reminders cover every paper kind; cart works across any shops on ASKODOX.
- Every write is behind one yes (listing save, stock save, cart checkout, escrow pay, due save); stop = nothing saved.

## 5. Cost per use
- Listing: one image read per item with a photo (only on the seller's yes to "fill"); Q&A free. Due read: one image
  read per photo. Promise, cart, escrow, stock: no AI.

## 6. Tests
- Backend unit tests per service + `test_marketplace_demo.py`: seller makes a shop, imports items from a (mocked)
  photo read, fills listing, sets stock from a count; buyer finds items, adds two shops to one cart, preview, checkout
  with escrow sandbox, pays (test), shop accepts, delivers with drop code, buyer returns one line with a photo, owner
  receives, escrow refunds that part and releases the rest after the window.
- Flutter: logic tests for cart grouping / promise text, widget keys registered in `approved_features.json`.

## 7. Not in this design
Real partner sign-up, live keys, KYC of sellers with the partner, GST TCS filings, courier / BBPS / ONDC / insurance /
loan / ticket partners: the owner's accounts and approvals (listed in the report).

## 8. v2: review findings fixed (review_a.md, review_b.md, 2026-12-11) -- this section WINS over 3.x where they differ
- Cart orders are BUYER orders: `place(user, code="ASKODOX-ORDER:<biz>", payload, source="cart")` (like shop links),
  so auto-accept + bill-on-accept run. `checkout` takes kind / address / lat / lng / phone / name once for all shops.
- Preview returns `totals_hash`; checkout with a different hash -> 409 `changed` + the new preview (re-asked, never
  silently charged). Basket txn <= 40 chars; per-shop txn `"{txn}:{biz[-12:]}"`.
- HELD stock = open desk orders (stage not in done / rejected / cancelled / served-and-billed...) with `invoice_id`
  NULL, lines not `unavailable`; a `placed` / `awaiting_pay` order holds only for 30 / 15 minutes. `_auto_decide`
  uses `left` excluding the order itself (no double accept of the last unit). kg items keep milli units.
- Short stock: 409 `short` carries `left_milli`; the app turns it into "N మాత్రమే ఉంది, N తీసుకోనా? అవును / కాదు /
  ఆపు" (కాదు = keep the cart as it is, ఆపు = leave). Buyers see `left` only when 1..5 units remain.
- Camera count -> stock: target = seen - billed-not-handed qty of that item; written with `stock_move(kind="count")`
  under the `stock` permission (track_stock turned on first); re-preview when stock moved since the preview. The shelf
  prompt gains `count` (a lower bound of what is visible); `import_menu` keeps no qty, so the app sends counts.
- Listing: template = `PosCatalogue._template_key(business)`, else `product_base`; merge NEVER drops existing extra keys
  (brand, pack, mrp, about); the read is batched 4 photos a call; Q&A is BUILT AT READ TIME from current facts (no
  `pos_item_qa` table), shop owner's own `shop_qa` answers come first; a missing fact = no question. Shop link page and
  `_shop_qa` (item named) show the item's Q&A.
- Promise: hours from `shop_order_rules` (`open_from`, `close_after`), else the ShopFollows profile `hours` text, else
  09:00-21:00; `max_km` / `no_delivery` from the same rules; prep by POS template keys; services that need a booking
  (tailor, repair, salon, clinic, tuition) = `ask_shop`; courier / far = "షాప్ చెప్తుంది" with NO invented days;
  speed = `trip_live.FALLBACK_KMPH`; riders free = staff whose `status_of` colour is free.
- Tracking: `pos_dlv_jobs.desk_order_id` (new column) set when the shop sends a rider from the order; the customer
  view adds `track` {url, drop_code, eta_min}.
- Returns: `pos_desk_orders.delivered_at` set at delivered / handed / done; `PosReturns.decide` uses it (else the bill
  time) for bills made from a desk order. Reference photo = the packing photo (`pos_pack_checks.order_id` ->
  `pos_pack_photos.check_id`, kept 30 days) else the listing photo; the reader is told which one it is.
- Escrow (owner question recorded, flag stays OFF until his yes and his partner account):
  - Checkout with escrow places the shop orders in a new stage `awaiting_pay`: not on the desk, no push, no auto-accept,
    holds stock 15 min, expires to `cancelled`. On HELD every order moves to `placed` (push + auto-decide run) with
    `pay_choice = escrow`. A shop that refuses after HELD -> that split is refunded at once.
  - Invoice: escrow orders show no shop UPI `pay` rows and are skipped by the dues follow-up; at accept the bill total
    is compared with the split: held > total -> the difference is refunded; total > held -> the rest is shown as a
    normal shop balance.
  - Release needs delivery PROOF: the drop code / trip drop proof, OR the buyer's "అందింది" yes, OR 7 days after the
    shop marked it delivered with no buyer problem; THEN the shop's return window (rules days, default 2) from
    `delivered_at`. Buyer "సమస్య ఉంది" = DISPUTED: release stops, staff decide (payments:manage).
  - Sandbox provider = testers only (`who_tests` / staff) and every buyer + desk card shows TEST; it never marks an
    invoice paid. Razorpay Route provider uses the stored `razorpay` keys (`IntegrationRegistry`), live only with
    `ASKODOX_PAYMENTS_LIVE_APPROVED`, events through the existing `/api/payments/webhook/razorpay` (routed by notes
    `escrow_basket`). Route calls: `POST /v1/orders` with `transfers[{account, amount, currency, on_hold: 1}]`
    (transfers are made at capture); release `PATCH /v1/transfers/{id}` `{on_hold: 0}`; one-shop / part refund =
    `POST /v1/transfers/{id}/reversals {amount}` then `POST /v1/payments/{id}/refund {amount}`; whole-basket refund =
    refund with `reverse_all: 1`. A shop's linked account id is a column `escrow_account` on `pos_businesses`, set only
    by staff after Razorpay shows it activated. Every provider call has idempotency key `hold:action`; status changes
    are `UPDATE ... WHERE status = old`.
  - Flag `payments.escrow` is added to FEATURE_FLAGS + `FLAG_DEFAULTS = False`.
  - OWNER QUESTIONS (asked once at the end): (1) with Route the money sits in Razorpay's hold under ASKODOX's merchant
    account, which changes the 2026-10-27 "ASKODOX never collects order money" rule -- go live only on his yes;
    (2) who pays the gateway fee (~2% + Route fee). GST TCS / TDS 194-O are for his CA before going live.
- Due reminders: stored on the server ONLY on the yes card that lists what is kept (title, kind, due day, amount, last 4);
  full numbers never asked or kept; added to the account export / delete; push has "కట్టాను" (rolls forward) / "ఆపు".
- `/api/me/*` routes use the signed-in app user; a shop never sees other shops of a basket; registry entries for the
  routes, keys and the flag. Live Razorpay checkout in the app = the hosted web checkout page (no new plugin, stays a
  Shorebird patch); no new icons.
- Not covered (said in the report): web shop-link buyers in the cart / escrow, pharmacy prescription step, cart
  options (size / colour) beyond the item's own row.
