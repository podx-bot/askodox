import '../../core/i18n/app_words.dart';
// Camera eyes phase 2, owner side: what the camera saw -> cards that fill the app on a yes (design section 4).
// Pure Dart (tests): the screen only draws these. F1 counter sales -> bills, F3 open + check-in reminder,
// F6 / F7 the day report lines and the words to say, F8 the counter-wait lines.

/// One weighing the camera phone saw on a sales scale (from a `sales` box).
class AskodoxEyesBookSale {
  const AskodoxEyesBookSale({
    required this.key,
    required this.day,
    required this.sec,
    required this.grams,
    required this.ix,
    this.productId = '',
    this.productName = '',
  });

  /// "yyyymmdd-sec-ix": also the bill's own key (`eyes-<key>`), so the same weighing is never billed twice.
  final String key, day, productId, productName;

  /// Seconds from the business day's midnight (can pass 24 h when the shop closes after midnight).
  final int sec, grams, ix;

  double get kg => grams / 1000;

  /// The weighing time as a UTC instant (the day is an IST date).
  DateTime get at => askodoxEyesSaleAt(day, sec);

  Map<String, Object?> toJson() => {
        'key': key,
        'day': day,
        'sec': sec,
        'g': grams,
        'ix': ix,
        if (productId.isNotEmpty) 'pid': productId,
        if (productName.isNotEmpty) 'pn': productName,
      };

  static AskodoxEyesBookSale? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final sec = int.tryParse('${raw['sec']}');
    final g = int.tryParse('${raw['g']}');
    final day = '${raw['day'] ?? ''}';
    if (sec == null || g == null || day.length != 10) return null;
    return AskodoxEyesBookSale(
      key: '${raw['key'] ?? ''}',
      day: day,
      sec: sec,
      grams: g,
      ix: int.tryParse('${raw['ix']}') ?? 0,
      productId: '${raw['pid'] ?? ''}',
      productName: '${raw['pn'] ?? ''}',
    );
  }
}

DateTime askodoxEyesSaleAt(String day, int sec) {
  final d = DateTime.tryParse('${day}T00:00:00Z') ?? DateTime.utc(2000);
  return d.add(Duration(seconds: sec)).subtract(const Duration(hours: 5, minutes: 30));
}

/// The rows of one `sales` box (`{t:'sales', day, s:[[sec, grams, ix]], spots:[{ix, product_id, product_name}]}`).
List<AskodoxEyesBookSale> askodoxEyesSalesFromBox(Map<String, Object?> box) {
  final day = '${box['day'] ?? ''}';
  if (day.length != 10 || DateTime.tryParse(day) == null) return const [];
  final spots = <int, Map>{};
  for (final s in (box['spots'] is List ? box['spots'] as List : const [])) {
    if (s is Map) spots[int.tryParse('${s['ix']}') ?? -1] = s;
  }
  final out = <AskodoxEyesBookSale>[];
  for (final r in (box['s'] is List ? box['s'] as List : const [])) {
    if (r is! List || r.length < 3) continue;
    final sec = int.tryParse('${r[0]}');
    final g = int.tryParse('${r[1]}');
    final ix = int.tryParse('${r[2]}');
    if (sec == null || g == null || ix == null || sec < 0 || sec > 2 * 86400 || g < 5 || g > 1000000) continue;
    final spot = spots[ix];
    out.add(AskodoxEyesBookSale(
      key: '${day.replaceAll('-', '')}-$sec-$ix',
      day: day,
      sec: sec,
      grams: g,
      ix: ix,
      productId: '${spot?['product_id'] ?? ''}',
      productName: '${spot?['product_name'] ?? ''}',
    ));
  }
  return out;
}

/// One weighed bill line of the day (`GET .../camera-eyes/weighed`).
class AskodoxEyesBillLine {
  const AskodoxEyesBillLine({required this.at, required this.kg, this.productId = '', this.txn = '', this.cancelled = false});

  final DateTime at;
  final double kg;
  final String productId, txn;
  final bool cancelled;

