import 'dart:math' as math;
import '../../core/i18n/app_words.dart';

// CAMERA EYES, phase 1 (owner 2026-12-10, docs/designs/camera-eyes/design_draft.md). Pure logic, no Flutter:
// the shop's camera phone turns DVR still pictures into numbers itself. Nothing here leaves the phone.
//
// HONEST LIMIT: there is no person / bird detector in phase 1. A "line" counts MOVING BLOBS that cross it -- a
// person, a crate, a man carrying birds -- so it counts TRIPS. Birds = trips x "birds per trip" (asked once).

/// Size of the grey grid a line / zone camera is compared on (finer than the night-guard grid).
const askodoxEyesGridW = 48, askodoxEyesGridH = 32;

/// A cell "changed" when its grey value moved by at least this much.
const askodoxEyesCellDelta = 28;

/// One moving thing between two pictures of the same camera: centre and size as shares of the frame (0..1).
class AskodoxEyesBlob {
  const AskodoxEyesBlob(this.x, this.y, this.cells, this.share);
  final double x, y, share;
  final int cells;
}

/// Moving blobs between two grey grids of [w] x [h] (same camera). Tiny specks (< 2 cells) and changes over most of
/// the frame (> 85%: light switched, camera moved) are not things.
List<AskodoxEyesBlob> askodoxEyesBlobs(List<int> before, List<int> now, int w, int h,
    {int cellDelta = askodoxEyesCellDelta}) {
  if (before.length != w * h || now.length != w * h) return const [];
  final changed = List<bool>.generate(w * h, (i) => (now[i] - before[i]).abs() >= cellDelta);
  final total = changed.where((c) => c).length;
  if (total > 0.85 * w * h) return const [];
  final seen = List<bool>.filled(w * h, false);
  final out = <AskodoxEyesBlob>[];
  for (var start = 0; start < w * h; start++) {
    if (!changed[start] || seen[start]) continue;
    final stack = [start];
    seen[start] = true;
    var n = 0;
    var sx = 0.0, sy = 0.0;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      final x = i % w, y = i ~/ w;
      n++;
      sx += x;
      sy += y;
      for (final d in const [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]) {
        final nx = x + d.$1, ny = y + d.$2;
        if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
        final j = ny * w + nx;
        if (changed[j] && !seen[j]) {
          seen[j] = true;
          stack.add(j);
        }
      }
    }
    if (n < 2) continue;
    out.add(AskodoxEyesBlob((sx / n + 0.5) / w, (sy / n + 0.5) / h, n, n / (w * h)));
  }
  return out;
}

/// The camera's still background (a slow average of its pictures). Blobs are found against the BACKGROUND, not the
/// last picture: comparing two pictures marks both where a thing was and where it is now (two blobs, the tracker
/// would follow the empty spot). A cell that matches the background learns fast; a changed cell learns very slowly,
/// so a parked crate becomes background in about a minute and a passing man never does.
List<double> askodoxEyesBackground(List<double>? bg, List<int> now, {int cellDelta = askodoxEyesCellDelta}) {
  if (bg == null || bg.length != now.length) return [for (final v in now) v.toDouble()];
  return [
    for (var i = 0; i < now.length; i++)
      bg[i] + (now[i] - bg[i]) * ((now[i] - bg[i]).abs() < cellDelta ? 0.25 : 0.02)
  ];
}

/// The line the owner drew (0..1 of the frame) and which side is the shop's inside ('a' = left of p1->p2).
class AskodoxEyesLine {
  const AskodoxEyesLine(this.x1, this.y1, this.x2, this.y2, {this.inside = 'a'});
  final double x1, y1, x2, y2;
  final String inside;

  double get length => math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));

  /// Signed distance of a point from the line as a share of the frame; > 0 = side 'a' (left of p1->p2).
  double side(double x, double y) {
    final len = length;
    if (len == 0) return 0;
    // picture y grows downwards, so "left of p1->p2" is where the plain cross product is negative
    return -((x2 - x1) * (y - y1) - (y2 - y1) * (x - x1)) / len;
  }

  /// Where along the drawn segment (0..1) the move from (ax, ay) to (bx, by) meets the line, null if parallel.
  double? at(double ax, double ay, double bx, double by) {
    final dx = bx - ax, dy = by - ay, ex = x2 - x1, ey = y2 - y1;
    final den = dx * ey - dy * ex;
    if (den.abs() < 1e-9) return null;
    // A + s*(B-A) = P1 + t*(P2-P1)  ->  t = ((A-P1) x d) / (e x d), with e x d = -den
    return ((ax - x1) * dy - (ay - y1) * dx) / -den;
  }

  Map<String, Object?> toJson() => {'line': [x1, y1, x2, y2], 'inside': inside};

  static AskodoxEyesLine? from(Object? line, Object? inside) {
    if (line is! List || line.length != 4) return null;
    final p = [for (final v in line) v is num ? v.toDouble().clamp(0.0, 1.0) : double.nan];
    if (p.any((v) => v.isNaN)) return null;
    final l = AskodoxEyesLine(p[0], p[1], p[2], p[3], inside: inside == 'b' ? 'b' : 'a');
    return l.length < 0.1 ? null : l;
  }
}

