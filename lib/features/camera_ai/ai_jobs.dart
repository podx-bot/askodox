import 'dart:math' as math;
import 'dart:typed_data';

import '../camera_eyes/eyes_logic.dart';
import 'ai_detect.dart';
import 'ai_frames.dart';
import '../../core/i18n/app_words.dart';

// CAMERA AI jobs (owner 2026-12-11, docs/designs/camera-ai-modes/design_draft.md sections 3 and 7). Pure rules, no
// Flutter: every rule takes the time in milliseconds ([t]) so tests can play a whole morning in a second.
// Nothing here leaves the phone. Every job is an AID: the page says so where it matters (askodoxAiAidLine).

/// The jobs the camera AI page offers.
enum AskodoxAiJob { gate, produce, night, birth, vehicle, home, exercise }

/// Time between two looks per job (design 7: vehicle / exercise fast, gate medium, the rest slow to save battery).
Duration askodoxAiLookGap(AskodoxAiJob job) => switch (job) {
      AskodoxAiJob.vehicle || AskodoxAiJob.exercise => const Duration(milliseconds: 120),
      AskodoxAiJob.gate => const Duration(milliseconds: 330),
      AskodoxAiJob.produce => const Duration(seconds: 1),
      _ => const Duration(seconds: 1),
    };

// ------------------------------------------------------------------------------------------------ what to count

/// What a gate / line can count, by the detector's labels. COCO has no goat, buffalo or chicken: buffalo count as
/// cattle (`cow`), goats as `sheep`, chickens as `bird` -- the page says "మేకలు / గొర్రెలు" for that group.
const askodoxAiTargets = <String, List<String>>{
  'cattle': ['cow'],
  'goats_sheep': ['sheep'],
  'horses': ['horse'],
  'birds': ['bird'],
  'dogs': ['dog'],
  'people': ['person'],
  'vehicles': ['car', 'motorcycle', 'bus', 'truck', 'bicycle'],
  'bottles': ['bottle'],
};

/// The animals the night filter treats as "not a thief" (design 7: cat / dog / bird).
const askodoxAiSmallAnimals = {'cat', 'dog', 'bird'};

/// The farm animals the pen (birth) watch follows.
const askodoxAiPenAnimals = {'cow', 'sheep', 'horse'};

List<AskodoxAiThing> askodoxAiOf(List<AskodoxAiThing> things, Iterable<String> labels) {
  final set = labels.toSet();
  return [for (final t in things) if (set.contains(t.label)) t];
}

// ------------------------------------------------------------------------------------------------ 3.1 gate count

/// Counts things of one target group crossing the line, per direction. Reuses camera eyes' tracker (the same
/// line, dead band and "once per direction"), fed with the boxes' centres instead of motion blobs.
class AskodoxAiGate {
  AskodoxAiGate(this.line, this.target) : _tracker = AskodoxEyesTracker(line);
  final AskodoxEyesLine line;
  final String target;
  final AskodoxEyesTracker _tracker;
  final _recent = <int>[];

  int get ins => _tracker.ins;
  int get outs => _tracker.outs;

  /// True when the last look saw a bunch arriving at once (the count may come out low; said on screen).
  bool crowded = false;

  /// One look: returns (in, out) counted on it.
  (int, int) feed(List<AskodoxAiThing> things) {
    final mine = askodoxAiOf(things, askodoxAiTargets[target] ?? [target]);
    crowded = _recent.isNotEmpty && mine.length - _recent.reduce(math.min) > 3;
    _recent.add(mine.length);
    if (_recent.length > 3) _recent.removeAt(0);
    return _tracker.feed([for (final t in mine) AskodoxEyesBlob(t.cx, t.cy, 1, t.area)]);
  }

  /// The camera was off for a while: forget where things were.
  void reset() {
    _tracker.reset();
    _recent.clear();
  }
}

/// Finds where things walk (the first 20 s) so ASKODOX can put the counting line across their path by itself.
class AskodoxAiPathFinder {
  final _last = <(double, double)>[];
  double _c = 0, _s = 0, _mx = 0, _my = 0, _weight = 0;
  int moves = 0;

  void feed(List<AskodoxAiThing> things) {
    final now = [for (final t in things) (t.cx, t.cy)];
    final used = <int>{};
    for (final p in _last) {
      var best = -1;
      var bestD = 0.25;
      for (var i = 0; i < now.length; i++) {
        if (used.contains(i)) continue;
        final d = _dist(p, now[i]);
        if (d < bestD) {
          bestD = d;
          best = i;
        }
      }
      if (best < 0) continue;
      used.add(best);
      final q = now[best];
      final dx = q.$1 - p.$1, dy = q.$2 - p.$2, len = math.sqrt(dx * dx + dy * dy);
      if (len < 0.01) continue;
      // axial mean (a path walked both ways is still one path): double the angle
      final a = math.atan2(dy, dx) * 2;
      _c += math.cos(a) * len;
      _s += math.sin(a) * len;
      _mx += (p.$1 + q.$1) / 2 * len;
      _my += (p.$2 + q.$2) / 2 * len;
      _weight += len;
      moves++;
    }
    _last
      ..clear()
      ..addAll(now);
  }

