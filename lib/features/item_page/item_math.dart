import '../pos/data/pos_repository.dart';
import '../pos/domain/shop_forms.dart' show askodoxUnitWord;

/// The sums and names of an item's page (owner 2026-12-31, docs/designs/item-page/). Pure, so they are tested without a screen;
/// the money follows `item_page.py` (the server alone bills).

/// One way of one item in an order: `id` alone, or `id~size.full,extra.egg`. Two ways of one item are two lines.
String askodoxItemKey(String id, Iterable<String> picks) => picks.isEmpty ? id : '$id~${picks.join(',')}';
String askodoxKeyItem(String key) => key.split('~').first;
List<String> askodoxKeyPicks(String key) {
  final at = key.indexOf('~');
  return at < 0 ? const [] : key.substring(at + 1).split(',');
}

List<AskodoxJson> askodoxItemGroups(AskodoxJson? item) => askodoxPosList(item?['choices']);
List<AskodoxJson> askodoxGroupAnswers(AskodoxJson group) => askodoxPosList(group['options']);

/// The words of the shop in the reader's language; what the shop wrote in one language only is shown as it is.
String askodoxShopWord(AskodoxJson of, String lang) {
  final own = lang == 'te' || lang == 'hi' ? '${of['name_$lang'] ?? ''}'.trim() : '';
  if (own.isNotEmpty) return own;
  final en = '${of['name'] ?? ''}'.trim();
  return en.isNotEmpty ? en : '${of['name_te'] ?? ''}'.trim();
}

/// Every answer of the item: (its key `group.answer`, the answer, many = any of them may be taken).
Iterable<(String, AskodoxJson, bool)> askodoxItemAnswers(AskodoxJson? item) sync* {
  for (final g in askodoxItemGroups(item)) {
    for (final o in askodoxGroupAnswers(g)) {
      yield ('${g['id']}.${o['id']}', o, g['many'] == true);
    }
  }
}

/// The chosen answers in the shop's order, those it still has.
List<(String, AskodoxJson, bool)> askodoxPickedAnswers(AskodoxJson? item, Iterable<String> picks) {
  final want = picks.toSet();
  return [for (final a in askodoxItemAnswers(item)) if (want.contains(a.$1)) a];
}

String askodoxPickedWords(AskodoxJson? item, Iterable<String> picks, String lang) =>
    [for (final a in askodoxPickedAnswers(item, picks)) askodoxShopWord(a.$2, lang)].join(', ');

const _byMeasure = {'kg', 'l', 'm', 'g', 'ml'};

/// A line's money: the item (an agreed price when there is one) and its priced answers. An extra of a thing sold by weight is
/// taken once, as the server bills it.
int askodoxLinePaise(AskodoxJson item, Iterable<String> picks, double qty, {int? agreedPaise}) {
  var sum = ((agreedPaise ?? askodoxPosInt(item['price_paise'])) * qty).round();
  final measured = _byMeasure.contains('${item['unit'] ?? ''}');
  for (final (_, o, many) in askodoxPickedAnswers(item, picks)) {
    final add = askodoxPosInt(o['add_paise']);
    if (add > 0) sum += many && measured ? add : (add * qty).round();
  }
  return sum;
}

/// What is chosen when the page opens: the first answer of a "one of these" question that costs nothing more (the item's own
/// price is its smallest size). A question whose every answer costs more waits for the person.
List<String> askodoxFirstPicks(AskodoxJson item) => [
      for (final g in askodoxItemGroups(item))
        if (g['many'] != true)
          for (final o in askodoxGroupAnswers(g).where((o) => askodoxPosInt(o['add_paise']) == 0).take(1)) '${g['id']}.${o['id']}',
    ];

/// The question still without an answer, or null.
AskodoxJson? askodoxOpenQuestion(AskodoxJson item, Iterable<String> picks) {
  for (final g in askodoxItemGroups(item)) {
    if (g['many'] == true) continue;
    if (!askodoxGroupAnswers(g).any((o) => picks.contains('${g['id']}.${o['id']}'))) return g;
  }
  return null;
}

bool askodoxAsksOne(AskodoxJson? item) => askodoxItemGroups(item).any((g) => g['many'] != true);

/// ½, 1, 1½, 2.25 (never a rounded 2 for one and a half kilos).
String askodoxHowMuch(double q) {
  final whole = q.floor();
  final rest = q - whole;
  final half = (rest - .5).abs() < .001, quarter = (rest - .25).abs() < .001, more = (rest - .75).abs() < .001;
  if (!half && !quarter && !more) return q == q.roundToDouble() ? '${q.round()}' : '${double.parse(q.toStringAsFixed(3))}';
  return '${whole == 0 ? '' : whole}${half ? '½' : quarter ? '¼' : '¾'}';
}

/// One more / one less of it: half a kilo or litre at a time, one of everything else.
double askodoxQtyStep(AskodoxJson item) {
  final unit = '${item['unit'] ?? ''}';
  return askodoxItemAmounts(item).contains(.5) && (unit == 'kg' || unit == 'l') ? .5 : 1;
}

/// How much of it people usually ask for (half, one, two kilos): the server's own list, empty for things that are counted.
List<double> askodoxItemAmounts(AskodoxJson item) {
  final raw = item['amounts'];
  return [for (final a in raw is List ? raw : const []) if (a is num) a.toDouble()];
}

/// How many THINGS are chosen: two teas are two, one and a half kilos of chicken is one.
int askodoxLineCount(AskodoxJson? item, double qty) => _byMeasure.contains('${item?['unit'] ?? ''}') || qty != qty.roundToDouble() ? 1 : qty.round();

/// What the page tells the AI that answers on it: only what stands there.
List<String> askodoxItemFacts(AskodoxJson item, {required String shop, required String price, String comes = '', String fee = ''}) => [
      'The buyer looks at ONE item of the shop "$shop": ${item['name'] ?? ''}${'${item['name_te'] ?? ''}'.isEmpty ? '' : ' (${item['name_te']})'}.'
          ' Price $price for one ${item['unit'] ?? 'piece'}.',
      if ('${item['about'] ?? ''}'.isNotEmpty) 'The shop says about it: ${item['about']}',
      if ('${item['food_type'] ?? ''}'.isNotEmpty) 'It is ${item['food_type'] == 'veg' ? 'vegetarian' : 'non-vegetarian'}.',
      for (final g in askodoxItemGroups(item))
        '${g['name']} (${g['many'] == true ? 'any of these' : 'one of these'}): '
            '${askodoxGroupAnswers(g).map((o) => '${o['name']}${askodoxPosInt(o['add_paise']) > 0 ? ' +Rs ${askodoxPosInt(o['add_paise']) / 100}' : ''}').join(', ')}.',
      if (comes.isNotEmpty) 'It comes: $comes.',
      if (fee.isNotEmpty) 'Delivery charge: $fee.',
      'Answer only from this and general knowledge about such a thing; what the shop has not said here is "ask the shop". '
          'The buyer chooses and adds it to the order with the button on this page.',
    ];

String askodoxPerUnit(String price, String unit, bool te) => '$price / ${askodoxUnitWord(unit, te)}';
