import 'dart:math' as math;

import '../../core/i18n/app_words.dart';
import 'live_sum.dart';
import 'live_talk.dart' show AskodoxLiveScale, askodoxLiveNumber;

// ONE SCREEN, what he told the camera to do (owner 2026-12-28, one_screen.md 8.4-8.6). Pure rules: the weighing book, a display's
// digits from ONE reader, when to look at the ordered spot and with which pictures. The words are the server's, the sums are here.

/// One thing the camera does until he ends it.
class AskodoxLiveOrder {
  AskodoxLiveOrder(this.id,
      {required this.kind, required this.te, required this.en, this.what = '', this.marks = const [], this.auto = false, this.calc, this.was = '', DateTime? since})
      : since = since ?? DateTime(2000);

  /// 'a', 'b' ...: never used twice in an opening.
  final String id;

  /// 'number' (a display's digits) | 'happens'.
  final String kind;
  final String te, en, what;
  List<int> marks;

  /// The running work this one is a change of ('' = a new one).
  String was;

  /// Started because he did not say anything: his first own order takes its place.
  final bool auto;
  DateTime since;

  /// What he wants worked out from the number, and when he wants to hear it: a price, a discount, "only above two kilos". The brain
  /// wrote it, this phone does it (owner 2026-12-28: no fixed card, nobody knows who will ask what).
  final AskodoxLiveCalc? calc;

  /// "When it is fifty kilos in all" came true and was told; told again only after it was no longer so.
  bool reached = false;

  /// How often it was SEEN to happen.
  int count = 0;

  /// The newest one: when, and what was seen.
  DateTime? last;
  (String, String) told = ('', '');
  AskodoxLiveWeighs weighs = AskodoxLiveWeighs();
  List<AskodoxLiveReading> readings = [];
  AskodoxLiveDigits digits = AskodoxLiveDigits();

  /// The same work under his new words: "14 teas so far" stays 14 when he adds a price.
  void takeBook(AskodoxLiveOrder old) {
    weighs = old.weighs;
    readings = old.readings;
    digits = old.digits;
    count = old.count;
    last = old.last;
    told = old.told;
    if (!number) since = old.since;
  }

  /// The names in his sum: x = [shown] (the number on the display), total and n = all that was read or seen so far.
  Map<String, double> names([String shown = '']) {
    if (!number) return {'n': count.toDouble()};
    final x = double.tryParse(shown);
    if (weighs.rows.isNotEmpty || readings.isEmpty) return {if (x != null) 'x': x, 'total': weighs.total / 1000, 'n': weighs.rows.length.toDouble()};
    final read = [for (final r in readings) double.tryParse(r.value) ?? 0];
    return {if (x != null) 'x': x, 'total': read.fold(0.0, (s, v) => s + v), 'n': read.length.toDouble()};
  }

  /// The result for the number that stands on the display now (or, for a counted thing, for the count).
  double? result([String shown = '']) => calc?.of(names(shown));

  /// His sum goes on what lies on the scale now, else on the weighing just finished; the older ones keep the one they had.
  void work() {
    if (calc case final c?) weighs.work(c);
  }

  /// One result for all of it: his weighings' money together, or a sum over the total itself.
  double? get sum => calc == null ? null : (calc!.each ? weighs.sum : (weighs.rows.isEmpty && readings.isEmpty ? null : calc!.of(names())));

  bool get number => kind == 'number';
  String line(bool t) => t ? te : en;
}

class AskodoxLiveReading {
  const AskodoxLiveReading(this.value, this.at);
  final String value;
  final DateTime at;
}

// ------------------------------------------------------------------------------------------------ the weighing book

class AskodoxLiveWeigh {
  AskodoxLiveWeigh(this.grams, this.at) : _from = grams;
  int grams;
  DateTime at;
  bool said = false;
  final int _from; // the value it opened with
  bool _fell = false; // opened by a drop from a bigger one: the tray, perhaps

