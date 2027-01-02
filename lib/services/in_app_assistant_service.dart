import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import '../config/theme/askodox_look.dart';
import '../core/flags/early_access.dart';
import '../core/i18n/app_words.dart' show askodoxWordsLanguage;
import '../core/net/kept_http.dart';
import '../core/net/server_restart.dart';

import '../core/flags/askodox_release_phase.dart';
import '../core/ui/ui_switches.dart' show askodoxOneSetupOn;
import '../features/home/domain/answer_card.dart';
import '../shared/widgets/lesson_story.dart' show askodoxRememberStoryPictures;
import '../core/auth/session_token.dart';

/// Live voice conversation (talk mode): the brain keeps answers to a couple of short spoken sentences.
bool askodoxTalkBrief = false;

/// Owner 2026-11-20 ("cash bill vey" answered "tap the button below"): when the brain names ONE screen to open, the
/// app opens it at once -- the button stays in the chat to come back. Set in `main()`; widget tests keep the button only.
bool askodoxAutoOpenAppActions = false;

/// Shopping mode switch in the chat (owner 2026-11-19): ON -> ASKODOX-registered shops answer first. OFF at app start.
bool askodoxShoppingMode = false;

/// The buy / sell switch (owner 2026-11-21): true while the person is on the Seller side of the app.
bool askodoxSellerMode = false;

/// One name on top (owner 2027-01-02, docs/designs/one-name-on-top/): the brain says with every answer whose matter it is,
/// Me or which of their businesses. Whether the app goes there by itself is the chat's choice.
bool get askodoxPlaceOnTop => AskodoxLook.fresh && askodoxOneSetupOn;

/// Where the person stands (owner phone test 2026-12-28): the work chosen on the chat box's button, the shop in view and
/// the job the app itself has just asked about in one line. It goes with their words as context for the AI, which still
/// chooses every action (rule ai-decides-actions). Set by the chat before each question.
class AskodoxWorkNow {
  String agent = '';
  String shop = '';

  /// A card or a yes of the talk waits on the screen; [whose] 'asked' = the last answer asked whose matter it is, 'held' =
  /// the person went back by hand and this talk stays where they are.
  bool open = false;
  String whose = '';
  String _asked = '';
  DateTime _askedAt = DateTime(0);

  /// The skill key of the question on the screen; '' when none, or when it was asked long ago.
  String get asked => DateTime.now().difference(_askedAt).inMinutes < 15 ? _asked : '';
  void ask(String key) {
    _asked = key;
    _askedAt = DateTime.now();
  }

  Map<String, Object?> toJson() =>
      {'agent': agent, 'shop': shop, 'asked': asked, if (open) 'open': true, if (whose.isNotEmpty) 'whose': whose};
}

final askodoxWorkNow = AskodoxWorkNow();

class InAppAssistantTurn {
  const InAppAssistantTurn({required this.role, required this.text});

  final String role;
  final String text;

  Map<String, String> toJson() => {'role': role, 'text': text};
}

// Added 2026-09-16 (round 9, roadmap Phase 1: "Reconnect what already
// works"). Mirrors backend/app/services/buyer_intelligence_service.py's
// build_buying_guide() output, now attached to the in-app assistant's
// response (see backend/app/api/routes/in_app_assistant.py) instead of only
// ever being computed for the WhatsApp pipeline. Parsed here so the data is
// available to the app rather than silently dropped -- the same mistake
// round 7 found and fixed for `entities`. No screen renders this yet; that
// UI is a deliberately separate next step (see
// docs/ASKODOX_EXECUTION_TRACKER.md's round-9 entry).
class BuyingGuide {
  const BuyingGuide({
    required this.subject,
    required this.questions,
    required this.decisionFramework,
  });

  final String subject;
  final List<String> questions;
  final List<String> decisionFramework;

