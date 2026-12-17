# Brownie talks (owner 2026-12-17)

Owner: "why a video mark under Brownie? It must be like the talking cat, with the original photos" and "repeat my words,
response my words".

1. Brownie (`puppy`) is a friend like the others: tap -> yes / no -> his page. No play mark, no separate video button.
2. He is a real dog in short loops with no sound, cut from the 8 clips already made (no new cost): quiet, talking, laughing.
   `brownie_face.dart` shows the loop of the pose, his photo until it is here. Feeding plays the real eating clip once,
   then "yum". A better talking loop = add `pet-brownie-talk-v2.mp4` on the server (asked last, swapped in when it is there): no patch.
3. Every friend repeats the words (free, as before), then ANSWERS: POST `/api/buddy/answer` hears the same recording once,
   one short model line, the app's one voice in the pet's pitch. Asked together with the repeat so it is ready sooner.
4. An answer costs a little (listening + model + voice): 25 a person a day, 500 for the whole app (`buddy.DAILY`). Over the
   cap, no net or no words = the friend only repeats, nothing is said about it.
5. A cry for help gets the fixed help line in the plain voice, never a joke. Kids mode has stricter words. No numbers, links,
   bad words. Nothing said is stored or logged.
6. The share video of Brownie uses his talking loop, not a drawing.

Not done: lip sync to each letter; the person's OWN pet as a talking friend (needs a made loop per pet = money per pet).

Fresh review (1 reviewer, 13 findings): all fixed except two accepted: up to 4 small video players on his page (a broken one
is hidden), and the old app's drawn puppy "Banti" gets the real dog in its share video.

## Same evening: she does what is asked (owner 2026-12-17 22:02)
- No repeating first: the answer comes at once; the words are said back only when no answer came.
- The answer model may start with `[do:<id>]` (`buddy_acts.py`, decided by meaning, no word list); the app plays that clip under her voice. An act whose clip is not on the server is never offered: adding the file needs no patch.
- The separate "Walk, party" strip is gone (owner: not needed); "My own pet's video" moved to the picker.
- Touch = tickle clip, page open / after food = tail, left alone 20 s = tail / joy, hungry on an empty tummy, asleep at night (6 times at most). Any tap ends what she is doing.