  static List<AskodoxEyesBillLine> list(Object? raw) => [
        for (final l in (raw is List ? raw : const []))
          if (l is Map && DateTime.tryParse('${l['at']}') != null && double.tryParse('${l['kg']}') != null)
            AskodoxEyesBillLine(
              at: DateTime.parse('${l['at']}').toUtc(),
              kg: double.parse('${l['kg']}'),
              productId: '${l['product_id'] ?? ''}',
              txn: '${l['txn'] ?? ''}',
              cancelled: l['cancelled'] == true,
            )
      ];
}

/// Camera weighings with no bill line (design F1). A camera-made bill matches its own weighing by key; the rest
/// match the nearest unused bill line from 2 min before to 30 min after, kg within 5% (at least 0.03 kg),
/// closest in time first. A cancelled bill still matches: that weighing happened and was billed once.
List<AskodoxEyesBookSale> askodoxEyesUnbilled(List<AskodoxEyesBookSale> sales, List<AskodoxEyesBillLine> lines) {
  final eyesKeys = {
    for (final l in lines)
      if (l.txn.startsWith('eyes-')) l.txn.substring(5)
  };
  final left = [for (final s in sales) if (!eyesKeys.contains(s.key)) s];
  final open = [for (final l in lines) if (!l.txn.startsWith('eyes-')) l];
  final pairs = <(int, int, int, double)>[]; // sale, line, |seconds|, |kg|
  for (var i = 0; i < left.length; i++) {
    final s = left[i];
    final at = s.at;
    final tol = s.kg * 0.05 < 0.03 ? 0.03 : s.kg * 0.05;
    for (var j = 0; j < open.length; j++) {
      final dt = open[j].at.difference(at).inSeconds;
      if (dt < -120 || dt > 1800) continue;
      final dk = (open[j].kg - s.kg).abs();
      if (dk > tol + 1e-9) continue;
      pairs.add((i, j, dt.abs(), dk));
    }
  }
  pairs.sort((a, b) => a.$3 != b.$3 ? a.$3.compareTo(b.$3) : a.$4.compareTo(b.$4));
  final usedSale = <int>{}, usedLine = <int>{};
  for (final p in pairs) {
    if (usedSale.contains(p.$1) || usedLine.contains(p.$2)) continue;
    usedSale.add(p.$1);
    usedLine.add(p.$2);
  }
  return [
    for (var i = 0; i < left.length; i++)
      if (!usedSale.contains(i)) left[i]
  ];
}

/// What the F1 card is: `learn` (the first week: only reports and asks "right?"), `offer` (shows the weighings
/// with no bill, each with cash / UPI / not a sale) or `report` (the day is closed: no bills can be made).
enum AskodoxEyesSalesMode { learn, offer, report }

class AskodoxEyesSalesCard {
  const AskodoxEyesSalesCard({
    required this.day,
    required this.mode,
    required this.cameraKg,
    required this.billKg,
    required this.missing,
  });

  final String day;
  final AskodoxEyesSalesMode mode;
  final double cameraKg, billKg;
  final List<AskodoxEyesBookSale> missing;

  double get missingKg => missing.fold<double>(0, (a, s) => a + s.kg);
}

/// The learning week: 7 days from the first day a sales scale was seen. After it the money offer starts only when
/// the owner said "yes, right" on at least 3 learning days.
bool askodoxEyesSalesLearning(String day, String scaleSince, int learnYes) {
  final a = DateTime.tryParse(scaleSince), b = DateTime.tryParse(day);
  if (a == null || b == null) return true;
  if (b.difference(a).inDays < 7) return true;
  return learnYes < 3;
}

