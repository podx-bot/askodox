import 'pos_money.dart';
import 'pos_name_sound.dart';
import '../../../core/i18n/app_words.dart';

/// Typed / spoken counter commands in English and Telugu, e.g.
/// "add 2 kg chicken at 240 per kg", "అర కిలో చికెన్", "remove chicken",
/// "discount 10%", and an item said in any script ("రెండు చికెన్ బిర్యానీ" finds "Chicken Biryani",
/// see pos_name_sound.dart). The parser only PROPOSES an action; the cart changes only
/// after the cashier confirms it (AI never edits a cart, price or invoice
/// silently), and a changed price is still checked by the server's roles.
enum AskodoxPosCommandKind { add, remove, discount, clear, checkout, unknown }

class AskodoxPosItemRef {
  const AskodoxPosItemRef(
      {required this.id,
      required this.name,
      this.nameTe = '',
      required this.unit,
      this.itemNo = 0,
      this.aliases = const [],
      this.maybe = const []});

  /// One item row of the shop (server JSON: id, name, name_te, unit, item_no, aliases, maybe).
  factory AskodoxPosItemRef.fromJson(Map<String, Object?> m, {int itemNo = 0}) {
    final name = '${m['name'] ?? ''}';
    final nameTe = '${m['name_te'] ?? ''}';
    return AskodoxPosItemRef(
        id: '${m['id']}',
        name: name,
        nameTe: nameTe,
        unit: '${m['unit'] ?? 'pcs'}',
        itemNo: itemNo,
        aliases: askodoxCleanItemNames(m['aliases'], name, nameTe),
        maybe: askodoxCleanItemNames(m['maybe'], name, nameTe));
  }

  final String id;
  final String name;
  final String nameTe;
  final String unit;

  /// The item's menu number (0 = none): "number 20 two", "20 నంబర్ 2", "#20 x2" pick it.
  final int itemNo;

  /// Other names of the SAME thing that this shop taught ("ఛాయ్" for Tea, owner 2026-12-20): matched like the item's
  /// own name (design `docs/designs/item-other-names/` section 7).
  final List<String> aliases;

  /// Other names made by the AI or taught by many owners: only OFFERED ("ఛాయ్ — టీ నా?"), never added by themselves.
  final List<String> maybe;

  /// The item's own names and the names this shop taught.
  List<String> get names => [name, nameTe, ...aliases];

  AskodoxPosItemRef withAlias(String said) => AskodoxPosItemRef(
      id: id,
      name: name,
      nameTe: nameTe,
      unit: unit,
      itemNo: itemNo,
      aliases: {...aliases, ...askodoxCleanItemNames([said], name, nameTe)}.toList(),
      maybe: maybe);
}

/// Words that mean a count, a unit, an order word, a way of paying or "no" are never another name of an item.
const _notNameWords = {
  'cash', 'upi', 'online', 'gpay', 'phonepe', 'paytm', 'due', 'credit', 'baaki', 'baki', 'udhar', 'క్యాష్', 'నగదు',
  'బాకీ', 'అప్పు', 'कैश', 'नकद', 'उधार', 'no', 'not', 'stop', 'wait', 'cancel', 'కాదు', 'వద్దు', 'ఆపు', 'లేదు', // heard-word: ఆపు said is never a name
  'नहीं', 'total', 'pay', 'bill', 'బిల్లు', 'బిల్',
};

/// The usable other names: text, 2-40 letters, not a number / unit / order / pay word, not the item's own name.
List<String> askodoxCleanItemNames(Object? raw, String name, String nameTe) {
  if (raw is! List) return const [];
  final own = {name.toLowerCase().trim(), nameTe.toLowerCase().trim()};
  final out = <String>[];
  for (final v in raw) {
    final w = _plain('$v').replaceAll(RegExp(r'[,;!?]'), ' ').trim().split(RegExp(r'\s+')).join(' ');
    if (w.length < 2 || w.length > 40 || own.contains(w) || out.contains(w)) continue;
    if (!RegExp(r'[^\d\s]').hasMatch(w) || RegExp(r'\d').hasMatch(w)) continue;
    final words = w.split(' ');
    if (words.any((x) =>
        _fractionWords.containsKey(x) ||
        _unitWords.containsKey(x) ||
        _fillerWords.contains(x) ||
        _addWords.contains(x) ||
        _removeWords.contains(x) ||
        _notNameWords.contains(x))) {
      continue;
    }
    out.add(w);
  }
  return out;
}

final _itemNumberPattern = RegExp(
    r'(?:#|\bno\.?\s*|\bnumber\s*|\bnum\s*|నంబర్\s*|నెంబర్\s*|నంబరు\s*)(\d+)|(\d+)\s*(?:\bnumber\b|నంబర్|నెంబర్|నంబరు|వ\s*నంబర్)');

