import 'eyes_store.dart';

// Camera eyes phase 3 (owner 2026-12-13, design docs/designs/camera-eyes-3 A + V2-A): which recorder / IP camera the
// camera phone looks at next when it has more of them than it can look at every tick. Pure, so every rule is tested.
//
// Before: only the first 1 / 2 / 4 DVR cameras (by the phone's memory) were ever looked at; the rest silently never.
// Now every DVR / ONVIF / RTSP day camera is in one pool. Each 600 ms tick still looks at ONE pool camera (never more:
// the phone's own camera must not slow down), chosen by stride scheduling: important places (the selling scale, the
// unloading line, tables) get more looks, a camera that just saw movement gets 4x while it lasts, and none waits
// longer than [starve].

/// How much a camera matters for the counting, from its best place / spot.
double askodoxEyesCamWeight(AskodoxEyesCam c) {
  var w = _placeWeight(c.place, line: c.line != null);
  for (final s in c.allSpots) {
    if (!s.on) continue;
    final x = s.sales ? 8.0 : (s.scale ? 6.0 : _placeWeight(s.place));
    if (x > w) w = x;
  }
  return w;
}

double _placeWeight(String place, {bool line = false}) => switch (place) {
      'counter_scale' => 8,
      'counter_bill' => 6,
      'unload' || 'cut' => 6,
      'table' => 4,
      'queue' || 'chair' || 'bay' => 3,
      'door' || 'counter' || 'floor' || 'kitchen' => line ? 3 : 2,
      _ => line ? 2 : 1,
    };

/// A camera whose counting needs regular looks (a line, a scale, tables): only these make the "too many cameras" line.
bool askodoxEyesCamNeedsPace(AskodoxEyesCam c) =>
    c.line != null ||
    c.allSpots.any((s) => s.on && (s.scale || s.sales || s.place == 'table' || s.place == 'counter_bill'));

class AskodoxEyesBudget {
  AskodoxEyesBudget(Map<int, double> weights,
      {this.starve = const Duration(seconds: 30), this.slowGap = const Duration(seconds: 3)})
      : _weights = Map.of(weights),
        _pass = {for (final k in weights.keys) k: 0};

  final Map<int, double> _weights;
  final Map<int, double> _pass;
  final Duration starve, slowGap;
  final Map<int, List<DateTime>> _seen = {};
  final Map<int, DateTime> _slowSince = {};
  DateTime? _started;

  Iterable<int> get cams => _weights.keys;
  bool get isEmpty => _weights.isEmpty;

  /// The camera to look at now. [boosted] = it saw movement / is mid-weighing: 4x its weight while true.
  int? pick(DateTime now, {bool Function(int cam)? boosted}) {
    if (_weights.isEmpty) return null;
    _started ??= now;
    // a camera kept waiting too long goes first (the oldest wait first)
    int? hungry;
    Duration longest = Duration.zero;
    for (final cam in _weights.keys) {
      final last = _seen[cam]?.last ?? _started!;
      final wait = now.difference(last);
      if (wait >= starve && wait > longest) {
        longest = wait;
        hungry = cam;
      }
    }
    int best = hungry ?? _weights.keys.first;
    if (hungry == null) {
      for (final cam in _weights.keys) {
        final p = _pass[cam]!, b = _pass[best]!;
        if (p < b || (p == b && _lastOf(cam).isBefore(_lastOf(best)))) best = cam;
      }
    }
    final boost = boosted?.call(best) == true ? 4 : 1;
    _pass[best] = _pass[best]! + 1 / (_weights[best]! * boost);
    // keep the numbers small: everyone moves down by the smallest pass
    final low = _pass.values.reduce((a, b) => a < b ? a : b);
    if (low > 1000) {
      for (final k in _pass.keys.toList()) {
        _pass[k] = _pass[k]! - low;
      }
    }
    return best;
  }

  DateTime _lastOf(int cam) => _seen[cam]?.last ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// The camera was really looked at (picture came back) at [at].
  void looked(int cam, DateTime at) {
    final l = _seen.putIfAbsent(cam, () => []);
    l.add(at);
    if (l.length > 6) l.removeAt(0);
  }

  /// When this camera was last looked at (null: never).
  DateTime? lastLook(int cam) => _seen[cam]?.last;

