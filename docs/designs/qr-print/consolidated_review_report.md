# QR print: consolidated review (3 fresh reviewers, 2026-12-13)

Each reviewer read only `design_draft.md` (and the brief) and the code, never the chat. Each had one job:
- **A**: what breaks or is missed.
- **B**: does it fit the code and the rules.
- **C**: can it be built from the draft alone.

Findings are merged below, most serious first. "→" is the decision, now written into `design_draft.md` section 15
(binding).

| # | Finding | Who | Decision |
|---|---|---|---|
| 1 | `_auto_steps` moves accepted → preparing → ready (`PREP_MINUTES`, 20 min for stationery) → packed on its own, so the customer hears "ప్రింట్ రెడీ" unpaid and unprinted | A B C | → print orders are skipped by `_auto_steps`. A stage table says who moves each step; "ready after an auto print" is a server rule |
| 2 | `_items_from` refuses print lines: rate items are hidden from `_menu`, qty is capped at 50 | A B C | → `pos_print.lines_for` builds the lines itself (no menu, up to 500 pages, no stock, no hold) |
| 3 | Three different totals (`_label_amount` flat prices vs the bill's tiers / GST / round-off vs the quote). `PosBills.settle` refuses ₹96.01 on a ₹96.00 bill, so the order never reaches done | A B C | → ONE total from a rolled-back dry run of `_issue`, stored on the job. The request is that total + unique paise. Settle records min(request, balance) |
| 4 | `MATCH_WINDOW` 30 min, +1 paise only against the last 30 min, so a late payment matches nothing or the wrong order. A round ₹20 counter payment can match a ₹20 print order | A B C | → print requests: kind `print`, paise never 00 and unique among the shop's open requests for 24 h, matched within 24 h, made when the customer opens Pay |
| 5 | Bill on accept leaves tax invoices / baaki for no-shows and rejects; open requests can later match a stranger's money | A C | → no unpaid bill ever: the bill is made only when the money is recorded (owner confirms the request, or the counter takes cash / UPI), paid in full, walk-in (no customer row; `bill()` needs a customer only for an unpaid balance). Reject / cancel / expiry cancels the request. Matched money on a closed order = an owner push "return it" |
| 6 | Same job printed twice (two PCs, reload, phone + PC) | A C | → atomic `claim` before the PDF is fetched. Auto print only for jobs that became ready in the last 10 min |
| 7 | `confirm()` cuts a KOT, pushes "Kitchen order", says "వంటగది ..." | B | → no KOT / kitchen push for print orders. One `_stage_words(row, stage)` helper everywhere |
| 8 | `_cash_ask` skip does not auto-accept: `shop_order_rules.decide` sees a new buyer as `new_cash` | B | → `_auto_decide` passes known=True for print orders |
| 9 | App users scanning the QR land on Home (`/s/*` → `/`); `/order-desk/*`, `/desk/:id` are 🚧 under early access | B C | → app link `/s/<slug>/print` → the in-app print page. Customer prefix opened for everyone; shop pages via the early-access unlocks |
| 10 | Caddy proxies only `/print*`, but the page calls `/api/print-desk/*`; cookie path mismatch; CSP lacks `frame-src blob:`; Chrome does not draw a PDF in a `display:none` iframe | A B C | → everything under `/print` (page, static, api, pdf), one Caddy block, CSP named, off-screen 1 px iframe |
| 11 | Pairing abuse: public `start`, a typo or a tricked owner pairs a stranger's PC to customers' Aadhaar copies | A C | → rate limit + cap pending codes. The app shows the PC's browser / OS / age before the yes; the PC asks a yes too; a push to the owner on each new device; unused devices expire |
| 12 | Disk / memory: Starlette spools the whole upload first; 50 MB one-shot AES-GCM; PDF rebuilt in memory on each open | A C | → one file per upload, Content-Length + streamed cap, Caddy `request_body`, per-shop live-byte budget, free-disk floor, chunked encryption, builds in a limited worker (2 at once) |
| 13 | Print spec in `attributes` is wiped by `PosCatalogue.set_attributes`; name-based suggestions fail across languages; online channel; GST guessed | B | → table `pos_print_rates`, suggestions by spec, items on channel `pos`, the GST % asked once from registered shops |
| 14 | No-script web flow: refresh re-uploads, stale total, double send, no stop | A C | → POST → 303 → GET review; "update total" + "send" with `seen_total`; draft token = txn; a "stop" button deletes the files |
| 15 | "కట్టాను" / "డబ్బు వచ్చింది" undefined | A C | → endpoints + `customer_said_paid_at`. A staff tap = print ok only, never money; the owner gets a yes / no push |
| 16 | Both sides with odd pages: copy 2 starts on the back of copy 1 | A | → a blank page after each odd-length copy, not charged |
| 17 | Privacy note not true (deleted 2 h after HANDED; phone Downloads; PC Downloads; `pos_customers`) | A | → note says exactly what the servers do and that a copy the shop saves is the shop's. Walk-in bills, no customer row |
| 18 | "Other" files accept anything (macro docs, html) | A | → allow-list + download-only serving |
| 19 | Data note fails `test_data_notices` without the Dart copy | B | → piece 1 adds the Dart line too |
| 20 | Wiring: `collect` callback into `PosFrontDesk`; `erase_account` + `test_reset` delete files; `_directLaunchers`; `ApiClient.upload` needs `url`; screen_help entries; registry per PR; server flag | B C | → all written into the pieces |
| 21 | Caps clash (150 link orders vs 300 print); `MAX_OPEN_PER_CUSTOMER` counts until done | A B | → print orders count only in their own cap, and as open only until handed |
| 22 | Every business: Mee Seva-like DTP / notary / computer shops; colour per file; two printers; per-device B&W / colour | A | → added subs `advocate_notary_document_writer`, `computer`, `computer_institute`; colour / sides per file; device prints B&W / colour / both. Flex / wedding presses stay off (priced by size, not page; staff `tools` can add) |
| 23 | Customer doubts: "will my file reach, who sees my Aadhaar"; UPI scanners break upload; GPay refuses some web links | A | → poster says scan with camera / Lens; pay page shows exact amount, payee, copyable UPI ID; "షాప్‌లో ఉన్నారా?" decides pay now / after printing; te / hi / en |
| 24 | Customer chat entry missing; `shop_print` vs `shop_printer` names clash | B | → chat action `print_files` (customer) + `shop_print` (owner), page name "ప్రింట్ ఆర్డర్లు / Print orders" |
| 25 | Paid but not printed before the 24 h delete; cash + UPI twice hidden by a swallowed 409; payment voice not on | A | → owner alert at 20 h; double pay shown to the owner; setup checks payment voice |

Not taken:
- **Subprocess for page counting** (A suggested it). Taken in a lighter form: counting and building run in a limited worker thread pool (2 at once) with pixel / page / size caps and a time limit. A separate process per upload costs more than the risk on these file types. If a hostile PDF shows up in the logs, revisit.
