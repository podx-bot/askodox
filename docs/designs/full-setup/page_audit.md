# Page audit: what sits where, what comes after what (2026-12-26)

Read from the code only (branch `wt-one-counter`, HEAD 9a2c10f). No test was run, no screen was seen, nothing here is
phone verified. No code was changed. "Taps" are counted from the code. Permissions and ticks decide what each worker sees.

## 0. In short

1. The shape is already right: menu = side, shop, old chats, Settings; every work page = one button of one agent. Every
   page id has exactly one home (`agent_pages_test.dart`). The trouble is inside: order of buttons, a few pages with the
   same job, and two broken paths.
2. **Broken path 1.** The button "నా ఆర్డర్లు / My orders & updates" opens `/updates`, which never reads orders made in a
   shop (`askodoxLoadUpdates`, `askodox_notifications.dart:173-186`, reads the older requests, leads and notices only).
   The shop orders are on `/order-desk/enter`, under the name "Order by code / QR".
3. **Broken path 2.** After the sign-up interview or the automatic shop setup, nobody switches the person to My Business
   or puts the new shop in view (`interview_screen.dart:190,598`; `auto_setup_screen.dart:147-152, 446`). A new seller
   lands on the Me side, where there is no Shop agent.
4. **Same button twice.** "Bill history" (Shop) and "Bills" (Money) open the same chat card `shop_bills`
   (`skill_cards.dart:84-104`).
5. Five pages say "today", five doors make a shop, two pages take feedback. Those merges need the owner.

## 1. Duplicates: both pages opened and compared

| # | Pages | Same job? | Which survives, and why |
|---|---|---|---|
| A | `/pos/:id/invoices` "Bills" and `/biz/:id/money/history` "Bill history" | **Yes** | **Bill history.** It has days, cash / online / dues / cancelled filters, totals, due, seen and printed marks; a row opens the same one-bill page. The Bills page has two things it lacks: search by customer NAME (`pos_bills.py:484` matches number and phone only) and credit-note rows. So the BUTTON can go tonight; the PAGE only after name search and credit notes are in history. The Bills page also adds credit notes into its total as sales (`glance_steps_screens.dart` total fold): wrong figure. |
| B | `/biz/:id/money/dues` and `/pos/:id/dues` | No | Keep both. First = money came in; second = who to remind, new date, automatic message. One button, already linked. |
| C | `/me/business/:id/bill` "Make a bill" and `/pos/:id/sale` "Counter bill" | Partly | Counter bill does more (table, parcel, delivery, hold, 1-tap cash). A test says they are two pages and the owner set both. The agent button "Make a bill" opens the chat card, not the page. Owner question. |
| D | `/biz/:id/staff` "Staff & attendance" and the Staff agent itself | **Yes** | **The agent.** The old page is a list of tiles; all of them have their own button now. Its own part: today's present / late / far away counts, tap a person = their month (`biz_staff.dart:162`). The attendance page has no tap to the month (only Salary has, `staff_steps_screens.dart:356`). Add that tap first, then remove. |
| E | `/pos/:id/brief`, `/meeting`, `/today`, `/automations`, `/agents` | Mostly | Brief = up to 3 tasks + a tip. Meeting = every agent's line from the same data + yes / no. Noticed = the full stock and win-back lists. Board = numbers, target, savings jar. My team = role list, reached only from chat. One "Today" page could hold all. Owner question. |
| F | `/desk/:id/sales` and `/biz/:id/reports` | Partly | Sales = day / week / month. Reports = one day + listen + top items. Owner question. |
| G | `/biz/:id/menu` "Items list" and `/pos/:id/items` "Stock & barcodes" | Partly | Both list items, each with its own item page. Only people without the first see a button for the second. A big merge; not tonight. |
| H | `/me/payments` | **Yes, a hub** | Nothing in the app links to it, only the chat key `my_payments`. Each of its doors exists elsewhere. Survivor `/money?owner=me&lock=1`. |
| I | `/me/dues`, `/me/due-reminders` | No | EMI / rent / SMS dues kept on the phone; and a paper's photo read by the server. Two stores, close names. Later: the photo as a button inside "Coming up". |
| J | `/me/business?new=1`, `/me/auto-setup`, first-shop card, interview, payment-alert start form | **Yes** | **`/me/auto-setup`**: say the name, see the guess, yes. The form asks name and State only and leaves the kind of shop empty, so the shop gets the wrong pages. |
| K | `s.monthly` and `s.members` (same on Me) | Looks the same | Two engines: calendar-month dues, and terms with an end day. The same kinds of shop see both. Owner question. |
| L | `/me/following`, `/me/shop-feed` | No | List of shops; posts from them. Already linked. Two buttons could be one. |
| M | `/me/ideas`, `/beta-feedback` | **Yes** | **Ideas** (Settings > Help). The other is an English-style form (screen name, severity) reached from the account page and the chat key `report_problem`. Its "send app version" tick should move over before it goes. |
| N | `s.sort` | A repeat | "Sort with AI" is already in the ⋮ of Items list and of each section. |

Not duplicates though the names are close: `s.link` (customer link), `s.page` (reviews), `s.details` (address, hours).

**Pages with no button:** `/me/service-orders`, `/me/ondc-orders`, `/me/exchange` (once the push is gone, the person cannot
find their order again), `/shows/near`, `/me/product-check`, `/pos/:id/agents`, `/me/payments`.

**Old code behind switches (no person sees it; remove in one separate change):** `money_home_screen.dart` grid,
launcher layout + shipped folders + unused `step.*` names (`money_home_pages.dart:80-97, 256-271, 553-573`), one-touch strip,
"now first" row, old menu half of `header_menu.dart`, Home tiles, companion figure, eye, ProfileScreen tabs,
`pos_home_screen.dart`, BizHub groups, cash count / note check screens, phase-2 screens. Tests and the registry still pin
many of these (`money_both_sides_launcher`, `home_step_groups`, `cash_count_photo`), so it is not a night job. Deleting can
also drop an icon the release draws: compare icons first, else the patch is refused.

## 2. Order of buttons: now and proposed

Rule used: what is needed first and most often comes first; daily, then weekly, then once. A person sees only their own.

### My Business
| Agent | Now | Proposed |
|---|---|---|
| Shop > Bills | bill, counter, history | same |
| Shop, next group | Items & stock | **Tables & kitchen** (only food shops see it), then Bookings & members, Hospital (only those kinds see them), then Items & stock, Buying, Things kept in the shop |
| Items & stock | list, add, stock, prices, expiry, sort | list, add, **prices**, stock, expiry, sort |
| Buying stock | purchases, orders, yield | purchases, **yield**, orders (yield is the daily page of a meat shop) |
| Hospital | entrance tab, OP, pharmacy, photos | **OP & doctors**, pharmacy, photos, entrance tab (set once) |
| Money > Collect | dues, collect, **Bills**, QR, advance | dues, collect, QR, advance |
| Money > Accounts | payments, sales, day, cashbook, reports, GST | payments, **close the day**, sales, cashbook, reports, GST |
| Orders | orders, send, returns, price asks, recharge | orders, send, **price asks**, returns, recharge (a price ask is a customer waiting) |
| Staff | Staff (roles, attendance, old hub, salary, team, split, kiosk, branches), then My own work | **My own work first** (check in, tasks, my month), then attendance, salary, split, staff & roles, team, kiosk, branches |
| Marketing | offer, customers, enquiries / link, page, post, reels | offer, **enquiries**, customers / **post**, link, reels, page |
| Manager | board, brief, meeting, noticed, mentor, study | **brief**, noticed, board, meeting, mentor, study |
| Settings > My shop setup | details, printer, attendance, report, self-shopping, alerts, plans, voice | details, **alerts**, printer, attendance, report, plans, self-shopping (`s.voice` is not drawn here, it has its own line) |

### Me
| Agent | Now | Proposed |
|---|---|---|
| Me > Home & health | home, kitchen, health, measures, friend | same |
| Me > Advice | solutions, rights, money study, my story | same |
| Money | payments, coming up, bills, QR / due photo, vault, **returns**, advances | same, without returns |
| Orders > Buying | shops, code, cart, **orders**, following, feed, together, posts, prescription | **my orders**, shops near me, code / QR, cart, **returns**, prescription, following, feed, together, posts |
| Orders > Bookings | bookings, tickets, jobs, monthly, memberships, follow-ups | same |
| Work | find work, hire, deliveries, partner | **my deliveries**, find work, hire, partner |
| Manager | meeting, mentor, auto jobs | same |

Settings: details, my shop, payment voice, notifications, language, place, theme, credits, help, account, sign out. Good.
Only the first-need order is off: a seller looks for the payment voice first. It may stand above "My shop setup".

## 3. The main pages

| Page | First on it | Main button | Surplus, or missing |
|---|---|---|---|
| Home chat (empty) | greeting, then up to 10 kinds of card / chip above the box (`chat_pins.dart:363-375`) | the box / mic | **At most one of those should show**, in order: money not in, running orders, offer, setup step, brief, warranty, closing. Now several can stack. Example questions fine. |
| Make a bill | item tiles | Cash / online / due, then "Next bill" | ⋮ holds calculator, history, items. Good. |
| Counter bill | tiles, bill | Cash | Owner's own layout; leave. |
| Dues | who owes | Received | "Send reminders" is both in ⋮ and at the bottom: drop the ⋮ one. |
| Items list | sections | Add items | Title says "మెనూ / Menu", button says "Items list" (`biz_menu_steps_screens.dart:40`). |
| Orders | waiting orders | Accept, then New order | ⋮ "Sales" is not an order job: drop. |
| Attendance | people, marks | Check in / out | With no staff, "Add staff" goes to the old tile page, where "Add staff" must be tapped again (`staff_steps_screens.dart:196`); it should open `/pos/:id/staff`. No tap to a person's month. |
| Camera | one page, opens at once | the step in hand | Good. |
| Payments (`/money?owner=`) | list | row | Good; the hub `/me/payments` is surplus. |
| Settings | see above | | Good. |
| Buyer order `/order-desk` | items | Send order | Good. |
| Order by code | shop search, **my orders** | Photograph the QR | My orders hidden under another name. |

## 4. A new person's path

**Seller, first day.** Language (2 taps) > helper intro (1) > terms (scroll, 1) > number (type, 1) > code (fills by itself or
type, 1) > name (type, 1) > what I am (tick seller, 1) = about 8 taps. Then payment voice setup (phone settings, the longest
part; depends on the maker) > the talk > yes > "Go to Home" (1).
- Dead end 1: Home opens on **Me**. To find the shop: ☰ > My Business > pick button > Shop > Counter bill = 5 taps nobody
  explains. With the fix: pick button > Shop > Counter bill = 3, or "one coffee" said in the box = 0.
- Dead end 2: someone who skipped the talk gets the first-shop card only after finding My Business.
- Dead end 3: automatic setup ends on "Your shop's meeting": a new shop has no bills, so there is nothing in it. The next
  thing needed is items or a first bill.
- Step counter says "of 6" and never counts the payment voice and the talk that follow.
- The full-setup brief (test order, then open, then trial) has no page yet; it should follow the yes, not be a new button.