/// A point is on a side only when it is further than this from the line (jitter at the line never counts twice).
const askodoxEyesBand = 0.04;

/// Max distance a tracked thing may move between two pictures (2 a second) and still be the same thing.
const askodoxEyesMaxJump = 0.45;

/// A track is dropped after this many pictures without it.
const askodoxEyesDropAfter = 3;

class _Track {
  _Track(this.id, this.x, this.y);
  final int id;
  double x, y;
  int unseen = 0;
  int side = 0; // last clear side: 1 = a, -1 = b, 0 = not yet
  double? lastX, lastY; // where it was when last on a clear side
  bool countedIn = false, countedOut = false;
}

/// One per CAMERA (tracks never mix cameras). Feed it the blobs of each new picture; it returns crossings.
class AskodoxEyesTracker {
  AskodoxEyesTracker(this.line);
  final AskodoxEyesLine line;
  final _tracks = <_Track>[];
  var _next = 1;
  int ins = 0, outs = 0;

  /// The camera was off for a while (a phone side taking turns): forget where things were, so someone seen on
  /// the other side of the line after the gap is not counted as a crossing.
  void reset() => _tracks.clear();

  /// Returns (in, out) counted on this picture.
  (int, int) feed(List<AskodoxEyesBlob> blobs) {
    final free = [...blobs];
    final matched = <_Track>{};
    // nearest blob for each existing track, closest pairs first
    final pairs = <(double, _Track, AskodoxEyesBlob)>[];
    for (final t in _tracks) {
      for (final b in free) {
        final d = math.sqrt((t.x - b.x) * (t.x - b.x) + (t.y - b.y) * (t.y - b.y));
        if (d <= askodoxEyesMaxJump) pairs.add((d, t, b));
      }
    }
    pairs.sort((p, q) => p.$1.compareTo(q.$1));
    final used = <AskodoxEyesBlob>{};
    var newIn = 0, newOut = 0;
    for (final p in pairs) {
      if (matched.contains(p.$2) || used.contains(p.$3)) continue;
      matched.add(p.$2);
      used.add(p.$3);
      final t = p.$2;
      t.x = p.$3.x;
      t.y = p.$3.y;
      t.unseen = 0;
      final c = _check(t);
      newIn += c.$1;
      newOut += c.$2;
    }
    for (final t in _tracks) {
      if (!matched.contains(t)) t.unseen++;
    }
    _tracks.removeWhere((t) => t.unseen > askodoxEyesDropAfter);
    for (final b in free) {
      if (used.contains(b)) continue;
      final t = _Track(_next++, b.x, b.y);
      _check(t);
      _tracks.add(t);
    }
    ins += newIn;
    outs += newOut;
    return (newIn, newOut);
  }

  (int, int) _check(_Track t) {
    final d = line.side(t.x, t.y);
    final now = d > askodoxEyesBand ? 1 : (d < -askodoxEyesBand ? -1 : 0);
    if (now == 0) return (0, 0);
    var ins = 0, outs = 0;
    if (t.side != 0 && now != t.side && t.lastX != null) {
      final along = line.at(t.lastX!, t.lastY!, t.x, t.y);
      if (along != null && along >= -0.05 && along <= 1.05) {
        final insideSide = line.inside == 'a' ? 1 : -1;
        if (now == insideSide && !t.countedIn) {
          t.countedIn = true;
          ins = 1;
        } else if (now != insideSide && !t.countedOut) {
          t.countedOut = true;
          outs = 1;
        }
      }
    }
    t.side = now;
    t.lastX = t.x;
    t.lastY = t.y;
    return (ins, outs);
  }
}

/// A box (0..1: left, top, right, bottom).
class AskodoxEyesBox {
  const AskodoxEyesBox(this.l, this.t, this.r, this.b);
  final double l, t, r, b;
  bool has(double x, double y) => x >= l && x <= r && y >= t && y <= b;
  List<double> toJson() => [l, t, r, b];

  static AskodoxEyesBox? from(Object? raw) {
    if (raw is! List || raw.length != 4) return null;
    final p = [for (final v in raw) v is num ? v.toDouble().clamp(0.0, 1.0) : double.nan];
    if (p.any((v) => v.isNaN) || p[2] <= p[0] + 0.02 || p[3] <= p[1] + 0.02) return null;
    return AskodoxEyesBox(p[0], p[1], p[2], p[3]);
  }
}

