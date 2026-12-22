# Offer notifications made by ASKODOX (owner 2026-12-22, "Yes" on the picture)

The paid notification existed (`notice_broadcast.py`, `/notices/new`) but was a form nobody found. Now ASKODOX does the
work; the shop owner says yes / change / no.

1. **Place**: ONE card on top of the My Business Home (`AskodoxOfferHomeCard`, `GET /api/notices/home`). Kinds: `result`
   (last offer, 3 h to 3 days after), `offer`, `grow` (nobody to tell: share the shop link, once a week). Quiet 21-08; nothing
   after one was sent today; no = till tomorrow, three no's in a row = a week. Also by words in the chat (`send_offer`).
2. **What** (`NoticeOffers._candidates`): the owner's offer on an item -> a price really lowered in 3 days -> a new item ->
   what sells -> any priced item. Only items a customer can buy today. Never a discount, "today only" or count that is not
   in the shop's records; from the owner's words, a number that is neither theirs nor in the item list drops the AI text.
3. **Picture**: the item's own photo, else a drawn poster (free, no AI picture).
4. **Who**: followers + 3 / 5 / 10 km around the SHOP's pin (not where the owner stands), the smallest circle with 50 people.
5. **Price**: `notices.rate_paise` (10) x people; free while AI Credits charging is off; not delivered = given back.
6. **Receiver**: `/notice/:id` = picture, Order / Call / Directions (only what the shop made public), "turn off"; the offers
   got stay 30 days on Updates.
7. **Result**: reached / opened / orders placed by people who opened it, after they opened it (cancelled ones out). One push
   after 3 hours. "Send again" from the next day; an ended offer's old words never go out again.
   A price that stood under a day, or fell by more than half, is a corrected mistake, never "less now". No map pin =
   followers only. Shop closed on ASKODOX = nothing offered. Call / map switched off on the shop link = off here.
8. Kept 180 days, removed with the account. The sender sees counts, never names.

Not built: sending by itself on a chosen day, paid boosts, more than one shop in one offer.
