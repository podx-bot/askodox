/// Creator Camera (owner 2026-12-03): the phone tells a person recording a video whether they are in the frame --
/// no motor tripod. Google ML Kit finds the face on the phone (free, no internet); this file is the pure part: where
/// the face is -> one hint, when recording should pause / go on, and the list of parts that were never recorded.
///
/// Coordinates are the camera's own upright picture (0..1, NOT mirrored), so the same rules hold for the front and
/// the back camera: a face on the picture's left is the person standing too far to THEIR right.
library;

/// A face box in the upright camera picture, each side 0..1.
class AskodoxFrameBox {
  const AskodoxFrameBox(this.left, this.top, this.right, this.bottom);
  final double left, top, right, bottom;
  double get width => right - left;
  double get height => bottom - top;
  double get cx => (left + right) / 2;
  double get cy => (top + bottom) / 2;
}

/// What the person should do now.
enum AskodoxFrameHint { ok, out, moveLeft, moveRight, closer, farther, lowerPhone, raisePhone }

/// Face height (share of the picture height) that still reads well: smaller = too far, bigger = too close.
const askodoxFaceMin = 0.07;
const askodoxFaceMax = 0.42;

/// The hint for the biggest face in [faces] (an empty list = nobody in the frame).
AskodoxFrameHint askodoxFrameHint(List<AskodoxFrameBox> faces) {
  if (faces.isEmpty) return AskodoxFrameHint.out;
  final face = faces.reduce((a, b) => a.width * a.height >= b.width * b.height ? a : b);
  // Half the face cut by an edge = practically gone.
  if (face.right < 0.06 || face.left > 0.94 || face.bottom < 0.06 || face.top > 0.94) return AskodoxFrameHint.out;
  if (face.height > askodoxFaceMax) return AskodoxFrameHint.farther;
  // Left / right: the picture is not mirrored, so a face on the picture's left = the person is to their right.
  if (face.cx < 0.28) return AskodoxFrameHint.moveLeft;
  if (face.cx > 0.72) return AskodoxFrameHint.moveRight;
  if (face.top < 0.03) return AskodoxFrameHint.raisePhone;
  if (face.cy > 0.62) return AskodoxFrameHint.lowerPhone;
  if (face.height < askodoxFaceMin) return AskodoxFrameHint.closer;
  return AskodoxFrameHint.ok;
}

/// The light check before recording: the average brightness (0..255) of the picture.
enum AskodoxLight { dark, ok, bright }

AskodoxLight askodoxLightOf(double averageLuma) =>
    averageLuma < 55 ? AskodoxLight.dark : (averageLuma > 225 ? AskodoxLight.bright : AskodoxLight.ok);

/// Average brightness of the first [count] bytes of an NV21 / Y plane, every [step]th byte.
double askodoxAverageLuma(List<int> yBytes, {int? count, int step = 97}) {
  final n = (count ?? yBytes.length).clamp(0, yBytes.length);
  if (n == 0) return 0;
  var sum = 0, seen = 0;
  for (var i = 0; i < n; i += step) {
    sum += yBytes[i] & 0xff;
    seen++;
  }
  return sum / seen;
}

/// Why a part of the take was left out.
enum AskodoxCutReason { out, paused }

/// A part that was NOT recorded: [fromMs] .. [toMs] on the clock of the whole take (pauses included).
class AskodoxCutPart {
  const AskodoxCutPart(this.fromMs, this.toMs, this.reason);
  final int fromMs, toMs;
  final AskodoxCutReason reason;
  int get ms => toMs - fromMs;
}

/// What the screen must do after a new reading.
enum AskodoxRecordStep { keep, pause, resume }

/// Watches the readings while recording: out of the frame for [outAfterMs] -> pause; back and in place for
/// [backAfterMs] -> go on. A pause the person made (button / earbud key) is never undone by the camera.
class AskodoxFrameWatch {
  AskodoxFrameWatch({this.autoPause = true, this.outAfterMs = 1200, this.backAfterMs = 700});

  final bool autoPause;
  final int outAfterMs, backAfterMs;

  int? _outSince, _backSince, _pausedAt;
  AskodoxCutReason? _pausedFor;
  final List<AskodoxCutPart> cuts = [];

  bool get paused => _pausedFor != null;
  AskodoxCutReason? get pausedFor => _pausedFor;

  /// A new reading at [nowMs] (take clock).
  AskodoxRecordStep reading(AskodoxFrameHint hint, int nowMs) {
    final away = hint == AskodoxFrameHint.out;
    if (away) {
      _backSince = null;
      _outSince ??= nowMs;
    } else {
      _outSince = null;
      _backSince ??= nowMs;
    }
    if (!autoPause) return AskodoxRecordStep.keep;
    if (_pausedFor == null && away && nowMs - _outSince! >= outAfterMs) {
      // The part since the person left is gone from the clip too: the pause starts when they left.
      _pause(AskodoxCutReason.out, _outSince!);
      return AskodoxRecordStep.pause;
    }
    if (_pausedFor == AskodoxCutReason.out && !away && nowMs - _backSince! >= backAfterMs) {
      _resume(nowMs);
      return AskodoxRecordStep.resume;
    }
    return AskodoxRecordStep.keep;
  }

