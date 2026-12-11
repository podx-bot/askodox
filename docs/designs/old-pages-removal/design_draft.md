# Old pages removal -- design draft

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
- Dart only. Every PR ships as Shorebird patches (2012 from main, 2011 from `claude/patch-2011-p3`, 1990 from
  `claude/patch-1990-p4`). No Kotlin, manifest, pubspec or backend change, except where §6 says.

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
| /me/dues | UpcomingSteps | AskodoxDuesScreen (O/money_screens; `_DueSheet` stays, Upcoming uses it) |
| /me/payment-methods | PaymentMethodsSteps | AskodoxMyPaymentMethodsScreen (O/pos_collect_screens) |
| /order-desk | OrderDeskSteps | AskodoxOrderDeskScreen (O/pos_frontdesk_screens) |
| /order-desk/enter | OrderCodeSteps | AskodoxOrderCodeScreen |
| /order-desk/track/:oid | OrderTrackSteps | AskodoxOrderTrackScreen |
| /desk/:id/settings | DeskSettingsSteps | AskodoxDeskSettingsScreen (O/pos_desk_manage_screens) |
| /desk/:id/qr | DeskQrSteps | AskodoxDeskQrScreen (O/pos_frontdesk_staff_screens) |
| /pos | ShopChooserSteps | AskodoxPosHomeScreen + PosHomeScreen (O/pos_home_screen) |
| /crm | ShopChooserSteps | AskodoxCrmEntryScreen (O/pos_crm_screens) |
| /me/deliveries | MyDeliveriesSteps | AskodoxMyDeliveriesScreen (O/delivery_jobs_screens) |
| /me/branches | BranchesSteps | AskodoxBranchesScreen (O/branches_screen, whole file) |
| /hire | HireSteps | AskodoxHireScreen (O/workforce_screens) |
| /pos/:id/agents, /agents/:agent, /me/agent | AgentsSteps, AgentSteps, BuyerAgentSteps | O/pos_agent_screens classes |
| /pos/:id/crm/lead/:lid, /complaint/:cid, /customer/:cid | CrmLeadSteps, CrmComplaintSteps, CrmCustomerSteps | O/pos_crm_screens classes |
| /pos/:id/catalogue | CatalogueSteps | AskodoxPosCatalogueScreen (O/pos_catalogue_screens) |
| /pos/:id/dues | DuesRemindersSteps | AskodoxPosDuesScreen (O/pos_dues_screen) |
| /pos/:id/invoices, /invoice/:iid | InvoicesSteps, InvoiceSteps | O/pos_records_screens classes |
| /pos/:id/day | DaySteps | AskodoxPosDayScreen |
| /pos/:id/printer | PrinterSteps | AskodoxPosPrinterScreen |
| /pos/:id/kitchen | KitchenSteps | AskodoxPosKitchenScreen (O/pos_restaurant_screens) |
| /pos/:id/purchase/new, /stock-report, /purchase-orders | PurchaseSteps, StockSteps, PurchaseOrdersSteps | O/pos_purchase_screens classes |
| /pos/:id/selfshop, /selfshop/:sid, /shop-scan | SelfShop steps | O/pos_selfshop_screens (whole file) |
| /biz/:id/menu | BizMenuSteps | AskodoxBizMenuScreen (B/biz_menu) |
| /biz/:id/money/cashbook | CashbookSteps | AskodoxBizCashbookScreen (B/biz_money) |
| /biz/:id/reports/settings | ReportSettingsSteps | AskodoxBizReportSettingsScreen (B/biz_reports) |
| /biz/:id/staff/checkin, /salary, /setup | CheckInSteps, SalarySteps, AttSetupSteps | B/biz_staff classes |
| /biz/:id/jobs | JobSteps | AskodoxBizJobsScreen (B/biz_work) |

Before deleting each old class the builder re-reads the old page next to its 3-step page and checks the
"covered" call again: every API method the old class calls must be called by the 3-step page (or by a page it opens).
A method found only in the old class moves that route to stage 2 instead (never deleted in stage 1).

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
  workforce one). The analyzer decides: a private helper used only by a removed class goes with it.
- `fullRoute:` on `AskodoxShopChooserStepsScreen`: removed with its ⋮ item; the test passes no `fullRoute`.

### 3.3 Icons (Shorebird)

A patch cannot change the icon font. A script lists every `Icons.x` in the removed code; each one no longer used in
`lib/` after the change goes into ONE list `askodoxReleaseIcons` (`lib/shared/widgets/release_icons.dart`, const)
that `icon_tips.dart` reaches (`for (final i in askodoxReleaseIcons) i: ('', '')` = no tip, same as before). The
list says: delete after the next Play release. If `shorebird patch` still says "assets changed", the run log names
nothing, so the builder re-runs the script against the release commit and adds what it missed.

### 3.4 Registry, tests, help texts

- `docs/approved_features.json`: a widget key / symbol that lived only on a removed old class is taken off its
  feature's `ui` list, with a history line "old page removed (tester advice 25, owner 2026-12-11), the 3-step page at
  the same route does it". A feature whose whole purpose was the old page is set `deprecated` with
  `approved_by` owner, the date, and `migration` = the 3-step page. No feature id is deleted.
