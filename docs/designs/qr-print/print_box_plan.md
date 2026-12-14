# Print box: the same QR print with nobody at the shop (owner 2026-12-14; section 9 BINDING after 2 fresh reviews, `print_box_review.md`)

Owner: "మనిషి లేకుండా ఇదే పద్ధతిలో వెండింగ్ మిషన్ టైప్‌లో ... ఒక ప్రింటర్ / జిరాక్స్ మిషన్ కనెక్ట్ చేసేసి, పేమెంట్
జరిగిపోగానే ఆటోమేటిక్‌గా ... పాన్ కార్డు, ఆధార్ కార్డు పక్కన వస్తాయి, బ్లాక్ అండ్ వైట్ / కలర్, రెండు వైపులా / ఒక
వైపు". Also: on scan, offer the app ("better") or go on in the web. Pictures: `print_box_mockups.html` (shown to the
owner 2026-12-14). Builds ON the QR print design (`design_draft.md` section 15 binding); this is phase 2 of it.
Needs the EGM Goldfish review before any code (rule `design-first-egm.md`).

OWNER DECISIONS 2026-12-14 ("జిరాక్స్‌తో పని లేదు ... రోజార్ పే లాంటి కన్ఫర్మ్డ్ పేమెంట్ ... కన్ఫర్మ్ అయిపోగానే వెంటనే ప్రింట్"):
1. The box prints ONLY what is on the customer's phone (PDF, photos, ID card photos). No copying from the machine's
   glass (old phase 4 dropped).
2. ASKODOX lays every page out for this printer by itself (size, ID cards at true size side by side, sides, copies)
   and shows the bill at once.
3. Print starts the moment the payment is CONFIRMED by the payment company (the shop's own Razorpay: UPI QR / intent
   with the exact amount, signed webhook + API re-check = `pos_payment_providers.record_verified`). Never on SMS /
   notification reading. The money lands in the shop's own Razorpay account; ASKODOX holds nothing (owner rule
   2026-10-27); the gateway fee is the shop's.
4. The same rule answers `design_draft.md` section 12 for the attended shop: auto print only on a confirmed payment;
   a payment-voice match only puts the job on top for one staff tap.

## 1. Hardware (no vending machine)
- Path A (first): the shop's own Wi-Fi / LAN printer or copier (IPP Everywhere / AirPrint / Mopria: most network
  models of the last ~10 years) + an OLD Android phone / tablet on a stand, always charging, screen on (like the
  camera eyes runner) = the "print box". The ASKODOX app runs in box mode on it.
- Path B (owner 2026-12-14 "Pi కిట్ లేకుండా అవదా? ఒక USB వైర్"): USB-only printer -> the SAME old phone stays plugged
  into the printer with a USB OTG cable that also charges (OTG + charge splitter). The customer never touches a cable.
  Native Kotlin (UsbManager host, `USB_DEVICE_ATTACHED` intent filter + device filter for printer class 7 so the
  permission is asked once) -> needs a new Shorebird release (.aab). Printers with IPP-over-USB (class 7, protocol 4)
  get IPP over USB (per-job colour / duplex / copies, status). Others (protocol 1 / 2) get printer-ready raw bytes made
  ON THE SERVER for that model (ghostscript + the model's open driver: PCL / PWG / ESC-P / host-based) pushed by bulk
  OUT; status by GET_PORT_STATUS (paper out / error / selected). Setup checks the phone charges while the printer is on
  OTG (BatteryManager); no charge = this path is refused with the line to get a charging OTG cable or use Path D.
- Customer's OWN phone on a cable: rejected (cable types, fear of public USB, cable damage / theft with nobody there,
  iPhone cannot, and it opens printing without paying).
- Path D (last resort): Raspberry Pi class box with CUPS for a shop with no spare phone or a phone that will not
  charge on OTG. No screen -> printed sticker QR.
- Email print (HP ePrint / Epson email print): no device at all, but no per-job colour / duplex, no paper / ink
  status, and the file goes to the maker's cloud -> not used for ID cards; at most a note.
- Path C (later): the shop PC page `/print` from section 15.8 with Chrome `--kiosk-printing` prints silently, but only
  with the printer's default settings (no per-job colour / duplex) -> not for the box.