  /// The measured time between this camera's looks (the last 5 gaps), counting the wait since the last look.
  Duration? gapOf(int cam, DateTime now) {
    final l = _seen[cam];
    if (l == null || l.isEmpty) return _started == null ? null : now.difference(_started!);
    final sinceLast = now.difference(l.last);
    if (l.length < 2) return sinceLast;
    final avg = l.last.difference(l.first) ~/ (l.length - 1);
    return sinceLast > avg ? sinceLast : avg;
  }

  /// Cameras (from [paced], the ones that need regular looks) looked at less often than [slowGap] for 2 minutes.
  List<int> slow(DateTime now, Iterable<int> paced) {
    final out = <int>[];
    for (final cam in paced) {
      if (!_weights.containsKey(cam)) continue;
      final g = gapOf(cam, now);
      if (g == null || g <= slowGap) {
        _slowSince.remove(cam);
        continue;
      }
      final since = _slowSince.putIfAbsent(cam, () => now);
      if (now.difference(since) >= const Duration(minutes: 2)) out.add(cam);
    }
    return out;
  }
}

/// Up to 3 cameras the owner could switch off so the important ones get looked at more: the lowest weights, never a
/// camera that needs regular looks. Empty when nothing sensible can go.
List<AskodoxEyesCam> askodoxEyesOffProposal(List<AskodoxEyesCam> pool) {
  final cand = [
    for (final c in pool)
      if (!askodoxEyesCamNeedsPace(c)) c
  ]..sort((a, b) => askodoxEyesCamWeight(a).compareTo(askodoxEyesCamWeight(b)));
  return cand.take(3).toList();
}

/// The camera phone's "too many cameras" line. [slow] = names of the slow important cameras, [off] = names of the
/// cameras proposed to switch off (empty: no proposal), [gapS] = their look gap in seconds.
String askodoxEyesTooManyLine({
  required List<String> slow,
  required List<String> off,
  required int gapS,
  required String lang,
}) {
  final s = slow.take(4).join(', ');
  final o = off.join(', ');
  switch (lang) {
    case 'te':
      return 'ఈ ఫోన్‌కి కెమెరాలు ఎక్కువయ్యాయి: $s ని ప్రతి $gapS సెకన్లకు ఒకసారే చూస్తోంది, లెక్క తప్పవచ్చు. '
          '${off.isEmpty ? 'ఇంకో పాత ఫోన్‌ని కెమెరా ఫోన్‌గా పెడితే వేగంగా చూస్తుంది.' : '$o ని ఆఫ్ చేయనా? మిగతావి వేగంగా చూస్తాయి.'}';
    case 'hi':
      return 'इस फ़ोन पर कैमरे ज़्यादा हैं: $s को हर $gapS सेकंड में एक बार ही देख रहा है, गिनती गलत हो सकती है। '
          '${off.isEmpty ? 'एक और पुराना फ़ोन कैमरे के लिए लगाइए, तो तेज़ देखेगा।' : '$o बंद करूँ? बाकी तेज़ देखेंगे।'}';
    default:
      return 'Too many cameras for this phone: $s are looked at only every $gapS s, counts may be missed. '
          '${off.isEmpty ? 'Another old phone as a camera phone would make it faster.' : 'Switch off $o? The rest will be looked at faster.'}';
  }
}

/// Setup's estimate BEFORE start: with [pool] day recorder / IP cameras and one look per 0.6 s tick, about how many
/// seconds between looks of one camera (equal weights). Shown when over 3 s.
double askodoxEyesPoolGapS(int pool) => pool * 0.6;

/// The "too many cameras" card's answer on this phone: 'yes' (those cameras were switched off), 'no' = quiet for
/// the rest of that day, 'stop' = never ask again on this phone.
class AskodoxEyesTooManyAsk {
  const AskodoxEyesTooManyAsk({this.answer = '', this.at});
  final String answer;
  final DateTime? at;

  static const prefs = 'askodox.eyes.tooManyAsk.v1';

  static AskodoxEyesTooManyAsk from(Map<String, Object?> raw) =>
      AskodoxEyesTooManyAsk(answer: '${raw['answer'] ?? ''}', at: DateTime.tryParse('${raw['at'] ?? ''}'));

  Map<String, Object?> toJson() => {'answer': answer, if (at != null) 'at': at!.toIso8601String()};

  /// Ask now? [now] is the shop's day clock (IST).
  bool show(DateTime now) {
    if (answer == 'stop') return false;
    final t = at;
    if (answer == 'no' && t != null && t.year == now.year && t.month == now.month && t.day == now.day) return false;
    return true;
  }
}
