# Every page and flow, in the order they get the new look and the one manner of talking

A page is done when: header, counter and letters are the new look's; it opens with one line about what matters, not an empty
box; its choices are అవును / సరిచెయ్యి / కాదు; its empty and error lines come from the one list; seen at 320 and 390 wide,
light and dark, letters 1.3; its flow walked end to end by a test. The names are the agents' sections (`agent_pages.dart`),
where every page already lives.

| Part | Pages / flows | Why here |
|---|---|---|
| 1 (now) | logo, header, counter on every page, Home (Me + My Business), chat, ☰ | seen every time |
| 2 | history (chats, bills, payments, orders in one page), settings, modes sheet, talk screen, sign-in | he asked for these by name |
| 3 | **placing an order**: ask -> shop talk -> checkout -> pay -> news -> received -> return; the shop's side: new order -> take -> ready -> give | the main flow, tested first |
| 4 | bill (counter bill, bill by talk, QR, bill history), dues, day close | every shop, every day |
| 5 | items, prices, stock, expiry, purchases, yield | weekly |
| 6 | payments heard, payment sound, cashbook, reports, GST | money |
| 7 | staff, attendance, salary, tasks | |
| 8 | bookings, tables, kitchen, seats, members, school, hospital, pharmacy | only some kinds of shop |
| 9 | cameras, camera work, camera AI | live picture stays dark |
| 10 | customers, offers, posts, reels, shop link | |
| 11 | Me: home, health, vault, my dues, rights, learning, buddy | |
| 12 | rides, parcel, recharge, tickets, jobs, partner | |
| 13 | staff workspace, tests, diagnostics | not for customers |

Parts 4 to 13 went together (2026-12-28, his "yes, change them all"): most pages take the look from one place each, so ten
separate patches would have shown him half-changed pages. Parts 4 and 6 also got their own faces (bill, scan card, money card).

Real-model talk checks cost money (shopkeeper-check.yml: about ₹100 for all talks, a rupee or two for a chosen few): ask him first.
The free ones (`flutter test`, demo-world.yml with phones=false, screen-audit.yml, look-shots.yml) run whenever needed.