## 2. Printing with per-job settings (no dialog)
- The box sends IPP Print-Job over the shop network (HTTP POST `application/ipp` to `ipp://<printer>:631/ipp/print`)
  with `copies`, `sides` (one-sided | two-sided-long-edge), `print-color-mode` (monochrome | color), `media`
  (iso_a4_210x297mm ...). Android PrintManager is NOT used (it always shows a dialog).
- At pairing the box reads Get-Printer-Attributes: `document-format-supported`, `sides-supported`,
  `print-color-mode-supported`, `media-supported`. The server stores them; customers see only what the machine can do.
- Format: PDF when the printer takes `application/pdf`; else the server makes PWG raster / URF pages (server-side PDF
  render, never on the phone). To check in review: dart:io cleartext HTTP to a LAN printer on the release builds
  (camera eyes already talks HTTP to DVRs on the LAN) -> decides patch vs new .aab.
- Health every minute + before taking money: `printer-state`, `printer-state-reasons` (media-empty, media-jam,
  toner-empty / marker-supply-empty, door-open, offline), `marker-levels`. Not ready = the print page says "ఇప్పుడు
  పనిచేయట్లేదు" and asks for NO money; one owner push.
- Done = IPP `job-state` completed + `job-impressions-completed`. Aborted / short = section 5.

## 3. Customer flow
- Scan -> `/s/<slug>/print`. App installed = App Links open the app page directly. Not installed = the web page shows
  one card "ASKODOX యాప్‌తో ఇంకా సులువు" (card edges cut by the paper scanner, repeat a copy in one tap, notification)
  with "యాప్ డౌన్‌లోడ్ చేయి" (Play with the install referrer -> opens the same shop print page after install) and
  "వద్దు, వెబ్‌లోనే కొనసాగు". The web does everything; the app is never required.
- What: ID card copy | file (PDF / photo / Word; an e-Aadhaar PDF asks its password once, used to open it, never
  kept) | paper photo copy (a photo on the phone).
- ID card copy: card kind chips (Aadhaar, PAN, voter ID, licence, other), front + back photos (app = ML Kit document
  scanner crops; web = the photo fitted), the server lays them on ONE A4 side at true card size 85.6 x 54 mm, side by
  side or one under the other, several cards a page. Generic preview, no AI reading the card.
- Options: colour, sides, copies -> the server quote (same as section 15.3). Pay first only (no counter).

## 4. Money with nobody there
- Auto print only on money the BANK confirmed: the shop's OWN Razorpay (existing `pos_payment_providers`: UPI QR with
  the exact amount, signed webhook + API re-check -> `record_verified`). Money lands in the shop's account; ASKODOX
  holds nothing; the gateway fee is the shop's.
- DECIDED (owner 2026-12-14): the free payment voice never starts an unattended print. A shop without its own
  Razorpay can still use the attended flow; its box stays off.

## 5. Presence and pick-up
- The box screen shows a LIVE QR (fresh nonce each minute). A scan of it = the customer is at the machine -> the job
  prints as soon as the money is confirmed. A job sent from home (shop link / old QR) waits until its owner scans the
  live QR at the box ("మిషన్ దగ్గరికి వచ్చి స్క్రీన్ QR స్కాన్ చేయండి").
- One job at a time. The box shows the token big and says it (app voice). The next job starts after "అందింది" or 60 s.
- Path D (no screen): the sticker QR counts as presence (honest limit, said in setup).

