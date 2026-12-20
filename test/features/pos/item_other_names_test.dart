import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/fast_bill/fast_bill_logic.dart';
import 'package:podx/features/pos/domain/pos_commands.dart';

// Owner 2026-12-20, test tea shop: "2 ఛాయ్" said "ఛాయ్ అర్థం కాలేదు". Chai = tea; every region / language says
// an item its own way (ఉల్లిపాయలు / ఉల్లిగడ్డలు / pyaz = onion, ఆలు / బంగాళదుంపలు / aloo = potato).
// Design: docs/designs/item-other-names/ section 7. `maybe` = AI / other shops (offered), `aliases` = this shop taught.

AskodoxPosItemRef _item(String id, String name, {String te = '', String unit = 'pcs', List<Object?> aliases = const [], List<Object?> maybe = const []}) =>
    AskodoxPosItemRef.fromJson({'id': id, 'name': name, 'name_te': te, 'unit': unit, 'aliases': aliases, 'maybe': maybe});

final _ai = [
  _item('tea', 'Tea', te: 'టీ', maybe: ['ఛాయ్', 'చాయ్', 'chai', 'chay', 'चाय', 'ಚಹಾ', 'சாயா', 'ചായ', 'চা']),
  _item('cof', 'Coffee', maybe: ['కాఫీ', 'kaapi', 'काफी', 'காபி']),
  _item('oni', 'Onion', unit: 'kg', maybe: ['ఉల్లిపాయలు', 'ఉల్లిగడ్డలు', 'పెద్ద ఉల్లిపాయలు', 'pyaz', 'प्याज', 'vengayam', 'kanda']),
  _item('pot', 'Potato', unit: 'kg', maybe: ['ఆలు', 'ఆలుగడ్డలు', 'బంగాళదుంపలు', 'aloo', 'आलू', 'urulaikizhangu', 'batata']),
];

final _taught = [
  _item('tea', 'Tea', te: 'టీ', aliases: ['ఛాయ్', 'chai', 'चाय']),
  _item('oni', 'Onion', unit: 'kg', aliases: ['ఉల్లిగడ్డలు', 'pyaz']),
  _item('pot', 'Potato', unit: 'kg', aliases: ['ఆలుగడ్డలు', 'బంగాళదుంపలు', 'aloo']),
];

void main() {
  test('owner case: "2 ఛాయ్" with only the AI names = Tea is OFFERED ("టీ నా?"), never "not understood"', () {
    final c = askodoxParsePosCommand('2 ఛాయ్', _ai);
    expect(c.item, isNull);
    expect([for (final x in c.candidates) x.id], ['tea']);
    final heard = askodoxHearBill('2 ఛాయ్', _ai);
    expect(heard.understood, isTrue);
    expect(heard.ready, isFalse); // an AI name never makes a bill alone
  });

  test('every language / region offers the same item', () {
    for (final said in ['రెండు చాయ్', '2 chai', 'दो चाय', '1 ಚಹಾ', '1 kg ఉల్లిగడ్డలు', '1 kg పెద్ద ఉల్లిపాయలు', '1 kg pyaz',
        '2 kg ఆలుగడ్డలు', '2 kg బంగాళదుంపలు', '2 kg aloo', '1 kaapi']) {
      final c = askodoxParsePosCommand(said, _ai);
      expect(c.item, isNull, reason: said);
      expect(c.candidates, hasLength(1), reason: said);
    }
  });

  test('once the shop taught the word it is found at once, with the count, and "cash" is a one-word bill', () {
    final tea = askodoxParsePosCommand('2 ఛాయ్', _taught);
    expect((tea.item?.id, tea.qtyMilli), ('tea', 2000));
    expect(askodoxParsePosCommand('दो चाय', _taught).item?.id, 'tea');
    expect(askodoxParsePosCommand('1 kg ఉల్లిగడ్డలు', _taught).item?.id, 'oni');
    expect(askodoxParsePosCommand('2 kg బంగాళదుంపలు', _taught).item?.id, 'pot');
    final bill = askodoxHearBill('2 ఛాయ్ cash', _taught);
    expect(bill.ready, isTrue);
    expect([for (final l in bill.lines) (l.item.id, l.qtyMilli)], [('tea', 2000)]);
    expect(bill.unknown, isEmpty);
  });

  test('a word nothing fits but said like an order opens the card (asked), a stray word does not', () {
    final none = [_item('tea', 'Tea', te: 'టీ')];
    final heard = askodoxHearBill('2 ఛాయ్', none);
    expect(heard.understood, isFalse);
    expect(heard.looksLikeOrder, isTrue);
    expect(heard.doubts.single.ask, isTrue);
    expect(askodoxHearBill('హలో', none).looksLikeOrder, isFalse);
  });

  test('an AI name shared by two items offers both; the own name still wins', () {
    final menu = [
      _item('ct', 'Masala Tea', maybe: ['chai']),
      _item('gt', 'Ginger Tea', maybe: ['chai']),
      _item('tea', 'Tea'),
    ];
    expect(askodoxParsePosCommand('1 chai', menu).candidates, hasLength(2));
    expect(askodoxParsePosCommand('1 ginger tea', menu).item?.id, 'gt');
  });

  test('count, unit, pay and "no" words are never kept as another name', () {
    final i = _item('x', 'Tea', te: 'టీ', aliases: ['cash', '2', 'kg', 'రెండు', 'no', 'టీ', 'Tea', 'chai', 'a', 'chai'], maybe: ['upi', 'బాకీ']);
    expect(i.aliases, ['chai']);
    expect(i.maybe, isEmpty);
  });

  test('a word is learned only when no own name fits it', () {
    final menu = [_item('cb', 'Chicken Biryani'), _item('mb', 'Mutton Biryani'), _item('tea', 'Tea')];
    expect(askodoxIsNewName('ఛాయ్', menu), isTrue);
    expect(askodoxIsNewName('biryani', menu), isFalse); // a tie of own names: keep asking which
    expect(askodoxIsNewName('one two three four five', menu), isFalse);
    expect(menu[2].withAlias('ఛాయ్').aliases, ['ఛాయ్']);
  });

  test('no other names from the server = exactly the old behaviour', () {
    final menu = [_item('tea', 'Tea', te: 'టీ')];
    expect(askodoxParsePosCommand('రెండు టీ', menu).item?.id, 'tea');
    expect(askodoxParsePosCommand('2 ఛాయ్', menu).candidates, isEmpty);
  });
}
