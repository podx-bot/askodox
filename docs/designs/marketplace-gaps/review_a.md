# Review A: marketplace gaps design draft v1 (fresh reviewer, 2026-12-11)

Checked against pos_frontdesk, pos_store, pos_returns, pos_pack_check, shop_links, pos_catalogue, shop_order_rules,
razorpay_gateway, commerce_finance, command_center_repository, rules + CLAUDE.md.

## Money / escrow (3.6, 3.7)
1. **must-fix, 3.6/3.7: shops get escrow orders before payment.** `place()` -> `_auto_decide` -> `_bill_on_accept` bills
   an UNPAID invoice and `_view` shows the shop's UPI `pay` button: double payment risk, shops pack unpaid baskets. Fix:
   new stage `awaiting_payment` (holds stock, no push, no auto-decide, hidden from desk), -> `placed` on HELD, expires
   in 15 min; escrow invoices get tender `escrow` so balance is 0 and no `pay` rows.
2. **must-fix, 3.7: amount mismatch.** Basket = menu price; invoice adds tax (`price_includes_tax=0`), offers, deal
   prices, kitchen drops (`confirm` marks lines `unavailable`). Fix: price the preview with the billing computation;
   on accept refund held minus invoice total; release = min(held, invoice).
3. **must-fix, 3.7: release trusts the seller's tap.** `advance()` to delivered is the shop's own. Release only after a
   verified drop code, courier "delivered", or the buyer's "వచ్చిందా?" yes; silence -> 7 days; "no" -> review.
4. **must-fix, 3.4/3.7: return window counts from the bill.** `PosReturns.decide` uses `issued_at`; online orders are
   billed on accept, so a slow courier kills every return. Store `delivered_at` on the desk order; use it in `decide`
   and `release_after` (snapshot at HELD).
5. **must-fix, 3.7: sandbox on real shops** ships unpaid goods. Allowlist (owner, staff, test shops); shop side shows TEST too.
6. **must-fix, 3.7: reuse the gateway.** Keys are in `IntegrationRegistry` (`config_value/secret("razorpay")`), live
   approval is `ASKODOX_PAYMENTS_LIVE_APPROVED`, one signed webhook exists in `platform.py` (`seen_webhook`, amount
   check). No env `RAZORPAY_KEY_ID`, no second webhook URL; route Route events inside the existing handler.
7. **must-fix, 3.7: fee and tax undecided.** Route fees leave ASKODOX's balance; collecting for sellers brings GST TCS
   (sec 52) and TDS 194-O. Owner question: who bears the fee (show it before the yes); TCS/TDS fields on `escrow_holds`.
8. **should-fix, 3.7:** late capture after cancel -> auto refund; provider calls with idempotency key `hold_id:action`;
   transitions `UPDATE ... WHERE status=?`; `escrow_account` created by ASKODOX via the linked-account API, never typed
   by staff, changes pushed to the owner; admin actions need `payments:manage`.
9. **should-fix:** `FLAG_DEFAULTS.get(key, True)` -> add `"payments.escrow": False` + description, else it starts ON.
10. **must-fix, 3.6: price change between preview and yes.** Send the preview's totals hash; differ -> 409 `changed` +
    new preview. Cap basket txn at 40 chars (`_clean(..., 64)`).

## Stock (3.2)
11. **must-fix: held stages.** `accepting` exists; dine-in stays unbilled through preparing/served; a failed
    bill-on-accept leaves preparing orders unbilled. Held = stage not in CLOSED, `invoice_id` NULL, lines not
    `unavailable`; exclude the order itself when checked at accept.
12. **must-fix: camera count double count.** Billed-on-accept orders are still on the shelf until handed; a `count`
    re-adds them, and sales after the photo are lost. Target = seen - billed-not-handed qty; write the difference from
    the preview's "now N" (re-preview if stock moved), with `client_txn_id`.
13. **must-fix: holds can be abused** (auto-accept off = held forever; 3 orders x many accounts). Hold 30 min max.
14. **should-fix:** listing save writes stock under `products`; `stock_move` needs `stock` permission.
15. **note:** "Only N left" is true only if every sale is billed: show it only when stock moved within 24 h ("షాప్
    లెక్క ప్రకారం"); public `_menu` must strip `left` above 5.

## Listing (3.1)
16. **should-fix:** `import_menu` keeps no `qty`, so `stock_seen` is always null: carry it from the preview. Reuse
    `PosCatalogue._template_key` + `set_attributes` (audited); no template key = nothing filled (every business gap).
17. **should-fix:** stored Q&A goes stale when rules change: build it at read time (or regenerate on rule save);
    owner-answered `shop_qa` first. "No rules -> ask the shop" contradicts "missing fact -> no question".
18. **should-fix, cost:** 20 sequential image reads can time out: 4 photos a call, cache by photo hash, state AI Credits.

## Promise (3.3)
19. **should-fix:** use `shop_order_rules` `open_from / close_after`, `max_km`, `no_delivery` (not fixed 15 km);
    tailor / repair need an owner-said prep time, not 45 min; courier "2-5 days" is invented: "షాప్ చెప్తుంది" only.

## Privacy / auth / app fit
20. **must-fix:** `/api/me/*` routes use `_authenticated_app_user`; basket / escrow reads check `buyer_user`; a shop never
    sees other shops of a basket; new tables join `/api/me/export` and `DELETE /api/me`.
21. **should-fix, 3.5:** ask the reader for last 4 digits only (licence / RC / card are Tier-1); never log raw output;
    warranty overlaps `paper_vault`.
22. **should-fix, Shorebird:** no Razorpay Flutter plugin: live pay = hosted web checkout via `url_launcher`, else a new
    .aab. No new icons; old releases need a fallback label for source `cart`.
23. **should-fix:** `approved_features.json` entries for routes, response keys and the flag, not only widget keys.

## Answers
- Yes / no / stop: yes for listing, stock, due, cart; escrow needs the buyer's "got it?" yes (3).
- All businesses: not yet (16, 19).
- New buyer: TEST / partner wording is good; drop invented courier days and stale "N left".
- Cost: AI only for listing / due reads; escrow adds a gateway fee per payment (7).
