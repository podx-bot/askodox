/// Table watch (owner 2026-11-27, phase 5): what a table's state reads as. The states come from the server
/// (`pos_table_watch.py`): empty / seated / unseen / waiting / eating / dirty. QR only -- no camera.
/// Owner 2026-12-09 ("123 do"): dirty tables, the waiting list and the day's table report.
library;

import '../../core/i18n/app_words.dart';

const askodoxTableWatchStates = ['empty', 'seated', 'unseen', 'waiting', 'eating', 'dirty'];

/// The word on the table's card.
String askodoxTableWatchText(String state, bool te) => switch (state) {
      'seated' => askodoxWords(te, 'కూర్చున్నారు', 'Seated'),
      'unseen' => askodoxWords(te, 'వెళ్ళి పలకరించాలి', 'Go to them'),
      'waiting' => askodoxWords(te, 'ఆర్డర్ వేచి ఉంది', 'Order waiting'),
      'eating' => askodoxWords(te, 'తింటున్నారు', 'Eating'),
      'dirty' => askodoxWords(te, 'శుభ్రం చేయాలి', 'Clean it'),
      _ => askodoxWords(te, 'ఖాళీ', 'Available'),
    };

/// "12m" / "1h 05m"; an empty table shows nothing.
String askodoxTableWatchTime(String state, int minutes) {
  if (state == 'empty' || !askodoxTableWatchStates.contains(state)) return '';
  final m = minutes < 0 ? 0 : minutes;
  if (m < 60) return '${m.toString().padLeft(2, '0')}m';
  return '${m ~/ 60}h ${(m % 60).toString().padLeft(2, '0')}m';
}

/// The line of one alert: a table whose people sat and nobody has gone to them yet.
String askodoxTableWatchAlert(String table, int minutes, bool te) => te
    ? 'టేబుల్ $table · $minutes నిమిషాలుగా కూర్చున్నారు. వెళ్ళి ఆర్డర్ తీసుకోండి.'
    : askodoxFill('Table {0} · seated {1} min. Go and take the order.', [table, minutes]);

/// Tables that need a person first: unseen, then the longest wait, then the rest as the server ordered them.
List<Map<String, Object?>> askodoxTableWatchOrder(List<Map<String, Object?>> tables) {
  int rank(Map<String, Object?> t) =>
      switch ('${t['state']}') { 'unseen' => 0, 'dirty' => 1, 'waiting' => 2, 'seated' => 3, 'eating' => 4, _ => 5 };
  int minutes(Map<String, Object?> t) => t['minutes'] is num ? (t['minutes'] as num).toInt() : 0;
  final indexed = [for (var i = 0; i < tables.length; i++) (i, tables[i])];
  indexed.sort((a, b) {
    final byRank = rank(a.$2).compareTo(rank(b.$2));
    if (byRank != 0) return byRank;
    if (rank(a.$2) < 5) {
      final byWait = minutes(b.$2).compareTo(minutes(a.$2));
      if (byWait != 0) return byWait;
    }
    return a.$1.compareTo(b.$1);
  });
  return [for (final row in indexed) row.$2];
}

/// One waiting party on the strip: "Ravi · 4 · 12m".
String askodoxTableWaitLine(String name, int people, int waited) =>
    '$name · $people · ${askodoxTableWatchTime('seated', waited)}';

/// The one question when a table that fits them is free (yes / no / stop).
String askodoxTableNextAsk(String name, int people, String table, bool te) => te
    ? '$name ($people మంది) వేచి ఉన్నారు. టేబుల్ $table వాళ్ళకి సరిపోతుంది. పిలవాలా?'
    : askodoxFill('{0} ({1} people) are waiting. Table {2} fits them. Call them?', [name, people, table]);

/// The WhatsApp draft link for the owner's own WhatsApp (never sent by ASKODOX); null without a number.
Uri? askodoxTableWaitWhatsApp(String to, String text) =>
    to.isEmpty ? null : Uri.parse('https://wa.me/$to?text=${Uri.encodeComponent(text)}');

/// "12:00" style hour label of the report bars.
String askodoxTableHour(int hour) => '${hour.toString().padLeft(2, '0')}:00';
