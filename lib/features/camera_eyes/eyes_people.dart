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