/// How many moving things are in the zone right now.
int askodoxEyesZoneCount(List<AskodoxEyesBlob> blobs, AskodoxEyesBox box) =>
    blobs.where((b) => box.has(b.x, b.y)).length;

// ------------------------------------------------------------------------------------------------ scale display

/// The weight on a scale display read by on-phone text recognition. [decimals] = how many digits the scale shows
/// after the point (asked once at setup); the point is put back by that count when the reader missed it
/// ("235" with 2 decimals = 2.35). Only the first number is taken (rate / amount windows are not read). 0.05..500.
double? askodoxScaleValue(String read, {int decimals = 2}) {
  final cleaned = read
      .replaceAll(RegExp(r'[oO]'), '0')
      .replaceAll(RegExp(r'[lI|]'), '1')
      .replaceAll(',', '.')
      .replaceAll(RegExp(r'\s+'), '');
  final m = RegExp(r'\d+(?:\.\d+)?').firstMatch(cleaned);
  if (m == null) return null;
  final text = m.group(0)!;
  double? value;
  if (text.contains('.')) {
    final parts = text.split('.');
    if (decimals > 0 && parts[1].length != decimals) return null; // a lost / extra digit: not trusted
    value = double.tryParse(text);
  } else {
    final whole = int.tryParse(text);
    if (whole == null) return null;
    value = decimals <= 0 ? whole.toDouble() : whole / math.pow(10, decimals);
  }
  if (value == null || value < 0.05 || value > 500) return null;
  return double.parse(value.toStringAsFixed(3));
}

/// One settled weighing on the scale.
class AskodoxEyesWeighing {
  const AskodoxEyesWeighing(this.at, this.kg, this.trips);
  final DateTime at;
  final double kg;
  final int trips;
  Map<String, Object?> toJson() => {'at': at.toIso8601String(), 'kg': kg, 'trips': trips};
}

/// Turns display reads into weighings. A weighing = the same value three reads in a row (within half a step),
/// after the display was near 0 or changed by more than 0.5 kg, AND only while the place's line saw a crossing in
/// the last 10 minutes (else it is a customer sale on the counter scale: ignored).
class AskodoxEyesScale {
  AskodoxEyesScale({this.decimals = 2});
  final int decimals;
  final _recent = <double>[];
  double? _lastSettled;
  bool _armed = true;
  int unreadable = 0;
  int _tripsSince = 0;

  double get _step => decimals <= 0 ? 1 : 1 / math.pow(10, decimals);

  void addTrips(int n) => _tripsSince += n;

  /// [value] null = the display could not be read this time.
  AskodoxEyesWeighing? feed(double? value, DateTime at, {required bool unloading}) {
    if (value == null) {
      unreadable++;
      return null;
    }
    unreadable = 0;
    if (value < 0.1) {
      _armed = true;
      _recent.clear();
      return null;
    }
    if (_lastSettled != null && (value - _lastSettled!).abs() > 0.5) _armed = true;
    _recent.add(value);
    if (_recent.length > 3) _recent.removeAt(0);
    if (_recent.length < 3 || !_armed) return null;
    final tol = math.max(_step * 0.5 + 1e-9, 0.02);
    if (_recent.any((v) => (v - _recent.last).abs() > tol)) return null;
    _armed = false;
    _lastSettled = value;
    _recent.clear();
    if (!unloading) {
      _tripsSince = 0;
      return null; // a sale on the counter scale
    }
    final w = AskodoxEyesWeighing(at, value, _tripsSince);
    _tripsSince = 0;
    return w;
  }
}

/// Weighings closer than this make ONE arrival.
const askodoxEyesArrivalGap = Duration(minutes: 15);

/// One arrival (a delivery): its weighings summed.
class AskodoxEyesArrival {
  AskodoxEyesArrival(this.start);
  final DateTime start;
  DateTime last = DateTime.fromMillisecondsSinceEpoch(0);
  double kg = 0;
  int trips = 0, weighings = 0;

  /// Phase 3 D: unload-line `in` crossings during this arrival (a shop with no scale still gets an arrival).
  int crossed = 0;
  bool aiRead = false;

  /// Trips as the owner reads them: the weighings' trips, or the line crossings when they are more.
  int get tripsSeen => trips > crossed ? trips : crossed;

  /// Worth an owner card: a scale read it, or the unload line was crossed at least twice.
  bool get worthAsking => weighings > 0 || crossed >= 2;

  void cross(int ins, DateTime at) {
    crossed += ins;
    if (at.isAfter(last)) last = at;
  }

