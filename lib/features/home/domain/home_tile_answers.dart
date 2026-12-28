import '../../../core/i18n/app_words.dart';
// Home tiles answer from the person's OWN data, at once, with no AI call (owner 2026-12-04 app audit: with the AI
// down the "Sales" tile replied "tell me your goal"). The shop side reads today's hub numbers (`/hub`, the same the
// shop page shows); the personal side reads this phone's own payment records.

String _rupees(int paise) {
  final r = paise ~/ 100;
  final p = paise % 100;
  final s = r.toString();
  // Indian grouping: 1,23,456
  final head = s.length > 3 ? s.substring(0, s.length - 3) : '';
  final tail = s.length > 3 ? s.substring(s.length - 3) : s;
  final groups = <String>[];
  for (var i = head.length; i > 0; i -= 2) {
    groups.insert(0, head.substring(i - 2 < 0 ? 0 : i - 2, i));
  }
  final whole = [...groups, tail].join(',');
  return p == 0 ? '₹$whole' : '₹$whole.${p.toString().padLeft(2, '0')}';
}

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
Map<String, Object?> _map(Object? v) => v is Map ? v.cast<String, Object?>() : const {};

/// The shop tiles: `sales` | `payments` | `dues`. [hub] = the shop's `/hub` answer for today.
String askodoxShopTileAnswer(String tile, Map<String, Object?> hub, {required bool te}) {
  final sales = _map(hub['sales']);
  final split = _map(hub['split']);
  final dues = _map(hub['dues']);
  final hidden = hub['money_hidden'];
  // The owner did not allow this money for this person: said so, never "nothing sold" (full audit 2026-12-28).
  if (hidden is List && hidden.contains(switch (tile) { 'sales' => 'sales', 'payments' => 'split', _ => 'dues' })) {
    return askodoxWords(te, 'ఈ లెక్క చూడటానికి ఓనర్ అనుమతి కావాలి.', 'The owner has to allow you to see this.');
  }
  switch (tile) {
    case 'sales':
      final bills = _int(sales['bills']);
      if (bills == 0) return askodoxWords(te, 'ఈ రోజు ఇంకా బిల్లులు లేవు.', 'No bills yet today.');
      return te
          ? 'ఈ రోజు $bills బిల్లులు, అమ్మకం ${_rupees(_int(sales['paise']))}.'
          : 'Today $bills bills, sales ${_rupees(_int(sales['paise']))}.';
    case 'payments':
      final cash = _int(split['cash_paise']);
      final online = _int(split['online_paise']);
      final sounds = _int(hub['sounds']);
      if (cash == 0 && online == 0 && sounds == 0) {
        return askodoxWords(te, 'ఈ రోజు ఇంకా డబ్బు రాలేదు.', 'No money in yet today.');
      }
      return te
          ? 'ఈ రోజు వచ్చింది: క్యాష్ ${_rupees(cash)}, ఆన్‌లైన్ ${_rupees(online)}. పేమెంట్ సౌండ్ $sounds సార్లు.'
          : 'In today: cash ${_rupees(cash)}, online ${_rupees(online)}. Payment sound $sounds times.';
    default:
      final people = _int(dues['people']);
      if (people == 0) return askodoxWords(te, 'ఎవరూ బాకీ లేరు.', 'Nobody owes you money.');
      return te
          ? '$people మంది బాకీ, మొత్తం ${_rupees(_int(dues['paise']))}. గుర్తు పంపాలంటే "బాకీ గుర్తులు" అని చెప్పండి.'
          : '$people people owe you ${_rupees(_int(dues['paise']))} in all. Say "dues reminders" to remind them.';
  }
}
