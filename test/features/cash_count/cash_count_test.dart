import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/cash_count/cash_count_logic.dart';

void main() {
  const note500 = AskodoxCashLine(kind: 'note', value: 500, count: 3);
  const note100 = AskodoxCashLine(kind: 'note', value: 100, count: 1);
  const coin10 = AskodoxCashLine(kind: 'coin', value: 10, count: 2);

  test('server lines: unknown values dropped, notes first, big first', () {
    final lines = askodoxCashLinesFrom([
      {'kind': 'coin', 'value': 10, 'count': 2},
      {'kind': 'note', 'value': 100, 'count': 1},
      {'kind': 'note', 'value': 500, 'count': 3},
      {'kind': 'note', 'value': 300, 'count': 9},
      {'kind': 'gold', 'value': 10, 'count': 1},
    ]);
    expect([for (final l in lines) '${l.kind}${l.value}x${l.count}'], ['note500x3', 'note100x1', 'coin10x2']);
    expect(askodoxCashTotalPaise(lines), 162000);
    expect(askodoxCashPieces(lines), 6);
  });

  test('a second photo is added; - / + and 0 removes', () {
    final merged = askodoxCashMerge([note500, coin10], [const AskodoxCashLine(kind: 'note', value: 500, count: 2), note100]);
    expect(merged.first.count, 5);
    expect(askodoxCashTotalPaise(merged), 262000);
    final fewer = askodoxCashSet(merged, 'coin', 10, 0);
    expect(fewer.any((l) => l.kind == 'coin'), isFalse);
    final added = askodoxCashSet(fewer, 'coin', 5, 4);
    expect(added.last.value, 5);
  });

  test('rupees with Indian grouping', () {
    expect(askodoxCashRupees(0), '₹0');
    expect(askodoxCashRupees(185000), '₹1,850');
    expect(askodoxCashRupees(10000000), '₹1,00,000');
    expect(askodoxCashRupees(123456789), '₹12,34,567.89');
  });

  test('slip text, spoken line, honest hints, saved slips round trip', () {
    final at = DateTime(2026, 12, 1, 21, 5);
    final slip = askodoxCashSlipText([note500, coin10], false, at);
    expect(slip, contains('Cash count · 01-12-2026 21:05'));
    expect(slip, contains('₹500 × 3 = ₹1,500'));
    expect(slip, contains('₹10 coin × 2 = ₹20'));
    expect(slip, contains('Total (5 pieces): ₹1,520'));
    expect(askodoxCashSpoken([note500], true), 'మొత్తం 1500 రూపాయలు, 3 పీసులు.');
    for (final code in ['not_money', 'stacked', 'unclear', 'odd']) {
      expect(askodoxCashHintText(code, false), isNotEmpty);
      expect(askodoxCashHintText(code, false).toLowerCase(), isNot(contains('is fake')));
    }
    expect(askodoxCashHintText('other', true), '');
    final saved = [AskodoxCashSlip(id: 'c1', at: at.toIso8601String(), lines: [note500, coin10])];
    final back = askodoxCashDecode(askodoxCashEncode(saved));
    expect(back.single.id, 'c1');
    expect(askodoxCashTotalPaise(back.single.lines), 152000);
    expect(askodoxCashDecode('not json'), isEmpty);
  });
}