class AskodoxPosCommand {
  const AskodoxPosCommand(this.kind,
      {this.item, this.query = '', this.qtyMilli, this.pricePaise, this.discountPaise, this.discountBp, this.candidates = const []});
  final AskodoxPosCommandKind kind;
  final AskodoxPosItemRef? item;
  final String query;

  /// In the ITEM's own unit (milli-kg for a kg item, milli-pieces for pcs).
  final int? qtyMilli;
  final int? pricePaise;
  final int? discountPaise;
  final int? discountBp;

  /// More than one item matched, or only part of a name was heard: the cashier picks (never auto-picked).
  final List<AskodoxPosItemRef> candidates;

  bool get needsChoice => item == null && candidates.isNotEmpty;

  String describe(bool te) {
    final name = item == null ? query : (te && item!.nameTe.isNotEmpty ? item!.nameTe : item!.name);
    return switch (kind) {
      AskodoxPosCommandKind.add => [
          askodoxWords(te, 'జోడించాలా:', 'Add:'),
          if (qtyMilli != null) askodoxQty(qtyMilli!, item?.unit ?? ''),
          name,
          if (pricePaise != null) '@ ${askodoxPaise(pricePaise!)}${askodoxWords(te, ' (ధర మార్పు)', ' (price change)')}',
        ].join(' '),
      AskodoxPosCommandKind.remove => '${askodoxWords(te, 'తీసేయాలా:', 'Remove:')} $name',
      AskodoxPosCommandKind.discount => discountBp != null
          ? '${askodoxWords(te, 'డిస్కౌంట్:', 'Discount:')} ${askodoxRate(discountBp!)}'
          : '${askodoxWords(te, 'డిస్కౌంట్:', 'Discount:')} ${askodoxPaise(discountPaise ?? 0)}',
      AskodoxPosCommandKind.clear => askodoxWords(te, 'బిల్లు మొత్తం ఖాళీ చేయాలా?', 'Clear the whole bill?'),
      AskodoxPosCommandKind.checkout => askodoxWords(te, 'బిల్లు చేయాలా?', 'Go to payment?'),
      AskodoxPosCommandKind.unknown => askodoxWords(te, 'అర్థం కాలేదు', 'Not understood'),
    };
  }
}

const _fractionWords = {
  'అర': 500, 'అరకిలో': 500, 'half': 500, 'పావు': 250, 'quarter': 250, 'ముప్పావు': 750, 'ఒకటిన్నర': 1500,
  'pav': 250, 'paav': 250, 'pavu': 250, 'paavu': 250, 'ara': 500, 'muppavu': 750, 'pavukilo': 250,
  'ఒక': 1000, 'ఒకటి': 1000, 'రెండు': 2000, 'మూడు': 3000, 'నాలుగు': 4000, 'ఐదు': 5000, 'one': 1000, 'two': 2000,
  'three': 3000, 'four': 4000, 'five': 5000,
  'ఒక్క': 1000, 'ఒక్కటి': 1000, 'ఆరు': 6000, 'ఏడు': 7000, 'ఎనిమిది': 8000, 'తొమ్మిది': 9000, 'పది': 10000,
  'six': 6000, 'seven': 7000, 'eight': 8000, 'nine': 9000, 'ten': 10000,
  'एक': 1000, 'दो': 2000, 'तीन': 3000, 'चार': 4000, 'पांच': 5000, 'पाँच': 5000, 'छह': 6000, 'सात': 7000, 'आठ': 8000,
  'नौ': 9000, 'दस': 10000, 'आधा': 500, 'पाव': 250,
  // owner 2026-12-16 (one-word bill): a number word not known here became "1" without a word about it
  'పదకొండు': 11000, 'పన్నెండు': 12000, 'పదమూడు': 13000, 'పద్నాలుగు': 14000, 'పదిహేను': 15000, 'పదహారు': 16000,
  'పదిహేడు': 17000, 'పద్దెనిమిది': 18000, 'పందొమ్మిది': 19000, 'ఇరవై': 20000,
  'రెండున్నర': 2500, 'మూడున్నర': 3500, 'నాలుగున్నర': 4500, 'ఐదున్నర': 5500,
  'eleven': 11000, 'twelve': 12000, 'thirteen': 13000, 'fourteen': 14000, 'fifteen': 15000, 'sixteen': 16000,
  'seventeen': 17000, 'eighteen': 18000, 'nineteen': 19000, 'twenty': 20000,
  'oka': 1000, 'okati': 1000, 'rendu': 2000, 'moodu': 3000, 'mudu': 3000, 'nalugu': 4000, 'naalugu': 4000, 'aidu': 5000, 'aaru': 6000,
  'ek': 1000, 'do': 2000, 'teen': 3000, 'char': 4000, 'chaar': 4000, 'paanch': 5000, 'panch': 5000,
  'डेढ़': 1500, 'ढाई': 2500, 'ग्यारह': 11000, 'बारह': 12000, 'पंद्रह': 15000, 'बीस': 20000,
  'ஒரு': 1000, 'ஒன்று': 1000, 'இரண்டு': 2000, 'ரெண்டு': 2000, 'மூன்று': 3000, 'மூணு': 3000, 'நான்கு': 4000, 'நாலு': 4000, 'ஐந்து': 5000, 'அஞ்சு': 5000,
  'ಒಂದು': 1000, 'ಎರಡು': 2000, 'ಮೂರು': 3000, 'ನಾಲ್ಕು': 4000, 'ಐದು': 5000,
  'ഒരു': 1000, 'ഒന്ന്': 1000, 'രണ്ട്': 2000, 'മൂന്ന്': 3000, 'നാല്': 4000, 'അഞ്ച്': 5000,
  'এক': 1000, 'দুই': 2000, 'দুটো': 2000, 'তিন': 3000, 'চার': 4000, 'পাঁচ': 5000,
  'એક': 1000, 'બે': 2000, 'ત્રણ': 3000, 'ચાર': 4000, 'પાંચ': 5000,
};

