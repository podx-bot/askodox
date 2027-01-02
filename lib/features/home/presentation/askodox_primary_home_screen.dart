import '../../../core/navigation/back_goes_home.dart';
import '../../../core/net/outbound_clicks.dart';
import '../../../core/ui/mode_names.dart';
import '../../../config/theme/askodox_look.dart';
import '../../finance/finance_item_screen.dart';
import '../../../core/flags/askodox_remote_flags.dart';
import '../../../core/net/net_quality.dart';
import '../../../core/net/server_restart.dart';
import '../../notifications/application/askodox_notifications.dart' show askodoxDeviceNotificationsProvider;
import '../../business/presentation/biz_chat.dart';
import '../../business/presentation/biz_hub.dart' show askodoxBizAllowed;
import '../../pos/data/pos_repository.dart'
    show AskodoxJson, AskodoxPosException, askodoxListsAfterTalk, askodoxPosList, askodoxPosRepositoryProvider;
import '../../pos/application/catalog_video_handoff.dart';
import '../../ondc/ondc_order_sheet.dart' show askodoxOpenOndcSheet;
import 'chat_nothing_found_card.dart';
import '../../camera_work/camera_work_screen.dart' show AskodoxCameraWorkPhoto, askodoxCameraWorkPhotoProvider;
import '../../agents/agent_pages.dart' show askodoxAgentById, askodoxAgentView, askodoxAutoAgent;
import '../../agents/agent_picker.dart';
import '../../money_home/money_home_store.dart' show askodoxMoneyShopProvider, askodoxMyShopsProvider, askodoxPickShop;
import '../application/my_place.dart';
import '../../../shared/widgets/chat_pins.dart' show AskodoxChatPinStrip, askodoxLiveOrderChip, askodoxLiveOrderWords, askodoxLiveOrdersProvider, askodoxOpenLiveOrder, askodoxWaitingPills;
import '../../../core/flags/askodox_release_phase.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/rendering.dart' show RenderAbstractViewport, ScrollDirection;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/environment.dart';
import '../../../core/api/api_models.dart';
import '../../../core/providers/app_settings_provider.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../services/in_app_assistant_service.dart';
import '../../../services/real_product_match_service.dart';
import '../../../services/multimodal_capture_service.dart';
import '../../../services/reply_speech_service.dart';
import '../../../services/support_escalation_service.dart';
import '../domain/answer_fix.dart';
import '../domain/app_care.dart';
import '../domain/complaint_ask.dart';
import '../domain/home_tile_answers.dart';
import '../domain/offline_questions.dart';
import '../domain/own_money_records.dart';
import '../../phone_os/phone_os.dart'
    show
        AskodoxLiveHeard,
        AskodoxLiveWords,
        askodoxFreeMicForRecording,
        askodoxLiveHeard,
        askodoxLiveLevel,
        askodoxCheckLiveMic,
        askodoxLiveMicBroken,
        askodoxLiveMicErrorIsFinal,
        askodoxLiveMicReady,
        askodoxLiveMicStop,
        askodoxPhoneOsProvider,
        askodoxStripWakeWords;
import '../../phone_os/hey_asko_ear.dart';
import '../../../core/ui/ui_switches.dart' show askodoxCompanionInChatOn, askodoxEyeShown, askodoxHeyAskoInChat, askodoxHomeTilesOn, askodoxOneSetupOn, askodoxSkillCardsOn;
import '../../pos/data/pos_payment_alerts.dart' show askodoxJoinStaffShopVoices, askodoxPaymentAlertsBridgeProvider, askodoxSayPaymentsIn;
import '../../pos/data/payment_shapes_sync.dart' show askodoxSyncPaymentShapes;
import '../../try_on/try_on_kind.dart';
import '../../vault/vault_logic.dart' show askodoxVaultOfChat;
import '../../vault/vault_store.dart' show askodoxVaultProvider;
import '../../unpaid/unpaid_card.dart';
import '../../../services/voice_endpointing.dart';
import '../../../services/voice_transcription_service.dart';
import '../../catalog/application/conversation_turn_store.dart';
import '../../deal_brain/data/listed_brands.dart';
import '../../deal_brain/domain/brand_lexicon.dart';
import '../../deal_brain/application/universal_deal_brain.dart';
import '../../deal_brain/application/universal_deal_controller.dart';
import '../../deal_brain/domain/universal_deal.dart';
import '../../location/application/location_controller.dart';
import '../../location/domain/geo_models.dart';
import '../../matching/data/universal_match_repository.dart';
import '../../orders/data/order_repository.dart';
import '../../selling/data/seller_listing_repository.dart';
import '../../../shared/widgets/net_picture.dart';
import '../application/conversation_archive.dart';
import '../application/history_files.dart';
import '../application/match_action_executor.dart';
import '../../companion/companion_hub.dart';
import '../application/saved_options.dart';
import '../domain/follow_up_router.dart';
import '../domain/search_readiness.dart';
import '../../shops/application/shop_place_taker.dart' show askodoxShopPlaceTakerProvider;
import '../domain/shopping_mode.dart';
import '../domain/reply_links.dart';
import 'reply_link_chips.dart';
import 'moved_line.dart';
import 'side_chips.dart';
import '../../../services/self_heal_reporter.dart';
import '../data/greeting_repository.dart';
import '../data/home_for_you.dart';
import '../domain/attachment_intent.dart';
import '../domain/image_studio.dart';
import '../domain/reply_suggestions.dart';
import '../domain/result_board.dart';
import '../../../shared/widgets/rich_reply.dart';
import '../domain/conversation_closing.dart';
import '../domain/place_phrase.dart';
import '../../profile/data/user_profile_repository.dart';
import '../../selling/data/catalogue_repository.dart';
import '../../selling/domain/seller_catalogue.dart';
import '../../selling/presentation/catalogue_widgets.dart';
import '../../growth/application/leads_feed.dart';
import '../../growth/data/growth_repository.dart';
import '../../mobility/application/mobility_draft.dart' show MobilityDraft, askodoxMobilityDraftProvider, askodoxMobilityPoint;
import '../../mobility/data/mobility_repository.dart';
import '../../growth/data/partner_tracking.dart';
import '../../growth/presentation/benefits_widgets.dart';
import '../../../core/share/askodox_image_share.dart';
import '../../../core/startup/after_start.dart';
import '../../../core/startup/startup_hint.dart';
import '../../../services/chat_attachment_service.dart';
import '../../../services/image_studio_service.dart';
import '../../../services/media_picker.dart';
import '../../location/presentation/map_pin_picker.dart';
import '../domain/active_role.dart';
import '../domain/chat_action_intent.dart';
import '../domain/chat_result_policy.dart';
import '../domain/conversation_language.dart';
import '../domain/need_clarification.dart';
import '../domain/need_state.dart';
import '../domain/home_request_routing.dart';
import '../domain/semantic_deal_input.dart';
import '../../smart_tools/domain/tool_intent_router.dart';
import '../../intelligence/presentation/intelligence_card.dart';
import '../../companion/askodox_companion.dart';
import '../../companion/companion_voice.dart';
import 'deal_lifecycle_panel.dart';
import '../data/askodox_video_service.dart';
import '../data/taxonomy_repository.dart';
import 'video_viewer_screen.dart';
import 'video_study_panel.dart';
import '../../guide/in_app_guide.dart';
import '../../../core/navigation/said_words.dart';
import '../../../core/navigation/top_route.dart';
import '../../staff/askodox_staff_access.dart';
import '../domain/result_board_tabs.dart';
import 'result_board_tab_row.dart';
import 'attachment_menu.dart';
import 'chat_bill_card.dart';
import 'chat_status_line.dart';
import '../domain/make_intent.dart';
import 'chat_calc_card.dart';
import 'talk_bill.dart';
import 'fare_card.dart';
import '../../services/domain/service_logic.dart';
import '../../services/presentation/service_card.dart';
import '../../trips/domain/trip_logic.dart';
import '../../trips/presentation/join_card.dart';
import '../../trips/presentation/trip_card.dart';
import '../../trips/presentation/trip_strip.dart';
import '../../trips/presentation/ride_where_card.dart';
import '../../glasses/glasses_mode.dart';
import 'offline_ask_strip.dart';
import 'chat_order_live_card.dart' show AskodoxOpenOrder;
import 'chat_shop_menu_card.dart';
import 'chat_confirm_row.dart';
import '../application/chat_shop_cart.dart';
import '../application/voice_mode.dart';
import '../../../core/diagnostics/test_mode.dart';
import '../data/availability_watch_repository.dart';
import '../domain/answer_card.dart';
import 'answer_card_view.dart';
import 'package:podx/shared/widgets/askodox_brand.dart';
import '../../../shared/widgets/askodox_chat_bar.dart';
import '../../../core/async/within.dart';
import '../../camera_eyes/eyes_session.dart' show AskodoxEyesHomeLine;
import '../../wrong_payment/wrong_payment_screen.dart' show AskodoxWrongPayHomeLine;
import '../../guide/eye_bar.dart' show askodoxEyeOnProvider, askodoxEyeSwitchLine;
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'fresh_home.dart';
import 'skill_cards.dart';
import '../../steps/presentation/said_answers.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/i18n/how_many.dart';
import '../../../core/i18n/app_words.dart';

Color get _ink => AskodoxLook.adapt(const Color(0xFF2B1A0B));
/// ON in the real app (main.dart): typed turns are answered with voice too. Widget tests keep it OFF.
bool askodoxSpeakTypedReplies = false;

/// Owner 2026-12-02: "chat chesthe chat lo, voice chepthe voice lo" -- a typed turn (or a tapped chip) is answered in
/// text only; a spoken turn is answered in voice (streamed while it is written). Mute still silences everything.
bool askodoxReplyFollowsInput = false;

/// The route to open for a chat request: a new bill carries the spoken items (with a number in them) so the bill
/// screen starts with them in its review sheet ("chicken biryani 2, cash bill").
String askodoxAppActionRoute(String route, String said) => askodoxSaidRoute(_withWords(route, said));

String _withWords(String route, String said) {
  // Canvas StaffAdd / Order (owner 2026-11-29): today's attendance and the order split page get the words too.
  final carriesWords = route == '/my-shop/attendance' ||
      route == '/catalog-site' ||
      route == '/mentor' ||
      route == '/reels/auto' ||
      route == '/notices/new' ||
      route == '/my-shop/split' ||
      RegExp(r'^/biz/[^/]+/staff/(today|split)$').hasMatch(route);
  if (carriesWords && said.trim().isNotEmpty) {
    return Uri(path: route, queryParameters: {'say': said.trim()}).toString();
  }
  final isSale = route == '/my-shop/sale' || RegExp(r'^/pos/[^/]+/sale$').hasMatch(route);
  if (!isSale || !RegExp(r'\d').hasMatch(said)) return route;
  return Uri(path: route, queryParameters: {'say': said.trim()}).toString();
}

Color get _muted => AskodoxLook.adapt(const Color(0xFF57432F));
Color get _blue => AskodoxLook.adapt(const Color(0xFF0F5E63));

// New look (owner 2026-12-27): the person's words in a soft tint, ASKODOX's words plain on the page, both in bigger letters.
Color get _userFill => AskodoxLook.fresh ? AskodoxLook.saidTint : _blue;
Color get _userInk => AskodoxLook.fresh ? AskodoxLook.text : AskodoxLook.sheet;
BorderRadius get _userShape => AskodoxLook.fresh
    ? const BorderRadius.only(
        topLeft: Radius.circular(22), topRight: Radius.circular(22), bottomLeft: Radius.circular(22), bottomRight: Radius.circular(6))
    : BorderRadius.circular(18);
TextStyle _replyStyle() => TextStyle(
    color: _ink,
    fontSize: AskodoxLook.fresh ? 18 : null,
    height: AskodoxLook.fresh ? 1.5 : 1.35,
    fontWeight: AskodoxLook.fresh ? FontWeight.w400 : FontWeight.w500);

String askodoxAttachmentMimeType(String filename) {
  final extension = filename.toLowerCase().split('.').last;
  return switch (extension) {
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'csv' => 'text/csv',
    'txt' => 'text/plain',
    'json' => 'application/json',
    _ => 'application/octet-stream',
  };
}

// Injectable so widget tests can drive the whole chat → matching → results
// flow without the network. Production uses the same default instances the
// screen always constructed directly.
final askodoxAssistantServiceProvider =
    Provider<InAppAssistantService>((ref) => const InAppAssistantService());
final askodoxRealProductMatchServiceProvider =
    Provider<RealProductMatchService>((ref) => const RealProductMatchService());
final askodoxSupportEscalationServiceProvider =
    Provider<SupportEscalationService>((ref) => const SupportEscalationService());
final askodoxReplySpeechServiceProvider =
    Provider<ReplySpeechService>((ref) => const ReplySpeechService());
final askodoxVoiceTranscriptionServiceProvider =
    Provider<VoiceTranscriptionService>(
        (ref) => const VoiceTranscriptionService());

/// Main Chat voice state: Idle → Listening → Understanding (Sarvam STT)
/// → Thinking (ASKODOX AI) → Speaking (reply voice).
enum _VoicePhase { idle, recording, transcribing, thinking, speaking }

class AskodoxPrimaryHomeScreen extends ConsumerStatefulWidget {
  const AskodoxPrimaryHomeScreen({super.key});
  @override
  ConsumerState<AskodoxPrimaryHomeScreen> createState() =>
      _AskodoxPrimaryHomeScreenState();
}

class _AskodoxPrimaryHomeScreenState
    extends ConsumerState<AskodoxPrimaryHomeScreen> with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final _scrollController = ScrollController();

  /// Where the latest question starts in the chat (see [_scrollBottom]).
  final _exchangeTop = GlobalKey();
  final _store = ConversationTurnStore(time: AskodoxHistoryFiles.instance.time);
  final List<ConversationTurnRecord> _turns = [];

  // Rich results embedded in the conversation, keyed by the index of the
  // assistant turn they belong to. Earlier result sets stay in the history
  // while the user refines, like any other chat message.
  final Map<int, AskodoxChatResults> _resultsByTurn = {};

  /// One-time advice memory for THIS conversation: concerns the brain has
  /// already explained (key / summary / severity), sent back every turn.
  List<Map<String, Object?>> _adviceLedger = const [];
  final Map<int, UniversalDeal> _dealByTurn = {};

  /// Names searched from the nothing-found card's step-1 yes: their own results never suggest again (no loop).
  final Set<String> _similarAsked = {};

  /// What the buyer asked for on this turn, for the nothing-found card (buy asks only).
  String? _wantSubjectFor(int index) {
    final deal = _dealByTurn[index];
    if (deal == null || deal.intent != DealIntent.buy) return null;
    final subject = (deal.subject ?? '').trim();
    return subject.isEmpty ? null : subject;
  }
  final Map<int, String> _roleNoticeByTurn = {};
  // A ready-made seller catalogue open in the conversation.
  AskodoxCatalogueTemplate? _catalogue;

  /// Something the user just tried failed (attachment, publish): the
  /// companion shows recovery until the next message.
  bool _companionError = false;
  final Set<String> _catalogueSelected = {};
  int? _catalogueTurn;
  /// The assistant turn whose question the person may be answering (owner 2026-12-11: only then does a short reply
  /// go back to that card before the AI): the catalogue offer, the photo draft's price, the shop cart's "send it?".
  int? _catalogueAskTurn;
  int? _draftAskTurn;
  int? _cartAskTurn;
  /// This turn's answer came from the AI (its card replaces the streamed line).
  bool _turnAiDecided = false;
  /// The open అవును / సరిచెయ్యి / కాదు row, by ASSISTANT turn (ONE at a time; not kept in History).
  final Map<int, _ChatConfirm> _confirmByTurn = {};
  /// "Send to (the shop)" under the AI's answer to a message meant for the open order's shop (design §4.1 C7).
  final Map<int, ({String orderId, String text, String shop})> _relayByTurn = {};
  /// A Directions button under the AI's answer about the options (design §4.1 C3).
  final Map<int, UniversalMatch> _directionsByTurn = {};
  DealIntent? _lastIntent;

  // History: every conversation is saved as a snapshot under this id.
  String _conversationId = _newConversationId();
  static String _newConversationId() =>
      'c-${DateTime.now().microsecondsSinceEpoch}';

  // AI-first deal flow: Send request / Connect appear on an option only
  // after the user discussed it with ASKODOX or asked for the seller.
  final Set<String> _actionableMatchKeys = {};
  final Set<String> _requestSentMatchKeys = {};

  /// The option the customer most recently asked about -- the default
  /// target of a typed "yes / order it".
  UniversalMatch? _focusedMatch;

  /// A typed "yes / order it" that needed sign-in: after the user signs in
  /// the SAME action runs (no need to repeat it).
  ({String text, AskodoxChatResults results, UniversalMatch target})? _pendingSignInAction;
  int? _signInTurn;

  /// The chosen location last applied to a deal ("lat,lng").
  String? _appliedLocationKey;

  /// A catalog draft (from photo/video/text) waiting for the seller's review.
  AskodoxCatalogDraft? _pendingDraft;

  /// Customer requests broadcast to me as a registered provider.
  List<AskodoxLead> _leads = const [];
  final Set<String> _leadReplies = {};
  /// Real orders/bookings created from this conversation (match key → id),
  /// in creation order: the deal panel and seller relay use them.
  final Map<String, String> _orderByMatchKey = {};
  /// A seller-only question asked before any request exists; it travels
  /// with the next Send request so the customer never retypes it.
  String? _pendingSellerQuestion;
  int _dealRefreshTick = 0;
  /// Each category's own unfinished requirement (subject → encoded deal):
  /// switching needs never mixes slots, and returning restores answers.
  final Map<String, Map<String, Object?>> _parkedDeals = {};
  InAppAssistantDecision? _lastDecision;
  bool _showNowAfterClarification = false;

  /// A request/order was really sent (backend confirmed) -> happy companion.
  bool _actionConfirmed = false;
  String? _lastAskedQuestion;
  List<String> _lastMissing = const [];
  String? _pendingAiContext;

  /// The phone's own payment records read for a money question this turn: when the AI cannot answer, the reply is
  /// worked out from them on the phone (never the guidance text).
  List<Map<String, Object?>>? _pendingMoneyEvents;

  /// The next message is a search ASKODOX itself offered (a video's "Find
  /// near me" / "Book a local service" ...): search with what is known.
  bool _pendingForcedSearch = false;
  bool _pendingDiscussOnly = false;

  /// The place the user asked for in THIS conversation ("AC shops in
  /// Guntur"): follow-ups that name no place keep it until the user says
  /// "near me" or hand-picks another place. Separate from the device /
  /// header place.
  DealLocation? _requestedPlace;

  // One concise clarification for an ambiguous need, asked before search.
  AskodoxClarification? _pendingClarification;
  final Set<String> _clarifiedKeys = {};
  final Map<int, AskodoxClarification> _clarificationByTurn = {};

  // Active role question awaiting the user's answer, keyed by user turn.
  final Map<int, AskodoxUserRole> _roleQuestionByTurn = {};

  // First-line support: escalation offered under these assistant turns.
  final Map<int, AskodoxSupportAssessment> _supportByTurn = {};
  final Map<int, AskodoxSupportCase> _supportCaseByTurn = {};
  int _issueTurns = 0;
  bool _active = false;

  /// Somebody asked or spoke here since the app was opened: no page of ours opens over this chat by itself any more.
  bool _usedThisRun = false;
  int _picking = 0; // the camera / gallery / file list is open
  bool _inUse() =>
      _usedThisRun ||
      _picking > 0 ||
      _attachments.isNotEmpty ||
      askodoxCovered(Navigator.maybeOf(context)) ||
      _sending ||
      _talkMode ||
      _analyzingAttachments ||
      _controller.text.trim().isNotEmpty ||
      (_voicePhase != _VoicePhase.idle && _voicePhase != _VoicePhase.speaking);
  bool _sendingNow = false;
  // Owner 2026-12-10 (design docs/designs/chat-status-line): every start / end of a turn clears the status line in
  // ONE place, whichever of the many paths set it.
  bool get _sending => _sendingNow;
  set _sending(bool value) {
    if (value != _sendingNow) _statusClear(arm: value);
    _sendingNow = value;
  }

  // What the chat is doing right now (a real step), or null = "understanding" until answer words arrive.
  String? _statusStep;
  String _statusSubject = '';
  int _statusCount = 0;
  // Answer words of this turn have arrived: no line unless a later real step starts.
  bool _answerArriving = false;
  bool _statusSlow = false;
  Timer? _statusSlowTimer;
  // The long answer while the brain is still writing it (streamed); null otherwise.
  // Speed fix 8 (owner 2026-12-10): the growing answer, the read-aloud reveal and the mic level bars change many times a
  // second. Each change used to redraw this whole page; now only the bubble / bars that show them redraw. A full
  // redraw still happens when one of them appears or goes away.
  final ValueNotifier<String?> _streamNote = ValueNotifier<String?>(null);
  String? get _streamingReply => _streamNote.value;
  set _streamingReply(String? value) => _streamNote.value = value;

  /// Shows [value] as the growing answer: only the bubble redraws while it stays on screen.
  void _setStreaming(String? value) {
    if (!mounted) return;
    if ((value == null) != (_streamNote.value == null)) {
      setState(() => _streamNote.value = value);
    } else {
      _streamNote.value = value;
    }
  }
  int _streamingScrolledAt = 0;
  _VoicePhase _voicePhase = _VoicePhase.idle;

  /// ChatGPT-style full-screen voice conversation from the centre "Ask" (owner 2026-11-15, pani E): listen ->
  /// (short silence) -> transcribe -> answer -> speak -> listen again, until Close. The chat mic stays as before.
  bool _talkMode = false;
  int _talkIdleTicks = 0;
  bool _talkPaused = false;
  /// Why the voice conversation is waiting (shown INSIDE the full-screen overlay: a snackbar would be hidden under it).
  String? _talkNote;
  // Where a voice turn's time goes (shown small in the talk overlay so a slow step is visible, owner 2026-11-16).
  DateTime? _tHeard;
  DateTime? _tTranscribed;
  String? _talkTiming;
  DateTime? _talkIdleSince;
  Timer? _talkLoop;
  // Drawn in the ROOT overlay so it covers the whole screen (header and bottom bar too).
  final _talkPortal = OverlayPortalController();

  /// The field the Universal Advisor asked about last turn (budget, usage,
  /// size...): the next short reply answers THAT field only.
  String? _pendingAdvisorField;

  /// Guidance already given in this conversation (never repeated).
  final Set<String> _guidanceGiven = {};
  // Real attachments waiting in the composer (bytes + MIME), analyzed by
  // the backend when sent -- never reduced to a file name.
  final List<ChatAttachment> _attachments = [];

  /// Attachments whose analysis failed in the last send: they stay in the
  /// composer (with their previews) so the customer can retry or remove them.
  List<ChatAttachment> _keptAttachments = const [];
  bool _staleLocationNoticeShown = false;

  /// The last listing failed because sign-in is missing / rejected.
  bool _listingNeedsSignIn = false;
  bool _analyzingAttachments = false;
  // photo / video / file: the composer row says which is being read (owner 2026-12-10).
  String _analyzingKind = 'file';
  int _attachmentJob = 0;
  static const _maxAttachments = 4;

  // Shown instead of `_matches` when the completed deal is a "sell" listing
  // rather than a buyer-side search -- see `_createRealListing`.
  String? _listingBanner;
  bool _listingBannerIsError = false;

  String? _lastGoodProductQuery;

  static const _searchQueryStopwords = {
    'yes',
    'no',
    'ok',
    'okay',
    'please',
    'show',
    'rate',
    'confirm',
    'nearby',
    'sure',
    'yeah',
    'yep',
    'nope',
    'first',
    'it',
    'each',
    'not',
    'and',
    'the',
    'price',
    'cost',
    'check',
    'quantity',
    'shop',
    'shops',
    'option',
    'options',
    'order',
    'buy',
    'need',
    'want',
    'budget',
    'rupees',
    'rs',
    'available',
    'availability',
    'proceed',
    'place',
    'kavali',
    'ready',
    'go',
    'ahead',
  };

  bool _looksLikeProductSubject(String value) {
    if (RegExp(r'\d').hasMatch(value)) return false;
    final words =
        value.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty || words.length > 6) return false;
    return words.any((w) => !_searchQueryStopwords.contains(w.toLowerCase()));
  }

  void _trackSearchQuery(String? candidate) {
    final trimmed = (candidate ?? '').trim();
    if (trimmed.isNotEmpty && _looksLikeProductSubject(trimmed)) {
      _lastGoodProductQuery = trimmed;
    }
  }

  /// The ONE conversation language (Preferred Language, else what the
  /// customer is speaking) -- replies, headings and actions all follow it.
  String get _lang => ref.read(askodoxReplyLanguageProvider);

  /// The language of the answer at [index]: its own question's, never a mix (owner's phone test 2026-12-15).
  /// The server says which it was (it knows words no table has); the guess is for answers it did not write.
  String _answerLang(int index) {
    for (var i = index; i >= 0; i--) {
      if (i < _turns.length && _turns[i].isUser) {
        final heard = _heardByTurn[i];
        if (heard != null) return heard;
        break;
      }
    }
    return askodoxAnswerLanguage([for (final (i, t) in _turns.indexed) if (i <= index && t.isUser) t.text], current: _lang);
  }

  bool get _te => _lang == 'te';

  /// The chat's own buttons (the box, Auto, "All"): the language asked for the buttons, else the one the person speaks.
  String get _frame {
    final screens = ref.read(appSettingsProvider);
    return screens.said && screens.locale != null ? screens.locale!.languageCode : _lang;
  }

  String _frameWord(String te, String en) =>
      _frame == 'te' ? te : ref.read(appSettingsProvider).said ? askodoxWordsFor(en) : askodoxSaid(en);

  static const _device = MethodChannel('com.askodox.app/device');
  static const _voiceSampleInterval = Duration(milliseconds: 200);
  Timer? _voiceTimer;
  AskodoxVoiceEndpointer? _endpointer;
  int _voiceTicks = 0;

  // Live microphone levels (0..1) from the same voiceRecordingLevel samples
  // the endpointer uses -- drives the Listening waveform.
  final List<double> _voiceLevels = [];
  final ValueNotifier<int> _voiceTick = ValueNotifier<int>(0); // a new mic sample: only the bars redraw
  static const _voiceLevelBars = 24;

  // Speed fix 4 (2026-12-11): the mic shows the words while the person speaks, using the phone's own recogniser
  // (the one "Hey Asko" already uses), and sends them as soon as they stop -- no upload and no 2-3 s wait for the
  // server to read the recording. When the phone cannot (no recogniser, an error before any word, nothing heard),
  // the mic records and the server reads it, exactly as before.
  AskodoxLiveWords? _micLive;
  StreamSubscription<AskodoxLiveHeard>? _micLiveSub;
  double _micLiveLevel = 0;
  int _micLiveErrors = 0;
  Timer? _micLiveSendTimer; // voice conversation: answers a short moment after the last finished phrase
  Completer<void>? _micLiveFinal; // Stop: waits briefly for the phone's final words
  bool _micSwitching = false; // live words -> old recording inside one mic turn

  /// Which engine spoke the last reply: 'sarvam_bulbul_v3' or 'device'.
  String? lastReplyVoiceEngine;
  bool _voiceFallbackNoticeShown = false;

  /// ONE audio lifecycle: every spoken reply takes a new turn number; Stop
  /// and a newer reply bump it, so an older reply whose audio was cut off
  /// can never fall back to device TTS and talk over the new one.
  int _speechTurn = 0;

  /// Voice that starts with the words (owner 2026-11-19): while a spoken turn's answer is still streaming, the
  /// first sentence's audio is fetched at once, so speaking begins the moment the answer lands instead of
  /// waiting for a fresh TTS call. Keyed `language|plain text`; a miss simply fetches as before.
  final Map<String, Future<Uint8List?>> _earlyAudio = {};
  bool _streamSpeaks = false;
  bool _earlyAudioAsked = false;

  /// Speak while writing (owner 2026-11-22: "30-40 seconds before a reply"): a spoken turn's streamed answer is
  /// said part by part as soon as each part is complete -- the voice no longer waits for the whole answer. The
  /// final answer then goes on from the first part not yet heard ([_speakChunks] with `continueLive`).
  /// `gen` changes when the server replaces the streamed answer (reset): only the current answer's parts count.
  final List<({String plain, String shown, int gen})> _liveQueue = [];
  int _liveGen = 0;
  int _liveChunksSeen = 0; // parts of the current streamed text already queued (or skipped as empty)
  int _liveStarted = 0; // queued parts whose playback started
  int? _liveTurn; // the speech turn the live voice holds (null = not running)
  bool _liveHalt = false; // the final answer took over: stop after the part playing now
  bool _liveFailed = false; // a part had no server voice: the final answer speaks the rest
  // Owner phone 2026-12-03: Stop during a spoken answer must END it. Stop cut the part playing, that looked like a
  // failed part, and the final answer then spoke everything again from the start (text hidden and re-shown).
  bool _liveStopped = false;

  /// The app really went to the background (`paused`), not just lost focus for a moment.
  bool _leftApp = false;
  bool _liveTextDone = false; // the server said the streamed text is complete
  String _liveText = '';
  String _liveLanguage = 'en';
  String _liveUserText = '';
  Future<Uint8List?>? _liveFirstAudio;
  bool _liveFirstBack = false; // the first part's audio is back (or failed)
  int _liveAheadAsked = 0; // later parts asked for while the first part was still being made
  Completer<void>? _liveDone;
  List<String> _liveHeard = const []; // the current answer's parts the live voice played (kept after it ends)

  /// The reply being spoken, which engine speaks it ('sarvam' / 'device'),
  /// where the device voice reached (native speechRange), pause and mute.
  String? _speakingText;
  String _speakingUserText = '';
  String _speakingEngine = '';
  int _speechRangeStart = 0;
  bool _speechPaused = false;
  String? _pausedRemainder;

  /// Spoken chunks still to come after the current one (device pause/resume
  /// continues with them).
  List<String> _speechQueue = const [];

  /// While a long reply is spoken, its text appears as it is read: the turn
  /// and how much of its markup is shown (null = the whole reply).
  int? _revealTurn;
  final ValueNotifier<int?> _revealNote = ValueNotifier<int?>(null);

  /// Lite mode: the reply whose text is shown while its voice is still downloading ("voice is coming" chip).
  int? _voiceComingTurn;
  Timer? _revealTimer;

  void _clearReveal() {
    _revealTimer?.cancel();
    _revealTimer = null;
    if (_revealTurn != null && mounted) {
      setState(() {
        _revealTurn = null;
        _revealNote.value = null;
      });
    }
  }

  /// Types [from]..[to] of the revealed turn over [duration] (word steps).
  void _typeReveal(int from, int to, Duration duration) {
    _revealTimer?.cancel();
    final steps = ((to - from) / 6).ceil().clamp(1, 400);
    final tick = Duration(milliseconds: (duration.inMilliseconds / steps).round().clamp(25, 400));
    var i = 0;
    setState(() => _revealNote.value = from);
    _revealTimer = Timer.periodic(tick, (t) {
      if (!mounted || _revealTurn == null) return t.cancel();
      i++;
      final end = i >= steps ? to : from + ((to - from) * i / steps).round();
      _revealNote.value = end; // only the revealed bubble redraws
      if (end >= to) t.cancel();
    });
  }
  bool _speechMuted = false;

  /// Result Board: the card each category box shows ("dealId:kind" -> index)
  /// and whether the customer mega-expanded the board.
  final Map<String, int> _boardPositions = {};
  int? _boardMegaFor;

  /// The Result Board tab chosen per deck (a new deck starts on "Result Board").
  final Map<int, AskodoxBoardTab> _boardTabFor = {};

  /// Attribute chips chosen per results turn ("size=9"): views of the deck.
  final Map<int, Set<String>> _boardAttrsFor = {};

  /// Speaks [reply] through the one audio lifecycle (tests drive overlap).
  @visibleForTesting
  Future<void> speakReplyForTest(String reply) => _speakReply(reply, userText: reply);
  bool _voiceFinishing = false;

  /// Main Chat voice: record in-app, transcribe through the backend's
  /// Sarvam-first pipeline, then continue the same conversation. The app
  /// keeps recording while the user speaks and ends only on genuine silence
  /// ([AskodoxVoiceEndpointer]) or the user's Stop; the close button
  /// cancels. There is no fallback to the Android system recognizer.
  Future<void> _startVoice() async {
    if (_voicePhase == _VoicePhase.recording) {
      await _finishVoice(noSpeech: false);
      return;
    }
    if (_voicePhase == _VoicePhase.speaking) {
      // A new mic turn interrupts the reply ASKODOX is speaking.
      await _stopSpeaking();
    }
    if (_voicePhase != _VoicePhase.idle || _sending) return;
    _usedThisRun = true;
    InAppAssistantService.warmUp(); // the connection is made while the person speaks
    final te = _te;
    setState(() {
      _voicePhase = _VoicePhase.recording;
      _voiceLevels.clear();
      _voiceTicks = 0;
    });
    _voiceFinishing = false; // before the live mic starts, so its first words are kept
    bool? started;
    try {
      await askodoxWithin(askodoxFreeMicForRecording(), const Duration(seconds: 3), null);
      final live = await _startLiveMic();
      if (live == null || !mounted || _voicePhase != _VoicePhase.recording) {
        started = false; // cancelled while starting: nothing is recorded
      } else {
        started = live ||
            (await _device.invokeMethod<bool>('startVoiceRecording', <String, Object?>{
                  'languageCode': te ? 'te' : 'en',
                }) ??
                false);
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() => _voicePhase = _VoicePhase.idle);
        _voiceError(switch (error.code) {
          'mic_denied' => te
              ? askodoxTalk('మైక్రోఫోన్ అనుమతి లేదు. Settings లో అనుమతించి మళ్లీ ప్రయత్నించండి.')
              : askodoxWordsFor('Microphone permission is off. Allow it in Settings and try again.'),
          'voice_unavailable' => te
              ? 'మైక్ ఇంకో యాప్ / కాల్ వాడుతోంది. అది మూసేసి మళ్లీ నొక్కండి.'
              : askodoxSaid('Another app or call is using the mic. Close it and tap again.'),
          _ => te
              ? askodoxTalk('వాయిస్ ప్రారంభం కాలేదు. మళ్లీ ప్రయత్నించండి.')
              : askodoxWordsFor('Voice could not start. Please try again.'),
        });
      }
      return;
    } catch (_) {
      if (mounted) {
        setState(() => _voicePhase = _VoicePhase.idle);
        _voiceError(te
            ? askodoxTalk('వాయిస్ ప్రారంభం కాలేదు. మళ్లీ ప్రయత్నించండి.')
            : askodoxWordsFor('Voice could not start. Please try again.'));
      }
      return;
    }
    if (!mounted) return;
    if (started != true) {
      // Cancelled before recording began (e.g. during the permission prompt).
      unawaited(_endLiveMic());
      setState(() => _voicePhase = _VoicePhase.idle);
      return;
    }
    _endpointer = _newEndpointer();
    _voiceFinishing = false;
    _voiceTicks = 0;
    _voiceTimer = Timer.periodic(_voiceSampleInterval, (_) => _sampleVoice());
  }

  // Chat mic: stays on until the user's Stop (no silence / no-speech auto-stop). Voice conversation: a pause after
  // speech ends the turn so ASKODOX answers by itself (turn-taking). Tester 2026-12-11 ("మధ్యలో ఆగిపోతుంది"): 1.8 s
  // cut people off while they thought -- now 3 s, and 3 minutes for a long story.
  AskodoxVoiceEndpointer _newEndpointer() => _talkMode
        ? AskodoxVoiceEndpointer(
            silenceAfterSpeech: askodoxTalkPauseEndsTurn,
            // Owner phone 2026-11-26 ("why does the mic keep opening"): after a reply the mic waits 10 s, not 25 s;
            // nobody speaking = the conversation pauses until a tap (never a loop of empty listens).
            noSpeechTimeout: askodoxTalkNoSpeechTimeout,
            maxDuration: askodoxPageMicMax,
          )
        : AskodoxVoiceEndpointer.untilStop(maxDuration: askodoxPageMicMax);

  /// Starts the live mic (words while speaking); false = this turn records the old way.
  /// True = this turn shows words live; false = record the old way; null = the turn was cancelled meanwhile.
  Future<bool?> _startLiveMic() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    if (!askodoxLiveMicReady) {
      unawaited(askodoxCheckLiveMic()); // e.g. the mic was just allowed: the next turn can show words live
      return false;
    }
    if (_voicePhase != _VoicePhase.recording) return false;
    final os = ref.read(askodoxPhoneOsProvider.notifier); // also makes sure the phone side's words reach Dart
    _micLive = AskodoxLiveWords();
    _micLiveLevel = 0;
    _micLiveErrors = 0;
    _micLiveSub = askodoxLiveHeard.stream.listen(_micLiveHeard);
    // The phone's recogniser must answer in a few seconds; silence = this turn records the old way (owner phone
    // 2026-12-14: the talk screen said "listening" for ever).
    final ok = await askodoxWithin(os.liveStart(_lang, talk: _talkMode), const Duration(seconds: 4), false);
    if (!ok) {
      askodoxLiveMicBroken = true;
      await _endLiveMic();
      return mounted && _voicePhase == _VoicePhase.recording ? false : null;
    }
    if (!mounted || _voicePhase != _VoicePhase.recording) {
      await _endLiveMic();
      return null;
    }
    return true;
  }

  Future<void> _endLiveMic() async {
    final had = _micLive != null;
    _micLive = null;
    _micLiveSendTimer?.cancel();
    _micLiveSendTimer = null;
    final sub = _micLiveSub;
    _micLiveSub = null;
    unawaited(sub?.cancel()); // not awaited: nothing depends on it, and the mic should let go at once
    if (had && mounted) {
      await askodoxWithin(ref.read(askodoxPhoneOsProvider.notifier).liveStop(), const Duration(seconds: 2), null);
    }
  }

  void _micLiveHeard(AskodoxLiveHeard e) {
    final words = _micLive;
    if (words == null || !mounted) return;
    final settling = _micLiveFinal;
    if (settling != null) {
      // After Stop: only the phone's last words count, then the turn is sent.
      if (e.level != null) return;
      if (e.error == null) words.add(e.text, isFinal: e.isFinal);
      if ((e.error != null || e.isFinal) && !settling.isCompleted) settling.complete();
      return;
    }
    if (_voiceFinishing || _voicePhase != _VoicePhase.recording) return;
    if (e.level != null) {
      _micLiveLevel = askodoxLiveLevel(e.level!);
      return;
    }
    if (e.error != null) {
      // The phone cannot show words (or keeps failing) before hearing anything: this same turn records the old way.
      _micLiveErrors++;
      if (!words.heardAny && (askodoxLiveMicErrorIsFinal(e.error!) || _micLiveErrors >= 3)) {
        unawaited(_liveToRecording());
      }
      return;
    }
    words.add(e.text, isFinal: e.isFinal);
    _micLiveLevel = math.max(_micLiveLevel, 0.5); // words arriving = the person is speaking (bars move on any phone)
    _voiceTick.value++;
    if (!_talkMode) return;
    // Voice conversation: answer a moment after a finished phrase, unless the person goes on speaking.
    _micLiveSendTimer?.cancel();
    _micLiveSendTimer = null;
    if (e.isFinal && words.heardAny) {
      _micLiveSendTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted && _micLive == words) unawaited(_finishVoice(noSpeech: false));
      });
    }
  }

  /// Stop: let the phone finish the phrase in progress (its final words are more exact), at most 0.8 s.
  Future<void> _settleLiveWords(AskodoxLiveWords words) async {
    if (!words.pending) return;
    final done = Completer<void>();
    _micLiveFinal = done;
    try {
      final ok = await ref.read(askodoxPhoneOsProvider.notifier).liveFinish();
      if (ok && !done.isCompleted) {
        await Future.any([done.future, Future<void>.delayed(const Duration(milliseconds: 800))]);
      }
    } finally {
      _micLiveFinal = null;
    }
  }

  /// The live mic could not work on this phone: keep the same mic turn going with the old recording.
  Future<void> _liveToRecording() async {
    if (_micLive == null || _micSwitching) return;
    askodoxLiveMicBroken = true;
    _micSwitching = true; // the 200 ms ticks wait: there is no recorder to read yet
    bool? started;
    try {
      await _endLiveMic();
      if (!mounted || _voiceFinishing || _voicePhase != _VoicePhase.recording) return;
      try {
        await askodoxFreeMicForRecording();
        started = await _device.invokeMethod<bool>('startVoiceRecording', <String, Object?>{
          'languageCode': _te ? 'te' : 'en',
        });
      } catch (_) {
        started = false;
      }
    } finally {
      _micSwitching = false;
    }
    if (!mounted || _voiceFinishing || _voicePhase != _VoicePhase.recording) {
      // The turn ended while the recorder was starting: never leave it holding the mic.
      if (started == true) {
        try {
          await _device.invokeMethod<Object?>('cancelVoiceRecording');
        } catch (_) {}
      }
      return;
    }
    if (started != true) {
      _stopVoiceTimer();
      setState(() => _voicePhase = _VoicePhase.idle);
      _voiceError(_te ? askodoxTalk('వాయిస్ ప్రారంభం కాలేదు. మళ్లీ ప్రయత్నించండి.') : askodoxWordsFor('Voice could not start. Please try again.'));
      return;
    }
    _endpointer = _newEndpointer();
    _voiceTicks = 0;
  }

  /// One 200 ms tick of a live mic turn: bars, time, and the same no-speech / length limits as the recording.
  Future<void> _micLiveSample(AskodoxLiveWords words) async {
    _voiceTicks++;
    _voiceLevels.add(_micLiveLevel);
    if (_voiceLevels.length > _voiceLevelBars) _voiceLevels.removeAt(0);
    _micLiveLevel *= 0.7;
    _voiceTick.value++;
    ref.read(askodoxCompanionVoiceProvider).setMicLevel(_voiceLevels.last);
    final elapsed = _voiceSampleInterval * _voiceTicks;
    if (_talkMode && !words.heardAny && elapsed >= askodoxTalkNoSpeechTimeout) {
      await _finishVoice(noSpeech: true);
    } else if (elapsed >= (_talkMode ? const Duration(minutes: 1) : const Duration(minutes: 2))) {
      await _finishVoice(noSpeech: false);
    }
  }

  Future<void> _sampleVoice() async {
    if (_voiceFinishing || _micSwitching || _voicePhase != _VoicePhase.recording) return;
    final live = _micLive;
    if (live != null) return _micLiveSample(live);
    int? level;
    try {
      level = await _device.invokeMethod<int>('voiceRecordingLevel');
    } catch (_) {
      level = 0;
    }
    if (!mounted || _voiceFinishing) return;
    if (level == null) {
      // Native recording ended outside the app's control (app backgrounded).
      _stopVoiceTimer();
      setState(() => _voicePhase = _VoicePhase.idle);
      return;
    }
    _voiceTicks++;
    // Perceptual scale so normal speech visibly moves the bars.
    final normalized = (level / 12000).clamp(0.0, 1.0);
    _voiceLevels.add(normalized <= 0 ? 0 : math.sqrt(normalized));
    if (_voiceLevels.length > _voiceLevelBars) _voiceLevels.removeAt(0);
    _voiceTick.value++;
    ref.read(askodoxCompanionVoiceProvider).setMicLevel(_voiceLevels.last);
    final decision = _endpointer?.add(level, _voiceSampleInterval * _voiceTicks) ??
        VoiceEndpointDecision.keepRecording;
    switch (decision) {
      case VoiceEndpointDecision.keepRecording:
        return;
      case VoiceEndpointDecision.stopNoSpeech:
        await _finishVoice(noSpeech: true);
      case VoiceEndpointDecision.stopAfterSilence:
      case VoiceEndpointDecision.stopMaxDuration:
        await _finishVoice(noSpeech: false);
    }
  }

  void _stopVoiceTimer() {
    _voiceTimer?.cancel();
    _voiceTimer = null;
    if (mounted) ref.read(askodoxCompanionVoiceProvider).setMicLevel(0);
  }

  /// Ends the recording (genuine silence, max duration or the user's Stop)
  /// and sends the Sarvam transcript into the chat.
  /// [toField] (the bar's Stop, owner 2026-12-12): the words go into the message box to fix, nothing is sent.
  Future<void> _finishVoice({required bool noSpeech, bool toField = false}) async {
    if (_voiceFinishing || _voicePhase != _VoicePhase.recording) return;
    _voiceFinishing = true;
    _stopVoiceTimer();
    final te = _te;
    final live = _micLive;
    if (live != null) {
      // Live mic: the words are already here -- send them now, nothing to upload or read.
      final spoke = _voiceSampleInterval * _voiceTicks;
      if (!noSpeech) await _settleLiveWords(live);
      await _endLiveMic();
      if (!mounted) return;
      final heard = live.text;
      if (!noSpeech && heard.isNotEmpty) {
        if (toField) {
          _heardToField(heard);
          return;
        }
        _tHeard = DateTime.now();
        _tTranscribed = _tHeard;
        await _sendHeard(heard);
        return;
      }
      // Nothing heard after a real try: the phone's recogniser may not understand this phone / language; the next
      // turn records the old way.
      if (!noSpeech && spoke >= const Duration(seconds: 3)) askodoxLiveMicBroken = true;
      noSpeech = true;
    }
    if (noSpeech) {
      try {
        await _device.invokeMethod<Object?>('cancelVoiceRecording');
      } catch (_) {}
      if (!mounted) return;
      if (_talkMode) {
        // Nobody spoke for a while: the conversation waits for a tap on the orb (never loops on silence).
        setState(() {
          _voicePhase = _VoicePhase.idle;
          _talkPaused = true;
        });
        return;
      }
      setState(() => _voicePhase = _VoicePhase.idle);
      _voiceError(te
          ? 'మీ మాట వినిపించలేదు. మళ్లీ మాట్లాడండి.'
          : askodoxSaid('I did not hear anything. Please try again.'));
      return;
    }
    String? path;
    try {
      path = await _device.invokeMethod<String>('stopVoiceRecording');
    } catch (_) {
      path = null;
    }
    if (!mounted) return;
    if (path == null || path.isEmpty) {
      setState(() => _voicePhase = _VoicePhase.idle);
      _voiceError(te
          ? 'మీ మాట వినిపించలేదు. మళ్లీ మాట్లాడండి.'
          : askodoxSaid('I did not hear anything. Please try again.'));
      return;
    }
    setState(() => _voicePhase = _VoicePhase.transcribing);
    _tHeard = DateTime.now();
    final transcript = await ref
        .read(askodoxVoiceTranscriptionServiceProvider)
        .transcribeFile(path, locale: _lang);
    _tTranscribed = DateTime.now();
    if (!mounted) return;
    if (transcript == null) {
      setState(() => _voicePhase = _VoicePhase.idle);
      _voiceError(te
          ? askodoxTalk('మీ మాటను అర్థం చేసుకోలేకపోయాం. మళ్లీ ప్రయత్నించండి లేదా టైప్ చేయండి.')
          : askodoxWordsFor('I could not understand that. Please try again or type your message.'));
      return;
    }
    if (toField) {
      _heardToField(transcript);
      return;
    }
    await _sendHeard(transcript);
  }

  /// The bar's Stop: what was heard joins the words already typed, in the box, to fix before sending.
  void _heardToField(String transcript) {
    final heard = askodoxStripWakeWords(transcript);
    _controller.text = askodoxMergeVoiceDraft(_controller.text, heard.isEmpty ? transcript : heard);
    _controller.selection = TextSelection.collapsed(offset: _controller.text.length);
    setState(() => _voicePhase = _VoicePhase.idle);
    _focusNode.requestFocus();
  }

  /// Sends what was heard (server transcript or the phone's live words) as the next chat turn.
  Future<void> _sendHeard(String transcript) async {
    // ONE draft: words already typed + this transcript (+ the attachments
    // still in the composer) go together -- typed text is never dropped.
    // "Hey Asko" (owner 2026-12-08): the wake words in front are not sent with the request; said alone they are a
    // greeting and get answered as one.
    final heard = askodoxStripWakeWords(transcript);
    final draft = askodoxMergeVoiceDraft(_controller.text, heard.isEmpty ? transcript : heard);
    if (_sending || _analyzingAttachments) {
      // A turn is still in flight: keep the transcript in the composer
      // instead of discarding it; the user sends it next.
      _controller.text = draft;
      setState(() => _voicePhase = _VoicePhase.idle);
      return;
    }
    setState(() => _voicePhase = _VoicePhase.thinking);
    // A voice turn is answered in voice too; it does NOT switch later typed
    // turns to voice (owner rule 2026-10-29: the reply follows the input).
    askodoxTestLog('send', detail: {'input': 'voice', 'text': draft});
    await _send(draft, true);
    if (mounted && _voicePhase == _VoicePhase.thinking) {
      setState(() => _voicePhase = _VoicePhase.idle);
    }
  }

  /// Leaving the app (an external link, a call, the home button) stops the
  /// recorder natively; the chat must not stay in "recording" or
  /// "transcribing" when the user comes back -- the mic and the keyboard
  /// are usable again at once.
  ///
  /// Owner phone 2026-12-15 ("it read only the first part"): a screenshot, the notification shade or a pop-up only
  /// makes the app `inactive` and then `resumed`. That is NOT leaving the app: a reply being spoken goes on to its end.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    final leftApp = _leftApp;
    if (state == AppLifecycleState.paused) _leftApp = true;
    if (state == AppLifecycleState.resumed) _leftApp = false;
    if (state == AppLifecycleState.paused && _voicePhase == _VoicePhase.recording) {
      unawaited(_cancelVoice());
    } else if (state == AppLifecycleState.paused && _voicePhase == _VoicePhase.speaking) {
      unawaited(_stopSpeaking()); // the app left the screen: the reply voice stops with it
    } else if (state == AppLifecycleState.resumed) {
      if (_voicePhase == _VoicePhase.recording || (leftApp && _voicePhase == _VoicePhase.speaking)) {
        _voiceTimer?.cancel();
        _voiceTimer = null;
        unawaited(_endLiveMic());
        setState(() => _voicePhase = _VoicePhase.idle);
      }
    }
  }

  Future<void> _cancelVoice() async {
    _voiceFinishing = true;
    _stopVoiceTimer();
    await _endLiveMic();
    await askodoxWithin<Object?>(_device.invokeMethod<Object?>('cancelVoiceRecording'), const Duration(seconds: 3), null);
    if (mounted) setState(() => _voicePhase = _VoicePhase.idle);
  }

  /// Interruption: typing/sending a new message or starting the mic stops
  /// any reply ASKODOX is still speaking.
  /// Glasses Mode press: listen / "I'm done" / stop speaking and listen; nothing while ASKODOX is thinking.
  Future<void> _glassesPress() async {
    if (!mounted) return;
    if (_talkMode) {
      await _talkOrbTap();
      return;
    }
    switch (askodoxGlassesPressAction(
        recording: _voicePhase == _VoicePhase.recording,
        speaking: _voicePhase == _VoicePhase.speaking,
        busy: _sending || _analyzingAttachments || _voicePhase != _VoicePhase.idle)) {
      case AskodoxGlassesPress.finish:
        await _finishVoice(noSpeech: false);
      case AskodoxGlassesPress.interrupt:
        await _stopSpeaking();
        if (mounted && !_sending) await _startVoice();
      case AskodoxGlassesPress.listen:
        await _startVoice();
      case AskodoxGlassesPress.wait:
        break;
    }
  }

  GoRouter? _router;

  /// True while Home ('/') is the page in front.
  bool get _homeInFront {
    final r = _router;
    if (r == null) return true;
    try {
      final (_, path) = askodoxTopRoute(r);
      return path.isEmpty || path == '/';
    } catch (_) {
      return true;
    }
  }

  void _routeMoved() {
    if (!mounted || _homeInFront) return;
    if (_voicePhase == _VoicePhase.speaking || _speechPaused) unawaited(_stopSpeaking());
  }

  Future<void> _stopSpeaking() async {
    _speechTurn++;
    if (_liveTurn != null || _sending) _liveStopped = true; // the final answer of this turn stays silent
    _pausedRemainder = null;
    _speechQueue = const [];
    _clearReveal();
    try {
      await _device.invokeMethod<bool>('stopSpeaking');
    } catch (_) {}
    if (mounted && (_voicePhase == _VoicePhase.speaking || _speechPaused)) {
      setState(() {
        _speechPaused = false;
        _voicePhase = _VoicePhase.idle;
      });
    }
  }

  /// Pause: Sarvam reply audio pauses in place; the device voice cannot
  /// pause, so it stops and remembers the word it reached (resume goes on
  /// from there with the SAME device voice -- never a voice switch).
  Future<void> _pauseSpeaking() async {
    if (_voicePhase != _VoicePhase.speaking || _speechPaused) return;
    _lipSyncTimer?.cancel();
    ref.read(askodoxCompanionVoiceProvider).speechEnd();
    if (_speakingEngine == 'sarvam') {
      bool? paused;
      try {
        paused = await _device.invokeMethod<bool>('pauseReplyAudio');
      } catch (_) {}
      if (paused == true) {
        if (mounted) setState(() => _speechPaused = true);
        return;
      }
    }
    final text = _speakingText ?? '';
    final rest = [text.substring(_speechRangeStart.clamp(0, text.length)).trim(), ..._speechQueue]
        .where((p) => p.isNotEmpty)
        .join(' ');
    _speechQueue = const [];
    _clearReveal();
    _speechTurn++; // the stopped reply must not fall back to anything
    try {
      await _device.invokeMethod<bool>('stopSpeaking');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _pausedRemainder = rest;
      _speechPaused = true;
    });
  }

  Future<void> _resumeSpeaking() async {
    if (!_speechPaused) return;
    final rest = _pausedRemainder;
    if (rest == null) {
      bool? resumed;
      try {
        resumed = await _device.invokeMethod<bool>('resumeReplyAudio');
      } catch (_) {}
      if (!mounted) return;
      if (resumed == true) {
        setState(() => _speechPaused = false);
      } else {
        await _stopSpeaking();
      }
      return;
    }
    setState(() {
      _pausedRemainder = null;
      _speechPaused = false;
    });
    if (rest.isEmpty) {
      await _stopSpeaking();
      return;
    }
    await _speakReply(rest, userText: _speakingUserText, force: true, deviceOnly: true);
  }

  /// Mute voice replies (the text stays); unmute from any message's menu.
  Future<void> _toggleMute() async {
    final muted = !_speechMuted;
    setState(() => _speechMuted = muted);
    if (muted) await _stopSpeaking();
  }

  /// Replay one reply on request (even while replies are muted).
  Future<void> _replayReply(String text) async {
    await _stopSpeaking();
    await _speakReply(text, userText: text, force: true);
  }

  void _voiceError(String message) {
    if (_talkMode) {
      // The full-screen voice conversation covers snackbars, and its loop would retry the failing mic every
      // 350 ms forever ("One moment..." for ever, owner 2026-11-15): wait, say why, and let the orb tap retry.
      if (mounted) {
        setState(() {
          _talkNote = message;
          _talkPaused = true;
        });
      }
      return;
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }


  /// Camera / Photos / Video / Files from the companion -> the ONE
  /// attachment pipeline (real bytes, analyzed on Send).
  Future<void> _pickAttachment(String choice) async {
    _picking++;
    try {
      final picked = await ref.read(askodoxMediaPickerProvider).pickWithin(choice,
          video: 50 << 20, tooBig: (big) => _attachmentNotice(big.video ? 'attach_video_too_large' : 'attach_too_large'));
      for (final attachment in picked) {
        if (!mounted || !_addAttachment(attachment)) break;
      }
    } on MultimodalCaptureException {
      if (!mounted) return;
      _attachmentNotice('attach_permission');
    } catch (_) {
      if (!mounted) return;
      _attachmentNotice('attach_open_failed');
    } finally {
      _picking--;
    }
  }

  /// Adds a picked attachment; false when no more can be added.
  bool _addAttachment(ChatAttachment attachment) {
    if (attachment.bytes.isEmpty) {
      _attachmentNotice('attach_open_failed');
      return true;
    }
    if (attachment.kind == 'unsupported') {
      _attachmentNotice('attach_unsupported');
      return true;
    }
    if (_attachments.length >= _maxAttachments) {
      _attachmentNotice('attach_limit');
      return false;
    }
    setState(() => _attachments.add(attachment));
    return true;
  }

  void _attachmentNotice(String key, {VoidCallback? retry, String? diagnostic}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      key: ValueKey('askodoxAttachmentNotice-$key'),
      content: Text([
        askodoxChatLabel(key, _lang),
        // Safe diagnostic (error code + HTTP status only) so a real-phone
        // failure can be told apart without the logs.
        if (diagnostic != null && diagnostic.isNotEmpty) '($diagnostic)',
      ].join(' ')),
      action: retry == null
          ? null
          : SnackBarAction(label: askodoxChatLabel('retry', _lang), onPressed: retry),
    ));
  }

  /// Stops waiting for an attachment analysis; the attachments stay.
  void _cancelAttachmentAnalysis() {
    setState(() {
      _attachmentJob++;
      _analyzingAttachments = false;
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Speed fix 4: learn early whether the mic can show words live, so the mic button never waits to find out.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) unawaited(askodoxCheckLiveMic());
    // Owner phone 2026-12-09 ("the voice keeps coming"): a chat reply kept being read while he was on other pages.
    // Leaving Home stops the reply voice; one voice at a time in the whole app.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        _router = GoRouter.of(context);
        _router!.routerDelegate.addListener(_routeMoved);
      } catch (_) {} // no router (widget tests)
    });
    // A new active place (header / Profile / chat Location) refreshes the
    // latest results for it: cards and distances never stay from the old
    // place (phone finding A1).
    ref.listenManual<LocationState>(locationControllerProvider, (previous, next) {
      final before = previous?.defaultLocation, after = next.defaultLocation;
      if (after == null || before == null) return;
      if (askodoxPlaceMoved(before.point.latitude, before.point.longitude, after.point.latitude,
          after.point.longitude)) {
        // A place picked by hand replaces the place asked for in chat; the
        // phone merely moving does not.
        if (!next.followsDevice) _requestedPlace = null;
        unawaited(_refreshResultsForPlace(before, after));
      }
    });
    // A video opened from the chat: the answer being read stops, or two voices are heard.
    ref.listenManual<int>(askodoxDetailPagesOpenProvider, (previous, next) {
      if (next > (previous ?? 0) && (_voicePhase == _VoicePhase.speaking || _speechPaused)) unawaited(_stopSpeaking());
    });
    ref.listenManual<AskodoxChatRequest?>(askodoxChatRequestProvider,
        (previous, next) {
      if (next != null) unawaited(_handleChatRequest(next));
    }, fireImmediately: true);
    ref.listenManual<AskodoxSkillCardRequest?>(askodoxSkillCardRequestProvider, (previous, next) {
      if (next == null) return;
      ref.read(askodoxSkillCardRequestProvider.notifier).state = null;
      _usedThisRun = true;
      unawaited(_chipTapped(next));
    }, fireImmediately: true);
    // Glasses Mode: a press on Bluetooth glasses / earbuds = the listen button.
    ref.listenManual<int>(askodoxGlassesProvider.select((s) => s.presses), (previous, next) {
      if (previous != null && next > previous) unawaited(_glassesPress());
    });
    AskodoxStartupHint.homeBusy = _inUse;
    _focusNode.addListener(() {
      if (_focusNode.hasFocus) InAppAssistantService.warmUp(); // ... and while they type
    });
    _restoring = _restore();
    // Lite step 3: questions kept while there was no net are asked by themselves when it is back.
    AskodoxNetQuality.instance.state.addListener(_onNetChanged);
    unawaited(_restoring.then((_) => _askHeldQuestions()).catchError((Object _) {}));
    unawaited(_loadLeads());
    // First open after install: the phone's own location Allow dialog, then the town is named by itself.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AskodoxAfterStart.homeDrawn();
      if (mounted) unawaited(ref.read(locationControllerProvider.notifier).askOnceIfNoPlace());
      // A shop's staff phone hears that shop's payments with nothing to set up (owner 2026-11-20).
      final session = ref.read(authSessionProvider);
      if (mounted && session.user != null) {
        unawaited(askodoxJoinStaffShopVoices(ref.read(askodoxPosRepositoryProvider), ref.read(askodoxPaymentAlertsBridgeProvider),
            baseUrl: ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '', token: session.tokenPlaceholder ?? ''));
        // Owner 2026-12-14: a bank-SMS wording any phone learned is shared with every phone (shapes only).
        unawaited(AskodoxAfterStart.over.then((_) async {
          if (mounted) await askodoxSyncPaymentShapes(ref.read(askodoxSignedApiProvider), ref.read(askodoxPaymentAlertsBridgeProvider));
        }));
      }
    });
    // Native speech events (device TTS word ranges) drive the friend's
    // lip-sync; everything else on this channel is Dart -> native.
    _device.setMethodCallHandler(_onDeviceEvent);
  }

  Future<Object?> _onDeviceEvent(MethodCall call) async {
    if (!mounted) return null;
    final voice = ref.read(askodoxCompanionVoiceProvider);
    if (call.method == 'speechRange') {
      final args = Map<Object?, Object?>.from(call.arguments as Map? ?? const {});
      final start = (args['start'] as num?)?.toInt() ?? 0;
      _speechRangeStart = start; // where a paused device voice resumes
      voice.speechRange(start, (args['end'] as num?)?.toInt() ?? 0);
    }
    return null;
  }

  /// The requests of the updates feed (leads_feed.dart): one question for both, and a request that comes later is shown too.
  Future<void> _loadLeads() async {
    ref.listenManual<List<AskodoxLead>>(askodoxLeadsFeedProvider, (_, all) {
      if (mounted) setState(() => _leads = all.where((l) => !l.responded).toList());
    });
    try {
      _leads = ref.read(askodoxLeadsFeedProvider).where((l) => !l.responded).toList();
      await ref.read(askodoxLeadsFeedProvider.notifier).load(within: askodoxLeadsWithin);
    } catch (_) {
      // Leads are a bonus surface; chat never depends on them.
    }
  }

  Future<void> _replyToLead(AskodoxLead lead) async {
    final ok = await ref.read(growthRepositoryProvider).expressInterest(lead.requestId);
    if (!mounted) return;
    setState(() {
      if (ok) _leadReplies.add(lead.requestId);
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok
          ? (_te ? 'మీ ఆసక్తి పంపాను. కస్టమర్ ఒప్పుకుంటే డీల్ మొదలవుతుంది.' : askodoxSaid('Sent. If the customer accepts, the deal starts here.'))
          : (_te ? askodoxTalk('ఇప్పుడు పంపలేకపోయాం.') : askodoxWordsFor('Could not send right now.'))),
    ));
  }

  /// Completes once launch handling (fresh ask or same-session restore) is
  /// done, so a History tap can never be overwritten by it.
  Future<void> _restoring = Future<void>.value();

  /// Requests from History ("open" / "New ask") and Explore ("ask this").
  Future<void> _handleChatRequest(AskodoxChatRequest request) async {
    Future.microtask(() {
      if (mounted) ref.read(askodoxChatRequestProvider.notifier).state = null;
    });
    await _restoring;
    if (!mounted) return;
    if (request.newConversation) {
      await _startNewConversation();
      return;
    }
    if (request.place case final place?) {
      await _goToPlace(place);
      return;
    }
    if (request.voice) {
      if (!_sending) await _startVoice();
      return;
    }
    if (request.hubAction case final action?) {
      await _companionAction(action);
      return;
    }
    if (request.videoRef case final videoRef?) {
      // "Ask about this video": the SAME chat, now about this video; every
      // question is answered from its study / listing until the customer
      // moves on.
      final te = _te;
      final title = (request.prompt ?? '').trim();
      setState(() {
        _videoStudyRef = videoRef;
        _videoFocus = true;
        _active = true;
        _turns.add(ConversationTurnRecord(
            text: te
                ? '"$title" గురించి ఏమైనా అడగండి -- వీడియోలో కనిపించినది / సెల్లర్ చెప్పినది / లిస్టింగ్ నుంచి మాత్రమే జవాబిస్తాను.'
                : askodoxSaid('Ask me anything about "{0}" -- I answer only from what the video shows, what the seller says, or their listing.', [title]),
            isUser: false));
      });
      _keepChat();
      _scrollBottom();
      return;
    }
    final id = request.conversationId;
    if (id != null) {
      final archive = ref.read(askodoxConversationArchiveProvider.notifier);
      final snapshot = await archive.open(id);
      if (snapshot != null) await _applySnapshot(snapshot);
      return;
    }
    final prompt = request.prompt;
    if (request.edit) {
      _controller.text = (prompt ?? '').trim();
      _controller.selection = TextSelection.collapsed(offset: _controller.text.length);
      _focusNode.requestFocus();
      return;
    }
    if (prompt != null && prompt.trim().isNotEmpty) {
      _pendingForcedSearch = request.search;
      await _send(prompt);
      _pendingForcedSearch = false;
    }
  }

  Future<void> _restore() async {
    final archive = ref.read(askodoxConversationArchiveProvider.notifier);
    if (ref.read(askodoxFreshLaunchProvider).consumeFreshLaunch()) {
      // A genuine app launch opens Main Chat as a new, clean ask. The last
      // conversation is not deleted -- it stays in History.
      await _beginFreshLaunch(archive);
      return;
    }
    // Same app session (Main Chat remounted): reopen the exact current
    // conversation (results, deal, role); else the legacy turn store.
    final currentId = await archive.currentId();
    final snapshot = currentId == null ? null : await archive.open(currentId);
    if (!mounted) return;
    if (snapshot != null) {
      await _applySnapshot(snapshot);
      return;
    }
    final records = await _store.load();
    if (!mounted || records.isEmpty) return;
    final deal = ref.read(universalDealControllerProvider).deal;
    // Real seller-backed search replaces the old DemoNaturalMatchCatalog
    // sandbox data (which showed fake, sometimes domain-mismatched
    // placeholder businesses before the app had even finished asking for
    // required details). `readyToMatch` keeps the same "don't show anything
    // until the request is actually understood" gate the demo catalog used.
    AskodoxChatResults? results;
    String? listingBanner;
    var listingBannerIsError = false;
    if (deal != null) {
      _trackSearchQuery(deal.subject ?? deal.category);
      // Only a search the readiness gate already allowed is re-run; a
      // request that was still being asked about stays without results.
      if (deal.readyToMatch &&
          deal.dynamicFields['searched'] == true &&
          AskodoxHomeRequestRouting.isTransactional(deal.rawText)) {
        if (deal.intent == DealIntent.sell && _userMeansToSell(deal.rawText, deal)) {
          // Restoring a conversation never posts anything: the listing was
          // saved (or not) when the user finished it. Re-posting here made a
          // duplicate listing on every app restart (APK 1316).
        } else {
          results = await _findUniversalMatches(
              deal.intent == DealIntent.sell ? deal.copyWith(intent: DealIntent.buy) : deal);
        }
      }
      _lastIntent = deal.intent;
    }
    if (!mounted) return;
    setState(() {
      _turns.addAll(records);
      _active = true;
      final lastAssistant = _turns.lastIndexWhere((turn) => !turn.isUser);
      if (results != null && !results.isEmpty && lastAssistant >= 0) {
        _resultsByTurn[lastAssistant] = results;
        if (deal != null) _dealByTurn[lastAssistant] = deal;
      }
      _listingBanner = listingBanner;
      _listingBannerIsError = listingBannerIsError;
    });
    _scrollBottom();
  }

  /// Fresh launch: make sure the previous conversation is safely in History
  /// (also after a crash, when only the per-turn store was written), then
  /// reset only the temporary chat context. Owned roles, profile and
  /// settings are untouched.
  Future<void> _beginFreshLaunch(AskodoxConversationArchive archive) async {
    await archive.ready();
    final previousId = await archive.currentId();
    final records = await _store.load();
    if (records.isNotEmpty && (previousId == null || archive.byId(previousId) == null)) {
      final first = records.firstWhere((turn) => turn.isUser, orElse: () => records.first);
      final line = first.text.split('\n').first.trim();
      await archive.save(AskodoxConversationSnapshot(
        id: previousId ?? _newConversationId(),
        title: line.length <= 60 ? line : '${line.substring(0, 57)}…',
        updatedAt: DateTime.now(),
        status: AskodoxConversationStatus.active,
        data: {'turns': [for (final turn in records) turn.toJson()]},
      ));
    }
    await _store.clear();
    await archive.setCurrent(null);
    if (!mounted) return;
    ref.read(universalDealControllerProvider.notifier).reset();
  }

  // ----------------------------------------------------------- History --

  AskodoxConversationStatus get _conversationStatus {
    if (_requestSentMatchKeys.isNotEmpty) return AskodoxConversationStatus.completed;
    if (_resultsByTurn.values.any((results) => results.hasLocal)) {
      return AskodoxConversationStatus.matched;
    }
    return AskodoxConversationStatus.active;
  }

  String get _conversationTitle {
    final first = _turns.firstWhere((turn) => turn.isUser,
        orElse: () => const ConversationTurnRecord(text: 'ASKODOX', isUser: true));
    final line = first.text.split('\n').first.trim();
    return line.length <= 60 ? line : '${line.substring(0, 57)}…';
  }

  Map<String, Object?> _snapshotData() {
    final deals = ref.read(universalDealControllerProvider.notifier);
    return {
      'turns': [for (final turn in _turns) turn.toJson()],
      'adviceLedger': _adviceLedger,
      'results': {
        for (final entry in _resultsByTurn.entries)
          '${entry.key}': {
            'dealId': entry.value.dealId,
            'matches': [for (final m in entry.value.matches) m.toJson()],
            'failed': entry.value.failed,
            'signInRequired': entry.value.signInRequired,
            'missingFields': entry.value.missingFields,
          },
      },
      'deals': {
        for (final entry in _dealByTurn.entries)
          '${entry.key}': deals.encodeDeal(entry.value),
      },
      'roleNotices': {
        for (final entry in _roleNoticeByTurn.entries) '${entry.key}': entry.value,
      },
      'roleQuestions': {
        for (final entry in _roleQuestionByTurn.entries) '${entry.key}': entry.value.name,
      },
      'support': {
        for (final entry in _supportByTurn.entries)
          '${entry.key}': {'need': entry.value.need.name, 'category': entry.value.category},
      },
      'activeDeal': deals.snapshot(),
      'activeRole': ref.read(askodoxRoleProvider).active.name,
      'lastIntent': _lastIntent?.name,
      'actionable': _actionableMatchKeys.toList(),
      'requested': _requestSentMatchKeys.toList(),
      'orders': Map<String, String>.from(_orderByMatchKey),
      'parked': Map<String, Object?>.from(_parkedDeals),
      'pendingSellerQuestion': _pendingSellerQuestion,
      'issueTurns': _issueTurns,
      'clarified': _clarifiedKeys.toList(),
      'pendingClarification': _pendingClarification?.key,
      'clarifications': {
        for (final entry in _clarificationByTurn.entries) '${entry.key}': entry.value.key,
      },
      'lastQuery': _lastGoodProductQuery,
      if (_talkHeld) 'held': true,
    };
  }

  /// The chat as it stands goes to the disk by itself: the answer is spoken and the next words are taken without waiting for
  /// it (full audit 2026-12-28: three whole rewrites of the settings stood before every spoken answer).
  void _keepChat() {
    unawaited(_store.save(_turns).catchError((Object _) {}));
    unawaited(_saveSnapshot());
  }

  Future<void> _saveSnapshot() async {
    if (_turns.isEmpty) return;
    await ref.read(askodoxConversationArchiveProvider.notifier).save(
          AskodoxConversationSnapshot(
            id: _conversationId,
            title: _conversationTitle,
            updatedAt: DateTime.now(),
            status: _conversationStatus,
            side: _talkSide ?? (_placeNow.seller ? 'seller' : 'buyer'),
            shop: _talkSide == null ? _placeNow.shop : _talkShop,
            data: _snapshotData(),
          ),
        );
  }

  /// The studied video attached in THIS conversation: follow-up questions
  /// about it go to its grounded Q&A, not to a deal search.
  String? _videoStudyRef;

  /// Images the customer sent in this session, by attachment id: the chat
  /// shows the picture, not just its file name (history keeps the name).
  final Map<String, Uint8List> _sentImages = {};

  /// Opened from "Ask about this video": every question is about it until
  /// the customer moves on.
  bool _videoFocus = false;

  /// Category-tree actions offered under an assistant turn ("Join as a
  /// partner", "Send a pickup").
  final Map<int, AskodoxTaxonomyMatch> _taxonomyByTurn = {};

  /// "Show me on screen" offered under an assistant turn.
  final Map<int, AskodoxGuideFlow> _guideByTurn = {};
  /// Round 2 intelligence card (tax / GST, fraud, smart tricks) keyed by the
  /// USER turn it answers; drawn under the next assistant turn.
  final Map<int, Map<String, Object?>> _intelByTurn = {};
  final Map<int, String> _heardByTurn = {};
  /// Chat actions (backend chat_actions.py): the ASKODOX screen the user asked
  /// to open, keyed by the USER turn; a button under the next assistant turn.
  final Map<int, AskodoxAppAction> _appActionByTurn = {};
  // A place an answer belongs to, offered as one chip (the person keeps another one by hand); by the user turn it answers.
  final Map<int, AskodoxMyPlace> _placeOfferByTurn = {};

  // ONE NAME ON TOP (owner 2027-01-02, docs/designs/one-name-on-top/; new look only): before that USER turn the talk moved by
  // itself from one place to another. The chips at the side of the chat: owner 2026-12-30, docs/designs/side-chips/.
  final Map<int, ({AskodoxMyPlace from, AskodoxMyPlace to})> _movedByTurn = {};
  final _sideAway = ValueNotifier<bool>(false);
  late final _sideFoot = ValueNotifier<double>(AskodoxSideChips.tabHeight)..addListener(_sideFootChanged);

  /// The app goes along with the words. Not while the person chose a work, or went back by hand in this talk.
  bool get _autoPlace => askodoxPlaceOnTop && !_talkHeld && ref.read(askodoxAgentProvider) == askodoxAutoAgent;

  /// Where this talk is, kept with it in the history; [_talkSide] null = where the person stands, '' = nobody knows (an old chat).
  String? _talkSide;
  String _talkShop = '';

  /// The person went back by hand: this talk stays where they are, other places are only offered.
  bool _talkHeld = false;

  /// The last answer asked whose matter it is ("for Amaravathi Grand, or for you?", "to buy or to sell?").
  bool _whoseAsked = false;

  AskodoxMyPlace get _placeNow => askodoxPlaceOnTop
      ? ref.read(askodoxPlaceProvider)
      : ref.read(askodoxSellerModeProvider) ? const AskodoxMyPlace.business('') : const AskodoxMyPlace.me();

  void _talkIsIn(AskodoxMyPlace place) {
    _talkSide = place.seller ? 'seller' : 'buyer';
    _talkShop = place.shop;
  }

  /// A yes of this talk waits on the screen: another Home would drop it without a word.
  bool get _yesWaits {
    final last = _turns.length - 1;
    if (last < 0 || _turns[last].isUser) return false;
    final card = _skillCardByTurn[last];
    return _confirmByTurn[last] != null ||
        (card != null && (_saidBySkill[card]?.open ?? false)) ||
        (_calcPending && _calcAskTurn == last) ||
        askodoxWorkNow.asked.isNotEmpty;
  }

  /// The words of [userTurn] belong to another place ([seller] null = the side stays, [shop] '' = the business seen last): the
  /// app goes there and says so in the talk, with the way back; kept by hand = it only offers.
  void _followPlace(int userTurn, {bool? seller, String shop = ''}) {
    final from = _placeNow;
    final shops = ref.read(askodoxMyShopsProvider).valueOrNull ?? const <AskodoxJson>[];
    final to = !(seller ?? from.seller)
        ? const AskodoxMyPlace.me()
        : !askodoxPlaceOnTop
            ? const AskodoxMyPlace.business('')
            : shop.isNotEmpty && !shops.any((s) => '${s['id']}' == shop)
                ? AskodoxMyPlace.business(shop) // the list is not here yet: its name comes with it
                : askodoxPlaceOfShop(shops, shop.isNotEmpty ? shop : ref.read(askodoxMoneyShopProvider));
    if (to.isAt(from) || (from.seller && to.seller && to.shop.isEmpty)) return;
    if (!_autoPlace) {
      _placeOfferByTurn[userTurn] = to;
      return;
    }
    _movedByTurn[userTurn] = (from: from, to: to);
    _talkIsIn(to);
    askodoxSetPlace(ref, to);
  }

  /// "తిరిగి నేను" on the line of a move: back to where they stood, and this talk stays there.
  void _moveBack(int userTurn) {
    final moved = _movedByTurn[userTurn];
    if (moved == null) return;
    setState(() {
      _movedByTurn.remove(userTurn);
      _talkHeld = true;
      _talkIsIn(moved.from);
    });
    askodoxSetPlace(ref, moved.from);
    unawaited(_saveSnapshot());
  }

  void _takeOffer(int userTurn, AskodoxMyPlace place) {
    setState(() {
      _placeOfferByTurn.remove(userTurn);
      _talkHeld = false;
      _talkIsIn(place);
    });
    askodoxSetPlace(ref, place);
  }

  String _offerLabel(AskodoxMyPlace place, bool te) => place.name.isEmpty
      ? askodoxSwitchToLabel(seller: place.seller, te: te)
      : te ? '${place.name} కి మారండి' : askodoxFill('Switch to {0}', [place.name]);

  AskodoxMyPlace? _wantedPlace;

  /// Chosen by hand on top or on the three lines: that place's own Home. The answer on its way comes first (it was asked where
  /// they stood), the talk goes to the history; only a yes that waits keeps its talk on the screen.
  Future<void> _goToPlace(AskodoxMyPlace place) async {
    _wantedPlace = place;
    if (_sending) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
          duration: const Duration(seconds: 2),
          content: Text(askodoxWords(_te, 'జవాబు వస్తోంది, రాగానే మారుతుంది.', 'The answer is coming, then it changes.'))));
      while (mounted && _sending) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    if (!mounted || !identical(_wantedPlace, place)) return;
    final waits = _yesWaits;
    if (!waits && (_active || _turns.isNotEmpty)) await _startNewConversation(quiet: true);
    if (!mounted) return;
    askodoxSetPlace(ref, place);
    if (waits) {
      setState(() {
        _talkHeld = true;
        _talkIsIn(place);
      });
    }
  }

  /// An old talk opens in its own place. A business that is closed, or where they work no more, is nowhere to go: they stay.
  Future<void> _goWhereItWas(AskodoxConversationSnapshot talk) async {
    if (!askodoxPlaceOnTop || talk.seller == null) return;
    var to = const AskodoxMyPlace.me();
    if (talk.seller!) {
      to = AskodoxMyPlace.business(talk.shop);
      if (talk.shop.isNotEmpty) {
        try {
          final shops = askodoxLivingShops(await ref.read(askodoxMyShopsProvider.future).timeout(const Duration(seconds: 4)));
          if (!shops.any((s) => '${s['id']}' == talk.shop)) return;
        } catch (_) {
          // No net: it opens where it was.
        }
      }
    }
    if (!mounted || _conversationId != talk.id) return;
    final now = _placeNow;
    if (to.isAt(now) || (to.shop.isEmpty && to.seller && now.seller)) return;
    ref.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent;
    askodoxSetPlace(ref, to);
  }

  /// The empty room under the last words grew with the chips: the end of the talk is shown again.
  void _sideFootChanged() {
    if (!_active || _cardTopTurn != null || !_scrollController.hasClients) return;
    final position = _scrollController.position;
    // On its way to the end already: the end is lower now.
    if (position.hasContentDimensions && (_autoScrolls > 0 || position.extentAfter <= _sideNear)) _scrollBottom();
  }

  /// So near to the end, the chips stand there.
  static const double _sideNear = 60;

  /// The app itself is moving the talk to its end: the chips wait for where it stops.
  int _autoScrolls = 0;

  void _autoScrollDone() {
    _autoScrolls--;
    if (mounted && _autoScrolls == 0 && AskodoxLook.fresh && _scrollController.hasClients && _scrollController.position.hasContentDimensions) {
      _sideAway.value = _scrollController.position.extentAfter > _sideNear;
    }
  }

  bool _sideScrolled(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical || n.depth != 0 || _autoScrolls > 0) return false;
    // Not at the end of the talk (older words, or cards still to be read): the chips step aside.
    if (n is ScrollUpdateNotification || (n is UserScrollNotification && n.direction != ScrollDirection.idle)) {
      _sideAway.value = n.metrics.extentAfter > _sideNear;
    }
    // Let go just before the end, with the chips open: the last line would stand half under them. The rest of the way by itself.
    if (n is ScrollEndNotification && _cardTopTurn == null && _sideFoot.value > AskodoxSideChips.tabHeight * 1.5 && n.metrics.extentAfter > 1 &&
        n.metrics.extentAfter <= _sideNear && _resultsByTurn[_turns.length - 1] == null) {
      _scrollBottom();
    }
    return false;
  }

  /// What stands at the tab now: the last answer's own choices, else what one can always ask / the chosen work's pages.
  AskodoxSideChips _sideChips(bool te) {
    final last = _turns.length - 1;
    final mine = _active && !_sending && last >= 0 && !_turns[last].isUser ? _answerChips(last) : const <AskodoxSideChip>[];
    final agent = ref.watch(askodoxAgentProvider);
    final seller = ref.watch(askodoxSellerModeProvider);
    final asksYes = mine.isNotEmpty && _confirmByTurn[last] != null; // a yes / no stands alone
    final frameTe = _frame == 'te';
    final live = askodoxLiveOrderChip ? ref.watch(askodoxLiveOrdersProvider) : const <AskodoxJson>[];
    return AskodoxSideChips(
      key: const Key('askodoxSide'),
      // Opened by hand, they close when the talk goes on: an answer is never read through them (owner's phone 2027-01-02).
      token: mine.isEmpty ? 'ask-$_active-$seller-$agent-${ref.watch(askodoxMoneyShopProvider) ?? ''}-${_turns.length}' : '$_conversationId-$last-${mine.length}-${mine.first.label}',
      te: te,
      opens: mine.isNotEmpty,
      away: _sideAway,
      foot: _sideFoot,
      dot: live.isNotEmpty,
      chips: [
        ...mine,
        if (!asksYes) for (final o in live)
          AskodoxSideChip(askodoxLiveOrderWords(o, frameTe), () => unawaited(askodoxOpenLiveOrder(context, ref, o, frameTe)),
              key: ValueKey('askodoxLiveOrder-${o['id']}')),
        if (mine.isEmpty) ..._standingChips(te, seller: seller, agent: agent),
        // Every page of this person, by kind of work.
        if (mine.isEmpty && askodoxOneSetupOn)
          AskodoxSideChip(askodoxWords(frameTe, 'అన్నీ', 'All'), () => unawaited(askodoxShowAgents(context, te: frameTe)),
              key: const Key('askodoxSideAll')),
        if (!_active && ref.watch(askodoxIsStaffProvider).valueOrNull == true)
          AskodoxSideChip(_frameWord('స్టాఫ్ వర్క్‌స్పేస్', 'Staff Workspace'), () => unawaited(_openStaffWork(te)),
              key: const ValueKey('askodoxHomeStaffShortcut')),
      ],
      more: mine.isNotEmpty || _active ? const [] : askodoxWaitingPills,
    );
  }

  List<AskodoxSideChip> _answerChips(int index) {
    final te = _answerLang(index) == 'te';
    if (_confirmByTurn[index] case final confirm?) {
      final words = askodoxConfirmWords(_answerLang(index));
      AskodoxSideChip one(String id, String label, AskodoxConfirmAnswer answer) => AskodoxSideChip(
          label, () => unawaited(_answerConfirmAt(index, answer, label, false)),
          key: ValueKey('askodoxChatConfirm-${confirm.kind}-$id'), strong: id == 'yes');
      return [
        one('yes', words.yes, AskodoxConfirmAnswer.yes),
        one('edit', words.edit, AskodoxConfirmAnswer.edit),
        one('no', words.no, AskodoxConfirmAnswer.no),
      ];
    }
    if (_clarificationByTurn[index] case final asked? when identical(asked, _pendingClarification)) {
      return [
        for (final option in asked.options)
          AskodoxSideChip(te ? option.teluguLabel : askodoxInWords(option.label),
              () => unawaited(_send(te ? option.teluguLabel : askodoxInWords(option.label)))),
      ];
    }
    return [
      if (_relayByTurn[index] case final relay?)
        AskodoxSideChip(
            relay.shop.isEmpty
                ? (te ? 'షాప్‌కి పంపు' : askodoxSaid('Send to the shop'))
                : (te ? '${relay.shop} కి పంపు' : askodoxSaid('Send to {0}', [relay.shop])),
            () => unawaited(_relayNow(index, relay)),
            key: const Key('askodoxRelayToShop'),
            strong: true),
      if (_suggestionsByTurn[index - 1] case final chips? when _cardByTurn[index]?.replies.isEmpty ?? true)
        for (final (i, chip) in chips.indexed)
          AskodoxSideChip(chip, () => unawaited(_send(chip)), key: ValueKey('askodoxSuggestionChip-$i')),
      // The place is kept by hand and these words belong to another one.
      if (_placeOfferByTurn[index - 1] case final place? when !place.isAt(_placeNow))
        AskodoxSideChip(_offerLabel(place, te), () => _takeOffer(index - 1, place),
            key: ValueKey('askodoxSwitchMode-${place.seller ? 'seller' : 'buyer'}')),
    ];
  }

  /// Nothing of an answer to choose from: the chosen work's pages, or the side's ready questions.
  List<AskodoxSideChip> _standingChips(bool te, {required bool seller, required String agent}) {
    final work = askodoxAgentById(agent, seller: seller).id;
    final side = work == askodoxAutoAgent ? null : ref.watch(askodoxSidePagesProvider).valueOrNull;
    if (side != null && !side.signedOut && !side.noShop) {
      return [
        for (final (_, pages) in askodoxAgentView(work, side.pages, seller: seller))
          for (final p in pages)
            AskodoxSideChip(askodoxWords(te, p.te, p.en), () => askodoxOpenAgentPage(context, p, side.shop),
                key: ValueKey('askodoxAgentPage-${p.id}')),
      ];
    }
    return [
      for (final (i, q) in _homeAsks(te).indexed)
        AskodoxSideChip(q, _sending ? null : () => unawaited(_send(q)), key: Key('askodoxHomeAsk-$i')),
    ];
  }

  Future<void> _relayNow(int index, ({String orderId, String text, String shop}) relay) async {
    if (_sending) return;
    setState(() {
      _relayByTurn.remove(index);
      _sending = true;
    });
    final reply = await _cardRelay(relay.orderId, relay.text);
    if (!mounted) return;
    await _finishCardTurn(reply, relay.text, false);
  }

  // Shopping mode (owner 2026-11-19) = askodoxShoppingModeProvider, switched by the bottom-bar Shopping button.
  // The short "Shopping mode on / off" banner in the chat box: ~2 s, blinks, never saved in the history.
  String? _modeBanner;
  Timer? _modeBannerTimer;
  // A bill made in the chat from the shop's own item numbers, by ASSISTANT turn index (owner 2026-11-19).
  final Map<int, AskodoxJson> _chatBillByTurn = {};
  // A spoken sum / bill (owner 2026-11-30): the ready bill under that ASSISTANT turn; _calcPending = one rate asked.
  final Map<int, AskodoxJson> _calcByTurn = {};
  // Bills just made by the shop talk, drawn as the shop's paper under the answer; key = the person's own turn.
  final Map<int, List<AskodoxJson>> _madeBillsByTurn = {};
  final Map<int, AskodoxJson> _fareByTurn = {};
  final Map<int, AskodoxJson> _serviceByTurn = {};
  // Owner 2026-12-01: the live trip card and the join card under that ASSISTANT turn (chat-only, no pages).
  final Map<int, AskodoxJson> _tripByTurn = {};
  /// Owner 2026-12-22: the ride's two ends shown in the chat before anyone is asked (AskodoxRideWhereCard).
  final Map<int, ({AskodoxJson fare, String vehicle, AskodoxPlace? pickup, AskodoxPlace? drop})> _rideWhereByTurn = {};
  final Map<int, AskodoxJson> _joinByTurn = {};

  /// Agents instead of pages (design section 13): the skill card drawn under an assistant turn.
  final Map<int, AskodoxSkillCardSpec> _skillCardByTurn = {};
  ({int turn, AskodoxSkillCardSlot slot})? _openSkillSlot;

  /// Said answers of each skill card (owner 2026-12-24); [_saidCard] = the card a said answer went to last, still open.
  final Map<AskodoxSkillCardSpec, AskodoxSaidAnswers> _saidBySkill = {};
  ({int turn, AskodoxSkillCardSpec skill})? _saidCard;
  bool _farePending = false;

  /// The shop their words are about. At work, a person with several shops and none chosen stands in the same one the shop
  /// cards open with; on the Me side only a shop they chose.
  String _workShop() {
    final chosen = ref.read(askodoxMoneyShopProvider);
    if (!askodoxSellerMode && ref.read(askodoxAgentProvider) == askodoxAutoAgent) return chosen ?? '';
    return '${askodoxPickShop(ref.read(askodoxMyShopsProvider).valueOrNull ?? const [], chosen)?['id'] ?? chosen ?? ''}';
  }

  /// The job whose one-line question the words of this turn answer ('' = no question of the app is open).
  String _askedJob = '';
  bool _calcPending = false;
  int? _calcAskTurn; // the sum's own question ("what rate?")
  // A named ASKODOX shop's menu, drawn as a card under that reply (replaces the "open" button of the same turn).
  final Map<int, Map<String, Object?>> _shopMenuByTurn = {};
  /// Smart Answer chips (backend reply_suggestions.py) keyed by the USER turn;
  /// drawn under the next assistant turn only while it is the latest turn.
  final Map<int, List<String>> _suggestionsByTurn = {};
  /// One-screen answer cards (backend answer_card.py, owner 2026-11-24) keyed by the ASSISTANT turn, and the text
  /// the app added after the brain's answer (drawn small under the headline).
  final Map<int, AskodoxAnswerCard> _cardByTurn = {};
  AskodoxAnswerCard? _pendingCard;
  String _pendingCardReply = '';
  final Map<int, String> _cardExtraByTurn = {};

  void _clearConversationState() {
    _adviceLedger = const [];
    _videoStudyRef = null;
    _videoFocus = false;
    _taxonomyByTurn.clear();
    _guideByTurn.clear();
    _intelByTurn.clear();
    _heardByTurn.clear();
    _appActionByTurn.clear();
    _placeOfferByTurn.clear();
    _movedByTurn.clear();
    _talkSide = null;
    _talkShop = '';
    _talkHeld = false;
    _whoseAsked = false;
    _sideAway.value = false;
    _chatBillByTurn.clear();
    _calcByTurn.clear();
    _calcAskTurn = null;
    _madeBillsByTurn.clear();
    _fareByTurn.clear();
    _serviceByTurn.clear();
    _tripByTurn.clear();
    _rideWhereByTurn.clear();
    _joinByTurn.clear();
    _skillCardByTurn.clear();
    _openSkillSlot = null;
    _saidBySkill.clear();
    _saidCard = null;
    _calcPending = false;
    _shopMenuByTurn.clear();
    _suggestionsByTurn.clear();
    _cardByTurn.clear();
    _cardExtraByTurn.clear();
    _confirmByTurn.clear();
    _relayByTurn.clear();
    _directionsByTurn.clear();
    _catalogueAskTurn = null;
    _draftAskTurn = null;
    _cartAskTurn = null;
    _turns.clear();
    _resultsByTurn.clear();
    _resultsHiddenFor = null;
    _resultsOutdatedFor = null;
    _resultsStaleFor = null;
    _boardMinimizedFor = null;
    _focusedMatch = null;
    _dealByTurn.clear();
    _roleNoticeByTurn.clear();
    _roleQuestionByTurn.clear();
    _supportByTurn.clear();
    _supportCaseByTurn.clear();
    _actionableMatchKeys.clear();
    _requestSentMatchKeys.clear();
    _orderByMatchKey.clear();
    _pendingSellerQuestion = null;
    _parkedDeals.clear();
    _lastDecision = null;
    _lastAskedQuestion = null;
    _lastMissing = const [];
    _issueTurns = 0;
    _pendingClarification = null;
    _clarifiedKeys.clear();
    _clarificationByTurn.clear();
    _lastIntent = null;
    _lastGoodProductQuery = null;
    _listingBanner = null;
    _listingNeedsSignIn = false;
    _listingBannerIsError = false;
  }

  /// Phone Back closes the open chat before it closes the app (owner 2026-12-22). Not while an answer is coming: then the
  /// app only goes to the background, and the answer waits in this chat.
  void _tellBackAboutChat() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) AskodoxBackGoesHome.homeChat.value = _active || _talkMode ? _closeChatOnBack : null;
      });

  /// While an answer is coming, Back does nothing (it never closes the app, and the answer is not thrown away).
  void _closeChatOnBack() {
    if (_talkMode) {
      unawaited(_exitTalkMode()); // the talk page first; the chat under it stays
      return;
    }
    if (_sending) return;
    if (_voicePhase == _VoicePhase.speaking || _speechPaused) unawaited(_stopSpeaking());
    unawaited(_startNewConversation(quiet: true));
  }

  /// "New ask": a clean conversation. The previous one stays in History.
  Future<void> _startNewConversation({bool quiet = false}) async {
    if (!quiet) _showNewChatCue(already: !_active && _turns.isEmpty);
    await _saveSnapshot();
    if (!mounted) return;
    setState(() {
      _clearConversationState();
      _conversationId = _newConversationId();
      _active = false;
    });
    ref.read(universalDealControllerProvider.notifier).reset();
    await _store.clear();
    await ref.read(askodoxConversationArchiveProvider.notifier).setCurrent(null);
  }

  /// What the last tap on + did, said for a moment above the greeting. [taps] restarts the blink on every tap.
  ({bool already, int taps})? _newChatCue;
  Timer? _newChatCueTimer;

  /// Tester 2026-12-16 pressed + four times and said it does not work: the new chat WAS open, it just looked the same.
  void _showNewChatCue({required bool already}) {
    _newChatCueTimer?.cancel();
    setState(() => _newChatCue = (already: already, taps: (_newChatCue?.taps ?? 0) + 1));
    unawaited(HapticFeedback.selectionClick());
    _newChatCueTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _newChatCue = null);
    });
  }

  Widget _newChatCueLine(({bool already, int taps}) cue) {
    final text = switch (_lang) {
      'te' => cue.already ? 'ఇది కొత్త చాటే. కింద అడగండి' : 'కొత్త చాట్ తెరిచాను. కింద అడగండి',
      'hi' => cue.already ? 'यह नई चैट ही है। नीचे पूछिए' : 'नई चैट खुल गई। नीचे पूछिए',
      _ => cue.already ? 'This is already a new chat. Ask below' : 'New chat opened. Ask below',
    };
    final pill = Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('askodoxNewChatCue'),
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(14)),
        child: Text(text, style: TextStyle(color: AskodoxLook.sheet, fontSize: 15, fontWeight: FontWeight.w800, height: 1.3)),
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return pill;
    return TweenAnimationBuilder<double>(
      key: ValueKey('askodoxNewChatCue-${cue.taps}'),
      tween: Tween(begin: 0, end: 3),
      duration: const Duration(milliseconds: 1500),
      builder: (context, t, child) => Opacity(opacity: t % 1 < 0.5 || t == 3 ? 1 : 0.35, child: child),
      child: pill,
    );
  }

  /// Reopens a History conversation exactly: turns, results, deals, role,
  /// questions/answers and which options were discussed or requested.
  Future<void> _applySnapshot(AskodoxConversationSnapshot snapshot) async {
    if (snapshot.id != _conversationId) await _saveSnapshot();
    if (!mounted) return;
    final data = snapshot.data;
    final deals = ref.read(universalDealControllerProvider.notifier);
    Map<String, dynamic> map(Object? raw) =>
        raw is Map ? raw.cast<String, dynamic>() : <String, dynamic>{};
    AskodoxUserRole? role(Object? name) {
      for (final value in AskodoxUserRole.values) {
        if (value.name == name) return value;
      }
      return null;
    }

    setState(() {
      _clearConversationState();
      _talkSide = snapshot.side;
      _talkShop = snapshot.shop;
      _talkHeld = data['held'] == true;
      _conversationId = snapshot.id;
      _turns.addAll((data['turns'] as List? ?? const [])
          .map(ConversationTurnRecord.fromJson)
          .whereType<ConversationTurnRecord>());
      // A video studied in this conversation keeps answering after restore.
      for (final turn in _turns) {
        for (final a in turn.attachments) {
          if (a['study_ref'] case final r? when r.isNotEmpty) _videoStudyRef = r;
        }
      }
      map(data['results']).forEach((key, raw) {
        final json = map(raw);
        _resultsByTurn[int.parse(key)] = AskodoxChatResults(
          dealId: json['dealId']?.toString(),
          matches: [
            for (final m in (json['matches'] as List? ?? const []))
              if (m is Map) UniversalMatch.fromJson(m.cast<String, Object?>()),
          ],
          failed: json['failed'] == true,
          signInRequired: json['signInRequired'] == true,
          missingFields: [
            for (final f in (json['missingFields'] as List? ?? const [])) '$f',
          ],
        );
      });
      map(data['deals']).forEach((key, raw) {
        final deal = deals.decodeDeal(map(raw));
        if (deal != null) _dealByTurn[int.parse(key)] = deal;
      });
      map(data['roleNotices']).forEach((key, raw) => _roleNoticeByTurn[int.parse(key)] = '$raw');
      map(data['roleQuestions']).forEach((key, raw) {
        final value = role(raw);
        if (value != null) _roleQuestionByTurn[int.parse(key)] = value;
      });
      map(data['support']).forEach((key, raw) {
        final json = map(raw);
        final need = AskodoxSupportNeed.values.firstWhere(
            (value) => value.name == json['need'],
            orElse: () => AskodoxSupportNeed.afterAiAttempt);
        _supportByTurn[int.parse(key)] = AskodoxSupportAssessment(need,
            category: json['category']?.toString() ?? 'GENERAL');
      });
      _actionableMatchKeys.addAll([for (final k in (data['actionable'] as List? ?? const [])) '$k']);
      _requestSentMatchKeys.addAll([for (final k in (data['requested'] as List? ?? const [])) '$k']);
      map(data['orders']).forEach((key, value) => _orderByMatchKey[key] = '$value');
      map(data['parked']).forEach((key, value) {
        if (value is Map) _parkedDeals[key] = Map<String, Object?>.from(value);
      });
      _pendingSellerQuestion = data['pendingSellerQuestion']?.toString();
      _adviceLedger = [
        for (final entry in (data['adviceLedger'] as List? ?? const []))
          if (entry is Map) Map<String, Object?>.from(entry),
      ];
      _issueTurns = (data['issueTurns'] as num?)?.toInt() ?? 0;
      _clarifiedKeys.addAll([for (final k in (data['clarified'] as List? ?? const [])) '$k']);
      map(data['clarifications']).forEach((key, raw) {
        final value = askodoxClarificationByKey('$raw');
        if (value != null) _clarificationByTurn[int.parse(key)] = value;
      });
      final pendingKey = data['pendingClarification']?.toString();
      if (pendingKey != null) {
        for (final value in _clarificationByTurn.values) {
          if (value.key == pendingKey) _pendingClarification = value;
        }
      }
      _lastGoodProductQuery = data['lastQuery']?.toString();
      final intentName = data['lastIntent'];
      for (final intent in DealIntent.values) {
        if (intent.name == intentName) _lastIntent = intent;
      }
      _active = _turns.isNotEmpty;
    });
    deals.restoreSnapshot(data['activeDeal'] is Map ? map(data['activeDeal']) : null);
    final activeRole = role(data['activeRole']);
    if (activeRole != null) ref.read(askodoxRoleProvider.notifier).setActive(activeRole);
    await _store.save(_turns);
    await ref.read(askodoxConversationArchiveProvider.notifier).setCurrent(snapshot.id);
    _scrollBottom();
    await _goWhereItWas(snapshot);
  }

  // ---------------------------------------------------- AI-first options --

  static String _matchKey(String? dealId, UniversalMatch match) =>
      '${dealId ?? ''}::${match.id}';

  AskodoxChatResults? _latestResults() {
    if (_resultsByTurn.isEmpty) return null;
    final lastKey = _resultsByTurn.keys.reduce((a, b) => a > b ? a : b);
    // A retired deck (genuine topic change) is no longer the active context:
    // follow-up answering and confirmations must not reach back into it.
    if (_resultsHiddenFor == lastKey) return null;
    return _resultsByTurn[lastKey];
  }

  /// The most recent results that have options ASKODOX can act on (a
  /// registered seller / interested provider). A newer turn that only
  /// showed online links or a per-need segment must not hide them from
  /// "yes / order it / contact seller".
  AskodoxChatResults? _latestActionableResults() {
    final keys = _resultsByTurn.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final key in keys.take(4)) {
      if (key == _resultsHiddenFor) continue; // retired deck (topic change)
      final results = _resultsByTurn[key];
      if (results != null && results.hasLocal) return results;
    }
    return null;
  }

  /// Append what happened after results to the admin flow trace (fire and
  /// forget -- tracing never affects the user).
  void _traceEvent(AskodoxChatResults? results, String event, Map<String, Object?> detail) {
    final key = results?.traceKey;
    if (key == null || key.isEmpty) return;
    unawaited(ref.read(apiClientProvider).post<Map<String, Object?>>(
      '/deals/trace-event',
      body: {'trace_key': key, 'event': event, 'detail': detail},
    ).then((_) {}, onError: (_) {}));
  }

  /// Result Diagnostics: tell the backend which contract sections this
  /// turn actually drew, and why any returned section was not drawn.
  void _reportRendered(AskodoxChatResults? results, {String? heldReason}) {
    final contract = results?.contract;
    final key = results?.traceKey;
    if (contract == null || key == null || key.isEmpty) return;
    final report = askodoxRenderedSections(contract, results!.matches, heldReason: heldReason);
    unawaited(ref.read(apiClientProvider).post<Map<String, Object?>>(
      '/api/results/rendered',
      body: {'trace_key': key, 'sections': report.rendered, 'hidden': report.hidden},
    ).then((_) {}, onError: (_) {}));
  }

  AskodoxChatResults? _resultsContaining(UniversalMatch match) {
    for (final results in _resultsByTurn.values) {
      if (results.matches.any((m) => identical(m, match) || m.id == match.id)) return results;
    }
    return null;
  }

  String _resultsContext(AskodoxChatResults results) => [
        for (final match in results.matches.take(8)) '- ${askodoxOptionContext(match)}',
      ].join('\n');

  /// "Ask ASKODOX about this": keeps the user in the AI conversation about
  /// one option (price, distance, condition, reviews, availability). Only
  /// after this can the option's Send request / Connect be used.
  Future<void> _askAboutMatch(String? dealId, UniversalMatch match) async {
    _focusedMatch = match;
    _traceEvent(_resultsContaining(match), 'result_selected',
        {'title': match.title, 'source': match.source, 'segment': match.segment});
    setState(() => _actionableMatchKeys.add(_matchKey(dealId, match)));
    // A reviewed video: ground the answer on what ASKODOX actually knows
    // about it (analyzed transcript lines, or honestly only its title).
    var videoFacts = '';
    final videoId = match.videoId;
    if (videoId != null && videoId.isNotEmpty) {
      final explanation = await ref
          .read(askodoxVideoServiceProvider)
          .explain(videoId, question: match.title, language: _lang);
      if (!mounted) return;
      if (explanation != null) videoFacts = '\n${explanation.groundingContext()}';
    }
    _pendingAiContext = 'Option the user is asking about: ${askodoxOptionContext(match)}$videoFacts\n'
        '$askodoxGroundingRule';
    _pendingDiscussOnly = true;
    await _send(_te
        ? '"${match.title}" గురించి చెప్పండి: ధర, దూరం, నాణ్యత, అందుబాటు, రివ్యూలు'
        : 'Tell me more about "${match.title}"');
  }

  void _onRequestSent(String? dealId, UniversalMatch match, String? orderId) {
    setState(() {
      _requestSentMatchKeys.add(_matchKey(dealId, match));
      if (orderId != null && orderId.isNotEmpty) _orderByMatchKey[_matchKey(dealId, match)] = orderId;
      _pendingSellerQuestion = null;
      _actionConfirmed = true; // the companion is happy until the next message
    });
    unawaited(_saveSnapshot());
  }

  // ------------------------------------------------------------- roles --

  void _switchRole(AskodoxUserRole to, {int? questionTurn}) {
    final from = ref.read(askodoxRoleProvider).active;
    ref.read(askodoxRoleProvider.notifier).setActive(to);
    setState(() {
      if (questionTurn != null) {
        _roleQuestionByTurn.remove(questionTurn);
        if (from != to) {
          _roleNoticeByTurn[questionTurn] =
              askodoxRoleChangedMessage(from, to, telugu: _te);
        }
      }
    });
    unawaited(_saveSnapshot());
  }

  void _keepRole(int questionTurn) {
    setState(() => _roleQuestionByTurn.remove(questionTurn));
    unawaited(_saveSnapshot());
  }

  // ----------------------------------------------------------- support --

  Future<void> _escalateToSupport(int assistantTurn) async {
    final assessment = _supportByTurn[assistantTurn];
    if (assessment == null) return;
    final userTurns = [for (final turn in _turns.take(assistantTurn)) if (turn.isUser) turn.reasoningText];
    final issue = userTurns.lastWhere(askodoxLooksLikeIssue,
        orElse: () => userTurns.isEmpty ? 'Support requested' : userTurns.last);
    final deal = ref.read(universalDealControllerProvider).deal;
    final latest = _latestResults();
    String? counterpart;
    for (final match in latest?.matches ?? const <UniversalMatch>[]) {
      if (_requestSentMatchKeys.contains(_matchKey(latest?.dealId, match)) ||
          _actionableMatchKeys.contains(_matchKey(latest?.dealId, match))) {
        counterpart = match.title;
        break;
      }
    }
    final session = ref.read(authSessionProvider);
    final supportCase = await ref.read(askodoxSupportEscalationServiceProvider).escalate(
          issue: issue,
          category: assessment.category,
          critical: assessment.critical,
          conversation: [
            for (final turn in _turns.take(assistantTurn + 1))
              {'role': turn.isUser ? 'user' : 'assistant', 'text': turn.reasoningText},
          ],
          requirement: deal == null
              ? const {}
              : {
                  'subject': deal.subject,
                  'category': deal.category,
                  'intent': deal.intent.name,
                  'quantity': deal.quantity,
                  'unit': deal.unit,
                  'price': deal.price,
                  'location': deal.location.label,
                  ...deal.dynamicFields,
                },
          dealId: latest?.dealId,
          counterpart: counterpart,
          actionsTried: [
            for (final turn in _turns.take(assistantTurn + 1))
              if (!turn.isUser) 'ASKODOX AI: ${turn.text}',
          ].reversed.take(5).toList().reversed.toList(),
          status: _conversationStatus.name,
          activeRole: askodoxUserRoleLabel(ref.read(askodoxRoleProvider).active),
          locale: _lang,
          authToken: session.user == null ? null : session.tokenPlaceholder,
        );
    if (!mounted) return;
    if (supportCase == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_te
            ? askodoxTalk('సపోర్ట్‌ను చేరుకోలేకపోయాం. మళ్లీ ప్రయత్నించండి.')
            : askodoxWordsFor('Could not reach ASKODOX Support. Please try again.')),
      ));
      return;
    }
    setState(() => _supportCaseByTurn[assistantTurn] = supportCase);
  }

  Future<void> _openExternal(String uri) async {
    final parsed = Uri.tryParse(uri);
    if (parsed == null) return;
    await askodoxOpenOutside(context, parsed, source: AskodoxOutSource.service);
  }

  /// Saves a completed "sell" deal as a real, searchable listing (via the
  /// self-service `/api/products/mine` endpoint) instead of only running a
  /// buyer-style search against it. Returns a user-facing confirmation or
  /// error message plus whether it represents a failure.
  /// True when a reply changed none of the deal's details.
  static bool _sameDetails(UniversalDeal a, UniversalDeal b) =>
      a.subject == b.subject &&
      a.quantity == b.quantity &&
      a.price == b.price &&
      a.variant == b.variant &&
      a.size == b.size &&
      a.model == b.model &&
      a.quality == b.quality &&
      a.timing == b.timing &&
      a.location.label == b.location.label &&
      a.dynamicFields.toString() == b.dynamicFields.toString();

  /// A real listing is created only when the user said they sell / the
  /// active role is Seller -- never from an AI guess while browsing.
  bool _userMeansToSell(String text, UniversalDeal deal) {
    if (ref.read(askodoxRoleProvider).active == AskodoxUserRole.seller) return true;
    for (final said in [text, deal.rawText]) {
      final detection = askodoxDetectRole(said);
      if (detection?.role == AskodoxUserRole.seller && !detection!.ambiguous) return true;
    }
    return false;
  }

  /// Deals already posted as listings in this conversation (see
  /// [askodoxListingKey]).
  final Set<String> _listedDealKeys = {};

  Future<(String?, bool)> _createRealListing(UniversalDeal deal) async {
    final subject = deal.subject;
    if (!askodoxListingSubjectValid(subject, location: deal.location.label)) {
      return (
        _te ? 'మీరు ఏమి అమ్ముతున్నారో చెప్పండి (ఉదా: "2 సైకిళ్లు ₹3000").' : askodoxSaid('Tell me what you are selling (e.g. "2 bicycles for ₹3000").'),
        false,
      );
    }
    final key = askodoxListingKey(subject, deal.price, deal.quantity);
    if (_listedDealKeys.contains(key)) return (null, false); // already posted
    _listedDealKeys.add(key);
    try {
      final result =
          await ref.read(sellerListingRepositoryProvider).createListing(deal);
      // Not saved (sign-in / error): the user may try the same listing again.
      if (!result.success) _listedDealKeys.remove(key);
      if (result.success && result.heldForReview) {
        final subject = deal.subject ?? '';
        final why = result.message ?? '';
        return (
          _te
              ? '“$subject” సేవ్ అయింది. ASKODOX టీమ్ చూసిన తర్వాత కనిపిస్తుంది${why.isEmpty ? '' : ' ($why)'}.'
              : askodoxSaid('“{0}” is saved -- it will appear once the ASKODOX team reviews it{1}.', [subject, why.isEmpty ? '' : ' ($why)']),
          false,
        );
      }
      if (result.success) {
        final subject = deal.subject ?? '';
        return (
          _te
              ? '“$subject” ఇప్పుడు లైవ్‌లో ఉంది. కొనేవాళ్ళు వెతికితే కనిపిస్తుంది.'
              : askodoxSaid('“{0}” is now live -- buyers can search and find it right now.', [subject]),
          false,
        );
      }
      final raw = result.message ?? '';
      if (RegExp(r'sign in|session', caseSensitive: false).hasMatch(raw)) {
        // A missing / rejected sign-in: say it plainly and offer sign-in --
        // never the server's internal wording (APK 1276).
        _listingNeedsSignIn = true;
        return (
          _te
              ? 'మీ లిస్టింగ్ పెట్టడానికి సైన్ ఇన్ చేయండి. మీ వివరాలు అలాగే ఉంటాయి.'
              : askodoxSaid('Sign in to publish your listing. Your details are kept.'),
          true,
        );
      }
      return (
        raw.isNotEmpty
            ? raw
            : (_te
                ? askodoxTalk('లిస్టింగ్ సేవ్ చేయడం సాధ్యం కాలేదు.')
                : askodoxWordsFor('Unable to save this listing.')),
        true,
      );
    } catch (_) {
      _listedDealKeys.remove(key);
      return (
        _te
            ? askodoxTalk('లిస్టింగ్ సేవ్ చేయడం సాధ్యం కాలేదు.')
            : askodoxWordsFor('Unable to save this listing.'),
        true
      );
    }
  }

  Future<AskodoxChatResults> _findUniversalMatches(
    UniversalDeal deal, {
    List<String>? categories,
    bool status = true,
  }) async {
    // Status line: what is being searched (true for products, services, jobs and rides alike); "{n} needs" wins.
    final owns = status && _sending && _statusStep != 'many';
    if (owns) _setStatus('search', subject: (deal.subject ?? '').trim());
    try {
      final result = await ref
          .read(universalMatchRepositoryProvider)
          .createAndMatch(deal, trace: _traceFor(deal, categories: categories));
      // The canonical contract already ordered the rows (section by
      // section); only an older backend's rows are sorted here.
      final matches = result.contract != null
          ? [...result.matches]
          : ([...result.matches]..sort((a, b) => b.totalValueScore.compareTo(a.totalValueScore)));
      // Only real rows. With none, the chat says so (searched: true) --
      // never placeholder "Search online for …" cards.
      return AskodoxChatResults(
        dealId: result.dealId,
        matches: matches,
        sourceStatus: result.sourceStatus,
        searched: true,
        broadcastSent: result.broadcastSent,
        scopeMessage: result.scopeMessage,
        scopeMessageTe: result.scopeMessageTe,
        advice: result.advice,
        nextActions: result.nextActions,
        traceKey: result.traceKey,
        advisor: result.advisor,
        contract: result.contract,
      );
    } on DealNeedsDetailsException catch (error) {
      if (error.missingFields.isNotEmpty) {
        return AskodoxChatResults(missingFields: error.missingFields);
      }
      // 422 with nothing missing: the request could not be published, so
      // no search ran. Offer a retry rather than fake results.
      return const AskodoxChatResults(failed: true);
    } catch (error) {
      final signInRequired =
          error.toString().toLowerCase().contains('sign in');
      // Keep the real seller catalog useful for signed-out commerce searches
      // while universal backend matching is unavailable.
      final query = (_lastGoodProductQuery ?? deal.subject ?? '').trim();
      var local = const <UniversalMatch>[];
      if (deal.intent == DealIntent.buy && query.isNotEmpty) {
        local = await ref
            .read(askodoxRealProductMatchServiceProvider)
            .search(query);
      }
      return AskodoxChatResults(
        matches: local,
        failed: !signInRequired && local.isEmpty,
        signInRequired: signInRequired && local.isEmpty,
      );
    } finally {
      if (owns && mounted && _statusStep == 'search') setState(() => _statusStep = null);
    }
  }

  /// Re-runs the latest results for the new place -- only when that search
  /// was "near me" (it used the previous active place or none); a place the
  /// customer named in the request ("in Guntur") is kept.
  Future<void> _refreshResultsForPlace(BuyerSavedLocation before, BuyerSavedLocation after) async {
    final turn = _pinnedResultsTurn;
    final deal = turn == null ? null : _dealByTurn[turn];
    if (turn == null || deal == null || !mounted) return;
    final loc = deal.location;
    final usedActivePlace = (loc.latitude == null || loc.longitude == null)
        ? ((loc.label ?? '').trim().isEmpty || askodoxIsNearMePhrase(loc.label!)) // a typed place is the customer's own
        : !askodoxPlaceMoved(loc.latitude!, loc.longitude!, before.point.latitude, before.point.longitude);
    if (!usedActivePlace) return;
    final label = after.address.trim().isNotEmpty ? after.address.trim() : after.name.trim();
    final moved = deal.copyWith(
        location: DealLocation(
            label: label, latitude: after.point.latitude, longitude: after.point.longitude, radiusKm: loc.radiusKm));
    setState(() {
      _dealByTurn[turn] = moved;
      _resultsStaleFor = label;
    });
    if (_sending) return;
    setState(() => _sending = true);
    final results = await _findUniversalMatches(moved, status: false); // its own "refreshing" line shows
    if (!mounted) return;
    setState(() {
      _resultsByTurn[turn] = results;
      _resultsStaleFor = null;
      _sending = false;
      _turns.add(ConversationTurnRecord(
          text: _te ? '$label కోసం ఫలితాలు మార్చాను.' : askodoxSaid('Updated the results for {0}.', [label]), isUser: false));
    });
    _keepChat();
    _scrollBottom();
  }

  /// Set while results are being refreshed for a new place (old cards are
  /// marked, never shown as current).
  String? _resultsStaleFor;

  /// Result Board: the pinned deck the customer minimized to its pill (null
  /// = expanded). Fresh useful results always open the board again.
  int? _boardMinimizedFor;

  /// The shown results were for a DIFFERENT need than the one now being
  /// discussed (no search justified yet): not shown as if they matched.
  int? _resultsHiddenFor;

  /// The shown results were for EARLIER details of the same need (budget,
  /// brand, size... changed; the new search is not justified yet): dimmed and
  /// labelled, never presented as matches for the new details.
  int? _resultsOutdatedFor;

  /// What the options on screen were searched for (the brain decides from
  /// it whether a new detail needs a new search or the current options do).
  /// The options deck the AI is told about and a typed "order the second one" acts on (owner 2026-12-11, design
  /// ai-decides-actions §4.1 B): the latest deck on screen, never a retired or outdated one.
  AskodoxChatResults? _optionsDeck() {
    final latest = _latestResults();
    if (latest == null) return null;
    final outdated = _resultsOutdatedFor;
    if (outdated != null && identical(_resultsByTurn[outdated], latest)) return null;
    return latest;
  }

  /// The options in the order the person sees them (max 5): "the second one" means the second of these.
  List<UniversalMatch> _optionRows(AskodoxChatResults deck) => askodoxComparableRows(deck.matches).take(5).toList();

  /// The open order's shop (the request sent last), or null.
  String? _openOrderShop() {
    if (_orderByMatchKey.isEmpty) return null;
    final key = _orderByMatchKey.keys.last;
    for (final entry in _resultsByTurn.entries) {
      for (final match in entry.value.matches) {
        if (_matchKey(entry.value.dealId, match) == key) return match.title;
      }
    }
    return '';
  }

  /// What is on screen for the AI to decide with (design §4.1 B): how many options ASKODOX can act on, the options
  /// themselves and the open order. Sent FIRST in `searched_for`, also when no request is being collected.
  Map<String, Object?> _onScreenFacts() {
    final deck = _optionsDeck();
    final shop = _openOrderShop();
    if (deck == null && shop == null) return const {};
    return {
      if (deck != null) 'actionable': deck.local.length,
      if (deck != null)
        'options': [
          for (final (i, m) in _optionRows(deck).indexed)
            {
              'position': i + 1,
              'title': m.title,
              if (m.price != null) 'price': m.price,
              if (m.distanceKm != null) 'distance_km': double.parse(m.distanceKm!.toStringAsFixed(1)),
              if (m.ratingAverage != null) 'rating': m.ratingAverage,
              if (deck.local.contains(m)) 'can_order': true,
            },
        ],
      if (shop != null) 'open_order': {'shop': shop},
    };
  }

  Map<String, Object?>? _searchedFor() {
    final onScreen = _onScreenFacts();
    final pinned = _pinnedResultsTurn;
    final deal = pinned == null || _resultsHiddenFor == pinned ? null : _dealByTurn[pinned];
    if (deal == null) return onScreen.isEmpty ? null : onScreen;
    final fields = deal.dynamicFields;
    return {
      ...onScreen,
      'subject': deal.subject,
      // The customer's own wording of the need: a Telugu / Hindi follow-up is
      // compared with words in its own script, not only the English phrase.
      if ((fields['said_subject'] ?? '').toString().trim().isNotEmpty) 'said_subject': fields['said_subject'],
      if (fields['brain_facts'] is Map) 'facts': fields['brain_facts'],
      if (fields['budget_max'] != null) 'budget_max': fields['budget_max'],
      if (fields['brand'] != null) 'brand': fields['brand'],
      if (deal.size != null) 'size': deal.size,
      if (deal.location.label?.trim().isNotEmpty ?? false) 'location': deal.location.label,
      'options_shown': _resultsByTurn[pinned]?.matches.length ?? 0,
      // Where the shown options came from ("Meesho lo ivva" refines them).
      'sources': {
        for (final m in _resultsByTurn[pinned]?.matches ?? const <UniversalMatch>[])
          if ((m.sourceName ?? '').trim().isNotEmpty) m.sourceName!.trim(),
      }.take(8).toList(),
    };
  }

  /// What a search was for: the request's details, without bookkeeping.
  static String _requirementSignature(UniversalDeal deal) {
    const volatile = {'searched', 'said_subject', 'advisor_asked', 'requested_groups', 'aiCategory'};
    final fields = {
      for (final e in deal.dynamicFields.entries)
        if (!volatile.contains(e.key)) e.key: '${e.value}',
    };
    final keys = fields.keys.toList()..sort();
    return [
      (deal.subject ?? '').trim().toLowerCase(), deal.size ?? '', '${deal.price ?? ''}', '${deal.quantity ?? ''}',
      deal.location.label ?? '', for (final k in keys) '$k=${fields[k]}',
    ].join('|');
  }

  Future<void> _retryMatching(int turnIndex) async {
    final deal = _dealByTurn[turnIndex];
    if (deal == null || _sending) return;
    setState(() => _sending = true);
    final results = await _findUniversalMatches(deal);
    if (!mounted) return;
    setState(() {
      _resultsByTurn[turnIndex] = results;
      _sending = false;
    });
    unawaited(_saveSnapshot());
  }

  /// Sends one turn. Whatever happens inside (a network error, an AI
  /// timeout, a parse failure), the composer, mic and card actions are
  /// usable again afterwards -- a stuck "sending" state disabled the input
  /// and the keyboard on real phones.
  /// Send from the composer (button / keyboard). While recording, Send ends
  /// the recording and sends typed text + transcript + attachments together;
  /// while a recording is being transcribed, that flow sends the draft.
  Future<void> _sendFromComposer() async {
    if (_voicePhase == _VoicePhase.recording) {
      await _finishVoice(noSpeech: false);
      return;
    }
    if (_voicePhase == _VoicePhase.transcribing) return;
    askodoxTestLog('send', detail: {'input': 'typed', 'text': _controller.text});
    // Typed turn: text only, unless the user chose "Always speak replies"
    // in Profile (Replay speaks any reply).
    await _send(null, ref.read(askodoxVoiceModeProvider));
  }

  Future<void> _send([String? preset, bool speakResponse = false]) async {
    try {
      await _sendTurn(preset, speakResponse);
    } finally {
      if (mounted && _sending) setState(() => _sending = false);
    }
  }

  /// Photos + words asking for an edit: the edited picture comes back in the
  /// chat (POST /api/images/edit). No picture -> one honest reason, never a
  /// made-up image or a search.
  /// "Make picture" from the + sheet: the typed words become a new picture
  /// (no photo needed). Charged through AI Credits on the server.
  void _makePicture() {
    final typed = _controller.text.trim();
    if (typed.isEmpty) {
      final te = _te;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(te
            ? 'ముందు ఏ చిత్రం కావాలో టైప్ చేయండి, తర్వాత + లో "చిత్రం" నొక్కండి'
            : askodoxSaid('First type what picture you want, then tap "Make picture" in +'))));
      return;
    }
    unawaited(_imageStudioTurn(typed, const [], const [], ''));
  }

  Future<void> _imageStudioTurn(
    String typed,
    List<Uint8List> images,
    List<Map<String, String>> sentAttachments,
    String context,
  ) async {
    setState(() {
      _sending = true;
      _active = true;
      _turns.add(ConversationTurnRecord(text: typed, isUser: true, attachments: sentAttachments, context: context));
      _attachments
        ..clear()
        ..addAll(_keptAttachments);
      _keptAttachments = const [];
    });
    _controller.clear();
    _scrollBottom();
    askodoxTestLog('image_studio', detail: {'images': images.length});
    _setStatus('picture');
    final session = ref.read(authSessionProvider);
    final result = await ref.read(imageStudioServiceProvider).edit(
          prompt: typed,
          images: images,
          language: _lang,
          authToken: session.user == null ? null : session.tokenPlaceholder,
        );
    if (!mounted) return;
    final te = _te;
    final id = 'gen_${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      if (result.ok && result.bytes != null) _sentImages[id] = result.bytes!;
      _turns.add(ConversationTurnRecord(
        text: result.ok
            ? askodoxImageStudioDoneText(te)
            : askodoxImageStudioFailureText(result.code, te, dailyLimit: result.dailyLimit),
        isUser: false,
        attachments: result.ok ? [{'name': 'askodox-photo.png', 'kind': 'image', 'id': id}] : const [],
      ));
      _sending = false;
    });
    _scrollBottom();
    unawaited(_saveSnapshot());
  }

  /// Full-size view of a picture ASKODOX made, with Share.
  Future<void> _openStudioImage(Uint8List bytes, bool te) => showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          key: const ValueKey('askodoxStudioImageViewer'),
          insetPadding: const EdgeInsets.all(12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: InteractiveViewer(child: Image.memory(bytes, fit: BoxFit.contain))),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton.icon(
                key: const ValueKey('askodoxStudioImageShare'),
                onPressed: () => askodoxShareImage(bytes),
                icon: const Icon(Icons.share_rounded),
                label: Text(te ? 'షేర్' : askodoxSaid('Share')),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(te ? 'మూసేయి' : askodoxSaid('Close')),
              ),
            ]),
          ]),
        ),
      );

  /// One turn with NO net (Lite step 3): a money question the phone's own records can answer is answered here;
  /// anything else waits in [AskodoxHeldQuestions].
  Future<void> _offlineTurn(String typed, bool speakResponse, {required bool clearComposer}) async {
    final lang = _lang;
    final ask = askodoxOfflineAsk(typed);
    String reply;
    if (ask != null) {
      List<Map<String, Object?>> events;
      try {
        events = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
      } catch (_) {
        events = const [];
      }
      reply = askodoxOfflineAnswer(ask, events, DateTime.now(), lang);
    } else {
      final waiting = await AskodoxHeldQuestions.instance.add(typed);
      reply = askodoxOfflineKeptText(lang, waiting);
    }
    if (!mounted) return;
    askodoxTestLog('offline_turn', detail: {'answered': ask != null});
    setState(() {
      _active = true;
      _turns.add(ConversationTurnRecord(text: typed, isUser: true));
      _turns.add(ConversationTurnRecord(text: reply, isUser: false));
    });
    if (clearComposer) _controller.clear();
    _scrollBottom();
    unawaited(_saveSnapshot());
    // The phone's own voice: the server voice needs the net.
    if (speakResponse) unawaited(_speakReply(reply, userText: typed, deviceOnly: true));
    // The net may be back already (the watcher looks every 5 s): look now, so a kept question does not wait.
    unawaited(AskodoxNetQuality.instance.check());
  }

  void _onNetChanged() {
    if (AskodoxNetQuality.instance.state.value != AskodoxNet.offline) unawaited(_askHeldQuestions());
  }

  bool _askingHeld = false;

  /// The net is back: every kept question is asked in order, as if the person had just sent it.
  Future<void> _askHeldQuestions() async {
    if (_askingHeld || !mounted) return;
    _askingHeld = true;
    try {
      final List<AskodoxHeldQuestion> held;
      try {
        held = await AskodoxHeldQuestions.instance.load();
      } catch (_) {
        return;
      }
      var answered = 0;
      for (final q in held) {
        // Something else is being answered: wait for it (never two turns at once).
        for (var i = 0; i < 120 && mounted && (_sending || _analyzingAttachments); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (!mounted || AskodoxNetQuality.instance.state.value == AskodoxNet.offline) return;
        final before = _turns.length;
        await _send(q.text);
        if (!mounted) return;
        // No reply and the net is gone again: the question stays for the next time.
        if (_turns.length <= before + 1 && AskodoxNetQuality.instance.state.value == AskodoxNet.offline) return;
        await AskodoxHeldQuestions.instance.remove(q);
        answered++;
      }
      // The person is not looking at the app: a notification says the answer is here.
      if (answered > 0 && mounted && WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        final te = _te;
        unawaited(ref.read(askodoxDeviceNotificationsProvider).show(
              id: 0x0ff1a57,
              title: te ? 'ASKODOX · జవాబు వచ్చింది' : askodoxSaid('ASKODOX · your answer is here'),
              body: te
                  ? 'నెట్ లేనప్పుడు అడిగిన ${answered > 1 ? '$answered ప్రశ్నలకు' : 'ప్రశ్నకు'} జవాబు సిద్ధం'
                  : askodoxSaid('The answer to {0} you asked without internet is ready', [answered > 1 ? askodoxSaid('the {0} questions', [answered]) : askodoxSaid('the question')]),
              route: '/',
            ));
      }
    } finally {
      _askingHeld = false;
    }
  }

  Future<void> _sendTurn([String? preset, bool speakResponse = false]) async {
    final attachments = List<ChatAttachment>.of(_attachments);
    final typed = (preset ?? _controller.text).trim();
    if (_sending || _analyzingAttachments || (typed.isEmpty && attachments.isEmpty)) {
      return;
    }
    _usedThisRun = true;
    // Owner 2026-12-04: a shop video sent here is kept in memory so the menu page the reply opens ("ఇవన్నీ అమ్మాలి")
    // reads the SAME video (`/my-shop/catalog-video`) without picking it again.
    for (final a in attachments.where((a) => a.isVideo).take(1)) {
      ref.read(askodoxCatalogVideoProvider.notifier).state =
          AskodoxCatalogVideo(bytes: a.bytes, mimeType: a.mimeType, at: DateTime.now());
    }
    // Owner 2026-12-11: a photo sent here (a bill, a packet, a returned bill) is kept in memory so "do it with the
    // camera" (`/my-shop/camera-work`) reads the SAME photo when the reply opens it.
    final sentPhotos = attachments.where((a) => a.isImage).take(4).toList();
    if (sentPhotos.isNotEmpty) {
      ref.read(askodoxCameraWorkPhotoProvider.notifier).state = AskodoxCameraWorkPhoto(
          bytes: sentPhotos.first.bytes, mimeType: sentPhotos.first.mimeType, at: DateTime.now(),
          more: [for (final a in sentPhotos.skip(1)) (bytes: a.bytes, mimeType: a.mimeType)]);
    }
    // The running-order chips above the chat follow what is happening (a new order, a finished one).
    if (askodoxLiveOrderChip) unawaited(ref.read(askodoxLiveOrdersProvider.notifier).refresh());
    // Owner 2026-11-19: EVERY reply is text + voice (typed turns too); the Mute button is the only way off.
    if (!askodoxReplyFollowsInput) speakResponse = speakResponse || (askodoxSpeakTypedReplies && !_speechMuted);
    // Owner 2026-11-23 (Lite step 3): NO net -> the phone answers what its own payment records know; any other
    // question is kept and asked by itself when the net is back (never lost, never a guessed answer).
    if (attachments.isEmpty && typed.isNotEmpty && AskodoxNetQuality.instance.state.value == AskodoxNet.offline) {
      await _offlineTurn(typed, speakResponse, clearComposer: preset == null);
      return;
    }
    var text = typed;
    _companionError = false;
    if (!speakResponse) unawaited(_stopSpeaking());
    // Automatic language: follow the language the customer is actually
    // writing in. Attachments (and an empty caption) inherit it.
    if (typed.isNotEmpty && (preset == null || speakResponse)) {
      await ref.read(askodoxConversationLanguageProvider.notifier).observe(typed);
    }

    // Owner 2026-12-11 (design ai-decides-actions §4.1 A): before the AI only the allowed list runs -- the answer to
    // ASKODOX's OWN open card or question, and the shop's free core. Every other card waits for the AI's choice.
    _turnAiDecided = false;
    // A bare yes / change / no answers the open confirm row (the shop cart's "send it?" first).
    if (attachments.isEmpty && typed.isNotEmpty) {
      final bare = _openCardHears(typed) ?? askodoxBareConfirmAnswer(typed);
      if (bare != null && await _answerOpenConfirm(bare, typed, speakResponse, clearComposer: preset == null)) return;
    }

    // Money not in (owner 2026-12-24): "yes" / "gave 500, rest on credit" answers that card's own question, nothing else.
    // Its line is never spoken: the customer may be standing there.
    if (attachments.isEmpty && typed.isNotEmpty) {
      final onUnpaid = AskodoxUnpaid.hear(typed, te: _te, chatOpen: _active);
      if (onUnpaid != null) {
        setState(() => _sending = true);
        if (preset == null) _controller.clear();
        final reply = await onUnpaid;
        if (!mounted) return;
        _addCardTurns(typed, reply);
        await _finishCardTurn(reply, typed, false);
        return;
      }
    }

    // A shop's menu is open in the chat with a cart being filled: "ఇంకో బిర్యానీ" / "one cool drink too" changes THAT
    // cart (owner 2026-11-17: the whole order happens in the chat). Anything else goes on to the normal assistant.
    final shopCart = ref.read(askodoxChatShopCartProvider);
    if (shopCart != null && attachments.isEmpty && typed.isNotEmpty) {
      final heard = await shopCart.hear(typed);
      if (heard != null && mounted) {
        setState(() {
          _active = true;
          _turns.add(ConversationTurnRecord(text: typed, isUser: true));
          _turns.add(ConversationTurnRecord(text: heard, isUser: false));
          // "అంతే" -> the cart asks "send it?": a bare yes / change / no next answers it (owner 2026-12-11).
          _cartAskTurn = ref.read(askodoxChatShopCartProvider)?.confirmOpen == true ? _turns.length - 1 : null;
        });
        if (preset == null) _controller.clear();
        _scrollBottom();
        return;
      }
    }

    // The bill open in the chat (owner 2026-12-23: a whole order in 10-20 seconds): "UPI" / "one more tea" / "cancel".
    if (attachments.isEmpty && typed.isNotEmpty) {
      final onBill = AskodoxOpenBill.hear(typed);
      if (onBill != null) {
        if (preset == null) _controller.clear();
        _addCardTurns(typed, onBill);
        await _finishCardTurn(onBill, typed, false); // the bill's own voice says the money
        return;
      }
      // The person's own order in the chat asks how they pay / whether it came: "cash", "UPI", "I paid", "I got it".
      final onOrder = AskodoxOpenOrder.hear(typed);
      if (onOrder != null) {
        setState(() => _sending = true);
        if (preset == null) _controller.clear();
        final reply = await onOrder;
        if (!mounted) return;
        _addCardTurns(typed, reply);
        await _finishCardTurn(reply, typed, speakResponse);
        return;
      }
    }

    // "2 కాఫీ 3 టీ బిల్ వేయి" with every word one of this shop's own items: the bill card at once, no AI wait (the
    // shop's free core). Any doubt -> the AI reads it below. On BOTH sides and in whichever of the person's shops sells
    // these items (phone test 2026-12-24: said on the Me side, the old page came and asked which of two shops).
    // On the seller side "2 coffee, 3 tea" alone is a sale too (phone test 2026-12-24), but never while ASKODOX's own
    // question is open: "tea 15" may be the answer to it.
    // Also when an example follows the question; a sum's own "save it?" is not another question (owner 2026-12-29).
    final asked = _turns.isNotEmpty && !_turns.last.isUser && !_calcByTurn.containsKey(_turns.length - 1) &&
        !(_calcPending && _calcAskTurn == _turns.length - 1) && askodoxAsksBack(_turns.last.text);
    // The app's own one-line question ("which items, what rates?") is open: "tea 15" answers it, so no word rule takes it.
    _askedJob = askodoxWorkNow.asked;
    askodoxWorkNow.open = _yesWaits;
    _talkIsIn(_placeNow);
    if (attachments.isEmpty && typed.isNotEmpty && _askedJob.isEmpty && ref.read(authSessionProvider).user != null &&
        askodoxMayBeBill(typed, counted: ref.read(askodoxSellerModeProvider) && !asked)) {
      setState(() => _sending = true);
      final spec = await _shopIsTalked() ? null : await _clearBill(typed);
      if (!mounted) return;
      if (spec != null) {
        final line = askodoxSkillCardLine('shop_new_bill', te: _te);
        if (preset == null) _controller.clear();
        _followPlace(_turns.length, seller: true, shop: '${spec.business['id']}');
        _addCardTurns(typed, line, (i) => _skillCardByTurn[i] = spec);
        await _finishCardTurn(line, typed, false);
        return;
      }
      setState(() => _sending = false);
    }

    // A shop's own staff billing by item NUMBERS ("బిల్ 1 2, 3 1", owner 2026-11-19): the bill is made right here from
    // the shop's own numbered items -- no AI call, no guessed items, no name questions. Not a seller / not a number
    // bill -> the server says "no card" and the chat carries on below.
    if (attachments.isEmpty && typed.isNotEmpty && _askedJob.isEmpty && askodoxLooksLikeNumberBill(typed) &&
        ref.read(authSessionProvider).user != null) {
      setState(() => _sending = true);
      AskodoxJson? bill;
      try {
        bill = await _shopIsTalked() ? null : await ref.read(askodoxPosRepositoryProvider).chatBill(typed, te: _te);
      } catch (_) {
        bill = null;
      }
      if (!mounted) return;
      final card = bill?['card'];
      final billReply = '${bill?['reply'] ?? ''}';
      if (card is Map) {
        final billCard = Map<String, Object?>.from(card);
        setState(() {
          _active = true;
          _turns.add(ConversationTurnRecord(text: typed, isUser: true));
          _turns.add(ConversationTurnRecord(text: billReply, isUser: false));
          _chatBillByTurn[_turns.length - 1] = billCard;
          _sending = false;
        });
        if (preset == null) _controller.clear();
        _scrollBottom();
        if (speakResponse) unawaited(_speakReply(billReply, userText: typed));
        unawaited(_saveSnapshot());
        return;
      }
      setState(() => _sending = false);
    }

    // The fare card asked for the place / distance (A2): the answer goes back to that card.
    if (attachments.isEmpty && typed.isNotEmpty && _farePending && askodoxLooksLikeFare(typed, pending: true)) {
      setState(() => _sending = true);
      final fareReply = await _cardFare(typed, user: typed);
      if (!mounted) return;
      if (fareReply != null) {
        if (preset == null) _controller.clear();
        await _finishCardTurn(fareReply, typed, speakResponse);
        return;
      }
      setState(() => _sending = false);
    }

    // A spoken sum or bill by anyone (owner 2026-11-30): "310, 410, 513 ఎంత?" -> the answer AND the bill, saved in the
    // person's name; only the one missing rate is asked. Ordinary talk -> no card, the chat carries on below.
    if (attachments.isEmpty && typed.isNotEmpty && _askedJob.isEmpty && ref.read(authSessionProvider).user != null &&
        askodoxLooksLikeCalc(typed, pending: _calcPending)) {
      setState(() => _sending = true);
      AskodoxJson? calc;
      try {
        calc = await ref.read(askodoxPosRepositoryProvider).calcBill(typed, te: _te, asked: asked);
      } catch (_) {
        calc = null;
      }
      if (!mounted) return;
      final calcReply = '${calc?['reply'] ?? ''}';
      if (calcReply.isNotEmpty) {
        final card = calc?['card'];
        setState(() {
          _active = true;
          _calcPending = calc?['pending'] == true;
          _turns.add(ConversationTurnRecord(text: typed, isUser: true));
          _turns.add(ConversationTurnRecord(text: calcReply, isUser: false));
          _calcAskTurn = _calcPending ? _turns.length - 1 : null;
          if (card is Map) _calcByTurn[_turns.length - 1] = Map<String, Object?>.from(card);
          _sending = false;
        });
        if (preset == null) _controller.clear();
        _scrollBottom();
        if (speakResponse) unawaited(_speakReply(calcReply, userText: typed));
        unawaited(_saveSnapshot());
        return;
      }
      setState(() => _sending = false);
    }

    // The side kept on the phone can come back before this page listens for changes (demo test 2026-12-23: the app
    // opened on the seller side and told the brain "buyer", so no shop card could open). Read it for every question.
    askodoxSellerMode = ref.read(askodoxSellerModeProvider);
    // A person who runs a business (seller side, free core): "ఈ రోజు ఎంత అమ్మాం?" / "చికెన్ 65 ఆఫ్ చెయ్యి" (owner
    // 2026-11-18) -- the answer appears in the chat, a page opens, or ONE change waits for ✓. Anything else -> the AI.
    if (attachments.isEmpty && typed.isNotEmpty && _askedJob.isEmpty && askodoxSellerMode && askodoxLooksLikeBusinessTalk(typed)) {
      setState(() => _sending = true);
      final bizReply = await _cardBusiness(typed, user: typed, clearComposer: preset == null);
      if (!mounted) return;
      if (bizReply != null) {
        await _finishCardTurn('', typed, false);
        return;
      }
      setState(() => _sending = false);
    }

    var attachmentContext = '';
    final sentAttachments = <Map<String, String>>[];
    // What the photo / video analysis read: a sell listing draft is made from it only when the AI chose
    // `sell_listing` (or, AI silent, the old "sell this" words).
    Map<String, Object?>? mediaImage;
    Map<String, Object?>? mediaVideo;
    if (attachments.isNotEmpty) {
      // The ACTUAL bytes go to the backend (image / video / document
      // processor by MIME type); the facts it returns join the request.
      final job = ++_attachmentJob;
      setState(() => _analyzingAttachments = true);
      final facts = <String>[];
      Map<String, Object?>? imageAnalysis;
      Map<String, Object?>? videoAnalysis;
      var lowConfidence = false;
      // Photos the customer may want edited, and whether the photo analysis
      // (from their own words) says they asked for a picture.
      final studioImages = <Uint8List>[];
      var wantsImage = false;
      // Each attachment is analysed on its own: one failure never discards
      // the others. Failed ones stay in the composer for a retry.
      final failed = <ChatAttachment>[];
      ChatAttachmentException? firstError;
      for (final attachment in attachments) {
        if (mounted) {
          setState(() => _analyzingKind = attachment.isImage ? 'photo' : (attachment.isVideo ? 'video' : 'file'));
        }
        try {
          final result = await ref.read(chatAttachmentServiceProvider).analyze(
                attachment,
                userText: typed,
                language: _lang,
              );
          if (job != _attachmentJob || !mounted) return; // cancelled
          facts.add(attachments.length > 1 ? '${attachment.name}: ${result.facts}' : result.facts);
          final study = result.videoStudy;
          if (attachment.isImage) _sentImages[result.id] = attachment.bytes;
          if (attachment.isImage) studioImages.add(attachment.bytes);
          if (attachment.isImage && askodoxAnalysisWantsImage(result.analysis)) wantsImage = true;
          sentAttachments.add({
            'name': attachment.name, 'kind': result.kind, 'id': result.id,
            // A short upload ASKODOX studied: open its grounded Q&A.
            if (study != null && study['status'] == 'ready' && study['ref'] != null) 'study_ref': '${study['ref']}',
            if (study != null && study['status'] != 'ready' && '${study['message'] ?? ''}'.isNotEmpty)
              'study_note': '${study['message']}',
          });
          lowConfidence = lowConfidence || result.lowConfidence;
          if (result.kind == 'image') imageAnalysis ??= result.analysis;
          if (result.kind == 'video') videoAnalysis ??= result.analysis;
        } on ChatAttachmentException catch (error) {
          if (job != _attachmentJob || !mounted) return;
          debugPrint('ASKODOX attachment analysis failed: ${error.diagnostic}');
          failed.add(attachment);
          firstError ??= error;
        }
      }
      if (!mounted) return;
      if (facts.isEmpty) {
        final error = firstError!;
        setState(() {
          _analyzingAttachments = false;
          _companionError = true;
        });
        _attachmentNotice(
          switch (error.code) {
            'unsupported' => 'attach_unsupported',
            'too_large' => error.kind == 'video' ? 'attach_video_too_large' : 'attach_too_large',
            'unavailable' => 'attach_unavailable',
            'not_understood' => 'attach_not_understood',
            _ => 'attach_failed',
          },
          retry: error.retryable ? () => _send(preset, speakResponse) : null,
          diagnostic: error.diagnostic,
        );
        return;
      }
      setState(() => _analyzingAttachments = false);
      _keptAttachments = failed;
      if (failed.isNotEmpty) _attachmentNotice('attach_partial', diagnostic: firstError?.diagnostic);
      attachmentContext = 'Attachment facts: ${facts.join('\n')}';
      if (typed.isNotEmpty && wantsImage && studioImages.isNotEmpty) {
        await _imageStudioTurn(typed, studioImages, sentAttachments, attachmentContext);
        return;
      }
      mediaImage = imageAnalysis;
      mediaVideo = videoAnalysis;
      // Attachment intent first: sent to be understood (no words, or "what is
      // this?") -> explain + ask what to do; never a search, sellers, online
      // cards or referral prompts.
      if (!askodoxAttachmentWantsAction(typed)) {
        _pendingAiContext = askodoxAttachmentGuidance(
            lowConfidence: lowConfidence, failed: [for (final f in failed) f.name], said: typed.isNotEmpty);
        _pendingDiscussOnly = true;
        ref.read(selfHealReporterProvider).report('attachment_intent_mismatch',
            turnKind: sentAttachments.isEmpty ? '' : sentAttachments.first['kind'] ?? '', language: _lang);
      } else if (lowConfidence) {
        _pendingAiContext = askodoxAttachmentGuidance(lowConfidence: true, said: typed.isNotEmpty);
      }
      text = askodoxAttachmentRequest(typed.isEmpty ? askodoxAttachmentOnlyAsk : typed, facts.join('\n'));
    }

    setState(() {
      _sending = true;
      _active = true;
      _actionConfirmed = false;
      _listingBanner = null;
      _listingBannerIsError = false;
      _listingNeedsSignIn = false;
      _turns.add(ConversationTurnRecord(
        text: typed,
        isUser: true,
        attachments: sentAttachments,
        context: attachmentContext,
      ));
      _attachments
        ..clear()
        ..addAll(_keptAttachments);
      _keptAttachments = const [];
    });
    _controller.clear();
    _scrollBottom();

    final history = _turns
        .take(_turns.length - 1)
        .map((turn) => InAppAssistantTurn(
              role: turn.isUser ? 'user' : 'assistant',
              text: turn.reasoningText,
            ))
        .toList(growable: false);

    // Resolve the saved/default location before asking the AI so it can be
    // told a location is already known and should not be asked for again.
    final locationState = ref.read(locationControllerProvider);
    final selectedLocation = locationState.defaultLocation;
    // Never match against an old place silently: say it once per stale spell.
    if (locationState.stale && selectedLocation != null && !_staleLocationNoticeShown && mounted) {
      _staleLocationNoticeShown = true;
      ref.read(selfHealReporterProvider).report('stale_state', turnKind: 'location', language: _lang);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        key: const ValueKey('askodoxStaleLocationNotice'),
        content: Text('${locationState.message ?? 'Using your last detected place.'} '
            '(${locationState.headerLocation ?? selectedLocation.name})'),
      ));
    } else if (!locationState.stale) {
      _staleLocationNoticeShown = false;
    }
    final knownLocationLabel = selectedLocation == null
        ? null
        : (selectedLocation.address.trim().isNotEmpty
            ? selectedLocation.address.trim()
            : selectedLocation.name.trim());

    final userTurnIndex = _turns.length - 1;

    // Customer Care is AI-first (owner 2026-11-15, pani D): the assistant answers from what it knows about the app;
    // no search, no staff chat. "Send to ASKODOX team" comes only if it is still not solved.
    if (_pendingAiContext == null && attachments.isEmpty &&
        (askodoxWantsCustomerCare(typed) || (_issueTurns > 0 && askodoxLooksLikeIssue(typed)))) {
      _pendingAiContext = askodoxAppCareGuidance();
      _pendingDiscussOnly = true;
    }

    // "Was money cut from my bank / did the payment come?" -> answered from THIS phone's own payment records
    // (owner 2026-11-19), not from a guess; no search.
    if (_pendingAiContext == null && attachments.isEmpty && askodoxAsksOwnMoney(typed)) {
      try {
        final events = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
        _pendingAiContext = askodoxMoneyFactsGuidance(events);
        _pendingMoneyEvents = events;
        _pendingDiscussOnly = true;
      } catch (_) {
        // no records readable: the normal answer still says it cannot see the bank
      }
    }

    // A question about the video attached here -> its grounded study
    // (seen / said in the video, with timestamps), never ID-47 deal text.
    final attachedStudy = sentAttachments
        .map((a) => a['study_ref'])
        .firstWhere((r) => r != null && r.isNotEmpty, orElse: () => null);
    if (attachedStudy != null) _videoStudyRef = attachedStudy;
    final videoRef = _videoStudyRef;
    if (videoRef != null && askodoxAsksAboutVideo(typed, justAttached: attachedStudy != null || _videoFocus)) {
      await _answerFromVideo(videoRef, typed, speakResponse);
      return;
    }
    if (attachedStudy == null && typed.isNotEmpty && videoRef != null &&
        !askodoxAsksAboutVideo(typed, justAttached: _videoFocus)) {
      // The customer moved on (a new need / buy it nearby): normal flow.
      _videoStudyRef = null;
      _videoFocus = false;
    }

    // The listing draft waiting for its price (A2): only while ASKODOX's last message is the draft's own question.
    if (_pendingDraft != null && _draftAskTurn != null && _draftAskTurn == userTurnIndex - 1) {
      final draftReply = await _reviewDraft(text);
      if (!mounted) return;
      await _finishCardTurn(draftReply, text, speakResponse);
      return;
    }
    // The ready-made catalogue ASKODOX just offered (A2): "all" / "yes" / "no" / a category name answers it.
    if (_catalogue != null && _catalogueAskTurn != null && _catalogueAskTurn == userTurnIndex - 1) {
      final catalogueReply = await _catalogueAnswer(text);
      if (!mounted) return;
      if (catalogueReply != null) {
        await _finishCardTurn(catalogueReply, text, speakResponse);
        return;
      }
    }

    final explicitContext = _pendingAiContext;
    final pendingDiscussOnly = _pendingDiscussOnly;
    final moneyEvents = _pendingMoneyEvents;
    _pendingMoneyEvents = null;
    _pendingAiContext = null;
    _pendingDiscussOnly = false;

    // The answer to a pending clarification (ASKODOX's own question) refines the need, then the normal flow
    // continues (questions → matching).
    final pendingClarification = _pendingClarification;
    AskodoxClarificationOption? clarified;
    if (pendingClarification != null && !pendingDiscussOnly) {
      clarified = askodoxResolveClarification(pendingClarification, text);
      _pendingClarification = null;
      if (clarified != null) _clarifiedKeys.add(pendingClarification.key);
    }
    // The options on screen go to the AI in `searched_for` (owner 2026-12-11, design §4.1 B), never as words
    // added to the person's message.
    final aiMessage = askodoxAiMessage(text, explicitContext);

    // First-line support: count problem messages (Customer Care's input; an offer only when the AI is silent).
    final support = askodoxAssessSupport(text, previousIssueTurns: _issueTurns);
    if (askodoxLooksLikeIssue(text)) {
      _issueTurns++;
    } else if (AskodoxHomeRequestRouting.isTransactional(text)) {
      _issueTurns = 0; // back to normal commerce: the problem is behind us
    }
    final relayIssueTurns = _issueTurns - 1;
    final openOrderId = _orderByMatchKey.isEmpty ? null : _orderByMatchKey.values.last;

    // Every turn passes the Conversation Decision Brain BEFORE any search:
    // it reads the whole conversation and says whether a search is justified
    // now (see search_readiness.dart).
    // A long answer (how-to guide / advice) appears while it is written (owner 2026-11-10:
    // feels like 2-3 s); the decision that comes back is still the real answer.
    _streamingScrolledAt = 0;
    // Lite mode (slow net, owner 2026-11-23, choice A): the text comes at once, the voice after it has downloaded.
    unawaited(AskodoxNetQuality.instance.check());
    _streamSpeaks = speakResponse && !_speechMuted && !AskodoxNetQuality.instance.lite;
    _earlyAudioAsked = false;
    _earlyAudio.clear();
    _liveReset(userText: text);
    askodoxTalkBrief = _talkMode;
    askodoxWorkNow
      ..agent = ref.read(askodoxAgentProvider)
      ..shop = _workShop()
      ..whose = _talkHeld ? 'held' : _whoseAsked ? 'asked' : '';
    final decision = await ref.read(askodoxAssistantServiceProvider).decideStreaming(
      message: aiMessage,
      locale: _lang,
      history: history,
      location: _saysNearMe(text) ? knownLocationLabel : (_requestedPlace?.label ?? knownLocationLabel),
      searchedFor: _searchedFor(),
      adviceGiven: _adviceLedger,
      authToken: ref.read(authSessionProvider).user == null ? null : ref.read(authSessionProvider).tokenPlaceholder,
      onText: _showStreamingReply,
      onTextDone: _liveOnTextDone,
      onHold: _liveOnHold,
      onStage: _onServerStage,
    );
    askodoxWorkNow.ask(''); // answered: a card that still needs words asks again by itself
    if (mounted && _streamingReply != null) setState(() => _streamingReply = null);
    // The server's steps end with its answer.
    if (mounted && _serverSteps.contains(_statusStep)) setState(() => _statusStep = null);
    final aiUsable = decision?.usable == true;
    _whoseAsked = aiUsable && decision!.action == 'ask_side';
    if (aiUsable && decision!.checkId.isNotEmpty) unawaited(_putRightLater(decision.checkId, text, speakResponse));
    askodoxTestLog('reply', detail: {
      'usable': aiUsable,
      'search_ready': decision?.searchReady,
      'asks_next': decision?.nextQuestion != null,
      'mode': decision?.mode,
      'action': decision?.action,
      'grounding_verified': decision?.groundingVerified,
      'grounding_mode': decision?.groundingMode,
      'honesty': decision?.honesty ?? const <String>[],
      'reply': decision?.reply,
    });
    // One-time advice memory: keep the ledger the brain returned so a
    // concern already explained is not repeated (an older backend returns
    // none -- keep what we have).
    if (aiUsable && decision!.adviceLedger != null) _adviceLedger = decision.adviceLedger!;
    // The server says which language it heard and answered in: the chat follows it from this answer on.
    if (decision != null && decision.replyLanguage.isNotEmpty) {
      _heardByTurn[userTurnIndex] = decision.replyLanguage;
      unawaited(ref.read(askodoxConversationLanguageProvider.notifier).heard(decision.replyLanguage));
    }
    // "Put the whole app in Telugu", or their yes to it: the buttons and pages change now, no page is opened for it.
    if (decision != null) askodoxSetScreensLanguage(ref.read(appSettingsProvider.notifier), decision.appLanguage);
    // "Say the payments in Hindi": the voice itself changes, now.
    if (decision != null && decision.paymentVoice.isNotEmpty) {
      unawaited(askodoxSayPaymentsIn(decision.paymentVoice, ref.read(askodoxPaymentAlertsBridgeProvider), shop: decision.paymentVoiceShop,
          baseUrl: ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '', token: ref.read(authSessionProvider).tokenPlaceholder ?? ''));
    }
    _pendingCard = aiUsable ? decision!.card : null;
    _pendingCardReply = aiUsable ? decision!.reply.trim() : '';
    if (decision?.intelligence case final intel?) _intelByTurn[userTurnIndex] = intel;
    if (aiUsable) {
      final side = askodoxPlaceOnTop
          ? askodoxSideOfAnswer(
              seller: ref.read(askodoxSellerModeProvider),
              switchMode: decision!.switchMode,
              chatCard: decision.chatCard,
              skill: '${decision.entities['skill'] ?? ''}')
          : switch (decision!.switchMode) { 'seller' => true, 'buyer' => false, _ => null };
      for (final paper in decision.keep.map(askodoxVaultOfChat).nonNulls) {
        await ref.read(askodoxVaultProvider.notifier).save(paper); // their yes in the chat: kept on this phone only
      }
      if (side != null || decision.switchShop.isNotEmpty) {
        _followPlace(userTurnIndex, seller: side ?? true, shop: side == false ? '' : decision.switchShop);
      }
    }
    // A screen hidden in this release phase gets no button (the server is told too: "phase1_only").
    // A card the AI chose wins over a page on the same turn (design §2.3).
    // The AI named a shop page whose work has a card: the seller gets the card in the chat, not the old page.
    // On both sides: the job is the same whichever side the person stands on (phone test 2026-12-24).
    final actionCard = aiUsable && askodoxSkillCardsOn && askodoxAutoOpenAppActions &&
        decision!.chatCard.isEmpty && decision.shopMenu == null && !decision.transactional &&
        !(decision.appAction?.stay ?? false) && askodoxSkillCardKeys.contains(decision.appAction?.key);
    if (aiUsable && decision!.appAction != null && decision.chatCard.isEmpty &&
        askodoxRouteShownNow(decision.appAction!.route)) {
      _appActionByTurn[userTurnIndex] = decision.appAction!;
      // Owner 2026-12-10: "CC camera" opened the Creator Camera page while CCTV results were coming. A turn that
      // also searches never jumps to a page by itself -- the page stays as a button under the answer.
      if (askodoxAutoOpenAppActions && !actionCard && !decision.appAction!.stay && decision.appAction!.key != 'shop_purchase_bill' &&
          decision.appAction!.key != 'wrong_payment' && // its steps are the answer; the page stays one tap away
          decision.shopMenu == null && !decision.transactional &&
          !(decision.appAction!.key == 'order_shop' && askodoxAsksVisual(text))) {
        final target = askodoxAppActionRoute(decision.appAction!.route, text);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) context.push(target);
        });
      }
    }
    // A poster / photo / design ask is never a shop order (owner 2026-12-03), even from an older server.
    final asksVisual = askodoxAsksVisual(text);
    if (asksVisual) {
      _appActionByTurn.removeWhere((k, v) => k == userTurnIndex && v.key == 'order_shop');
    }
    if (aiUsable && decision!.shopMenu != null && !asksVisual && askodoxRouteShownNow('/order-desk')) {
      _shopMenuByTurn[userTurnIndex] = decision.shopMenu!;
      // Owner 2026-11-18: the shop's menu is the answer -- earlier search cards fold into the pill (tap restores).
      if (_pinnedResultsTurn case final pinned?) _boardMinimizedFor = pinned;
    }
    final chips = aiUsable ? askodoxSuggestionChips(decision!.suggestions) : const <String>[];
    if (chips.isNotEmpty) _suggestionsByTurn[userTurnIndex] = chips;
    final madeBills = aiUsable ? askodoxPosList(decision!.entities['made_bills']) : const <AskodoxJson>[];
    if (madeBills.isNotEmpty) _madeBillsByTurn[userTurnIndex] = madeBills;
    // A bill was just made by talk, on this phone: where the shop stands is learned from it (owner 2026-12-27).
    unawaited(ref.read(askodoxShopPlaceTakerProvider).worked('${decision?.entities['billed_shop'] ?? ''}'));
    askodoxListsAfterTalk(ref.read(askodoxPosRepositoryProvider), decision?.action);
    // APK 1305: the deterministic conversation-relation layer (backend)
    // classifies this turn against the ACTIVE need. A replaced subject or a
    // genuine new topic retires the previous active result deck NOW: those
    // cards belong to a different need and must not stay pinned over the new
    // request. Same-topic refinements keep the deck untouched.
    final relationNewTopic = decision != null &&
        (decision.subjectChanged || decision.conversationRelation == 'new_topic');
    if (relationNewTopic) {
      final pinned = _pinnedResultsTurn;
      if (pinned != null) {
        _resultsHiddenFor = pinned;
        _resultsOutdatedFor = null;
        _resultsStaleFor = null;
        _boardMinimizedFor = null;
        _focusedMatch = null; // the selected option belonged to the old need
      }
    }
    // A safety or out-of-credits line (crisis help, recharge): it IS the answer; nothing acts on it.
    if (decision != null && decision.isSafetyReply) {
      _turnAiDecided = true;
      await _replyAndSave(decision.reply.trim(), speakResponse, text);
      return;
    }
    // Owner 2026-12-11 (design ai-decides-actions §4.1 C / D): the AI answered -> only its own choices act (a card,
    // an option to order, a question about the options). The AI is silent -> the old word rules answer, as before.
    _turnAiDecided = aiUsable;
    var discussOnly = pendingDiscussOnly;
    var wantsHuman = false;
    final latestResults = _latestResults();
    ({String orderId, String text, String shop})? relayOffer;
    UniversalMatch? directionsTo;
    if (aiUsable) {
      // C1: the in-chat card the AI chose. No card from its endpoint -> the AI's answer stays (no word fallback).
      final chosenCard = decision!.chatCard;
      // The AI only answered (or opened the orders list) while every word is a counted item of the person's own shop:
      // the bill card, never a "noted" with nothing under it (phone test 2026-12-24).
      if (attachments.isEmpty && !decision.transactional && decision.shopMenu == null &&
          (chosenCard.isEmpty || '${decision.entities['skill'] ?? ''}' == 'shop_orders') &&
          (ref.read(askodoxSellerModeProvider) || !decision.reply.trimRight().endsWith('?')) &&
          _askedJob.isEmpty && askodoxMayBeBill(typed, counted: true)) {
        final spec = await _clearBill(typed);
        if (!mounted) return;
        if (spec != null) {
          _appActionByTurn.remove(userTurnIndex);
          final line = askodoxSkillCardLine('shop_new_bill', te: _te);
          _addCardTurns(null, line, (i) => _skillCardByTurn[i] = spec);
          await _finishCardTurn(line, text, speakResponse);
          return;
        }
      }
      if (chosenCard.isNotEmpty) {
        final cardReply = await _aiCardTurn(chosenCard, decision, typed: typed, text: text,
            speakResponse: speakResponse, mediaImage: mediaImage, mediaVideo: mediaVideo);
        if (!mounted) return;
        if (cardReply != null) {
          await _finishCardTurn(cardReply, text, speakResponse);
          return;
        }
        if (chosenCard == 'message_seller' && openOrderId != null) {
          discussOnly = true;
          relayOffer = (orderId: openOrderId, text: text, shop: _openOrderShop() ?? '');
        }
      }
      // A bill the person bought goods with is entered in the chat on BOTH sides (Me too): the AI's own app action opens
      // the card; no shop yet = the page button under the answer stays.
      if (actionCard || (chosenCard.isEmpty && decision.appAction?.key == 'shop_purchase_bill')) {
        final key = decision.appAction!.key;
        final line = await _skillCardTurn(key, said: typed, alreadyShown: true,
            aiLine: key == 'shop_purchase_bill' ? '' : decision.reply.trim());
        if (!mounted) return;
        if (line != null) {
          _appActionByTurn.remove(userTurnIndex);
          await _finishCardTurn(line, text, speakResponse);
          return;
        }
      }
      // C2: order / book / contact ONE of the options on screen -- the option the AI named, never "the first".
      if (decision.action == 'act_on_option' && explicitContext == null) {
        discussOnly = true;
        final deck = _optionsDeck();
        final target = deck == null ? null : _optionChosenByAi(decision, deck);
        if (deck != null && target != null) {
          final optionReply = decision.entityTrue('confirmed')
              ? await _cardConfirm(text, deck, target: target)
              : _askToSendOption(deck, target, text);
          if (!mounted) return;
          await _finishCardTurn(optionReply, text, speakResponse);
          return;
        }
      }
      // C3: a question about the options on screen is answered by the AI from those options -- never a new search.
      if (decision.action == 'answer_about_options') {
        discussOnly = true;
        if (decision.entityTrue('directions')) directionsTo = _directionsTarget(decision);
      }
    } else if (clarified == null) {
      // D: no AI answer -> today's word rules, in today's order. ("2" answering the AI's own either-or question is
      // that answer, never a word rule.)
      final word = await _wordTurnWhenAiSilent(text,
          typed: typed,
          hasAttachments: attachments.isNotEmpty,
          explicitContext: explicitContext,
          pendingDiscussOnly: pendingDiscussOnly,
          mediaImage: mediaImage,
          mediaVideo: mediaVideo,
          openOrderId: openOrderId,
          relayIssueTurns: relayIssueTurns,
          speakResponse: speakResponse);
      if (!mounted) return;
      if (word.reply != null) {
        await _finishCardTurn(word.reply!, text, speakResponse);
        return;
      }
      wantsHuman = latestResults != null && latestResults.hasLocal && askodoxWantsHumanAction(text);
      // A question only the seller can answer, about the shown cards, never starts a search (a STOP; it rides
      // along with the next Send request below).
      final askSeller = openOrderId == null && latestResults != null && latestResults.hasLocal &&
          askodoxNeedsSeller(text);
      discussOnly = discussOnly || word.discuss || wantsHuman || askSeller ||
          (latestResults != null && askodoxIsResultsQuestion(text));
      if (wantsHuman) {
        setState(() {
          for (final match in latestResults.local) {
            _actionableMatchKeys.add(_matchKey(latestResults.dealId, match));
          }
        });
      }
    }

    // The brain owns readiness this turn (a question about options already
    // shown never searches anyway).
    final brainGates = aiUsable && decision!.gatesSearch && !discussOnly;

    // Several needs in one message ("fridge ₹30–40k, TV ₹20–30k, car ₹10
    // lakh"): each becomes its own requirement with its own slots and its
    // own real results -- nothing is mixed between categories. With the AI
    // answering, only its `several_needs` card splits (C1 above); the word
    // split is the AI-silent case.
    final needs = !aiUsable && explicitContext == null && !discussOnly
        ? askodoxSplitNeeds(text)
        : const <AskodoxNeedSegment>[];
    if (needs.isNotEmpty) {
      _lastSearchGate = 'search (${brainGates ? 'brain' : 'offline'}: several needs)';
      await _searchSeveralNeeds(needs, speakResponse, text);
      return;
    }
    if (aiUsable) {
      _lastDecision = decision;
      // The same brain decision dresses the companion in Automatic mode (a
      // generic domain; follow-ups keep it). No separate avatar logic.
      final domain = decision!.domain.toUpperCase();
      if (domain != 'UNKNOWN') ref.read(askodoxCompanionDomainProvider.notifier).state = domain;
    }
    // "show me / results / options" = search now with what is known.
    // A "show me" said before a clarification question still counts once the
    // customer picks what they meant.
    // "X review videos" is a search even when the AI files it as general
    // chat, and it searches NOW with what is known: someone asking for
    // videos is not asked purchase details first.
    final forcedSearch = _pendingForcedSearch;
    _pendingForcedSearch = false;
    // The brain decides whether a video ask is a SEARCH ("Samsung S23 review
    // videos") or talk ABOUT videos / a platform ("facebook and instagram
    // videos kuda chupinchali" while setting up Meta); the keyword alone is
    // the offline rule only.
    // Making a video is never a video search (owner phone test 2026-12-05).
    // Owner 2026-12-05 ("ఈ పదం వస్తే cards అని నేను ఎప్పుడైనా చెప్పానా?"): when the AI answered, a video search happens
    // only when the AI chose it -- a word never opens cards. The word rule stays for the AI-down case only.
    final videoWords = !askodoxAsksToCreateVideo(text) &&
        (aiUsable
            ? (decision!.action == 'search_videos' ||
                ((decision.action.startsWith('search') || decision.action.startsWith('find')) &&
                    askodoxAsksForVideos(text)))
            : askodoxAsksForVideos(text) && !askodoxTalksAboutVideoPlatform(text));
    final videoAsk = !discussOnly && explicitContext == null && (forcedSearch || videoWords);
    // Captured here: `_showNowAfterClarification` is reset further down before the search gate reads it.
    final clarifiedShowNow = clarified != null && _showNowAfterClarification;
    // With the AI answering, "show me" is its call (search_ready / transactional); the word rule is the AI-silent case.
    final showNow = (!aiUsable && askodoxWantsResultsNow(text)) || videoAsk || clarifiedShowNow;
    final showOnly = showNow && askodoxNeedSubject(text).isEmpty;
    // "the best one" / "ఒక్కటి చాలు": one actionable answer, not a list.
    final wantsOne = aiUsable ? decision!.entityTrue('only_best') : askodoxWantsSingleResult(text);
    // A short answer such as "curry cut", "1 kg" or "skinless" is not
    // transactional on its own, but it *is* transactional when ASKODOX is
    // already collecting details for an unfinished commerce request. Do not
    // let the assistant classifier drop that active deal and strand the user
    // in general chat just before matching. A real aside (a question or a
    // longer general message) still goes to general chat, and the unfinished
    // deal is kept so the user can resume it.
    final activeDealSession = ref.read(universalDealControllerProvider);
    // A request whose results the advisor is holding for one more answer
    // (budget...) is still the active request.
    final continuingActiveDeal = activeDealSession.deal != null &&
        (!activeDealSession.completed || _pendingAdvisorField != null);
    // The brain says whether this message answers the need being discussed
    // or starts a different one; the short-message rule is the offline case.
    final brainNewNeed = relationNewTopic ||
        (aiUsable && decision!.gatesSearch && decision.newNeed);
    // Owner 2026-12-11 (design §4.1 C5): a short reply refines the request only when the AI chose commerce or the
    // reply answers the request's OWN last question -- a short answer to the AI's other question ("40 పైన" after
    // "how old are you?") refines and forces nothing.
    final refineAllowed = !aiUsable ||
        (!decision!.newNeed &&
            (decision.transactional || AskodoxSemanticDealInput.isConcreteNeed(decision) || _lastAskedQuestion != null));
    final detailAnswer = refineAllowed &&
        !discussOnly &&
        clarified == null &&
        continuingActiveDeal &&
        !brainNewNeed &&
        AskodoxHomeRequestRouting.isShortDetailAnswer(text);
    // "Tata" / "only Voltas" after (or during) a search refines THAT search
    // -- even when its results are already shown -- instead of starting a
    // new request or going to general chat. Any category, no brand list.
    final listedBrands = ref.read(askodoxListedBrandsProvider).valueOrNull ?? const <String>{};
    // (A reply to a pending question goes through answer() first and is a
    // brand only if it filled nothing -- "curry cut" stays a detail.)
    final brandRefinement = refineAllowed &&
        !discussOnly &&
        clarified == null &&
        !detailAnswer &&
        !brainNewNeed &&
        activeDealSession.deal != null &&
        text.trim().split(RegExp(r'\s+')).length <= 4 &&
        askodoxDetectRole(text) == null &&
        (askodoxQualifierReply(text) != null || askodoxDetectBrand(text, known: listedBrands) != null);
    // Decision brain: an advice / decision question ("should I start a
    // car-finance business?", "what AC capacity do I need?") is answered
    // with reasoning -- never result cards -- unless the user also asked to
    // see options now or is answering a pending detail question.
    final adviceOnly = aiUsable && decision!.isAdvice && !showNow && !videoAsk && !detailAnswer && clarified == null;
    final transactional = !discussOnly &&
        !adviceOnly &&
        (clarified != null ||
            videoAsk ||
            detailAnswer ||
            brandRefinement ||
            (showNow && activeDealSession.deal != null) ||
            (aiUsable
                ? (decision!.action != 'make_video' &&
                    (decision.transactional ||
                        decision.chatCard == 'sell_listing' ||
                        AskodoxSemanticDealInput.isConcreteNeed(decision)))
                : AskodoxHomeRequestRouting.isTransactional(text) || askodoxStatesANeed(text)));
    // A Seller / Provider describing what they offer ("grocery", "fashion
    // items") is never rewritten into a purchase; only an explicit "I want
    // to buy" is.
    // But a message that ASKS to see / find something (the brain's search_*
    // action, a video ask, "show me") is a search whatever the saved role is:
    // a Seller role kept on the phone once turned every search into a
    // published listing -- text only, no results (APK 1276-1283).
    final asksToFind = videoAsk ||
        showNow ||
        (aiUsable && decision!.action.trim().toLowerCase().startsWith('search'));
    final actsAsSupplier = !asksToFind && askodoxActsAsSupplier(ref.read(askodoxRoleProvider).active, text);
    final routedText =
        aiUsable ? AskodoxSemanticDealInput.build(text, decision!, supplySide: actsAsSupplier) : text;
    final notifier = ref.read(universalDealControllerProvider.notifier);
    AskodoxChatResults? results;
    UniversalDeal? matchedDeal;
    String? detailQuestion;
    AskodoxAdvisorView? advisorHeld;
    final advisorFieldAsked = _pendingAdvisorField;
    _pendingAdvisorField = null;
    AskodoxClarification? needClarification;
    if (clarified != null) _showNowAfterClarification = false;
    String? roleNotice;
    AskodoxUserRole? roleQuestion;
    String? listingBanner;
    var listingBannerIsError = false;
    UniversalDeal? listingToConfirm;

    if (transactional) {
      final session = ref.read(universalDealControllerProvider);
      final shouldStartFresh = AskodoxHomeRequestRouting.shouldStartFresh(
        session.deal?.rawText,
        routedText,
      );

      final aiSubject = aiUsable ? decision!.entityText('subject') : null;
      final parked = _parkedFor(aiSubject ?? (showNow || askodoxBudgetRange(text).isEmpty == false ? askodoxNeedSubject(text) : null));
      // The active deal just before a reply is applied: a short reply that
      // filled nothing ("Tata") is a brand refinement (see brand_lexicon).
      UniversalDeal? dealBeforeAnswer;
      if (clarified != null) {
        notifier.refineSubject(clarified.subject);
      } else if (brandRefinement && session.deal != null) {
        // Same need, new brand: keep every answer (budget, new/used, place).
        dealBeforeAnswer = session.deal;
        notifier.adopt(session.deal!);
      } else if (showOnly && session.deal != null) {
        // "show me" alone: keep every answer, just search.
      } else if (parked != null && !askodoxSameNeed(session.deal?.subject, parked.subject)) {
        // Back to an earlier category: its own answers, not the current one's.
        if (session.deal != null) _parkDeal(session.deal!);
        notifier.reset();
        notifier.adopt(parked);
        if (!showOnly) notifier.answer(text);
      } else if (brainNewNeed && session.deal != null) {
        // The brain: a different need. The current one is kept (parked) for
        // when the customer returns to it.
        _parkDeal(session.deal!);
        _lastGoodProductQuery = null;
        notifier.reset();
        notifier.start(routedText);
      } else if (session.deal != null &&
          !session.completed &&
          !detailAnswer &&
          aiSubject != null &&
          session.deal!.subject != null &&
          !askodoxSameNeed(session.deal!.subject, aiSubject)) {
        // A different need while one is unfinished: park it (kept for when
        // the customer returns) instead of writing the new need into its slots.
        _parkDeal(session.deal!);
        _lastGoodProductQuery = null;
        notifier.reset();
        notifier.start(routedText);
      } else if (detailAnswer) {
        // The user's own words, not the AI rewrite: a rewrite like
        // "i want to buy 1 kg" would look like a new retail request and
        // restart (drop) the active chicken deal.
        dealBeforeAnswer = session.deal;
        final noPreference = askodoxIsNoPreference(text);
        final advisorField = advisorFieldAsked;
        final brandLike = noPreference
            ? null
            : askodoxQualifierReply(text) ??
                askodoxDetectBrand(text, known: ref.read(askodoxListedBrandsProvider).valueOrNull ?? const <String>{});
        if (advisorField != null && noPreference) {
          // "any" to the advisor's question settles THAT field only.
          notifier.markNoPreference(advisorField);
        } else if (advisorField == 'budget' && !askodoxBudgetRange(text).isEmpty) {
          // The amount is applied below (applyBudget) -- never written into
          // another slot such as TV size.
        } else if (advisorField != null && advisorField != 'budget' && brandLike == null &&
            _lastAskedQuestion == null) {
          notifier.answerAdvisorField(advisorField, text);
        } else if (noPreference && _lastAskedQuestion == null) {
          // "any" to the assistant's own brand question: the brand only --
          // never the next schema slot, never the budget (real-phone bug).
          notifier.markNoPreference('brand');
        } else if (brandLike != null) {
          notifier.answerOrBrand(text,
              brand: brandLike, known: ref.read(askodoxListedBrandsProvider).valueOrNull ?? const <String>{});
        } else {
          notifier.answer(text);
        }
      } else if (shouldStartFresh && session.deal != null) {
        _lastGoodProductQuery = null;
        notifier.reset();
        notifier.start(routedText);
      } else if (session.deal != null &&
          session.completed &&
          AskodoxHomeRequestRouting.isShortDetailAnswer(text) &&
          (aiSubject == null || askodoxSameNeed(session.deal!.subject, aiSubject))) {
        // "Size 9, ₹2000" right after results: it REFINES that request
        // (every earlier answer kept) -- never a fresh start that drops
        // the size (APK 1292: Size 9 was lost and a stale "Any" sent).
        dealBeforeAnswer = session.deal;
        notifier.adopt(session.deal!);
      } else if (session.deal == null || session.completed) {
        _lastGoodProductQuery = null;
        notifier.start(routedText);
      } else {
        dealBeforeAnswer = session.deal;
        notifier.answer(routedText);
      }

      if (_saysNearMe(text)) _requestedPlace = null;
      final requested = _requestedPlace;
      if (requested != null && ref.read(universalDealControllerProvider).deal?.location.isKnown != true) {
        notifier.applyRequestedPlace(requested);
      }
      if (selectedLocation != null) {
        final key = '${selectedLocation.point.latitude},${selectedLocation.point.longitude}';
        final dealLocation = ref.read(universalDealControllerProvider).deal?.location;
        // The deal took the PREVIOUS chosen location (not a place the user
        // typed): a newly chosen location replaces it.
        final fromOldDefault = _appliedLocationKey != null &&
            _appliedLocationKey != key &&
            dealLocation?.latitude != null &&
            '${dealLocation!.latitude},${dealLocation.longitude}' == _appliedLocationKey;
        notifier.applySelectedLocation(
          label: knownLocationLabel ?? '',
          latitude: selectedLocation.point.latitude,
          longitude: selectedLocation.point.longitude,
          radiusKm: locationState.radiusMetres / 1000,
          replace: fromOldDefault,
        );
        _appliedLocationKey = key;
      }
      final budget = askodoxBudgetRange(text);
      if (!budget.isEmpty) notifier.applyBudget(min: budget.min, max: budget.max);
      // The size the customer SAID (typed or voice), exactly as said; the
      // AI's size entity only when the words name none.
      final aiSize = aiUsable ? decision!.entityText('size') : null;
      final saidSize = askodoxExplicitSize(text) ??
          (aiSize != null && aiSize.trim().isNotEmpty && aiSize.length <= 20 && !askodoxIsNoPreference(aiSize)
              ? aiSize.trim()
              : null);
      if (saidSize != null) notifier.applyExplicitSize(saidSize);
      // "Tata" / "show Samsung instead": the named brand replaces the old
      // one in the active search (constraints persist, brand updates).
      // No fixed brand list: phrasing ("only Tata"), brands real listings
      // carry, or a short reply that answered no other question.
      final known = ref.read(askodoxListedBrandsProvider).valueOrNull ?? const <String>{};
      final afterAnswer = ref.read(universalDealControllerProvider).deal;
      // The AI names the brand in any category (it knows every maker);
      // phrasing, listed brands and a short reply cover the offline case.
      final aiBrand = aiUsable ? decision!.entityText('brand') : null;
      final brand = (aiBrand != null && aiBrand.length <= 40 ? aiBrand : null) ??
          askodoxDetectBrand(text, known: known) ??
          (dealBeforeAnswer != null && afterAnswer != null && _sameDetails(dealBeforeAnswer, afterAnswer)
              ? askodoxQualifierReply(text)
              : null);
      if (brand != null) notifier.applyBrand(brand, known: known);
      // The AI's category (any category, any language) travels with the
      // requirement: it shapes follow-up questions and the Admin trace
      // instead of fixed English keyword lists.
      final aiCategory = aiUsable ? decision!.entityText('category') : null;
      if (aiCategory != null && aiCategory.trim().isNotEmpty && aiCategory.length <= 60) {
        notifier.applyAiCategory(aiCategory);
      }
      // A subject polluted by budget/filler words ("TV ₹20,000 లో కావాలి")
      // is cleaned once, universally.
      // The place is the deal's location, never part of WHAT is wanted.
      final placed = ref.read(universalDealControllerProvider).deal;
      final placeLabel = placed?.location.label ?? knownLocationLabel ?? '';
      if (placed?.subject != null && placeLabel.trim().isNotEmpty) {
        final without = askodoxWithoutPlace(placed!.subject!, placeLabel);
        if (without.isNotEmpty && without != placed.subject!.trim()) notifier.refineSubject(without);
      }
      final rawSubject = ref.read(universalDealControllerProvider).deal?.subject;
      if (rawSubject != null && RegExp(r'₹|\d{4,}|కావాలి|show me|చూపించ|^(a|an|the)\s', caseSensitive: false).hasMatch(rawSubject)) {
        final clean = askodoxNeedSubject(rawSubject);
        if (clean.isNotEmpty) notifier.refineSubject(clean);
      }

      // The brain's accumulated state (every fact so far, flexible
      // preferences, the consolidated subject once ready) is the request.
      if (brainGates) {
        final facts = decision.facts;
        final flexibleBrand = decision.flexible.any((f) => f.contains('brand'));
        for (final fact in facts.entries) {
          if (!RegExp('budget|price', caseSensitive: false).hasMatch(fact.key)) continue;
          final range = askodoxBudgetRange('${fact.value}');
          if (!range.isEmpty) notifier.applyBudget(min: range.min, max: range.max);
        }
        final firmBrand = '${facts['brand'] ?? ''}'.trim();
        if (firmBrand.isNotEmpty && !flexibleBrand && !askodoxIsNoPreference(firmBrand) && firmBrand.length <= 40) {
          notifier.applyBrand(firmBrand, known: known);
        }
        notifier.applyBrainState(
          facts: facts,
          flexible: decision.flexible,
          searchSubject: decision.searchReady == true ? decision.searchSubject : null,
        );
      }

      final namedGroups = askodoxRequestedGroups(text);
      if (namedGroups.isNotEmpty) notifier.rememberGroups(namedGroups);
      final channel = askodoxChannelPreference(text);
      if (channel != null) notifier.rememberChannel(channel);
      final dealSession = ref.read(universalDealControllerProvider);
      final deal = dealSession.deal;
      if (deal != null) {
        _trackSearchQuery(deal.subject ?? deal.category);
        _lastIntent = deal.intent;
        // Understand the actual product first: a genuinely ambiguous need
        // gets ONE concise question instead of a guessed search.
        // Someone who asked for videos said what they want: show the real
        // videos (a clarifying question here left them with none).
        if (clarified == null && !detailAnswer && !videoAsk) {
          // The AI flags genuine ambiguity for any category; the fixed
          // rules only cover the offline case.
          final aiOptions = aiUsable && decision!.action == 'clarify_need'
              ? [for (final o in (decision.entities['clarify_options'] as List? ?? const [])) '$o']
              : const <String>[];
          // With the brain deciding, ambiguity is its call (clarify_need);
          // the fixed keyword rules only cover the offline case.
          final candidate = askodoxDynamicClarification(options: aiOptions, question: decision?.reply) ??
              (brainGates ? null : askodoxClarificationFor(text));
          if (candidate != null && !_clarifiedKeys.contains(candidate.key)) {
            needClarification = candidate;
            // "Show me" is the AI's call (search_ready); the word rule only when the AI is silent.
            _showNowAfterClarification = showNow || (aiUsable && decision!.searchReady == true);
          }
        }
        // The brain asks the ONE next question itself (in its reply); the
        // schema's fixed next slot is only the offline fallback.
        if (!deal.readyToMatch && !brainGates) detailQuestion = dealSession.lastQuestion;
      }
      // Never loop on the same question: once asked and answered, or when
      // the customer says "show me", search with what is known.
      // A loop = the same question again AND the answer filled nothing.
      final missingNow = deal?.missingForMatch ?? const <String>[];
      final repeating = detailQuestion != null &&
          clarified == null &&
          detailQuestion == _lastAskedQuestion &&
          missingNow.join('|') == _lastMissing.join('|');
      final gate = askodoxSearchGate(
        hasSubject: deal?.subject?.trim().isNotEmpty ?? false,
        brainReady: brainGates ? decision.searchReady : null,
        // Owner 2026-12-07 phone: the chip "దగ్గరలో మంచి షాప్ చూపించు" showed a random nearby shop while the AI asked
        // "which kind of shop?" -- the word "చూపించు" forced the search. When the AI answered, it alone decides (it
        // already reads "show me"); the word rule is for the AI-down case only (rule ai-decides-cards).
        userAskedNow: (brainGates ? false : askodoxWantsResultsNow(text)) ||
            videoAsk ||
            clarifiedShowNow,
        schemaReady: deal?.readyToMatch ?? false,
        repeating: repeating,
        brainReason: brainGates ? decision.readyReason : '',
      );
      _lastSearchGate = gate.toString();
      final searchNow = deal != null && gate.allowed;
      askodoxTestLog('search', detail: {
        'stage': 'gate',
        'allowed': gate.allowed,
        'gate': gate.toString(),
        'has_deal': deal != null,
        'has_subject': deal?.subject?.trim().isNotEmpty ?? false,
        'brain_ready': brainGates ? decision.searchReady : null,
        'schema_ready': deal?.readyToMatch ?? false,
        'asks_question': detailQuestion != null,
      });
      if (searchNow && !deal.readyToMatch) detailQuestion = repeating || videoAsk ? null : detailQuestion;
      // The deal's next question is written in English in the category
      // schema: ask it in the conversation language (APK 1275: Telugu chat
      // showed "How much chicken do you need?").
      if (detailQuestion != null && detailQuestion.trim().isNotEmpty && _lang != 'en') {
        detailQuestion = await ref
                .read(askodoxAssistantServiceProvider)
                .localizeQuestion(detailQuestion, language: _lang) ??
            detailQuestion;
      }
      if (deal != null && searchNow && needClarification == null) {
        if (deal.intent == DealIntent.sell && !asksToFind && _userMeansToSell(text, deal)) {
          // A completed "sell" deal is a real listing to save, not a buyer
          // search -- see `_createRealListing`. With the AI answering, the
          // listing goes up only on the person's yes (design §4.1 C6).
          if (aiUsable) {
            listingToConfirm = deal;
          } else {
            final outcome = await _createRealListing(deal);
            listingBanner = outcome.$1;
            listingBannerIsError = outcome.$2;
          }
        } else {
          // A "sell" guess the user never said is a buyer search.
          final searchDeal = deal.intent == DealIntent.sell ? deal.copyWith(intent: DealIntent.buy) : deal;
          matchedDeal = searchDeal;
          notifier.markSearched();
          results = await _findUniversalMatches(searchDeal);
          askodoxTestLog('search', detail: {
            'stage': 'results',
            'matches': results.matches.length,
            'local': results.local.length,
            'advisor_hold': results.advisor != null,
          });
          // Universal Advisor: a required, decision-changing detail (e.g.
          // budget for a TV) is asked BEFORE final recommendations, unless
          // the user asked to see options now.
          final advisor = results.advisor;
          // Command Center can switch the advisor off (globally or targeted);
          // the server then sends no hold, and the app also never holds.
          if (!brainGates &&
              ref.read(askodoxFlagProvider('advisor.enabled')) &&
              askodoxAdvisorHolds(advisor, showNow: showNow, videoAsk: videoAsk)) {
            advisorHeld = advisor;
            notifier.markAdvisorAsked(advisor!.field ?? '');
            _reportRendered(results, heldReason: 'held: advisor asked a required question first');
            results = null;
            matchedDeal = null;
          }
        }
      }
    } else if (!continuingActiveDeal && !discussOnly) {
      notifier.reset();
    }

    // Dynamic active role: follows what the user is doing now. A clear
    // switch is applied and announced; an ambiguous, high-impact one is
    // asked first. Stored roles are never changed here.
    if (!discussOnly && !detailAnswer) {
      final detection = askodoxDetectRole(text);
      final dealRole = transactional
          ? askodoxRoleForIntent(ref.read(universalDealControllerProvider).deal?.intent ?? DealIntent.other)
          : null;
      // What people say about themselves ("I repair ACs") beats a
      // demand-side intent guess from a keyword like "repair", and a guessed
      // supply intent never flips a Buyer (role scoped to this request).
      final current = ref.read(askodoxRoleProvider).active;
      final detected = askodoxContextRole(
          spoken: detection, fromIntent: dealRole, current: current,
          atWork: askodoxSellerMode || ref.read(askodoxAgentProvider) != askodoxAutoAgent);
      // A general (non-commerce) "I need ..." is not a buying intent.
      final generalBuyerHint = !transactional && detected == AskodoxUserRole.buyer;
      if (detected != null && detected != current && !generalBuyerHint) {
        final ambiguous = (detection?.ambiguous ?? false) ||
            (detection == null && aiUsable && decision!.confidence < 0.55);
        if (ambiguous && askodoxRoleSwitchIsHighImpact(detected, from: current)) {
          roleQuestion = detected;
        } else {
          ref.read(askodoxRoleProvider.notifier).setActive(detected);
          roleNotice = askodoxRoleChangedMessage(current, detected, telugu: _te);
        }
      }
    }

    var reply = needClarification != null
      ? (_te ? needClarification.teluguQuestion : askodoxInWords(needClarification.question))
      // A video ask answers from the REAL results (or the next detail it
      // needs), never with an AI claim of results / specs it did not fetch.
      : videoAsk && results != null
        ? askodoxResultsReply(results, telugu: _te)
      : videoAsk && detailQuestion != null && detailQuestion.trim().isNotEmpty
        ? askodoxDetailQuestionReply(detailQuestion, telugu: _te)
      : aiUsable
      ? decision!.reply.trim()
      : wantsHuman
        ? askodoxHumanActionReply(telugu: _te)
      // AI down on a money question: the phone's own records answer it (Lite step 3 maths), never the guidance.
      : moneyEvents != null
        ? askodoxOfflineAnswer(askodoxOfflineAsk(text) ?? const AskodoxOfflineAsk(span: AskodoxOfflineSpan.today, out: false),
            moneyEvents, DateTime.now(), _lang)
      : discussOnly && askodoxOptionFactsOf(explicitContext) != null
        ? askodoxOptionReply(askodoxOptionFactsOf(explicitContext)!, telugu: _te)
      : detailQuestion != null && detailQuestion.trim().isNotEmpty
          ? askodoxDetailQuestionReply(detailQuestion, telugu: _te)
          : results != null
            ? askodoxResultsReply(results, telugu: _te)
            : _fallbackAssistantReply(_te);

    // No false success: without cards on screen this turn the reply never
    // claims "showing / finding options" (APK 1292), and it never restates
    // the customer's size differently ("Size 8 or 9" for "size 9").
    final cardsThisTurn =
        results != null && results.matches.isNotEmpty && (results.contract?.mayClaimResults ?? true);
    final keptSize = ref.read(universalDealControllerProvider).deal?.size;
    if (transactional && needClarification == null && askodoxReplyAltersSize(reply, keptSize)) {
      reply = askodoxNoCardsReply(results: results, question: detailQuestion, telugu: _te);
    } else if (transactional && needClarification == null && !cardsThisTurn && askodoxReplyClaimsResults(reply)) {
      // Drop only the false claim; the reasoning before results stays.
      final kept = askodoxStripResultClaims(reply);
      // Owner 2026-11-28: a real answer is never followed by "I haven't searched yet" -- the answer stays; the
      // notice is only used when nothing real is left, or the next question is the thing to say.
      final hasQuestion = detailQuestion != null && detailQuestion.trim().isNotEmpty;
      if (kept.isNotEmpty && !hasQuestion) {
        reply = kept;
      } else {
        final notice = askodoxNoCardsReply(results: results, question: detailQuestion, telugu: _te);
        reply = kept.isEmpty ? notice : '$kept\n\n$notice';
      }
    }
    // The reply's own price figures must agree with the cards shown with it
    // (owner 2026-11-04: "20-23 thousand" said, cards up to ₹40,000).
    if (cardsThisTurn) {
      final fixed = askodoxReconcileReplyPrices(reply, results.matches, telugu: _te, userText: text);
      if (fixed != null) reply = fixed;
    }

    // Dynamic questions: an unfinished requirement always ends with the NEXT
    // question it needs (e.g. area for local results), even when the AI's
    // own reply is an explanation -- otherwise the app waits silently and
    // the customer only ever sees text.
    final nextQuestion = detailQuestion?.trim();
    if (transactional &&
        needClarification == null &&
        nextQuestion != null &&
        nextQuestion.isNotEmpty &&
        !reply.trim().endsWith('?') &&
        !reply.contains(nextQuestion)) {
      final ask = askodoxDetailQuestionReply(nextQuestion, telugu: _te);
      reply = reply.trim().isEmpty || reply == ask ? ask : '${reply.trim()}\n\n$ask';
    }

    if (advisorHeld != null) {
      // The advisor's question IS the reply this turn (plus a short "why"
      // when guidance applies): no results were claimed.
      final guidance = advisorHeld.guidance.where((g) => !_guidanceGiven.contains(g)).take(1).toList();
      _guidanceGiven.addAll(guidance);
      // The brain's own answer (its reasoning / estimate) stays; only its
      // trailing question yields to the advisor's one question.
      final answer = aiUsable ? askodoxWithoutTrailingQuestion(reply) : '';
      reply = [if (answer.isNotEmpty) answer, ...guidance, advisorHeld.question!.trim()].join('\n\n');
      _pendingAdvisorField = advisorHeld.field;
    } else if (results != null && results.advisor != null) {
      // With results: one line of trade-off guidance when it applies, never
      // repeated; an optional open question is offered, not forced.
      final guidance = results.advisor!.guidance.where((g) => !_guidanceGiven.contains(g)).take(1).toList();
      if (guidance.isNotEmpty && !reply.contains(guidance.first)) {
        _guidanceGiven.addAll(guidance);
        reply = '${reply.trim()}\n\n${guidance.first}';
      }
      final optional = results.advisor!.question?.trim();
      if (!brainGates && optional != null && optional.isNotEmpty && !reply.trim().endsWith('?') &&
          advisorFieldAsked != results.advisor!.field) {
        reply = '${reply.trim()}\n\n$optional';
        _pendingAdvisorField = results.advisor!.field;
        if (results.advisor!.field != null) notifier.markAdvisorAsked(results.advisor!.field!);
      }
    }

    // A clarification turn did not actually ask the detail question.
    // Only a question the user actually SAW counts as asked: when the AI's
    // own reply asked something else ("Any brand you prefer?"), the hidden
    // schema question is not pending, so "any" never fills its slot
    // (real-phone: "any" brand jumped straight to results).
    _lastAskedQuestion = transactional &&
            results == null &&
            needClarification == null &&
            detailQuestion != null &&
            reply.contains(detailQuestion.trim())
        ? detailQuestion
        : null;
    _lastMissing = transactional && results == null
        ? (ref.read(universalDealControllerProvider).deal?.missingForMatch ?? const [])
        : const [];

    final sellerOnly = !aiUsable &&
        openOrderId == null &&
        latestResults != null &&
        latestResults.hasLocal &&
        askodoxNeedsSeller(text);
    if (sellerOnly) {
      // ASKODOX answers what it can; the seller-only part rides along with
      // the next Send request.
      _pendingSellerQuestion = text;
      reply = '$reply${askodoxSellerQuestionHint(telugu: _te)}';
    }
    // The listing waits for the person's yes (design §4.1 C6): the question is asked under the answer.
    if (listingToConfirm != null) {
      final ask = switch (_lang) {
        'te' => 'ఈ లిస్టింగ్ పెట్టాలా?',
        'hi' => 'यह लिस्टिंग लगा दूँ?',
        _ => askodoxSaid('Shall I put this listing up?'),
      };
      reply = reply.trim().isEmpty ? ask : '${reply.trim()}\n\n$ask';
    }

    if (!mounted) return;
    setState(() {
      if (sellerOnly) {
        for (final match in latestResults.local) {
          _actionableMatchKeys.add(_matchKey(latestResults.dealId, match));
        }
      }
      if (roleNotice != null) _roleNoticeByTurn[userTurnIndex] = roleNotice;
      if (roleQuestion != null) _roleQuestionByTurn[userTurnIndex] = roleQuestion;
      _listingBanner = listingBanner;
      _listingBannerIsError = listingBannerIsError;
      _turns.add(ConversationTurnRecord(text: reply, isUser: false));
      final assistantIndex = _turns.length - 1;
      // The card is the answer only while the reply still IS the brain's answer (the app may add its own next
      // question after it -- that line shows small under the headline).
      if (_pendingCard case final card? when _pendingCardReply.isNotEmpty && reply.trim().startsWith(_pendingCardReply)) {
        _cardByTurn[assistantIndex] = card;
        final extra = reply.trim().substring(_pendingCardReply.length).trim();
        if (extra.isNotEmpty) _cardExtraByTurn[assistantIndex] = askodoxPlainReply(extra);
      }
      _pendingCard = null;
      if (results != null && !results.isEmpty) {
        // One no-results notice per request: an earlier empty notice for the
        // SAME request id is folded into this one (APK 1292 showed "#47"
        // twice after the request was refined and searched again).
        final id = results.dealId ?? '';
        if (id.isNotEmpty) {
          _resultsByTurn.removeWhere((_, earlier) => earlier.dealId == id && earlier.matches.isEmpty);
        }
        // Fresh results replace any retired deck as the active context and
        // open the Result Board (expanded), even if the old one was minimized.
        _resultsHiddenFor = null;
        _boardMinimizedFor = null;
        _resultsByTurn[assistantIndex] = wantsOne ? askodoxBestOnly(results) : results;
        if (matchedDeal != null) _dealByTurn[assistantIndex] = matchedDeal;
        if (matchedDeal != null) _rememberRequestedPlace(matchedDeal.location, knownLocationLabel);
        _reportRendered(results);
      }
      // The care offer by words is the AI-silent case (the AI answers care questions itself, design §4.1 C5).
      if (!aiUsable && support.need != AskodoxSupportNeed.none) {
        _supportByTurn[assistantIndex] = support;
      }
      if (relayOffer != null) _relayByTurn[assistantIndex] = relayOffer;
      if (directionsTo != null) _directionsByTurn[assistantIndex] = directionsTo;
      if (listingToConfirm case final deal?) {
        _setConfirm(assistantIndex, 'listing', (answer) => _listingAnswer(answer, deal));
      }
      // The requirement moved on without a new (justified) search: the old
      // cards must not pose as matches for it.
      final pinned = _pinnedResultsTurn;
      final shownFor = pinned == null ? null : _dealByTurn[pinned];
      final nowWanted = ref.read(universalDealControllerProvider).deal;
      if (transactional && (results == null || results.isEmpty) && shownFor != null && nowWanted != null) {
        final channelChanged = nowWanted.dynamicFields['channel'] != null &&
            nowWanted.dynamicFields['channel'] != shownFor.dynamicFields['channel'];
        if (channelChanged ||
            (!askodoxSameNeed(shownFor.subject, nowWanted.subject) &&
                !askodoxSameNeed('${shownFor.dynamicFields['said_subject'] ?? ''}', nowWanted.subject))) {
          // A different need -- or the same need from another channel (local
          // cards when online was asked): archived, recoverable, never shown
          // as the answer to this ask (APK 1312).
          _resultsHiddenFor = pinned;
          _boardMinimizedFor = null;
          _focusedMatch = null;
        } else if (_requirementSignature(shownFor) != _requirementSignature(nowWanted)) {
          _resultsOutdatedFor = pinned;
        }
      }
      if (needClarification != null) {
        _clarificationByTurn[assistantIndex] = needClarification;
        _pendingClarification = needClarification;
      }
      _sending = false;
    });
    _keepChat();
    _scrollBottom(answered: true);
    if (speakResponse) await _speakReply(askodoxCardSpokenReply(reply), userText: text);
  }

  // ------------------------------------------- AI decides every action (owner 2026-12-11) --
  // Design docs/designs/ai-decides-actions §4: a card, an order, a listing or a setting happens only when the AI chose
  // it (its `chat_card`, `act_on_option`, `answer_about_options`), when the person answers ASKODOX's own question, or
  // -- AI silent -- by the old word rules in `_wordTurnWhenAiSilent`. Each `_card*` adds ONLY the assistant turn (or
  // both turns when it gets `user`) and returns its reply (null = not mine, the chat carries on).

  /// The turn's answer came from the AI: a card's own words replace its streamed line (the live voice stops first).
  Future<void> _speakCardReply(String reply, String userText) async {
    if (_turnAiDecided) _liveReset(userText: userText);
    await _speakReply(reply, userText: userText);
  }

  /// [user] = the person's words when their turn is not in the chat yet (the free core before the AI).
  void _addCardTurns(String? user, String reply, [void Function(int assistantIndex)? attach]) {
    setState(() {
      _active = true;
      if (user != null) _turns.add(ConversationTurnRecord(text: user, isUser: true));
      _turns.add(ConversationTurnRecord(text: reply, isUser: false));
      attach?.call(_turns.length - 1);
      _sending = false;
    });
  }

  /// After a card answered: saved, scrolled, spoken.
  Future<void> _finishCardTurn(String reply, String userText, bool speakResponse) async {
    if (mounted && _sending) setState(() => _sending = false);
    _keepChat();
    _scrollBottom();
    if (speakResponse && reply.trim().isNotEmpty && reply != '…') unawaited(_speakCardReply(reply, userText));
  }

  /// ONE open అవును / సరిచెయ్యి / కాదు row: a newer one replaces the older ones (owner 2026-12-20: no ఆపు).
  void _setConfirm(int assistantIndex, String kind, Future<String> Function(AskodoxConfirmAnswer answer) run) {
    _confirmByTurn
      ..clear()
      ..[assistantIndex] = _ChatConfirm(kind, run);
  }

  /// సరిచెయ్యి on a row: the proposal goes back into the chat box for the person's change (nothing is sent), and
  /// the reply asks what to change.
  String _confirmEditReply(String putBack) {
    final words = putBack.trim();
    if (words.isNotEmpty) {
      _controller.text = words;
      _controller.selection = TextSelection.collapsed(offset: words.length);
    }
    return switch (_lang) {
      'te' => words.isEmpty
          ? 'సరే, ఏం మార్చాలో చెప్పండి.'
          : 'సరే, మీ మాటలు కింద బాక్స్‌లో పెట్టాను. మార్చి పంపండి, లేదా ఏం మార్చాలో చెప్పండి.',
      'hi' => words.isEmpty
          ? 'ठीक है, बताइए क्या बदलना है।'
          : 'ठीक है, आपकी बात नीचे बॉक्स में रख दी है। बदलकर भेजिए, या बताइए क्या बदलना है।',
      _ => words.isEmpty
          ? 'Okay, tell me what to change.'
          : 'Okay, your words are back in the box below. Change them and send, or tell me what to change.',
    };
  }

  /// The card on the last message has buttons with their own words, and one of them was said.
  AskodoxConfirmAnswer? _openCardHears(String typed) {
    final open = _turns.length - 1;
    final skill = _skillCardByTurn[open] ?? (_saidCard?.turn == open ? _saidCard!.skill : null);
    final which = skill == null ? null : _saidBySkill[skill]?.hears(typed);
    return which == null ? null : AskodoxConfirmAnswer.values.byName(which);
  }

  /// A bare yes / change / no typed or said while ASKODOX's own row waits on the LAST message: it answers that row.
  Future<bool> _answerOpenConfirm(AskodoxConfirmAnswer answer, String typed, bool speakResponse,
      {required bool clearComposer}) async {
    final cart = ref.read(askodoxChatShopCartProvider);
    final cartAsk = cart?.answer;
    if (cart != null && cart.confirmOpen && cartAsk != null && _cartAskTurn == _turns.length - 1) {
      setState(() => _sending = true);
      // సరిచెయ్యి on the cart: the cart's own "send it?" closes as a కాదు (nothing sent, the list stays open on
      // screen for the change) -- the cart never sees an edit, which an older cart could read as a yes.
      final reply = answer == AskodoxConfirmAnswer.edit
          ? await cartAsk(AskodoxConfirmAnswer.no).then((_) => _te
              ? 'సరే, పైన ఉన్న లిస్ట్‌లో మార్చండి, లేదా ఏం మార్చాలో చెప్పండి.'
              : askodoxSaid('Okay, change the list above, or tell me what to change.'))
          : await cartAsk(answer);
      if (!mounted) return true;
      _cartAskTurn = null;
      _addCardTurns(typed, reply);
      if (clearComposer) _controller.clear();
      await _finishCardTurn(reply, typed, speakResponse);
      return true;
    }
    final open = _turns.length - 1;
    // The open purchase bill card (nothing else was said since): a said అవును enters it.
    if (_openSkillSlot case final skill? when skill.turn == open && skill.slot.answer != null) {
      setState(() => _sending = true);
      if (clearComposer) _controller.clear();
      final reply = await skill.slot.answer!(answer);
      if (!mounted) return true;
      _addCardTurns(typed, reply, (i) => _openSkillSlot = (turn: i, slot: skill.slot));
      await _finishCardTurn(reply, typed, speakResponse);
      return true;
    }
    // Any other skill card on the last message: the said word does what its button does. The bill card hears its own
    // words first ("వచ్చింది", "cancel").
    final skill = _skillCardByTurn[open] ?? (_saidCard?.turn == open ? _saidCard!.skill : null);
    final said = skill == null ? null : _saidBySkill[skill];
    if (skill != null && said != null && said.open) {
      setState(() => _sending = true);
      if (clearComposer) _controller.clear();
      final own = skill.key == 'shop_new_bill' ? AskodoxOpenBill.hear(typed) : null;
      final reply = own ?? await said.answer(answer.name, te: _te);
      if (!mounted) return true;
      _addCardTurns(typed, reply, (i) => _saidCard = (turn: i, skill: skill));
      await _finishCardTurn(reply, typed, speakResponse && own == null); // the bill's own voice says the money
      return true;
    }
    if (!_confirmByTurn.containsKey(open)) return false;
    if (clearComposer) _controller.clear();
    await _answerConfirmAt(open, answer, typed, speakResponse);
    return true;
  }

  /// The row's answer (a tap on it, or a bare word): the person's words, then the result of THAT row.
  Future<void> _answerConfirmAt(int index, AskodoxConfirmAnswer answer, String userWords, bool speakResponse) async {
    final confirm = _confirmByTurn.remove(index);
    if (confirm == null || _sending) return;
    setState(() {
      _sending = true;
      _active = true;
      _turns.add(ConversationTurnRecord(text: userWords, isUser: true));
    });
    _scrollBottom();
    String reply;
    try {
      reply = await confirm.run(answer);
    } catch (_) {
      reply = _te ? askodoxTalk('ఇప్పుడు చేయలేకపోయాను. మళ్లీ ప్రయత్నించండి.') : askodoxWordsFor('Could not do that right now. Please try again.');
    }
    if (!mounted) return;
    _addCardTurns(null, reply, (i) {
      // A photo draft still waiting (the seller said no to this price): its question is this reply.
      if (_pendingDraft != null) _draftAskTurn = i;
      // An order that needs sign-in first: this reply carries the sign-in button.
      if (_pendingSignInAction != null) _signInTurn = i;
    });
    await _finishCardTurn(reply, userWords, speakResponse);
  }

  /// The option the AI named (`entities.option`: its position 1-5 or its exact title) -- never a guessed "first".
  UniversalMatch? _optionChosenByAi(InAppAssistantDecision decision, AskodoxChatResults deck) {
    final said = (decision.entityText('option') ?? '').trim();
    if (said.isEmpty) return null;
    final rows = _optionRows(deck);
    final n = int.tryParse(said);
    final match = n != null
        ? (n >= 1 && n <= rows.length ? rows[n - 1] : null)
        : rows.where((m) => m.title.trim().toLowerCase() == said.toLowerCase()).firstOrNull;
    return match != null && deck.local.contains(match) ? match : null;
  }

  /// "(shop) కి పంపాలా?" with the అవును / సరిచెయ్యి / కాదు row under it (design §4.1 C2).
  String _askToSendOption(AskodoxChatResults deck, UniversalMatch target, String text) {
    final ask = switch (_lang) {
      'te' => '"${target.title}" కి రిక్వెస్ట్ పంపాలా?',
      'hi' => '"${target.title}" को रिक्वेस्ट भेजूँ?',
      _ => askodoxSaid('Send the request to "{0}"?', [target.title]),
    };
    _addCardTurns(null, ask, (i) => _setConfirm(i, 'option', (answer) async {
          // సరిచెయ్యి: the request goes back into the box (another option / another word), nothing is sent.
          if (answer == AskodoxConfirmAnswer.edit) return _confirmEditReply(text);
          if (answer != AskodoxConfirmAnswer.yes) {
            return _te ? 'సరే, పంపలేదు.' : askodoxSaid('Okay, not sent.');
          }
          return _cardConfirm(text, deck, target: target, addTurn: false);
        }));
    return ask;
  }

  /// The option a "how do I get there?" is about: the one the AI named, else the first with a map point.
  UniversalMatch? _directionsTarget(InAppAssistantDecision decision) {
    final deck = _optionsDeck();
    if (deck == null) return null;
    final rows = _optionRows(deck);
    final said = (decision.entityText('option') ?? '').trim();
    final n = int.tryParse(said);
    final named = n != null && n >= 1 && n <= rows.length
        ? rows[n - 1]
        : rows.where((m) => said.isNotEmpty && m.title.trim().toLowerCase() == said.toLowerCase()).firstOrNull;
    if (named != null && askodoxDirectionsUri(named) != null) return named;
    return rows.where((m) => askodoxDirectionsUri(m) != null).firstOrNull;
  }

  /// The sell listing waits for this yes (design §4.1 C6).
  Future<String> _listingAnswer(AskodoxConfirmAnswer answer, UniversalDeal deal) async {
    if (answer == AskodoxConfirmAnswer.edit) return _confirmEditReply(deal.rawText);
    if (answer != AskodoxConfirmAnswer.yes) {
      return _te ? 'సరే, లిస్టింగ్ పెట్టలేదు.' : askodoxSaid('Okay, the listing was not put up.');
    }
    final outcome = await _createRealListing(deal);
    if (!mounted) return outcome.$1 ?? '';
    setState(() {
      _listingBanner = outcome.$1;
      _listingBannerIsError = outcome.$2;
    });
    return outcome.$1 ?? (_te ? 'ఈ లిస్టింగ్ ఇప్పటికే ఉంది.' : askodoxSaid('This listing is already posted.'));
  }

  /// C1: the in-chat card the AI chose (design §2.3). Null = its endpoint gave no card: the AI's answer stays.
  Future<String?> _aiCardTurn(String card, InAppAssistantDecision decision,
      {required String typed,
      required String text,
      required bool speakResponse,
      Map<String, Object?>? mediaImage,
      Map<String, Object?>? mediaVideo}) async {
    switch (card) {
      case 'fare':
        return _cardFare(typed);
      case 'recharge':
        return _cardRecharge(typed);
      case 'partner_join':
        return _cardJoin();
      case 'delivery_capability':
        return _cardCapability(typed);
      case 'seller_catalogue':
        return _cardCatalogue(typed, aiChose: true);
      case 'order_rule':
        return _cardOrderRule(typed, dryRun: true, rule: _saidBefore(typed));
      case 'shop_agent':
        final agent = (decision.entityText('agent') ?? '').toLowerCase();
        const agents = {'owner', 'sales', 'support', 'finance', 'inventory', 'hr', 'tax'};
        return agents.contains(agent) ? _cardAgent(typed, agent) : null;
      case 'sell_listing':
        if (mediaImage == null && mediaVideo == null) return null; // the sell deal flow asks its yes (C6)
        return _cardDraftFromMedia(typed, imageAnalysis: mediaImage, videoAnalysis: mediaVideo);
      case 'skill':
        final key = decision.entityText('skill') ?? '';
        if (!askodoxSkillCardKeys.contains(key)) return null;
        return _skillCardTurn(key, said: typed, alreadyShown: true);
      case 'several_needs':
        final needs = askodoxSplitNeeds(typed);
        if (needs.length < 2) return null;
        _lastSearchGate = 'search (brain: several needs)';
        await _searchSeveralNeeds(needs, speakResponse, text);
        return '';
    }
    return null;
  }

  /// D: the AI gave no answer -> today's word rules, in today's order (owner rule: the offline case only).
  Future<({String? reply, bool discuss})> _wordTurnWhenAiSilent(String text,
      {required String typed,
      required bool hasAttachments,
      required String? explicitContext,
      required bool pendingDiscussOnly,
      required Map<String, Object?>? mediaImage,
      required Map<String, Object?>? mediaVideo,
      required String? openOrderId,
      required int relayIssueTurns,
      required bool speakResponse}) async {
    Future<({String? reply, bool discuss})> done(Future<String?> card) async => (reply: await card, discuss: false);
    if (hasAttachments && typed.isNotEmpty && askodoxWantsToList(typed) && (mediaImage != null || mediaVideo != null)) {
      return done(_cardDraftFromMedia(typed, imageAnalysis: mediaImage, videoAnalysis: mediaVideo));
    }
    final signedIn = ref.read(authSessionProvider).user != null;
    if (!hasAttachments && typed.isNotEmpty) {
      // They are answering the app's own question: the card of that job reads the words.
      if (signedIn && askodoxSkillCardKeys.contains(_askedJob)) return done(_skillCardTurn(_askedJob, said: typed, alreadyShown: true));
      if (askodoxLooksLikeJoinAsk(typed)) return done(_cardJoin());
      if (askodoxSellerMode && signedIn && askodoxLooksLikeOrderRule(typed)) {
        final rule = await _cardOrderRule(typed, dryRun: false);
        if (rule != null) return (reply: rule, discuss: false);
      }
      if (signedIn && askodoxLooksLikeService(typed)) {
        final service = await _cardRecharge(typed);
        if (service != null) return (reply: service, discuss: false);
      }
      if (askodoxLooksLikeFare(typed, pending: _farePending) || askodoxLooksLikeTripNeed(typed)) {
        final fare = await _cardFare(typed);
        if (fare != null) return (reply: fare, discuss: false);
      }
      final agent = askodoxChatAgentOf(typed);
      if (agent != null) {
        final answer = await _cardAgent(typed, agent);
        if (answer != null) return (reply: answer, discuss: false);
      }
      if (!askodoxSellerMode && askodoxLooksLikeBusinessTalk(typed)) {
        final biz = await _cardBusiness(typed);
        if (biz != null) {
          if (mounted) _followPlace(_turns.lastIndexWhere((t) => t.isUser), seller: true, shop: await ref.read(askodoxChatBusinessProvider.future) ?? '');
          return (reply: '', discuss: false);
        }
      }
    }
    var discuss = false;
    if (!hasAttachments && askodoxIsSignOff(typed)) {
      final bye = await _cardSignOff(typed);
      if (bye != null) return (reply: bye, discuss: false);
      discuss = true; // no sign-off text: never a search
    }
    final guide = !hasAttachments && askodoxGuidesOn ? askodoxGuideFor(typed) : null;
    if (guide != null && askodoxGuideAvailable(guide)) return (reply: _cardGuide(guide), discuss: false);
    if (!hasAttachments && explicitContext == null && _pendingDraft == null) {
      final tool = _cardTool(typed);
      if (tool != null) return (reply: tool, discuss: false);
    }
    if (!hasAttachments && askodoxAsksDeliveryCapability(typed)) {
      final capability = await _cardCapability(typed);
      if (capability != null) return (reply: capability, discuss: false);
    }
    if (_pendingDraft != null && !askodoxWantsToList(text)) return done(_reviewDraft(text));
    final catalogue = await _catalogueAnswer(text) ?? await _cardCatalogue(text, aiChose: false);
    if (catalogue != null) return (reply: catalogue, discuss: false);
    final actionable = _latestActionableResults();
    if (explicitContext == null && actionable != null && askodoxConfirmsAction(text)) {
      return done(_cardConfirm(text, actionable));
    }
    final latestResults = _latestResults();
    if (explicitContext == null && !pendingDiscussOnly && latestResults != null) {
      final followUp = await _cardFollowUp(text, latestResults);
      if (followUp != null) return (reply: followUp, discuss: false);
    }
    if (openOrderId != null &&
        explicitContext == null &&
        askodoxRouteMessage(text, hasOpenDeal: true, previousIssueTurns: relayIssueTurns) == AskodoxRoute.seller) {
      return done(_cardRelay(openOrderId, text));
    }
    return (reply: null, discuss: discuss);
  }

  /// A ride / parcel price (owner 2026-12-01): 3 estimated prices + the minimum per vehicle; only the distance is
  /// asked when it cannot be found. The card's "find now" starts the AI dispatcher.
  Future<String?> _cardFare(String typed, {String? user}) async {
    AskodoxJson? fare;
    try {
      final here = ref.read(locationControllerProvider).defaultLocation?.point;
      fare = await ref.read(askodoxPosRepositoryProvider).fareEstimate(typed, te: _te,
          lat: here == null || (here.latitude == 0 && here.longitude == 0) ? null : here.latitude,
          lng: here == null || (here.latitude == 0 && here.longitude == 0) ? null : here.longitude);
    } catch (_) {
      fare = null;
    }
    if (!mounted) return null;
    final reply = '${fare?['reply'] ?? ''}';
    if (reply.isEmpty) return null;
    final card = fare?['card'];
    _addCardTurns(user, reply, (i) {
      _farePending = fare?['pending'] == true;
      if (card is Map) _fareByTurn[i] = Map<String, Object?>.from(card);
    });
    return reply;
  }

  /// Recharge / bill through a nearby shop (owner 2026-12-04): number -> operator -> plans -> the SHOP's UPI. The
  /// server's flag decides who may use it ("not switched on" = no card).
  Future<String?> _cardRecharge(String typed) async {
    if (ref.read(authSessionProvider).user == null) return null;
    AskodoxJson? service;
    try {
      service = await ref.read(askodoxPosRepositoryProvider).serviceFlow('start', data: {'text': typed}, te: _te);
    } catch (_) {
      service = null;
    }
    if (!mounted) return null;
    final card = service?['card'];
    if (card is! Map) return null;
    final reply = '${service?['reply'] ?? ''}';
    _addCardTurns(null, reply.isEmpty ? '…' : reply,
        (i) => _serviceByTurn[i] = Map<String, Object?>.from(card));
    return reply;
  }

  /// Owner 2026-12-01: "I want to become a driver / delivery partner" -> the join card (0% commission).
  Future<String?> _cardJoin() async {
    AskodoxJson invite = const {};
    try {
      invite = await ref.read(askodoxPosRepositoryProvider).dispatchJoinInvite(te: _te);
    } catch (_) {}
    if (!mounted) return null;
    final reply = _te
        ? 'తప్పకుండా. ASKODOX లో 0% కమిషన్ — మీ రేటు మీరే చెబుతారు. ఇక్కడే చేరవచ్చు:'
        : askodoxSaid('Sure. 0% commission on ASKODOX — you quote your own rate. Join right here:');
    _addCardTurns(null, reply, (i) => _joinByTurn[i] = invite);
    return reply;
  }

  /// The person's message just before this one ('' = none).
  String _saidBefore(String typed) =>
      _turns.where((t) => t.isUser && t.text.trim() != typed.trim()).map((t) => t.text).lastOrNull ?? '';

  /// A shop owner SAYS his order rule ("రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు"). [dryRun] (the AI chose the card): the
  /// change is shown and saved only on the owner's yes; AI silent = saved at once, as before.
  Future<String?> _cardOrderRule(String typed, {required bool dryRun, String rule = ''}) async {
    if (!askodoxSellerMode || ref.read(authSessionProvider).user == null) return null;
    // Phone test 2026-12-23: the shop in view (never just the first one); a bare "yes" means the rule said just before it.
    AskodoxJson out = const {};
    var shop = '';
    var said = typed;
    try {
      shop = await _shopInView() ?? '';
    } catch (_) {} // shops not loaded: the server takes the person's own shop
    if (!mounted) return null;
    try {
      final repo = ref.read(askodoxPosRepositoryProvider);
      out = await repo.sayOrderRule(said, businessId: shop, te: _te, dryRun: dryRun);
      if (dryRun && rule.isNotEmpty && rule != typed && out['changed'] is List && (out['changed'] as List).isEmpty &&
          out['would_change'] != false) {
        said = rule;
        out = await repo.sayOrderRule(said, businessId: shop, te: _te, dryRun: dryRun);
      }
    } catch (_) {
      out = const {};
    }
    if (!mounted) return null;
    final reply = '${out['reply'] ?? ''}';
    if (reply.isEmpty) return null;
    _addCardTurns(null, reply, (i) {
      if (dryRun && out['would_change'] == true) {
        _setConfirm(i, 'order_rule', (answer) async {
          if (answer == AskodoxConfirmAnswer.edit) return _confirmEditReply(said);
          if (answer != AskodoxConfirmAnswer.yes) return _te ? 'సరే, రూల్ మార్చలేదు.' : askodoxSaid('Okay, the rule was not changed.');
          final saved = await ref.read(askodoxPosRepositoryProvider).sayOrderRule(said, businessId: shop, te: _te);
          return '${saved['reply'] ?? ''}'.trim().isEmpty
              ? (_te ? 'సేవ్ చేశాను.' : askodoxSaid('Saved.'))
              : '${saved['reply']}';
        });
      }
    });
    return reply;
  }

  /// One of the shop's role agents answers from the shop's own records within the person's role (owner
  /// 2026-11-19); no shop / no permission -> null.
  Future<String?> _cardAgent(String typed, String agent) async {
    final answer = await askodoxChatAgentAsk(ref, agent, typed, _te);
    if (!mounted || answer == null) return null;
    _addCardTurns(null, answer);
    return answer;
  }

  /// A chip of a mode was tapped (owner 2026-12-28, "the chips do not work"): a tap is always answered -- the card, or why
  /// it did not come.
  Future<void> _chipTapped(AskodoxSkillCardRequest chip) async {
    final line = await _skillCardTurn(chip.key, said: chip.said, tapped: true);
    if (!mounted || line != null) return;
    final te = _te;
    _addCardTurns(
        null,
        ref.read(authSessionProvider).user == null
            ? askodoxWords(te, 'మీ షాప్ పనులకు ముందు సైన్ ఇన్ చేయండి.', 'Sign in first for your shop work.')
            : const AskodoxPosException('network').message(te));
    _scrollBottom();
  }

  /// A Shop skill as a card in the chat, tied to the shop in view (design section 13). No shop / signed out = null
  /// (the AI's words stand, nothing breaks). [alreadyShown]: the person's words are already a chat turn.
  /// [tapped]: a chip asked for it; its line stands in the chat at once, also while the card is being got ready.
  Future<String?> _skillCardTurn(String key, {String said = '', bool alreadyShown = false, String aiLine = '', bool tapped = false}) async {
    if (ref.read(authSessionProvider).user == null) return null;
    List<AskodoxJson> shops;
    try {
      shops = await ref.read(askodoxMyShopsProvider.future);
    } catch (_) {
      return null;
    }
    if (key == 'shop_purchase_bill') {
      final may = shops.where((s) => askodoxBizAllowed('purchases', s)).toList();
      if (may.isNotEmpty) shops = may;
    }
    // The shop they NAMED for this bill (this message, else the one before it) wins over the shop in view.
    AskodoxJson? named;
    if (key == 'shop_purchase_bill' && shops.length > 1) {
      final before = _turns.reversed.where((t) => t.isUser && t.text != said).take(1).map((t) => t.text).join();
      named = askodoxShopNamed(shops, said) ?? askodoxShopNamed(shops, before);
    }
    // A bill goes to the shop that sells what was said, never "which shop?". Reading every shop's items takes a moment.
    ConversationTurnRecord? waiting;
    if (tapped && key == 'shop_new_bill' && shops.isNotEmpty) {
      _addCardTurns(null, askodoxSkillCardLine(key, te: _te));
      waiting = _turns.last;
      _scrollBottom();
    }
    final bill = key == 'shop_new_bill' ? await _billSpec(shops, said) : null;
    if (!mounted) return null;
    if (waiting != null && (_turns.isEmpty || !identical(_turns.last, waiting))) return waiting.text; // they went on
    final shop = named ?? bill?.business ?? askodoxPickShop(shops, ref.read(askodoxMoneyShopProvider));
    if (shop == null) return null;
    // The card is for another of their businesses than the one on top: the name on top goes with it.
    if (askodoxPlaceOnTop && ref.read(askodoxSellerModeProvider) && '${shop['id']}' != _placeNow.shop) {
      if (tapped) {
        askodoxSetPlace(ref, askodoxPlaceOfShop(shops, '${shop['id']}'));
      } else {
        _followPlace(_turns.lastIndexWhere((t) => t.isUser), seller: true, shop: '${shop['id']}');
      }
    }
    // Nothing said yet and nothing to show: one question in the chat, never an empty box (owner phone test 2026-12-28).
    final question = said.trim().isEmpty && askodoxSkillAllowed(key, shop) ? askodoxSkillQuestion(key, te: _te) : '';
    if (question.isNotEmpty) {
      askodoxWorkNow.ask(key);
      _addCardTurns(null, question);
      if (!alreadyShown) {
        await _store.save(_turns);
        _scrollBottom();
      }
      return question;
    }
    // What the AI answered beside the card is kept (it may be the answer to a question).
    final ownLine = aiLine.isNotEmpty ? aiLine : askodoxSkillCardLine(key, te: _te);
    // Several shops: say which one this is for (the bill card shows it itself).
    final line = shops.length > 1 && bill == null ? '$ownLine\n${_te ? 'షాప్' : askodoxSaid('Shop')}: ${shop['name']}' : ownLine;
    final slot = key == 'shop_purchase_bill' ? AskodoxSkillCardSlot() : null;
    void attach(int i) {
      _skillCardByTurn[i] = bill ?? AskodoxSkillCardSpec(key: key, business: shop, said: said, slot: slot);
      if (slot != null) _openSkillSlot = (turn: i, slot: slot);
    }

    if (waiting == null) {
      _addCardTurns(null, line, attach);
    } else {
      setState(() => attach(_turns.length - 1));
    }
    _cardTopTurn = tapped ? _turns.length - 1 : null;
    if (!alreadyShown) {
      unawaited(_store.save(_turns).catchError((Object _) {}));
      tapped ? _showCardTop() : _scrollBottom();
    }
    return line;
  }

  /// This person's shop work is TALKED about (the server says so with each shop, owner 2026-12-25): no bill card before
  /// the AI; "2 కాఫీ, 3 టీ" goes to the talk, which asks its one yes in words.
  Future<bool> _shopIsTalked() async {
    try {
      return (await ref.read(askodoxMyShopsProvider.future)).any((s) => s['shop_talk'] == true);
    } catch (_) {
      return false;
    }
  }

  /// The bill card for words the shop's own items explain completely; null = the AI should read them.
  Future<AskodoxSkillCardSpec?> _clearBill(String said) async {
    try {
      final shops = await ref.read(askodoxMyShopsProvider.future);
      return await _billSpec(shops, said, clearOnly: true);
    } catch (_) {
      return null;
    }
  }

  /// The bill card for the shop whose own items explain the words best; the shop in view wins a tie. The words fit two
  /// shops and none is in view = the card shows both names, and nothing is billed before the person's tap.
  Future<AskodoxSkillCardSpec?> _billSpec(List<AskodoxJson> shops, String said, {bool clearOnly = false}) async {
    final chosen = ref.read(askodoxMoneyShopProvider);
    final repo = ref.read(askodoxPosRepositoryProvider);
    final first = askodoxPickShop(shops, chosen);
    final may = [
      for (final s in [if (first != null) first, ...shops.where((s) => s['id'] != first?['id'])])
        if (askodoxBizAllowed('sell', s)) s,
    ];
    final menus = await Future.wait([
      for (final s in may)
        AskodoxBillMenu.of(repo, '${s['id']}')
            .timeout(const Duration(seconds: 4))
            .then<AskodoxBillMenu?>((menu) => menu, onError: (Object _) => null),
    ]);
    final plan = askodoxBillPlan(said, menus, before: _saidBeforeBill(said));
    if (plan == null || (clearOnly && !plan.clear)) return null;
    // Nothing said about items: only the shop side may open an empty bill before the AI has read the words.
    if (clearOnly && plan.said == said && plan.empty && !ref.read(askodoxSellerModeProvider)) return null;
    final fit = [for (final i in plan.shops) may[i]];
    return AskodoxSkillCardSpec(
      key: 'shop_new_bill',
      business: fit.first,
      said: plan.said,
      shops: shops.length > 1 ? fit : const [],
      sure: plan.fresh && (fit.length == 1 || '${fit.first['id']}' == chosen),
    );
  }

  /// What the person said just before "make the bill", newest first; a bill card already shown ends it (its items are
  /// billed or dropped).
  List<String> _saidBeforeBill(String said) {
    final out = <String>[];
    var i = _turns.length - 1;
    if (i >= 0 && _turns[i].isUser && _turns[i].text == said) i--; // the words of this very turn
    for (; i >= 0 && out.length < 3; i--) {
      if (_skillCardByTurn[i]?.key == 'shop_new_bill') break;
      if (_turns[i].isUser) out.add(_turns[i].text);
    }
    return out;
  }

  /// The person's own business ("ఈ రోజు ఎంత అమ్మాం?"): the answer, a page, or ONE change waiting for ✓.
  Future<String?> _cardBusiness(String typed, {String? user, bool clearComposer = false}) async {
    final biz = await askodoxChatBusinessAsk(ref, typed, _te);
    if (!mounted || biz == null) return null;
    // A page whose work has a chat card opens as that card, never as the old page (owner 2026-12-23).
    final skill = askodoxSkillCardsOn && biz.confirm.isEmpty ? askodoxSkillOfHubPage[biz.open] : null;
    if (skill != null) {
      setState(() {
        _active = true;
        if (user != null) _turns.add(ConversationTurnRecord(text: user, isUser: true));
      });
      if (clearComposer) _controller.clear();
      final line = await _skillCardTurn(skill, said: typed, alreadyShown: true);
      if (!mounted) return null;
      if (line != null) {
        setState(() => _sending = false);
        _scrollBottom();
        return line;
      }
      user = null; // the words are already in the chat; no shop for the card = the page, as before
    }
    setState(() {
      _active = true;
      if (user != null) _turns.add(ConversationTurnRecord(text: user, isUser: true));
      if (biz.reply.isNotEmpty) _turns.add(ConversationTurnRecord(text: biz.reply, isUser: false));
      _sending = false;
    });
    if (clearComposer) _controller.clear();
    _scrollBottom();
    await askodoxChatBusinessFollowUp(context, ref, biz, _te, say: (line) {
      if (!mounted) return;
      setState(() => _turns.add(ConversationTurnRecord(text: line, isUser: false)));
      _scrollBottom();
    });
    return biz.reply;
  }

  /// "bye" / "good night" (AI silent): a localized sign-off, never a search.
  Future<String?> _cardSignOff(String typed) async {
    String? bye;
    try {
      bye = await ref.read(greetingRepositoryProvider).signoff(
          language: _lang, name: ref.read(authSessionProvider).user?.displayName ?? '');
    } catch (_) {
      bye = null;
    }
    if (!mounted || bye == null) return null;
    _addCardTurns(null, bye);
    return bye;
  }

  /// "How do I upload a video?" (AI silent): ASKODOX shows it on the real screen, step by step.
  String _cardGuide(AskodoxGuideFlow flow) {
    final te = _te;
    final text = te
        ? '${flow.title(true)}: అసలు స్క్రీన్‌పై ఒక్కో స్టెప్ చూపిస్తాను. ప్రతి బటన్ మీరే నొక్కుతారు.'
        : askodoxSaid('I can show you "{0}" on the real screen, step by step. You press every button yourself.', [flow.titleEn]);
    _addCardTurns(null, text, (i) => _guideByTurn[i] = flow);
    return text;
  }

  /// Smart Tools by name (AI silent): the tool opens; an unbuilt tool says so. With results on screen only an
  /// explicit tool name interrupts.
  String? _cardTool(String typed) {
    final toolIntent = askodoxToolIntent(typed);
    if (toolIntent == null || !(toolIntent.explicit || _latestResults() == null)) return null;
    final te = _te;
    final route = toolIntent.route;
    final name = toolIntent.tool.name(te);
    final reply = route != null
        ? (te ? '$name తెరుస్తున్నాను.' : askodoxSaid('Opening {0}.', [name]))
        : (te
            ? '$name ఇంకా ASKODOX లో లేదు. మీకు ఏం చేయాలో చెప్పండి, పని చేసే టూల్ ఉంటే తెరుస్తాను.'
            : askodoxSaid('{0} is not in ASKODOX yet. Tell me what you want to do: if a tool that works fits it, I open it.', [name]));
    _addCardTurns(null, reply);
    if (route != null) unawaited(context.push(route));
    return reply;
  }

  /// "Can you deliver food?" / "I can work as a delivery partner": answered from the category tree with the real
  /// next step -- never a product search.
  Future<String?> _cardCapability(String typed) async {
    AskodoxTaxonomyMatch? match;
    try {
      match = await ref.read(askodoxTaxonomyRepositoryProvider).resolve(typed);
    } catch (_) {
      match = null;
    }
    if (!mounted || match == null) return null;
    final fits = match.provider
        ? match.actions.contains('join_as_partner')
        : match.actions.any((a) => a == 'request_delivery' || a == 'request_ride');
    return fits ? _answerCapability(match) : null;
  }

  /// A follow-up about the results ON SCREEN (AI silent): compare / cheapest / directions from the shown rows.
  Future<String?> _cardFollowUp(String text, AskodoxChatResults latestResults) async {
    final followUp = askodoxFollowUpIntent(text);
    if (followUp == AskodoxFollowUp.directions) {
      final target = [
        for (final m in askodoxComparableRows(latestResults.matches))
          if (askodoxDirectionsUri(m) != null) m,
      ].firstOrNull;
      if (target == null) return null;
      var opened = false;
      try {
        opened = await launchUrl(askodoxDirectionsUri(target)!, mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
      if (!mounted) return null;
      final reply = opened
          ? (_te ? '${target.title} కి దారి Google Maps లో తెరుస్తున్నాను.' : askodoxSaid('Opening directions to {0} in Google Maps.', [target.title]))
          : (_te
              ? 'Google Maps తెరవలేకపోయాను. ${target.title} కార్డ్‌లో "దారి" నొక్కండి.'
              : askodoxSaid('Could not open Google Maps. Tap Directions on the {0} card.', [target.title]));
      _addCardTurns(null, reply);
      return reply;
    }
    if (followUp == null) return null;
    final answer = askodoxAnswerFollowUp(followUp, latestResults.matches, te: _te, budget: askodoxFollowUpBudget(text));
    if (answer == null) return null;
    _addCardTurns(null, answer);
    return answer;
  }

  void _parkDeal(UniversalDeal deal) {
    final key = deal.subject?.trim();
    if (key == null || key.isEmpty) return;
    _parkedDeals[key] = ref.read(universalDealControllerProvider.notifier).encodeDeal(deal);
  }

  UniversalDeal? _parkedFor(String? subject) {
    if (subject == null || subject.trim().isEmpty) return null;
    for (final entry in _parkedDeals.entries) {
      if (askodoxSameNeed(entry.key, subject)) {
        return ref.read(universalDealControllerProvider.notifier).decodeDeal(Map<String, dynamic>.from(entry.value));
      }
    }
    return null;
  }

  /// App-side facts for the admin flow trace (no personal data beyond what
  /// the customer typed): query, AI intent, categories, questions asked and
  /// the answers remembered.
  Map<String, Object?> _traceFor(UniversalDeal deal, {List<String>? categories}) {
    final questions = <String>[];
    final answers = <String>[];
    for (var i = 0; i < _turns.length; i++) {
      final turn = _turns[i];
      if (!turn.isUser && turn.text.trim().endsWith('?')) {
        questions.add(turn.text.trim());
        if (i + 1 < _turns.length && _turns[i + 1].isUser) answers.add(_turns[i + 1].text.trim());
      }
    }
    final lastUser = _turns.lastWhere((t) => t.isUser, orElse: () => ConversationTurnRecord(text: deal.rawText, isUser: true));
    return {
      'query': lastUser.text,
      // The conversation language (admin traces + Revenue Center breakdown).
      'language': _lang,
      // Attachments on the latest customer turn: kind + backend reference only.
      'attachments': [
        for (final a in lastUser.attachments) {'kind': a['kind'] ?? '', 'id': a['id'] ?? ''},
      ],
      'intent': _lastDecision?.action.isNotEmpty == true ? _lastDecision!.action : deal.intent.name,
      'domain': _lastDecision?.domain ?? deal.category,
      'categories': categories ?? [if (deal.subject != null) deal.subject!],
      'questions': questions.reversed.take(10).toList().reversed.toList(),
      'answers': answers.reversed.take(10).toList().reversed.toList(),
      // Context-scoped role, what is still unknown, and the place used.
      'active_role': ref.read(askodoxRoleProvider).active.name,
      'ui_language': Localizations.localeOf(context).languageCode,
      'missing_slots': deal.missingForMatch,
      // Why this search ran (search-readiness gate) and the brain's state.
      'search_gate': _lastSearchGate,
      if (_lastDecision?.facts.isNotEmpty ?? false) 'brain_facts': _lastDecision!.facts,
      if (_lastDecision?.unknownCritical.isNotEmpty ?? false) 'brain_unknown': _lastDecision!.unknownCritical,
      'location_used': deal.location.label?.trim().isNotEmpty == true
          ? deal.location.label
          : (deal.location.latitude != null ? 'GPS point (not named)' : 'none'),
    };
  }

  Future<void> _searchSeveralNeeds(List<AskodoxNeedSegment> needs, bool speakResponse, String text) async {
    const brain = UniversalDealBrain();
    final notifier = ref.read(universalDealControllerProvider.notifier);
    final location = ref.read(locationControllerProvider).defaultLocation;
    final deals = [
      for (final need in needs)
        brain.capture('i want to buy ${need.subject}').copyWith(
          subject: need.subject,
          price: need.budget.max ?? need.budget.min,
          dynamicFields: {
            if (need.budget.min != null) 'budget_min': need.budget.min,
            if (need.budget.max != null) 'budget_max': need.budget.max,
          },
          location: location == null
              ? null
              : DealLocation(
                  label: location.address.trim().isNotEmpty ? location.address.trim() : location.name.trim(),
                  latitude: location.point.latitude,
                  longitude: location.point.longitude,
                ),
        ),
    ];
    final subjects = [for (final n in needs) n.subject];
    _setStatus('many', count: needs.length);
    final results = await Future.wait([
      for (final deal in deals) _findUniversalMatches(deal, categories: subjects),
    ]);
    if (!mounted) return;
    final intro = _te
        ? 'మీ ${needs.length} అవసరాలను వేర్వేరుగా వెతికాను — ప్రతి దానికి దాని బడ్జెట్‌తో:'
        : askodoxSaid('I searched for your {0} needs one by one, each with its own budget:', [needs.length]);
    setState(() {
      _turns.add(ConversationTurnRecord(text: intro, isUser: false));
      for (var i = 0; i < needs.length; i++) {
        _turns.add(ConversationTurnRecord(
          text: '${needs[i].subject} · ${needs[i].budget.label()}',
          isUser: false,
        ));
        final index = _turns.length - 1;
        _resultsByTurn[index] = results[i];
        _dealByTurn[index] = deals[i];
        _parkedDeals[needs[i].subject] = notifier.encodeDeal(deals[i]);
      }
      _sending = false;
    });
    // No single active deal: a follow-up names the category it is about.
    notifier.reset();
    _keepChat();
    _scrollBottom();
    if (speakResponse) await _speakReply(intro, userText: text);
  }

  /// The person's answer to the catalogue ASKODOX offered ("all" / "yes" / "no" / a category name), or null when
  /// the words are not about it. Owner 2026-12-11: the side switches to "my business" and the editor opens only on
  /// this yes -- never on the ask itself.
  Future<String?> _catalogueAnswer(String text) async {
    final open = _catalogue;
    if (open == null) return null;
    String? reply;
    var openEditor = false;
    final short = askodoxCatalogueReply(text);
    final named = [
      for (final c in open.categories)
        if (c.names.values.any((n) => n.trim().isNotEmpty && text.toLowerCase().contains(n.toLowerCase()))) c.key,
    ];
    if (short == AskodoxCatalogueReply.all) {
      _catalogueSelected
        ..clear()
        ..addAll(open.categories.map((c) => c.key));
      reply = askodoxCatalogueSelectedReply(open, _catalogueSelected, _lang);
      openEditor = true;
    } else if (short == AskodoxCatalogueReply.yes) {
      if (_catalogueSelected.isEmpty) _catalogueSelected.addAll(open.categories.map((c) => c.key));
      reply = askodoxCatalogueSelectedReply(open, _catalogueSelected, _lang);
      openEditor = true;
    } else if (short == AskodoxCatalogueReply.no) {
      reply = askodoxCatalogueClosedReply(_lang);
      _catalogue = null;
      _catalogueTurn = null;
      _catalogueAskTurn = null;
      _catalogueSelected.clear();
    } else if (named.isNotEmpty) {
      _catalogueSelected.addAll(named);
      reply = askodoxCatalogueSelectedReply(open, _catalogueSelected, _lang);
    }
    if (reply == null || !mounted) return reply;
    // A ready catalogue for one's own shop IS acting as a Seller -- switched on the person's own yes.
    final active = ref.read(askodoxRoleProvider).active;
    String? roleNotice;
    if (openEditor && !askodoxSupplyRoles.contains(active)) {
      ref.read(askodoxRoleProvider.notifier).setActive(AskodoxUserRole.seller);
      roleNotice = askodoxRoleChangedMessage(active, AskodoxUserRole.seller, telugu: _te);
    }
    final said = reply;
    setState(() {
      if (roleNotice != null) _roleNoticeByTurn[_turns.length - 1] = roleNotice;
      _turns.add(ConversationTurnRecord(text: said, isUser: false));
      if (_catalogue != null) _catalogueAskTurn = _turns.length - 1;
      _sending = false;
    });
    if (openEditor) unawaited(_openCatalogueEditor());
    return said;
  }

  /// A ready-made catalogue for the person's kind of shop, OFFERED (yes / no). [aiChose] = the AI chose the card;
  /// otherwise (AI silent) the old words decide. Null = not about a catalogue.
  Future<String?> _cardCatalogue(String text, {required bool aiChose}) async {
    final active = ref.read(askodoxRoleProvider).active;
    if (!aiChose && !askodoxWantsSellerCatalogue(text, active)) return null;
    final repo = ref.read(askodoxCatalogueRepositoryProvider);
    final key = askodoxCatalogueTemplateFor(text) ??
        ref.read(askodoxUserProfileProvider).valueOrNull?.businessCategory;
    final template = key == null ? null : await repo.template(key);
    if (!mounted) return null;
    String reply;
    if (template == null) {
      final available = await repo.templates();
      if (!mounted) return null;
      reply = askodoxCatalogueNoTemplateReply([for (final t in available) t.names[_lang] ?? t.names['en'] ?? t.key],
          _lang, asked: key != null);
    } else {
      _catalogue = template;
      _catalogueSelected.clear();
      reply = askodoxCatalogueOfferReply(template, _lang);
    }
    final said = reply;
    setState(() {
      _turns.add(ConversationTurnRecord(text: said, isUser: false));
      if (_catalogue != null) {
        _catalogueTurn = _turns.length - 1;
        _catalogueAskTurn = _turns.length - 1;
      }
      _sending = false;
    });
    return said;
  }

  Future<void> _openCatalogueEditor() async {
    final template = _catalogue;
    if (template == null || _catalogueSelected.isEmpty) return;
    if (ref.read(authSessionProvider).user == null) {
      await context.push<bool>('/onboarding?signin=1');
      if (!mounted || ref.read(authSessionProvider).user == null) return;
    }
    AskodoxUserProfile? profile;
    try {
      profile = await ref.read(askodoxUserProfileProvider.future);
    } catch (_) {
      profile = null; // offline: the seller types the shop details
    }
    if (!mounted) return;
    final result = await showModalBottomSheet<AskodoxCataloguePublishResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AskodoxCatalogueEditorSheet(
        template: template,
        categoryKeys: Set.of(_catalogueSelected),
        lang: _lang,
        shopName: profile?.businessName ?? profile?.name,
        shopAddress: profile?.businessAddress ?? profile?.address ?? ref.read(locationControllerProvider).headerLocation,
      ),
    );
    if (result == null || !mounted) return;
    ref.invalidate(askodoxUserProfileProvider);
    setState(() {
      _turns.add(ConversationTurnRecord(text: askodoxCataloguePublishedReply(result, _lang), isUser: false));
      _companionError = !result.ok;
      _actionConfirmed = result.ok && result.published > 0;
      if (result.ok) {
        _catalogue = null;
        _catalogueTurn = null;
        _catalogueSelected.clear();
      }
    });
    _keepChat();
    _scrollBottom();
  }

  /// Typed confirmation -> the shared executor (same endpoint, same order
  /// id as the button). The reply states the real outcome only.
  Future<String> _cardConfirm(String text, AskodoxChatResults results,
      {UniversalMatch? target, bool addTurn = true}) async {
    target ??= askodoxPickTarget(text, results.local, focused: _focusedMatch);
    String reply;
    if (target == null) {
      reply = _te ? 'పంపడానికి ASKODOX లో ఎవరూ లేరు.' : askodoxSaid('There is no ASKODOX option to send a request to.');
    } else if (chatResultActionFor(target) == ChatResultAction.ondcCart) {
      // ONDC shop (owner 2026-12-19): a typed "yes / order it" opens the same order sheet as the card's Cart button;
      // the order itself waits for the yes inside it (the shop's real price first).
      _focusedMatch = target;
      unawaited(askodoxOpenOndcSheet(context, target, te: _te));
      reply = _te
          ? '"${target.title}" కి షాప్ అసలు ధర అడుగుతున్నాను. చూసి అవును అనండి.'
          : askodoxSaid('Asking the shop for the real price of "{0}". Check it and say yes.', [target.title]);
    } else if (_requestSentMatchKeys.contains(_matchKey(results.dealId, target))) {
      final orderId = _orderByMatchKey[_matchKey(results.dealId, target)];
      reply = _te
          ? '"${target.title}" కి రిక్వెస్ట్ ఇప్పటికే పంపాను${orderId == null ? '' : ' (#$orderId)'}. వారి జవాబు కోసం చూస్తున్నాను.'
          : askodoxSaid('Your request to "{0}" was already sent{1}. Waiting for their reply.', [target.title, orderId == null ? '' : ' (#$orderId)']);
    } else {
      _traceEvent(results, 'action_attempted',
          {'action': chatResultActionFor(target).name, 'title': target.title, 'via': 'chat'});
      final result = await askodoxExecuteMatchAction(
        ref,
        match: target,
        dealId: results.dealId,
        telugu: _te,
        requestContext: _requestContextFor(results.dealId),
        question: _pendingSellerQuestion,
      );
      _traceEvent(results, 'action_result', {
        'action': chatResultActionFor(target).name,
        'ok': result.success,
        if (result.order?.id != null) 'order_id': result.order!.id,
        if (!result.success) 'reason': result.needsSignIn ? 'sign_in_required' : (result.message ?? 'failed'),
      });
      if (result.needsSignIn) {
        _pendingSignInAction = (text: text, results: results, target: target);
      }
      if (result.success) {
        _focusedMatch = target; // "order it" next time means this option
        _onRequestSent(results.dealId, target, result.order?.id);
        final id = result.order?.id;
        reply = _te
            ? '"${target.title}" కి రిక్వెస్ట్ పంపాను${id == null ? '' : ' (#$id)'}. వారు ఒప్పుకున్నాకే డీల్ ఖాయం అవుతుంది, కాంటాక్ట్ వివరాలు కనిపిస్తాయి.'
            : askodoxSaid('Request sent to "{0}"{1}. It becomes a confirmed deal -- and contact details are shared -- only after they accept.', [target.title, id == null ? '' : ' (#$id)']);
      } else {
        reply = result.message ?? (_te ? askodoxTalk('అభ్యర్థన పంపడం సాధ్యం కాలేదు.') : askodoxWordsFor('Unable to send this request.'));
      }
    }
    if (!mounted) return reply;
    setState(() {
      if (addTurn) {
        _turns.add(ConversationTurnRecord(text: reply, isUser: false));
        if (_pendingSignInAction != null) _signInTurn = _turns.length - 1;
      }
      _dealRefreshTick++;
      _sending = false;
    });
    return reply;
  }

  /// Phone + OTP sign-in, then the pending action runs exactly as asked.
  Future<void> _signInAndRetry() async {
    final pending = _pendingSignInAction;
    if (pending == null) return;
    await context.push<bool>('/onboarding?signin=1');
    if (!mounted || ref.read(authSessionProvider).user == null) return;
    setState(() {
      _pendingSignInAction = null;
      _signInTurn = null;
      _sending = true;
    });
    _focusedMatch = pending.target;
    _traceEvent(pending.results, 'auth_resumed', {'title': pending.target.title, 'via': 'sign_in'});
    final reply = await _cardConfirm(pending.text, pending.results, target: pending.target);
    if (!mounted) return;
    await _finishCardTurn(reply, pending.text, false);
  }

  /// No ASKODOX provider has this yet: create a real referral invite (code
  /// + share text with the benefits of joining) the customer can forward.
  Future<void> _referProvider(int turnIndex, AskodoxChatResults results, {bool afterSignIn = false}) async {
    final deal = _dealByTurn[turnIndex] ?? ref.read(universalDealControllerProvider).deal;
    final referral = await ref.read(growthRepositoryProvider).refer(
          category: deal?.subject ?? deal?.category ?? '',
          area: deal?.location.label ?? '',
          dealId: results.dealId,
        );
    // A guest signs in (real OTP), then the SAME referral continues with the
    // same category/place/request -- never a dead end.
    if (referral == null &&
        !afterSignIn &&
        ref.read(authSessionProvider).user == null &&
        mounted &&
        GoRouter.maybeOf(context) != null) {
      await context.push<bool>('/onboarding?signin=1');
      if (mounted && ref.read(authSessionProvider).user != null) {
        return _referProvider(turnIndex, results, afterSignIn: true);
      }
      if (!mounted) return;
    }
    String reply;
    if (referral == null) {
      reply = _te
          ? 'ఎవరినైనా సూచించడానికి సైన్ ఇన్ చేయండి (రిఫరల్ మీ పేరుతో నమోదవుతుంది).'
          : askodoxSaid('Sign in to refer someone (the referral is recorded in your name).');
    } else {
      unawaited(Clipboard.setData(ClipboardData(text: referral.shareText)).catchError((_) {}));
      // WhatsApp (or the phone's share/browser) opens with the invite ready;
      // the reply never waits on the other app.
      unawaited(launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(referral.shareText)}'),
              mode: LaunchMode.externalApplication)
          .then((_) {}, onError: (_) {}));
      reply = _te
          ? 'రిఫరల్ కోడ్ ${referral.code} సిద్ధం -- WhatsAppలో పంపండి. సందేశం కాపీ అయింది.'
          : askodoxSaid('Referral code {0} is ready -- send it on WhatsApp. The message is copied too.', [referral.code]);
    }
    if (!mounted) return;
    setState(() => _turns.add(ConversationTurnRecord(text: reply, isUser: false)));
    _keepChat();
    _scrollBottom();
  }

  /// "Tell me when it is available": one watch for this need; one push when a
  /// matching listing appears (backend availability_watch.py). A guest signs
  /// in first (real OTP), then the same watch is saved.
  Future<void> _notifyWhenAvailable(int turnIndex, AskodoxChatResults results, {bool afterSignIn = false}) async {
    final deal = _dealByTurn[turnIndex] ?? ref.read(universalDealControllerProvider).deal;
    final subject = (deal?.subject ?? deal?.category ?? '').trim();
    if (subject.isEmpty) return;
    final repo = ref.read(availabilityWatchRepositoryProvider);
    if (!repo.signedIn && !afterSignIn && mounted && GoRouter.maybeOf(context) != null) {
      await context.push<bool>('/onboarding?signin=1');
      if (mounted && ref.read(authSessionProvider).user != null) {
        return _notifyWhenAvailable(turnIndex, results, afterSignIn: true);
      }
      if (!mounted) return;
    }
    Map<String, Object?>? saved;
    try {
      saved = await ref.read(availabilityWatchRepositoryProvider)
          .watch(subject, location: deal?.location.label ?? '', category: deal?.category ?? '');
    } catch (_) {}
    askodoxTestLog('tap', detail: {'action': 'notify_when_available', 'saved': saved != null});
    final reply = saved == null
        ? (_te ? 'సైన్ ఇన్ చేసిన తర్వాతే అలర్ట్ పెట్టగలను.' : askodoxSaid('Sign in first so I can set the alert.'))
        : (_te
            ? '"$subject" దొరికినప్పుడు నోటిఫికేషన్ పంపుతాను (30 రోజుల వరకు).'
            : askodoxSaid('I will send you a notification when "{0}" is available (for up to 30 days).', [subject]));
    if (!mounted) return;
    setState(() => _turns.add(ConversationTurnRecord(text: reply, isUser: false)));
    _keepChat();
    _scrollBottom();
  }

  /// "Seller/provider? Join ASKODOX": continue IN THIS chat as the supply
  /// side of the same need -- category and place prefilled, the Buyer role
  /// kept (roles are additive), sign-in only when the listing is saved.
  Future<void> _joinAsProvider(int turnIndex, AskodoxChatResults results) async {
    final deal = _dealByTurn[turnIndex] ?? ref.read(universalDealControllerProvider).deal;
    final subject = (deal?.subject ?? deal?.category ?? '').trim();
    final place = (deal?.location.label ?? ref.read(locationControllerProvider).headerLocation ?? '').trim();
    final service = deal?.intent == DealIntent.needService || deal?.intent == DealIntent.bookAppointment;
    // One composition rule for "<thing> in <place>" -- never repeated, never
    // mixed connectors (real-phone: "Vuyyuru, Andhra Pradeshలో in Vuyyuru...").
    final what = askodoxWithPlace(subject, place, _te ? 'te' : 'en');
    final text = _te
        ? (service ? 'నేను $what సర్వీస్ ఇస్తాను' : 'నేను $what అమ్ముతాను')
        : (service ? 'I provide ${askodoxWithoutPlace(subject, place)} service'
                '${place.isEmpty ? '' : ' in ${askodoxShortPlace(place)}'}' : 'I sell $what');
    await _send(text.replaceAll(RegExp(r'\s+'), ' ').trim());
  }

  bool _saysNearMe(String text) =>
      RegExp(r'\b(near me|nearby|around me|my location|current location|here)\b|నా దగ్గర|దగ్గరలో|मेरे पास',
              caseSensitive: false)
          .hasMatch(text);

  /// A search whose place came from the user's words (not the header /
  /// device place) becomes the conversation's requested place.
  void _rememberRequestedPlace(DealLocation location, String? headerLabel) {
    final label = location.label?.trim() ?? '';
    if (label.isEmpty || askodoxIsNearMePhrase(label)) return;
    final header = (headerLabel ?? '').trim().toLowerCase();
    if (header.isNotEmpty && (header == label.toLowerCase() || header.contains(label.toLowerCase()))) return;
    _requestedPlace = location;
  }

  /// The answer to [asked] was found wrong after it went out: the right one comes under it, in the same chat, said aloud when
  /// that turn was spoken (owner 2026-12-29).
  Future<void> _putRightLater(String checkId, String asked, bool spoken) async {
    final chat = _conversationId;
    bool here() => mounted && _conversationId == chat;
    final words = await askodoxAnswerFix(ref.read(askodoxSignedApiProvider), checkId, wanted: here);
    if (words == null) return;
    // Another question is being answered now: after that one.
    for (var n = 0; n < 60 && here() && _sending; n++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (!here() || _sending) return;
    final mine = _turns.lastIndexWhere((t) => t.isUser && t.text.trim() == asked.trim());
    final newest = _turns.isEmpty ? '' : _turns.lastWhere((t) => t.isUser, orElse: () => _turns.last).text;
    final stillLast = newest.trim() == asked.trim();
    final open = _turns.length - 1;
    // A card or a question at the end waits for their answer: a line after it would take that answer away. The right words
    // then stand inside the wrong answer itself.
    final waits = _confirmByTurn.containsKey(open) || _skillCardByTurn.containsKey(open) || _calcByTurn.containsKey(open) ||
        _chatBillByTurn.containsKey(open) || _calcPending || _cartAskTurn == open || _draftAskTurn == open || _catalogueAskTurn == open ||
        _pendingClarification != null;
    setState(() {
      if (!waits) {
        _turns.add(ConversationTurnRecord(text: stillLast ? words : '“${asked.trim()}”\n$words', isUser: false));
      } else if (mine >= 0 && mine + 1 < _turns.length && !_turns[mine + 1].isUser) {
        final old = _turns[mine + 1];
        _turns[mine + 1] = ConversationTurnRecord(
            text: '${old.text}\n\n$words', isUser: false, attachments: old.attachments, context: old.context);
      }
    });
    _keepChat();
    if (!waits) _scrollBottom(answered: true);
    // Aloud only when nothing newer was asked, nobody pressed Stop, and never over the person's own words.
    if (spoken && stillLast && !waits && !_liveStopped &&
        (_voicePhase == _VoicePhase.speaking || (_voicePhase == _VoicePhase.idle && !_talkMode))) {
      _liveReset(userText: asked);
      await _speakReply(words, userText: asked);
    }
  }

  Future<void> _replyAndSave(String reply, bool speakResponse, String userText) async {
    if (!mounted) return;
    setState(() {
      _turns.add(ConversationTurnRecord(text: reply, isUser: false));
      _sending = false;
    });
    _keepChat();
    _scrollBottom();
    if (speakResponse) await _speakReply(reply, userText: userText);
  }

  /// Photo/video + "sell this": a real catalog draft built only from what
  /// the analysis and the seller said; missing details are asked, never
  /// invented.
  Future<String> _cardDraftFromMedia(String text,
      {Map<String, Object?>? imageAnalysis, Map<String, Object?>? videoAnalysis}) async {
    final draft = await ref.read(growthRepositoryProvider).draftListing(
          text: text, imageAnalysis: imageAnalysis, videoAnalysis: videoAnalysis);
    String reply;
    if (draft == null) {
      reply = _te
          ? 'లిస్టింగ్ డ్రాఫ్ట్ చేయడానికి సైన్ ఇన్ చేయండి, లేదా వస్తువు గురించి ఒక చిన్న వివరణ ఇవ్వండి.'
          : askodoxSaid('Sign in to draft a listing, or add a short description of the item.');
    } else {
      _pendingDraft = draft;
      final missing = draft.missing.where((m) => m != 'subject').map(_draftFieldLabel).join(', ');
      // The example uses the seller's own active place, never a fixed city.
      final area = ref.read(locationControllerProvider).headerLocation;
      reply = _te
          ? 'డ్రాఫ్ట్ సిద్ధం: "${draft.title}". ${missing.isEmpty ? '' : 'ఇంకా కావాలి: $missing. '}ధర చెప్పండి (ఉదా: ₹3200, స్టాక్‌లో ఉంది${area == null ? '' : ', $area'}).'
          : askodoxSaid('Draft ready: "{0}". {1}Tell me the price (e.g. "₹3200, in stock{2}") to publish.', [draft.title, missing.isEmpty ? '' : askodoxSaid('Still needed: {0}. ', [missing]), area == null ? '' : ', $area']);
    }
    if (!mounted) return reply;
    _addCardTurns(null, reply, (i) => _draftAskTurn = draft == null ? null : i);
    return reply;
  }

  String _draftFieldLabel(String field) => switch (field) {
        'price' => _te ? 'ధర' : 'price',
        'stock_status' => _te ? 'స్టాక్' : 'stock',
        'location_label' => _te ? 'స్థలం' : 'location',
        _ => field,
      };

  /// The seller's review answer ("₹3200, in stock, Vijayawada") publishes
  /// the draft through the SAME listing creation as "list my product".
  Future<String> _reviewDraft(String text) async {
    final draft = _pendingDraft!;
    final lower = text.toLowerCase();
    if (RegExp(r'\b(cancel|discard|stop)\b|వద్దు').hasMatch(lower)) {
      _pendingDraft = null;
      _draftAskTurn = null;
      final reply = _te ? 'డ్రాఫ్ట్ రద్దు చేశాను.' : askodoxSaid('Draft discarded.');
      _addCardTurns(null, reply);
      return reply;
    }
    final budget = askodoxBudgetRange(text);
    final price = budget.max ?? budget.min ?? (draft.draft['price'] as num?)?.toDouble();
    if (price == null) {
      final reply = _te ? 'లిస్ట్ చేయడానికి ధర చెప్పండి (ఉదా: ₹3200).' : askodoxSaid('Tell me the price to publish (e.g. ₹3200).');
      _addCardTurns(null, reply, (i) => _draftAskTurn = i);
      return reply;
    }
    final place = RegExp(r'\b(?:in|at)\s+([A-Za-z][A-Za-z ]{2,40})').firstMatch(text)?.group(1)?.trim();
    final stock = RegExp(r'out of stock|sold out', caseSensitive: false).hasMatch(text)
        ? 'OUT_OF_STOCK'
        : RegExp(r'in stock|available|ఉంది', caseSensitive: false).hasMatch(text)
            ? 'IN_STOCK'
            : null;
    final location = place ?? ref.read(locationControllerProvider).defaultLocation?.name;
    final fields = <String, Object?>{
      'price': price,
      if (stock != null) 'stock_status': stock,
      if (location != null && location.trim().isNotEmpty) 'location_label': location.trim(),
    };
    // Owner 2026-12-11 (design §4.1 C6): the draft goes up only on the seller's yes.
    _draftAskTurn = null;
    final ask = _te
        ? '"${draft.title}" ₹${price.toStringAsFixed(0)} కి లిస్ట్ చేయాలా?'
        : askodoxSaid('List "{0}" at ₹{1}?', [draft.title, price.toStringAsFixed(0)]);
    _addCardTurns(null, ask, (i) => _setConfirm(i, 'listing', (answer) => _publishDraftAnswer(answer, draft, fields)));
    return ask;
  }

  /// The seller's yes publishes the draft through the SAME listing creation as "list my product"; సరిచెయ్యి keeps
  /// the draft for another price, కాదు throws it away (owner 2026-12-20).
  Future<String> _publishDraftAnswer(AskodoxConfirmAnswer answer, AskodoxCatalogDraft draft, Map<String, Object?> fields) async {
    if (answer == AskodoxConfirmAnswer.edit) {
      return _te ? 'సరే, లిస్ట్ చేయలేదు. వేరే ధర చెప్పండి.' : askodoxSaid('Okay, not listed. Tell me another price.');
    }
    if (answer != AskodoxConfirmAnswer.yes) {
      _pendingDraft = null;
      return _te ? 'సరే, లిస్ట్ చేయలేదు. డ్రాఫ్ట్ తీసేశాను.' : askodoxSaid('Okay, not listed. Draft discarded.');
    }
    final price = (fields['price'] as num).toDouble();
    final listingId = await ref.read(growthRepositoryProvider).publishDraft(draft.id, fields);
    _pendingDraft = null;
    return listingId == null
        ? (_te ? askodoxTalk('ఇప్పుడు ప్రచురించలేకపోయాను; మళ్లీ ప్రయత్నించండి.') : askodoxWordsFor('Could not publish right now; please try again.'))
        : (_te
            ? '"${draft.title}" ₹${price.toStringAsFixed(0)} కి లిస్ట్ అయింది (#$listingId). కొనేవాళ్ళకి ఇప్పుడు కనిపిస్తుంది.'
            : askodoxSaid('Listed "{0}" at ₹{1} (#{2}). Buyers can now find it.', [draft.title, price.toStringAsFixed(0), listingId]));
  }

  /// A route need (parcel / ride) that still misses its pickup or drop.
  bool _routePinsNeeded() {
    final deal = ref.read(universalDealControllerProvider).deal;
    if (deal == null) return false;
    final missing = deal.missingForMatch;
    return missing.contains('from') || missing.contains('to');
  }

  /// Pickup/drop chosen on a real map pin: fills that end (label + real
  /// coordinates), then shows the real road distance and partner quotes
  /// once both ends are pinned. Nothing is asked twice.
  Future<void> _pickRoutePoint({required bool pickup}) async {
    final place = await AskodoxMapPinPicker.open(
      context,
      title: pickup ? (_te ? 'పికప్ ఎక్కడ?' : askodoxSaid('Pickup point')) : (_te ? 'డ్రాప్ ఎక్కడ?' : askodoxSaid('Drop point')),
      here: pickup,
    );
    if (place == null || !mounted) return;
    final notifier = ref.read(universalDealControllerProvider.notifier);
    notifier.setRoutePoint(pickup: pickup, label: place.label, latitude: place.latitude, longitude: place.longitude);
    final deal = ref.read(universalDealControllerProvider).deal;
    final fields = deal?.dynamicFields ?? const <String, Object?>{};
    final lines = <String>[
      pickup
          ? (_te ? 'పికప్: ${place.label}' : askodoxSaid('Pickup set: {0}', [place.label]))
          : (_te ? 'డ్రాప్: ${place.label}' : askodoxSaid('Drop point set: {0}', [place.label])),
    ];
    final hasBoth = fields['from_lat'] is num && fields['to_lat'] is num;
    if (hasBoth) {
      final quote = await ref.read(growthRepositoryProvider).routeQuote(
            AskodoxPlace(latitude: (fields['from_lat'] as num).toDouble(),
                longitude: (fields['from_lng'] as num).toDouble(), label: '${fields['from']}'),
            AskodoxPlace(latitude: (fields['to_lat'] as num).toDouble(),
                longitude: (fields['to_lng'] as num).toDouble(), label: '${fields['to']}'),
          );
      if (quote?.distanceKm != null) {
        lines.add(_te
            ? 'దూరం ~${quote!.distanceKm!.toStringAsFixed(1)} కి.మీ${quote.durationMinutes == null ? '' : ', ~${quote.durationMinutes} నిమి'}.'
            : askodoxSaid('Road distance ~{0} km{1}.', [quote!.distanceKm!.toStringAsFixed(1), quote.durationMinutes == null ? '' : askodoxSaid(', ~{0} min', [quote.durationMinutes])]));
      }
      if (quote != null && quote.quotes.isNotEmpty) {
        final best = quote.quotes.first;
        lines.add(_te
            ? 'నమోదైన డెలివరీ పార్ట్‌నర్ రేటు: ₹${best.quote.toStringAsFixed(0)} (${best.title}).'
            : askodoxSaid('Registered delivery partner rate: ₹{0} ({1}).', [best.quote.toStringAsFixed(0), best.title]));
      } else if (quote != null && quote.note.isNotEmpty) {
        lines.add(quote.note);
      }
    }
    final next = ref.read(universalDealControllerProvider);
    if (next.deal != null && !next.deal!.readyToMatch && next.lastQuestion != null) {
      lines.add(next.lastQuestion!);
    }
    if (!mounted) return;
    setState(() => _turns.add(ConversationTurnRecord(text: lines.join('\n'), isUser: false)));
    _keepChat();
    _scrollBottom();
  }

  /// The ride / parcel / carpool this pinned route asks for, once both ends
  /// are on the map -- the hand-off to the ONE mobility system.
  String? _mobilityHandoffKind() {
    final deal = ref.read(universalDealControllerProvider).deal;
    if (deal == null) return null;
    final fields = deal.dynamicFields;
    if (fields['from_lat'] is! num || fields['to_lat'] is! num) return null;
    return askodoxMobilityKind('${deal.rawText} ${deal.subject ?? ''}');
  }

  /// The ride / parcel the conversation describes, as the ONE shared draft
  /// the Rides & deliveries screen opens with (labels + any map pins).
  MobilityDraft? _mobilityDraftFromChat() {
    final deal = ref.read(universalDealControllerProvider).deal;
    if (deal == null) return null;
    final kind = askodoxMobilityKind('${deal.rawText} ${deal.subject ?? ''}');
    if (kind == null || kind == 'carpool') return null;
    final fields = deal.dynamicFields;
    AskodoxPlace? end(String key) {
      final label = '${fields[key] ?? ''}'.trim();
      if (label.isEmpty) return null;
      final lat = fields['${key}_lat'], lng = fields['${key}_lng'];
      return AskodoxPlace(
          latitude: lat is num ? lat.toDouble() : 0, longitude: lng is num ? lng.toDouble() : 0, label: label);
    }

    final current = ref.read(askodoxMobilityDraftProvider);
    final draft = MobilityDraft(kind: kind, from: end('from'), to: end('to'));
    // Edits made on the Rides screen for this same trip win.
    if (current != null && current.kind == kind) {
      return MobilityDraft(kind: kind, from: current.from ?? draft.from, to: current.to ?? draft.to);
    }
    return draft;
  }

  void _openMobilityForm() {
    final draft = _mobilityDraftFromChat();
    if (draft == null) return;
    ref.read(askodoxMobilityDraftProvider.notifier).state = draft;
    context.push(draft.location);
  }

  /// Sends the pinned route to nearby approved partners. The reply is the
  /// backend's own stage: never "confirmed" until a partner accepts.
  Future<void> _requestMobility(String kind) async {
    if (kind == 'carpool') {
      context.push('/mobility?tab=2');
      return;
    }
    if (ref.read(authSessionProvider).user == null) {
      context.push('/onboarding?signin=1');
      return;
    }
    final fields = ref.read(universalDealControllerProvider).deal?.dynamicFields ?? const <String, Object?>{};
    Map<String, Object?> point(String end) => {
          'label': '${fields[end] ?? ''}',
          'latitude': (fields['${end}_lat'] as num).toDouble(),
          'longitude': (fields['${end}_lng'] as num).toDouble(),
        };
    // The shared draft (edited on the Rides screen) wins over the chat pins.
    final draft = _mobilityDraftFromChat();
    final pickup = draft?.from != null && draft!.from!.latitude != 0 ? askodoxMobilityPoint(draft.from!) : point('from');
    final drop = draft?.to != null && draft!.to!.latitude != 0 ? askodoxMobilityPoint(draft.to!) : point('to');
    setState(() => _sending = true);
    final result = await ref.read(mobilityRepositoryProvider).request(kind: kind, pickup: pickup, drop: drop);
    if (!mounted) return;
    final job = result.data;
    final text = job == null
        ? (_te ? 'రిక్వెస్ట్ వెళ్ళలేదు: ${result.error ?? ''}' : askodoxSaid('Could not send the request: {0}', [result.error ?? '']))
        : [
            job.stage,
            if (job.quote != null)
              _te ? 'అంచనా ₹${job.quote!.round()} (పార్ట్‌నర్ కన్ఫర్మ్ చేస్తారు).' : askodoxSaid('Estimate ₹{0} (the partner confirms the fare).', [job.quote!.round()]),
            _te ? 'ప్రొఫైల్ → రైడ్స్, పార్సెల్స్‌లో ట్రాక్ చేయండి.' : askodoxSaid('Track it in Profile → Rides, parcels & carpool.'),
          ].join('\n');
    setState(() {
      _sending = false;
      _turns.add(ConversationTurnRecord(text: text, isUser: false));
    });
    _keepChat();
    _scrollBottom();
  }

  Future<String> _cardRelay(String orderId, String text) async {
    final amount = askodoxOfferAmount(text);
    String reply;
    try {
      await ref.read(orderLifecycleRepositoryProvider).message(
            orderId,
            amount != null ? 'OFFER' : 'QUESTION',
            text: text,
            amount: amount,
          );
      reply = askodoxSellerRelayReply(offer: amount != null, telugu: _te);
    } catch (error) {
      reply = _te
          ? askodoxTalk('ఇప్పుడు విక్రేతకు పంపలేకపోయాను. దయచేసి మళ్లీ ప్రయత్నించండి.')
          : askodoxWordsFor('I could not reach the seller right now. Please try again.');
    }
    if (!mounted) return reply;
    setState(() {
      _turns.add(ConversationTurnRecord(text: reply, isUser: false));
      _dealRefreshTick++;
      _sending = false;
    });
    return reply;
  }

  /// The structured requirement that travels with a request, so the seller
  /// / provider (and later Customer Care) never ask the customer again.
  Map<String, Object?> _requestContextFor(String? dealId) {
    UniversalDeal? deal;
    _resultsByTurn.forEach((turn, results) {
      if (results.dealId == dealId && _dealByTurn[turn] != null) deal = _dealByTurn[turn];
    });
    final d = deal ?? ref.read(universalDealControllerProvider).deal;
    if (d == null) return {if (dealId != null) 'deal_id': dealId};
    return {
      if (dealId != null) 'deal_id': dealId,
      'subject': d.subject,
      'category': d.category,
      'intent': d.intent.name,
      'quantity': d.quantity,
      'unit': d.unit,
      'budget': d.price,
      'size': d.size,
      'model': d.model,
      'variant': d.variant,
      'quality': d.quality,
      'timing': d.timing,
      'fulfilment': d.fulfilment,
      'location': d.location.label,
      ...d.dynamicFields,
    }..removeWhere((_, value) => value == null || (value is String && value.trim().isEmpty));
  }

  Future<void> _compareMatch(AskodoxChatResults results, UniversalMatch match) async {
    for (final option in results.local) {
      _actionableMatchKeys.add(_matchKey(results.dealId, option));
    }
    _pendingAiContext = 'Compare for the user. Selected: ${askodoxOptionContext(match)}\n'
        'Other options shown:\n${_resultsContext(results)}';
    _pendingDiscussOnly = true;
    // Only a real thing is named in the comparison: a row whose title is a
    // place / price / status label is "this option" instead.
    final label = askodoxComparableLabel(match);
    await _send(_te
        ? (label == null ? 'ఈ ఎంపికను మిగతా ఎంపికలతో పోల్చండి' : '"$label" ని మిగతా ఎంపికలతో పోల్చండి')
        : (label == null ? 'Compare this option with the other options' : 'Compare "$label" with the other options'));
  }

  /// A declined request never dead-ends: the same need, other options.
  void _showAlternatives(String? dealId, List<Map<String, Object?>> rows) {
    final matches = [
      for (final row in rows) UniversalMatch.fromJson(row),
    ].where((m) => m.id.isNotEmpty).toList();
    setState(() {
      _turns.add(ConversationTurnRecord(
        text: matches.isEmpty
            ? (_te
                ? 'ఈ సెల్లర్ ఒప్పుకోలేదు. దీనికి ఇప్పుడు నమోదైనవాళ్ళు వేరే ఎవరూ లేరు; మళ్ళీ వెతకమంటారా?'
                : askodoxSaid('That seller said no. No other seller is registered for the same need right now -- shall I search again?'))
            : (_te
                ? 'ఆ సెల్లర్ ఒప్పుకోలేదు. మీ అవసరం అలాగే ఉంది, దానికి వేరేవి ఇవి:'
                : askodoxSaid('That seller said no. Your request is kept -- here are other options for the same need:')),
        isUser: false,
      ));
      if (matches.isNotEmpty) {
        _resultsByTurn[_turns.length - 1] = AskodoxChatResults(dealId: dealId, matches: matches, searched: true);
      }
    });
    unawaited(_saveSnapshot());
    _scrollBottom();
  }

  /// Seller not responding: Customer Care with the full context.
  Future<void> _dealSupport() async {
    final turn = _turns.lastIndexWhere((t) => !t.isUser);
    if (turn < 0) return;
    setState(() => _supportByTurn[turn] =
        const AskodoxSupportAssessment(AskodoxSupportNeed.immediate, category: 'SELLER_UNRESPONSIVE'));
    await _escalateToSupport(turn);
  }

  Timer? _lipSyncTimer;

  /// Sarvam audio: follow the player's real position so the friend's mouth
  /// stays on the words being heard.
  void _startLipSyncPolling(AskodoxCompanionVoice lips) {
    _lipSyncTimer?.cancel();
    _lipSyncTimer = Timer.periodic(const Duration(milliseconds: 150), (_) async {
      try {
        final progress = await _device.invokeMethod<Map<Object?, Object?>>('replyAudioProgress');
        final position = (progress?['position'] as num?)?.toInt();
        final duration = (progress?['duration'] as num?)?.toInt();
        if (position != null && duration != null && duration > 0) {
          lips.speechProgress(Duration(milliseconds: position), Duration(milliseconds: duration));
        }
      } catch (_) {
        _lipSyncTimer?.cancel();
      }
    });
  }

  /// Speaks the reply with the existing Sarvam Bulbul v3 pipeline
  /// (backend `/api/in-app/voice/speak`); only when Sarvam is unavailable or
  /// the device cannot play its audio does it fall back to device TTS.
  Future<void> _speakReply(String reply,
      {required String userText, bool force = false, bool deviceOnly = false}) async {
    if (_speechMuted && !force) return; // muted: the text reply stays
    reply = askodoxWithoutSources(reply); // source links are read, not spoken
    final markup = reply;
    final chunks = askodoxSpeechChunks(markup, firstMax: askodoxFirstSpeechMax(talk: _talkMode)); // talk: the first words start sooner
    // Owner 2026-11-19: the words appear WITH the voice, not before it -- a short (one-chunk) reply takes the same
    // reveal path as a long one in the real app.
    if (chunks.length > 1 || (askodoxSpeakTypedReplies && chunks.length == 1 && !force && !deviceOnly)) {
      // Replay (force) and resume (deviceOnly) speak the whole text; the turn's own answer goes on from what the
      // live voice already said.
      await _speakChunks(markup, chunks, userText: userText, deviceOnly: deviceOnly, continueLive: !force && !deviceOnly);
      return;
    }
    reply = askodoxPlainReply(reply); // markup is for the eye, never spoken
    final turn = ++_speechTurn;
    _speakingText = reply;
    _speakingUserText = userText;
    _speechRangeStart = 0;
    _speechPaused = false;
    _pausedRemainder = null;
    bool current() => mounted && turn == _speechTurn && _voicePhase == _VoicePhase.speaking;
    final language = askodoxSpeechLanguage(
      reply: reply,
      userText: userText,
      uiTelugu: _te,
    );
    _markReplyReady();
    if (mounted) setState(() => _voicePhase = _VoicePhase.speaking);
    final lips = ref.read(askodoxCompanionVoiceProvider)..speechBegin(reply);
    try {
      // Flag voice.sarvam_tts off -> device TTS only (no Sarvam call).
      final audio = deviceOnly || !ref.read(askodoxFlagProvider('voice.sarvam_tts'))
          ? null
          : await ref
              .read(askodoxReplySpeechServiceProvider)
              .sarvamAudio(reply,
                  locale: language, voice: ref.read(appSettingsProvider).voicePreference.storageValue);
      if (!current()) return;
      if (audio != null) {
        lips.speechBegin(reply);
        _startLipSyncPolling(lips);
        _speakingEngine = 'sarvam';
        final played = await _device.invokeMethod<bool>(
          'playReplyAudio',
          <String, Object?>{'bytes': audio, 'languageCode': language},
        );
        if (played == true) {
          lastReplyVoiceEngine = 'sarvam_bulbul_v3';
          askodoxTestLog('voice', detail: {'engine': 'server_audio', 'chars': reply.length, 'language': language});
          return;
        }
      }
      _lipSyncTimer?.cancel();
      // Cut off by Stop or a newer reply: never fall back to the device voice.
      if (!current()) return;
      lastReplyVoiceEngine = 'device';
      askodoxTestLog('voice', detail: {
        'engine': 'device_fallback',
        'reason': audio == null ? 'no_server_audio' : 'server_audio_not_played',
        'chars': reply.length,
        'language': language,
      });
      final preference = ref.read(appSettingsProvider).voicePreference;
      if (preference != VoicePreference.automatic && !_voiceFallbackNoticeShown && mounted) {
        // Android does not say which device voices are male / female: say
        // once, briefly, that this reply may not match the choice.
        _voiceFallbackNoticeShown = true;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          key: const ValueKey('askodoxVoiceFallbackNotice'),
          duration: const Duration(seconds: 3),
          content: Text(_te
              ? 'ఇప్పుడు ఫోన్ వాయిస్ వాడుతున్నాను, మీరు ఎంచుకున్న వాయిస్ లాగా ఉండకపోవచ్చు.'
              : askodoxSaid("Using the phone's voice right now -- it may not match your voice choice.")),
        ));
      }
      lips.speechBegin(reply);
      _speakingEngine = 'device';
      await _device.invokeMethod<bool>(
        'speakReply',
        <String, Object?>{
          'text': reply,
          'languageCode': language,
          'voicePreference': ref.read(appSettingsProvider).voicePreference.storageValue,
        },
      );
    } catch (_) {
      // The text reply remains available when no voice output works.
    } finally {
      if (turn == _speechTurn) {
        _lipSyncTimer?.cancel();
        lips.speechEnd();
        _speakingEngine = '';
        if (mounted && _voicePhase == _VoicePhase.speaking) {
          setState(() {
            _speechPaused = false;
            _voicePhase = _VoicePhase.idle;
          });
        }
      }
    }
  }



  /// A long reply: ONE voice session that speaks chunk after chunk (the
  /// next chunk's audio is fetched while the current one plays) and reveals
  /// each chunk's text as it is read -- text and voice stay together. Stop /
  /// a newer reply end it; Sarvam pauses in place; device voice resumes with
  /// the rest (see [_pauseSpeaking]).
  Future<void> _speakChunks(String markup, List<({int start, int end})> chunks,
      {required String userText, bool deviceOnly = false, bool continueLive = false}) async {
    final plain = [for (final c in chunks) askodoxPlainReply(markup.substring(c.start, c.end)).trim()];
    var skip = 0;
    var restOfFirst = '';
    // The answer's text was streamed onto the screen already (not a plain final reply).
    final shownWhileWritten = continueLive && (_liveText.isNotEmpty || _liveTurn != null || _liveHeard.isNotEmpty);
    if (continueLive && _liveStopped) {
      _liveVoiceIdle(); // the person pressed Stop: the whole text shows, nothing more is spoken
      return;
    }
    if (continueLive && (_liveTurn != null || _liveHeard.isNotEmpty)) {
      // Speak while writing: the live voice may already have said the first parts of this answer. It finishes the
      // part playing now; the rest goes on from the first part not heard -- never said twice.
      final liveTurn = _liveTurn;
      _liveHalt = true;
      if (liveTurn != null) await _liveDone?.future;
      final heard = _liveHeard;
      _liveHeard = const [];
      if (liveTurn != null && liveTurn != _speechTurn && !_liveFailed) {
        _liveVoiceIdle(); // Stop / mute ended the live voice: the rest is not spoken, the whole text shows
        return;
      }
      var same = 0;
      while (same < heard.length && same < plain.length && heard[same] == plain[same]) {
        same++;
      }
      if (same == heard.length - 1 && same < plain.length && plain[same].length > heard[same].length &&
          plain[same].startsWith(heard[same])) {
        // The final answer added words to the last part heard (e.g. its one next question): only those are said.
        skip = same;
        restOfFirst = plain[same].substring(heard[same].length).trim();
      } else {
        // A slightly changed sentence that was already heard is not repeated; a different answer starts over.
        skip = same == 0 ? 0 : heard.length.clamp(0, plain.length);
      }
      if (skip >= plain.length) {
        _liveVoiceIdle();
        return;
      }
    }
    final turn = ++_speechTurn;
    final whole = askodoxPlainReply(markup);
    final language = askodoxSpeechLanguage(reply: whole, userText: userText, uiTelugu: _te);
    final revealIndex = _turns.lastIndexWhere((t) => !t.isUser && t.text == markup);
    _speakingUserText = userText;
    _speechPaused = false;
    _pausedRemainder = null;
    final guideTurn = askodoxGuideSpeechTurn;
    // A guide / page line that started later, or Home no longer in front, ends this reply's voice (never two voices).
    bool current() =>
        mounted &&
        turn == _speechTurn &&
        _voicePhase == _VoicePhase.speaking &&
        guideTurn == askodoxGuideSpeechTurn &&
        _homeInFront;
    _markReplyReady();
    if (mounted) {
      setState(() {
        _voicePhase = _VoicePhase.speaking;
        // Lite mode: the whole text is already on screen; only the voice is still coming.
        // Owner phone 2026-12-03: a streamed answer is already on screen in full -- hiding it again and re-showing it
        // with the voice looked like the answer going back. Its text stays; only the voice goes on.
        if (revealIndex >= 0 && !AskodoxNetQuality.instance.lite && !shownWhileWritten) {
          _revealTurn = revealIndex;
          _revealNote.value = skip > 0 ? chunks[skip - 1].end : (restOfFirst.isEmpty ? 0 : chunks[skip].start);
        }
        _voiceComingTurn = AskodoxNetQuality.instance.lite && revealIndex >= 0 ? revealIndex : null;
      });
    }
    final lips = ref.read(askodoxCompanionVoiceProvider);
    final useSarvam = !deviceOnly && ref.read(askodoxFlagProvider('voice.sarvam_tts'));
    // Owner 2026-11-21 ("2 voices"): the engine of the FIRST part (ElevenLabs or Sarvam) speaks every later part of
    // this reply. A locked part waits longer on the server instead of switching voices; only if it still gets
    // nothing is any server voice taken (never two voices while the server voice works).
    var lockedEngine = '';
    Future<Uint8List?> fetchAs(String text, String engine) {
      final speech = ref.read(askodoxReplySpeechServiceProvider);
      final voice = ref.read(appSettingsProvider).voicePreference.storageValue;
      return engine.isEmpty
          ? speech.sarvamAudio(text, locale: language, voice: voice)
          : speech.sarvamAudio(text,
              locale: language, voice: voice, engine: engine, timeout: const Duration(seconds: 25));
    }

    // The streamed-early request guessed the language without the user's words: same text = same audio.
    Future<Uint8List?>? early(String text) {
      final earlyKey = _earlyAudio.containsKey('$language|$text')
          ? '$language|$text'
          : _earlyAudio.keys.where((k) => k.endsWith('|$text')).firstOrNull;
      return earlyKey == null ? null : _earlyAudio.remove(earlyKey);
    }

    Future<Uint8List?> fetch(String text) async {
      if (!useSarvam) return null;
      final known = early(text);
      if (known != null) return known;
      if (lockedEngine.isEmpty) return fetchAs(text, '');
      return await fetchAs(text, lockedEngine) ?? await fetchAs(text, '');
    }

    if (restOfFirst.isNotEmpty) plain[skip] = restOfFirst; // what the live voice said is not said again
    try {
      var next = fetch(plain[skip]);
      // Speed fix 3: the second part is asked for together with the first (in the first part's voice once that is
      // known), so it is ready when the short first part ends; later parts stay one ahead.
      Future<Uint8List?>? second;
      if (useSarvam && skip + 1 < chunks.length) {
        final text = plain[skip + 1];
        second = early(text) ?? askodoxLaterPartAudio(first: next, fetch: (engine) => fetchAs(text, engine));
      }
      for (var i = skip; i < chunks.length; i++) {
        final audio = await next;
        if (!current()) return;
        if (_voiceComingTurn != null && mounted) setState(() => _voiceComingTurn = null); // the voice is here
        if (lockedEngine.isEmpty && audio != null) lockedEngine = askodoxAudioEngine[audio] ?? '';
        if (i + 1 < chunks.length) next = i == skip && second != null ? second : fetch(plain[i + 1]);
        final text = plain[i];
        if (text.isEmpty) continue;
        _speakingText = text;
        _speechRangeStart = 0;
        _speechQueue = plain.sublist(i + 1);
        // Opus at ~32 kbps -> seconds of speech; device voice ~13 chars / s.
        final estimate = audio != null
            ? Duration(milliseconds: (audio.length * 8 / 32).round())
            : Duration(milliseconds: (text.length / 13 * 1000).round());
        if (_revealTurn != null) _typeReveal(chunks[i].start, chunks[i].end, estimate);
        lips.speechBegin(text);
        bool played = false;
        if (audio != null) {
          _startLipSyncPolling(lips);
          _speakingEngine = 'sarvam';
          played = await _device.invokeMethod<bool>(
                  'playReplyAudio', <String, Object?>{'bytes': audio, 'languageCode': language}) ==
              true;
          if (played) lastReplyVoiceEngine = 'sarvam_bulbul_v3';
        }
        _lipSyncTimer?.cancel();
        if (!current()) return;
        if (i == skip) {
          askodoxTestLog('voice', detail: {
            'engine': played ? 'server_audio' : 'device_fallback',
            'reason': played ? null : (audio == null ? 'no_server_audio' : 'server_audio_not_played'),
            'chunks': chunks.length,
            'language': language,
          });
        }
        if (!played) {
          lastReplyVoiceEngine = 'device';
          _speakingEngine = 'device';
          await _device.invokeMethod<bool>('speakReply', <String, Object?>{
            'text': text,
            'languageCode': language,
            'voicePreference': ref.read(appSettingsProvider).voicePreference.storageValue,
          });
        }
        if (!current()) return;
      }
    } catch (_) {
      // The text reply stays available when no voice output works.
    } finally {
      if (turn == _speechTurn) {
        _lipSyncTimer?.cancel();
        lips.speechEnd();
        _speakingEngine = '';
        _speechQueue = const [];
        _clearReveal();
        if (mounted && _voiceComingTurn != null) setState(() => _voiceComingTurn = null);
        if (mounted && _voicePhase == _VoicePhase.speaking) {
          setState(() {
            _speechPaused = false;
            _voicePhase = _VoicePhase.idle;
          });
        }
      }
    }
  }

  String _fallbackAssistantReply(bool te) {
    // The server was changing to a new version and the question never reached it: say that, not a filler sentence.
    if (AskodoxServerRestart.instance.waiting.value) return askodoxRestartWords(te ? 'te' : 'en');
    // Owner 2026-12-16 ("remove all the bot words"): no word rule ever writes a ready-made answer here again.
    return te
        ? 'క్షమించండి, ఈ ప్రశ్నకి ఇప్పుడు జవాబు రాలేదు. ఒక్క నిమిషం ఆగి మళ్ళీ పంపండి.'
        : askodoxSaid('Sorry, I could not answer this just now. Please wait a minute and send it again.');
  }

  void _showStreamingReply(String textSoFar) {
    if (!mounted || !_sending) return;
    final arriving = textSoFar.trim().isNotEmpty;
    if (arriving != _answerArriving) {
      setState(() {
        _answerArriving = arriving;
        // A step that ran before the words (web search, thinking) is over once the words come.
        if (arriving && _serverSteps.contains(_statusStep)) _statusStep = null;
      });
    }
    // One-screen answers: only the part before [[more]] is shown big and spoken while it is written; the details
    // arrive as the card. The mark = the spoken part is complete.
    final spoken = askodoxStreamingSpokenPart(textSoFar);
    if (spoken.complete || textSoFar.contains('[[')) {
      textSoFar = spoken.text;
      if (spoken.complete && askodoxSpeakTypedReplies && _streamSpeaks) {
        _liveFeed(textSoFar);
        _liveOnTextDone();
        return;
      }
    }
    if (askodoxSpeakTypedReplies && _streamSpeaks) {
      // A spoken turn in the real app: each finished part is spoken (and shown) while the rest is written.
      _liveFeed(textSoFar);
      return;
    }
    _prefetchFirstSpokenChunk(textSoFar);
    // A spoken turn in the real app: the growing text stays hidden (the "thinking" state shows) and is revealed
    // sentence by sentence as the voice says it.
    if (askodoxSpeakTypedReplies && _streamSpeaks) return;
    _setStreaming(textSoFar.isEmpty ? null : textSoFar);
    // Follow the growing answer without animating on every piece.
    if (textSoFar.length - _streamingScrolledAt >= 80 || _streamingScrolledAt == 0) {
      _streamingScrolledAt = textSoFar.length;
      _scrollBottom();
    }
  }

  /// Once the streamed answer holds a whole first chunk (a second one has begun, so its end can no longer move),
  /// its server audio is requested in the background. Only for spoken turns, once per turn.
  void _prefetchFirstSpokenChunk(String textSoFar) {
    if (!_streamSpeaks || _earlyAudioAsked || _speechMuted) return;
    if (!ref.read(askodoxFlagProvider('voice.sarvam_tts'))) return;
    final markup = askodoxWithoutSources(textSoFar);
    final chunks = askodoxSpeechChunks(markup, firstMax: askodoxFirstSpeechMax(talk: _talkMode));
    if (chunks.length < 2) return;
    final first = askodoxPlainReply(markup.substring(chunks.first.start, chunks.first.end)).trim();
    if (first.isEmpty) return;
    _earlyAudioAsked = true;
    final language = askodoxSpeechLanguage(reply: askodoxPlainReply(markup), userText: '', uiTelugu: _te);
    final audio = ref
        .read(askodoxReplySpeechServiceProvider)
        .sarvamAudio(first, locale: language, voice: ref.read(appSettingsProvider).voicePreference.storageValue);
    _earlyAudio['$language|$first'] = audio.catchError((Object _) => null);
    askodoxTestLog('voice_early', detail: {'chars': first.length, 'language': language});
  }

  /// A new spoken turn starts: nothing queued, nothing heard. A live voice still running from an older turn sees
  /// the bumped speech turn (Stop / the new message) and ends by itself.
  void _liveReset({String userText = ''}) {
    // A live voice still talking from the previous turn is interrupted by the new message (like any reply).
    if (_liveTurn != null) unawaited(_stopSpeaking());
    _liveQueue.clear();
    _liveGen++;
    _liveChunksSeen = 0;
    _liveStarted = 0;
    _liveHalt = false;
    _liveFailed = false;
    _liveStopped = false;
    _liveTextDone = false;
    _liveText = '';
    _liveFirstAudio = null;
    _liveHeard = const [];
    _liveUserText = userText;
  }

  /// The live voice said everything (or was stopped): nothing more to speak for this answer.
  void _liveVoiceIdle() {
    _clearReveal();
    if (mounted && _voicePhase == _VoicePhase.speaking && !_speechPaused) {
      setState(() => _voicePhase = _VoicePhase.idle);
    }
  }

  /// The streamed answer grew ('' = the server replaced it: the part playing now ends, the new answer is spoken
  /// from its start).
  void _liveFeed(String textSoFar) {
    if (textSoFar.isEmpty) {
      if (_liveStarted < _liveQueue.length) _liveQueue.removeRange(_liveStarted, _liveQueue.length);
      _liveGen++;
      _liveChunksSeen = 0;
      _liveTextDone = false;
      _liveText = '';
      _liveFirstAudio = null; // the new answer's first part sets the voice again
      return;
    }
    _liveText = textSoFar;
    _liveQueueParts();
  }

  /// The server says the streamed text is complete: its last part may be spoken now too.
  void _liveOnTextDone() {
    if (!mounted || !_sending || !askodoxSpeakTypedReplies || !_streamSpeaks) return;
    _liveTextDone = true;
    _liveQueueParts();
  }

  // ------------------------------------------------------------------ status line (owner 2026-12-10)

  /// Steps the server announces on the stream (`chat_stages.STAGES`); they end with the answer.
  static const _serverSteps = {'web', 'think', 'draw', 'make_file', 'skill', 'idea', 'video'};

  /// A turn started or ended: no step, no words yet, the "still working" tail starts again.
  void _statusClear({required bool arm}) {
    _statusStep = null;
    _statusSubject = '';
    _statusCount = 0;
    _answerArriving = false;
    if (arm) {
      _statusSlowArm();
    } else {
      _statusSlowTimer?.cancel();
      _statusSlow = false;
    }
  }

  /// One 8 s timer per step: after it the line adds "still working" (never a promise of time).
  void _statusSlowArm() {
    _statusSlowTimer?.cancel();
    _statusSlow = false;
    _statusSlowTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && !_statusSlow && _sending) setState(() => _statusSlow = true);
    });
  }

  /// A real step starts now (a server stage, a search, a picture, a video question).
  void _setStatus(String? step, {String subject = '', int count = 0}) {
    if (!mounted) return;
    setState(() {
      _statusStep = step;
      _statusSubject = subject;
      _statusCount = count;
    });
    _statusSlowArm();
  }

  void _onServerStage(String stage) {
    if (!mounted || !_sending || !_serverSteps.contains(stage)) return;
    _setStatus(stage);
  }

  /// The one thin "what is happening now" line under the conversation, or nothing.
  List<Widget> _statusLines() {
    final sendingAction = ref.watch(askodoxActionsInFlightProvider) > 0;
    if (!_sending && !sendingAction) return const [];
    final step = _sending ? _statusStep : 'sending';
    if (step == null && _answerArriving) return const []; // the words / voice are the progress now
    final text = switch (step) {
      null => askodoxChatLabel('status_understand', _lang),
      'search' => _statusSubject.isEmpty
          ? askodoxChatLabel('status_search_any', _lang)
          : askodoxChatLabel('status_search', _lang).replaceAll('{s}', _statusSubject),
      'many' => askodoxChatLabel('status_many', _lang, count: _statusCount),
      _ => askodoxChatLabel('status_$step', _lang),
    };
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: AskodoxChatStatusLine(
          key: const Key('askodoxChatStatus'),
          step: step ?? 'understand',
          text: text,
          slowText: _statusSlow && _sending ? askodoxChatLabel('status_slow', _lang) : null,
          announce: _voicePhase != _VoicePhase.speaking,
        ),
      ),
    ];
  }

  /// A live search is starting (owner 2026-11-26): the short "let me check" line shows and is said at once, before
  /// the answer's first part. It is never part of the answer: its generation is -1, so it is never counted as heard.
  void _liveOnHold(String line) {
    if (!mounted || !_sending) return;
    if (_liveText.isNotEmpty || _liveQueue.isNotEmpty) return; // the answer already started
    if (_streamingReply == null || _streamingReply!.isEmpty) _setStreaming(line);
    if (!askodoxSpeakTypedReplies || !_streamSpeaks || _speechMuted || _liveHalt) return;
    if (!ref.read(askodoxFlagProvider('voice.sarvam_tts'))) return;
    _liveLanguage = askodoxSpeechLanguage(reply: line, userText: _liveUserText, uiTelugu: _te);
    _liveQueue.add((plain: line, shown: line, gen: -1));
    unawaited(_liveFetch(line));
    if (_liveTurn == null) unawaited(_liveRun());
  }

  /// Queues every finished part (the last one may still grow, unless the text is complete) and starts its audio
  /// at once; the first queued part starts the live voice.
  void _liveQueueParts() {
    // Stopped: parts still streaming in are not voiced (each would be a paid voice nobody hears).
    if (_liveFailed || _liveHalt || _liveStopped || _speechMuted || _liveText.isEmpty) return;
    if (!ref.read(askodoxFlagProvider('voice.sarvam_tts'))) return;
    final markup = askodoxWithoutSources(_liveText);
    final chunks = askodoxSpeechChunks(markup, firstMax: askodoxFirstSpeechMax(talk: _talkMode));
    final ready = _liveTextDone ? chunks.length : chunks.length - 1;
    var added = false;
    for (var i = _liveChunksSeen; i < ready; i++) {
      _liveChunksSeen = i + 1;
      final plain = askodoxPlainReply(markup.substring(chunks[i].start, chunks[i].end)).trim();
      if (plain.isEmpty) continue;
      if (!_liveQueue.any((p) => p.gen == _liveGen)) {
        _liveLanguage =
            askodoxSpeechLanguage(reply: askodoxPlainReply(markup), userText: _liveUserText, uiTelugu: _te);
      }
      _liveQueue.add((plain: plain, shown: markup.substring(0, chunks[i].end), gen: _liveGen));
      unawaited(_liveFetch(plain));
      added = true;
    }
    if (added && _liveTurn == null) unawaited(_liveRun());
  }

  /// One part's server audio, asked for once and shared with [_speakChunks] (`_earlyAudio`). The first part's
  /// engine speaks every later part of this reply (owner 2026-11-21: never two voices in one reply).
  Future<Uint8List?> _liveFetch(String plain) {
    final key = '$_liveLanguage|$plain';
    final known = _earlyAudio[key];
    if (known != null) {
      _liveFirstAudio ??= known;
      return known;
    }
    final speech = ref.read(askodoxReplySpeechServiceProvider);
    final voice = ref.read(appSettingsProvider).voicePreference.storageValue;
    final language = _liveLanguage;
    final first = _liveFirstAudio;
    final gen = _liveGen;
    bool alive() => mounted && !_liveStopped && gen == _liveGen;
    Future<Uint8List?> fetchAs(String engine) => engine.isEmpty
        ? speech.sarvamAudio(plain, locale: language, voice: voice)
        : speech.sarvamAudio(plain, locale: language, voice: voice, engine: engine, timeout: const Duration(seconds: 25));
    final Future<Uint8List?> audio;
    if (first == null) {
      audio = speech.sarvamAudio(plain, locale: language, voice: voice);
      _liveFirstAudio = audio;
      _liveFirstBack = false;
      _liveAheadAsked = 0;
      unawaited(audio.then((_) {}, onError: (Object _) {}).whenComplete(() {
        if (identical(_liveFirstAudio, audio)) _liveFirstBack = true;
      }));
    } else if (!_liveFirstBack && _liveAheadAsked >= 1) {
      // While the first part is still being made, only ONE later part is asked for beside it (an ElevenLabs
      // concurrency limit must never cost the first part its voice); the rest wait for it, as before.
      audio = () async {
        Uint8List? firstBytes;
        try {
          firstBytes = await first;
        } catch (_) {}
        if (!alive()) return null;
        return fetchAs(firstBytes == null ? '' : (askodoxAudioEngine[firstBytes] ?? ''));
      }();
    } else {
      // Speed fix 3: asked for at once in the server's voice, not after the first part is back; a part another
      // engine made is asked for again in the first part's voice (never two voices in one reply).
      if (!_liveFirstBack) _liveAheadAsked++;
      audio = askodoxLaterPartAudio(first: first, fetch: fetchAs, alive: alive);
    }
    final safe = audio.catchError((Object _) => null);
    _earlyAudio[key] = safe;
    return safe;
  }

  /// The live voice: plays the queued parts in order while the answer is written, showing each part's text as it
  /// is said. It ends when the final answer takes over ([_liveHalt]), on Stop / mute / a newer reply (the speech
  /// turn moved), when a part has no server voice, or -- the turn being over -- when nobody took over in 2 s.
  Future<void> _liveRun() async {
    final turn = ++_speechTurn;
    _liveTurn = turn;
    final done = _liveDone = Completer<void>();
    final lips = ref.read(askodoxCompanionVoiceProvider);
    bool current() => mounted && turn == _speechTurn;
    _speakingUserText = _liveUserText;
    _speechPaused = false;
    _pausedRemainder = null;
    _markReplyReady();
    if (mounted) setState(() => _voicePhase = _VoicePhase.speaking);
    DateTime? idleSince;
    try {
      while (current() && !_liveHalt && !_liveFailed) {
        if (_liveStarted >= _liveQueue.length) {
          if (!_sending) {
            idleSince ??= DateTime.now();
            if (DateTime.now().difference(idleSince) > const Duration(seconds: 2)) break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 60));
          continue;
        }
        idleSince = null;
        final item = _liveQueue[_liveStarted];
        final audio = await _liveFetch(item.plain);
        if (!current() || _liveHalt) break;
        if (_liveStarted >= _liveQueue.length ||
            _liveQueue[_liveStarted].gen != item.gen ||
            _liveQueue[_liveStarted].plain != item.plain) {
          continue; // the server replaced the answer while this part's audio was coming
        }
        if (audio == null) {
          _liveFailed = true;
          break;
        }
        _liveStarted++;
        _speakingText = item.plain;
        _speechRangeStart = 0;
        _speechQueue = const [];
        if (mounted && _sending) _setStreaming(item.shown);
        lips.speechBegin(item.plain);
        _startLipSyncPolling(lips);
        _speakingEngine = 'sarvam';
        final played = await _device.invokeMethod<bool>(
                'playReplyAudio', <String, Object?>{'bytes': audio, 'languageCode': _liveLanguage}) ==
            true;
        _lipSyncTimer?.cancel();
        if (!played) {
          if (!current()) break; // Stop / a newer reply cut it: not a failure, nothing is said again
          _liveStarted--; // not heard: the final answer says it
          _liveFailed = true;
          break;
        }
        lastReplyVoiceEngine = 'sarvam_bulbul_v3';
      }
    } catch (_) {
      _liveFailed = true;
    } finally {
      _lipSyncTimer?.cancel();
      lips.speechEnd();
      _speakingEngine = '';
      if (_liveTurn == turn) {
        _liveTurn = null;
        _liveHeard = [
          for (final p in _liveQueue.take(_liveStarted.clamp(0, _liveQueue.length)))
            if (p.gen == _liveGen) p.plain
        ];
      }
      final takenOver = _liveHalt;
      if (!done.isCompleted) done.complete();
      if (!takenOver && turn == _speechTurn && mounted && _voicePhase == _VoicePhase.speaking) {
        setState(() {
          _speechPaused = false;
          _voicePhase = _VoicePhase.idle;
        });
      }
    }
  }

  /// To the end of the chat -- but when the latest answer has cards under its words, only as far as its question, so
  /// the words are read first and the cards follow (owner 2026-12-16). [answered] = this answer just arrived: a
  /// question already far above means a long answer is being read, and the chat stays where the person is.
  /// The card a chip just opened: its first line stays at the top of the chat while the card fills (its facts come a
  /// moment later and would grow under the box), until the person touches the chat or says something.
  int? _cardTopTurn;
  final _cardTop = GlobalKey();

  void _showCardTop([int tries = 3]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _cardTopTurn != _turns.length - 1 || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      final top = _cardTop.currentContext?.findRenderObject();
      if (top == null) {
        // Not built yet: the list first goes to its end.
        position.jumpTo(position.maxScrollExtent);
        if (tries > 0) _showCardTop(tries - 1);
        return;
      }
      final target = math.min(position.maxScrollExtent, RenderAbstractViewport.of(top).getOffsetToReveal(top, 0).offset);
      if ((target - position.pixels).abs() > 1) {
        _scrollController.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      }
    });
  }

  /// A finger is, or was since the last move of our own, on the talk: it stays where they put it.
  bool _talkTouched = false;

  void _scrollBottom({bool answered = false, int again = 0}) {
    _cardTopTurn = null;
    _talkTouched = false;
    _autoScrolls++;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return _autoScrollDone();
      final position = _scrollController.position;
      var target = position.maxScrollExtent;
      if (askodoxResultsInAnswer && _turns.isNotEmpty && _resultsByTurn[_turns.length - 1] != null) {
        final top = _exchangeTop.currentContext?.findRenderObject();
        if (top == null && answered) return _autoScrollDone();
        if (top != null) target = math.min(target, RenderAbstractViewport.of(top).getOffsetToReveal(top, 0).offset);
      }
      final end = target == position.maxScrollExtent;
      unawaited(_scrollController.animateTo(target, duration: const Duration(milliseconds: 220), curve: Curves.easeOut).whenComplete(() {
        // The list only guesses how long it is until its last words are drawn: the rest of the way too, or they stay under the chips.
        if (mounted && end && again < 3 && _autoScrolls == 1 && !_talkTouched && _cardTopTurn == null && _scrollController.hasClients &&
            _scrollController.position.hasContentDimensions && _scrollController.position.extentAfter > 1) {
          _scrollBottom(answered: answered, again: again + 1);
        }
        _autoScrollDone();
      }));
    });
  }

  @override
  Widget build(BuildContext context) {
    askodoxChatWordsIn(ref.watch(askodoxReplyLanguageProvider));
    ref.watch(appSettingsProvider.select((s) => (s.locale, s.said)));
    // An old link to a page grid came while a chat is open: show that agent's pages over the chat.
    if (askodoxOneSetupOn) {
      ref.listen<int>(askodoxAgentAskProvider, (previous, next) {
        if (!_active && !AskodoxLook.fresh) return; // the old Home shows the pages itself
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(askodoxShowAgents(context, te: _frame == 'te', open: ref.read(askodoxAgentProvider)));
        });
      });
    }
    ref.listen<bool>(askodoxSellerModeProvider, (previous, seller) {
      if (previous != seller) _onShoppingMode(seller, _te);
    });
    _tellBackAboutChat();
    final te = _te;
    _publishCompanion();
    // The centre mic / companion opens on Main Chat: a video, details or
    // study page pushed on top is closed first, so the hub, the composer and
    // the voice controls are visible instead of opening underneath it.
    ref.listen<bool>(askodoxCompanionHubOpenProvider, (previous, open) {
      if (open && mounted) _closeOverHome();
    });
    // The voice conversation covers the WHOLE screen (header + bottom bar): the root overlay.
    // ignore: deprecated_member_use
    return OverlayPortal.targetsRootOverlay(
        controller: _talkPortal,
        overlayChildBuilder: (_) => ValueListenableBuilder<int>(
            valueListenable: _voiceTick, builder: (_, __, ___) => _talkOverlay(te)),
        child: ColoredBox(
        color: AskodoxLook.fresh ? AskodoxLook.bg : AskodoxLook.adapt(const Color(0xFFFFF6E8)),
        child: Stack(children: [
          // ONE conversational page: the active results stay above, the
          // conversation about them scrolls below, then the input -- the
          // shell's nav sits under it. The board is sized from the height
          // ACTUALLY left for this column (header, nav and keyboard already
          // removed), so it can never push the latest replies or the input
          // off screen on a small phone; with no room it shows its pill.
          LayoutBuilder(builder: (context, constraints) {
            final pinned = _pinnedResultsTurn;
            final board = askodoxBoardStateOf(
              hasDeck: _active && pinned != null,
              retired: pinned != null && _resultsHiddenFor == pinned,
              minimized: pinned != null && _boardMinimizedFor == pinned,
              refreshing: _resultsStaleFor != null,
              outdated: pinned != null && _resultsOutdatedFor == pinned,
            );
            final keyboard = MediaQuery.of(context).viewInsets.bottom > 0;
            final expandedMode = _resultsMode == AskodoxResultsMode.expanded || _orderByMatchKey.isNotEmpty;
            final boardMax = pinned != null && _boardMegaFor == pinned && !keyboard
                ? askodoxBoardMegaHeight(constraints.maxHeight)
                : askodoxBoardMaxHeight(constraints.maxHeight, keyboard: keyboard, expanded: expandedMode);
            return Column(children: [
              // Owner 2026-11-23: weak / slow net -> Lite mode says so here (nothing on a good net).
              AskodoxLiteBanner(te: te),
              // Owner 2026-12-01: my trip's "3 min" pill + offers / the trip I drive (nothing when there is nothing).
              if (ref.watch(authSessionProvider).user != null) AskodoxTripStrip(te: te),
              // Camera eyes phase 3 F: watching goes on after its page is left; one tap opens it again.
              const AskodoxEyesHomeLine(),
              // Owner 2026-12-28: a complaint about money that went wrong, on the day the person asked to be asked.
              if (ref.watch(authSessionProvider).user != null) AskodoxWrongPayHomeLine(te: te),
              // Owner 2026-12-01: an ASKODOX call ringing for me while the app is open.
              switch (board) {
                _ when askodoxResultsInAnswer => const SizedBox.shrink(),
                AskodoxBoardState.hidden => const SizedBox.shrink(),
                AskodoxBoardState.archived => _archivedResultsChip(te, pinned!),
                AskodoxBoardState.minimized => _resultPill(te, pinned!),
                _ => boardMax == null ? _resultPill(te, pinned!) : _resultContext(te, pinned!, maxHeight: boardMax),
              },
              Expanded(
                child: !AskodoxLook.fresh
                    ? (_active ? _chat(te) : _home(te))
                    : Stack(children: [
                        Positioned.fill(child: _active ? _chat(te) : _home(te)),
                        Positioned.fill(
                            child: Visibility(
                                visible: !_sending, maintainState: true, child: _sideChips(te))),
                      ]),
              ),
              if (_active) _shopCartBar(te),
              // The person's own pinned shortcuts (max 3, owner 2026-11-19); folds to a handle, never over the keyboard.
              // The same side margin as the greeting and the ask chips (owner phone 2026-12-15: they touched the edge).
              // The money-not-in card keeps its own box on the screen while the person types in it.
              if (!keyboard || AskodoxUnpaid.instance.step.isNotEmpty)
                // A small phone with big letters: a tall card scrolls inside its own half, it never pushes the box off the screen.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: constraints.maxHeight * (keyboard ? .7 : .42)),
                  child: SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: AskodoxChatPinStrip(chatOpen: _active, cardsOnly: AskodoxLook.fresh)),
                ),
              _shoppingModeBanner(te),
              // Owner 2026-11-23 (Lite step 3): no net -> the questions the phone answers by itself, one tap away.
              AskodoxOfflineAskStrip(lang: _lang, onAsk: (q) => unawaited(_send(q))),
              _composer(_frame == 'te')
            ]);
          }),
        ])));
  }

  /// The fare card's "find one now" (owner 2026-12-01): the AI dispatcher asks nearby people; the live trip card
  /// (or the honest "nobody" card with outside apps and the join link) comes in the chat. Pickup = the place said,
  /// else the phone's own place; the drop must have been said.
  Future<void> _findTrip(AskodoxJson fare, String vehicle) async {
    final te = _te;
    if (ref.read(authSessionProvider).user == null) {
      unawaited(context.push('/onboarding?signin=1'));
      return;
    }
    final to = '${fare['to'] ?? ''}'.trim();  // not said = the card asks for the drop on the map
    // Owner 2026-12-22: never search on a guessed place. Find both ends, show them on a map card in the chat
    // (pickup = the place said, else where the phone is now), and ask only after అవును there.
    final from = '${fare['from'] ?? ''}'.trim();
    final loc = ref.read(locationControllerProvider);
    final near = loc.hasPlace ? (loc.centre.latitude, loc.centre.longitude) : null;
    Future<AskodoxPlace?> find(String text) async {
      try {
        final hits = await ref.read(growthRepositoryProvider)
            .searchPlaces(text, latitude: near?.$1, longitude: near?.$2);
        return hits.isEmpty ? null : hits.first;
      } catch (_) {
        return null;
      }
    }

    final pickupPlace = from.isNotEmpty
        ? await find(from)
        : (near == null ? null : AskodoxPlace(latitude: near.$1, longitude: near.$2, label: te ? 'మీరు ఇప్పుడు ఉన్న చోటు' : askodoxSaid('Where you are now')));
    final dropPlace = to.isEmpty ? null : await find(to);
    if (!mounted) return;
    setState(() {
      _turns.add(ConversationTurnRecord(text: te ? 'ఇక్కడి నుంచి ఇక్కడికేనా? చూసి అవును నొక్కండి.' : askodoxSaid('From here to here? Check and tap Yes.'), isUser: false));
      _rideWhereByTurn[_turns.length - 1] = (fare: fare, vehicle: vehicle, pickup: pickupPlace, drop: dropPlace);
    });
    _scrollBottom();
  }

  /// The where card's అవును: the dispatcher asks nearby people for exactly these two points.
  Future<void> _dispatchTrip(String vehicle, AskodoxPlace from, AskodoxPlace to) async {
    final te = _te;
    final AskodoxJson pickup = {'label': from.label, 'latitude': from.latitude, 'longitude': from.longitude};
    final AskodoxJson drop = {'label': to.label, 'latitude': to.latitude, 'longitude': to.longitude};
    setState(() => _sending = true);
    AskodoxJson? trip;
    String failure = '';
    try {
      trip = await ref.read(askodoxPosRepositoryProvider).dispatchRequest(
          vehicle: vehicle, kind: askodoxVehicleKind[vehicle] ?? '', pickup: pickup, drop: drop, te: te);
    } on AskodoxPosException catch (e) {
      failure = e.message(te);
    } catch (_) {
      failure = te ? askodoxTalk('కాలేదు. మళ్ళీ ప్రయత్నించండి.') : askodoxWordsFor('That did not work. Please try again.');
    }
    if (!mounted) return;
    final found = trip;
    final reply = found == null
        ? failure
        : found['nobody'] == true
            ? '${found['honest'] ?? ''}'
            : (te ? 'దగ్గర్లో ఖాళీగా ఉన్నవాళ్ళని అడుగుతున్నాం — ఇక్కడే చూడండి.' : askodoxSaid('Asking free people nearby — follow it here.'));
    setState(() {
      _sending = false;
      _active = true;
      _turns.add(ConversationTurnRecord(text: reply, isUser: false));
      if (found != null) _tripByTurn[_turns.length - 1] = found;
    });
    _scrollBottom();
    unawaited(_saveSnapshot());
  }

  /// The bottom-bar Shopping button flipped the mode: keep the assistant flag in step and show the short banner
  /// ("షాపింగ్ మోడ్ ఆన్ / ఆఫ్") that blinks for ~2 s and is never saved in the chat history.
  void _onShoppingMode(bool seller, bool te) {
    // Buy / sell switch (owner 2026-11-21): the brain is told which side the person is on.
    askodoxSellerMode = seller;
    if (AskodoxLook.fresh) return; // the name in the header and the line in the talk say it
    final text = seller ? (te ? 'సెల్లర్ మోడ్ ఆన్' : askodoxSaid('Seller mode on')) : (te ? 'బయ్యర్ మోడ్ ఆన్' : askodoxSaid('Buyer mode on'));
    _modeBannerTimer?.cancel();
    setState(() => _modeBanner = text);
    _modeBannerTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _modeBanner = null);
    });
  }

  /// Only the banner (no switch here: the switch is the bottom-bar button). Green text = ON, grey = OFF.
  Widget _shoppingModeBanner(bool te) {
    final banner = _modeBanner;
    if (banner == null) return const SizedBox.shrink();
    final on = ref.read(askodoxSellerModeProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: TweenAnimationBuilder<double>(
        key: ValueKey('askodoxShoppingModeBanner-$banner'),
        tween: Tween(begin: 0, end: 4),
        duration: const Duration(milliseconds: 1600),
        builder: (context, t, child) => Opacity(opacity: 0.45 + 0.55 * ((t % 1) < 0.5 ? 1 : 0), child: child),
        // liveRegion: screen readers read the banner out when it appears.
        child: Semantics(
          liveRegion: true,
          child: Text(banner,
              key: const Key('askodoxShoppingModeBanner'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w800, color: on ? AskodoxLook.adapt(const Color(0xFF2B824C)) : AskodoxLook.adapt(const Color(0xFF0F5E63)))),
        ),
      ),
    );
  }

  /// The ONE companion state, shared with the nav avatar and the floating
  /// companion (same assistant, same conversation).
  void _publishCompanion() {
    final live = AskodoxCompanionLive(
      mood: _companionMood,
      listening: _voicePhase == _VoicePhase.recording,
      line: _companionGuidance(),
    );
    if (ref.read(askodoxCompanionLiveProvider) == live) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(askodoxCompanionLiveProvider.notifier).state = live;
    });
  }

  /// Press and hold the mic (owner 2026-12-01): one sheet with the three ways to talk. A single tap stays the normal
  /// voice message; no new button on the screen.
  Future<void> _voiceModes(bool te) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const Key('askodoxVoiceMode-talk'),
            leading: Icon(Icons.graphic_eq_rounded, color: AskodoxLook.accentText),
            title: Text(te ? 'AI తో మాట్లాడు' : askodoxSaid('Talk with AI')),
            subtitle: Text(te ? 'టైప్ లేకుండా, మనిషితో లాగా' : askodoxSaid('Hands-free, like talking to a person')),
            onTap: () => Navigator.of(sheet).pop('talk'),
          ),
          ListTile(
            key: const Key('askodoxVoiceMode-face'),
            leading: Icon(Icons.people_alt_rounded, color: AskodoxLook.accentText),
            title: Text(te ? 'ఫేస్ టు ఫేస్' : askodoxSaid('Face to face')),
            subtitle: Text(te ? 'ఇద్దరు మాట్లాడుకోండి, ASKODOX మధ్యలో భాష మారుస్తుంది' : askodoxSaid('Two people talk, ASKODOX translates')),
            onTap: () => Navigator.of(sheet).pop('face'),
          ),
          ListTile(
            key: const Key('askodoxVoiceMode-link'),
            leading: Icon(Icons.add_link_rounded, color: AskodoxLook.accentText),
            title: Text(te ? 'AI లింక్ పంపు' : askodoxSaid('Send an AI link')),
            subtitle: Text(te ? 'కాల్ బదులు: ASKODOX లేని వాళ్ళకీ, AI జవాబిస్తుంది' : askodoxSaid('Instead of a call: AI answers, no app needed')),
            onTap: () => Navigator.of(sheet).pop('link'),
          ),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'talk':
        _enterTalkMode();
      case 'face':
        unawaited(context.push('/face-talk'));
      case 'link':
        unawaited(context.push('/ask-links'));
    }
  }

  void _enterTalkMode() {
    // Tester advice (owner phone 2026-12-14, "Talk button does nothing"): a talk that was left half-closed (the phone's
    // recogniser never answered) kept `_talkMode` true with no screen, so every later tap was ignored. A tap now always
    // shows the talk screen again and starts listening.
    setState(() {
      _talkMode = true;
      _talkPaused = false;
    });
    _talkPortal.show();
    _talkLoop?.cancel();
    _talkLoop = Timer.periodic(const Duration(milliseconds: 350), (_) => _talkTick());
    // Opening the conversation listens at once; only a reply that just ended waits for the echo gap.
    _talkIdleTicks = 1 << 20;
    _talkTick();
  }

  /// Listens again as soon as ASKODOX is idle (its reply finished, or the person barged in).
  void _talkTick() {
    if (!mounted || !_talkMode || _talkPaused) return;
    if (_voicePhase != _VoicePhase.idle) {
      _talkIdleSince = null;
      _talkIdleTicks = 0;
      return;
    }
    if (_sending || _analyzingAttachments) return;
    // A short gap after ASKODOX stops speaking, so the mic never catches the end of its own voice (owner phone
    // 2026-11-26: a stray "Hello" turn was heard right after a reply). Counted in loop ticks (350 ms each).
    _talkIdleTicks++;
    if (_talkIdleTicks * 350 < askodoxTalkEchoGap.inMilliseconds) return;
    final since = _talkIdleSince ??= DateTime.now();
    if (DateTime.now().difference(since) > const Duration(seconds: 8)) {
      // The mic never started: stop retrying silently, tell the person, keep the orb as the retry button.
      _talkIdleSince = null;
      setState(() {
        _talkPaused = true;
        _talkNote = _te
            ? askodoxTalk('మైక్ మొదలవ్వలేదు. గోళం నొక్కి మళ్ళీ ప్రయత్నించండి.')
            : askodoxWordsFor('The mic did not start. Tap the orb to try again.');
      });
      return;
    }
    unawaited(_startVoice());
  }

  /// The answer text is ready (about to be spoken): remember how long hearing and answering took.
  void _markReplyReady() {
    final heard = _tHeard;
    final text = _tTranscribed;
    if (!_talkMode || heard == null || text == null) return;
    String sec(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(1);
    final now = DateTime.now();
    _talkTiming = _te
        ? 'అక్షరాలుగా ${sec(text.difference(heard))}s · సమాధానం ${sec(now.difference(text))}s'
        : askodoxSaid('Hearing {0}s · answer {1}s', [sec(text.difference(heard)), sec(now.difference(text))]);
    _tHeard = null;
    _tTranscribed = null;
  }

  Future<void> _exitTalkMode() async {
    _talkLoop?.cancel();
    _talkLoop = null;
    // Close the screen FIRST: stopping the mic / voice talks to the phone and must never keep the screen (or the
    // talk flag) stuck when the phone side is slow to answer.
    if (_talkPortal.isShowing) _talkPortal.hide();
    if (mounted) {
      setState(() {
        _talkMode = false;
        _talkPaused = false;
        _talkNote = null;
        _talkIdleSince = null;
      });
    }
    if (_voicePhase == _VoicePhase.recording) await _cancelVoice();
    if (_voicePhase == _VoicePhase.speaking) await _stopSpeaking();
  }

  /// Mute = stop listening (ASKODOX may still finish its sentence); unmute = listen again.
  Future<void> _toggleTalkMute() async {
    if (_talkPaused) {
      setState(() {
        _talkPaused = false;
        _talkNote = null;
        _talkIdleSince = null;
      });
      _talkTick();
      return;
    }
    setState(() => _talkPaused = true);
    if (_voicePhase == _VoicePhase.recording) await _cancelVoice();
  }

  /// The orb: while ASKODOX speaks -> interrupt and listen; while listening -> "I'm done", answer now;
  /// when waiting -> listen again.
  Future<void> _talkOrbTap() async {
    switch (_voicePhase) {
      case _VoicePhase.speaking:
        await _stopSpeaking();
        if (mounted) setState(() => _talkPaused = false);
        _talkTick();
      case _VoicePhase.recording:
        await _finishVoice(noSpeech: false);
      case _VoicePhase.idle:
        if (_talkPaused) await _toggleTalkMute();
      case _VoicePhase.transcribing:
      case _VoicePhase.thinking:
        break;
    }
  }

  Widget _talkOverlay(bool te) {
    // The new look: the counter grows over the whole screen -- the same teal, the same gold.
    final fresh = AskodoxLook.fresh;
    final ink = fresh ? AskodoxLook.dockInk : AskodoxLook.text;
    final soft = fresh ? AskodoxLook.dockSoft : AskodoxLook.muted;
    final strong = fresh ? AskodoxLook.dockInk : AskodoxLook.accentText;
    final dash = fresh ? ': ' : ' — ';
    final level = _voiceLevels.isEmpty ? 0.0 : _voiceLevels.last;
    final (label, color) = switch (_voicePhase) {
      _ when _talkPaused => (te ? 'ఆగింది$dashమాట్లాడటానికి గోళం నొక్కండి' : askodoxSaid('Paused{0}tap the circle to talk', [dash]), soft),
      _VoicePhase.recording => (te ? 'వింటున్నాను…' : askodoxSaid('Listening…'), strong),
      // Owner 2026-11-19: no "Thinking…" wait text -- the orb moves and the answer's words appear as they come.
      _VoicePhase.transcribing || _VoicePhase.thinking => ('', strong),
      _VoicePhase.speaking => (te ? 'మాట్లాడుతున్నాను… (ముగించడానికి గోళం నొక్కండి)' : askodoxSaid('Speaking… (tap the circle to stop it)'), fresh ? AskodoxLook.dockInk : AskodoxLook.good),
      _VoicePhase.idle when _sending || _analyzingAttachments => ('', strong),
      _VoicePhase.idle => (te ? 'మైక్ సిద్ధం చేస్తున్నాను…' : askodoxSaid('Getting the mic ready…'), soft),
    };
    final lastUser = _turns.lastWhere((t) => t.isUser, orElse: () => const ConversationTurnRecord(text: '', isUser: true));
    // The previous answer is never shown under a NEW question (owner phone test 2026-11-19): until this question's
    // answer starts to arrive, the answer line stays empty.
    final awaitingReply = _turns.isNotEmpty && _turns.last.isUser;
    final lastReply = awaitingReply
        ? const ConversationTurnRecord(text: '', isUser: false)
        : _turns.lastWhere((t) => !t.isUser, orElse: () => const ConversationTurnRecord(text: '', isUser: false));
    final size = 150.0 + (_voicePhase == _VoicePhase.recording ? level * 40 : 0) + (_voicePhase == _VoicePhase.speaking ? 14 : 0);
    final answer = askodoxPlainReply(lastReply.text);
    return Positioned.fill(
      child: Material(
        key: const Key('askodoxTalkMode'),
        color: fresh ? AskodoxLook.dock : AskodoxLook.bg,
        child: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Row(children: [
                AskodoxBrand(size: 28, onDark: fresh),
                const Spacer(),
                Text(te ? 'మాట్లాడండి' : askodoxSaid('Talk'), style: TextStyle(color: soft, fontSize: fresh ? 16 : 14)),
              ]),
            ),
            Expanded(
              child: Center(
                child: GestureDetector(
                  key: const Key('askodoxTalkOrb'),
                  onTap: () => unawaited(_talkOrbTap()),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: size,
                    height: size,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _talkPaused ? (fresh ? AskodoxLook.dockRaised : AskodoxLook.raised) : AskodoxLook.accent,
                      boxShadow: [
                        BoxShadow(color: (fresh ? AskodoxLook.dockSoft : AskodoxLook.accentText).withValues(alpha: .14), spreadRadius: 20),
                        BoxShadow(color: (fresh ? AskodoxLook.dockSoft : AskodoxLook.accentText).withValues(alpha: .07), spreadRadius: 44),
                      ],
                    ),
                    child: Icon(_talkPaused ? Icons.mic_off_rounded : Icons.graphic_eq_rounded,
                        size: 76, color: fresh && _talkPaused ? AskodoxLook.dockInk : AskodoxLook.onAccent),
                  ),
                ),
              ),
            ),
            Text(label, key: const Key('askodoxTalkStatus'), textAlign: TextAlign.center,
                style: TextStyle(color: color, fontSize: fresh ? 17 : 15, fontWeight: fresh ? FontWeight.w400 : FontWeight.w700)),
            if (_talkTiming != null && _talkNote == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
                child: Text(_talkTiming!, key: const Key('askodoxTalkTiming'), textAlign: TextAlign.center,
                    style: TextStyle(color: soft, fontSize: 11.5)),
              ),
            if (_talkNote != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Text(_talkNote!, key: const Key('askodoxTalkNote'), textAlign: TextAlign.center,
                    style: TextStyle(color: ink, fontSize: fresh ? 15.5 : 13.5, height: fresh ? 1.4 : 1.3)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
              child: Text(lastUser.text, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
                  style: TextStyle(color: ink, fontSize: 20, fontWeight: FontWeight.w700, height: 1.4)),
            ),
            if (answer.isNotEmpty)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                    color: fresh ? AskodoxLook.dockRaised : AskodoxLook.sheet,
                    borderRadius: BorderRadius.circular(18),
                    border: fresh ? null : Border.all(color: AskodoxLook.line)),
                child: Text(answer, maxLines: 4, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: ink, fontSize: fresh ? 17 : 15, height: 1.5)),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: 22),
              child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                IconButton.filledTonal(
                  key: const Key('askodoxTalkMute'),
                  iconSize: 30,
                  style: IconButton.styleFrom(
                      backgroundColor: fresh ? AskodoxLook.dockRaised : AskodoxLook.raised,
                      foregroundColor: ink,
                      minimumSize: const Size(60, 60),
                      side: fresh ? BorderSide.none : BorderSide(color: AskodoxLook.line)),
                  tooltip: _talkPaused ? (te ? 'మళ్ళీ వినండి' : askodoxSaid('Listen again')) : (te ? 'మైక్ ఆఫ్' : askodoxSaid('Mute')),
                  onPressed: () => unawaited(_toggleTalkMute()),
                  icon: Icon(_talkPaused ? Icons.mic_off_rounded : Icons.mic_rounded),
                ),
                IconButton.filledTonal(
                  key: const Key('askodoxTalkClose'),
                  iconSize: 30,
                  style: IconButton.styleFrom(
                      backgroundColor: fresh ? AskodoxLook.dockRaised : AskodoxLook.raised,
                      foregroundColor: ink,
                      minimumSize: const Size(60, 60),
                      side: fresh ? BorderSide.none : BorderSide(color: AskodoxLook.line)),
                  tooltip: te ? 'మూసేయి' : askodoxSaid('Close'),
                  onPressed: () => unawaited(_exitTalkMode()),
                  icon: const Icon(Icons.close_rounded),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  /// A tap on the companion: while listening it stops listening ("tap
  /// again to stop"); otherwise it starts listening.
  void _onCompanionTap() {
    if (_voicePhase == _VoicePhase.recording) {
      unawaited(_startVoice()); // stop and send
      return;
    }
    // One tap = speak (owner, 2026-11-04): no ring of actions in between --
    // attachments are on the "+", typing is the message box.
    if (!_sending) unawaited(_startVoice());
  }

  /// A video or study page lies over the whole screen, a sheet over this tab: both go, or the chat works unseen.
  void _closeOverHome() {
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) Navigator.of(context).popUntil((r) => r == route || r.isFirst);
    if (ref.read(askodoxDetailPagesOpenProvider) == 0) return;
    Navigator.of(context, rootNavigator: true).popUntil((r) => r.settings is Page<Object?> || r.isFirst);
  }

  /// Voice, Chat, Camera, Photos, Video, Files, Location -- from the ring,
  /// the nav avatar or the floating companion -- into THIS conversation.
  Future<void> _companionAction(AskodoxHubAction action) async {
    ref.read(askodoxCompanionHubOpenProvider.notifier).state = false;
    // "Ask" from the nav while a video / details page sits on top of Main
    // Chat: close it first so the voice controls are visible.
    _closeOverHome();
    switch (action) {
      case AskodoxHubAction.voice:
        // The centre "Ask": the full-screen voice conversation (owner 2026-11-15, pani E).
        _enterTalkMode();
      case AskodoxHubAction.chat:
        _focusNode.requestFocus();
      case AskodoxHubAction.camera:
        await _pickAttachment('camera');
      case AskodoxHubAction.photos:
        await _pickAttachment('photos');
      case AskodoxHubAction.video:
        await _pickAttachment('video');
      case AskodoxHubAction.files:
        await _pickAttachment('files');
      case AskodoxHubAction.location:
        if (mounted) await context.push('/location');
    }
  }

  /// What the companion says right now, from the real conversation state
  /// (null = its normal line for the mood). Never a generic tip.
  String? _companionGuidance() {
    String pick({required String en, required String te, required String hi}) =>
        switch (_lang) { 'te' => te, 'hi' => hi, _ => en };
    if (_voicePhase == _VoicePhase.recording) {
      if (!askodoxCompanionInChatOn) return null; // owner 2026-12-15: the bar's wave is the one listening cue
      return pick(en: 'Listening… tap me again to stop.', te: 'వింటున్నాను… ముగించడానికి నన్ను మళ్లీ నొక్కండి.',
          hi: 'सुन रहे हैं… रोकने के लिए मुझे फिर से दबाएँ।');
    }
    if (_sending || _analyzingAttachments || _voicePhase != _VoicePhase.idle) return null;
    if (_catalogue != null) {
      return pick(en: 'Pick the categories you sell, or say "all".', te: 'మీరు అమ్మే విభాగాలు ఎంచుకోండి, లేదా "అన్నీ" అనండి.',
          hi: 'आप जो कैटेगरी बेचते हैं, वे चुनें, या "सब" कहें।');
    }
    if (_pendingSignInAction != null) {
      return pick(en: 'Sign in once and I will send it for you.', te: 'ఒకసారి సైన్ ఇన్ చేయండి, నేను పంపుతాను.',
          hi: 'एक बार साइन इन करें, मैं भेज दूँगा।');
    }
    final results = _turns.isNotEmpty && !_turns.last.isUser ? _resultsByTurn[_turns.length - 1] : null;
    if (results == null) return null;
    if (results.sourcesWith('needs_location').isNotEmpty && results.matches.isEmpty) {
      return pick(en: 'Set your location and I will show shops near you.', te: 'మీ లొకేషన్ సెట్ చేయండి, దగ్గరి షాపులు చూపిస్తాను.',
          hi: 'अपनी लोकेशन सेट करें, पास की दुकानें दिखाऊँगा।');
    }
    final summary = AskodoxLocalOnlineSummary.of(results.matches);
    if (summary != null && summary.localPrice != null && summary.onlinePrice != null) {
      final local = '₹${summary.localPrice!.toStringAsFixed(0)}', online = '₹${summary.onlinePrice!.toStringAsFixed(0)}';
      return pick(
          en: 'Nearby from $local, online from $online. Tap a card and I will help with the next step.',
          te: 'దగ్గరలో $local నుండి, ఆన్‌లైన్ $online నుండి. ఒక కార్డ్ నొక్కండి, తర్వాతి స్టెప్‌లో సహాయం చేస్తాను.',
          hi: 'पास में $local से शुरू, ऑनलाइन $online से शुरू। कोई कार्ड दबाएँ, आगे मैं मदद करूँगा।');
    }
    return null;
  }

  /// The friend's mood comes from what ASKODOX is actually doing (voice,
  /// sending, results) -- one conversation, one state.
  AskodoxCompanionMood get _companionMood {
    switch (_voicePhase) {
      case _VoicePhase.recording:
        return AskodoxCompanionMood.listening;
      case _VoicePhase.transcribing:
        return AskodoxCompanionMood.understanding;
      case _VoicePhase.thinking:
        return AskodoxCompanionMood.thinking;
      case _VoicePhase.speaking:
        return AskodoxCompanionMood.speaking;
      case _VoicePhase.idle:
        break;
    }
    if (_analyzingAttachments) return AskodoxCompanionMood.understanding;
    if (_companionError) return AskodoxCompanionMood.help;
    if (ref.watch(askodoxActionsInFlightProvider) > 0) return AskodoxCompanionMood.guiding;
    if (_sending) return AskodoxCompanionMood.thinking;
    if (_actionConfirmed) return AskodoxCompanionMood.success;
    if (_turns.isNotEmpty && !_turns.last.isUser) {
      final results = _resultsByTurn[_turns.length - 1];
      if (results != null && results.failed) return AskodoxCompanionMood.help;
      // ASKODOX asked for the one detail it still needs.
      if (results == null && (_lastAskedQuestion ?? '').trim().isNotEmpty) return AskodoxCompanionMood.suggesting;
      // Real options on screen: the companion turns to them and guides;
      // the cards stay fully usable.
      if (results != null && results.matches.isNotEmpty) return AskodoxCompanionMood.explaining;
    }
    return AskodoxCompanionMood.idle;
  }

  Widget _home(bool te) => ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
        children: [
          if (AskodoxLook.fresh) ..._freshHome(te) else
          // Staff only: one tap to the Staff Workspace (never shown to customers).
          if (ref.watch(askodoxIsStaffProvider).valueOrNull == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: OutlinedButton.icon(
                key: const ValueKey('askodoxHomeStaffShortcut'),
                icon: const Icon(Icons.badge_outlined),
                label: Text(te ? 'స్టాఫ్ వర్క్‌స్పేస్' : askodoxSaid('Staff Workspace')),
                onPressed: () => unawaited(_openStaffWork(te)),
              ),
            ),
          if (_leads.isNotEmpty)
            Card(
              key: const Key('askodoxLeadsInbox'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    te ? 'మీకు ${_leads.length} కొత్త కస్టమర్ రిక్వెస్ట్‌లు' : askodoxSaid('{0} new customer request(s) for you', [_leads.length]),
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  for (final lead in _leads.take(3))
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(lead.message, maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: _leadReplies.contains(lead.requestId)
                          ? Text(te ? 'వెళ్ళింది' : askodoxSaid('Sent'))
                          : TextButton(
                              key: ValueKey('askodoxLeadReply-${lead.requestId}'),
                              onPressed: () => _replyToLead(lead),
                              child: Text(te ? 'నేను చేయగలను' : askodoxSaid('I can do this')),
                            ),
                    ),
                ]),
              ),
            ),
          if (!AskodoxLook.fresh) ...[
          const SizedBox(height: 24),
          // AI-first Home: the companion greets the user -- no shortcut grid,
          // no suggestion cards without a request. Tap it for Voice, Chat,
          // Camera, Photos, Video, Files or Location.
          // Chat-first Home (owner 2026-11-29, canvas "Main"): greeting bubble, three tiles, "you can ask" chips.
          // The companion shows up only while something is happening (listening, thinking, a failure to recover from).
          if (askodoxCompanionInChatOn &&
              _companionMood != AskodoxCompanionMood.idle &&
              _companionMood != AskodoxCompanionMood.greeting)
            Center(
              child: AskodoxCompanion(
                  key: const Key('askodoxHomeOrb'), mood: _companionMood, size: 96, onTap: _onCompanionTap),
            ),
          if (_newChatCue case final cue?) Align(alignment: Alignment.centerLeft, child: _newChatCueLine(cue)),
          Align(alignment: Alignment.centerLeft, child: Container(
                key: const Key('askodoxHomeGreeting'),
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                decoration: BoxDecoration(
                  color: AskodoxLook.sheet,
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(18),
                    topRight: Radius.circular(18),
                    bottomRight: Radius.circular(18),
                    bottomLeft: Radius.circular(4),
                  ),
                  // The greeting is the sign of a new chat: its edge lights up with the cue.
                  border: Border.all(
                      color: _newChatCue == null ? AskodoxLook.line : AskodoxLook.accent, width: _newChatCue == null ? 1 : 3),
                  boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, 4))],
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                      _companionGuidance() ??
                          // Seller side (owner 2026-11-21): the greeting is about the person's own shop.
                          (ref.watch(askodoxSellerModeProvider)
                              ? switch (_lang) {
                                  'te' => 'నమస్తే! షాప్‌లో ఏం చేయాలి?',
                                  'hi' => 'नमस्ते! दुकान में क्या करना है?',
                                  _ => askodoxSaid('Hi! What should we do in your shop?'),
                                }
                              : null) ??
                          ref.watch(askodoxGreetingProvider(_lang)).valueOrNull ??
                          switch (_lang) {
                            'te' => 'నమస్తే! ఏం కావాలి? సహాయం చేద్దాం.',
                            'hi' => 'नमस्ते! बताइए, क्या चाहिए?',
                            _ => askodoxSaid('Hi! How can I help you today?'),
                          },
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: _ink, height: 1.25)),
                  // Owner 2026-12-10 ("neat, like Claude"): the how-to line only while the tiles are shown (tests / old look).
                  if (askodoxHomeTilesOn) const SizedBox(height: 6),
                  if (askodoxHomeTilesOn) Text(
                      switch (_lang) {
                        'te' => 'మైక్ నొక్కి మాట్లాడండి, లేదా కింద టైప్ చేయండి. ఫోటో / ఫైల్ కోసం + నొక్కండి.',
                        'hi' => 'माइक दबाकर बोलें, या नीचे लिखें। फ़ोटो / फ़ाइल के लिए + दबाएँ।',
                        _ => askodoxSaid('Tap the mic and talk, or type below. Photos and files: tap +.'),
                      },
                      style: TextStyle(color: _muted, fontSize: 13, height: 1.35, fontWeight: FontWeight.w600)),
                ]),
              )),
          const SizedBox(height: 16),
          if (askodoxHomeTilesOn) ...[_homeTiles(te), const SizedBox(height: 18)],
          if (askodoxOneSetupOn) AskodoxAgentHome(te: te, auto: _homeAsk(te)) else _homeAsk(te),
          ],
          // Demo profiles are fake local businesses: only ever shown in the
          // mock/sandbox build, never against the live REST backend.
          if (!AskodoxLook.fresh && ref.watch(appConfigProvider).backendProvider ==
              BackendProvider.mock) ...[
          const SizedBox(height: 24),
          Row(children: [
            Text(te ? 'డెమో లోకల్ ప్రొఫైల్స్' : askodoxSaid('Demo local profiles'),
                style: TextStyle(
                    color: _ink, fontSize: 17, fontWeight: FontWeight.w900)),
            const Spacer(),
            Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                    color: AskodoxLook.line,
                    borderRadius: BorderRadius.circular(12)),
                child: Text('DEMO',
                    style: TextStyle(
                        color: AskodoxLook.adapt(const Color(0xFF0F5E63)),
                        fontSize: 12,
                        fontWeight: FontWeight.w900))),
          ]),
          const SizedBox(height: 10),
          SizedBox(
            height: 154,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _DemoProfileCard(
                    name: te ? 'శ్రీ మొబైల్స్' : askodoxSaid('Sri Mobiles'),
                    category: te ? 'మొబైల్ సెల్లర్' : askodoxSaid('Mobile seller'),
                    meta: '★ 4.8  •  1.2 km',
                    icon: Icons.smartphone_rounded,
                    onTap: () => _send(te
                        ? 'నాకు మొబైల్ కొనాలి'
                        : 'I want to buy a mobile phone')),
                _DemoProfileCard(
                    name: te ? 'రవి AC సర్వీస్' : askodoxSaid('Ravi AC Service'),
                    category: te ? 'AC టెక్నీషియన్' : askodoxSaid('AC technician'),
                    meta: '★ 4.7  •  2.1 km',
                    icon: Icons.home_repair_service_rounded,
                    onTap: () => _send(
                        te ? 'నాకు AC రిపేర్ కావాలి' : 'I need AC repair')),
                _DemoProfileCard(
                    name: te ? 'విజయ జాబ్స్' : askodoxSaid('Vijaya Jobs'),
                    category: te ? 'స్థానిక ఉద్యోగదాత' : askodoxSaid('Local employer'),
                    meta: '★ 4.6  •  3 openings',
                    icon: Icons.badge_rounded,
                    onTap: () =>
                        _send(te ? 'నాకు ఉద్యోగం కావాలి' : 'I need a job')),
                _DemoProfileCard(
                    name: te ? 'సాయి డెలివరీ' : askodoxSaid('Sai Delivery'),
                    category: te ? 'డెలివరీ రైడర్' : askodoxSaid('Delivery rider'),
                    meta: '★ 4.9  •  0.9 km',
                    icon: Icons.local_shipping_rounded,
                    onTap: () => _send(te
                        ? 'నాకు పార్సెల్ పంపాలి'
                        : 'I need to send a parcel')),
              ],
            ),
          ),
          ],
        ],
      );


  /// The turn whose results are the active context (the latest search):
  /// kept above the conversation while the customer asks follow-ups.
  int? get _pinnedResultsTurn {
    final keys = _resultsByTurn.keys.where((k) => k >= 0 && k < _turns.length);
    if (keys.isEmpty) return null;
    return keys.reduce((a, b) => a > b ? a : b);
  }

  /// The results workspace size: compact by default (the conversation keeps
  /// most of the screen); a request in progress with a seller opens it fully.
  /// The size toggles, the "Results N" header, its summary line, the price
  /// strip and the category chips are hidden (APK 1303 phone finding): the
  /// cards themselves sit directly under the app header.
  /// The latest search-readiness decision (diagnostics trace).
  String _lastSearchGate = '';

  final AskodoxResultsMode _resultsMode = AskodoxResultsMode.compact;


  /// The ONE result workspace above the conversation: the latest search's
  /// cards only (never a copy in the chat), bounded height (smaller while the
  /// keyboard is open) so the latest messages and the input stay on screen.
  Widget _resultContext(bool te, int index, {required double maxHeight}) {
    // [maxHeight] bounds the WHOLE board (tab row + notices + cards), from
    // askodoxBoardMaxHeight: the conversation and the input always keep
    // their room below it.
    final tab = _boardTabFor[index] ?? AskodoxBoardTab.all;
    final tabEmpty = tab != AskodoxBoardTab.all &&
        askodoxBoardTabRows(tab, _resultsByTurn[index]?.matches ?? const []).isEmpty;
    return Container(
      key: const Key('askodoxResultContext'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: AskodoxLook.adapt(const Color(0xFFFFF6E8)),
        border: Border(bottom: BorderSide(color: AskodoxLook.line)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // ONE row: Result Board | Local | Online | Deals | Reviews | Videos,
        // Expand, Minimize. Tabs are views of THIS deck, never new searches.
        AskodoxResultBoardTabRow(
          selected: tab,
          counts: askodoxBoardTabCounts(_resultsByTurn[index]?.matches ?? const []),
          lang: _lang,
          expanded: _boardMegaFor == index,
          onSelect: (next) => setState(() => _boardTabFor[index] = next),
          // Minimize: the board folds into its pill so the conversation gets
          // the screen; nothing is lost (tap the pill to restore).
          onMinimize: () => setState(() {
            _boardMinimizedFor = index;
            _boardMegaFor = null;
          }),
          // Mega expand: the whole board with full cards; the input and the
          // latest conversation lines keep their room.
          onExpand: () => setState(() => _boardMegaFor = _boardMegaFor == index ? null : index),
        ),
        if (askodoxAttributeChips(_resultsByTurn[index]?.matches ?? const []) case final chips
            when chips.isNotEmpty)
          SizedBox(
            key: const Key('askodoxResultAttributeChips'),
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
              children: [
                for (final chip in chips)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      key: ValueKey('askodoxResultAttr-${chip.id}'),
                      visualDensity: VisualDensity.compact,
                      label: Text('${chip.label} · ${chip.count}', style: const TextStyle(fontSize: 12)),
                      selected: _boardAttrsFor[index]?.contains(chip.id) ?? false,
                      onSelected: (on) => setState(() {
                        final chosen = _boardAttrsFor[index] ??= <String>{};
                        on ? chosen.add(chip.id) : chosen.remove(chip.id);
                      }),
                    ),
                  ),
              ],
            ),
          ),
        if (_resultsStaleFor != null)
          Padding(
            key: const Key('askodoxResultsRefreshing'),
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Row(children: [
              const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    te ? '$_resultsStaleFor కోసం ఫలితాలు మారుస్తున్నాను…' : askodoxSaid('Updating results for {0}…', [_resultsStaleFor]),
                    style: TextStyle(fontSize: 11.5, color: _muted)),
              ),
            ]),
          ),
        if (_resultsOutdatedFor == index && _resultsStaleFor == null)
          Padding(
            key: const Key('askodoxResultsOutdated'),
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
            child: Text(
                te
                    ? 'ఇవి మీ పాత వివరాలకు వచ్చిన ఫలితాలు. కొత్త వివరాలతో త్వరలో మారుస్తాను.'
                    : askodoxSaid('These are for your earlier details -- I will update them for the new ones.'),
                style: TextStyle(fontSize: 11.5, color: _muted)),
          ),
        Flexible(
          child: Opacity(
            // Cards from the old place / earlier details are dimmed.
            opacity: _resultsStaleFor == null && _resultsOutdatedFor != index ? 1 : .45,
            child: SingleChildScrollView(
              key: const Key('askodoxResultContextScroll'),
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: tabEmpty
                    ? [
                        Padding(
                          key: ValueKey('askodoxBoardTabEmpty-${tab.name}'),
                          padding: const EdgeInsets.fromLTRB(2, 8, 8, 10),
                          child: Text(askodoxBoardTabEmptyText(tab, _lang),
                              style: TextStyle(color: _muted, fontSize: 12.5, height: 1.35)),
                        ),
                      ]
                    : _turnResults(index, _turns[index], te, workspace: true, tab: tab),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  /// The minimized Result Board: one line with what the results are for,
  /// plus the selected option (if any) as compact conversation context.
  /// Result Board ARCHIVED state: a deck retired by a topic change is not
  /// erased -- one small chip brings it back on the customer's tap (it never
  /// returns on its own over the new topic).
  Widget _archivedResultsChip(bool te, int index) {
    final count = _resultsByTurn[index]?.matches.length ?? 0;
    if (count == 0) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        child: ActionChip(
          key: const Key('askodoxArchivedResultsRestore'),
          visualDensity: VisualDensity.compact,
          avatar: const Icon(Icons.history, size: 16),
          label: Text(te ? 'మునుపటి ఫలితాలు ($count)' : askodoxSaid('Earlier results ({0})', [count]),
              style: const TextStyle(fontSize: 12)),
          onPressed: () => setState(() {
            _resultsHiddenFor = null;
            _boardMinimizedFor = null;
          }),
        ),
      ),
    );
  }

  Widget _resultPill(bool te, int index) {
    final results = _resultsByTurn[index];
    if (results == null) return const SizedBox.shrink();
    final deal = _dealByTurn[index];
    final budget = deal?.dynamicFields['budget_max'];
    final label = askodoxBoardPillLabel(results,
        subject: deal?.subject, budget: budget is num ? budget.toDouble() : null, lang: _lang);
    final focused = _focusedMatch;
    final selected = focused != null && results.matches.any((m) => m.id == focused.id) ? focused : null;
    return Container(
      key: const Key('askodoxResultPill'),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      decoration: BoxDecoration(
        color: AskodoxLook.adapt(const Color(0xFFFFF6E8)),
        border: Border(bottom: BorderSide(color: AskodoxLook.line)),
      ),
      child: Row(children: [
        Expanded(
          child: Material(
            color: AskodoxLook.line,
            shape: const StadiumBorder(),
            child: InkWell(
              key: const Key('askodoxResultPillRestore'),
              customBorder: const StadiumBorder(),
              onTap: () => setState(() => _boardMinimizedFor = null),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(children: [
                  Expanded(
                    child: Text('$label ▲',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _ink)),
                  ),
                ]),
              ),
            ),
          ),
        ),
        if (selected != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: InputChip(
              key: const Key('askodoxSelectedContext'),
              label: Text(askodoxComparableLabel(selected) ?? selected.title,
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
              avatar: const Icon(Icons.push_pin_outlined, size: 14),
              onPressed: () => setState(() => _boardMinimizedFor = null),
              onDeleted: () => setState(() => _focusedMatch = null),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ]),
    );
  }

  /// Index of the user's latest message: where the current exchange starts.
  int get _currentExchangeStart {
    for (var i = _turns.length - 1; i >= 0; i--) {
      if (_turns[i].isUser) return i;
    }
    return 0;
  }

  /// The companion between the results and the conversation: its face,
  /// state and what it is saying / guiding right now.
  Widget _companionStage(bool te) => askodoxCompanionInChatOn ? _companionBar(te) : _companionWords(te);

  /// Owner 2026-12-10: no figure in the chat -- only the companion's idle words (found N / one more detail /
  /// guidance / success / help) as plain text. Busy moods say nothing here: the status line under the conversation
  /// says what is happening.
  Widget _companionWords(bool te) {
    const busy = {
      AskodoxCompanionMood.listening,
      AskodoxCompanionMood.understanding,
      AskodoxCompanionMood.thinking,
      AskodoxCompanionMood.speaking,
      AskodoxCompanionMood.idle,
      AskodoxCompanionMood.greeting,
    };
    final mood = _companionMood;
    final guidance = _companionGuidance();
    final results = _actionConfirmed ? 0 : _latestResults()?.matches.length ?? 0;
    final foundLabel = _lang == 'te' || _lang == 'en' || _lang == 'hi'
        ? null
        : askodoxChatLabel('found_pick', _lang, count: results);
    final String? line = guidance ??
        (busy.contains(mood)
            ? null
            : (foundLabel != null && results > 0 && mood == AskodoxCompanionMood.explaining)
                ? foundLabel
                : askodoxCompanionLine(mood, telugu: te, results: results, lang: _lang,
                    subject: ref.watch(universalDealControllerProvider).deal?.subject));
    if (line == null || line.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('askodoxCompanionWords'),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Text(line,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: AskodoxLook.muted, fontWeight: FontWeight.w600, height: 1.3)),
    );
  }

  Widget _companionBar(bool te) => AskodoxCompanionBar(
        key: const Key('askodoxCompanionBar'),
        mood: _companionMood,
        telugu: te,
        lang: _lang,
        // Smaller while results are on screen: the conversation stays visible.
        size: _pinnedResultsTurn == null ? 88 : 60,
        results: _actionConfirmed ? 0 : _latestResults()?.matches.length ?? 0,
        onTap: _onCompanionTap,
        // After an assistant reply the reply itself is the message: no second
        // bubble restating it between turns (APK 1275). Live states
        // (listening / understanding / thinking) still show their line.
        showLine: (_voicePhase == _VoicePhase.idle || _voicePhase == _VoicePhase.recording) &&
            (_turns.isEmpty ||
                _turns.last.isUser ||
                _resultsByTurn.containsKey(_turns.length - 1) ||
                const {
                  AskodoxCompanionMood.listening,
                  AskodoxCompanionMood.understanding,
                  AskodoxCompanionMood.thinking,
                }.contains(_companionMood)),
        guidance: _companionGuidance(),
        subject: ref.watch(universalDealControllerProvider).deal?.subject,
        foundLabel: _lang == 'te' || _lang == 'en' || _lang == 'hi'
            ? null
            : askodoxChatLabel('found_pick', _lang, count: _latestResults()?.matches.length ?? 0),
      );

  String _answerCapability(AskodoxTaxonomyMatch match) {
    final te = _te;
    final label = match.label;
    final text = match.provider
        ? (te
            ? 'తప్పకుండా! ASKODOX లో డెలివరీ / రైడ్ పార్ట్‌నర్‌గా చేరవచ్చు: ఒకసారి అప్లై చేయండి, స్టాఫ్ రివ్యూ తర్వాత ఆన్‌లైన్‌కి వెళ్లి దగ్గరి రిక్వెస్ట్‌లు అంగీకరించవచ్చు. మీరు అంగీకరించిన తర్వాతే కస్టమర్ వివరాలు కనిపిస్తాయి.'
            : askodoxSaid('Yes! You can join ASKODOX as a delivery / ride partner: apply once, and after a quick staff review go online and accept nearby requests. Customer details are shared only after you accept.'))
        : (te
            ? 'అవును -- $label: దగ్గరి షాప్ నుంచి ఆర్డర్ చేసి డెలివరీ ఎంచుకోవచ్చు, లేదా డెలివరీ పార్ట్‌నర్‌తో పికప్ పంపవచ్చు. ఏది కావాలి?'
            : askodoxSaid('Yes -- {0}: order from a nearby place and choose delivery, or send a pickup with an ASKODOX delivery partner. Which would you like?', [label]));
    _addCardTurns(null, text, (i) => _taxonomyByTurn[i] = match);
    return text;
  }

  Widget _taxonomyActions(bool te, AskodoxTaxonomyMatch match) {
    final kind = match.mobilityKind;
    final sendKind = const ['parcel', 'documents', 'local_delivery', 'pickup_drop'].contains(kind)
        ? kind!
        : (match.actions.contains('request_ride') ? (kind ?? 'ride_taxi') : 'local_delivery');
    final subject = match.label.toLowerCase().replaceAll(' delivery', '');
    return Padding(
      key: ValueKey('askodoxTaxonomyActions-${match.key}'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(spacing: 8, runSpacing: 6, children: [
        if (match.provider)
          ActionChip(
            key: const Key('askodoxJoinAsPartner'),
            avatar: const Icon(Icons.delivery_dining_rounded, size: 18),
            label: Text(te ? 'పార్ట్‌నర్‌గా చేరండి' : askodoxSaid('Join as a partner')),
            onPressed: () => context.push('/mobility?tab=3'),
          )
        else ...[
          if (match.actions.contains('order') && subject.isNotEmpty && subject != 'delivery')
            ActionChip(
              key: const Key('askodoxTaxonomyOrderNearby'),
              avatar: const Icon(Icons.storefront_outlined, size: 18),
              label: Text(te ? 'దగ్గరలో $subject' : askodoxSaid('{0} near me', [subject])),
              onPressed: _sending ? null : () => _send(te ? 'దగ్గరలో $subject' : '$subject near me'),
            ),
          ActionChip(
            key: const Key('askodoxTaxonomySendPickup'),
            avatar: const Icon(Icons.local_shipping_outlined, size: 18),
            label: Text(match.actions.contains('request_ride')
                ? (te ? 'రైడ్ బుక్ చేయండి' : askodoxSaid('Book a ride'))
                : (te ? 'పికప్ / పార్సెల్ పంపండి' : askodoxSaid('Send a pickup / parcel'))),
            onPressed: () {
              final draft = MobilityDraft(kind: sendKind);
              ref.read(askodoxMobilityDraftProvider.notifier).state = draft;
              context.push(draft.location);
            },
          ),
        ],
      ]),
    );
  }

  Future<void> _answerFromVideo(String videoRef, String question, bool speakResponse) async {
    _setStatus('video_read');
    AskodoxVideoAnswer? answer;
    try {
      answer = await ref.read(askodoxVideoServiceProvider).ask(videoRef, question, language: _lang);
    } catch (_) {
      answer = null;
    }
    if (!mounted) return;
    final te = _lang == 'te';
    final text = answer == null
        ? (te
            ? askodoxTalk('ఇప్పుడు ఈ వీడియో అధ్యయనాన్ని చేరుకోలేకపోయాను. "వీడియో ప్రశ్నలు" తెరిచి మళ్లీ అడగండి.')
            : askodoxWordsFor('I could not reach this video\'s study right now. Open "Ask about this video" and try again.'))
        : askodoxVideoAnswerText(answer.answer, answer.timestamps,
            found: answer.found, lang: _lang, basis: answer.basis);
    setState(() {
      _turns.add(ConversationTurnRecord(text: text, isUser: false));
      _sending = false;
    });
    _keepChat();
    _scrollBottom();
    if (speakResponse) unawaited(_speakReply(text, userText: question));
  }

  /// An uploaded video's grounded study (fact sheet + Q&A + market +
  /// next steps); a next step continues in THIS conversation.
  Future<void> _openUploadStudy(String studyRef) async {
    final lang = _lang;
    final pages = ref.read(askodoxDetailPagesOpenProvider.notifier);
    pages.state++;
    final String? result;
    try {
      result = await Navigator.of(context, rootNavigator: true).push<String>(MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AskodoxAppBar(title: Text(askodoxChatLabel('video_study_ask', lang))),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            AskodoxVideoStudyPanel(
              videoRef: studyRef,
              lang: lang,
              onFollow: (ask) => Navigator.of(context).pop('$askodoxVideoFollowUpPrefix$ask'),
            ),
          ]),
        ),
      ));
    } finally {
      pages.state = pages.state > 0 ? pages.state - 1 : 0;
    }
    if (!mounted || result == null || !result.startsWith(askodoxVideoFollowUpPrefix)) return;
    final ask = result.substring(askodoxVideoFollowUpPrefix.length).trim();
    if (ask.isNotEmpty) await _send(ask);
  }

  /// A turn's message bubble and its notices.
  /// An assistant turn drawn as the one-screen answer card (fits the chat area; nothing scrolls down).
  Widget _answerCardTurn(int index, ConversationTurnRecord turn, AskodoxAnswerCard card, bool te) {
    final screen = MediaQuery.sizeOf(context).height;
    final speaking = _voicePhase == _VoicePhase.speaking;
    return Padding(
      key: ValueKey('askodoxAnswerCardTurn-$index'),
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onLongPress: () => _messageActions(turn, te, index: index),
        child: AskodoxAnswerCardView(
          card: card,
          language: _answerLang(index),
          // The chat area below the header and above the composer.
          maxHeight: (screen - 230).clamp(380.0, 760.0),
          extra: _cardExtraByTurn[index] ?? '',
          speaking: speaking,
          onSpeak: () => speaking
              ? unawaited(_stopSpeaking())
              : unawaited(_replayReply(askodoxCardSpokenReply(turn.text))),
          // A box opened = its words spoken (owner 2026-12-01); Mute still keeps it quiet (no force).
          onSpeakText: (words) async {
            await _stopSpeaking();
            if (mounted) unawaited(_speakReply(words, userText: words));
          },
          onMic: _sending ? null : () => unawaited(_startVoice()),
          onAsk: (say) {
            if (!_sending) unawaited(_send(say));
          },
          onFeedback: (useful) {
            if (!useful) unawaited(_reportWrongAnswer(turn, te, index: index));
          },
        ),
      ),
    );
  }

  List<Widget> _turnHead(int index, ConversationTurnRecord turn, bool te) => [
            if (_movedByTurn[index] case final moved? when turn.isUser)
              AskodoxMovedLine(from: moved.from, to: moved.to, te: te, onBack: () => _moveBack(index)),
            if (_cardByTurn[index] case final card? when !turn.isUser)
              _answerCardTurn(index, turn, card, te)
            else
            Align(
              alignment:
                  turn.isUser ? Alignment.centerRight : Alignment.centerLeft,
              child: GestureDetector(
               key: ValueKey('askodoxBubble-$index'),
               onLongPress: turn.text.trim().isEmpty ? null : () => _messageActions(turn, te, index: index),
               child: Container(
                constraints: BoxConstraints(maxWidth: AskodoxLook.fresh && !turn.isUser ? 620 : 330),
                margin: EdgeInsets.only(bottom: AskodoxLook.fresh && turn.isUser ? 16 : 10),
                padding: AskodoxLook.fresh && !turn.isUser
                    ? const EdgeInsets.symmetric(horizontal: 6)
                    : EdgeInsets.symmetric(horizontal: AskodoxLook.fresh ? 18 : 14, vertical: 11),
                decoration: AskodoxLook.fresh && !turn.isUser
                    ? null
                    : BoxDecoration(
                    color: turn.isUser ? _userFill : AskodoxLook.sheet,
                    borderRadius: turn.isUser ? _userShape : BorderRadius.circular(18),
                    border: turn.isUser
                        ? null
                        : Border.all(color: AskodoxLook.line)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final attachment in turn.attachments)
                      if (_sentImages[attachment['id']] case final bytes?)
                        if ('${attachment['id']}'.startsWith('gen_'))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: GestureDetector(
                              key: ValueKey('askodoxStudioImage-${attachment['id']}'),
                              onTap: () => _openStudioImage(bytes, te),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.memory(bytes,
                                    width: 260, height: 260, fit: BoxFit.cover, cacheWidth: 520,
                                    semanticLabel: attachment['name']),
                              ),
                            ),
                          )
                        else
                        Padding(
                          key: ValueKey('askodoxSentImage-${attachment['id']}'),
                          padding: const EdgeInsets.only(bottom: 6),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(bytes,
                                width: 180,
                                height: 140,
                                fit: BoxFit.cover,
                                cacheWidth: 360,
                                semanticLabel: attachment['name'],
                                errorBuilder: (_, __, ___) => Text(attachment['name'] ?? '',
                                    style: TextStyle(color: _userInk, fontSize: 12))),
                          ),
                        )
                      else
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(
                            switch (attachment['kind']) {
                              'video' => Icons.videocam_rounded,
                              'image' => Icons.image_rounded,
                              _ => Icons.description_rounded,
                            },
                            size: 16,
                            color: turn.isUser ? _userInk : _blue,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(attachment['name'] ?? '',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: turn.isUser ? _userInk : _ink,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700)),
                          ),
                        ]),
                      ),
                    for (final attachment in turn.attachments)
                      if (attachment['study_ref'] case final studyRef?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: ActionChip(
                            key: ValueKey('askodoxUploadStudy-$studyRef'),
                            avatar: const Icon(Icons.auto_awesome_motion_rounded, size: 16),
                            label: Text(askodoxChatLabel('video_study_ask', _answerLang(index))),
                            onPressed: () => _openUploadStudy(studyRef),
                          ),
                        )
                      else if (attachment['study_note'] case final note?)
                        Padding(
                          key: const Key('askodoxUploadStudyNote'),
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(note,
                              style: TextStyle(
                                  fontSize: 12, color: turn.isUser && !AskodoxLook.fresh ? AskodoxLook.sheet70 : _muted)),
                        ),
                    if (!turn.isUser && turn.text.isNotEmpty)
                      if (_replyLinksFor(index, turn) case final links when links.isNotEmpty)
                        AskodoxReplyLinkChips(turn: index, matches: links, te: te),
                    if (turn.text.isNotEmpty)
                      // Assistant replies render their structure (headings,
                      // points, bold, tables, links) -- never raw "**".
                      turn.isUser
                          ? Text(turn.text,
                              style: TextStyle(
                                  color: _userInk,
                                  fontSize: AskodoxLook.fresh ? 18 : null,
                                  height: AskodoxLook.fresh ? 1.5 : 1.35,
                                  fontWeight: FontWeight.w500))
                          : _revealTurn == index
                              ? ValueListenableBuilder<int?>(
                                  valueListenable: _revealNote,
                                  // Being read aloud: the text appears as it is spoken.
                                  builder: (_, end, __) => AskodoxRichReply(
                                      end != null ? askodoxRevealPrefix(turn.text, end) : turn.text,
                                      style: _replyStyle()),
                                )
                              : AskodoxRichReply(turn.text,
                                  style: _replyStyle()),
                    if (!turn.isUser && _voiceComingTurn == index)
                      Padding(
                        key: const Key('askodoxVoiceComing'),
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: 8),
                          Text(te ? 'వాయిస్ వస్తోంది…' : askodoxSaid('voice is coming…'),
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AskodoxLook.adapt(const Color(0xFF0F5E63)))),
                        ]),
                      ),
                  ],
                ),
              ),
              ),
            ),
            if (!turn.isUser && turn.text.trim().isNotEmpty) _replyIcons(index, turn, te),
            if (_signInTurn == index && _pendingSignInAction != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: FilledButton.icon(
                    key: const ValueKey('askodoxSignInToAct'),
                    onPressed: _sending ? null : _signInAndRetry,
                    icon: const Icon(Icons.phone_iphone_rounded),
                    label: Text(te ? 'సైన్ ఇన్ చేసి పంపండి' : askodoxSaid('Sign in and send')),
                  ),
                ),
              ),
            if (_roleNoticeByTurn[index] case final notice?)
              _RoleNotice(text: notice),
            if (_roleQuestionByTurn[index] case final role?)
              _RoleQuestion(
                question: askodoxRoleSwitchQuestion(role, telugu: te),
                switchLabel: te ? 'మారండి' : askodoxSaid('Switch'),
                keepLabel: te
                    ? '${askodoxUserRoleLabel(ref.watch(askodoxRoleProvider).active, telugu: true)}‌గానే ఉండండి'
                    : askodoxSaid('Stay {0}', [askodoxUserRoleLabel(ref.watch(askodoxRoleProvider).active)]),
                onSwitch: () => _switchRole(role, questionTurn: index),
                onKeep: () => _keepRole(index),
              ),
      ];

  /// What a turn found: catalogue / result cards.
  /// A turn's catalogue card (seller flow) and -- in the top workspace only --
  /// its result cards. The chat never shows result cards: the latest search
  /// lives ONCE in the workspace, and earlier searches are replaced, never
  /// left in the conversation as stale copies.
  List<Widget> _turnResults(int index, ConversationTurnRecord turn, bool te,
          {bool workspace = false, AskodoxBoardTab tab = AskodoxBoardTab.all}) => [
            if (_catalogueTurn == index && _catalogue != null)
              AskodoxCatalogueCard(
                template: _catalogue!,
                selected: _catalogueSelected,
                lang: _answerLang(index),
                onToggle: (key) => setState(() =>
                    _catalogueSelected.contains(key) ? _catalogueSelected.remove(key) : _catalogueSelected.add(key)),
                onSelectAll: () => setState(() => _catalogueSelected
                  ..clear()
                  ..addAll(_catalogue!.categories.map((c) => c.key))),
                onOpenEditor: _openCatalogueEditor,
              ),
            if ((workspace && index == _pinnedResultsTurn) || (!workspace && askodoxResultsInAnswer && !turn.isUser))
              if (_resultsByTurn[index] case final results?)
              _ChatResultsView(
                key: ValueKey(tab == AskodoxBoardTab.all ? 'askodoxChatResults-$index' : 'askodoxChatResults-$index-${tab.name}'),
                workspace: workspace,
                inline: !workspace,
                positions: _boardPositions,
                mega: _boardMegaFor == index,
                results: askodoxResultsForAttributes(askodoxResultsForTab(results, tab), _boardAttrsFor[index] ?? const {}),
                te: te,
                lang: _answerLang(index),
                retrying: _sending,
                onRetry: _dealByTurn.containsKey(index)
                    ? () => _retryMatching(index)
                    : null,
                isActionable: (match) => _actionableMatchKeys
                    .contains(_matchKey(results.dealId, match)),
                wasRequested: (match) => _requestSentMatchKeys
                    .contains(_matchKey(results.dealId, match)),
                onAsk: _sending
                    ? null
                    : (match) => _askAboutMatch(results.dealId, match),
                onCompare: _sending || results.local.length < 2
                    ? null
                    : (match) => _compareMatch(results, match),
                onRequestSent: (match, orderId) => _onRequestSent(results.dealId, match, orderId),
                orderIdFor: (match) => _orderByMatchKey[_matchKey(results.dealId, match)],
                requestContext: () => _requestContextFor(results.dealId),
                pendingQuestion: _pendingSellerQuestion,
                refreshTick: _dealRefreshTick,
                onAlternatives: (rows) => _showAlternatives(results.dealId, rows),
                onSupport: _dealSupport,
                // Referral / join chips only when the customer's own words are
                // about referring or offering -- otherwise Profile -> Refer.
                onRefer: _sending || !_growthPromptAllowed(index) ? null : () => _referProvider(index, results),
                onJoin: _sending || !_growthPromptAllowed(index) ? null : () => _joinAsProvider(index, results),
                onNotifyMe: _sending ? null : () => _notifyWhenAvailable(index, results),
                wantSubject: _wantSubjectFor(index),
                fromSimilar: _similarAsked.contains((_dealByTurn[index]?.subject ?? '').trim().toLowerCase()),
                signedIn: ref.read(authSessionProvider).user != null,
                onSearchFor: _sending
                    ? null
                    : (name) {
                        _similarAsked.add(name.trim().toLowerCase());
                        unawaited(_send(name));
                      },
              ),
      ];

  /// Owner 2026-12-03: the results a later reply talks about, as tiny link
  /// chips at its start (the cards themselves stay where they were shown).
  /// A reply that drew its own results needs none.
  List<UniversalMatch> _replyLinksFor(int index, ConversationTurnRecord turn) {
    if (_resultsByTurn.containsKey(index)) return const [];
    int? earlier;
    for (final key in _resultsByTurn.keys) {
      if (key < index && (earlier == null || key > earlier)) earlier = key;
    }
    final results = earlier == null ? null : _resultsByTurn[earlier];
    if (results == null || results.matches.isEmpty) return const [];
    return askodoxReplyLinks(turn.text, results.matches);
  }

  bool _growthPromptAllowed(int assistantTurn) {
    for (var i = assistantTurn - 1; i >= 0 && i < _turns.length; i--) {
      if (_turns[i].isUser) return _turns[i].context.isEmpty && askodoxAllowsGrowthPrompt(_turns[i].text);
    }
    return false;
  }

  /// New look: the last answer's choices stand at the side of the chat, not under it.
  bool _atSide(int index) => AskodoxLook.fresh && index == _turns.length - 1;

  /// Follow-ups under a turn: clarification choices, map pins, support.
  List<Widget> _turnFollowUps(int index, ConversationTurnRecord turn, bool te) => [
            if (_clarificationByTurn[index] case final clarification?)
              if (!_atSide(index) && identical(clarification, _pendingClarification) &&
                  index == _turns.length - 1)
                Padding(
                  key: const Key('askodoxClarificationOptions'),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    for (final option in clarification.options)
                      ActionChip(
                        label: Text(te ? option.teluguLabel : askodoxInWords(option.label),
                            style: const TextStyle(fontWeight: FontWeight.w800)),
                        onPressed: _sending
                            ? null
                            : () => _send(te ? option.teluguLabel : askodoxInWords(option.label)),
                      ),
                  ]),
                ),
            if (index == _turns.length - 1 && !turn.isUser && _routePinsNeeded())
              Padding(
                key: const Key('askodoxRoutePins'),
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 8, runSpacing: 6, children: [
                  ActionChip(
                    key: const Key('askodoxPickPickup'),
                    avatar: const Icon(Icons.trip_origin_rounded, size: 18),
                    label: Text(te ? 'పికప్ మ్యాప్‌లో' : askodoxSaid('Pickup on map')),
                    onPressed: _sending ? null : () => _pickRoutePoint(pickup: true),
                  ),
                  ActionChip(
                    key: const Key('askodoxPickDrop'),
                    avatar: const Icon(Icons.place_rounded, size: 18),
                    label: Text(te ? 'డ్రాప్ మ్యాప్‌లో' : askodoxSaid('Drop place on map')),
                    onPressed: _sending ? null : () => _pickRoutePoint(pickup: false),
                  ),
                ]),
              ),
            if (_taxonomyByTurn[index] case final match?) _taxonomyActions(te, match),
            if (_intelByTurn[index - 1] case final intel? when !turn.isUser)
              AskodoxIntelligenceCard(
                key: ValueKey('askodoxIntelCard-$index'),
                intelligence: intel,
                te: te,
                onOpen: (route) => context.push(route),
              ),
            if (_suggestionsByTurn[index - 1] case final chips?
                when !AskodoxLook.fresh && !turn.isUser && index == _turns.length - 1 && _clarificationByTurn[index] == null &&
                    (_cardByTurn[index]?.replies.isEmpty ?? true))
              Padding(
                key: const Key('askodoxSuggestionChips'),
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 8, runSpacing: 6, children: [
                  for (final (i, chip) in chips.indexed)
                    ActionChip(
                      key: ValueKey('askodoxSuggestionChip-$i'),
                      label: Text(chip, style: const TextStyle(fontWeight: FontWeight.w700)),
                      onPressed: _sending ? null : () => _send(chip),
                    ),
                ]),
              ),
            if (_shopMenuByTurn[index - 1] case final shopMenu? when !turn.isUser)
              AskodoxChatShopMenuCard(card: shopMenu, te: te),
            if (_madeBillsByTurn[index - 1] case final bills? when !turn.isUser)
              for (final b in bills)
                AskodoxTalkBill(key: ValueKey('askodoxTalkBill-${b['invoice']}'), businessId: '${b['business']}', invoiceId: '${b['invoice']}', te: te),
            if (_chatBillByTurn[index] case final bill? when !turn.isUser) AskodoxChatBillCard(card: bill, te: te),
            if (_calcByTurn[index] case final calc? when !turn.isUser) AskodoxCalcBillCard(card: calc, te: te),
            if (_serviceByTurn[index] case final service? when !turn.isUser)
              AskodoxServiceCard(
                card: service,
                te: te,
                location: ref.read(locationControllerProvider).hasPlace
                    ? (
                        lat: ref.read(locationControllerProvider).centre.latitude,
                        lon: ref.read(locationControllerProvider).centre.longitude
                      )
                    : null,
                onAction: (action, data) async {
                  final out = await ref
                      .read(askodoxPosRepositoryProvider)
                      .serviceFlow(action, requestId: '${service['id']}', data: data, te: _te);
                  final card = out['card'];
                  if (card is Map) _serviceByTurn[index] = Map<String, Object?>.from(card);
                  return out;
                },
              ),
            if (_fareByTurn[index] case final fare? when !turn.isUser)
              AskodoxFareCard(card: fare, te: te, onFind: (vehicle) => unawaited(_findTrip(fare, vehicle))),
            if (_rideWhereByTurn[index] case final where? when !turn.isUser)
              AskodoxRideWhereCard(
                  te: te,
                  pickup: where.pickup,
                  drop: where.drop,
                  onYes: (a, b) => unawaited(_dispatchTrip(where.vehicle, a, b))),
            if (_tripByTurn[index] case final trip? when !turn.isUser)
              AskodoxTripCard(card: trip, te: te, onChanged: (fresh) => _tripByTurn[index] = fresh),
            if (_joinByTurn[index] case final invite? when !turn.isUser) AskodoxJoinCard(te: te, invite: invite),
            if (_skillCardByTurn[index] case final skill? when !turn.isUser)
              // Keyed as the list's own child: a new message moves the cards, and a card must keep what it holds.
              KeyedSubtree(
                key: ObjectKey(skill),
                child: SizeChangedLayoutNotifier(
                    child: AskodoxSaidScope(
                  answers: _saidBySkill.putIfAbsent(skill, AskodoxSaidAnswers.new),
                  child: askodoxSkillCard(skill, te: te, onDone: (line) {
                    _saidBySkill[skill]?.done(line);
                    unawaited(_store.save(_turns));
                  }, onSay: (line) {
                    if (mounted && !_speechMuted && !_sending) unawaited(_speakCardReply(line, ''));
                  }),
                )),
              ),
            // Owner 2026-12-11: a step that sends / publishes / changes a setting waits for అవును / సరిచెయ్యి / కాదు here.
            if (_confirmByTurn[index] case final confirm? when !turn.isUser && !_atSide(index))
              AskodoxChatConfirmRow(
                kind: confirm.kind,
                lang: _answerLang(index),
                enabled: !_sending,
                onAnswer: (answer) => unawaited(_answerConfirmAt(
                    index,
                    answer,
                    switch (answer) {
                      AskodoxConfirmAnswer.yes => askodoxConfirmWords(_answerLang(index)).yes,
                      AskodoxConfirmAnswer.edit => askodoxConfirmWords(_answerLang(index)).edit,
                      AskodoxConfirmAnswer.no || AskodoxConfirmAnswer.stop => askodoxConfirmWords(_answerLang(index)).no,
                    },
                    false)),
                onEdit: () => unawaited(_answerConfirmAt(
                    index, AskodoxConfirmAnswer.edit, askodoxConfirmWords(_answerLang(index)).edit, false)),
              ),
            if (_relayByTurn[index] case final relay? when !turn.isUser && !_atSide(index))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 8, children: [
                  ActionChip(
                    key: const Key('askodoxRelayToShop'),
                    label: Text(relay.shop.isEmpty
                        ? (te ? 'షాప్‌కి పంపు' : askodoxSaid('Send to the shop'))
                        : (te ? '${relay.shop} కి పంపు' : askodoxSaid('Send to {0}', [relay.shop]))),
                    onPressed: _sending
                        ? null
                        : () => unawaited(_relayNow(index, relay)),
                  ),
                ]),
              ),
            if (_directionsByTurn[index] case final place? when !turn.isUser && askodoxDirectionsUri(place) != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('askodoxChatDirections'),
                  onPressed: () => unawaited(
                      launchUrl(askodoxDirectionsUri(place)!, mode: LaunchMode.externalApplication)),
                  child: Text(te ? '${place.title} కి దారి' : askodoxSaid('Directions to {0}', [place.title])),
                ),
              ),
            if (_appActionByTurn[index - 1] case final appAction? when !turn.isUser && _shopMenuByTurn[index - 1] == null)
              // Canvas answer card: the page the person asked for, one big saffron button to open it.
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: AskodoxLook.sheet,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AskodoxLook.line)),
                child: Row(children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(14)),
                    child: Icon(Icons.apps_rounded, color: AskodoxLook.accentText),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(appAction.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800))),
                  const SizedBox(width: 10),
                  FilledButton(
                    key: ValueKey('askodoxAppAction-${appAction.key}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 48)),
                    onPressed: () => context.push(askodoxAppActionRoute(
                        appAction.route, index > 0 && _turns[index - 1].isUser ? _turns[index - 1].text : '')),
                    child: Text(te ? 'తెరవండి' : askodoxSaid('Open')),
                  ),
                ]),
              ),
            // One tap to the other side of the app, offered by the reply; gone once the app is on that side.
            if (_placeOfferByTurn[index - 1] case final place? when !AskodoxLook.fresh && !turn.isUser && !place.isAt(_placeNow))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 8, children: [
                  ActionChip(
                    key: ValueKey('askodoxSwitchMode-${place.seller ? 'seller' : 'buyer'}'),
                    avatar: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: Text(_offerLabel(place, te)),
                    onPressed: () => _takeOffer(index - 1, place),
                  ),
                ]),
              ),
            if (_guideByTurn[index] case final flow?)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(spacing: 8, children: [
                  ActionChip(
                    key: ValueKey('askodoxGuideOffer-${flow.id}'),
                    avatar: const Icon(Icons.assistant_navigation, size: 18),
                    label: Text(te ? 'స్క్రీన్‌పై చూపించు' : askodoxSaid('Show me on screen')),
                    onPressed: () => ref.read(askodoxGuideProvider.notifier).start(flow),
                  ),
                  ActionChip(
                    key: const Key('askodoxGuideSupport'),
                    avatar: const Icon(Icons.support_agent_rounded, size: 18),
                    label: Text(te ? 'కస్టమర్ కేర్' : askodoxSaid('Customer Care')),
                    onPressed: _sending
                        ? null
                        : () => _send(te ? 'నేను కస్టమర్ కేర్‌తో మాట్లాడాలి' : 'I want to talk to Customer Care'),
                  ),
                ]),
              ),
            if (index == _turns.length - 1 && !turn.isUser && _mobilityDraftFromChat() != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ActionChip(
                  key: const Key('askodoxMobilityForm'),
                  avatar: const Icon(Icons.edit_location_alt_outlined, size: 18),
                  label: Text(te ? 'రైడ్స్‌లో వివరాలు మార్చండి' : askodoxSaid('Edit in Rides & deliveries')),
                  onPressed: _sending ? null : _openMobilityForm,
                ),
              ),
            if (index == _turns.length - 1 && !turn.isUser && !_routePinsNeeded())
              if (_mobilityHandoffKind() case final kind?)
                Padding(
                  key: const Key('askodoxMobilityHandoff'),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ActionChip(
                    avatar: Icon(kind == 'parcel' || kind == 'documents' ? Icons.local_shipping_outlined : Icons.local_taxi_outlined, size: 18),
                    label: Text(kind == 'carpool'
                        ? (te ? 'కార్‌పూల్ చూడండి' : askodoxSaid('Find a carpool'))
                        : kind == 'parcel' || kind == 'documents' || kind == 'pickup_drop'
                            ? (te ? 'డెలివరీ పార్ట్‌నర్‌ను అడగండి' : askodoxSaid('Request a delivery partner'))
                            : (te ? 'డ్రైవర్‌ను అడగండి' : askodoxSaid('Request a driver'))),
                    onPressed: _sending ? null : () => _requestMobility(kind),
                  ),
                ),
            if (_supportByTurn[index] case final support?)
              _SupportCard(
                key: ValueKey('askodoxSupport-$index'),
                te: te,
                critical: support.critical,
                supportCase: _supportCaseByTurn[index],
                signedIn: ref.read(authSessionProvider).user != null,
                onCheckReply: (caseId) {
                  final session = ref.read(authSessionProvider);
                  return ref.read(askodoxSupportEscalationServiceProvider).caseStatus(
                        caseId,
                        authToken: session.user == null ? null : session.tokenPlaceholder,
                      );
                },
                onSendReply: (caseId, message) {
                  final session = ref.read(authSessionProvider);
                  return ref.read(askodoxSupportEscalationServiceProvider).reply(
                        caseId,
                        message,
                        authToken: session.user == null ? null : session.tokenPlaceholder,
                      );
                },
                onChat: () => _escalateToSupport(index),
                onOpen: _openExternal,
              ),
      ];

  Widget _chat(bool te) => NotificationListener<Notification>(
        onNotification: (n) {
          if (AskodoxLook.fresh && n is ScrollNotification) return _sideScrolled(n);
          // A card grew under the last words without a scroll.
          if (AskodoxLook.fresh && n is ScrollMetricsNotification && n.depth == 0 && n.metrics.axis == Axis.vertical && _autoScrolls == 0) {
            _sideAway.value = n.metrics.extentAfter > 60;
            return false;
          }
          if (n is SizeChangedLayoutNotification && _cardTopTurn != null) _showCardTop();
          return false;
        },
        // From the first touch the person holds the page.
        child: Listener(
            onPointerDown: (_) {
              _cardTopTurn = null;
              _talkTouched = true;
            },
            child: _chatList(te)),
      );

  Widget _chatList(bool te) => ListView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 18),
        children: [
          // Earlier exchanges (their results + messages) scroll up...
          for (final (index, turn) in _turns.indexed)
            if (index < _currentExchangeStart) ...[
              if (index == _cardTopTurn) SizedBox.shrink(key: _cardTop),
              ..._turnHead(index, turn, _answerLang(index) == 'te'),
              // Owner 2026-12-16 (was cards on top, 2026-12-10): the answer's words first, its cards right under them.
              if (askodoxResultsInAnswer) ..._turnResults(index, turn, _answerLang(index) == 'te'),
              // The active results are shown once, above the conversation.
              if (index != _pinnedResultsTurn && !askodoxResultsInAnswer) ..._turnResults(index, turn, _answerLang(index) == 'te'),
              ..._turnFollowUps(index, turn, _answerLang(index) == 'te'),
            ],
          // ...then the CURRENT exchange: its results first, the companion
          // in the middle, and the conversation itself at the bottom next to
          // the input -- however many results there are.
          for (final (index, turn) in _turns.indexed)
            if (index >= _currentExchangeStart && index != _pinnedResultsTurn && !askodoxResultsInAnswer)
              ..._turnResults(index, turn, _answerLang(index) == 'te'),
          _companionStage(te),
          for (final (index, turn) in _turns.indexed)
            if (index >= _currentExchangeStart) ...[
              if (askodoxResultsInAnswer && index == _currentExchangeStart) SizedBox.shrink(key: _exchangeTop),
              if (index == _cardTopTurn) SizedBox.shrink(key: _cardTop),
              // Owner 2026-12-16 (was cards on top, 2026-12-10): the answer's words first, its cards right under them.
              ..._turnHead(index, turn, _answerLang(index) == 'te'),
              if (askodoxResultsInAnswer) ..._turnResults(index, turn, _answerLang(index) == 'te'),
              ..._turnFollowUps(index, turn, _answerLang(index) == 'te'),
            ],
          if (_sending && _streamingReply != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                key: const Key('askodoxStreamingReply'),
                constraints: BoxConstraints(maxWidth: AskodoxLook.fresh ? 620 : 330),
                margin: const EdgeInsets.only(bottom: 10),
                padding: AskodoxLook.fresh
                    ? const EdgeInsets.symmetric(horizontal: 6)
                    : const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: AskodoxLook.fresh ? null : BoxDecoration(
                    color: AskodoxLook.sheet,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AskodoxLook.line)),
                child: ValueListenableBuilder<String?>(
                  valueListenable: _streamNote,
                  builder: (_, text, __) => AskodoxRichReply(text ?? '',
                      style: _replyStyle()),
                ),
              ),
            ),
          ..._statusLines(),
          if (_listingBanner != null) ...[
            const SizedBox(height: 6),
            _ListingBanner(
                message: _listingBanner!,
                isError: _listingBannerIsError,
                onSignIn: _listingNeedsSignIn ? () => context.push('/onboarding?signin=1') : null,
                signInLabel: te ? 'సైన్ ఇన్' : askodoxSaid('Sign in')),
          ],
          if (AskodoxLook.fresh)
            ValueListenableBuilder<double>(
                valueListenable: _sideFoot, builder: (_, foot, __) => SizedBox(height: foot)),
        ],
      );

  /// A tile's answer straight from the person's own data, shown as a chat turn (owner 2026-12-04: tiles answer at
  /// once, never through the AI). [asked] is shown as the person's words.
  Future<void> _tileTurn(String asked, Future<String> Function() answer) async {
    if (_sending) return;
    String reply;
    try {
      reply = await answer();
    } catch (_) {
      reply = _te ? askodoxTalk('ఇప్పుడు చూడలేకపోయాను. మళ్ళీ నొక్కండి.') : askodoxWordsFor('Could not read it right now. Please tap again.');
    }
    if (!mounted) return;
    setState(() {
      _active = true;
      _turns.add(ConversationTurnRecord(text: asked, isUser: true));
      _turns.add(ConversationTurnRecord(text: reply, isUser: false));
    });
    _scrollBottom();
    unawaited(_saveSnapshot());
  }

  /// The shop in view on the business side (the one Money / the menu shows).
  Future<String?> _shopInView() async {
    final shops = await ref.read(askodoxMyShopsProvider.future);
    final shop = askodoxPickShop(shops, ref.read(askodoxMoneyShopProvider));
    return shop == null ? null : '${shop['id']}';
  }

  /// Three big tiles under the greeting (canvas "Main"), per side (owner 2026-12-04): the business side answers
  /// today's sales / money in / dues from the shop's own numbers; the personal side shows the person's own money,
  /// bills to pay and shops nearby. Nothing waits for the AI.
  Widget _homeTiles(bool te) {
    final seller = ref.watch(askodoxSellerModeProvider);
    Future<String> shopAnswer(String tile) async {
      final id = await _shopInView();
      if (id == null) return te ? 'ఇంకా షాప్ లేదు. "నా షాప్ పెట్టు" అని చెప్పండి.' : askodoxSaid('No shop yet. Say "set up my shop".');
      final hub = await ref.read(askodoxPosRepositoryProvider).hub(id);
      return askodoxShopTileAnswer(tile, hub, te: te);
    }

    final peach = AskodoxLook.adapt(const Color(0xFFFFD9A8)), mint = AskodoxLook.adapt(const Color(0xFFBFE9E4)), rose = AskodoxLook.adapt(const Color(0xFFFFC9C0));
    final items = <(String, String, Color, IconData, VoidCallback)>[
      if (seller) ...[
        ('askodoxHomeTile-sales', te ? 'అమ్మకం' : askodoxSaid('Sales'), peach, Icons.storefront_outlined,
            () => unawaited(_tileTurn(te ? 'ఈ రోజు అమ్మకం ఎంత?' : askodoxSaid('How much did I sell today?'), () => shopAnswer('sales')))),
        ('askodoxHomeTile-payments', te ? 'పేమెంట్లు' : askodoxSaid('Payments'), mint, Icons.account_balance_wallet_outlined,
            () => unawaited(_tileTurn(te ? 'ఈ రోజు పేమెంట్లు ఎంత వచ్చాయి?' : askodoxSaid('How much money came in today?'), () => shopAnswer('payments')))),
        ('askodoxHomeTile-dues', te ? 'బాకీ' : askodoxSaid('Dues'), rose, Icons.receipt_long_outlined,
            () => unawaited(_tileTurn(te ? 'ఎవరెవరు బాకీ ఉన్నారు?' : askodoxSaid('Who owes me money?'), () => shopAnswer('dues')))),
      ] else ...[
        ('askodoxHomeTile-mymoney', te ? 'నా డబ్బు' : askodoxSaid('My money'), mint, Icons.account_balance_wallet_outlined,
            () => unawaited(_tileTurn(te ? 'ఈ రోజు నా డబ్బు ఎంత వచ్చింది?' : askodoxSaid('How much money came to me today?'), () async {
                  final events = await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents();
                  return askodoxOfflineAnswer(
                      const AskodoxOfflineAsk(span: AskodoxOfflineSpan.today, out: false), events, DateTime.now(), _lang);
                }))),
        ('askodoxHomeTile-bills', te ? 'కట్టాల్సినవి' : askodoxSaid('Bills to pay'), rose, Icons.receipt_long_outlined,
            () => context.push('/me/dues')),
        ('askodoxHomeTile-nearby', te ? 'దగ్గర షాపులు' : askodoxSaid('Shops nearby'), peach, Icons.storefront_outlined,
            () => unawaited(_send(te ? 'దగ్గరలో మంచి షాప్ చూపించు' : askodoxSaid('Show a good shop nearby')))),
      ],
    ];
    return Row(children: [
      for (final (i, (key, label, bg, icon, onTap)) in items.indexed) ...[
        if (i > 0) const SizedBox(width: 10),
        Expanded(
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              key: Key(key),
              borderRadius: BorderRadius.circular(18),
              onTap: _sending ? null : onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 92),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, color: _ink, size: 28),
                  const SizedBox(height: 8),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w800)),
                ]),
              ),
            ),
          ),
        ),
      ],
    ]);
  }


  /// Home of the new look (fresh_home.dart). A chosen agent's pages, a missing shop and bills waiting for the net show
  /// exactly as before (AskodoxAgentHome); the staff button is the last thing, not the first.
  List<Widget> _freshHome(bool te) => [
        if (_newChatCue case final cue?) Align(alignment: Alignment.centerLeft, child: _newChatCueLine(cue)),
        AskodoxFreshHome(
          lang: _lang,
          guidance: _companionGuidance(),
          busy: _sending,
          onSay: (words) => unawaited(_send(words)),
          onEdit: (words) {
            // Words already typed stay; these come after them.
            _controller.text = askodoxMergeVoiceDraft(_controller.text, words);
            _controller.selection = TextSelection.collapsed(offset: _controller.text.length);
            _focusNode.requestFocus();
          },
          chosen: askodoxOneSetupOn &&
              askodoxAgentById(ref.watch(askodoxAgentProvider), seller: ref.watch(askodoxSellerModeProvider)).id !=
                  askodoxAutoAgent,
          // The questions, the chosen work's pages and the staff button stand at the side (owner 2026-12-30).
          asks: (_) => askodoxOneSetupOn ? AskodoxAgentHome(te: te, bare: true, auto: const SizedBox.shrink()) : const SizedBox.shrink(),
        ),
        ValueListenableBuilder<double>(valueListenable: _sideFoot, builder: (_, foot, __) => SizedBox(height: foot)),
      ];

  Future<void> _openStaffWork(bool te) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await openStaffWorkspace(context, ref);
    if (!opened && mounted) {
      messenger.showSnackBar(SnackBar(
          content: Text(te
              ? askodoxTalk('స్టాఫ్ వర్క్‌స్పేస్ తెరవలేకపోయాం. కనెక్షన్ చూడండి.')
              : askodoxWordsFor('Could not open the Staff Workspace. Check the connection.'))));
    }
  }

  /// "You can ask": the title and its chips.
  Widget _homeAsk(bool te) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(te ? 'ఇవి అడగొచ్చు' : askodoxSaid('You can ask'),
            style: TextStyle(color: _muted, fontSize: 13, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        _homeAskChips(te),
      ]);

  /// Example questions as white pills; a tap asks it.
  /// One set per side (owner 2026-12-04): shop questions on the business side, the person's own on the personal side.
  /// Made for THIS person when ASKODOX knows them (owner 2027-01-02, data/home_for_you.dart); these fixed ones are the floor.
  List<String> _homeAsks(bool te) {
    final seller = ref.watch(askodoxSellerModeProvider);
    final mine = ref.watch(askodoxHomeForYouProvider).asks(seller: seller, shop: seller && askodoxPlaceOnTop ? ref.watch(askodoxPlaceProvider).shop : '');
    if (mine.isNotEmpty) return mine;
    if (seller && (ref.watch(askodoxSidePagesProvider).valueOrNull?.noShop ?? false)) {
      // No shop yet: how to begin, not "what happened in my shop today".
      return [
        askodoxWords(te, 'నా షాప్ ASKODOX లో పెట్టాలి', 'Put my shop on ASKODOX'),
        askodoxWords(te, 'నాకు పనివాళ్లు కావాలి', 'I need workers'),
        askodoxWords(te, 'నా పనికి కస్టమర్లు కావాలి', 'I want customers for my work'),
        askodoxWords(te, 'నాకు ఏ బిజినెస్ బాగుంటుంది?', 'Which business suits me?'),
      ];
    }
    return seller
        ? (te
            ? const ['నా షాప్‌లో ఈ రోజు ఏం జరిగింది?', 'ఒక బిల్ చేయి', 'బాకీ గుర్తులు పంపు', 'స్టాక్ తక్కువ ఉన్నవి ఏవి?']
            : [askodoxSaid('What happened in my shop today?'), askodoxSaid('Make a bill'), askodoxSaid('Send dues reminders'), askodoxSaid('What is low in stock?')])
        : (te
            ? const ['దగ్గరలో మంచి షాప్ చూపించు', 'ఈ నెల ఖర్చు ఎంత?', 'కరెంట్ బిల్ ఎప్పుడు కట్టాలి?', 'ఈ రోజు ఏం వండాలి?']
            : [askodoxSaid('Show a good shop nearby'), askodoxSaid('How much did I spend this month?'), askodoxSaid('When is my power bill due?'), askodoxSaid('What should I cook today?')]);
  }

  Widget _homeAskChips(bool te) {
    final asks = _homeAsks(te);
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final (i, q) in asks.indexed)
        ActionChip(
          key: Key('askodoxHomeAsk-$i'),
          label: Text(q, style: TextStyle(color: _ink, fontWeight: FontWeight.w600)),
          backgroundColor: AskodoxLook.sheet,
          side: BorderSide(color: AskodoxLook.line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          onPressed: _sending ? null : () => unawaited(_send(q)),
        ),
    ]);
  }

  /// The cart of the shop menu open in the chat, always just above the message box (owner 2026-11-17).
  Widget _shopCartBar(bool te) {
    final cart = ref.watch(askodoxChatShopCartProvider);
    if (cart == null || cart.count == 0) return const SizedBox.shrink();
    final money = cart.totalPaise % 100 == 0 ? '₹${cart.totalPaise ~/ 100}' : '₹${(cart.totalPaise / 100).toStringAsFixed(2)}';
    return Container(
      key: const Key('askodoxChatCartBar'),
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 4),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFF0F5E63)), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('${te ? askodoxHowMany(cart.count, 'ఐటమ్', 'ఐటమ్స్') : askodoxFill('{0} items', [cart.count])} · ${cart.kindLabel} · ${cart.shopName}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AskodoxLook.sheet70, fontSize: 12)),
            Text(money, style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w800, fontSize: 17)),
          ]),
        ),
        TextButton(
          key: const Key('askodoxChatCartShow'),
          onPressed: cart.show,
          style: TextButton.styleFrom(foregroundColor: AskodoxLook.sheet, minimumSize: const Size(44, 44)),
          child: Text(te ? 'చూడు' : askodoxSaid('View')),
        ),
        const SizedBox(width: 4),
        FilledButton(
          key: const Key('askodoxChatCartSend'),
          onPressed: () => unawaited(cart.send()),
          style: FilledButton.styleFrom(
              backgroundColor: AskodoxLook.sheet, foregroundColor: AskodoxLook.adapt(const Color(0xFF0F5E63)), minimumSize: const Size(44, 44)),
          child: Text(te ? 'ఆర్డర్ పెట్టు' : askodoxSaid('Place order'), style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ]),
    );
  }

  /// The new counter is taller: on a small phone with the keyboard open the box grows to 3 lines, so Send stays in sight.
  int _boxLines() {
    final view = View.of(context);
    return (view.physicalSize.height - view.viewInsets.bottom) / view.devicePixelRatio < 440 ? 3 : 5;
  }

  Widget _composer(bool te) => Container(
        padding: EdgeInsets.fromLTRB(
            10, AskodoxLook.fresh ? 10 : 8, 10, (AskodoxLook.fresh ? 10 : 8) + MediaQuery.paddingOf(context).bottom),
        // New look: the teal counter the person talks at, down to the edge of the screen.
        decoration: AskodoxLook.fresh
            ? BoxDecoration(color: AskodoxLook.dock, borderRadius: const BorderRadius.vertical(top: Radius.circular(30)))
            : BoxDecoration(
            color: AskodoxLook.sheet,
            border: Border(top: BorderSide(color: AskodoxLook.line))),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // Owner 2026-12-15: the bar's own wave already says the mic is listening -- no second box above it. The box
        // comes only when there are words heard to read (live mic).
        if (_voicePhase == _VoicePhase.recording || _voicePhase == _VoicePhase.transcribing)
          ValueListenableBuilder<int>(valueListenable: _voiceTick, builder: (_, __, ___) => _readingBox(te))
        // Owner 2026-12-01: while a reply is spoken, its controls are small icons UNDER that reply, not a big bar.
        else if (_voicePhase != _VoicePhase.idle && !(_voicePhase == _VoicePhase.speaking && _lastReplyIndex != null))
          ValueListenableBuilder<int>(valueListenable: _voiceTick, builder: (_, __, ___) => _voicePanel(te)),
        if (_attachments.isNotEmpty) _attachmentPreview(te),
        // Owner 2026-12-08: "Hey Asko" without pressing the mic, ONLY while this chat is in front and idle.
        if (askodoxHeyAskoInChat)
          AskodoxHeyAskoEar(
            idle: _voicePhase == _VoicePhase.idle && !_sending && !_talkMode,
            lang: _lang,
            onWake: () => unawaited(_startVoice()),
          ),
        // Owner 2026-12-12: ONE bar like Claude's -- + · words · eye · mic · Talk (Send once there are words / photos).
        // Mic: X (throw away) · live wave · Stop (words into the box) · Send (stop and send). Hold the mic = the ways
        // to talk (AI talk / face to face / AI link).
        AskodoxChatBar(
          controller: _controller,
          focusNode: _focusNode,
          te: te,
          // Owner phone 2026-11-28 (a friend's test): Enter starts the next line (the box grows to 5 lines); the round
          // up-arrow sends.
          multiline: true,
          maxLines: AskodoxLook.fresh ? _boxLines() : 5,
          hint: AskodoxLook.fresh
              ? _frameWord('చెప్పండి, నేను చేస్తాను', 'Tell me, I will do it')
              : _frameWord('మీకు ఏమి కావాలో చెప్పండి…', 'Tell me what you need…'),
          keyPrefix: 'askodoxComposer',
          fieldKey: const Key('askodoxComposerField'),
          micKey: const Key('askodoxComposerMic'),
          sendKey: const Key('askodoxComposerSend'),
          // Older keys the voice tests and the feature registry use.
          alsoKeys: const {
            'mic': Key('askodoxComposerMicHold'),
            'recCancel': Key('askodoxVoiceCancel'),
            'recSend': Key('askodoxVoiceStop'),
          },
          enabled: !_sending,
          // The ONE attachment control: Camera / Photos / Videos / Files.
          leading: AskodoxAttachButton(
            lang: _frame,
            enabled: !_sending,
            onPick: (choice) => choice == 'picture' ? _makePicture() : unawaited(_pickAttachment(choice)),
          ),
          agent: askodoxOneSetupOn ? AskodoxAgentPill(te: te, chatOpen: _active || AskodoxLook.fresh) : null,
          eyeOn: ref.watch(askodoxEyeOnProvider),
          // Owner 2026-12-25: no eye. Its place goes to the words (the camera is under +).
          onEye: askodoxEyeShown ? (on) => _eyeFromChat(on, te) : null,
          onCamera: askodoxEyeShown ? () => unawaited(_pickAttachment('camera')) : null,
          onMic: () => unawaited(_startVoice()),
          onMicLongPress: () => unawaited(_voiceModes(te)),
          onTalk: _enterTalkMode,
          onSend: () => unawaited(_sendFromComposer()),
          hasContent: _attachments.isNotEmpty,
          recording: _voicePhase == _VoicePhase.recording,
          reading: _voicePhase == _VoicePhase.transcribing,
          waveTick: _voiceTick,
          waveLevel: _barLevel,
          waveBars: _voiceLevelBars,
          waveKeyPrefix: 'askodoxLevelBar',
          onCancel: () => unawaited(_cancelVoice()),
          onStop: () => unawaited(_finishVoice(noSpeech: false, toField: true)),
          onSendNow: () => unawaited(_finishVoice(noSpeech: false)),
        ),
        // ONE small, global accuracy note (instead of a warning on every
        // result): shown once results / answers are on screen.
        if (_active)
          Padding(
            key: const Key('askodoxAccuracyNote'),
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _frame == 'hi'
                  ? 'ASKODOX से गलती हो सकती है। ज़रूरी जानकारी एक बार जाँच लें।'
                  : _frameWord('ASKODOX తప్పులు చేయవచ్చు. ముఖ్యమైన వివరాలు ఒకసారి సరిచూసుకోండి.', 'ASKODOX can make mistakes. Check important details.'),
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AskodoxLook.fresh ? AskodoxLook.dockSoft : AskodoxLook.adapt(const Color(0xFF795D41)),
                  fontSize: 10.5),
            ),
          ),
      ]),
      );

  /// While the mic listens: the words being heard (live mic), above the bar. No words = no box (owner 2026-12-15): the
  /// bar itself shows the live wave, X, Stop and Send, and waits with its own spinner while the recording is read.
  Widget _readingBox(bool te) {
    final words = _voicePhase == _VoicePhase.recording ? (_micLive?.text ?? '').trim() : '';
    if (words.isEmpty) return const SizedBox.shrink();
    final elapsed = _voiceSampleInterval * _voiceTicks;
    final mm = elapsed.inMinutes.toString().padLeft(2, '0');
    final ss = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return KeyedSubtree(
      key: const Key('askodoxVoicePanel'),
      child: AskodoxChatBarReading(
        key: const Key('askodoxComposerReading'),
        status: te ? 'వింటున్నాను…' : askodoxSaid('Listening…'),
        statusKey: const Key('askodoxVoiceStatus'),
        // Live mic (speed fix 4): the words appear while the person speaks.
        words: words,
        wordsKey: const Key('askodoxVoiceLiveWords'),
        elapsed: '$mm:$ss',
        elapsedKey: const Key('askodoxVoiceElapsed'),
      ),
    );
  }

  /// The eye in the chat bar (the same eye as the bar on every page): open = it watches the ASKODOX screen and
  /// speaks when something goes wrong; closed = it answers only when asked.
  void _eyeFromChat(bool on, bool te) {
    unawaited(ref.read(askodoxEyeOnProvider.notifier).set(on));
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text(askodoxEyeSwitchLine(on, te))));
  }

  /// While ASKODOX thinks or speaks: status and the reply's voice controls (pause / mute / stop).
  Widget _voicePanel(bool te) {
    final status = switch (_voicePhase) {
      _VoicePhase.recording => te ? 'వింటున్నాను…' : askodoxSaid('Listening…'),
      _VoicePhase.transcribing => te ? 'అర్థం చేసుకుంటున్నాను…' : askodoxSaid('Understanding…'),
      _VoicePhase.thinking => '',
      _VoicePhase.speaking => te ? 'మాట్లాడుతున్నాను…' : askodoxSaid('Speaking…'),
      _VoicePhase.idle => '',
    };
    return Container(
      key: const Key('askodoxVoicePanel'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: AskodoxLook.line),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 10, offset: Offset(0, 2))]),
      child: Row(children: [
        // The docked companion above listens/thinks/speaks; the panel keeps the plain mic/speaker cue.
        CircleAvatar(
          key: const Key('askodoxVoicePulse'),
          radius: 14,
          backgroundColor: AskodoxLook.adapt(const Color(0xFF0F5E63)),
          child: Icon(_voicePhase == _VoicePhase.speaking ? Icons.volume_up_rounded : Icons.mic_rounded,
              color: AskodoxLook.sheet, size: 16),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(status,
              key: const Key('askodoxVoiceStatus'),
              style: TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w800)),
        ),
        const SizedBox(width: 6),
        if (_voicePhase == _VoicePhase.speaking) ...[
          IconButton(
            key: Key(_speechPaused ? 'askodoxResumeSpeaking' : 'askodoxPauseSpeaking'),
            tooltip: _speechPaused ? (te ? 'కొనసాగించు' : askodoxSaid('Resume')) : (te ? 'పాజ్' : askodoxSaid('Pause')),
            visualDensity: VisualDensity.compact,
            onPressed: _speechPaused ? _resumeSpeaking : _pauseSpeaking,
            icon: Icon(_speechPaused ? Icons.play_arrow_rounded : Icons.pause_rounded),
          ),
          IconButton(
            key: const Key('askodoxMuteSpeaking'),
            tooltip: te ? 'వాయిస్ జవాబులు మ్యూట్' : askodoxSaid('Mute voice replies'),
            visualDensity: VisualDensity.compact,
            onPressed: _toggleMute,
            icon: const Icon(Icons.volume_off_rounded),
          ),
          TextButton(
            key: const Key('askodoxStopSpeaking'),
            onPressed: _stopSpeaking,
            child: Text(te ? 'ముగించు' : askodoxSaid('Stop')),
          ),
        ],
      ]),
    );
  }

  /// The newest assistant reply (where the speaking controls sit), or null.
  int? get _lastReplyIndex {
    for (var i = _turns.length - 1; i >= 0; i--) {
      if (!_turns[i].isUser && _turns[i].text.trim().isNotEmpty) return i;
    }
    return null;
  }

  final Map<int, bool> _replyLiked = {};

  /// Small icons under a reply (owner 2026-12-01, like Claude's chat): like, dislike, repeat, copy -- and, while
  /// this reply is spoken, pause / mute / stop right here instead of a separate bar.
  Widget _replyIcons(int index, ConversationTurnRecord turn, bool te) {
    final speakingHere = _voicePhase == _VoicePhase.speaking && index == _lastReplyIndex;
    final liked = _replyLiked[index];
    Widget icon(String key, IconData glyph, String tip, VoidCallback onTap, {Color? color}) => IconButton(
          key: Key(key),
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
          iconSize: 19,
          color: color ?? _muted,
          onPressed: onTap,
          icon: Icon(glyph),
        );
    return Padding(
      key: ValueKey('askodoxReplyIcons-$index'),
      padding: const EdgeInsets.only(left: 2, bottom: 6, top: 0),
      child: Wrap(spacing: 0, children: [
        if (speakingHere) ...[
          icon(_speechPaused ? 'askodoxResumeSpeaking' : 'askodoxPauseSpeaking',
              _speechPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              _speechPaused ? (te ? 'కొనసాగించు' : askodoxSaid('Resume')) : (te ? 'పాజ్' : askodoxSaid('Pause')),
              _speechPaused ? _resumeSpeaking : _pauseSpeaking,
              color: AskodoxLook.accentText),
          icon('askodoxStopSpeaking', Icons.stop_rounded, te ? 'ముగించు' : askodoxSaid('Stop'), () => unawaited(_stopSpeaking()),
              color: AskodoxLook.accentText),
          icon('askodoxMuteSpeaking', Icons.volume_off_rounded, te ? 'వాయిస్ జవాబులు మ్యూట్' : askodoxSaid('Mute voice replies'),
              _toggleMute),
        ] else
          icon('askodoxReplyRepeat-$index', Icons.replay_rounded, te ? 'మళ్ళీ వినిపించు' : askodoxSaid('Play again'),
              () => unawaited(_replayReply(askodoxCardSpokenReply(turn.text)))),
        icon('askodoxReplyCopy-$index', Icons.copy_rounded, te ? 'కాపీ' : askodoxSaid('Copy'), () {
          unawaited(Clipboard.setData(ClipboardData(text: askodoxPlainReply(turn.text).trim())));
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(SnackBar(content: Text(te ? 'కాపీ అయింది' : askodoxSaid('Copied')), duration: const Duration(seconds: 1)));
        }),
        icon('askodoxReplyLike-$index', liked == true ? Icons.thumb_up_rounded : Icons.thumb_up_outlined,
            te ? 'బాగుంది' : askodoxSaid('Good answer'), () => setState(() => _replyLiked[index] = true),
            color: liked == true ? AskodoxLook.good : null),
        icon('askodoxReplyDislike-$index', liked == false ? Icons.thumb_down_rounded : Icons.thumb_down_outlined,
            te ? 'బాగోలేదు' : askodoxSaid('Bad answer'), () {
          setState(() => _replyLiked[index] = false);
          unawaited(_reportWrongAnswer(turn, te, index: index));
        }),
      ]),
    );
  }

  /// Long-press on any message: copy, select text, share (the Android share
  /// sheet -- the user picks where; nothing is posted by ASKODOX), and for
  /// replies: replay aloud and mute / unmute voice replies.
  Future<void> _messageActions(ConversationTurnRecord turn, bool te, {int? index}) async {
    final text = turn.isUser ? turn.text.trim() : askodoxPlainReply(turn.text).trim();
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const Key('askodoxMessageCopy'),
            leading: const Icon(Icons.copy_rounded),
            title: Text(te ? 'కాపీ' : askodoxSaid('Copy')),
            onTap: () => Navigator.pop(sheet, 'copy'),
          ),
          ListTile(
            key: const Key('askodoxMessageSelect'),
            leading: const Icon(Icons.text_fields_rounded),
            title: Text(te ? 'టెక్స్ట్ ఎంచుకోండి' : askodoxSaid('Select text')),
            onTap: () => Navigator.pop(sheet, 'select'),
          ),
          ListTile(
            key: const Key('askodoxMessageShare'),
            leading: const Icon(Icons.share_rounded),
            title: Text(te ? 'షేర్' : askodoxSaid('Share')),
            onTap: () => Navigator.pop(sheet, 'share'),
          ),
          if (!turn.isUser) ...[
            ListTile(
              key: const Key('askodoxMessageReplay'),
              leading: const Icon(Icons.replay_rounded),
              title: Text(te ? 'మళ్లీ వినిపించు' : askodoxSaid('Replay aloud')),
              onTap: () => Navigator.pop(sheet, 'replay'),
            ),
            ListTile(
              key: const Key('askodoxMessageMute'),
              leading: Icon(_speechMuted ? Icons.volume_up_rounded : Icons.volume_off_rounded),
              title: Text(_speechMuted
                  ? (te ? 'వాయిస్ జవాబులు ఆన్' : askodoxSaid('Turn voice replies on'))
                  : (te ? 'వాయిస్ జవాబులు మ్యూట్' : askodoxSaid('Mute voice replies'))),
              onTap: () => Navigator.pop(sheet, 'mute'),
            ),
            // Self-correction (owner 2026-11-10): staff see it, write the right answer, and the AI
            // follows it from then on.
            ListTile(
              key: const Key('askodoxMessageWrong'),
              leading: Icon(Icons.report_gmailerrorred_rounded, color: AskodoxLook.adapt(const Color(0xFFCF3117))),
              title: Text(te ? 'ఈ జవాబు తప్పు' : askodoxSaid('This answer is wrong')),
              onTap: () => Navigator.pop(sheet, 'wrong'),
            ),
          ],
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: text));
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(te ? 'కాపీ అయింది' : askodoxSaid('Copied'))));
        }
      case 'select':
        await showDialog<void>(
          context: context,
          builder: (dialog) => AlertDialog(
            content: SingleChildScrollView(
              child: SelectableText(text, key: const Key('askodoxMessageSelectable')),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialog), child: Text(te ? 'మూసేయి' : askodoxSaid('Close'))),
            ],
          ),
        );
      case 'share':
        try {
          await _device.invokeMethod<bool>('shareText', <String, Object?>{'text': text, 'title': 'ASKODOX'});
        } catch (_) {
          if (mounted) _voiceError(te ? askodoxTalk('షేర్ చేయలేకపోయాను.') : askodoxWordsFor('Could not open sharing.'));
        }
      case 'replay':
        await _replayReply(turn.text);
      case 'mute':
        await _toggleMute();
      case 'wrong':
        await _reportWrongAnswer(turn, te, index: index);
    }
  }

  /// "This answer is wrong": the reply + the question before it go (masked by the server) to staff
  /// review. Nothing changes for others until staff approve a correct answer.
  Future<void> _reportWrongAnswer(ConversationTurnRecord turn, bool te, {int? index}) async {
    var question = '';
    final at = index ?? _turns.indexOf(turn);
    for (var i = at - 1; i >= 0 && i < _turns.length; i--) {
      if (_turns[i].isUser) {
        question = _turns[i].text.trim();
        break;
      }
    }
    final reasons = <(String, String, String)>[
      ('wrong', 'Wrong / not true', 'తప్పు సమాచారం'),
      ('outdated', 'Old information', 'పాత సమాచారం'),
      ('not_helpful', 'Did not answer my question', 'నా ప్రశ్నకు జవాబు కాదు'),
    ];
    final note = TextEditingController();
    final reason = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(te ? 'ఏం తప్పు?' : askodoxSaid('What was wrong?'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                key: const Key('askodoxWrongAnswerNote'),
                controller: note,
                maxLength: 300,
                decoration: InputDecoration(
                    hintText: te ? 'సరైనది తెలిస్తే రాయండి (కావాలంటే)' : askodoxSaid('The right answer, if you know it (optional)')),
              ),
            ),
            for (final r in reasons)
              ListTile(
                key: ValueKey('askodoxWrongAnswer-${r.$1}'),
                title: Text(te ? r.$3 : askodoxInWords(r.$2)),
                trailing: const Icon(Icons.send_rounded, size: 18),
                onTap: () => Navigator.pop(sheet, r.$1),
              ),
          ]),
        ),
      ),
    );
    if (reason == null || !mounted) return;
    final result = await ref.read(askodoxSignedApiProvider).post<Map<String, Object?>>(
      '/api/in-app/answer-feedback',
      body: {
        'question': question.length > 2000 ? question.substring(0, 2000) : question,
        'answer': () {
          final plain = askodoxPlainReply(turn.text).trim();
          return plain.length > 6000 ? plain.substring(0, 6000) : plain;
        }(),
        'reason': reason,
        'note': note.text.trim(),
        'locale': _lang,
      },
    );
    if (!mounted) return;
    final ok = result is ApiSuccess<Map<String, Object?>>;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        key: const Key('askodoxWrongAnswerSent'),
        content: Text(ok
            ? (te ? 'ధన్యవాదాలు! ఇప్పుడే సరిచేస్తున్నాను.' : askodoxSaid('Thanks! Fixing it now.'))
            : (te ? askodoxTalk('ఇప్పుడు పంపలేకపోయాం. మళ్ళీ ప్రయత్నించండి.') : askodoxWordsFor('Could not send now. Please try again.')))));
    // Owner 2026-12-05: the wrong answer is fixed AT ONCE in the chat (the report still goes to the night agent).
    final label = reasons.firstWhere((r) => r.$1 == reason, orElse: () => reasons.first);
    unawaited(_send(askodoxComplaintAsk(question, te ? label.$3 : askodoxInWords(label.$2), note.text, te: te)));
  }

  /// Level for bar [i]; the newest sample is the right-most bar.
  double _barLevel(int i) {
    final offset = _voiceLevelBars - _voiceLevels.length;
    final index = i - offset;
    return index < 0 ? 0 : _voiceLevels[index];
  }

  Widget _attachmentPreview(bool te) => Container(
        key: const Key('askodoxAttachmentPreview'),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
        decoration: BoxDecoration(
            color: AskodoxLook.adapt(const Color(0xFFFDF3E6)),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AskodoxLook.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            height: 64,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final (index, attachment) in _attachments.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Stack(children: [
                    Container(
                      key: ValueKey('askodoxAttachment-$index'),
                      width: 150,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                          color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(10)),
                      child: Row(children: [
                        if (attachment.isImage)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.memory(attachment.bytes,
                                width: 44, height: 44, fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => _attachmentIcon(attachment.kind)),
                          )
                        else
                          _attachmentIcon(attachment.kind),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(attachment.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                      ]),
                    ),
                    Positioned(
                      right: 0,
                      top: 0,
                      child: InkWell(
                        key: ValueKey('askodoxRemoveAttachment-$index'),
                        onTap: _sending || _analyzingAttachments
                            ? null
                            : () => setState(() => _attachments.removeAt(index)),
                        child: Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(Icons.close_rounded, size: 16, color: _muted),
                        ),
                      ),
                    ),
                  ]),
                ),
            ]),
          ),
          if (_analyzingAttachments)
            Row(key: const Key('askodoxAttachmentAnalyzing'), children: [
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(askodoxChatLabel(
                      // photo / video / file words exist in en / te / hi; other languages keep their own line.
                      const {'en', 'te', 'hi'}.contains(_lang) ? 'attach_$_analyzingKind' : 'attach_analyzing',
                      _lang))),
              TextButton(
                key: const Key('askodoxCancelAttachment'),
                onPressed: _cancelAttachmentAnalysis,
                child: Text(askodoxChatLabel('cancel', _lang)),
              ),
            ]),
        ]),
      );

  Widget _attachmentIcon(String kind) => SizedBox(
        width: 44,
        height: 44,
        child: Icon(
          switch (kind) {
            'video' => Icons.video_file_outlined,
            'image' => Icons.image_outlined,
            _ => Icons.insert_drive_file_outlined,
          },
          color: _blue,
        ),
      );

  @override
  void dispose() {
    if (AskodoxBackGoesHome.homeChat.value == _closeChatOnBack) AskodoxBackGoesHome.homeChat.value = null;
    if (AskodoxStartupHint.homeBusy == _inUse) AskodoxStartupHint.homeBusy = null;
    _statusSlowTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _router?.routerDelegate.removeListener(_routeMoved);
    AskodoxNetQuality.instance.state.removeListener(_onNetChanged);
    _device.setMethodCallHandler(null);
    _newChatCueTimer?.cancel();
    _modeBannerTimer?.cancel();
    askodoxShoppingMode = false;
    _lipSyncTimer?.cancel();
    _revealTimer?.cancel();
    _streamNote.dispose();
    _revealNote.dispose();
    _voiceTick.dispose();
    unawaited(_micLiveSub?.cancel());
    _micLiveSendTimer?.cancel();
    if (_micLive != null) unawaited(askodoxLiveMicStop());
    // (No ref use while disposing.)
    _voiceTimer?.cancel();
    _voiceTimer = null;
    _talkLoop?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    _scrollController.dispose();
    _sideAway.dispose();
    _sideFoot.dispose();
    super.dispose();
  }
}

class _DemoProfileCard extends StatelessWidget {
  const _DemoProfileCard(
      {required this.name,
      required this.category,
      required this.meta,
      required this.icon,
      required this.onTap});
  final String name;
  final String category;
  final String meta;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        width: 168,
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AskodoxLook.adapt(const Color(0xFFFCEEDA)))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(
                radius: 20,
                backgroundColor: AskodoxLook.line,
                child: Icon(icon, color: _blue, size: 21)),
            const Spacer(),
            Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                    color: AskodoxLook.line,
                    borderRadius: BorderRadius.circular(10)),
                child: Text('DEMO',
                    style: TextStyle(
                        color: AskodoxLook.adapt(const Color(0xFF0F5E63)),
                        fontSize: 9,
                        fontWeight: FontWeight.w900))),
          ]),
          const SizedBox(height: 10),
          Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: _ink, fontSize: 15, fontWeight: FontWeight.w900)),
          const SizedBox(height: 3),
          Text(category,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: _muted, fontSize: 12, fontWeight: FontWeight.w600)),
          const Spacer(),
          Text(meta,
              style: TextStyle(
                  color: _ink, fontSize: 12, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

class _ListingBanner extends StatelessWidget {
  const _ListingBanner({required this.message, required this.isError, this.onSignIn, this.signInLabel = 'Sign in'});
  final String message;
  final bool isError;
  final VoidCallback? onSignIn;
  final String signInLabel;

  @override
  Widget build(BuildContext context) {
    final color = isError ? AskodoxLook.adapt(const Color(0xFFCF2F17)) : AskodoxLook.adapt(const Color(0xFF2B8239));
    final background =
        isError ? AskodoxLook.adapt(const Color(0xFFEEE2E0)) : AskodoxLook.adapt(const Color(0xFFE1F0E8));
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.3))),
      child: Row(children: [
        Icon(
            isError
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
            color: color),
        const SizedBox(width: 10),
        Expanded(
            child: Text(message,
                style: TextStyle(
                    color: color, fontWeight: FontWeight.w700, height: 1.3))),
        if (onSignIn != null)
          TextButton(
              key: const Key('askodoxListingSignIn'), onPressed: onSignIn, child: Text(signInLabel)),
      ]),
    );
  }
}

class _RoleNotice extends StatelessWidget {
  const _RoleNotice({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.center,
        child: Container(
          key: const Key('askodoxRoleNotice'),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
              color: AskodoxLook.line,
              borderRadius: BorderRadius.circular(14)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.swap_horiz_rounded,
                size: 16, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
            const SizedBox(width: 6),
            Flexible(
              child: Text(text,
                  style: TextStyle(
                      color: AskodoxLook.adapt(const Color(0xFF0F5E63)),
                      fontSize: 12,
                      fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      );
}

/// Rich result cards embedded directly under an assistant reply -- local
/// matches first, then online options, then videos. Not a separate page.
class _RoleQuestion extends StatelessWidget {
  const _RoleQuestion({
    required this.question,
    required this.switchLabel,
    required this.keepLabel,
    required this.onSwitch,
    required this.onKeep,
  });

  final String question;
  final String switchLabel;
  final String keepLabel;
  final VoidCallback onSwitch;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.center,
        child: Container(
          key: const Key('askodoxRoleQuestion'),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          decoration: BoxDecoration(
              color: AskodoxLook.line,
              borderRadius: BorderRadius.circular(14)),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 6,
            children: [
              Text(question,
                  style: TextStyle(
                      color: AskodoxLook.adapt(const Color(0xFF0F5E63)), fontWeight: FontWeight.w800)),
              TextButton(onPressed: onSwitch, child: Text(switchLabel)),
              TextButton(onPressed: onKeep, child: Text(keepLabel)),
            ],
          ),
        ),
      );
}

/// "Need more help? Contact ASKODOX Support" -- shown only after ASKODOX AI
/// tried (or at once for critical issues). The case carries the whole
/// conversation so the user never repeats themselves.
class _SupportCard extends StatefulWidget {
  const _SupportCard({
    super.key,
    required this.te,
    required this.critical,
    required this.onChat,
    required this.onOpen,
    this.supportCase,
    this.signedIn = false,
    this.onCheckReply,
    this.onSendReply,
  });

  final bool te;
  final bool critical;
  final AskodoxSupportCase? supportCase;
  /// Only somebody who is signed in has a number to be called on.
  final bool signedIn;
  final Future<Map<String, Object?>?> Function(String caseId)? onCheckReply;
  final Future<Map<String, Object?>?> Function(String caseId, String message)? onSendReply;
  final Future<void> Function() onChat;
  final Future<void> Function(String uri) onOpen;

  @override
  State<_SupportCard> createState() => _SupportCardState();
}

class _SupportCardState extends State<_SupportCard> {
  bool _busy = false;
  String? _reply;
  String? _staffMessage;
  bool _canReply = false;
  final _answer = TextEditingController();

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _send(String caseId) async {
    final text = _answer.text.trim();
    if (text.isEmpty || widget.onSendReply == null) return;
    setState(() => _busy = true);
    final status = await widget.onSendReply!(caseId, text);
    if (!mounted) return;
    if (status != null) _answer.clear();
    _show(status, sent: status != null);
  }

  Future<void> _check(String caseId) async {
    setState(() => _busy = true);
    final status = await widget.onCheckReply!(caseId);
    if (!mounted) return;
    _show(status);
  }

  void _show(Map<String, Object?>? status, {bool sent = false}) {
    final te = widget.te;
    // The latest message from ASKODOX Support (staff), shown as-is.
    final messages = status?['messages'];
    String? staff;
    if (messages is List) {
      for (final m in messages.reversed) {
        if (m is Map && m['from'] == 'staff' && m['kind'] == 'message') {
          staff = '${m['body'] ?? ''}'.trim();
          break;
        }
      }
    }
    setState(() {
      _staffMessage = (staff?.isNotEmpty ?? false) ? staff : null;
      _canReply = status?['can_reply'] == true;
      _busy = false;
      if (sent) {
        _reply = te ? 'మీ జవాబు సపోర్ట్‌కి వెళ్ళింది.' : askodoxSaid('Your answer was sent to Support.');
      } else if (status == null) {
        _reply = te ? askodoxTalk('స్థితి ఇప్పుడు అందుబాటులో లేదు.') : askodoxWordsFor('Status is unavailable right now.');
      } else {
        final state = '${status['status'] ?? ''}';
        final note = status['resolution_note']?.toString();
        _reply = switch (state) {
          'RESOLVED' || 'CLOSED' => (te ? 'సపోర్ట్ పరిష్కరించింది: ' : askodoxSaid('Support resolved it: ')) + (note ?? ''),
          'WAITING_FOR_USER' => te ? 'సపోర్ట్‌కి మీ నుండి ఇంకా వివరాలు కావాలి.' : askodoxSaid('Support needs more information from you.'),
          'IN_PROGRESS' => te ? 'సపోర్ట్ టీమ్ పని చేస్తోంది.' : askodoxSaid('A support agent is working on it.'),
          _ => te ? 'కేసు తెరిచి ఉంది; ఇంకా సమాధానం లేదు.' : askodoxSaid('Case open; no reply yet.'),
        };
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final supportCase = widget.supportCase;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: widget.critical ? AskodoxLook.adapt(const Color(0xFFEDE2E2)) : AskodoxLook.adapt(const Color(0xFFFDF3E6)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
              color: widget.critical ? AskodoxLook.adapt(const Color(0xFFEEDBDA)) : AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.support_agent_rounded, color: _blue),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
                te ? 'ఇంకా పరిష్కారం కాలేదా? ASKODOX టీమ్‌కి పంపండి'
                    : askodoxSaid('Still not solved? Send it to the ASKODOX team'),
                style: TextStyle(color: _ink, fontWeight: FontWeight.w900)),
          ),
        ]),
        const SizedBox(height: 8),
        if (supportCase == null)
          FilledButton.icon(
            key: const Key('askodoxSupportChat'),
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    await widget.onChat();
                    if (mounted) setState(() => _busy = false);
                  },
            icon: const Icon(Icons.send_rounded),
            label: Text(te ? 'ASKODOX టీమ్‌కి పంపు' : askodoxSaid('Send to ASKODOX team')),
          )
        else ...[
          Text(
            te
                ? 'టికెట్ #${supportCase.caseId} ASKODOX టీమ్‌కి పంపాం (ఈ సంభాషణ మొత్తం వారికి చేరింది, మళ్ళీ చెప్పనక్కర్లేదు). ${widget.signedIn ? 'మా మనిషి మీకు తిరిగి కాల్ చేస్తారు.' : 'సమాధానం ఇక్కడే వస్తుంది.'}'
                : askodoxSaid('Ticket #{0} sent to the ASKODOX team (with this whole conversation -- no need to explain again). {1}', [supportCase.caseId, widget.signedIn ? askodoxSaid('Our person will call you back.') : askodoxSaid('The answer comes back here.')]),
            key: const Key('askodoxSupportCaseCreated'),
            style: TextStyle(color: AskodoxLook.adapt(const Color(0xFF2B8239)), fontWeight: FontWeight.w700),
          ),
          // The team calls back (owner 2026-12-27) or answers the ticket here.
          Wrap(spacing: 8, children: [
            if (widget.onCheckReply != null)
              TextButton.icon(
                key: const Key('askodoxSupportCheckReply'),
                onPressed: _busy ? null : () => _check(supportCase.caseId),
                icon: const Icon(Icons.mark_email_unread_outlined),
                label: Text(te ? 'సమాధానం చూడండి' : askodoxSaid('Check for reply')),
              ),
          ]),
          if (_reply != null)
            Text(_reply!, key: const Key('askodoxSupportReply'), style: TextStyle(color: _ink)),
          if (_staffMessage != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text((te ? 'సపోర్ట్: ' : askodoxSaid('Support: ')) + _staffMessage!,
                  key: const Key('askodoxSupportStaffMessage'),
                  style: TextStyle(color: _ink, fontWeight: FontWeight.w700)),
            ),
          if (_canReply && widget.onSendReply != null)
            Row(children: [
              Expanded(
                child: TextField(
                  key: const Key('askodoxSupportAnswer'),
                  controller: _answer,
                  maxLength: 2000,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                      isDense: true,
                      counterText: '',
                      hintText: te ? 'సపోర్ట్‌కు సమాధానం…' : askodoxSaid('Answer Support…')),
                ),
              ),
              IconButton(
                key: const Key('askodoxSupportSend'),
                tooltip: te ? 'పంపు' : askodoxSaid('Send'),
                onPressed: _busy ? null : () => _send(supportCase.caseId),
                icon: Icon(Icons.send_rounded, color: _blue),
              ),
            ]),
        ],
      ]),
    );
  }
}

/// Rich result cards embedded directly under an assistant reply, grouped by
/// source (ASKODOX sellers, individual, used, surplus, deals, nearby shops,
/// online, videos). Not a separate page; empty sections are never shown.
class _ChatResultsView extends StatelessWidget {
  const _ChatResultsView({
    super.key,
    required this.results,
    required this.te,
    this.lang = 'en',
    required this.retrying,
    required this.isActionable,
    required this.wasRequested,
    required this.onRequestSent,
    this.onRefer,
    this.onJoin,
    this.onNotifyMe,
    this.onAsk,
    this.onRetry,
    this.onCompare,
    this.orderIdFor,
    this.requestContext,
    this.pendingQuestion,
    this.refreshTick = 0,
    this.onAlternatives,
    this.onSupport,
    this.wantSubject,
    this.fromSimilar = false,
    this.signedIn = true,
    this.onSearchFor,
    this.workspace = false,
    this.inline = false,
    this.positions,
    this.mega = false,
  });

  final AskodoxChatResults results;

  /// Category box positions (owned by the screen: survive minimize).
  final Map<String, int>? positions;

  /// Mega expand: full cards (all details) inside the category boxes.
  final bool mega;

  /// Drawn in the top result workspace: the cards only -- no price summary
  /// strip, no "Online" heading over the comparison, no All / Local / Deals /
  /// Online chips (hidden UI; the data behind them is unchanged).
  final bool workspace;

  /// Inside the answer (owner 2026-12-02): plain sections with one swipe rail each -- no price strip, no tab board.
  final bool inline;
  final bool te;

  /// The conversation language (labels in hi/or/... come from the table).
  final String lang;
  final bool retrying;

  String _l(String key, String telugu, String english) =>
      lang == 'te' || lang == 'en' ? (te ? telugu : askodoxInWords(english)) : askodoxChatLabel(key, lang);
  final VoidCallback? onRetry;
  final VoidCallback? onJoin;
  final bool Function(UniversalMatch match) isActionable;
  final bool Function(UniversalMatch match) wasRequested;
  final void Function(UniversalMatch match)? onAsk;
  final void Function(UniversalMatch match)? onCompare;
  final void Function(UniversalMatch match, String? orderId) onRequestSent;
  final String? Function(UniversalMatch match)? orderIdFor;
  final Map<String, Object?> Function()? requestContext;
  final String? pendingQuestion;
  final int refreshTick;
  final void Function(List<Map<String, Object?>> rows)? onAlternatives;
  final Future<void> Function()? onSupport;

  /// Nothing to buy came back (owner 2026-12-20): what the buyer asked for, so the card can offer a closest item
  /// and ask nearby ASKODOX shops. Null = no card (sell asks, jobs, no subject).
  final String? wantSubject;
  final bool fromSimilar;
  final bool signedIn;
  final void Function(String name)? onSearchFor;

  /// "Know someone who does this? Refer them to ASKODOX."
  final VoidCallback? onRefer;

  /// "Tell me when it is available": shown when nothing (or nothing local)
  /// was found; one push later when a matching listing appears.
  final VoidCallback? onNotifyMe;

  @override
  Widget build(BuildContext context) {
    final hasLocal = results.hasLocal;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (results.failed)
          _notice(
            key: const Key('askodoxResultsFailed'),
            icon: Icons.cloud_off_rounded,
            text: te
                ? askodoxTalk('మ్యాచింగ్ ఇప్పుడు అందుబాటులో లేదు.')
                : askodoxWordsFor('Matching is unavailable right now.'),
            action: onRetry == null
                ? null
                : TextButton.icon(
                    key: const Key('askodoxResultsRetry'),
                    onPressed: retrying ? null : onRetry,
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(te ? 'మళ్లీ ప్రయత్నించండి' : askodoxSaid('Retry')),
                  ),
          ),
        if (results.signInRequired)
          _notice(
            key: const Key('askodoxResultsSignIn'),
            icon: Icons.lock_outline_rounded,
            text: te
                ? 'దగ్గర్లో రిక్వెస్ట్‌లు పంపడానికి సైన్ ఇన్ చేయండి.'
                : askodoxSaid('Sign in to send requests to local sellers and providers.'),
          ),
        for (final (i, tip) in results.advice.indexed)
          _notice(
            key: ValueKey('askodoxAdvice-$i'),
            icon: Icons.lightbulb_outline_rounded,
            text: te ? tip.textTe : askodoxInWords(tip.text),
          ),
        if (results.nextActions.contains('refer_provider') && onRefer != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            // Small, contextual: shown only when no ASKODOX provider has this
            // yet (seller, service provider, employer -- anyone). The online
            // options above stay; these two grow the local network.
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              if (onJoin != null)
                ActionChip(
                  key: const Key('askodoxJoinAsProvider'),
                  onPressed: onJoin,
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.storefront_rounded, size: 16),
                  label: Text(_l('join', 'మీరు సెల్లర్/ప్రొవైడరా? ASKODOXలో చేరండి', 'Seller or provider? Join ASKODOX')),
                ),
              ActionChip(
                key: const Key('askodoxReferProvider'),
                onPressed: onRefer,
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.person_add_alt_1_rounded, size: 16),
                label: Text(_l('refer', 'ఎవరైనా తెలుసా? సూచించండి', 'Know someone? Refer')),
              ),
            ]),
          ),
        if ((te ? results.scopeMessageTe : askodoxInWords(results.scopeMessage)) case final scope?)
          _notice(
            key: const Key('askodoxResultsScope'),
            icon: Icons.travel_explore_rounded,
            text: scope,
          ),
        // A provider problem (quota / rate limit / key / outage) is said as
        // that -- never dressed up as "nothing found".
        // The service banner only when NOTHING came back (owner 2026-10-29):
        // no source is required -- when others answered, a failing one is
        // simply not mentioned (it stays in diagnostics / Command Center).
        if (askodoxProviderProblemText(results, telugu: te) case final problem? when results.matches.isEmpty)
          _notice(
            key: const Key('askodoxResultsProviderError'),
            icon: Icons.cloud_off_rounded,
            text: problem,
          ),
        if (onSearchFor != null && (wantSubject ?? '').trim().isNotEmpty && askodoxNothingBuyable(results))
          AskodoxNothingFoundCard(
            key: ValueKey('askodoxNothingFound-${results.dealId ?? wantSubject}'),
            subject: wantSubject!.trim(),
            dealId: results.dealId,
            lang: lang,
            fromSimilar: fromSimilar,
            signedIn: signedIn,
            onSearchFor: onSearchFor!,
          ),
        if (results.searched && results.matches.isEmpty)
          _notice(
            key: const Key('askodoxResultsNone'),
            icon: Icons.search_off_rounded,
            text: askodoxNoResultsText(results, telugu: te),
          )
        else if ((results.broadcastSent ?? 0) > 0)
          _notice(
            key: const Key('askodoxResultsBroadcast'),
            icon: Icons.campaign_outlined,
            text: te
                ? 'మీ రిక్వెస్ట్‌ని ${results.broadcastSent} నమోదైన ASKODOX ప్రొవైడర్లకు కూడా పంపాను.'
                : askodoxSaid('Also sent to {0} registered ASKODOX provider(s) nearby.', [results.broadcastSent]),
          ),
        if (!workspace && !inline)
          if (AskodoxLocalOnlineSummary.of(results.matches) case final summary?) _compareStrip(summary),
        // Several kinds of results (local, sponsored, online, ...): ONE
        // compact horizontal comparison, like the approved reference. A
        // single kind, or an option with a live request/order, keeps the
        // sectioned layout below.
        if (_comparison case final groups?
            when !workspace && !inline &&
                !groups.any((g) => g.$1 == AskodoxCompareKind.local) &&
                groups.any((g) => g.$1 == AskodoxCompareKind.online))
          _heading(askodoxSegmentTitle(AskodoxResultSegment.online, telugu: te, hasLocal: false, lang: lang),
              Icons.public_rounded),
        if (_comparison case final groups? when !inline)
          _ComparisonBoard(
            key: const Key('askodoxComparison'),
            groups: groups,
            showTabs: !workspace,
            lang: te ? 'te' : lang,
            positions: positions,
            positionKey: results.dealId ?? '',
            boxes: workspace && mega,
            card: (match, kind) => _card(match, compact: !mega, kind: kind),
          )
        // Owner 2026-12-10: inside the answer every kind (used, new, nearby ...) sits SIDE BY SIDE in ONE
        // swipe row, each card with its kind on top -- a long column under the answer made the page boring.
        else if (inline && results.matches.length >= 2 && results.matches.every((m) => (orderIdFor?.call(m) ?? '').isEmpty))
          SingleChildScrollView(
            key: const ValueKey('askodoxRail-all'),
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (segment, rows) in askodoxGroupResults(results.matches, asRanked: true))
                  for (final match in rows)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 4),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(_segmentIcon(segment), size: 14, color: _muted),
                            const SizedBox(width: 4),
                            Text(askodoxSegmentTitle(segment, telugu: te, hasLocal: hasLocal, lang: lang),
                                style: TextStyle(color: _muted, fontSize: 12, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                        _card(match, compact: true),
                      ],
                    ),
              ],
            ),
          )
        else
        for (final (segment, rows) in askodoxGroupResults(results.matches)) ...[
          _heading(askodoxSegmentTitle(segment, telugu: te, hasLocal: hasLocal, lang: lang),
              _segmentIcon(segment)),
          // Several choices: ONE compact horizontal rail (swipe), so the
          // options stay visible without a long vertical feed. A single
          // option, or one with a live request/order, stays full width.
          if (rows.length >= 2 && rows.every((m) => (orderIdFor?.call(m) ?? '').isEmpty))
            SingleChildScrollView(
              key: ValueKey('askodoxRail-${segment.name}'),
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [for (final match in rows) _card(match, compact: true)],
              ),
            )
          else
            for (final match in rows) _card(match),
        ],
        if (results.sourcesWith('needs_location').isNotEmpty)
          Padding(
            key: const Key('askodoxNeedsLocation'),
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
              Text(te ? 'దగ్గరలోని షాపుల కోసం మీ ప్రాంతం చెప్పండి.' : askodoxSaid('Set your location to see nearby shops.'),
                  style: TextStyle(color: _muted, fontSize: 12)),
              TextButton(
                key: const Key('askodoxSetLocation'),
                onPressed: () => context.push('/location'),
                child: Text(te ? 'ప్రాంతం ఎంచుకోండి' : askodoxSaid('Set location')),
              ),
            ]),
          ),
        if (_sourceNote(te) case final note?)
          Padding(
            key: const Key('askodoxSourceStatus'),
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(note,
                style: TextStyle(color: _muted, fontSize: 12, height: 1.3)),
          ),
        // Below the cards: never takes the top space the cards move into.
        if (results.searched && !results.hasLocal && onNotifyMe != null)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 6),
            child: ActionChip(
              key: const Key('askodoxNotifyWhenAvailable'),
              onPressed: onNotifyMe,
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.notifications_active_outlined, size: 16),
              label: Text(te ? 'దొరికినప్పుడు నాకు చెప్పు' : askodoxSaid('Tell me when it is available')),
            ),
          ),
      ]),
    );
  }

  List<(AskodoxCompareKind, List<UniversalMatch>)>? get _comparison {
    if (results.matches.any((m) => (orderIdFor?.call(m) ?? '').isNotEmpty)) return null;
    final groups = askodoxCompareGroups(results.matches);
    // Two or more options (of any kinds) compare side by side; a single
    // option stays a full card.
    return results.matches.length >= 2 ? groups : null;
  }

  Widget _card(UniversalMatch match, {bool compact = false, AskodoxCompareKind? kind}) => _MatchCard(
        match: match,
        compact: compact,
        kind: kind,
        relatedVideos: chatResultActionFor(match) == ChatResultAction.watchVideo
            ? [
                for (final m in results.matches)
                  if (m.id != match.id && chatResultActionFor(m) == ChatResultAction.watchVideo) m,
              ]
            : const [],
        dealId: results.dealId,
        te: te,
        lang: lang,
        actionable: isActionable(match),
        alreadySent: wasRequested(match),
        onAsk: onAsk == null ? null : () => onAsk!(match),
        onCompare: onCompare == null ? null : () => onCompare!(match),
        onRequestSent: (orderId) => onRequestSent(match, orderId),
        orderId: orderIdFor?.call(match),
        requestContext: requestContext,
        pendingQuestion: pendingQuestion,
        refreshTick: refreshTick,
        onAlternatives: onAlternatives,
        onSupport: onSupport,
      );

  /// One honest line about sources that returned nothing or are down, so
  /// no section is ever faked.
  String? _sourceNote(bool te) {
    String label(String key) => switch (key) {
          'askodox' => te ? 'ASKODOX సెల్లర్లు' : askodoxSaid('ASKODOX sellers'),
          'nearby' => te ? 'దగ్గరలోని షాపులు' : askodoxSaid('nearby shops'),
          'used_deals' => te ? 'వాడినవి / డీల్స్' : askodoxSaid('used & deals'),
          'online' => te ? 'ఆన్‌లైన్ స్టోర్లు' : askodoxSaid('online stores'),
          'videos' => te ? 'వీడియోలు' : 'videos',
          'jobs' => te ? 'ఉద్యోగ సైట్లు' : askodoxSaid('job sites'),
          _ => key,
        };
    final none = results.sourcesWith('no_results').map(label).toList();
    // Quota / rate-limit / key / outage problems have their own notice.
    final down = askodoxProviderProblemText(results, telugu: te) != null
        ? <String>[]
        : results.sourcesWith('unavailable').map(label).toList();
    if (none.isEmpty && down.isEmpty) return null;
    // Phone test 2026-12-19: "ఫలితాలు లేవు: ASKODOX విక్రేతలు" meant nothing to the reader. A plain sentence.
    final mine = te ? 'ASKODOX సెల్లర్లు' : askodoxSaid('ASKODOX sellers');
    final others = none.where((n) => n != mine).toList();
    final parts = [
      if (none.contains(mine)) te ? 'ASKODOX లో దీనికి ఇంకా ఎవరూ చేరలేదు' : askodoxSaid('No one on ASKODOX offers this yet'),
      if (others.isNotEmpty) (te ? '${others.join(', ')} దొరకలేదు' : askodoxSaid('No results from: {0}', [others.join(', ')])),
      if (down.isNotEmpty) (te ? askodoxTalk('ప్రస్తుతం అందుబాటులో లేదు: ') : askodoxWordsFor('Not available right now: ')) + down.join(', '),
    ];
    return parts.join(' · ');
  }

  IconData _segmentIcon(AskodoxResultSegment segment) => switch (segment) {
        AskodoxResultSegment.askodoxMatches ||
        AskodoxResultSegment.registered =>
          Icons.verified_rounded,
        AskodoxResultSegment.individual => Icons.person_rounded,
        AskodoxResultSegment.ondc => Icons.storefront_rounded,
        AskodoxResultSegment.used => Icons.recycling_rounded,
        AskodoxResultSegment.surplus => Icons.inventory_2_rounded,
        AskodoxResultSegment.deals => Icons.local_offer_rounded,
        AskodoxResultSegment.nearbyExternal ||
        AskodoxResultSegment.widerLocal =>
          Icons.near_me_rounded,
        AskodoxResultSegment.jobs => Icons.work_outline_rounded,
        AskodoxResultSegment.online => Icons.public_rounded,
        AskodoxResultSegment.partner => Icons.storefront_rounded,
        AskodoxResultSegment.sponsored => Icons.campaign_rounded,
        AskodoxResultSegment.video => Icons.play_circle_outline_rounded,
      };

  /// Nearby vs online in one line each -- real prices only (a page price is
  /// marked), nearest distance, the online source.
  Widget _compareStrip(AskodoxLocalOnlineSummary s) {
    String money(double? v) => v == null ? _l('no_price', 'ధర అడగాలి', 'price on request') : '₹${v.toStringAsFixed(0)}';
    return Container(
      key: const Key('askodoxLocalOnlineCompare'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AskodoxLook.line,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AskodoxLook.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.near_me_rounded, size: 14, color: _blue),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${_l('nearby_from', 'దగ్గరలో', 'Nearby from')} ${money(s.localPrice)}'
              '${s.localDistanceKm == null ? '' : ' · ${s.localDistanceKm!.toStringAsFixed(1)} km'} · ${s.localCount}',
              key: const Key('askodoxCompareLocal'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ]),
        Row(children: [
          Icon(Icons.public_rounded, size: 14, color: _blue),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '${_l('online_from', 'ఆన్‌లైన్', 'Online from')} ${money(s.onlinePrice)}'
              '${s.onlinePrice != null && !s.onlineVerified ? (te ? ' (పేజీలో)' : askodoxSaid(' (page price)')) : ''}'
              '${s.onlineSource == null ? '' : ' · ${s.onlineSource}'} · ${s.onlineCount}',
              key: const Key('askodoxCompareOnline'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
        ]),
      ]),
    );
  }

  Widget _heading(String text, IconData icon) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Row(children: [
          Icon(icon, size: 18, color: _blue),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w900, color: _ink)),
          ),
        ]),
      );

  Widget _notice({
    required Key key,
    required IconData icon,
    required String text,
    Widget? action,
  }) =>
      Container(
        key: key,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
            color: AskodoxLook.adapt(const Color(0xFFF7ECDA)),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AskodoxLook.adapt(const Color(0xFFF8EBD6)))),
        child: Row(children: [
          Icon(icon, size: 18, color: AskodoxLook.adapt(const Color(0xFFAE6113))),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(
                    color: AskodoxLook.adapt(const Color(0xFFA76216)), fontWeight: FontWeight.w700)),
          ),
          if (action != null) action,
        ]),
      );
}

Color _kindColor(AskodoxCompareKind kind) => switch (kind) {
      AskodoxCompareKind.local => AskodoxLook.adapt(const Color(0xFF298444)),
      AskodoxCompareKind.jobs => AskodoxLook.adapt(const Color(0xFF0F5E63)),
      AskodoxCompareKind.deals => AskodoxLook.adapt(const Color(0xFFCF1720)),
      AskodoxCompareKind.sponsored => AskodoxLook.adapt(const Color(0xFF906C23)),
      AskodoxCompareKind.online => AskodoxLook.adapt(const Color(0xFF0F5E63)),
      AskodoxCompareKind.affiliate => AskodoxLook.adapt(const Color(0xFF0F5E63)),
      AskodoxCompareKind.used => AskodoxLook.adapt(const Color(0xFFA2681A)),
      AskodoxCompareKind.surplus => AskodoxLook.adapt(const Color(0xFF297F72)),
      AskodoxCompareKind.videos => AskodoxLook.adapt(const Color(0xFFCF1720)),
      AskodoxCompareKind.shorts => AskodoxLook.adapt(const Color(0xFFCF1759)),
      AskodoxCompareKind.news => AskodoxLook.adapt(const Color(0xFF0F5E63)),
    };

/// The compact comparison after a request: a row of kind tabs (only the
/// kinds this request returned, with counts) above ONE horizontal rail of
/// labelled cards. "All" keeps every kind in column order.
class _ComparisonBoard extends StatefulWidget {
  const _ComparisonBoard(
      {super.key,
      required this.groups,
      required this.card,
      required this.lang,
      this.showTabs = true,
      this.positions,
      this.positionKey = '',
      this.boxes = false});

  /// Mega-expanded board: one box per category with up / down navigation.
  /// The default board keeps the locked one-rail layout (after 1303).
  final bool boxes;

  /// Result Board navigation: which card each category box shows, owned by
  /// the screen so it survives minimize / restore / mega expand.
  final Map<String, int>? positions;
  final String positionKey;

  final List<(AskodoxCompareKind, List<UniversalMatch>)> groups;

  /// The All / Local / Deals / Online chips. Hidden in the top workspace:
  /// then every card shows in ONE rail (no preview limit, no "View all"
  /// tiles that would need a chip to go back).
  final bool showTabs;
  final Widget Function(UniversalMatch match, AskodoxCompareKind kind) card;
  final String lang;

  @override
  State<_ComparisonBoard> createState() => _ComparisonBoardState();
}

class _ComparisonBoardState extends State<_ComparisonBoard> {
  AskodoxCompareKind? _only;

  int _at(AskodoxCompareKind kind, int count) =>
      askodoxBoardPosition(widget.positions?['${widget.positionKey}:${kind.name}'] ?? 0, count);

  void _move(AskodoxCompareKind kind, int count, int delta) {
    final next = askodoxBoardPosition(_at(kind, count) + delta, count);
    setState(() => (widget.positions ?? <String, int>{})['${widget.positionKey}:${kind.name}'] = next);
  }

  /// The top Result Board: one box per category, side by side; inside a box
  /// the customer moves up / down through that category (buttons, vertical
  /// swipe), with a "2/10" counter.
  Widget _boxes() => SingleChildScrollView(
        key: const Key('askodoxComparisonRail'),
        scrollDirection: Axis.horizontal,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (kind, rows) in widget.groups)
            if (rows.isNotEmpty) _box(kind, rows),
        ]),
      );

  Widget _box(AskodoxCompareKind kind, List<UniversalMatch> rows) {
    final at = _at(kind, rows.length);
    final match = rows[at];
    final color = _kindColor(kind);
    final many = rows.length >= 2;
    Widget arrow(String key, IconData icon, int delta, bool enabled, String label) => IconButton(
          key: ValueKey('askodoxCategory$key-${kind.name}'),
          tooltip: label,
          visualDensity: VisualDensity.compact,
          iconSize: 20,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          onPressed: enabled ? () => _move(kind, rows.length, delta) : null,
          icon: Icon(icon, color: enabled ? color : AskodoxLook.adapt(const Color(0xFF795D41))),
        );
    return Padding(
      key: ValueKey('askodoxCategoryBox-${kind.name}'),
      padding: const EdgeInsets.only(right: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(askodoxCompareLabel(kind, widget.lang),
              style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 12)),
          if (many) ...[
            const SizedBox(width: 6),
            Text('${at + 1}/${rows.length}',
                key: ValueKey('askodoxCategoryCounter-${kind.name}'),
                style: TextStyle(color: _muted, fontWeight: FontWeight.w700, fontSize: 11.5)),
            arrow('Prev', Icons.keyboard_arrow_up_rounded, -1, at > 0,
                switch (widget.lang) { 'te' => 'ముందుది', 'hi' => 'पिछला', _ => askodoxSaid('Previous') }),
            arrow('Next', Icons.keyboard_arrow_down_rounded, 1, at < rows.length - 1,
                switch (widget.lang) { 'te' => 'తర్వాతది', 'hi' => 'अगला', _ => askodoxSaid('Next') }),
          ],
        ]),
        GestureDetector(
          key: ValueKey('askodoxCategorySwipe-${kind.name}'),
          behavior: HitTestBehavior.translucent,
          onVerticalDragEnd: many
              ? (details) {
                  final v = details.primaryVelocity ?? 0;
                  if (v.abs() < 80) return;
                  _move(kind, rows.length, v < 0 ? 1 : -1); // swipe up = next
                }
              : null,
          // A box is one screen-width column; the next category is a swipe
          // to the side.
          child: SizedBox(
            width: (MediaQuery.sizeOf(context).width - 40).clamp(220.0, 420.0),
            child: KeyedSubtree(
                key: ValueKey('askodoxKind-${kind.name}-${match.id}'), child: widget.card(match, kind)),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.showTabs && widget.boxes) return _boxes();
    final all = switch (widget.lang) { 'te' => 'అన్నీ', 'hi' => 'सभी', _ => askodoxSaid('All') };
    final total = widget.groups.fold<int>(0, (n, g) => n + g.$2.length);
    Widget tab(String key, String label, int count, Color color, bool selected, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: InkWell(
            key: ValueKey('askodoxCompareTab-$key'),
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: selected ? color : AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: selected ? color : AskodoxLook.line),
              ),
              child: Text('$label  $count',
                  style: TextStyle(
                      color: selected ? AskodoxLook.sheet : color, fontWeight: FontWeight.w800, fontSize: 12.5)),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      // One kind only: its label is on every card; no tab row needed.
      if (widget.showTabs && widget.groups.length >= 2)
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(children: [
          tab('all', all, total, AskodoxLook.adapt(const Color(0xFF2B1A0B)), _only == null, () => setState(() => _only = null)),
          for (final (kind, rows) in widget.groups)
            tab(kind.name, askodoxCompareLabel(kind, widget.lang), rows.length, _kindColor(kind), _only == kind,
                () => setState(() => _only = _only == kind ? null : kind)),
        ]),
      ),
      // "All" = a short preview of every group (at most
      // [askodoxAllPreviewPerGroup] each) with "View all" for the rest; a
      // selected category shows only its own results. Same cards either way.
      SingleChildScrollView(
        key: const Key('askodoxComparisonRail'),
        scrollDirection: Axis.horizontal,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (kind, rows) in widget.groups)
            if (_only == null || _only == kind) ...[
              for (final match in (widget.showTabs && _only == null && widget.groups.length >= 2
                  ? rows.take(askodoxAllPreviewPerGroup)
                  : rows))
                KeyedSubtree(key: ValueKey('askodoxKind-${kind.name}-${match.id}'), child: widget.card(match, kind)),
              if (widget.showTabs && _only == null && widget.groups.length >= 2 && rows.length > askodoxAllPreviewPerGroup)
                _viewAll(kind, rows.length),
            ],
        ]),
      ),
    ]);
  }

  /// "View all / అన్ని చూడండి" after a group's preview: opens that category.
  Widget _viewAll(AskodoxCompareKind kind, int count) {
    final label = switch (widget.lang) { 'te' => 'అన్ని చూడండి', 'hi' => 'सभी देखें', _ => askodoxSaid('View all') };
    final color = _kindColor(kind);
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: InkWell(
        key: ValueKey('askodoxViewAll-${kind.name}'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _only = kind),
        child: Container(
          width: 84,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: .35)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.arrow_forward_rounded, size: 18, color: color),
            const SizedBox(height: 4),
            Text(label,
                textAlign: TextAlign.center,
                softWrap: true,
                style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11.5, height: 1.25)),
            Text('${askodoxCompareLabel(kind, widget.lang)} · $count',
                textAlign: TextAlign.center,
                softWrap: true,
                style: TextStyle(color: _muted, fontSize: 10.5, height: 1.25)),
          ]),
        ),
      ),
    );
  }
}

class _MatchCard extends ConsumerStatefulWidget {
  const _MatchCard({
    required this.match,
    required this.te,
    required this.lang,
    required this.onRequestSent,
    this.dealId,
    this.actionable = false,
    this.alreadySent = false,
    this.onAsk,
    this.onCompare,
    this.orderId,
    this.requestContext,
    this.pendingQuestion,
    this.refreshTick = 0,
    this.onAlternatives,
    this.onSupport,
    this.compact = false,
    this.kind,
    this.relatedVideos = const [],
  });
  final UniversalMatch match;

  /// The other videos in these results (the viewer's Related / Next list).
  final List<UniversalMatch> relatedVideos;

  /// The comparison column this card sits in (its visible label).
  final AskodoxCompareKind? kind;
  final String? dealId;
  final bool te;

  /// The language of the answer this card belongs to.
  final String lang;

  /// A card inside a horizontal rail: fixed width, short title, only the
  /// essential facts (price/salary, distance/place, source) -- the rest is
  /// behind Details.
  final bool compact;

  /// AI-first: Send request / Connect is exposed only once the user has
  /// discussed this option with ASKODOX or asked for the seller.
  final bool actionable;
  final bool alreadySent;
  final VoidCallback? onAsk;
  final VoidCallback? onCompare;
  final void Function(String? orderId) onRequestSent;
  final String? orderId;
  final Map<String, Object?> Function()? requestContext;
  final String? pendingQuestion;
  final int refreshTick;
  final void Function(List<Map<String, Object?>> rows)? onAlternatives;
  final Future<void> Function()? onSupport;

  @override
  ConsumerState<_MatchCard> createState() => _MatchCardState();
}

class _MatchCardState extends ConsumerState<_MatchCard> {
  static final _compact = FilledButton.styleFrom(
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    minimumSize: const Size(0, 34),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  static final _compactOutline = OutlinedButton.styleFrom(
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    minimumSize: const Size(0, 34),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  static final _compactText = TextButton.styleFrom(
    visualDensity: VisualDensity.compact,
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    minimumSize: const Size(0, 34),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  bool _placing = false;
  bool _orderFailed = false;
  bool _needsSignIn = false;
  String? _orderStatusMessage;

  UniversalMatch get _match => widget.match;

  /// A seller's own photo is served by ASKODOX as a relative path.
  String _resolvedImage(String url) {
    if (!url.startsWith('/')) return url;
    final base = ref.read(appConfigProvider).apiBaseUrl;
    return base == null ? url : base.resolve(url).toString();
  }

  Future<void> _openDirections(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _share() async {
    final m = _match;
    final text = [
      m.title,
      if (m.price != null) '₹${m.price!.toStringAsFixed(0)}${m.priceVerified ? '' : ' (page)'}',
      if (m.locationLabel?.trim().isNotEmpty == true) m.locationLabel!.trim(),
      if (m.destinationUrl?.trim().isNotEmpty == true) m.destinationUrl!.trim(),
      'via ASKODOX',
    ].join(' · ');
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_l('copied', 'కాపీ అయింది -- ఎక్కడైనా పేస్ట్ చేసి షేర్ చేయండి.', 'Copied -- paste it anywhere to share.'))));
    }
  }
  bool get _te => widget.te;
  ChatResultAction get _action => chatResultActionFor(_match);

  /// An ASKODOX shop's own card: a request / connect can be sent from it (after asking about it first).
  bool get _requestableCard => _action == ChatResultAction.connect || _action == ChatResultAction.sendRequest;

  String _l(String key, String telugu, String english) {
    final lang = widget.lang;
    return lang == 'te' || lang == 'en' ? (_te ? telugu : askodoxInWords(english)) : askodoxChatLabel(key, lang);
  }

  /// Videos play inside ASKODOX; back returns to this exact chat position.
  Future<void> _openVideo() async {
    final pages = ref.read(askodoxDetailPagesOpenProvider.notifier);
    // Captured before awaiting: this card may be rebuilt elsewhere while
    // the viewer is open, and the follow-up must still reach the chat.
    final chatRequests = ref.read(askodoxChatRequestProvider.notifier);
    pages.state++;
    final String? result;
    try {
      result = await Navigator.of(context, rootNavigator: true).push<String>(MaterialPageRoute(
        builder: (_) => AskodoxVideoViewerScreen(
          video: _match,
          telugu: _te,
          lang: widget.lang,
          related: widget.relatedVideos,
        ),
      ));
    } finally {
      pages.state = pages.state > 0 ? pages.state - 1 : 0;
    }
    if (result == askodoxVideoAskResult) {
      widget.onAsk?.call();
    } else {
      // "Find near me" (follow-up search), a typed question, the mic or an
      // attachment from the video page: the same conversation continues.
      final next = askodoxVideoChatRequest(result, title: _match.title);
      if (next != null) chatRequests.state = next;
    }
  }

  Future<void> _openDestination() async {
    // Partner Hub rows open through ASKODOX's tracked /go/ redirect; an
    // external-commerce partner's app deep link is tried first, then the web
    // fallback. Both trackers are fire-and-forget and never block opening.
    final tracker = ref.read(askodoxPartnerTrackerProvider);
    final deepLink = _match.deepLink?.trim();
    final primary = deepLink != null && deepLink.isNotEmpty
        ? deepLink
        : tracker.openUri(_match)?.toString();
    final fallback = _match.webFallbackUrl?.trim();
    if (primary == null || primary.isEmpty) return;
    tracker.track(_match, 'click');
    ref.read(universalMatchRepositoryProvider).recordExternalClick(
      match: _match,
      destinationUrl: primary,
    );
    // Owner 2026-12-11: one outbound tap per open, named by the real web address (never the /go/ redirect).
    final asked = widget.requestContext?.call() ?? const <String, Object?>{};
    askodoxCountOutsideWith(ref.read, askodoxRealDestination([_match.destinationUrl, _match.webFallbackUrl, primary]) ?? Uri(),
        source: AskodoxOutSource.resultCard,
        category: '${asked['category'] ?? _match.segment ?? ''}',
        search: '${asked['subject'] ?? ''}',
        place: '${asked['location'] ?? _match.locationLabel ?? ''}',
        partner: _match.redirectPath?.trim().startsWith('/go/') == true || _match.affiliate);
    var opened = false;
    try {
      final uri = Uri.tryParse(primary);
      opened = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened && fallback != null && fallback.isNotEmpty && fallback != primary) {
      try {
        final fallbackUri = Uri.tryParse(fallback);
        opened = fallbackUri != null &&
            await launchUrl(fallbackUri, mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_te
            ? askodoxTalk('లింక్ తెరవడం సాధ్యం కాలేదు.')
            : askodoxWordsFor('This destination could not be opened.')),
      ));
    }
  }

  /// Phone + OTP sign-in, then the same Send request runs again.
  Future<void> _signInAndSend() async {
    await context.push<bool>('/onboarding?signin=1');
    if (!mounted || ref.read(authSessionProvider).user == null) return;
    await _sendRequest();
  }

  Future<void> _sendRequest() async {
    if (_placing) return;
    setState(() {
      _placing = true;
      _orderStatusMessage = null;
      _orderFailed = false;
    });
    // Same executor as a typed "yes / order it" in chat.
    final result = await askodoxExecuteMatchAction(
      ref,
      match: _match,
      dealId: widget.dealId,
      telugu: _te,
      requestContext: widget.requestContext?.call(),
      question: widget.pendingQuestion,
    );
    if (!mounted) return;
    if (result.success) widget.onRequestSent(result.order?.id);
    setState(() {
      _placing = false;
      _needsSignIn = result.needsSignIn;
      _orderFailed = !result.success;
      _orderStatusMessage = result.success
          ? (_te
              ? 'రిక్వెస్ట్ వెళ్ళింది. వారు ఒప్పుకున్నాకే డీల్ ఖాయం అవుతుంది, కాంటాక్ట్ వివరాలు కనిపిస్తాయి.'
              : askodoxSaid('Request sent. It becomes a confirmed deal -- and contact details are shared -- only after they accept.'))
          : (result.message ?? '').toLowerCase().contains('sign in')
              // Sign-in is needed only to act (send/contact), never to browse.
              ? (_te
                  ? 'రిక్వెస్ట్ పంపడానికి సైన్ ఇన్ చేయండి. చూడటానికి సైన్ ఇన్ అక్కర్లేదు.'
                  : askodoxSaid('Sign in to send this request. Browsing results never needs sign-in.'))
              : (result.message ??
                  (_te
                      ? askodoxTalk('అభ్యర్థన పంపడం సాధ్యం కాలేదు.')
                      : askodoxWordsFor('Unable to send this request.')));
    });
  }

  @override
  Widget build(BuildContext context) {
    final match = _match;
    final te = _te;
    final action = _action;
    // Point-to-point distance (B13): labelled "straight line"; the road
    // distance is longer and comes from Maps directions.
    final distance = match.distanceKm == null ? null : askodoxDistanceLabel(match.distanceKm!, telugu: te);
    // A price only found in page text is labelled as such, never shown as
    // a confirmed price.
    // (Staff-catalog prices carry their MRP / discount and a checked date.)
    final price = askodoxPriceLabel(match, te: _te);
    final stock = askodoxStockLabel(match, te: _te);
    final checked = askodoxCheckedLabel(match, te: _te);
    final score = match.score == null
        ? null
        : (match.score! <= 1 ? match.score! * 100 : match.score!);
    final placed = widget.alreadySent ||
        (_orderStatusMessage != null && !_orderFailed);
    final requestable = action == ChatResultAction.connect ||
        action == ChatResultAction.sendRequest;
    final showRequest = requestable && (widget.actionable || placed);
    final compact = widget.compact;
    return Container(
      key: ValueKey('askodoxResultCard-${match.source}-${match.id}'),
      // Compact rail card: small enough that a phone shows ~1.5 cards and
      // the conversation below stays on the same screen.
      width: compact ? askodoxCompactCardWidth : null,
      margin: compact ? const EdgeInsets.only(right: 8, bottom: 8) : const EdgeInsets.only(bottom: 10),
      padding: EdgeInsets.all(compact ? 8 : 14),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(compact ? 14 : 18),
          border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // The column label (LOCAL / ONLINE / DEALS ...); paid rows carry
        // their Sponsored / Promoted badge instead.
        if (widget.kind case final kind? when match.paidPlacementLabel == null)
          Padding(
            padding: EdgeInsets.only(bottom: compact ? 4 : 6),
            child: Container(
              key: ValueKey('askodoxKindLabel-${match.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: _kindColor(kind).withValues(alpha: .12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(askodoxCompareLabel(kind, _te ? 'te' : 'en').toUpperCase(),
                  style: TextStyle(color: _kindColor(kind), fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: .6)),
            ),
          ),

        // Full cards keep the thumbnail above the text; compact cards put it
        // in the leading slot (one row: thumbnail + title/channel/duration).
        if (!compact && action == ChatResultAction.watchVideo &&
            match.imageUrl?.trim().isNotEmpty == true) ...[
          // Small "double stamp" thumbnail: the chat stays readable
          // (APK 1276: full-width thumbnails pushed the chat far down).
          Align(
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              key: ValueKey('askodoxVideoThumb-${match.id}'),
              onTap: _openVideo,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 112,
                  height: 63,
                  child: Stack(fit: StackFit.expand, children: [
                    AskodoxNetPicture(match.imageUrl!,
                        width: 112, height: 63, fallback: ColoredBox(color: AskodoxLook.adapt(const Color(0xFF2B1A0B)))),
                    Center(
                      child: Icon(Icons.play_circle_fill_rounded,
                          size: 28, color: AskodoxLook.sheet),
                    ),
                  ]),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (compact && action == ChatResultAction.watchVideo && match.imageUrl?.trim().isNotEmpty == true)
            GestureDetector(
              key: ValueKey('askodoxVideoThumb-${match.id}'),
              onTap: _openVideo,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 88,
                  height: 50,
                  child: Stack(fit: StackFit.expand, children: [
                    AskodoxNetPicture(match.imageUrl!,
                        width: 88, height: 50, fallback: ColoredBox(color: AskodoxLook.adapt(const Color(0xFF2B1A0B)))),
                    Center(child: Icon(Icons.play_circle_fill_rounded, size: 24, color: AskodoxLook.sheet)),
                  ]),
                ),
              ),
            )
          else
          SizedBox(
              key: _match.imageUrl?.trim().isNotEmpty == true ? ValueKey('askodoxCardImage-${match.id}') : null,
              // "Double stamp": two stamps side by side.
              width: _match.imageUrl?.trim().isNotEmpty == true ? (compact ? 60 : 72) : (compact ? 36 : 44),
              height: _match.imageUrl?.trim().isNotEmpty == true ? (compact ? 40 : 48) : (compact ? 36 : 44),
              child: _match.imageUrl?.trim().isNotEmpty == true
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      // Lite mode (slow net): the photo waits for a tap; the card itself comes at once.
                      child: AskodoxLiteImage(_resolvedImage(_match.imageUrl!), width: compact ? 60 : 72, height: compact ? 40 : 48, fallback: _sourceIcon()))
                  : _sourceIcon()),
          SizedBox(width: compact ? 8 : 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                if (match.paidPlacementLabel case final paid?)
                  Container(
                    key: ValueKey('askodoxPaidBadge-${match.id}'),
                    margin: const EdgeInsets.only(bottom: 4),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AskodoxLook.adapt(const Color(0xFFF9F2DB)),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AskodoxLook.adapt(const Color(0xFF906E19))),
                    ),
                    child: Text(
                        paid == 'Promoted'
                            ? (te ? 'ప్రమోషన్' : askodoxSaid('Promoted'))
                            : paid == 'Affiliate'
                                ? 'Affiliate'
                                : (te ? 'స్పాన్సర్డ్' : askodoxSaid('Sponsored')),
                        style: TextStyle(
                            color: AskodoxLook.adapt(const Color(0xFF906C23)), fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
                Text(match.title,
                    maxLines: compact ? 2 : 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: _ink, fontWeight: FontWeight.w900, fontSize: compact ? 13.5 : 16, height: 1.25)),
                if (match.subtitle?.trim().isNotEmpty == true) ...[
                  const SizedBox(height: 4),
                  // A long page snippet never becomes a paragraph: the full
                  // text is behind Details.
                  Text(match.subtitle!,
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: _muted,
                          fontSize: compact ? 12 : null,
                          height: 1.3,
                          fontWeight: FontWeight.w500))
                ],
                if (match.why case final why?) ...[
                  const SizedBox(height: 4),
                  // Why this ASKODOX listing fits (or what it does not say)
                  // against the customer's own size / budget / distance.
                  Text(why,
                      key: ValueKey('askodoxFitWhy-${match.id}'),
                      maxLines: compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: match.fitStatus == 'fits'
                              ? AskodoxLook.adapt(const Color(0xFF2B833C))
                              : (match.fitStatus == 'mismatch' ? AskodoxLook.adapt(const Color(0xFFCF2F17)) : AskodoxLook.adapt(const Color(0xFFA2681A))))),
                ],
                SizedBox(height: compact ? 4 : 8),
                Wrap(spacing: compact ? 5 : 8, runSpacing: compact ? 4 : 6, children: [
                  ...() {
                    final facts = <Widget>[
                  if (widget.kind == null) _meta(_sourceLabel(_match.source)),
                  // A compact card already shows the source as its subtitle
                  // line; repeating it as a chip only pushes the actions out
                  // of the rail box.
                  if (match.sourceName?.trim().isNotEmpty == true &&
                      !(compact && match.sourceName!.trim() == (match.subtitle ?? '').trim()))
                    _meta(match.sourceName!.trim()),
                  if (match.duration?.trim().isNotEmpty == true)
                    _meta(match.duration!.trim()),
                  if (score != null && !compact) _meta('${score.toStringAsFixed(0)}% match'),
                  if (match.ratingAverage != null)
                    _meta(
                        '★ ${match.ratingAverage!.toStringAsFixed(1)} (${match.reviewCount})'),
                  if (distance != null) _meta(distance),
                  if (price != null) _meta(price),
                  // Store compare (owner 2026-12-10): the server marks ONE row when 2+ stores state a plain price.
                  if (match.lowestPrice)
                    KeyedSubtree(
                        key: ValueKey('askodoxLowestPrice-${match.id}'),
                        child: _meta(te ? 'చూపిన వాటిలో తక్కువ ధర · పేజీ ధర' : askodoxSaid('Lowest shown · page price'))),
                  if (stock != null) _meta(stock),
                  if (checked != null && !compact) _meta(checked),
                  if (match.salaryText?.trim().isNotEmpty == true)
                    _meta(te ? 'జీతం (పేజీ ప్రకారం): ${match.salaryText}' : askodoxSaid('Salary (as listed): {0}', [match.salaryText])),
                  if (match.offerTitle?.trim().isNotEmpty == true) _meta('🏷 ${match.offerTitle!.trim()}'),
                  if (match.benefits != null)
                    AskodoxBenefitsChip(match: match, lang: widget.lang),
                  if (match.locationLabel?.trim().isNotEmpty == true &&
                      !(compact && (match.subtitle ?? '').contains(match.locationLabel!.trim())))
                    _meta(match.locationLabel!),
                  // "Unknown" is not a fact worth a chip.
                  if (match.stockStatus == null &&
                      match.availability?.trim().isNotEmpty == true &&
                      match.availability!.trim().toLowerCase() != 'unknown')
                    _meta(match.availability!),
                    ];
                    // Compact rows keep the 3 most useful facts; the rest
                    // are one tap away in Details.
                    return compact ? facts.take(3).toList() : facts;
                  }(),
                ]),
              ])),
        ]),
        SizedBox(height: compact ? 4 : 12),
        if (_orderStatusMessage != null) ...[
          Text(
            _orderStatusMessage!,
            style: TextStyle(
                color: _orderFailed
                    ? AskodoxLook.adapt(const Color(0xFFCF2F17))
                    : AskodoxLook.adapt(const Color(0xFF2B8239)),
                fontWeight: FontWeight.w700,
                fontSize: 13),
          ),
          if (_needsSignIn)
            FilledButton.icon(
              key: ValueKey('askodoxCardSignIn-${match.id}'),
              onPressed: _signInAndSend,
              icon: const Icon(Icons.phone_iphone_rounded, size: 16),
              label: Text(te ? 'సైన్ ఇన్ చేసి పంపండి' : askodoxSaid('Sign in and send')),
            ),
          const SizedBox(height: 8),
        ],
        // Compact, left-aligned actions side by side; they wrap to the next
        // row on small screens instead of stacking full-width blocks. In a
        // rail the icon actions are tighter so they share one row.
        Theme(
          data: compact
              ? Theme.of(context).copyWith(
                  iconButtonTheme: IconButtonThemeData(
                    style: IconButton.styleFrom(
                      minimumSize: const Size(36, 36),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                )
              : Theme.of(context),
          child: Wrap(
          spacing: 6,
          runSpacing: 4,
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // Tester 2026-12-11 ("Chat option వల్ల use ఉందా?"): on outside cards (online, nearby shops, videos) the
            // chat button is gone -- "ask about this" lives in ⓘ details. An ASKODOX shop's own card keeps it: talking
            // first is what opens its Send request / Connect.
            if (requestable && !showRequest)
              FilledButton.tonalIcon(
                key: ValueKey('askodoxAsk-${match.id}'),
                onPressed: widget.onAsk,
                style: _compact,
                icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                label: Text(compact
                    ? _l('chat', 'చాట్', 'Chat')
                    : (te ? 'దీని గురించి ASKODOXని అడగండి' : askodoxSaid('Ask ASKODOX about this'))),
              ),
            if (showRequest)
              FilledButton(
                onPressed: (_placing || placed) ? null : _sendRequest,
                style: _compact.merge(FilledButton.styleFrom(backgroundColor: _blue, foregroundColor: AskodoxLook.inkOn(_blue))),
                child: _placing
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AskodoxLook.sheet))
                    : Text(
                        placed
                            ? (te ? 'రిక్వెస్ట్ వెళ్ళింది' : askodoxSaid('Request sent'))
                            : _orderFailed
                                ? (te ? 'మళ్లీ ప్రయత్నించండి' : askodoxSaid('Retry request'))
                                : action == ChatResultAction.connect
                                    ? (te ? 'కనెక్ట్ రిక్వెస్ట్ పంపండి' : askodoxSaid('Connect'))
                                    : _l('send_request', 'రిక్వెస్ట్ పంపండి', 'Send request'),
                        style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w800),
                      ),
              ),
            // ONDC network shop (owner 2026-12-19): the shop's real price + one yes in the ONDC order sheet.
            if (action == ChatResultAction.ondcCart)
              FilledButton.icon(
                key: ValueKey('askodoxOndcCart-${match.id}'),
                onPressed: () => askodoxOpenOndcSheet(context, match, te: te),
                style: _compact,
                icon: const Icon(Icons.add_shopping_cart_rounded, size: 16),
                label: Text(te ? 'కార్ట్' : askodoxSaid('Cart')),
              ),
            if (match.destinationUrl?.trim().isNotEmpty == true)
              OutlinedButton.icon(
                key: ValueKey('askodoxOpen-${match.id}'),
                onPressed: action == ChatResultAction.watchVideo ? _openVideo : _openDestination,
                style: _compactOutline,
                icon: Icon(
                    action == ChatResultAction.watchVideo ? Icons.play_arrow_rounded : Icons.open_in_new_rounded,
                    size: 16),
                label: Text(action == ChatResultAction.watchVideo
                    ? (compact ? (te ? 'ప్లే' : askodoxSaid('Play')) : (te ? 'వీడియో చూడండి' : askodoxSaid('Watch')))
                    : action == ChatResultAction.openLink
                        ? (match.isJob
                            ? (te ? 'తెరిచి అప్లై చేయండి' : askodoxSaid('Open & apply'))
                            // Owner 2026-12-10: an Amazon card opened a page of many other products -- a store's
                            // own search page says so on its button.
                            : askodoxIsStoreSearchPage(match.destinationUrl ?? '')
                                ? (te
                                    ? '${askodoxStoreName(match)} లో వెతకండి'
                                    : askodoxSaid('Search on {0}', [askodoxStoreName(match)]))
                                : _l('open', 'తెరవండి', 'Open'))
                        : (te ? 'వివరాలు చూడండి' : askodoxSaid('View details'))),
              ),
            if (compact && widget.onCompare != null && action != ChatResultAction.watchVideo)
              IconButton(
                key: ValueKey('askodoxCompare-${match.id}'),
                tooltip: _l('compare', 'పోల్చండి', 'Compare'),
                visualDensity: VisualDensity.compact,
                onPressed: widget.onCompare,
                icon: const Icon(Icons.compare_arrows_rounded, size: 20),
              ),
            if (!compact && widget.onCompare != null && action != ChatResultAction.watchVideo)
              TextButton.icon(
                key: ValueKey('askodoxCompare-${match.id}'),
                onPressed: widget.onCompare,
                style: _compactText,
                icon: const Icon(Icons.compare_arrows_rounded, size: 16),
                label: Text(_l('compare', 'పోల్చండి', 'Compare')),
              ),
            // A nearby shop's public number from Google Places (owner 2026-12-20): call it straight away.
            if (compact && match.source == 'external' && (match.phone ?? '').isNotEmpty)
              IconButton(
                key: ValueKey('askodoxCall-${match.id}'),
                tooltip: _l('call', 'కాల్', 'Call'),
                visualDensity: VisualDensity.compact,
                onPressed: () => askodoxOpenOutside(context, Uri(scheme: 'tel', path: match.phone),
                    source: 'nearby_call'),
                icon: const Icon(Icons.call_rounded, size: 20),
              ),
            if (!compact && match.source == 'external' && (match.phone ?? '').isNotEmpty)
              TextButton.icon(
                key: ValueKey('askodoxCall-${match.id}'),
                onPressed: () => askodoxOpenOutside(context, Uri(scheme: 'tel', path: match.phone),
                    source: 'nearby_call'),
                style: _compactText,
                icon: const Icon(Icons.call_rounded, size: 16),
                label: Text(_l('call', 'కాల్', 'Call')),
              ),
            if (compact && action != ChatResultAction.watchVideo && match.source != 'online' && !match.affiliate)
              if (askodoxDirectionsUri(match) case final directions?)
                IconButton(
                  key: ValueKey('askodoxDirections-${match.id}'),
                  tooltip: _l('directions', 'దారి చూపించు', 'Directions'),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _openDirections(directions),
                  icon: const Icon(Icons.directions_rounded, size: 20),
                ),
            if (!compact && action != ChatResultAction.watchVideo && match.source != 'online' && !match.affiliate)
              if (askodoxDirectionsUri(match) case final directions?)
                TextButton.icon(
                  key: ValueKey('askodoxDirections-${match.id}'),
                  onPressed: () => _openDirections(directions),
                  style: _compactText,
                  icon: const Icon(Icons.directions_rounded, size: 16),
                  label: Text(_l('directions', 'దారి చూపించు', 'Directions')),
                ),
            Builder(builder: (context) {
              final saved = ref.watch(askodoxSavedOptionsProvider).any(
                  (s) => AskodoxSavedOptions.keyOf(s) == AskodoxSavedOptions.keyOf(match));
              return IconButton(
                key: ValueKey('askodoxSave-${match.id}'),
                tooltip: saved ? _l('saved', 'సేవ్ అయింది', 'Saved') : _l('save', 'సేవ్', 'Save'),
                visualDensity: VisualDensity.compact,
                icon: Icon(saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 20,
                    color: saved ? _blue : null),
                onPressed: () => ref.read(askodoxSavedOptionsProvider.notifier).toggle(match),
              );
            }),
            IconButton(
              key: ValueKey('askodoxShare-${match.id}'),
              tooltip: _l('share', 'షేర్', 'Share'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.share_outlined, size: 20),
              onPressed: _share,
            ),
            // Finance item (owner 2026-11-25): doubts answered from the company's own document.
            if (askodoxFinanceItemIdOf(match.id, match.itemType) case final financeId?)
              IconButton(
                key: ValueKey('askodoxFinanceAskCard-${match.id}'),
                tooltip: _l('finance_ask', 'సందేహం అడుగు', 'Ask a doubt'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.quiz_outlined, size: 20),
                onPressed: () => context.push('/finance/$financeId'),
              ),
            // Photo try-on (owner 2026-11-24): an item with a photo -> see it on me / in my home. Tester 2026-12-11:
            // only on things a person wears or puts in a home (it showed on a fever tablet).
            if (action != ChatResultAction.watchVideo && !match.isJob &&
                (match.imageUrl ?? '').trim().startsWith('https://'))
              if (askodoxTryOnMode('${match.title} ${match.subtitle ?? ''}') case final mode when mode.isNotEmpty)
                IconButton(
                  key: ValueKey('askodoxTryOn-${match.id}'),
                  tooltip: _l('try_on', 'ట్రై చేసి చూడు', 'Try it'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.checkroom_rounded, size: 20),
                  onPressed: () => context.push(Uri(path: '/try-on', queryParameters: {
                    'image': match.imageUrl!.trim(),
                    'name': match.title,
                    'mode': mode,
                  }).toString()),
                ),
            if (compact)
              IconButton(
                key: ValueKey('askodoxDetails-${match.id}'),
                tooltip: _l('details', 'వివరాలు', 'Details'),
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  ref.read(askodoxPartnerTrackerProvider).track(match, 'card_view');
                  _showDetails(context);
                },
                icon: const Icon(Icons.info_outline_rounded, size: 20),
              )
            else
            TextButton.icon(
              key: ValueKey('askodoxDetails-${match.id}'),
              onPressed: () {
                ref.read(askodoxPartnerTrackerProvider).track(match, 'card_view');
                _showDetails(context);
              },
              style: _compactText,
              icon: const Icon(Icons.info_outline_rounded, size: 16),
              label: Text(_l('details', 'వివరాలు', 'Details')),
            ),
          ],
        )),
        if (showRequest)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Icon(Icons.lock_outline_rounded, size: 14, color: _muted),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  te
                      ? 'వారు ఒప్పుకునే వరకు ఫోన్/కాంటాక్ట్ కనిపించదు.'
                      : askodoxSaid('Phone/contact stays hidden until they accept.'),
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ),
            ]),
          ),
        if (widget.orderId != null && widget.orderId!.isNotEmpty)
          AskodoxDealPanel(
            key: ValueKey('askodoxDeal-${widget.orderId}-${widget.refreshTick}'),
            orderId: widget.orderId!,
            te: te,
            onAlternatives: widget.onAlternatives,
            onSupport: widget.onSupport,
          ),
        if (match.destinationUrl?.trim().isNotEmpty == true) ...[
          if (!askodoxAffiliateBadgeIsEnough(match.disclosure))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                  askodoxVideoDisclosure(match.disclosure, telugu: _te),
                  maxLines: compact ? 1 : null,
                  overflow: compact ? TextOverflow.ellipsis : null,
                  style: TextStyle(color: _muted, fontSize: 12)),
            ),
        ],
      ]),
    );
  }

  /// Every verified field of the option -- nothing invented.
  void _showDetails(BuildContext context) {
    final m = _match;
    final te = _te;
    final rows = <(String, String)>[
      (te ? 'పేరు' : askodoxSaid('Name'), m.title),
      if (m.subtitle?.trim().isNotEmpty == true) (te ? 'వివరణ' : askodoxSaid('Description'), m.subtitle!.trim()),
      (te ? 'మూలం' : askodoxSaid('Source'), [_sourceLabel(m.source), if (m.sourceName?.trim().isNotEmpty == true) m.sourceName!.trim()].join(' · ')),
      if (m.segment?.trim().isNotEmpty == true) (te ? 'రకం' : askodoxSaid('Type'), askodoxSegmentLabel(m.segment!)),
      if (m.price != null && m.priceSource == 'catalog')
        (te ? 'ధర' : askodoxSaid('Price'), askodoxPriceLabel(m, te: te)!)
      else if (m.price != null)
        (te ? 'ధర' : askodoxSaid('Price'), '₹${m.price!.toStringAsFixed(0)}${m.priceVerified ? '' : (te ? ' (పేజీలో, సరిచూడలేదు)' : askodoxSaid(' (from the page, not verified)'))}'),
      if (askodoxStockLabel(m, te: te) != null) (te ? 'స్టాక్' : askodoxSaid('Stock'), askodoxStockLabel(m, te: te)!),
      if (askodoxCheckedLabel(m, te: te) != null) (te ? 'చివరి చెక్' : askodoxSaid('Last checked'), askodoxCheckedLabel(m, te: te)!),
      if (m.salaryText?.trim().isNotEmpty == true) (te ? 'జీతం' : askodoxSaid('Salary'), m.salaryText!.trim()),
      if (m.distanceKm != null) (te ? 'దూరం' : askodoxSaid('Distance'), askodoxDistanceLabel(m.distanceKm!, telugu: te)),
      if (m.locationLabel?.trim().isNotEmpty == true) (te ? 'ప్రదేశం' : askodoxSaid('Location'), m.locationLabel!.trim()),
      if (m.stockStatus == null && m.availability?.trim().isNotEmpty == true)
        (te ? 'అందుబాటు' : askodoxSaid('Availability'), m.availability!.trim()),
      if (m.ratingAverage != null) (te ? 'రేటింగ్' : askodoxSaid('Rating'), '★ ${m.ratingAverage!.toStringAsFixed(1)} (${m.reviewCount})'),
      if (m.destinationUrl?.trim().isNotEmpty == true) (te ? 'లింక్' : askodoxSaid('Link'), m.destinationUrl!.trim()),
      if (m.affiliate || m.disclosure?.trim().isNotEmpty == true)
        (te ? 'గమనిక' : askodoxSaid('Note'), m.disclosure?.trim().isNotEmpty == true
            ? askodoxVideoDisclosure(m.disclosure, telugu: te)
            : askodoxShopLinkNote(telugu: te)),
    ];
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          key: const Key('askodoxDetailsSheet'),
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.w800)),
                  TextSpan(text: value),
                ])),
              ),
            if (widget.onAsk != null && !_requestableCard)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    key: ValueKey('askodoxAskInDetails-${m.id}'),
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onAsk!();
                    },
                    icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                    label: Text(te ? 'దీని గురించి అడుగు' : askodoxSaid('Ask about this')),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                te
                    ? 'స్టాక్, ఫైనల్ ధర, డెలివరీ గురించి సెల్లర్ మాత్రమే ఖాయంగా చెప్పగలరు.'
                    : askodoxSaid('Stock, final price and delivery are confirmed only by the seller/provider.'),
                style: TextStyle(color: _muted, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sourceIcon() => Container(
      decoration: BoxDecoration(
          color: AskodoxLook.line,
          borderRadius: BorderRadius.circular(14)),
      child: Icon(
          switch (_action) {
            ChatResultAction.watchVideo => Icons.smart_display_rounded,
            ChatResultAction.openLink => Icons.public_rounded,
            _ => _match.source.toLowerCase() == 'nearby'
                ? Icons.near_me_rounded
                : Icons.storefront_rounded,
          },
          color: AskodoxLook.adapt(const Color(0xFF0F5E63))));

  String _sourceLabel(String source) => switch (source.toLowerCase()) {
        'online' => _te ? 'ఆన్‌లైన్' : askodoxSaid('Online'),
        'video' => _te ? 'వీడియో' : askodoxSaid('Video'),
        'external' => _te ? 'దగ్గరలోని షాప్' : askodoxSaid('Nearby shop'),
        'nearby' => _te ? 'దగ్గరలో' : askodoxSaid('Nearby'),
        'demo_discovery' => _te ? 'డెమో' : askodoxSaid('Demo'),
        'ondc' => 'ONDC',
        _ => _te ? 'లోకల్' : askodoxSaid('Local'),
      };

  Widget _meta(String text) => Container(
      padding: widget.compact
          ? const EdgeInsets.symmetric(horizontal: 7, vertical: 3)
          : const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
          color: AskodoxLook.adapt(const Color(0xFFFFF6E8)),
          borderRadius: BorderRadius.circular(20)),
      child: Text(text,
          style: TextStyle(
              color: _ink, fontSize: widget.compact ? 11 : 12, fontWeight: FontWeight.w700)));
}

/// A store's own SEARCH / CATEGORY page (many products), never one product's page. Twin of the server's
/// `universal_external_result_service.is_listing_page` -- keep the two patterns equal.
final _storeListingPath = RegExp(
    r'(/s\?|/s/|/search\b|/browse\b|/category\b|/categories\b|/collections?\b|/b/|/b\?|-pr\?|/pr\?|'
    r'[?&](?:k|q|query|keyword|searchterm)=)',
    caseSensitive: false);
final _storeProductPath = RegExp(r'/(dp|gp/product|p|product|products|item|buy|listing|ad|ads)/', caseSensitive: false);

bool askodoxIsStoreSearchPage(String url) => _storeListingPath.hasMatch(url) && !_storeProductPath.hasMatch(url);

/// The store's short name for a button ("Amazon.in", "Flipkart"), else the web address's host.
String askodoxStoreName(UniversalMatch match) {
  final name = (match.sourceName ?? '').trim();
  if (name.isNotEmpty) return name;
  final host = Uri.tryParse(match.destinationUrl ?? '')?.host ?? '';
  return host.startsWith('www.') ? host.substring(4) : (host.isEmpty ? 'store' : host);
}

/// An open అవును / సరిచెయ్యి / కాదు row in the chat (owner 2026-12-11): what it is about and what each answer does.
class _ChatConfirm {
  const _ChatConfirm(this.kind, this.run);
  final String kind;
  final Future<String> Function(AskodoxConfirmAnswer answer) run;
}
