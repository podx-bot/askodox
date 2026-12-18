import 'eyes_logic.dart';
import 'eyes_spots.dart';

// COUNTER CAMERA (owner 2026-12-18, docs/designs/counter-camera/design_draft.md, binding 13). Pure logic, no Flutter:
// when goods are put down on the bill counter and stay still, the camera phone takes ONE picture and asks the server
// "బిల్లు వేయనా?". Nothing here leaves the phone; the runner sends the one picture (PIN pad and faces blurred first).

/// A state is STILL when two looks this far apart differ from each other by less than [askodoxCounterStillShare].
const askodoxCounterStillFor = Duration(milliseconds: 1500);
const askodoxCounterStillShare = 0.04;

/// A still counter is worth a picture when it differs this much from the empty picture AND from the last picture.
const askodoxCounterSnapShare = 0.03;

/// At least this long between two pictures of one counter.
const askodoxCounterSnapGap = Duration(seconds: 4);

/// The empty picture can't follow the day light while the counter is never empty this long: ask for a new one.
const askodoxCounterStaleAfter = Duration(hours: 3);

/// Watches one counter_bill spot's cells and says when to take the one hand-over picture.
class AskodoxCounterHandover {
  List<int>? _last, _snapped;
  DateTime? _stillSince, _snapAt;
  int _looks = 0;
  bool _done = false;

  /// Pictures taken so far (for the run card).
  int snaps = 0;

  /// One look at the spot: [ref] = its empty picture's cells, [cells] = the same cells now. True = take the picture
  /// now (once for each new still state).
  bool feed(List<num> ref, List<int> cells, DateTime now) {
    if (ref.isEmpty || ref.length != cells.length) return false;
    final last = _last;
    _last = cells;
    if (last == null || last.length != cells.length || askodoxEyesSpotDiff(last, cells) >= askodoxCounterStillShare) {
      // something moved: a new state starts
      _stillSince = now;
      _looks = 1;
      _done = false;
      return false;
    }
    _looks++;
    if (_done || _looks < 2 || now.difference(_stillSince!) < askodoxCounterStillFor) return false;
    if (askodoxEyesSpotDiff(ref, cells) < askodoxCounterSnapShare) {
      // the counter is empty again: the same goods put down next time get their own picture
      _snapped = null;
      _done = true;
      return false;
    }
    final prev = _snapped;
    if (prev != null && prev.length == cells.length && askodoxEyesSpotDiff(prev, cells) < askodoxCounterSnapShare) {
      _done = true; // the same goods still lying there: already asked
      return false;
    }
    if (_snapAt != null && now.difference(_snapAt!) < askodoxCounterSnapGap) return false; // try again next look
    _snapped = cells;
    _snapAt = now;
    _done = true;
    snaps++;
    return true;
  }

  /// The picture could not be sent: the goods still lying there get another try on the next still look.
  void forget() {
    _snapped = null;
    _done = false;
  }
}

/// The run card's warning: the counter has not been seen empty for [askodoxCounterStaleAfter], so its empty picture
/// could not follow the light.
bool askodoxCounterStale(AskodoxEyesSpotWatch w, DateTime now) {
  final since = w.busySince;
  return since != null && now.difference(since) >= askodoxCounterStaleAfter;
}

/// The hand-over zone a counter_bill spot starts with when the AI did not find one.
const askodoxCounterDefaultBox = AskodoxEyesBox(0.15, 0.25, 0.85, 0.95);

/// A box grown by [share] of its size on each side, kept inside 0..1.
AskodoxEyesBox askodoxCounterGrow(AskodoxEyesBox b, [double share = 0.1]) {
  final dx = (b.r - b.l) * share, dy = (b.b - b.t) * share;
  double c(double v) => v.clamp(0.0, 1.0);
  return AskodoxEyesBox(c(b.l - dx), c(b.t - dy), c(b.r + dx), c(b.b + dy));
}
