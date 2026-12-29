/// Hospital Kit (owner 2026-12-01): the pure rules the screens share with the server (`hospital_kit.py`).
library;

import '../../core/i18n/app_words.dart';

/// A prescription line as the server takes it. Times are the doctor's ("09:00,21:00"); "only when needed" lines carry
/// no times and are never reminded.
Map<String, Object?> askodoxHkLine({
  required String medicine,
  String dose = '',
  String times = '',
  String food = 'any',
  int days = 1,
  bool whenNeeded = false,
  String note = '',
}) =>
    {
      'medicine': medicine.trim(),
      'dose': dose.trim(),
      'times': whenNeeded ? '' : times.trim(),
      'food': const ['before', 'after', 'any'].contains(food) ? food : 'any',
      'days': days < 1 ? 1 : (days > 365 ? 365 : days),
      'when_needed': whenNeeded,
      'note': note.trim(),
    };

/// A line is ready to save when it names a medicine and (unless only when needed) has at least one time.
bool askodoxHkLineReady(Map<String, Object?> line) =>
    '${line['medicine'] ?? ''}'.trim().isNotEmpty &&
    (line['when_needed'] == true || RegExp(r'\d{1,2}:\d{2}').hasMatch('${line['times'] ?? ''}'));

/// The pharmacy stock word for a line (`_stock` on the server): from the shop's own stock book, never guessed.
String askodoxHkStockLabel(Object? stock, bool te) {
  final state = stock is Map ? '${stock['state'] ?? ''}' : '';
  return switch (state) {
    'in_stock' => askodoxWords(te, 'షాప్‌లో ఉంది', 'In stock'),
    'out' => askodoxWords(te, 'షాప్‌లో లేదు', 'Out of stock'),
    'not_listed' => askodoxWords(te, 'ఐటమ్ లిస్ట్‌లో లేదు', 'Not in the item list'),
    _ => askodoxWords(te, 'స్టాక్ లెక్క లేదు', 'Stock not tracked'),
  };
}

/// "#7 · 3 ahead · ~24 min" for a token.
String askodoxHkTokenLine(Object? number, Object? ahead, Object? wait, bool te) {
  int n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
  return te
      ? 'టోకెన్ #${n(number)} · ముందు ${n(ahead)} మంది · సుమారు ${n(wait)} నిమి'
      : askodoxFill('Token #{0} · {1} ahead · ~{2} min', [n(number), n(ahead), n(wait)]);
}

/// The camera Body View test page (server `body_view_page.py`): a drawing on the patient's leg, never an X-ray; the
/// video stays on the phone.
String askodoxBodyViewUrl(bool te) => 'https://admin.askodox.com/body-view?lang=${te ? 'te' : 'en'}';
