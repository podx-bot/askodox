# Something needed now: ride, parcel, order, a work at home (demo, owner 2026-12-25)

Owner: "On demand: AC repair and such workers, delivery, Rapido, cabs, food delivery, grocery delivery. Prepare some demo tests for these too, we will do them."
And, from the day before: no fixed cards, only the last paper; the brain must know what to show whom.

## What it is
`/shopkeeper-talk?mode=demand`, fourth side of the demo page, staff + testers. The tester speaks as each person in turn (customer, shop, the one who comes, the agency); ASKODOX's AI talks with
each about ONE job. Nobody is sent, no money goes, nothing is written into the real engines.

## Four ways, not trades
`WAYS` in `demand_talk.py`: `ride` (a person is taken), `parcel` (a thing is taken), `order` (things come from a shop), `visit` (somebody comes and works). A new trade (carpenter, beauty at home,
tempo, medicines) needs no code; the AI picks the way by meaning and says the trade's own word (`worker_called`). A new WAY is one row.

The way: need -> slip (yes) -> order: the shop has it all? -> people near by, one after another -> comes -> there -> under way or working -> paid -> handed over -> stars; a trouble at any time -> agency -> yes.

## Code decides, the AI talks
- Prices: `fare_estimate` (three plain numbers; never "fair / medium / high" words, owner). A visit: a fee for coming, half to double, NOT charged on top when the work is done.
- More than the third number = the customer is asked first. Under the minimum or over double = refused.
- Parts and labour of a repair, an amount given back, minutes of the shop: only what that person said. Nothing is worked on before the customer's yes.
- The customer's number (4 digits): ride = said on sitting in; parcel / order = said at the door after the money. Only the customer sees it; a wrong one moves nothing.
- Money never before (owner). Cash: which note, so the change comes along (owner: "the fight about change"). ASKODOX holds no money.
- Cancel: free until somebody has started, then the small amount of `cancel_fee` / Rs 50 for a visit, the whole coming fee when he stands there. Not possible under way.
- A trouble: both sides heard, no blame, ways to settle shown to the agency only; the customer says yes or no (rules of [fair disputes], owner 2026-12-25).
- Danger words: 112 / 108 / 101 / 1906 in the first sentence, also when the model is down. No repair instructions.
- `wrong_words` keeps back: rupees that stand nowhere, "he is found" before it is true, the number to anybody else, an invented phone number, asking for a PIN or card.

## App
`AskodoxCareTalkScreen(demand: true)`: the same screen as the hospital; the people come from the server (`sides`), no photo button. Shop side only for an order.

## Not built / next
- Real: the same talk writes into `delivery_jobs` / `pos_delivery_jobs` / `dispatch` / `pos_bookings`; live place of the one who comes; outside apps opened by link when nobody is found.
- Km is the AI's estimate in the demo (the real one uses Routes).
- Photo of the broken thing or the parcel. Several stops. Sharing the ride with the family.
