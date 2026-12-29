import '../../core/i18n/app_words.dart';
import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox;
import 'live_boxes.dart' show AskodoxLiveGeometry;
import 'live_talk.dart' show AskodoxLiveAnswer, AskodoxLivePlace;

// ONE SCREEN, the numbered things (owner 2026-12-28, docs/designs/live-camera/one_screen.md 8.2): "1 = scale, 2 = cash box,
// 3 = people": told first, he says right or not. Pure rules: a number stays on its thing, his own word always wins.

/// The people on the picture are ONE mark, however many they are.
const askodoxLivePeople = 'people';
const askodoxLiveMarksMost = 8;

class AskodoxLiveMark {
  AskodoxLiveMark(this.n, this.te, this.en, {this.key = '', this.box, this.display, this.sure = true, this.his = false, this.say = ('', '')});

  /// The number on the picture.
  int n;
  String te, en;

  /// The thing in the shop's own list ('scale', 'cashbox' ...), [askodoxLivePeople], or '' (goods, a tool, his own word).
  String key;
  AskodoxEyesBox? box, display;
  bool sure;

  /// He named it himself.
  bool his;

  /// What would help to see it better ('' = seen well).
  (String, String) say;
  int missed = 0;

  bool get people => key == askodoxLivePeople;

  /// Stands at its place in the shop (goods and people come and go).
  bool get fixed => display != null || (key.isNotEmpty && !people);
  String name(bool t) => t ? te : en;
  String get id => key.isNotEmpty ? key : askodoxLivePlain(en);

  Map<String, Object?> toJson() => {'n': n, 'te': te, 'en': en, 'seen': box != null || people};
}

/// An English name for comparing: "Meat bags" = "meat bag".
String askodoxLivePlain(String en) => en.toLowerCase().trim().split(RegExp(r'\s+')).map((w) => w.length > 3 && w.endsWith('s') ? w.substring(0, w.length - 1) : w).join(' ');

const _ordinals = ['ఒకటో', 'రెండో', 'మూడో', 'నాలుగో', 'ఐదో', 'ఆరో', 'ఏడో', 'ఎనిమిదో', 'తొమ్మిదో', 'పదో'];

/// "ఒకటో నంబర్ కాటా" ("3 people" would be heard as a count).
String askodoxLiveNth(int n, String name, bool te) =>
    te ? '${n >= 1 && n <= _ordinals.length ? _ordinals[n - 1] : '$n వ'} నంబర్ $name' : askodoxFill('number {0}, the {1}', [n, name]);

class AskodoxLiveMarks {
  final List<AskodoxLiveMark> rows = [];

  /// He said the names are right (or let them stand): from here a number never changes.
  bool agreed = false;

  /// What he took away: that thing of the list, or whatever stands at that spot while the phone shows this view.
  final Set<String> _gone = {};
  final List<AskodoxEyesBox> _goneHere = [];

  /// Names he confirmed or gave for this shop: {key or plain English name: Telugu name}.
  final Map<String, String> known = {};

  AskodoxLiveMark? at(int n) => rows.where((m) => m.n == n).firstOrNull;
  AskodoxLiveMark? of(String key) => rows.where((m) => m.key == key).firstOrNull;
  AskodoxLiveMark? get people => of(askodoxLivePeople);

  /// Whose digits can be read: a thing with a display, the scale first.
  AskodoxLiveMark? get display => of('scale') ?? rows.where((m) => m.display != null).firstOrNull;

  /// Everything on the list is sure and was named by him before: no need to ask again.
  bool get allKnown => rows.isNotEmpty && rows.every((m) => m.people || (m.sure && known.containsKey(m.id)));

  void clear() {
    rows.clear();
    agreed = false;
  }

  /// "All wrong, look again": nothing is banned, numbers start at 1.
  void startOver() {
    clear();
    _gone.clear();
    _goneHere.clear();
  }

