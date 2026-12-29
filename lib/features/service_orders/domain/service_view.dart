import '../../../core/i18n/app_words.dart';
// Marketplace wave 2 (owner 2026-12-11): the words and small sums the service-order and shop-extras screens share.
// Pure Dart so tests read them without a phone.

/// Every kind of "take it in and work on it" shop (keys match the server's service_orders.KINDS).
const askodoxServiceKinds = <String, (String, String)>{
  'laundry': ('Laundry / wash', 'లాండ్రీ / ఉతుకు'),
  'ironing': ('Ironing', 'ఇస్త్రీ'),
  'tailoring': ('Stitching / alteration', 'కుట్టు / ఆల్టరేషన్'),
  'printing': ('Printing / xerox', 'ప్రింట్ / జిరాక్స్'),
  'repair_phone': ('Phone repair', 'ఫోన్ రిపేర్'),
  'repair_tv': ('TV repair', 'టీవీ రిపేర్'),
  'repair_ac': ('AC repair / service', 'ఏసీ రిపేర్ / సర్వీస్'),
  'repair_appliance': ('Appliance repair', 'ఇంటి మెషీన్ల రిపేర్'),
  'vehicle_service': ('Bike / car service', 'బైక్ / కారు సర్వీస్'),
  'other_service': ('Other work', 'ఇతర పని'),
};

String askodoxServiceKindName(String key, bool te) {
  final k = askodoxServiceKinds[key] ?? askodoxServiceKinds['other_service']!;
  return te ? k.$2 : askodoxInWords(k.$1);
}

/// Where the job is, in the customer's words.
String askodoxServiceStatus(String status, bool te) => switch (status) {
      'asked' => askodoxWords(te, 'షాపు ధర చెప్పాలి', 'Waiting for the shop\'s price'),
      'quoted' => askodoxWords(te, 'ధర వచ్చింది — మీరు చెప్పాలి', 'Price received -- your answer'),
      'pickup' => askodoxWords(te, 'అవును అన్నారు — తీసుకోవాలి', 'You said yes -- to be collected'),
      'received' => askodoxWords(te, 'షాపుకి చేరింది', 'At the shop'),
      'working' => askodoxWords(te, 'పని జరుగుతోంది', 'Being worked on'),
      'ready' => askodoxWords(te, 'రెడీ', 'Ready'),
      'drop' => askodoxWords(te, 'తీసుకొస్తున్నారు', 'On the way to you'),
      'delivered' => askodoxWords(te, 'ఇచ్చేశారు', 'Delivered'),
      'declined' => askodoxWords(te, 'వద్దన్నారు', 'You said no'),
      'cancelled' => askodoxWords(te, 'రద్దు', 'Cancelled'),
      _ => status,
    };

/// The customer may still stop it themselves before the shop has it.
bool askodoxServiceCanCancel(String status) => const {'asked', 'quoted', 'pickup'}.contains(status);

/// When to collect (keys match the server's WHEN).
const askodoxServiceWhens = <String, (String, String)>{
  'now': ('As soon as possible', 'వీలైనంత త్వరగా'),
  'morning': ('Morning', 'ఉదయం'),
  'afternoon': ('Afternoon', 'మధ్యాహ్నం'),
  'evening': ('Evening', 'సాయంత్రం'),
  'tomorrow_morning': ('Tomorrow morning', 'రేపు ఉదయం'),
  'tomorrow_evening': ('Tomorrow evening', 'రేపు సాయంత్రం'),
};

/// The measures a tailor or a clothes shop writes, in the reader's words; the key is what is saved.
const askodoxMeasureWords = <String, (String, String)>{
  'chest': ('Chest', 'ఛాతీ'),
  'bust': ('Bust', 'బస్ట్'),
  'waist': ('Waist', 'నడుము'),
  'hip': ('Hip', 'హిప్'),
  'shoulder': ('Shoulder', 'భుజం'),
  'sleeve': ('Sleeve', 'చేతి పొడవు'),
  'neck': ('Neck', 'మెడ'),
  'length': ('Length', 'పొడవు'),
  'foot': ('Foot', 'పాదం'),
};

