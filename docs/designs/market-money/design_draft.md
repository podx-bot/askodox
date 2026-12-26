# Commission way + one gateway (owner 2026-12-26)

Owner: "go fully to the commission way, the same way the famous apps do for each service; all issues are about money; customer care by AI."
Supersedes for these online orders: "0% commission", "software only", "each shop its own gateway". Counter / table / shop free core stay free.

## What the known apps do (looked up 2026-12-26)
- Food: a share of each order (18-28% commonly quoted) + 18% GST on it + about 2% payment fee, paid out weekly.
- Goods: Meesho 0% everywhere; Amazon / Flipkart 0% on most things under Rs 1,000, a share above.
- Rides: Rapido / Uber auto take a small fee a day, not a share. Home services: 8.5-25% (Urban Company, published 2021).

## Sums = `market_money.py` (this change): pure, no money moves, no route yet
paid = seller + rider + government + payment company + ASKODOX, always. Rates in Command Center `market.*` (start = low end).
`open` = a CA must confirm; `ready` False = never charged.

## BLOCKER for one gateway
Splitting one payment to many sellers: Razorpay Route asks a yearly turnover above Rs 40 lakh (RBI directions 2025); Cashfree Easy Split
publishes no limit but the RBI rule may apply to it too -> ask them in writing. Until a partner says yes: escrow stays sandbox.
Cash on delivery never goes through the partner's escrow account: the seller owes (`owes`), collected weekly, else only online orders.

## Order of building
1. Sums (done). 2. A demo order shows the sum to the seller. 3. Money care by AI: reads order, payment, photo; offers inside
`give_back`; customer's yes; above a limit or a second refusal -> a person of ASKODOX. 4. `escrow.py` uses the sums, sandbox.
5. Partner approval + CA -> live. 6. Weekly statement, TCS / TDS report.

## Review
Not reviewed by fresh eyes yet: must be done before step 3 touches a route.
