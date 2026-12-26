# Talk only: the fixed cards go, the AI brain runs the whole talk (owner 2026-12-26, 21:30)

Owner: "not the fixed cards told in chat form. We REMOVE the cards. The card is only a model: the important things in it must not be
missed; the AI brain asks and tells them as the whole conversation goes." A brief for the builder, not a reviewed design.

## What that means in code
- A card's questions, order and buttons are NOT turned into a script. What stays from each card = its MUST-KNOW list (facts without which
  the work goes wrong), its limits, and the service call that writes. That is data for the brain, not steps.
- One loop everywhere: the model talks and uses tools (`shopkeeper_talk.py`, `shop_talk.py`, `demand_talk.py`, `care_talk.py`, `join_talk.py`,
  `counter_talk.py` on branch `claude/one-counter`). Join them; never a sixth loop, never a card per trade.
- CODE keeps: prices, sums, taxes, who may do or see what, 112 / 108 first, no write before a yes, `missing` = what is still not known at the
  moment of the yes. The brain chooses what to ask, when, in which words, and never asks what it already knows or was told.
- Stays on the screen because the words cannot carry it: the final bill / slip with its yes, a map pin, a UPI QR, photos, a list to look at.
  They appear when the talk needs them. Changed by saying so.

## Every fixed card of today
| Card (`ai_choice.CHAT_CARDS` / skill key) | File | Now |
|---|---|---|
| dues, stock, attendance, prices, bills, salary, orders, day, GST, new bill, new items | `skill_cards*.dart` | talk (`shop_talk.py`) for staff + testers only |
| purchase bill photo | `skill_cards.dart` | told in words = talk; photo sent now = card |
| send offer, shop link, today's post, customers | `skill_cards_marketing.dart` | card |
| find item, count by photo, camera today, camera people | `skill_cards_camera.dart` | card |
| shop menu / order, live order | `chat_shop_menu_card.dart`, `chat_order_live_card.dart` | card; the talk for real shops = PR #1189 |
| fare, delivery capability, partner join | `fare_card.dart`, trips | card; the talk is only a demo (`demand_talk.py`) |
| recharge | `services/` | card |
| sell listing, catalogue, order rule, shop agent, message seller, several needs | home screen `_aiCardTurn` | card |
| nothing found, result cards | `chat_nothing_found_card.dart`, result board | card; results are things to look at: keep the pictures, the talk leads |

## Work order (each part: must-know list -> design + fresh review -> real-model talks -> demo on his phone -> his ok -> everybody)
0. PR #1191 (commission sums, a worker's yes) and #1189 (real shop talk) in, after his word.
1. Must-know lists: read every card's code, write one table (what it asks, checks, writes, limits). A test fails when a card has no row.
2. Buying by talk in a real shop, start to money to "it came". 3. Rides, parcel, repair: demo -> real records (`dispatch`, `delivery_jobs`).
4. Seller's remaining cards (marketing, camera, listing, rules). 5. Recharge, joining, insurance lead (staff sellers only; loans explained,
never a lead). 6. Month plans without commission (top of `docs/designs/market-money/design_draft.md`), what they brought told to the seller in the talk; AI money care (the shop gives money back, ASKODOX never holds it). 7. Take each card's code
out only after its talk passed on his phone; old app versions keep their card until then.
Maps: OpenStreetMap's own server is used in 5 places and may refuse an app; Google Maps for Android needs his key first (native = new Play file).

## Known open
Razorpay Route: turnover above Rs 40 lakh a year; Cashfree to be asked. CA: GST on home services by an unregistered person, day fee GST.
The money design has had no fresh review. The restaurant demo (table, waiter, kitchen, parcel) is not started. Nothing here is phone verified.
