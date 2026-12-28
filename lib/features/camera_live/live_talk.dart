import '../../core/i18n/app_words.dart';
import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox;
import 'live_boxes.dart' show AskodoxLiveGeometry;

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

  /// Here, because HE put it here.
  AskodoxLivePlace at(AskodoxEyesBox to) =>
      AskodoxLivePlace(key, te, en, state: 'clear', box: to, sure: true, quiet: quiet, ask: ask, say: ('', ''));

  /// Its boxes put through [by] (the hand swayed since); null for a box = it is not known any more where it is.
  AskodoxLivePlace moved(AskodoxEyesBox Function(AskodoxEyesBox) by) => AskodoxLivePlace(key, te, en,
      state: state, box: box == null ? null : by(box!), display: display == null ? null : by(display!), sure: sure, quiet: quiet, ask: ask, say: say);

  /// Not drawn and not asked (he said no to it).
  AskodoxLivePlace get left => AskodoxLivePlace(key, te, en, state: 'left', quiet: quiet);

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
  const AskodoxLiveAnswer(this.places, this.others, {this.read = false, this.dark = ('', '')});
  final List<AskodoxLivePlace> places;
  final List<AskodoxLiveOther> others;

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
        read: raw['read'] == true,
        dark: ('${raw['say_te'] ?? ''}', '${raw['say_en'] ?? ''}'),
      );
}

/// Questions in one opening of the page.
const askodoxLiveQuestions = 4;

class AskodoxLiveTalk {
  AskodoxLiveTalk({Set<String> known = const {}}) : known = {...known};

  /// Things this shop has, said yes on this phone (also on another day).
  final Set<String> known;
  final Set<String> _yes = {}; // said yes in this opening
  final Set<String> _yesHere = {}; // ... and the phone still shows that view
  final Map<String, int> _bad = {};
  final Set<String> _said = {};
  final Set<String> _seen = {};

  /// Where HE put a thing, and what he said is not that thing: as long as the phone shows the same view, the server's guess
  /// never wins over him.
  final Map<String, AskodoxEyesBox> _hand = {}, _notThis = {};

  /// How often his word went against the server for a thing. After a turn it is asked once more (that was about ONE object,
  /// not about the shop); a second time closes it until he names it himself.
  final Map<String, int> _against = {};
  final Set<String> _again = {};
  List<AskodoxLivePlace> places = const [];
  AskodoxLivePlace? question;
  int asked = 0;
  bool _offered = false;

  /// The thing the "another phone there?" question is about.
  AskodoxLivePlace? offer;

  /// The one what-to-do line of this look, and whether it was not said yet.
  AskodoxLivePlace? advice;
  bool adviceNew = false;

  /// His own yes, for what is on the picture now: a guess the server is not sure of, from another view, is only a guess.
  bool confirmed(String key) =>
      _yes.contains(key) && (_yesHere.contains(key) || _hand.containsKey(key) || !places.any((p) => p.key == key && p.box != null && !p.sure));

  /// "Shall we put another phone there?" was asked in this opening.
  bool get offered => _offered;

  /// The hand swayed: every place goes along.
  void slide(AskodoxEyesBox Function(AskodoxEyesBox) by) {
    places = [for (final p in places) p.moved(by)];
    for (final m in [_hand, _notThis]) {
      m.updateAll((_, b) => by(b));
    }
  }

  /// The server's answer. [turned] = the phone shows another view than at the look before.
  void looked(List<AskodoxLivePlace> now, {String want = '', bool turned = false, (String, String) dark = ('', '')}) {
    if (turned) {
      _yesHere.clear();
      for (final key in {..._hand.keys, ..._notThis.keys}.where(_against.containsKey)) {
        if (_against[key]! < 2) _again.add(key);
        _yes.remove(key); // he said it about that spot; from here it is a new sight
      }
      _hand.clear();
      _notThis.clear();
    }
    places = [for (final p in now) _his(p)];
    for (final p in places) {
      if (p.box == null) continue;
      _seen.add(p.key);
      if (p.fine) _bad.remove(p.key);
      if (p.sure && known.contains(p.key) && !_against.containsKey(p.key)) _yes.add(p.key);
    }
    question = null;
    offer = null;
    _next(want: want, dark: dark);
  }

  /// The server's [p] beside what he himself said about it.
  AskodoxLivePlace _his(AskodoxLivePlace p) {
    final hand = _hand[p.key], not = _notThis[p.key], box = p.box;
    if (hand != null) return box != null && _same(hand, box) ? p : p.at(hand);
    if (box == null) return p;
    if (not != null) return _same(not, box) || !p.sure || _against[p.key]! >= 2 ? p.left : p;
    if (!_against.containsKey(p.key)) return p;
    // the server took something else for it once: from another view only a sure guess counts, also after his yes
    if (_yes.contains(p.key)) return p.sure || _yesHere.contains(p.key) ? p : p.left;
    return p.sure && _again.contains(p.key) ? p : p.left;
  }

