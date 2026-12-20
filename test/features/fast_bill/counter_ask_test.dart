import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/fast_bill/counter_ask.dart';

// Counter camera, the owner's card (design docs/designs/counter-camera, binding 15): the bottom bar's words answer the
// card, and the bill lines are only ready once every question is answered.

void main() {
  // owner 2026-12-20: no ఆపు
  test('అవును / సరిచెయ్యి / కాదు from the bottom bar', () {
    expect(askodoxCounterWord('అవును'), 'yes');
    expect(askodoxCounterWord('Yes.'), 'yes');
    expect(askodoxCounterWord('ok'), 'yes');
    expect(askodoxCounterWord('కాదు'), 'no');
    expect(askodoxCounterWord('vaddu'), 'no');
    expect(askodoxCounterWord('ఆపు'), 'no'); // heard-word: still heard, it means కాదు
    expect(askodoxCounterWord('సరిచెయ్యి'), 'edit');
    expect(askodoxCounterWord('మార్చు'), 'edit');
    expect(askodoxCounterWord('Change.'), 'edit');
    expect(askodoxCounterWord('बदलें'), 'edit');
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

  test('board 11: the pieces on the card, to set beside the moving count (weighed goods: none)', () {
    final two = {
      'lines': [
        {'product_id': 'tea', 'qty_milli': 2000, 'unit': 'pcs'}
      ],
      'questions': [
        {'kind': 'which', 'count': 1, 'options': const []}
      ],
    };
    expect(askodoxCounterPieces(two, {}, {}), 3);
    expect(askodoxCounterPieces({'lines': const [], 'questions': [{'kind': 'count', 'weigh': false}]}, {}, {}), isNull);
    expect(askodoxCounterPieces({'lines': const [], 'questions': [{'kind': 'count', 'weigh': false}]}, {}, {0: 4000}), 4);
    expect(askodoxCounterPieces(ask, {0: 'lime'}, {1: 500}), isNull);
  });

  test('board 12: a new thing is asked in plain words, with the guessed price', () {
    expect(askodoxCounterNewText({'name': 'Onion', 'unit': 'kg', 'guess_paise': 4000}, te: true),
        'ఇది Onion లాగా ఉంది. కిలో ₹40 అని గుర్తుంచుకోనా?');
    expect(askodoxCounterNewText({'name': 'chips', 'unit': 'pcs', 'guess_paise': null}, te: true),
        'కొత్త సరుకు: chips. ధర ఎంత?');
    expect(askodoxCounterNewText({'name': 'chips', 'unit': 'pcs', 'guess_paise': 2000}, te: false),
        'This looks like chips. Remember it at ₹20 each?');
  });
}