  /// The person pressed pause (button / earbud key).
  void pauseByHand(int nowMs) {
    if (_pausedFor == null) _pause(AskodoxCutReason.paused, nowMs);
  }

  /// The person pressed resume.
  void resumeByHand(int nowMs) {
    if (_pausedFor != null) _resume(nowMs);
  }

  /// Recording stopped: a pause still open is closed at [nowMs].
  void stop(int nowMs) {
    if (_pausedFor != null) _resume(nowMs);
  }

  void _pause(AskodoxCutReason why, int at) {
    _pausedFor = why;
    _pausedAt = at;
  }

  void _resume(int at) {
    final from = _pausedAt ?? at;
    if (at > from) cuts.add(AskodoxCutPart(from, at, _pausedFor!));
    _pausedFor = null;
    _pausedAt = null;
    _outSince = null;
  }
}

/// 0:42 style time.
String askodoxClock(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// The spoken / shown line for a hint, in Telugu, Hindi or English.
String askodoxFrameLine(AskodoxFrameHint hint, String lang) {
  const te = {
    AskodoxFrameHint.ok: 'సరిగ్గా ఉన్నారు',
    AskodoxFrameHint.out: 'మీరు ఫ్రేమ్ బయట ఉన్నారు',
    AskodoxFrameHint.moveLeft: 'మీ ఎడమ వైపుకి కొంచెం జరగండి',
    AskodoxFrameHint.moveRight: 'మీ కుడి వైపుకి కొంచెం జరగండి',
    AskodoxFrameHint.closer: 'కొంచెం దగ్గరకి రండి',
    AskodoxFrameHint.farther: 'కొంచెం వెనక్కి వెళ్ళండి',
    AskodoxFrameHint.lowerPhone: 'ఫోన్ కొంచెం కిందకి దించండి',
    AskodoxFrameHint.raisePhone: 'తల కట్ అవుతోంది, ఫోన్ కొంచెం పైకి పెట్టండి',
  };
  const hi = {
    AskodoxFrameHint.ok: 'आप सही जगह पर हैं',
    AskodoxFrameHint.out: 'आप फ्रेम से बाहर हैं',
    AskodoxFrameHint.moveLeft: 'थोड़ा अपनी बाईं ओर आइए',
    AskodoxFrameHint.moveRight: 'थोड़ा अपनी दाईं ओर आइए',
    AskodoxFrameHint.closer: 'थोड़ा पास आइए',
    AskodoxFrameHint.farther: 'थोड़ा पीछे जाइए',
    AskodoxFrameHint.lowerPhone: 'फ़ोन थोड़ा नीचे कीजिए',
    AskodoxFrameHint.raisePhone: 'सिर कट रहा है, फ़ोन थोड़ा ऊपर कीजिए',
  };
  const en = {
    AskodoxFrameHint.ok: 'You are in the frame',
    AskodoxFrameHint.out: 'You are out of the frame',
    AskodoxFrameHint.moveLeft: 'Move a little to your left',
    AskodoxFrameHint.moveRight: 'Move a little to your right',
    AskodoxFrameHint.closer: 'Come a little closer',
    AskodoxFrameHint.farther: 'Step back a little',
    AskodoxFrameHint.lowerPhone: 'Lower the phone a little',
    AskodoxFrameHint.raisePhone: 'Your head is cut, raise the phone a little',
  };
  return (lang == 'te' ? te : (lang == 'hi' ? hi : en))[hint]!;
}

/// Short spoken lines of the camera itself.
String askodoxCameraLine(String id, String lang, {int count = 0}) {
  final te = lang == 'te', hi = lang == 'hi';
  return switch (id) {
    'paused_out' => te
        ? 'మీరు బయటికి వెళ్ళారు, రికార్డ్ ఆపాను'
        : (hi ? 'आप बाहर गए, रिकॉर्डिंग रोकी' : 'You left the frame, recording paused'),
    'resumed' => te ? 'మళ్ళీ మొదలు' : (hi ? 'फिर से शुरू' : 'Recording again'),
    'paused' => te ? 'పాజ్' : (hi ? 'रुका' : 'Paused'),
    'dark' => te
        ? 'వెలుతురు తక్కువగా ఉంది, కిటికీ లేదా లైట్ వైపు తిరగండి'
        : (hi ? 'रोशनी कम है, खिड़की या लाइट की ओर मुड़िए' : 'It is dark, face a window or a light'),
    'bright' => te
        ? 'వెలుతురు మరీ ఎక్కువగా ఉంది, కొంచెం నీడలోకి రండి'
        : (hi ? 'रोशनी बहुत ज़्यादा है, थोड़ा छाँव में आइए' : 'Too bright, move a little into shade'),
    'start' => te ? 'రికార్డ్ మొదలైంది' : (hi ? 'रिकॉर्डिंग शुरू' : 'Recording started'),
    'done' => count == 0
        ? (te ? 'వీడియో సిద్ధం' : (hi ? 'वीडियो तैयार' : 'Your video is ready'))
        : (te
            ? 'వీడియో సిద్ధం. $count భాగాలు రికార్డ్ కాకుండా వదిలేశాను'
            : (hi ? 'वीडियो तैयार. $count हिस्से रिकॉर्ड नहीं किए' : 'Your video is ready. $count parts were left out')),
    _ => '',
  };
}
