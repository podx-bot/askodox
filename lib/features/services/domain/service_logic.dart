/// Recharge & bill requests done by nearby shops (owner 2026-12-04). The server decides everything; these only keep
/// ordinary talk away from it and read the card it sends (backend `assisted_services.py`).
library;

final _intent = RegExp(
  r'recharge|rechage|recharj|రీఛార్జ్|రిఛార్జ్|రీచార్జ్|ఛార్జ్ చెయ్|ఛార్జ్ చేయ|रिचार्ज|रीचार्ज|ரீசார்ஜ்|ರೀಚಾರ್ಜ್|'
  r'റീചാർജ്|\bdth\b|డీటీహెచ్|fastag|ఫాస్ట్\s*ట్యాగ్|'
  r'(current|electricity|power|eb|కరెంట్|కరెంటు|బిజిలీ|बिजली|gas|గ్యాస్|गैस|water|నీటి|पानी|postpaid|'
  r'పోస్ట్\s*పెయిడ్|broadband|బ్రాడ్\s*బ్యాండ్)\s*(bill|బిల్|बिल)',
  caseSensitive: false,
);

/// "రీఛార్జ్ చేయి", "dth recharge", "current bill kattali" -> true; a long paragraph or ordinary talk -> false.
bool askodoxLooksLikeService(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 240) return false;
  return _intent.hasMatch(t);
}

/// The verify card's rule, the same as the server's: ONE failed check = no send / pay button.
bool askodoxServiceChecksPass(Map<String, Object?> card) {
  final verify = card['verify'];
  if (verify is! Map) return false;
  final checks = verify['checks'];
  if (checks is! List || checks.isEmpty) return false;
  return verify['ok'] == true && checks.every((c) => c is Map && c['ok'] == true);
}

/// The pay button shows only after the shop ACCEPTED and while the money is not yet sent.
bool askodoxServiceCanPay(Map<String, Object?> card) =>
    card['state'] == 'accepted' && card['pay'] is Map && '${(card['pay'] as Map)['upi'] ?? ''}'.startsWith('upi://');

/// "9876543210" -> "98765 43210" (read back in groups).
String askodoxReadBack(String number) {
  final n = number.replaceAll(RegExp(r'\s'), '');
  if (n.length == 10) return '${n.substring(0, 5)} ${n.substring(5)}';
  return n;
}

/// mm:ss for the shop's timers (negative = late).
String askodoxServiceClock(int seconds) {
  final late = seconds < 0;
  final s = seconds.abs();
  final text = '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  return late ? '-$text' : text;
}
