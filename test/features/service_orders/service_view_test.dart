import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/service_orders/domain/service_view.dart';

void main() {
  test('every service kind has both words; an unknown kind reads as other work', () {
    expect(askodoxServiceKinds.length, 10);
    for (final k in askodoxServiceKinds.keys) {
      expect(askodoxServiceKindName(k, true), isNotEmpty);
      expect(askodoxServiceKindName(k, false), isNotEmpty);
    }
    expect(askodoxServiceKindName('nope', false), 'Other work');
  });

  test('status words and who may stop the work', () {
    expect(askodoxServiceStatus('quoted', true), contains('ధర వచ్చింది'));
    expect(askodoxServiceStatus('drop', false), 'On the way to you');
    expect(askodoxServiceStatus('odd', false), 'odd');
    expect(askodoxServiceCanCancel('pickup'), isTrue);
    expect(askodoxServiceCanCancel('working'), isFalse);
    expect(askodoxServiceWhens.keys, contains('tomorrow_evening'));
  });

  test('measurements typed one per line (or with commas) are read; bad lines are skipped', () {
    expect(askodoxParseMeasures('Chest 36\nwaist: 30.5\nnothing\nlength=27'), {'chest': 36.0, 'waist': 30.5, 'length': 27.0});
    expect(askodoxParseMeasures('chest 900, waist 0'), isEmpty);
  });

  test('size chart rows follow the measure order; a repeated size keeps the first', () {
    final measures = askodoxParseMeasureNames('Chest, length, chest');
    expect(measures, ['chest', 'length']);
    final rows = askodoxParseChartRows('S 38 27\nM 40 28\ns 99 99\nXL\nL 42', measures);
    expect(rows.map((r) => r['size']), ['S', 'M', 'L']);
    expect(rows.first['values'], {'chest': 38.0, 'length': 27.0});
    expect(rows.last['values'], {'chest': 42.0});
  });

  test('rupees and the exchange range words', () {
    expect(askodoxRupeesText(459000), '₹4590');
    expect(askodoxRupeesText(1050), '₹10.50');
    expect(askodoxExchangeRange(459000, 540000, false), contains('₹4590 – ₹5400'));
    expect(askodoxExchangeRange(0, 0, true), 'షాపు ధర చెబుతుంది.');
    expect(askodoxExchangeStatus('accepted', false), contains('take it to the shop'));
  });
}
