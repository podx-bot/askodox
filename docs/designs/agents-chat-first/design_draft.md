# ASKODOX: 7 agents, every page a skill, every job in the chat (owner 2026-12-21 / 22)

Status: DRAFT 1 (Elephant). Goldfish review pending. Code follows this file; the binding section is the last
"Decisions after review" section once it exists.

## 0. The owner's words (Telugu, summarised in English)

- "Remove the pages. Keep chat room, history, payment. Whatever the person says, that page's flow opens INSIDE the
  chat." Shown as mockups 2026-12-21 (seller join in 7 chat screens, royal teal + gold).
- "Few high-end agents, many skills; one agent looks after a group of skills."  Agreed: 7 agents + 1 manager.
- "Merge duplicates, remove unrelated pages." Checked in code: only 8 classes are truly unused, almost no true
  duplicates (sheet https://claude.ai/artifact/SCCGh6heoXBxq7dJNpZ7dq, column వాడకం).
- "Everyone who joins (200 kits, or a kind we do not have) gets the whole kit made, info taken, catalogue and products
  uploaded, automatically, watched by an agent, not by an admin every day."
- "By voice OR by showing a camera (IP / CCTV / phone), ASKODOX understands what it sees, asks 'is this what you want
  me to watch?', then reads and works."
- "Orders from outside (web, Swiggy / Zomato style connectors, ONDC) come INTO ASKODOX; the user never leaves."
- "Automation and speed are the most important."
- "Change the whole app to the Command Center colours (teal + gold)."
- "Every flow A to Z, start to end, nothing missed, understand the user, show when needed, small app size, neat
  colours and letters. Demo-test everything and show me the demo tests as images. 'Not phone tested' must never be a
  sentence again."

## 1. What already exists (do NOT rebuild)

| Piece | Where | Used as |
|---|---|---|
| 7 shop role agents (owner / sales / support / finance / inventory / hr / tax) with facts + safe / sensitive actions + approvals | `backend/app/services/pos_agents.py`, `/pos/:id/agents*` | the shop-side brains of agents 1-3 |
| Chat page catalogue (key, route, names, meaning line) the AI picks from | `backend/app/services/chat_actions.py` `CATALOG` | the SKILL REGISTRY seed (every row = one skill) |
| AI-chosen in-chat cards (`chat_card`) + gates | `backend/app/services/ai_choice.py` `CHAT_CARDS`, app `_aiCardTurn` in `askodox_primary_home_screen.dart` | the card protocol: a new card = one value + one `_card*` function |
| Skill Engine (recipe / code tool / new Business Kit row, judge publishes) | `skill_engine.py`, `skill_sandbox.py` | missing tools and unknown kinds of business |
| Business Kit 23 x 200 + `seed_missing` | `business_kit.py` | kit per joiner |
| Sign-up interview (minimum items, problems -> pages, shop_qa, lessons shared) | `signup_interview.py`, `interview_lessons.py` | the JOIN flow brain |
| Catalogue in: video, shelf photo, barcode master, menu photo, website, words | `pos_menu_video.py`, `pos_menu_photo.py`, `product_master.py`, `pos_site_import.py`, `pos_menu_voice.py` | catalogue skills |
| Camera eyes (DVR / ONVIF / RTSP / phone / old phones), AI place guess, trial, counter camera | `lib/features/camera_eyes/`, `camera_eyes.py`, `camera_trial.py` | camera agent |
| Shop link pages + orders without the app, ONDC buyer (off), staff seller calls, nothing-found card | `shop_links.py`, `ondc/`, `staff_calls.py` | order agent |
| Demo world: every kit by HTTP, load, the real app on 20 emulator profiles with screenshots | `tool/demo_world/`, `.github/workflows/demo-world.yml` | demo testing (section 9) |
| Theme tokens light / dark + adapt | `lib/config/theme/askodox_look.dart` | colour change (section 7) |

The plan is to JOIN these, not to write a second copy of any of them.

## 2. The 7 agents + manager

Agent = a group of skills with ONE owner of the outcome. It is not a new model call per message: the routing AI
already picks a `chat_actions` key; the key now also names its agent. An agent adds (a) its facts block for the
prompt, (b) its cards, (c) its watch-list (what must be finished), (d) its full-screen exceptions.

| # | Agent | Skills (examples; full list = sheet) | Shop brains reused |
|---|---|---|---|
| 1 | షాప్ / Shop | bill, items, stock, prices, catalogue in (video / photo / barcode / site / words), menu, tables, kitchen, printer, branches, bookings, job cards, members, seats, school, hospital | sales, inventory, owner |
| 2 | డబ్బు / Money | payment voice, dues + reminders, cashbook, GST, tax estimate, recharge / bills, AI credits, plans, money study, vault | finance, tax |
| 3 | స్టాఫ్ & జాబ్స్ / Staff & jobs | attendance, salary, tasks, hire, workforce cards, my work, check-in | hr |
| 4 | ఆర్డర్ & డెలివరీ / Orders & delivery | buy in chat, cart across shops, ONDC, outside connectors (Swiggy / Zomato / Zepto, section 6), shop link orders, delivery dispatch, rides, returns, price talk, group buy | support |
| 5 | కెమెరా / Camera | camera eyes setup + run, counter camera, trial, photo count, product check, try-on, creator camera | - |
| 6 | మార్కెటింగ్ / Marketing | reels, posters, photo video, shop posts, notices, CRM, followers, collab, explainers | sales |
| 7 | నేను / Me | personal chat, family list, kitchen, home, buddy, mentor, rights help, money learning, settings, language, help modes | - |
| M | మేనేజర్ / Manager | watches every flow to its end; repair; judge (already in skill engine); asks the ONE missing thing; tells admin only when the user cannot finish | owner agent's approvals |

Rule: one `chat_actions` key belongs to exactly one agent (new column `agent` in `CATALOG`, guard test: every key has
one of the 8 names). Admin-only pages (26) belong to M and never reach a customer.

## 3. Chat card vs full screen (the 395 pages)

- Default = chat card: question line + filled values + అవును / సరిచెయ్యి / కాదు (`AskodoxYesNoStop`), voice reads it.
  సరిచెయ్యి opens the same values editable INSIDE the card (never a page).
- Full screen only where a card cannot do the job (sheet column రూపం, ~90): live camera, map / tracking, video edit,
  long lists (> 30 rows), call screen, counter fast-billing at rush hour. A full screen opens FROM a card ("పెద్దగా
  చూడు") and returns to the same chat turn when closed, with its result as a card.
- Migration per agent: the page stays reachable until its card is demo-tested; then its route redirects to
  `/?say=<key>` (chat opens the card). Old pages are never kept as "?full=1" (existing rule).
- The 8 unused classes (sheet) are deleted with agent 1's PR (release_icons check first).
- Home = chat + history + payment only (owner 2026-11-28 layout: ☰ top with pins, chat box + mic + talk). Bottom bar
  tabs Live Work / Money / side switch move into ☰ and into cards. Gated by ONE switch `askodoxChatOnlyShell`
  (ui_switches), off until agent 1 + 2 cards pass demo tests.

## 4. Flows A to Z (the manager's watch-list)

Each flow is a list of STEPS with: what ASKODOX fills by itself, the one thing it may ask, the card, done-condition.
The manager stores progress per person (`flow_progress` table: person, flow, step, state, updated_at) and, when a
person comes back or 24 h pass with a step stuck, asks only that step in the chat. 3 unanswered asks = one admin
task (Command Center to-do), never more.

### 4.1 Sign up (everyone)
1. OTP (Firebase, autofill) -> 2. language (phone language guessed, one tap to change) -> 3. "what do you do?"
   (voice / type; buyer, shop, service, delivery, job seeker, many) -> 4. interview (existing) -> 5. permissions only
   when the first feature needs them (never all at once; payment voice first for sellers, existing order) -> 6. done
   card with the 3 things ASKODOX set up + one "show me" each.

### 4.2 Seller join (any of 200 kits, or unknown)
kit pick from words (kit found -> pages; not found -> Skill Engine `kit_make`, judge) -> shop name / place (GPS once)
/ hours -> catalogue in (ASKODOX offers the fastest: video if a camera is near, else photo, else barcode, else words;
site link if they said they have one) -> prices only for items without one (one question listing them) -> UPI from
installed apps (bank account typed only for settlement, optional) -> payment voice (2 permissions + test ₹1) ->
shop link shared (WhatsApp yes) -> optional: staff, camera, delivery. Done = shop link opened once by a customer OR
first bill.

### 4.3 Delivery partner / job seeker / job giver / buyer
Same pattern; existing rules: `trip_live.py` consent before online, workforce cards 18+, buyer address from GPS once.

### 4.4 Order (buyer side)
said / photo / video -> AI decides search (existing) -> results in the answer -> act_on_option -> yes row -> cart ->
address + pay way (COD / own UPI; never ASKODOX money) -> placed -> live stage card (ordered / preparing / on the
way / reached) with voice on each change -> received / return. Sources in order: our sellers, ONDC (when on),
connectors (section 6), affiliate, nearby (staff call), closest item.

### 4.5 Order (seller side)
any source (app, shop link, desk phone, counter, ONDC, connector) -> ONE live orders list -> auto-accept by the
owner's rules -> kitchen / pack -> delivery (own people / dispatch / outside apps) -> money in -> done.

### 4.6 Camera (any camera)
"show me your camera" -> find (phone / Wi-Fi DVR / ONVIF / RTSP) -> AI names each view (scale, counter, rack, door,
table, unload) on a face-blurred small picture -> card per view "I will read the weight and offer bills here - yes?"
-> run -> results as cards. Camera pages leave early access only after the demo camera test (tool/camera_demo) passes
for that view kind.

## 5. Automatic + fast (non-functional rules for every agent)

- The person answers only అవును / సరిచెయ్యి / కాదు; typed values only for OTPs, bank account, government ids.
- First visible response < 1 s (card skeleton / status line), card ready < 3 s for data cards; AI cards stream.
- Phone first: words / numbers / yes-no read on the phone (existing `takeQuick` pattern) before any server call.
- No new model call where facts answer (pos_agents `answer_lines` pattern; Haiku first, existing rule).
- App size: cards are data (server sends JSON, one card renderer per KIND, not per skill). Target: base app does not
  grow; removing page classes shrinks it. Guard `app_size_guard_test.dart` stays.

## 6. Outside order connectors (owner 2026-12-22)

Swiggy (food / Instamart / Dineout) and Zomato publish official MCP connectors for AI assistants (public news,
2025-11 / 2026-01). Plan: agent 4 gets a connector slot (`outside_connectors` table: person, provider, OAuth token
sealed with `field_crypt`, scopes). BEFORE building: read each provider's terms for third-party apps; if not allowed
for ASKODOX, show the outside-app hand-off (existing `outside_apps.py` pattern). Payment stays the person's own (COD /
provider QR). Browser automation of other sites = NOT built (rule: no scraping).

## 7. Colours: Command Center teal + gold

`AskodoxLook`: accent orange `FF8A3D` -> gold `F0BC3F` (text on gold = `2B1A0B`), header `0F5E63` -> `0B3F43`,
accent tints from gold, `inkOn` unchanged; wordmark "ASKO" white + "DOX" gold everywhere the name is drawn
(`AskodoxLogo`, header, sign-in) -- logo SHAPE unchanged (owner 2026-12-17). Dark theme: gold `F2C75A`. Check:
contrast of every filled button (WCAG 4.5 for text), raw colour baseline does not grow. Dart only -> Shorebird patch.

## 8. Order of work

1. This design + review. 2. Colours (section 7). 3. Agent column in CATALOG + flow_progress + manager watch (server).
4. Agent 1 Shop cards (bill, items, stock, price, catalogue in) + delete 8 unused classes. 5. Agent 2 Money.
6. Agent 4 Orders. 7. Agent 3 Staff. 8. Agent 5 Camera. 9. Agent 6 Marketing. 10. Agent 7 Me. 11. Chat-only shell
switch on. Each step: PR -> CI green -> merge -> Shorebird patch (Dart-only) -> demo test -> image report.

## 9. Demo testing (owner: "show me the demo tests as images")

- Server flows: `tool/demo_world/world.py` (every kit, every shop flow by HTTP) extended with each new card API.
- App: `demo-world.yml` phones job = real debug app on 20 emulator profiles; ADD a flow mode: a script per flow in
  section 4 (taps by widget key, waits for the card, screenshot per step) -> report = one picture strip per flow
  (step screenshots side by side, pass / fail mark) published as release `demo-world-<run>`; the owner gets those
  pictures in the chat.
- A step fails = the PR is not merged.
- What a demo cannot prove (real bank SMS, real camera hardware, real Firebase SMS) is named in the report as
  "needs one real phone check" with the exact taps, never hidden.

## 10. Open questions for review

- Is one `agent` column on `CATALOG` enough, or do some keys serve two agents?
- `flow_progress` vs existing `signup_interviews` / `early_access_unlocks`: reuse instead of a new table?
- Emulator time: 20 profiles x many flows may exceed the 6 h job limit; split by agent?

## 11. Decisions after review A (BINDING; wins over sections above)

1. `CATALOG` tuples stay 5 values (they are unpacked in chat_actions.py, askodox_self.py and tests). New
   `AGENT_OF: dict[str, str]` next to it; guard: `set(AGENT_OF) == set(_BY_KEY)`, values in the 8 group names.
2. In code the new seven are GROUPS (`agent_group`), never "agents": `pos_agents.AGENTS` (owner / sales / ... / tax,
   permissions, four-eyes approvals) stays the only permission source.
3. Step 3 tags only the 104 chat keys. A page without a key gets one when its group's step adds its card. Admin views
   stay in `admin_console_nav.py` (staff only), never in chat.
4. Manager watch (binding 4.0): `FLOWS` = data (flow id -> steps, each with a done-check that is a SQL / store fact,
   never a model call); job `flow_watch` every 10 min; an ask = one push 08:00-21:00 IST + the chat card on the next
   open, max 2 asks a person a day across all flows; 3 unanswered = ONE `staff_tasks` row, dedupe key
   `flow:<person>:<flow>:<step>`. Flow 4.1 reads `signup_interviews` (no copy). `flow_progress` joins
   `erase_account`, `test_reset` and `data_notices.RETENTION`.
5. Sign-up order stays as merged (#934): payment-voice-first right after sign-in, then the interview. Section 4.1 is
   corrected to that order.
6. Colours: changed tokens = `accent` (F0BC3F / F2C75A), `headerBar` (0B3F43 / 0A3538), `brandInk` 0B3F43,
   `brandViolet` (name kept, now dark gold A9761A, 3.7:1 on cream, wordmark only), `brandLight` F0BC3F; new
   `accentInk` for icons on the page. `onAccent` 2B1200 unchanged (10:1 on gold). Gold is never a letter colour on
   cream. Test `test/config/teal_gold_look_test.dart`. The logo PICTURE (assets/brand + launcher icons) is an asset:
   Shorebird refuses asset changes, so it is recoloured in the next native release, not in this patch.
7. Page -> card migration checklist per route: approved_features.json (deprecate with owner yes), screen help entry,
   guide flow keys, push routes, release_icons.
8. Every card says what సరిచెయ్యి does (editable values inside the card); manager asks use `AskodoxYesNoStop`.
9. Card text: te / hi / en from data; other languages translated once on the server (money_study_live pattern) + voice.
   Demo profiles add ta and kn; pass condition includes the 320 dp and 1.3x font profiles.
10. Flow-mode demo runs per group as its own matrix job, only the changed group per PR.
11. The fastest catalogue way is data per kit (`business_kit` rows), not code.
12. Section 6 (outside connectors) is a placeholder until each provider's terms are read.

## 12. Manager watch, binding (after review B) -- built in `backend/app/services/flow_watch.py`

- Table `flow_progress(user_id, flow, subject, step, state open|asked|done|declined|escalated, asks, last_ask_at,
  step_since, task_id, updated_at, PK(user_id, flow, subject))`; `subject` = business id for seller_join. Counters only.
- Rows: only shops created on / after CUTOFF 2026-12-22, owner `app-*`, never staff / testers (`staff_calls._staff_or_tester`).
- Step facts (seller_join): place = `pos_businesses.address`; catalogue = active `pos_products` with price > 0; upi =
  `user_payment_methods` kind upi active; payment voice = `pos_alert_devices.listener_on=1 AND revoked=0`; hours =
  `pos_closing_time`; first bill = `pos_invoices` invoice issued. Sign-up flow 4.1 is NOT in FLOWS: payment-voice-first
  lives in phone prefs and `AskodoxStartupHint` already re-asks it daily (no double asking).
- Ask = push `notify_async`, 08-21 IST, event key `flow:<user>:<flow>:<subject>:<step>:<asks>` (push_sent sends a key
  once), route = the chat key's own CATALOG route; max 2 a person a day; a step moved on = a fresh day. Push can be muted by the
  person's notices switch: the chat card still shows the ask.
- కాదు = `declined`, never asked again about that flow. 3 asks = `create_task_once` kind `support`, role
  `staff_calls._role`, evidence without numbers, state `escalated` (no second task after staff close it).
- API `GET /api/me/flow-asks`, `POST /api/me/flow-asks/{flow}/{step}?subject=` {answer yes|edit|no}. App card = next
  step (Dart, Shorebird patch). Job `flow_watch` 600 s, scans at most 400 open rows. Retention 180 days after the end
  (`data_notices` row), erased with the account, `test_reset` finds it by `user_id`.
- `AGENT_OF` keeps its name (the map is read as "which group's agent"); groups never carry permissions.

## 13. Shop group, first cards (draft 2026-12-22, owner "Ok" to "Shop agent next")

Goal: a Shop skill opens as a CARD inside the chat (question + filled values + అవును / సరిచెయ్యి / కాదు), not a page.

13.1 One host, not one code path per card
- `chat_card: "skill"` + `entities.skill = <chat_actions key>` (routing AI) OR a tap on the side-page tile of a group
  skill -> Home `/?skill=<key>` -> `_skillCardTurn(key)`. A key without a card = today's behaviour (opens its page).
- `lib/features/home/presentation/skill_cards/` : `askodoxSkillCards` = map key -> builder (data, one entry per card).
  Each card widget gets (businessId, said words, lang) and reports its result line back into the same chat turn.
- `CHAT_CARDS["skill"] = "seller"`; the prompt line lists ONLY keys that have a card (`SKILL_CARD_KEYS` in
  ai_choice.py == the Dart map keys; guard test reads both).
- Shop chosen = `askodoxMoneyShopProvider` (side page shop), else the person's only shop, else a shop chip row.
- Switch `askodoxSkillCardsOn` (ui_switches): tiles keep their routes until each card passed the demo test; the AI
  path works as soon as the card exists.

13.2 The five first cards (data + existing endpoints only, no new server logic)
| key | card asks | filled from | అవును = | సరిచెయ్యి = | పెద్దగా చూడు |
|---|---|---|---|---|---|
| shop_new_bill | "ఏం అమ్మారు?" | spoken / typed words -> phone parser `askodoxParsePosOrder` on the shop menu; else 8 top items as chips | `createInvoice` (cash default; UPI / బాకీ chips) | rows - / + and price in the card | `/me/business/:id/bill` (rush-hour exception) |
| shop_items (add) | "కొత్త ఐటమ్స్ చెప్పండి" | `deskMenuParse(words)` | `deskMenuImport` | rows editable (name, rate) | `/desk/:id/menu` |
| shop_price | "ఏ ఐటమ్స్ రేటు ఎంత మార్చాలి?" | `bulkPrice(.., apply:false)` preview | `bulkPrice(apply:true)` | percent / rupee and items in card | `/pos/:id/prices` |
| shop_stock | low items now | `/automations` low_stock list | "వచ్చిన స్టాక్" qty saved per row | qty per row | `/pos/:id/stock-setup` |
| shop_catalog (in) | "ఫోటో / వీడియో / వెబ్‌సైట్ / చెప్పండి" | existing `_cardCatalogue` + the three importers | existing flows | existing | `/desk/:id/menu` |

- Every money write waits for అవును (shop-free-core: free, no credits). Nothing is saved by the card alone.
- కాదు = card closes with "సరే, ఏమీ మార్చలేదు". A card reopened later reloads fresh data (prices never stale).
- Card text te / hi / en through `askodoxWords`; voice reads the question + the total.
- Permissions: a staff member sees a card only for tools their role + ticks allow (`askodoxBizAllowed`); else one
  line "ఇది మీ ఓనర్ అనుమతి కావాలి".

13.3 Tests: widget test per card (yes / edit / no, empty shop, no permission, network error), guard test keys ==
SKILL_CARD_KEYS, chat test: AI `chat_card: skill` opens the card, a key without a card opens its page.
13.4 Release: Dart + one prompt line (server) -> server deploy first, then Shorebird patch on 2016.

### 13.5 After fresh review (BINDING, wins over 13.1-13.4)
1. Keys: bill = existing `shop_new_bill`, add / change items = existing `shop_items` (built in PR A). New CATALOG rows
   (+ AGENT_OF shop, PHASE1_KEYS) only in PR B: `shop_prices`, `shop_stock_in`. Catalogue-in stays on `shop_catalog_video` / `shop_catalog_site` (their importers
   `deskMenuVideo` / `deskMenuSite`), card later.
2. Order: PR A = host + bill card + add-items card. PR B = prices + stock-in. PR C = catalogue (photo / video / site).
3. Host: a card is a widget kept per chat turn (`_skillCardByTurn[turnIndex] = (key, businessId, said)`), drawn under
   that turn like the order-rule / agent cards; `entities.skill` must be in `askodoxSkillCards` else ignored. The card
   is tied to the `businessId` it opened with; reopening = fresh load.
4. AI opens a skill card on the seller side only (gate `skill_cards` in `allowed_cards`: seller + app capability
   `skill_cards`); on the Me side the AI keeps its normal answer / page button (a card with no shop would be a dead line).
5. Bill card reuses the fast-bill logic (`fast_bill_logic.dart`), not raw `askodoxParsePosOrder`: ask_price items ask
   their price, kg items need a weight, serial / buy_only items go to the full page. Clear CASH bill by voice = saved
   at once + 5 s సరిచెయ్యి / కాదు (voice-speed rule wins); UPI / బాకీ go to the counter page with the words in it
   (`/pos/:id/sale?say=`, which already has the QR, the due customer + pay date, prices by quantity). `client_txn_id` = `chat-<uuid>`. Full page = `/pos/:id/sale`.
6. Add-items card: `deskMenuParse` rows marked "కొత్త" or "ధర మారుతుంది" (existing name); unit from the parse / kit,
   never the "plate" default for non-food shops.
7. Prices (PR B): per-item new prices = one product update each; percent / rupee for a group = `bulkPrice`.
   Stock-in (PR B): `stock(kind:'purchase')`, needs `purchases` permission; full page `/pos/:id/items`.
8. A card shows only when the shop's kit has that page (`askodoxKitTools` / page family); service shops get no stock card.
   Staff: role AND owner ticks (`pos_staff_tools` mirror), else one line "ఓనర్ అనుమతి కావాలి".
9. No new icons (Shorebird patch): reuse icons the release draws; const_finder check before the patch.
10. కాదు says "సరే, ఏమీ మార్చలేదు" only when nothing was saved; after a saved bill it says "బిల్లు రద్దు చేశాను".

### 13.6 Purchase bill card (2026-12-22, owner's own chat)
Key `shop_purchase_bill`. The photo already in the chat is read by the Purchases page's reader; card = shop, supplier,
rows, total, అవును / సరిచెయ్యి (every value in the card) / కాదు; missing values are asked in their boxes; "పెద్దగా చూడు" =
the full review page filled. Unlike the other cards it also opens on the Me side (through the app action), because a
person who asks to enter a shop bill has said which side he means. Nothing is saved before అవును; ASKODOX pays no one.

### 13.7 Money and Orders groups (built 2026-12-22)
- Money: `shop_dues` (permission collect), `shop_day` (day_close). Orders: `shop_orders` (any of tables / kitchen / sell /
  deliver), `shop_send` (sell; new chat key, page `/pos/<id>/deliveries`).
- Orders card = ONE order, ONE question (`askodoxOrderStep`); a new order is refused only after a reason is picked; print
  orders and "nobody said yes to the delivery" go to the page. The card does not poll: "Look again" reads it anew.
- A name said in one script finds a name saved in another (`askodoxNameHits`); two equal fits = the list, never a guess.

### 13.8 Staff group (built 2026-12-23)
- `shop_attendance` (owner / manager; a worker gets one button to the check-in page: live face + place, rule attendance.md)
  and `shop_salary` (members; new chat key, page `/biz/<id>/staff/salary`).
- Attendance: a person nobody named stays unmarked, never guessed; a check-in already there is rewritten only when the
  owner said otherwise, and the row shows both. Overtime hours and other days = the page.
- Salary: till the 10th it opens on last month; paying in the middle of a month says that it closes the month. An
  advance has no idempotency key on the server, so a broken network tells the owner to look before writing it again.

### 13.9 Demo test of every card (2026-12-23)
- `tool/skill_cards_demo/run.py`: the web build in Chrome + a TEST server; 18 checks on the owner's phone and a cashier's
  phone; after each yes the server's books are read back. The brain's answer is written by the test (no AI key), so it
  proves the cards, never the AI's choice. Never the live server.
- Found and fixed: the first message of an app opened on the seller side said buyer (no cards); the shop list held no
  permissions (every staff member refused); "గాంధీ రోడ్ కి .. 150 తీసుకో" lost గాంధీ and 150; Change took three lines.
- `askodoxSkillCardsOn` is ON: an agent button with a card opens it in the chat.

### 13.10 Three ways into a card (2026-12-23, owner's phone)
- "బాకీలు చూపించు" opened the OLD dues page: words about the shop are answered by the shop talk (`POST .../ask`) BEFORE the
  brain, and it knew only pages. The demo missed it because a test server has no AI key, so the shop talk was silent.
- A card opens from (1) the brain's `chat_card`, (2) a page the shop talk names (`askodoxSkillOfHubPage`), (3) a page the
  brain names as `app_action`. No card for that work = the page as before. A new card needs its row in that map too.
- The shop talk now speaks of the shop in view (it took the first shop of the list).

### 13.12 The three answers are said too (2026-12-24, owner)
- `AskodoxYesNoStop` tells the chat card around it (`AskodoxSaidScope`, one per card in Home) what each answer does:
  a said or typed yes / change / no on the last message does what the tap does, on EVERY card, with no code in the card.
- The reply is the card's own result line (`onDone`). A card that asks for something first or refuses = "look at the card
  above", never "done". While it saves, a second yes only hears "still working".
- No AI call and no AI Credits for these words. The words are still turned into text by the usual speech reader.
- The bill card's own words ("వచ్చింది", "cancel") come first; the purchase bill card keeps its slot (13.6).

### 13.11 Marketing group (built 2026-12-24)
- `skill_cards_marketing.dart`: offer (`send_offer`, owner only, the server's own draft, one txn id a card so a second yes
  after a broken network never sends twice), shop link (`shop_link`, made with one yes, the public number shown first,
  then WhatsApp), today's post (`shop_post`, owner only, words said or the best offer), customers (`shop_customers`, a said
  name + number, a known number is never added twice, else people who already ordered, one at a time).
- Sent to the AI only for apps with capability `marketing_cards` (gate `skill_marketing`); older apps keep their pages.
  `shop_link` / `shop_post` are cards only: no `chat_actions` button, so no old app gets a route it lacks.
- Still pages: enquiries, auto reels, shop page.

### 13.13 A sent order stays in the chat (2026-12-24, owner "no half features")
- `chat_order_live_card.dart` replaces the "track the order" button on the shop menu card: stage, items, bill, cash / the
  shop's own UPI, pay-first ("I have paid" only tells the shop), "I got it", rating, map, cancel. Same server calls as the
  order page; the full page stays one small button (returns, print, safe pay stay there).
- Said words: `AskodoxOpenOrder.hear`, after the open bill, before the AI. Whole message only and only for what the card
  asks now. Online opens the UPI app; the person pays there. ASKODOX never says "paid" before the shop's record does.
- Change on cancel = the order is cancelled and the same items open again on the card.

### 13.14 Old bills and GST in the chat (2026-12-24, owner "no half features")
- `skill_cards_history.dart`, keys `shop_bills` (a day, a month, one bill number, one customer) and `shop_gst` (one month's
  sales GST, send to the accountant on the person's own WhatsApp). Read only, so no yes / change / no.
- The AI picks the card; the card reads the days / number / name out of the same words (`askodoxSaidPeriod`). Two people with
  the said name = two buttons, never a guess. The customer card has "What did they buy?" under a found person.
- Gate `skill_history` = app capability `history_cards`. Print, returns and HSN rows stay on their pages.

### 13.15 Camera group (built 2026-12-24)
- `skill_cards_camera.dart`, capability `camera_cards` (gate `skill_camera`): `shop_find` (how much is left / which camera
  rack; changes nothing; staff without `stock` never see a number), `shop_count` (photos -> a dot on each thing, a tap
  fixes one -> "set the stock to N?"; billed-not-handed goods come off; sold by weight = only counted), `camera_today`
  (the cameras' work ONE at a time, a red alarm first, then the one open question, then the day's count; no camera yet =
  one button to set one up), `camera_people` (jobs by role, given with one yes).
- "No" on a piece of work leaves it on the list; "the camera was wrong" is inside Change.
- Setting a camera up, live counting and recordings stay full pages: they need the live picture on the whole screen.
- The link card's line no longer says "here is your link" before the link is made (owner's phone 2026-12-24).