  factory BuyingGuide.fromJson(Map<String, dynamic> json) => BuyingGuide(
        subject: (json['subject'] ?? '').toString(),
        questions: _stringList(json['questions']),
        decisionFramework: _stringList(json['decision_framework']),
      );

  static List<String> _stringList(Object? raw) => raw is List
      ? [for (final item in raw) item.toString()]
      : const <String>[];
}

/// One app destination from the chat-actions catalog (key, in-app route,
/// button label). Only internal routes ("/...") are ever accepted.
class AskodoxAppAction {
  const AskodoxAppAction({required this.key, required this.route, required this.label, this.stay = false});

  final String key;
  final String route;
  final String label;

  /// They asked WHERE it is: the way is the answer, the page waits behind the button and never covers it by itself.
  final bool stay;

  static AskodoxAppAction? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = '${raw['key'] ?? ''}'.trim();
    final route = '${raw['route'] ?? ''}'.trim();
    final label = '${raw['label'] ?? ''}'.trim();
    if (key.isEmpty || label.isEmpty || !askodoxIsInternalRoute(route)) return null;
    return AskodoxAppAction(key: key, route: route, label: label, stay: '${raw['stay'] ?? ''}' == 'yes');
  }
}

/// An in-app path only: starts with one "/", no scheme, host, ".." or spaces. One dot is fine: a page's own id has it
/// (`/my-shop/s.menu`; phone test 2026-12-31: refused here, so "opening it" was said and nothing opened).
bool askodoxIsInternalRoute(String route) =>
    RegExp(r'^/[A-Za-z0-9_\-/.]*(\?[A-Za-z0-9_\-=&:.%]*)?$').hasMatch(route) && !route.startsWith('//') && !route.contains('..');

class InAppAssistantDecision {
  const InAppAssistantDecision({
    required this.reply,
    required this.domain,
    required this.transactional,
    required this.action,
    required this.confidence,
    required this.source,
    this.entities = const <String, Object?>{},
    this.buyingGuide,
    this.mode = 'chat',
    this.searchReady,
    this.nextQuestion,
    this.searchSubject,
    this.facts = const <String, Object?>{},
    this.flexible = const <String>[],
    this.unknownCritical = const <String>[],
    this.readyReason = '',
    this.newNeed = false,
    this.conversationRelation = 'unknown',
    this.subjectChanged = false,
    this.advice,
    this.adviceLedger,
    this.intelligence,
    this.groundingVerified,
    this.groundingMode,
    this.honesty = const <String>[],
    this.appAction,
    this.switchMode,
    this.switchShop = '',
    this.appLanguage = '',
    this.paymentVoice = '',
    this.paymentVoiceShop = '',
    this.keep = const <Map<String, Object?>>[],
    this.shopMenu,
    this.suggestions = const <String>[],
    this.card,
    this.replyLanguage = '',
    this.chatCard = '',
    this.checkId = '',
  });

  /// The server is still reading this answer again (staff and testers): `askodoxAnswerFix` asks how it ended. '' = no.
  final String checkId;

  /// The in-chat card the AI chose for this turn (owner 2026-12-11, design ai-decides-actions §2.3): fare, recharge,
  /// partner_join, delivery_capability, seller_catalogue, order_rule, shop_agent, sell_listing, several_needs,
  /// message_seller; '' = none. Only apps that send capability `chat_cards` get one.
  final String chatCard;

  /// The AI answered this turn (owner 2026-12-11): only then do its own fields decide what happens; words never do.
  bool get aiDecided => (source == 'universal_ai' || source == 'library') && reply.trim().isNotEmpty;

  /// No AI answer this turn (no decision, `fallback`, an empty reply): the app's old word rules answer (offline case).
  bool get aiSilent => !aiDecided && !isSafetyReply;

  /// A safety or out-of-credits line: shown as the answer, nothing acts on it.
  bool get isSafetyReply => (source == 'safety' || source == 'credits') && reply.trim().isNotEmpty;

