# Camera work: show it to the camera, ASKODOX does the page's work (owner 2026-12-11)

Owner's words (Telugu, summarised): when products are shown, put them in OUR catalogue; when a video is shown, cut the
important scenes into a clip and ask "shall I make it a video with voice, or just a video?"; when a bill is shown, record
it at once as whatever bill it is (supplier bill, our own bill, customer's bill), returns too. "Most of the work a person
does in our app can be done with the camera -- every such feature and page should get done just by holding it in front
of the camera."

Standing rules that bind this design: ASKODOX fills, the person only says అవును / కాదు / ఆపు (yes / no / stop); every
business type, not one shop (rule `every-business-ready.md`); every feature tells, shows and does; phone's own camera is
the base, CCTV / old phones extra (camera eyes rule); Dart-only = Shorebird patch (no new icon the release lacks).

## 1. What the camera can already do vs what is missing (inventory, from the repo)

| What is shown | Today | Missing |
|---|---|---|
| One packet / product | `POST .../products/photo` -> fills the new-item form | reached only from the item form; no yes-card |
| Shelf / counter (many packs) | `POST .../desk/menu/shelf` -> preview -> `.../desk/menu/import` | reached only from 3-step menu |
| Menu / price board | `POST .../desk/menu/photo` -> preview -> import | same |
| Shop / product video | `POST .../desk/menu/video` -> items + 6 s clip per item | joined highlight video with voice |
| Supplier bill (printed / hand) | `POST .../purchases/photo` -> preview -> `/from-photo` | must already know it is a supplier bill |
| OUR sale bill / hand slip | nothing | read -> sale bill (invoice) |
| OUR bill brought back by a customer + item (return / exchange) | customer-started returns only (`/api/me/returns`) | shop-side return at the counter from the bill photo |
| Cash notes | `cash_count` (photo / video / live) | only an entry point |
| Weighing scale display | camera eyes `.../camera-eyes/ask` | only an entry point |
| Packing photo for an order | `pack-photo` | only an entry point |
| Paper / warranty (buyer side) | `/me/vault/read` | only an entry point |
| Product label check (buyer side) | `/api/me/product-check` | only an entry point |

So the work is: ONE camera page that decides WHAT is shown and hands it to the right engine, two new engines (our sale
bill, counter return), the highlight video, and making every row above reachable from that one page and the chat.

## 2. The one page: "కెమెరాతో పని" (`/pos/:id/camera-work`)

- Live preview from the phone's back camera (`camera` plugin, already shipped), one big button "చూపించు" (capture), a
  small gallery button and a video button (hold to record up to 60 s, or pick a video). Torch toggle for poor light.
- First open (once per phone): the page TELLS what it can do -- one spoken + written line and up to 6 example chips
  ("బిల్లు చూపించండి", "ఐటమ్ చూపించండి", "రిటర్న్ వచ్చిన బిల్లు", "షాప్ వీడియో", "క్యాష్", "త్రాసు"). Tapping a chip only sets a
  hint; nothing is saved.
- After a capture: ONE card. Title = what ASKODOX thinks it is + the key facts ("సప్లయర్ బిల్లు: Ravi Traders, బిల్ 418,
  ₹4,520, 6 ఐటమ్స్ -- కొనుగోలుగా సేవ్ చేయనా?"). Buttons: అవును / కాదు / ఆపు.
  - అవును = the engine's save with what was read (missing pieces are asked one at a time first, see 4).
  - కాదు = "ఇది ఏమిటి?" chips of the other kinds (from `alternatives`), a tap re-runs that kind's reader on the SAME photo
    (no new capture). Wrong guesses never save.
  - ఆపు = drop it, camera ready again.
- After a save the camera is ready for the next thing at once ("తర్వాతది చూపించండి"); a running count of what was done in
  this visit sits at the top ("3 బిల్లులు, 5 ఐటమ్స్").
- Voice: the card's title is spoken (existing `askodoxAnswerSpeakerProvider`); the eye bar mic can answer yes / no / stop
  (the page registers its three buttons as the page's yes / no / stop like other yes / no / stop rows).
- Works for every POS business (any kind); staff use it with their own permissions (each engine already checks
  `purchases` / `sell` / `return` / `products`). A member without the permission sees the card with "మీకు అనుమతి లేదు --
  యజమానికి పంపాలా?" instead of అవును (no save).

## 3. Deciding what is shown: `camera_work.py` `classify`

`POST /api/pos/businesses/{id}/camera-work/read` `{images:[{data,mime}] (1-4), hint?: kind}`.

- With a `hint` from a chip or a "కాదు" pick, the classifier is skipped.
- Else ONE Haiku call (`analyze_with_prompt(fast=True)`), small JSON: `kind` in {product, shelf, menu_board, bill,
  cash, scale, label, paper, other}, `confidence` 0-1, `top_name` (business name printed at the TOP of a bill),
  `top_gstin`, `top_phone`, `to_name` (name after "To / Bill to / M/s"), `bill_no`, `bill_date`, `total`, `marks`
  (words like RETURN / EXCHANGE / PAID / CASH / UPI / CREDIT written on it).
- WHOSE bill is decided in code, never by the model alone: the top seller matches THIS business (GSTIN equal, or
  phone equal, or normalised name equal to the business name / legal name) -> `own_bill`; else -> `supplier_bill`.
  `own_bill` whose number matches an issued invoice of this business -> `issued_bill` (already in ASKODOX: the card says
  so and offers RETURN of items, never a second save). `own_bill` with no match -> `sale_slip` (a hand-written / outside
  bill to record as a sale).
- Then the right reader runs on the same photos (second call): product -> `read_product`; shelf -> `read_shelf`;
  menu_board -> `read_menu`; supplier_bill -> `PosBillPhoto.preview`; sale_slip -> new `read_sale_bill`; issued_bill ->
  the invoice from the database (no AI); cash / scale / label / paper -> no read here, the card opens that feature's own
  page with the photo handed over in memory (same as the catalogue-video handoff); other -> "ఇది అర్థం కాలేదు" + chips.
- `confidence < 0.6` -> the card asks first ("ఇది సప్లయర్ బిల్లా?" yes / no) instead of showing a save.
- Response `{kind, confidence, read: {...engine preview...}, card: {title_te, title_en, facts:[...]}, ask:[...],
  alternatives:[kinds], duplicate?: {...}}`. Nothing is saved by `read`.

Cost: 2 Haiku image calls per capture (1 with a hint). Same as today's bill photo (not charged AI Credits, rate-limited
by `_user(request, "camera-work", 30)`), matching the existing bill / product photo routes.

## 4. New engine A: our sale bill from a photo (`sale_slip`)

- `read_sale_bill` prompt: the seller is the shop; read `customer {name, phone}`, `bill_no`, `bill_date`, `lines
  [{name, qty, unit, price (one unit, as charged), gst_percent}]`, `total`, `paid_how` (cash / upi / credit / null).
  Unreadable = null, never guessed.
- Preview matches each line to the shop's items (same `norm` matching as the supplier bill). An unknown line is offered
  as a NEW item (created on yes, like the supplier bill) -- never dropped silently.
- Duplicate: `client_txn_id = "camslip-" + sha1(business | bill_no | bill_date | total)[:24]`; preview checks
  `pos_invoices.client_txn_id` -> `duplicate {number, date}` -> the card says "ఈ బిల్లు ఇప్పటికే సేవ్ అయింది" and has no
  save. A slip without bill number AND without date is saved only after an extra yes ("నంబర్ లేదు -- అయినా సేవ్ చేయనా?").
- Missing qty / price on a line, or a total that differs from the lines by more than ₹1 -> asked line by line (yes =
  use the shown number, or type / say the number). Payment: `paid_how` read -> used; else ONE question with chips
  నగదు / UPI / ఖాతా (credit). Credit needs a customer: the read name / phone is matched to an existing customer; a new
  customer is created only on its own yes.
- Save `POST .../camera-work/sale` = the SAME `create_invoice` a counter bill uses (stock out, GST, day totals) with
  `notes = "కెమెరా బిల్లు <bill_no>"`, `issued_at` = the bill date at 12:00 if not today. The photo is not stored.

## 5. New engine B: counter return from a bill photo (`issued_bill`)

- The card lists the invoice lines with what is still returnable (lines minus earlier credit notes).
- If a second photo / the same photo shows an item, the item read (`read_product` name) pre-ticks the matching line;
  otherwise every line starts unticked and the card asks "ఏ ఐటమ్స్ వెనక్కి వచ్చాయి?" (tap lines, or say "రెండు కిలో చికెన్").
- Shop return rules (`pos_returns.decide`) are SHOWN as a caution ("మీ రూల్ 7 రోజులు -- ఇది 12 రోజుల బిల్లు"), never
  enforced: the shop owner decides at the counter.
- Money back: chips నగదు / UPI / తర్వాతి బిల్లులో తీసివేయి (no refund now). The refund is the shop's own act;
  ASKODOX never moves money.
- Save `POST .../camera-work/return` = the existing `create_credit_note` (perm `return`, stock back, GST reversed),
  `reason = "కౌంటర్ రిటర్న్ (కెమెరా)"` + the reason chip (పాడైంది / తప్పు ఐటమ్ / వద్దు / ఇతర), `client_txn_id` from
  invoice + lines (a double tap never makes two notes).
- Exchange = return + the camera page then offers "కొత్త ఐటమ్ చూపించండి" which goes through the normal sale.

## 6. Highlight video with voice (after a shop video)

- The video path reuses `.../desk/menu/video` unchanged (items + clip tokens). After the items card, the page asks:
  "ముఖ్యమైన సీన్లు కలిపి వీడియో చేయనా? 1) వాయిస్‌తో 2) వాయిస్ లేకుండా 3) వద్దు".
- `POST .../camera-work/reel {clips: [clip tokens] (2-8, in item order), voice: bool, language: te|en|hi}`:
  ffmpeg joins the draft clips into one 9:16 (720x1280, padded) video, sound muted under the voice; the voice script is
  BUILT FROM THE READ ITEMS ONLY (name + price as read; an item without a price says "ధర అడగండి"), one line per clip, plus
  the shop name -- no AI writing, no claims that were not read (no "best", no fake offers). Voice = `product_video
  .synthesize`; no voice available -> the video is made without voice and the card says so.
- Draft token, 3 h, `GET .../camera-work/reel/{token}`; the app plays it and offers Share (Android share sheet, the
  owner's own act) and "ఐటమ్స్ తో సేవ్" (keeps it as the shop's reel: `pos_shop_reels`, max 10, shown on the shop link
  page under the items).
- The voice reel takes one AI Credits `image` use (reserve before, release on failure) -- the same as photo video. The
  no-voice reel is free.

## 7. Reaching it: tell, show, do

- Shop home / POS: one tile "కెమెరాతో పని" (existing tile system, existing camera icon).
- Chat: action key `camera_work` (`/camera-work`, "Do it with the camera" / "కెమెరాతో పని") with the description "the
  person wants to show a bill / item / return / shop video / cash to the camera and have ASKODOX enter it". The chat can
  also explain every row of the table above.
- A photo sent in the Home chat by a shop owner is NOT re-routed here automatically (the AI already decides chat
  actions); the AI can choose `camera_work` and the page opens with that photo handed over (memory only, 15 min, same
  as `askodoxCatalogVideoProvider`).
- `GET .../camera-work/kinds` returns the list of kinds with their Telugu / English lines and the page each opens, so the
  page's help line and the chat use ONE list (extension point: a new camera-able page = one row).

## 8. Every case

- Poor light: torch button; a dark / blurred capture (mean luma < 40 or Laplacian variance low, measured on the phone)
  -> "వెలుతురు తక్కువ / కదిలింది -- మళ్ళీ చూపించండి" before any upload.
- Long bills: up to 4 photos per read (button "ఇంకో భాగం"), same as the supplier bill.
- Telugu / Hindi / English, printed and hand-written: the readers already say "any Indian language".
- Privacy: photos never stored (except the confirmed reel); customer phone only used to match / create a customer on a
  yes; the read result lives only in the open card.
- Small phones: the capture is shrunk to 1600 px JPEG q80 before upload; the video uses the existing 60 MB cap.
- Offline: capture is refused with "నెట్ లేదు" (reading needs the server); nothing queued.
- Many businesses: the page asks which shop only when the person has more than one (existing shop picker).

## 9. Pieces (each its own PR, merged on green)

1. Server: `camera_work.py` + routes (read, sale, return, reel, reel get, kinds), `read_sale_bill`, tests, registry
   `camera_work_show_to_camera`, chat action `camera_work`.
2. App: repository methods, `/pos/:id/camera-work` page, `/camera-work` chat route, POS tile, tests, Shorebird patch.

Not in this round (said in the report): auto-capture when the picture is steady, CCTV / old-phone cameras feeding this
page, expense bills (electricity / rent), reading a bill from ANOTHER shop that a customer bought elsewhere.

## 10. v2 -- BINDING after 2 fresh reviews (where this section differs from 1-9, this section wins)

Kinds in this round (shop side only): `product`, `shelf`, `menu_board`, `supplier_bill`, `sale_slip`, `issued_bill`
(return), `video`. DROPPED: cash (owner removed camera cash count, `askodoxRemovedRoutes`), scale (camera-eyes ask needs
the registered camera phone), label / paper (buyer-side pages), pack photo (needs an order). `GET .../kinds` lists the
kinds for the shop's kind: goods shops all; food (restaurant / hotel / meat) product, menu_board, supplier_bill,
sale_slip, issued_bill, video; service kinds supplier_bill, sale_slip, issued_bill, video.

Naming (rule shop-page-names): chat key `shop_camera_work`, tool route `/my-shop/camera-work`, page
`/pos/:id/camera-work`, one name line in `askodoxShopPageNames` ("Do it with the camera" / "కెమెరాతో పని"), tile key in
`TOOL_PERMISSIONS` + app `askodoxStaffToolsFor`, `askodoxEarlyAccessOpen` + `early_access_unlocks.SHOP_TOOLS`,
`askodoxScreenHelp` entries for both routes. Existing icons only (`photo_camera_outlined`, `photo_library_outlined`,
`videocam_outlined`); torch = a text button "లైట్".

Whose bill (code, after the read; the model's confidence is not used): `top` = seller at the top, `to` = buyer.
top matches us AND to does not -> `sale_slip` (or `issued_bill` when the printed number equals an issued invoice
number, compared after stripping prefix / FY / leading zeros AND the bill date equal or unread). top does not match AND to
matches us -> `supplier_bill`. Anything else -> ONE question "ఇది మనం అమ్మిన బిల్లా?" yes -> sale, no -> supplier.

Sale slip (engine A), changes:
- Dated today or undated -> today's sale. Dated earlier -> the card says "ఇది <date> బిల్లు; ఈరోజు అమ్మకంగా సేవ్
  చేయనా?" (yes = today, paper date in notes). No back-dating (pos_store `_issue_time`, rule 46 numbering).
- `client_txn_id` = a nonce made when the card opens (a double tap replays, two real ₹200 sales never collide).
  Duplicate WARNING (not a key): same paper bill_no in an invoice note of the last 30 days, or the same photo hash in
  `pos_camera_work_log`. The card then says "ఇది ఇప్పటికే సేవ్ అయినట్టు ఉంది (<number>)" and yes needs a second yes.
- Slip prices: the slip's line price is the price charged, sent as `unit_price_paise` only when it differs; the preview
  works out the permissions the save needs (`sell`, `price_override` when a price differs, `products` for a new item);
  missing any -> the card shows "ఈ పనికి యజమాని అనుమతి కావాలి" and no save (send-to-owner not in this round).
- Tax: preview runs `pos_tax.invoice_totals` on the lines; total differs from the read total by > ₹1 -> the card shows
  both and yes uses ASKODOX's total. GST-registered shop: one line in the card "ఇది ASKODOX బిల్లుగా GST లెక్కలోకి
  వస్తుంది". A NEW item on a GST shop takes the read GST % when it is a legal slab, else the card proposes 0% for an
  unregistered shop / asks the slab for a registered one.
- Serial items (IMEI) -> that line is blocked with "IMEI కావాలి -- కౌంటర్ బిల్లులో వేయండి"; batches stay FEFO.
- Matching: exact `norm`, then `name_te`, then difflib ratio >= 0.82 shown as "<item> అనుకుంటున్నా" (yes / no on the
  line); no match -> new item.
- Payment: proposed from `paid_how` (cash default for a walk-in) as ONE yes / no line ("నగదు అనుకుంటున్నా -- సరేనా?");
  no -> the next method (UPI, then ఖాతా). ఖాతా needs a customer matched by phone; a new customer only on its own yes.
  Part payments / advances on a slip -> the card says so and asks yes to record the paid part + rest on ఖాతా (customer
  required).

Counter return (engine B), changes:
- `client_txn_id` = card nonce (a second real return tomorrow is a new note).
- Refund proposal (one yes / no line, no = next option): walk-in bill -> full refund by the bill's first payment method
  (the store refuses part refunds for walk-ins); customer bill with dues -> no refund, dues go down; customer bill paid
  -> full refund by the bill's method. Refund never above what the bill was paid (capped in `camera_work`).
- Reason proposal: "పాడైంది" for a photo that shows damage, else "కస్టమర్ వద్దన్నారు"; damaged / food / meat / weighed
  lines -> `restock=false`, others true.
- An open customer return (`pos_returns`) on the same bill -> the card shows it and opens the shop returns page instead.
- Saved through `create_credit_note` (same engine as the credit-notes route) inside `/camera-work/return`, which also
  writes the log row + owner push.

Proof and abuse: table `pos_camera_work_log` (business, kind, ref_id, photo_sha256, thumb JPEG <= 320 px, user, at;
90 days, purge in the existing daily job pattern). Written only for saved sale slips and returns. A sale slip or return
saved by a non-owner -> one push to the owner ("<name> కెమెరాతో రిటర్న్ ₹X సేవ్ చేశారు"). Thumb visible to the owner only
(GET .../camera-work/log). `data_notices` row.

Cost: member check before any AI call; `_user(request, "camera-work", 30)` per minute + 300 reads a business a day.
Calls: classify 1 + reader (1 per photo for bills).

Highlight video, changes: `/camera-work/reel` takes `clips` (draft tokens) OR `product_ids` (reads `pos_product_clips`),
so it works before or after the items' yes. ffmpeg runs under reel_machine `_RENDER`; each clip scale + pad to 720x1280,
setsar 1, fps 30, silent clips get `anullsrc`; joined with the concat filter; voice = ONE `synthesize` call of the script
(gender "female", the shop's language), mixed over the clips' sound lowered to 20%; the video runs as long as the longer
of the two (last frame held). Script built only from read item names + prices. The reel is a 24 h draft the owner plays
and shares (share helper moved out of the reel machine screen); putting the whole reel on the shop page is NOT in this
round (each item's own clip already shows there after the items' yes).

Eye bar: `AskodoxEyeBarWords.take('/pos/:id/camera-work', ...)`; the yes / no / stop word parser moved into one shared
function used by reel machine, mentor and this page.

Chat handoff: `askodoxCameraWorkPhotoProvider` (1-4 images, 15 min, memory only) set in `_sendTurn` next to the video
storage line; the chat action `shop_camera_work` opens the page which reads it at once.

Not in this round: send-to-owner for staff without permission, exchange as one net bill, supplier returns (debit
notes), back-dated slips, the whole reel on the shop page, auto capture, CCTV / old phones feeding this page.
