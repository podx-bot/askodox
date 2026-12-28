/// Follow-up plans (owner 2026-12-01): the pure rules the screens share with the server (`followup_plans.py`).
library;

import '../../core/i18n/app_words.dart';

final _blank = RegExp(r'\[[^\]]*\]');

/// A template step that still holds a "[...]" blank must be filled by the shop (the doctor's / label's words), never
/// guessed. Twin of the server's `BLANK`.
bool askodoxFuNeedsFill(String task) => _blank.hasMatch(task);

int askodoxFuInt(Object? value) => value is num ? value.toInt() : int.tryParse('${value ?? ''}') ?? 0;

/// The shop board's bands (server `_view`): on_track / slipping / dropped / visit_due / paused.
String askodoxFuBandLabel(String band, bool te) => switch (band) {
      'on_track' => askodoxWords(te, 'బాగా ఫాలో అవుతున్నారు', 'On track'),
      'slipping' => askodoxWords(te, 'జారిపోతున్నారు', 'Falling behind'),
      'dropped' => askodoxWords(te, 'వదిలేశారు', 'Dropped'),
      'visit_due' => askodoxWords(te, 'విజిట్ టైమ్', 'Visit due'),
      'paused' => askodoxWords(te, 'విరామంలో', 'Paused'),
      _ => band,
    };

/// "Ravi · 90%" style line under a plan (null % = nothing due yet).
String askodoxFuFollowedText(Object? pct, bool te) {
  if (pct == null) return askodoxWords(te, 'ఇప్పుడే మొదలు', 'Just started');
  return te ? '${askodoxFuInt(pct)}% ఫాలో' : askodoxFill('{0}% followed', [askodoxFuInt(pct)]);
}

/// The body the server's POST /follow-ups takes, from a template and the shop's filled-in task words.
Map<String, Object?> askodoxFuPlanBody({
  required String name,
  required String phone,
  required Map<String, Object?> template,
  required List<String> tasks,
  Map<int, String> dueDates = const {},
  String reward = '',
  String visitDate = '',
}) {
  final steps = template['steps'] is List ? template['steps'] as List : const [];
  return {
    'name': name.trim(),
    'phone': phone.trim(),
    'title': '${template['title'] ?? ''}',
    'template': '${template['key'] ?? ''}',
    'source': '${template['source'] ?? 'owner'}',
    'days': askodoxFuInt(template['days']) <= 0 ? 30 : askodoxFuInt(template['days']),
    'visit_date': visitDate,
    'reward': reward.trim(),
    'steps': [
      for (var i = 0; i < steps.length; i++)
        if (i < tasks.length && tasks[i].trim().isNotEmpty)
          {
            ...Map<String, Object?>.from(steps[i] as Map),
            'task': tasks[i].trim(),
            if (dueDates[i] != null) 'due_date': dueDates[i],
          }..remove('needs_fill'),
    ],
  };
}
