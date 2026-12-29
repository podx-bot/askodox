import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../camera_eyes/eyes_dual.dart';
import '../camera_eyes/eyes_source.dart';

// CAMERA AI, riding (owner 2026-12-29: "the front camera must watch me and the other one what is ahead"): the road and
// the rider's eyes AT THE SAME TIME, only on phones whose maker says this back + front pair can run together (the same
// native part as camera eyes). Never in turns: 30 seconds of not looking at the road, or at the eyes, is not a watch.

/// The two cameras of one ride.
class AskodoxAiRideEyes {
  AskodoxAiRideEyes({this.health});
  final Future<Map<String, Object?>> Function()? health;
  AskodoxEyesDualPhone? _phone;

  /// Together did not work on this phone since the app opened: not tried again (each try costs seconds).
  static bool failed = false;
  static AskodoxEyesLensShape? _back, _front;

  static Future<bool> possible() async => !failed && (await askodoxEyesDualSupport()).anyTogether;

  /// Both still give pictures at once (heat, a call or another app can take one away).
  bool get both => _phone?.mode == AskodoxEyesDualMode.together;
  AskodoxEyesLens? get road => both ? _phone?.back : null;
  AskodoxEyesLens? get rider => both ? _phone?.front : null;

  static Future<AskodoxEyesLensShape?> _shape(bool front) async {
    final cam = AskodoxEyesPhoneCamera(front: front);
    try {
      if (!await cam.start() || !await cam.firstFrame()) return null;
      final size = cam.size;
      return size == null || cam.id.isEmpty ? null : (id: cam.id, w: size.$1, h: size.$2);
    } finally {
      await cam.stop();
    }
  }

  /// True = both cameras are open and each gave a picture.
  Future<bool> start() async {
    final support = await askodoxEyesDualSupport();
    if (failed || !support.anyTogether) return false;
    final back = _back ??= await _shape(false), front = _front ??= await _shape(true);
    if (back == null || front == null || !support.togetherFor(back.id, front.id)) return false;
    final phone = _phone = AskodoxEyesDualPhone(
        useBack: true,
        support: support,
        backShape: back,
        frontShape: front,
        health: health,
        onTogetherFailed: () => failed = true);
    if (await phone.start() && both) return true;
    await stop();
    return false;
  }

  Future<void> stop() async {
    final phone = _phone;
    _phone = null;
    await phone?.stop();
  }
}

/// A phone stands sideways on many bikes: the face reader finds only an upright face, so while no face is seen the
/// picture is tried upright, then turned one way, then the other. The turn that found a face stays.
class AskodoxAiFaceTurn {
  static const turns = [0, 90, 270];
  int _at = 0, _missed = 0;

  int get turn => turns[_at];

  void saw(bool face) {
    if (face) {
      _missed = 0;
    } else if (++_missed >= 3) {
      _missed = 0;
      _at = (_at + 1) % turns.length;
    }
  }
}

/// [a] = a JPEG and how far to turn it (for `compute`).
Uint8List askodoxAiTurnJpeg((List<int>, int) a) {
  final bytes = Uint8List.fromList(a.$1);
  if (a.$2 == 0) return bytes;
  final picture = img.decodeJpg(bytes);
  return picture == null ? bytes : img.encodeJpg(img.copyRotate(picture, angle: a.$2), quality: 85);
}