/// The F1 card for [day], or null when the camera and the bills agree (no bill missing for more than 1 kg and 5%).
AskodoxEyesSalesCard? askodoxEyesSalesCardFor({
  required String day,
  required List<AskodoxEyesBookSale> sales,
  required List<AskodoxEyesBillLine> lines,
  required bool closed,
  required bool learning,
}) {
  final mine = [for (final s in sales) if (s.day == day) s];
  if (mine.isEmpty) return null;
  final missing = askodoxEyesUnbilled(mine, lines)..sort((a, b) => a.sec.compareTo(b.sec));
  final cameraKg = mine.fold<double>(0, (a, s) => a + s.kg);
  final billKg = lines.where((l) => !l.cancelled).fold<double>(0, (a, l) => a + l.kg);
  final missingKg = missing.fold<double>(0, (a, s) => a + s.kg);
  if (missing.isEmpty || missingKg <= 1 || missingKg <= cameraKg * 0.05) return null;
  return AskodoxEyesSalesCard(
    day: day,
    mode: closed
        ? AskodoxEyesSalesMode.report
        : learning
            ? AskodoxEyesSalesMode.learn
            : AskodoxEyesSalesMode.offer,
    cameraKg: cameraKg,
    billKg: billKg,
    missing: missing,
  );
}

/// The days that may get an F1 card, newest first: sales seen, not answered, the day over (its day report came, or
/// it is an earlier day) and within the 6 days the server still takes camera bills for.
List<String> askodoxEyesSalesDays({
  required Iterable<AskodoxEyesBookSale> sales,
  required Map<String, String> answers,
  required Set<String> reported,
  required String today,
}) {
  final t = DateTime.tryParse(today);
  final days = {for (final s in sales) s.day}.where((d) {
    if (answers.containsKey(d)) return false;
    if (d != today && t != null) {
      final x = DateTime.tryParse(d);
      if (x == null || t.difference(x).inDays > 6 || x.isAfter(t)) return false;
      return true;
    }
    return reported.contains(d);
  }).toList()
    ..sort((a, b) => b.compareTo(a));
  return days;
}