  static double _dist((double, double) a, (double, double) b) =>
      math.sqrt((a.$1 - b.$1) * (a.$1 - b.$1) + (a.$2 - b.$2) * (a.$2 - b.$2));

  /// The line across the main path (through its middle), or null when too little moved to tell (the page then
  /// asks the person to draw it).
  AskodoxEyesLine? line({String inside = 'a'}) {
    if (moves < 3 || _weight < 0.15) return null;
    final walk = math.atan2(_s, _c) / 2;
    if (math.sqrt(_c * _c + _s * _s) / _weight < 0.4) return null; // things went every which way
    final across = walk + math.pi / 2;
    final mx = _mx / _weight, my = _my / _weight;
    final dx = math.cos(across) * 0.4, dy = math.sin(across) * 0.4;
    double c(double v) => v.clamp(0.02, 0.98);
    return AskodoxEyesLine.from([c(mx - dx), c(my - dy), c(mx + dx), c(my + dy)], inside);
  }
}

/// When the herd is usually back: the middle of the last 5 days' return times (minutes after midnight), else 19:00.
int askodoxAiBackBy(List<int> returnMinutes) {
  final last = returnMinutes.length > 5 ? returnMinutes.sublist(returnMinutes.length - 5) : [...returnMinutes];
  if (last.length < 3) return 19 * 60;
  last.sort();
  return last[last.length ~/ 2];
}

/// How many went out and did not come back (0 when all are back or more came in).
int askodoxAiMissing(int out, int back) => math.max(0, out - back);

// ------------------------------------------------------------------------------------------------ 3.2 produce colour

/// One grade of a crop: hue range (degrees, may wrap past 360), and the least saturation / brightness, or the
/// most brightness for the dark (spoiled) grade.
class AskodoxAiShade {
  const AskodoxAiShade(this.grade, this.hueFrom, this.hueTo, {this.minSat = 0.35, this.minVal = 0.25, this.maxVal = 1});
  final String grade;
  final double hueFrom, hueTo, minSat, minVal, maxVal;

  bool has(double h, double s, double v) {
    if (s < minSat || v < minVal || v > maxVal) return false;
    return hueFrom <= hueTo ? h >= hueFrom && h <= hueTo : h >= hueFrom || h <= hueTo;
  }
}

/// Colour profiles per crop. Grades: ripe / half / raw / spoiled. A crop not here goes to the AI picture count.
const askodoxAiCrops = <String, List<AskodoxAiShade>>{
  'tomato': [
    AskodoxAiShade('spoiled', 0, 40, minSat: 0.35, minVal: 0.08, maxVal: 0.3),
    AskodoxAiShade('ripe', 345, 14),
    AskodoxAiShade('half', 15, 40),
    AskodoxAiShade('raw', 60, 150),
  ],
  'mango': [
    AskodoxAiShade('spoiled', 15, 50, minSat: 0.35, minVal: 0.08, maxVal: 0.3),
    AskodoxAiShade('ripe', 30, 55),
    AskodoxAiShade('half', 56, 75),
    AskodoxAiShade('raw', 76, 150),
  ],
  'banana': [
    AskodoxAiShade('spoiled', 15, 55, minSat: 0.3, minVal: 0.08, maxVal: 0.3),
    AskodoxAiShade('ripe', 40, 64),
    AskodoxAiShade('raw', 65, 130),
  ],
  'chilli': [
    AskodoxAiShade('ripe', 345, 14),
    AskodoxAiShade('raw', 60, 150),
  ],
  'lemon': [
    AskodoxAiShade('ripe', 42, 64),
    AskodoxAiShade('raw', 65, 130),
  ],
};

(double, double, double) askodoxAiHsv(int r, int g, int b) {
  final rf = r / 255, gf = g / 255, bf = b / 255;
  final mx = math.max(rf, math.max(gf, bf)), mn = math.min(rf, math.min(gf, bf)), d = mx - mn;
  var h = 0.0;
  if (d > 0) {
    if (mx == rf) {
      h = 60 * (((gf - bf) / d) % 6);
    } else if (mx == gf) {
      h = 60 * ((bf - rf) / d + 2);
    } else {
      h = 60 * ((rf - gf) / d + 4);
    }
  }
  if (h < 0) h += 360;
  return (h, mx == 0 ? 0 : d / mx, mx);
}

/// One counted heap of a grade on the picture (for the coloured rings): centre and size as shares.
class AskodoxAiSpot {
  const AskodoxAiSpot(this.grade, this.x, this.y, this.size, this.count);
  final String grade;
  final double x, y, size;
  final int count;
}