  void add(AskodoxEyesWeighing w, {bool ai = false}) {
    kg = double.parse((kg + w.kg).toStringAsFixed(3));
    trips += w.trips;
    weighings++;
    if (w.at.isAfter(last)) last = w.at;
    aiRead = aiRead || ai;
  }

  Map<String, Object?> toJson() => {
        'at': start.toIso8601String(),
        'last': last.toIso8601String(),
        'kg': kg,
        'trips': tripsSeen,
        'weighings': weighings,
        if (crossed > 0) 'crossed': crossed,
        if (aiRead) 'ai': true,
      };
}

// ------------------------------------------------------------------------------------------------ night guard

/// India time (the server's clock offset applied: old phones keep wrong clocks after a dead battery).
DateTime askodoxEyesIst(DateTime deviceNow, Duration serverOffset) =>
    deviceNow.toUtc().add(serverOffset).add(const Duration(hours: 5, minutes: 30));

/// The day a night STARTED (02:00 on the 11th belongs to the night of the 10th). [ist] is India wall time.
String askodoxEyesNightDay(DateTime ist) {
  final d = ist.hour < 12 ? ist.subtract(const Duration(days: 1)) : ist;
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

(int, int)? _hm(String s) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(s.trim());
  if (m == null) return null;
  final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
  if (h > 23 || mi > 59) return null;
  return (h, mi);
}

/// Tonight's guard window (India wall times) around [ist], from "HH:MM" to "HH:MM" (past midnight handled).
(DateTime, DateTime)? askodoxEyesNightWindow(String from, String to, DateTime ist) {
  final a = _hm(from), b = _hm(to);
  if (a == null || b == null) return null;
  final base = ist.hour < 12 ? ist.subtract(const Duration(days: 1)) : ist;
  var start = DateTime(base.year, base.month, base.day, a.$1, a.$2);
  // A FROM time before 12:00 is a closing after midnight (a hotel closing at 01:30): it belongs to the morning AFTER
  // the night's date (phase 2 fix, the same as the server's guard_window).
  if (a.$1 < 12) start = DateTime(base.year, base.month, base.day + 1, a.$1, a.$2);
  var end = DateTime(start.year, start.month, start.day, b.$1, b.$2);
  if (!end.isAfter(start)) end = end.add(const Duration(days: 1));
  return (start, end);
}

bool askodoxEyesInNight(String from, String to, DateTime ist) {
  final w = askodoxEyesNightWindow(from, to, ist);
  return w != null && !ist.isBefore(w.$1) && ist.isBefore(w.$2);
}

/// Night guard for one camera. Movement = enough cells changed in 3 of the last 4 looks. A whole-picture brightness
/// jump (the camera's IR day / night switch, a light) is skipped; after an alert the camera is quiet 10 minutes.
/// A night look also counts as movement when ONE patch of at least this many touching cells changed (camera demo,
/// 2026-12-19: a lone person walking in a closed shop seen by a wide CCTV view changes only 3-5% of the picture, under
/// the 6% share, so no alarm rang). Sensor noise and rain are scattered single cells, never one patch of 6; the
/// 3-of-4-looks rule still has to hold.
const askodoxNightPatchCells = 6;

/// The biggest patch of touching (8 neighbours) [changed] cells on a [w]-wide grid.
int askodoxEyesBiggestPatch(List<bool> changed, int w) {
  if (w <= 0) return 0;
  final h = changed.length ~/ w;
  final seen = List<bool>.filled(changed.length, false);
  var best = 0;
  for (var start = 0; start < w * h; start++) {
    if (!changed[start] || seen[start]) continue;
    final stack = [start];
    seen[start] = true;
    var n = 0;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      n++;
      final x = i % w, y = i ~/ w;
      for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          final nx = x + dx, ny = y + dy;
          if ((dx == 0 && dy == 0) || nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          final j = ny * w + nx;
          if (changed[j] && !seen[j]) {
            seen[j] = true;
            stack.add(j);
          }
        }
      }
    }
    if (n > best) best = n;
  }
  return best;
}

/// Seconds between two night looks of one camera while all is still, and while something is moving.
const askodoxNightLookSeconds = 3, askodoxNightBurstSeconds = 1;

/// Night looks in a row that keep showing the same change with nothing moving: the change is part of the scene now.
const askodoxNightSettleLooks = 10;

class AskodoxEyesNightGuard {
  AskodoxEyesNightGuard({this.threshold = 0.06, this.w = 24});
  final double threshold;

  /// The width of the motion grid the looks come in (24 x 16 on the camera phone).
  final int w;
  List<int>? _last;

  /// Camera rush test (owner 2026-12-20): the shop as it looked when all was still. Each look is compared with THIS,
  /// not only with the look before: a man who walks in and then stands still stays "moved" (comparing two looks of
  /// a still man shows nothing, so before this a man standing in the shop at night never rang).
  List<int>? _quiet;
  final _looks = <bool>[];
  DateTime? _quietUntil;
  int _skip = 0, _burst = 0, _sameChange = 0;