  /// How it was worked out when it was weighed (null = he wanted the weight only).
  AskodoxLiveCalc? calc;

  /// Put away on the phone; [frame] = the camera's picture of the moment it stood, until then.
  bool kept = false;

  /// Under which time it was put away.
  DateTime? keptAt;
  Object? frame;
}

/// Every weighing once. It knows the number that comes back between weighings (0, or a tray that was not set to zero).
class AskodoxLiveWeighs {
  final List<AskodoxLiveWeigh> rows = [];
  int resting = 0;
  AskodoxLiveWeigh? _open;
  DateTime? _stands; // since when the open row has its present value
  final List<(int, int)> _seen = []; // a standing value, how often it came
  static const _near = 10;
  static const settled = Duration(seconds: 6);

  /// What lies on the scale now is written already.
  bool get open => _open != null;
  AskodoxLiveWeigh? get last => rows.lastOrNull;
  int get total => rows.fold(0, (s, r) => s + r.grams);

  Map<String, double> names(AskodoxLiveWeigh r) {
    final i = rows.indexOf(r);
    return {'x': r.grams / 1000, 'n': i + 1.0, 'total': rows.take(i + 1).fold(0, (s, r) => s + r.grams) / 1000};
  }

  /// This weighing's own result (its money, its weight without the bowl).
  double? result(AskodoxLiveWeigh r) => r.calc?.each == true ? r.calc!.of(names(r)) : null;

  /// The way of the newest results that make one total (money does).
  AskodoxLiveCalc? get adding => rows.map((r) => r.calc).where((c) => c?.adds == true).lastOrNull;

  /// The results together, where they make one: rupees never with kilos.
  double? get sum {
    final way = adding;
    final all = [for (final r in rows) if (r.calc?.adds == true && r.calc!.show == way!.show) result(r)].whereType<double>();
    return all.isEmpty ? null : all.fold<double>(0, (s, v) => s + v);
  }

  void work(AskodoxLiveCalc calc) {
    final row = _open ?? (rows.isNotEmpty && rows.last.calc == null ? rows.last : null);
    if (row == null || calc.same(row.calc)) return;
    row
      ..calc = calc
      ..kept = false // put away without its result, or with the old one
      ..said = false;
  }

  /// "1.850 కిలో = ₹444".
  String line(AskodoxLiveWeigh r, bool te) {
    final v = result(r);
    return '${askodoxLiveKg(r.grams)} ${te ? 'కిలో' : askodoxWordsFor('kg')}${v == null ? '' : ' = ${r.calc!.shown(v)}'}';
  }

  /// One weighing for the voice: the weight, and what he wanted worked out.
  String said(AskodoxLiveWeigh r, bool te) {
    final v = result(r);
    return '${askodoxLiveKgSaid(r.grams, te)}${v == null ? '' : ', ${r.calc!.said(v, te)}'}';
  }

  static int? grams(String shown) {
    final v = double.tryParse(shown);
    return v == null ? null : (v * 1000).round();
  }

  bool _rests(int g) => g <= _near || (g - resting).abs() <= _near;

  /// ONE read near the resting value ends the weighing (two equal ones are wanted only to write a number down).
  void glimpse(int g) {
    if (_rests(g)) _open = null;
  }

  /// He looked away for long: what lies there now is not the old weighing.
  void lost() => _open = null;