/// The on-phone estimate: counts per grade ("సుమారు"), and the spots to draw. [rgb] is w x h x 3.
({Map<String, int> counts, List<AskodoxAiSpot> spots}) askodoxAiProduce(Uint8List rgb, int w, int h, String crop) {
  final shades = askodoxAiCrops[crop] ?? const <AskodoxAiShade>[];
  if (shades.isEmpty || w <= 0 || h <= 0 || rgb.length < w * h * 3) return (counts: <String, int>{}, spots: []);
  // work on at most 160 x 160 cells
  final step = math.max(1, (math.max(w, h) / 160).ceil());
  final gw = (w / step).ceil(), gh = (h / step).ceil();
  final grade = List<int>.filled(gw * gh, -1);
  for (var gy = 0; gy < gh; gy++) {
    for (var gx = 0; gx < gw; gx++) {
      final o = ((gy * step) * w + gx * step) * 3;
      final (hu, s, v) = askodoxAiHsv(rgb[o], rgb[o + 1], rgb[o + 2]);
      for (var i = 0; i < shades.length; i++) {
        if (shades[i].has(hu, s, v)) {
          grade[gy * gw + gx] = i;
          break;
        }
      }
    }
  }
  // connected regions per grade
  final regions = <(int, int, double, double)>[]; // grade, cells, cx, cy
  final seen = List<bool>.filled(gw * gh, false);
  for (var i = 0; i < grade.length; i++) {
    if (grade[i] < 0 || seen[i]) continue;
    final g = grade[i];
    final stack = [i];
    seen[i] = true;
    var cells = 0;
    var sx = 0.0, sy = 0.0;
    while (stack.isNotEmpty) {
      final c = stack.removeLast();
      cells++;
      final cx = c % gw, cy = c ~/ gw;
      sx += cx;
      sy += cy;
      for (final (nx, ny) in [(cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)]) {
        if (nx < 0 || ny < 0 || nx >= gw || ny >= gh) continue;
        final n = ny * gw + nx;
        if (!seen[n] && grade[n] == g) {
          seen[n] = true;
          stack.add(n);
        }
      }
    }
    if (cells >= 4) regions.add((g, cells, (sx / cells + 0.5) / gw, (sy / cells + 0.5) / gh));
  }
  if (regions.isEmpty) return (counts: <String, int>{}, spots: []);
  final sizes = [for (final r in regions) r.$2]..sort();
  // the typical single fruit: the median of the regions that are not specks
  final big = sizes.where((s) => s >= sizes.last * 0.05).toList();
  final one = big[big.length ~/ 2];
  final counts = <String, int>{};
  final spots = <AskodoxAiSpot>[];
  for (final r in regions) {
    if (r.$2 < one * 0.3) continue; // a speck, a leaf tip, a reflection
    final n = math.max(1, (r.$2 / one).round()); // touching fruits make one region
    final name = shades[r.$1].grade;
    counts[name] = (counts[name] ?? 0) + n;
    spots.add(AskodoxAiSpot(name, r.$3, r.$4, math.sqrt(r.$2 / (gw * gh)), n));
  }
  return (counts: counts, spots: spots);
}

// ------------------------------------------------------------------------------------------------ 3.3 night

/// Design 7: motion still raises the night alarm exactly as today. The AI only HOLDS BACK an alarm when, in good
/// light, it saw a small animal and no person in each of the last 3 looks. It never needs a person to alarm.
class AskodoxAiNightFilter {
  final _looks = <(bool animal, bool person, bool light)>[];
  int animalVisits = 0;
  bool _holding = false;

  void feed(List<AskodoxAiThing> things, {required bool goodLight}) {
    final person = things.any((t) => t.label == 'person');
    final animal = things.any((t) => askodoxAiSmallAnimals.contains(t.label));
    _looks.add((animal, person, goodLight));
    if (_looks.length > 3) _looks.removeAt(0);
    final now = holdBack;
    if (now && !_holding) animalVisits++;
    _holding = now;
  }

  bool get holdBack => _looks.length == 3 && _looks.every((l) => l.$1 && !l.$2 && l.$3);
}

// ------------------------------------------------------------------------------------------------ 3.4 birth watch

class _Beast {
  _Beast(this.x, this.y, this.lying);
  double x, y;
  bool? lying;
  int lyingSince = 0;
  bool side = false; // lying flat on its side (very wide box)
  int unseen = 0;
}

/// Pen watch: restlessness (lie-down / get-up switches + moves) per 10 minutes against the pen's own first 2 hours.
/// Says "may be close to giving birth" when it stays 3x the usual for 20 minutes, or an animal lies flat on its
/// side for 15 minutes after being restless. Once per 30 minutes. An aid, not a vet.
class AskodoxAiPen {
  AskodoxAiPen(this.start);
  final int start;
  static const window = 10 * 60 * 1000, learn = 2 * 60 * 60 * 1000;
  final _beasts = <_Beast>[];
  final _events = <int>[];
  int _learnEvents = 0;
  int? _restlessSince, _lastRestless, _lastAlert;

  bool learning(int t) => t - start < learn;

  /// Usual events per 10 minutes (at least 1, so a calm pen does not alarm on two moves).
  double get usual => math.max(1, _learnEvents / (learn / window));

  int eventsNow(int t) => _events.where((e) => t - e <= window).length;