  /// One and the same thing, also when he came closer and it is much bigger now.
  static bool _same(AskodoxEyesBox a, AskodoxEyesBox b) => a.cover(b) > 0.4 * (a.area < b.area ? a.area : b.area);

  /// What is shown now: the next question, else the one thing to do, else (after two looks that did not help) another phone.
  void _next({String want = '', (String, String) dark = ('', '')}) {
    advice = null;
    adviceNew = false;
    if (dark.$1.isEmpty) _said.remove('dark');
    if (dark.$1.isNotEmpty) {
      advice = AskodoxLivePlace('', '', '', state: 'dark', say: dark);
      adviceNew = _said.add('dark');
      return;
    }
    if (asked < askodoxLiveQuestions) {
      for (final p in places) {
        if (p.box == null || _yes.contains(p.key)) continue;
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
    // another phone helps only a thing that was seen, and badly, again and again
    final times = bad.box == null ? 0 : _bad[bad.key] = (_bad[bad.key] ?? 0) + 1;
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
    _yes.add(q.key);
    _yesHere.add(q.key);
    known.add(q.key);
    _next();
  }

  void no() {
    final q = question;
    if (q == null) return;
    question = null;
    known.remove(q.key);
    _wrong(q);
    places = [for (final p in places) p.key == q.key ? p.left : p];
    _next();
  }

  /// "That is not the scale", said about a name on the picture without being asked. False = it is not on the picture.
  bool refuse(String key) {
    final p = places.where((p) => p.key == key && p.box != null).firstOrNull;
    if (p == null) return false;
    known.remove(key);
    _yes.remove(key);
    _hand.remove(key);
    _wrong(p);
    places = [for (final o in places) o.key == key ? o.left : o];
    if (advice?.key == key) advice = null;
    return true;
  }

  void _wrong(AskodoxLivePlace p) {
    _against[p.key] = (_against[p.key] ?? 0) + 1;
    _again.remove(p.key);
    if (p.box != null) _notThis[p.key] = p.box!;
  }

  /// సరిచెయ్యి then అవును: this is [key], here.
  void fixed(String key, AskodoxEyesBox box) {
    final q = question;
    if (q == null) return;
    question = null;
    if (key != q.key) {
      _wrong(q);
    } else if (q.box != null && q.box!.overlap(box) < 0.3) {
      _against[key] = (_against[key] ?? 0) + 1;
    }
    places = [
      for (final p in places)
        if (p.key == key) p.at(box) else if (p.key == q.key) p.left else p
    ];
    _hand[key] = box;
    _notThis.remove(key);
    _yes.add(key);
    _yesHere.add(key);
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

  /// He himself wants it looked at again ([want], '' = everything): an earlier no does not stand in the way.
  void open(String want) {
    asked = 0;
    for (final key in want.isEmpty ? {..._against.keys} : {want}) {
      _against.remove(key);
      _notThis.remove(key);
    }
  }

  /// Not in this picture, in one quiet line (never a fault).
  List<AskodoxLivePlace> get out => [for (final p in places) if (p.state == 'not_seen' && !_seen.contains(p.key)) p];
}

/// What his words on the bar mean while the live picture is open: 'yes', 'no', `name:` + a thing's key (it is that thing /
/// look for that thing), `not:` + key (a name on the picture is wrong, nothing was asked), or null = not about the picture,
/// the bar answers it. [asked] = the thing the open question names. Every word must be understood: "క్యాష్ ఎంత" is a question
/// about money, "కాటన్" is no scale, "కాటానా?" is he who asks.
String? askodoxLiveSaid(String words, List<AskodoxLivePlace> places, {String asked = ''}) {
  var said = ' ${words.toLowerCase().replaceAll(RegExp('[\u200b-\u200d]'), '').replaceAll(RegExp(r'[.,?!;:"“”।-]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim()} ';
  final named = <String>{};
  var no = false;
  for (final p in places) {
    final ways = [p.te, p.en.toLowerCase(), ...?_alsoSaid[p.key]]..sort((a, b) => b.length.compareTo(a.length));
    for (final way in ways) {
      said = said.replaceAllMapped(RegExp(' ${RegExp.escape(way)}([^ ]*)(?= )'), (m) {
        final end = _ending.firstMatch(m[1]!);
        if (end == null) return m[0]!; // another word that only begins like it
        named.add(p.key);
        if (end[1] != null) no = true; // "కాటాకాదు", written as one word
        return '';
      });
    }
  }
  final left = said.split(' ').where((w) => w.isNotEmpty).toList();
  bool take(Set<String> some) {
    final n = left.length;
    left.removeWhere(some.contains);
    return left.length < n;
  }

  no = take(_noWords) || no;
  final yes = take(_yesWords), there = take(_thereWords);
  take(_smallWords);
  if (asked.isEmpty) take(_lookWords);
  if (left.isNotEmpty || (no && yes)) return null;
  if (asked.isEmpty) return named.length != 1 ? null : '${no ? 'not' : 'name'}:${named.single}';
  final other = named.where((k) => k != asked).toList();
  if (other.length == 1 && (no || named.length == 1)) return 'name:${other.single}';
  if (other.isNotEmpty) return null;
  if (no) return 'no';
  // "the scale is over there" is no yes to this one
  return yes || (named.isNotEmpty && !there) ? 'yes' : null;
}

/// What may be joined to a thing's name in Telugu, and the joined "is not".
final _ending = RegExp(r'^[్ుూ]?(?:s|లు|ల|లని|ని|ను|నే|లో|కి|కు)?(?:ండి|అండి|నండి)?(కాదు|లేదు|కాదండి|లేదండి)?$');
const _noWords = {'కాదు', 'కాద', 'కాదండి', 'కాదండీ', 'లేదు', 'లేదండి', 'లేవు', 'నో', 'नहीं', 'नही', 'not', 'no', 'kadu', 'kaadu', 'ledu', 'nahi'};
const _yesWords = {
  'అవును', 'అవునండి', 'అవునండీ', 'ఔను', 'ఔనండి', 'సరే', 'కరెక్ట్', 'కరెక్టే', 'ఎస్', 'हाँ', 'हां', 'सही', 'yes', 'right', 'correct', 'avunu', 'haan',
};
const _thereWords = {'అక్కడ', 'there', 'वहाँ', 'वहां'};
const _smallWords = {
  'ఇది', 'ఇదే', 'అది', 'అదే', 'ఇదిగో', 'అదిగో', 'కదా', 'కదండి', 'నే', 'అండి', 'మా', 'నా', 'ఇక్కడ', 'यह', 'ये', 'है', 'मेरा',
  'this', 'that', 'is', 'the', 'a', 'it', 'my', 'here', 'idi', 'adi', 'ide', 'kada', 'maa',
};
const _lookWords = {
  'చూడు', 'చూడండి', 'చూసి', 'చెప్పు', 'చెప్పండి', 'చూపిస్తా', 'చూపిస్తాను', 'చూపిస్తున్నా', 'చూపిస్తున్నాను', 'గుర్తుపట్టు', 'ఎక్కడ', 'ఉంది',
  'देखो', 'दिखाओ', 'कहाँ', 'look', 'at', 'see', 'find', 'where', 'show', 'choodu', 'chudu', 'ekkada',
};
const _alsoSaid = <String, List<String>>{
  'scale': ['కాంటా', 'తూకం', 'త్రాసు', 'weighing scale', 'kata', 'kaata', 'तराजू', 'कांटा'],
  'cashbox': ['గల్లా', 'గల్లాపెట్టె', 'డబ్బుల పెట్టె', 'డబ్బు పెట్టె', 'క్యాష్ బాక్స్', 'క్యాష్ పెట్టె', 'galla', 'cash box', 'गल्ला'],
  'counter': ['కౌంటర', 'काउंटर'],
  'cutting': ['కోసే చోట', 'కొట్టే చోట', 'cutting'],
  'stove': ['పొయ్యి', 'స్టవ', 'चूल्हा'],
  'table': ['టేబుల', 'బల్ల', 'मेज'],
  'chair': ['కుర్చీ', 'कुर्सी'],
  'door': ['తలుపు', 'డోర', 'షటర', 'दरवाज़ा', 'दरवाजा'],
};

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
/// hint, it may lie round the whole panel). Below zero = "-0.350". Not clear = null.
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
  if (money) {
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
  DateTime? _agreed; // the last picture that still showed the old count

  /// [at] = when that picture was taken, [turnedAt] = when the phone was last turned.
  void people(int n, DateTime at, {DateTime? turnedAt}) {
    if (n == _people && !_first) _agreed = at;
    if (n != _guess) {
      _guess = n;
      _same = 0;
    }
    _same++;
    // people are missed for a moment more often than seen where nobody is
    if (_same < (n > _people ? 3 : 5) || (n == _people && !_first)) return;
    final before = _people, first = _first, agreed = _agreed;
    final turned = turnedAt != null && (agreed == null || !turnedAt.isBefore(agreed));
    _people = n;
    _first = false;
    _agreed = at;
    if (n == 0) {
      if (before > 0 && !turned) _put(AskodoxLiveEvent(at, 'gone'));
      if (turned && rows.isNotEmpty && rows.first.kind == 'now') rows.removeAt(0); // they are only out of view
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
