import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/money_home/side_now.dart';

// Owner 2026-12-04: ASKODOX itself guesses the pages needed now; the person's own layout below never changes.
void main() {
  const seller = ['s.bill', 's.orders', 's.voice', 's.dues', 's.day', 's.sales', 's.stock', 's.cashbook', 's.menu'];

  test('most opened pages come first, for that shop only', () {
    final ids = askodoxSideNowIds(
        available: seller,
        uses: {'money:A:s.menu': 7, 'money:A:s.stock': 3, 'money:B:s.day': 9},
        scope: 'A',
        seller: true,
        hour: 13);
    expect(ids, ['s.menu', 's.stock', 's.bill', 's.orders']);
  });

  test('evening = close the day, morning = start it', () {
    expect(askodoxSideNowIds(available: seller, uses: const {}, scope: 'A', seller: true, hour: 20).first, 's.day');
    expect(askodoxSideNowIds(available: seller, uses: const {}, scope: 'A', seller: true, hour: 8).first, 's.stock');
  });

  test('only pages this side has; never more than four', () {
    final ids = askodoxSideNowIds(available: const ['b.voice', 'b.qr'], uses: const {}, scope: 'me', seller: false, hour: 10);
    expect(ids, ['b.voice', 'b.qr']);
    expect(askodoxSideNowIds(available: seller, uses: const {}, scope: 'A', seller: true, hour: 13).length, 4);
  });
}
