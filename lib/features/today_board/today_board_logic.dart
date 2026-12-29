import '../../core/i18n/app_words.dart';
// The today board (owner 2026-12-19, "అన్నీ ఇప్పుడే పెట్టు" on the five board ideas): pure rules, no widgets, no network.
// Ideas only came from a "Life Planner" reel; nothing of its code or look is used.

/// Where the shop's day is now: before opening, open (morning / afternoon / evening) or closed for the night.
enum AskodoxShopPhase { beforeOpen, morning, afternoon, evening, closed }

/// "09:00" -> minutes after midnight; a bad value -> [fallback].
int askodoxBoardMinutes(Object? hhmm, int fallback) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})').firstMatch('${hhmm ?? ''}'.trim());
  if (m == null) return fallback;
  final h = int.parse(m.group(1)!), min = int.parse(m.group(2)!);
  if (h > 23 || min > 59) return fallback;
  return h * 60 + min;
}

/// The shop's hours as read from attendance settings (start / end), 09:00 - 21:00 when none are set. A closing time
/// before the opening time means the shop closes after midnight.
class AskodoxShopHours {
  const AskodoxShopHours(this.open, this.close);
  factory AskodoxShopHours.from(Object? start, Object? end) =>
      AskodoxShopHours(askodoxBoardMinutes(start, 9 * 60), askodoxBoardMinutes(end, 21 * 60));
  final int open;
  final int close;

  int get length {
    final l = close - open;
    return l <= 0 ? l + 24 * 60 : l;
  }

  /// Minutes since opening at [now], or -1 when the shop is not open.
  int sinceOpen(DateTime now) {
    final m = now.hour * 60 + now.minute;
    final d = (m - open) % (24 * 60);
    return d < length ? d : -1;
  }

  AskodoxShopPhase phase(DateTime now) {
    final since = sinceOpen(now);
    if (since < 0) {
      final m = now.hour * 60 + now.minute;
      // Before opening the same morning (up to 6 hours ahead) = waiting to open; otherwise the night.
      final toOpen = (open - m) % (24 * 60);
      return toOpen <= 6 * 60 ? AskodoxShopPhase.beforeOpen : AskodoxShopPhase.closed;
    }
    if (now.hour < 12) return AskodoxShopPhase.morning;
    if (now.hour < 16) return AskodoxShopPhase.afternoon;
    return AskodoxShopPhase.evening;
  }

  /// 0..1 of the open day already gone (the ring); 0 before opening, 1 after closing.
  double done(DateTime now) {
    final since = sinceOpen(now);
    if (since < 0) return phase(now) == AskodoxShopPhase.beforeOpen ? 0 : 1;
    return since / length;
  }
}

/// "3 గం 20 ని" / "3 h 20 min".
String askodoxBoardSpan(int minutes, {required bool te}) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return te ? '$m ని' : askodoxFill('{0} min', [m]);
  if (m == 0) return te ? '$h గం' : askodoxFill('{0} h', [h]);
  return te ? '$h గం $m ని' : askodoxFill('{0} h {1} min', [h, m]);
}