**Buyer, first order.** Same 7-8 taps > payment voice setup (a buyer needs it least, yet meets it first) > talk > Home.
- By words: "2 biryani from X" > menu in the chat > place > yes. About 2-3 taps. Best way.
- By buttons: pick > Orders & delivery > Shops near me > shop > order > items > way > Send = 8 or more taps.
- Dead end 4: afterwards "My orders" does not show the order. The chip above the chat box does, only while it runs.

## 5. Change list

### 5a. Safe tonight (best first; all Dart = patch on 2016 unless said; no new icon)
| # | Where | Change | Risk | Tests that pin it |
|---|---|---|---|---|
| 1 | `updates_screen.dart` (list part), reuse `deskMine()` as in `order_code_steps_screen.dart:50-54,186-200` | Shop orders on top of "My orders & updates"; tap = `/order-desk/track/:id`. A failure shows the rest as today. | Low | `simple_ux_test.dart` |
| 2 | `interview_screen.dart:190,598`; `auto_setup_screen.dart:147-152` | If a shop was made: switch to My Business (`askodoxSetSellerMode`), choose it (`askodoxMoneyShopProvider.choose`), `invalidate(askodoxMyShopsProvider)`, as `my_business_screens.dart:128-139` does. "Not now" = no switch. | Low | `interview_logic_test`, `auto_setup_logic_test` (logic only; add a widget test) |
| 3 | `agent_pages.dart:77-135` | The orders of section 2 (without removals); `b.returns` moves from Money to Orders | Very low; staff learn new places once | `agent_pages_test` pins the set, not the order |
| 4 | `money_home_pages.dart:440, 246, 562`; `agent_pages.dart:88`; `skill_cards.dart:100` | Remove the button `s.bills`; everyone who sees it sees `s.history` (same tick, wider right). Keep the page `/pos/:id/invoices` and `/my-shop/bills`. | Low | `agent_pages_test`; `launcher_layout_test.dart:204,222,232,244-253` must change with it |
| 5 | `staff_steps_screens.dart:196` | "Add staff" opens `/pos/:id/staff` | Very low | staff steps test |
| 6 | `staff_steps_screens.dart` `_row` | Tap on a name = that person's month | Low; keep P / A buttons clear of the tap | staff steps test |
| 7 | `one_menu.dart:140`, `header_menu.dart:857` | "Add a shop" opens `/me/auto-setup`. Do with 2; first try it with a person who has a shop. | Medium-low | `one_setup_test` does not pin the route; early-access list not in force |
| 8 | `agents_meeting_screen.dart:233-244` | "వద్దు" becomes "కాదు", and add "సరిచెయ్యి" that puts the ask in the box to change (`_tell` path) | Low | `meeting_logic_test` (keys only); keep `askodoxMeetingYes-/No-` |
| 9 | `biz_menu_steps_screens.dart:40` | Title = "ఐటమ్స్ లిస్ట్ / Items list" (the owner's own button name); run `tool/app_words.py` | Very low | `test_app_words.py` |
| 10 | `auto_setup_screen.dart:446` | First button after setup = add items (`/desk/:id/menu`) in place of the empty meeting | Low; keep key `askodoxAutoSetupOpen` | registry `shop_auto_setup_yes_no` |
| 11 | dues ⋮ (`dues_steps_screen.dart:250`), orders ⋮ (`order_steps_screens.dart:875`) | Drop the repeated "Send reminders", and "Sales" | Low | keys in steps tests: grep first; icons must stay reachable |
| 12 | `chat_pins.dart:363-375, 394-406` | Show only the first card that has something to say | Medium: each card decides by itself; needs a small "I am showing" signal. Leave out if short of time. | unpaid / offer / flow card tests |
| 13 | server `chat_actions.py` `AGENT_OF` | Same homes as the app: returns > orders; bills, day, GST > money; job cards, tables, kitchen, bookings, monthly > shop. Server only. | Low: groups never carry rights | `test_chat_actions.py`, agent-group tests |
| 14 | server `chat_actions.py:32` | "Items / menu" words should name the Items list; `shop_items` opens Stock & barcodes. Server only. | Low, but needs a real-model run | `test_chat_actions.py` |

### 5b. Needs the owner's yes
1. "Today": brief + meeting + board + noticed as one page (order: tasks with yes / change / no, numbers, lists; jar and garden last).
2. Remove "Staff & attendance" (after 5 and 6).
3. Remove the page `/pos/:id/invoices` (after name search and credit notes in Bill history). Needs a registry note:
   `glance_pages_three_steps_batch4`, `glance_steps_test.dart:102-107`, `no_old_pages_test.dart:32`, `camera_work_test.dart:111`;
   links `camera_work_screen.dart:335`, `/my-shop/bills`, server pushes.
4. "Make a bill" and "Counter bill": keep both, or Counter bill only.
5. "Sales" and "Reports" as one page.
6. "Monthly members" and "Members & attendance": show one per kind of shop.
7. Payment voice setup: for sellers right after sign-in, for buyers later (he fixed "payment voice first" on 2026-12-13).
8. Remove `/me/payments`, `/beta-feedback`, "Sort with AI" as its own button; delete the old hidden code.

### 5c. Later, large
One items list with one item page (G); due photo inside "Coming up" (I); the buyer's orders of every kind (shop, service, ONDC,
exchange, tickets) on one "My orders".

## 6. All routes

"From" = other files that open it (help texts not counted; addresses built from parts may be missed). Pages marked
"staff / testers" that exist only in debug builds: storage usage, performance monitor, alert simulator.

