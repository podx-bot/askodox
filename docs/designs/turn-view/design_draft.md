# A short video walked round a thing -> turned by the buyer's finger, and zoomed (owner "Yes" 2026-12-31)

Owner: "a 10-15 second video can be done for everything, whatever the customer wants to see; and he can zoom in too."
Example that started it: a reel of a 3D laptop table. 3D making costs Rs 23-50 a thing; this costs no AI at all and shows the TRUE thing.

## What people do
- Seller: item page -> "photo and rates" sheet -> row "360" -> [take the video] (20 s at most) or [gallery]. One line of guidance: walk once
  round it slowly, or turn the thing in front of a still phone; good light; no people in it. Then the view opens: he turns and zooms it himself
  -> yes (it stands on the item) / change (take it again) / no. A saved one: [see] [take off].
- Buyer: the item's row in the shop's order page and in the shop's public link has a "360" button -> full page: one finger = turn, two
  fingers or a double tap = zoom, one finger while zoomed = move about. It turns once by itself so that people see it can turn.
- For EVERY kind of shop and item. Nothing pushes it on chicken or vegetables: it is one quiet row. The old item video (`has_clip`) stays.

## How (server: `services/turn_view.py`, routes in `routes/turn_view.py`)
1. Upload as a file (`api/uploaded.on_disk`), signed-in member with the `products` permission, 4-60 s of video (the first 40 s are used).
   ffmpeg only through `video_turns`. No AI, no credits, no plan.
2. `look`: 8 small grey pictures a second. The movement between neighbours, minus the hand's own shaking, is summed: standing still at the
   start or end adds nothing. 24 places at EQUAL movement (not equal time), each the sharpest of its near neighbours.
   Too little movement in all = refused, `still`; under 4 s = `short`; unreadable = `unreadable`. The page says what to do.
3. `closes`: does a picture after 55 % of the way look like the first one again? Then the circle ends there and it turns round and round.
   Not closed = it stops at both ends. Never pretend a full circle.
4. Two sizes: ONE sheet of 24 small pictures (432 px, about 0.5 MB, loaded first, turning is smooth) and 24 sharp ones (1440 px, about
   100-150 KB each), of which only the one that is being looked at is loaded, when the finger rests or zooms.
5. Files `item_turns/<32 hex>.webp` + `<32 hex>-NN.webp`, table `pos_product_turns` (product, shop, file, n, closed, w, h, at) and
   `pos_product_turn_drafts` (3 hours). The whole life is as `item_reels`: bucket by `media_store` (it must take `.webp` of this folder), let go
   with the item (30 days), the shop, the account; `tidy`; retention row; `volume.FOLDERS`.
6. Page `assets/app_files/turn-view.html`: plain canvas 2D, no library, no WebGL (works on small phones).
   App: `/api/turn-view/{file}` + `/all.webp` + `/{n}.webp`. The id is random; a draft or a saved turn of an active item is shown, else 404.
   Link: `/s/{slug}/360/{product}` + the same names (askodox.com passes only `/s/*` on). Pictures may be a redirect to the bucket: `img-src https:`.

## App
`lib/features/turn_view/turn_view.dart`: `askodoxOpenTurn` (whole screen over the tabs), `AskodoxTurnRow` (inside `AskodoxPosRatesCard`),
the look-and-decide page with `AskodoxYesNoStop`. The web view of the saree page is reused (`AskodoxPageWeb`). Picker source `turnvideo` (20 s).
Menu answer: `has_turn` + `turn` (the id). An older server = no field = no button.

## Honest limits
A shaking hand is seen a little; a mirror or glass shows the person who films; the size is not told by it. Shirt and dress shapes are not built:
the true garment on a dummy filmed once round says more (told to the owner).

## V2 after one fresh review -- wins over the lines above
- 7 files a thing, not 25: one sheet (24 x 360 px) + six files of four sharp pictures (1200 px each). Video 4-60 s; the camera stops at 20.
- The middle of the picture is measured by itself (a pot turning before a still phone); hardly any change = equal TIME instead of a refusal; `still` only
  when nothing changes at all. The circle closes only when the middle and the whole both look as at the start.
- The website needs its own block (two policies together would forbid the script) and is deployed with the server, before the patch.
- At the yes: "everyone can see it; is anybody's face in it?" A face check on the phone is left for later: he turns every side himself first.
- Words "తిప్పి చూడు", never the bare "360". A moving drawing teaches the filming. One side only is said before the yes.
- Upload twice: a new draft replaces the one before it; a yes said twice is one yes. No `client_txn_id`: nothing is counted or paid.
- Not taken: walking back again (the seller sees the jump himself), offering a picture as the item's photo (later).
