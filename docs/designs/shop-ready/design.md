# The shop-ready agent (owner 2027-01-01)

Owner: "People who come to us will not upload each product and do all this. We do it all: they say a chicken shop, and the items, rates,
quantity and details are nearly all filled, ready to use. Rates they do not like, they change. Create a special agent for this."

## What it does
1. Kind of shop (Business Kit picks) -> items + units + questions (data that stands already: kit_items / kit_details / kit_choices).
2. `shop_ready.py` adds what was missing: a starting RATE and DETAILS per item. 3+ other ASKODOX shops -> `rate_estimate`; else one web search per
   kind + State and the AI in parts of 20. Kept per kind + State (7 days fresh goods, 30 others): the next such shop waits for nothing, costs nothing.
3. Page `/pos/:id/ready` ("Fill my shop"): the whole list with rates. Tap = change the rate / "I do not sell this". ONE yes = all in.
4. A shop that stands already: only what is EMPTY is filled. His own price, detail, question never changes.

## Never
- Nothing in the shop before the yes. A rate is always called an estimate.
- No guess for gold, medicines, fuel, vehicles, land, work measured first ("ask the price").
- Brand, quality, expiry, delivery, licence are the shop's own word: left empty.
- A buyer's question whose answers change the price (size, extra) is not added by itself.

## The lines a buyer reads, and Google (owner 2027-01-01, second part)
- Two plain lines per item in the language of the State. What only the shop may say (best, fresh today, guaranteed, organic) is dropped by code.
- He sees them in the list before the yes and can rewrite them. Medicines and deals: none.
- A shop's page is found on Google only by `shop_seo.may_show`; the owner has a switch on the link page.

## Where it opens
After a shop is made (auto setup), the empty Items list and its chip, and by words in the chat (action `shop_ready`, only for apps that send the
capability `shop_ready`).

## Not built
A picture per item (an AI picture per item costs money: owner's decision). The same inside the chat as a talk.