/// The big line on the sky banner and the small line in the ring.
(String, String) askodoxBoardSkyWords(AskodoxShopHours hours, DateTime now, {required bool te}) {
  final phase = hours.phase(now);
  final since = hours.sinceOpen(now);
  switch (phase) {
    case AskodoxShopPhase.beforeOpen:
      final toOpen = (hours.open - (now.hour * 60 + now.minute)) % (24 * 60);
      return (askodoxWords(te, 'శుభోదయం!', 'Good morning!'),
          te ? 'తెరిచేందుకు ${askodoxBoardSpan(toOpen, te: true)}' : askodoxFill('Opens in {0}', [askodoxBoardSpan(toOpen, te: false)]));
    case AskodoxShopPhase.closed:
      return (askodoxWords(te, 'షాప్ మూసే సమయం అయింది', 'Shop time is over for today'), askodoxWords(te, 'రేపు మళ్ళీ', 'See you tomorrow'));
    case AskodoxShopPhase.morning:
    case AskodoxShopPhase.afternoon:
    case AskodoxShopPhase.evening:
      final hello = switch (phase) {
        AskodoxShopPhase.morning => askodoxWords(te, 'శుభోదయం!', 'Good morning!'),
        AskodoxShopPhase.afternoon => askodoxWords(te, 'శుభ మధ్యాహ్నం!', 'Good afternoon!'),
        _ => askodoxWords(te, 'శుభ సాయంత్రం!', 'Good evening!'),
      };
      final left = hours.length - since;
      return (
        '$hello\n${te ? 'షాప్ తెరిచి ${askodoxBoardSpan(since, te: true)}' : askodoxFill('Open for {0}', [askodoxBoardSpan(since, te: false)])}',
        te ? 'మూసేందుకు ${askodoxBoardSpan(left, te: true)}' : askodoxFill('Closes in {0}', [askodoxBoardSpan(left, te: false)]),
      );
  }
}

/// ₹ with Indian grouping, whole rupees: 1234567 paise -> "₹12,345".
String askodoxBoardRupees(int paise) {
  final r = (paise / 100).round();
  final s = r.abs().toString();
  String grouped;
  if (s.length <= 3) {
    grouped = s;
  } else {
    final last3 = s.substring(s.length - 3);
    var rest = s.substring(0, s.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    grouped = '${parts.join(',')},$last3';
  }
  return '${r < 0 ? '-' : ''}₹$grouped';
}

/// The target ASKODOX offers for this month: last month + 10 %, rounded up to ₹1,000; none without last month.
int askodoxBoardTargetSuggestion(int lastMonthPaise) {
  if (lastMonthPaise <= 0) return 0;
  const step = 100000; // ₹1,000
  final raw = (lastMonthPaise * 1.1).round();
  return ((raw + step - 1) ~/ step) * step;
}

/// Days in [now]'s month left after today, today included.
int askodoxBoardDaysLeft(DateTime now) => DateTime(now.year, now.month + 1, 0).day - now.day + 1;

/// What to put aside today so the jar is full by the month's end; 0 when full. Rounded up to ₹10.
int askodoxBoardDailySave(int goalPaise, int savedPaise, DateTime now) {
  final left = goalPaise - savedPaise;
  if (left <= 0) return 0;
  final daily = (left / askodoxBoardDaysLeft(now)).ceil();
  const step = 1000;
  return ((daily + step - 1) ~/ step) * step;
}

/// One day in the attendance garden.
enum AskodoxBloom { flower, bud, leave, grass, none }

/// A day's attendance -> the plant: on time = flower, late = bud, leave / half = leaf, absent = grass, no record = none.
AskodoxBloom askodoxBoardBloom(Object? att) {
  if (att is! Map) return AskodoxBloom.none;
  final status = '${att['status'] ?? ''}'.toUpperCase();
  final late = int.tryParse('${att['late_min'] ?? 0}') ?? 0;
  if (status == 'P' || status == 'OT') return late > 0 ? AskodoxBloom.bud : AskodoxBloom.flower;
  if (status == 'LEAVE' || status == 'HALF') return AskodoxBloom.leave;
  if (status == 'A') return AskodoxBloom.grass;
  return AskodoxBloom.none;
}

/// The 7 days ending today, oldest first, as "YYYY-MM-DD".
List<String> askodoxBoardWeek(DateTime now) => [
      for (var i = 6; i >= 0; i--)
        () {
          final d = DateTime(now.year, now.month, now.day).subtract(Duration(days: i));
          return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
        }(),
    ];

/// The months a week touches ("YYYY-MM"), so attendance is read once per month.
List<String> askodoxBoardWeekMonths(DateTime now) =>
    {for (final d in askodoxBoardWeek(now)) d.substring(0, 7)}.toList();