  /// An entity the AI set to the word "true" (`confirmed`, `directions`, `only_best`).
  bool entityTrue(String key) => (entityText(key) ?? '').toLowerCase() == 'true';

  /// One-screen answer card (backend answer_card.py, owner 2026-11-24); null for older backends / no card.
  final AskodoxAnswerCard? card;

  /// The language the server answered in ('' = older backend).
  final String replyLanguage;

  /// A shop on ASKODOX the person named (backend `shop_menu`): its menu as a card inside the chat, with the order
  /// already prepared when their own words named items. Null for other turns / older backends.
  final Map<String, Object?>? shopMenu;

  /// Smart Answer chips (backend reply_suggestions.py): 2-5 short things the
  /// user can tap to say next, drawn under the latest reply. A tap sends the
  /// chip's text as the user's message. Empty for older backends.
  final List<String> suggestions;

  /// Chat actions (backend chat_actions.py): ONE ASKODOX screen the user
  /// asked to open or use, shown as a button under the reply (never opened
  /// automatically). Null when the turn has none or the backend is older.
  final AskodoxAppAction? appAction;

  /// Buy / sell switch: 'seller' or 'buyer' when the reply offers a one-tap switch to that side; null otherwise.
  final String? switchMode;

  /// The business of theirs the app stands in from this answer on; '' = it stays.
  final String switchShop;

  /// The buttons and pages get this language now: they said it, or agreed to it. 'auto' = like the phone, '' = they stay.
  final String appLanguage;

  /// The voice that says payments speaks this language from now on ('' = it stays); in [paymentVoiceShop] the server has changed it too.
  final String paymentVoice;
  final String paymentVoiceShop;

  /// What their yes puts into this phone's own shelf: warranties ({id, item, shop, bought_on, until}). The server keeps none of it.
  final List<Map<String, Object?>> keep;

  /// Live web check for this reply (backend live_lookup.py): true = answered
  /// from live sources, false = a live check was needed but failed, null =
  /// no live check was needed (or an older backend).
  final bool? groundingVerified;

  /// 'quick' (one search) or 'deep' (several angles); null when none ran.
  final String? groundingMode;

  /// Honesty guard reasons the backend applied to this reply (for example an
  /// unbacked "fake / not released" verdict that was removed).
  final List<String> honesty;

  /// One-time advice memory: the concern raised in THIS reply (key,
  /// summary, severity, repeated, allowed), or null.
  final Map<String, Object?>? advice;

  /// The conversation's advice ledger after this turn; send it back as
  /// `adviceGiven` next turn. Null when the backend did not return one
  /// (older backend) -- keep the ledger you have.
  final List<Map<String, Object?>>? adviceLedger;

  /// The brain: this message starts a DIFFERENT need (not an answer to the
  /// one being discussed).
  final bool newNeed;

  /// Deterministic conversation-relation layer (APK 1305): same_topic /
  /// refinement / result_action / comparison / new_topic /
  /// return_to_previous / unknown.
  final String conversationRelation;

  /// True when the SUBJECT itself changed while the conversation continues
  /// (a comparison of new items, or a new subject inside the same domain):
  /// the active result deck belongs to a different need and must retire.
  final bool subjectChanged;

  /// Conversation Decision Brain: is a search justified NOW? Null = the
  /// backend gave no readiness (older backend / model omitted it); the app
  /// then keeps its offline rule.
  final bool? searchReady;

  /// The ONE next question when the search is not justified yet.
  final String? nextQuestion;

  /// One consolidated search phrase built from everything the user said.
  final String? searchSubject;

  /// Accumulated facts from the whole conversation (keys chosen by the brain).
  final Map<String, Object?> facts;

  /// Facts the user is flexible about ("any", "X okay, others also fine").
  final List<String> flexible;

  /// What still materially changes the decision.
  final List<String> unknownCritical;
  final String readyReason;

  /// The brain decides readiness for this turn.
  bool get gatesSearch => usable && searchReady != null;