  /// One look ([aspect] = picture width / height). True = say it now.
  bool feed(int t, List<AskodoxAiThing> things, double aspect) {
    final animals = askodoxAiOf(things, askodoxAiPenAnimals);
    final used = <_Beast>{};
    var events = 0;
    for (final a in animals) {
      final tall = a.tallness(aspect);
      final lying = tall < 0.55 ? true : (tall > 0.7 ? false : null);
      _Beast? best;
      var bestD = 0.2;
      for (final b in _beasts) {
        if (used.contains(b)) continue;
        final d = math.sqrt((b.x - a.cx) * (b.x - a.cx) + (b.y - a.cy) * (b.y - a.cy));
        if (d < bestD) {
          bestD = d;
          best = b;
        }
      }
      if (best == null) {
        final b = _Beast(a.cx, a.cy, lying)..lyingSince = t;
        _beasts.add(b);
        used.add(b);
        continue;
      }
      used.add(best);
      if (bestD > 0.08) events++;
      if (lying != null && best.lying != null && lying != best.lying) {
        events++;
        best.lyingSince = t;
      }
      if (lying != null) {
        if (best.lying == null) best.lyingSince = t;
        best.lying = lying;
      }
      final side = best.lying == true && tall < 0.4;
      if (side && !best.side) best.lyingSince = t;
      best.side = side;
      best.x = a.cx;
      best.y = a.cy;
      best.unseen = 0;
    }
    for (final b in _beasts) {
      if (!used.contains(b)) b.unseen++;
    }
    _beasts.removeWhere((b) => b.unseen > 10);
    for (var i = 0; i < events; i++) {
      _events.add(t);
    }
    _events.removeWhere((e) => t - e > window);
    if (learning(t)) {
      _learnEvents += events;
      return false;
    }
    final restless = eventsNow(t) >= 3 * usual;
    if (restless) {
      _restlessSince ??= t;
      _lastRestless = t;
    } else {
      _restlessSince = null;
    }
    final longRestless = _restlessSince != null && t - _restlessSince! >= 20 * 60 * 1000;
    final flat = _lastRestless != null &&
        t - _lastRestless! <= 60 * 60 * 1000 &&
        _beasts.any((b) => b.side && t - b.lyingSince >= 15 * 60 * 1000);
    if (!(longRestless || flat)) return false;
    if (_lastAlert != null && t - _lastAlert! < 30 * 60 * 1000) return false;
    _lastAlert = t;
    return true;
  }
}

// ------------------------------------------------------------------------------------------------ what is at the gate

/// Which group of [askodoxAiTargets] stands in front of the camera, from the last 12 looks.
class AskodoxAiSeen {
  final _looks = <Set<String>>[];

  void feed(List<AskodoxAiThing> things) {
    _looks.add({
      for (final t in askodoxAiTargets.entries)
        if (askodoxAiOf(things, t.value).isNotEmpty) t.key
    });
    if (_looks.length > 12) _looks.removeAt(0);
  }

  /// Another group than [chosen], seen in 6 of the last 12 looks while the chosen one was in none. Null = no guess.
  String? instead(String chosen) {
    if (_looks.any((l) => l.contains(chosen))) return null;
    String? best;
    var most = 5;
    for (final k in askodoxAiTargets.keys) {
      final n = _looks.where((l) => l.contains(k)).length;
      if (n > most) {
        most = n;
        best = k;
      }
    }
    return best;
  }
}

// ------------------------------------------------------------------------------------------------ 3.5 vehicle

enum AskodoxAiVehicle { bike, car, auto, tractor, lorry }

/// The default limit the person says yes to once per vehicle ("మీరు పెట్టిన హద్దు"; design 7).
int askodoxAiDefaultLimit(AskodoxAiVehicle v) => switch (v) {
      AskodoxAiVehicle.bike => 60,
      AskodoxAiVehicle.car => 80,
      AskodoxAiVehicle.auto => 50,
      AskodoxAiVehicle.tractor => 30,
      AskodoxAiVehicle.lorry => 60,
    };

/// Speed-limit board reader: a number a board can carry, read in 2 of the last 3 reads with red around it. The
/// board's limit holds until the vehicle has gone 2 km AND 5 minutes have passed (slow town traffic keeps it 5
/// minutes, the highway 2 km).
class AskodoxAiSpeedBoard {
  static const values = {20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80, 90, 100, 110, 120};
  final _reads = <int?>[];
  int? limit;
  int _at = 0;
  double _atKm = 0;

  /// One read of the right half of the road picture: [text] from on-phone text recognition, [redShare] = share of
  /// red pixels around it (0..1). [km] = trip distance so far.
  void feed(int t, double km, String text, double redShare) {
    int? n;
    if (redShare >= 0.06) {
      for (final m in RegExp(r'(?<!\d)(\d{2,3})(?!\d)').allMatches(text)) {
        final v = int.parse(m.group(1)!);
        if (values.contains(v)) {
          n = v;
          break;
        }
      }
    }
    _reads.add(n);
    if (_reads.length > 3) _reads.removeAt(0);
    if (n != null && _reads.where((r) => r == n).length >= 2) {
      limit = n;
      _at = t;
      _atKm = km;
    }
  }

  /// The board's limit if it still holds, else null (the person's own limit applies).
  int? current(int t, double km) {
    if (limit == null) return null;
    if (t - _at > 5 * 60 * 1000 && km - _atKm > 2) limit = null;
    return limit;
  }
}

/// Over the limit + 5 for 4 seconds -> say "slow down", at most once per 30 seconds.
class AskodoxAiSpeedWatch {
  int? _overSince, _lastSaid;