const _unitWords = {
  'kg': 'kg', 'kgs': 'kg', 'kilo': 'kg', 'kilos': 'kg', 'kilogram': 'kg', 'కిలో': 'kg', 'కిలోలు': 'kg', 'కేజీ': 'kg',
  'g': 'g', 'gm': 'g', 'gms': 'g', 'gram': 'g', 'grams': 'g', 'గ్రాములు': 'g', 'గ్రాము': 'g',
  'l': 'l', 'litre': 'l', 'liter': 'l', 'litres': 'l', 'లీటర్': 'l', 'లీటరు': 'l',
  'ml': 'ml',
  'pcs': 'pcs', 'pc': 'pcs', 'piece': 'pcs', 'pieces': 'pcs', 'nos': 'pcs', 'ముక్కలు': 'pcs',
  'dozen': 'dozen', 'డజను': 'dozen', 'డజన్': 'dozen', 'డజన్లు': 'dozen', 'డజన్ల': 'dozen', 'दर्जन': 'dozen',
  'మూర': 'moora', 'మూరలు': 'moora', 'మూరల': 'moora', 'moora': 'moora', 'కట్ట': 'bunch', 'కట్టలు': 'bunch', 'కట్టల': 'bunch',
  'జత': 'pair', 'జతలు': 'pair', 'జతల': 'pair', 'plate': 'plate', 'plates': 'plate', 'ప్లేట్': 'plate',
  'packet': 'pack', 'packets': 'pack', 'pack': 'pack',
  'కిలోల': 'kg', 'కేజీలు': 'kg', 'గ్రాముల': 'g', 'లీటర్లు': 'l', 'లీటర్ల': 'l', 'ప్యాకెట్లు': 'pack', 'ప్యాకెట్': 'pack',
  'పీస్': 'pcs', 'పీసులు': 'pcs', 'పీస్‌లు': 'pcs', 'ముక్క': 'pcs', 'ప్లేట్లు': 'plate', 'ప్లేటు': 'plate', 'ప్యాక్': 'pack',
  'किलो': 'kg', 'ग्राम': 'g', 'लीटर': 'l', 'पीस': 'pcs', 'प्लेट': 'plate', 'पैकेट': 'pack',
};

const _removeWords = {'remove', 'delete', 'cancel', 'తీసేయ్', 'తీసేయి', 'తీసేయండి', 'వద్దు', 'తొలగించు'};
const _addWords = {'add', 'put', 'give', 'జోడించు', 'వేయి', 'వెయ్', 'ఇవ్వు', 'కావాలి', 'plus'};
const _fillerWords = {
  'and', 'of', 'the', 'a', 'an', 'please', 'ఇంకా', 'కూడా', 'per', 'each', 'rs', 'rupees', 'రూపాయలు', 'రూ',
  // how the order is packed or asked for -- never part of an item's name (owner 2026-11-24: "... బిర్యానీ పార్సెల్")
  'parcel', 'పార్సెల్', 'పార్శిల్', 'పార్సిల్', 'takeaway', 'టేకవే', 'టేక్అవే', 'pls', 'ప్లీజ్', 'ఇవ్వండి', 'వేయండి',
  'పెట్టు', 'పెట్టండి', 'पार्सल', 'चाहिए', 'दीजिए',
};

