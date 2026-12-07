/// Reel Machine (owner 2026-12-07): the pure part of the page -- what the server's overview means, which buttons a
/// card shows in each state, which words on the eye bar are a yes / no / stop. The server sends every sentence (te /
/// en / hi); nothing is worked out or guessed here.
library;

/// The API base of the reels: a shop's (owner only) or the person's own.
String askodoxReelBase(String? businessId) =>
    businessId == null || businessId.isEmpty ? '/api/me/reels' : '/api/pos/businesses/$businessId/reels';

/// The page route (pushes and chat buttons open these).
String askodoxReelRoute(String? businessId) =>
    businessId == null || businessId.isEmpty ? '/me/reels' : '/pos/$businessId/reels';

/// A te / en / hi map from the server -> the screen language's line (English when that language has none).
String askodoxReelPick(Object? raw, String lang) {
  if (raw is String) return raw;
  if (raw is! Map) return '';
  final own = raw[lang];
  if (own is String && own.isNotEmpty) return own;
  final en = raw['en'];
  return en is String ? en : '';
}

List<String> _strings(Object? raw) => [if (raw is List) for (final x in raw) if ('$x'.trim().isNotEmpty) '$x'];

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;

class AskodoxReelCard {
  const AskodoxReelCard({
    required this.id,
    required this.kind,
    required this.state,
    this.version = 1,
    this.topic = '',
    this.seconds = 0,
    this.voice = false,
    this.redoLeft = 0,
    this.hasVideo = false,
    this.caption = '',
    this.sharedCount = 0,
    this.free = true,
    this.priceChanged = false,
    this.yesLabel = const {},
    this.say = const {},
    this.changeAsk = const {},
    this.stopAsk = const {},
    this.chips = const [],
  });

  final String id, kind, state, topic, caption;
  final int version, redoLeft, sharedCount;
  final double seconds;
  final bool voice, hasVideo, free, priceChanged;
  final Map yesLabel, say, changeAsk, stopAsk;
  final List<String> chips;

  /// A festival / offer / new item / slow-week reel (the extra card): stop = no more extra reels.
  bool get extra => const {'festival', 'new_stock', 'offer', 'slow'}.contains(kind);
  bool get preview => kind == 'preview';

  static AskodoxReelCard? from(Object? raw) {
    if (raw is! Map || '${raw['id'] ?? ''}'.isEmpty) return null;
    return AskodoxReelCard(
      id: '${raw['id']}',
      kind: '${raw['kind'] ?? 'scheduled'}',
      state: '${raw['state'] ?? 'making'}',
      version: _int(raw['version']).clamp(1, 99),
      topic: '${raw['topic'] ?? ''}',
      seconds: raw['seconds'] is num ? (raw['seconds'] as num).toDouble() : 0,
      voice: raw['voice'] == true,
      redoLeft: _int(raw['redo_left']),
      hasVideo: raw['has_video'] == true,
      caption: '${raw['caption'] ?? ''}',
      sharedCount: _int(raw['shared_count']),
      free: raw['free'] != false,
      priceChanged: raw['price_changed'] == true,
      yesLabel: raw['yes_label'] is Map ? raw['yes_label'] as Map : const {},
      say: raw['say'] is Map ? raw['say'] as Map : const {},
      changeAsk: raw['change_ask'] is Map ? raw['change_ask'] as Map : const {},
      stopAsk: raw['stop_ask'] is Map ? raw['stop_ask'] as Map : const {},
      chips: _strings(raw['chips']),
    );
  }
}

/// Buttons a card shows: ready = yes / no / stop; approved = share again; failed = try again / stop; making = none.
List<String> askodoxReelButtons(AskodoxReelCard card) => switch (card.state) {
      'ready' => card.redoLeft > 0 ? const ['yes', 'no', 'stop'] : const ['yes', 'stop'],
      'approved' => const ['share'],
      'failed' => const ['retry', 'stop'],
      _ => const <String>[],
    };

class AskodoxReelSetup {
  const AskodoxReelSetup({
    required this.raw,
    this.often = 'daily',
    this.hour = 7,
    this.language = 'te',
    this.voice = true,
    this.topics = const [],
    this.cost = '',
    this.say = const {},
    this.chips = const [],
    this.needsPhoto = false,
  });

  final Map raw;
  final String often, language, cost;
  final int hour;
  final bool voice, needsPhoto;
  final List<String> topics, chips;
  final Map say;

