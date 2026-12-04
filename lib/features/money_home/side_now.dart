// "ఇప్పుడు ముందు" (owner 2026-12-04, design canvas 5bESMSB6GfavZMmBge4vKB, page "పేజీలు — AI ఆర్డర్"): on the నేను /
// నా బిజినెస్ pages ASKODOX puts the pages the person needs now in one row on top -- most opened first, then the time
// of day. The person's own arrangement below is never changed; one tap ("నా ఆర్డర్ ఉంచు") hides the row.

/// How many pages the row shows.
const askodoxSideNowShown = 4;

/// The prefs key of the person's "నా ఆర్డర్ ఉంచు" choice (per side).
String askodoxSideNowOffKey(bool seller) => 'askodox.sidenow.off.v1.${seller ? 'seller' : 'buyer'}';

/// Pages that fit a time of day when nothing was opened yet: morning = start the day, daytime = the counter,
/// evening = close the day. Ids that the side does not have are simply skipped.
List<String> askodoxSideNowDefaults({required bool seller, required int hour}) {
  if (seller) {
    if (hour >= 18 || hour < 4) return const ['s.day', 's.sales', 's.dues', 's.cashbook', 's.bill'];
    if (hour < 11) return const ['s.stock', 's.attendance', 's.orders', 's.bill', 's.menu'];
    return const ['s.bill', 's.orders', 's.voice', 's.dues', 's.customers'];
  }
  if (hour >= 18 || hour < 4) return const ['b.voice', 'b.bills', 'b.kitchen', 'b.dues', 'b.qr'];
  return const ['b.voice', 'b.dues', 'b.bills', 'b.qr', 'b.updates'];
}

/// The page ids for the row: most opened first ([uses] keyed `money:<scope>:<id>`, [scope] = shop id or `me`), then
/// the time-of-day defaults, then nothing more (the row may hold fewer). Only ids in [available] are used.
List<String> askodoxSideNowIds({
  required List<String> available,
  required Map<String, int> uses,
  required String scope,
  required bool seller,
  required int hour,
  int shown = askodoxSideNowShown,
}) {
  final have = available.toSet();
  final used = [
    for (final id in available)
      if ((uses['money:$scope:$id'] ?? 0) > 0) id
  ]..sort((a, b) => (uses['money:$scope:$b'] ?? 0).compareTo(uses['money:$scope:$a'] ?? 0));
  final out = <String>[];
  for (final id in [...used, ...askodoxSideNowDefaults(seller: seller, hour: hour)]) {
    if (out.length >= shown) break;
    if (have.contains(id) && !out.contains(id)) out.add(id);
  }
  return out;
}