/// Counted units are one count: "2 plates" of a pieces item is 2 pieces.
const _countUnits = {'pcs', 'plate', 'pack', 'box', 'bunch', 'bag', 'bottle', 'tray'};

/// Lower case, ASCII digits (౬౫ -> 65), no sentence marks: a spoken "పార్సెల్." loses its full stop, "1.5" keeps its point.
String _plain(String text) => askodoxLatinDigits(text.toLowerCase())
    .replaceAll(RegExp(r'(?<!\d)\.|\.(?!\d)'), ' ')
    .replaceAll(RegExp('[।॥"“”]'), ' ');

bool _isNumber(String w) => RegExp(r'^\d+$').hasMatch(w);

/// "Chicken 65": a number that is part of a name, keyed by the sound of the word before it in that name.
Map<String, Set<String>> _nameNumbers(List<AskodoxPosItemRef> items) {
  final out = <String, Set<String>>{};
  for (final i in items) {
    for (final name in [i.name, i.nameTe]) {
      final words = askodoxSoundWords(name);
      for (var k = 1; k < words.length; k++) {
        if (_isNumber(words[k]) && !_isNumber(words[k - 1])) (out[words[k]] ??= {}).add(words[k - 1]);
      }
    }
  }
  return out;
}

/// "చికెన్ 65" / "chicken 65": the 65 is the name, not the quantity, when an item is called that.
bool _isNameNumber(String number, String? wordBefore, Map<String, Set<String>> nameNumbers) {
  final names = nameNumbers[number];
  if (names == null || wordBefore == null) return false;
  final before = askodoxSoundWords(wordBefore);
  return before.isNotEmpty && names.any((n) => askodoxSameSound(n, before.last));
}

/// Converts a spoken quantity in [spokenUnit] to milli-units of [itemUnit];
/// null when the two units cannot be converted (e.g. "kg" for a pieces item).
int? askodoxConvertQty(int milli, String? spokenUnit, String itemUnit) {
  if (spokenUnit == null || spokenUnit == itemUnit) return milli;
  if (_countUnits.contains(spokenUnit) && _countUnits.contains(itemUnit)) return milli;
  return switch ((spokenUnit, itemUnit)) {
    ('g', 'kg') || ('ml', 'l') => askodoxRoundDiv(milli, 1000),
    ('kg', 'g') || ('l', 'ml') => milli * 1000,
    ('dozen', 'pcs') => milli * 12,
    ('pcs', 'dozen') => askodoxRoundDiv(milli, 12),
    ('dozen', 'pair') => milli * 6,
    ('pair', 'pcs') => milli * 2,
    _ => null,
  };
}