## 6. Failures (the box finds its own way)
| Case | What happens |
|---|---|
| Paper / ink out, offline, door open | checked before money; page says not working; owner push |
| Jam mid-job | the box retries the unprinted pages once; else the owner gets "₹x వెనక్కి ఇవ్వు" (Razorpay refund from the shop's own account, one tap) |
| Fake payment notice | never prints (bank confirmation only, section 4) |
| Internet lost | new orders stop; paid jobs print when back, or refund after 30 min |
| Two customers | one job at a time, token on screen |
| Colour / duplex not on the machine | the option is not shown |
| Aadhaar / PAN files | deleted right after the job is printed (not 2 h); nothing saved on the box phone |
| Box phone dies / unplugged | server sees no heartbeat 3 min -> page says not working, owner push |

## 7. Owner surfaces
- Setup adds "ప్రింట్ బాక్స్": pair the box phone (same pairing as 15.8, device kind `box`), find the printer on the
  Wi-Fi (IPP / mDNS `_ipp._tcp`), test page, read what it can do, auto print ON (only with Razorpay connected).
- A box card: paper / ink / online, today's jobs + money, problems with one-tap refund / reprint.

## 8. Phases
1. Attended QR print (design_draft section 15) -- first.
2. Print box Path A (old phone + network printer), ID card copy, live QR, Razorpay-only auto print.
3. Path B (old phone + charging OTG cable for USB printers); Path D (Pi class box) only when Path B cannot run.

Every print shop kind (xerox, Mee Seva, photo studio, library, college shops) uses the same engine: no per-shop code.

## 9. v2 -- BINDING after 2 fresh reviews (`print_box_review.md`; where this differs from 1-8, this wins)

### 9.1 Overrides of `design_draft.md` section 15 for BOX jobs only (attended jobs keep section 15)
- e-Aadhaar / any password PDF: the customer types the password once; it opens the file in memory and is never kept,
  never in a log, never in an error text. (Attended: still refused.)
- Files on the box: PDF and photos (JPG / PNG / WebP) and ID card photos only. Word / Excel: "PDF గా సేవ్ చేసి పంపండి".
- Auto print = colour or B&W, one or both sides, ID cards: whatever the printer can do (9.7). The 15.8 limits stay for
  the attended PC page.
- Never on a payment-voice / SMS match (owner decision 3). Never `pos_payment_requests` amount matching.
- The box keeps files in memory only (never Downloads).
- Bill: made by `PosFrontDesk.bill` as actor `system:print_box`, walk-in, ONE payment `upi` with verification
  `gateway_verified` (the value `pos_store` already reserves), client_txn_id `printbox-<razorpay payment id>`.
- Files deleted as soon as the job is `done` or `cancelled`; a `stopped` job keeps them until the owner chooses
  reprint / refund, 24 h at most. No "repeat in one tap" (files are gone). Data note `print_files` gets the box line.
- Hours: the box has its own open switch (default open, any hour). `/s/<slug>/print` picks: a healthy open box ->
  box flow; else the attended flow while the shop is open; else "ఇప్పుడు మూసి ఉంది".

### 9.2 Data
- `pos_print_boxes` (id, business_id, name, secret_hash, paired_by, paired_at, removed_at, open 0|1, pin_set 0|1,
  last_seen_at, app_version, state ok|stopped|offline, state_reason, start_nonce, nonce_at).
- `pos_print_box_printers` (id, box_id, uri, uuid, make_model, tls_pin, role bw|colour|any, caps_json {formats,
  colour, duplex, media_ready, max_copies}, health_json {state, reasons, markers %}, health_at).
- `pos_print_jobs` gains: box_id, present_at, rzp_qr_id, rzp_qr_close_by, rzp_payment_id, paid_at, paid_paise,
  test 0|1, print_state waiting|shown|paid|sent|printing|done|stopped|cancelled, printer_id, ipp_job_id,
  stopped_reason, refund_state none|asked|refunded|failed, refund_ref.
- Limits: 2 boxes a shop, 2 printers a box, 50 sheets a box job, 20 colour sheets a box job.

### 9.3 Server routes (flag `print.box`, platform setting, default OFF; every route 404 while off)
- Box device (header `X-Print-Box`, secret hash checked each call, print-only scope):
  `POST /api/print-box/pair/start` -> {code}; `POST /api/print-box/alive` {printers health + caps} every 10 s;
  `GET /api/print-box/screen?wait=20` -> what the screen shows (idle start QR with nonce | pay QRs of shown jobs |
  printing token | stopped words); `POST /api/print-box/jobs/{oid}/claim`; `GET /api/print-box/jobs/{oid}/file`
  (format chosen for that printer); `POST /api/print-box/jobs/{oid}/progress` {state, ipp_job_id, reason}.
- Owner app: `POST /api/pos/businesses/{id}/print/boxes` {code} (pair, owner / manager, yes), `GET .../print/boxes`
  (state, printers, today's jobs + money, problems), `POST .../print/boxes/{box}/open|close|remove`,
  `POST .../print/jobs/{oid}/reprint`, `POST .../print/jobs/{oid}/refunded` (owner marks a refund he made).
- Customer (no script): `POST /s/{slug}/o/{token}/here` = "నేను మిషన్ దగ్గర ఉన్నాను" (only when the start QR nonce
  was not fresh).
- Razorpay: `pos_payment_providers.create_job_qr(business_id, order_id, amount_paise, close_by)` = `usage
  single_use`, `fixed_amount true`, `close_by` now + 5 min, notes {order_id, token}; webhook branch: `qr_code.credited`
  whose notes.order_id is a box job -> `pos_print.box_paid(...)` (amount must equal the job total, else stopped +
  owner); `refund.processed` / `refund.failed` -> refund_state. `verify_failed` -> HTTP 503 and the event id is NOT
  stored (Razorpay retries). Read-back: while a job QR is open, every read of the screen / order page and the job
  `print_box_tick` (10 s) ask `GET /qr_codes/{id}/payments`.
- Periodic job `print_box_tick` (10 s): read-back, box offline after 30 s without `alive`, expired QRs closed.

### 9.4 Customer flow (web, no app needed; every choice a tap)
1. One QR on the stand or on the box screen (idle) -> `/s/<slug>/print?n=<nonce>`.
2. Pick files / ID card photos. ID card: front + back photos; the server crops each card's edges (image processing
   only, nothing read) and lays them out at true size, both cards of a person on one side of A4. The real page is
   shown before paying: "ఇలా వస్తుంది, సరేనా? అవును / మళ్ళీ ఫోటో". No card-kind chips.
3. Options (only what the printer can do) -> total from the server quote (whole rupees, no paise trick).
4. "కట్టు": if the nonce is fresh (< 10 min, from the box screen) the box screen shows THIS job's pay QR at once;
   else the page asks "మిషన్ దగ్గరికి వచ్చాక నొక్కండి" (`/here`). The Razorpay QR is made only now (presence + box
   health < 30 s old + printer ready). The page says "మిషన్ స్క్రీన్ మీద టోకెన్ 12 QR ని PhonePe / GPay తో స్కాన్
   చేసి ₹4 కట్టండి". From home nothing can be paid.
5. Paid (webhook or read-back) -> bill -> the box prints -> page (refresh 5 s): "ప్రింట్ అవుతోంది", then "టోకెన్ 12
   ప్రింట్ రెడీ · ట్రేలో తీసుకోండి". The box says it aloud; before each job it says "ట్రేలో ఎవరి కాగితాలైనా ఉంటే పక్కన
   పెట్టండి".
6. After the print: one line "తర్వాతిసారి ASKODOX యాప్‌తో ఇంకా సులువు" (Play link with referrer `print=1&slug=`; after
   install + sign-in the app opens the print page of that shop, before the interview).
- Stopped: "మిషన్ ఆగింది. షాప్ ఓనర్‌కి చెప్పాం, మీ ₹4 షాప్ తిరిగి ఇస్తుంది" (never "automatic").

### 9.5 Refunds (ASKODOX never moves money by itself)
- A paid job that is stopped / not printed -> refund_state `asked` + owner push with token, amount = the whole job,
  Razorpay payment id. Until the owner's answer to the ONE question below, the owner refunds in his own Razorpay app /
  dashboard and ASKODOX marks `refunded` from the `refund.processed` webhook (or his tap). A refund -> credit note
  (`create_credit_note`, full).
- ANSWERED 2026-12-14 by the owner: YES (pictures OK + one-tap refund). The owner's tap in ASKODOX calls the shop's own Razorpay refund; never without his tap.
- (Question was: "ప్రింట్ కాకపోతే, ఓనర్ ASKODOX లో ఒక్క టచ్ నొక్కితే షాప్ Razorpay నుంచే కస్టమర్‌కి డబ్బు వెనక్కి
  వెళ్ళాలా? (కాదు = ఓనర్ Razorpay యాప్‌లో తనే పంపాలి)". Yes = `POST /payments/{id}/refund` with the shop's keys on
  that tap only; a failed refund (low balance) says so.)
- A payment that lands after the QR closed or the job was cancelled: never prints, refund_state `asked` once.

### 9.6 The box phone
- Box mode = route `/print-box` (private, eye bar hidden, no brand bar), runs WITHOUT a user session: prefs
  `askodox.printbox.v1` hold the device secret; the router opens `/print-box` on start when it is set (before
  onboarding). Pairing: box shows a code -> owner app "ఈ బాక్స్ మీదేనా? అవును" -> paired. The owner sets a 4-digit PIN
  to leave box mode (`deskLock` + the desk kiosk PIN pattern).
- Native (new release): start after a power cut (BOOT_COMPLETED + the disabled HOME alias enabled in box mode), a
  keep-alive foreground service, lock task, screen dim but on, charging check (battery kept below 100% is not
  possible: warn to use a phone without a swollen battery).
- Printer setup (yes / no): ASKODOX finds printers by scanning the Wi-Fi /24 on port 631 (+ 443 for ipps) like
  `askodoxEyesScan` -> "ఈ ప్రింటర్ (Brand Model)? అవును / కాదు" -> reads Get-Printer-Attributes -> refuses printers
  with no driverless format ("ఈ ప్రింటర్ పనిచేయదు: AirPrint / Mopria ఉన్నది కావాలి") -> test page (test mode) ->
  "సరిగ్గా వచ్చిందా? అవును / కాదు". Two printers: one `bw`, one `colour` (or `any`).
- Re-find a printer by `printer-uuid` when its address changes. Health every 10 s.

### 9.7 Printing rules
- IPP encoder / decoder in pure Dart over the existing `http` package (no new pub package). Prefer `ipps`; the
  certificate sha256 is pinned at pairing (self-signed printer certs); plain `ipp` only when the printer has no TLS,
  with the setup line "ఈ ప్రింటర్‌కి భద్రమైన లైన్ లేదు".
- Formats in order: application/pdf, image/pwg-raster, image/urf, application/PCLm (made on the server from the
  composed PDF with pypdfium2 -- a pip wheel, no Dockerfile apt change). No PCL / PostScript-only printers in phase 2.
- Attributes: copies, sides, print-color-mode (offered only when the printer lists it), media from `media-ready`
  (never `media-supported`), print-scaling=none for ID cards.
- Ready before money: printer-state idle / processing and no media-empty / media-jam / door-open /
  marker-supply-empty reasons; markers > 10%.
- A stop mid-job (jam, empty, banknote refusal, error): Cancel-Job, box `stopped`, job `stopped`, owner push, refund
  asked. Never retry pages by itself (pages done are not knowable).

### 9.8 Not in phase 2
USB OTG printers (Path B) and the Pi class box (Path D): later, for a tested model list only (closed drivers,
firmware-upload printers, 3-bit status). Copy from the machine's glass: dropped (owner decision 1).

### 9.9 Abuse and privacy
- Terms line on the page: no currency, no fake / forged documents; the shop may refuse.
- Each box job keeps the Razorpay payment id, page count and time for 90 days like any bill (no file).
- The Razorpay QR is created only at step 4. 50-sheet cap. 300 box jobs a shop a day.
- Data note adds: "ప్రింటర్ / జిరాక్స్ మిషన్‌లో హార్డ్ డిస్క్ ఉంటే దాని కాపీ షాప్ బాధ్యత". Password fields are dropped
  from every log line.
- No AI, no AI Credits anywhere in the box.

### 9.10 Pieces and release
1-3 = attended (design_draft 15.12). Then:
4. Server box: tables, routes, `create_job_qr` + webhook branch + read-back, `print_box_tick`, crop + layout of ID
   cards, raster formats, flag `print.box`, registry `qr_print_box_server`, tests (9.11).
5. Box app (Dart: box mode, IPP, discovery, screens, owner box card) + native (boot, keep service, lock) = the NEXT
   Shorebird release (1.0.0+2013) built from main; later patches from main. Never on the 2011 / 1990 / 2012 patch
   branches. Registry `qr_print_box_app`. Icons the release already draws, or new ones only in this release.

### 9.11 Tests (server)
One job = one QR (single-use, fixed amount, notes) | a same-amount payment of another job never prints this one |
verify_failed -> 503 and no stored id, a retry prints | test payment never prints a customer job | read-back marks
paid when the webhook never came | late payment after close -> refund asked, no print | stopped -> refund asked,
owner push, credit note on refunded | bill actor `system:print_box` with `gateway_verified` | box secret wrong /
removed -> 401 | box offline -> print page falls back / closed | ID card layout at true size from cropped photos |
password PDF opens and the password is in no log line | files deleted on done / cancelled | flag off -> 404.