  /// The number that stands on the display (two equal reads). True = the book changed.
  bool value(int g, DateTime at) {
    if (_rests(g)) {
      _open = null;
      return false;
    }
    final now = _open;
    if (now == null) return _start(g, at);
    if ((g - now.grams).abs() <= 5) return false;
    final long = at.difference(_stands ?? at) >= settled;
    if (g > now.grams) {
      if (now._fell && now.grams == now._from) _count(g); // it was the tray or a small thing; more lies on it now
      return _put(now, g, at);
    }
    _count(g);
    if (g <= 1000 && g * 2 <= now.grams) {
      // much less all at once: the goods were taken, this is what stays on the scale
      if (_times(g) >= 2) {
        resting = g;
        rows.removeWhere((r) => r._fell && (r.grams - g).abs() <= _near);
        _open = null;
        return true;
      }
      return _start(g, at, fell: true, counted: true);
    }
    // it stood and is now less: other goods, unless only a small piece was cut off; before it stood = put right
    if (long && now.grams - g >= now.grams * 0.15) return _start(g, at, counted: true);
    return _put(now, g, at);
  }

  bool _start(int g, DateTime at, {bool fell = false, bool counted = false}) {
    if (!counted) _count(g);
    final row = AskodoxLiveWeigh(g, at).._fell = fell;
    rows.add(row);
    _open = row;
    _stands = at;
    return true;
  }

  bool _put(AskodoxLiveWeigh row, int g, DateTime at) {
    row
      ..grams = g
      ..at = at
      ..kept = false // put away during a call, and more was put on it since
      ..said = false;
    _stands = at;
    return true;
  }

  void _count(int g) {
    for (var i = 0; i < _seen.length; i++) {
      if ((_seen[i].$1 - g).abs() <= _near) {
        _seen[i] = (_seen[i].$1, _seen[i].$2 + 1);
        return;
      }
    }
    _seen.add((g, 1));
    if (_seen.length > 60) _seen.removeAt(0);
  }

  int _times(int g) => _seen.where((s) => (s.$1 - g).abs() <= _near).fold(0, (n, s) => math.max(n, s.$2));

  /// Finished and not put away yet ([all] = also what lies on the scale now). What was perhaps only the tray stays out.
  List<AskodoxLiveWeigh> toKeep({bool all = false}) =>
      [for (final r in rows) if (!r.kept && (all || !identical(r, _open)) && !(r._fell && r.grams == r._from)) r];

  /// A weighing that stands for 3 seconds and was not said yet.
  AskodoxLiveWeigh? toSay(DateTime now) {
    final row = _open;
    if (row == null || row.said || row._fell && row.grams == row._from || now.difference(_stands ?? now) < const Duration(seconds: 3)) return null;
    return row;
  }
}

/// "1.850" beside the picture, "1 కిలో 850 గ్రాములు" for the voice.
String askodoxLiveKg(int g) => (g / 1000).toStringAsFixed(3);
String askodoxLiveKgSaid(int g, bool te) {
  final kg = g ~/ 1000, rest = g % 1000;
  if (!te) return [if (kg > 0) '$kg kilo${kg == 1 ? '' : 's'}', if (rest > 0 || kg == 0) '$rest grams'].join(' ');
  return [if (kg > 0) '$kg ${kg == 1 ? 'కిలో' : 'కిలోలు'}', if (rest > 0 || kg == 0) '$rest గ్రాములు'].join(' ');
}

// ------------------------------------------------------------------------------------------------ a display's digits

/// The digits of one display from ONE reader at a time: the phone's own (free), and after three empty reads the AI's, until
/// the phone is turned. A number stands only when two reads in a row agree.
class AskodoxLiveDigits {
  final AskodoxLiveScale scale = AskodoxLiveScale();
  bool ai = false;

  /// The AI may be asked now (his yes, the net, today's share).
  bool mayAsk = true;

  /// "I cannot read the digits" was said; not again until they were read or the phone was turned.
  bool told = false;
  DateTime? at, _aiAt;
  int missed = 0;
  String _plain = '', _before = '';
  List<int> _cells = const [];
  bool _second = false;

  /// The number that stands on it ('' = not sure). [weight] = a scale, with its own rules.
  String stands(bool weight) => weight ? scale.stands : _plain;
  String shown(bool weight) => weight ? scale.shown : _plain;