/// [pick] = the item the cashier chose for this phrase by hand: the phrase gives only the quantity / price then.
AskodoxPosCommand askodoxParsePosCommand(String text, List<AskodoxPosItemRef> items, {AskodoxPosItemRef? pick}) {
  if (pick != null) items = [pick];
  var s = _plain(text).replaceAll('₹', ' rs ').replaceAll(RegExp(r'[,!?]'), ' ').trim();
  if (s.isEmpty) return const AskodoxPosCommand(AskodoxPosCommandKind.unknown);
  final words = s.split(RegExp(r'\s+'));
  bool has(Set<String> set) => words.any(set.contains);
  if (RegExp(r'^(clear|new bill|reset)\b').hasMatch(s) || s.contains('బిల్లు ఖాళీ')) {
    return const AskodoxPosCommand(AskodoxPosCommandKind.clear);
  }
  if (RegExp(r'^(checkout|pay|payment|total|bill it|finish)\b').hasMatch(s) || s.contains('బిల్లు చేయి') ||
      s.contains('బిల్ చేయి')) {
    return const AskodoxPosCommand(AskodoxPosCommandKind.checkout);
  }
  final discount = RegExp(r'(?:discount|డిస్కౌంట్|తగ్గింపు)\s*(?:of\s*)?(?:rs\s*)?(\d+(?:\.\d+)?)\s*(%|percent|శాతం)?').firstMatch(s);
  if (discount != null) {
    final percent = discount.group(2) != null;
    if (percent) {
      final bp = askodoxParsePaise(discount.group(1)!); // 10 -> 1000 bp, 12.5 -> 1250 bp
      if (bp != null && bp > 0 && bp <= 10000) return AskodoxPosCommand(AskodoxPosCommandKind.discount, discountBp: bp);
    } else {
      final paise = askodoxParsePaise(discount.group(1)!);
      if (paise != null && paise > 0) return AskodoxPosCommand(AskodoxPosCommandKind.discount, discountPaise: paise);
    }
    return const AskodoxPosCommand(AskodoxPosCommandKind.unknown);
  }

  // Owner 2026-11-20: the item's menu number picks it ("number 20 two" / "20 నంబర్ 2" / "#20 x2"); the other number is
  // the quantity.
  final numbered = _itemNumberPattern.firstMatch(s);
  if (numbered != null) {
    final no = int.tryParse(numbered.group(1) ?? numbered.group(2) ?? '') ?? 0;
    final hits = items.where((i) => i.itemNo > 0 && i.itemNo == no).toList();
    if (hits.length == 1) {
      final left = s.replaceRange(numbered.start, numbered.end, ' ');
      final remove = left.split(RegExp(r'\s+')).any(_removeWords.contains);
      final qtyMatch = RegExp(r'(\d+(?:\.\d{1,3})?)').firstMatch(left);
      final qty = qtyMatch == null ? 1000 : askodoxParseMilli(qtyMatch.group(1)!) ?? 1000;
      return AskodoxPosCommand(remove ? AskodoxPosCommandKind.remove : AskodoxPosCommandKind.add,
          item: hits.single, query: hits.single.name, qtyMilli: remove ? null : qty);
    }
  }

  // price: "at 240", "@240", "240 per kg", "కిలో 240"
  int? price;
  final priceMatch = RegExp(r'(?:@|\bat\b|\brate\b|ధర)\s*(?:rs\s*)?(\d+(?:\.\d{1,2})?)').firstMatch(s) ??
      RegExp(r'(?:rs\s*)?(\d+(?:\.\d{1,2})?)\s*(?:rs\s*)?(?:per|/)\s*\w+').firstMatch(s);
  if (priceMatch != null) {
    price = askodoxParsePaise(priceMatch.group(1)!);
    s = s.replaceRange(priceMatch.start, priceMatch.end, ' ');
  }

  int? qty;
  String? unit;
  String? unitWord; // the word that gave [unit]: dropped again when it is part of the item's name ("Family Pack ...")
  final nameNumbers = _nameNumbers(items);
  RegExpMatch? numberUnit;
  for (final m in RegExp(r'(\d+(?:\.\d{1,3})?)\s*([a-zఀ-౿]+)?').allMatches(s)) {
    final before = s.substring(0, m.start).trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).lastOrNull;
    if (_isNameNumber(m.group(1)!, before, nameNumbers)) continue; // "chicken 65" -- the 65 stays in the name
    numberUnit = m;
    break;
  }
  final rest = <String>[];
  var tokens = s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (numberUnit != null) {
    qty = askodoxParseMilli(numberUnit.group(1)!);
    final maybeUnit = numberUnit.group(2);
    if (maybeUnit != null && _unitWords.containsKey(maybeUnit)) {
      unit = _unitWords[maybeUnit];
      unitWord = maybeUnit;
    }
    s = s.replaceRange(numberUnit.start, numberUnit.end, maybeUnit != null && unit == null ? ' $maybeUnit ' : ' ');
    tokens = s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  }
  for (final w in tokens) {
    if (qty == null && _fractionWords.containsKey(w)) {
      qty = _fractionWords[w];
      continue;
    }
    if (w.startsWith('అరకిలో')) {
      qty ??= 500;
      unit ??= 'kg';
      continue;
    }
    if (_unitWords.containsKey(w)) {
      if (unit == null) {
        unit = _unitWords[w];
        unitWord = w;
      }
      // "Family Pack ..." / "Fry Piece Biryani": the unit word is also a name word -- it counts for the match too.
      if (_inSomeName(w, items)) rest.add(w);
      continue;
    }
    if (_removeWords.contains(w) || _addWords.contains(w) || _fillerWords.contains(w)) continue;
    rest.add(w);
  }
  final query = rest.join(' ').trim();
  final remove = has(_removeWords);
  if (query.isEmpty && pick == null) return const AskodoxPosCommand(AskodoxPosCommandKind.unknown);
  final matches = pick != null ? [pick] : askodoxMatchItems(query, items);
  final kind = remove ? AskodoxPosCommandKind.remove : AskodoxPosCommandKind.add;
  if (matches.length != 1) {
    // Nothing fits the whole phrase: items that share part of the name are offered to pick, never added by themselves.
    // Another name the AI made / many owners taught ("ఛాయ్" for Tea): offered, never added (design item-other-names).
    final maybe = matches.isEmpty ? askodoxMaybeItems(query, items) : const <AskodoxPosItemRef>[];
    final offer = matches.isEmpty ? (maybe.isNotEmpty ? maybe : askodoxSuggestItems(query, items)) : matches;
    return AskodoxPosCommand(kind, query: query, candidates: offer, qtyMilli: null, pricePaise: price);
  }
  final item = matches.single;
  if (unitWord != null && _inSomeName(unitWord, [item])) unit = null; // "1 family pack biryani" = one of that item
  int? itemQty;
  if (!remove) {
    itemQty = askodoxConvertQty(qty ?? 1000, unit, item.unit);
    if (itemQty == null || itemQty <= 0) {
      return AskodoxPosCommand(AskodoxPosCommandKind.unknown, query: query);
    }
  }
  return AskodoxPosCommand(kind, item: item, query: query, qtyMilli: itemQty, pricePaise: remove ? null : price);
}

