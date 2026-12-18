import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/automations/shop_automations_screen.dart';

void main() {
  test('quantities read like a person writes them', () {
    expect(askodoxQtyText(6000), '6');
    expect(askodoxQtyText(2500), '2.5');
    expect(askodoxQtyText(1250), '1.25');
    expect(askodoxQtyText(null), '0');
  });

  test('a win-back message is only ever a WhatsApp link the owner opens', () {
    expect(askodoxWinbackLink('+91 93000-02001', 'నమస్తే!').toString(),
        'https://wa.me/919300002001?text=${Uri.encodeComponent('నమస్తే!')}');
    expect(askodoxWinbackLink('12345', 'x'), isNull);
  });

  test('an order line says when the shelf runs out, from the shop\'s own sales', () {
    expect(
        askodoxStockLineText(
            {'name': 'Sugar', 'unit': 'kg', 'stock_milli': 4000, 'qty_milli': 24000, 'days_left': 2}, true),
        'Sugar: ఉన్నది 4 kg · 2 రోజుల్లో అయిపోతుంది · ఆర్డర్ 24 kg');
    expect(askodoxStockLineText({'name': 'Rice', 'unit': 'pcs', 'stock_milli': 0, 'qty_milli': 6000, 'days_left': 0}, false),
        'Rice: have 0 pcs · ran out · order 6 pcs');
    expect(askodoxStockLineText({'name': 'Salt', 'unit': 'pcs', 'stock_milli': 2000, 'qty_milli': 2000}, false),
        'Salt: have 2 pcs · order 2 pcs', reason: 'a low mark with no sales speed says no day');
  });

  test('fast and slow movers read plainly', () {
    expect(askodoxFastText({'name': 'Milk', 'unit': 'pcs', 'per_day_milli': 12000, 'days_left': 3}, true),
        'Milk: రోజుకు 12 pcs · 3 రోజులకు సరిపోతుంది');
    expect(askodoxSlowText({'name': 'Soap', 'unit': 'pcs', 'stock_milli': 40000, 'value_paise': 160000}, 28, true),
        'Soap: 28 రోజులుగా ఒక్కటీ అమ్ముడుపోలేదు. 40 pcs ఉన్నాయి (₹1600). ధర తగ్గించి ఆఫర్ పెట్టొచ్చు.');
  });
}
