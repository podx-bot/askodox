import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox;
import 'live_boxes.dart' show AskodoxLiveGeometry;

// THE LIVE LOOK, what the server said and the scale's number (owner 2026-12-27 / 28, docs/designs/live-camera). Pure: boxes and
// names as they came, and a number only when it is sure.

/// One thing of this shop in the server's answer (boxes are shares of the picture he sees).
class AskodoxLivePlace {
  const AskodoxLivePlace(this.key, this.te, this.en, {this.state = 'not_seen', this.box, this.display, this.sure = false, this.say = ('', '')});
  final String key, te, en, state;
  final AskodoxEyesBox? box, display;
  final bool sure;

  /// What would help to see it better ('' = seen well).
  final (String, String) say;

  String name(bool t) => t ? te : en;

  static AskodoxLivePlace? from(Object? raw) {
    if (raw is! Map || '${raw['key'] ?? ''}'.isEmpty || '${raw['te'] ?? ''}'.isEmpty) return null;
    return AskodoxLivePlace('${raw['key']}', '${raw['te']}', '${raw['en'] ?? raw['te']}',
        state: '${raw['state'] ?? 'not_seen'}',
        box: AskodoxEyesBox.from(raw['box']),
        display: _small(raw['display']),
        sure: raw['sure'] == true,
        say: ('${raw['say_te'] ?? ''}', '${raw['say_en'] ?? ''}'));
  }

  /// A digit window is thinner than any other box ([AskodoxEyesBox.from] wants 2 % each way).
  static AskodoxEyesBox? _small(Object? raw) {
    if (raw is! List || raw.length != 4) return null;
    final p = [for (final v in raw) v is num ? v.toDouble().clamp(0.0, 1.0) : double.nan];
    if (p.any((v) => v.isNaN) || p[2] - p[0] < 0.01 || p[3] - p[1] < 0.005) return null;
    return AskodoxEyesBox(p[0], p[1], p[2], p[3]);
  }
}

/// Another good or tool the server named.
class AskodoxLiveOther {
  const AskodoxLiveOther(this.te, this.en, this.box);
  final String te, en;
  final AskodoxEyesBox box;
}

class AskodoxLiveAnswer {
  const AskodoxLiveAnswer(this.places, this.others, {this.again = const [], this.can = const [], this.read = false, this.dark = ('', '')});
  final List<AskodoxLivePlace> places;
  final List<AskodoxLiveOther> others;

  /// His own things, found again by their number.
  final List<(int, AskodoxEyesBox)> again;

  /// Ready examples of what he may ask for here (Telugu, English).
  final List<(String, String)> can;

  /// False = the AI gave no answer (it was busy): nothing may be claimed from it.
  final bool read;

  /// The line for a picture too dark to find anything in ('' = it was not).
  final (String, String) dark;

  factory AskodoxLiveAnswer.from(Map<String, dynamic> raw) => AskodoxLiveAnswer(
        [if (raw['places'] is List) for (final p in raw['places'] as List) if (AskodoxLivePlace.from(p) case final x?) x],
        [
          if (raw['things'] is List)
            for (final t in raw['things'] as List)
              if (t is Map && AskodoxEyesBox.from(t['box']) != null)
                AskodoxLiveOther('${t['te'] ?? ''}', '${t['en'] ?? ''}', AskodoxEyesBox.from(t['box'])!)
        ],
        again: [
          if (raw['again'] is List)
            for (final a in raw['again'] as List)
              if (a is Map && a['n'] is int && AskodoxEyesBox.from(a['box']) != null) (a['n'] as int, AskodoxEyesBox.from(a['box'])!)
        ],
        can: [
          if (raw['can'] is List)
            for (final c in raw['can'] as List)
              if (c is Map && '${c['te'] ?? ''}'.isNotEmpty) ('${c['te']}', '${c['en'] ?? c['te']}')
        ],
        read: raw['read'] == true,
        dark: ('${raw['say_te'] ?? ''}', '${raw['say_en'] ?? ''}'),
      );
}

// ------------------------------------------------------------------------------------------------ the scale's number

/// The number on the scale, from the phone's own reader. Shown only when it is sure: the point itself was read (or the same
/// count of digits after it was read twice before) and two reads agree. 0.000 is an empty scale, not "unreadable".
class AskodoxLiveScale {
  int? decimals;
  String shown = '';
  String _last = '';
  int _missed = 0;

  /// The display stands below zero: the tray was lifted off after it was set to zero. Nothing lies on the scale.
  bool below = false;

  /// What the running line goes by: the number shown, or an empty scale.
  String get stands => below ? '0.000' : shown;

  /// The digits were looked for many times and never read.
  bool get unread => shown.isEmpty && _missed >= 6;

  void clear() {
    shown = _last = '';
    below = false;
    _missed = 0;
  }

  /// Another scale may stand there now: its count of digits after the point is learnt anew.
  void forget() {
    clear();
    decimals = null;
  }

