import '../../core/i18n/app_words.dart';
import 'history_data.dart' show askodoxHistoryClock, askodoxHistoryDay;

const _months = [
  ('జనవరి', 'January'), ('ఫిబ్రవరి', 'February'), ('మార్చి', 'March'), ('ఏప్రిల్', 'April'), ('మే', 'May'), ('జూన్', 'June'),
  ('జూలై', 'July'), ('ఆగస్టు', 'August'), ('సెప్టెంబర్', 'September'), ('అక్టోబర్', 'October'), ('నవంబర్', 'November'),
  ('డిసెంబర్', 'December'),
];

final _day = RegExp(r'\b(20\d\d)-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d)(?::\d\d(?:\.\d+)?(?:Z|[+-]\d\d:?\d\d)?|Z)?)?(?![\d-])');
final _month = RegExp(r'\b(20\d\d)-(\d\d)(?![\d-])');
final _bill = RegExp(r'\b(INV|CN|DN)/\d{2,8}/0*(\d+)\b');
final _got = RegExp(r'^received \((\w+)\)$');
final _gotFor = RegExp(r'^bill (\S+) \((\w+)\)$');

/// THE NEW LOOK SAYS DATES AND BILLS IN WORDS (part 4, docs/designs/new-look): "2026-12-28 09:24" is "ఈ రోజు ఉదయం 9:24",
/// "2026-12" is "డిసెంబర్ 2026", "INV/2627/000010" is "బిల్లు 10" ([bills] false = the full number stays, as on the bill's own
/// page). Words with neither come back as they are. Never used on a paper, a PDF or anything sent out.
String askodoxCalmWords(String text, bool te, {DateTime? now, bool bills = true}) {
  if (!text.contains(RegExp(r'\d')) && !text.startsWith('received')) return text;
  final today = now ?? DateTime.now();
  var out = text;
  final got = _got.firstMatch(out);
  if (got != null) return '${askodoxWords(te, 'డబ్బు వచ్చింది', 'Money received')} · ${_way(got[1]!, te)}';
  final gotFor = _gotFor.firstMatch(out);
  if (gotFor != null) {
    out = te ? '${gotFor[1]} డబ్బు వచ్చింది · ${_way(gotFor[2]!, te)}' : askodoxFill('Paid for {0} · {1}', [gotFor[1], _way(gotFor[2]!, te)]);
  }
  if (bills) {
    out = out.replaceAllMapped(_bill, (m) => '${switch (m[1]) {
      'CN' => askodoxWords(te, 'వాపసు నోట్', 'Credit note'),
      'DN' => askodoxWords(te, 'డెబిట్ నోట్', 'Debit note'),
      _ => askodoxWords(te, 'బిల్లు', 'Bill'),
    }} ${m[2]}');
  }
  out = out.replaceAllMapped(_day, (m) {
    final month = int.parse(m[2]!), day = int.parse(m[3]!);
    if (month < 1 || month > 12 || day < 1 || day > 31) return m[0]!;
    if (m[4] == null) return askodoxHistoryDay(DateTime(int.parse(m[1]!), month, day), today, te);
    final at = DateTime.tryParse(m[0]!.replaceFirst(' ', 'T'))?.toLocal();
    return at == null ? m[0]! : '${askodoxHistoryDay(at, today, te)} ${askodoxHistoryClock(at, te)}';
  });
  return out.replaceAllMapped(_month, (m) {
    final month = int.parse(m[2]!);
    if (month < 1 || month > 12) return m[0]!;
    return '${te ? _months[month - 1].$1 : askodoxWordsFor(_months[month - 1].$2)} ${m[1]}';
  });
}

String _way(String way, bool te) => switch (way) {
      'cash' => askodoxWords(te, 'క్యాష్', 'cash'),
      'upi' => 'UPI',
      'card' => askodoxWords(te, 'కార్డ్', 'card'),
      'bank' => askodoxWords(te, 'బ్యాంక్', 'bank'),
      _ => way,
    };

// Rating stars stay (they say something), and so does a joiner between letters.
const _picture = '[\u{1F000}-\u{1FAFF}\u2600-\u2604\u2607-\u26FF\u2B00-\u2B4F\u2B51-\u2BFF]\uFE0F?';
final _pictures = RegExp('(?:$_picture(?:\u200D$_picture)*)+ ?', unicode: true);

/// Small pictures inside a line (🖨 💡 ⚠) are left out in the new look: the line's own words say it. ✓ and ✎ stay.
String askodoxNoPictures(String text) => text.replaceAll(_pictures, '').trimRight();