/// A spoken plural back to its stem: "samosas" -> "samosa", "సమోసాలు" -> "సమోసా".
String _stem(String word) {
  if (word.endsWith('లు') && word.length > 3) return word.substring(0, word.length - 2);
  if (word.endsWith('es') && word.length > 4 && RegExp(r'(ch|sh|x|o)es$').hasMatch(word)) {
    return word.substring(0, word.length - 2);
  }
  if (word.endsWith('s') && !word.endsWith('ss') && word.length > 3) return word.substring(0, word.length - 1);
  return word;
}

/// Items whose English or Telugu name contains every word of [query] (plurals
/// allowed), else items whose whole name is inside the query (the longest such
/// name wins, so "kandi pappu" picks "Kandi pappu" over "Pappu"). Exact names win.
List<AskodoxPosItemRef> askodoxMatchItems(String query, List<AskodoxPosItemRef> items) {
  final q = query.toLowerCase().trim();
  if (q.isEmpty) return const [];
  final stemQ = q.split(RegExp(r'\s+')).map(_stem).join(' ');
  String stemName(String name) => name.toLowerCase().split(RegExp(r'\s+')).map(_stem).join(' ');
  final exact = items
      .where((i) =>
          i.name.toLowerCase() == q ||
          i.nameTe == q ||
          stemName(i.name) == stemQ ||
          (i.nameTe.isNotEmpty && stemName(i.nameTe) == stemQ) ||
          i.aliases.any((a) => a == q || stemName(a) == stemQ))
      .toList();
  if (exact.isNotEmpty) return exact;
  final parts = stemQ.split(' ');
  bool every(String name) {
    final n = name.toLowerCase();
    return n.isNotEmpty && parts.every(n.contains);
  }

  final all = items.where((i) => every(i.name) || every(i.nameTe) || i.aliases.any(every)).toList();
  if (all.isNotEmpty) return all;
  int inside(String name) {
    final n = stemName(name);
    return n.isNotEmpty && (stemQ.contains(n) || q.contains(name.toLowerCase())) ? n.length : 0;
  }

  // Said in another script or spelled another way ("చికెన్ బిర్యానీ" / "chiken biriyani" = "Chicken Biryani").
  final byShort = _shortMatch(q, items);
  if (byShort.isNotEmpty) return byShort;
  final bySound = _soundMatch(q, items);
  if (bySound.isNotEmpty) return bySound;
  final scored = [for (final i in items) (item: i, score: inside(i.name) > inside(i.nameTe) ? inside(i.name) : inside(i.nameTe))]
      .where((e) => e.score > 0)
      .toList();
  if (scored.isEmpty) return const [];
  final best = scored.map((e) => e.score).reduce((a, b) => a > b ? a : b);
  return [for (final e in scored) if (e.score == best) e.item];
}

/// Words with less than two consonants ("tea" / "టీ") have no skeleton, so [askodoxSoundWords] drops them: they are the
/// same word when the whole word reads the same (owner's tea shop, 2026-12-16: "రెండు టీ" must find "Tea").
List<String> _shortWords(String text) => [
      for (final m in RegExp(r'[a-z]+').allMatches(askodoxLatin(text.toLowerCase())))
        if (askodoxSound(m[0]!).length < 2)
          m[0]!.replaceAll(RegExp('ea|ee|ii|y'), 'i').replaceAll(RegExp('oo|uu'), 'u').replaceAllMapped(RegExp(r'(.)\1+'), (x) => x[1]!),
    ];

/// A name made only of such short words ("Tea") said in another script.
List<AskodoxPosItemRef> _shortMatch(String query, List<AskodoxPosItemRef> items) {
  if (askodoxSoundWords(query).isNotEmpty) return const [];
  final said = _shortWords(_stem(query)).toSet();
  if (said.isEmpty) return const [];
  bool fits(String name) {
    if (name.isEmpty || askodoxSoundWords(name).isNotEmpty) return false;
    final words = _shortWords(name);
    return words.isNotEmpty && words.every(said.contains);
  }

  return [for (final i in items) if (i.names.any(fits)) i];
}

