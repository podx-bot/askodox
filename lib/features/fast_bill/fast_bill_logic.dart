import '../pos/domain/pos_commands.dart';
import '../pos/domain/pos_name_sound.dart';

/// One-word bill (owner 2026-12-16: "faster than writing it in the cash note book"; design `docs/designs/fast-bill/`).
/// Pure rules: what was said -> the lines, the way of paying, and whether it is clear enough to be a bill by itself.
/// Only a fully clear CASH bill is made without another tap; every doubt is shown as a choice, never guessed.

/// More than this many of a counted thing, or a bill over this much, always waits for a tap (a misheard number).
const askodoxFastMaxQtyMilli = 20000;
const askodoxFastMaxPaise = 500000;

/// One item heard, in the item's own unit (milli-units).
typedef AskodoxHeardLine = ({AskodoxPosItemRef item, int qtyMilli});

/// A part of the sentence the phone is not sure of: pick one of [candidates] (may be empty = not understood).
class AskodoxHeardDoubt {
  const AskodoxHeardDoubt(this.phrase, this.candidates, {this.seen = -1, this.ask = false});
  final String phrase;

  /// Nothing on the phone fits, but it was said like an order ("2 ఛాయ్"): the card asks what it is (the shop's AI
  /// reads it against the menu, else the shop's items to pick) instead of "not understood".
  final bool ask;

  /// How many the CAMERA saw (0 = could not count); -1 = this came from words.
  final int seen;
  final List<AskodoxPosItemRef> candidates;
}

class AskodoxHeardBill {
  const AskodoxHeardBill({
    this.lines = const [],
    this.removed = const [],
    this.doubts = const [],
    this.readings = const [],
    this.pay,
    this.dueName = '',
    this.unsure = false,
    this.unknown = const [],
    this.order = '',
  });

  final List<AskodoxHeardLine> lines;

  /// "no biscuits": taken off the bill.
  final List<AskodoxPosItemRef> removed;
  final List<AskodoxHeardDoubt> doubts;

  /// "coffee two tea four biscuit" can be two different bills: both, for one tap. Empty = only one reading.
  final List<List<AskodoxHeardLine>> readings;

  /// cash | online | due | null (not said, or two ways were said).
  final String? pay;

  /// "Raju baaki": the words left over when a due was said.
  final String dueName;

  /// Heard, but a person should look first (a price was said, "no", a very short name with no count, a big number).
  final bool unsure;

  /// Words said with an item that nothing explains (maybe a count): shown, so the person checks the quantity.
  final List<String> unknown;

  /// The sentence without the way of paying (for the cart's own order reader).
  final String order;

  bool get understood => lines.isNotEmpty || removed.isNotEmpty || readings.isNotEmpty || doubts.any((d) => d.candidates.isNotEmpty);

  /// Understood, or a part said like an order that the card should ask about (owner 2026-12-20: "2 ఛాయ్").
  bool get looksLikeOrder => understood || doubts.any((d) => d.ask);

  /// Every word is explained: the items and their counts are sure.
  bool get clear => lines.isNotEmpty && removed.isEmpty && doubts.isEmpty && readings.isEmpty && !unsure && unknown.isEmpty;

  /// Clear enough to be a cash bill with no other tap.
  bool get ready => lines.isNotEmpty && removed.isEmpty && doubts.isEmpty && readings.isEmpty && !unsure && pay == 'cash';
}

const _cash = {'cash', 'క్యాష్', 'కాష్', 'క్యాష్‌', 'క్యాష్', 'कैश', 'नकद', 'ரொக்கம்', 'கேஷ்', 'ಕ್ಯಾಶ್', 'ನಗದು', 'ക്യാഷ്', 'ক্যাশ', 'નકદ', 'કેશ'};
const _online = {
  'upi', 'online', 'gpay', 'phonepe', 'paytm', 'bhim', 'యూపీఐ', 'యుపిఐ', 'యూపిఐ', 'ఆన్‌లైన్', 'ఆన్లైన్', 'ఫోన్‌పే', 'ఫోన్పే', 'జీపే',
  'పేటీఎం', 'यूपीआई', 'ऑनलाइन', 'फोनपे', 'पेटीएम', 'யூபிஐ', 'ಯುಪಿಐ', 'യുപിഐ', 'ইউপিআই',
};
const _due = {'బాకీ', 'బాకి', 'అప్పు', 'ఉద్దెర', 'baaki', 'baki', 'udhar', 'udhaar', 'credit', 'due', 'उधार', 'बाकी', 'கடன்', 'ಸಾಲ', 'കടം', 'বাকি', 'ઉધાર'};

