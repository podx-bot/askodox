import '../../core/i18n/app_words.dart';
// ☰ menu "what you need now" (owner 2026-12-04, design canvas 5bESMSB6GfavZMmBge4vKB): ASKODOX picks the top places
// itself from how much the person opens each one and the time of day, so nobody has to learn press-and-hold first.
// Pins the person made always come first; nothing is pinned by the app (owner 2026-12-01 rule stays).

/// One place the menu can show: [key] = its widget key, [value] = the route / menu value it opens.
class AskodoxMenuPlace {
  const AskodoxMenuPlace(this.key, this.label, this.value);
  final String key, label, value;
}

/// How many places the "now" grid shows (pins included).
const askodoxMenuPicksShown = 4;

/// The places in the order they are shown: most opened first (page-use counts keyed `menu:<value>`), then the
/// time-of-day order: on the business side the money / day-close places come first in the evening (18:00+), the
/// business pages first in the morning; on the personal side the chat leads in the morning, money in the evening.
/// [pinned] values are left out (the pins sit in front of these).
List<AskodoxMenuPlace> askodoxRankMenuPlaces(
  List<AskodoxMenuPlace> places, {
  required Map<String, int> uses,
  required int hour,
  required bool seller,
  Set<String> pinned = const {},
}) {
  final evening = hour >= 18 || hour < 4;
  int timeRank(AskodoxMenuPlace p) {
    final money = p.value.startsWith('/money');
    final side = p.value == '/mode';
    final chat = p.value == '/';
    if (seller) {
      if (evening) return money ? 0 : (side ? 1 : 2);
      return side ? 0 : (money ? 1 : 2);
    }
    if (evening) return money ? 0 : (chat ? 1 : 2);
    return chat ? 0 : (money ? 1 : 2);
  }

  final order = {for (var i = 0; i < places.length; i++) places[i].key: i};
  final list = [for (final p in places) if (!pinned.contains(p.value)) p]..sort((a, b) {
      final u = (uses['menu:${b.value}'] ?? 0).compareTo(uses['menu:${a.value}'] ?? 0);
      if (u != 0) return u;
      final t = timeRank(a).compareTo(timeRank(b));
      if (t != 0) return t;
      return order[a.key]!.compareTo(order[b.key]!);
    });
  return list;
}

/// The short reason under a picked place: opened often, or right for this time of day.
String askodoxMenuPickWhy(AskodoxMenuPlace p, {required Map<String, int> uses, required int hour, required bool te}) {
  final n = uses['menu:${p.value}'] ?? 0;
  if (n >= 2) return askodoxWords(te, 'మీరు ఎక్కువ వాడేది', 'You open this often');
  final evening = hour >= 18 || hour < 4;
  if (p.value.startsWith('/money')) return evening ? (askodoxWords(te, 'రోజు లెక్క సమయం', 'Time for the day\'s total')) : (askodoxWords(te, 'డబ్బు వివరాలు', 'Your money'));
  if (p.value == '/') return askodoxWords(te, 'ఏదైనా అడగండి', 'Ask anything');
  return '';
}
