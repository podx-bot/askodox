import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/fast_bill/counter_ask.dart';

// Counter camera, the owner's card (design docs/designs/counter-camera, binding 15): the bottom bar's words answer the
// card, and the bill lines are only ready once every question is answered.

void main() {
  test('అవును / కాదు / ఆపు from the bottom bar', () {
    expect(askodoxCounterWord('అవును'), 'yes');
    expect(askodoxCounterWord('Yes.'), 'yes');
    expect(askodoxCounterWord('ok'), 'yes');
    expect(askodoxCounterWord('కాదు'), 'no');
    expect(askodoxCounterWord('vaddu'), 'no');
    expect(askodoxCounterWord('ఆపు'), 'stop');
    expect(askodoxCounterWord('2 tea cash'), isNull);
    expect(askodoxCounterWord('అవును రెండు టీ'), isNull);
  });

  final ask = {
    'lines': [
      {'product_id': 'tea', 'qty_milli': 2000}
    ],
    'questions': [
      {
        'kind': 'which',
        'count': 1,
        'options': [
          {'product_id': 'cola'},
          {'product_id': 'lime'}
        ]
      },
      {'kind': 'count', 'product_id': 'mutton', 'weigh': true},
    ],
  };

  test('lines wait for every question', () {
    expect(askodoxCounterLines(ask, {}, {}), isNull);
    expect(askodoxCounterLines(ask, {0: 'lime'}, {}), isNull);
    expect(askodoxCounterLines(ask, {0: 'lime'}, {1: 500}), [
      {'product_id': 'tea', 'qty_milli': 2000},
      {'product_id': 'lime', 'qty_milli': 1000},
      {'product_id': 'mutton', 'qty_milli': 500},
    ]);
  });

  test('a camera-sure bill needs nothing more', () {
    expect(askodoxCounterLines({'lines': ask['lines'], 'questions': const []}, {}, {}), [
      {'product_id': 'tea', 'qty_milli': 2000}
    ]);
  });

  test('quick amounts: pieces, or kg for weighed goods', () {
    expect(askodoxCounterQuickQty(false).first, 1000);
    expect(askodoxCounterQuickQty(true).first, 250);
  });
}