  bool feed(int t, double kmh, int limit) {
    if (kmh <= limit + 5) {
      _overSince = null;
      return false;
    }
    _overSince ??= t;
    if (t - _overSince! < 4000) return false;
    if (_lastSaid != null && t - _lastSaid! < 30000) return false;
    _lastSaid = t;
    return true;
  }
}

/// Real widths (m) for the distance guess.
const askodoxAiWidths = <String, double>{
  'car': 1.8,
  'bus': 2.5,
  'truck': 2.5,
  'motorcycle': 0.8,
  'bicycle': 0.6,
  'person': 0.5,
  'cow': 0.8,
  'horse': 0.6,
  'dog': 0.3,
  'sheep': 0.5,
};

/// Distance guess (m) from the box width and the camera's view angle; null for a thing of unknown width.
double? askodoxAiDistance(AskodoxAiThing t, {double viewDeg = 65}) {
  final real = askodoxAiWidths[t.label];
  if (real == null || t.w <= 0.005) return null;
  return real / (2 * math.tan(viewDeg / 2 * math.pi / 180) * t.w);
}

/// In the lane ahead: centre in the middle 40 % and its bottom in the lower 70 % of the road picture.
bool askodoxAiInLane(AskodoxAiThing t) => t.cx >= 0.3 && t.cx <= 0.7 && t.b >= 0.3;

/// What the road camera says on one look.
enum AskodoxAiRoad { closeAhead, animalOnRoad, redSignal }

/// The road watch: time to collision with the thing ahead (needs no calibration: width / how fast the width grows,
/// over the last second), an animal or person in the lane at speed, a red light or stop sign while moving.
class AskodoxAiRoadWatch {
  final _widths = <(int, double)>[];
  final _last = <AskodoxAiRoad, int>{};
  static const _gap = {AskodoxAiRoad.closeAhead: 4000, AskodoxAiRoad.animalOnRoad: 10000, AskodoxAiRoad.redSignal: 20000};
  double? ttc;

  /// [redOf] gives the red share of a traffic light's box (from the picture).
  List<AskodoxAiRoad> feed(int t, double kmh, List<AskodoxAiThing> things,
      {double Function(AskodoxAiThing light)? redOf}) {
    final out = <AskodoxAiRoad>[];
    final ahead = [for (final x in things) if (askodoxAiWidths.containsKey(x.label) && askodoxAiInLane(x)) x]
      ..sort((p, q) => q.w.compareTo(p.w));
    ttc = null;
    if (ahead.isEmpty) {
      _widths.clear();
    } else {
      final lead = ahead.first;
      _widths.add((t, lead.w));
      _widths.removeWhere((w) => t - w.$1 > 1000);
      // a jump in width = another thing became the lead: start again
      if (_widths.length >= 2 && (_widths[_widths.length - 2].$2 - lead.w).abs() > lead.w * 0.5) {
        _widths.removeRange(0, _widths.length - 1);
      }
      if (_widths.length >= 3) {
        final first = _widths.first, dt = (t - first.$1) / 1000;
        final grow = (lead.w - first.$2) / (dt <= 0 ? 1 : dt);
        if (dt >= 0.4 && grow > 0) ttc = lead.w / grow;
      }
      if (ttc != null && ttc! < 2.5 && kmh > 15) _say(t, AskodoxAiRoad.closeAhead, out);
      if (kmh > 30 && ahead.any((x) => const {'cow', 'person', 'horse', 'dog', 'sheep'}.contains(x.label))) {
        _say(t, AskodoxAiRoad.animalOnRoad, out);
      }
    }
    if (kmh > 20) {
      final stop = things.any((x) => x.label == 'stop sign' && x.score >= 0.5);
      final red = things.any((x) => x.label == 'traffic light' && redOf != null && redOf(x) >= 0.3);
      if (stop || red) _say(t, AskodoxAiRoad.redSignal, out);
    }
    return out;
  }

  void _say(int t, AskodoxAiRoad what, List<AskodoxAiRoad> out) {
    final last = _last[what];
    if (last != null && t - last < _gap[what]!) return;
    _last[what] = t;
    out.add(what);
  }
}

/// Share of clearly red pixels inside a thing's box on the square input (for traffic lights and boards).
double askodoxAiRedShare(AskodoxAiSquare s, AskodoxAiThing t) {
  const side = askodoxAiSide;
  int px(double share, double scale, double pad) => ((pad + share * scale) * side).round().clamp(0, side - 1);
  final x0 = px(t.l, s.box.scaleX, s.box.padX), x1 = px(t.r, s.box.scaleX, s.box.padX);
  final y0 = px(t.t, s.box.scaleY, s.box.padY), y1 = px(t.b, s.box.scaleY, s.box.padY);
  var red = 0, all = 0;
  for (var y = y0; y <= y1; y++) {
    for (var x = x0; x <= x1; x++) {
      final o = (y * side + x) * 3;
      final (h, sat, v) = askodoxAiHsv(s.rgb[o], s.rgb[o + 1], s.rgb[o + 2]);
      all++;
      if ((h >= 340 || h <= 15) && sat >= 0.45 && v >= 0.35) red++;
    }
  }
  return all == 0 ? 0 : red / all;
}

