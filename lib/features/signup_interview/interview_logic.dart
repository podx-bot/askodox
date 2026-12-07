import '../pos/data/pos_repository.dart' show AskodoxJson, askodoxPosList, askodoxPosMap;

/// Sign-up interview (owner 2026-12-06, design canvas MC1YHDS7tk8E5CFjG8H333): pure reading of the server's answer.
/// The server decides everything (questions, what was understood, the features that fit); the app only shows it.

/// ON in the real app (main.dart): a person who just signed up is taken to the interview once. Widget tests keep it OFF.
bool askodoxSignupInterviewOn = false;

/// ON in the real app (main.dart): every new ASKODOX question is SPOKEN (owner phone 2026-12-06: "వాయిస్లో చెప్తేనే నాకు
/// అర్థమయ్యేది, నాకు చదవడం రాదు" -- the interview showed text only). Widget tests keep it OFF (no voice channel there).
bool askodoxInterviewSpeaks = false;

/// The line to say now: the newest ASKODOX question when it is not the one said last; the done line once at the end.
String? askodoxInterviewLineToSay(AskodoxInterview it, String lastSaid, {required String doneLine}) {
  if (it.done) return doneLine == lastSaid ? null : doneLine;
  if (it.turns.isEmpty || !it.turns.last.fromAskodox) return null;
  final line = it.turns.last.text.trim();
  return line.isEmpty || line == lastSaid ? null : line;
}

class AskodoxInterviewTurn {
  const AskodoxInterviewTurn(this.fromAskodox, this.text, this.chips);
  final bool fromAskodox;
  final String text;
  final List<String> chips;
}

class AskodoxInterviewShop {
  const AskodoxInterviewShop(this.ref, this.name, this.kind, this.town, this.pages, this.needsState);
  final String ref;
  final String name;
  final String kind;
  final String town;
  final List<String> pages;
  final bool needsState;
}

class AskodoxInterviewFeature {
  const AskodoxInterviewFeature(this.id, this.name, this.why, this.route, this.act, this.side);
  final String id;
  final String name;
  final String why;
  final String route;

  /// on | show | later -- the button: "ఆన్ చేయి" / "చూపించు" / "తర్వాత".
  final String act;
  final String side;
}

class AskodoxInterviewLine {
  const AskodoxInterviewLine(this.ref, this.text);
  final String ref;
  final String text;
}

class AskodoxInterview {
  const AskodoxInterview({
    this.status = 'none',
    this.turns = const [],
    this.filledMe = const [],
    this.filledBusiness = const [],
    this.meLines = const [],
    this.shops = const [],
    this.suggestions = const [],
    this.madeShops = const [],
    this.skippedShops = const [],
    this.features = const [],
  });

  /// none | open | review | done | skipped
  final String status;
  final List<AskodoxInterviewTurn> turns;
  final List<String> filledMe;
  final List<String> filledBusiness;
  final List<AskodoxInterviewLine> meLines;
  final List<AskodoxInterviewShop> shops;
  final List<AskodoxInterviewFeature> suggestions;
  final List<String> madeShops;
  final List<String> skippedShops;
  final List<AskodoxInterviewFeature> features;

  bool get talking => status == 'open';
  bool get reviewing => status == 'review';
  bool get done => status == 'done';

  /// The tap answers of the last question (none while reviewing).
  List<String> get chips => talking && turns.isNotEmpty && turns.last.fromAskodox ? turns.last.chips : const [];

  /// A shop with no State cannot be made: the yes waits until each one has it.
  bool get needsState => shops.any((s) => s.needsState);

  static List<String> _strings(Object? v) => v is List ? [for (final e in v) '$e'] : const [];

  static List<AskodoxInterviewFeature> _features(Object? v) => [
        for (final f in askodoxPosList(v))
          AskodoxInterviewFeature('${f['id'] ?? ''}', '${f['name'] ?? ''}', '${f['why'] ?? ''}', '${f['route'] ?? ''}',
              '${f['act'] ?? 'show'}', '${f['side'] ?? 'business'}'),
      ];

  factory AskodoxInterview.fromJson(AskodoxJson json) {
    final filled = askodoxPosMap(json['filled']);
    final preview = askodoxPosMap(json['preview']);
    final result = askodoxPosMap(json['result']);
    return AskodoxInterview(
      status: '${json['status'] ?? 'none'}',
      turns: [
        for (final t in askodoxPosList(json['turns']))
          AskodoxInterviewTurn('${t['who']}' == 'askodox', '${t['text'] ?? ''}', _strings(t['chips'])),
      ],
      filledMe: _strings(filled['me']),
      filledBusiness: _strings(filled['business']),
      meLines: [
        for (final l in askodoxPosList(preview['me'])) AskodoxInterviewLine('${l['ref'] ?? ''}', '${l['text'] ?? ''}'),
      ],
      shops: [
        for (final s in askodoxPosList(preview['shops']))
          AskodoxInterviewShop('${s['ref'] ?? ''}', '${s['name'] ?? ''}', '${s['kind'] ?? ''}', '${s['town'] ?? ''}',
              _strings(s['pages']), _strings(s['missing']).contains('state')),
      ],
      suggestions: _features(preview['features']),
      madeShops: [for (final s in askodoxPosList(result['shops'])) '${s['name'] ?? ''}'],
      skippedShops: [for (final s in askodoxPosList(result['skipped'])) '${s['name'] ?? ''}'],
      features: _features(result['features']),
    );
  }
}

/// The States most people pick first (GST codes), then "other" goes back to the talk.
const askodoxInterviewStates = <(String, String, String)>[
  ('37', 'ఆంధ్రప్రదేశ్', 'Andhra Pradesh'),
  ('36', 'తెలంగాణ', 'Telangana'),
  ('29', 'కర్ణాటక', 'Karnataka'),
  ('33', 'తమిళనాడు', 'Tamil Nadu'),
  ('27', 'మహారాష్ట్ర', 'Maharashtra'),
  ('21', 'ఒడిశా', 'Odisha'),
];

/// The words of a feature's button.
String askodoxInterviewActLabel(String act, bool te) => switch (act) {
      'on' => te ? 'ఆన్ చేయి' : 'Turn on',
      'later' => te ? 'తర్వాత' : 'Later',
      _ => te ? 'చూపించు' : 'Show me',
    };
