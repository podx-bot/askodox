# "ఈ వస్తువు పెట్టనా?" -- should I stock this item? (owner 2026-12-24)

Owner, after a reel on 162 e-commerce skills: yes to the card; "we have almost no users, so take the data of what is
happening OUTSIDE and act on that". The skills repo (nexscope-ai/eCommerce-Skills, MIT) is instructions for US / China
marketplaces with no live prices; nothing is copied from it.

## 1. What the person gets
A seller (or someone about to sell) says "స్టీల్ బాటిల్ పెట్టనా? 320 కి వస్తుంది" or "నా కిరాణాలో కొత్తగా ఏం పెట్టాలి?".
The chat answers with numbers from outside, a verdict, a selling price, what is left on each piece, and one chip that
puts the item in the shop. No question is asked first; a missing buying price gives "buy it under ₹X" instead.

## 2. How it starts
`ai_choice.MAKE` gets `stock_check` + one meaning line (seller side: is this ITEM worth selling / what new item should I
sell / at what price would it sell). A buyer asking "should I buy this for myself" is NOT this. `idea_check` stays for a
whole new business. No word list. Hook `_with_stock_check` runs right after `_with_idea_check`, never both.

## 3. Data (`backend/app/services/stock_check.py`)
1. One `write_text`: {item, query (English shopping words), kind (map search words), place, cost, price, unit, browse}.
   cost / price only when the person SAID them: the number must stand in their words, else dropped.
2. Outside prices: `SerperWebSearchProvider.shopping(query)` -> POST google.serper.dev/shopping, gl=in: title, shop,
   price, rating, ratingCount, link. Same key, cache, budget and failure handling as search.
   Nothing back -> web search chain "<query> price"; Rs figures in titles / snippets, no review counts.
3. One `write_text` picks the row numbers that are the SAME kind and size of item (no spares, bulk packs, other sizes).
4. Google Maps shops nearby of that kind (only when a place was said). ASKODOX searches only when there are any.
Browse (no item named): web search "best selling <kind> items India <year>" -> one `write_text` names 4 items -> each
goes through 2-3 -> listed by review count. At most 4 shopping calls.

## 4. Sums (code, never the model)
- fewer than 3 same-item prices -> verdict `unknown`: says outside prices were not found, no number is guessed.
- usual price = median of the picked prices, range = lowest..highest after dropping prices under 0.4x or over 2.5x median.
- suggested price = usual price rounded DOWN to a normal step.
- buyers = sum of review counts: >= 1000 many, >= 100 some, > 0 few, no counts = "not known" (never "few").
- left on each = suggested price - cost (or the person's own price - cost); percent of the selling price.
- verdict: cost known and left < 10 % -> `no`; buyers few or not known -> `small` (bring 2-3 pieces first);
  left < 20 % -> `small`; else `go`. Cost unknown -> verdict by buyers only + "good only if you get it under ₹(price x 0.8)".

## 5. Words
Caution, never blame. Every figure says it comes from outside sites today; reviews = people who bought AND wrote, not
sales; before GST, transport and rent. Never "sure to sell". te + en labels (others get English labels, as idea_check).
Online shops are named with their links only as sources (max 3); ASKODOX's own shops are never named or counted.

## 6. Finish
Verdict go / small + `seller_mode`: chip "<item> ₹<price> కి నా షాప్‌లో పెట్టు" -> the brain's existing `shop_items` /
`sell_listing` card asks అవును / సరిచెయ్యి / కాదు. Other chips: "ధర మార్చి చూడు" and for browse one chip per item.
No new page, no Dart change: server only.

## 7. Failure
No model, no key, provider down: the ordinary answer stays; `unknown` only when the search itself worked.

## 8. BINDING after 2 fresh reviews (wins over 1-7)
- UNITS: cost, own price and every outside price carry qty + unit; code turns them into price per g / ml / piece and back
  to the pack the person sells. Units that do not match = cost treated as unknown and said so.
- NUMBERS: the model returns the words it read a cost from (`cost_quote`); the quote must stand in the person's own words
  (this turn or their last ones), so spoken numbers work. An outside price must stand in its own row.
- PRICE for the verdict = the LOWER of the person's price and the outside price; own price above the range is said.
- OUTSIDE PRICES need 3 different shops AFTER odd prices are dropped, then the median is taken again.
- KINDS (`daily` thin margin, `normal`, `spoils`, `sizes`): daily never "no" unless nothing is left; spoils / sizes never
  "go". No cost = no verdict, only "good if you get it under ₹X".
- BUYERS = the highest single review count, never a sum; said as online, whole country. Even `go` says start small.
- NOT SOLD ONLINE like for like (fresh, cooked, services): no online price; nearby shops + the person's own sum + ask
  today's local rate.
- LICENCE: `banned` (or the staff's prohibited terms on item + query) = no numbers, no chip. `needed` = licence line first,
  never go, no add chip. Packed goods: never above the printed MRP.
- REPLY SAFETY: skipped on refuse / unsafe / safety override; on success the deal fields and any card are cleared. The routing
  AI writes one neutral line for this make; a failure adds one honest line.
- CHIPS: at most 40 letters, always 2+, each one carries its whole ask ("<item> పెట్టనా?", "₹290 కి ఇస్తే పెట్టనా?").
- BROWSE: names, prices in parallel, ONE pick call. Shopping has its own breaker, so its failure never stops search.
- Rate limit `stock_check` 6 a minute. Not done: spoken-first streaming clash (same as idea check today), GST sums.
