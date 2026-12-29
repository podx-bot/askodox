import 'dart:convert';
import 'dart:io';

import 'package:podx/features/camera_live/live_sum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final all = jsonDecode(File('test/fixtures/spoken_sums.json').readAsStringSync()) as Map;
  Map<String, double> names(Map row) => {for (final k in ['x', 'n', 'total']) if (row[k] is num) k: (row[k] as num).toDouble()};

  test('the sums are the server\'s, one by one', () {
    for (final row in all['sums'] as List) {
      expect(askodoxLiveWorked('${row['f']}', names(row as Map)), (row['v'] as num?)?.toDouble(), reason: '${row['f']}');
    }
    for (final row in all['compares'] as List) {
      expect(askodoxLiveHolds('${row['f']}', names(row as Map)), row['v'], reason: '${row['f']}');
    }
  });

  test('how it is shown and said', () {
    const rs = AskodoxLiveCalc(f: 'x*240', show: '₹{v}', te: '{v} రూపాయలు', en: '{v} rupees', adds: true);
    expect((rs.shown(444), rs.shown(327.6)), ('₹444', '₹327.60'));
    expect((rs.said(444, true), rs.said(327.6, true), rs.said(327.6, false)), ('444 రూపాయలు', '327 రూపాయల 60 పైసలు', '327 rupees 60 paise'));
    expect(const AskodoxLiveCalc(f: 'x-350/1000', te: '{v} కిలోలు').said(1.5, true), '1.50 కిలోలు');
    expect(rs.plain(false), 'weight × 240');
    expect(const AskodoxLiveCalc(onlyIf: 'x>2').plain(false), 'told only when weight > 2');
    expect(const AskodoxLiveCalc(f: 'n*10').plain(false), 'times × 10');
  });

  test('what the server sent is checked once more: no sum, no work with it', () {
    expect(AskodoxLiveCalc.from(const {'f': 'x*240', 'show': '₹{v}'})!.same(AskodoxLiveCalc.from(const {'f': 'x*240', 'show': '₹{v}', 'only_if': ''})), isTrue);
    for (final bad in [null, 'x', const {'f': 'x*rate'}, const {'f': '', 'only_if': ''}, const {'f': 'x', 'only_if': 'x is 2'}]) {
      expect(AskodoxLiveCalc.from(bad), isNull, reason: '$bad');
    }
    expect((const AskodoxLiveCalc(f: 'total*240').each, const AskodoxLiveCalc(f: 'x*240').each), (false, true));
  });
}
