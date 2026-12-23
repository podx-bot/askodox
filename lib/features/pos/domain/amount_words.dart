/// Amounts the way people buy: half a kilo, half a dozen, two మూర of flowers (owner 2026-12-24).
library;

/// Units a part of which is sold; a plate, a piece or a pack is always whole.
const askodoxPartUnits = {'kg', 'l', 'm', 'moora', 'dozen'};

bool askodoxTakesParts(Object? unit) => askodoxPartUnits.contains('${unit ?? ''}'.trim().toLowerCase());

/// Every unit an item can be sold by: code -> (Telugu, Hindi, English).
const askodoxUnitNames = <String, (String, String, String)>{
  'pcs': ('పీసు', 'पीस', 'piece'),
  'kg': ('కిలో', 'किलो', 'kg'),
  'g': ('గ్రాము', 'ग्राम', 'gram'),
  'l': ('లీటరు', 'लीटर', 'litre'),
  'ml': ('ఎంఎల్', 'मिली', 'ml'),
  'm': ('మీటరు', 'मीटर', 'metre'),
  'moora': ('మూర', 'हाथ', 'moora'),
  'dozen': ('డజను', 'दर्जन', 'dozen'),
  'pair': ('జత', 'जोड़ी', 'pair'),
  'pack': ('ప్యాకెట్', 'पैकेट', 'packet'),
  'box': ('బాక్స్', 'बॉक्स', 'box'),
  'bunch': ('కట్ట', 'गुच्छा', 'bunch'),
  'bag': ('బస్తా', 'बोरी', 'bag'),
  'bottle': ('బాటిల్', 'बोतल', 'bottle'),
  'tray': ('ట్రే', 'ट्रे', 'tray'),
  'plate': ('ప్లేట్', 'प्लेट', 'plate'),
  'hour': ('గంట', 'घंटा', 'hour'),
  'service': ('సర్వీస్', 'सर्विस', 'service'),
};

String askodoxUnitName(Object? unit, String lang) {
  final u = '${unit ?? ''}'.trim().toLowerCase();
  final n = askodoxUnitNames[u];
  if (n == null) return u;
  return lang == 'te' ? n.$1 : (lang == 'hi' ? n.$2 : n.$3);
}

/// 2.0 -> 2, 0.5 -> 0.5; never finer than a gram.
num askodoxCleanQty(num q) {
  final milli = (q * 1000).round();
  return milli % 1000 == 0 ? milli ~/ 1000 : milli / 1000;
}

/// The amount a customer's cart takes: whole for counted items (at least 1), up to 50.
num askodoxCartQty(num q, {required bool parts}) {
  if (!q.isFinite || q <= 0) return 1;
  final n = parts ? askodoxCleanQty(q) : (q.round() < 1 ? 1 : q.round());
  return n > 50 ? 50 : (n <= 0 ? 1 : n);
}

/// Price x amount in paise, rounded the way the server does.
int askodoxAmountPaise(int pricePaise, num q) => pricePaise * (q * 1000).round() ~/ 1000;

/// The amount after one tap on - / +: kilos, dozens and మూర go by half (and down to a quarter), counted items by one. 0 = take it off.
num askodoxNextQty(num q, {required bool up, required bool parts}) {
  if (!parts) return up ? q + 1 : q - 1;
  if (up) return q < 0.5 ? 0.5 : askodoxCleanQty(q + 0.5);
  if (q > 0.5) return askodoxCleanQty(q - 0.5);
  return q > 0.25 ? 0.25 : 0;
}

/// A plain number: 2, 0.5, 1.25.
String askodoxQtyNumber(Object? q) => q is num ? '${askodoxCleanQty(q)}' : '1';

/// The amount as people say it: "అర కిలో", "300 గ్రాములు", "2.5 కిలోలు"; counted items keep the bare number.
String askodoxAmountWords(num q, Object? unit, String lang) {
  final u = '${unit ?? ''}'.trim().toLowerCase();
  if (!askodoxPartUnits.contains(u)) return askodoxQtyNumber(q);
  final milli = (q * 1000).round();
  final w = switch (lang) {
    'te' => const (
        parts: {250: 'పావు', 500: 'అర', 750: 'ముప్పావు'},
        one: {'kg': 'కిలో', 'l': 'లీటరు', 'm': 'మీటరు', 'moora': 'మూర', 'dozen': 'డజను'},
        many: {'kg': 'కిలోలు', 'l': 'లీటర్లు', 'm': 'మీటర్లు', 'moora': 'మూరలు', 'dozen': 'డజన్లు'},
        small: {'kg': 'గ్రాములు', 'l': 'ఎంఎల్', 'dozen': 'పీసులు'}
      ),
    'hi' => const (
        parts: {250: 'पाव', 500: 'आधा', 750: 'पौना'},
        one: {'kg': 'किलो', 'l': 'लीटर', 'm': 'मीटर', 'moora': 'हाथ', 'dozen': 'दर्जन'},
        many: {'kg': 'किलो', 'l': 'लीटर', 'm': 'मीटर', 'moora': 'हाथ', 'dozen': 'दर्जन'},
        small: {'kg': 'ग्राम', 'l': 'मिली', 'dozen': 'पीस'}
      ),
    _ => const (
        parts: {250: 'quarter', 500: 'half', 750: 'three quarter'},
        one: {'kg': 'kg', 'l': 'litre', 'm': 'metre', 'moora': 'moora', 'dozen': 'dozen'},
        many: {'kg': 'kg', 'l': 'litres', 'm': 'metres', 'moora': 'moora', 'dozen': 'dozen'},
        small: {'kg': 'grams', 'l': 'ml', 'dozen': 'pieces'}
      ),
  };
  // 0.25 dozen is said "3 pieces"; only half and whole dozens keep the word.
  if (u == 'dozen' && milli % 500 != 0) return '${(milli * 12 / 1000).round()} ${w.small[u]}';
  if (w.parts.containsKey(milli)) return '${w.parts[milli]} ${w.one[u]}';
  if (milli < 1000 && w.small.containsKey(u)) return '$milli ${w.small[u]}';
  return '${askodoxQtyNumber(q)} ${milli == 1000 ? w.one[u] : w.many[u]}';
}
