import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/business/presentation/biz_hub.dart';
import 'package:podx/features/hospital/hospital_logic.dart';
import 'package:podx/features/money_home/money_home_pages.dart';

// Owner 2026-12-01: Hospital Kit -- the doctor decides medicine, dose and time; ASKODOX records and reminds.
void main() {
  test('a prescription line keeps the doctor\'s times, and "only when needed" has none', () {
    final line = askodoxHkLine(medicine: ' Pantop 40 ', dose: '1 tab', times: '08:00', food: 'before', days: 5);
    expect(line['medicine'], 'Pantop 40');
    expect(line['times'], '08:00');
    expect(askodoxHkLineReady(line), isTrue);
    final prn = askodoxHkLine(medicine: 'Paracetamol 500', times: '09:00', whenNeeded: true, days: 0);
    expect(prn['times'], '');
    expect(prn['days'], 1);
    expect(askodoxHkLineReady(prn), isTrue);
    expect(askodoxHkLineReady(askodoxHkLine(medicine: 'X', times: 'morning')), isFalse);
    expect(askodoxHkLine(medicine: 'X', food: 'with milk')['food'], 'any');
  });

  test('stock words come from the shop book and token lines read in both languages', () {
    expect(askodoxHkStockLabel({'state': 'in_stock'}, false), 'In stock');
    expect(askodoxHkStockLabel({'state': 'out'}, true), 'షాప్‌లో లేదు');
    expect(askodoxHkStockLabel(null, false), 'Stock not tracked');
    expect(askodoxHkTokenLine(7, 3, 24, false), 'Token #7 · 3 ahead · ~24 min');
  });

  test('hospital pages open their routes', () {
    expect(askodoxBizRoute('h1', 'orders.op'), '/biz/h1/op');
    expect(askodoxBodyViewUrl(false), 'https://admin.askodox.com/body-view?lang=en');
    expect(askodoxBizRoute('h1', 'orders.kiosk'), '/biz/h1/op/kiosk');
    expect(askodoxBizRoute('h1', 'orders.pharmacy'), '/biz/h1/pharmacy');
    expect(askodoxBuyerPages.any((p) => p.id == 'b.health' && p.route == '/me/health-history'), isTrue);
  });
}
