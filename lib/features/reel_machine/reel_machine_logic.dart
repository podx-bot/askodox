/// Reel Machine (owner 2026-12-07): pure helpers for the page -- no Flutter, so tests read them directly.
library;

import '../../core/i18n/app_words.dart';

/// అవును / సరిచెయ్యి / కాదు from spoken or typed words (Telugu, English, Hindi): 'yes' / 'edit' / 'no'. Empty = not
/// an answer. (owner 2026-12-20: no ఆపు -- the old stop words are still heard and mean కాదు.)
String askodoxReelChoiceOf(String words) {
  final first = words.trim().toLowerCase().split(RegExp(r'[\s,.!?]+')).first;
  if (first.isEmpty) return '';
  const stop = {'ఆపు', 'ఆపేయ్', 'ఆపండి', 'stop', 'रोको', 'बंद'}; // heard-word: said = కాదు
  const edit = {'సరిచెయ్యి', 'సరిచేయి', 'మార్చు', 'edit', 'change', 'बदलो', 'बदलें'};
  const no = {'కాదు', 'వద్దు', 'no', 'nahi', 'नहीं', 'मत'};
  const yes = {'అవును', 'సరే', 'ok', 'okay', 'yes', 'హా', 'ha', 'हाँ', 'हां', 'ठीक'};
  if (edit.contains(first)) return 'edit';
  if (no.contains(first) || stop.contains(first)) return 'no';
  if (yes.contains(first)) return 'yes';
  return '';
}

/// The server refused a yes because a price / item in the reel changed since it was made (409 price_changed).
bool askodoxReelPriceChanged(int? status, String? message) =>
    status == 409 && (message ?? '').contains("today's prices");

/// A reel plan card from the server (plan from words, or a saved plan).
class AskodoxReelCard {
  const AskodoxReelCard({
    required this.kind,
    required this.side,
    required this.businessId,
    required this.schedule,
    required this.lang,
    required this.words,
    required this.what,
    required this.when,
    required this.how,
    required this.wish,
    this.now = false,
    this.preview = const [],
    this.previewReason = '',
    this.flow = '',
  });

  final String kind;
  final String side;
  final String businessId;
  final Map<String, Object?> schedule;
  final String lang;
  final String words;
  final String what;
  final String when;
  final String how;
  final String wish;

  /// The person asked for a reel right away (the yes makes it at once).
  final bool now;

  /// The concept before the yes (tester 2026-12-11): the first items with their own photo path and price line.
  final List<({String line, String photo})> preview;

  /// Why there is nothing to show yet (no_photos / no_offers / no_sales), '' when [preview] has items.
  final String previewReason;

  /// How the reel goes, in one plain line.
  final String flow;

  static AskodoxReelCard? from(Object? raw) {
    if (raw is! Map) return null;
    final card = raw['card'] is Map ? raw['card'] as Map : const {};
    final kind = '${raw['kind'] ?? ''}';
    if (kind.isEmpty) return null;
    final view = raw['preview'] is Map ? raw['preview'] as Map : const {};
    return AskodoxReelCard(
      kind: kind,
      side: '${raw['side'] ?? 'shop'}',
      businessId: '${raw['business_id'] ?? ''}',
      schedule: raw['schedule'] is Map ? Map<String, Object?>.from(raw['schedule'] as Map) : const {},
      lang: '${raw['lang'] ?? 'te'}',
      words: '${raw['words'] ?? ''}',
      what: '${card['what'] ?? ''}',
      when: '${card['when'] ?? ''}',
      how: '${card['how'] ?? ''}',
      wish: '${card['wish'] ?? ''}',
      now: raw['now'] == true,
      preview: [
        for (final i in (view['items'] is List ? view['items'] as List : const []))
          if (i is Map && '${i['line'] ?? ''}'.isNotEmpty) (line: '${i['line']}', photo: '${i['photo'] ?? ''}'),
      ],
      previewReason: '${view['reason'] ?? ''}',
      flow: '${view['flow'] ?? ''}',
    );
  }

  Map<String, Object?> toSave({required String businessId}) => {
        'side': side,
        'business_id': side == 'shop' ? businessId : '',
        'kind': kind,
        'schedule': schedule,
        'lang': lang,
        'words': words,
        'make_now': true,
      };

  /// What the page says aloud about the card (tell, then the person says yes / no / stop).
  String speech({required bool te}) {
    final shown = preview.map((p) => p.line).join(', ');
    final concept = [if (flow.isNotEmpty) flow, if (shown.isNotEmpty) (te ? 'మొదట: $shown.' : askodoxFill('First: {0}.', [shown]))].join(' ');
    return te
        ? '$what. $when. ${concept.isEmpty ? '' : '$concept '}$how అవును అంటే ${now ? 'ఇప్పుడే చేస్తాను' : 'మొదలుపెడతాను'}.'
        : askodoxFill('{0}. {1}. {2}{3} Say yes to {4}.', [what, when, concept.isEmpty ? '' : '$concept ', how, now ? askodoxWordsFor('make it now') : askodoxWordsFor('start')]);
  }
}

/// One reel (draft) from the server.
class AskodoxReelDraft {
  const AskodoxReelDraft({
    required this.id,
    required this.planId,
    required this.status,
    required this.reason,
    required this.caption,
    required this.videoPath,
  });

  final String id;
  final String planId;
  final String status;
  final String reason;
  final String caption;
  final String videoPath;

