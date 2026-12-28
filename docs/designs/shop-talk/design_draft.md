# Shop talk: the shop's books without cards (owner 2026-12-24)

Owner: "if the card system comes back everything becomes cards"; earlier the same day: no fixed cards, no fixed words, for
My Business too; only the final bill is fixed. He said yes to doing dues, stock and attendance first and seeing them on his phone.

## What it is
- `backend/app/services/shop_talk.py`: one helper that reads the shop's own books fresh on every turn and talks.
- The model never writes. It calls `propose`; the question with exact figures is made in code; the write runs after the
  person's own yes (word, chip, or `confirm` when they agree in other words to something that was already waiting).
- Writes go through the same service calls as the old pages (`PosBills.settle`, `PosDuesFollowup.set_date`,
  `PosStore.stock_move`, `PosAttendance.mark`), so roles, history and audit stay. Repeats are harmless (`client_txn_id`).
- All the person's shops at once; a part their role does not include says "not allowed" and is never read.
- Money in an answer must stand in the records or in the person's words, else the model is asked again; "I wrote it" before
  a write is refused the same way.
- A reminder = a WhatsApp link with the words ready; the owner sends it himself.
- Dues are free for ever: no AI Credits on this path (a reserve made before routing is released).

## How words get there
1. The routing AI picks `chat_card: shop_talk` (offered instead of the three card keys). It writes no reply.
2. While the talk goes on, the next words go straight to it (no routing). It can `leave`; then the chat goes on as always.
3. The shop's ask bar in the chat hands its words over (`hint`).
Failure anywhere = the old card or answer, so no work stops.

## Who gets it
Staff and tester numbers first (`ASKODOX_SHOP_TALK` = testers | all | off). Server only: no phone patch.

## Second part (2026-12-24 evening, owner "Yes" again): prices, old bills, orders, salaries
- Prices: one item (`price`: the price itself, + rupees, or percent) and every item (`price_all`, the same rules as the bulk price
  page). The same yes twice never raises twice: the old and new prices are marked. The online listing follows.
- Old bills: `bills` reads days, one customer or one number. The total of a day is only for roles with `reports`.
- Salaries: `salaries` reads; advance, bonus, salary given (the whole month's sum worked out by the books) and the salary amount.
- Orders: running ones are in the records; take (some items may be missing), ready, on the way with whom, given, turn down.
  The question ends "shall I tell the customer?" because the customer is told. Print orders stay on their screen.
- A due paid for an order's bill moves that order on, as from the Bills page.

## Not in it yet
Adding a new worker or a new item, cancelling a bill or taking goods back, GST, closing the day, items kept by batch, taking the
money of an order while giving it, streaming the words. Cards that stay for now: new bill, new items, day close, marketing,
camera, GST.
