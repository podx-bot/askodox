import '../../core/i18n/app_words.dart';
import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox;

// THE LIVE LOOK, what is asked and said (owner 2026-12-27, docs/designs/live-camera 8.7-8.9). Pure: one question at a time,
// one what-to-do line a look, the scale's number only when it is sure, and the running line of what happens.

/// One thing of this shop in the server's answer (boxes are shares of the picture he sees).
class AskodoxLivePlace {
  const AskodoxLivePlace(this.key, this.te, this.en,
      {this.state = 'not_seen', this.box, this.display, this.sure = false, this.quiet = false, this.ask = ('', ''), this.say = ('', '')});
  final String key, te, en, state;
  final AskodoxEyesBox? box, display;
  final bool sure;

  /// Its question is written, never said aloud (the cash box, in front of customers).
  final bool quiet;
  final (String, String) ask, say;

  bool get fine => state == 'clear';
  String name(bool t) => t ? te : en;

  AskodoxLivePlace at(AskodoxEyesBox to) =>
      AskodoxLivePlace(key, te, en, state: 'clear', box: to, sure: true, quiet: quiet, ask: ask, say: ('', ''));

  static AskodoxLivePlace? from(Object? raw) {
    if (raw is! Map || '${raw['key'] ?? ''}'.isEmpty || '${raw['te'] ?? ''}'.isEmpty) return null;
    return AskodoxLivePlace('${raw['key']}', '${raw['te']}', '${raw['en'] ?? raw['te']}',
        state: '${raw['state'] ?? 'not_seen'}',
        box: AskodoxEyesBox.from(raw['box']),
        display: _small(raw['display']),
        sure: raw['sure'] == true,
        quiet: raw['quiet'] == true,
        ask: ('${raw['ask_te'] ?? ''}', '${raw['ask_en'] ?? ''}'),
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
  const AskodoxLiveAnswer(this.places, this.others, {this.read = false});
  final List<AskodoxLivePlace> places;
  final List<AskodoxLiveOther> others;
  final bool read;

  factory AskodoxLiveAnswer.from(Map<String, dynamic> raw) => AskodoxLiveAnswer(
        [if (raw['places'] is List) for (final p in raw['places'] as List) if (AskodoxLivePlace.from(p) case final x?) x],
        [
          if (raw['things'] is List)
            for (final t in raw['things'] as List)
              if (t is Map && AskodoxEyesBox.from(t['box']) != null)
                AskodoxLiveOther('${t['te'] ?? ''}', '${t['en'] ?? ''}', AskodoxEyesBox.from(t['box'])!)
        ],
        read: raw['read'] == true,
      );
}

/// Questions in one opening of the page.
const askodoxLiveQuestions = 4;

class AskodoxLiveTalk {
  AskodoxLiveTalk({Set<String> known = const {}}) : known = {...known};

  /// Things this shop has, said yes on this phone (also on another day).
  final Set<String> known;
  final Map<String, bool> _answered = {}; // in this opening: yes / no
  final Set<String> _fixedByHand = {};
  final Map<String, int> _bad = {};
  final Set<String> _said = {};
  final Set<String> _seen = {};
  List<AskodoxLivePlace> places = const [];
  AskodoxLivePlace? question;
  int asked = 0;
  bool _offered = false;

  /// The thing the "another phone there?" question is about.
  AskodoxLivePlace? offer;

  /// The one what-to-do line of this look, and whether it was not said yet.
  AskodoxLivePlace? advice;
  bool adviceNew = false;

  bool confirmed(String key) => _answered[key] == true;

  /// "Shall we put another phone there?" was asked in this opening.
  bool get offered => _offered;

  void looked(List<AskodoxLivePlace> now, {String want = ''}) {
    places = [
      for (final p in now)
        if (_answered[p.key] == false || (_fixedByHand.contains(p.key) && p.box != null && !p.sure))
          AskodoxLivePlace(p.key, p.te, p.en, state: 'left')
        else
          p
    ];
    for (final p in places) {
      if (p.box == null) continue;
      _seen.add(p.key);
      if (p.sure && known.contains(p.key)) _answered.putIfAbsent(p.key, () => true);
    }
    question = null;
    offer = null;
    _next(want: want, look: true);
  }

  /// What is shown now: the next question, else the one thing to do, else (after two looks that did not help) another phone.
  void _next({String want = '', bool look = false}) {
    advice = null;
    adviceNew = false;
    if (asked < askodoxLiveQuestions) {
      for (final p in places) {
        if (p.box == null || _answered.containsKey(p.key)) continue;
        question = p;
        asked++;
        return;
      }
    }
    AskodoxLivePlace? bad;
    for (final p in places) {
      if (p.box != null && !p.fine && p.say.$1.isNotEmpty) {
        bad = p;
        break;
      }
    }
    // Never a list of everything out of view: only what he asked for, or the scale nobody has seen yet.
    bad ??= places
        .where((p) => p.state == 'not_seen' && !_seen.contains(p.key) && (p.key == want || (p.key == 'scale' && _seen.isEmpty)))
        .firstOrNull;
    if (bad == null) return;
    final times = _bad[bad.key] = (_bad[bad.key] ?? 0) + 1;
    if (times >= 3 && !_offered) {
      _offered = true;
      offer = bad;
      return;
    }
    advice = bad;
    adviceNew = _said.add('${bad.key}:${bad.state}');
  }

  void yes() {
    final q = question;
    if (q == null) return;
    question = null;
    _answered[q.key] = true;
    known.add(q.key);
    _next();
  }

  void no() {
    final q = question;
    if (q == null) return;
    question = null;
    _answered[q.key] = false;
    known.remove(q.key);
    places = [for (final p in places) p.key == q.key ? AskodoxLivePlace(p.key, p.te, p.en, state: 'left') : p];
    _next();
  }

  /// సరిచెయ్యి then అవును: this is [key], here.
  void fixed(String key, AskodoxEyesBox box) {
    final q = question;
    if (q == null) return;
    question = null;
    places = [
      for (final p in places)
        if (p.key == key) p.at(box) else if (p.key == q.key) AskodoxLivePlace(p.key, p.te, p.en, state: 'left') else p
    ];
    _answered[key] = true;
    _fixedByHand.add(key);
    known.add(key);
    _seen.add(key);
    _next();
  }

  /// He did not answer: the live picture comes back and the thing may be asked again later.
  void unanswered() {
    if (question == null) return;
    question = null;
    asked--;
  }

  void offerDone() => offer = null;

  /// Not in this picture, in one quiet line (never a fault).
  List<AskodoxLivePlace> get out => [for (final p in places) if (p.state == 'not_seen' && !_seen.contains(p.key)) p];

  /// The thing his words name, or null. "Not the scale, that is the cash box" names the cash box ([not] = the one asked).
  AskodoxLivePlace? named(String words, {String not = ''}) {
    final said = words.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (said.isEmpty) return null;
    final other = RegExp(r'కాదు|నహీ|नहीं|\bnot\b|\bno\b|kadu|kaadu').hasMatch(said) ? not : '';
    for (final p in places) {
      if (p.key != other && (said.contains(p.te) || said.contains(p.en.toLowerCase()) || (_alsoSaid[p.key] ?? const []).any(said.contains))) {
        return p;
      }
    }
    return null;
  }
}

const _alsoSaid = <String, List<String>>{
  'scale': ['కాట', 'తూకం', 'త్రాసు', 'weigh', 'kata', 'तराजू', 'कांटा'],
  'cashbox': ['గల్లా', 'డబ్బుల పెట్టె', 'డబ్బు పెట్టె', 'క్యాష్', 'galla', 'cash', 'गल्ला'],
  'counter': ['కౌంటర', 'काउंटर'],
  'cutting': ['కోసే', 'కొట్టే చోటు', 'cutting', 'kose'],
  'stove': ['పొయ్యి', 'స్టవ్', 'चूल्हा'],
  'table': ['టేబుల', 'బల్ల', 'मेज'],
  'chair': ['కుర్చీ', 'कुर्सी'],
  'door': ['తలుపు', 'డోర్', 'షటర్', 'दरवाज़ा', 'दरवाजा'],
};

// ------------------------------------------------------------------------------------------------ the scale's number

/// The number on the scale, from the phone's own reader. Shown only when it is sure: the point itself was read (or the same
/// count of digits after it was read twice before) and two reads agree. 0.000 is an empty scale, not "unreadable".
class AskodoxLiveScale {
  int? decimals;
  String shown = '';
  String _last = '';
  int _missed = 0;

  double? get value => shown.isEmpty ? null : double.tryParse(shown);

  /// The digits were looked for many times and never read.
  bool get unread => shown.isEmpty && _missed >= 6;

  void clear() {
    shown = _last = '';
    _missed = 0;
  }

  void read(String? raw) {
    final now = askodoxLiveNumber(raw ?? '', decimals: decimals);
    if (now == null) {
      _missed++;
      if (_missed >= 3) shown = _last = '';
      return;
    }
    _missed = 0;
    if (now != _last) {
      shown = ''; // the scale is moving: no old number beside a new weight
      _last = now;
      return;
    }
    shown = now;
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

/// Which of the lines on the scale is the weight: a line that is ONLY a number, as tall as the digits the server saw (never
/// the small print "Max 30kg e=0.005kg"); between windows of one size (weight, rate, amount) the one where the server saw
/// the weight. Not clear = none, never a guess.
String? askodoxLivePick(List<AskodoxLiveText> lines, {AskodoxEyesBox? near, int? decimals}) {
  bool plain(String s) =>
      s.replaceAll(RegExp(r'k?gs?m?\b', caseSensitive: false), '').replaceAll(RegExp(r'[0-9oOlI|.,\s]'), '').length <= 1;
  final least = near == null ? 0.0 : (near.b - near.t) * 0.35;
  final found = [
    for (final l in lines)
      if (plain(l.text) && l.box.b - l.box.t >= least)
        if (askodoxLiveNumber(l.text, decimals: decimals) case final n?) (n, l.box)
  ]..sort((a, b) => (b.$2.b - b.$2.t).compareTo(a.$2.b - a.$2.t));
  if (found.isEmpty) return null;
  final tall = found.first.$2.b - found.first.$2.t;
  final same = [for (final f in found) if ((f.$2.b - f.$2.t) * 1.5 > tall) f];
  if (same.length == 1) return same.single.$1;
  if (near == null) return null;
  double far(AskodoxEyesBox b) {
    final x = (b.l + b.r - near.l - near.r) / 2, y = (b.t + b.b - near.t - near.b) / 2;
    return x * x + y * y;
  }

  same.sort((a, b) => far(a.$2).compareTo(far(b.$2)));
  return far(same[0].$2) * 4 < far(same[1].$2) ? same[0].$1 : null; // at least twice as near
}

// ------------------------------------------------------------------------------------------------ the running line

class AskodoxLiveEvent {
  const AskodoxLiveEvent(this.at, this.kind, {this.n = 0, this.weight = ''});
  final DateTime at;
  final String kind; // came / now / gone / weigh / weighed
  final int n;
  final String weight;

  String line(bool te) => switch (kind) {
        'came' when n == 1 => askodoxWords(te, 'ఒకరు వచ్చారు', 'One person came'),
        'came' => te ? '$n మంది వచ్చారు' : '$n people came',
        'now' when n == 1 => askodoxWords(te, 'ఒకరు ఉన్నారు', 'One person is here'),
        'now' => te ? '$n మంది ఉన్నారు' : '$n people are here',
        'gone' => askodoxWords(te, 'ఇప్పుడు ఎవరూ లేరు', 'Nobody is here now'),
        'weigh' => te ? 'కాటా మీద సరుకు ఉంది: $weight' : 'Goods on the scale: $weight',
        _ => te ? 'తూచడం అయింది, కాటా ఖాళీ ($weight)' : 'Weighed, the scale is empty ($weight)',
      };
}

/// What happens in front of the phone, newest first. "Came" is never said because the phone was turned.
class AskodoxLiveEvents {
  final List<AskodoxLiveEvent> rows = [];
  int _people = 0, _guess = 0, _same = 0;
  bool _first = true;
  String _weight = '';

  void people(int n, DateTime at, {required bool turned}) {
    if (n != _guess) {
      _guess = n;
      _same = 0;
    }
    _same++;
    // people are missed for a moment more often than seen where nobody is
    if (_same < (n > _people ? 3 : 5) || (n == _people && !_first)) return;
    final before = _people, first = _first;
    _people = n;
    _first = false;
    if (n == 0) {
      if (before > 0 && !turned) _put(AskodoxLiveEvent(at, 'gone'));
    } else {
      _put(AskodoxLiveEvent(at, before == 0 && !first && !turned ? 'came' : 'now', n: n));
    }
  }

  void scale(String shown, DateTime at) {
    if (shown.isEmpty) return;
    final kg = double.tryParse(shown) ?? 0;
    if (kg >= 0.02) {
      if (shown == _weight) return;
      _weight = shown;
      _put(AskodoxLiveEvent(at, 'weigh', weight: shown));
    } else if (_weight.isNotEmpty) {
      _put(AskodoxLiveEvent(at, 'weighed', weight: _weight));
      _weight = '';
    }
  }

  void _put(AskodoxLiveEvent e) {
    if (rows.isNotEmpty && rows.first.kind == e.kind && (e.kind == 'now' || e.kind == 'weigh')) rows.removeAt(0);
    rows.insert(0, e);
    if (rows.length > 3) rows.removeLast();
  }
}
