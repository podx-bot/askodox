# One photo of a saree -> a 360 view (owner 2026-12-25)

Owner: "show one photo in a full 360 view; tell the seller I can put a voice behind it; tell the user: add your photo, I show whether it suits you."

## How
- ONE shape for every saree: `saree-drape-v1.bin` (pleats, pallu over the left shoulder, blouse, tassels; positions, normals, soft shadow, cloth
  coordinates; 1 MB, fetched once). Made by `tool/saree_360/drape.py` (needs `pip install bpy`): `python3 drape.py wine out export 640 8`.
- `cloth-view.html` draws it on the phone (WebGL2, no library): finger = turn, two fingers = nearer, turns by itself until touched. No WebGL = the photo.
- From the person's photo only the CLOTH: one Haiku look gives the four corners of the flattest piece without hands or faces + the words; Pillow
  straightens it, takes the folds' shadows off and repeats it (`cloth_view.py`). No picture maker, no video: about one small AI look a saree.
- Seller: photo -> view -> "shall I put my voice behind it?" (hear / change the words) -> price -> it stands in the demo saree shop.
- Buyer: a thing marked 360 is tapped -> turns; hear the seller; "show it on me" = the existing try-on with the front picture.

## Honest limits
- The drape is the same for all; borders and a separate pallu design are not placed where they really are yet (the piece repeats). A dark photo gives dull
  colours: said on the screen, another photo asked.
- The photo itself is never kept; the cloth piece 30 days. The owner's two ready sarees hold only the print, no person, no shop name.
- Staff + testers only.

## Next
Border and pallu taken from a second photo; the same way for other goods (shirt, kurta, curtain on their own shapes; hard goods need another method).

Decided without fresh reviewers: a tester-only page in the demo shop, no money, nothing public but the view page itself.
