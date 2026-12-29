import '../../../core/i18n/app_words.dart';
// Photo count (owner 2026-12-01): one photo -> a dot on each thing; the count IS the dots, so the person fixes it
// by tapping (tap a dot = remove, tap elsewhere = add). Several photos add up. Pure rules, tested.

/// One dot, 0-1000 across / down the photo.
class AskodoxCountDot {
  const AskodoxCountDot(this.x, this.y);
  final int x, y;
}

List<AskodoxCountDot> askodoxCountDotsFrom(Object? raw) {
  final out = <AskodoxCountDot>[];
  if (raw is! List) return out;
  for (final p in raw) {
    if (p is List && p.length >= 2) {
      final x = num.tryParse('${p[0]}')?.round();
      final y = num.tryParse('${p[1]}')?.round();
      if (x != null && y != null && x >= 0 && x <= 1000 && y >= 0 && y <= 1000) out.add(AskodoxCountDot(x, y));
    }
  }
  return out;
}

/// A tap at (x, y) in 0-1000 units: removes the nearest dot within [reach], else adds a dot there.
List<AskodoxCountDot> askodoxCountTap(List<AskodoxCountDot> dots, int x, int y, {int reach = 30}) {
  var best = -1;
  var bestD = reach * reach + 1;
  for (var i = 0; i < dots.length; i++) {
    final dx = dots[i].x - x, dy = dots[i].y - y;
    final d = dx * dx + dy * dy;
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  if (best >= 0) return [...dots]..removeAt(best);
  return [...dots, AskodoxCountDot(x.clamp(0, 1000), y.clamp(0, 1000))];
}

/// Against an expected number (a self-shopping list, the stock book): '' when none is expected.
String askodoxCountCompare(int counted, int? expected, bool te) {
  if (expected == null) return '';
  if (counted == expected) return te ? 'సరిపోయింది ✓ ($expected)' : askodoxFill('Matches ✓ ({0})', [expected]);
  final diff = counted - expected;
  return te
      ? 'లిస్ట్‌లో $expected, ఫోటోలో $counted (${diff > 0 ? '+' : ''}$diff) -- ఒకసారి చూడండి'
      : askodoxFill('List says {0}, photo shows {1} ({2}{3}) -- please check', [expected, counted, diff > 0 ? '+' : '', diff]);
}

String askodoxCountSpoken(String what, int total, bool te) {
  final w = what.trim();
  return te ? 'మొత్తం $total${w.isEmpty ? '' : ' $w'}' : askodoxFill('Total {0}{1}', [total, w.isEmpty ? '' : ' $w']);
}

String askodoxCountShareText(String what, List<int> perPhoto, bool te) {
  final total = perPhoto.fold<int>(0, (a, b) => a + b);
  final head = askodoxWords(te, 'ఫోటో లెక్క', 'Photo count');
  final lines = [
    '$head${what.trim().isEmpty ? '' : ': ${what.trim()}'}',
    for (var i = 0; i < perPhoto.length; i++) te ? 'ఫోటో ${i + 1}: ${perPhoto[i]}' : askodoxFill('Photo {0}: {1}', [i + 1, perPhoto[i]]),
    te ? 'మొత్తం: $total' : askodoxFill('Total: {0}', [total]),
    'ASKODOX',
  ];
  return lines.join('\n');
}
