# Cameras that explain themselves and work together (owner 2026-12-25)

His words: "When a camera is put somewhere it must say: I see these things from here, so I can catch only this. What do you
want to know? Then say whether this view does it, or another view, position or camera is needed. Show the position in a
picture and keep the setup open until it matches." And: "the scale phone reads the scale and takes the customer's order on
its other side, the cash phone sees the money, they tell each other, and the bill matches. One camera helps the other."
And: "a sign when the order is done; an open hand happens all the time, so it must be a unique one." He said yes to the four
pictures (setup, phones together, change trick, one hand sign) on 2026-12-25.

## Pieces, in this order
1. **The view talk (this change).** After the phone is stood: what I see / what I can / what I cannot; "what do you want to
   know?"; is this place right for that work; where to stand it (a drawing); look again by itself until it is right.
2. **Money of one sale** (`counter_cash.py`): notes read above the counter, one running sum a sale, a difference said at once
   as a sum, never as a person. The readers are in this change, measured; nothing uses them yet.
3. **The order done sign** (`hand_sign.py`): thumb and little finger out, asked for only while a bill waits for a yes.
4. **One sale, many phones**: order (desk phone) + weight (scale spot) + money (counter notes / payment notice) on the ONE
   card that exists already (`counter_camera.asks`), with the difference on it.

## Piece 1
- `_Step.view` after "the phone is placed": one picture, faces blurred on the phone, POST `.../camera-eyes/view-look`
  {data, want}. The AI says what it sees, can and cannot, and where the wanted thing is in the picture; CODE decides the move
  (closer / farther / left / right / up / down) from that box, never the AI.
- No job yet: his words on the bar (`eyesSay`) or a chip. A job no camera of this shop does is said so.
- Not right: drawing by the way of the work (above the counter / close to the digits / high on the wall) + one spoken line;
  the page looks again by itself when the picture has CHANGED and stands still, at most 12 times a setup.
- కాదు on "shall I show you?" = keep it here; the plan card still asks for its own yes. Nothing gets stuck: no net, no AI,
  a children / patients / private room shop = the old way.
- Old phones and DVR cameras: still the plan card only (each says its one job). The talk for them = later.

## Measured with the real model (2026-12-25, `counter-eyes-check.yml`)
- Notes: 20 of 20 real photos of 3-4 notes; 60 made-up counter pictures (turned, folded, covered, dim): every wrong one was
  said as "not certain", none was wrongly certain. That needed the colour + digits rule; the plain count prompt was
  certain and wrong 7 times in 40.
- Sign: found in 2 of 3 pictures; 1 other hand of 96 looks was taken for it. So it counts only on two looks one after the
  other, and only while a bill waits.
- NOT measured: who gave the note (customer or seller), notes in a moving hand, a real shop's light. Needs his own video
  from above the counter before piece 2 is switched on.

## Change trick, the sum
Item 80. In 500, out 420, out 500, in 80 -> in 580, out 920: the box is 340 less instead of 80 more = 420 short.
