# Home chat: redraw only what changes (speed fix 8)

Owner ask (2026-12-10, analysis item 8): the home chat screen (`askodox_primary_home_screen.dart`, ~9,200 lines,
one State of ~5,000 lines) may redraw the whole page for every streamed word.

## What the code does today
Three things change many times a second and each called `setState` on the whole page:
1. The growing answer while it is written (`_showStreamingReply`, every streamed piece; also each spoken part and the
   "let me check" line).
2. The read-aloud reveal (`_typeReveal` timer, 25-400 ms steps, up to 400 steps per reply).
3. The mic level bars while recording (`_sampleVoice`, every 200 ms).
Each `setState` rebuilds the full chat list, composer, cards, boards and overlays.

## Change (Dart only, Shorebird-patchable, no new screens)
- Each of the three values lives in a `ValueNotifier` (`_streamNote`, `_revealNote`, `_voiceTick`).
- Only the widget that shows it listens (`ValueListenableBuilder`): the streaming bubble, the revealed reply's
  text, the voice panel and the talk overlay.
- A full `setState` still happens when the streaming bubble appears or disappears (spinner vs bubble), when a
  reveal starts or ends, and for every other state change, so layout stays as before.
- Not a full file split: moving 9,000 lines is high-risk with no speed gain on its own; the gain comes from
  stopping the per-tick full redraws, which this does. Further splitting can follow piece by piece.

## Tests
All home tests (548) and the screens that embed home pass; `flutter analyze` clean.

## Change (FINAL after a fresh review: go)
- The three notifiers are disposed and the reveal timer cancelled in `dispose()` (review, low).
- Reviewer checked: no build code outside the new builders reads the fast-changing values; scroll still follows;
  reveal applies to the right turn; overlay positioning unchanged.