/// How well the heard word sounds fit one name: name words heard, name words, heard words used.
({int covered, int words, int heard}) _soundFit(List<String> said, String name) {
  final words = askodoxSoundWords(name).toSet().toList();
  final used = <int>{};
  for (final w in words) {
    for (var k = 0; k < said.length; k++) {
      if (!used.contains(k) && askodoxSameSound(w, said[k])) {
        used.add(k);
        break;
      }
    }
  }
  return (covered: used.length, words: words.length, heard: used.length);
}

/// Items that fit the heard words by sound: the whole name was heard (extra words like "parcel" do not matter), or
/// every heard word is in the name. Most heard words explained wins, then a fully heard name; ties are all returned
/// (the cashier picks): "బిర్యానీ" with three biryanis on the menu offers the three.
List<AskodoxPosItemRef> _soundMatch(String query, List<AskodoxPosItemRef> items) {
  final said = askodoxSoundWords(query);
  if (said.isEmpty) return const [];
  var best = (heard: 0, full: 0);
  final out = <AskodoxPosItemRef>[];
  for (final i in items) {
    var mine = (heard: 0, full: 0);
    for (final name in i.names) {
      final f = _soundFit(said, name);
      if (f.words == 0 || (f.covered < f.words && f.heard < said.length)) continue;
      final key = (heard: f.heard, full: f.covered == f.words ? 1 : 0);
      if (key.heard > mine.heard || (key.heard == mine.heard && key.full > mine.full)) mine = key;
    }
    if (mine.heard == 0) continue;
    if (mine.heard > best.heard || (mine.heard == best.heard && mine.full > best.full)) {
      best = mine;
      out
        ..clear()
        ..add(i);
    } else if (mine == best) {
      out.add(i);
    }
  }
  return out;
}

/// Only part of a name was heard ("ఫ్రై పీస్ బిర్యానీ" when the shop has "Chicken Biryani" only): the items sharing the
/// most heard words (3+ letter sounds or numbers), at most 6, to offer -- never to add without a tap.
List<AskodoxPosItemRef> askodoxSuggestItems(String query, List<AskodoxPosItemRef> items) {
  final said = [for (final w in askodoxSoundWords(query)) if (w.length >= 3 || _isNumber(w)) w];
  if (said.isEmpty) return const [];
  var best = 0;
  final out = <AskodoxPosItemRef>[];
  for (final i in items) {
    final f1 = _soundFit(said, i.name).heard;
    final f2 = _soundFit(said, i.nameTe).heard;
    final score = f1 > f2 ? f1 : f2;
    if (score == 0) continue;
    if (score > best) {
      best = score;
      out.clear();
    }
    if (score == best) out.add(i);
  }
  return out.take(6).toList();
}

/// The word sounds like a word of one of these items' names.
bool _inSomeName(String word, List<AskodoxPosItemRef> items) {
  final heard = askodoxSoundWords(word);
  if (heard.isEmpty) return false;
  return items.any((i) {
    final named = askodoxSoundWords('${i.name} ${i.nameTe}');
    return heard.every((h) => named.any((n) => askodoxSameSound(n, h)));
  });
}

bool _isQtyToken(String w) =>
    RegExp(r'^\d+(?:\.\d{1,3})?[a-zఀ-౿]*$').hasMatch(w) || _fractionWords.containsKey(w) || w.startsWith('అరకిలో');

/// The phrase carries its own count ("2 tea", "రెండు టీ", "అర కిలో చికెన్").
bool askodoxPhraseHasQty(String phrase) =>
    _plain(phrase).split(RegExp(r'\s+')).any((w) => w.isNotEmpty && _isQtyToken(w.replaceFirst('x', '')));

/// How many counts one item's phrase holds ("2 kg 500 g chicken" = 2: the phone reads only the first).
int askodoxPhraseCounts(String phrase) => _plain(phrase).split(RegExp(r'\s+')).where((w) => w.isNotEmpty && _isQtyToken(w)).length;

/// Words of an item's phrase that are neither its name, a count, a unit nor a filler ("పదీ టీ"): maybe a count the phone
/// does not know, so the bill must be looked at.
List<String> askodoxUnexplainedWords(String query, AskodoxPosItemRef item) {
  final all = item.names.join(' ');
  final named = askodoxSoundWords(all);
  final short = _shortWords(all).toSet();
  final taught = {for (final a in item.aliases) ...a.split(' ')};
  bool explained(String w) {
    final sounds = askodoxSoundWords(w);
    return sounds.isEmpty
        ? _shortWords(_stem(w)).every(short.contains)
        : sounds.every((h) => named.any((n) => askodoxSameSound(n, h)));
  }

  return [for (final w in query.split(RegExp(r'\s+'))) if (w.isNotEmpty && !taught.contains(w) && !explained(w)) w];
}

