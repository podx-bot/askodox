# QR print: send a file, pay the owner's UPI, the shop prints (owner 2026-12-13)

Owner screenshot: Svindo APM (a QR stand at a xerox counter → customer sends a file + pays → the shop computer prints →
money in the shop's account). Owner: "అవును, డిజైన్ రాయండి". Brief: `concepts_brief.md`.

Goal in one line: a customer with no app scans the shop's QR, picks a PDF / photo, sees the total, pays the OWNER's
UPI, and the job reaches the shop's computer (or phone) ready to print with one tap — or by itself when the owner
allows it. No AI, no AI Credits, nothing held by ASKODOX.

## 1. Who gets it (data, never per-category code)
- `business_kit.OPTIONAL_TOOLS["print"] = {"kinds": ["stationery"], "subs": ["printing_xerox",
  "mee_seva_online_services", "library_reading_room", "photography", "photo_videography"], "flows": []}`.
  Any other shop: a staff row's `tools` (existing mechanism). The app reads it via `askodoxKitTools`.
- The tool shows the setup page `/pos/:id/print` (owner / manager) and the print card on Live orders. The customer side
  appears ONLY when the shop has at least one print rate (section 2) AND the owner's default UPI is set.

## 2. Rates = the shop's own items (one engine: bills, GST, tiers, reports, day close all work unchanged)
- A print rate is a normal POS product whose `attributes` carry `{"print": {"colour": "bw"|"colour", "sides": 1|2,
  "size": "A4"|"A3"|"Legal"|"4x6"|"5x7"}}`, unit pcs, price = per PRINTED PAGE (both-sides rate is still per page,
  e.g. B&W one side ₹2, B&W both sides ₹1.50). Bulk prices = the existing `pos_price_tiers` on that item.
- Names are made from the spec in the shop's language ("B&W ప్రింట్ A4 · ఒక వైపు"); the counter bill uses the same
  items for walk-in xerox (nothing new there).
- Print-rate items are left out of every CUSTOMER menu (`PosFrontDesk._menu` for buyers, shop link menu, search
  `find_items`) -- a buyer never "orders a B&W page" without a file. The counter / staff lists keep them.
- Setting rates (yes / no / stop): the owner SAYS or types "B&W 2, colour 10, రెండు వైపులా 1.50, A3 4" →
  `pos_print.parse_rates(text)` (code, te / hi / en number + word table: bw / black / బ్లాక్ / కలర్ / colour / రెండు
  వైపులా / both / double / A3 / legal / 4x6 / 5x7 / photo) → preview rows → yes = create / update the items, no = boxes
  to type, stop = nothing. Unparsed words are shown back ("ఇది అర్థం కాలేదు: ..."), never guessed.
- Suggestion chips (tap = fill): the median of the same spec in 2+ other ASKODOX print shops (same as the menu's
  `_suggest_rates`); none when fewer than 2 shops. Never a built-in price.
- A combination without a rate is simply not offered to customers (no colour rate = no colour choice).

## 3. Files
- Allowed: PDF (pages counted by pypdf), JPG / PNG / WebP photos (1 page each, Pillow, decompression-bomb limit on),
  and "other" (Word / Excel / PowerPoint / anything else): pages are TOLD by the customer and the whole order becomes
  "price at the counter" (section 5). HEIC / zip / exe / html: refused with a plain line ("ఫోటోని JPG గా / ఫైల్‌ని PDF
  గా పంపండి").
- Limits: 25 MB a file, 10 files and 50 MB an order, 300 pages counted a PDF, 500 printed pages an order (copies
  included). Password / broken PDF → "పాస్‌వర్డ్ తీసి / మళ్ళీ సేవ్ చేసి పంపండి".
- Per file the customer picks: pages ("అన్నీ" or "1-5, 8"), copies 1-50. Per order: B&W / colour, one / both sides,
  size (only sizes that have a rate; photos default to the photo size when the shop has one, else A4).
- Storage: `print_files/<business_id>/<file_id>.bin` on the volume next to the DB (like `answer_files/`), AES-256-GCM,
  key = HKDF("print-files") of `ASKODOX_FIELD_KEY` else `ASKODOX_SECRETS_KEY`, random nonce a file. NO key = the tool
  is off (503 `print_not_ready`), never plain files. Files never go in the DB, so the nightly DB backup never holds them.
- Table `pos_print_files` (id, business_id, order_id NULL until placed, draft_token, owner_ref (customer user / web
  ref), name (kept only while the file lives), kind pdf|image|other, bytes, pages, page_range, copies, path,
  uploaded_at, deleted_at). Table `pos_print_jobs` (order_id PK, business_id, colour, sides, size, printed_pages,
  pay_mode first|counter, paid_notice_at, print_ok_at, print_ok_by, sent_at, sent_how auto|tap|phone, printed_at).
- Deleting (periodic job `print_purge`, every 10 min, also lazily on read): a draft not placed in 1 h; every file of
  an order 2 h after it is handed / done, at once when rejected / cancelled, and 24 h after upload at the latest
  (an order still open then shows "ఫైల్ తీసేశాం — మళ్ళీ పంపండి" to both sides). The row keeps pages / copies;
  `name` becomes "ఫైల్ 1". Deleting a shop or an account deletes its files.

## 4. The print order IS a front desk order (no second order system)
- `PosFrontDesk.place(...)` gets an optional `print` block: `{files: [{token, range, copies}], colour, sides, size,
  pay: "first"|"counter"}`. `pos_print.lines_for(...)` turns it into the desk lines (one line per rate item, qty =
  printed pages), attaches the draft files to the order and writes `pos_print_jobs`. Kind = takeaway. Source stays
  what it is (`shop_qr` in the app, `shop_link` on the web). Extra add-ons (binding, lamination) = the shop's normal
  items in the same order.
- Print orders always get today's TOKEN (`token_today`, same as the desk phone): "Token 12." in notes, shown big to the
  customer and on the shop card. People collect by token.
- `_cash_ask` is skipped for print orders (nothing is printed before money or a staff tap, so an unknown buyer is no
  risk); the owner's auto accept rule applies as for any order. Off auto accept = the usual accept tap.
- Customer step words (`STAGE_TEXT` keyed by kind print): accepted = "షాప్ తీసుకుంది · డబ్బు కట్టండి" (pay first)
  / "షాప్ తీసుకుంది · కౌంటర్‌లో కట్టండి"; preparing = "ప్రింట్ అవుతోంది"; ready = "ప్రింట్ రెడీ · టోకెన్ 12 ·
  కౌంటర్‌లో తీసుకోండి"; handed / done as today.

## 5. Paying (the owner's own UPI; ASKODOX never holds money)
- PAY FIRST (default for PDF / photo orders): on accept the order is billed unpaid (`_bill_on_accept`, already does
  takeaway) AND a collect request is made for it as the owner (`pos_collect_refs.ask(kind="desk")` called by the
  system, `create_request(any_member=True)`), so the +1 paise rule keeps two same-amount orders apart. The customer's
  pay button / link uses THAT request's amount (₹96.01 when bumped), never the plain bill amount.
- The shop phone's payment notice matches it (`_match_request`) → new hook (next to `_service_money_seen`): a `desk:`
  key whose order has a print job sets `paid_notice_at` and makes the job "ready to print" (section 6). Money stays
  `matched` until the owner confirms, exactly as today. On the owner's confirm, `settle` (kind desk) ALSO records the
  UPI payment on the order's bill (method upi, the confirmed request id as reference, once) so the order can reach
  `done`; today it only sets `pay_choice` -- this extra step is for print orders only in phase 1.
- No payment voice on the shop phone (iPhone, setup not done): the shop sees "కస్టమర్ కట్టారని చెబుతున్నారు?" only
  when the customer taps "కట్టాను"; staff check their own UPI app and tap "డబ్బు వచ్చింది" = print ok.
- PAY AT THE COUNTER: the customer picks "కౌంటర్‌లో కడతాను" (cash or UPI there), or the order has an "other" file.
  No collect request; the job waits for a staff tap "ప్రింట్ చేయి" (the person is usually standing there).
- Never refunds through ASKODOX: a job the shop cannot print after money = reject with reason + "డబ్బు షాప్ తిరిగి
  ఇస్తుంది" line (the shop's own UPI / cash), same as rejected orders today.

## 6. Ready to print → printing
A job is READY TO PRINT when: pay first + (`paid_notice_at` OR owner confirmed OR staff tapped "డబ్బు వచ్చింది"), or
pay at counter + staff tapped "ప్రింట్ చేయి". Then ONE push to the desk "kitchen" event people (the shop's routing,
default owner + floor) "🖨 టోకెన్ 12 · 24 పేజీలు B&W · ప్రింట్ చేయండి", and the shop pages / PC page show it on top.

Print file: `GET .../desk/orders/{oid}/print.pdf` builds ONE PDF on the fly (never stored): each PDF file's chosen
pages × copies (collated), each photo fitted on its paper size with a 5 mm margin; "other" files are not in it (they
are downloaded as they are and printed from Word). A cover line is NOT added (paper is the customer's).

### 6a. The shop computer: "ASKODOX ప్రింట్ డెస్క్" (no install)
- Address to type on the PC: `askodox.com/print` (website Caddy proxies `/print*` to the backend `/print-desk*`).
  Backend page `GET /print-desk` + `/print-desk/static/desk.js` (CSP: script-src 'self', no outside script).
- Pairing (yes in the app): the page asks `POST /api/print-desk/start` → a 6-digit code (10 min) + an HttpOnly,
  Secure, SameSite=Strict cookie with the device secret (only its hash is stored). The owner / manager types the code in
  the app setup page step 3 → `POST /api/pos/businesses/{id}/print/devices {code}` → yes → bound. Table
  `pos_print_devices` (id, business_id, secret_hash, name, paired_by, paired_at, last_seen, auto_print, revoked);
  max 3 a shop; the owner removes one in the app. A device acts with the permissions of the person who paired it,
  checked on every call (that person removed from the shop = the device stops).
- The page: today's print orders (count only -- money stays in the owner's app), "ప్రింట్ చేయండి" list on top
  (token, pages, B&W / colour, sides, copies said in big words), waiting-for-money list below. It waits on
  `GET /api/print-desk/jobs?wait=25` (the live-refresh long wait, `shop_changes`), so a paid job shows in seconds.
- Print button: the PDF is fetched as a blob into a hidden iframe and `print()` is called → Chrome / Edge print
  dialog with the shop's default printer; then the page calls `POST /api/print-desk/jobs/{oid}/sent` (stage →
  preparing, `sent_how` tap). Buttons after: "ప్రింట్ అయింది" (→ ready, customer told) and "క్యాష్ తీసుకున్నాం"
  (records cash on the bill as the pairing person, same as the app's money-in button).
- AUTO PRINT (owner's answer decides whether it exists, section 12): a device switch "ఆటో ప్రింట్". When on, a job that
  is ready to print AND B&W AND one side AND A4 AND only PDF / photos AND total ≤ the shop's cap (default ₹100) is
  printed by the page itself the moment it arrives; ready follows 2 minutes later unless someone taps "ఆగు". The page
  tells the shop, once, how to make Chrome print without the dialog: a desktop shortcut with `--kiosk-printing` and the
  B&W copier as the default printer (shown with pictures; ASKODOX installs nothing). Colour, both-sides, other sizes
  and Word files are never auto-printed (the browser cannot choose the printer / colour / duplex): they wait for the tap.

### 6b. The shop phone (no computer)
- Live orders print card: files, pages, options, token, money state, buttons "ప్రింట్ చేయి" / "డబ్బు వచ్చింది" /
  "ప్రింట్ అయింది". Print opens the prepared PDF through a signed 5-minute link (`/api/pos/print/f/{signed}`, HMAC,
  one order, read-only) with `url_launcher` → the phone's PDF viewer → its own Print → a Wi-Fi printer (Mopria / the
  printer's plugin). The card says this in one line the first time.
- Direct printing from the app (Android PrintManager) needs native code = a new .aab: NOT in phase 1 (section 11).

## 7. Customer surfaces
- WEB (main path, no app): `GET /s/{slug}/print` = plain HTML form (no script, like the shop link order form):
  files (`<input type=file multiple accept=".pdf,image/*,...">`), B&W / colour, sides, size, copies, a "pages" box per
  file is not possible in plain HTML before upload → step 2 page after upload: `POST /s/{slug}/print` uploads + counts,
  then shows a REVIEW page (each file: name, pages counted, pages box "అన్నీ", copies box; options; total by the
  server; name + 10-digit phone; pay first / at counter) → `POST /s/{slug}/print/{draft}/send` places the order →
  redirect to the existing order page `/s/{slug}/o/{token}` (meta refresh 20 s), which now also shows the token big, the
  files summary, and the UPI pay button (`upi://pay` with the request amount + note "ASKODOX <token>") + "కట్టాను".
  Honeypot + `MAX_LINK_ORDERS_PER_DAY` + 3 running per phone as today; own cap 300 print orders a shop a day.
- `/s/{slug}` shows a big "📄 ప్రింట్ కోసం ఫైల్ పంపండి" button for print shops.
- QR stand: the existing QR poster gets a print variant ("📄 ప్రింట్ కోసం స్కాన్ చేయండి · Scan to print", QR =
  `https://askodox.com/s/<slug>/print`), from setup step 2. A shop without a shop link gets one made with the owner's
  yes (existing `ShopLinks.save`, slug suggested).
- APP (3-step page `/order-desk/print?code=` or from the shop card): 1 files (file picker + the paper scanner
  `media_picker` source `scan` for a paper to copy) → 2 how (chips, copies, pages per file, total from
  `POST /api/pos/order-desk/{biz}/print/quote`) → 3 send → the order track page (token, pay button, steps).
  Upload `POST /api/pos/order-desk/{biz}/print/files` (one file a call, returns token + pages).
- Totals always come from the server quote (same tier rule as `PosStore._issue`), never computed in Dart or HTML.

## 8. Shop surfaces
- Setup `/pos/:id/print` (owner / manager; 3 steps): 1 rates (say / type, chips, preview yes / no / stop) → 2 QR
  stand (needs UPI: link to add it; needs shop link: one yes) → 3 computer (code box, paired devices, auto print
  switch + cap) and the phone line. Top line for the owner: "ఈరోజు ప్రింట్ ఆర్డర్లు 23 · ₹1,290" (reports perm).
- One page name everywhere (`shop_page_names`, `pos_hub`, `chat_actions`): "ఫైల్ ప్రింట్ / File printing", key
  `print`; Money pages seller key `s.print`; `/my-shop/print`; chat action `shop_print` (the AI picks it from the
  catalogue when the owner talks about print orders; no word rule).
- Live orders card (section 6b); the same card on the order steps page.

## 9. Privacy and notes
- Data note `print_files` in `data_notices.py` (short + why / kept / shared, te / en) + RETENTION row (hours) +
  `AskodoxDataNote` under the file picker and on the web form: "షాప్ ప్రింట్ కోసమే. ప్రింట్ అయిన 2 గంటల్లో, లేదా
  24 గంటల్లో తీసేస్తాం. ఎవరికీ ఇవ్వం, AI చదవదు."
- Only shop members with `sell` and paired devices read files; every download writes a desk event ("ఫైల్ తెరిచారు ·
  <who>"). Files are never sent to any AI, never shown in chat, never in reports.
- The customer's phone on the web form is their own word (not OTP), as the shop link already says.

## 10. Every case
| Case | What happens |
|---|---|
| Customer at the counter, PDF, pays UPI, PC auto print on | scan → upload → review → send → pay → notice matches → PC prints → ready in 2 min → collects → owner confirms later |
| Same, no auto print | PC / phone shows it on top with one "ప్రింట్ చేయి" tap |
| Customer sends from home ("running late") | same; token waits; ready before they come |
| Pays cash at the counter | pay at counter → staff tap print → "క్యాష్ తీసుకున్నాం" |
| Word / Excel file | pages told by the customer, pay at counter, shop downloads and prints from Word |
| Colour or both sides | never auto; tap; the page says "కలర్ / రెండు వైపులా ప్రింటర్‌లో ఎంచుకోండి" |
| Same amount from two customers | +1 paise rule keeps them apart (₹96 and ₹96.01) |
| Notice never comes (no payment voice) | customer taps "కట్టాను" → staff check own UPI app → "డబ్బు వచ్చింది" |
| Fake payment notice | the phone's fake-SMS checks first; at worst a small auto job (≤ cap) prints; money stays unconfirmed |
| Customer never comes | files deleted at 24 h; bill stays unpaid like any order; shop may cancel |
| Shop cannot print (printer down) | reject with reason; money back by the shop itself |
| Password PDF / broken file | refused on upload with the fix line |
| Shop has no UPI / no rates | customer side not shown; setup asks for them |
| Shop closed / paused | form says closed (existing shop status) |
| Customer with the app | same flow inside the app, pushes instead of page refresh |
| Huge job (500+ pages) | refused: "పెద్ద జాబ్ — షాప్‌కి వెళ్ళి ఇవ్వండి" |
| Disk nearly full | new uploads refused (503 "కాసేపాగి"), alert in the Command Center |
| Staff member removed | their paired PC stops at the next call |
| Photo studio, 4x6 photos | size 4x6 offered only when the studio set a 4x6 rate; photos fitted on 4x6 |

## 11. Not in phase 1 (said in the hand-over)
- Printing straight from the ASKODOX phone app (Android PrintManager) → needs a new .aab.
- A Windows helper that prints colour / duplex / copies to a chosen printer by itself (true "Svindo" auto print for
  every job) → native install, later.
- Word / Excel turned into PDF on the server (needs LibreOffice in the image; heavy).
- WhatsApp file intake (ASKODOX does not use WhatsApp for this).

## 12. The one owner question (yes / no)
"కస్టమర్ UPI లో డబ్బు కట్టినట్టు షాప్ ఫోన్‌కి మెసేజ్ రాగానే, ₹100 లోపు B&W ప్రింట్ దానంతట అదే మొదలవ్వాలా?
అవును / కాదు (కాదు = షాప్‌లో ఒక్క టచ్ తర్వాతే ప్రింట్)". Until he answers, build the tap path; auto print is the
one switch in section 6a.
ANSWERED 2026-12-14 (see `print_box_plan.md`, owner decisions): auto print ONLY on a payment confirmed by the payment
company (the shop's own Razorpay webhook + re-check). A payment-voice match = ready for one tap, never auto.

## 13. Pieces (each a PR, merged on green)
1. Server engine `pos_print.py` + routes `routes/pos_print.py`: kit tool, rates (parse / suggest / save), files
   (upload, count, encrypt, purge job), quote, `place` print block, prepared PDF, collect request at bill, matched hook,
   settle step, devices + print-desk APIs, data note + retention. Tests.
2. Web: `/s/{slug}/print` form + review + order page additions + `/print-desk` page + website Caddy `/print*`.
3. App (Dart only → Shorebird patch on 2012 / 2011 / 1990, using only icons the releases already draw):
   customer 3-step print page, Live orders print card, setup page, page names, chat action, poster variant.
   Registry entry `qr_print_files`.

## 14. Checks
- pytest: rates parse (te / hi / en, unparsed shown), suggestion only with 2+ shops, menu hides rate items, upload
  limits + refusals (password, broken, HEIC, 26 MB, 11 files), page count, quote with tiers == bill total, place with
  print block (token, lines, `_cash_ask` skipped), collect request at accept (+1 paise on a same-amount twin),
  matched → ready to print, confirm → payment on the bill once, prepared PDF (range × copies, photo fit), purge times,
  no key = 503, device pairing / revoke / removed member stops, signed link expiry, `/s/{slug}/print` without script.
- flutter: print page steps (quote shown, send), Live orders card buttons, setup page steps, no old-page hook.
- By hand on a PC: Chrome + Edge print dialog from the hidden iframe; kiosk-printing shortcut prints B&W A4 silently.

## 15. v2 -- BINDING after 3 fresh reviews (`consolidated_review_report.md`; where this differs from 1-14, this wins)

### 15.1 Who
`OPTIONAL_TOOLS["print"] = {"kinds": ["stationery"], "subs": ["mee_seva_online_services", "library_reading_room",
"photography", "photo_videography", "advocate_notary_document_writer", "computer", "computer_institute"], "flows": []}`
(`printing_xerox` is kind stationery already). Flex / wedding-card presses stay off (priced by size, not by page);
a staff row's `tools` can add any shop. Server flag `print.enabled` (platform setting, default OFF): every customer
surface and the print API answer 404 while it is off. The owner turns it on after piece 3 is on phones.

### 15.2 Rates
- Table `pos_print_rates (business_id, product_id, colour bw|colour, sides 1|2, size A4|A3|Legal|4x6|5x7,
  UNIQUE(business_id, colour, sides, size))`. The spec is never kept in `attributes` (`set_attributes` overwrites it).
  Saving a rate for an existing spec updates that product's price; a new spec creates a product (channel `pos`,
  `track_stock` 0, unit pcs, name from the spec in the shop's language).
- `parse_rates(text)`: a missing colour = B&W, missing sides = 1, missing size = A4; "రెండు వైపులా / both / double /
  dono taraf" is matched before the numbers; one number per spec; unparsed words shown back. Yes / no / stop.
- A GST-registered shop is asked its GST % once in setup step 1 (no guess); the rate is the price before GST unless the
  owner says "GST తో".
- Suggestions: the median price of the same spec in 2+ other shops (by spec, never by name).
- Buyer lists hide rate products through `_menu(..., print_items=False)`, used by every buyer caller: the order desk
  menu, the shop link menu (`routes/shop_links.py`), `find_items`, `_shops_selling` and the reel machine item lists.
  Counter / staff lists keep them.

### 15.3 One total
`pos_print.quote(...)` = a dry run of `PosStore._issue` with the order's lines inside a transaction that is rolled
back (tiers, GST, round-off exactly as a bill). The order stores `total_paise` + the line prices in `items_json`.
The app, web pages, request and bill all show that number. Test: quote == the bill made later.
`pos_print.lines_for` builds lines itself: one line per rate product, qty = printed pages (1..500), no menu check,
no stock, no hold.

### 15.4 Stages (print orders = takeaway desk orders with a `pos_print_jobs` row)
| Stage | Moved by | Customer words (`_stage_words(row, stage)`) |
|---|---|---|
| placed | the send | "పంపాం · షాప్ చూస్తోంది" |
| accepted | the owner's auto accept rule (`_auto_decide` passes known=True for print orders) or a staff tap | pay first: "డబ్బు కట్టండి"; at counter: "షాప్‌లో ప్రింట్ చేస్తారు" |
| preparing | ONLY `claim` (PC / app) | "ప్రింట్ అవుతోంది" |
| ready | ONLY "ప్రింట్ అయింది" (PC / app), or the server 2 min after an AUTO print claim unless "ఆగు" was tapped | "ప్రింట్ రెడీ · టోకెన్ 12 · కౌంటర్‌లో తీసుకోండి" |
| packed | skipped | - |
| handed | staff "ఇచ్చేశాం", the customer's "I got it", or money taken at the counter while ready (existing `_money_in`) | "ధన్యవాదాలు" |
| done | handed + bill paid (existing) | as today |
- `_auto_steps` skips every order that has a print job. `confirm()` makes no KOT and no kitchen push for them.
  `_stage_words` is used by `_view`, `_tell_customer`, `confirm` and `shop_link_pages` (one place for the words).
- Cancel: the customer until `claim` (`can_cancel` true for print orders until `sent_at`); the shop rejects any time
  before handed. `MAX_OPEN_PER_CUSTOMER` counts a print order only until handed.

### 15.5 Money (no unpaid bill, ever)
- In-shop question first: "షాప్‌లో ఉన్నారా?" yes = pay at the counter after printing (the xerox habit), no = pay now.
  Either can be switched. "Other" files = counter only.
- PAY NOW: when the customer opens Pay, `pos_collect_refs` kind `print` makes the request (the system, as the owner,
  `ref_key print:<order>`): amount = total + paise 01-99 chosen so that no open request of that shop in 24 h has the
  same amount (never a round rupee, so a walk-in's ₹20 at the counter QR never matches). A `print:` request matches
  for 24 h (`MATCH_WINDOW` stays 30 min for others). The pay page shows the exact amount with paise, the payee name,
  the UPI ID to copy, and the `upi://pay` link with that amount + "ASKODOX <token>".
- Matched (`_match_request`) → hook: `paid_notice_at` set → ready to print. Money stays `matched` until the owner
  confirms. On confirm, `settle` kind `print` calls the desk `bill()` with ONE UPI payment of the total (the extra paise
  are noise, never refunded), walk-in, client_txn_id `print-<request id>`. The bill happens once. A reopen of that
  request after a bill shows "బిల్ చేశాం · బిల్‌లో సరిచేయండి" (never silently undone).
- "కట్టాను" (`POST /s/{slug}/o/{token}/paid`, app `POST /api/pos/order-desk/mine/{id}/print/paid`) sets
  `customer_said_paid_at` and pushes the owner (and anyone with `collect`) a yes / no: "టోకెన్ 12 ₹96.37 వచ్చిందా?". The
  owner's yes = confirm (same as above). A staff "ప్రింట్ చేయి" = print ok only (the shop's own risk), never money.
- AT COUNTER: a staff tap "ప్రింట్ చేయి" = ready to print. The bill is made when the money is taken (existing money-in
  button, PC "క్యాష్ / UPI తీసుకున్నాం"), paid in full, walk-in.
- Reject / cancel / 24 h expiry: the request is cancelled. A request already matched stays matched and the owner is
  pushed "టోకెన్ 12 డబ్బు తిరిగి ఇవ్వండి". Cash + UPI both recorded → the owner sees "రెండుసార్లు కట్టారు" (never
  hidden).
- Paid (matched or confirmed) but not printed at 20 h → one owner push; at 24 h the files go and the order is rejected
  with the money-back line.
- `PosFrontDesk` gets a `collect` callback (like `pay_to`); the shop link status page shows the request's `upi_link`,
  never the plain bill amount.

### 15.6 Files
- Allowed: PDF, JPG / PNG / WebP, and "other" = doc, docx, xls, xlsx, ppt, pptx, odt, ods, odp, txt ONLY (anything else
  refused). "Other" files are served only as downloads (`Content-Disposition: attachment`, `nosniff`), never inline.
- One file per upload request. Content-Length is checked before reading; the body is read in a stream with a hard
  25 MB cap. Caddy: `request_body max_size 26MB` on `/s/*/print*` and `/print/*`. Max 10 files and 50 MB a draft.
- Budgets: 1 GB of live files a shop; uploads refused (503 "కాసేపాగి") when the volume has < 3 GB free or all print
  files pass 20 GB (both env-tunable); a Command Center alert row. Rate limit per draft (10 files) and per IP
  (30 uploads a minute; shared college Wi-Fi must work).
- Encryption: file = `AXP1` + chunks of 1 MiB, each `nonce(12) | ciphertext+tag`, AAD
  `"<business_id>:<file_id>:<chunk index>:<last 0|1>"`, written as the upload streams. Key = HKDF-SHA256(the
  field_crypt key bytes, info `askodox print-files v1`), with the same previous-key list as field_crypt
  (`ASKODOX_FIELD_KEY_PREVIOUS`). No key = the tool is off.
- Counting and building run in a worker pool of 2, with `Image.MAX_IMAGE_PIXELS` 50 MP, 300 counted pages, 60 s a job,
  built file ≤ 200 MB. A PDF with an EMPTY password opens; any other password is refused.
- Build: paper sizes in points (A4 595×842, A3 842×1191, Legal 612×1008, 4x6 288×432, 5x7 360×504). Ranges are 1-based:
  "a-b" (a ≤ b) and single numbers, comma separated, kept in typed order; "అన్నీ / all / blank" = every page. PDF pages
  are copied unscaled. Photos: EXIF turned upright, rotated to fit best, 5 mm margin, re-encoded JPEG q85. Both-sided
  copies with an odd page count get one blank page after them (not charged).
- Options are per FILE (colour, sides, size, range, copies; the first file's choice fills the rest).
- Deletion: a draft not sent in 1 h; all files at once on reject / cancel / stop; 2 h after the order is HANDED; 24 h
  after upload at the latest. `account_privacy.erase_account` and `test_reset` delete the files on disk too.

### 15.7 The no-script web flow (`/s/{slug}/print`, te / hi / en by `?lang=` else the browser)
1. `GET /s/{slug}/print`: the shop, the data note, "కెమెరా / Google Lens తో స్కాన్ చేశారా? (PhonePe తో కాదు)", one
   file box + "పంపు". `POST` (multipart, `file`, honeypot `website`) → makes a draft (`token_urlsafe(16)`, bound to the
   shop) → **303** → step 2.
2. `GET /s/{slug}/print/{draft}`: each file (name, pages counted or the pages box for "other"), per file `range_<fid>`,
   `copies_<fid>`, `colour_<fid>`, `sides_<fid>`, `size_<fid>`; "+ ఇంకో ఫైల్" (same draft); `here` yes / no; `name`,
   `phone`; the server total; buttons "మొత్తం చూడు" (re-quote, same page) and "పంపు" (send, with `seen_total`) and
   "ఆపు" (deletes the files at once). Send with a different `seen_total` → the same page with the new total. Send
   uses `client_txn_id = print-<draft>`: a second send opens the same order.
3. → 303 to `/s/{slug}/o/{token}` (existing, meta refresh 20 s): the token big, the files, the step words, the pay box
   (15.5) and "కట్టాను".
Print orders count only in their own cap (300 a shop a day), not in the 150 link orders.

### 15.8 The PC page (all under `/print`, one Caddy block on askodox.com)
- `GET /print` (page), `/print/static/desk.js`; CSP `default-src 'self'; script-src 'self'; frame-src 'self' blob:;
  object-src 'self' blob:`. The PDF goes into an OFF-SCREEN 1 px iframe (Chrome does not draw a PDF in a hidden
  one), then `print()`.
- Cookie `askodox_print` (device secret; only its hash is stored), Path `/print`, HttpOnly, Secure, SameSite=Strict,
  Max-Age 180 days; a device unused for 30 days expires.
- Pairing:
  1. `POST /print/api/start` (5 a minute per IP, 2,000 pending codes at most, the code unique among live codes, 10 min)
     → `{code}` + the cookie.
  2. The app's setup step 3 shows "Chrome · Windows · 40 సెకన్ల క్రితం" for that code before the owner / manager says
     yes (`POST /api/pos/businesses/{id}/print/devices {code}`).
  3. `GET /print/api/me` (poll 3 s) → `{state: waiting|asked|paired, shop}`. "asked" shows the shop name on the PC with
     "ఇది మీ షాపేనా? అవును / కాదు" (`POST /print/api/me/answer`).
  4. Paired = both yes. Each new device pushes the owner. Table `pos_print_devices` (business_id NULL until paired).
  5. Max 3 devices a shop. Each call is checked against the pairing person's role (`sell`; money buttons need what the
     app's money-in needs).
- Device setting: prints "B&W / కలర్ / రెండూ" and "ఆటో ప్రింట్" (only if the owner's answer in section 12 is yes).
- API (JSON; device cookie):
  - `GET /print/api/jobs?wait=25&since=&boot=` (the `shop_changes` long wait) → `{today_count, jobs: [{order_id, token,
    state ready|waiting_money|printing|printed, files: [{fid, name, kind, pages, range, copies, colour, sides, size}],
    total_paise, pay_mode, auto_ok}]}`.
  - `POST /print/api/jobs/{oid}/claim` (atomic `UPDATE ... SET sent_at WHERE sent_at IS NULL`, else 409
    `already_claimed`; ready to print required, else 409 `not_ready`).
  - `GET /print/api/jobs/{oid}/file.pdf` (only after the claim, by the claiming device).
  - `GET /print/api/jobs/{oid}/other/{fid}` (download).
  - `POST .../printed` (→ ready), `POST .../stop` (auto job: keep it from moving to ready), `POST .../money {method
    cash|upi}` (counter money → bill).
- Auto print: a device with auto on prints a job that is ready to print, became ready within the last 10 minutes,
  matches the device's B&W / colour, one side, A4, PDF / photos only, total ≤ the cap. Everything else waits for the
  tap. Every downloaded "other" file is followed by the line "ప్రింట్ అయ్యాక Downloads లో తీసేయండి".

### 15.9 The phone
The app opens the built PDF through a signed link (`/api/pos/print/f/{payload}.{sig}`, HMAC with the session secret,
payload = order id + user + expiry, 5 min; the link writes the desk event as that user). Android saves it in
Downloads: the first-time line says "ప్రింట్ అయ్యాక Downloads లో ఫైల్ తీసేయండి". The file is added to
`_directLaunchers` in `test/core/outbound_clicks_test.dart`.

### 15.10 App
- The app link `/s/<slug>/print` → the in-app print page `/order-desk/print?slug=` (slug → shop via a public
  `GET /api/pos/shop-links/{slug}/print-info`).
- Customer page = 3 steps. 1 files (`file_picker` + the paper scanner). 2 how (per-file chips, copies, range,
  `here` yes / no, total from the quote). 3 send → the order track page (token, pay box, "కట్టాను").
- Upload answers `{token, pages, kind, url}` (`url` because `ApiClient.upload` needs it).
- Keys: `askodoxPrintFile-<i>`, `askodoxPrintQuote`, `askodoxPrintSend`, `askodoxPrintPaid`, `askodoxPrintCard-<oid>`,
  `askodoxPrintClaim-<oid>`, `askodoxPrintPrinted-<oid>`, `askodoxPrintSetupRates`, `askodoxPrintSetupDevice`.
- Early access: `/order-desk/print` goes into `askodoxEarlyAccessOpen` (customers have no interview). The shop setup
  `/pos/:id/print` and Live orders come through the existing unlocks (server `READY` + `askodoxPageTemplate`).
- `askodoxScreenHelp` entries for the new routes. One page name "ప్రింట్ ఆర్డర్లు / Print orders" (`print`) in
  `shop_page_names`, `pos_hub`, `chat_actions`. It must stay apart from "ప్రింటర్ / Printer".
- Chat actions: `shop_print` (owner: print orders / setup) and `print_files` (customer: wants a file printed → the AI
  shows nearby shops that have the tool, each with "ఫైల్ పంపు"). Both are catalogue lines the AI picks; no word rules.
- Setup step 2 checks the payment voice of the shop (`pos_payment_alerts` status): off = "పేమెంట్ వాయిస్ ఆన్ చేస్తే
  డబ్బు రాగానే ప్రింట్‌కి వస్తుంది" with its link.
- The QR poster for print says "కెమెరా / Google Lens తో స్కాన్ చేయండి".
- Dart only: only icons the 2012 / 2011 / 1990 releases already draw (patch rule).

### 15.11 Privacy note (must stay true of the code)
"ఫైల్ షాప్ ప్రింట్ కోసమే. ASKODOX లో: ఇచ్చేసిన 2 గంటల్లో, లేదా 24 గంటల్లో తీసేస్తాం. AI చదవదు, ఎవరికీ ఇవ్వం. షాప్
తన ఫోన్ / కంప్యూటర్‌లో సేవ్ చేసిన కాపీ షాప్ బాధ్యత." `data_notices` ITEMS `print_files` + the Dart copy in
`data_notes.dart` (same PR) + RETENTION row (hours) + the English short line of 90 characters or less. Name and phone stay on the order
row like every desk order; print bills are walk-in (no customer list entry).

### 15.12 Pieces (each merged on green; customers see nothing until the flag is on)
1. Server: `pos_print.py`, `routes/pos_print.py` (incl. `/print/*` and the device API), kit tool, rates table,
   files + purge job `print_purge` (10 min), quote dry run, desk hooks (`_menu` switch, `_auto_steps` skip, no KOT,
   `_stage_words`, known=True, `can_cancel`, open count), collect kind `print` + 24 h match + settle → bill, data note
   (+ Dart copy), erase / test_reset, flag, registry entry `qr_print_server`. Tests (14 + every row of the review
   table that is server side).
2. Web: `/s/{slug}/print` 3 pages, order page pay box + "కట్టాను", `/print` PC page + js, website Caddyfile block +
   `request_body`, registry entry `qr_print_web`.
3. App: customer page, app link mapping, Live orders card, setup page, chat actions, page names, early access,
   screen help, poster, registry entry `qr_print_app`. Then Shorebird patches (2012 / 2011 / 1990), then the owner
   turns `print.enabled` on.
