import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/fast_bill/money_said.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fast_bill_test.dart' show FastBillTestApi;

/// Owner 2026-12-17: "when cash is received it must say cash received, and online the same".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    AskodoxFastBillDesk.resetForTests();
    SharedPreferences.setMockInitialValues({});
  });

  AskodoxFastBill bill({AskodoxJson? order}) => AskodoxFastBill(
      lines: const [AskodoxFastLine(id: 'tea', name: 'Tea', qtyMilli: 2000, pricePaise: 1000)], summary: '2 tea', order: order);

  test('the line says the amount and the way, and never claims online money came', () {
    expect(askodoxMoneySaidLine(1500, cash: true, language: 'te'), '15 రూపాయలు క్యాష్ వచ్చింది');
    expect(askodoxMoneySaidLine(1550, cash: true, language: 'en'), 'Cash received, 15.50 rupees');
    expect(askodoxMoneySaidLine(3000, cash: false, language: 'te'), 'ఆన్‌లైన్ పేమెంట్, 30 రూపాయలు');
    expect(askodoxMoneySaidLine(3000, cash: true, language: 'xx'), 'Cash received, 30 rupees', reason: 'an unknown language = English');
    for (final l in ['te', 'hi', 'ta', 'kn', 'ml', 'mr', 'bn', 'gu', 'pa', 'or', 'ur', 'en']) {
      expect(askodoxMoneySaidLine(700, cash: true, language: l), contains('7'), reason: l);
      expect(askodoxMoneySaidLine(700, cash: false, language: l), contains('7'), reason: l);
    }
  });

  test('what was taken: cash, UPI, both, or nothing yet', () {
    expect(bill().taken, (2000, 0));
    expect(bill(order: {'kind': 'takeaway', 'pay': 'cash'}).taken, (2000, 0));
    expect(bill(order: {'kind': 'delivery', 'pay': 'upi'}).taken, (0, 2000));
    expect(bill(order: {'kind': 'delivery', 'pay': ''}).taken, (0, 0), reason: 'collected at the door later');
    expect(
        bill(order: {
          'kind': 'takeaway',
          'payments': [
            {'method': 'cash', 'amount_paise': 500},
            {'method': 'upi', 'amount_paise': 1500},
          ],
        }).taken,
        (500, 1500));
  });

  test('the bank message of the same money was just heard: not said again', () {
    const now = 1000000000;
    final heard = [
      {'direction': 'in', 'amount_paise': 3000, 'at_ms': now - 20000}
    ];
    expect(askodoxAlreadyHeard(heard, 3000, now), isTrue);
    expect(askodoxAlreadyHeard(heard, 3100, now), isFalse);
    expect(askodoxAlreadyHeard(heard, 3000, now + 600000), isFalse, reason: 'an older payment of the same amount');
    expect(askodoxAlreadyHeard([{...heard.first, 'direction': 'out'}], 3000, now), isFalse);
  });

  test('a cash bill is said the moment it is tapped, an unpaid order is not', () async {
    final said = <(int, int)>[];
    final repo = AskodoxPosRepository(FastBillTestApi(), authToken: 't');
    final queue = AskodoxPosOfflineQueue(repo);
    final desk = AskodoxFastBillDesk(() => repo, () => queue, 'b1',
        said: ({int cash = 0, int online = 0}) => said.add((cash, online)));
    desk.make(bill());
    expect(said, [(2000, 0)]);
    desk.takeBack();
    desk.make(bill(order: {'kind': 'takeaway'}));
    expect(said.last, (0, 0), reason: 'nothing taken = nothing to say');
    desk.takeBack();
    desk.dispose();
  });
}