  /// Nothing could be read five times: what to do is written.
  bool get unread => missed >= 5;

  /// The phone was turned, or looked again: the free reader first.
  void clear({bool all = false}) {
    ai = false;
    at = null;
    _second = false;
    _cells = const [];
    if (all) told = false;
    if (!told) missed = 0; // the same unreadable display after a new look: still the slow pace
    if (all) {
      scale.forget();
      _plain = _before = '';
    }
  }

  static bool changed(List<int> a, List<int> b) {
    if (a.length != b.length || a.isEmpty) return true;
    var n = 0;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() >= 20) n++;
    }
    return n > a.length * 0.06;
  }

  /// [cells] = the display's picture in small grey cells now (asked only when it matters: the AI reads only what changed).
  bool due(DateTime now, int slow, bool weight, List<int> Function() cells) {
    final since = at == null ? const Duration(days: 1) : now.difference(at!);
    if (unread) {
      // the phone tries every five seconds (free), the AI once in half a minute
      if (since < Duration(seconds: 5 * slow)) return false;
      final ask = mayAsk && (_aiAt == null || now.difference(_aiAt!) >= const Duration(seconds: 30));
      ai = ask || !weight; // the phone's own reader knows weights only
      return ask || weight;
    }
    if (!ai) return since >= Duration(milliseconds: 1500 * slow);
    if (since < const Duration(seconds: 1)) return false;
    if (_second || at == null) return true;
    if (stands(weight).isEmpty) return since >= Duration(seconds: 3 * slow);
    return changed(_cells, cells());
  }

  /// A read goes out now.
  void start(DateTime now, List<int> cells) {
    at = now;
    if (ai) _aiAt = now;
    if (cells.isNotEmpty) _cells = cells;
  }

  /// What came back ('' = nothing). Returns the grams of this single read when it is a clear weight.
  int? got(String raw, {required bool weight}) {
    final fromAi = ai;
    final before = stands(weight);
    int? grams;
    if (weight) {
      // the AI's digits pass the phone's own rule, and want the point with two or three digits after it, or the learnt count
      final n = raw.isEmpty ? null : askodoxLiveNumber(raw.replaceFirst('-', ''), decimals: scale.decimals);
      final fine = n != null && (!fromAi || scale.decimals != null || n.split('.').last.length >= 2);
      scale.read(fine ? raw : null);
      grams = fine ? (raw.startsWith('-') ? 0 : AskodoxLiveWeighs.grams(n)) : null;
      missed = fine ? 0 : missed + 1;
    } else {
      final v = raw.trim();
      missed = v.isEmpty ? missed + 1 : 0;
      if (v.isEmpty) {
        if (missed >= 3) _plain = _before = '';
      } else {
        _plain = v == _before ? v : '';
        _before = v;
      }
    }
    if (missed == 0) told = false;
    _second = fromAi && missed == 0 && stands(weight).isEmpty;
    if (!fromAi && missed >= 3 && mayAsk && !told && !unread) {
      ai = true;
      missed = 0;
      at = null;
    }
    if (before.isEmpty && stands(weight).isNotEmpty) _second = false;
    return grams;
  }
}

// ------------------------------------------------------------------------------------------------ when to look at the ordered spot

/// Chooses the pictures for "did it happen?": the last quiet one before the movement, the one with the most change since the
/// last look, the newest. [T] = whatever the page keeps of a picture.
class AskodoxLiveWatch<T> {
  (T, DateTime)? _quiet, _most;
  double _change = 0;
  DateTime? _began, _moved, lastLook;
  bool busy = false;

  /// An order just started: how it is now.
  bool fresh = true;

  void clear() {
    _quiet = _most = null;
    _change = 0;
    _began = _moved = null;
    _again = 0;
    fresh = true;
  }

  int _again = 0;

