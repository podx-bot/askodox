# New look for the whole app (owner 2026-12-27)

**His words:** redesign the whole app (chat rooms, settings, history, modes) as a "super model" app; after seeing the
pictures: "put the logo and the icon next to it like this everywhere, and start"; later the same evening: the inner and
outer pages, the way the chat talks, the order flow and the pronunciation should all become one neat manner.
Agreed order: home, chat and menu FIRST, on HIS phone only; the rest after he has seen it.

## 1. What changes (part 1)
| Place | Today | New |
|---|---|---|
| Header | teal bar 74, white square ☰ / + | page colour, 64 high: two-line ☰, teal logo tile + ASKODOX, new-chat pen |
| Logo | png, black tile + violet | the same shape DRAWN in Dart (`AskodoxLogoPainter`): teal tile, cream brain, gold arrow |
| Chat box | grey box on a white strip | teal "counter" (radius 30 on top), gold round Talk button; the same bar on every page |
| Home | bubble + 4 chips | greeting for the time of day + first name, today's sales big, yesterday beside it, ONE ask with అవును / సరిచెయ్యి / కాదు; no ask due = the chips |
| Chat | teal / white bubbles | his words in a soft tint on the right; ASKODOX's words plain on the page, 18 px |
| ☰ | box from the top | drawer from the left: side, shop, 5 chats, "చరిత్ర అంతా" (search, stars, saved open under it), name + settings |
| Letters | Noto Sans Telugu | Anek Telugu, fetched once (about 620 KB) and kept; Noto until then |

Not changed: what any button does, routes, the brain, voice, ONE SETUP rules (no feature page in ☰), three answers.

## 2. Patch or Play file
- Everything above is Dart + backend: a Shorebird patch on 1.0.0+2018 is enough.
  - The logo is drawn, no asset. ☰ and the pen are drawn, no new icon glyph (release_icon_guard).
  - The letters come from `/api/app-files/AnekTelugu-*.ttf` through `AskodoxFontLoader` (the road the 8 script fonts use).
- Only the icon on the phone's own home screen + the splash need a Play file (PR #844 holds them): they ride with the next native release.

## 3. Who sees it
- Server decides: `GET /api/me/tester` answers `new_look: true` for the owner's number (`ASKODOX_OWNER_PHONE`) and the
  numbers in `ASKODOX_NEW_LOOK_PHONES` (10 digits, comma) ; the word `all` there = everyone. No patch needed to widen it.
- Phone: `askodox_new_look.dart` keeps the answer (account scoped, so the next start opens in the new look at once) and
  the person's own choice in Theme ("కొత్త రూపం / పాత రూపం", shown only to someone who may have it). Offline = the kept answer.
- `AskodoxLook.fresh` is the one flag widgets read. False = every widget draws exactly as before (old tests unchanged).
- Sign out = off.

## 4. Home's numbers and the one ask
- Shop side: `hub`. Money (sales, yesterday, dues) only for a person the owner's ticks let see reports; an answer whose
  `date` is not today in India is not drawn; read again when Home comes back to the front, on resume, every 3 minutes. Yesterday from `hub/month`, only
  with reports, and not on the 1st (no yesterday in that answer): then the line is left out.
  More than yesterday = "నిన్నటి కంటే ₹X ఎక్కువ" (green); else only the fact "నిన్న మొత్తం ₹X" (never "తక్కువ": the day is not over).
- One ask, first that is due: new orders -> opens the orders page; dues (with reports) -> "బాకీ గుర్తులు పంపు" in the
  chat, which shows what will be sent before sending as today; low stock -> the chat's list. కాదు hides that ask for today. సరిచెయ్యి puts the
  sentence in the box.
- Me side: money that came in today as this phone saw it (nothing seen = no line), then the chips.
- A number that did not load is not drawn; never ₹0 for an error.

## 5. Sizes
320 to 1280 wide, letter size 1.3: Home scrolls, the amount shrinks to fit, the pill shrinks, buttons stay 48. Under 350 wide or 640 high: amount 52.
Big tablets keep the docked menu (same drawer content).

## 6. Next parts (after his OK on the phone)
2 history (one page), settings, modes, talk screen · 3 order placing end to end · 4 all inner pages by group (`pages.md`) · 5 staff / testers, then everyone.
How every page and the chat talk: `talk_guide.md`.

## Review (one fresh reviewer, 2026-12-27)
10 findings, 9 fixed (stale numbers after a page, yesterday's answer shown as today's, money shown to staff without the tick,
sign-out paths, his old-look choice after signing in again, sign-in inside a running app, tall box on a small phone, saved items
with no chats, typed words kept on సరిచెయ్యి). Not changed: the friend's face is not in the header while a chat is open (the picture he
approved has none); his money cheer shows on Home only, the payment voice speaks everywhere as before.

## After he looked at the new Home (2026-12-28)
"Take it off": no friend's photo on Home. The friend's page (`/me/buddy`), the pick and the old look's header face stay. With the
corner gone the new look shows no money cheer and no morning feeding question; the payment voice is untouched.

# Part 2: history, settings, modes (2026-12-28, his "yes, change them")
Same flag, same people (his account). Old look = exactly as before. Dart only: a Shorebird patch on 1.0.0+2018.