/// Two-word names of a way of paying, joined before the words are read one by one.
final _joined = <RegExp, String>{
  RegExp(r'(phone|ఫోన్|फोन)\s+(pe|pay|పే|पे)(?=\s|$|,)', caseSensitive: false): ' upi ',
  RegExp(r'(google|గూగుల్|गूगल|g|జీ)\s+(pay|పే|पे)(?=\s|$|,)', caseSensitive: false): ' upi ',
  RegExp(r'(?<=\s|^)(u\s+p\s+i|యూ\s+పీ?ి?\s+ఐ|యు\s+పి\s+ఐ)(?=\s|$|,)', caseSensitive: false): ' upi ',
};

/// Words said around the way of paying or the bill, never part of an item.
const _around = {
  'ఇచ్చారు', 'ఇచ్చాడు', 'ఇచ్చింది', 'కట్టారు', 'కట్టాడు', 'లో', 'తో', 'ద్వారా', 'పేరు', 'మీద', 'బిల్లు', 'బిల్', 'బిల్లులో', 'చేయి', 'చెయ్',
  'చేయండి', 'వేసేయి', 'వేయి', 'వెయ్', 'వేయండి', 'వేసెయ్', 'వెయ్యాలి', 'వేయాలి', 'వెయ్యండి', 'వేద్దాం', 'చెయ్యాలి', 'చేయాలి', 'కొట్టు', 'కొట్టండి', 'కొట్టాలి', 'veyyali', 'veyali', 'veyyi', 'veyi', 'vey', 'veyandi', 'cheyi', 'chey', 'kottu', 'बनाओ', 'సరే', 'ok', 'okay', 'bill', 'paid', 'by', 'in', 'on', 'का', 'में', 'बिल', 'करो', 'दिया',
};

/// Said = a person should look before anything is billed.
const _notSure = {'కాదు', 'వద్దు', 'లేదు', 'ఆగు', 'ఆపు', 'not', 'no', 'wait', 'stop', 'cancel', 'नहीं', 'मत', 'రద్దు'}; // heard-word: ఆపు / stop still heard (owner 2026-12-20: no ఆపు on screen)

/// A question is answered by the help, never billed ("how much is tea?", "టీ రేటు ఎంత?").
const _asks = {
  'ఎంత', 'ఎలా', 'ఏంటి', 'ఏమిటి', 'ఏం', 'ఎందుకు', 'ఎక్కడ', 'ఎప్పుడు', 'ఎవరు', 'ఉందా', 'ఉన్నాయా', 'చూపించు', 'చెప్పు', 'ఓపెన్', 'తెరువు',
  'how', 'what', 'why', 'where', 'when', 'who', 'which', 'show', 'open', 'explain', 'help', 'कितना', 'कितने', 'कैसे', 'क्या', 'क्यों', 'कहाँ', 'दिखाओ',
};

const _rupee = {'rs', 'rupees', 'rupee', 'రూపాయలు', 'రూపాయిలు', 'రూపాయల', 'రూ', 'रुपये', 'रुपए', 'ரூபாய்', 'ರೂಪಾಯಿ', 'രൂപ', 'টাকা', 'રૂપિયા'};

List<String> _words(String text) => text
    .toLowerCase()
    .replaceAll(RegExp('[,;!?।॥"“”\n]'), ' ')
    .replaceAll(RegExp(r'(?<!\d)\.|\.(?!\d)'), ' ')
    .split(RegExp(r'\s+'))
    .where((w) => w.isNotEmpty)
    .toList();

bool askodoxFastIsQuestion(String text) => text.contains('?') || _words(text).any(_asks.contains);

String? _payOf(String w) {
  if (_cash.contains(w)) return 'cash';
  if (_online.contains(w)) return 'online';
  if (_due.contains(w)) return 'due';
  return null;
}

List<AskodoxHeardLine> _sum(Iterable<AskodoxHeardLine> lines) {
  final out = <String, AskodoxHeardLine>{};
  for (final l in lines) {
    final had = out[l.item.id];
    out[l.item.id] = (item: l.item, qtyMilli: (had?.qtyMilli ?? 0) + l.qtyMilli);
  }
  return out.values.toList();
}

bool _same(List<AskodoxHeardLine> a, List<AskodoxHeardLine> b) {
  if (a.length != b.length) return false;
  final other = {for (final l in b) l.item.id: l.qtyMilli};
  return a.every((l) => other[l.item.id] == l.qtyMilli);
}

/// All lines of a sentence when every phrase is a plain item; null when any phrase is not.
List<AskodoxHeardLine>? _plainLines(String text, List<AskodoxPosItemRef> items) {
  final out = <AskodoxHeardLine>[];
  for (final p in askodoxParsePosOrder(text, items)) {
    final c = p.command;
    if (c.kind != AskodoxPosCommandKind.add || c.item == null || c.pricePaise != null) return null;
    out.add((item: c.item!, qtyMilli: c.qtyMilli ?? 1000));
  }
  return out.isEmpty ? null : _sum(out);
}

