import '../pos/data/pos_repository.dart' show AskodoxJson, askodoxPosList, askodoxPosMap;
import '../../core/i18n/app_words.dart';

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
  const AskodoxInterviewFeature(this.id, this.name, this.why, this.route, this.act, this.side,
      {this.how = '', this.said = false});
  final String id;
  final String name;
  final String why;
  final String route;

  /// How to use it, with an example (owner 2026-12-07: "ఎలా వాడాలో చెప్పాలి కదా") -- shown and spoken on 🔊.
  final String how;

  /// The person said something that makes it theirs (CCTV, a spare phone, their bank, photos): it comes first.
  final bool said;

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
    this.askingItem = '',
    this.askingRef = '',
    this.newShopId = '',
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

  /// The first shop this talk MADE ('' = none; a shop that was there before is not new).
  final String newShopId;
  final List<AskodoxInterviewFeature> features;

  /// What the server is asking about now (e.g. `location`), and for which business (`b1`).
  final String askingItem;
  final String askingRef;

  /// The 📍 button shows while the shop's location is being asked: the phone's own location becomes the shop's pin.
  bool get wantsPin => talking && askingItem == 'location';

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
              '${f['act'] ?? 'show'}', '${f['side'] ?? 'business'}',
              how: '${f['how'] ?? ''}', said: f['said'] == true),
      ];

  factory AskodoxInterview.fromJson(AskodoxJson json) {
    final filled = askodoxPosMap(json['filled']);
    final preview = askodoxPosMap(json['preview']);
    final result = askodoxPosMap(json['result']);
    final asking = askodoxPosMap(json['asking']);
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
      askingItem: '${asking['item'] ?? ''}',
      askingRef: '${asking['ref'] ?? ''}',
      newShopId: [
        for (final s in askodoxPosList(result['shops']))
          if (s['existing'] != true && '${s['id'] ?? ''}'.isNotEmpty) '${s['id']}',
      ].firstOrNull ?? '',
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
      'on' => askodoxWords(te, 'ఆన్ చేయి', 'Turn on'),
      'later' => askodoxWords(te, 'తర్వాత', 'Later'),
      _ => askodoxWords(te, 'తెరువు', 'Open'),
    };

/// 👆 "Show me" (owner 2026-12-07: "చెప్పాలి, చూపించాలి, చేయాలి"): the button each feature's page starts with. The
/// done screen opens the page and points at it with the in-app guide; a feature without one here just opens its page
/// (its eye line tells what the page is).
const askodoxInterviewShowKeys = <String, String>{
  'items_media': 'askodoxDeskMenuStepsVideo',
  'shop_cameras': 'askodoxShopCamSetup',
  'desk_phone': 'askodoxDeskTalk',
  'deliveries': 'askodoxDeliveryNew',
  'glasses': 'askodoxGlassesSwitch',
  'face_talk': 'askodoxFaceTalkChooser',
  'vault': 'askodoxVaultCamera',
  'family_list': 'askodoxFamilyAddPerson',
  'rights': 'askodoxRightsMic',
  'meeting': 'askodoxMeetingMic',
};

/// The words said when 🔊 is tapped: what it is for you, then how to use it.
String askodoxInterviewHowToSay(AskodoxInterviewFeature f) =>
    [f.name, f.why, f.how].where((e) => e.trim().isNotEmpty).join('. ');

/// The first sentence of the how-to: the pointing bubble's line on the page.
String askodoxInterviewShowLine(AskodoxInterviewFeature f, bool te) {
  final how = f.how.trim();
  if (how.isEmpty) return askodoxWords(te, 'ఇక్కడ నొక్కండి.', 'Tap here.');
  final cut = how.indexOf(RegExp(r'[.।!?](\s|$)'));
  return cut < 0 ? how : how.substring(0, cut + 1);
}

/// The line said once on the done screen, before the features: how to learn each one.
String askodoxInterviewFeaturesIntro(bool te) => askodoxWords(te, 'కింద ఉన్న ఒక్కోదాని పక్కన "చెప్పు" నొక్కితే ఎలా వాడాలో చెబుతాను, "చూపించు" నొక్కితే ఎక్కడ నొక్కాలో చూపిస్తాను.', 'Tap "Tell" beside any of these and I will say how to use it; tap "Show" and I will point to where to tap.');
