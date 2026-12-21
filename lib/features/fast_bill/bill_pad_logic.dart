// The bill page's own number pad (owner 2026-12-16: "the phone keyboard comes up and has to be put away again; billing
// must be fast"). Pure rules, tested without a screen.

import '../steps/domain/step_logic.dart' show askodoxParseQtyMilli, askodoxWeighable;

/// Typed in whole grams / ml on the item itself.
bool _small(String unit) => const {'g', 'gm', 'ml'}.contains(unit.toLowerCase());

/// Sold by weight / volume: the pad shows a dot.
bool askodoxPadDot(String unit) => askodoxWeighable(unit);

/// One key for the chosen item's count / weight: digits, '.', 'del', 'C'.
String askodoxPadPress(String now, String key, String unit) {
  if (key == 'C') return '';
  if (key == 'del') return now.isEmpty ? '' : now.substring(0, now.length - 1);
  if (key == '.') return !askodoxPadDot(unit) || now.contains('.') ? now : '${now.isEmpty ? '0' : now}.';
  if (!RegExp(r'^\d$').hasMatch(key)) return now;
  final next = now == '0' ? key : '$now$key';
  if (next.contains('.')) return next.split('.').last.length > 3 ? now : next;
  return next.length > (_small(unit) ? 5 : 3) ? now : next;
}

/// What was typed, in the item's own unit (milli-units). For a kg / litre item a whole number of 100 or more is grams /
/// ml: "250" = a quarter kilo (nobody sells 250 kg over the counter by mistake).
int askodoxPadMilli(String typed, String unit) {
  final milli = askodoxParseQtyMilli(typed.endsWith('.') ? typed.substring(0, typed.length - 1) : typed) ?? 0;
  if (askodoxWeighable(unit) && !typed.contains('.') && milli >= 100000) return milli ~/ 1000;
  return milli;
}

/// "2" typed, then an item tapped = two of it. Null = too big to be a count: it stays an amount in rupees.
int? askodoxPadCountFirst(String typed, String unit) {
  if (typed.isEmpty) return null;
  final n = int.tryParse(typed) ?? 0;
  if (n <= 0) return null;
  if (askodoxWeighable(unit)) return n > 999 ? null : askodoxPadMilli(typed, unit);
  return n > (_small(unit) ? 99999 : 99) ? null : n * 1000;
}