## History (`/me/history`, `lib/features/history/`)
- One page behind "చరిత్ర అంతా" in the menu: chats, bills, payments, orders of the side in view, by day, newest first. Pills: all, chats, bills,
  payments, orders (and saved things, when there are any). It stores nothing: every row is read from where it lives and a tap opens that page.
- Shop side: `bills`, `payment-alerts/events`, `desk/orders` (running + done, once each, test orders never). Me side: this phone's own
  payments, `me/bills`, `order-desk/mine`.
- A day's sales come from `hub` (today) and `hub/month` (this month), the numbers Home shows, only with the reports tick; a day nobody
  knows has no number. Never added up from the rows.
- First 7 days, then "ఇంకా పాతవి చూపించు" 30, 90 ... a year. Chats have no window (they are on the phone). Search looks in what is shown and,
  for the shop's bills, asks the server (any date).
- A part shows only when the owner's ticks give the person that page (bill history, orders, payment sound); what the server leaves out by its
  own limits (500 payments / 90 days, 300 shop orders, 20 own orders, 60 own bills) is said in a line. A search shows a spinner until the server
  answered. A row this phone heard for a shop is never the person's own money.
- One part that did not come is said with its own "మళ్లీ చూడు"; what the person's role may not see is just not there.
- The drawer keeps the newest five chats; its search, stars and saved moved to this page (not in two places).

## Settings (`/me/setup`)
The person big on top (tap = change details / sign in), then three white cards: shop + payment voice + notifications; look + language +
location + credits; help + account + logout. Same rows, same keys. The look is chosen on three small pictures of a page.
The picture he approved also shows "ఆన్" beside payment voice and notifications: left out, the page does not know those for sure.

## Modes (the list behind the pill)
Auto wide on top, the other work two in a row as white cards; the chosen one is gold with a tick; an odd last one is wide. What a tap does is unchanged.

## Review of part 2 (one fresh reviewer, 2026-12-28)
11 findings, all fixed (search hid what was on the page, "nothing here" with no net or signed out, silent cut-offs, order amount next to
its bill's, ticks of staff, shop money under Me, stars pushing out the newest chats, old rows on a shop change, tests, word list).

# Part 3: placing an order (2026-12-28, his "yes, change them")
Same flag, same people (his account). Old look = exactly as before. Dart only: a Shorebird patch on 1.0.0+2018. No new feature: the same
actions, keys and server calls, drawn calmly.

## The 3-step kit (`lib/features/steps/presentation/step_kit.dart`)
64 pages are built from this kit, so its look is set once: a bold (never heavier) question, 15+ small letters, white cards with one thin
line, one gold button standing on the page above the counter. Pages of later parts get this too; their own touches come with their part.
- `AskodoxStepCount` "− 2 +", `AskodoxStepCard`, `AskodoxStepHeading`, `askodoxBoth` (old "తెలుగు (English)" lines say one language),
  `askodoxStepPaise` (₹120, not ₹120.00; bills on paper keep the paise).

## The buyer
- Find a shop: search, QR, my orders; no orders and no net are said, each in its own words.
- Menu: picture, name in two lines, price, plus / minus on the row (the whole row still adds one); the note, bargain and cart sheet has its
  own word on a chosen row (it was "press and hold").
- How, send: calm choice cards, the total, the lines.
- Cart: one language, plus / minus on each line (the line's note stays with it), an empty cart says what to do.
- My order: where it is, the way with its times, then the bill in one card. One pay button as before.
- In the chat: the menu card and the live order card with the same letters and counts. The shop talk page: its answer box is the counter.

## The shop
Live orders: one line says how many are new, then one card for each order: whose, money, what to make, its one big answer. New ones have a
teal line. The full sheet behind a tap is unchanged.

# Every page at once (2026-12-28, his "yes, change them all")
Same flag, same people (his account), Dart only. What every page gets, set in one place each:
- letters: `AskodoxLetterSize` lifts the small ones (11 to 13 become 14 to 15); 8 and below (marks) and 16 up stay; papers and pictures are
  not touched. The phone's own letter size still counts on top.
- buttons, cards, chips, list lines, tabs, snack bars, the round "+" button: the theme (`askodoxLookTheme`).
- `AskodoxLook.page`: one page colour in place of the cream each older page painted for itself.
- `test/look/all_pages_test.dart` + `look-all-pages.yml`: every route with a demo town's data: a light picture, a dark picture, and a small
  phone (320 px, letters 1.3) that writes down what runs out of its box. A commit message with `[pages]` starts it.

# Parts 4 and 6: the bill, the dues, the day close, the money pages
- `askodoxCalmWords`: "2026-12-28 09:24" is "ఈ రోజు ఉదయం 9:24", "INV/2627/000010" is "బిల్లు 10". The 3-step kit uses it for rows, the
  header line and the label over a big number. The bill's own page keeps the full number. Papers, PDFs and messages are not touched.
- The bill page: whose and when, the amount, then the items, the tax, what came, what is still to come. The paper is one tap away.
- `AskodoxStepScanFace` (approved picture 7): UPI money to come = a teal card, whose, how much, the QR on white paper. After a bill, and in
  "collect by UPI". `AskodoxStepMoneyFace`: the money is in, or the bill is made = one gold card. No animal on it.
- One gold button on every 3-step page; the older green, purple and black ones and the bar take it.
- The counter: cash is gold, UPI and due stand calmly beside it; only what can be pressed now is in the top bar.
- The money pages: no teal block, white cards, dark letters; colours written by hand follow the dark look.