String askodoxEyesKg(double kg) {
  if (kg >= 100) return kg.round().toString();
  final s = kg.toStringAsFixed(kg >= 10 ? 1 : 2);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

/// "11 Dec" / "11 డిసెం" for a day that is not today.
String askodoxEyesDayName(String day, bool te) {
  final d = DateTime.tryParse(day);
  if (d == null) return day;
  const en = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const tel = ['జన', 'ఫిబ్ర', 'మార్చి', 'ఏప్రి', 'మే', 'జూన్', 'జులై', 'ఆగ', 'సెప్టెం', 'అక్టో', 'నవం', 'డిసెం'];
  return '${d.day} ${(te ? tel : en)[d.month - 1]}';
}

/// The F1 card's words.
String askodoxEyesSalesLine(AskodoxEyesSalesCard c, {required bool te, required String today}) {
  final when = c.day == today ? (askodoxWords(te, 'ఈ రోజు', 'Today')) : askodoxEyesDayName(c.day, te);
  final cam = askodoxEyesKg(c.cameraKg), bill = askodoxEyesKg(c.billKg), miss = askodoxEyesKg(c.missingKg);
  final n = c.missing.length;
  switch (c.mode) {
    case AskodoxEyesSalesMode.learn:
      return te
          ? '$when కెమెరా సేల్స్ కాటా సుమారు $cam kg, బిల్లుల్లో $bill kg. $n కాటాలు ($miss kg) బిల్లులో కనబడలేదు. '
              'ఇది సరైనదేనా? (నేర్చుకునే వారం: ఇప్పుడు బిల్లులు చేయను)'
          : '$when the camera saw about $cam kg on the sales scale, bills have $bill kg. $n weighings ($miss kg) '
              'have no bill. Is this right? (Learning week: no bills made yet)';
    case AskodoxEyesSalesMode.offer:
      return te
          ? '$when సేల్స్ కాటా సుమారు $cam kg చూసింది, బిల్లుల్లో $bill kg. $n కాటాలు ($miss kg) బిల్లులో కనబడలేదు. చూపించనా?'
          : '$when the sales scale saw about $cam kg, bills have $bill kg. $n weighings ($miss kg) have no bill. Show them?';
    case AskodoxEyesSalesMode.report:
      return te
          ? '$when రోజు ముగింపు అయింది: కెమెరా $cam kg, బిల్లులు $bill kg. $n కాటాలు ($miss kg) బిల్లు లేకుండా. (కెమెరా అంచనా)'
          : '$when is closed: camera $cam kg, bills $bill kg. $n weighings ($miss kg) without a bill. (Camera estimate)';
  }
}

/// "10:42" in IST.
String askodoxEyesClockOf(DateTime utc) {
  final l = utc.toUtc().add(const Duration(hours: 5, minutes: 30));
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// One row of the "no bill" list: "10:42 · 1.25 kg · Chicken · ≈₹275".
String askodoxEyesSaleRowLine(AskodoxEyesBookSale s, {String item = '', int? pricePaise, String unit = 'kg'}) {
  final parts = [askodoxEyesClockOf(s.at), '${askodoxEyesKg(s.kg)} kg'];
  if (item.isNotEmpty) parts.add(item);
  if (pricePaise != null && pricePaise > 0) {
    final paise = unit == 'g' ? s.grams * pricePaise : (s.kg * pricePaise).round();
    parts.add('≈₹${(paise / 100).round()}');
  }
  return parts.join(' · ');
}

/// A bill row for `POST .../camera-eyes/sales-bills` (the weighing's own time, IST).
Map<String, Object?> askodoxEyesBillRow(AskodoxEyesBookSale s, String productId, String method) {
  final l = s.at.add(const Duration(hours: 5, minutes: 30));
  String two(int v) => v.toString().padLeft(2, '0');
  return {
    'key': s.key,
    'at': '${l.year}-${two(l.month)}-${two(l.day)}T${two(l.hour)}:${two(l.minute)}:${two(l.second)}+05:30',
    'kg': s.kg,
    'product_id': productId,
    'method': method,
  };
}

// ------------------------------------------------------------------------------------------------ F3 open + check-in

class AskodoxEyesOpenCard {
  const AskodoxEyesOpenCard({required this.opened, required this.checkedIn, required this.notIn});

  /// "08:52" (the first movement inside the working day).
  final String opened;
  final int checkedIn;
  final List<String> notIn;
}

/// "08:52" from the camera phone's wall time "2026-12-11T08:52:00".
String askodoxEyesWallClock(String wall) => wall.length >= 16 ? wall.substring(11, 16) : wall;

/// The F3 card: only after the shop opened (camera), after the check-in time + grace, and when someone on the roll
/// (not delivery, not on leave) has not checked in. [today] is `GET /attendance/today`; [nowIst] is IST wall time.
AskodoxEyesOpenCard? askodoxEyesOpenCardFor({
  required String? openedWall,
  required Map<String, Object?>? today,
  required DateTime nowIst,
}) {
  if (openedWall == null || openedWall.length < 16 || today == null || today['boss'] != true) return null;
  final st = today['settings'] is Map ? today['settings'] as Map : const {};
  final start = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch('${st['start_time'] ?? '09:00'}');
  final grace = int.tryParse('${st['grace_min'] ?? 0}') ?? 0;
  if (start != null) {
    final at = DateTime(nowIst.year, nowIst.month, nowIst.day, int.parse(start.group(1)!), int.parse(start.group(2)!))
        .add(Duration(minutes: grace));
    if (nowIst.isBefore(at)) return null;
  }
  if (openedWall.substring(0, 10) != '${today['date'] ?? ''}') return null;
  var inCount = 0;
  final notIn = <String>[];
  for (final p in (today['people'] is List ? today['people'] as List : const [])) {
    if (p is! Map || p['role'] == 'delivery') continue;
    if (p['today'] != null) {
      if (p['today'] is Map && (p['today'] as Map)['status'] != 'leave') inCount++;
      continue;
    }
    final name = '${p['name'] ?? ''}'.trim();
    notIn.add(name.isEmpty ? '…${p['ref'] ?? ''}' : name);
  }
  if (notIn.isEmpty) return null;
  return AskodoxEyesOpenCard(opened: askodoxEyesWallClock(openedWall), checkedIn: inCount, notIn: notIn);
}

String askodoxEyesOpenLine(AskodoxEyesOpenCard c, bool te) {
  final names = c.notIn.take(4).join(', ') + (c.notIn.length > 4 ? ' …' : '');
  return te
      ? 'ఈ రోజు షాప్ ${c.opened} కి తెరిచారు (కెమెరా). హాజరు ${c.checkedIn} మంది. ఇంకా హాజరు వేయనివాళ్లు '
          '${c.notIn.length}: $names. గుర్తుచేయనా?'
      : 'The shop opened at ${c.opened} today (camera). ${c.checkedIn} checked in. Not checked in yet: '
          '${c.notIn.length}: $names. Remind them?';
}

/// After the reminder: who got it, who has no app (the boss tells them).
String askodoxEyesRemindLine(Map<String, Object?> out, bool te) {
  final sent = int.tryParse('${out['sent']}') ?? 0;
  final noApp = [for (final n in (out['no_app'] is List ? out['no_app'] as List : const [])) '$n'];
  final already = (out['already'] is List ? out['already'] as List : const []).length;
  final parts = <String>[
    te ? '$sent మందికి గుర్తు పంపాను.' : 'Reminded $sent.',
    if (already > 0) te ? '$already మందికి ఈ రోజు ముందే పంపాను.' : '$already were already reminded today.',
    if (noApp.isNotEmpty)
      te ? '${noApp.join(', ')} కి ASKODOX యాప్ లేదు: మీరే చెప్పండి.' : '${noApp.join(', ')} have no ASKODOX app: please tell them.',
    askodoxWords(te, 'హాజరు వాళ్లే వేసుకోవాలి, నేను వేయను.', 'They still check in themselves; I never mark it.'),
  ];
  return parts.join(' ');
}

// ------------------------------------------------------------------------------------------------ F6 / F7 day report

String _mins(int s, bool te) {
  final m = (s / 60).round();
  if (m < 60) return te ? '$m ని' : '$m min';
  final h = m ~/ 60, r = m % 60;
  return te ? '$h గం${r > 0 ? ' $r ని' : ''}' : '$h h${r > 0 ? ' $r min' : ''}';
}

/// The day report's lines (design F6 / F7) from a `day` box. [names] = place key -> (te, en) from the plan.
List<String> askodoxEyesDayLines(Map<String, Object?> box,
    {required bool te, Map<String, (String, String)> names = const {}, String startTime = ''}) {
  String name(String k) => names[k] == null ? k : (te ? names[k]!.$1 : names[k]!.$2);
  final out = <String>[];
  final opened = '${box['opened'] ?? ''}', closed = '${box['closed'] ?? ''}';
  if (opened.isNotEmpty || closed.isNotEmpty) {
    final late = startTime.length >= 5 && opened.length >= 5 && opened.compareTo(startTime.substring(0, 5)) > 0;
    out.add(te
        ? [
            if (opened.isNotEmpty) 'షాప్ $opened కి తెరిచారు${startTime.length >= 5 ? ' (check-in time ${startTime.substring(0, 5)}${late ? ', ఆలస్యం' : ''})' : ''}',
            if (closed.isNotEmpty) '$closed కి మూశారు',
          ].join(', ')
        : [
            if (opened.isNotEmpty) 'Opened at $opened${startTime.length >= 5 ? ' (check-in time ${startTime.substring(0, 5)}${late ? ', late' : ''})' : ''}',
            if (closed.isNotEmpty) 'closed at $closed',
          ].join(', '));
  }
  final visits = box['visits'] is Map ? box['visits'] as Map : const {};
  final peaks = box['peaks'] is Map ? box['peaks'] as Map : const {};
  for (final e in visits.entries) {
    final row = e.value is List ? [for (final v in e.value as List) int.tryParse('$v') ?? 0] : const <int>[];
    if (row.length < 4 || row[0] == 0) continue;
    final k = '${e.key}', n = row[0], avg = row[1], max = row[2], busy = row[3];
    switch (k) {
      case 'queue':
        out.add(te
            ? '${name(k)}: $n సార్లు, సగటు ${_mins(avg, te)} వేచి ఉన్నారు (ఎక్కువ ${_mins(max, te)})'
            : '${name(k)}: $n times, waited ${_mins(avg, te)} on average (longest ${_mins(max, te)})');
      case 'chair' || 'bay' || 'kitchen':
        out.add(te ? '${name(k)} బిజీ ${_mins(busy, te)} ($n సార్లు)' : '${name(k)} busy ${_mins(busy, te)} ($n times)');
      case 'floor':
        final p = int.tryParse('${peaks[k] ?? 0}') ?? 0;
        out.add(te
            ? '${name(k)} లో ${_mins(busy, te)} మనుషులు ఉన్నారు${p > 0 ? ', ఒకేసారి ఎక్కువ సుమారు $p' : ''}'
            : '${name(k)}: people there for ${_mins(busy, te)}${p > 0 ? ', at most about $p at once' : ''}');
      default:
        out.add(te
            ? '${name(k)}: $n సార్లు, సగటు ${_mins(avg, te)}, మొత్తం ${_mins(busy, te)}'
            : '${name(k)}: $n times, ${_mins(avg, te)} on average, ${_mins(busy, te)} in all');
    }
  }
  final tables = [
    for (final t in (box['tables'] is List ? box['tables'] as List : const []))
      if (t is Map && (int.tryParse('${t['visits']}') ?? 0) > 0) t
  ];
  if (tables.isNotEmpty) {
    final parts = [
      for (final t in tables.take(8))
        '${t['name'] ?? ''} ${t['visits']}${te ? ' సార్లు' : 'x'} (${_mins(int.tryParse('${t['busy_s']}') ?? 0, te)})'
    ];
    out.add('${askodoxWords(te, 'టేబుల్స్', 'Tables')}: ${parts.join(', ')}${tables.length > 8 ? ' …' : ''}');
  }
  final drawer = int.tryParse('${box['drawer'] ?? 0}') ?? 0;
  if (drawer > 0) out.add(te ? 'డ్రాయర్ సుమారు $drawer సార్లు తెరిచారు' : 'The drawer opened about $drawer times');
  final door = int.tryParse('${box['door_in'] ?? 0}') ?? 0;
  if (door > 0) out.add(te ? 'తలుపు దగ్గర సుమారు $door మంది లోపలికి' : 'About $door came in at the door');
  final salesN = int.tryParse('${box['sales_n'] ?? 0}') ?? 0;
  final salesG = int.tryParse('${box['sales_g'] ?? 0}') ?? 0;
  if (salesN > 0) {
    out.add(te
        ? 'సేల్స్ కాటా: $salesN కాటాలు, సుమారు ${askodoxEyesKg(salesG / 1000)} kg'
        : 'Sales scale: $salesN weighings, about ${askodoxEyesKg(salesG / 1000)} kg');
  }
  return out;
}

/// The words to say for the day report (the voice reads these).
String askodoxEyesDaySay(String day, List<String> lines, bool te) {
  if (lines.isEmpty) return '';
  final head = te ? '${askodoxEyesDayName(day, te)} కెమెరా రిపోర్ట్.' : 'Camera report for ${askodoxEyesDayName(day, te)}.';
  return '$head ${lines.join('. ')}. ${askodoxWords(te, 'ఇవి కెమెరా అంచనాలు.', 'These are camera estimates.')}';
}

/// Today's "waiting at the counter" times (design F8), newest last, at most 6.
List<String> askodoxEyesWaitTimes(List<String> waits, String today) => [
      for (final w in waits)
        if (w.length >= 16 && w.substring(0, 10) == today) askodoxEyesWallClock(w)
    ].reversed.take(6).toList().reversed.toList();