  static AskodoxReelSetup? from(Object? raw, String lang) {
    if (raw is! Map) return null;
    final cost = raw['cost'];
    return AskodoxReelSetup(
      raw: raw,
      often: '${raw['often'] ?? 'daily'}',
      hour: _int(raw['hour']) == 0 ? 7 : _int(raw['hour']),
      language: '${raw['language'] ?? 'te'}',
      voice: raw['voice'] != false,
      topics: _strings(raw['topics']),
      cost: cost is Map ? '${cost['line'] ?? askodoxReelPick(cost, lang)}' : '',
      say: raw['say'] is Map ? raw['say'] as Map : const {},
      chips: _strings(raw['chips']),
      needsPhoto: raw['needs_photo'] == true,
    );
  }

  /// What goes back to the server on the yes: exactly the guess shown.
  Map<String, Object?> body() => {
        'often': often,
        'hour': hour,
        'language': language,
        'voice': voice,
        'festivals': raw['festivals'] != false,
        'triggers': raw['triggers'] != false,
        'topics': topics,
      };
}

const _langNames = {
  'te': ('Telugu', 'తెలుగు'),
  'en': ('English', 'English'),
  'hi': ('Hindi', 'హిందీ'),
  'ta': ('Tamil', 'తమిళం'),
  'kn': ('Kannada', 'కన్నడ'),
  'ml': ('Malayalam', 'మలయాళం'),
  'mr': ('Marathi', 'మరాఠీ'),
  'bn': ('Bengali', 'బెంగాలీ'),
  'gu': ('Gujarati', 'గుజరాతీ'),
  'pa': ('Punjabi', 'పంజాబీ'),
  'or': ('Odia', 'ఒడియా'),
};

/// "రోజూ ఉదయం 7 కి · తెలుగు · మాటతో" -- the schedule in one line.
String askodoxReelScheduleLine(String often, int hour, String language, bool voice, bool te) {
  final when = switch (often) {
    'weekly' => te ? 'ప్రతి సోమవారం' : 'Every Monday',
    'festival' => te ? 'పండగలు / ఆఫర్ రోజుల్లో' : 'On festival / offer days',
    _ => te ? 'రోజూ' : 'Every day',
  };
  final at = te ? 'ఉదయం $hour కి' : 'at $hour am';
  final name = _langNames[language];
  final lang = name == null ? language : (te ? name.$2 : name.$1);
  final sound = voice ? (te ? 'మాటతో' : 'with voice') : (te ? 'మాట లేకుండా' : 'no voice');
  return '$when $at · $lang · $sound';
}

/// Words said on the bottom bar while the page is in front: a yes / no / stop, else ''.
String askodoxReelChoiceOf(String words) {
  final w = words.trim().toLowerCase().replaceAll(RegExp(r'[.!?,।]'), '');
  if (w.isEmpty) return '';
  const yes = {'అవును', 'సరే', 'ఓకే', 'yes', 'ok', 'okay', 'haan', 'హా', 'हाँ', 'हां', 'ठीक है', 'avunu', 'sare'};
  const no = {'కాదు', 'వద్దు ఇది', 'no', 'nahi', 'नहीं', 'kaadu', 'kadu'};
  const stop = {'ఆపు', 'ఆపేయ్', 'stop', 'aapu', 'रुको', 'बंद करो'};
  if (yes.contains(w)) return 'yes';
  if (no.contains(w)) return 'no';
  if (stop.contains(w)) return 'stop';
  return '';
}

/// Apps the person can share to themselves (explicit app first, the normal share sheet when it is not installed).
const askodoxReelShareTargets = <(String, String, String, List<String>)>[
  ('whatsapp', 'WhatsApp Status', 'WhatsApp స్టేటస్', ['com.whatsapp', 'com.whatsapp.w4b']),
  ('instagram', 'Instagram Reels', 'Instagram రీల్స్', ['com.instagram.android']),
  ('youtube', 'YouTube Shorts', 'YouTube Shorts', ['com.google.android.youtube']),
];

/// The server's error code -> what the page says (the server's own words win when it sends them).
String askodoxReelProblem(int status, String code, bool te) {
  if (status == 402 || code.contains('credits_low')) {
    return te ? 'AI Credits తక్కువగా ఉన్నాయి. కొంచెం recharge చేస్తే ఈ రీల్ మీదే.' : 'AI Credits are low. A small recharge and this reel is yours.';
  }
  if (code.contains('redo_limit')) {
    return te ? 'ఈరోజు మూడుసార్లు మార్చాం. ఈ రీల్ ఉంచనా? కొత్తది రేపు వస్తుంది.' : 'Changed three times today. Keep this one? A new one comes tomorrow.';
  }
  if (status == 403) return te ? 'షాప్ యజమాని మాత్రమే రీల్స్ చేయగలరు.' : 'Only the shop owner can run its reels.';
  return te ? 'ఇప్పుడు కుదరలేదు. నెట్ చూసి మళ్ళీ నొక్కండి.' : 'That did not work now. Check the internet and try again.';
}
