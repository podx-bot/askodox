# Stock loop, slice 1 (counter camera P8, owner 2026-12-18, canvas board 14)

Owner: "inventory, stock analysis, purchasing, selling"; first the camera team (already built in #1046/#1047/#1052),
then this. The owner only says yes / no / stop; nothing is ordered or changed by itself.

## What it does
- Sales speed per tracked item from the shop's own stock moves: what left the shelf in the last
  `automation.stock_speed_days` (28), net of cancels and returns (kinds sale, recipe, cancel, return).
  A new item is measured over the days it has existed; under `automation.stock_min_days` (3) it gets no speed.
- "Running low" (the existing automations card, morning brief and agents read it) now also takes an item whose
  speed says it runs out within `automation.stock_soon_days` (7), even with no low mark. The order quantity is the
  larger of the old rule and `stock_cover_days` (14) of sales minus the shelf, in whole units. Still a DRAFT
  purchase order only; the owner checks and sends it.
- `stock_speed`: top 5 fast movers (a day, days left) and top 5 items that did not sell at all in a full window
  while stock sits on the shelf, biggest shelf value first. The slow card only suggests a lower price; "Change the
  price" opens the items page. "Not now" / "Do not show again" (`slow_stock`).
- Every number is a Command Center setting.

## Not in this slice
Camera count vs supplier bill count (the unload camera numbers stay sealed on the camera phone; the team report's
"goods came, no supplier bill" question already covers the money side), the in - sold - on-hand gap (needs a
counted stock), sending an order to a supplier (always the owner's own step).
