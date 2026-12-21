# Shop plans: Silver / Gold / Platinum / Diamond + trials (owner 2026-12-16)

## 1. What the owner decided
- Rule for a shop: "do it by hand = free; ASKODOX does it for you = plan". Payment voice, typed bill / dues / reports / stock /
  orders / staff / bookings and typed chat stay free for ever, with no plan check anywhere.
- Monthly plans only (no yearly, no weekly limits). One plan covers one shop (Diamond: up to 3 shops of the same owner).

| | Silver 299 | Gold 599 | Platinum 999 | Diamond 1999 |
|---|---|---|---|---|
| credits shown | 1,000 | 3,000 | 6,000 | 15,000 |
| voice entries (bill, dues, filling boxes) | 500 | 1,000 | 1,500 | 3,000 |
| photo fills | 100 | 300 | 300 | 900 |
| video catalogue, auto reels | - | yes | yes | yes |
| camera eyes, night watch, desk, self-shopping | - | - | yes (soon) | yes (soon) |

- No plan ("taste"), once per shop: 20 voice entries, 10 photo fills.
- Trials, once per shop each, no days, a number of tries per feature: Gold 99, Platinum 199 (soon), Diamond 299 (soon).
  Tries G/P/D: voice 20/40/60, photo 5/10/15, video catalogue 1/2/3, reel 1/2/3, poster 1/2/3, big advice 1/2/3, ASKODOX voice
  answers 5/10/15, offer notices 10/20/30 people, camera 0/10/30 h, night watch 0/2/6, desk orders 0/10/30, self-shop 0/10/30.
  The trial's price comes off the first month of that plan, once.
- Plan credits end with the month. Recharge credits never end. Plan credits are used first.
- At 80% say so. At the limit: go on with credits (owner's switch), a bigger plan, or type (free). Never stop a bill half way.
- Platinum / Diamond are "soon" until the camera is proven in real shops. Everything is OFF until the owner says "switch on".

## 2. Server: `backend/app/services/shop_plans.py` (tables `shop_plan_*`)
- Data: `PLANS`, `TRIALS`, `TASTE`. Seeded once into `growth_plans`, audience `shop`, INACTIVE, so billing.py sells them.
- `shop_plan_terms` (id, owner, code, kind plan|trial, mode live|test, starts_at, ends_at, purchase_id UNIQUE, status).
  `shop_plan_shops` (term_id, business_id). `shop_plan_uses` (owner row, term_id '' = taste, business_id, kind, n, ref UNIQUE).
  `shop_plan_carts` (purchase_id -> business_id, what was taken off). `shop_plan_prefs` (business_id, go_on_with_credits).
  `shop_plan_settings` (id 1: on, soon list).
- Month = 30 days. Buying the same or a lower plan while one runs starts after it ends. A higher plan starts now; the unused part
  of the old one comes off the price: price x min(days left, smallest share left of voice / photo / credits).
- `allow(business, kind, ref, n)`: switch OFF -> yes, nothing written. Else: active plan limit -> trial tries -> taste -> the
  owner's credits when he switched that on (voice 5, photo 2 credits) -> 402 `PLAN_LIMIT` with one plain line in te + en and the
  next step. One transaction (BEGIN IMMEDIATE), idempotent by ref; `give_back(ref)` when the AI gave nothing.
- A trial and a plan may run together: the plan is used first. Features a plan lacks fall to the trial.
- Plan credits live in `ai_credit_ledger` under mode `plan:<term_id>`; `AiCredits.reserve / spend` use them before packs, only
  while the term runs; a release goes back to the same mode. Poster / advice / voice answers / notices in a trial = tries,
  looked up by the owner in `reserve / spend` before credits.

## 3. Billing
- `billing.checkout(..., business_id)`; kind `shop_plan` for audience `shop`; only the shop's owner; amount from
  `shop_plans.price_for`. `on_payment` PAID -> `shop_plans.start(purchase)` (live, or TEST for billing testers); REFUNDED -> end.
- Refused: plan not on sale, a soon plan, a trial taken before.

## 4. Where the checks sit (only these, never a FREE_FOREVER route)
- photo: `/desk/menu/photo`, `/desk/menu/shelf`, `/purchases/photo`, `/products/photo`, camera-work read. video catalogue: `/desk/menu/video`.
  auto reel: shop plans in reel_machine `_make`. Camera eyes: `/camera-eyes/device`. Desk: order with source desk_phone. Self-shop: join.
- voice: the bill itself goes to the free invoice route, so the app asks `GET .../shop-plan` (kept on the phone) before the mic and
  reports `POST .../shop-plan/used` {kind: voice, ref: the sale's id} after the bill is saved. Offline = counted later, never refused.

## 5. API
- `GET /api/pos/businesses/{id}/shop-plan`: on, plans, trials, what runs now, left per kind, pace ("ends on the 24th"), can_buy,
  go_on_with_credits. Members see it; only the owner buys.
- `POST .../shop-plan/used`, `PUT .../shop-plan/go-on`, `POST .../shop-plan/shops` (Diamond: add a shop of his).
- Staff: `GET|PUT /admin/cc/shop-plans` (switch, soon list, counts), console view `shopplans`.

## 6. App: `lib/features/shop_plans/` page `/pos/:id/plans`
- Picture approved by the owner: Gold first "our advice", big credits number, price, 3 lines, button; trial button under it; free line
  at the bottom; recharge link. Running plan: bars per kind, renewal day, rest of the trial tries with "try it" per unused feature.
- Limit card (one widget): what ended, the three ways on. Shown after the running job is finished.
- Switch OFF: the page is for ASKODOX staff and billing testers only; nobody else sees an entry.
- Play builds: no buying inside the app until Play Billing exists (same rule as credit packs).
- Dart only: no new icons.

## 7. Review changes (binding; one fresh reviewer, 15 findings)
1. Switch has three states: `off`, `test` (checks run only for shops owned by a billing tester), `on`. `on` is refused unless AI
   Credits charging is ON and `play_ready` is set (Play Billing works): a Play user must never be stopped with no way to buy.
2. `allow()` never holds its transaction while credits are spent; trial tries inside `reserve` use the caller's connection.
3. A plan's value for an upgrade = full price minus the trial's money that came off it (what was really paid for the month).
   Two checkouts opened at once and both paid: both are honoured (rare, small), never refused after the money came.
4. Refund: the term ends; a plan it had replaced runs again; a paid later month begins now when nothing else runs; a trial that was
   refunded stays taken; a partial refund changes nothing.
5. TEST terms never touch LIVE lookups (taken, running, discount); ledger mode is `plan:<term>` and the term row says live / test.
6. `AiCredits.reserve / spend(business_id=)`: shop work is paid from the OWNER's plan covering that shop, else as before. Without a
   shop (the chat) the owner's own running plans are used.
7. Order in a route: membership -> `allow` -> AI -> `give_back` when nothing came.
8. Taste and trials: once per shop, for an owner's first 3 shops only (adding shops must not farm them).
9. `growth` routes hide and refuse audience `shop`; `billing.options` lists it.
10. Reels in a plan also use credits (as the owner was told); in a trial the try pays for the whole reel. A video catalogue inside
    the plan takes no credits.
11. Not in this round: charging ASKODOX's reply voice (the speak route is locked free because payment voice uses it), stopping a
    running camera at the end of its hours (counted only; Platinum is "soon").
12. Voice bills / dues have a limit by the owner's own words (2026-12-16: typed free, by voice paid). The free-core list says "typed".