  void slide(AskodoxEyesBox Function(AskodoxEyesBox) by) {
    for (final m in rows) {
      m.box = m.box == null ? null : by(m.box!);
      m.display = m.display == null ? null : by(m.display!);
    }
    for (var i = 0; i < _goneHere.length; i++) {
      _goneHere[i] = by(_goneHere[i]);
    }
  }

  int _free() {
    if (agreed) return rows.fold(0, (n, m) => m.n > n ? m.n : n) + 1;
    var n = 1;
    while (rows.any((m) => m.n == n)) {
      n++;
    }
    return n;
  }

  /// The server's answer. [turned] = the phone shows another view than at the look before; [ordered] = the numbers an order
  /// is about; [people] = somebody is on the picture now.
  void looked(AskodoxLiveAnswer a, {bool turned = false, Set<int> ordered = const {}, bool people = false}) {
    if (turned) _goneHere.clear();
    if (turned && !agreed) rows.removeWhere((m) => !m.his);
    final found = <AskodoxLiveMark>{};
    void put(AskodoxLiveMark m, AskodoxEyesBox box) {
      m.box = box;
      m.missed = 0;
      found.add(m);
    }

    for (final (n, box) in a.again) {
      final m = at(n);
      if (m != null && m.key.isEmpty) put(m, box);
    }
    final fresh = <AskodoxLiveMark>[];
    for (final p in a.places) {
      final box = p.box;
      if (box == null) continue;
      var m = of(p.key);
      if (m == null) {
        m = AskodoxLiveMark(0, p.te, p.en, key: p.key, sure: p.sure);
        fresh.add(m);
      } else {
        m.sure = m.sure || p.sure;
      }
      put(m, box);
      m
        ..display = p.display
        ..say = p.say;
    }
    // goods and tools: the same spot in the same view, else the same whole name
    final pairs = <(double, AskodoxLiveMark, int)>[];
    for (var i = 0; i < a.others.length; i++) {
      final o = a.others[i];
      for (final m in rows) {
        if (m.key.isNotEmpty || found.contains(m)) continue;
        final near = turned || m.box == null ? 0.0 : m.box!.overlap(o.box);
        if (near >= 0.4) {
          pairs.add((near, m, i));
        } else if (askodoxLivePlain(m.en) == askodoxLivePlain(o.en)) {
          pairs.add((near - 1, m, i));
        }
      }
    }
    pairs.sort((x, y) => y.$1.compareTo(x.$1));
    final used = <int>{};
    for (final (_, m, i) in pairs) {
      if (found.contains(m) || !used.add(i)) continue;
      put(m, a.others[i].box);
    }
    for (final m in rows) {
      if (found.contains(m) || m.people) continue;
      if (turned || ++m.missed >= 2) {
        m
          ..box = null
          ..display = null;
      }
    }
    if (people) seePeople(fresh: fresh);
    if (!agreed) {
      for (var i = 0; i < a.others.length; i++) {
        final o = a.others[i];
        if (!used.contains(i) && o.te.isNotEmpty) fresh.add(AskodoxLiveMark(0, o.te, o.en, box: o.box));
      }
    }
    for (final m in fresh) {
      _add(m, ordered);
    }
  }

  /// Somebody is on the picture and has no number yet.
  void seePeople({List<AskodoxLiveMark>? fresh}) {
    if (people != null || _gone.contains(askodoxLivePeople)) return;
    final m = AskodoxLiveMark(0, 'మనుషులు', 'people', key: askodoxLivePeople);
    fresh == null ? _add(m, const {}) : fresh.add(m);
  }

  void _add(AskodoxLiveMark m, Set<int> ordered) {
    if (m.key.isNotEmpty && _gone.contains(m.key)) return;
    if (m.box != null && _goneHere.any((b) => b.overlap(m.box!) > 0.4)) return;
    if (rows.length >= askodoxLiveMarksMost) {
      if (m.key.isEmpty) return;
      // a thing of the shop takes the place of the newest good nobody spoke of
      final out = rows.where((r) => r.key.isEmpty && !r.his && !ordered.contains(r.n)).fold<AskodoxLiveMark?>(null, (a, r) => a == null || r.n > a.n ? r : a);
      if (out == null) return;
      m.n = agreed ? _free() : out.n;
      rows.remove(out);
    } else {
      m.n = _free();
    }
    final name = known[m.id];
    if (name != null) {
      if (name.isNotEmpty) m.te = name;
      m.sure = true;
    }
    rows
      ..add(m)
      ..sort((a, b) => a.n.compareTo(b.n));
  }

