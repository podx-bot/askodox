# Old pages removal -- design draft (v2, after 3 fresh reviews: `consolidated_review_report.md`)

Owner: tester advice 25 ("remove the old ?full=1 pages") + "అవును, పాత పేజీలు రెండు దశల్లో తీసేయండి" (2026-12-11).
Brief: `concepts_brief.md`. Code map used: the route table below (made from the code on 2026-12-11, main 175322e).

Paths: O = `lib/features/pos/presentation/`, B = `lib/features/business/presentation/`,
SP = `lib/features/steps/presentation/`, MB = `lib/features/shops/presentation/my_business_screens.dart`.

## 1. The rule

- After this work no page has a "పాత పేజీ / Old page" item and no route reads `?full=1`.
- A link that still carries `?full=1` (pins, chat buttons, history, a push, old screenshots of steps) opens the same
  route's 3-step page. The query is ignored, never an error.
- No work a person can do today disappears. A feature leaves an old page only in the same PR that gives it a home on
  the 3-step page (same API call, same result, the person's yes / no / stop where it changes money or people).
- Dart only. Every PR ships as Shorebird patches (2012 from main, 2011 from `claude/patch-2011-p3`; 1990 from
  `claude/patch-1990-p4` only when §7 allows). No Kotlin, manifest, pubspec or backend change.

## 2. How `?full=1` is wired today

- `O/pos_routes.dart` (about 55 branches), `B/biz_routes.dart`, `shops/presentation/shop_follow_routes.dart`
  (`/me/business/:id/bill`): each branch is `state.uri.queryParameters['full'] == '1' ? Old(...) : Steps(...)`.
- `money_home/money_route_screens.dart` `AskodoxMyDuesRouteScreen(full:)` (`/me/dues`).
- `O/money_screens.dart` (~1840): the Upcoming page's "Old page" pushes `AskodoxDuesScreen` with a
  `MaterialPageRoute`, not through the router.
- `/pos/:id/crm` opens the old CRM when `full` OR `?tab=` is set (the backend follow-up push
  `periodic_jobs.py` sends `?tab=followups`); `/pos/:id/crm/leads` opens the old leads list when `full` OR `?stage=`.
- `fullRoute:` constructor params on `AskodoxBillHistoryStepsScreen` and `AskodoxShopChooserStepsScreen`
  (test `shop_chooser_steps_test.dart` passes `fullRoute: '/pos?full=1'`).
- Links outside ⋮: `B/biz_hub.dart:135` `'menu.photo' => '/desk/$id/menu?full=1'`, SP `biz_menu_steps_screens.dart`
  `askodoxBizMenuStepsPhoto`, SP `items_steps_screens.dart` `askodoxItemsStepsStock`, SP `my_work_steps_screen.dart`
  `askodoxMyWorkStepsEdit`, SP `people_steps_screens.dart` `_full()` (find workers, person sheet "Documents,
  posting, remove"). Hint lines: order_steps "Type a name on the old page", "Add a supplier first (⋮ → old page)",
  person_steps "⋮ → old page → Salary settings", work_steps "Add from the old page in ⋮".

## 3. Stage 1 -- covered pages (one PR)

### 3.1 Routes

The 3-step page already does all the old page did. For each: the route always builds the 3-step class, the ⋮ "Old
page" item goes, the old class goes.

| route | 3-step class | old class removed |
|---|---|---|
| /me/bills | MyBillsSteps | AskodoxMyBillsScreen (O/pos_bills_screens) |
| /me/payment-methods | PaymentMethodsSteps (+ the seller notice `AskodoxPaymentOptionsNotice`, key `askodoxPayOptionsNotice`, first) | AskodoxMyPaymentMethodsScreen (O/pos_collect_screens) |
| /order-desk/enter | OrderCodeSteps (+ a finished past order row opens its track page; "Again" stays) | AskodoxOrderCodeScreen |
| /order-desk/track/:oid | OrderTrackSteps | AskodoxOrderTrackScreen |
| /desk/:id/settings | DeskSettingsSteps | AskodoxDeskSettingsScreen (O/pos_desk_manage_screens) |
| /desk/:id/qr | DeskQrSteps | AskodoxDeskQrScreen (O/pos_frontdesk_staff_screens) |
| /pos | ShopChooserSteps | AskodoxPosHomeScreen (O/pos_home_screen) |
| /crm | ShopChooserSteps | AskodoxCrmEntryScreen (O/pos_crm_screens) |
| /me/deliveries | MyDeliveriesSteps | AskodoxMyDeliveriesScreen (O/delivery_jobs_screens) |
| /me/branches | BranchesSteps | AskodoxBranchesScreen (O/branches_screen, whole file) |
| /hire | HireSteps | AskodoxHireScreen (O/workforce_screens) |
| /pos/:id/agents, /agents/:agent, /me/agent | AgentsSteps, AgentSteps, BuyerAgentSteps | O/pos_agent_screens classes |
| /pos/:id/crm/complaint/:cid | CrmComplaintSteps | AskodoxPosCrmComplaintScreen (O/pos_crm_screens) |
| /pos/:id/catalogue | CatalogueSteps | AskodoxPosCatalogueScreen (O/pos_catalogue_screens) |
| /pos/:id/dues | DuesRemindersSteps | AskodoxPosDuesScreen (O/pos_dues_screen) |
| /pos/:id/invoices, /invoice/:iid | InvoicesSteps, InvoiceSteps | O/pos_records_screens classes |
| /pos/:id/printer | PrinterSteps | AskodoxPosPrinterScreen |
| /pos/:id/kitchen | KitchenSteps | AskodoxPosKitchenScreen (O/pos_restaurant_screens) |
| /pos/:id/purchase/new, /purchase-orders | PurchaseSteps, PurchaseOrdersSteps | O/pos_purchase_screens classes |
| /pos/:id/selfshop, /selfshop/:sid, /shop-scan | SelfShop steps | O/pos_selfshop_screens (whole file) |
| /biz/:id/money/cashbook | CashbookSteps | AskodoxBizCashbookScreen (B/biz_money) |
| /biz/:id/reports/settings | ReportSettingsSteps | AskodoxBizReportSettingsScreen (B/biz_reports) |
| /biz/:id/staff/checkin, /setup | CheckInSteps, AttSetupSteps | B/biz_staff classes |

Moved to stage 2 by the review (a real gap each): `/order-desk`, `/me/dues`, `/pos/:id/crm/lead/:lid`,
`/pos/:id/crm/customer/:cid`, `/pos/:id/day`, `/pos/:id/stock-report`, `/biz/:id/menu`, `/biz/:id/staff/salary`,
`/biz/:id/jobs`.

"Covered" is checked three ways before an old class is deleted: (1) every API method AND its arguments / tabs the old
class sends are sent by the 3-step page or a page it opens; (2) every widget key of the old class that the registry
lists has a twin on the 3-step page (§3.4); (3) every user-visible line or action without an API call (notices, QR
camera, notes, welcome lines) is on the 3-step page. Anything that fails moves the route to stage 2.

### 3.2 Kept in stage 1 on purpose

- `/pos/:id/crm` with `?tab=` and `/pos/:id/crm/leads` with `?stage=` still open the old CRM screens (the follow-up
  push and the old pipeline need them) -- stage 2.
- `/bills/:id` and `/biz/:id/money/history` (bill history), `/pos/:id/item/:pid`, and every gap route of §4 keep
  their `?full=1` branch and ⋮ item until stage 2.
- Symbols other pages use stay (they move to the file that uses them only when the old file is deleted whole):
  `askodoxBillRupees`; `AskodoxQrReader`, `PhotoQrReader`, `askodoxQrReaderProvider`, `AskodoxPaymentOptionsNotice`;
  `AskodoxTableRequestsPanel`, `askodoxTableAskIcon`; `askodoxDeskSteps`; `AskodoxPosSetupForm`,
  `AskodoxPosDashboardScreen`, `askodoxPosHasTables`; `AskodoxDeliveryJobsScreen`, `askodoxRupee`,
  `askodoxWorkColours`; `askodoxAgentIcon`, `askodoxAgentActionLabel`; the `askodoxCrm*` helpers and add-lead /
  add-complaint dialogs; `AskodoxPosItemForm`, `AskodoxCustomerSuggestions`; `askodoxDueDateChoices`,
  `askodoxIsoDay`; `AskodoxPosDraftsScreen`; `askodoxCreatePurchaseOrder`, `AskodoxPosPurchaseOrderScreen`,
  `askodoxSerialLookup`; biz_menu providers / item / sort screens / marks; `askodoxCashCategory`,
  `AskodoxCashEntrySheet`; biz_staff staff / kiosk / tasks screens, `askodoxAttTodayProvider`, `AskodoxStaffFace`;
  biz_work `AskodoxShopBookScreen` and `AskodoxMyWorkScreen(kind:)` (= `/me/bookings|jobs|monthly`, not the
  workforce one). `askodoxAgentActionLabel` is used only by a test: it goes with that test case. The analyzer decides:
  a private helper used only by a removed class goes with it.
- `fullRoute:` on `AskodoxShopChooserStepsScreen`: removed with its ⋮ item; the test passes no `fullRoute`.

### 3.3 Icons (Shorebird)

A patch cannot change the icon font. The set of `Icons.x` names in `lib/` at the RELEASE commit of the branch
(2012 = 2d4e57f, 2011 = 4b0f0e0) minus the set after the change = icons that may vanish; each goes into ONE const list
`askodoxReleaseIcons` (`lib/shared/widgets/release_icons.dart`) that `icon_tips.dart` reaches FIRST in `_tips`
(`for (final i in askodoxReleaseIcons) i: ('', '')` = no tip; a real tip later in the map wins). Review count for
stage 1: `dangerous_outlined`, `keyboard`, `shopping_cart_outlined`, `table_restaurant`. The list is made per branch
(never cherry-picked: an icon the release lacks is an ADDED glyph and is refused too) and says: delete after the next
Play release. If a patch is still refused ("assets changed"), the builder compares the release .aab's
`MaterialIcons-Regular.otf` with a build's (fontTools) and adds the missing code points.

### 3.4 Registry, tests, help texts

- `docs/approved_features.json`: every widget key / symbol (incl. old class names in `ui.symbols`) that lived only on
  a removed old class is REPLACED by its twin on the 3-step page (same job), with a history line "old page removed
  (tester advice 25, owner 2026-12-11); key -> twin". A key with no twin = a gap: its route moves to stage 2. Nothing
  is deprecated (a deprecated feature stops running its tests). The `*StepsFull` keys of the ⋮ items are replaced by
  another key of the same 3-step page. Every `expected_behavior` text that says the old page "stays at ?full=1" is
  rewritten when its route's old page goes. No feature id is deleted.
- Tests: an old-page test CASE goes; the file stays when the registry lists it or it holds other cases (mixed files:
  pos_catalogue, branches, delivery_jobs, pos_restaurant, pos_printer_links, workforce, pos_collect, pos_crm). Before
  a case goes, its behaviour must be checked on the 3-step page (new 3-step tests in stage 1: QR-photo save on
  payment methods, the seller notice). Registry `tests` refs to a removed case are repointed.
- `screen_help.dart`: every entry of a route whose old page goes is rewritten for the 3-step page (te + en) --
  stage 1: cashbook, desk settings, printer, deliveries and the others in §3.1.
- The skill `askodox-three-step-page` is a synced claude.ai plugin (not in the repo): the owner changes its "keep the
  old page at ?full=1" line there; CLAUDE.md says it now.
- A guard test `test/features/steps/no_old_pages_test.dart` scans `lib/` for `queryParameters['full']`, `full=1`,
  `fullRoute` and `StepsFull` keys: after stage 1 only the stage-2 routes may have them (listed in the test); after
  stage 2 none.
- Raw colour guard: deleting code only lowers counts; lower the baseline numbers of the files that shrank.

## 4. Stage 2 -- gap features move, then the old pages go

One PR per group below (smaller PRs, each one shipped as a patch). In each, the feature is added to the 3-step page
first, the old page goes in the same PR. Where possible the moved control keeps the OLD widget key (registry and
tests keep working). Rules for every group: money or people changes keep a yes / no / stop; NO new icon or
icon-drawing widget (ExpansionTile, CheckedPopupMenuItem, Dropdown...) the release lacks -- copy the old page's icons;
the old permission checks stay (`askodoxPosCan` ...); daily jobs go on the page body (row -> sheet, a chip on step 1),
only rare ones in ⋮; gated by kit + permission so every kind of business sees only what fits (veg mark and tables only
for food shops). These pages speak Telugu / English only today (`askodoxPosTe`): not a regression, said honestly.

1. **Bills** (`/bills/:id`, `/biz/:id/money/history`): a row tap opens the existing invoice page
   `/pos/:id/invoice/:iid` (fixes the loop on BOTH routes; print / PDF / share / return / cancel are already there);
   that page gains Paid (all settle methods: cash, UPI, card, PhonePe, GPay, Paytm = `billSettle`, yes / no / stop),
   Send to a number (`billSend`, = Remind), and its Print marks `billPrinted` (+ not-printed mark on the list). Step 1:
   chips cash / online / baaki / cancelled + totals; "baaki" = the server filter `billHistory(due: true)` (all dates).
2. **Orders** (`/order-desk`, `/desk/:id`, `/desk/:id/sales`): customer order page = welcome "Visit N this month ·
   Your usual", group chips, rating line. Shop live orders = accept with per-item availability (`deskConfirm`
   `decisions`; yes / no / stop naming the dropped items), part payment when billing, table request banner on the page
   body (`deskRequests` / `deskRequestDone`, key `askodoxDeskRequestsBanner`), Card pay, Open in Maps, "waiting over a
   minute", balance line, assign by typed name inside the person sheet (`deskAssign`); sales = day-by-day list, latest
   bills, returns / cancelled lines.
3. **Desk menu** (`/desk/:id/menu`): only menu photo (`deskMenuPhoto`) + shelf photo (`deskMenuShelf`) move: two chips
   on step 1 next to video / website feeding the same step-2 preview, `?photo=1` opens it (for `biz_hub` `menu.photo`
   and `askodoxBizMenuStepsPhoto`). AI sections link to `/biz/:id/menu/sort`, veg mark / section change link to
   `/biz/:id/menu/item/:pid` (they exist; never rebuilt). Also `/biz/:id/menu` group tiles + counts.
4a. **Items: stock + packs** (`/pos/:id/items`, `/pos/:id/item/:pid`): rows on the item page open sheets -- stock + / -
   (purchase / wastage / counted, reason), pack units (`setPack`); the page handles the old `'units'` return itself.
4b. **Items: prices** : online price (`setOnlinePrice`), per-item offer, online channel, photo, rates by quantity
   (reuse `AskodoxPosRatesCard`); prices customers see = yes / no / stop + the settings permission.
5a. **Customers + GST** (`/pos/:id/customers`, `/customers/:cid`, `/crm/customer/:cid`, `/pos/:id/gst`): "Business
   customer?" on add step 2 (GSTIN, state, address, credit limit), share statement, payment reference, opening /
   closing lines, customer timeline; HSN table + B2B / B2C.
5b. **Suppliers** (`/pos/:id/suppliers`, `/suppliers/:sid`): ONE add-supplier sheet (`addSupplier`, GSTIN + state
   kept: purchase GST reads them), also offered on purchase step 1 (replaces the "⋮ -> old page" hint); the
   supplier's purchase bills.
6. **Staff** (`/pos/:id/staff`, `/biz/:id/staff/person/:ref`, `/biz/:id/staff/today`, `/biz/:id/staff/salary`):
   per-person "what they can open" ticks + name edit in the person sheet (yes / no / stop: payment sound is one);
   salary settings (per month / per day, OT rate); salary advance / OT lines; attendance markers (from outside, old app
   -- no face check, far / at shop) + in / out times + method on the row's sub line, never hidden (attendance rule).
   (The order-alert ring is already on the 3-step page.)
7. **Tables** (`/pos/:id/tables`, `/pos/:id/order/:oid`): add a table by name, reservations
   (`askodoxShowShopReservations`, ⋮), open takeaway / delivery orders on step 1, bill some items (choose mode). Food
   shops only.
8. **Quick bill** (`/me/business/:id/bill`, shop free core: no credits): GST follows the shop's `registration_type`
   by itself (never a toggle), UPI-app pick, PDF / share on step 3, revise a saved bill (`revise_of`: new bill + same-day
   cancel; yes / no / stop with old and new totals), bill paper photo (`billPaper`), payment-sound "₹X heard -- this
   one?" yes / no (`paymentEvents`). (Typed advance is already "Paid anything now?".) Replaces `askodoxBillStepsFull`
   in the registry's `three_step_pages`.
9a. **Bookings, monthly, jobs** (`/biz/:id/bookings`, `/biz/:id/monthly`, `/biz/:id/jobs`): new booking + things;
   monthly plans (`saveMonthlyPlan` / `monthlyPlans`) before add member; let a month go (`payMonthly` waive, yes / no /
   stop); pause / start / stop a member (`monthlyMemberStatus`); jobs: details, advance, ready-by on add, open /
   delivered / cancelled tabs, advance + balance on the card.
9b. **My work** (`/me/work`): card edit (distance, Day / Night / Sunday hours, UPI).
9c. **Team** (`/pos/:id/team`, maybe two PRs): worker cards, orders, registration (GSTIN, Udyam, address, agency,
   Cash / UPI / Both, prices per work type), invite / remove (yes / no / stop), postings, assign order, record share,
   documents code, checks; "Find workers" and the person sheet stop pointing at the old page.
10a. **CRM today + leads** (`/pos/:id/crm` + `?tab=`, `/crm/leads` + `?stage=`, `/crm/lead/:lid`): every old `?tab=`
    value (today, leads, quotations, complaints, reports, the push's `followups`, unknown) maps to a view; the push
    lands straight on the follow-ups (+ close); pipeline; leads filters mine / open / all; `?stage=` filters; the lead
    page sets ANY stage (reopen / move back) and lists its quotations.
10b. **CRM quotations, complaints, reports**: quotations + status (yes / no / stop), complaints + add without a
    customer, reports.
11. **Small ones**: collect (choose UPI, note, copy link); biz section; biz dues "settle one chosen bill" (yes / no /
    stop); full report incl. `/biz/:id/reports/day?date=` (night push); `/me/dues` month total; stock-report valuation
    method + items-without-cost line; `/pos/:id/day` credit notes line, the SERVER's expected cash, the note.

After the last group the guard list of §3.4 is empty, every old class and file is gone, and tester advice 25 is marked
`done` (one push) -- only then.

## 5. What the owner and people see

- Stage 1: the ⋮ "Old page" line is gone on about 30 pages; those pages look and work the same (payment methods
  gains the seller notice, a past order on the order-code page opens again).
- Stage 2: the remaining pages gain the missing buttons, then lose their "Old page" line.
- A person who had an old page pinned / bookmarked lands on the 3-step page at the same place.

## 6. Not changed, on purpose

- Backend: none. The follow-up push keeps sending `?tab=followups`; the app reads it on the 3-step page in stage 2.
- The four big owner-shaped screens that never had a 3-step twin (`/pos/:id` dashboard, `/pos/:id/sale` counter bill,
  `/me/payments`, `/money`), payment voice settings, kiosk, shop advance + terms: they are not "old pages" (no
  `?full=1`), untouched.
- App size: patches do not shrink the installed app; the drop comes with the next Play release.

## 7. Risks

- A "covered" call that was wrong -> a feature lost. Mitigation: the per-class API-method check in §3.1, fresh
  reviewers, and anything doubtful waits for stage 2.
- Patch refused for icons -> §3.3.
- Patch branches: `claude/patch-2011-p3` has no lib difference from main in the touched folders (clean cherry-pick;
  `docs/approved_features.json` gets the same edits on its own copy). `claude/patch-1990-p4` differs in 45 lib files:
  never take main's file there (imports 1990 lacks). 1990 is OPTIONAL: patched only when the removal is redone on that
  branch by hand and analyze + tests pass (`flutter-ci.yml` dispatched on it); else 1990 phones keep their old pages
  until they install the Play release. Always pass `release_version` for 2011 / 1990 patches.

## 8. Goldfish questions

- Does any removed old class call an API method that no 3-step page calls?
- Does any `?full=1` link, `fullRoute`, `MaterialPageRoute` push or hint text survive outside the stage-2 list?
- Will the registry gate and every test still pass; is any feature id deleted?
- Will the Shorebird patch be refused (icons, assets)?
- Stage 2 groups: is each feature's new home reachable in one or two taps, in the person's language, with yes / no /
  stop on money / people changes? Ready for every business kind that uses the page, not only one?
