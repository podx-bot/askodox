import 'dart:math' as math;

import '../camera_ai/ai_detect.dart' show AskodoxAiThing;
import 'eyes_logic.dart';

// CAMERA EYES phase 3 G (docs/designs/camera-eyes-3, part G + V2): people counts from the on-phone AI (camera AI's
// object finder, already on the phone for camera AI). Counts only: never names, faces or who. Nothing leaves the phone.

/// The prefs key for the one-time "download the AI file for people counts?" answer on this phone.
const askodoxEyesPeopleAskPrefs = 'askodox.eyes.peopleAsk.v1';

/// The picture the AI is shown for a spot: the spot grown by 20% of its size on each side (whole bodies), in the frame.
AskodoxEyesBox askodoxEyesPeopleCrop(AskodoxEyesBox b) {
  final dx = (b.r - b.l) * 0.2, dy = (b.b - b.t) * 0.2;
  return AskodoxEyesBox(
      math.max(0, b.l - dx), math.max(0, b.t - dy), math.min(1, b.r + dx), math.min(1, b.b + dy));
}

/// People found in the [crop] picture (things' boxes are 0..1 of the crop) whose middle is inside [spot] (0..1 of the
/// frame), score at least [minScore].
int askodoxEyesPeopleIn(List<AskodoxAiThing> things, AskodoxEyesBox crop, AskodoxEyesBox spot,
    {double minScore = 0.5}) {
  final w = crop.r - crop.l, h = crop.b - crop.t;
  var n = 0;
  for (final t in things) {
    if (t.label != 'person' || t.score < minScore) continue;
    if (spot.has(crop.l + t.cx * w, crop.t + t.cy * h)) n++;
  }
  return n;
}

/// Whether the camera phone may run a people count now: the AI file is there, the phone is not warm and its battery
/// is not low ([heat] / [lowBattery] from the camera pages' device health rule).
bool askodoxEyesPeopleOk({required bool loaded, required int heat, required bool lowBattery}) =>
    loaded && heat < 1 && !lowBattery;

// ------------------------------------------------------------------------------------------------ crowd counting
// Owner 2026-12-20 (his rush / hotel videos): in a crowd the AI shown the whole picture at once (320 x 320) misses the
// small people far away. "ముక్కలుగా చూడటం": the whole picture first (big, near people), then overlapping pieces, each
// shown to the AI at full size (small, far people). The owner's choice per phone, with a caution: it heats the phone.
// Measured on his supermarket video: 4 -> 12 people in one crowded look, 2 -> 5 at the exit.

/// The prefs key for this phone's "count crowds piece by piece?" answer ('yes', 'charging' = only on the charger,
/// 'no'; '' = not asked).
const askodoxEyesCrowdAskPrefs = 'askodox.eyes.crowdAsk.v1';

/// A spot this big (share of the frame) or bigger is counted piece by piece when crowd counting is on.
const askodoxEyesCrowdTileArea = 0.12;

/// The overlapping pieces of [area] (0..1 of the frame): 3 across x 2 down for a wide picture, 2 x 3 for a tall one.
List<AskodoxEyesBox> askodoxEyesCrowdTiles(AskodoxEyesBox area, {required bool wide, double overlap = 0.2}) {
  final cols = wide ? 3 : 2, rows = wide ? 2 : 3;
  final w = area.r - area.l, h = area.b - area.t;
  final tw = 1 / (cols - (cols - 1) * overlap), th = 1 / (rows - (rows - 1) * overlap);
  return [
    for (var r = 0; r < rows; r++)
      for (var c = 0; c < cols; c++)
        AskodoxEyesBox(
            area.l + c * tw * (1 - overlap) * w,
            area.t + r * th * (1 - overlap) * h,
            area.l + math.min(1, c * tw * (1 - overlap) + tw) * w,
            area.t + math.min(1, r * th * (1 - overlap) + th) * h),
  ];
}

double _iou(AskodoxEyesBox a, AskodoxEyesBox b) {
  final i = math.max(0.0, math.min(a.r, b.r) - math.max(a.l, b.l)) * math.max(0.0, math.min(a.b, b.b) - math.max(a.t, b.t));
  final u = (a.r - a.l) * (a.b - a.t) + (b.r - b.l) * (b.b - b.t) - i;
  return u > 0 ? i / u : 0;
}

/// Share of the smaller box that lies inside the other.
double _cover(AskodoxEyesBox a, AskodoxEyesBox b) {
  final i = math.max(0.0, math.min(a.r, b.r) - math.max(a.l, b.l)) * math.max(0.0, math.min(a.b, b.b) - math.max(a.t, b.t));
  final s = math.min((a.r - a.l) * (a.b - a.t), (b.r - b.l) * (b.b - b.t));
  return s > 0 ? i / s : 0;
}

AskodoxEyesBox _inFrame(AskodoxAiThing t, AskodoxEyesBox on) {
  final w = on.r - on.l, h = on.b - on.t;
  return AskodoxEyesBox(on.l + t.l * w, on.t + t.t * h, on.l + t.r * w, on.t + t.b * h);
}

/// People boxes (0..1 of the frame) from the AI's look at the whole [area] ([whole], boxes 0..1 of the area) and at
/// each piece ([pieces]: the piece and what the AI found in it, boxes 0..1 of the piece).
/// - Everyone the whole look found stays (near, big people).
/// - A person found in a piece is left out when the piece cut them (the box touches an edge the piece shares with
///   another piece) or they fill the piece's height (a near person: the whole look has them).
/// - The same person twice (boxes overlap a lot, or one sits inside a person of about the same height) counts once.
/// - In a crowd (the whole look saw 3 or more, or the pieces 4 or more sure ones) a half-hidden person in a piece
///   counts from score 0.2, else from 0.3 (owner 2026-12-20: "ఎంతమంది అయినా చదవాలి"; his supermarket look: 4 -> 18
///   of about 20, his exit look 2 -> 10 of about 15; an empty counter stayed 0 in 4 of 5 looks).
/// There is no upper limit on how many people come back.
List<AskodoxEyesBox> askodoxEyesCrowdPeople(AskodoxEyesBox area, List<AskodoxAiThing> whole,
    List<(AskodoxEyesBox, List<AskodoxAiThing>)> pieces, {double minScore = 0.35, double edge = 0.02}) {
  final kept = [
    for (final t in [...whole]..sort((p, q) => q.score.compareTo(p.score)))
      if (t.label == 'person' && t.score >= minScore) _inFrame(t, area)
  ];
  final small = <(double, AskodoxEyesBox)>[];
  for (final (piece, things) in pieces) {
    for (final t in things) {
      if (t.label != 'person' || t.score < 0.2) continue;
      final cut = (t.l < edge && piece.l > area.l + 1e-6) ||
          (t.r > 1 - edge && piece.r < area.r - 1e-6) ||
          (t.t < edge && piece.t > area.t + 1e-6) ||
          (t.b > 1 - edge && piece.b < area.b - 1e-6);
      if (cut || t.h > 0.9) continue;
      small.add((t.score, _inFrame(t, piece)));
    }
  }
  final crowd = kept.length >= 3 || small.where((x) => x.$1 >= 0.3).length >= 4;
  final pieceMin = crowd ? 0.2 : 0.3;
  small
    ..removeWhere((x) => x.$1 < pieceMin)
    ..sort((p, q) => q.$1.compareTo(p.$1));
  for (final (_, x) in small) {
    final same = kept.any((k) => _iou(x, k) > 0.4 || (_cover(x, k) > 0.6 && (x.b - x.t) > 0.45 * (k.b - k.t)));
    if (!same) kept.add(x);
  }
  return kept;
}