  /// "Yes, right".
  void agree() {
    agreed = true;
    for (final m in rows) {
      if (!m.people && m.sure) known[m.id] = m.te;
    }
  }

  /// His word for thing [n]. A thing of the shop named elsewhere: its number stays, its mark goes there.
  void rename(int n, String te, String en, {String key = ''}) {
    final m = at(n);
    if (m == null || te.isEmpty) return;
    final other = key.isEmpty ? null : of(key);
    if (other != null && other != m) {
      other
        ..box = m.box
        ..display = m.display
        ..his = true
        ..sure = true
        ..missed = 0;
      rows.remove(m);
      known[other.id] = other.te;
      return;
    }
    if (key != m.key) m.display = null; // read as that thing only after the next look
    m
      ..te = te
      ..en = en.isEmpty ? te : en
      ..key = key.isNotEmpty ? key : (askodoxLivePlain(en) == askodoxLivePlain(m.en) ? m.key : '')
      ..his = true
      ..sure = true
      ..say = ('', '');
    if (key.isNotEmpty) _gone.remove(key);
    known[m.id] = te;
  }

  /// "That one is not needed": only this bans a thing.
  void remove(int n) {
    final m = at(n);
    if (m == null) return;
    rows.remove(m);
    known.remove(m.id);
    if (m.key.isNotEmpty) _gone.add(m.key);
    if (m.key.isEmpty && m.box != null) _goneHere.add(m.box!);
  }

  /// A thing the look did not name, put where he touched.
  AskodoxLiveMark put(double x, double y) {
    double c(double v) => v.clamp(0.0, 1.0);
    final m = AskodoxLiveMark(_free(), '', '', box: AskodoxEyesBox(c(x - 0.15), c(y - 0.1), c(x + 0.15), c(y + 0.1)), his: true);
    rows
      ..add(m)
      ..sort((a, b) => a.n.compareTo(b.n));
    return m;
  }

  /// The mark he touched: the smallest one under the finger.
  AskodoxLiveMark? touched(double x, double y) {
    AskodoxLiveMark? best;
    for (final m in rows) {
      final b = m.box;
      if (b == null || !b.has(x, y) || (best != null && best.box!.area <= b.area)) continue;
      best = m;
    }
    return best;
  }

  /// Said aloud: the shop's things and people first, at most four names, then "right?".
  String aloud(bool te, {Set<int> only = const {}}) {
    final names = _list(te, only);
    return names.isEmpty ? '' : '$names. ${askodoxWords(te, 'కరెక్టేనా?', 'Right?')}';
  }

  /// "I see: ..." before "the same as last time?".
  String seen(bool te) {
    final names = _list(te, const {});
    return names.isEmpty ? '' : (te ? 'కనిపిస్తున్నవి: $names.' : askodoxFill('I see: {0}.', [names]));
  }

  String _list(bool te, Set<int> only) {
    final list = [for (final m in rows) if (m.te.isNotEmpty && (only.isEmpty || only.contains(m.n))) m];
    final first = [...list.where((m) => m.key.isNotEmpty), ...list.where((m) => m.key.isEmpty)].take(4).toList()..sort((a, b) => a.n.compareTo(b.n));
    if (first.isEmpty) return '';
    final names = first.map((m) => askodoxLiveNth(m.n, m.name(te), te)).join(', ');
    return '$names${list.length > first.length ? askodoxWords(te, ', ఇంకా కొన్ని', ', and some more') : ''}';
  }
}

/// The shop's own things he may choose a name from.
List<AskodoxLivePlace> askodoxLiveChoices(List<AskodoxLivePlace> places) => [for (final p in places) if (p.te.isNotEmpty) p];
