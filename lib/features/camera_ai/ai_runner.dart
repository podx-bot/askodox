import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../camera_eyes/eyes_logic.dart';
import 'ai_detect.dart';
import 'ai_frames.dart';
import 'ai_jobs.dart';
import 'ai_vision.dart';

// CAMERA AI runner (owner 2026-12-11, docs/designs/camera-ai-modes/design_draft.md section 7): one job at a time,
// a look every few hundred milliseconds while the page is open, every rule from ai_jobs.dart fed in order. Nothing
// here leaves the phone: an alert is a fixed line ([AskodoxAiAlert]); the page speaks it and, for the jobs that
// tell another phone, sends only its kind.

/// One alert: the fixed line to say, and the kind a listening phone is told (null = this phone only).
class AskodoxAiAlert {
  const AskodoxAiAlert(this.line, {this.kind});
  final AskodoxAiLine line;
  final String? kind;

  @override
  String toString() => '${line.name}${kind == null ? '' : ' -> $kind'}';
}

/// What a job runs with. The page fills it from yes / no cards; nothing has to be typed.
class AskodoxAiSettings {
  const AskodoxAiSettings({
    required this.job,
    this.target = 'cattle',
    this.crop = 'tomato',
    this.vehicle = AskodoxAiVehicle.bike,
    this.limit,
    this.driver = false,
    this.both = false,
    this.homeSounds = const {AskodoxAiHomeSound.babyCry, AskodoxAiHomeSound.smokeAlarm},
    this.homeFall = true,
    this.test = false,
  });
  final AskodoxAiJob job;

  /// Gate / line count: a key of [askodoxAiTargets].
  final String target;

  /// Produce sorting: a key of [askodoxAiCrops].
  final String crop;
  final AskodoxAiVehicle vehicle;

  /// The person's own limit (km/h); null = the vehicle's default that they said yes to.
  final int? limit;

  /// Vehicle: the FRONT camera watches the driver's eyes instead of the road (a phone that runs one camera at a time).
  final bool driver;

  /// Vehicle: the road and the eyes at the same time (ai_ride.dart).
  final bool both;
  final Set<AskodoxAiHomeSound> homeSounds;
  final bool homeFall;

  /// "Try it now" while parked: drowsiness works without speed.
  final bool test;

  int get speedLimit => limit ?? askodoxAiDefaultLimit(vehicle);

  /// The sound model is needed (home job with any sound on).
  bool get listens => job == AskodoxAiJob.home && homeSounds.isNotEmpty;

  /// The detector is needed (every job but produce sorting and the driver camera).
  bool get detects => !(job == AskodoxAiJob.produce || (job == AskodoxAiJob.vehicle && driver));
}

/// The kind a listening phone is told for a home alert (backend camera_ai.py KINDS).
String askodoxAiHomeKind(AskodoxAiHomeSound s) => switch (s) {
      AskodoxAiHomeSound.babyCry => 'baby_cry',
      AskodoxAiHomeSound.scream => 'scream',
      AskodoxAiHomeSound.smokeAlarm => 'smoke_alarm',
      AskodoxAiHomeSound.glass => 'glass',
    };

AskodoxAiLine askodoxAiHomeLine(AskodoxAiHomeSound s) => switch (s) {
      AskodoxAiHomeSound.babyCry => AskodoxAiLine.babyCry,
      AskodoxAiHomeSound.scream => AskodoxAiLine.scream,
      AskodoxAiHomeSound.smokeAlarm => AskodoxAiLine.smokeAlarm,
      AskodoxAiHomeSound.glass => AskodoxAiLine.glass,
    };

/// The fixed lines a job may say (the page fetches them once in the ASKODOX voice when the job starts).
List<AskodoxAiLine> askodoxAiJobLines(AskodoxAiSettings s) => switch (s.job) {
      AskodoxAiJob.gate => const [AskodoxAiLine.crowded, AskodoxAiLine.herdMissing],
      AskodoxAiJob.birth => const [AskodoxAiLine.birth],
      AskodoxAiJob.vehicle => [
          AskodoxAiLine.slowDown,
          if (s.driver || s.both) ...[
            AskodoxAiLine.sleepy,
            AskodoxAiLine.teaBreak,
            AskodoxAiLine.noFace,
            AskodoxAiLine.onlyEyes,
          ],
          if (!s.driver) ...[
            AskodoxAiLine.closeAhead,
            AskodoxAiLine.animalOnRoad,
            AskodoxAiLine.redSignal,
          ],
        ],
      AskodoxAiJob.home => [
          for (final h in s.homeSounds) askodoxAiHomeLine(h),
          if (s.homeFall) ...[AskodoxAiLine.areYouOk, AskodoxAiLine.fall],
        ],
      _ => const [],
    };

