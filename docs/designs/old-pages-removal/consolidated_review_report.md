# Old pages removal -- consolidated review (3 fresh reviewers, 2026-12-11)

Reviewers saw only the draft + the code: A = stage-1 coverage, B = fit with code / rules / Shorebird, C = stage-2
buildability + new-owner read. Every finding below is fixed in `design_draft.md` (v2) unless marked "not taken".

## Stage 1 coverage (A, B)

| # | finding | fix in v2 |
|---|---|---|
| A1 | `/pos/:id/crm/lead/:lid`: old stage chips can set ANY stage (reopen a won / lost lead, move back); old page lists the lead's quotations | route moves to stage 2 (group 10) |
| A2 | `/biz/:id/jobs`: old add sends details / advance / ready-by; open / delivered / cancelled tabs; card shows advance + balance | route moves to stage 2 (group 9a) |
| A3 | `/me/payment-methods`: seller "Know this first" notice (`AskodoxPaymentOptionsNotice`, key `askodoxPayOptionsNotice`) only on the old page | added to the 3-step page in stage 1, with a test |
| A4 | `/order-desk/enter`: a finished past order row opened its track page (bill, rating); the 3-step row only re-orders | stage 1 fixes the row tap (track page, "Again" stays) |
| A5 | `/order-desk`: welcome "Visit N this month · Your usual", group chips, rating line only on the old page | route moves to stage 2 (group 2) |
| A6 | display-only losses: `/me/dues` month total, stock-report valuation line, `/pos/:id/day` credit notes + SERVER expected cash + note, biz menu group tiles, CRM customer timeline, salary advance / OT | those routes move to stage 2 (group 11); the day page must use the server's expected cash |
| A7/B1 | registry: ~234 keys and 20 old class names in `ui.symbols` vanish across 30 features; mixed test files | v2 §3.4: replace each lost key / symbol with its 3-step twin (+ history line), deprecate nothing; a key with no twin moves its route to stage 2; delete single old-page test cases, never a whole listed file; update the ~40 `expected_behavior` texts that say "old page stays at ?full=1" as each route's old page goes |
| A8 | guard must not match the label "Old page" (labels differ) | guard matches `queryParameters['full']`, `full=1`, `fullRoute` and `StepsFull` keys |
| A9 | screen_help lines name old pages for stage-1 routes too | §3.4 rewrites every help line of a route whose old page goes |
| A10/B4 | `PosHomeScreen` does not exist; `askodoxAgentActionLabel` is used only by a test | fixed; the label goes with its test case |

## Shorebird + branches (B)

- The icon mechanism works (const list reached through `_tips`); put the release-icon loop FIRST in the map so a real
  tip wins. B counted 4 icons that die in stage 1: `dangerous_outlined`, `keyboard`, `shopping_cart_outlined`,
  `table_restaurant`.
- A grep of `Icons.x` misses icons in unreachable kept code and icons drawn by framework widgets. v2: grep against
  the release commit first; if a patch is still refused, compare the release .aab's `MaterialIcons-Regular.otf` with
  a build's (fontTools) and add what is missing. The list is made PER BRANCH (never cherry-picked: an added glyph is
  refused too). Not taken: `--allow-asset-diffs` (changes the release process; would need the owner).
- `patch-2011-p3`: clean cherry-pick (only `docs/approved_features.json` differs: apply the same edits to the branch
  copy).
- `patch-1990-p4`: 45 lib files differ; conflicts certain; never take main's file (imports that 1990 lacks). v2: 1990
  is optional -- patched only when the removal can be redone on the branch by hand and analyze + tests pass there
  (`flutter-ci.yml` dispatch); else 1990 phones keep their old pages until they install the Play release.
- Always pass `release_version` for 2011 / 1990 patches.
- The skill `askodox-three-step-page` is a synced claude.ai plugin, not in the repo: the owner changes it there; the
  guard test stops new `?full=1` pages meanwhile.
- Raw colour guard: deleting code only lowers counts; moving code moves its baseline numbers.
- The route map cited main 175322e; re-checked on cfad4e0 (#888 touched no old-page file).

## Stage 2 (C)

- Group 1 bills: the "Pending" range is a server filter `billHistory(due: true)` (all dates), settle methods include
  card / PhonePe / GPay / Paytm, Remind = `billSend`; the row tap should open the existing invoice page
  `/pos/:id/invoice/:iid` (print / PDF / share / return / cancel already there) + Paid + Send to a number there; fix
  the loop on both routes; Paid needs yes / no / stop.
- Group 2 desk: missing per-item accept (`deskConfirm` `decisions`, the 3-step page accepts all) -- yes / no / stop
  naming dropped items; part payment when billing; returns / cancelled lines on sales; request banner on the page body;
  assign by name inside the person sheet.
- Group 3 desk menu: AI sections (`/biz/:id/menu/sort`) and veg mark / section change (`/biz/:id/menu/item/:pid`)
  already exist -- link, do not rebuild; only menu photo + shelf photo move (two chips on step 1, `?photo=1` for
  `biz_hub` `menu.photo`); veg mark only for food shops.
- Group 4 items: too big -> 4a stock + packs, 4b prices / offer / photo / rates; rows on the item page open sheets;
  prices customers see need yes / no / stop + the settings permission.
- Group 5: one shared add-supplier sheet, also on purchase step 1 (stage-1 hint points at the old page); keep GSTIN +
  state; customer GSTIN / state on add step 2 ("Business customer?"); split 5a customers + GST, 5b suppliers.
- Group 6 staff: order-alert ring already on the 3-step page; real gaps = per-person ticks + name edit (yes / no /
  stop), salary settings; attendance markers (outside / old app / far) shown on the row, never hidden (attendance rule).
- Group 7 tables: only "add by name", reservations (⋮), open takeaway / delivery orders, bill some items. Food shops.
- Group 8 quick bill: typed advance already covered; missing UPI-app pick, PDF / share on step 3; GST follows the
  shop's `registration_type` by itself; revise = yes / no / stop with old + new totals; payment-sound "₹X heard --
  this one?" yes / no; shop free core (no credits).
- Group 9 work: missing monthly plans, waive a month, pause / restart / stop a member, Team registration tab; split
  9a bookings + monthly (+ jobs from A2), 9b my work, 9c team (maybe two PRs).
- Group 10 CRM: map every old `?tab=` value (incl. `followups`, unknown) to a view, the push lands on follow-ups;
  add a complaint without a customer; quotation status change = yes / no / stop; split 10a today / pipeline /
  `?stage=` / filters (+ lead page from A1), 10b quotations / complaints / reports.
- Group 11: name `/biz/:id/reports/day?date=` (night push); biz dues "settle one chosen bill" = yes / no / stop.
- All groups: NO new icon or icon-drawing widget (copy icons from the old page); keep the old permission checks;
  daily jobs on the page body, not in ⋮; gate by kit + permission; pages are Telugu / English only today (said
  honestly, not a regression).
- Server: none needed (checked the CRM follow-up push, the night report push, the agents meeting routes).
