# Split an order in the chat (owner 2026-12-24, picture approved: "Yes")

## 1. What happened
07:40-07:45 on the owner's phone: he spoke the day's chicken orders of several restaurants for his worker. ASKODOX made ONE
English PDF table: all restaurants mixed, a restaurant name written as an item (8 kg), rates empty. Five more turns only
talked. There is a page `/my-shop/split` (one order -> parts to staff) but no chat card, and it cuts at commas only.

## 2. What it does
A card `shop_order_split` in the chat, for EVERY shop that supplies several customers (meat, vegetables, milk, bakery,
wholesale, water cans, tiffin, laundry, printing, flowers ...) and for one order split among staff.
1. The person says / pastes / types the orders. The card shows one group per customer, each item with its quantity and the
   total per unit. Only what is not clear is asked: ready answers + say it.
2. One worker for the whole list (named in the words, else who got the last list, else the only one, else chips).
3. అవును = one task per customer on the worker's phone, one ring. సరిచెయ్యి = names / quantities editable + a box "say the
   change". కాదు = nothing sent.
4. The worker's task page: the order in lines, a read-aloud button, "ready" = the existing done tick. The person who
   sent it gets one push per ready order; the card shows ready / not yet.
5. Ready -> "బిల్లు వేయి" opens the existing chat bill card with that order's words (the shop's own rates).
6. "Same as yesterday (but 2 kg more for Sai)" = the last day's orders, changed.
A worker without the app: the card says so and offers the list on WhatsApp (the person sends it).

## 3. Server
`backend/app/services/order_split.py`, routes in `routes/order_split.py` under `/api/pos/businesses/{id}/order-split`:
- POST `/read` {text, before, current, lang}: `before` = the person's own earlier messages (max 3), `current` = groups on
  the card when a change is said. One `write_text` call returns JSON {orders:[{who, items:[{name, qty, unit}]}], worker,
  ask:[{order, item, about}], same_as_last}. Perm `members` (same as giving a task). 60 a person an hour.
- CODE CHECKS, never trust the model: every quantity must be a number said (digits, number words, `current`, the last
  orders); a number said and not used, or used but not said, becomes a question; empty qty = a question; worker only from
  the staff list; max 30 orders x 40 items. No model answer = `read: false` and the card keeps the words + says so.
- POST `/send` {txn, orders, ref}: one transaction, unique (business, txn, n) so a retry never sends twice; rows in
  `pos_split_orders` + a `pos_tasks` row each; one push. Answer has `reached` (the worker has the app).
- GET `/today`: orders sent today (IST) with ready / not.
- `task_done` on a linked task marks the order ready / not ready and pushes the sender ONCE per order.
- Purge after 90 days (on send). Deleted with the business rows.

## 4. App
- New part `skill_cards_split.dart` (`AskodoxSplitSkillCard`); key in `askodoxSkillCardKeys`, `_permOf` members, page tile
  `s.split`, hub page `staff.split`. `AskodoxSkillCardSpec.before` = the last 3 own messages.
- Task page: read-aloud button per open task.
- Capability `split_card`; the brain hears of the card only from apps that draw it (gate `skill_split`, like marketing).
- Brain line: orders of one or more customers to hand to a worker / separate by customer = this card, NEVER a PDF, even when
  the person says "order form / list for my worker"; a PDF only when they ask for a PDF / print.

## 4b. After the fresh review (binding, wins over the sections above)
- The calculator (`chat_calc`) runs before the AI: several items with weights and no money word anywhere are not a sum.
- The shop talk (`pos_hub`) also runs before it: page `staff.split` is in its list and opens this card.
- `make` pdf / word / sheet is cleared in code when the card is chosen.
- The task title says "N items, update the app" when it would be cut; the new app shows every line (`lines`).
- One txn per content (made again on any change), card kept alive; the same order twice in a day asks first; same txn with
  other content = 409. One spoken ring per list. `reached` = that phone can get a notification.
- Owner OR manager. 20 customers, 120 rows at most, a cut list is said. About one Haiku call per reading, free (shop core).
- "2 more" = a number on the card plus / minus a said number is accepted; anything else not said is asked.
- Order tasks are not learned as task chips; they still count as work in the night report. Both tables purged at 90 days.
- A sent order can be changed / taken back until it is ready; "bill opened" is marked. After a restart the card opened from
  the Staff button (no words) shows today's orders.

## 5. Not built
Orders read from a photo / WhatsApp screenshot into the card (only words), sending by itself every day, stock check.