/// Looks per second shown on the page ("సెకనుకి 3 చూపులు"): the real rate over the last 10 looks.
class AskodoxAiRate {
  final _at = <int>[];

  void add(int t) {
    _at.add(t);
    if (_at.length > 10) _at.removeAt(0);
  }

  double get perSecond {
    if (_at.length < 2) return 0;
    final span = (_at.last - _at.first) / 1000;
    return span <= 0 ? 0 : (_at.length - 1) / span;
  }
}

/// How much slower to look: 1 = as planned, 3 = the phone is warm or the battery is low (not charging), 0 = the
/// phone is very hot (looks pause; the vehicle job still looks, slowly -- it is the one a pause could hurt).
int askodoxAiBackOff({required int heat, required bool lowBattery, required AskodoxAiJob job}) {
  if (heat >= 2) return job == AskodoxAiJob.vehicle ? 4 : 0;
  if (heat >= 1 || lowBattery) return 3;
  return 1;
}

/// The runner. The page gives it [frame] (the latest camera picture as a square, null while none), the [vision]
/// engine and a [clock] (tests play a whole morning in a second); it calls [onAlert] for every alert.
class AskodoxAiRunner extends ChangeNotifier {
  AskodoxAiRunner({
    required this.settings,
    required this.vision,
    required this.frame,
    this.onAlert,
    int Function()? clock,
    this.minScore = 0.35,
  }) : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    final t = _clock();
    pen = AskodoxAiPen(t);
  }

  final AskodoxAiSettings settings;
  final AskodoxAiVision vision;
  final Future<AskodoxAiSquare?> Function() frame;
  final void Function(AskodoxAiAlert alert)? onAlert;
  final int Function() _clock;
  final double minScore;

  // what the page shows
  List<AskodoxAiThing> things = const [];
  int looks = 0, modelMs = 0;
  final rate = AskodoxAiRate();
  AskodoxAiAlert? lastAlert;
  int? lastAlertAt;

  // gate / line count
  final finder = AskodoxAiPathFinder();

  /// What is really in the picture before anything is counted (the page asks "count these?").
  final seen = AskodoxAiSeen();
  AskodoxAiGate? gate;
  int out = 0, back = 0;

  // produce
  Map<String, int> produce = const {};
  List<AskodoxAiSpot> spots = const [];

  // birth
  late final AskodoxAiPen pen;

  // vehicle
  final road = AskodoxAiRoadWatch();
  final speed = AskodoxAiSpeedWatch();
  final board = AskodoxAiSpeedBoard();
  final trip = AskodoxAiTrip();
  final drowsy = AskodoxAiDrowsy();
  double kmh = 0;

  /// The last GPS fix; with none in 10 s the speed is unknown (no permission, no signal), never "standing still".
  int? _gpsAt;
  double? get knownKmh => _gpsAt != null && now - _gpsAt! <= 10000 ? kmh : null;
  bool tripOver = false;

  // home
  late final Map<AskodoxAiHomeSound, AskodoxAiSoundWatch> _sounds = {
    for (final s in settings.homeSounds) s: AskodoxAiSoundWatch(s),
  };
  final fall = AskodoxAiFallWatch();
  final phoneFall = AskodoxAiPhoneFall();
  double loudness = 0;

  // exercise
  final reps = AskodoxAiReps();

  bool _busy = false;

  int get now => _clock();

  /// The speed limit that applies now: a board read on the road, else the person's own.
  int get limitNow => board.current(now, trip.km) ?? settings.speedLimit;
  bool get limitFromBoard => board.current(now, trip.km) != null;

  /// One look at the camera. Returns false when there was no picture or the last look was still running.
  Future<bool> look() async {
    if (_busy) return false;
    _busy = true;
    try {
      final square = await frame();
      if (square == null) return false;
      final t = now;
      if (settings.job == AskodoxAiJob.produce) {
        final r = await compute(_produce, (square.rgb, settings.crop));
        produce = r.counts;
        spots = r.spots;
      } else if (settings.detects) {
        final seen = await vision.detect(square, minScore: minScore);
        if (seen == null || seen.busy) return false;
        modelMs = seen.ms;
        things = seen.things; // boxes are shares of the picture (askodoxAiDecode undoes the letterbox)
        _feed(t, square);
      }
      looks++;
      rate.add(t);
      notifyListeners();
      return true;
    } finally {
      _busy = false;
    }
  }

  void _feed(int t, AskodoxAiSquare square) {
    switch (settings.job) {
      case AskodoxAiJob.gate:
        final g = gate;
        if (out + back == 0) seen.feed(things);
        if (g == null) {
          finder.feed(things);
          final line = finder.line();
          if (line != null) gate = AskodoxAiGate(line, settings.target);
        } else {
          final (i, o) = g.feed(things);
          back += i;
          out += o;
          if (g.crowded) _alert(t, const AskodoxAiAlert(AskodoxAiLine.crowded), gapMs: 60000);
        }
      case AskodoxAiJob.birth:
        if (pen.feed(t, things, square.aspect)) _alert(t, const AskodoxAiAlert(AskodoxAiLine.birth, kind: 'birth'));
      case AskodoxAiJob.vehicle:
        for (final r in road.feed(t, kmh, things, redOf: (light) => askodoxAiRedShare(square, light))) {
          _alert(
              t,
              AskodoxAiAlert(switch (r) {
                AskodoxAiRoad.closeAhead => AskodoxAiLine.closeAhead,
                AskodoxAiRoad.animalOnRoad => AskodoxAiLine.animalOnRoad,
                AskodoxAiRoad.redSignal => AskodoxAiLine.redSignal,
              }));
        }
      case AskodoxAiJob.home:
        if (settings.homeFall && fall.feed(t, things, square.aspect)) {
          _alert(t, const AskodoxAiAlert(AskodoxAiLine.areYouOk));
          _askedAt = t;
        }
      case AskodoxAiJob.exercise:
        final people = askodoxAiOf(things, const ['person'])..sort((p, q) => q.area.compareTo(p.area));
        if (people.isNotEmpty) reps.feed(t, people.first.cy);
      case AskodoxAiJob.night:
      case AskodoxAiJob.produce:
        break;
    }
  }

  // ---------------------------------------------------------------------------------------------- the gate line

  /// The person drew the line themselves (or the finder could not tell where things walk).
  void setLine(AskodoxEyesLine line) {
    gate = AskodoxAiGate(line, settings.target);
    notifyListeners();
  }

  /// Start the day again: counts back to 0, the same line.
  void resetCounts() {
    gate?.reset();
    out = back = 0;
    notifyListeners();
  }

  /// The herd's evening check: [backBy] passed and fewer came back than went out -> one line to this phone and
  /// the listening phones. The page calls it once at the back-by time.
  bool checkHerd() {
    if (askodoxAiMissing(out, back) <= 0) return false;
    _alert(now, const AskodoxAiAlert(AskodoxAiLine.herdMissing, kind: 'herd_missing'));
    return true;
  }

  // ---------------------------------------------------------------------------------------------- vehicle inputs

  /// A GPS fix. Speed over the limit + 5 for 4 s -> "slow down".
  void gps(double speedKmh, double lat, double lng) {
    final t = now;
    _gpsAt = t;
    kmh = speedKmh;
    tripOver = trip.feed(t, speedKmh, lat, lng);
    if (speed.feed(t, speedKmh, limitNow)) {
      trip.speedAlerts++;
      _alert(t, const AskodoxAiAlert(AskodoxAiLine.slowDown));
    }
    notifyListeners();
  }

  /// A board read: [text] from on-phone text recognition of the road picture, [redShare] around it.
  void boardRead(String text, double redShare) {
    board.feed(now, trip.km, text, redShare);
    notifyListeners();
  }

  /// The driver camera's face (ML Kit): eye-open chances and the head's up / down angle; null = no face.
  void face({double? leftOpen, double? rightOpen, double? headX}) {
    final t = now;
    for (final d in drowsy.feed(t, leftOpen: leftOpen, rightOpen: rightOpen, headX: headX, kmh: knownKmh, test: settings.test)) {
      if (d == AskodoxAiDriver.sleepy) trip.sleepyAlerts++;
      _alert(
          t,
          AskodoxAiAlert(switch (d) {
            AskodoxAiDriver.sleepy => AskodoxAiLine.sleepy,
            AskodoxAiDriver.teaBreak => AskodoxAiLine.teaBreak,
            AskodoxAiDriver.noFace => AskodoxAiLine.noFace,
          }),
          gapMs: 0);
    }
    looks++;
    rate.add(t);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------------------------- home inputs

  int? _askedAt;

  /// The fall question was asked and nobody said yes within 30 s: tell the listening phones.
  bool get fallUnanswered => _askedAt != null && now - _askedAt! >= 30000;

  /// The person said yes (or tapped "I'm OK"): no alert to the other phones.
  void answeredOk() {
    _askedAt = null;
    notifyListeners();
  }

  /// Called by the page every few seconds: an unanswered fall question becomes the fall alert.
  void checkFall() {
    if (!fallUnanswered) return;
    _askedAt = null;
    _alert(now, const AskodoxAiAlert(AskodoxAiLine.fall, kind: 'fall'), gapMs: 0);
  }

  /// One listen (about a second of sound). Returns false when the sound model gave nothing.
  Future<bool> listen() async {
    if (!settings.listens) return false;
    final heard = await vision.hear();
    if (heard == null) return false;
    final t = now;
    loudness = heard.loudness;
    for (final e in _sounds.entries) {
      if (e.value.feed(t, heard.scores)) {
        _alert(t, AskodoxAiAlert(askodoxAiHomeLine(e.key), kind: askodoxAiHomeKind(e.key)), gapMs: 0);
      }
    }
    notifyListeners();
    return true;
  }

  /// The accelerometer's size in g, for a phone carried in a pocket (only while the page is open).
  void accel(double g) {
    final t = now;
    if (phoneFall.feed(t, g)) {
      _alert(t, const AskodoxAiAlert(AskodoxAiLine.areYouOk), gapMs: 0);
      _askedAt = t;
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------------------------- alerts

  void _alert(int t, AskodoxAiAlert a, {int gapMs = 3000}) {
    if (gapMs > 0 && lastAlert?.line == a.line && lastAlertAt != null && t - lastAlertAt! < gapMs) return;
    lastAlert = a;
    lastAlertAt = t;
    onAlert?.call(a);
  }
}

({Map<String, int> counts, List<AskodoxAiSpot> spots}) _produce((Uint8List, String) a) =>
    askodoxAiProduce(a.$1, askodoxAiSide, askodoxAiSide, a.$2);

// ------------------------------------------------------------------------------------------------ night hold-back

/// Camera eyes' night guard (design 7): motion raised an alarm; before it rings, 3 quick looks. In good light a
/// cat / dog / bird and no person in all 3 -> hold this one back. Any doubt (no model, dark, a person, a failed
/// look) -> the alarm rings as before. [picture] gives the camera's JPEG, [brightness] its mean grey (0..255).
class AskodoxAiNightCheck {
  AskodoxAiNightCheck({required this.vision, this.gap = const Duration(milliseconds: 600)});
  final AskodoxAiVision vision;
  final Duration gap;
  final filter = AskodoxAiNightFilter();

  Future<bool> holdBack(Future<List<int>?> Function() picture) async {
    if (!vision.loaded(AskodoxAiKind.detect)) {
      if (!await vision.hasFile(AskodoxAiKind.detect)) return false; // never download at night
      if (await vision.ready(AskodoxAiKind.detect) != null) return false;
    }
    for (var i = 0; i < 3; i++) {
      if (i > 0) await Future<void>.delayed(gap);
      final jpeg = await picture();
      if (jpeg == null) return false;
      final square = askodoxAiBytesSquare(Uint8List.fromList(jpeg));
      if (square == null) return false;
      final seen = await vision.detect(square, minScore: 0.4);
      if (seen == null || seen.busy) return false;
      filter.feed(seen.things, goodLight: askodoxAiGoodLight(square));
    }
    return filter.holdBack;
  }
}

/// Bright enough for the AI's answer to count at night: the picture's mean brightness (pads left out) >= 70.
bool askodoxAiGoodLight(AskodoxAiSquare s) {
  const side = askodoxAiSide;
  final x0 = (s.box.padX * side).round(), y0 = (s.box.padY * side).round();
  final x1 = math.min(side, x0 + (s.box.scaleX * side).round()), y1 = math.min(side, y0 + (s.box.scaleY * side).round());
  var sum = 0, n = 0;
  for (var y = y0; y < y1; y += 4) {
    for (var x = x0; x < x1; x += 4) {
      final o = (y * side + x) * 3;
      sum += (s.rgb[o] * 3 + s.rgb[o + 1] * 6 + s.rgb[o + 2]) ~/ 10;
      n++;
    }
  }
  return n > 0 && sum / n >= 70;
}