  static double _mean(List<int> g) => g.isEmpty ? 0 : g.reduce((a, b) => a + b) / g.length;

  /// When the next look of this camera should come: every [askodoxNightLookSeconds], and every
  /// [askodoxNightBurstSeconds] for a few looks after one that saw movement (a man walking through in 6 seconds
  /// used to be seen once or twice in 5-second looks: never the 3 looks the alarm needs).
  Duration get nextLook => Duration(seconds: _burst > 0 ? askodoxNightBurstSeconds : askodoxNightLookSeconds);

  /// The camera was reopened: the next look starts a fresh comparison (the jump is not movement).
  void reset() {
    _last = null;
    _quiet = null;
    _looks.clear();
    _burst = 0;
    _sameChange = 0;
  }

  bool _moved(List<int> a, List<int> b) {
    final moved = [for (var i = 0; i < a.length; i++) (a[i] - b[i]).abs() >= 28];
    final changed = moved.where((m) => m).length;
    return changed / a.length >= threshold || askodoxEyesBiggestPatch(moved, w) >= askodoxNightPatchCells;
  }

  /// True = raise ONE alert now. [unloadingRecently] = an unload line crossed in the last 10 minutes (a supplier
  /// van at 4 am becomes an arrival, not an alarm).
  bool feed(List<int> grey, DateTime at, {bool unloadingRecently = false}) {
    final before = _last;
    _last = grey;
    if (_burst > 0) _burst--;
    if (before == null || before.length != grey.length) {
      _quiet = grey;
      return false;
    }
    if ((_mean(grey) - _mean(before)).abs() > 40) {
      _skip = 2; // IR switch: the whole picture changed brightness
      _looks.clear();
      _quiet = null;
      return false;
    }
    if (_skip > 0) {
      _skip--;
      _quiet = grey;
      return false;
    }
    final quiet = _quiet ?? before;
    final moving = _moved(grey, before);
    final changed = moving || _moved(grey, quiet);
    if (moving) _burst = 3;
    if (!changed) {
      _quiet = grey; // the still shop follows the night light
      _sameChange = 0;
    } else if (!moving && ++_sameChange >= askodoxNightSettleLooks) {
      _quiet = grey; // a box moved / a door left open: part of the scene now, not a man
      _sameChange = 0;
    } else if (moving) {
      _sameChange = 0;
    }
    _looks.add(changed);
    if (_looks.length > 4) _looks.removeAt(0);
    if (unloadingRecently) return false;
    if (_quietUntil != null && at.isBefore(_quietUntil!)) return false;
    if (_looks.where((m) => m).length >= 3) {
      _quietUntil = at.add(const Duration(minutes: 10));
      _looks.clear();
      return true;
    }
    return false;
  }
}

// ------------------------------------------------------------------------------------------------ owner phone

/// Per-item words and a sane weight per animal (kg). Fish: no per-animal check.
class AskodoxEyesItem {
  const AskodoxEyesItem(this.key, this.te, this.en, this.minKg, this.maxKg);
  final String key, te, en;
  final double? minKg, maxKg;
}

const askodoxEyesItems = <AskodoxEyesItem>[
  AskodoxEyesItem('chicken', 'కోళ్లు', 'birds', 1.0, 4.0),
  AskodoxEyesItem('country_chicken', 'నాటు కోళ్లు', 'country birds', 0.8, 3.0),
  AskodoxEyesItem('mutton', 'మేకలు / గొర్రెలు', 'goats / sheep', 8, 45),
  AskodoxEyesItem('fish', 'చేపలు', 'fish', null, null),
];

AskodoxEyesItem askodoxEyesItem(String key) =>
    askodoxEyesItems.firstWhere((i) => i.key == key, orElse: () => askodoxEyesItems.first);

/// Learning factor of a place: median(real / camera) of the last 7 answers, kept 0.5..2.0 (1 with no answers).
double askodoxEyesFactor(List<(int, int)> realVsCamera) {
  final r = [
    for (final p in realVsCamera.length > 7 ? realVsCamera.sublist(realVsCamera.length - 7) : realVsCamera)
      if (p.$2 > 0) p.$1 / p.$2
  ]..sort();
  if (r.isEmpty) return 1;
  final mid = r.length ~/ 2;
  final med = r.length.isOdd ? r[mid] : (r[mid - 1] + r[mid]) / 2;
  return med.clamp(0.5, 2.0);
}

/// Birds (animals) estimated for an arrival: trips x per trip x the learning factor.
int askodoxEyesBirds(int trips, int perTrip, double factor) => (trips * perTrip * factor).round();

