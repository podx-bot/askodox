import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/money_home/money_home_pages.dart';
import 'package:podx/features/pos/domain/shop_forms.dart';
import 'package:podx/features/service_orders/domain/service_view.dart';

// Owner 2026-12-29: every inner page by the shop's Business Kit -- a chicken shop sells kilos and has no size charts.
Map<String, Object?> _shop(Map<String, Object?> forms) => {
      'my_role': 'owner',
      'kit': {'page_family': 'retail', 'flows': ['1'], 'tools': ['yield'], 'forms': forms},
    };

const _chicken = <String, Object?>{
  'units': ['kg', 'pack', 'pcs'],
  'ask': true,
  'exchange': false,
  'goods': true,
  'boxes': <Object?>[],
  'charts': <Object?>[],
  'packs': {
    'kg': [
      {'name': '500 g', 'factor_milli': 500, 'te': 'అర కేజీ'},
    ],
  },
  'steps': {
    'kg': [250, 500, 1000],
  },
  'example': {'te': 'చికెన్ కర్రీ కట్', 'en': 'Chicken curry cut'},
};

void main() {
  test('the shop\'s kit says units, packs, boxes; an older server says nothing', () {
    final forms = AskodoxShopForms.of(_shop(_chicken))!;
    expect(forms.units.first, 'kg');
    expect(forms.packs('kg').single, (name: '500 g', te: 'అర కేజీ', milli: 500));
    expect(forms.packs('l'), isEmpty);
    expect(forms.steps('kg'), [250, 500, 1000]);
    expect(forms.charts, isEmpty);
    expect(forms.shows('serial'), isFalse);
    expect(forms.example(true), 'చికెన్ కర్రీ కట్');
    expect(AskodoxShopForms.of({'kit': <String, Object?>{}}), isNull);
    expect(AskodoxShopForms.of(null), isNull);
  });

  test('units and quantities are said, never "pcs" to a Telugu reader', () {
    expect(askodoxUnitWord('pcs', true), 'పీస్');
    expect(askodoxQtyWord(250, 'kg', true), 'పావు కేజీ');
    expect(askodoxQtyWord(500, 'l', true), 'అర లీటర్');
    expect(askodoxQtyWord(3000, 'pcs', true), '3 పీస్');
    expect(askodoxQtyWord(2500, 'm', false), '2.5 metre');
    expect(askodoxSoldBy('kg', true), 'కేజీల్లో');
  });

  test('answers are shown in Telugu, the saved value stays', () {
    final cut = <String, Object?>{
      'options': ['Curry cut', 'Mince'],
      'option_words': {
        'Curry cut': {'te': 'కర్రీ కట్'},
        'Mince': {'te': 'ఖీమా'},
      },
    };
    expect(askodoxOptionWord(cut, 'Mince', true), 'ఖీమా');
    expect(askodoxValueWords(cut, 'Curry cut, Mince', true), 'కర్రీ కట్, ఖీమా');
    expect(askodoxValueWords(const {}, 'my own words', true), 'my own words');
  });

  test('a shop with no goods has no stock value, purchase orders or returns pages', () {
    Set<String> ids(Map<String, Object?> shop) => {for (final p in askodoxSellerPages('b1', shop)) p.id};
    expect(ids(_shop(_chicken)), containsAll(['s.expiry', 's.returns']));
    expect(ids(_shop({..._chicken, 'goods': false})).intersection({'s.expiry', 's.returns', 's.purchaseorders'}), isEmpty);
  });

  test('a measure said in Telugu is the same measure', () {
    expect(askodoxParseMeasures('నడుము 30\nchest 36'), {'waist': 30.0, 'chest': 36.0});
    expect(askodoxParseMeasureNames('ఛాతీ, length'), ['chest', 'length']);
  });
}
