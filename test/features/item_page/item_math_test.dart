import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/item_page/item_math.dart';

import '../../look/order_demo.dart';

void main() {
  final biryani = <String, Object?>{'id': 'm3', 'name': 'Biryani', 'unit': 'plate', 'price_paise': 18000, 'choices': orderDemoChoices};
  final chicken = <String, Object?>{
    'id': 'c1', 'name': 'Chicken', 'unit': 'kg', 'price_paise': 24000, 'amounts': [0.5, 1, 2],
    'choices': [
      {
        'id': 'cut', 'name': 'Cut', 'many': false,
        'options': [
          {'id': 'curry', 'name': 'Curry cut', 'add_paise': 0},
          {'id': 'boneless', 'name': 'Boneless', 'add_paise': 6000},
        ],
      },
      {
        'id': 'extra', 'name': 'Extras', 'many': true,
        'options': [
          {'id': 'masala', 'name': 'Masala packet', 'add_paise': 2000},
        ],
      },
    ],
  };

  test('a line is an item, or one way of it', () {
    expect(askodoxItemKey('m3', const []), 'm3');
    final key = askodoxItemKey('m3', ['size.full', 'extra.egg']);
    expect(askodoxKeyItem(key), 'm3');
    expect(askodoxKeyPicks(key), ['size.full', 'extra.egg']);
    expect(askodoxKeyPicks('m3'), isEmpty);
  });

  test('the money follows the server: a size goes with the quantity, an extra of goods by weight is taken once', () {
    expect(askodoxLinePaise(biryani, ['size.single'], 2), 36000);
    expect(askodoxLinePaise(biryani, ['size.full', 'extra.egg'], 2), 2 * (18000 + 12000 + 1500));
    expect(askodoxLinePaise(chicken, ['cut.boneless', 'extra.masala'], 1.5), 36000 + 9000 + 2000);
    expect(askodoxLinePaise(chicken, ['cut.curry'], .5), 12000);
    expect(askodoxLinePaise(biryani, ['size.full'], 1, agreedPaise: 16000), 28000, reason: 'an agreed price is for the item, not its size');
    expect(askodoxLinePaise(biryani, ['size.gone'], 1), 18000);
  });

  test('the free answer is chosen first; a question whose answers all cost more waits', () {
    expect(askodoxFirstPicks(biryani), ['size.single']);
    expect(askodoxOpenQuestion(biryani, const []), isNotNull);
    expect(askodoxOpenQuestion(biryani, const ['size.full']), isNull);
    expect(askodoxAsksOne(biryani), isTrue);
    expect(askodoxAsksOne(const {'choices': []}), isFalse);
    expect(askodoxAsksOne(null), isFalse);
  });

  test('half a kilo is half a kilo', () {
    expect([for (final q in [.5, 1.0, 1.5, 2.25, 3.0, 1.2]) askodoxHowMuch(q)], ['½', '1', '1½', '2¼', '3', '1.2']);
    expect(askodoxQtyStep(chicken), .5);
    expect(askodoxQtyStep(biryani), 1);
    expect(askodoxLineCount(chicken, 1.5), 1);
    expect(askodoxLineCount(biryani, 3), 3);
  });

  test("the shop's words in the reader's language, else as the shop wrote them", () {
    const egg = {'name': 'Egg', 'name_te': 'గుడ్డు', 'name_hi': 'अंडा'};
    expect([for (final l in ['te', 'hi', 'en', 'ta']) askodoxShopWord(egg, l)], ['గుడ్డు', 'अंडा', 'Egg', 'Egg']);
    expect(askodoxShopWord(const {'name': '', 'name_te': 'గుడ్డు'}, 'en'), 'గుడ్డు');
    expect(askodoxPickedWords(biryani, ['extra.egg', 'size.full'], 'en'), 'Full, Egg');
  });

  test('the AI is told only what stands on the page', () {
    final facts = askodoxItemFacts(biryani, shop: 'Test Hotel', price: '₹180', comes: '35 minutes').join(' ');
    expect(facts, contains('Full +Rs 120'));
    expect(facts, contains('35 minutes'));
    expect(facts, isNot(contains('Delivery charge')), reason: 'not known = not told');
  });
}
