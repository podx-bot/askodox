# Shopkeeper talk: no fixed cards, one free talk, only the checkout is fixed (owner 2026-12-24)

Owner: "fixed cards from the start make it a normal app. In the chat it must feel like talking face to face with a
shopkeeper. The checkout may be fixed." And: "Claude be the seller, I am the buyer; make a demo shop at once for whatever
I ask, in the ASKODOX app, so we test many kinds of talk."

## Method (the difference from `chat_card`)
Today the brain picks ONE card per message. Here the model TALKS and uses tools in a loop until this turn is done:
`open_shop` (demo goods) -> `show_goods` (pictures inside the talk) -> `checkout` (the only fixed thing). No step order, no
size picker, no buttons in the talk. The same loop serves real shops later: only the shelf source changes.

## Facts are never the model's
- The shelf (price, stock, options, offers, delivery fee, lowest price) is frozen when the shop opens and stored; every
  later turn reads it from the store. The checkout is worked out in code: stock, option, price between lowest and
  marked price, one offer whose condition is met, delivery fee, total. A wrong call goes back to the model as an error.
- The lowest price is the seller's secret and never leaves the server.

## Demo safety
- Staff + tester numbers only; `/shopkeeper-talk` page says "demo" on top and on the checkout; yes = nothing is ordered,
  no money, nobody is told. No route here touches orders, payments or real shops.
- Medicines needing a prescription, liquor, tobacco, weapons and illegal goods are refused by the prompt.
- Kept 30 days, removed with the account. Staff reader `GET /admin/cc/shopkeeper-talks` (analytics:view) so Claude can
  study a talk after the owner says "చూడు".

## Cost
Haiku; tokens of every turn are stored with the talk, so a whole purchase has a measured cost.
Real-model check: `backend/tools/chat_quality/shopkeeper_check.py` (workflow `shopkeeper-check.yml`).

## Next (not in this change)
Real shops' shelves in the Home chat, then the seller side (stock, dues, staff) on the same loop.

## Review note
No fresh reviewers were run: a staff-only test page that writes nothing outside its own table.

## After the yes (owner 2026-12-25: "your bill is ready, after dispatch I give you updates, where the delivery is")
- The yes takes the order in code (`shopkeeper_order.new`), then the seller speaks in his own words: bill ready, what happens now, "I will tell
  you". A silent model gets a plain line; the order never waits for it.
- The journey is DATA (`WAYS`: home, parcel by courier, visit, pickup, booked) and the clock: step, km, minutes are worked out in code; about two
  minutes in the demo. The seller only words it; made-up km / minutes are refused (`made_up_way`).
- He speaks first at each step: the app asks (`tick`) when `news_in` seconds are over. No news = no model call, no turn counted. Never while the person
  talks; spoken when the talk is by voice. News never closes an open bill or lead card.
- "Where is it?" at any time; cancel / another address only while it is in the shop (`change_order`). Stars once it has come.
- On the screen only the finished bill grows (its steps + how far): the checkout stays the one fixed thing.
- Real shops: same words over the real order (`pos_frontdesk` stages, `trip_live` position) instead of `WAYS`. Not in this change.
- Decided without fresh reviewers: a staff-only practice page that writes nothing outside its own table.