  /// Decision-brain mode from the backend: `advice` (reasoning, never result
  /// cards), `commerce` (search / act), `follow_up` (about options already
  /// shown) or `chat`. Older backends omit it (= chat).
  final String mode;

  bool get isAdvice => mode == 'advice';

  final String reply;
  final String domain;
  final bool transactional;
  final String action;
  final double confidence;
  final String source;

  /// Semantic facts extracted by the Universal AI layer. These are deliberately
  /// separate from the natural reply so deterministic business modules can use
  /// meaning directly instead of re-parsing keyword-prefixed text.
  final Map<String, Object?> entities;

  /// Present only for a genuine buy-side PRODUCT/FOOD message with a known
  /// subject -- see buyer_guide_gate.py on the backend. Null otherwise.
  final BuyingGuide? buyingGuide;

  /// Master command round 2 (backend intelligence_gate.py): a sourced tax /
  /// GST, fraud & market reality or smart-trick card for THIS turn, only when
  /// the user's own words asked. Null otherwise and from older backends.
  final Map<String, Object?>? intelligence;

  /// A real AI answer (a kept answer-library answer counts too: it was the AI's answer to the same question).
  bool get usable => aiDecided;

  factory InAppAssistantDecision.fromJson(Map<String, dynamic> json) {
    // Explainer engine: the pictures of this answer's story slides (lesson_story.dart finds them by caption).
    askodoxRememberStoryPictures(json['story_pictures']);
    final rawEntities = json['entities'];
    final entities = <String, Object?>{};
    if (rawEntities is Map) {
      for (final entry in rawEntities.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        if (key.isNotEmpty && entry.value != null) {
          entities[key] = entry.value;
        }
      }
    }

    final rawGuide = json['buying_guide'];
    final state = json['state'] is Map ? Map<String, dynamic>.from(json['state'] as Map) : const <String, dynamic>{};
    List<String> names(Object? raw) => raw is List ? [for (final v in raw) '$v'.trim()].where((v) => v.isNotEmpty).toList() : const [];
    final rawReady = json['search_ready'];

    return InAppAssistantDecision(
      reply: (json['reply'] ?? '').toString(),
      domain: (json['domain'] ?? 'UNKNOWN').toString().toUpperCase(),
      transactional: json['transactional'] == true,
      action: (json['action'] ?? '').toString(),
      confidence: (json['confidence'] as num?)?.toDouble() ?? 0.0,
      source: (json['source'] ?? 'fallback').toString(),
      entities: Map.unmodifiable(entities),
      buyingGuide:
          rawGuide is Map ? BuyingGuide.fromJson(Map<String, dynamic>.from(rawGuide)) : null,
      mode: (json['mode'] ?? 'chat').toString().toLowerCase(),
      searchReady: rawReady is bool ? rawReady : null,
      nextQuestion: (json['next_question'] as String?)?.trim().isEmpty ?? true ? null : (json['next_question'] as String).trim(),
      searchSubject: (json['search_subject'] as String?)?.trim().isEmpty ?? true ? null : (json['search_subject'] as String).trim(),
      facts: state['facts'] is Map ? Map<String, Object?>.unmodifiable(Map<String, Object?>.from(state['facts'] as Map)) : const {},
      flexible: names(state['flexible']),
      unknownCritical: names(state['unknown_critical']),
      readyReason: (json['ready_reason'] ?? '').toString(),
      newNeed: json['new_need'] == true,
      conversationRelation: (json['conversation_relation'] ?? 'unknown').toString(),
      subjectChanged: json['subject_changed'] == true,
      advice: json['advice'] is Map ? Map<String, Object?>.unmodifiable(Map<String, Object?>.from(json['advice'] as Map)) : null,
      adviceLedger: json['advice_ledger'] is List
          ? List<Map<String, Object?>>.unmodifiable([
              for (final entry in json['advice_ledger'] as List)
                if (entry is Map) Map<String, Object?>.unmodifiable(Map<String, Object?>.from(entry)),
            ])
          : null,
      intelligence: json['intelligence'] is Map
          ? Map<String, Object?>.unmodifiable(Map<String, Object?>.from(json['intelligence'] as Map))
          : null,
      groundingVerified: json['grounding'] is Map ? (json['grounding'] as Map)['verified'] == true : null,
      groundingMode: json['grounding'] is Map ? (json['grounding'] as Map)['mode']?.toString() : null,
      honesty: names(json['honesty']),
      appAction: AskodoxAppAction.fromJson(json['app_action']),
      switchMode: switch (json['switch_mode']) { 'seller' => 'seller', 'buyer' => 'buyer', _ => null },
      switchShop: '${json['switch_shop'] ?? ''}',
      appLanguage: '${json['app_language'] ?? ''}',
      paymentVoice: '${json['payment_voice'] ?? ''}',
      paymentVoiceShop: '${json['payment_voice_shop'] ?? ''}',
      keep: json['keep'] is List
          ? [for (final k in json['keep'] as List) if (k is Map) Map<String, Object?>.from(k)]
          : const <Map<String, Object?>>[],
      shopMenu: json['shop_menu'] is Map ? Map<String, Object?>.unmodifiable(Map<String, Object?>.from(json['shop_menu'] as Map)) : null,
      suggestions: names(json['suggestions']).take(5).toList(growable: false),
      card: AskodoxAnswerCard.fromJson(json['card']),
      replyLanguage: json['reply_language'] is String ? (json['reply_language'] as String).trim() : '',
      chatCard: json['chat_card'] is String ? (json['chat_card'] as String).trim().toLowerCase() : '',
      checkId: json['check_id'] is String ? (json['check_id'] as String).trim() : '',
    );
  }

