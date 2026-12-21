import 'dart:math' as math;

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
  DateTime? _stillSince, _snapAt, _holdUntil;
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
    if (_holdUntil != null && now.isBefore(_holdUntil!)) {
      // board 11: the moving count just took the picture of these goods
      _snapped = cells;
      _done = true;
      return false;
    }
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
    _holdUntil = null;
  }

  /// Board 11: the moving count took the picture now; the goods coming to rest in the next 20 s are the same goods.
  void heldBy(DateTime now) => _holdUntil = now.add(const Duration(seconds: 20));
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


/// Board 12: a barcode read off the counter picture counts only when it looks like a product code (EAN / UPC /
/// a shop's own code). The shop's UPI QR on the counter ("upi://pay?...") and links are never product codes.
List<String> askodoxCounterProductCodes(Iterable<String> read) {
  final ok = RegExp(r'^[0-9A-Za-z\-]{6,32}$');
  final out = <String>[];
  for (final r in read) {
    final c = r.trim();
    if (ok.hasMatch(c) && !c.toLowerCase().startsWith('upi') && !out.contains(c)) out.add(c);
    if (out.length >= 8) break;
  }
  return out;
}

// ---------------------------------------------------------------------------------------------- board 11: moving goods
// Goods slid across the counter one by one (a belt, or a cashier passing them over): each thing that moves gets its
// own number, and it is counted ONCE, only after it crossed the line and was seen on the far side for a moment (or
// joined the pile there). The count rides with the one picture; it never bills by itself.

/// Looks on the far side before a crossing counts ("seen a little while after the line").
const askodoxCounterCrossLooks = 2;

/// No new crossing this long after the last one: the goods are done moving, take the picture.
const askodoxCounterMoveQuiet = Duration(seconds: 4);

class _CounterTrack {
  _CounterTrack(this.id, this.x, this.y, this.startRight);
  final int id;
  double x, y;
  final bool startRight;
  int farLooks = 0, missed = 0;
  bool counted = false;
}

/// The cells of one look that differ from the empty picture (brightness-normalised, like [askodoxEyesSpotDiff]) ->
/// blobs of at least two touching cells: (centre x 0..1, centre y 0..1).
List<(double, double)> askodoxCounterBlobs(List<num> ref, List<int> cells, int cols) {
  if (cols <= 0 || ref.isEmpty || ref.length != cells.length || cells.length % cols != 0) return const [];
  final rows = cells.length ~/ cols;
  final mr = ref.fold<double>(0, (a, v) => a + v) / ref.length;
  final mn = cells.fold<double>(0, (a, v) => a + v) / cells.length;
  final on = [for (var i = 0; i < cells.length; i++) ((cells[i] - mn) - (ref[i] - mr)).abs() >= askodoxEyesCellDelta];
  final seen = List<bool>.filled(cells.length, false);
  final out = <(double, double)>[];
  for (var i = 0; i < cells.length; i++) {
    if (!on[i] || seen[i]) continue;
    final stack = [i];
    seen[i] = true;
    var n = 0;
    var sx = 0.0, sy = 0.0;
    while (stack.isNotEmpty) {
      final j = stack.removeLast();
      final x = j % cols, y = j ~/ cols;
      n++;
      sx += x;
      sy += y;
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final nx = x + dx, ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= cols || ny >= rows) continue;
        final k = ny * cols + nx;
        if (on[k] && !seen[k]) {
          seen[k] = true;
          stack.add(k);
        }
      }
    }
    if (n >= 2) out.add(((sx / n + 0.5) / cols, (sy / n + 0.5) / rows));
  }
  return out;
}

/// Board 11: numbers each moving thing and counts the ones that crossed the line. Both ways are counted apart and the
/// bigger one is the count, so a hand going back empty is never a second item.
class AskodoxCounterMoving {
  AskodoxCounterMoving({this.line = 0.5});

  /// Where the line is across the counter zone (0 = left edge, 1 = right edge).
  final double line;
  final _tracks = <_CounterTrack>[];
  int _next = 1;
  int _right = 0, _left = 0;
  DateTime? _lastCross;

  /// Things numbered so far (for the run card).
  int get numbered => _next - 1;

  /// Things that crossed the line since the last picture.
  int get crossed => math.max(_right, _left);

  void _count(_CounterTrack t, DateTime now) {
    t.counted = true;
    if (t.startRight) {
      _left++;
    } else {
      _right++;
    }
    _lastCross = now;
  }

  /// One look at the zone (same cells as the hand-over watch; [cols] = cells across the zone).
  void feed(List<num> ref, List<int> cells, int cols, DateTime now) {
    final blobs = askodoxCounterBlobs(ref, cells, cols);
    final free = List<bool>.filled(blobs.length, true);
    final pairs = <(double, _CounterTrack, int)>[];
    for (final t in _tracks) {
      for (final (i, b) in blobs.indexed) {
        final d = math.sqrt(math.pow(b.$1 - t.x, 2) + math.pow(b.$2 - t.y, 2));
        if (d <= 0.3) pairs.add((d, t, i));
      }
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    final matched = <_CounterTrack>{};
    for (final (_, t, i) in pairs) {
      if (matched.contains(t) || !free[i]) continue;
      matched.add(t);
      free[i] = false;
      t.x = blobs[i].$1;
      t.y = blobs[i].$2;
      t.missed = 0;
      final far = (t.x >= line) != t.startRight;
      t.farLooks = far ? t.farLooks + 1 : 0;
      if (far && t.farLooks >= askodoxCounterCrossLooks && !t.counted) _count(t, now);
    }
    for (final t in _tracks.where((t) => !matched.contains(t)).toList()) {
      t.missed++;
      // it joined the pile on the far side: counted once, if it was seen there at all
      if (!t.counted && t.farLooks >= 1) _count(t, now);
      if (t.missed > 2) _tracks.remove(t);
    }
    for (final (i, b) in blobs.indexed) {
      if (free[i] && _tracks.length < 24) _tracks.add(_CounterTrack(_next++, b.$1, b.$2, b.$1 >= line));
    }
  }

  /// True when things crossed and then nothing crossed for [askodoxCounterMoveQuiet]: time for the one picture even
  /// if the goods never lie still (bagged straight away).
  bool due(DateTime now) => crossed > 0 && _lastCross != null && now.difference(_lastCross!) >= askodoxCounterMoveQuiet;

  /// The count for the picture being taken now; starts again at 0.
  int take() {
    final n = crossed;
    _right = 0;
    _left = 0;
    _lastCross = null;
    for (final t in _tracks) {
      if ((t.x >= line) != t.startRight) t.counted = true; // already in this picture
    }
    return n;
  }
}

/// Cells across a box on the look grid (the same rounding as [askodoxEyesCellsIn]).
int askodoxCounterCols(AskodoxEyesBox box, int w) {
  final x0 = (box.l * w).floor().clamp(0, w - 1), x1 = (box.r * w).ceil().clamp(x0 + 1, w);
  return (x1 - x0).toInt();
}
