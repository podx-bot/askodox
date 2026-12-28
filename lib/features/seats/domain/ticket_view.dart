/// Owner 2026-12-11 ("BookMyShow marichi poyam"): pure helpers for the ticket screens (gate QR, repeat shows,
/// shows near me). Kept free of Flutter so they are tested on their own.
library;
import '../../../core/i18n/how_many.dart';
import '../../../core/i18n/app_words.dart';

const askodoxTicketPrefix = 'ASKODOX-TICKET:';

final _ticketQr = RegExp(r'^ASKODOX-TICKET:tk_[0-9a-f]{20}\.[A-Za-z0-9_\-]{8,40}$', caseSensitive: false);

/// True when [text] is a ticket's gate QR (`ASKODOX-TICKET:<id>.<token>`), not an order or payment QR.
bool askodoxIsTicketQr(String text) => _ticketQr.hasMatch(text.trim());

/// "11, 2pm, 18:30, 9.15" -> ['11:00', '14:00', '18:30', '09:15'] (sorted, no repeats).
/// A bare hour 1-7 is read as the afternoon / evening (shows rarely start at 2 AM); the owner sees the times
/// before అవును. Null when any part is not a time or there are none / more than 8.
List<String>? askodoxParseShowTimes(String text) {
  final parts = text.split(RegExp(r'[,;\s]+')).where((p) => p.trim().isNotEmpty).toList();
  if (parts.isEmpty) return null;
  final out = <String>{};
  // "2 pm" typed with a space: join a lone am / pm to the part before it.
  final joined = <String>[];
  for (final p in parts) {
    final low = p.toLowerCase();
    if ((low == 'am' || low == 'pm') && joined.isNotEmpty) {
      joined[joined.length - 1] = '${joined.last}$low';
    } else {
      joined.add(low);
    }
  }
  for (final p in joined) {
    final m = RegExp(r'^(\d{1,2})(?:[:.](\d{2}))?(am|pm)?$').firstMatch(p);
    if (m == null) return null;
    var h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2) ?? '0');
    final ampm = m.group(3);
    if (min > 59) return null;
    if (ampm != null) {
      if (h < 1 || h > 12) return null;
      h = h % 12 + (ampm == 'pm' ? 12 : 0);
    } else if (m.group(2) == null && h >= 1 && h <= 7) {
      h += 12;
    }
    if (h > 23) return null;
    out.add('${h.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}');
  }
  if (out.length > 8) return null;
  return out.toList()..sort();
}

/// The one line the owner says yes to before repeat shows are made (owner 2026-12-20: no ఆపు).
String askodoxRepeatSummary({required String title, required List<String> times, required int days, required int rupees,
    required bool te}) {
  final total = times.length * days;
  return te
      ? '$title: రోజూ ${times.join(', ')} · ${askodoxHowMany(days, 'రోజు', 'రోజులు')} · ₹$rupees. మొత్తం $total షోలు పెట్టనా? అవును / సరిచెయ్యి / కాదు'
      : askodoxFill('{0}: daily at {1} · {2} days · ₹{3}. Make {4} shows? Yes / Change / No', [title, times.join(', '), days, rupees, total]);
}

/// One line under a show in the near-me list.
String askodoxNearShowLine(Map show, bool te) {
  final km = show['distance_km'];
  final where = '${show['venue'] ?? show['unit'] ?? ''}';
  final dist = km is num && km > 0 ? ' · ${km.toStringAsFixed(1)} km' : '';
  final free = '${show['free'] ?? 0} ${te ? 'ఖాళీ' : askodoxWordsFor('free')}';
  return '$where$dist · ${show['when'] ?? ''} · $free';
}