| Route | Name (page help) | Home | Who | From | Code |
|---|---|---|---|---|---|
| `/search` |  | old address, sends on | anyone | 2 (product_details_screen, product_not_found_screen) | redirect app_router.dart:122 |
| `/soon` |  | inner page | anyone (own data needs sign-in) | 2 (notification_opener, soon_screen) | AskodoxSoonScreen app_router.dart:123 |
| `/onboarding` |  | inner page | anyone (own data needs sign-in) | 20 (agent_picker, api_client, askodox_primary_home_screen, back_goes_home +16) | OnboardingScreen app_router.dart:125 |
| `/auth/login` |  | old address, sends on | anyone | 1 (route_guard) | redirect app_router.dart:129 |
| `/auth/session-expired` |  | inner page | anyone (own data needs sign-in) | 1 (route_guard) | AuthMessageScreen app_router.dart:131 |
| `/account-status` |  | inner page | anyone (own data needs sign-in) | 1 (route_guard) | AuthMessageScreen app_router.dart:136 |
| `/forbidden` |  | inner page | anyone (own data needs sign-in) | 1 (route_guard) | AuthMessageScreen app_router.dart:141 |
| `/developer` |  | inner page | anyone (own data needs sign-in) | 1 (app_care) | DeveloperSettingsScreen app_router.dart:147 |
| `/sync-status` |  | inner page | anyone (own data needs sign-in) | 1 (connectivity_banner) | SyncStatusScreen app_router.dart:150 |
| `/conflict/:id` |  | inner page | anyone (own data needs sign-in) | 1 (sync_status_screen) | ConflictResolutionScreen app_router.dart:153 |
| `/storage-usage` |  | NO in-app link | staff / testers | 0  | StorageUsageScreen app_router.dart:157 |
| `/performance-monitor` |  | NO in-app link | staff / testers | 0  | PerformanceMonitorScreen app_router.dart:160 |
| `/` | Home — ask ASKODOX / హోమ్ — ASKODOX ని అడగండి | inner page | anyone (own data needs sign-in) | 67 (agent_picker, agents_meeting_screen, api_client, app +63) | ChatFirstHomeHost app_router.dart:168 |
| `/money-home` | Money / మనీ | old address, sends on | anyone | 5 (ask_everywhere, chat_pins, header_menu, in_app_guide +1) | AskodoxOneSetupHop app_router.dart:175 |
| `/mode` | Me / My Business / నేను / నా బిజినెస్ | old address, sends on | anyone | 7 (ask_everywhere, header_menu, in_app_guide, menu_picks +3) | AskodoxOneSetupHop app_router.dart:185 |
| `/updates` | Updates / అప్‌డేట్స్ | Orders agent (Me) | anyone (own data needs sign-in) | 6 (ask_everywhere, chat_pins, in_app_guide, money_home_pages +2) | UpdatesScreen app_router.dart:198 |
| `/profile` | Tools / టూల్స్ | old address, sends on | anyone | 10 (ask_everywhere, business_center_screen, chat_pins, header_menu +6) | redirect app_router.dart:203 |
| `/shopping` |  | old address, sends on | anyone | 0  | redirect app_router.dart:215 |
| `/me/setup` | Settings / సెట్టింగ్స్ | Menu | anyone (own data needs sign-in) | 1 (one_menu) | AskodoxOneSettingsScreen app_router.dart:216 |
| `/me/setup/help` | Help / సహాయం | Settings | anyone (own data needs sign-in) | 1 (one_settings_screen) | AskodoxSetupHelpScreen app_router.dart:217 |
| `/me/setup/shop` | My shop setup / నా షాప్ సెటప్ | Settings | anyone (own data needs sign-in) | 1 (one_settings_screen) | AskodoxSetupShopScreen app_router.dart:218 |
| `/message` | Notification / నోటిఫికేషన్ | inner page | anyone (own data needs sign-in) | 1 (notification_target) | AskodoxMessageScreen app_router.dart:220 |
| `/me/account` | Account & privacy / ఖాతా & ప్రైవసీ | Settings | anyone (own data needs sign-in) | 1 (header_menu) | ProfileScreen app_router.dart:223 |
| `/me/saved` | Saved / దాచినవి | Menu | anyone (own data needs sign-in) | 1 (one_menu) | AskodoxSavedScreen app_router.dart:224 |
| `/me/join-partner` | Become a driver / delivery partner / డ్రైవర్ / డెలివరీ పార్ట్‌నర్ అవ్వండి | Work agent (Me) | anyone (own data needs sign-in) | 2 (agent_pages, header_menu) | AskodoxJoinPartnerScreen app_router.dart:225 |
| `/watchlist` | History / చరిత్ర | inner page | anyone (own data needs sign-in) | 1 (header_menu) | WatchlistScreen app_router.dart:226 |
| `/alerts` |  | old address, sends on | anyone | 0  | redirect app_router.dart:227 |
| `/explore` |  | old address, sends on | anyone | 0  | redirect app_router.dart:228 |
| `/location` | Your location / మీ లొకేషన్ | inner page | anyone (own data needs sign-in) | 5 (askodox_primary_home_screen, header_menu, in_app_guide, one_settings_screen +1) | LocationSetupScreen app_router.dart:230 |
| `/nearby` |  | old address, sends on | anyone | 0  | redirect app_router.dart:234 |
| `/shop/:id` |  | old address, sends on | anyone | 1 (sponsored_ads_service) | redirect app_router.dart:237 |
| `/map/shop/:id` |  | old address, sends on | anyone | 0  | redirect app_router.dart:238 |
| `/nearby/product/:id` |  | old address, sends on | anyone | 0  | redirect app_router.dart:239 |
| `/alert/:id/map` |  | old address, sends on | anyone | 0  | redirect app_router.dart:240 |
| `/product/:id` | Item details / వస్తువు వివరాలు | inner page | anyone (own data needs sign-in) | 2 (product_card, sponsored_ads_service) | ProductDetailsScreen app_router.dart:242 |
| `/discover/:mode` |  | old address, sends on | anyone | 0  | redirect app_router.dart:247 |
| `/product-not-found` |  | NO in-app link | anyone (own data needs sign-in) | 0  | ProductNotFoundScreen app_router.dart:249 |
| `/settings/notifications` | Notifications / నోటిఫికేషన్లు | Settings | anyone (own data needs sign-in) | 6 (header_menu, in_app_guide, notice_screens, one_settings_screen +2) | NotificationSettingsScreen app_router.dart:252 |
| `/settings/diagnostics` |  | inner page | staff / testers | 1 (profile_screen) | AskodoxDeveloperDiagnosticsScreen app_router.dart:256 |
| `/companion/screen-guide` | Screen guide / స్క్రీన్ గైడ్ | NO in-app link | anyone (own data needs sign-in) | 0  | ScreenGuideScreen app_router.dart:259 |
| `/notification-preferences` |  | old address, sends on | anyone | 0  | redirect app_router.dart:261 |
| `/communications` |  | old address, sends on | anyone | 0  | redirect app_router.dart:264 |
| `notifications` |  | old address, sends on | anyone | 6 (one_settings_screen, phone_health, phone_health_screen, phone_os +2) | redirect app_router.dart:267 |
| `requests` |  | old address, sends on | anyone | 10 (command_center_api, command_center_screen, desk_settings_steps_screens, mobility_screen +6) | redirect app_router.dart:268 |
| `following` |  | old address, sends on | anyone | 3 (chat_shop_menu_card, shop_follow_screens, shop_rating_screens) | redirect app_router.dart:269 |
| `preferences` |  | old address, sends on | anyone | 0  | redirect app_router.dart:270 |
| `/deals` | Requests / రిక్వెస్ట్‌లు | inner page | anyone (own data needs sign-in) | 3 (business_automation_screen, my_roles_screen, universal_match_repository) | DealInboxScreen app_router.dart:273 |
| `/listings/mine` | My listings / నా లిస్టింగ్స్ | hidden | hidden (phase 2 off) | 5 (business_center_screen, header_menu, in_app_guide, my_roles_screen +1) | MyListingsScreen app_router.dart:278 |
| `/orders/mine` | My orders / నా ఆర్డర్లు | hidden | hidden (phase 2 off) | 3 (askodox_notifications, header_menu, my_roles_screen) | MyOrdersScreen app_router.dart:281 |
| `/orders/incoming` | Incoming orders / వచ్చిన ఆర్డర్లు | hidden | hidden (phase 2 off) | 5 (askodox_notifications, business_center_screen, header_menu, in_app_guide +1) | IncomingOrdersScreen app_router.dart:284 |
| `/opportunities` | Opportunities / అవకాశాలు | hidden | hidden (phase 2 off) | 3 (business_center_screen, my_roles_screen, profile_screen) | SellerOpportunitiesScreen app_router.dart:287 |
| `/business` | My Business / నా బిజినెస్ | hidden | hidden (phase 2 off) | 4 (header_menu, in_app_guide, my_roles_screen, profile_screen) | BusinessCenterScreen app_router.dart:290 |
| `/profile/roles` | My roles / నా పాత్రలు | hidden | hidden (phase 2 off) | 2 (in_app_guide, profile_screen) | MyRolesScreen app_router.dart:292 |
| `/business/promotions` | Promotions / ప్రమోషన్లు | hidden | hidden (phase 2 off) | 4 (biz_hub, business_center_screen, in_app_guide, profile_screen) | BusinessPromotionsScreen app_router.dart:293 |
| `/business/creations` | Creations / క్రియేషన్స్ | hidden | hidden (phase 2 off) | 3 (business_center_screen, in_app_guide, profile_screen) | BusinessCreationsScreen app_router.dart:294 |
| `/business/automation` | Automation / ఆటోమేషన్ | hidden | hidden (phase 2 off) | 4 (biz_hub, business_center_screen, in_app_guide, profile_screen) | BusinessAutomationScreen app_router.dart:296 |
| `/deal/:requestId` | Request / రిక్వెస్ట్ | inner page | anyone (own data needs sign-in) | 1 (deal_screens) | DealThreadScreen app_router.dart:300 |
| `/alert-simulator` |  | NO in-app link | staff / testers | 0  | AlertSimulatorScreen app_router.dart:308 |
| `/analytics/buyer` |  | old address, sends on | anyone | 0  | redirect app_router.dart:311 |
| `/analytics/privacy` |  | old address, sends on | anyone | 0  | redirect app_router.dart:312 |
| `/companion-performance` |  | NO in-app link | staff / testers | 0  | AskodoxCompanionPerformancePanel app_router.dart:314 |
| `/companion-lab` |  | inner page | staff / testers | 1 (companion_performance_panel) | AskodoxCompanionEngineLab app_router.dart:315 |
| `/privacy` | Privacy / ప్రైవసీ | inner page | anyone (own data needs sign-in) | 2 (data_notes, profile_screen) | PrivacyCenterScreen app_router.dart:317 |
| `/guide-session` | Getting to know you / మీ గురించి తెలుసుకోవడం | inner page | anyone (own data needs sign-in) | 1 (test_guide_screen) | AskodoxGuideSessionScreen app_router.dart:320 |
| `/phone-health` | Phone health / ఫోన్ ఆరోగ్యం | Settings | anyone (own data needs sign-in) | 2 (header_menu, one_settings_screen) | AskodoxPhoneHealthScreen app_router.dart:323 |
| `/glasses` | Glasses Mode / గ్లాసెస్ మోడ్ | Settings | anyone (own data needs sign-in) | 3 (creator_camera_screen, header_menu, one_settings_screen) | AskodoxGlassesScreen app_router.dart:325 |
| `/phone-os` | ASKODOX phone setup / ASKODOX phone setup | inner page | anyone (own data needs sign-in) | 1 (phone_os_screens) | AskodoxPhoneOsSetupScreen app_router.dart:327 |
| `/launcher` | ASKODOX home screen / ASKODOX home screen | inner page | anyone (own data needs sign-in) | 1 (app) | AskodoxLauncherScreen app_router.dart:328 |
| `/write-for-app` | Write for another app / వేరే app కి రాసి ఇవ్వడం | inner page | anyone (own data needs sign-in) | 1 (app) | AskodoxWriteForAppScreen app_router.dart:329 |
| `/test-guide` | Voice test guide / వాయిస్ టెస్ట్ గైడ్ | inner page | staff / testers | 2 (one_settings_screen, profile_screen) | AskodoxTestGuideScreen app_router.dart:331 |
| `/shopkeeper-talk` | Demo shop / డెమో షాప్ | inner page | staff / testers | 6 (ask_everywhere, chat_shop_menu_card, claude_test_button, desk_kiosk_screen +2) | AskodoxShopkeeperTalkScreen app_router.dart:333 |
| `/me/advisor-desk` | My seller desk / నా సెల్లర్ డెస్క్ | inner page | anyone (own data needs sign-in) | 1 (shopkeeper_talk_screen) | AskodoxAdvisorDeskScreen app_router.dart:338 |
| `/services/shop` | Recharge requests / రీఛార్జ్ రిక్వెస్ట్‌లు | Orders agent | anyone (own data needs sign-in) | 2 (agent_pages, header_menu) | AskodoxServiceShopScreen app_router.dart:340 |
| `/services/request/:id` | Recharge / bill request / రీఛార్జ్ / బిల్ రిక్వెస్ట్ | opened by server link / push / chat | anyone (own data needs sign-in) | 0  | AskodoxServiceRequestScreen app_router.dart:342 |
| `/me/ideas` | Ideas & suggestions / సలహాలు & సూచనలు | Settings | anyone (own data needs sign-in) | 3 (biz_hub, header_menu, one_settings_screen) | AskodoxIdeasScreen app_router.dart:345 |
| `/notices/new` | Send an offer / ఆఫర్ పంపండి | Marketing agent, both sides | anyone (own data needs sign-in) | 7 (agent_pages, askodox_primary_home_screen, header_menu, notice_screens +3) | AskodoxNoticeCreateScreen app_router.dart:348 |
| `/notice/:id` | Offer / ఆఫర్ | inner page | anyone (own data needs sign-in) | 2 (notice_screens, offer_home_card) | AskodoxNoticeViewScreen app_router.dart:355 |
| `/beta-feedback` | Report a problem / సమస్య చెప్పండి | account page + chat key: DUPLICATE M | anyone (own data needs sign-in) | 2 (in_app_guide, profile_screen) | BetaFeedbackScreen app_router.dart:358 |
| `/radio` | Radio / రేడియో | hidden | hidden (phase 2 off) | 2 (askodox_hub_icons, profile_screen) | TravelRadioScreen app_router.dart:360 |
| `/profile/memory` | What ASKODOX remembers / ASKODOX గుర్తుంచుకున్నవి | inner page | anyone (own data needs sign-in) | 3 (in_app_guide, my_roles_screen, profile_screen) | ProfileMemoryScreen app_router.dart:362 |
| `/me/ai-credits` | AI Credits / AI క్రెడిట్స్ | Settings | anyone (own data needs sign-in) | 7 (header_menu, notice_screens, one_settings_screen, own_pet +3) | AskodoxAiCreditsScreen app_router.dart:370 |
| `/videos/native` | Videos / వీడియోలు | hidden | hidden (phase 2 off) | 3 (business_creations_screen, in_app_guide, profile_screen) | NativeVideoScreen app_router.dart:372 |
| `/plans` | Plans / ప్లాన్లు | hidden | hidden (phase 2 off) | 2 (in_app_guide, profile_screen) | AskodoxPlansScreen app_router.dart:374 |
| `/verification` | Verification / వెరిఫికేషన్ | hidden | hidden (phase 2 off) | 2 (in_app_guide, profile_screen) | AskodoxKycScreen app_router.dart:375 |
| `/mobility` | Rides & parcels / రైడ్స్ & పార్సెల్స్ | hidden | hidden (phase 2 off) | 5 (askodox_primary_home_screen, header_menu, in_app_guide, mobility_draft +1) | MobilityScreen app_router.dart:377 |
| `/developer/feedback` |  | inner page | anyone (own data needs sign-in) | 1 (developer_settings_screen) | SubmittedFeedbackScreen app_router.dart:387 |
| `/admin/subscriptions` |  | old address, sends on | staff / testers | 0  | redirect app_router.dart:392 |
| `/admin/login` |  | old address, sends on | staff / testers | 3 (admin_screens, localized_admin_entry, route_guard) | redirect app_router.dart:397 |
| `/admin/command-center` |  | inner page | staff / testers | 1 (route_guard) | CommandCenterScreen app_router.dart:400 |
| `/admin/announcements` |  | NO in-app link | staff / testers | 0  | AnnouncementScreen app_router.dart:403 |
| `/admin/analytics` |  | inner page | staff / testers | 2 (admin_screens, localized_admin_entry) | AdminBusinessIntelligenceScreen app_router.dart:406 |
| `/admin/reports` |  | inner page | staff / testers | 2 (admin_screens, localized_admin_entry) | ReportBuilderScreen app_router.dart:409 |
| `/admin/${section.name}` |  | NO in-app link | staff / testers | 0  | LocalizedAdminSectionScreen app_router.dart:416 |
| `/me/payments` | Money / మనీ | NONE (chat key only) | anyone (own data needs sign-in) | 0  | AskodoxPaymentsHubScreen pos_routes.dart:97 |
| `/me/bills` | My bills / నా బిల్లులు | Money agent (Me) | anyone (own data needs sign-in) | 3 (money_home_pages, money_screens, payments_hub_screen) | AskodoxMyBillsStepsScreen pos_routes.dart:101 |
| `/group-buy` | Buy together / కలిసి కొనుగోలు | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxGroupBuyScreen pos_routes.dart:107 |
| `/me/returns` | My returns / నా రిటర్న్స్ | Money agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyReturnsScreen pos_routes.dart:111 |
| `/money` | My money / నా డబ్బు | Money agent, both sides (s.payments / b.payments) | anyone (own data needs sign-in) | 7 (agent_pages, menu_picks, money_home_screen, my_phone_payments_screen +3) | AskodoxMoneyScreen pos_routes.dart:114 |
| `/bills/:id` | Bill history / బిల్లుల హిస్టరీ | opened by server link / push / chat | anyone (own data needs sign-in) | 0  | AskodoxBillHistoryStepsScreen pos_routes.dart:118 |
| `/payment-voice` | Payment voice / పేమెంట్ వాయిస్ | inner page | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxPaymentVoiceScreen pos_routes.dart:122 |
| `/cart` | My cart / నా కార్ట్ | Orders agent (Me) | anyone (own data needs sign-in) | 3 (chat_shop_menu_card, money_home_pages, order_desk_steps_screen) | AskodoxCartStepsScreen pos_routes.dart:128 |
| `/me/due-reminders` | Due reminders / గడువు గుర్తులు | Money agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxDueRemindersScreen pos_routes.dart:129 |
| `/me/dues` | Coming up / కట్టాల్సినవి | Money agent (Me) | anyone (own data needs sign-in) | 3 (askodox_primary_home_screen, money_home_pages, payment_notice_screen) | AskodoxMyDuesRouteScreen pos_routes.dart:131 |
| `/me/payments/voice-start` |  | inner page | anyone (own data needs sign-in) | 2 (eye_bar, pay_voice_first_logic) | AskodoxPayVoiceFirstScreen pos_routes.dart:135 |
| `/me/payments/notice` | Notification / నోటిఫికేషన్ | NO in-app link | anyone (own data needs sign-in) | 0  | AskodoxPaymentNoticeScreen pos_routes.dart:140 |
| `/me/payments/phone` | My phone payments / నా ఫోన్ పేమెంట్లు | Settings | anyone (own data needs sign-in) | 9 (biz_hub, money_home_pages, money_screens, one_settings_screen +5) | AskodoxMyPhonePaymentsScreen pos_routes.dart:147 |
| `/me/payments/mail` | ASKODOX payment mail / ASKODOX payment mail | inner page | anyone (own data needs sign-in) | 2 (my_phone_payments_screen, picture_guide_screen) | AskodoxPayMailScreen pos_routes.dart:152 |
| `/me/payment-methods` | My payment methods / నా పేమెంట్ పద్ధతులు | shop setup / phone payments | anyone (own data needs sign-in) | 13 (bill_steps_screen, biz_hub, chat_calc_card, collect_steps_screens +9) | AskodoxPaymentMethodsStepsScreen pos_routes.dart:158 |
| `/me/payment-alerts` | Payment sound alerts / పేమెంట్ సౌండ్ అలర్ట్ | inner page | anyone (own data needs sign-in) | 2 (payment_methods_steps_screen, payments_hub_screen) | AskodoxMyPaymentAlertsScreen pos_routes.dart:161 |
| `/me/payment-alerts/:id` | Payment alerts / పేమెంట్ అలర్ట్స్ | inner page | anyone (own data needs sign-in) | 3 (biz_hub, my_payment_alerts_screen, payments_hub_screen) | AskodoxPosPaymentAlertsScreen pos_routes.dart:163 |
| `/me/payment-alerts/:id/:view` | Payment alerts — one part / పేమెంట్ అలర్ట్స్ — ఒక భాగం | inner page | anyone (own data needs sign-in) | 1 (pos_payment_alerts_screen) | AskodoxPosPaymentAlertsScreen pos_routes.dart:167 |
| `/order-desk` | Menu & order / మెనూ & ఆర్డర్ | inner page | anyone (own data needs sign-in) | 7 (askodox_primary_home_screen, chat_shop_menu_card, group_buy, notice_screens +3) | AskodoxOrderDeskStepsScreen pos_routes.dart:176 |
| `/order-desk/print` | Get it printed / ప్రింట్ చేయించు | inner page | anyone (own data needs sign-in) | 1 (print_logic) | AskodoxPrintOrderScreen pos_routes.dart:184 |
| `/order-desk/enter` | Order at a shop / table / షాప్ / టేబుల్ ఆర్డర్ | Orders agent (Me) | anyone (own data needs sign-in) | 4 (chat_shop_menu_card, money_home_pages, my_roles_screen, print_customer_screen) | AskodoxOrderCodeStepsScreen pos_routes.dart:188 |
| `/order-desk/track/:oid` | My order / నా ఆర్డర్ | inner page | anyone (own data needs sign-in) | 7 (cart_steps_screen, chat_order_live_card, chat_pins, order_code_steps_screen +3) | AskodoxOrderTrackStepsScreen pos_routes.dart:192 |
| `/order/track/:oid` |  | old address, sends on | anyone | 0  | redirect pos_routes.dart:195 |
| `/pos/:id/orders` |  | old address, sends on | shop people, by role + ticks | 0  | redirect pos_routes.dart:196 |
| `/desk/:id` | Incoming orders / వచ్చిన ఆర్డర్లు | Orders agent | shop people, by role + ticks | 10 (biz_hub, chat_pins, fast_bill_widgets, pos_counter_orders +6) | AskodoxOrdersStepsScreen pos_routes.dart:198 |
| `/desk/:id/menu` | Menu / మెనూ | merged into Items list (own button only for people without the list) | shop people, by role + ticks | 9 (bill_steps_screen, biz_hub, biz_menu_steps_screens, items_steps_screens +5) | AskodoxDeskMenuStepsScreen pos_routes.dart:201 |
| `/desk/:id/settings` | Order alerts / ఆర్డర్ అలర్ట్స్ | Settings > My shop setup | owner | 3 (biz_hub, order_steps_screens, pos_staff_steps_screens) | AskodoxDeskSettingsStepsScreen pos_routes.dart:209 |
| `/desk/:id/sales` | Sales / అమ్మకాలు | Money agent > Accounts | shop people, by role + ticks | 2 (biz_hub, order_steps_screens) | AskodoxSalesStepsScreen pos_routes.dart:212 |
| `/desk/:id/qr` | Shop / table QR / షాప్ / టేబుల్ QR | Shop agent > Things kept in the shop | owner | 2 (biz_hub, order_steps_screens) | AskodoxDeskQrStepsScreen pos_routes.dart:215 |
| `/catalog-video` |  | opened by server link / push / chat | anyone (own data needs sign-in) | 0  | AskodoxShopToolScreen pos_routes.dart:249 |
| `/catalog-site` |  | inner page | anyone (own data needs sign-in) | 1 (askodox_primary_home_screen) | AskodoxShopToolScreen pos_routes.dart:254 |
| `/pos` | Shop billing / షాప్ బిల్లింగ్ | old address, sends on | anyone | 4 (biz_hub, business_center_screen, pos_shop_tool_screen, profile_screen) | AskodoxOldShopPageHop pos_routes.dart:274 |
| `/pos/:id` | Shop dashboard / షాప్ డ్యాష్‌బోర్డ్ | old address, sends on | shop people, by role + ticks | 3 (camera_jobs_screen, notice_screens, pos_shop_tool_screen) | AskodoxOldShopPageHop pos_routes.dart:276 |
| `/pos/:id/collect` | Collect by UPI / UPI తో కట్టించుకోండి | Money agent > Collect | shop people, by role + ticks | 1 (pos_home_screen) | AskodoxCollectStepsScreen pos_routes.dart:279 |
| `/pos/:id/deliveries` | Send delivery / డెలివరీ పంపు | Orders agent | shop people, by role + ticks | 2 (biz_hub, skill_cards_orders) | AskodoxDeliveryJobsScreen pos_routes.dart:283 |
| `/me/deliveries` |  | Work agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyDeliveriesStepsScreen pos_routes.dart:286 |
| `/me/work` | I want work / నేను పని చేస్తా | Work agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyWorkStepsScreen pos_routes.dart:291 |
| `/pos/:id/team` | Workers & team / పని వాళ్ళు & టీమ్ | Staff agent | owner | 1 (biz_hub) | AskodoxTeamStepsScreen pos_routes.dart:294 |
| `/me/branches` | All my branches / నా అన్ని శాఖలు | Staff agent | owner | 1 (biz_hub) | AskodoxBranchesStepsScreen pos_routes.dart:299 |
| `/hire` | Hire a worker / పని వాళ్ళు కావాలి | Work agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxHireStepsScreen pos_routes.dart:302 |
| `/pos/:id/payment-alerts` | Payment alerts / పేమెంట్ అలర్ట్స్ | inner page | shop people, by role + ticks | 6 (biz_hub, my_phone_payments_screen, payment_notice_screen, pos_home_screen +2) | AskodoxPosPaymentAlertsScreen pos_routes.dart:307 |
| `/pos/:id/agents` | My team / నా టీమ్ | NONE (chat key only) | shop people, by role + ticks | 2 (biz_hub, pos_home_screen) | AskodoxAgentsStepsScreen pos_routes.dart:311 |
| `/pos/:id/agents/inbox` | Waiting for your OK / మీ OK కోసం | opened by server link / push / chat | shop people, by role + ticks | 0  | AskodoxAgentInboxScreen pos_routes.dart:313 |
| `/pos/:id/agents/log` | History / చరిత్ర | NO in-app link | shop people, by role + ticks | 0  | AskodoxAgentLogScreen pos_routes.dart:314 |
| `/pos/:id/agents/settings` | Team settings / టీమ్ సెట్టింగ్స్ | NO in-app link | shop people, by role + ticks | 0  | AskodoxAgentSettingsScreen pos_routes.dart:315 |
| `/pos/:id/agents/:agent` | Agent / Agent | inner page | shop people, by role + ticks | 1 (agents_steps_screens) | AskodoxAgentStepsScreen pos_routes.dart:317 |
| `/me/agent` | My helper / నా సహాయకుడు | hidden | hidden (phase 2 off) | 1 (profile_screen) | AskodoxBuyerAgentStepsScreen pos_routes.dart:320 |
| `/crm` | Business CRM / Business CRM | inner page | anyone (own data needs sign-in) | 2 (business_center_screen, profile_screen) | AskodoxShopChooserStepsScreen pos_routes.dart:325 |
| `/pos/:id/crm` | Enquiries / ఎంక్వైరీలు | Marketing agent | shop people, by role + ticks | 2 (biz_hub, pos_home_screen) | AskodoxEnquiriesStepsScreen pos_routes.dart:332 |
| `/pos/:id/crm/leads` | Enquiries / ఎంక్వైరీలు | NONE (chat words only) | shop people, by role + ticks | 0  | AskodoxEnquiriesStepsScreen pos_routes.dart:338 |
| `/pos/:id/crm/lead/:lid` | Enquiry / ఎంక్వైరీ వివరాలు | inner page | shop people, by role + ticks | 2 (crm_more_steps_screens, people_steps_screens) | AskodoxCrmLeadStepsScreen pos_routes.dart:343 |
| `/pos/:id/crm/complaint/:cid` | Complaint / Complaint | inner page | shop people, by role + ticks | 2 (crm_more_steps_screens, people_steps_screens) | AskodoxCrmComplaintStepsScreen pos_routes.dart:347 |
| `/pos/:id/crm/customer/:cid` | Customer history / Customer history | inner page | shop people, by role + ticks | 4 (account_steps_screens, crm_more_steps_screens, crm_steps_screens, people_steps_screens) | AskodoxCrmCustomerStepsScreen pos_routes.dart:350 |
| `/pos/:id/sale` | Counter bill / కౌంటర్ బిల్లు | Shop agent > Bills | shop people, by role + ticks | 6 (biz_hub, crm_steps_screens, invoice_steps_screens, people_steps_screens +2) | AskodoxPosSaleScreen pos_routes.dart:354 |
| `/pos/:id/items` | Stock & barcodes / స్టాక్ & బార్‌కోడ్ | merged into Items list (own button only for people without the list) | shop people, by role + ticks | 7 (biz_hub, biz_menu_steps_screens, pos_home_screen, pos_sale_screen +3) | AskodoxItemsStepsScreen pos_routes.dart:364 |
| `/pos/:id/listing-fill` | Item from photos / ఫోటోల నుంచి ఐటమ్ | inner page | shop people, by role + ticks | 1 (catalogue_steps_screen) | AskodoxListingFillScreen pos_routes.dart:367 |
| `/pos/:id/catalogue` | Ready list / రెడీ లిస్ట్ | inner page | shop people, by role + ticks | 2 (bulk_price_steps_screen, items_steps_screens) | AskodoxCatalogueStepsScreen pos_routes.dart:370 |
| `/pos/:id/item/:pid` | Item details / సరుకు వివరాలు | inner page | shop people, by role + ticks | 2 (biz_menu, items_steps_screens) | AskodoxItemDetailsStepsScreen pos_routes.dart:373 |
| `/pos/:id/returns` | Returns / రిటర్న్స్ | Orders agent | owner | 1 (camera_work_screen) | AskodoxShopReturnsScreen pos_routes.dart:377 |
| `/pos/:id/bargains` | Price asks / బేరాలు | Orders agent | owner | 0  | AskodoxShopBargainsScreen pos_routes.dart:381 |
| `/pos/:id/dues` | Baaki reminders / బాకీ గుర్తులు | from Dues | shop people, by role + ticks | 3 (dues_steps_screen, one_touch, pos_home_screen) | AskodoxDuesRemindersStepsScreen pos_routes.dart:384 |
| `/pos/:id/customers` | Customer list / కస్టమర్ల లిస్ట్ | Marketing agent | shop people, by role + ticks | 3 (biz_hub, pos_home_screen, skill_cards_marketing) | AskodoxCustomersStepsScreen pos_routes.dart:387 |
| `/pos/:id/customers/:cid` | Customer account / కస్టమర్ ఖాతా | inner page | shop people, by role + ticks | 2 (crm_more_steps_screens, people_steps_screens) | AskodoxCustomerAccountStepsScreen pos_routes.dart:390 |
| `/pos/:id/invoices` | Bills / బిల్లులు | Money agent > Collect (s.bills): DUPLICATE A | shop people, by role + ticks | 2 (camera_work_screen, pos_home_screen) | AskodoxInvoicesStepsScreen pos_routes.dart:394 |
| `/pos/:id/invoice/:iid` | Bill / బిల్లు | inner page | shop people, by role + ticks | 10 (crm_more_steps_screens, fast_bill_widgets, glance_steps_screens, invoice_steps_screens +6) | AskodoxInvoiceStepsScreen pos_routes.dart:397 |
| `/pos/:id/day` | Close the day / రోజు ముగింపు | Money agent > Accounts | shop people, by role + ticks | 4 (biz_hub, pos_home_screen, skill_cards, today_board_screen) | AskodoxDayStepsScreen pos_routes.dart:404 |
| `/pos/:id/print` | Print orders / ప్రింట్ ఆర్డర్లు | Shop agent > Things kept in the shop | shop people, by role + ticks | 1 (biz_hub) | AskodoxPrintSetupScreen pos_routes.dart:407 |
| `/pos/:id/link` | My shop link / నా షాప్ లింక్ | Marketing agent | owner | 7 (biz_hub, notice_screens, offer_home_card, one_touch +3) | AskodoxShopLinkStepsScreen pos_routes.dart:408 |
| `/pos/:id/automations` | ASKODOX noticed / ASKODOX గమనించింది | Manager agent | owner | 1 (one_touch) | AskodoxShopAutomationsScreen pos_routes.dart:411 |
| `/pos/:id/prices` | Change prices at once / ధరలు ఒకేసారి మార్చు | Shop agent > Items | shop people, by role + ticks | 2 (one_touch, skill_cards) | AskodoxBulkPriceStepsScreen pos_routes.dart:413 |
| `/me/family-list` | Family shopping list / ఇంటి షాపింగ్ లిస్ట్ | inner page | anyone (own data needs sign-in) | 2 (home_hub_screen, one_touch) | AskodoxFamilyListScreen pos_routes.dart:414 |
| `/brief` | Today / ఈ రోజు | inner page | anyone (own data needs sign-in) | 2 (morning_brief_screen, phone_os_screens) | AskodoxMorningBriefScreen pos_routes.dart:416 |
| `/meeting` | Today's meeting / ఈ రోజు Meeting | Manager agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxAgentsMeetingScreen pos_routes.dart:418 |
| `/reels/auto` | Auto reels / ఆటో రీల్స్ | Marketing agent, both sides | anyone (own data needs sign-in) | 4 (askodox_primary_home_screen, biz_hub, money_home_pages, reel_machine_screen) | AskodoxReelMachineScreen pos_routes.dart:421 |
| `/mentor` | ASKODOX Mentor / ASKODOX మెంటార్ | Manager agent (Me) | anyone (own data needs sign-in) | 3 (askodox_primary_home_screen, mentor_screen, money_home_pages) | AskodoxMentorScreen pos_routes.dart:428 |
| `/pos/:id/mentor` | ASKODOX Mentor / ASKODOX మెంటార్ | Manager agent | shop people, by role + ticks | 1 (biz_hub) | AskodoxMentorScreen pos_routes.dart:434 |
| `/skills` | My auto jobs / నా ఆటో పనులు | Manager agent (Me) | anyone (own data needs sign-in) | 2 (money_home_pages, skills_screens) | AskodoxMySkillsScreen pos_routes.dart:441 |
| `/skills/:id` | Skill / Skill | inner page | anyone (own data needs sign-in) | 1 (skills_screens) | AskodoxSkillScreen pos_routes.dart:442 |
| `/pos/:id/meeting` | Today's meeting / ఈ రోజు Meeting | Manager agent | shop people, by role + ticks | 2 (auto_setup_screen, biz_hub) | AskodoxAgentsMeetingScreen pos_routes.dart:443 |
| `/pos/:id/today` | Today board / ఈ రోజు బోర్డు | Manager agent | shop people, by role + ticks | 0  | AskodoxTodayBoardScreen pos_routes.dart:447 |
| `/pos/:id/brief` | Today in the shop / షాప్‌లో ఈ రోజు | Manager agent | owner | 1 (morning_brief_screen) | AskodoxMorningBriefScreen pos_routes.dart:450 |
| `/pos/:id/gst` | GST report / GST రిపోర్ట్ | Money agent > Accounts | shop people, by role + ticks | 3 (biz_hub, pos_home_screen, skill_cards_history) | AskodoxGstStepsScreen pos_routes.dart:453 |
| `/pos/:id/staff` | Staff & roles / సిబ్బంది & పాత్రలు | Staff agent | shop people, by role + ticks | 6 (biz_hub, camera_trial_logic, desk_settings_steps_screens, payment_sound_people +2) | AskodoxPosStaffStepsScreen pos_routes.dart:457 |
| `/weekly` | This week / ఈ వారం రిపోర్ట్ | inner page | anyone (own data needs sign-in) | 2 (explainer_cards, yield_screen) | AskodoxWeeklyReportScreen pos_routes.dart:461 |
| `/trend` | Rate trend / రేటు ట్రెండ్ | inner page | anyone (own data needs sign-in) | 1 (yield_screen) | AskodoxRateTrendScreen pos_routes.dart:462 |
| `/pos/:id/stock-setup` | Stock setup / స్టాక్ సెటప్ | inner page | shop people, by role + ticks | 1 (yield_screen) | AskodoxStockSetupScreen pos_routes.dart:463 |
| `/pos/:id/desk-phone` | ASKODOX Desk / ASKODOX డెస్క్ | Shop agent > Things kept in the shop | shop people, by role + ticks | 2 (auto_setup_screen, biz_hub) | AskodoxDeskKioskScreen pos_routes.dart:465 |
| `/pos/:id/camera` | Camera / కెమెరా | Camera agent (opens at once) | shop people, by role + ticks | 1 (unload_live) | AskodoxCameraOneScreen pos_routes.dart:467 |
| `/pos/:id/cameras` | Shop cameras · AI / షాప్ కెమెరాలు · AI | inner page | shop people, by role + ticks | 5 (biz_hub, camera_one_logic, camera_trial_logic, camera_trial_screen +1) | AskodoxShopCamerasScreen pos_routes.dart:468 |
| `/pos/:id/camera-eyes` | Camera eyes / కెమెరా కళ్ళు | inner page | shop people, by role + ticks | 8 (camera_ai_screen, camera_one_logic, camera_one_screen, camera_trial_logic +4) | AskodoxCameraEyesScreen pos_routes.dart:470 |
| `/pos/:id/camera-trial` | Camera trial / కెమెరా ట్రయల్ | inner page | shop people, by role + ticks | 1 (camera_one_screen) | AskodoxCameraTrialScreen pos_routes.dart:478 |
| `/pos/:id/camera-jobs` | Camera jobs / కెమెరా పనులు | inner page | shop people, by role + ticks | 3 (camera_jobs_screen, camera_one_screen, pos_home_screen) | AskodoxCameraJobsScreen pos_routes.dart:482 |
| `/pos/:id/unload-live` | Unloading, live / సరుకు దింపడం, లైవ్ | inner page | shop people, by role + ticks | 3 (camera_eyes_screen, camera_one_screen, yield_screen) | AskodoxUnloadLiveScreen pos_routes.dart:486 |
| `/pos/:id/camera-work` | Do it with the camera / కెమెరాతో పని | inner page | shop people, by role + ticks | 3 (camera_one_logic, camera_one_screen, pos_home_screen) | AskodoxCameraWorkScreen pos_routes.dart:493 |
| `/pos/:id/camera-ai` | Camera AI / కెమెరా AI | inner page | shop people, by role + ticks | 3 (camera_one_logic, camera_one_screen, pos_home_screen) | AskodoxCameraAiScreen pos_routes.dart:500 |
| `/pos/:id/camera-study` | Camera setup / కెమెరా సెటప్ | NONE (server links only) | shop people, by role + ticks | 1 (biz_hub) | AskodoxCameraStudyScreen pos_routes.dart:503 |
| `/pos/:id/live-stock` | Today's live stock / ఇవాళ లైవ్ స్టాక్ | inner page | shop people, by role + ticks | 2 (live_stock, yield_screen) | AskodoxLiveStockScreen pos_routes.dart:504 |
| `/pos/:id/plans` | Shop plans / షాప్ ప్లాన్‌లు | Settings > My shop setup | owner | 2 (ai_credits_screen, shop_plan_limit) | AskodoxShopPlansScreen pos_routes.dart:505 |
| `/pos/:id/yield` | Yield & rates / యీల్డ్ & రేట్లు | Shop agent > Buying | shop people, by role + ticks | 4 (biz_hub, camera_eyes_screen, closing_alert, unload_live) | AskodoxYieldScreen pos_routes.dart:507 |
| `/pos/:id/tables/watch` | Table watch / టేబుల్ వాచ్ | from Tables | shop people, by role + ticks | 1 (order_steps_screens) | AskodoxTableWatchScreen pos_routes.dart:510 |
| `/pos/:id/tables/report` | Table report / టేబుల్ రిపోర్ట్ | inner page | shop people, by role + ticks | 1 (table_watch_screen) | AskodoxTableReportScreen pos_routes.dart:514 |
| `/pos/:id/tables` | Tables / టేబుల్స్ | Shop agent > Tables | shop people, by role + ticks | 3 (biz_hub, pos_home_screen, table_watch_screen) | AskodoxTablesStepsScreen pos_routes.dart:517 |
| `/pos/:id/order/:oid` | Table order / టేబుల్ ఆర్డర్ | inner page | shop people, by role + ticks | 2 (order_steps_screens, table_watch_screen) | AskodoxTableOrderStepsScreen pos_routes.dart:520 |
| `/pos/:id/kitchen` | Kitchen (KOT) / వంటగది KOT | Shop agent > Tables | shop people, by role + ticks | 3 (biz_hub, order_steps_screens, pos_home_screen) | AskodoxKitchenStepsScreen pos_routes.dart:524 |
| `/pos/:id/suppliers` | Purchases / కొనుగోళ్లు | Shop agent > Buying | shop people, by role + ticks | 4 (biz_hub, pos_home_screen, purchase_steps_screen, skill_cards) | AskodoxSuppliersStepsScreen pos_routes.dart:527 |
| `/pos/:id/suppliers/:sid` | Supplier / సప్లయర్ | inner page | shop people, by role + ticks | 1 (order_steps_screens) | AskodoxSupplierAccountStepsScreen pos_routes.dart:530 |
| `/pos/:id/purchase/new` | Record a purchase bill / కొనుగోలు బిల్లు నమోదు | inner page | shop people, by role + ticks | 2 (camera_eyes_screen, order_steps_screens) | AskodoxPurchaseStepsScreen pos_routes.dart:534 |
| `/pos/:id/purchase-orders` | Purchase orders / కొనుగోలు ఆర్డర్లు | Shop agent > Buying | shop people, by role + ticks | 1 (order_steps_screens) | AskodoxPurchaseOrdersStepsScreen pos_routes.dart:538 |
| `/pos/:id/stock-report` | Expiry & stock value / ఎక్స్‌పైరీ & స్టాక్ విలువ | Shop agent > Items | shop people, by role + ticks | 2 (items_steps_screens, pos_home_screen) | AskodoxStockStepsScreen pos_routes.dart:541 |
| `/pos/:id/printer` | Printer / ప్రింటర్ | Settings > My shop setup | shop people, by role + ticks | 2 (biz_hub, pos_home_screen) | AskodoxPrinterStepsScreen pos_routes.dart:544 |
| `/pos/:id/advance` | Shop advance / షాప్ అడ్వాన్స్ | Money agent > Collect | shop people, by role + ticks | 1 (pos_home_screen) | AskodoxPosAdvanceSettingsScreen pos_routes.dart:547 |
| `/pos/:id/selfshop` | Self-shopping / సెల్ఫ్ షాపింగ్ | Settings > My shop setup | shop people, by role + ticks | 2 (biz_hub, pos_home_screen) | AskodoxSelfShopOwnerStepsScreen pos_routes.dart:549 |
| `/pos/:id/selfshop/:sid` | Exit check / ఎగ్జిట్ చెక్ | inner page | shop people, by role + ticks | 1 (selfshop_steps_screens) | AskodoxSelfShopCheckStepsScreen pos_routes.dart:552 |
| `/shop-scan` | Scan & shop / స్కాన్ చేసి కొనండి | hidden | hidden (phase 2 off) | 1 (profile_screen) | AskodoxShopScanStepsScreen pos_routes.dart:556 |
| `/me/shop-advances` | Shop advances / షాప్ అడ్వాన్సులు | Money agent (Me) | anyone (own data needs sign-in) | 4 (buyer_agent_steps_screen, money_home_pages, personal_finance_screen, profile_screen) | AskodoxMyShopAdvancesScreen pos_routes.dart:560 |
| `/biz/:id` | My business / నా బిజినెస్ | old address, sends on | shop people, by role + ticks | 1 (biz_hub) | AskodoxOldShopPageHop biz_routes.dart:29 |
| `/biz/:id/menu` | Menu & items / మెనూ & ఐటమ్స్ | Shop agent > Items | shop people, by role + ticks | 0  | AskodoxBizMenuStepsScreen biz_routes.dart:31 |
| `/biz/:id/menu/sort` | Sort with AI / AI తో సర్దు | Shop agent > Items | shop people, by role + ticks | 3 (biz_hub, biz_menu_steps_screens, desk_menu_steps_screens) | AskodoxBizMenuSortScreen biz_routes.dart:33 |
| `/biz/:id/menu/section/:name` | One section / ఒక విభాగం | inner page | shop people, by role + ticks | 1 (biz_menu_steps_screens) | AskodoxBizSectionStepsScreen biz_routes.dart:35 |
| `/biz/:id/menu/item/:pid` | One item / ఒక ఐటమ్ | inner page | shop people, by role + ticks | 2 (biz_menu_steps_screens, desk_menu_steps_screens) | AskodoxBizItemScreen biz_routes.dart:38 |
| `/biz/:id/money/cashbook` | Cashbook / క్యాష్‌బుక్ | Money agent > Accounts | shop people, by role + ticks | 1 (biz_hub) | AskodoxCashbookStepsScreen biz_routes.dart:41 |
| `/biz/:id/money/dues` | Dues / బాకీలు | Money agent > Collect | shop people, by role + ticks | 2 (biz_hub, skill_cards) | AskodoxDuesStepsScreen biz_routes.dart:45 |
| `/biz/:id/money/history` | Bill history / బిల్లుల చరిత్ర | Shop agent > Bills | shop people, by role + ticks | 3 (bill_steps_screen, biz_hub, day_steps_screen) | AskodoxBillHistoryStepsScreen biz_routes.dart:48 |
| `/biz/:id/reports` | Reports / రిపోర్ట్స్ | Money agent > Accounts | shop people, by role + ticks | 1 (biz_hub) | AskodoxReportsStepsScreen biz_routes.dart:51 |
| `/biz/:id/reports/day` | Day report / రోజు రిపోర్ట్ | opened by server link / push / chat | shop people, by role + ticks | 0  | AskodoxReportsStepsScreen biz_routes.dart:55 |
| `/biz/:id/reports/settings` | Night report / రాత్రి రిపోర్ట్ | Settings > My shop setup | owner | 2 (biz_hub, glance_steps_screens) | AskodoxReportSettingsStepsScreen biz_routes.dart:58 |
| `/biz/:id/staff` | Staff & attendance / సిబ్బంది & హాజరు | Staff agent | shop people, by role + ticks | 2 (money_home_pages, staff_steps_screens) | AskodoxBizStaffScreen biz_routes.dart:60 |
| `/biz/:id/staff/today` | Today's attendance / ఈ రోజు హాజరు | Staff agent | shop people, by role + ticks | 5 (biz_hub, biz_staff, checkin_steps_screen, skill_cards_staff +1) | AskodoxAttendanceStepsScreen biz_routes.dart:64 |
| `/biz/:id/staff/checkin` | Check in / out / హాజరు వేయి | Staff agent | shop people, by role + ticks | 4 (biz_hub, biz_staff, skill_cards, staff_steps_screens) | AskodoxCheckInStepsScreen biz_routes.dart:67 |
| `/biz/:id/staff/kiosk` | Shop phone attendance / షాప్ ఫోన్ హాజరు | Staff agent | shop people, by role + ticks | 3 (biz_staff, money_home_pages, staff_steps_screens) | AskodoxBizKioskScreen biz_routes.dart:69 |
| `/biz/:id/staff/person/:ref` | One staff member / ఒక సిబ్బంది | Staff agent | shop people, by role + ticks | 3 (biz_staff, skill_cards_staff, staff_steps_screens) | AskodoxStaffPersonStepsScreen biz_routes.dart:71 |
| `/biz/:id/staff/salary` | Salary & advance / జీతాలు & అడ్వాన్స్ | Staff agent | shop people, by role + ticks | 3 (biz_hub, biz_staff, skill_cards_staff) | AskodoxSalaryStepsScreen biz_routes.dart:74 |
| `/biz/:id/staff/split` | Split an order / ఆర్డర్ పంచు | Staff agent | shop people, by role + ticks | 1 (money_home_pages) | AskodoxOrderSplitScreen biz_routes.dart:78 |
| `/biz/:id/staff/tasks` | Tasks / పనులు | Staff agent | shop people, by role + ticks | 3 (biz_hub, biz_staff, order_split_screen) | AskodoxBizTasksScreen biz_routes.dart:80 |
| `/biz/:id/staff/setup` | Attendance setup / హాజరు సెటప్ | Settings > My shop setup | shop people, by role + ticks | 3 (biz_staff, money_home_pages, staff_steps_screens) | AskodoxAttSetupStepsScreen biz_routes.dart:82 |
| `/biz/:id/seats` | Seats & tickets / సీట్లు & టికెట్లు | Shop agent > Bookings & members | shop people, by role + ticks | 1 (biz_hub) | AskodoxSeatsOwnerScreen biz_routes.dart:86 |
| `/biz/:id/seats/gate` | Ticket check at the gate / గేట్ దగ్గర టికెట్ చెక్ | inner page | shop people, by role + ticks | 1 (seats_screens) | AskodoxGateCheckStepsScreen biz_routes.dart:88 |
| `/biz/:id/seats/repeat` | Daily shows in one go / రోజూ షోలు ఒకేసారి | inner page | shop people, by role + ticks | 1 (seats_screens) | AskodoxRepeatShowsStepsScreen biz_routes.dart:90 |
| `/biz/:id/seats/:show` | Sell seats / సీట్లు అమ్మండి | inner page | shop people, by role + ticks | 1 (seats_screens) | AskodoxSeatShowScreen biz_routes.dart:92 |
| `/biz/:id/bookings` | Bookings / బుకింగ్స్ | Shop agent > Bookings & members | shop people, by role + ticks | 1 (biz_hub) | AskodoxBookingStepsScreen biz_routes.dart:95 |
| `/biz/:id/jobs` | Job cards / జాబ్ కార్డ్స్ | Shop agent > Bookings & members | shop people, by role + ticks | 1 (biz_hub) | AskodoxJobStepsScreen biz_routes.dart:98 |
| `/biz/:id/jobs/:job` | A service job / ఒక సర్వీస్ పని | inner page | shop people, by role + ticks | 1 (work_steps_screens) | AskodoxShopServiceJobScreen biz_routes.dart:102 |
| `/biz/:id/size-charts` | Size charts / సైజు చార్ట్‌లు | inner page | shop people, by role + ticks | 2 (biz_menu_steps_screens, work_steps_screens) | AskodoxSizeChartsScreen biz_routes.dart:104 |
| `/biz/:id/exchange` | Old item exchange / పాత వస్తువు మార్పిడి | inner page | shop people, by role + ticks | 2 (biz_menu_steps_screens, work_steps_screens) | AskodoxShopExchangeScreen biz_routes.dart:105 |
| `/biz/:id/members` | Members & attendance / సభ్యులు & హాజరు | Shop agent > Bookings & members | shop people, by role + ticks | 1 (biz_hub) | AskodoxMembersScreen biz_routes.dart:107 |
| `/biz/:id/op` | OP & doctors / OP & డాక్టర్లు | Shop agent > Hospital | shop people, by role + ticks | 1 (biz_hub) | AskodoxOpDeskScreen biz_routes.dart:110 |
| `/biz/:id/op/kiosk` | Entrance tab / ఎంట్రన్స్ టాబ్ | Shop agent > Hospital | shop people, by role + ticks | 2 (biz_hub, hospital_screens) | AskodoxHospitalOpScreen biz_routes.dart:111 |
| `/biz/:id/op/token/:token` | Patient & prescription / పేషెంట్ & ప్రిస్క్రిప్షన్ | inner page | shop people, by role + ticks | 1 (hospital_screens) | AskodoxDoctorTokenScreen biz_routes.dart:113 |
| `/biz/:id/pharmacy` | Pharmacy prescriptions / మెడికల్ షాప్ ప్రిస్క్రిప్షన్లు | Shop agent > Hospital | shop people, by role + ticks | 2 (biz_hub, hospital_screens) | AskodoxPharmacyScreen biz_routes.dart:115 |
| `/biz/:id/rx` | Prescription photos / ప్రిస్క్రిప్షన్ ఫోటోలు | Shop agent > Hospital | shop people, by role + ticks | 1 (biz_hub) | AskodoxShopRxScreen biz_routes.dart:117 |
| `/biz/:id/follow-ups` | Follow-up plans / ఫాలో-అప్ ప్లాన్‌లు | Shop agent > Bookings & members | shop people, by role + ticks | 1 (biz_hub) | AskodoxFollowUpBoardScreen biz_routes.dart:118 |
| `/biz/:id/members/attendance` | Today's attendance / ఈ రోజు హాజరు | inner page | shop people, by role + ticks | 1 (memberships_screens) | AskodoxMembersAttendanceScreen biz_routes.dart:120 |
| `/biz/:id/members/report` | Members: this month / సభ్యులు: ఈ నెల | inner page | shop people, by role + ticks | 1 (memberships_screens) | AskodoxMembersReportScreen biz_routes.dart:123 |
| `/biz/:id/school` | Classes & attendance / క్లాసులు & హాజరు | Shop agent > Bookings & members | shop people, by role + ticks | 1 (biz_hub) | AskodoxSchoolScreen biz_routes.dart:126 |
| `/biz/:id/monthly` | Monthly members / నెలవారీ సభ్యులు | Shop agent > Bookings & members | shop people, by role + ticks | 1 (biz_hub) | AskodoxMonthlyStepsScreen biz_routes.dart:128 |
| `/biz/:id/:group` | Business group / బిజినెస్ విభాగం | old address, sends on | shop people, by role + ticks | 1 (biz_hub) | AskodoxOldShopPageHop biz_routes.dart:131 |
| `/me/following` | Shops I follow / నేను ఫాలో చేస్తున్న షాప్‌లు | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxFollowingShopsScreen shop_follow_routes.dart:49 |
| `/shops/directory` | Shops near me / దగ్గర షాపులు | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxShopsDirectoryScreen shop_follow_routes.dart:53 |
| `/me/prescriptions/new` | Send a prescription / ప్రిస్క్రిప్షన్ పంపండి | Orders agent (Me) | anyone (own data needs sign-in) | 1 (rx_screens) | AskodoxRxAskScreen shop_follow_routes.dart:55 |
| `/me/prescriptions` | My prescriptions / నా ప్రిస్క్రిప్షన్లు | Orders agent (Me) | anyone (own data needs sign-in) | 2 (money_home_pages, rx_screens) | AskodoxMyRxScreen shop_follow_routes.dart:56 |
| `/posts` | Buy / rent near me / దగ్గర్లో కొను / అద్దె | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxPostsBrowseScreen shop_follow_routes.dart:57 |
| `/posts/new` | Post it / పోస్ట్ చేయండి | inner page | anyone (own data needs sign-in) | 1 (posts_screens) | AskodoxPostNewScreen shop_follow_routes.dart:58 |
| `/posts/mine` | My posts / నా పోస్ట్‌లు | inner page | anyone (own data needs sign-in) | 2 (money_home_pages, posts_screens) | AskodoxMyPostsScreen shop_follow_routes.dart:59 |
| `/posts/:id` | A post / ఒక పోస్ట్ | inner page | anyone (own data needs sign-in) | 1 (posts_screens) | AskodoxPostScreen shop_follow_routes.dart:60 |
| `/posts/:id/talk/:thread` | Messages / మెసేజ్‌లు | inner page | anyone (own data needs sign-in) | 1 (posts_screens) | AskodoxPostTalkScreen shop_follow_routes.dart:62 |
| `/shops/:id` | Shop page / షాప్ పేజీ | Marketing agent | anyone (own data needs sign-in) | 11 (biz_hub, chat_shop_menu_card, directory_screen, main +7) | AskodoxShopPageScreen shop_follow_routes.dart:66 |
| `/shops/:id/book` | Book / బుక్ చేయండి | inner page | anyone (own data needs sign-in) | 1 (shop_rating_screens) | AskodoxShopBookScreen shop_follow_routes.dart:69 |
| `/shops/:id/shows` | Shows & trips / షోలు & ట్రిప్పులు | opened by server link / push / chat | anyone (own data needs sign-in) | 0  | AskodoxPublicShowsScreen shop_follow_routes.dart:71 |
| `/shops/:id/shows/:show` | Pick seats / సీట్లు ఎంచుకోండి | inner page | anyone (own data needs sign-in) | 2 (seats_screens, ticket_steps_screens) | AskodoxSeatShowScreen shop_follow_routes.dart:73 |
| `/me/tickets` | My tickets / నా టికెట్లు | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyTicketsScreen shop_follow_routes.dart:76 |
| `/shows/near` | Shows near me / దగ్గర షోలు | NONE (from a show page) | anyone (own data needs sign-in) | 1 (seats_screens) | AskodoxShowsNearStepsScreen shop_follow_routes.dart:77 |
| `/me/bookings` | My bookings / నా బుకింగ్స్ | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyWorkScreen shop_follow_routes.dart:78 |
| `/me/jobs` | My jobs / నా జాబ్స్ | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyWorkScreen shop_follow_routes.dart:79 |
| `/shops/:id/service` | Send work to the shop / షాపుకి పని పంపండి | inner page | anyone (own data needs sign-in) | 1 (shop_rating_screens) | AskodoxServiceAskStepsScreen shop_follow_routes.dart:82 |
| `/me/service-orders` | My work at shops / నా పనులు (షాపుల్లో) | NONE (push / after asking) | anyone (own data needs sign-in) | 1 (service_steps_screens) | AskodoxMyServiceOrdersScreen shop_follow_routes.dart:85 |
| `/me/ondc-orders` | My ONDC orders / నా ONDC ఆర్డర్లు | NONE (push / after ordering) | anyone (own data needs sign-in) | 1 (ondc_order_sheet) | AskodoxOndcOrdersScreen shop_follow_routes.dart:87 |
| `/me/measurements` | My measurements / నా కొలతలు | Me agent | anyone (own data needs sign-in) | 3 (money_home_pages, service_steps_screens, shop_extras_screens) | AskodoxMeasurementsScreen shop_follow_routes.dart:88 |
| `/shops/:id/products/:pid/size` | My size / నా సైజు | inner page | anyone (own data needs sign-in) | 1 (shop_extras_screens) | AskodoxBuyerSizeScreen shop_follow_routes.dart:90 |
| `/shops/:id/compare` | Compare items / పోల్చి చూడండి | inner page | anyone (own data needs sign-in) | 1 (shop_rating_screens) | AskodoxCompareScreen shop_follow_routes.dart:94 |
| `/shops/:id/exchange` | Exchange your old item / పాతది ఇచ్చి కొత్తది | inner page | anyone (own data needs sign-in) | 2 (shop_extras_screens, shop_rating_screens) | AskodoxExchangeAskScreen shop_follow_routes.dart:97 |
| `/me/exchange` | My exchanges / నా మార్పిడులు | NONE (push / after asking) | anyone (own data needs sign-in) | 1 (shop_extras_screens) | AskodoxMyExchangesScreen shop_follow_routes.dart:98 |
| `/me/monthly` | My monthly plans / నా నెలవారీ | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyWorkScreen shop_follow_routes.dart:99 |
| `/me/memberships` | My memberships / నా సభ్యత్వాలు | Orders agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxMyMembershipsScreen shop_follow_routes.dart:100 |
| `/me/health-history` | My treatment history / నా ట్రీట్మెంట్ హిస్టరీ | Me agent | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxHealthHistoryScreen shop_follow_routes.dart:102 |
| `/hospital/:id` | OP token / OP టోకెన్ | NO in-app link | anyone (own data needs sign-in) | 0  | AskodoxHospitalOpScreen shop_follow_routes.dart:103 |
| `/me/follow-ups` | My follow-ups / నా ఫాలో-అప్ | Orders agent (Me) | anyone (own data needs sign-in) | 2 (hospital_screens, money_home_pages) | AskodoxMyFollowUpsScreen shop_follow_routes.dart:104 |
| `/me/vault` | Bills & warranty / బిల్స్ & వారంటీ | Money agent (Me) | anyone (own data needs sign-in) | 4 (explainer_cards, home_hub_screen, money_home_pages, vault_screen) | AskodoxVaultScreen shop_follow_routes.dart:106 |
| `/me/creator-camera` | Creator Camera / క్రియేటర్ కెమెరా | Camera agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxCreatorCameraScreen shop_follow_routes.dart:108 |
| `/me/buddy` | My talking friend / నా బొమ్మ | Me agent | anyone (own data needs sign-in) | 4 (buddy_corner, buddy_screen, money_home_pages, profile_screen) | AskodoxBuddyScreen shop_follow_routes.dart:111 |
| `/me/guide-help` | Learn ASKODOX / నేర్చుకోండి | Settings | anyone (own data needs sign-in) | 5 (ask_everywhere, guide_help_screen, header_menu, one_settings_screen +1) | AskodoxGuideHelpScreen shop_follow_routes.dart:114 |
| `/me/practice` | Practice / ప్రాక్టీస్ | inner page | anyone (own data needs sign-in) | 2 (eye_bar, guide_help_screen) | AskodoxPracticeScreen shop_follow_routes.dart:116 |
| `/me/theme` |  | Settings | anyone (own data needs sign-in) | 0  | AskodoxThemeScreen shop_follow_routes.dart:118 |
| `/me/theme/:set` |  | chat key | anyone (own data needs sign-in) | 0  | AskodoxThemeScreen shop_follow_routes.dart:119 |
| `/me/guide/phone-settings` | Phone settings in pictures / ఫోన్ సెట్టింగ్స్ బొమ్మలతో | inner page | anyone (own data needs sign-in) | 1 (guide_help_screen) | AskodoxPictureGuideScreen shop_follow_routes.dart:120 |
| `/me/guide/gmail-app` | Gmail notifications in pictures / Gmail నోటిఫికేషన్ బొమ్మలతో | inner page | anyone (own data needs sign-in) | 2 (guide_help_screen, my_phone_payments_screen) | AskodoxPictureGuideScreen shop_follow_routes.dart:123 |
| `/me/guide/gmail-forward` | Gmail forwarding in pictures / Gmail ఫార్వర్డింగ్ బొమ్మలతో | inner page | anyone (own data needs sign-in) | 1 (paymail_screen) | AskodoxPictureGuideScreen shop_follow_routes.dart:128 |
| `/me/camera-ai` | Camera AI / కెమెరా AI | Camera agent (Me) | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxCameraAiScreen shop_follow_routes.dart:139 |
| `/me/auto-setup` | Shop setup / షాప్ సెటప్ | first shop card, chat key | anyone (own data needs sign-in) | 3 (ask_everywhere, shop_setup_card, skills_screens) | AskodoxAutoSetupScreen shop_follow_routes.dart:141 |
| `/me/interview` | About you / మీ గురించి | inner page | anyone (own data needs sign-in) | 3 (about_you_interview, ask_everywhere, onboarding_screen) | AskodoxSignupInterviewScreen shop_follow_routes.dart:143 |
| `/me/cash-count` | Cash count / క్యాష్ లెక్క | REMOVED route, code kept | removed | 0  | AskodoxCashCountScreen shop_follow_routes.dart:144 |
| `/me/note-check` | Note check / నోటు చెక్ | REMOVED route, code kept | removed | 1 (cash_count_screen) | AskodoxNoteCheckScreen shop_follow_routes.dart:145 |
| `/me/product-check` | Product check / వస్తువు చెక్ | NONE (chat key only) | anyone (own data needs sign-in) | 0  | AskodoxProductCheckScreen shop_follow_routes.dart:147 |
| `/learn/money` | Money study / డబ్బు చదువు | Me agent | anyone (own data needs sign-in) | 3 (finance_item_screen, money_home_pages, money_study_screen) | AskodoxMoneyStudyScreen shop_follow_routes.dart:152 |
| `/learn/agents` | Agents study / ఏజెంట్ల చదువు | Manager agent | anyone (own data needs sign-in) | 2 (biz_hub, money_study_screen) | AskodoxMoneyStudyScreen shop_follow_routes.dart:154 |
| `/rights` | Rights help / హక్కుల సహాయం | Me agent | anyone (own data needs sign-in) | 1 (money_home_pages) | AskodoxRightsHelpScreen shop_follow_routes.dart:156 |
| `/face-talk` | Face to face / ఫేస్ టు ఫేస్ | inner page | anyone (own data needs sign-in) | 1 (askodox_primary_home_screen) | AskodoxFaceTalkScreen shop_follow_routes.dart:160 |
| `/ask-links` | AI links / AI లింక్స్ | inner page | anyone (own data needs sign-in) | 1 (askodox_primary_home_screen) | AskodoxAskLinksScreen shop_follow_routes.dart:162 |
| `/me/tell-business` | Tell about my business / నా బిజినెస్ చెప్పండి | Me agent | anyone (own data needs sign-in) | 2 (ask_everywhere, money_home_pages) | AskodoxBusinessStoryScreen shop_follow_routes.dart:164 |
| `/me/solutions` | Problem → solution / సమస్య → పరిష్కారం | Me agent | anyone (own data needs sign-in) | 2 (business_story, money_home_pages) | AskodoxExplainersScreen shop_follow_routes.dart:165 |
| `/me/home` | My home / నా ఇల్లు | Me agent | anyone (own data needs sign-in) | 2 (explainer_cards, money_home_pages) | AskodoxHomeHubScreen shop_follow_routes.dart:166 |
| `/me/kitchen` | Kitchen stock / వంటగది స్టాక్ | Me agent | anyone (own data needs sign-in) | 2 (home_hub_screen, money_home_pages) | AskodoxKitchenScreen shop_follow_routes.dart:168 |
| `/finance/:id` | Finance offer / ఫైనాన్స్ ఆఫర్ | inner page | anyone (own data needs sign-in) | 1 (askodox_primary_home_screen) | AskodoxFinanceItemScreen shop_follow_routes.dart:170 |
| `/try-on` | Try it / ట్రై చేసి చూడు | inner page | anyone (own data needs sign-in) | 2 (askodox_primary_home_screen, order_desk_steps_screen) | AskodoxTryOnScreen shop_follow_routes.dart:173 |
| `/shops/:id/post` | Today's post / ఈ రోజు పోస్ట్ | Marketing agent | owner | 3 (biz_hub, shop_follow_screens, shop_rating_screens) | AskodoxShopPostScreen shop_follow_routes.dart:179 |
| `/me/shop-feed` | Shop updates / షాప్ అప్‌డేట్స్ | Orders agent (Me) | anyone (own data needs sign-in) | 2 (money_home_pages, shop_follow_screens) | AskodoxShopFeedScreen shop_follow_routes.dart:181 |
| `/me/business` | My business / నా బిజినెస్ | Menu > Add a shop (form) | anyone (own data needs sign-in) | 5 (ask_everywhere, header_menu, money_home_screen, one_menu +1) | AskodoxMyBusinessScreen shop_follow_routes.dart:185 |
| `/me/business/:id/profile` | Business details / బిజినెస్ వివరాలు | Settings > My shop setup | owner | 3 (biz_hub, header_menu, notice_screens) | AskodoxBusinessProfileScreen shop_follow_routes.dart:190 |
| `/me/business/:id/bill` | Bill / బిల్లు | Shop agent > Bills | anyone (own data needs sign-in) | 2 (biz_hub, payments_hub_screen) | AskodoxBillStepsScreen shop_follow_routes.dart:195 |
| `/tools` | Smart Tools / స్మార్ట్ టూల్స్ | inner page | anyone (own data needs sign-in) | 1 (profile_screen) | AskodoxSmartToolsHubScreen smart_tools_routes.dart:20 |
| `/tools/level` | Level / లెవెల్ | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxLevelScreen smart_tools_routes.dart:21 |
| `/tools/compass` | Compass / దిక్సూచి | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxCompassScreen smart_tools_routes.dart:22 |
| `/tools/measure-photo` | Measure from a photo / ఫోటోతో కొలత | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxPhotoMeasureScreen smart_tools_routes.dart:23 |
| `/tools/count` | Count from a photo / ఫోటోతో లెక్క | inner page | anyone (own data needs sign-in) | 3 (item_details_steps_screen, selfshop_steps_screens, smart_tool_catalog) | AskodoxPhotoCountScreen smart_tools_routes.dart:25 |
| `/tools/protractor` | Protractor / ప్రొట్రాక్టర్ | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxProtractorScreen smart_tools_routes.dart:31 |
| `/tools/magnifier` | Magnifier / మాగ్నిఫైయర్ | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxMagnifierScreen smart_tools_routes.dart:32 |
| `/tools/light` | Light meter / వెలుతురు కొలత | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxLightMeterScreen smart_tools_routes.dart:33 |
| `/tools/sound` | Sound level / శబ్ద స్థాయి | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxSoundMeterScreen smart_tools_routes.dart:34 |
| `/tools/vehicle-report` | Vehicle report / వాహన రిపోర్ట్ | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxVehicleReportScreen smart_tools_routes.dart:35 |
| `/tools/inspect` | AI photo inspection / AI ఫోటో పరిశీలన | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxInspectionScreen smart_tools_routes.dart:37 |
| `/tools/calc/:id` | Calculator / లెక్కల టూల్ | NO in-app link | anyone (own data needs sign-in) | 0  | AskodoxLoadPlannerScreen smart_tools_routes.dart:40 |
| `/me/finance` | Personal Finance / Personal Finance (నా డబ్బు) | hidden | hidden (phase 2 off) | 2 (profile_screen, smart_tools_hub_screen) | AskodoxPersonalFinanceScreen smart_tools_routes.dart:47 |
| `/intel/tax` | Income tax estimate / ఆదాయపు పన్ను అంచనా | hidden | hidden (phase 2 off) | 3 (personal_finance_screen, profile_screen, smart_tool_catalog) | AskodoxIncomeTaxScreen smart_tools_routes.dart:48 |
| `/intel/gst` | GST tool / జీఎస్టీ టూల్ | inner page | anyone (own data needs sign-in) | 2 (personal_finance_screen, smart_tool_catalog) | AskodoxGstScreen smart_tools_routes.dart:49 |
| `/intel/fraud` | Scam checklists / మోసాల చెక్‌లిస్టులు | inner page | anyone (own data needs sign-in) | 2 (personal_finance_screen, smart_tool_catalog) | AskodoxFraudListScreen smart_tools_routes.dart:50 |
| `/intel/fraud/:id` | Scam checklist / మోసాల చెక్‌లిస్ట్ | inner page | anyone (own data needs sign-in) | 1 (intelligence_screens) | AskodoxFraudDetailScreen smart_tools_routes.dart:52 |
| `/intel/tricks` | Smart Tricks / స్మార్ట్ ట్రిక్స్ | inner page | anyone (own data needs sign-in) | 2 (personal_finance_screen, smart_tool_catalog) | AskodoxSmartTricksScreen smart_tools_routes.dart:55 |
| `/devices` | My devices / నా పరికరాలు | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxDevicesScreen smart_tools_routes.dart:58 |
| `/devices/add` | Add a device / పరికరం చేర్చు | inner page | anyone (own data needs sign-in) | 2 (device_screens, smart_tool_catalog) | AskodoxAddDeviceScreen smart_tools_routes.dart:59 |
| `/devices/compatibility` | Which devices work / ఏ పరికరాలు పనిచేస్తాయి | inner page | anyone (own data needs sign-in) | 1 (device_screens) | AskodoxDeviceCompatibilityScreen smart_tools_routes.dart:60 |
| `/devices/live` | Live reading / లైవ్ రీడింగ్ | inner page | anyone (own data needs sign-in) | 1 (device_screens) | AskodoxDeviceLiveScreen smart_tools_routes.dart:62 |
| `/ptt` | Push-to-talk / వాకీ-టాకీ | inner page | anyone (own data needs sign-in) | 1 (smart_tool_catalog) | AskodoxPttHomeScreen smart_tools_routes.dart:68 |
| `/ptt/:id` | Talk / మాట్లాడండి | inner page | anyone (own data needs sign-in) | 1 (ptt_screens) | AskodoxPttChannelScreen smart_tools_routes.dart:70 |
| `/talk` | Talk / చర్చ | hidden | hidden (phase 2 off) | 1 (askodox_hub_icons) | AskodoxTalkScreen talk_routes.dart:8 |
| `/talk/:id` | Discussion / చర్చ | hidden | hidden (phase 2 off) | 1 (talk_screens) | AskodoxTalkRoomScreen talk_routes.dart:10 |
