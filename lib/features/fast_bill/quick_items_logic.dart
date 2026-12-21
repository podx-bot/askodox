import '../pos/domain/pos_commands.dart';
import 'fast_bill_logic.dart';

/// Items by voice, at once (owner 2026-12-16: "say the names and they are added, say change and it is changed -- every
/// feature as fast as the bill"). Pure rules of the menu page: "tea 12" / "samosa is over today". Rates are read by the
/// shop's own menu reader on the server (no AI when every item has its rate); this decides what is clear enough to be
/// saved by itself, with 5 seconds to take it back.

const _orderWords = {
  'చేయి', 'చెయ్', 'చేయండి', 'చెయ్యి', 'మార్చు', 'మార్చండి', 'మార్చి', 'పెట్టు', 'పెట్టండి', 'చేర్చు', 'చేర్చండి', 'రేటు', 'రేట్', 'ధర', 'ఐటమ్', 'ఐటమ్స్', 'కొత్త',
  'add', 'change', 'make', 'set', 'price', 'rate', 'to', 'item', 'items', 'new', 'is', 'the', 'please', 'जोड़ो', 'बदलो', 'करो', 'रेट', 'दाम',
};
const _outWords = {'లేదు', 'లేవు', 'అయిపోయింది', 'అయిపోయాయి', 'over', 'finished', 'out', 'खत्म', 'नहीं', 'இல்லை', 'ಇಲ್ಲ'};
const _backWords = {'ఉంది', 'ఉన్నాయి', 'వచ్చింది', 'వచ్చాయి', 'back', 'available', 'है', 'आया'};
const _dayWords = {'ఈరోజు', 'ఈ', 'రోజు', 'ఇవాళ', 'మళ్ళీ', 'మళ్లీ', 'today', 'for', 'of', 'stock', 'is', 'are', 'the', 'now', 'again', 'आज', 'स्टॉक', 'స్టాక్'};

List<String> _split(String s) => s.toLowerCase().replaceAll(RegExp('[,;।.!]'), ' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// "samosa and tea are over today" -> those items off for today; "back" -> on again. Null = not such a sentence, or any
/// word of it is not explained.
({List<AskodoxPosItemRef> items, bool available})? askodoxHearStock(String said, List<AskodoxPosItemRef> menu) {
  if (askodoxFastIsQuestion(said) || RegExp(r'[0-9౦-౯०-९]').hasMatch(said)) return null;
  final words = _split(said);
  final out = words.any(_outWords.contains);
  final back = words.any(_backWords.contains);
  if (out == back) return null;
  final rest = [for (final w in said.toLowerCase().split(RegExp(r'\s+'))) if (!_outWords.contains(w) && !_backWords.contains(w) && !_dayWords.contains(w)) w].join(' ');
  final items = <AskodoxPosItemRef>[];
  for (final p in askodoxParsePosOrder(rest, menu)) {
    final item = p.command.item;
    if (item == null || askodoxUnexplainedWords(p.command.query, item).isNotEmpty) return null;
    if (!items.any((i) => i.id == item.id)) items.add(item);
  }
  return items.isEmpty ? null : (items: items, available: back);
}

/// The sentence holds rates to read ("tea 10, coffee 15").
bool askodoxHasRates(String said) => !askodoxFastIsQuestion(said) && RegExp(r'[0-9౦-౯०-९]').hasMatch(said) && RegExp(r'[^\s0-9.,₹]{2,}').hasMatch(said);

/// What goes to the menu reader: without "change", "rate", "add" ...
String askodoxRatesText(String said) =>
    said.split(RegExp(r'(?<=\s)|(?=[,\n])')).where((w) => !_orderWords.contains(w.trim().toLowerCase())).join().trim();

/// Names said after the last rate have no rate: shown to ask, never dropped without a word.
List<String> askodoxNamesWithoutRate(String text) {
  final last = text.lastIndexOf(RegExp(r'[0-9]'));
  if (last < 0) return const [];
  return [
    for (final n in text.substring(last + 1).split(RegExp('[,\n]')))
      if (n.replaceAll(RegExp(r'రూపాయలు|రూపాయి|రూ\.?|rupees?|rs\.?|/-', caseSensitive: false), '').trim().length > 1)
        n.replaceAll(RegExp(r'రూపాయలు|రూపాయి|రూ\.?|rupees?|rs\.?|/-', caseSensitive: false), '').trim(),
  ];
}

/// The item this shop already has under the name that was said, in any script ("టీ" = "Tea"): never a second "Tea".
/// Only when the whole name was said and nothing more ("ginger tea" is not "Tea").
AskodoxPosItemRef? askodoxSameItem(String name, List<AskodoxPosItemRef> menu) {
  final hits = [
    for (final i in askodoxMatchItems(name, menu))
      if (askodoxUnexplainedWords(name, i).isEmpty &&
          [i.name, i.nameTe].any((n) => n.trim().isNotEmpty &&
              askodoxUnexplainedWords(n, AskodoxPosItemRef(id: 'said', name: name, unit: i.unit)).isEmpty)) i,
  ];
  return hits.length == 1 ? hits.single : null;
}

/// Clear enough to be saved with no other tap: every item has a rate, short names, and no rate of an item the shop has
/// moves to less than half or more than double (a misheard number).
bool askodoxRatesClear(List<({String name, int pricePaise, int oldPaise})> rows) =>
    rows.isNotEmpty &&
    rows.every((r) =>
        r.pricePaise > 0 &&
        r.name.trim().split(RegExp(r'\s+')).length <= 5 &&
        (r.oldPaise <= 0 || (r.pricePaise * 2 >= r.oldPaise && r.pricePaise <= r.oldPaise * 2)));