  /// Neither yes nor no came for the last look: its first picture stays the "before", and it is looked at again soon (twice, no more).
  void unsettled((T, DateTime) before, DateTime now) {
    if (fresh || ++_again > 2) {
      _again = 0;
      return;
    }
    _quiet = before;
    _began ??= now;
    _moved ??= now;
  }

  void settled() => _again = 0;

  bool get moving => _began != null;

  /// One look of the small grid. [change] = how much moved in the ordered place (0 = nothing), [keep] = this picture whole.
  void see(DateTime now, double change, T? Function() keep) {
    if (change > 0) {
      _began ??= now;
      _moved = now;
      if (_most == null || change > _change) {
        final p = keep();
        if (p != null) {
          _most = (p, now);
          _change = change;
        }
      }
      return;
    }
    if (_began != null) return; // not looked at yet: the quiet one from before stays
    if (_quiet == null || now.difference(_quiet!.$2) >= const Duration(seconds: 1)) {
      final p = keep();
      if (p != null) _quiet = (p, now);
    }
  }

  /// [gap] = the least time between two looks, [idle] = how long it may go without one when nothing moves.
  bool due(DateTime now, {required Duration gap, required Duration idle}) {
    if (busy) return false;
    if (fresh) return lastLook == null || now.difference(lastLook!) >= const Duration(seconds: 2);
    final since = lastLook == null ? const Duration(days: 1) : now.difference(lastLook!);
    if (since < gap) return false;
    final began = _began, moved = _moved;
    if (began != null && moved != null) {
      return now.difference(moved) >= const Duration(seconds: 1) || now.difference(began) >= const Duration(seconds: 3);
    }
    return since >= idle;
  }

  /// The pictures of this look, oldest first; [now] is the newest. The newest is the "before" of the next look: nothing falls
  /// between two looks.
  List<(T, DateTime)> take(DateTime now, T newest) {
    final out = <(T, DateTime)>[
      if (!fresh)
        for (final p in [_quiet, _most])
          if (p != null && now.difference(p.$2) > const Duration(milliseconds: 400)) p,
      (newest, now),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    _quiet = (newest, now);
    _most = null;
    _change = 0;
    _began = _moved = null;
    fresh = false;
    lastLook = now;
    return out;
  }
}

/// How many people the phone's own finder saw at the time of each picture (-1 = it had not looked): the server tells no coming and
/// going of people nobody saw. [log] = (when, how many), oldest first.
List<int> askodoxLiveCrowd(List<(DateTime, int)> log, List<DateTime> pictures) => [
      for (final at in pictures)
        log.where((l) => !l.$1.isAfter(at.add(const Duration(milliseconds: 1500)))).lastOrNull?.$2 ?? -1,
    ];

/// How long between two looks: quick while he tries it out, then slower, so that a day is enough.
Duration askodoxLiveGap(DateTime now, DateTime touched, int looks) => looks >= 1200
    ? const Duration(seconds: 30)
    : now.difference(touched) < const Duration(minutes: 10)
        ? const Duration(seconds: 5)
        : const Duration(seconds: 12);

/// "10:20-10:32 చూడలేదు": said plainly, never hidden.
String askodoxLiveMissed(DateTime from, DateTime to, bool te) {
  String t(DateTime d) => '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')}';
  return te ? '${t(from)} నుంచి ${t(to)} వరకు చూడలేదు.' : askodoxFill('I did not watch from {0} to {1}.', [t(from), t(to)]);
}

/// What it does by itself when he says nothing.
({String te, String en, String what}) askodoxLiveAnything(bool te) => (
      te: askodoxWords(true, 'ఇక్కడ ఏం జరుగుతుందో', 'What goes on here'),
      en: 'What goes on here',
      what: 'TOLD WHEN something a shop owner wants to know happens: somebody comes to the counter or leaves, goods are put down, weighed, packed, given or taken, '
          'money or a phone payment changes hands, a box or drawer is opened, cutting or cooking starts; NOT when nothing changed',
    );
