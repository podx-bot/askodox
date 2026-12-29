# A camera that stays (part 3 of four-videos) -- 2026-12-29

**For:** a shop with a camera that stays (DVR, IP camera, old phone). **Done when:** he knows how to put it so that it is not lost, and hears at once when it sees nothing.

## A. The camera sees nothing any more
`AskodoxEyesSight` (pure, `eyes_logic.dart`), fed with the small grey picture every camera already gives; nothing new leaves the phone but a sealed line.
- *covered* = the picture had shapes and is now one flat grey; *turned* = the whole picture is another one (`askodoxEyesTurned`, light evened out). Both only
  after 60 seconds and three looks, never from the first five minutes for *turned* (the usual view must be known first). A camera that turns back by itself
  (PTZ with a saved place) is never told as turned.
- Lights out is not a cover: a DARK flat picture is not told when another camera went dark too, nor in the last two hours before closing time. The words
  stay honest: "ఏమీ కనిపించడం లేదు. ఏదో అడ్డం ఉందేమో, లైట్లు ఆగి ఉండొచ్చు."
- Only by day (the shop's own hours). At night the guard rings on the movement that covering it makes.
- A camera that is only a night guard gets one small look now and then by day for this alone.
- Told once; seen again = the line gets its end time, no second push. A new place that stays 15 minutes is taken as the usual view.
- Owner and managers: one push (`hint: blind`, at most one every ten minutes a shop) and a line on the camera eyes page for a day. Nobody is blamed or named.
## B. How to put it
One picture drawn by us, five numbers, five short lines, in a sheet opened from the camera page's folded part
("CCTV, పాత ఫోన్, రిపోర్ట్" -> "కెమెరా ఎలా పెట్టాలి?"): shown when asked for, so the page does not grow and asks nothing.
## C. Not built
Watching for a cut wire while the phone itself is off (the server already says "the camera phone is quiet" at night), sound, any picture sent.
Limits to tell him: a small turn is not noticed; it works while the camera phone runs.
