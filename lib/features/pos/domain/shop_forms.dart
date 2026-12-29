import '../../../core/i18n/app_words.dart';

/// What THIS shop's item pages need, from its Business Kit picks (owner 2026-12-29: "a chicken shop must show kilos by
/// itself and ask kilos or packs; why is a clothes size chart in it?"). The server sends it as `kit.forms`
/// (backend/app/services/kit_items.py); a page reads it here and never decides by a category's name.
/// Null from an older server: every page then stays as it was.
class AskodoxShopForms {
  const AskodoxShopForms._(this._raw);
  final Map<Object?, Object?> _raw;

  static AskodoxShopForms? of(Object? business) {
    final kit = business is Map ? business['kit'] : null;
    final forms = kit is Map ? kit['forms'] : null;
    return forms is Map ? AskodoxShopForms._(forms) : null;
  }

  List<String> get units => [for (final u in (_raw['units'] as List? ?? const [])) '$u'];

  /// "Kilos or packs?" is worth asking on the page itself, not inside a drop-down.
  bool get ask => _raw['ask'] == true;

  /// A box of the new-item page: barcode, batch, serial.
  bool shows(String box) => (_raw['boxes'] as List? ?? const []).contains(box);
  bool get goods => _raw['goods'] != false;
  bool get exchange => _raw['exchange'] == true;

  List<Map<String, Object?>> get charts =>
      [for (final c in (_raw['charts'] as List? ?? const [])) if (c is Map) c.map((k, v) => MapEntry('$k', v))];

  /// Ready packs of an item in [unit]: (name kept on the item, Telugu, how many of the unit x1000).
  List<({String name, String te, int milli})> packs(String unit) => [
        for (final p in ((_raw['packs'] as Map?)?[unit] as List? ?? const []))
          if (p is Map) (name: '${p['name']}', te: '${p['te'] ?? p['name']}', milli: (p['factor_milli'] as num? ?? 0).toInt()),
      ];

  /// Quantities people buy of an item in [unit] (x1000).
  List<int> steps(String unit) =>
      [for (final s in ((_raw['steps'] as Map?)?[unit] as List? ?? const [])) if (s is num) s.toInt()];

  String example(bool te) => '${(_raw['example'] as Map?)?[te ? 'te' : 'en'] ?? ''}';
}

/// A unit as people say it: never "pcs" to somebody who reads only Telugu. An own pack name stays as written.
String askodoxUnitWord(String unit, bool te) => switch (unit) {
      'kg' => askodoxWords(te, 'కేజీ', 'kg'),
      'g' => askodoxWords(te, 'గ్రాము', 'gram'),
      'l' => askodoxWords(te, 'లీటర్', 'litre'),
      'ml' => askodoxWords(te, 'మి.లీ.', 'ml'),
      'm' => askodoxWords(te, 'మీటర్', 'metre'),
      'pcs' => askodoxWords(te, 'పీస్', 'piece'),
      'dozen' => askodoxWords(te, 'డజన్', 'dozen'),
      'box' => askodoxWords(te, 'బాక్స్', 'box'),
      'plate' => askodoxWords(te, 'ప్లేట్', 'plate'),
      'hour' => askodoxWords(te, 'గంట', 'hour'),
      'service' => askodoxWords(te, 'పని', 'job'),
      'pack' => askodoxWords(te, 'ప్యాక్', 'pack'),
      _ => unit,
    };

/// The answer to "how is it sold?".
String askodoxSoldBy(String unit, bool te) => switch (unit) {
      'kg' => askodoxWords(te, 'కేజీల్లో', 'By the kilo'),
      'g' => askodoxWords(te, 'గ్రాముల్లో', 'By the gram'),
      'l' => askodoxWords(te, 'లీటర్లలో', 'By the litre'),
      'ml' => askodoxWords(te, 'మి.లీ. లెక్కన', 'By the ml'),
      'm' => askodoxWords(te, 'మీటర్లలో', 'By the metre'),
      'pcs' => askodoxWords(te, 'ఒక్కొక్కటిగా', 'One by one'),
      'dozen' => askodoxWords(te, 'డజన్లలో', 'By the dozen'),
      'box' => askodoxWords(te, 'బాక్సుల్లో', 'By the box'),
      'plate' => askodoxWords(te, 'ప్లేట్లలో', 'By the plate'),
      'hour' => askodoxWords(te, 'గంటల లెక్కన', 'By the hour'),
      'service' => askodoxWords(te, 'పని లెక్కన', 'By the job'),
      'pack' => askodoxWords(te, 'ప్యాకెట్లలో', 'In packets'),
      _ => unit,
    };

/// A quantity as it is said at the counter: 250 g is "పావు కేజీ", 0.5 l "అర లీటర్", 3 pcs "3 పీస్".
String askodoxQtyWord(int milli, String unit, bool te) {
  final word = askodoxUnitWord(unit, te);
  if (milli == 250 && (unit == 'kg' || unit == 'l')) return te ? 'పావు $word' : askodoxFill('quarter {0}', [word]);
  if (milli == 500) return te ? 'అర $word' : askodoxFill('half {0}', [word]);
  final v = milli / 1000;
  return '${v == v.roundToDouble() ? v.round() : v} $word';
}

/// "ప్లేట్‌కి", "కేజీకి": the Telugu "for" joined without gluing two letters into one.
String askodoxForWord(String word) => '$word${word.endsWith('్') ? '\u200c' : ''}కి';

/// The ready answers of one detail, in the reader's words. What is saved stays the server's own value.
String askodoxOptionWord(Map<Object?, Object?> spec, String option, bool te) {
  final words = (spec['option_words'] as Map?)?[option];
  if (te) return words is Map && '${words['te'] ?? ''}'.isNotEmpty ? '${words['te']}' : option;
  return askodoxInWords(option);
}

/// A saved value ("S, M, L") in the reader's words.
String askodoxValueWords(Map<Object?, Object?> spec, String value, bool te) =>
    (spec['options'] as List? ?? const []).isEmpty
        ? value
        : [for (final v in value.split(',')) if (v.trim().isNotEmpty) askodoxOptionWord(spec, v.trim(), te)].join(', ');