  String? entityText(String key) {
    final value = entities[key.trim().toLowerCase()];
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  num? entityNumber(String key) {
    final value = entities[key.trim().toLowerCase()];
    if (value is num) return value;
    return num.tryParse(value?.toString() ?? '');
  }
}

class InAppAssistantService {
  const InAppAssistantService({http.Client? client}) : _client = client;

  static const _defaultBaseUrl =
      'https://podx-ai-connect-production-3279.up.railway.app';
  static const _baseUrl = String.fromEnvironment(
    'ASKODOX_API_BASE_URL',
    defaultValue: _defaultBaseUrl,
  );

  final http.Client? _client;

  /// The person is about to ask (mic opened, first letters typed): the connection is made while they speak or write, so
  /// the question itself does not wait for it.
  static void warmUp() => AskodoxKeptHttp.warm(Uri.parse(_baseUrl));

  /// An edge refusal of the streamed question is asked again when it came within this time.
  static const streamResendWithin = Duration(seconds: 25);

  Future<InAppAssistantDecision?> decide({
    required String message,
    required String locale,
    required List<InAppAssistantTurn> history,
    String? location,
    Map<String, Object?>? searchedFor,
    List<Map<String, Object?>>? adviceGiven,
    String? authToken,
    bool restartResent = false,
  }) async {
    final clean = message.trim();
    // A real session token lets the brain use THIS user's earlier requests (personal answers).
    final token = authToken == null || authToken.isEmpty || authToken == 'OTP_VERIFIED' || authToken == 'DEMO_ONLY'
        ? null
        : authToken;
    if (clean.isEmpty) return null;
    final cleanLocation = location?.trim();

    final ownClient = _client == null;
    final client = _client ?? askodoxKeptHttp;
    final sent = Stopwatch()..start();
    try {
      final response = await client
          .post(
            Uri.parse('$_baseUrl/api/in-app/assistant'),
            headers: _headers(token, 'application/json'),
            body: jsonEncode(_body(clean, locale, history, cleanLocation, searchedFor, adviceGiven)),
          )
          // A full how-to guide takes 10-30 s to write (owner probe 2026-11-10); at 15 s the
          // phone gave up and showed the generic reply instead of the answer.
          .timeout(const Duration(seconds: 45));

      if (askodoxEdgeDown(response.statusCode, response.body)) {
        if (!await _waitForRestart(client, sent.elapsed, restartResent)) return null;
        return await decide(
          message: message,
          locale: locale,
          history: history,
          location: location,
          searchedFor: searchedFor,
          adviceGiven: adviceGiven,
          authToken: authToken,
          restartResent: true,
        );
      }
      if (AskodoxServerRestart.instance.waiting.value) AskodoxServerRestart.instance.markUp();
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      return InAppAssistantDecision.fromJson(decoded);
    } on TimeoutException {
      AskodoxKeptHttp.drop(); // it may be the connection that hangs
      return null;
    } on http.ClientException {
      return null;
    } on FormatException {
      return null;
    } catch (_) {
      return null;
    } finally {
      if (ownClient) client.close();
    }
  }

