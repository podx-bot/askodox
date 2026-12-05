import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/bargain/bargain.dart';

void main() {
  test('an agreed price covers only its item quantity and only while agreed (owner 2026-12-05)', () {
    final deal = {'status': 'accepted', 'qty': 2, 'deal_paise': 5700};
    expect(askodoxDealPrice(deal, 2), 5700);
    expect(askodoxDealPrice(deal, 3), isNull);
    expect(askodoxDealPrice({...deal, 'status': 'used'}, 1), isNull);
    expect(askodoxDealPrice(null, 1), isNull);
  });

  test('status words', () {
    expect(askodoxBargainWord('countered', true), contains('ధర'));
    expect(askodoxBargainWord('accepted', false), 'Agreed ✓');
  });
}