/// What the driver camera says.
enum AskodoxAiDriver { sleepy, teaBreak, noFace }

/// Drowsiness: both eyes closed (open-probability < 0.25) for 1.2 s at ANY speed, or head down (Euler X < -25) for
/// 2 s while moving > 20 km/h, with the speed unknown ([kmh] null), or in test. Owner 2026-12-29: closed eyes gave
/// no alert, because the watch waited silently for 20 km/h from the GPS. Unknown eyes never count as closed (design
/// 7), but up to [_grace] looks without them do not start the count again: no face -> "noFace" once.
/// 3 sleepy alerts in 30 minutes -> "take a tea break" once.
class AskodoxAiDrowsy {
  int? _closedSince, _downSince, _lastSaid;
  final _said = <int>[];
  bool _teaSaid = false, _noFaceSaid = false;
  int _missing = 0;
  static const _grace = 2;

  /// What the last looks saw, for the page: true = closed, false = open, null = the eyes are not seen.
  bool? get closed => _missing > _grace ? null : _closedNow;
  bool? _closedNow;

  List<AskodoxAiDriver> feed(int t, {double? leftOpen, double? rightOpen, double? headX, required double? kmh,
      bool test = false}) {
    final out = <AskodoxAiDriver>[];
    final face = leftOpen != null && rightOpen != null;
    if (!face) {
      _missing++;
      if (_missing > _grace) {
        _closedSince = null;
        _downSince = null;
      }
      if (_missing >= 20 && !_noFaceSaid) {
        _noFaceSaid = true;
        out.add(AskodoxAiDriver.noFace);
      }
      return out;
    }
    _missing = 0;
    _closedNow = leftOpen < 0.25 && rightOpen < 0.25;
    if (_closedNow == true) {
      _closedSince ??= t;
    } else {
      _closedSince = null;
    }
    // looking down at the phone while standing is not sleep; the speed gate stays for the head alone
    if ((test || kmh == null || kmh > 20) && headX != null && headX < -25) {
      _downSince ??= t;
    } else {
      _downSince = null;
    }
    final sleepy = (_closedSince != null && t - _closedSince! >= 1200) || (_downSince != null && t - _downSince! >= 2000);
    if (sleepy && (_lastSaid == null || t - _lastSaid! >= 10000)) {
      _lastSaid = t;
      _said.add(t);
      _said.removeWhere((s) => t - s > 30 * 60 * 1000);
      out.add(AskodoxAiDriver.sleepy);
      if (_said.length >= 3 && !_teaSaid) {
        _teaSaid = true;
        out.add(AskodoxAiDriver.teaBreak);
      }
    }
    return out;
  }
}

/// The drive: distance, alerts, and the end after 3 minutes parked (only after it has moved).
class AskodoxAiTrip {
  double km = 0;
  int speedAlerts = 0, sleepyAlerts = 0;
  bool moved = false;
  int? _stillSince;
  (double, double)? _at;

  /// [lat] / [lng] from GPS. True = the drive is over (parked 3 minutes).
  bool feed(int t, double kmh, double lat, double lng) {
    final at = _at;
    if (at != null) {
      final d = askodoxAiMetres(at.$1, at.$2, lat, lng);
      if (d < 500) km += d / 1000; // a GPS jump is not driving
    }
    _at = (lat, lng);
    if (kmh >= 8) moved = true;
    if (kmh < 3) {
      _stillSince ??= t;
    } else {
      _stillSince = null;
    }
    return moved && _stillSince != null && t - _stillSince! >= 3 * 60 * 1000;
  }
}

double askodoxAiMetres(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  final p1 = lat1 * math.pi / 180, p2 = lat2 * math.pi / 180;
  final dp = (lat2 - lat1) * math.pi / 180, dl = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dp / 2) * math.sin(dp / 2) + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
  return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

// ------------------------------------------------------------------------------------------------ 3.6 home

/// The home sounds the person can switch on, with their YAMNet classes and how sure the model must be.
enum AskodoxAiHomeSound { babyCry, scream, smokeAlarm, glass }

const askodoxAiHomeSounds = <AskodoxAiHomeSound, (List<int>, double)>{
  AskodoxAiHomeSound.babyCry: ([AskodoxAiSound.babyCry, AskodoxAiSound.crying], 0.4),
  AskodoxAiHomeSound.scream: ([AskodoxAiSound.screaming], 0.5),
  AskodoxAiHomeSound.smokeAlarm: ([AskodoxAiSound.smokeAlarm, AskodoxAiSound.fireAlarm], 0.4),
  AskodoxAiHomeSound.glass: ([AskodoxAiSound.glass, AskodoxAiSound.shatter], 0.4),
};

/// A sound heard in 3 of the last 5 windows -> alert, then quiet for 3 minutes.
class AskodoxAiSoundWatch {
  AskodoxAiSoundWatch(this.sound);
  final AskodoxAiHomeSound sound;
  final _hits = <bool>[];
  int? _last;