  void read(String? raw) {
    final minus = raw != null && raw.startsWith('-');
    final now = askodoxLiveNumber(raw ?? '', decimals: decimals);
    if (now == null) {
      _missed++;
      if (_missed >= 3) {
        shown = _last = '';
        below = false;
      }
      if (_missed == 6) decimals = null; // learnt from a wrong read: it must not block every right one
      return;
    }
    _missed = 0;
    final said = minus ? '-$now' : now;
    if (said != _last) {
      shown = ''; // the scale is moving: no old number beside a new weight
      below = false;
      _last = said;
      return;
    }
    below = minus;
    shown = minus ? '' : now;
    decimals ??= now.split('.').last.length;
  }
}

/// One weight as it stands on the display ("3.605"), or null. Two numbers = two windows were read: not sure which.
String? askodoxLiveNumber(String raw, {int? decimals}) {
  final text = raw
      .replaceAll(RegExp(r'[oO]'), '0')
      .replaceAll(RegExp(r'[lI|]'), '1')
      .replaceAll(',', '.')
      .replaceAll(RegExp(r'\s*\.\s*'), '.');
  final parts = [for (final p in text.split(RegExp(r'[^0-9.]+'))) if (p.isNotEmpty && p != '.') p];
  if (parts.where((p) => p.length > 1).length > 1) return null; // two windows were read as one line
  final whole = [for (final p in parts) if (RegExp(r'^\d{1,3}\.\d{1,3}$').hasMatch(p)) p];
  String? out;
  if (whole.length == 1) {
    out = whole.single;
    if (decimals != null && out.split('.').last.length != decimals) return null;
  } else if (whole.isEmpty && decimals != null && parts.length == 1 && RegExp(r'^\d+$').hasMatch(parts.single)) {
    final d = parts.single;
    if (d.length <= decimals || d.length > decimals + 3) return null;
    out = '${d.substring(0, d.length - decimals)}.${d.substring(d.length - decimals)}';
  }
  return out == null || double.parse(out) > 500 ? null : out;
}

/// One line of letters the phone read, where it stands (0..1 of the picture).
class AskodoxLiveText {
  const AskodoxLiveText(this.text, this.box);
  final String text;
  final AskodoxEyesBox box;
}

/// Which of the lines on the scale is the weight: a line that is ONLY digits, as tall as the digits the server saw (never the
/// small print "Max 30kg e=0.005kg"). A scale that also shows a rate and an amount writes the weight with THREE digits after
/// the point and money with two: there only that window counts, never the nearest one instead (the server's box [near] is a
/// hint, it may lie round the whole panel). Below zero = "-0.350". Not clear = null. Without [near] the whole picture was read
/// (price boards, phone numbers): only one number with the point and three digits after it is a weight there.
String? askodoxLivePick(List<AskodoxLiveText> lines, {AskodoxEyesBox? near, int? decimals}) {
  bool digits(String s) =>
      s.replaceAll(RegExp(r'k?gs?m?\b', caseSensitive: false), '').replaceAll(RegExp(r'[0-9oOlI|.,\s]'), '').length <= 1 &&
      (RegExp(r'\d').allMatches(s).length >= 2 || RegExp(r'[0-9oO][.,][0-9oO]{2}').hasMatch(s));
  double tall(AskodoxEyesBox b) => b.b - b.t;
  final least = near == null ? 0.0 : tall(near) * 0.35;
  final found = [for (final l in lines) if (digits(l.text) && tall(l.box) >= least) l]..sort((a, b) => tall(b.box).compareTo(tall(a.box)));
  if (found.isEmpty) return null;
  final same = [for (final f in found) if (tall(f.box) * 1.5 > tall(found.first.box)) f];
  String? kg(AskodoxLiveText l) {
    final n = askodoxLiveNumber(l.text, decimals: decimals);
    return n != null && n.split('.').last.length == 3 ? n : null;
  }

  final money = same.length > 1 || lines.any((l) => RegExp(r'price|rate|amount|total|₹|\brs\b', caseSensitive: false).hasMatch(l.text));
  final three = [for (final l in same) if (kg(l) != null) l];
  final AskodoxLiveText it;
  if (near == null) {
    final sure = [for (final f in found) if (kg(f) != null && RegExp(r'[.,]\s*[0-9oOlI|]{3}(?![0-9])').hasMatch(f.text)) f];
    if (sure.length != 1) return null;
    it = sure.single;
  } else if (money) {
    if (three.length != 1) return null;
    it = three.single;
  } else {
    it = same.single;
  }
  if (near != null && near.cover(it.box) <= 0) {
    // beside the server's box: only a number that is surely a weight, and not far away
    if ((it.box.cx - near.cx).abs() > near.w * 1.5 || (it.box.cy - near.cy).abs() > near.h * 3) return null;
    if (!RegExp(r'[.,]\s*[0-9oOlI|]{3}(?![0-9])').hasMatch(it.text)) return null;
  }
  final n = askodoxLiveNumber(it.text, decimals: decimals);
  // two digits after the point may be a rate whose neighbours were not read: only where the server's box is this one window
  if (n != null && n.split('.').last.length != 3 && near != null && near.area > it.box.area * 3) return null;
  return n != null && RegExp(r'[-–−]\s*[0-9oO]').hasMatch(it.text) ? '-$n' : n;
}
