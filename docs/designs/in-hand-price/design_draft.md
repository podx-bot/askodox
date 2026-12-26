# What reaches the seller's hand (owner 2026-12-26)

Owner: when a seller puts a product, tell him at once every cost of selling it online, what is left in his hand, and what it might be on
other apps. One price holds everything (packing, delivery, GST); ASKODOX takes no commission. He gave Claude the whole of this to finish.

## Part 1 (this branch): the sums, by talk
- `backend/app/services/sell_price.py` = pure sums in paise: `in_hand`, `price_for` (the price that keeps a profit), `big_app`.
- Shop talk (`shop_talk.py`) read tool `in_hand`. No card, no page (rule: a new job = a part of the shop talk). Writes nothing.
- Rates are Command Center settings: `price.gateway_percent`, `price.food_gst_percent`, `price.food_app_percent`.
- Who pays GST: restaurant food = the app (CGST s. 9(5)); goods = the regular registered seller; unregistered / composition = no GST is
  ever cut in his name.
- Not told (delivery, packing, cost) = named, not guessed. Every answer is called an estimate.
- Compared with another app only for restaurant food: a big store takes no referral fee on many goods under Rs 1,000 now, so a general
  "we are cheaper" would be false.

- The customer comes and pays cash at the shop (owner 2026-12-26): no delivery, no payment fee = the saving is said, with the most the shop may
  take off and still have the same in hand. Restaurant food GST is still owed.

## Later parts, not built
0. Buyer's side of the same: on the item and the bill, "come and take it: Rs X" beside "delivered: Rs Y", only when the shop agreed to it.
   Offers in plain rupees ("Rs 80 off"), never "50% off up to Rs 80" (owner's video of a food app's own man calling that not honest).
2. Payment company for every online order: `escrow.py` already holds, releases and refunds through Razorpay Route (sandbox works, flag
   `payments.escrow` off). Needed: Route on the owner's Razorpay account, his CA's answers (GST on food and delivery, TDS), 24 h window
   (food 2 h), the food GST kept apart.
3. "For searching" discount on the bill (seller's own discount before paying, never credits).
4. Offer helper: combo, half plate, small gift, each with the profit before and after from `in_hand`; never an offer that loses.
5. CEO / CFO / GST helpers: one report a day from the books; they suggest, the owner says yes.

## Open for the owner's CA
Is the shop's own "for searching" discount free of extra GST; is delivery inside the price still to be paid apart; what falls on ASKODOX when the buyer
pays the shop's own UPI.