/// Reads one spoken / typed sentence of a counter bill.
AskodoxHeardBill askodoxHearBill(String said, List<AskodoxPosItemRef> items) {
  var text = ' ${said.toLowerCase()} ';
  _joined.forEach((from, to) => text = text.replaceAll(from, to));
  // A pay word that is part of one of this shop's item names ("Cash box") is the item, not the way of paying.
  final named = {for (final i in items) ..._words('${i.name} ${i.nameTe}')};
  // The mic writes "కాఫీ" as "కాపీ" (owner 2026-12-23: "2 కాపీ 3 టీ బిల్ వేయి"); a Xerox shop's own "copy" stays.
  if (!named.any(const {'copy', 'copies', 'కాపీ', 'కాపి', 'కాపీలు', 'xerox', 'జిరాక్స్'}.contains)) {
    text = text.replaceAll(RegExp('కాపీ|కాపి'), 'కాఫీ');
  }
  final ways = <String>{};
  var unsure = false;
  final rest = text.replaceAllMapped(RegExp(r'[^\s,;!?।॥"“”]+'), (m) {
    final w = m.group(0)!.replaceAll(RegExp(r'^\.+|\.+$'), '');
    if (named.contains(w)) return m.group(0)!;
    final way = _payOf(w);
    if (way != null) {
      ways.add(way);
      return ',';
    }
    if (_notSure.contains(w)) unsure = true;
    return _around.contains(w) ? ' ' : m.group(0)!;
  }).trim();
  final pay = ways.length == 1 ? ways.single : null;
  if (ways.length > 1) unsure = true;

  final lines = <AskodoxHeardLine>[];
  final removed = <AskodoxPosItemRef>[];
  final doubts = <AskodoxHeardDoubt>[];
  final left = <String>[];
  final unknown = <String>[];
  final order = askodoxParsePosOrder(rest, items);
  for (final p in order) {
    final c = p.command;
    if (c.item != null && c.kind == AskodoxPosCommandKind.remove) {
      removed.add(c.item!);
    } else if (c.item != null && c.kind == AskodoxPosCommandKind.add) {
      if (c.pricePaise != null) unsure = true;
      // "tea" is one sound: without a count a stray word could sound like it.
      final sounds = askodoxSoundWords(c.query).join();
      if (sounds.length < 2 && !askodoxPhraseHasQty(p.phrase)) unsure = true;
      final named = items.where((i) => i.id == c.item!.id).any((i) => RegExp(r'\d').hasMatch('${i.name} ${i.nameTe}'));
      if (!named && !p.phrase.contains('#') && askodoxPhraseCounts(p.phrase) > 1) unsure = true;
      unknown.addAll(askodoxUnexplainedWords(c.query, c.item!));
      lines.add((item: c.item!, qtyMilli: c.qtyMilli ?? 1000));
    } else if (p.phrase.trim().isNotEmpty) {
      if (pay == 'due' && c.candidates.isEmpty) {
        left.add(p.phrase.trim());
      } else {
        doubts.add(AskodoxHeardDoubt(p.phrase.trim(), c.candidates,
            ask: c.candidates.isEmpty && items.isNotEmpty && askodoxPhraseHasQty(p.phrase) && c.query.isNotEmpty));
      }
    }
  }
  if (unknown.isNotEmpty) unsure = true;
  final sum = _sum(lines);
  if (sum.any((l) => l.qtyMilli > askodoxFastMaxQtyMilli)) unsure = true;

  // "coffee two tea four biscuit": the counts may belong to the word before or the word after. Two bills, one tap.
  var readings = const <List<AskodoxHeardLine>>[];
  if (order.length > 1 && !RegExp('[,;\n]').hasMatch(said) && doubts.isEmpty && removed.isEmpty) {
    final counted = [for (final p in order) askodoxPhraseHasQty(p.phrase)];
    if (!counted.last && counted.any((c) => c)) {
      final other = _plainLines('1 $rest', items);
      if (other != null && !_same(other, sum)) readings = [other, sum];
    }
  }
  return AskodoxHeardBill(
    lines: readings.isEmpty ? sum : const [],
    removed: removed,
    doubts: doubts,
    readings: readings,
    pay: pay,
    dueName: left.join(' '),
    unsure: unsure,
    unknown: unknown,
    order: rest.replaceAll(RegExp(r'[,\s]+$'), '').replaceAll(RegExp(r'^[,\s]+'), ''),
  );
}

/// "55 cash" in a shop with no items: the amount, only when nothing else was said ("2 tea" is never Rs 2).
int? askodoxFastAmount(String said) {
  int? rupees;
  for (final w in _words(askodoxLatinDigits(said).replaceAll(RegExp(r'(?<=\d),(?=\d)'), '').replaceAll('₹', ' '))) {
    final n = int.tryParse(w);
    if (n != null) {
      if (rupees != null) return null;
      rupees = n;
    } else if (_payOf(w) == null && !_around.contains(w) && !_rupee.contains(w)) {
      return null;
    }
  }
  return rupees == null || rupees <= 0 ? null : rupees * 100;
}