  bool feed(int t, Map<int, double> scores) {
    final (labels, need) = askodoxAiHomeSounds[sound]!;
    final hit = labels.any((l) => (scores[l] ?? 0) >= need);
    _hits.add(hit);
    if (_hits.length > 5) _hits.removeAt(0);
    if (_hits.where((h) => h).length < 3) return false;
    if (_last != null && t - _last! < 3 * 60 * 1000) return false;
    _last = t;
    _hits.clear();
    return true;
  }
}

/// Fall seen by the camera: a person goes from standing (tall) to lying (wide) within 1.5 s with the centre dropping
/// more than 15 % of the picture, and stays lying 10 s -> the phone asks aloud "are you OK?".
class AskodoxAiFallWatch {
  final _standing = <(int, double)>[]; // when last seen standing, centre y
  int? _fallAt;
  bool _asked = false;

  bool feed(int t, List<AskodoxAiThing> things, double aspect) {
    final people = askodoxAiOf(things, const ['person'])..sort((p, q) => q.area.compareTo(p.area));
    if (people.isEmpty) return false;
    final p = people.first;
    final tall = p.tallness(aspect);
    _standing.removeWhere((s) => t - s.$1 > 1500);
    if (tall > 1.2) {
      _standing.add((t, p.cy));
      _fallAt = null;
      _asked = false;
      return false;
    }
    if (tall < 0.8) {
      if (_fallAt == null && _standing.any((s) => p.cy - s.$2 > 0.15)) _fallAt = t;
      if (_fallAt != null && !_asked && t - _fallAt! >= 10000) {
        _asked = true;
        return true;
      }
    }
    return false;
  }
}

/// Fall of a carried phone: free fall (< 0.4 g for 150 ms), a hit (> 2.5 g) within a second, then lying still
/// (within 0.15 g of 1 g) for 10 s -> ask aloud. [g] = the accelerometer's size in g.
class AskodoxAiPhoneFall {
  int? _freeSince, _freeAt, _hitAt, _stillSince;

  bool feed(int t, double g) {
    if (g < 0.4) {
      _freeSince ??= t;
      if (t - _freeSince! >= 150) _freeAt = t;
    } else {
      _freeSince = null;
    }
    if (g > 2.5 && _freeAt != null && t - _freeAt! <= 1000) {
      _hitAt = t;
      _stillSince = null;
      return false;
    }
    if (_hitAt == null) return false;
    if ((g - 1).abs() <= 0.15) {
      _stillSince ??= t;
      if (t - _stillSince! >= 10000) {
        _hitAt = null;
        _freeAt = null;
        _stillSince = null;
        return true;
      }
    } else if (t - _hitAt! > 1500) {
      _hitAt = null; // got up and walked: not a fall
      _stillSince = null;
    }
    return false;
  }
}

// ------------------------------------------------------------------------------------------------ 3.7 exercise

/// Repetitions from a person's centre going up and down (skipping, squats, jumping jacks): a rep is a top point
/// at least 3 % of the picture above the low points on both sides, at least 0.25 s after the last rep.
class AskodoxAiReps {
  int count = 0;
  double? _low, _high;
  bool _goingUp = false;
  int _lastRep = -100000;

  /// [y] = centre height share (0 = top of the picture). True = a rep was counted on this look.
  bool feed(int t, double y) {
    _low ??= y;
    _high ??= y;
    if (!_goingUp) {
      if (y > _low!) _low = y; // still going down (y grows)
      if (_low! - y >= 0.03) {
        _goingUp = true;
        _high = y;
      }
      return false;
    }
    if (y < _high!) _high = y;
    if (y - _high! >= 0.03) {
      _goingUp = false;
      _low = y;
      if (t - _lastRep >= 250) {
        _lastRep = t;
        count++;
        return true;
      }
    }
    return false;
  }
}

// ------------------------------------------------------------------------------------------------ fixed lines

/// The lines an alert speaks / pushes. Fixed per kind and language; no numbers (numbers are on screen).
enum AskodoxAiLine {
  slowDown,
  redSignal,
  closeAhead,
  animalOnRoad,
  sleepy,
  teaBreak,
  noFace,
  onlyEyes,
  babyCry,
  areYouOk,
  fall,
  scream,
  smokeAlarm,
  glass,
  herdMissing,
  birth,
  intruder,
  crowded,
}