  bool get ready => status == 'ready' && videoPath.isNotEmpty;
  bool get making => status == 'making';

  static AskodoxReelDraft? from(Object? raw) {
    if (raw is! Map || '${raw['id'] ?? ''}'.isEmpty) return null;
    return AskodoxReelDraft(
      id: '${raw['id']}',
      planId: '${raw['plan_id'] ?? ''}',
      status: '${raw['status'] ?? ''}',
      reason: '${raw['reason'] ?? ''}',
      caption: '${raw['caption'] ?? ''}',
      videoPath: '${raw['video_path'] ?? ''}',
    );
  }
}

List<AskodoxReelDraft> askodoxReelDrafts(Object? raw) =>
    raw is List ? raw.map(AskodoxReelDraft.from).whereType<AskodoxReelDraft>().toList() : const [];

/// The way out for a reel that could not be made: (line, route to open or '').
(String, String) askodoxReelWayOut(AskodoxReelDraft d, {required bool te, String shopId = ''}) {
  final menu = shopId.isEmpty ? '/my-shop/menu' : '/desk/$shopId/menu';
  switch (d.reason) {
    case 'no_photos':
      return (askodoxWords(te, 'ఐటమ్స్‌కి ఫోటోలు లేవు. ఫోటోలు పెడితే రీల్ వస్తుంది.', 'Your items have no photos. Add photos for the reel.'), menu);
    case 'no_offers':
      return (askodoxWords(te, 'ఏ ఐటమ్‌కీ ఆఫర్ లేదు. ఒక ఐటమ్‌కి ఆఫర్ పెట్టండి.', 'No item has an offer. Put an offer on an item.'), menu);
    case 'no_sales':
      return (askodoxWords(te, 'గత 7 రోజుల్లో బిల్లులు లేవు.', 'No bills in the last 7 days.'), '');
    case 'no_my_photos':
      return (askodoxWords(te, 'ఈ రీల్ కోసం ఫోటోలు పెట్టండి.', 'Add photos for this reel.'), '');
    case 'no_credits':
      return (askodoxWords(te, 'AI Credits అయిపోయాయి. కొంచెం రీఛార్జ్ చేయండి.', 'AI Credits ran out. A small recharge brings reels back.'), '/ai-credits');
    case 'paused_quiet':
      return (askodoxWords(te, 'చివరి రీల్స్‌కి జవాబు రాలేదు, విరామం ఇచ్చాను. కావాలంటే మళ్ళీ ఆన్ చేయండి.', 'No answer to the last reels, so I paused them. Switch on again if you want.'), '');
    default:
      return (askodoxWords(te, 'ఈసారి రీల్ తయారవలేదు. తర్వాతి టైమ్‌కి మళ్ళీ చేస్తాను.', 'This reel could not be made. I will try again next time.'), '');
  }
}

/// The page's first line (tell + one example), spoken once.
String askodoxReelIntro({required bool te, required bool hasShop}) => te
    ? (hasShop
        ? 'మీ షాప్ ఐటమ్స్, ధరలతో రీల్స్ నేనే చేస్తాను. ఎప్పుడు కావాలో చెప్పండి, ఉదాహరణకు: ప్రతి సోమవారం సాయంత్రం 6 కి కొత్త ఐటమ్స్ రీల్. రెడీ అయ్యాక మీరు చూసి అవును అంటేనే బయటికి వెళ్తుంది.'
        : 'మీ ఫోటోలతో రీల్స్ నేనే చేస్తాను. ఎప్పుడు కావాలో చెప్పండి, ఉదాహరణకు: ప్రతి ఆదివారం ఉదయం 9 కి. రెడీ అయ్యాక మీరు చూసి అవును అంటేనే బయటికి వెళ్తుంది.')
    : (hasShop
        ? 'I make reels from your shop\'s items and prices. Say when, for example: every Monday at 6 pm, a new items reel. When it is ready you watch it; it goes out only after your yes.'
        : 'I make reels from your photos. Say when, for example: every Sunday at 9 am. When it is ready you watch it; it goes out only after your yes.');

/// The ONE ON / OFF switch of the whole Reel Machine (owner 2026-12-08: "user ki kavali antey on leda off"). No answer
/// from the server yet / an older server = ON (plans only exist when the person made one).
bool askodoxReelMachineOn(Map<String, Object?>? overview) => overview?['on'] != false;

/// What the switch says (shown and spoken when it is flipped).
String askodoxReelSwitchLine({required bool on, required bool te}) => on
    ? (askodoxWords(te, 'రీల్ మెషీన్ ఆన్‌లో ఉంది. మీరు చెప్పిన సమయానికి రీల్ రెడీ చేసి, మీ అవును కోసం చూపిస్తాను.', 'Reel Machine is ON. I make the reel at your time and show it for your yes.'))
    : (askodoxWords(te, 'రీల్ మెషీన్ ఆఫ్‌లో ఉంది. రీల్స్ తయారవ్వవు, నోటిఫికేషన్ రాదు, క్రెడిట్స్ కట్ అవ్వవు. మీ ప్లాన్‌లు అలాగే ఉంటాయి, ఆన్ చేస్తే మళ్ళీ మొదలవుతాయి.', 'Reel Machine is OFF. No reels are made, no notifications, no credits used. Your plans are kept and start again when you switch it ON.'));