/// "no / cancel" alone while a bill can still be changed = take that bill back.
bool askodoxFastIsCancel(String said) {
  final words = _words(said).where((w) => !_around.contains(w)).toList();
  return words.isNotEmpty && words.every(_notSure.contains);
}

/// The bills made most often on this phone, for one-tap chips: `sig` = "id:milli,id:milli".
String askodoxFastSig(Map<String, int> qty) {
  final ids = [for (final e in qty.entries) if (e.value > 0) e.key]..sort();
  return [for (final id in ids) '$id:${qty[id]}'].join(',');
}

Map<String, int> askodoxFastFromSig(String sig) => {
      for (final part in sig.split(','))
        if (part.contains(':'))
          part.substring(0, part.lastIndexOf(':')): int.tryParse(part.substring(part.lastIndexOf(':') + 1)) ?? 0,
    };

/// Seen at least twice, the most often first (then the latest), only items this shop sells now.
List<String> askodoxFastUsual(Map<String, (int, int)> seen, bool Function(String id) sells, {int most = 3}) {
  final rows = [
    for (final e in seen.entries)
      if (e.value.$1 >= 2 && e.key.isNotEmpty && askodoxFastFromSig(e.key).entries.every((x) => x.value > 0 && sells(x.key))) e,
  ]..sort((a, b) {
      final n = b.value.$1.compareTo(a.value.$1);
      return n != 0 ? n : b.value.$2.compareTo(a.value.$2);
    });
  return [for (final r in rows.take(most)) r.key];
}

/// Same items with another count, said at once after a bill: maybe a correction of it, so it is asked.
bool askodoxFastLooksAgain(Map<String, int> before, Map<String, int> now) =>
    before.length == now.length && before.keys.every(now.containsKey) && askodoxFastSig(before) != askodoxFastSig(now);

/// An item (a counter product row) whose price needs no rule: no rate by quantity, no least quantity, no serials, no
/// offer, a fixed price.
bool askodoxFastPlainItem(Map<String, Object?> p) {
  bool none(Object? v) => v == null || v == false || v == 0 || v == '' || (v is List && v.isEmpty) || (v is Map && v.isEmpty);
  return none(p['tiers']) && none(p['min_qty_milli']) && none(p['track_serials']) && none(p['offer']) && none(p['ask_price']) && none(p['buy_only']);
}

/// "2 tea parcel cash" / "2 tea delivery 98480 22338": how the order goes and the customer's number; [rest] = the bill part.
typedef AskodoxOrderWay = ({String kind, String phone, String rest});

const _parcelWords = {'parcel', 'takeaway', 'packing', 'పార్సిల్', 'పార్సిలు', 'పార్సెల్', 'పార్శిల్', 'ప్యాకింగ్', 'पार्सल', 'பார்சல்', 'ಪಾರ್ಸೆಲ್', 'പാഴ്സൽ', 'পার্সেল', 'પાર્સલ'};
const _deliveryWords = {'delivery', 'deliver', 'డెలివరీ', 'డెలివరి', 'డెలివర్', 'डिलीवरी', 'டெலிவரி', 'ಡೆಲಿವರಿ', 'ഡെലിവറി', 'ডেলিভারি', 'ડિલિવરી'};

AskodoxOrderWay askodoxHearOrderWay(String said, List<AskodoxPosItemRef> items) {
  var text = said;
  var phone = '';
  // A number said in groups ("98480 22338") is one number.
  final number = RegExp(r'(?<!\d)[6-9](?:[\s-]?\d){9}(?!\d)').firstMatch(text);
  if (number != null) {
    phone = number.group(0)!.replaceAll(RegExp(r'\D'), '');
    text = text.replaceRange(number.start, number.end, ' ');
  }
  // A word of one of this shop's item names ("Parcel cover") is the item.
  final named = {for (final i in items) ..._words('${i.name} ${i.nameTe}')};
  var kind = '';
  final rest = <String>[];
  for (final w in text.split(RegExp(r'\s+'))) {
    final plain = w.toLowerCase().replaceAll(RegExp('[,;!?.।॥"“”]'), '');
    if (!named.contains(plain) && _parcelWords.contains(plain)) {
      kind = kind.isEmpty ? 'takeaway' : kind;
    } else if (!named.contains(plain) && _deliveryWords.contains(plain)) {
      kind = 'delivery';
    } else if (w.isNotEmpty) {
      rest.add(w);
    }
  }
  return (kind: kind, phone: phone, rest: rest.join(' ').trim());
}