const _lines = <AskodoxAiLine, Map<String, String>>{
  AskodoxAiLine.slowDown: {'te': 'స్పీడ్ తగ్గించండి', 'en': 'Slow down', 'hi': 'स्पीड कम करें'},
  AskodoxAiLine.redSignal: {'te': 'ముందు రెడ్ సిగ్నల్, ఆగండి', 'en': 'Red signal ahead, stop', 'hi': 'आगे लाल सिग्नल, रुकिए'},
  AskodoxAiLine.closeAhead: {
    'te': 'జాగ్రత్త, ముందు బండి దగ్గరగా ఉంది',
    'en': 'Careful, the vehicle ahead is close',
    'hi': 'सावधान, आगे की गाड़ी पास है'
  },
  AskodoxAiLine.animalOnRoad: {
    'te': 'జాగ్రత్త, రోడ్డుపై పశువు లేదా మనిషి',
    'en': 'Careful, an animal or person on the road',
    'hi': 'सावधान, सड़क पर जानवर या आदमी'
  },
  AskodoxAiLine.sleepy: {
    'te': 'నిద్ర వస్తోంది, బండి పక్కకి ఆపండి',
    'en': 'You look sleepy, stop by the side',
    'hi': 'नींद आ रही है, गाड़ी किनारे रोकिए'
  },
  AskodoxAiLine.teaBreak: {'te': 'కొంచెం ఆగి టీ బ్రేక్ తీసుకోండి', 'en': 'Take a tea break', 'hi': 'थोड़ा रुककर चाय पी लीजिए'},
  AskodoxAiLine.noFace: {
    'te': 'నిద్ర చూడటం ఆఫ్, ముఖం కనిపించట్లేదు',
    'en': 'Sleep check off, face not visible',
    'hi': 'नींद की जाँच बंद, चेहरा नहीं दिख रहा'
  },
  AskodoxAiLine.onlyEyes: {
    'te': 'ఇప్పుడు మీ కళ్ళు మాత్రమే చూస్తున్నాను, రోడ్డు మీరే చూసుకోండి',
    'en': 'I watch only your eyes now, please watch the road yourself',
    'hi': 'अब मैं सिर्फ़ आपकी आँखें देख रहा हूँ, सड़क आप ख़ुद देखिए'
  },
  AskodoxAiLine.babyCry: {'te': 'పాప ఏడుస్తోంది', 'en': 'The baby is crying', 'hi': 'बच्चा रो रहा है'},
  AskodoxAiLine.areYouOk: {
    'te': 'మీరు బాగున్నారా? అవును అనండి',
    'en': 'Are you OK? Say yes',
    'hi': 'क्या आप ठीक हैं? हाँ बोलिए'
  },
  AskodoxAiLine.fall: {
    'te': 'ఎవరో పడిపోయినట్టు ఉంది, చూడండి',
    'en': 'Someone may have fallen, please check',
    'hi': 'कोई गिर गया लगता है, देखिए'
  },
  AskodoxAiLine.scream: {'te': 'అరుపు వినిపించింది, చూడండి', 'en': 'A scream was heard, please check', 'hi': 'चीख सुनाई दी, देखिए'},
  AskodoxAiLine.smokeAlarm: {
    'te': 'పొగ / ఫైర్ అలారం మోగుతోంది',
    'en': 'A smoke or fire alarm is ringing',
    'hi': 'धुएँ / फ़ायर का अलार्म बज रहा है'
  },
  AskodoxAiLine.glass: {'te': 'అద్దం పగిలిన శబ్దం', 'en': 'Glass breaking was heard', 'hi': 'काँच टूटने की आवाज़'},
  AskodoxAiLine.herdMissing: {
    'te': 'పశువులు అన్నీ తిరిగి రాలేదు, చూస్తారా?',
    'en': 'Not all the animals are back, check?',
    'hi': 'सब पशु वापस नहीं आए, देखेंगे?'
  },
  AskodoxAiLine.birth: {
    'te': 'ఈ జంతువు చాలా అశాంతిగా ఉంది, ఈనే సమయం కావచ్చు. చూస్తారా?',
    'en': 'This animal is very restless, it may be close to giving birth. Check?',
    'hi': 'यह जानवर बहुत बेचैन है, ब्याने का समय हो सकता है। देखेंगे?'
  },
  AskodoxAiLine.intruder: {
    'te': 'మిమ్మల్ని కెమెరా చూస్తోంది',
    'en': 'You are on camera',
    'hi': 'आपको कैमरा देख रहा है'
  },
  AskodoxAiLine.crowded: {
    'te': 'గుంపుగా వస్తున్నాయి, లెక్క తక్కువ రావచ్చు',
    'en': 'Coming in a bunch, the count may be low',
    'hi': 'झुंड में आ रहे हैं, गिनती कम आ सकती है'
  },
};

/// The line in [lang] (te / en / hi), English when the language has none.
String askodoxAiLine(AskodoxAiLine line, String lang) {
  final m = _lines[line]!;
  return m[lang] ?? m['en']!;
}

/// The words every aid job shows before it starts (design 3.4, 3.5, 3.6).
String? askodoxAiAidLine(AskodoxAiJob job, String lang) {
  final te = lang == 'te';
  return switch (job) {
    AskodoxAiJob.vehicle => te
        ? 'ఇది సహాయం మాత్రమే. బండి నడిపేవారే బాధ్యులు. ఫోన్‌ని స్టాండ్‌లో పెట్టండి, నడుపుతూ తాకవద్దు.'
        : askodoxWordsFor('This is only an aid. The driver is responsible. Put the phone in a mount and do not touch it while driving.'),
    AskodoxAiJob.home => te
        ? 'ఇది సహాయం మాత్రమే, ప్రాణ రక్షణ పరికరం కాదు. అత్యవసరమైతే 112 కి ఫోన్ చేయండి.'
        : askodoxWordsFor('This is only an aid, not a life-safety device. In an emergency call 112.'),
    AskodoxAiJob.birth => te
        ? 'ఇది సహాయం మాత్రమే, పశువైద్యుడి సలహా తీసుకోండి.'
        : askodoxWordsFor("This is only an aid. Please take a vet's advice."),
    _ => null,
  };
}