  /// Speed fix 2 (server restart): Railway's edge answered for a stopped server. The question is sent ONCE more, after
  /// the shared /health poll says the server is back, and only when that answer came within 3 s -- a refused
  /// connection, so the question never reached a server and nothing was charged. A slower 502 may mean the old server
  /// was already working on it: then it is not sent again (the person sees the strip and asks again).
  /// The stream route sends its first line at once when a server has the question, so an edge answer there always means
  /// nobody had it: [within] is longer (tester 2026-12-16: the edge tried the stopped server for 15 s, then 502).
  Future<bool> _waitForRestart(http.Client client, Duration answeredIn, bool alreadyResent,
      {Duration within = const Duration(seconds: 3)}) async {
    AskodoxServerRestart.instance.markDown();
    if (alreadyResent || answeredIn > within) return false;
    return AskodoxServerRestart.instance.untilBack(() async {
      try {
        final r = await client.get(Uri.parse('$_baseUrl/health')).timeout(const Duration(seconds: 5));
        return r.statusCode >= 200 && r.statusCode < 300;
      } catch (_) {
        return false;
      }
    });
  }

  Map<String, String> _headers(String? token, String accept) => {
        'Accept': accept,
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Map<String, Object?> _body(String clean, String locale, List<InAppAssistantTurn> history, String? cleanLocation,
          Map<String, Object?>? searchedFor, List<Map<String, Object?>>? adviceGiven) =>
      {
        'message': clean,
        'locale': locale,
        'history': history.takeLast(12).map((turn) => turn.toJson()).toList(),
        if (cleanLocation != null && cleanLocation.isNotEmpty) 'location': cleanLocation,
        if (searchedFor != null && searchedFor.isNotEmpty) 'searched_for': searchedFor,
        if (adviceGiven != null && adviceGiven.isNotEmpty) 'advice_given': adviceGiven,
        'work': askodoxWorkNow.toJson(),
        // What the buttons and pages are in: an answer may change it (docs/designs/app-language-by-chat/).
        if (askodoxWordsLanguage.isNotEmpty) 'screens': askodoxWordsLanguage,
        // This build renders [ok] / [caution] / [risk] meaning tags and
        // shows a chat-action button (app_action) under a reply. A Phase 1
        // build opens only Phase 1 screens, so the brain offers only those.
        // 'suggestions' = this build draws tap chips under the reply.
        'capabilities': ['meaning_tags', 'app_actions', 'shop_menu', 'suggestions', if (!askodoxPhase2) 'phase1_only', if (askodoxTalkBrief) 'talk_brief', if (askodoxAutoOpenAppActions) 'auto_open', if (askodoxShoppingMode) 'shopping_mode', if (!askodoxPhase2 && (askodoxShoppingMode || askodoxSellerMode)) 'shopping_tools', askodoxSellerMode ? 'seller_mode' : 'buyer_mode', if (askodoxPlaceOnTop) ...['auto_side', 'side_on_button', 'place_on_top'], 'answer_card', 'chat_cards', 'payment_voice', 'skill_cards', 'purchase_bill_card', 'marketing_cards', 'camera_cards', 'history_cards', if (!askodoxEarlyAccessSoon('/me/vault')) 'keep_on_phone', if (!askodoxEarlyAccessSoon('/me/family-list')) 'home_list', if (!askodoxEarlyAccessSoon('/me/wrong-payment')) 'wrong_payment', if (!askodoxEarlyAccessSoon('/pos/x/ready')) 'shop_ready', if (askodoxOneSetupOn) ...['one_setup', 'open_by_id']],
      };

  /// The same decision as [decide], but a long answer (how-to guide / advice) is shown
  /// while it is written: [onText] gets the whole text so far after every piece ('' when a
  /// started answer is withdrawn for a fallback). The returned decision is the real answer
  /// -- callers handle it exactly like [decide]'s. An older backend without the stream
  /// route (404 / 405) is asked through [decide]. [onTextDone] (optional): the streamed text is complete
  /// (`text_done`) while the rest of the decision is still being written -- a spoken turn may say its last
  /// sentence now (owner 2026-11-22). Older backends never send it. [onHold] (optional): a live search is starting --
  /// one short line to say at once (owner 2026-11-26).
  Future<InAppAssistantDecision?> decideStreaming({
    required String message,
    required String locale,
    required List<InAppAssistantTurn> history,
    required void Function(String textSoFar) onText,
    void Function()? onTextDone,
    void Function(String line)? onHold,
    void Function(String stage)? onStage,
    String? location,
    Map<String, Object?>? searchedFor,
    List<Map<String, Object?>>? adviceGiven,
    String? authToken,
    bool restartResent = false,
  }) async {
    final clean = message.trim();
    final token = authToken == null || authToken.isEmpty || authToken == 'OTP_VERIFIED' || authToken == 'DEMO_ONLY'
        ? null
        : authToken;
    if (clean.isEmpty) return null;
    final cleanLocation = location?.trim();
    final ownClient = _client == null;
    final client = _client ?? askodoxKeptHttp;
    var shown = '';
    try {
      final request = http.Request('POST', Uri.parse('$_baseUrl/api/in-app/assistant/stream'))
        ..headers.addAll(_headers(token, 'application/x-ndjson, application/json'))
        ..body = jsonEncode(_body(clean, locale, history, cleanLocation, searchedFor, adviceGiven));
      final sent = Stopwatch()..start();
      final response = await askodoxSend(client, request, const Duration(seconds: 30));
      if (response.statusCode == 502 || response.statusCode == 503 || response.statusCode == 504) {
        final text = (await askodoxWholeAnswer(response, const Duration(seconds: 10))).body;
        if (!askodoxEdgeDown(response.statusCode, text)) return null;
        if (!await _waitForRestart(client, sent.elapsed, restartResent, within: streamResendWithin)) return null;
        return await decideStreaming(
          message: message,
          locale: locale,
          history: history,
          onText: onText,
          onTextDone: onTextDone,
          onHold: onHold,
          location: location,
          searchedFor: searchedFor,
          adviceGiven: adviceGiven,
          authToken: authToken,
          restartResent: true,
        );
      }
      if (AskodoxServerRestart.instance.waiting.value) AskodoxServerRestart.instance.markUp();
      if (response.statusCode == 404 || response.statusCode == 405) {
        await askodoxWholeAnswer(response, const Duration(seconds: 10));
        return await decide(
          message: message,
          locale: locale,
          history: history,
          location: location,
          searchedFor: searchedFor,
          adviceGiven: adviceGiven,
          authToken: authToken,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        // Read to the end, so the kept connection is free for the next question.
        unawaited(askodoxWholeAnswer(response, const Duration(seconds: 10)).then((_) {}, onError: (Object _) {}));
        return null;
      }
      // Between two pieces at most 45 s (routing + a full answer can take that long before
      // the first piece); no fixed limit for the whole answer while text keeps coming. Read
      // to the end with listen + a Completer: never await a subscription cancel (it hangs
      // fake-async widget tests -- see AskodoxScaleReader).
      final done = Completer<InAppAssistantDecision?>();
      InAppAssistantDecision? result;
      Timer? idle;
      late final StreamSubscription<String> lines;
      void finish(InAppAssistantDecision? value) {
        idle?.cancel();
        if (!done.isCompleted) done.complete(value);
      }

      void arm() {
        idle?.cancel();
        idle = Timer(const Duration(seconds: 45), () {
          unawaited(lines.cancel());
          finish(null);
        });
      }

      lines = response.stream.transform(utf8.decoder).transform(const LineSplitter()).listen(
        (line) {
          arm();
          if (line.trim().isEmpty) return;
          final Object? event;
          try {
            event = jsonDecode(line);
          } on FormatException {
            return;
          }
          if (event is! Map<String, dynamic>) return;
          switch (event['type']) {
            case 'delta':
              shown += '${event['text'] ?? ''}';
              onText(shown);
            case 'reset':
              shown = '';
              onText('');
            case 'text_done':
              onTextDone?.call();
            case 'hold':
              // A live search is starting: one short "let me check" line, said at once, never part of the answer.
              final line = '${event['text'] ?? ''}'.trim();
              if (line.isNotEmpty) onHold?.call(line);
            case 'stage':
              // A real long step starts now (web search, pictures, a file ...): the chat's status line says it.
              final stage = '${event['stage'] ?? ''}'.trim();
              if (stage.isNotEmpty) onStage?.call(stage);
            case 'final':
              final decision = event['decision'];
              result = decision is Map<String, dynamic> ? InAppAssistantDecision.fromJson(decision) : null;
            case null when event.containsKey('reply'):
              // A server that answered with the plain /assistant JSON.
              result = InAppAssistantDecision.fromJson(event);
          }
        },
        onError: (Object _) => finish(null),
        onDone: () => finish(result),
        cancelOnError: true,
      );
      arm();
      return await done.future;
    } on TimeoutException {
      return null;
    } on http.ClientException {
      return null;
    } on FormatException {
      return null;
    } catch (_) {
      return null;
    } finally {
      if (ownClient) client.close();
    }
  }

  static final Map<String, String> _localized = {};

  /// One deal question in the conversation language (any language the AI
  /// supports). Null when it cannot be localized -- the caller keeps its own
  /// fallback. English needs no call.
  Future<String?> localizeQuestion(String text, {required String language}) async {
    final clean = text.trim();
    final lang = language.trim().toLowerCase();
    if (clean.isEmpty || lang.isEmpty || lang.split('-').first == 'en') return null;
    final key = '$lang|$clean';
    if (_localized[key] case final cached?) return cached;
    final ownClient = _client == null;
    final client = _client ?? askodoxKeptHttp;
    try {
      final response = await client
          .post(
            Uri.parse('$_baseUrl/api/in-app/assistant/localize'),
            headers: {'Accept': 'application/json', 'Content-Type': 'application/json', ...askodoxTokenHeader()},
            body: jsonEncode({'text': clean, 'language': language}),
          )
          .timeout(const Duration(seconds: 6));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final out = decoded is Map ? '${decoded['text'] ?? ''}'.trim() : '';
      if (out.isEmpty || decoded['localized'] != true) return null;
      return _localized[key] = out;
    } catch (_) {
      return null;
    } finally {
      if (ownClient) client.close();
    }
  }
}

extension<T> on Iterable<T> {
  Iterable<T> takeLast(int count) {
    if (count <= 0) return const Iterable.empty();
    final list = toList(growable: false);
    if (list.length <= count) return list;
    return list.skip(list.length - count);
  }

}
