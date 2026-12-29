import '../../core/i18n/app_words.dart';

// SUMS THE BRAIN WRITES AND THE PHONE WORKS OUT (owner 2026-12-28: "no fixed card, we do not know who will ask what; the AI brain must
// answer"). The brain says HOW ("x*240*(1-5/100)", "only when x>2"), never the result. The server has the same rules
// (backend/app/services/spoken_sum.py); both run test/fixtures/spoken_sums.json.

/// The result to the hundredth; null = this is no sum. Only figures, + - * / ( ) and the [names].
double? askodoxLiveWorked(String text, Map<String, double> names) {
  final t = text.trim().toLowerCase().replaceAll('×', '*').replaceAll('÷', '/').replaceAll('−', '-');
  if (t.isEmpty || t.length > 80) return null;
  final tokens = <String>[];
  for (final m in RegExp(r'\s*(?:(\d+(?:\.\d+)?|\.\d+)|([a-z]+)|(\S))').allMatches(t)) {
    tokens.add(m[1] ?? m[2] ?? m[3]!);
  }
  var at = 0;
  String peek() => at < tokens.length ? tokens[at] : '';
  double? plus(int deep) {
    double? one(int deep) {
      if (deep > 12 || at >= tokens.length) return null;
      final t = tokens[at++];
      if (t == '-') {
        final v = one(deep + 1);
        return v == null ? null : -v;
      }
      if (t == '(') {
        final v = plus(deep + 1);
        return v == null || at >= tokens.length || tokens[at++] != ')' ? null : v;
      }
      return double.tryParse(t) ?? names[t];
    }

    double? times() {
      var v = one(deep);
      while (v != null && (peek() == '*' || peek() == '/')) {
        final op = tokens[at++], b = one(deep);
        if (b == null || (op == '/' && b == 0)) return null;
        v = op == '*' ? v * b : v / b;
      }
      return v;
    }

    var v = times();
    while (v != null && (peek() == '+' || peek() == '-')) {
      final op = tokens[at++], b = times();
      if (b == null) return null;
      v = op == '+' ? v + b : v - b;
    }
    return v;
  }

  final v = plus(0);
  if (v == null || at != tokens.length || v.abs() > 1e9) return null;
  final out = (v * 100 + (v >= 0 ? 1e-7 : -1e-7)).round() / 100;
  return out == 0 ? 0 : out;
}

/// "x > 2", "x>=5 and x<=10", "5<x<10": is it so? null = no comparison.
bool? askodoxLiveHolds(String text, Map<String, double> names) {
  var out = true;
  for (final part in text.trim().toLowerCase().split(RegExp(r'\s+and\s+|&&'))) {
    final ops = [for (final m in RegExp('>=|<=|>|<').allMatches(part)) m[0]!];
    if (ops.isEmpty || ops.length > 2) return null;
    final values = [for (final b in part.split(RegExp('>=|<=|>|<'))) askodoxLiveWorked(b, names)];
    if (values.contains(null)) return null;
    for (var i = 0; i < ops.length; i++) {
      final a = values[i]!, b = values[i + 1]!;
      out = out && switch (ops[i]) { '>' => a > b, '<' => a < b, '>=' => a >= b, _ => a <= b };
    }
  }
  return out;
}

/// 444 -> "444", 327.6 -> "327.60".
String askodoxLiveFigure(double v) => (v - v.roundToDouble()).abs() < 0.005 ? '${v.round()}' : v.toStringAsFixed(2);

/// How his numbers are worked out, and when he wants to hear it.
class AskodoxLiveCalc {
  const AskodoxLiveCalc({this.f = '', this.onlyIf = '', this.show = '{v}', this.te = '{v}', this.en = '{v}', this.adds = false});

  /// Over x (the number on the display, kilos on a scale), total (all weighings), n (how many); '' = the number as it is.
  final String f, onlyIf;

  /// "₹{v}" on the screen, "{v} రూపాయలు" for the voice.
  final String show, te, en;

  /// The results of several weighings make one total (money does, "missing to two kilos" does not).
  final bool adds;

  static AskodoxLiveCalc? from(Object? raw) {
    if (raw is! Map) return null;
    String line(String key) => '${raw[key] ?? ''}'.contains('{v}') ? '${raw[key]}' : '{v}';
    final out = AskodoxLiveCalc(
        f: '${raw['f'] ?? ''}', onlyIf: '${raw['only_if'] ?? ''}', show: line('show'), te: line('te'), en: line('en'), adds: raw['adds'] == true);
    const one = {'x': 1.0, 'n': 1.0, 'total': 1.0};
    if (out.f.isNotEmpty && askodoxLiveWorked(out.f, one) == null || out.onlyIf.isNotEmpty && askodoxLiveHolds(out.onlyIf, one) == null) return null;
    return out.f.isEmpty && out.onlyIf.isEmpty ? null : out;
  }

  Map<String, Object?> toJson() => {'f': f, 'only_if': onlyIf, 'show': show, 'te': te, 'en': en, 'adds': adds};
  bool same(AskodoxLiveCalc? o) => o != null && '${o.toJson()}' == '${toJson()}';

  static bool _names(String f, String name) => RegExp('(?<![a-z])$name(?![a-z])').hasMatch(f.toLowerCase());

  /// Every number has its own result (else one result for all of them).
  bool get each => _names(f, 'x');

  /// "Above two kilos" is about each number; "when it is fifty kilos in all" comes true once.
  bool get onlyEach => _names(onlyIf, 'x');
  double? of(Map<String, double> names) => f.isEmpty ? null : askodoxLiveWorked(f, names);
  bool speaks(Map<String, double> names) => onlyIf.isEmpty || askodoxLiveHolds(onlyIf, names) == true;
  String shown(double v) => show.replaceFirst('{v}', askodoxLiveFigure(v));

  String said(double v, bool t) {
    final line = t ? te : en, whole = v.truncate(), rest = ((v.abs() - whole.abs()) * 100).round();
    // money with paise as people say it
    if (rest > 0) {
      final rs = RegExp(t ? r'\{v\}\s*రూపాయలు' : r'\{v\}\s*rupees');
      if (rs.hasMatch(line)) return line.replaceFirst(rs, t ? '$whole రూపాయల $rest పైసలు' : '$whole rupees $rest paise');
    }
    return line.replaceFirst('{v}', askodoxLiveFigure(v));
  }

  /// What it understood, under his order: one look tells him whether it is right.
  String plain(bool t, {bool scale = true}) {
    String words(String f) => f
        .toLowerCase()
        .replaceAllMapped(RegExp(r'\s*([+\-*/<>]=?)\s*'), (m) => ' ${switch (m[1]) { '*' => '×', '/' => '÷', '-' => '−', final o => o }} ')
        .replaceAllMapped(RegExp(r'[a-z]+'), (m) => switch (m[0]) {
              'x' => scale ? askodoxWords(t, 'బరువు', 'weight') : askodoxWords(t, 'సంఖ్య', 'number'),
              'total' => scale ? askodoxWords(t, 'మొత్తం బరువు', 'total weight') : askodoxWords(t, 'మొత్తం', 'total'),
              'n' => askodoxWords(t, 'ఎన్నిసార్లు', 'times'),
              'and' => askodoxWords(t, 'ఇంకా', 'and'),
              _ => m[0]!,
            })
        .trim();
    return [
      if (f.isNotEmpty) words(f),
      if (onlyIf.isNotEmpty) t ? '${words(onlyIf)} అయితేనే చెప్తాను' : 'told only when ${words(onlyIf)}',
    ].join(' · ');
  }
}