- Tests that pump an old class: the old-page test goes; each behaviour it checked must already be checked on the
  3-step page (else a 3-step test is added in the same PR). Registry `tests` entries pointing at a removed test are
  repointed.
- `screen_help.dart` entries that mention the old page are rewritten for the 3-step page (te + en). The skill
  `askodox-three-step-page` ("keep the old page at ?full=1") and CLAUDE.md are updated: no old page from now on.
- A guard test `test/features/steps/no_old_pages_test.dart`: after stage 1 it lists the routes still allowed to read
  `full` (stage 2 set); after stage 2 the list is empty and any `queryParameters['full']` or "Old page" ⋮ item in
  `lib/` fails.

## 4. Stage 2 -- gap features move, then the old pages go

One PR per group below (smaller PRs, each one shipped as a patch). In each, the feature is added to the 3-step page
first, the old page goes in the same PR. Where possible the moved control keeps the OLD widget key (registry and
tests keep working). Money or people changes keep a yes / no / stop.

1. **Bills** (`/bills/:id`, `/biz/:id/money/history`): row tap opens a bill sheet (fixes the loop bug) with Paid
   (cash / UPI = `billSettle`), Send to a number (`billSend`), Print (+ not-printed mark, `billPrinted`), Remind;
   filter chips cash / online / baaki / cancelled + totals line on step 1.
2. **Live orders + desk** (`/desk/:id`, `/desk/:id/sales`): table request banner (`deskRequests` /
   `deskRequestDone`, key `askodoxDeskRequestsBanner`), Card pay, Open in Maps, "waiting over a minute", balance line,
   assign by typed name (`deskAssign`); sales = day-by-day list + latest bills.
3. **Desk menu** (`/desk/:id/menu`): menu from photo (`deskMenuPhoto`), shelf photo (`deskMenuShelf`), AI sections
   (`menuSort` / `menuSortApply`), veg / non-veg / egg mark, section edit / delete; `biz_hub` `menu.photo` and
   `askodoxBizMenuStepsPhoto` point at it.
4. **Items** (`/pos/:id/items`, `/pos/:id/item/:pid`): stock adjust (purchase + / qty / reason), pack units
   (`setPack`), per-item offer, online channel, online price (`setOnlinePrice`), rates by quantity, photo, units.
5. **Customers / suppliers / GST** (`/pos/:id/customers`, `/customers/:cid`, `/suppliers`, `/suppliers/:sid`,
   `/pos/:id/gst`): GSTIN / address / credit limit on add, share statement, payment reference, opening / closing
   lines, supplier's purchase bills, add supplier (`addSupplier`), HSN table + B2B / B2C.
6. **Staff** (`/pos/:id/staff`, `/biz/:id/staff/person/:ref`, `/biz/:id/staff/today`): per-person "what they can
   open" ticks + order-alert ring; salary settings; location / late details.
7. **Tables** (`/pos/:id/tables`, `/pos/:id/order/:oid`): add table, reservations (`askodoxShowShopReservations`),
   open orders list, bill only some items.
8. **Quick bill** (`/me/business/:id/bill`): GST for a registered shop (rate from the item, never guessed), typed
   advance, revise a saved bill (`revise_of`), bill paper photo (`billPaper`), payment-sound match
   (`paymentEvents`).
9. **Work** (`/biz/:id/bookings`, `/biz/:id/monthly`, `/me/work`, `/pos/:id/team`): new booking + things, add member;
   my-work card edit (distance, hours, UPI); the whole team page (worker cards, orders, Cash / UPI / Both, invite /
   remove, postings, assign order, record share, documents code, checks).
10. **CRM** (`/pos/:id/crm` + `?tab=`, `/crm/leads` + `?stage=`): Today (follow-ups + close, pipeline), lead filters
    (mine / open / all), quotations + status, complaints + add, reports; `?tab=followups` opens the follow-ups step,
    `?stage=` filters the leads step (older pushes keep working, no backend change).
11. **Small ones**: collect (choose UPI, note, copy link), biz menu section, biz dues bill by bill, full report.

After group 11 the guard list of §3.4 is empty, every old class and file is gone, and tester advice 25 is marked
`done` (one push) -- only then.

## 5. What the owner and people see

- Stage 1: the ⋮ "Old page" line is gone on about 40 pages; those pages look and work the same.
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
- Cherry-picking big deletions onto the 2011 / 1990 patch branches can conflict where those branches' old files
  differ; the builder resolves by taking main's version of the touched files only when the branch has no other change
  in them, else redoes the removal on the branch by hand and runs analyze + the touched tests there.

## 8. Goldfish questions

- Does any removed old class call an API method that no 3-step page calls?
- Does any `?full=1` link, `fullRoute`, `MaterialPageRoute` push or hint text survive outside the stage-2 list?
- Will the registry gate and every test still pass; is any feature id deleted?
- Will the Shorebird patch be refused (icons, assets)?
- Stage 2 groups: is each feature's new home reachable in one or two taps, in the person's language, with yes / no /
  stop on money / people changes? Ready for every business kind that uses the page, not only one?