/// Whether the average weight per animal is believable for the item (null = no check for this item).
bool askodoxEyesSane(double kg, int count, AskodoxEyesItem item) {
  if (item.minKg == null || item.maxKg == null) return true;
  if (count <= 0) return false;
  final each = kg / count;
  return each >= item.minKg! && each <= item.maxKg!;
}

/// The arrival line the owner says yes / no / stop to. [ratePaise] = the rate of the owner's own last lot (null =
/// no earlier lot: yes only opens the yield page, no rate is guessed).
String askodoxEyesArrivalLine({
  required double kg,
  required int birds,
  required int trips,
  required AskodoxEyesItem item,
  required int? ratePaise,
  required bool sane,
  required bool aiRead,
  required bool te,
}) {
  final kgText = kg.toStringAsFixed(kg == kg.roundToDouble() ? 0 : 1);
  final ai = aiRead ? (askodoxWords(te, ' (కాటా అంకె AI చదివింది)', ' (scale read by AI)')) : '';
  final head = te
      ? 'కాటా $kgText kg$ai, సుమారు $birds ${item.te} (కెమెరా అంచనా, $trips ట్రిప్పులు).'
      : askodoxFill('Scale {0} kg{1}, about {2} {3} (camera estimate, {4} trips).', [kgText, ai, birds, item.en, trips]);
  if (!sane) return te ? '$head లెక్క సరిచూడండి. యీల్డ్ పేజీ తెరవనా?' : askodoxFill('{0} Please check the count. Open the yield page?', [head]);
  if (ratePaise == null || ratePaise <= 0) {
    return te ? '$head యీల్డ్ పేజీలో లాట్ రాయనా?' : askodoxFill('{0} Write it as a lot on the yield page?', [head]);
  }
  final rate = (ratePaise / 100).toStringAsFixed(ratePaise % 100 == 0 ? 0 : 2);
  return te
      ? '$head లాట్‌లో రాయనా? రేటు ₹$rate/kg (మీ చివరి లాట్ నుండి)'
      : askodoxFill('{0} Save it as a lot? Rate ₹{1}/kg (from your last lot)', [head, rate]);
}

/// QR the camera phone shows for pairing: `askodox-eyes:1:<business>:<kid>:<key b64url>`.
String askodoxEyesQr(String businessId, String kid, String keyB64) => 'askodox-eyes:1:$businessId:$kid:$keyB64';

/// (business, kid, key b64url) from a scanned pairing QR, or null.
(String, String, String)? askodoxEyesParseQr(String text) {
  final parts = text.trim().split(':');
  if (parts.length != 5 || parts[0] != 'askodox-eyes' || parts[1] != '1') return null;
  if (parts[2].isEmpty || !RegExp(r'^[0-9a-f]{16}$').hasMatch(parts[3])) return null;
  if (!RegExp(r'^[A-Za-z0-9_\-]{43}=?$').hasMatch(parts[4])) return null;
  return (parts[2], parts[3], parts[4]);
}

// ------------------------------------------------------------------------------------------------ phase 3 D: purchases