/// Items whose OTHER names (`maybe`: AI-made / many owners) fit the phrase: offered to pick, never added alone.
List<AskodoxPosItemRef> askodoxMaybeItems(String query, List<AskodoxPosItemRef> items) {
  final byId = {for (final i in items) i.id: i};
  final words = [
    for (final i in items)
      for (final m in i.maybe) AskodoxPosItemRef(id: i.id, name: m, unit: i.unit),
  ];
  if (words.isEmpty) return const [];
  final ids = <String>{for (final w in askodoxMatchItems(query, words)) w.id};
  return [for (final id in ids) byId[id]!].take(4).toList();
}

bool _isUnitToken(String w) => _unitWords.containsKey(w);

const _priceWords = {'at', '@', 'rate', 'ధర', 'rs', 'per'};

/// Splits a spoken order of several items into one phrase per item:
/// commas / "and" / "మరియు" / new lines, and — when the speaker gave none —
/// a new quantity after an item name ("10 kg kandi pappu 20 samosa").
/// [items] (optional) keep a number that is part of a name with it ("రెండు చికెన్ 65 ఒక బిర్యానీ").
List<String> askodoxSplitPosOrder(String text, [List<AskodoxPosItemRef> items = const []]) {
  final nameNumbers = _nameNumbers(items);
  final out = <String>[];
  for (final raw in _plain(text).split(RegExp(r'[,;\n]+|\s+and\s+|\s+మరియు\s+|\s+ఇంకా\s+|\s+plus\s+', caseSensitive: false))) {
    // "number 20 two" / "20 నంబర్ 2" -> "#20 2": the menu number stays one name-like token with its quantity.
    final chunk = raw.toLowerCase().replaceAllMapped(_itemNumberPattern, (m) => ' #${m.group(1) ?? m.group(2)} ');
    final tokens = chunk.trim().toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (tokens.isEmpty) continue;
    // Command words, fillers and a spoken price ("at 240", "240 per kg") belong to the item they are with.
    bool neutral(int i) {
      final w = tokens[i];
      if (_addWords.contains(w) || _removeWords.contains(w) || _fillerWords.contains(w) || _priceWords.contains(w)) return true;
      if (i > 0 && _priceWords.contains(tokens[i - 1])) return true;
      if (i + 1 < tokens.length && (tokens[i + 1] == 'per' || tokens[i + 1] == '/')) return true;
      return false;
    }

    final firstReal = [for (var i = 0; i < tokens.length; i++) if (!neutral(i)) i].firstOrNull;
    final qtyFirst = firstReal != null && _isQtyToken(tokens[firstReal]);
    var current = <String>[];
    var hasName = false;
    var hasQty = false;
    void flush() {
      if (current.isNotEmpty) out.add(current.join(' '));
      current = [];
      hasName = false;
      hasQty = false;
    }

    for (var i = 0; i < tokens.length; i++) {
      final w = tokens[i];
      if (neutral(i)) {
        current.add(w);
        continue;
      }
      final unit = _isUnitToken(w);
      // "chicken 65" when the shop has an item called that: the number belongs to the name.
      final qty = _isQtyToken(w) && !(hasName && i > 0 && _isNumber(w) && _isNameNumber(w, tokens[i - 1], nameNumbers));
      if (qtyFirst) {
        // "10 kg dal 20 samosa": a quantity after a name starts the next item.
        if (qty && hasName) flush();
      } else {
        // "dal 10 kg samosa 20": a name after the quantity (+unit) starts the next item.
        if (!qty && !unit && hasName && hasQty) flush();
      }
      current.add(w);
      if (qty) {
        hasQty = true;
      } else if (!unit) {
        hasName = true;
      }
    }
    flush();
  }
  return out;
}

/// Every item of a spoken / typed order, parsed on its own (see [askodoxSplitPosOrder]).
List<({String phrase, AskodoxPosCommand command})> askodoxParsePosOrder(String text, List<AskodoxPosItemRef> items) => [
      for (final phrase in askodoxSplitPosOrder(text, items)) (phrase: phrase, command: askodoxParsePosCommand(phrase, items)),
    ];

/// A word the person picked an item for is worth learning: 1-4 words, and none of the shop's OWN names fits it
/// (a tie between two biryanis is not taught: the shop keeps being asked which one).
bool askodoxIsNewName(String said, List<AskodoxPosItemRef> items) {
  final w = said.trim();
  if (w.isEmpty || w.split(RegExp(r'\s+')).length > 4) return false;
  final own = [for (final r in items) AskodoxPosItemRef(id: r.id, name: r.name, nameTe: r.nameTe, unit: r.unit)];
  return askodoxMatchItems(w, own).isEmpty && askodoxCleanItemNames([w], '', '').isNotEmpty;
}

