# The item page a buyer sees (owner 2026-12-31)

Owner, on a reel's two burger pages: "see how good this looks; ours must look like that"; then on our pictures: "you took the chat
box and the side button away; those must stay. On such inner pages keep the look and put a small mic into the side button. An
ordinary photo must become clean and well lit by itself."

## 1. The page
- A tap on an item's picture or name in the shop's menu opens it; `+` in the row still adds one at once (fast way stays).
- Big photo (up to 5, swiped), back, share, like; on the photo: video, turn, on me, bargain (only what the item really has).
- Name, price, two lines about it, stars. Three small boxes: when it comes, delivery charge, the shop. A box without a true
  value is not drawn (the time comes from `delivery_promise`, never typed here).
- `How much?` for goods by weight / litre / metre (half, one, two), the shop's CHOICES (size, cut ...), its EXTRAS with a price.
- Below: - 1 + and ONE gold button with the money.
- New look only (`AskodoxLook.fresh`), like every page of the new look; old look = the row as it was.

## 2. Choices and extras: one mechanism for all 213 kinds
- A shop's item may have up to 4 groups of up to 8 answers. An answer costs 0 or more ON TOP of the item's price (the item's own
  price = its smallest size). `one` = one answer, `many` = any of them.
- Ready groups per kind of shop: data `assets/kit_choices.txt`, no prices in it. The owner taps the ones he has and says prices.
- An answer without a price = words on the line (kitchen, packet, bill page). An answer with a price = its OWN line of the bill, a
  hidden service item of the shop (as the delivery charge is), so GST, offers, table bills, returns, day close need nothing new.
- In a `one` group the price goes with the quantity (boneless +60 a kilo); in `many` with the count (an egg a plate), once for
  goods by weight.
- The server alone says the price. An unknown or taken-away answer = 409 `choice` (the page is read again), never a guess.
- Orders from older apps, voice and links carry no choices: the item's own price, as before.
- Two different ways of one item in one order (a full with egg, a single) = two lines.

## 3. The photo
- After "take photo" / "gallery" the photo is saved, then `POST .../photo/neat` makes the same photo with good light and a tidy
  place. Before / after side by side: yes / change / no. Nothing is replaced without the yes.
- THE THING IS NEVER CHANGED (prompt `NEAT`): same pieces, amount, colour, words on a packet. A buyer must get what the photo shows.
- Counted like every picture of a person (`image_studio_uses`, AI Credits). No picture AI or today's free ones used up = light
  and colour put right by code (`light_only`), free, said so.

## 4. The mic at the side
- `AskodoxSideMic`: on a page that asks for it the bottom bar is not drawn; the gold tab gets a small mic beside its arrow. Its
  words go where the bar's words go (same brain, same answers, same chips at the tab). Every other page keeps the bar.

## Not in it
- The chat's menu card, the shop link page and the cart of many shops take the item without choices (the page is where one chooses).
- A stock of its own for each size.