/// h:mm AM/PM of a camera-phone time. The runner writes India wall time (sometimes with a Z), so the hour is read as
/// written and never shifted again.
String askodoxEyesArrivalClock(String iso) {
  final t = DateTime.tryParse(iso);
  if (t == null) return iso;
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

String _eyesSpan(String at, String last) {
  final a = askodoxEyesArrivalClock(at);
  if (last.isEmpty) return a;
  final b = askodoxEyesArrivalClock(last);
  return a == b ? a : '$a - $b';
}

String _eyesKg(double kg) => kg == kg.roundToDouble() ? '${kg.toInt()}' : '$kg';

/// The owner card for goods that came in at a shop that is not a meat shop: "about 6 trips came (9:40 - 10:05).
/// Write the purchase bill?" A scale reading adds the kg.
String askodoxEyesPurchaseAsk(
    {required int trips, required double kg, required String at, String last = '', String lang = 'te'}) {
  final span = _eyesSpan(at, last);
  final parts = <String>[
    if (trips > 0) lang == 'te' ? 'సుమారు $trips ట్రిప్పులు' : (lang == 'hi' ? 'लगभग $trips चक्कर' : 'about $trips trips'),
    if (kg > 0) lang == 'te' ? 'సుమారు ${_eyesKg(kg)} kg' : (lang == 'hi' ? 'लगभग ${_eyesKg(kg)} kg' : 'about ${_eyesKg(kg)} kg'),
  ];
  final what = parts.join(', ');
  return switch (lang) {
    'te' => 'సరుకు ${what.isEmpty ? '' : '$what '}వచ్చింది ($span). కొనుగోలు బిల్లు రాయనా?',
    'hi' => 'सामान ${what.isEmpty ? '' : '$what '}आया ($span). खरीद का बिल लिखूँ?',
    _ => 'Stock came in${what.isEmpty ? '' : ', $what'} ($span). Write the purchase bill?',
  };
}

/// Under a meat shop's yield card: its purchases are records too.
String askodoxEyesMeatPurchaseLine(String lang) => switch (lang) {
      'te' => 'సప్లయర్ బిల్లు ఉంటే కొనుగోలు కూడా రాయండి.',
      'hi' => 'सप्लायर का बिल हो तो खरीद भी लिखें।',
      _ => 'If there is a supplier bill, write the purchase too.',
    };

/// The first line of the purchase steps opened from an arrival.
String askodoxEyesPurchaseNote(
    {required int trips, required double kg, required String at, String last = '', String lang = 'te'}) {
  final parts = <String>[
    if (trips > 0) lang == 'te' ? 'సరుకు సుమారు $trips ట్రిప్పులు' : (lang == 'hi' ? 'सामान लगभग $trips चक्कर' : 'about $trips trips'),
    if (kg > 0) lang == 'te' ? 'సుమారు ${_eyesKg(kg)} kg' : (lang == 'hi' ? 'लगभग ${_eyesKg(kg)} kg' : 'about ${_eyesKg(kg)} kg'),
    _eyesSpan(at, last),
  ];
  return '${lang == 'te' ? 'కెమెరా' : (lang == 'hi' ? 'कैमरा' : 'Camera')}: ${parts.join(', ')}';
}

/// Board 13: the units in which a bill line can be counted against the camera (pieces, bags, boxes). A weight or a
/// volume line has no count the camera could have seen.
const askodoxEyesUncountable = {'kg', 'g', 'gm', 'gram', 'grams', 'l', 'ltr', 'litre', 'liter', 'ml', 'm', 'metre', 'meter', 'cm', 'ft', 'sqft'};

/// Board 13: the pieces on a supplier bill the camera could count. Each line is (quantity in thousandths, unit, pack):
/// a pack line (bag, box) counts its packs; a weight / volume line without a pack makes the bill uncountable (null);
/// a fraction makes it uncountable too.
int? askodoxEyesBillPieces(List<({int? qtyMilli, String unit, String? pack})> lines) {
  if (lines.isEmpty) return null;
  var milli = 0;
  for (final l in lines) {
    final q = l.qtyMilli;
    if (q == null || q <= 0) return null;
    if (l.pack == null && askodoxEyesUncountable.contains(l.unit.trim().toLowerCase())) return null;
    milli += q;
  }
  return milli % 1000 == 0 ? milli ~/ 1000 : null;
}

/// Board 13: the camera's count of what came in, put next to the supplier bill. "Camera count and bill count match."
/// or, gently and blaming nobody, "Bill says 10, the camera saw 9. Will you look once?". [perTrip] above one means the
/// camera counted trips, so a gap smaller than one trip still matches. Null when there is nothing to put side by side.
({bool same, String text})? askodoxEyesBillMatch(
    {required int trips, required int perTrip, required int? billPieces, String lang = 'te'}) {
  if (billPieces == null || billPieces <= 0 || trips <= 0) return null;
  final per = perTrip < 1 ? 1 : perTrip;
  final cam = trips * per;
  final same = per == 1 ? cam == billPieces : (cam - billPieces).abs() < per;
  final camText = per == 1 ? '$cam' : (lang == 'te' ? 'సుమారు $cam' : (lang == 'hi' ? 'लगभग $cam' : 'about $cam'));
  final text = same
      ? switch (lang) {
          'te' => 'కెమెరా లెక్క ($camText), బిల్లు లెక్క ($billPieces) సరిపోయాయి.',
          'hi' => 'कैमरे की गिनती ($camText) और बिल की गिनती ($billPieces) बराबर है।',
          _ => 'Camera count ($camText) and bill count ($billPieces) match.',
        }
      : switch (lang) {
          'te' => 'బిల్లులో $billPieces, కెమెరా $camText చూసింది. ఒకసారి చూస్తారా?',
          'hi' => 'बिल में $billPieces, कैमरे ने $camText देखे। एक बार देख लेंगे?',
          _ => 'Bill says $billPieces, the camera saw $camText. Will you look once?',
        };
  return (same: same, text: text);
}

// ------------------------------------------------------------------------------------------------ phase 3 E: PTZ

/// Has the whole picture changed, the way it does when someone turns a moving camera? The old view is first brought
/// to today's light (a light switched on is not a turn), then at least 60% of the cells must differ by more than 30.
/// Too dark a picture never counts.
bool askodoxEyesTurned(List<double> before, List<int> now) {
  if (before.isEmpty || before.length != now.length) return false;
  var sa = 0.0, sb = 0.0;
  for (var i = 0; i < now.length; i++) {
    sa += before[i];
    sb += now[i];
  }
  if (sa / now.length < 8 || sb / now.length < 8) return false;
  // the light change = the middle of the cell-by-cell ratios, so a light switched on, or a person close by (a part
  // of the picture), does not count
  final ratios = [
    for (var i = 0; i < now.length; i++)
      if (before[i] >= 4) now[i] / before[i]
  ]..sort();
  if (ratios.isEmpty) return false;
  final gain = ratios[ratios.length ~/ 2];
  var diff = 0;
  for (var i = 0; i < now.length; i++) {
    if ((before[i] * gain - now[i]).abs() > 30) diff++;
  }
  return diff >= now.length * 0.6;
}

// ------------------------------------------------------------------------------------------------ does it still see?

/// How much a picture varies (standard deviation of its cells) and how bright it is.
({double spread, double mean}) askodoxEyesShapes(List<int> grid) {
  if (grid.isEmpty) return (spread: 0, mean: 0);
  final mean = grid.fold<int>(0, (a, b) => a + b) / grid.length;
  final sq = grid.fold<double>(0, (a, b) => a + (b - mean) * (b - mean)) / grid.length;
  return (spread: math.sqrt(sq), mean: mean);
}

/// Does a camera that stays still see its usual view (owner 2026-12-28, docs/designs/four-videos/camera_stays.md)?
/// Feed it every look; it answers once 'covered' or 'turned' when that lasted [hold], and once 'back' when the view is there again.
class AskodoxEyesSight {
  static const hold = Duration(seconds: 60), learn = Duration(minutes: 5), settled = Duration(minutes: 15);
  static const _shapes = 12.0; // a picture with something in it

  List<double>? _view;
  double _spread = 0;
  DateTime? _viewSince, _since, _last, _fine;
  String _may = '';
  int _looks = 0;

  /// '' | 'covered' | 'turned': what was told and is still so.
  String told = '';

  /// The flat picture is dark: lights out looks the same as a hand over the lens.
  bool dark = false;

  /// Since when it is as it is now.
  DateTime? get since => _since;

  void reset() {
    _view = null;
    _viewSince = _since = _last = _fine = null;
    _may = told = '';
    _looks = 0;
    dark = false;
  }

  String feed(List<int> grid, DateTime now, {bool turns = false}) {
    if (_last != null && now.difference(_last!) > const Duration(minutes: 5)) {
      _may = '';
      _since = null;
      _looks = 0;
    }
    _last = now;
    final s = askodoxEyesShapes(grid);
    final view = _view;
    if (view == null) {
      if (s.spread < _shapes) return ''; // nothing to compare with yet: a dark shop before it opens
      _view = askodoxEyesBackground(null, grid);
      _spread = s.spread;
      _viewSince = now;
      return '';
    }
    final flat = s.spread < _shapes && s.spread < _spread * 0.25;
    final other = !flat && !turns && now.difference(_viewSince!) >= learn && askodoxEyesTurned(view, grid);
    final may = flat ? 'covered' : (other ? 'turned' : '');
    if (may.isEmpty) {
      _view = askodoxEyesBackground(view, grid);
      _spread = _spread * 0.9 + s.spread * 0.1;
      _may = '';
      _since = null;
      _looks = 0;
      if (told.isEmpty) return '';
      _fine ??= now;
      if (now.difference(_fine!) < const Duration(seconds: 10)) return '';
      told = '';
      _fine = null;
      return 'back';
    }
    _fine = null;
    if (may != _may) {
      _may = may;
      _since = now;
      _looks = 0;
    }
    _looks++;
    dark = flat && s.mean < 14;
    final lasted = now.difference(_since!);
    if (may == 'turned' && lasted >= settled) {
      reset(); // it stands there now: from here on this is its view
      return '';
    }
    if (told == may || lasted < hold || _looks < 3) return '';
    told = may;
    return may;
  }

  /// Not told after all (lights out): asked again only when it changes.
  void hush() => told = _may;
}

/// One line for the camera phone and the owner's page.
String askodoxEyesBlindWords(String why, bool te) => switch (why) {
      'covered' => askodoxWords(te, 'ఏమీ కనిపించడం లేదు. ఏదో అడ్డం ఉందేమో, లైట్లు ఆగి ఉండొచ్చు.',
          'It sees nothing. Something may be in front of it, or the lights are off.'),
      'turned' => askodoxWords(te, 'వేరే వైపు చూస్తోంది. ఎవరో తిప్పారేమో చూడండి.', 'It looks somewhere else. Please check whether it was moved.'),
      _ => askodoxWords(te, 'మళ్ళీ కనిపిస్తోంది.', 'It sees again.'),
    };
