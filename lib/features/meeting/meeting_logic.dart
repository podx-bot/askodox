import '../../core/i18n/app_words.dart';
// Agents Meeting (owner 2026-12-04): pure helpers for the meeting page. The server (`agents_meeting.py`) decides
// what each agent says; the app only picks the language, keeps the person's "no" for today and lays the cards out.

import 'package:shared_preferences/shared_preferences.dart';

/// One agent's line in the person's language (te / en; other languages read the English line).
class AskodoxMeetingAgent {
  const AskodoxMeetingAgent({
    required this.id,
    required this.name,
    required this.report,
    this.ask = '',
    this.yesRoute = '',
    this.route = '',
    this.count = 0,
    this.busy = true,
  });

  factory AskodoxMeetingAgent.fromJson(Map<String, Object?> j, {required bool te}) {
    String pick(String key) => '${(te ? j['${key}_te'] : j['${key}_en']) ?? j['${key}_en'] ?? ''}';
    final count = j['count'];
    return AskodoxMeetingAgent(
      id: '${j['id'] ?? ''}',
      name: pick('name'),
      report: pick('report'),
      ask: pick('ask'),
      yesRoute: '${j['yes_route'] ?? ''}',
      route: '${j['route'] ?? ''}',
      count: count is num ? count.toInt() : 0,
      busy: j['busy'] != false,
    );
  }

  final String id, name, report, ask, yesRoute, route;
  final int count;
  final bool busy;

  bool get asks => ask.isNotEmpty && yesRoute.isNotEmpty;
}

/// The agents of a meeting answer, in order, without the ones the person said "no" to today.
List<AskodoxMeetingAgent> askodoxMeetingAgents(Map<String, Object?> meeting, {required bool te, Set<String> said = const {}}) {
  final list = meeting['agents'];
  if (list is! List) return const [];
  return [
    for (final a in list)
      if (a is Map) AskodoxMeetingAgent.fromJson(a.cast<String, Object?>(), te: te),
  ].where((a) => !said.contains(a.id)).toList();
}

/// What the meeting says aloud when it opens: the server's whole line in the person's language.
String askodoxMeetingSpeech(Map<String, Object?> meeting, {required bool te}) =>
    '${(te ? meeting['speak_te'] : askodoxInWords(meeting['speak_en'])) ?? meeting['speak_en'] ?? ''}';

/// The key under which today's "no" answers are kept on this phone (a new day asks again).
String askodoxMeetingNoKey(String scope, DateTime now) =>
    'askodox.meeting.no.v1.$scope.${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

/// The answers of the days before: each day and shop left one more line in the settings for ever.
Future<void> askodoxTidyMeetingAnswers(DateTime now) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final today = askodoxMeetingNoKey('', now).split('.').last;
    for (final key in prefs.getKeys().where((k) => k.startsWith('askodox.meeting.no.v1.') && !k.endsWith('.$today')).toList()) {
      await prefs.remove(key);
    }
  } catch (_) {}
}