String askodoxMeasureWord(String key, bool te) {
  final w = askodoxMeasureWords[key];
  return w == null ? key : (te ? w.$2 : askodoxInWords(w.$1));
}

/// "నడుము" / "Waist" -> waist, so a shop's chart and a person's own measures meet; an own word stays as written.
String askodoxMeasureKey(String said) {
  final word = said.trim().toLowerCase();
  for (final e in askodoxMeasureWords.entries) {
    if (word == e.key || word == e.value.$2 || word == askodoxInWords(e.value.$1).toLowerCase()) return e.key;
  }
  return word;
}

/// "chest 36\nwaist 30" (or "chest: 36, waist: 30") -> {chest: 36, waist: 30}; bad lines are skipped.
Map<String, double> askodoxParseMeasures(String text) {
  final out = <String, double>{};
  for (final part in text.split(RegExp(r'[\n,;]'))) {
    final m = RegExp(r'^\s*([^\d:=]+?)\s*[:=]?\s*(\d+(?:\.\d+)?)\s*$').firstMatch(part);
    if (m == null) continue;
    final name = askodoxMeasureKey(m.group(1)!);
    final v = double.tryParse(m.group(2)!);
    if (name.isEmpty || v == null || v <= 0 || v > 400 || out.length >= 30) continue;
    out[name] = v;
  }
  return out;
}

/// Size chart rows typed one per line, numbers in the order of [measures]: "S 38 27" -> {size: S, values: {chest: 38,
/// length: 27}}. A line with no number is skipped; a repeated size keeps the first.
List<Map<String, Object>> askodoxParseChartRows(String text, List<String> measures) {
  final rows = <Map<String, Object>>[];
  final seen = <String>{};
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'[\s,]+')).where((p) => p.isNotEmpty).toList();
    if (parts.length < 2) continue;
    final size = parts.first;
    if (!seen.add(size.toLowerCase())) continue;
    final values = <String, double>{};
    for (var i = 0; i < measures.length && i + 1 < parts.length; i++) {
      final v = double.tryParse(parts[i + 1]);
      if (v != null && v > 0 && v <= 400) values[measures[i]] = v;
    }
    if (values.isNotEmpty) rows.add({'size': size, 'values': values});
    if (rows.length >= 20) break;
  }
  return rows;
}

/// "chest, length" -> [chest, length] (lower case, once each, at most 8).
List<String> askodoxParseMeasureNames(String text) {
  final out = <String>[];
  for (final p in text.split(RegExp(r'[,\n]'))) {
    final n = askodoxMeasureKey(p);
    if (n.isNotEmpty && !out.contains(n) && out.length < 8) out.add(n);
  }
  return out;
}

String askodoxRupeesText(int paise) {
  final r = paise / 100;
  return '₹${r == r.roundToDouble() ? r.toStringAsFixed(0) : r.toStringAsFixed(2)}';
}

/// The rough exchange range the app shows from the shop's own table; empty when the model is not in it.
String askodoxExchangeRange(int low, int high, bool te) {
  if (high <= 0) return askodoxWords(te, 'షాపు ధర చెబుతుంది.', 'The shop will tell you the price.');
  return te
      ? 'షాపు పట్టిక ప్రకారం సుమారు ${askodoxRupeesText(low)} – ${askodoxRupeesText(high)}'
      : askodoxFill("About {0} – {1} by the shop's own price table", [askodoxRupeesText(low), askodoxRupeesText(high)]);
}

String askodoxExchangeStatus(String status, bool te) => switch (status) {
      'asked' => askodoxWords(te, 'షాపు ధర చెప్పాలి', 'Waiting for the shop'),
      'offered' => askodoxWords(te, 'ధర వచ్చింది', 'Price received'),
      'accepted' => askodoxWords(te, 'అవును అన్నారు — షాపుకి తీసుకెళ్ళండి', 'Yes -- take it to the shop'),
      'declined' => askodoxWords(te, 'వద్దన్నారు', 'You said no'),
      'cancelled' => askodoxWords(te, 'రద్దు అయింది', 'Stopped'),
      _ => status,
    };
