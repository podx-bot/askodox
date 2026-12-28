import '../../core/i18n/app_words.dart';
// ASKODOX Mentor (owner 2026-12-07): pure helpers for the mentor page. The server (`mentor.py`) reads the person's
// real facts, writes the advice and picks ONE ready setup; the app only shows it and asks అవును / సరిచెయ్యి / కాదు
// (owner 2026-12-20: no ఆపు).

/// The four sides of the mentor, in the order shown. "business" only when the person has a shop.
const askodoxMentorSides = ['business', 'start', 'job', 'me'];

String askodoxMentorSideName(String side, {required bool te}) => switch (side) {
      'business' => askodoxWords(te, 'నా బిజినెస్', 'My business'),
      'start' => askodoxWords(te, 'కొత్త బిజినెస్', 'Start a business'),
      'job' => askodoxWords(te, 'పని / ఉద్యోగం', 'Work / jobs'),
      _ => askodoxWords(te, 'నా డబ్బు', 'My money'),
    };

class AskodoxMentorTopic {
  const AskodoxMentorTopic(this.id, this.side, this.name, this.question);
  final String id, side, name, question;
}

List<AskodoxMentorTopic> askodoxMentorTopics(Map<String, Object?> overview, {required bool te}) {
  final out = <AskodoxMentorTopic>[];
  for (final raw in (overview['topics'] as List?) ?? const []) {
    if (raw is! Map) continue;
    final id = '${raw['id'] ?? ''}';
    if (id.isEmpty) continue;
    out.add(AskodoxMentorTopic(id, '${raw['side'] ?? ''}', '${raw[te ? 'te' : 'en'] ?? ''}', '${raw[te ? 'q_te' : 'q_en'] ?? ''}'));
  }
  return out;
}

List<String> askodoxMentorSidesOf(Map<String, Object?> overview) {
  final given = ((overview['sides'] as List?) ?? const []).map((e) => '$e').toSet();
  return askodoxMentorSides.where(given.contains).toList();
}

/// One ready setup: a page to open, or words handed to the Home chat.
class AskodoxMentorSetup {
  const AskodoxMentorSetup({required this.id, required this.label, this.route = '', this.ask = ''});
  final String id, label, route, ask;
  bool get opensPage => route.isNotEmpty;

  static AskodoxMentorSetup? from(Object? raw, {required bool te}) {
    if (raw is! Map) return null;
    final route = '${raw['route'] ?? ''}';
    final ask = '${raw['ask'] ?? ''}';
    if (route.isEmpty && ask.isEmpty) return null;
    // Only pages inside the app: a setup never opens an outside address.
    if (route.isNotEmpty && !route.startsWith('/')) return null;
    return AskodoxMentorSetup(id: '${raw['id'] ?? ''}', label: '${raw[te ? 'te' : 'en'] ?? ''}', route: route, ask: ask);
  }
}

class AskodoxMentorAnswer {
  const AskodoxMentorAnswer({
    required this.id,
    required this.topic,
    required this.question,
    required this.lines,
    required this.steps,
    required this.askBack,
    required this.setup,
    required this.others,
  });

  final String id, topic, question, askBack;
  final List<String> lines, steps;
  final AskodoxMentorSetup? setup;
  final List<AskodoxMentorSetup> others;

  static AskodoxMentorAnswer from(Map<String, Object?> data, {required bool te}) {
    List<String> texts(Object? list) =>
        ((list as List?) ?? const []).map((e) => '$e'.trim()).where((e) => e.isNotEmpty).toList();
    return AskodoxMentorAnswer(
      id: '${data['id'] ?? ''}',
      topic: '${data['topic'] ?? ''}',
      question: '${data['question'] ?? ''}',
      lines: texts(data['lines']).take(4).toList(),
      steps: texts(data['steps']).take(5).toList(),
      askBack: '${data['ask_back'] ?? ''}'.trim(),
      setup: AskodoxMentorSetup.from(data['setup'], te: te),
      others: askodoxMentorSetups(data['others'], te: te),
    );
  }
}

List<AskodoxMentorSetup> askodoxMentorSetups(Object? list, {required bool te}) => [
      for (final raw in (list as List?) ?? const [])
        if (AskodoxMentorSetup.from(raw, te: te) case final s?) s,
    ];

/// What the page says aloud: the advice lines, then the one question, then the yes / change / no ask.
String askodoxMentorSpeech(AskodoxMentorAnswer a, {required bool te}) {
  final parts = <String>[...a.lines];
  if (a.askBack.isNotEmpty) parts.add(a.askBack);
  final setup = a.setup;
  if (setup != null && setup.label.isNotEmpty) {
    parts.add(te
        ? '${setup.label} -- రెడీ చేయనా? అవును, సరిచెయ్యి (వేరే దారి), లేదా కాదు చెప్పండి.'
        : askodoxFill('{0} -- shall I get it ready? Say yes, change (another way) or no.', [setup.label]));
  }
  return parts.join(' ');
}

/// The week-later question, in the screen language ("" = none).
String askodoxMentorFollowUp(Map<String, Object?> overview, {required bool te}) {
  final f = overview['follow_up'];
  if (f is! Map) return '';
  return '${f[te ? 'q_te' : 'q_en'] ?? ''}'.trim();
}

/// The yes / change / no words said on the bar (any of the main languages) -> 'yes' | 'edit' | 'no', or "" = a new
/// question. A heard "stop" is a కాదు (people may still say it).
String askodoxMentorChoiceOf(String said) {
  final w = said.trim().toLowerCase().replaceAll(RegExp(r'[.!।?]+$'), '');
  const yes = {'అవును', 'సరే', 'ok', 'okay', 'yes', 'avunu', 'sare', 'हाँ', 'हां', 'haan', 'ha', 'చేయి'};
  const edit = {'సరిచెయ్యి', 'సరిచేయి', 'మార్చు', 'edit', 'change', 'बदलो', 'बदलें'};
  const no = {'కాదు', 'వద్దు', 'no', 'kaadu', 'vaddu', 'नहीं', 'nahi'};
  const stop = {'ఆపు', 'stop', 'aapu', 'रुको', 'बस'}; // heard-word: said = కాదు
  if (yes.contains(w)) return 'yes';
  if (edit.contains(w)) return 'edit';
  if (no.contains(w) || stop.contains(w)) return 'no';
  return '';
}

/// What the server keeps for each answer (unchanged API: its 'no' = show other ways, 'stop' = close).
String askodoxMentorServerChoice(String choice) => switch (choice) {
      'edit' => 'no',
      'no' => 'stop',
      _ => choice,
    };
