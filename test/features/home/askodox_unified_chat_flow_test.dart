import 'dart:convert';
import 'dart:io' show Directory, File, Platform;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/features/companion/companion_voice.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/ui/ui_switches.dart' show askodoxCompanionInChatOn;
import 'package:podx/features/deal_brain/application/universal_deal_controller.dart';
import 'package:podx/features/deal_brain/domain/universal_deal.dart';
import 'package:podx/features/growth/data/growth_repository.dart';
import 'package:podx/features/growth/data/partner_tracking.dart';
import 'package:podx/features/growth/data/benefits.dart';
import 'package:podx/features/home/domain/conversation_language.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart';
import 'package:podx/features/home/presentation/fare_card.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/pos_routes.dart' show askodoxPosRoutes;
import 'package:podx/features/location/application/location_controller.dart';
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/home/data/askodox_video_service.dart';
import 'package:podx/features/home/data/taxonomy_repository.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/location/presentation/location_setup_screen.dart';
import 'package:podx/features/matching/data/universal_match_repository.dart';
import 'package:podx/features/orders/data/order_repository.dart';
import 'package:podx/features/selling/data/seller_listing_repository.dart';
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:podx/services/real_product_match_service.dart';
import 'package:podx/features/home/data/greeting_repository.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'dart:async';

import 'package:podx/features/home/presentation/video_viewer_screen.dart';
import 'package:podx/services/reply_speech_service.dart';
import 'package:podx/services/support_escalation_service.dart';
import 'package:podx/services/voice_transcription_service.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/active_role.dart';
import 'package:podx/features/home/domain/chat_result_policy.dart';
import 'package:podx/features/home/domain/result_board.dart';
import 'package:podx/features/home/domain/follow_up_router.dart';
import 'package:podx/features/home/application/saved_options.dart';
import 'package:podx/features/profile/data/user_profile_repository.dart';
import 'package:podx/features/selling/data/catalogue_repository.dart';
import 'package:podx/shared/widgets/app_shell.dart';
import 'package:podx/features/companion/companion_hub.dart';
import 'package:podx/features/phone_os/phone_os.dart' show askodoxLiveMicReady, askodoxResetLiveMicForTest;
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------- fakes --

class _FakeMatchRepository implements UniversalMatchRepository {
  _FakeMatchRepository(this.responses);

  /// Each call to createAndMatch consumes the next entry: a
  /// [UniversalMatchResult] or an [Object] to throw.
  final List<Object> responses;
  final List<UniversalDeal> deals = [];
  final List<(String, String)> accepted = [];

  final List<Map<String, Object?>?> traces = [];

  /// Holds the search open (the status line test reads the line while it runs).
  Completer<void>? hold;

  @override
  Future<UniversalMatchResult> createAndMatch(UniversalDeal deal, {Map<String, Object?>? trace}) async {
    traces.add(trace);
    deals.add(deal);
    if (hold != null) await hold!.future;
    final next = responses.length > 1 ? responses.removeAt(0) : responses.first;
    if (next is UniversalMatchResult) return next;
    throw next;
  }

  /// Every link the customer opened (destination URLs, in order).
  final List<String> clicks = [];

  @override
  Future<void> recordExternalClick({required UniversalMatch match, required String destinationUrl}) async {
    clicks.add(destinationUrl);
  }

  @override
  Future<void> acceptMatch({required String dealId, required String matchId}) async {
    accepted.add((dealId, matchId));
  }

  @override
  Future<void> acceptSandboxPartyB({required String dealId, required String matchId}) async {}

  @override
  bool sandboxConversationReady({required String dealId, required String matchId}) => false;

  @override
  bool sandboxContactSharingAllowed({required String dealId, required String matchId}) => false;

  @override
  Future<({List<String> names, String skip})> similarItems(String subject, {String lang = 'en'}) async =>
      (names: const <String>[], skip: '');

  @override
  Future<({int shops, int sent})?> askSellers(String dealId) async => null;
}

class _FakeOrderRepository implements OrderRepository {
  final List<String> placed = [];
  final List<Map<String, Object?>?> contexts = [];
  final List<String?> questions = [];
  /// When set, placing returns a real order id so the chat tracks the deal.
  String? orderId;

  @override
  Future<OrderActionResult> placeOrder({
    required String productId,
    double? quantity,
    String? buyerNote,
    Map<String, Object?>? requestContext,
    String? question,
  }) async {
    placed.add(productId);
    contexts.add(requestContext);
    questions.add(question);
    final id = orderId;
    return OrderActionResult(
      success: true,
      order: id == null
          ? null
          : Order(id: id, buyerUserId: '', sellerUserId: '', productId: productId, productTitle: 'x', status: 'PLACED'),
    );
  }

  @override
  Future<List<Order>> myOrders({int limit = 50}) async => const [];

  @override
  Future<List<Order>> incomingOrders({int limit = 50}) async => const [];

  @override
  Future<OrderActionResult> respondToOrder({
    required String orderId,
    required String status,
    String? sellerNote,
  }) async =>
      const OrderActionResult(success: true);
}

/// Scripted universal deal lifecycle (test fixture, not production data).
class _FakeLifecycle extends OrderLifecycleRepository {
  _FakeLifecycle() : super(MockApiClient());

  String status = 'PLACED';
  String kind = 'product';
  String paymentStatus = 'NOT_STARTED';
  double? price = 24999;
  final messages = <OrderMessage>[];
  final calls = <String>[];

  List<String> get _actions {
    final last = messages.isEmpty ? null : messages.last;
    return [
      if (status == 'PLACED') ...['ask_seller', 'offer_price', 'cancel'],
      if (last?.kind == 'COUNTER_OFFER') ...['accept_offer', 'decline_offer'],
      if (const {'DELIVERED', 'SERVICE_COMPLETED', 'RESOLVED'}.contains(status)) ...['confirm_completion', 'report_problem'],
      if (status == 'REJECTED') 'see_alternatives',
      if (status == 'CLOSED') 'review',
    ];
  }

  OrderDetail _detail() => OrderDetail(
        order: Order(id: '501', buyerUserId: '', sellerUserId: '', productId: '42', productTitle: 'TV',
            status: status, kind: kind, paymentState: paymentStatus, price: price),
        messages: List.of(messages),
        actions: _actions,
        awaiting: status == 'PLACED' ? 'seller' : 'buyer',
      );

  @override
  Future<OrderDetail> detail(String orderId) async => _detail();

  @override
  Future<OrderDetail> message(String orderId, String kind, {String? text, double? amount}) async {
    calls.add('$kind:${amount?.toStringAsFixed(0) ?? text}');
    if (kind == 'ACCEPT_OFFER') price = messages.lastWhere((m) => m.kind == 'COUNTER_OFFER').amount;
    messages.add(OrderMessage(fromRole: 'buyer', kind: kind, text: text, amount: amount));
    return _detail();
  }

  @override
  Future<OrderDetail> confirm(String orderId) async {
    calls.add('confirm');
    status = 'CLOSED';
    return _detail();
  }

  @override
  Future<OrderDetail> problem(String orderId,
      {required String issue, String category = 'DELIVERY', List<String> aiAttempts = const []}) async {
    calls.add('problem:$issue');
    status = 'DISPUTED';
    return _detail();
  }

  @override
  Future<List<Map<String, Object?>>> alternatives(String orderId) async => [
        {'id': '77', 'title': 'Other 43 inch TV', 'source': 'local', 'match_source': 'registered', 'price': 25500},
      ];
}

class _FakeSellerListingRepository implements SellerListingRepository {
  final List<UniversalDeal> listed = [];
  SellerListingResult? next;

  @override
  Future<SellerListingResult> createListing(UniversalDeal deal) async {
    listed.add(deal);
    return next ?? const SellerListingResult(success: true);
  }
}

class _FakeGrowth implements GrowthRepository {
  final List<({String category, String area, String? dealId})> referrals = [];
  bool signedIn = true;

  @override
  Future<List<AskodoxPlace>> searchPlaces(String query, {double? latitude, double? longitude}) async =>
      query.toLowerCase().contains('benz')
          ? const [AskodoxPlace(latitude: 16.4991, longitude: 80.6563, label: 'Benz Circle, Vijayawada')]
          : const [];

  @override
  Future<AskodoxRouteQuote?> routeQuote(AskodoxPlace pickup, AskodoxPlace drop) async =>
      const AskodoxRouteQuote(distanceKm: 12.5, durationMinutes: 34);

  @override
  Future<AskodoxReferral?> refer({required String category, String area = '', String? dealId}) async {
    if (!signedIn) return null;
    referrals.add((category: category, area: area, dealId: dealId));
    return const AskodoxReferral(code: 'ASK1A2B3C', shareText: 'Join ASKODOX -- use code ASK1A2B3C');
  }

  @override
  Future<AskodoxCatalogDraft?> draftListing({String text = '', Map<String, Object?>? imageAnalysis,
          Map<String, Object?>? videoAnalysis}) async =>
      null;

  @override
  Future<int?> publishDraft(int draftId, Map<String, Object?> reviewed) async => null;

  List<AskodoxLead> leadList = const [];
  final List<String> interests = [];

  @override
  Future<List<AskodoxLead>> leads() async => leadList;

  @override
  Future<bool> expressInterest(String requestId) async {
    interests.add(requestId);
    return true;
  }
}

/// Scripted `/api/in-app/assistant`: `null` means the AI is unavailable
/// (deterministic fallback path); otherwise the JSON decision to return.
class _Assistant {
  _Assistant([this.decide]);
  final Map<String, Object?>? Function(String message)? decide;
  final List<Map<String, dynamic>> requests = [];
  Completer<void>? hold;

  /// English deal question -> localized text the fake /localize returns.
  final Map<String, String> localized = {};

  InAppAssistantService service() => InAppAssistantService(
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (request.url.path.endsWith('/localize')) {
            final text = localized[body['text']];
            return text == null
                ? http.Response('', 503)
                : http.Response(jsonEncode({'text': text, 'localized': true}), 200,
                    headers: {'content-type': 'application/json; charset=utf-8'});
          }
          requests.add(body);
          if (hold != null) await hold!.future;
          final decision = decide?.call(body['message'] as String);
          if (decision == null) {
            return http.Response(jsonEncode({'reply': '', 'source': 'fallback'}), 200);
          }
          return http.Response(jsonEncode(decision), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        }),
      );
}

/// The streamed answer (`/assistant/stream`): first a real step the server names (`stage`), then the answer only
/// after [release] -- the status line test reads the line in between.
class _StagedAssistant extends _Assistant {
  _StagedAssistant(this.stage, Map<String, Object?>? Function(String message) decide) : super(decide);
  final String stage;
  final release = Completer<void>();

  @override
  InAppAssistantService service() => InAppAssistantService(
        client: MockClient.streaming((request, body) async {
          if (!request.url.path.endsWith('/stream')) return http.StreamedResponse(const Stream.empty(), 503);
          final out = StreamController<List<int>>();
          Future<void> write() async {
            out.add(utf8.encode('${jsonEncode({'type': 'stage', 'stage': stage})}\n'));
            await release.future;
            out.add(utf8.encode('${jsonEncode({'type': 'final', 'decision': decide!('')})}\n'));
            await out.close();
          }

          unawaited(write());
          return http.StreamedResponse(out.stream, 200, headers: {'content-type': 'application/x-ndjson'});
        }),
      );
}

RealProductMatchService _productSearch(List<Map<String, Object?>> items) =>
    RealProductMatchService(
      client: MockClient((_) async => http.Response(jsonEncode({'items': items}), 200,
          headers: {'content-type': 'application/json; charset=utf-8'})),
    );

AppConfig _config(BackendProvider provider) => AppConfig.fromEnvironment({
      'APP_ENV': 'development',
      'BACKEND_PROVIDER': provider.name,
      'API_BASE_URL': provider == BackendProvider.mock ? '' : 'https://api.example',
      'STORAGE_URL': '',
      'AUTH_OTP_ENABLED': 'false',
      'MAPS_PROVIDER': 'mock',
      'LOGGING_LEVEL': 'debug',
    });

const _localMatch = UniversalMatch(
  id: 'app-seller-1',
  title: 'Interested match',
  subtitle: 'Ready to connect',
  source: 'interest',
  score: 0.82,
  distanceKm: 1.4,
  ratingAverage: 4.5,
  reviewCount: 2,
);
const _registeredTv = UniversalMatch(
  id: '42',
  title: '43 inch portable battery TV',
  subtitle: 'Sony, rechargeable',
  source: 'local',
  segment: 'registered',
  price: 24999,
  locationLabel: 'Vijayawada',
);
const _registeredTv2 = UniversalMatch(
  id: '43',
  title: '43 inch battery backup TV',
  source: 'local',
  segment: 'registered',
  price: 27999,
);

const _onlineMatch = UniversalMatch(
  id: 'online-0-shop.example',
  title: 'Mixer grinder at Shop',
  subtitle: '₹2,999 with delivery',
  source: 'online',
  destinationUrl: 'https://shop.example/mixer?tag=askodox',
  affiliate: true,
  disclosure: 'Affiliate link',
);
const _videoMatch = UniversalMatch(
  id: 'video-0-youtube.com',
  title: 'Mixer grinder review',
  source: 'video',
  destinationUrl: 'https://www.youtube.com/watch?v=abc',
);

class _FakeVoice extends VoiceTranscriptionService {
  _FakeVoice(this.transcript);
  final String? transcript;
  final List<(String, String)> calls = [];
  Completer<void>? hold;

  @override
  Future<String?> transcribeFile(String path, {required String locale}) async {
    calls.add((path, locale));
    if (hold != null) await hold!.future;
    return transcript;
  }
}

class _FakeReplySpeech extends ReplySpeechService {
  Uint8List? audio;
  Completer<void>? hold;
  final List<(String, String)> calls = [];
  final List<String> engines = [];

  @override
  Future<Uint8List?> sarvamAudio(String text,
      {required String locale,
      String voice = 'automatic',
      Duration timeout = const Duration(seconds: 15),
      String engine = '',
      String purpose = ''}) async {
    calls.add((text, locale));
    engines.add(engine);
    if (hold != null) await hold!.future;
    return audio;
  }
}

class _FakeSupport extends SupportEscalationService {
  final List<Map<String, Object?>> escalations = [];

  @override
  Future<AskodoxSupportCase?> escalate({
    required String issue,
    required String category,
    required bool critical,
    required List<Map<String, String>> conversation,
    Map<String, Object?> requirement = const {},
    String? dealId,
    String? counterpart,
    List<String> actionsTried = const [],
    String status = '',
    String activeRole = '',
    String locale = '',
    String? authToken,
  }) async {
    escalations.add({
      'issue': issue,
      'category': category,
      'critical': critical,
      'conversation': conversation,
      'actionsTried': actionsTried,
      'activeRole': activeRole,
    });
    return const AskodoxSupportCase(caseId: '12', whatsappUrl: 'https://wa.me/919000000000');
  }

  Map<String, Object?>? caseReply = {'status': 'RESOLVED', 'resolution_note': 'Engineer reset your account'};

  @override
  Future<Map<String, Object?>?> caseStatus(String caseId, {String? authToken}) async => caseReply;
}

class _FakeCatalogue implements AskodoxCatalogueRepository {
  final published = <(String, List<AskodoxCatalogueEntry>, String?, String?)>[];
  final requested = <String>[];

  static final grocery = AskodoxCatalogueTemplate.fromJson({
    'key': 'grocery',
    'name': {'en': 'Grocery (kirana)', 'te': 'కిరాణా', 'hi': 'किराना'},
    'categories': [
      {
        'key': 'dals',
        'name': {'en': 'Dals & pulses', 'te': 'పప్పులు', 'hi': 'दालें'},
        'items': [
          {'key': 'dals.toor', 'name': {'en': 'Toor dal', 'te': 'కంది పప్పు', 'hi': 'तूर दाल'}, 'unit': 'kg', 'sizes': ['500 g', '1 kg']},
        ],
      },
      {
        'key': 'oils_ghee',
        'name': {'en': 'Oils & ghee', 'te': 'నూనెలు & నెయ్యి', 'hi': 'तेल और घी'},
        'items': [
          {'key': 'oils_ghee.ghee', 'name': {'en': 'Ghee', 'te': 'నెయ్యి', 'hi': 'घी'}, 'unit': 'L', 'sizes': ['500 ml']},
        ],
      },
    ],
  });

  @override
  String? get authToken => 'token';

  @override
  Future<({Map<String, String> values, double? price})?> smartFill(String key, String text) async => null;

  @override
  Future<AskodoxCatalogueTemplate?> template(String key) async {
    requested.add(key);
    return key == 'grocery' ? grocery : null;
  }

  @override
  Future<List<({String key, Map<String, String> names, int items})>> templates() async => [
        (key: 'grocery', names: const {'en': 'Grocery (kirana)'}, items: 2),
      ];

  @override
  Future<AskodoxCataloguePublishResult> publish(String key, List<AskodoxCatalogueEntry> entries,
      {String? businessName, String? businessAddress, String language = 'en'}) async {
    published.add((key, entries, businessName, businessAddress));
    final priced = entries.where((e) => e.price != null).length;
    return AskodoxCataloguePublishResult(published: priced, drafts: entries.length - priced);
  }
}

class _FakeProfile implements AskodoxUserProfileRepository {
  AskodoxUserProfile? stored = const AskodoxUserProfile(
      userId: 'app-phone-919999999999', name: 'Lakshmi', address: 'Vuyyuru', businessName: 'Sri Lakshmi Kirana');

  @override
  String? get authToken => 'token';

  @override
  Future<AskodoxUserProfile?> load() async => stored;

  @override
  Future<AskodoxUserProfile?> save(Map<String, Object?> fields) async => stored;

  @override
  Future<AskodoxUserProfile?> setPhoto(Uint8List? jpeg) async => stored;
}

/// The shop / mobility server for the chat cards (made-up answers only).
class _PosApi implements ApiClient {
  _PosApi(this.answers);
  final Map<String, Object> answers;
  final calls = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path) async {
    calls.add('$method $path');
    return ApiSuccess((answers[path] ?? const <String, Object?>{}) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

// -------------------------------------------------------------- harness --

class _Harness {
  _Harness({
    required this.matches,
    _Assistant? assistant,
    List<Map<String, Object?>> products = const [],
    this.backend = BackendProvider.rest,
    String? voiceTranscript,
  })  : assistant = assistant ?? _Assistant(),
        productSearch = _productSearch(products),
        voice = _FakeVoice(voiceTranscript);

  final _FakeMatchRepository matches;
  final _Assistant assistant;
  final RealProductMatchService productSearch;
  final BackendProvider backend;
  final _FakeVoice voice;
  final support = _FakeSupport();
  final replySpeech = _FakeReplySpeech();
  final embeddedVideos = <Uri>[];
  final orders = _FakeOrderRepository();
  final lifecycle = _FakeLifecycle();
  final listings = _FakeSellerListingRepository();
  final growth = _FakeGrowth();
  final partnerTracker = _FakePartnerTracker();
  final picker = _FakePicker();
  final benefits = _FakeBenefits();
  final attachments = _FakeAttachments();
  final catalogue = _FakeCatalogue();
  final profile = _FakeProfile();

  /// Optional API client (video explain / tracking) -- the real-content
  /// proof render replays the branch backend's real answers through it.
  ApiClient? api;

  /// Grounded video Q&A stand-in (POST /api/videos/{ref}/ask).
  _FakeVideoAsk? videoAsk;

  /// Category tree stand-in (GET /api/taxonomy/resolve); unmatched by default.
  final taxonomy = _FakeTaxonomy();

  /// Shop / mobility server stand-in (fare card, order rules ...); the app's real repository when null.
  AskodoxPosRepository? pos;

  /// Optional theme (the proof render adds a Telugu fallback font).
  ThemeData? theme;

  Future<void> pump(WidgetTester tester, {String? locale}) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      if (locale != null) 'askodox.locale': locale,
    });
    tester.view.physicalSize = const Size(1440, 5200);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app());
    await settle(tester);
  }

  /// A new app process: a brand-new ProviderScope over the same persisted
  /// storage (SharedPreferences survives, in-memory state does not).
  Future<void> relaunch(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    _scopeKey = UniqueKey();
    await tester.pumpWidget(_app());
    await settle(tester);
  }

  /// Same session: Main Chat is unmounted (another screen) and mounted again
  /// inside the SAME ProviderScope.
  Future<void> navigateAway(WidgetTester tester) async {
    await tester.pumpWidget(_app(home: const Text('Explore screen')));
    await settle(tester);
  }

  Future<void> navigateBack(WidgetTester tester) async {
    await tester.pumpWidget(_app());
    await settle(tester);
  }

  Key _scopeKey = UniqueKey();

  /// Sending a request / contacting a seller needs identity (the backend
  /// rejects guests with 401); browsing never does.
  bool signedIn = true;

  /// When true the app runs under a GoRouter with a stand-in sign-in screen
  /// at /onboarding (the real one is phone OTP), so "sign in, then resume
  /// the exact action" is exercised end to end.
  bool withRouter = false;

  /// More pages beside the chat (with [withRouter]): what a page the chat opens really lands on.
  List<GoRoute> pages = const [];

  /// When true Main Chat runs inside the real app shell (header + bottom
  /// navigation) -- used by the Home render.
  bool withShell = false;

  /// Sign-off texts the fake /api/greeting returns per language.
  final Map<String, String> signoffs = {};

  Widget _app({Widget home = const Scaffold(body: AskodoxPrimaryHomeScreen())}) {
    return ProviderScope(
      key: _scopeKey,
      overrides: [
        appConfigProvider.overrideWithValue(_config(backend)),
        authSessionProvider.overrideWith((ref) => _TestAuth(ref.watch(sessionManagerProvider), signedIn: signedIn)),
        universalMatchRepositoryProvider.overrideWithValue(matches),
        orderRepositoryProvider.overrideWithValue(orders),
        orderLifecycleRepositoryProvider.overrideWithValue(lifecycle),
        sellerListingRepositoryProvider.overrideWithValue(listings),
        growthRepositoryProvider.overrideWithValue(growth),
        askodoxPartnerTrackerProvider.overrideWithValue(partnerTracker),
        askodoxMediaPickerProvider.overrideWithValue(picker),
        askodoxBenefitsRepositoryProvider.overrideWithValue(benefits),
        chatAttachmentServiceProvider.overrideWithValue(attachments),
        askodoxCatalogueRepositoryProvider.overrideWithValue(catalogue),
        askodoxUserProfileRepositoryProvider.overrideWithValue(profile),
        askodoxAssistantServiceProvider.overrideWithValue(assistant.service()),
        askodoxRealProductMatchServiceProvider.overrideWithValue(productSearch),
        askodoxVoiceTranscriptionServiceProvider.overrideWithValue(voice),
        askodoxSupportEscalationServiceProvider.overrideWithValue(support),
        askodoxReplySpeechServiceProvider.overrideWithValue(replySpeech),
        if (api != null) apiClientProvider.overrideWithValue(api!),
        if (videoAsk != null) askodoxVideoServiceProvider.overrideWithValue(videoAsk!),
        askodoxTaxonomyRepositoryProvider.overrideWithValue(taxonomy),
        if (pos != null) askodoxPosRepositoryProvider.overrideWithValue(pos!),
        greetingRepositoryProvider.overrideWithValue(GreetingRepository(_GreetingApi(signoffs))),
        askodoxVideoEmbedBuilderProvider.overrideWithValue((uri) {
          embeddedVideos.add(uri);
          return Text('EMBED $uri');
        }),
      ],
      child: withShell
          ? MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: theme,
              routerConfig: GoRouter(routes: [
                StatefulShellRoute.indexedStack(
                  builder: (context, state, shell) => AppShell(shell: shell),
                  branches: [
                    StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, __) => home)]),
                    for (final path in ['/search', '/watchlist', '/updates', '/profile'])
                      StatefulShellBranch(
                          routes: [GoRoute(path: path, builder: (_, __) => Center(child: Text(path)))]),
                  ],
                ),
              ]),
            )
          : withRouter
          ? MaterialApp.router(
              routerConfig: GoRouter(routes: [
                GoRoute(path: '/', builder: (_, __) => home),
                GoRoute(path: '/onboarding', builder: (_, __) => _FakeSignInScreen(onSignIn: () => growth.signedIn = true)),
                GoRoute(path: '/location', builder: (_, __) => const LocationSetupScreen()),
                ...pages,
              ]),
            )
          : MaterialApp(home: home, theme: theme, debugShowCheckedModeBanner: theme == null),
    );
  }

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(); // the round button turns from Talk to Send
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await settle(tester);
  }

  static Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
  }
}

class _AnswerFixApi implements ApiClient {
  final List<String> asked = [];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    asked.add(path);
    return ApiSuccess<T>(<String, Object?>{'state': 'fixed', 'text': 'ఇందాక చెప్పింది తప్పు.\n\nరాజధాని అమరావతి.'} as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<Never>.error(UnimplementedError());
}

class _TestAuth extends AuthController {
  _TestAuth(super.manager, {required bool signedIn}) {
    if (signedIn) signInForTest();
  }

  void signInForTest() {
    state = AuthSession(
      user: const AuthUser(id: 'phone-919876500000', role: UserRole.buyer, displayName: 'Test buyer'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 'test-session-token',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

class _FakeBenefits extends AskodoxBenefitsRepository {
  _FakeBenefits() : super(MockApiClient(), authToken: 'test-session-token');
  AskodoxClaimResult? scratchReward;
  AskodoxClaimResult claimResult = const AskodoxClaimResult(code: 'SAVE500A', value: 500, kind: 'coupon');
  final scratched = <String>[];
  final claimed = <int>[];
  final opened = <int>[];

  @override
  Future<Map<String, Object?>?> open(int campaignId) async {
    opened.add(campaignId);
    return const {};
  }

  @override
  Future<AskodoxClaimResult> claim(int campaignId, {double? orderValue}) async {
    claimed.add(campaignId);
    return claimResult;
  }

  @override
  Future<AskodoxClaimResult?> scratch(String orderId) async {
    scratched.add(orderId);
    return scratchReward;
  }
}

class _GreetingApi extends MockApiClient {
  _GreetingApi(this.signoffs);
  final Map<String, String> signoffs;
  final paths = <String>[];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    paths.add(path);
    final q = Uri.parse(path).queryParameters;
    final text = q['kind'] == 'signoff' ? signoffs[q['language']] : null;
    return ApiSuccess(<String, Object?>{
      'greeting': text == null ? null : {'text': text, 'language_matched': true},
    } as T);
  }
}

class _FakePicker implements AskodoxMediaPicker {
  final sources = <String>[];
  List<ChatAttachment> next = const [];

  @override
  Future<List<ChatAttachment>> pick(String source) async {
    sources.add(source);
    return next;
  }
}

/// Stands in for POST /api/attachments/analyze: records the ACTUAL bytes it
/// was given and answers with facts like the backend does.
class _FakeAttachments implements ChatAttachmentService {
  final calls = <({ChatAttachment attachment, String userText, String language})>[];
  final failures = <ChatAttachmentException>[];
  Completer<void>? hold;

  /// A short uploaded video ASKODOX studied (ready study ref).
  String? studyRef;

  @override
  Future<ChatAttachmentResult> analyze(ChatAttachment attachment,
      {required String userText, required String language, String conversationId = ''}) async {
    calls.add((attachment: attachment, userText: userText, language: language));
    if (hold != null) await hold!.future;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return ChatAttachmentResult(
      id: 'att_${calls.length}',
      kind: attachment.kind,
      facts: attachment.isVideo
          ? 'Video shows: a scooter with a flat tyre'
          : 'Shows: pressure cooker\nBrand: Prestige\nVisible text: Prestige 5L',
      analysis: const {'subject': 'pressure cooker', 'brand': 'Prestige'},
      videoStudy: attachment.isVideo && studyRef != null ? {'status': 'ready', 'ref': studyRef} : null,
    );
  }
}

class _FakeTaxonomy extends AskodoxTaxonomyRepository {
  _FakeTaxonomy() : super(MockApiClient());
  final asked = <String>[];
  final answers = <String, AskodoxTaxonomyMatch>{};

  @override
  Future<AskodoxTaxonomyMatch?> resolve(String text) async {
    asked.add(text);
    for (final e in answers.entries) {
      if (text.toLowerCase().contains(e.key)) return e.value;
    }
    return null;
  }
}

class _FakeVideoAsk extends AskodoxVideoService {
  _FakeVideoAsk() : super(MockApiClient());
  final asked = <(String, String)>[];

  @override
  Future<AskodoxVideoAnswer?> ask(String videoId, String question, {String language = 'en'}) async {
    asked.add((videoId, question));
    return question.contains('tyre')
        ? const AskodoxVideoAnswer(found: true, answer: 'Inflates bike tyres: yes (shown in the video)',
            timestamps: ['0:12'])
        : const AskodoxVideoAnswer(found: false, answer: 'That is not in this video.');
  }
}

// A real 1x1 PNG (Image.memory must decode it).
final _pngBytes = Uint8List.fromList(const [
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196,
  137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 248, 15, 4, 0, 9, 251, 3, 253, 227, 85, 242, 156, 0, 0, 0, 0, 73,
  69, 78, 68, 174, 66, 96, 130,
]);

final _photoBytes = Uint8List.fromList(List<int>.generate(64, (i) => i));

class _FakePartnerTracker extends AskodoxPartnerTracker {
  _FakePartnerTracker() : super(MockApiClient(), Uri.parse('https://api.askodox.test'));
  final events = <(String, String)>[];

  @override
  void track(UniversalMatch match, String event) => events.add((match.clickId ?? '', event));
}

/// Stand-in for the phone-OTP screen: "Verify" signs the test user in and
/// returns to the chat, exactly like a successful OTP.
class _FakeSignInScreen extends ConsumerWidget {
  const _FakeSignInScreen({required this.onSignIn});
  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        body: Center(
          child: ElevatedButton(
            key: const Key('fakeOtpVerify'),
            onPressed: () {
              onSignIn();
              (ref.read(authSessionProvider.notifier) as _TestAuth).signInForTest();
              context.pop(true);
            },
            child: const Text('Verify OTP'),
          ),
        ),
      );
}

/// "Ask ASKODOX about this" (full card) / "Chat" (comparison card): the
/// same action, found by its key.
/// A result kind is present: a card of that kind in the comparison rail
/// (the kind chips are hidden in the top workspace after 1303), or -- when it
/// is the only kind -- the label on its cards.
void _expectKind(String kind) => expect(
    find.byWidgetPredicate((w) =>
        (w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxKind-$kind-')) ||
        (w is Text && w.data == kind.toUpperCase())),
    findsWidgets,
    reason: kind);

Finder _askButtons() => find.byWidgetPredicate(
    (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxAsk-'));

Future<void> _tapAsk(WidgetTester tester) async {
  await tester.ensureVisible(_askButtons().first);
  await tester.tap(_askButtons().first);
  await _Harness.settle(tester);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  final finder = find.text(text);
  await tester.ensureVisible(finder.first);
  await tester.tap(finder.first);
  await _Harness.settle(tester);
}

void main() {
  group('APK 1292 replay (result contract): Any, Size 9, no false success, one notice', () {
    testWidgets('walking shoes -> Any -> Size 9 ₹2000: size kept exactly, request id shown once', (tester) async {
      // The phone's real decisions: the AI reply on the last turn widened
      // the size and claimed results (APK 1292).
      Map<String, Object?> decide(String message) => switch (message) {
            'Any' => {'reply': 'Okay, any size.', 'domain': 'PRODUCT', 'transactional': true,
                'action': 'search_products', 'confidence': 0.9, 'source': 'universal_ai', 'entities': {}},
            'Size 9 ₹2000' => {'reply': 'Finding walking shoes in Size 8 or 9 under ₹2000 for you.', 'domain': 'PRODUCT',
                'transactional': true, 'action': 'search_products', 'confidence': 0.95, 'source': 'universal_ai',
                'entities': {'subject': 'walking shoes', 'size': '8 or 9', 'budget': '2000'}},
            _ => {'reply': 'What size do you need?', 'domain': 'PRODUCT', 'transactional': true,
                'action': 'search_products', 'confidence': 0.95, 'source': 'universal_ai',
                'entities': {'subject': 'walking shoes', 'location': 'Vijayawada'}},
          };
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '47', matches: [], sourceStatus: {'askodox': 'no_results', 'online': 'error'}),
          const UniversalMatchResult(dealId: '47', matches: [], sourceStatus: {'askodox': 'no_results', 'online': 'error'}),
        ]),
        assistant: _Assistant(decide),
      );
      await h.pump(tester);
      await h.send(tester, 'I want walking shoes in Vijayawada');
      await h.send(tester, 'Any');
      await h.send(tester, 'Size 9 ₹2000');
      await tester.pumpAndSettle();
      expect(h.matches.deals, isNotEmpty);
      final last = h.matches.deals.last;
      expect(last.size, '9', reason: 'Size 9 stays exactly 9');
      expect(last.dynamicFields['budget_max'], 2000);
      for (final deal in h.matches.deals) {
        expect(deal.size?.toLowerCase(), isNot('any'), reason: '"Any" is never written into the size slot');
      }
      expect(find.textContaining('8 or 9'), findsNothing, reason: 'the AI reply never restates the size differently');
      expect(find.textContaining('Finding walking shoes'), findsNothing, reason: 'no cards -> no "finding" claim');
      expect(find.textContaining('Request saved (in Updates)'), findsOneWidget, reason: 'one notice per request');
      expect(find.textContaining('could not be reached'), findsWidgets, reason: 'a down source is named');
    });

    testWidgets('an AI "Showing ..." reply is never shown when no card is', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '', matches: [], sourceStatus: {'online': 'error', 'nearby': 'error'}),
        ]),
        assistant: _Assistant((_) => {
              'reply': 'Showing running shoes size 8 or 9 available near you.',
              'domain': 'PRODUCT', 'transactional': true, 'action': 'search_products', 'confidence': 0.95,
              'source': 'universal_ai', 'entities': {'subject': 'running shoes', 'location': 'Vijayawada', 'size': '9'},
            }),
      );
      await h.pump(tester);
      await h.send(tester, 'running shoes size 9 in Vijayawada show me');
      await tester.pumpAndSettle();
      expect(find.textContaining('Showing running shoes'), findsNothing);
      expect(find.textContaining('8 or 9'), findsNothing);
      if (h.matches.deals.isNotEmpty) expect(h.matches.deals.last.size, '9');
    });
  });

  _compactRenders();
  group('rich result cards in the conversation', () {
    testWidgets('nearby vs online line, Directions to real coordinates, Save and Share', (tester) async {
      const shop = UniversalMatch(
        id: 'external-p1', title: 'Sri Rama Kirana', subtitle: 'Main Road, Vuyyuru', source: 'external',
        distanceKm: 0.8, ratingAverage: 4.4, reviewCount: 31, latitude: 16.365, longitude: 80.845,
        locationLabel: 'Main Road, Vuyyuru', availability: 'Open now');
      const registered = UniversalMatch(
        id: '77', title: 'Toor dal 1 kg', source: 'local', price: 160, distanceKm: 1.2, locationLabel: 'Vuyyuru',
        imageUrl: '/api/catalog/photos/77');
      const online = UniversalMatch(
        id: 'online-1', title: 'Toor Dal 1kg', source: 'online', price: 175, priceVerified: false,
        sourceName: 'jiomart.com', destinationUrl: 'https://www.jiomart.com/p/toor-dal');
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '901', matches: [registered, shop, online]),
      ]));
      final clipboard = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') clipboard.add('${(call.arguments as Map)['text']}');
        return null;
      });
      await h.pump(tester);
      await h.send(tester, 'I want to buy toor dal 1 kg in Vuyyuru');
      if (find.byKey(const ValueKey('askodoxSave-77')).evaluate().isEmpty) await h.send(tester, 'show me');

      // The "Nearby from / Online from" summary strip is hidden in the top
      // workspace (phone finding after 1303); the cards carry the prices.
      expect(find.byKey(const Key('askodoxLocalOnlineCompare')), findsNothing);
      expect(find.textContaining('160'), findsWidgets);
      expect(find.textContaining('175'), findsWidgets);
      expect(find.byKey(const ValueKey('askodoxDirections-external-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxDirections-online-1')), findsNothing, reason: 'no directions to a website');
      expect(askodoxDirectionsUri(shop).toString(), contains('destination=16.365,80.845'));

      await tester.ensureVisible(find.byKey(const ValueKey('askodoxSave-77')));
      await _Harness.settle(tester);
      await tester.tap(find.byKey(const ValueKey('askodoxSave-77')));
      await _Harness.settle(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
      expect(container.read(askodoxSavedOptionsProvider).map((m) => m.id), ['77']);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxShare-online-1')));
      await _Harness.settle(tester);
      await tester.tap(find.byKey(const ValueKey('askodoxShare-online-1')));
      await _Harness.settle(tester);
      expect(clipboard.single, allOf(contains('Toor Dal 1kg'), contains('https://www.jiomart.com/p/toor-dal')));
    });
  });

  group('seller role + ready-made catalogue (real-phone 1265 bug)', () {
    ProviderContainer scope(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));

    testWidgets('a Seller asking for a grocery catalogue stays Seller, gets the catalogue, "all" selects all',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([]));
      await h.pump(tester);
      scope(tester).read(askodoxRoleProvider.notifier).setActive(AskodoxUserRole.seller);
      await _Harness.settle(tester);

      await h.send(tester, 'Do you have ready-made grocery catalogue?');
      expect(scope(tester).read(askodoxRoleProvider).active, AskodoxUserRole.seller, reason: 'never Seller -> Buyer');
      expect(find.textContaining('→ Buyer'), findsNothing);
      expect(h.matches.deals, isEmpty, reason: 'no buyer search, no online shopping cards');
      expect(h.assistant.requests, hasLength(1), reason: 'the AI is asked first; silent -> the catalogue words');
      expect(h.catalogue.requested, ['grocery']);
      expect(find.byKey(const ValueKey('askodoxCatalogueCard-grocery')), findsOneWidget);
      expect(find.textContaining('ready-made Grocery (kirana) catalogue'), findsOneWidget);

      await h.send(tester, 'all');
      expect(h.matches.deals, isEmpty, reason: '"all" resolves inside the catalogue, not a web search');
      expect(find.textContaining('2 categories selected (2 items)'), findsOneWidget);
      expect(find.byKey(const Key('askodoxCatalogueReviewButton')), findsOneWidget, reason: 'editor opened');

      await tester.enterText(find.byKey(const ValueKey('askodoxCataloguePrice-dals.toor')), '160');
      await tester.tap(find.byKey(const Key('askodoxCatalogueReviewButton')));
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxCatalogueReview')), findsOneWidget);
      expect(find.text('1 will be published'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxCataloguePublish')));
      await _Harness.settle(tester);

      final (key, entries, shop, address) = h.catalogue.published.single;
      expect(key, 'grocery');
      expect(entries.map((e) => e.item.key), ['dals.toor', 'oils_ghee.ghee']);
      expect(entries.first.price, 160);
      expect(entries.last.price, isNull, reason: 'no price is never invented');
      expect(shop, 'Sri Lakshmi Kirana', reason: 'prefilled from the stored profile');
      expect(address, 'Vuyyuru');
      expect(find.textContaining('Published 1 item(s)'), findsOneWidget);
      expect(scope(tester).read(askodoxRoleProvider).active, AskodoxUserRole.seller);
    });

    testWidgets('Telugu seller: "కిరాణా కేటలాగ్ ఉందా?" then "అన్నీ" -- Telugu replies, no search', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([]));
      await h.pump(tester, locale: 'te');
      scope(tester).read(askodoxRoleProvider.notifier).setActive(AskodoxUserRole.seller);
      await h.send(tester, 'కిరాణా కేటలాగ్ ఉందా?');
      expect(find.textContaining('రెడీమేడ్ కిరాణా కేటలాగ్'), findsOneWidget);
      await h.send(tester, 'అన్నీ');
      expect(find.textContaining('2 విభాగాలు ఎంచుకున్నారు'), findsOneWidget);
      expect(h.matches.deals, isEmpty);
      expect(scope(tester).read(askodoxRoleProvider).active, AskodoxUserRole.seller);
    });

    testWidgets('a Buyer asking for a catalogue for their own shop becomes Seller (announced)', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([]));
      await h.pump(tester);
      await h.send(tester, 'I need a ready-made catalogue for my shop, grocery');
      // Owner 2026-12-11: the catalogue is OFFERED; the side switches only on the person's yes.
      expect(scope(tester).read(askodoxRoleProvider).active, AskodoxUserRole.buyer);
      await h.send(tester, 'yes');
      expect(scope(tester).read(askodoxRoleProvider).active, AskodoxUserRole.seller);
      expect(find.textContaining('Buyer → Seller'), findsOneWidget);
      expect(h.matches.deals, isEmpty);
    });

    testWidgets('an unsupported catalogue is said honestly with a real next step', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([]));
      await h.pump(tester);
      scope(tester).read(askodoxRoleProvider.notifier).setActive(AskodoxUserRole.seller);
      await h.send(tester, 'do you have a mobile accessories catalogue?');
      expect(find.textContaining('Which catalogue do you need?'), findsOneWidget);
      expect(find.textContaining('price list'), findsOneWidget);
      expect(find.byType(Card).evaluate().where((e) => e.widget.key.toString().contains('askodoxCatalogueCard')), isEmpty);
      expect(h.matches.deals, isEmpty);
    });
  });

  testWidgets('APK 1275: the deal question is asked in the conversation language; no restating bubble',
      (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([
      const UniversalMatchResult(dealId: '995', matches: [_localMatch]),
    ]));
    h.assistant.localized['How much chicken do you need?'] = 'మీకు ఎంత చికెన్ కావాలి?';
    await h.pump(tester);
    await h.send(tester, 'నాకు దగ్గరలో చికెన్ షాపులు కావాలి');
    expect(find.textContaining('మీకు ఎంత చికెన్ కావాలి?'), findsOneWidget);
    expect(find.textContaining('How much chicken'), findsNothing, reason: 'no English question in a Telugu chat');
    expect(find.byKey(const Key('askodoxCompanionLine')), findsNothing,
        reason: 'the reply is on screen; no second bubble restating it');
  });

  testWidgets('a question about the attached video is answered from its study, never a deal search (no ID 47)',
      (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([
      const UniversalMatchResult(dealId: '47', matches: [_localMatch]),
    ]))..videoAsk = _FakeVideoAsk();
    h.attachments.studyRef = 'up_jpt1';
    await h.pump(tester);
    h.picker.next = [ChatAttachment(name: 'jpt.mp4', bytes: _photoBytes, mimeType: 'video/mp4')];
    await _companionPick(tester, 'video');
    await _Harness.settle(tester);
    await h.send(tester, 'Does this inflate bike tyres?');
    expect(h.videoAsk!.asked.single, ('up_jpt1', 'Does this inflate bike tyres?'));
    expect(find.textContaining('Inflates bike tyres: yes'), findsOneWidget);
    expect(find.textContaining('0:12'), findsOneWidget, reason: 'where in the video');
    expect(h.matches.deals, isEmpty, reason: 'no deal / product search for a video question');
    expect(find.textContaining('ID 47'), findsNothing);
    // A follow-up about the same video stays grounded; "not in this video" is honest.
    await h.send(tester, 'What did he say about the warranty?');
    expect(h.videoAsk!.asked, hasLength(2));
    expect(find.textContaining('not in this video'), findsOneWidget);
    expect(h.matches.deals, isEmpty);
    // Asking to buy it nearby leaves the video and acts.
    await h.send(tester, 'where can I buy this nearby? show me');
    expect(h.videoAsk!.asked, hasLength(2));
  });

  testWidgets('"Can you deliver food?" and "I can work as a delivery partner" get capability answers + real actions',
      (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([
      const UniversalMatchResult(dealId: '47', matches: [_localMatch]),
    ]))..withRouter = true;
    h.taxonomy.answers['deliver food'] = const AskodoxTaxonomyMatch(
        key: 'food_delivery', label: 'Food delivery', role: 'customer',
        actions: ['request_delivery', 'contact_after_accept', 'order'], mobilityKind: 'food');
    h.taxonomy.answers['delivery partner'] = const AskodoxTaxonomyMatch(
        key: 'delivery', label: 'Delivery', role: 'provider', actions: ['join_as_partner'],
        mobilityKind: 'local_delivery');
    await h.pump(tester);
    await h.send(tester, 'Can you deliver food?');
    expect(find.textContaining('order from a nearby place and choose delivery'), findsOneWidget);
    expect(find.byKey(const Key('askodoxTaxonomyOrderNearby')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTaxonomySendPickup')), findsOneWidget);
    expect(h.matches.deals, isEmpty, reason: 'a capability question is not a product search');
    await h.send(tester, 'I can work as a delivery partner');
    expect(find.textContaining('join ASKODOX as a delivery / ride partner'), findsOneWidget);
    expect(find.byKey(const Key('askodoxJoinAsPartner')), findsOneWidget);
    expect(h.matches.deals, isEmpty);
    expect(h.taxonomy.asked, hasLength(2));
    // Ordinary requests never pay for a taxonomy round-trip.
    await h.send(tester, 'I need a mixer grinder');
    expect(h.taxonomy.asked, hasLength(2));
  });

  testWidgets('"Ask about this video" opens chat with the video as context; questions stay grounded', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository(const []))..videoAsk = _FakeVideoAsk();
    await h.pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
    container.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.aboutVideo('nv_vid5', 'JPT demo');
    await _Harness.settle(tester);
    expect(find.textContaining('Ask me anything about "JPT demo"'), findsOneWidget);
    await h.send(tester, 'How many bike tyres can it fill?');
    expect(h.videoAsk!.asked.single.$1, 'nv_vid5');
    expect(h.matches.deals, isEmpty);
  });

  testWidgets('words sent to be changed wait in the box and are never sent by themselves', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository(const []));
    await h.pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
    container.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.edit('Pay them today?');
    await _Harness.settle(tester);
    expect(tester.widget(find.text('Pay them today?')), isA<EditableText>(), reason: 'only in the box, not as a message');
    expect(container.read(askodoxConversationArchiveProvider), isEmpty, reason: 'nothing was said yet');
  });

  testWidgets('"How do I ...?" offers the on-screen guide and Customer Care, no search', (tester) async {
    // Uploading own videos is a Phase 2 screen, so a Phase 1 build is asked about changing location instead.
    final (question, flow) = askodoxPhase2
        ? ('How do I upload a video?', 'upload_video')
        : ('How do I change my location?', 'change_location');
    if (!askodoxGuidesOn) return; // Phase 1 (owner 2026-11-15, pani C): no on-screen guides, chat answers instead
    final h = _Harness(matches: _FakeMatchRepository(const []));
    await h.pump(tester);
    await h.send(tester, question);
    expect(find.textContaining('on the real screen, step by step'), findsOneWidget);
    expect(find.byKey(ValueKey('askodoxGuideOffer-$flow')), findsOneWidget);
    expect(find.byKey(const Key('askodoxGuideSupport')), findsOneWidget);
    expect(h.matches.deals, isEmpty);
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
    await tester.tap(find.byKey(ValueKey('askodoxGuideOffer-$flow')));
    await tester.pump();
    expect(container.read(askodoxGuideProvider)?.flow.id, flow);
    container.read(askodoxGuideProvider.notifier).stop();
  });

  group('decision brain (advice vs commerce)', () {
    testWidgets('an advice question gets the reasoning and no result cards; "show me" then searches', (tester) async {
      const advice = 'Your goal: pick an AC for a 150 sq ft room.\nAnalysis: 150 sq ft -> about 1.2-1.5 ton.\n'
          'Recommendation: a 1.5 ton 3-star inverter AC, because you run it 8 hours a day.';
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '81', matches: [_registeredTv]),
        ]),
        assistant: _Assistant((message) => message.toLowerCase().contains('show me')
            ? {'reply': 'Checking real sellers.', 'domain': 'PRODUCT', 'transactional': true,
               'action': 'search_products', 'confidence': 0.9, 'source': 'universal_ai', 'mode': 'commerce',
               'entities': {'subject': 'AC', 'budget': '40000'}}
            : {'reply': advice, 'domain': 'PRODUCT', 'transactional': true, 'action': 'advise',
               'confidence': 0.9, 'source': 'universal_ai', 'mode': 'advice',
               'entities': {'subject': 'AC', 'budget': '40000'}}),
      );
      await h.pump(tester);
      await h.send(tester, 'What AC capacity do I need for 150 sq ft, 8 hours a day, budget 40000?');
      expect(find.textContaining('1.5 ton 3-star inverter'), findsOneWidget);
      expect(h.matches.deals, isEmpty, reason: 'advice never starts a search or shows cards');
      expect(find.byKey(const ValueKey('askodoxResultsMode-compact')), findsNothing);
      await h.send(tester, 'ok show me AC options');
      expect(h.matches.deals, isNotEmpty, reason: 'advice -> commerce transition searches');
    });
  });

  group('follow-up router over shown results', () {
    testWidgets('"Compare the best 3" compares the shown results; no new search, no canned video reply', (tester) async {
      // Owner 2026-12-11 (ai-decides-actions): a question about the options on screen is the AI's choice
      // (`answer_about_options`), answered from those options; AI silent -> the old follow-up router answers.
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '82', matches: [_registeredTv, _registeredTv2]),
        ]),
        assistant: _Assistant((message) {
          final m = message.toLowerCase();
          if (m.contains('show me')) {
            return {'reply': 'Checking real sellers.', 'domain': 'PRODUCT', 'transactional': true,
               'action': 'search_products', 'confidence': 0.9, 'source': 'universal_ai', 'mode': 'commerce',
               'entities': {'subject': 'office chair', 'budget': '30000'}};
          }
          if (m.contains('compare')) {
            return {'reply': 'Comparing the 2 options shown: the first is cheaper, the second has battery backup.',
               'domain': 'PRODUCT', 'transactional': false, 'action': 'answer_about_options', 'confidence': 0.9,
               'source': 'universal_ai', 'mode': 'follow_up'};
          }
          if (m.contains('directions')) {
            return {'reply': 'It is in Vijayawada.', 'domain': 'PRODUCT', 'transactional': false,
               'action': 'answer_about_options', 'confidence': 0.9, 'source': 'universal_ai', 'mode': 'follow_up',
               'entities': {'directions': 'true', 'option': '1'}};
          }
          return null; // AI silent
        }),
      );
      await h.pump(tester);
      await h.send(tester, 'show me office chair options under 30000');
      final searches = h.matches.deals.length;
      expect(searches, greaterThan(0));
      expect(h.assistant.requests.last['searched_for'], isNull, reason: 'nothing was on screen before this search');
      await h.send(tester, 'Compare the best 3');
      expect(find.textContaining('Comparing the 2 options shown'), findsOneWidget);
      expect(h.matches.deals.length, searches, reason: 'no new search for a follow-up');
      final onScreen = h.assistant.requests.last['searched_for'] as Map;
      expect(onScreen['actionable'], 2, reason: 'the AI is told how many options it can act on');
      expect([for (final o in onScreen['options'] as List) (o as Map)['title']],
          [_registeredTv.title, _registeredTv2.title]);
      // AI silent: the old router still answers from the shown results.
      await h.send(tester, 'which is the cheapest?');
      expect(find.textContaining('By stated price (lowest first)'), findsOneWidget);
      // Directions the AI chose: a Directions button under its answer, never a search.
      await h.send(tester, 'give me directions to that shop');
      expect(find.byKey(const Key('askodoxChatDirections')), findsOneWidget);
      expect(h.matches.deals.length, searches);
    });
  });

  group('Conversation Decision Brain gates retrieval (after 1304)', () {
    const almirah = UniversalMatch(id: 'online-0-alm', title: 'Godrej Slimline 2-door steel almirah at Store A',
        source: 'online', destinationUrl: 'https://a.example/almirah', price: 34990);
    const almirah2 = UniversalMatch(id: 'online-1-alm', title: 'Steel almirah with locker at Store B',
        source: 'online', destinationUrl: 'https://b.example/almirah', price: 31500);
    const climber = UniversalMatch(id: 'external-climb-1', title: 'Ramu coconut tree climbing service',
        source: 'external', segment: 'nearby_external', distanceKm: 3.1, destinationUrl: 'https://maps.google.com/?cid=9');

    /// One brain decision per turn, as the backend sends it (state + readiness).
    Map<String, Object?> brain(String reply, {required bool ready, String? question, String? subject,
            Map<String, Object?> facts = const {}, List<String> flexible = const [], List<String> unknown = const [],
            bool transactional = true, String mode = 'commerce', Map<String, Object?> entities = const {},
            bool newNeed = false}) =>
        {
          'reply': reply, 'domain': 'PRODUCT', 'transactional': transactional,
          'action': transactional ? 'search_products' : 'chat', 'confidence': 0.9, 'source': 'universal_ai',
          'mode': mode, 'entities': entities,
          'state': {'goal': 'buy', 'facts': facts, 'flexible': flexible, 'unknown_critical': unknown},
          'search_ready': ready, 'next_question': question, 'search_subject': subject,
          'ready_reason': ready ? 'enough is known' : 'still unknown: ${unknown.join(', ')}',
          'new_need': newNeed,
        };

    Finder workspace() => find.byKey(const Key('askodoxResultContext'));
    Finder cards() => find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxResultCard-'));

    /// The benchmark progression (not a script: the fake backend replays one
    /// brain decision per turn, the app must obey it).
    _Harness wardrobe({List<Object>? results}) {
      var turn = 0;
      final turns = <Map<String, Object?>>[
        brain('సరే, మంచి బీరువా ఎంచుకుందాం. మీ బడ్జెట్ ఎంత?', ready: false, question: 'మీ బడ్జెట్ ఎంత?',
            facts: {'item': 'iron beeruva'}, unknown: ['budget', 'size'], entities: {'subject': 'ఐరన్ బీరువా'}),
        brain('సరే. ఏ సైజు, ఎన్ని డోర్లు కావాలి?', ready: false, question: 'ఏ సైజు, ఎన్ని డోర్లు కావాలి?',
            facts: {'item': 'iron beeruva', 'budget': '30000-40000'}, unknown: ['size']),
        brain('బాగుంది. దేనికి వాడతారు -- బట్టలు మాత్రమేనా?', ready: false, question: 'దేనికి వాడతారు -- బట్టలు మాత్రమేనా?',
            facts: {'item': 'iron beeruva', 'budget': '30000-40000', 'size': 'large', 'doors': '2'}, unknown: ['use']),
        brain('సరే. ఏదైనా బ్రాండ్ కావాలా?', ready: false, question: 'ఏదైనా బ్రాండ్ కావాలా?',
            facts: {'item': 'iron beeruva', 'budget': '30000-40000', 'size': 'large', 'doors': '2',
                'use': 'clothes + locker + shelves'}, unknown: ['brand']),
        brain('సరే. డెలివరీ కావాలా?', ready: false, question: 'డెలివరీ కావాలా?',
            facts: {'item': 'iron beeruva', 'budget': '30000-40000', 'size': 'large', 'doors': '2',
                'use': 'clothes + locker + shelves', 'brand': 'Godrej'}, flexible: ['brand'], unknown: ['delivery']),
        brain('సరే, మీ వివరాలు సరిపోయాయి.', ready: true, subject: 'large two-door steel almirah with locker',
            facts: {'item': 'iron beeruva', 'budget': '30000-40000', 'size': 'large', 'doors': '2',
                'use': 'clothes + locker + shelves', 'brand': 'Godrej', 'delivery': 'home delivery'},
            flexible: ['brand']),
        // The shown options are on screen: the AI answers ABOUT them (owner 2026-12-11: the AI decides).
        {
          ...brain('రెండింటిలో లాకర్ ఉన్న స్టోర్ B బీరువా మీ వాడకానికి బాగుంటుంది.', ready: false,
              transactional: false, mode: 'chat'),
          'action': 'answer_about_options',
        },
      ];
      return _Harness(
        matches: _FakeMatchRepository(results ?? [const UniversalMatchResult(dealId: 'alm1', matches: [almirah, almirah2])]),
        assistant: _Assistant((_) => turns[turn < turns.length ? turn++ : turns.length - 1]),
      );
    }

    testWidgets('ROOT CAUSE: without the brain a bare product noun searched at once (offline rule)', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'x', matches: [almirah])]),
        assistant: _Assistant((_) => {'reply': 'సరే, బీరువా వెతుకుతాను.', 'domain': 'PRODUCT', 'transactional': true,
            'action': 'search_products', 'confidence': 0.9, 'source': 'universal_ai', 'mode': 'commerce',
            'entities': {'subject': 'ఐరన్ బీరువా'}}),
      );
      await h.pump(tester);
      // The phone had a known place (as on APK 1304).
      final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
      await container.read(locationControllerProvider.notifier).selectManualLocation(BuyerSavedLocation(
          id: 'v', name: 'Vijayawada', address: 'Vijayawada', point: GeoPoint(16.5062, 80.6480),
          type: SavedLocationType.custom));
      await _Harness.settle(tester);
      await h.send(tester, 'నాకు ఒక ఐరన్ బీరువా కావాలి');
      expect(h.matches.deals, hasLength(1), reason: 'APK 1304: the static schema had nothing missing -> search');
    });

    testWidgets('owner 2026-12-07: "show me" words never search while the AI still asks which kind',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'sh', matches: [almirah])]),
        assistant: _Assistant((_) => brain('సరే. ఏ రకమైన షాప్ కావాలి -- కిరాణా, మెడికల్, బట్టలు?', ready: false,
            question: 'ఏ రకమైన షాప్ కావాలి?', unknown: ['shop kind'], entities: {'subject': 'shop'})),
      );
      await h.pump(tester);
      await h.send(tester, 'దగ్గరలో మంచి షాప్ చూపించు');
      expect(h.matches.deals, isEmpty, reason: 'the word "చూపించు" alone never overrides the AI question');
      expect(workspace(), findsNothing);
      expect(find.textContaining('ఏ రకమైన షాప్'), findsWidgets);
      await h.send(tester, 'show me nearby shops');
      expect(h.matches.deals, isEmpty, reason: 'English "show me" too');
    });

    testWidgets('owner 2026-10-29: other results came back -> a failing source is not mentioned at all',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'mk', matches: [almirah],
            sourceStatus: {'online': 'ok', 'marketplaces': 'error'})]),
        assistant: _Assistant((_) => {'reply': 'ok', 'domain': 'PRODUCT', 'transactional': true,
            'action': 'search_products', 'confidence': 0.9, 'source': 'universal_ai', 'mode': 'commerce',
            'search_ready': true, 'entities': {'subject': 'almirah'}}),
      );
      await h.pump(tester);
      await h.send(tester, 'show me steel almirah');
      expect(find.byKey(const Key('askodoxResultsProviderError')), findsNothing);
      expect(find.textContaining('service problem'), findsNothing);
      expect(find.textContaining('marketplaces'), findsNothing);
      expect(find.textContaining('Godrej Slimline'), findsWidgets, reason: 'the results that came are shown');
    });

    testWidgets('1-3, 5, 6, 14: broad request asks first; answers update state; ONE search once enough is known',
        (tester) async {
      final h = wardrobe();
      await h.pump(tester);
      await h.send(tester, 'నాకు ఒక ఐరన్ బీరువా కావాలి in Vijayawada');
      expect(h.matches.deals, isEmpty, reason: '1: no premature retrieval');
      expect(workspace(), findsNothing, reason: '1: no cards before the conversation understood the need');
      expect(find.textContaining('మీ బడ్జెట్ ఎంత?'), findsOneWidget, reason: '1: one useful question');
      for (final (answer, question) in [
        ('30-40 వేలు', 'ఏ సైజు, ఎన్ని డోర్లు కావాలి?'),
        ('పెద్దది, రెండు డోర్లు', 'దేనికి వాడతారు -- బట్టలు మాత్రమేనా?'),
        ('multi use', 'ఏదైనా బ్రాండ్ కావాలా?'),
        ('Godrej okay, ఇతర మంచి బ్రాండ్లు కూడా okay', 'డెలివరీ కావాలా?'),
      ]) {
        await h.send(tester, answer);
        expect(h.matches.deals, isEmpty, reason: '2/14: no paid search on a clarification ($answer)');
        expect(workspace(), findsNothing);
        expect(find.textContaining(question), findsOneWidget, reason: '2: the next question, never a repeat');
      }
      expect(find.textContaining('మీ బడ్జెట్ ఎంత?'), findsOneWidget, reason: '2: budget asked once only');
      await h.send(tester, 'మా ఇంటికి delivery కావాలి');
      expect(h.matches.deals, hasLength(1), reason: '3: exactly ONE consolidated retrieval');
      final searched = h.matches.deals.single;
      expect(searched.subject, 'large two-door steel almirah with locker', reason: '3: consolidated subject');
      expect(searched.dynamicFields['budget_max'] ?? searched.price, isNotNull, reason: '5: budget from the short reply');
      final facts = searched.dynamicFields['brain_facts'] as Map;
      expect(facts['use'], 'clothes + locker + shelves', reason: '5: "multi use" attached to its question');
      expect(searched.dynamicFields['no_preference'], contains('brand'), reason: '6: brand flexible');
      expect(searched.dynamicFields['brand'], isNull, reason: '6: flexible brand is not a hard constraint');
      expect(h.matches.traces.single!['search_gate'], startsWith('search (brain'));
      expect(workspace(), findsOneWidget);
      expect(cards(), findsNWidgets(2));
      // 8: compare uses the shown evidence, no new search
      await h.send(tester, 'ఏది మంచిది?');
      expect(h.matches.deals, hasLength(1), reason: '8: compare reuses current evidence');
    });

    testWidgets('4: a complete first-turn request searches at once, no questionnaire', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'ac', matches: [almirah])]),
        assistant: _Assistant((_) => brain('Got it.', ready: true,
            subject: '1.5 ton inverter split AC', facts: {'type': 'split', 'capacity': '1.5 ton', 'inverter': 'yes',
                'budget': 'under 40000', 'room': '150 sq ft', 'usage': '8 hours/day'},
            entities: {'subject': 'AC', 'budget': '40000'})),
      );
      await h.pump(tester);
      await h.send(tester, 'Need a 1.5 ton inverter split AC under ₹40,000 for a 150 sq ft room, about 8 hours/day');
      expect(h.matches.deals, hasLength(1));
      expect(h.matches.deals.single.subject, '1.5 ton inverter split AC');
      expect(find.textContaining('?'), findsNothing, reason: 'no question about what was already supplied');
    });

    testWidgets('7 + 12: a preference change updates state without a restart; stale cards are labelled, not current',
        (tester) async {
      var turn = 0;
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: 'a1', matches: [almirah]),
          const UniversalMatchResult(dealId: 'a2', matches: [almirah2]),
        ]),
        assistant: _Assistant((_) => [
              brain('ok', ready: true, subject: 'Godrej 2-door steel almirah',
                  facts: {'item': 'steel almirah', 'brand': 'Godrej', 'budget': '30000-40000'},
                  entities: {'subject': 'steel almirah', 'brand': 'Godrej'}),
              brain('సరే, ఏ బ్రాండ్ అయినా సరే. లాకర్ కావాలా?', ready: false, question: 'లాకర్ కావాలా?',
                  facts: {'item': 'steel almirah', 'budget': '30000-40000'}, flexible: ['brand'], unknown: ['locker']),
              brain('ok', ready: true, subject: '2-door steel almirah with locker',
                  facts: {'item': 'steel almirah', 'budget': '30000-40000', 'locker': 'yes'}, flexible: ['brand']),
            ][turn < 3 ? turn++ : 2]),
      );
      await h.pump(tester);
      await h.send(tester, 'Godrej 2-door steel almirah ₹30-40k in Vijayawada');
      expect(h.matches.deals, hasLength(1));
      expect(h.matches.deals.single.dynamicFields['brand'], 'Godrej');
      await h.send(tester, 'any good brand is okay');
      expect(h.matches.deals, hasLength(1), reason: 'not ready: no search');
      final deal = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)))
          .read(universalDealControllerProvider)
          .deal!;
      expect(deal.dynamicFields['brand'], isNull, reason: '7: obsolete firm brand dropped');
      expect(deal.dynamicFields['no_preference'], contains('brand'));
      expect((deal.dynamicFields['brain_facts'] as Map)['budget'], '30000-40000', reason: '7: no restart, budget kept');
      expect(find.byKey(const Key('askodoxResultsOutdated')), findsOneWidget,
          reason: '12: earlier cards are labelled as for the earlier details');
      await h.send(tester, 'yes, with locker');
      expect(h.matches.deals, hasLength(2));
      expect(find.byKey(const Key('askodoxResultsOutdated')), findsNothing);
      expect(find.text('Steel almirah with locker at Store B'), findsOneWidget);
      expect(find.text('Godrej Slimline 2-door steel almirah at Store A'), findsNothing, reason: '12/13: replaced');
    });

    testWidgets('10 + 12: an unseen category works without a script; a different need hides the old cards',
        (tester) async {
      var turn = 0;
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: 'b1', matches: [almirah]),
          const UniversalMatchResult(dealId: 'c1', matches: [climber]),
        ]),
        assistant: _Assistant((_) => [
              brain('ok', ready: true, subject: 'steel almirah', facts: {'item': 'steel almirah'},
                  entities: {'subject': 'steel almirah'}),
              brain('సరే. ఎన్ని చెట్లు ఉన్నాయి?', ready: false, question: 'ఎన్ని చెట్లు ఉన్నాయి?',
                  facts: {'service': 'coconut tree climbing'}, unknown: ['trees'], newNeed: true,
                  entities: {'subject': 'coconut tree climber'}),
              brain('ok', ready: true, subject: 'coconut tree climbing service for 20 trees',
                  facts: {'service': 'coconut tree climbing', 'trees': '20'}),
            ][turn < 3 ? turn++ : 2]),
      );
      await h.pump(tester);
      await h.send(tester, 'steel almirah show me in Vijayawada');
      expect(cards(), findsOneWidget);
      await h.send(tester, 'I need someone to climb coconut trees');
      expect(h.matches.deals, hasLength(1), reason: '10: a question first for the unseen need');
      expect(workspace(), findsNothing, reason: '12: almirah cards never pose as climber results');
      await h.send(tester, '20 trees');
      expect(h.matches.deals, hasLength(2));
      expect(h.matches.deals.last.subject, 'coconut tree climbing service for 20 trees');
      expect(find.text('Ramu coconut tree climbing service'), findsOneWidget);
    });

    testWidgets('11 + 13: rendering, scrolling and tapping cards never start a retrieval; no duplicate cards',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'r1', matches: [almirah, almirah2])]),
        assistant: _Assistant((_) => brain('ok', ready: true, subject: 'steel almirah',
            facts: {'item': 'steel almirah'}, entities: {'subject': 'steel almirah'})),
      );
      await h.pump(tester);
      await h.send(tester, 'steel almirah show me in Vijayawada');
      expect(h.matches.deals, hasLength(1));
      await tester.drag(find.byKey(const Key('askodoxComparisonRail')), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
      expect(h.matches.deals, hasLength(1), reason: '11: presentation never searches');
      final keys = tester.widgetList(cards()).map((w) => '${(w.key as ValueKey).value}').toList();
      expect(keys.toSet().length, keys.length, reason: '13: no duplicate card');
    });

    testWidgets('14: an ambiguous need is clarified before any search', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'd1', matches: [almirah])]),
        assistant: _Assistant((_) => brain('మీకు delivery ఉద్యోగం కావాలా, లేక ఏదైనా పార్సెల్ పంపాలా?', ready: false,
            question: 'మీకు delivery ఉద్యోగం కావాలా, లేక ఏదైనా పార్సెల్ పంపాలా?', unknown: ['intent'],
            entities: {'subject': 'delivery'})),
      );
      await h.pump(tester);
      await h.send(tester, 'delivery చేయాలి');
      expect(h.matches.deals, isEmpty);
      expect(workspace(), findsNothing);
    });
  });

  group('Relation, Meta/video routing and comparison safety (feature/universal-result-board)', () {
    const phone = UniversalMatch(id: 'online-0-ph', title: 'Samsung Galaxy S23 refurbished at Store A',
        source: 'online', destinationUrl: 'https://a.example/s23', price: 19990, sourceName: 'Store A');
    const placeTitled = UniversalMatch(id: 'local-1-ph', title: 'in Vuyyuru, Andhra Pradesh',
        subtitle: 'Sri Lakshmi Mobiles', source: 'local', locationLabel: 'Vuyyuru, Andhra Pradesh', price: 18500);
    const nameless = UniversalMatch(id: 'local-2-ph', title: 'near Benz Circle', source: 'local',
        locationLabel: 'Benz Circle, Vijayawada');

    Map<String, Object?> decision(String reply, {required String action, bool transactional = false,
            bool? ready, String mode = 'chat', String relation = 'unknown', bool changed = false}) =>
        {
          'reply': reply, 'domain': transactional ? 'PRODUCT' : 'GENERAL', 'transactional': transactional,
          'action': action, 'confidence': 0.9, 'source': 'universal_ai', 'mode': mode, 'entities': const {},
          'state': {'goal': '', 'facts': const {}, 'flexible': const [], 'unknown_critical': const []},
          'search_ready': ready, 'next_question': null, 'search_subject': ready == true ? 'Samsung S23' : null,
          'ready_reason': '', 'new_need': false, 'conversation_relation': relation, 'subject_changed': changed,
        };

    testWidgets('Facebook / Instagram video SETUP talk stays a conversation: no search, no cards', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'x', matches: [phone])]),
        assistant: _Assistant((_) => decision(
            'Yes -- once the Meta app is approved, Facebook and Instagram videos can play inside ASKODOX.',
            action: 'chat', ready: false)),
      );
      await h.pump(tester);
      for (final text in ['facebook and instagram videos kuda chupinchali ga', 'Instagram reels kuda app lo play avvala?',
                          'Meta API setup lo videos permission kavala?']) {
        await h.send(tester, text);
      }
      expect(h.matches.deals, isEmpty, reason: 'talk about a video platform is not a video search');
      expect(find.byKey(const Key('askodoxResultContext')), findsNothing, reason: 'no unrelated commerce cards');
      expect(find.textContaining('Facebook and Instagram videos can play'), findsWidgets);
    });

    testWidgets('a genuine video search still searches when the brain says so', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'v', matches: [phone])]),
        assistant: _Assistant((_) => decision('Sure -- looking for real videos and reviews.',
            action: 'search_videos', transactional: true, ready: true, mode: 'commerce')),
      );
      await h.pump(tester);
      await h.send(tester, 'Samsung S23 review videos');
      expect(h.matches.deals, hasLength(1), reason: 'a real video ask searches');
    });

    test('a place / price / status label is never a comparison entity; real things are', () {
      expect(askodoxIsEntityLabel('in Vuyyuru, Andhra Pradesh'), isFalse);
      expect(askodoxIsEntityLabel('near Benz Circle'), isFalse);
      expect(askodoxIsEntityLabel('Vijayawada లో'), isFalse);
      expect(askodoxIsEntityLabel('under ₹20,000'), isFalse);
      expect(askodoxIsEntityLabel('₹15,999'), isFalse);
      for (final meta in ['Sponsored', 'In stock', 'Online', 'Not verified', 'the other options']) {
        expect(askodoxIsEntityLabel(meta), isFalse, reason: meta);
      }
      expect(askodoxIsEntityLabel('Vuyyuru', locationLabels: ['Vuyyuru, Andhra Pradesh']), isFalse);
      for (final thing in ['Samsung Galaxy S23', 'Sri Sai Plumbing Works', 'LIC Jeevan Anand', 'Hyderabad to Goa flight']) {
        expect(askodoxIsEntityLabel(thing, locationLabels: ['Vuyyuru, Andhra Pradesh']), isTrue, reason: thing);
      }
      expect(askodoxComparableLabel(phone), 'Samsung Galaxy S23 refurbished at Store A');
      expect(askodoxComparableLabel(placeTitled), 'Sri Lakshmi Mobiles', reason: 'falls back to the real name');
      expect(askodoxComparableLabel(nameless), isNull, reason: 'a row that names no thing');
    });

    test('the deterministic comparison never lists a place as an option name', () {
      final answer = askodoxAnswerFollowUp(AskodoxFollowUp.compare, [phone, placeTitled, nameless], te: false)!;
      expect(answer, isNot(contains('in Vuyyuru, Andhra Pradesh')));
      expect(answer, isNot(contains('near Benz Circle')));
      expect(answer, contains('Sri Lakshmi Mobiles'));
      expect(answer, contains('Unnamed option'));
      expect(askodoxOptionContext(placeTitled), startsWith('Sri Lakshmi Mobiles'));
    });

    testWidgets('the follow-up context carries the customer wording and the shown sources', (tester) async {
      var turn = 0;
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'p', matches: [phone])]),
        assistant: _Assistant((_) => turn++ == 0
            ? decision('Got it.', action: 'search_products', transactional: true, ready: true, mode: 'commerce')
            : decision('Sure.', action: 'chat', ready: false, relation: 'refinement')),
      );
      await h.pump(tester);
      await h.send(tester, 'show me Samsung S23 refurbished phones');
      expect(h.matches.deals, hasLength(1));
      await h.send(tester, 'Store A lo ivva');
      final searchedFor = h.assistant.requests.last['searched_for'] as Map;
      expect(searchedFor['sources'], contains('Store A'));
      expect(searchedFor['subject'], isNotNull);
    });
  });

  group('Universal Result Board lifecycle', () {
    const a = UniversalMatch(id: 'online-0-rb', title: 'Option A from Store A', source: 'online',
        destinationUrl: 'https://a.example/a', price: 19990, sourceName: 'Store A');
    const b = UniversalMatch(id: 'online-1-rb', title: 'Option B from Store B', source: 'online',
        destinationUrl: 'https://b.example/b', price: 18500, sourceName: 'Store B');
    const c = UniversalMatch(id: 'online-2-rb', title: 'Option C from Store C', source: 'online',
        destinationUrl: 'https://c.example/c', price: 17999, sourceName: 'Store C');
    const nurse = UniversalMatch(id: 'external-n-rb', title: 'Care at Home nursing service', source: 'external',
        segment: 'nearby_external', distanceKm: 2.2, destinationUrl: 'https://maps.google.com/?cid=7');

    Map<String, Object?> d(String reply, {bool ready = false, String action = 'chat', bool transactional = false,
            String? subject, Map<String, Object?> facts = const {}, String relation = 'unknown', bool changed = false,
            bool newNeed = false}) =>
        {
          'reply': reply, 'domain': transactional ? 'PRODUCT' : 'GENERAL', 'transactional': transactional,
          'action': action, 'confidence': 0.9, 'source': 'universal_ai', 'mode': transactional ? 'commerce' : 'chat',
          'entities': {if (subject != null) 'subject': subject},
          'state': {'goal': subject ?? '', 'facts': facts, 'flexible': const [], 'unknown_critical': const []},
          'search_ready': ready, 'next_question': null, 'search_subject': ready ? subject : null,
          'ready_reason': '', 'new_need': newNeed, 'conversation_relation': relation, 'subject_changed': changed,
        };
    Map<String, Object?> search(String subject, {Map<String, Object?> facts = const {}}) =>
        d('Got it.', ready: true, action: 'search_products', transactional: true, subject: subject, facts: facts);

    Finder board() => find.byKey(const Key('askodoxResultContext'));
    Finder pill() => find.byKey(const Key('askodoxResultPill'));
    Finder cards() => find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxResultCard-'));

    _Harness harness(List<Map<String, Object?>> decisions, List<UniversalMatchResult> results) {
      var turn = 0;
      return _Harness(
        matches: _FakeMatchRepository([...results]),
        assistant: _Assistant((_) => decisions[turn < decisions.length ? turn++ : decisions.length - 1]),
      );
    }

    testWidgets('ordinary conversation: one answer, NO cards, no board', (tester) async {
      final h = harness([d('Instagram Reels are short vertical videos; you can post them from the app.')], const []);
      await h.pump(tester);
      await h.send(tester, 'what are instagram reels?');
      expect(h.matches.deals, isEmpty);
      expect(board(), findsNothing);
      expect(pill(), findsNothing);
      expect(cards(), findsNothing);
    });

    testWidgets('new useful results open EXPANDED; minimize -> pill with what they are for; tap restores',
        (tester) async {
      final h = harness([search('refurbished phones', facts: {'budget': '20000'})],
          const [UniversalMatchResult(dealId: 'rb1', matches: [a, b, c])]);
      await h.pump(tester);
      await h.send(tester, 'show me refurbished phones under 20000');
      expect(board(), findsOneWidget, reason: 'expanded on fresh results');
      expect(cards(), findsNWidgets(3), reason: 'a real choice: several options');
      await tester.tap(find.byKey(const Key('askodoxResultBoardMinimize')));
      await tester.pumpAndSettle();
      expect(board(), findsNothing);
      expect(pill(), findsOneWidget);
      expect(find.textContaining('3 Results •'), findsOneWidget);
      expect(find.textContaining('▲'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxResultPillRestore')));
      await tester.pumpAndSettle();
      expect(board(), findsOneWidget, reason: 'restored');
      expect(pill(), findsNothing);
      expect(cards(), findsNWidgets(3), reason: 'nothing was lost');
    });

    testWidgets('Result Board navigation: mega expand -> category box with up / down, swipe, counter; '
        'position survives minimize / restore', (tester) async {
      final h = harness([search('refurbished phones')],
          const [UniversalMatchResult(dealId: 'rbnav', matches: [a, b, c])]);
      await h.pump(tester);
      await h.send(tester, 'show me refurbished phones');
      expect(cards(), findsNWidgets(3), reason: 'the default board keeps the locked one-rail layout');
      expect(find.byKey(const ValueKey('askodoxCategoryBox-online')), findsNothing);

      await tester.tap(find.byKey(const Key('askodoxResultBoardMega')));
      await tester.pumpAndSettle();
      Finder counter() => find.byKey(const ValueKey('askodoxCategoryCounter-online'));
      String count() => (tester.widget(counter()) as Text).data!;
      expect(find.byKey(const ValueKey('askodoxCategoryBox-online')), findsOneWidget);
      expect(count(), '1/3');
      expect(cards(), findsOneWidget, reason: 'one card at a time inside the category box');
      expect(find.byKey(const ValueKey('askodoxResultCard-online-online-0-rb')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('askodoxCategoryNext-online')));
      await tester.pumpAndSettle();
      expect(count(), '2/3');
      expect(find.byKey(const ValueKey('askodoxResultCard-online-online-1-rb')), findsOneWidget);

      await tester.fling(find.byKey(const ValueKey('askodoxCategorySwipe-online')), const Offset(0, -200), 1200);
      await tester.pumpAndSettle();
      expect(count(), '3/3', reason: 'swipe up = next');
      final next = tester.widget<IconButton>(find.byKey(const ValueKey('askodoxCategoryNext-online')));
      expect(next.onPressed, isNull, reason: 'no next past the last option');

      await tester.tap(find.byKey(const ValueKey('askodoxCategoryPrev-online')));
      await tester.pumpAndSettle();
      expect(count(), '2/3');

      await tester.tap(find.byKey(const Key('askodoxResultBoardMinimize')));
      await tester.pumpAndSettle();
      expect(pill(), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxResultPillRestore')));
      await tester.pumpAndSettle();
      expect(cards(), findsNWidgets(3), reason: 'restored to the normal board, nothing lost');
      await tester.tap(find.byKey(const Key('askodoxResultBoardMega')));
      await tester.pumpAndSettle();
      expect(count(), '2/3', reason: 'the category position survived minimize / restore');
    });

    testWidgets('a provider failure is shown as a service problem, never as "nothing found"', (tester) async {
      final h = harness([search('refurbished phones')], const [
        UniversalMatchResult(dealId: 'rbq', matches: [],
            sourceStatus: {'askodox': 'not_applicable', 'online': 'quota_exhausted', 'used_deals': 'rate_limited'}),
      ]);
      await h.pump(tester);
      await h.send(tester, 'show me refurbished phones online');
      final problem = find.byKey(const Key('askodoxResultsProviderError'));
      expect(problem, findsOneWidget);
      expect(find.textContaining('online stores: search quota used up'), findsOneWidget);
      expect(find.textContaining('too many requests'), findsOneWidget);
      expect(find.textContaining('not "no results"'), findsOneWidget);
      expect(find.textContaining('No suitable result yet'), findsNothing);
      expect(find.textContaining('I could not search right now'), findsOneWidget);
    });

    testWidgets('same-topic refinement with new results updates the SAME board and reopens it', (tester) async {
      final h = harness([
        search('refurbished phones'),
        d('Cheaper ones.', ready: true, action: 'search_products', transactional: true, subject: 'refurbished phones',
            relation: 'refinement'),
      ], const [
        UniversalMatchResult(dealId: 'rb2', matches: [a, b]),
        UniversalMatchResult(dealId: 'rb2', matches: [c]),
      ]);
      await h.pump(tester);
      await h.send(tester, 'show me refurbished phones');
      await tester.tap(find.byKey(const Key('askodoxResultBoardMinimize')));
      await tester.pumpAndSettle();
      expect(pill(), findsOneWidget);
      await h.send(tester, 'sasta wala dikhao');
      expect(h.matches.deals, hasLength(2));
      expect(board(), findsOneWidget, reason: 'refreshed results reopen the board');
      expect(find.byKey(const ValueKey('askodoxResultCard-online-online-2-rb')), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxResultCard-online-online-0-rb')), findsNothing, reason: 'no stale cards');
      expect(find.byKey(const Key('askodoxResultContext')), findsOneWidget, reason: 'one board, not two');
    });

    testWidgets('owner 2026-12-02: results sit INSIDE the answer, no board above the chat', (tester) async {
      askodoxResultsInAnswer = true;
      addTearDown(() => askodoxResultsInAnswer = false);
      final h = harness([search('refurbished phones')], const [UniversalMatchResult(dealId: 'rb9', matches: [a, b])]);
      await h.pump(tester);
      await h.send(tester, 'show me refurbished phones');
      expect(board(), findsNothing, reason: 'no separate board above the chat');
      expect(find.byKey(const Key('askodoxResultPill')), findsNothing);
      expect(find.byWidgetPredicate(
          (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxChatResults-')), findsOneWidget,
          reason: 'the cards are drawn inside the conversation');
    });

    testWidgets('owner 2026-12-16: the answer words first, its cards right under them -- also on a small phone',
        (tester) async {
      askodoxResultsInAnswer = true;
      addTearDown(() => askodoxResultsInAnswer = false);
      final h = harness([
        d(List.filled(12, 'Instagram Reels are short vertical videos.').join('\n\n')),
        d('A refurbished phone with a warranty is the safer choice.', ready: true, action: 'search_products',
            transactional: true, subject: 'refurbished phones'),
      ], const [UniversalMatchResult(dealId: 'rb10', matches: [a, b, c])]);
      await h.pump(tester);
      tester.view.physicalSize = const Size(1080, 1920);
      await tester.pumpAndSettle();
      await h.send(tester, 'what are instagram reels?');
      await tester.pumpAndSettle();
      await h.send(tester, 'show me refurbished phones');
      await tester.pumpAndSettle();
      final question = find.text('show me refurbished phones');
      final words = find.textContaining('safer choice', findRichText: true).last;
      expect(tester.getTopLeft(words).dy, greaterThan(tester.getTopLeft(question).dy));
      expect(tester.getTopLeft(cards().last).dy, greaterThan(tester.getBottomLeft(words).dy - 1),
          reason: 'cards under the words');
      expect(tester.getTopLeft(question).dy, greaterThanOrEqualTo(0),
          reason: 'the chat stops at the question: the cards never push the words off the screen');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a genuinely unrelated topic retires the board and its pill automatically', (tester) async {
      final h = harness([
        search('refurbished phones'),
        d('Sure -- what kind of nursing care do you need?', transactional: true, action: 'search_services',
            subject: 'home nursing', relation: 'new_topic', changed: true, newNeed: true),
      ], const [UniversalMatchResult(dealId: 'rb3', matches: [a, b])]);
      await h.pump(tester);
      await h.send(tester, 'show me refurbished phones');
      await tester.tap(find.byKey(const Key('askodoxResultBoardMinimize')));
      await tester.pumpAndSettle();
      expect(pill(), findsOneWidget);
      await h.send(tester, 'forget that, I need home nursing for my mother');
      expect(board(), findsNothing, reason: 'old phone cards never pose as nursing results');
      expect(pill(), findsNothing, reason: 'the retired deck leaves no pill either');
      expect(h.matches.deals, hasLength(1), reason: 'no premature search for the new need');
      // ARCHIVED, not erased: one small chip brings the earlier results back
      // on the customer's tap -- never on its own.
      final restore = find.byKey(const Key('askodoxArchivedResultsRestore'));
      expect(restore, findsOneWidget);
      expect(find.text('Earlier results (2)'), findsOneWidget);
      expect(cards(), findsNothing);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(board(), findsOneWidget, reason: 'the retired deck is recoverable');
      expect(cards(), findsNWidgets(2));
      expect(restore, findsNothing);
    });

    testWidgets('a selected result stays as compact context while the board is minimized', (tester) async {
      final h = harness([search('refurbished phones'), d('Option B is ₹18,500 from Store B.')],
          const [UniversalMatchResult(dealId: 'rb4', matches: [a, b])]);
      await h.pump(tester);
      await h.send(tester, 'show me refurbished phones');
      // An online card asks from ⓘ details (tester 2026-12-11: no chat button on outside cards).
      expect(find.byKey(const ValueKey('askodoxAsk-online-1-rb')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('askodoxDetails-online-1-rb')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('askodoxAskInDetails-online-1-rb')));
      await _Harness.settle(tester);
      await tester.tap(find.byKey(const Key('askodoxResultBoardMinimize')));
      await tester.pumpAndSettle();
      final chip = find.byKey(const Key('askodoxSelectedContext'));
      expect(chip, findsOneWidget);
      expect(find.descendant(of: chip, matching: find.textContaining('Option B')), findsOneWidget);
      // Tapping the selected context brings the board back.
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(board(), findsOneWidget);
    });

    testWidgets('"the best one" shows ONE actionable result, not a wall of cards', (tester) async {
      // The AI says the person wants only its best pick (owner 2026-12-11: the AI decides, not the words).
      final h = harness([
        {
          ...search('home nursing'),
          'entities': {'subject': 'home nursing', 'only_best': 'true'},
        }
      ], const [UniversalMatchResult(dealId: 'rb5', matches: [nurse, a, b])]);
      await h.pump(tester);
      await h.send(tester, 'just tell me the best one for home nursing');
      expect(cards(), findsOneWidget);
      expect(find.text('Care at Home nursing service'), findsOneWidget);
    });

    // Reasoning before results (APK 1311), across unrelated categories: the
    // brain's answer (estimate, decision points) is shown WITH the cards,
    // never replaced by them. Tiles is one regression case among many.
    final reasoned = <String, (String, String, String)>{
      'tiles': ('100 sq.ft. vitrified tiles, budget 10000-20000', 'vitrified tiles',
          'For 100 sq ft plan about 110 sq ft (10% cutting wastage). Approx. ₹60–₹150 per sq ft is typical '
              '(general estimate, not a local price), so tiles fit ₹6,600–₹16,500. Check PEI rating and size.'),
      'service': ('painting for 2BHK, budget 25000', 'house painting',
          'A 2BHK usually needs about 900–1,100 sq ft of wall painting; labour + paint typically runs ₹18–₹30 per '
              'sq ft (general estimate). Ask whether putty and primer are included.'),
      'business': ('tiffin centre setup cost 2 lakh', 'tiffin centre equipment',
          'With ₹2 lakh, a small tiffin centre typically splits into equipment (~40%), first stock (~20%) and a '
              '3-month buffer (estimate). Licence: FSSAI basic registration.'),
    };
    for (final entry in reasoned.entries) {
      testWidgets('reasoning before results: ${entry.key} answer stays with the cards', (tester) async {
        final (said, subject, answer) = entry.value;
        final h = harness([d(answer, ready: true, action: 'search_products', transactional: true, subject: subject)],
            const [UniversalMatchResult(dealId: 'rr', matches: [a, b])]);
        await h.pump(tester);
        await h.send(tester, said);
        expect(cards(), findsNWidgets(2), reason: 'cards support the answer');
        expect(find.textContaining(answer.substring(0, 30)), findsOneWidget, reason: 'the reasoning is not replaced');
      });
    }

    testWidgets('APK 1312: an online ask never leaves the old local cards posing as its answer', (tester) async {
      final h = harness([
        search('walking shoes'),
        d('Checking online stores for walking shoes.', ready: true, action: 'search_products', transactional: true,
            subject: 'walking shoes', relation: 'refinement'),
      ], const [
        UniversalMatchResult(dealId: 'ch', matches: [nurse, a]),
        UniversalMatchResult(dealId: 'ch', matches: []),
      ]);
      await h.pump(tester);
      await h.send(tester, 'walking shoes near me');
      expect(cards(), findsNWidgets(2));
      await h.send(tester, 'show me walking shoes online shops');
      expect(h.matches.deals.last.dynamicFields['channel'], 'online', reason: 'the channel reaches discovery');
      expect(cards(), findsNothing, reason: 'the old local cards are not the online answer');
      expect(find.byKey(const ValueKey('askodoxResultCard-external-external-n-rb')), findsNothing);
    });

    testWidgets('APK 1312: switching to online with no search yet archives the local deck', (tester) async {
      final h = harness([
        search('walking shoes'),
        d('Sure -- which size should I look for online?', transactional: true, action: 'search_products',
            subject: 'walking shoes', relation: 'refinement'),
      ], const [UniversalMatchResult(dealId: 'ch2', matches: [nurse, a])]);
      await h.pump(tester);
      await h.send(tester, 'walking shoes near me');
      expect(cards(), findsNWidgets(2));
      await h.send(tester, 'actually online only');
      expect(cards(), findsNothing, reason: 'local cards never pose as the online answer');
      expect(find.byKey(const Key('askodoxArchivedResultsRestore')), findsOneWidget, reason: 'archived, recoverable');
    });

    testWidgets('no cards: a guidance reply keeps its estimate, only the false claim is dropped', (tester) async {
      final h = harness([
        d('Here is a rough cost breakdown: about 110 sq ft at ₹60–₹150 (estimate). Here are some options nearby.',
            ready: true, action: 'search_products', transactional: true, subject: 'vitrified tiles'),
      ], const [UniversalMatchResult(dealId: 'nc', matches: [])]);
      await h.pump(tester);
      await h.send(tester, '100 sq ft vitrified tiles show me');
      expect(cards(), findsNothing);
      expect(find.textContaining('rough cost breakdown'), findsOneWidget, reason: 'guidance kept');
      expect(find.textContaining('Here are some options'), findsNothing, reason: 'no false results claim');
    });

    testWidgets('personal / non-commerce guidance: a direct answer, no board, no cards', (tester) async {
      final h = harness([d('A 25-minute daily revision block plus one weekly mock test is a realistic start.')], const []);
      await h.pump(tester);
      await h.send(tester, 'how should I plan my exam revision in 3 weeks?');
      expect(h.matches.deals, isEmpty);
      expect(board(), findsNothing);
      expect(cards(), findsNothing);
      expect(find.textContaining('daily revision block'), findsOneWidget);
    });

    testWidgets('Telugu: the Telugu answer stays with the cards', (tester) async {
      const te = '100 చ.అ.కి సుమారు 110 చ.అ. టైల్స్ కావాలి (10% వృథా) -- ఇది అంచనా మాత్రమే.';
      final h = harness([d(te, ready: true, action: 'search_products', transactional: true, subject: 'vitrified tiles')],
          const [UniversalMatchResult(dealId: 'te', matches: [a, b])]);
      await h.pump(tester, locale: 'te');
      await h.send(tester, '100 చదరపు అడుగుల విట్రిఫైడ్ టైల్స్ కావాలి');
      expect(cards(), findsNWidgets(2));
      expect(find.textContaining('110 చ.అ.'), findsOneWidget);
    });

    // Android screen sizes (logical px): the board never covers the latest
    // reply or the input, and minimize / restore reflows the conversation.
    for (final size in const [Size(360, 640), Size(360, 760), Size(412, 915)]) {
      testWidgets('layout ${size.width.toInt()}x${size.height.toInt()}: reply + input stay visible; minimize reflows',
          (tester) async {
        final h = harness([
          d('Option guidance: compare warranty and delivery before choosing.', ready: true, action: 'search_products',
              transactional: true, subject: 'refurbished phones'),
        ], const [UniversalMatchResult(dealId: 'ly', matches: [a, b, c])]);
        await h.pump(tester);
        tester.view.physicalSize = size * 3;
        await tester.pumpAndSettle();
        await h.send(tester, 'refurbished phones under 20000');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'no overflow');
        final input = tester.getRect(find.byType(TextField));
        expect(input.bottom, lessThanOrEqualTo(size.height), reason: 'the input stays on screen');
        if (board().evaluate().isNotEmpty) {
          final boardRect = tester.getRect(board());
          expect(boardRect.height, lessThanOrEqualTo(size.height * .45), reason: 'the board never takes the screen');
          expect(input.top - boardRect.bottom, greaterThanOrEqualTo(askodoxConversationMinimum),
              reason: 'the conversation keeps its room between the board and the input');
          final reply = tester.getRect(find.textContaining('compare warranty').last);
          expect(reply.top, greaterThanOrEqualTo(boardRect.bottom - 1), reason: 'the reply is not under the board');
          expect(reply.bottom, lessThanOrEqualTo(input.top + 1), reason: 'the reply is not under the input');
          final chatBefore = input.top - boardRect.bottom;
          await tester.tap(find.byKey(const Key('askodoxResultBoardMinimize')));
          await tester.pumpAndSettle();
          expect(board(), findsNothing);
          expect(pill(), findsOneWidget);
          final chatAfter = tester.getRect(find.byType(TextField)).top - tester.getRect(pill()).bottom;
          expect(chatAfter, greaterThan(chatBefore), reason: 'minimize gives the conversation the room');
          await tester.tap(find.byKey(const Key('askodoxResultPillRestore')));
          await tester.pumpAndSettle();
          expect(board(), findsOneWidget, reason: 'restored');
        } else {
          expect(pill(), findsOneWidget, reason: 'no room for a useful board: its pill, never clipped cards');
        }
      });
    }

    test('pill label is built only from real search facts', () {
      const results = AskodoxChatResults(matches: [a, b, c]);
      expect(askodoxBoardPillLabel(results, subject: 'phones', budget: 20000, lang: 'en'), '3 Results • ₹20k phones');
      expect(askodoxBoardPillLabel(results, lang: 'en'), '3 Results');
      expect(askodoxBoardPillLabel(const AskodoxChatResults(matches: [a]), subject: 'plumber', lang: 'en'),
          '1 Result • plumber');
      expect(askodoxBoardPillLabel(results, subject: 'బీరువా', budget: 150000, lang: 'te'), '3 ఫలితాలు • ₹1.5L బీరువా');
      expect(askodoxWantsSingleResult('ఒక్కటి చాలు'), isTrue);
      expect(askodoxWantsSingleResult('show me options'), isFalse);
      expect(askodoxBestOnly(results).matches.single.id, a.id);
    });
  });

  group('top result workspace (locked layout after 1303)', () {
    const acA = UniversalMatch(id: 'online-0-ac-a', title: 'Voltas 1.5 ton split AC at Store A', source: 'online',
        destinationUrl: 'https://a.example/ac', price: 38990);
    const acB = UniversalMatch(id: 'online-1-ac-b', title: 'Lloyd 1.5 ton split AC at Store B', source: 'online',
        destinationUrl: 'https://b.example/ac', price: 36490);
    const acLocal = UniversalMatch(id: 'external-ac-1', title: 'Sri Sai AC Point', source: 'external',
        segment: 'nearby_external', distanceKm: 1.4, destinationUrl: 'https://maps.google.com/?cid=7');
    const acCheap = UniversalMatch(id: 'online-2-ac-c', title: 'Blue Star 1 ton split AC at Store C', source: 'online',
        destinationUrl: 'https://c.example/ac', price: 29990);
    const acLg = UniversalMatch(id: 'online-3-ac-d', title: 'LG 1 ton split AC at Store D', source: 'online',
        destinationUrl: 'https://d.example/ac', price: 29490);

    Finder cards() => find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxResultCard-'));
    Finder workspaceCards() =>
        find.descendant(of: find.byKey(const Key('askodoxResultContext')), matching: cards());
    Finder resultBlocks() => find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxChatResults-'));

    /// "I want an AC" -> questions (no search) -> enough details -> ONE
    /// search; later requirement changes refresh the SAME workspace.
    _Harness acHarness() => _Harness(
          matches: _FakeMatchRepository([
            const UniversalMatchResult(dealId: 'ac1', matches: [acLocal, acA, acB]),
            const UniversalMatchResult(dealId: 'ac2', matches: [acCheap]),
            const UniversalMatchResult(dealId: 'ac3', matches: [acLg]),
          ]),
          assistant: _Assistant((message) {
            final m = message.toLowerCase();
            Map<String, Object?> ask(String q) => {
                  'reply': q, 'domain': 'PRODUCT', 'transactional': false, 'action': 'ask_details',
                  'confidence': 0.9, 'source': 'universal_ai', 'mode': 'chat', 'entities': {'subject': 'AC'}};
            Map<String, Object?> search(Map<String, Object?> entities) => {
                  'reply': 'Checking split ACs for you.', 'domain': 'PRODUCT', 'transactional': true,
                  'action': 'search_products', 'confidence': 0.95, 'source': 'universal_ai', 'mode': 'commerce',
                  'entities': {'subject': 'split AC', 'location': 'Vijayawada', ...entities}};
            // The shown cards are on screen: the AI answers ABOUT them (it decides, not the word "cheapest").
            if (m.contains('cheapest')) {
              return {
                'reply': 'Of the ACs shown, the Lloyd one has the lowest stated price.', 'domain': 'PRODUCT',
                'transactional': false, 'action': 'answer_about_options', 'confidence': 0.9,
                'source': 'universal_ai', 'mode': 'chat', 'entities': {'subject': 'AC'}};
            }
            if (m.contains('lg')) return search({'budget': '30000', 'brand': 'LG'});
            if (m.contains('30000')) return search({'budget': '30000'});
            if (m.contains('150 sq ft')) return search({'budget': '40000', 'size': '150 sq ft'});
            if (m.contains('budget')) return ask('Got it. How big is the room (sq ft)? Any brand preference?');
            return ask('Sure. What is your budget, and split or window AC?');
          }),
        );

    Future<_Harness> acReady(WidgetTester tester) async {
      final h = acHarness();
      await h.pump(tester);
      await h.send(tester, 'I want an AC');
      expect(h.matches.deals, isEmpty, reason: 'a question, not a paid search');
      expect(find.byKey(const Key('askodoxResultContext')), findsNothing, reason: 'no cards before enough details');
      await h.send(tester, 'Split AC, budget ₹40,000, room 150 sq ft, any brand');
      expect(h.matches.deals, hasLength(1), reason: 'ONE search once enough is known');
      return h;
    }

    testWidgets('top cards remain above the chat; the conversation and the input stay below', (tester) async {
      final h = await acReady(tester);
      final workspace = find.byKey(const Key('askodoxResultContext'));
      expect(workspace, findsOneWidget);
      final question = find.textContaining('What is your budget').last;
      final latest = find.text('Split AC, budget ₹40,000, room 150 sq ft, any brand').last;
      final input = find.byType(TextField).last;
      expect(tester.getRect(workspace).bottom, lessThanOrEqualTo(tester.getRect(question).top),
          reason: 'cards above the conversation');
      expect(tester.getRect(latest).bottom, lessThan(tester.getRect(input).top), reason: 'conversation above the input');
      expect(tester.getRect(workspace).top, lessThan(tester.getRect(question).top));
      expect(h.matches.deals, hasLength(1));
    });

    testWidgets('removed summary / filter UI is not rendered', (tester) async {
      await acReady(tester);
      expect(workspaceCards(), findsNWidgets(3));
      expect(find.textContaining(RegExp(r'^Results( · \d+)?$')), findsNothing, reason: '"Results 3" heading');
      expect(find.byKey(const Key('askodoxResultsSummary')), findsNothing, reason: '"Results 3 | Local 1 | Online 2"');
      expect(find.byKey(const Key('askodoxResultContextToggle')), findsNothing);
      for (final m in ['hidden', 'compact', 'expanded']) {
        expect(find.byKey(ValueKey('askodoxResultsMode-$m')), findsNothing, reason: 'expand / collapse icon $m');
      }
      expect(find.byKey(const Key('askodoxLocalOnlineCompare')), findsNothing, reason: 'Nearby price / Online strip');
      expect(find.textContaining('Online price from'), findsNothing);
      expect(find.textContaining('Nearby price from'), findsNothing);
      for (final chip in ['all', 'local', 'deals', 'online', 'videos']) {
        expect(find.byKey(ValueKey('askodoxCompareTab-$chip')), findsNothing, reason: 'filter chip $chip');
      }
      expect(find.text('View all'), findsNothing);
    });

    testWidgets('cards move up into the freed top space and stay horizontally scrollable', (tester) async {
      await acReady(tester);
      final workspace = tester.getRect(find.byKey(const Key('askodoxResultContext')));
      final firstCard = tester.getRect(workspaceCards().first);
      // Navigator UX: the ONE compact tab row (Result Board | Local | Online |
      // Deals | Reviews | Videos | Minimize) is the only thing above the cards.
      final tabs = tester.getRect(find.byKey(const Key('askodoxResultBoardTabs')));
      expect(tabs.top - workspace.top, lessThanOrEqualTo(2), reason: 'the tab row is the top of the board');
      expect(tabs.height, lessThanOrEqualTo(40), reason: 'ONE compact row, not a header block');
      expect(find.byKey(const Key('askodoxResultBoardTabs')), findsOneWidget, reason: 'exactly one tab row');
      expect(firstCard.top - tabs.bottom, lessThanOrEqualTo(16),
          reason: 'no other header row between the tab row and the cards');
      final rail = find.byKey(const Key('askodoxComparisonRail'));
      expect(tester.widget<SingleChildScrollView>(rail).scrollDirection, Axis.horizontal);
      final before = tester.getTopLeft(workspaceCards().last).dx;
      await tester.drag(rail, const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(workspaceCards().last).dx, lessThan(before), reason: 'the rail scrolls sideways');
    });

    testWidgets('no duplicate result workspace: cards live only in the top workspace, never in the chat',
        (tester) async {
      final h = await acReady(tester);
      expect(find.byKey(const Key('askodoxResultContext')), findsOneWidget);
      expect(resultBlocks(), findsOneWidget);
      expect(workspaceCards(), findsNWidgets(tester.widgetList(cards()).length),
          reason: 'every rendered card is inside the top workspace');
      // A follow-up about the shown cards is answered in the chat, no copy.
      await h.send(tester, 'which one is cheapest?');
      expect(find.byKey(const Key('askodoxResultContext')), findsOneWidget);
      expect(resultBlocks(), findsOneWidget);
      expect(h.matches.deals, hasLength(1), reason: 'follow-ups reuse the current results (no paid search)');
    });

    testWidgets('requirement changes update the SAME workspace; no stale cards remain', (tester) async {
      final h = await acReady(tester);
      expect(find.text('Voltas 1.5 ton split AC at Store A'), findsOneWidget);
      await h.send(tester, 'Change the budget to 30000');
      expect(h.matches.deals, hasLength(2));
      expect(find.byKey(const Key('askodoxResultContext')), findsOneWidget, reason: 'the same single workspace');
      expect(resultBlocks(), findsOneWidget, reason: 'replaced, not added');
      expect(find.text('Blue Star 1 ton split AC at Store C'), findsOneWidget);
      for (final stale in ['Voltas 1.5 ton split AC at Store A', 'Lloyd 1.5 ton split AC at Store B', 'Sri Sai AC Point']) {
        expect(find.text(stale), findsNothing, reason: 'stale card from the previous requirement: $stale');
      }
      await h.send(tester, 'Make it LG brand, same budget 30000');
      expect(h.matches.deals, hasLength(3));
      expect(resultBlocks(), findsOneWidget);
      expect(find.text('LG 1 ton split AC at Store D'), findsOneWidget);
      expect(find.text('Blue Star 1 ton split AC at Store C'), findsNothing);
      expect(workspaceCards(), findsNWidgets(tester.widgetList(cards()).length));
    });
  });

  group('location truth', () {
    testWidgets('a place asked for in chat persists to follow-ups until "near me"', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '91', matches: [_registeredTv]),
          const UniversalMatchResult(dealId: '92', matches: [_registeredTv2]),
          const UniversalMatchResult(dealId: '93', matches: [_registeredTv2]),
        ]),
        assistant: _Assistant((message) {
          final m = message.toLowerCase();
          final subject = m.contains('fridge') ? 'fridge' : (m.contains('chair') ? 'office chair' : 'AC');
          return {'reply': 'Checking real sellers.', 'domain': 'PRODUCT', 'transactional': true,
                  'action': 'search_products', 'confidence': 0.9, 'source': 'universal_ai', 'mode': 'commerce',
                  'entities': {'subject': subject, 'budget': '40000', if (m.contains('guntur')) 'location': 'Guntur'}};
        }),
      );
      await h.pump(tester);
      await h.send(tester, 'show me AC shops in Guntur under 40000');
      expect(h.matches.deals.last.location.label, 'Guntur');
      await h.send(tester, 'show me fridge options under 40000');
      expect(h.matches.deals.last.location.label, 'Guntur', reason: 'requested place persists to a new follow-up');
      expect(h.assistant.requests.last['location'], 'Guntur', reason: 'the AI is told the requested place');
      await h.send(tester, 'show me office chair options near me under 40000');
      expect(h.matches.deals.last.location.label, isNot('Guntur'), reason: '"near me" releases the requested place');
    });
  });

  group('held phone findings (START FIXES)', () {
    BuyerSavedLocation place(String name, double lat, double lng) => BuyerSavedLocation(
        id: name, name: name, address: name, point: GeoPoint(lat, lng), type: SavedLocationType.custom);

    testWidgets('A1: a new active place refreshes the latest near-me results (no stale cards)', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '901', matches: [_localMatch]),
        const UniversalMatchResult(dealId: '902', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
      await container.read(locationControllerProvider.notifier).selectManualLocation(place('Vijayawada', 16.5062, 80.6480));
      await _Harness.settle(tester);
      await h.send(tester, 'I want to buy toor dal 1 kg near me');
      if (h.matches.deals.isEmpty) await h.send(tester, 'show me');
      final searches = h.matches.deals.length;
      expect(searches, greaterThan(0));
      expect(h.matches.deals.last.location.label, isNot('me'), reason: '"near me" is not a place named "me"');
      await container.read(locationControllerProvider.notifier).selectManualLocation(place('Davuluru', 16.2890, 80.7400));
      await _Harness.settle(tester);
      expect(h.matches.deals.length, searches + 1, reason: 'results re-run for the new place');
      expect(h.matches.deals.last.location.label, 'Davuluru');
      expect(find.textContaining('Updated the results for Davuluru'), findsOneWidget);
      // GPS jitter (a few metres) never refreshes.
      await container.read(locationControllerProvider.notifier).selectManualLocation(place('Davuluru', 16.2891, 80.7401));
      await _Harness.settle(tester);
      expect(h.matches.deals.length, searches + 1);
    });

    testWidgets('F + B13: the results workspace shows cards only (no fold / summary controls); distances say straight line', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '903', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I want to buy toor dal 1 kg near me');
      if (h.matches.deals.isEmpty) await h.send(tester, 'show me');
      expect(find.byKey(const Key('askodoxResultContext')), findsOneWidget);
      expect(find.textContaining('straight line'), findsWidgets, reason: 'B13: point-to-point distance is labelled');
      // The fold / compact / expand toggles and the summary line are hidden
      // (after 1303): the cards are always shown in the workspace.
      for (final m in ['hidden', 'compact', 'expanded']) {
        expect(find.byKey(ValueKey('askodoxResultsMode-$m')), findsNothing);
      }
      expect(find.byKey(const Key('askodoxResultsSummary')), findsNothing);
      expect(find.byKey(const Key('askodoxResultContextScroll')), findsOneWidget);
    });

    testWidgets('C18: a sent photo shows as a picture, not just its file name', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository(const []));
      await h.pump(tester);
      h.picker.next = [ChatAttachment(name: 'shoe.png', bytes: _pngBytes, mimeType: 'image/png')];
      await _companionPick(tester, 'photos');
      await _Harness.settle(tester);
      await h.send(tester, 'what is this?');
      expect(find.byKey(const ValueKey('askodoxSentImage-att_1')), findsOneWidget);
    });
  });

  testWidgets('location screen: a searched place is used by the chat (companion ring has no Location)', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository(const []))..withRouter = true;
    await h.pump(tester);
    // APK 1312 (owner decision): Location lives in the header chip only;
    // 2026-11-04: there is no companion ring at all.
    expect(find.byKey(const Key('askodoxCompanionHub')), findsNothing);
    // The header chip opens the same /location screen.
    GoRouter.of(tester.element(find.byType(AskodoxPrimaryHomeScreen))).push('/location');
    await _Harness.settle(tester);
    expect(find.byType(LocationSetupScreen), findsOneWidget, reason: 'the location picker still works');
    await tester.enterText(find.byKey(const Key('askodoxLocationSearch')), 'Benz Circle');
    await tester.tap(find.byKey(const Key('askodoxLocationSearchGo')));
    await _Harness.settle(tester);
    await tester.tap(find.text('Benz Circle, Vijayawada'));
    await _Harness.settle(tester);
    expect(find.byType(LocationSetupScreen), findsNothing, reason: 'choosing returns to the same chat');
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
    expect(container.read(locationControllerProvider).defaultLocation?.name, 'Benz Circle, Vijayawada',
        reason: 'Profile, header and chat read the ONE location state');
  });

  testWidgets('APK 1276: every companion button does its job (camera, photos, video, files, type)', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository(const []));
    await h.pump(tester);
    for (final action in ['camera', 'photos', 'video', 'files']) {
      h.picker.next = const [];
      await _companionPick(tester, action);
      await _Harness.settle(tester);
      expect(h.picker.sources.last, action, reason: '$action opens its own picker');
    }
    await _companionPick(tester, 'chat');
    await _Harness.settle(tester);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode?.hasFocus, isTrue, reason: 'Type puts the cursor in the message box');
  });

  testWidgets('APK 1276: a listing rejected for sign-in says so plainly and offers Sign in', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository(const []));
    h.listings.next = const SellerListingResult(
        success: false, message: 'Sign in required -- no session token was sent');
    await h.pump(tester);
    await h.send(tester, 'I want to sell my 2 bicycles in Vijayawada for 3000');
    expect(find.textContaining('no session token'), findsNothing, reason: 'never the server wording');
    expect(find.textContaining('Sign in to publish your listing'), findsOneWidget);
    expect(find.byKey(const Key('askodoxListingSignIn')), findsOneWidget);
  });

  group('APK 1274: sign-off', () {
    testWidgets('"good night" gets the localized sign-off -- no search, no AI follow-up question', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '990', matches: [_localMatch]),
      ]));
      h.signoffs['te'] = 'శుభరాత్రి! మళ్లీ కలుద్దాం.';
      await h.pump(tester);
      await h.send(tester, 'నాకు ఒక మిక్సర్ గ్రైండర్ కావాలి');
      final before = h.assistant.requests.length;
      final searches = h.matches.deals.length;
      await h.send(tester, 'శుభరాత్రి');
      expect(find.text('శుభరాత్రి! మళ్లీ కలుద్దాం.'), findsOneWidget);
      // Owner 2026-12-11: the AI is asked first; it gave nothing here, so the localized template answered.
      expect(h.assistant.requests.length, before + 1, reason: 'one AI turn (silent), then the template');
      expect(h.matches.deals.length, searches, reason: 'a goodbye never searches');
    });

    testWidgets('no template in that language: the AI writes the sign-off (any language), still no search',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '991', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'thanks, bye');
      // The AI gets the person's own words (no word hint added by the app) and writes the goodbye itself.
      expect(h.assistant.requests.last['message'], 'thanks, bye');
      expect(h.matches.deals, isEmpty);
    });
  });

  group('APK 1273 phone findings: attachment intent, multi-photo, no unsolicited prompts', () {
    Future<void> attach(WidgetTester tester, _Harness h, String action, List<ChatAttachment> files) async {
      h.picker.next = files;
      await _companionPick(tester, action);
      await _Harness.settle(tester);
    }

    testWidgets('a photo sent alone is explained, never turned into a seller/product search', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '980', matches: [_localMatch], nextActions: ['refer_provider']),
      ]));
      await h.pump(tester);
      await attach(tester, h, 'camera', [ChatAttachment(name: 'camera.jpg', bytes: _photoBytes, mimeType: 'image/jpeg')]);
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await _Harness.settle(tester);
      expect(h.attachments.calls, hasLength(1), reason: 'the photo was analysed');
      final message = h.assistant.requests.single['message'] as String;
      expect(message, contains('pressure cooker'), reason: 'vision facts reach the reasoning turn');
      expect(message, contains('Do not list sellers'), reason: 'attachment intent guard');
      expect(h.matches.deals, isEmpty, reason: 'no generic commerce search for a photo sent to be understood');
      expect(find.byKey(const Key('askodoxReferProvider')), findsNothing);
      expect(find.byKey(const Key('askodoxJoinAsProvider')), findsNothing);
    });

    testWidgets('a photo WITH "where can I buy this nearby" still searches', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '981', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await attach(tester, h, 'camera', [ChatAttachment(name: 'camera.jpg', bytes: _photoBytes, mimeType: 'image/jpeg')]);
      await h.send(tester, 'where can I buy this nearby? show me');
      expect(h.matches.deals, hasLength(1), reason: 'the user asked to act');
      expect(h.assistant.requests.first['message'] as String, isNot(contains('Do not list sellers')));
    });

    testWidgets('multi-photo: one failure keeps that photo, the others are analysed and sent', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '982', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await attach(tester, h, 'photos', [
        ChatAttachment(name: 'one.jpg', bytes: _photoBytes, mimeType: 'image/jpeg'),
        ChatAttachment(name: 'two.jpg', bytes: _photoBytes, mimeType: 'image/jpeg'),
        ChatAttachment(name: 'three.jpg', bytes: _photoBytes, mimeType: 'image/jpeg'),
      ]);
      expect(h.picker.sources.last, 'photos');
      expect(find.text('one.jpg'), findsOneWidget);
      expect(find.text('three.jpg'), findsOneWidget, reason: 'every selected photo has a preview');
      h.attachments.failures.add(const ChatAttachmentException('failed', 'bad gateway', statusCode: 502));
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await _Harness.settle(tester);
      expect(h.attachments.calls, hasLength(3), reason: 'each photo analysed; one failure does not stop the rest');
      final message = h.assistant.requests.single['message'] as String;
      expect(message, contains('two.jpg: Shows: pressure cooker'));
      expect(message, contains('three.jpg: Shows: pressure cooker'));
      expect(message, contains('could not be analysed: one.jpg'), reason: 'the failed one is reported honestly');
      expect(find.byKey(const ValueKey('askodoxAttachmentNotice-attach_partial')), findsOneWidget);
      expect(find.byKey(const Key('askodoxAttachmentPreview')), findsOneWidget,
          reason: 'the failed photo stays in the composer for a retry');
    });
  });

  group('attachments reach real multimodal processing (Section 14)', () {
    Future<void> attach(WidgetTester tester, _Harness h, String menuLabel, List<ChatAttachment> files) async {
      h.picker.next = files;
      // Attachments come from the companion's actions (no separate +).
      const telugu = {'కెమెరా': 'camera', 'ఫోటోలు': 'photos', 'వీడియో': 'video', 'ఫైల్స్': 'files'};
      await _companionPick(tester, telugu[menuLabel] ?? menuLabel.toLowerCase());
      await _Harness.settle(tester);
    }

    testWidgets('photo + Telugu question: the actual bytes are analyzed and the facts drive a Telugu reply',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '970', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await attach(tester, h, 'Photos', [ChatAttachment(name: 'IMG_2031.jpg', bytes: _photoBytes, mimeType: 'image/jpeg')]);
      expect(find.byKey(const Key('askodoxAttachmentPreview')), findsOneWidget);
      expect(find.text('IMG_2031.jpg'), findsOneWidget);
      await h.send(tester, 'ఇది ఏమిటి? దగ్గరలో ఎక్కడ దొరుకుతుంది?');

      final call = h.attachments.calls.single;
      expect(call.attachment.bytes, _photoBytes, reason: 'the real image bytes, not a file name');
      expect(call.attachment.mimeType, 'image/jpeg');
      expect(call.userText, 'ఇది ఏమిటి? దగ్గరలో ఎక్కడ దొరుకుతుంది?', reason: 'caption + attachment together');
      expect(call.language, 'te');
      final message = h.assistant.requests.first['message'] as String;
      expect(message, contains('pressure cooker'));
      expect(message, contains('ఇది ఏమిటి?'));
      expect(message, isNot(contains('[Attachment')));
      expect(message, isNot(contains('Please inspect this attachment')));
      expect(h.assistant.requests.first['locale'], 'te', reason: 'the reply follows the conversation language');
      expect(find.textContaining('[Attachment'), findsNothing, reason: 'no placeholder shown as the request');
      expect(find.textContaining('Attachment facts'), findsNothing, reason: 'facts are context, not the user text');
      expect(find.text('IMG_2031.jpg'), findsOneWidget, reason: 'the chat bubble shows the attachment');
      expect(find.byKey(const Key('askodoxAttachmentPreview')), findsNothing);
    });

    testWidgets('an attachment with no words inherits the conversation language and still gets analyzed',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '971', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'నమస్తే, నాకు సహాయం కావాలి');
      await attach(tester, h, 'ఫైల్స్', [ChatAttachment(name: 'cooker.png', bytes: _photoBytes)]);
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await _Harness.settle(tester);
      expect(h.attachments.calls.single.attachment.mimeType, 'image/png', reason: 'MIME from the extension');
      expect(h.attachments.calls.single.language, 'te');
      final message = h.assistant.requests.last['message'] as String;
      expect(message, contains('pressure cooker'));
      expect(h.assistant.requests.last['locale'], 'te');
      expect(find.textContaining('without a question'), findsNothing, reason: 'the hidden ask is never shown');
    });

    testWidgets('Section 15: after Telugu, "yes" / "ok" / "?" keep Telugu (no "telugu lo" needed)', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '975', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'నాకు ఒక మంచి మిక్సర్ గ్రైండర్ కావాలి');
      for (final short in ['yes', 'ok', '?']) {
        await h.send(tester, short);
      }
      final locales = [for (final r in h.assistant.requests) r['locale']];
      expect(locales, everyElement('te'));
      expect(locales.length, greaterThanOrEqualTo(3));
    });

    testWidgets('upload failure keeps the attachment and Retry sends it; nothing is sent meanwhile',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '972', matches: [_localMatch]),
      ]));
      h.attachments.failures
          .add(const ChatAttachmentException('failed', 'bad gateway', statusCode: 502, endpoint: 'unified'));
      await h.pump(tester);
      await attach(tester, h, 'Camera', [ChatAttachment(name: 'camera.jpg', bytes: _photoBytes, mimeType: 'image/jpeg')]);
      await h.send(tester, 'what is this');
      expect(h.assistant.requests, isEmpty, reason: 'no placeholder request after a failed upload');
      expect(find.byKey(const Key('askodoxAttachmentPreview')), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxAttachmentNotice-attach_failed')), findsOneWidget);
      expect(find.textContaining('(failed · HTTP 502 · unified)'), findsOneWidget,
          reason: 'the real status is shown, not only the generic sentence');
      expect(find.textContaining('bad gateway'), findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'help$')), findsWidgets,
          reason: 'the companion shows recovery for the real failure');
      await tester.tap(find.text('Retry'));
      await _Harness.settle(tester);
      expect(h.attachments.calls, hasLength(2));
      expect(h.assistant.requests.single['message'] as String, contains('pressure cooker'));
    });

    testWidgets('unsupported files are refused clearly; unavailable video is never pretended', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '973', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await attach(tester, h, 'Files', [ChatAttachment(name: 'backup.zip', bytes: _photoBytes)]);
      expect(find.byKey(const ValueKey('askodoxAttachmentNotice-attach_unsupported')), findsOneWidget);
      expect(find.byKey(const Key('askodoxAttachmentPreview')), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await _Harness.settle(tester);

      h.attachments.failures.add(const ChatAttachmentException('unavailable', 'video analysis is not available'));
      await attach(tester, h, 'Video', [ChatAttachment(name: 'clip.mp4', bytes: _photoBytes, mimeType: 'video/mp4')]);
      await h.send(tester, 'what happened here');
      expect(find.byKey(const ValueKey('askodoxAttachmentNotice-attach_unavailable')), findsOneWidget);
      expect(h.assistant.requests, isEmpty);
    });

    testWidgets('several attachments are all analyzed and their facts combined; cancel keeps them',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '974', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await attach(tester, h, 'Photos', [
        ChatAttachment(name: 'front.jpg', bytes: _photoBytes, mimeType: 'image/jpeg'),
      ]);
      await attach(tester, h, 'Video', [ChatAttachment(name: 'clip.mp4', bytes: _photoBytes, mimeType: 'video/mp4')]);
      h.attachments.hold = Completer<void>();
      await tester.enterText(find.byType(TextField), 'fix this');
      await tester.pump(); // the round button turns from Talk to Send
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();
      expect(find.byKey(const Key('askodoxAttachmentAnalyzing')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'understanding$')), findsOneWidget,
          reason: 'the companion reads the attachment while it is analyzed');
      await tester.tap(find.byKey(const Key('askodoxCancelAttachment')));
      h.attachments.hold!.complete();
      h.attachments.hold = null;
      await _Harness.settle(tester);
      expect(h.assistant.requests, isEmpty, reason: 'cancelled: nothing sent');
      expect(find.text('front.jpg'), findsOneWidget, reason: 'attachments stay after cancel');

      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await _Harness.settle(tester);
      final message = h.assistant.requests.single['message'] as String;
      expect(message, contains('front.jpg: Shows: pressure cooker'));
      expect(message, contains('clip.mp4: Video shows: a scooter with a flat tyre'));
    });
  });

  testWidgets('English buyer product request shows local match inside chat and Connect keeps contact hidden',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '77', matches: [_localMatch, _videoMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');

    expect(h.matches.deals.single.intent, DealIntent.buy);
    expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget,
        reason: 'results render under the assistant reply, in the chat');
    _expectKind('local');
    // Comparison cards keep the real facts (rating, distance, price); the
    // internal match score stays out of the compact card.
    expect(find.text('82% match'), findsNothing);
    expect(find.text('★ 4.5 (2)'), findsOneWidget);
    _expectKind('videos');
    expect(find.text('Play'), findsOneWidget);
    expect(find.textContaining('app-seller-1'), findsNothing);

    // AI-first: the first card offers a conversation, not a request.
    expect(find.text('Connect'), findsNothing);
    await _tapAsk(tester);
    expect(h.matches.deals, hasLength(1), reason: 'discussing an option never re-runs matching');
    expect(h.assistant.requests.last['message'], contains('Option the user is asking about: Interested match'));
    expect(find.textContaining('Here is what I know about this option'), findsOneWidget);
    expect(find.text('Phone/contact stays hidden until they accept.'), findsOneWidget);

    await _tapText(tester, 'Connect');
    expect(h.matches.accepted, [('77', 'app-seller-1')]);
    expect(h.orders.placed, isEmpty, reason: 'deal matches never become product orders');
    expect(find.text('Request sent'), findsOneWidget);
    expect(find.textContaining('only after they accept'), findsWidgets);
  });

  testWidgets('no local match falls back to online and video results without Send Request',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '78', matches: [_onlineMatch, _videoMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');

    // The "No local match yet -- online options" heading above the cards is
    // hidden in the top workspace; the reply still says it honestly.
    expect(find.text('No local match yet -- online options'), findsNothing);
    expect(find.textContaining('No verified local match yet'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    // Owner 2026-12-15: only the word "Affiliate" on the card, no commission line under it.
    expect(find.byWidgetPredicate((w) => '${w.key}'.contains('askodoxPaidBadge-')), findsOneWidget);
    expect(find.textContaining('may earn a small commission'), findsNothing);
    expect(find.text('Play'), findsOneWidget);
    expect(find.text('Send request'), findsNothing);
    expect(find.text('Connect'), findsNothing);
  });

  testWidgets('service request routes through AI understanding as a service need',
      (tester) async {
    final h = _Harness(
      assistant: _Assistant((message) => {
            'reply': 'I found AC technicians near you.',
            'domain': 'SERVICE',
            'transactional': true,
            'action': 'need_service',
            'confidence': 0.9,
            'source': 'universal_ai',
            'entities': {'service': 'AC repair', 'location': 'Vijayawada'},
          }),
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '90', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'My AC is not cooling, need someone today');

    expect(h.matches.deals.single.intent, DealIntent.needService);
    expect(find.text('I found AC technicians near you.'), findsOneWidget);
    expect(_askButtons(), findsOneWidget);
    expect(find.text('Connect'), findsNothing);
  });

  testWidgets('the server heard Telugu in words no table knows: what is drawn with the answer is Telugu, the next question too', (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '91', matches: [_onlineMatch]),
      ]),
      assistant: _Assistant((message) => {
            'reply': 'Sare, mixer grinder chupistunnanu.', 'domain': 'PRODUCT', 'transactional': true, 'action': 'search_products', 'confidence': 0.9,
            'entities': {'subject': 'mixer grinder'}, 'search_ready': true, 'search_subject': 'mixer grinder', 'source': 'universal_ai', 'reply_language': 'te',
          }),
    );
    await h.pump(tester, locale: 'en');
    await h.send(tester, 'mixxi konali');
    expect(h.assistant.requests.single['locale'], 'en');
    expect(h.assistant.requests.single['capabilities'], isNot(contains('lang_lock')));
    expect(find.text('తెరవండి'), findsWidgets);
    expect(find.text('Open'), findsNothing);
    await h.send(tester, 'ok');
    expect(h.assistant.requests.last['locale'], 'te');
  });

  // Owner rule 2026-10-12 (the UI language never forces the reply) + his phone test 2026-12-15: a Telugu app with an
  // English question showed an English reply inside Telugu headings and buttons.
  testWidgets('a Telugu app + an English question: the answer and everything drawn with it are English', (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '93', matches: [_onlineMatch]),
      ]),
    );
    await h.pump(tester, locale: 'te');
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');

    expect(h.assistant.requests.single['locale'], 'en');
    expect(find.textContaining('No verified local match yet'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('తెరవండి'), findsNothing);
  });

  group('conversation language (Section 2)', () {
    testWidgets('Automatic: asked in Telugu -> Telugu replies, headings and actions through results and short follow-ups',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '91', matches: [_onlineMatch]),
          const UniversalMatchResult(dealId: '92', matches: [_onlineMatch]),
        ]),
      );
      await h.pump(tester); // no Preferred Language chosen = Automatic
      await h.send(tester, 'నాకు Vijayawada లో mixer grinder కావాలి, చూపించండి');
      expect(h.assistant.requests.last['locale'], 'te');
      expect(find.text('దగ్గర దొరకలేదు -- ఆన్‌లైన్ ఎంపికలు'), findsWidgets);
      expect(find.text('తెరవండి'), findsWidgets);
      expect(find.text('Open'), findsNothing);

      // Short Latin follow-ups (brand/size/"show me") never flip to English.
      await h.send(tester, '750 watt show me');
      expect(h.assistant.requests.last['locale'], 'te');
      expect(find.text('Online options'), findsNothing);
      expect(find.text('No local match yet -- online options'), findsNothing);
    });

    testWidgets('a real English sentence (or "reply in English") switches; Preferred Language always wins',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '1', matches: [_onlineMatch]),
          const UniversalMatchResult(dealId: '2', matches: [_onlineMatch]),
        ]),
      );
      await h.pump(tester);
      await h.send(tester, 'నాకు mixer grinder కావాలి చూపించండి');
      expect(h.assistant.requests.last['locale'], 'te');
      await h.send(tester, 'please show me the cheapest mixer grinder options now');
      expect(h.assistant.requests.last['locale'], 'en');
    });

    testWidgets('owner rule 2026-10-12: the UI language never forces the reply -- Telugu words get a Telugu reply',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '1', matches: [_onlineMatch]),
        ]),
      );
      await h.pump(tester, locale: 'en');
      await h.send(tester, 'నాకు mixer grinder కావాలి చూపించండి');
      expect(h.assistant.requests.last['locale'], 'te');
      expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget, reason: 'results still shown');
    });

    testWidgets('Hindi conversation: Hindi locale for the AI + Hindi result labels (not Telugu-only logic)',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '1', matches: [_onlineMatch]),
        ]),
      );
      await h.pump(tester);
      await h.send(tester, 'मुझे विजयवाड़ा में मिक्सर ग्राइंडर चाहिए, दिखाओ');
      expect(h.assistant.requests.last['locale'], 'hi');
      expect(find.text('खोलें'), findsWidgets);
      expect(find.textContaining('ऑनलाइन विकल्प'), findsWidgets);
    });
  });

  testWidgets('follow-up refinement replaces the earlier results (one workspace) and sends conversation history',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '1', matches: [_onlineMatch]),
        const UniversalMatchResult(dealId: '2', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');
    await h.send(tester, 'I want to buy a 750 watt mixer grinder in Vijayawada');

    expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsNothing,
        reason: 'the earlier search is replaced, never left as a stale copy');
    expect(find.byKey(const ValueKey('askodoxChatResults-3')), findsOneWidget);
    final history = h.assistant.requests.last['history'] as List;
    expect(history, hasLength(2));
    expect((history.first as Map)['text'], contains('mixer grinder'));
    expect(h.matches.deals.last.subject, contains('mixer grinder'));
  });

  testWidgets('matching failure shows honest retry state, then recovers', (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        StateError('Unable to load matches.'),
        const UniversalMatchResult(dealId: '55', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');

    expect(find.byKey(const Key('askodoxResultsFailed')), findsOneWidget);
    expect(find.textContaining('tap Retry below'), findsOneWidget);
    // No placeholder links while matching is down -- just an honest retry.
    expect(find.text('Open'), findsNothing);
    expect(find.textContaining('Search online'), findsNothing);
    expect(find.text('Connect'), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('askodoxResultsRetry')));
    await tester.tap(find.byKey(const Key('askodoxResultsRetry')));
    await _Harness.settle(tester);

    expect(find.byKey(const Key('askodoxResultsFailed')), findsNothing);
    expect(_askButtons(), findsOneWidget);
  });

  testWidgets('guest browses real listings; "contact the seller" asks for sign-in instead of a raw error',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([StateError('Sign in required -- no session token was sent')]),
      products: [
        {'id': '42', 'title': 'Mixer grinder — 750W', 'subtitle': '₹3,200 • Vijayawada', 'price': 3200, 'provider_id': ''},
      ],
    )..signedIn = false;
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');

    expect(find.text('₹3200'), findsOneWidget, reason: 'browsing never needs sign-in');
    await h.send(tester, 'Please contact the seller');
    expect(h.orders.placed, isEmpty);
    expect(find.textContaining('Sign in with your phone number to send this request'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxSignInToAct')), findsOneWidget);
    expect(find.textContaining('no session token'), findsNothing, reason: 'raw server errors are never shown');
  });

  testWidgets('signed-in "contact the seller" / "I want this" runs the same Send request action',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([StateError('Sign in required -- no session token was sent')]),
      products: [
        {'id': '42', 'title': 'Mixer grinder — 750W', 'subtitle': '₹3,200 • Vijayawada', 'price': 3200, 'provider_id': ''},
      ],
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');
    await h.send(tester, 'Please contact the seller');

    expect(h.orders.placed, ['42']);
    expect(h.matches.accepted, isEmpty);
    expect(find.textContaining('Request sent to "Mixer grinder — 750W"'), findsOneWidget);
  });

  testWidgets('AI clarifies ANY ambiguous category once, then searches the chosen thing with its category',
      (tester) async {
    final h = _Harness(
      assistant: _Assistant((message) => message.contains('amplifier')
          ? {
              'reply': 'Do you mean a guitar amplifier or a car audio amplifier?',
              'domain': 'PRODUCT',
              'transactional': true,
              'action': 'clarify_need',
              'confidence': 0.8,
              'source': 'universal_ai',
              // The AI wants results as soon as the kind is known ("show me" is its call, not the word).
              'search_ready': true,
              'entities': {
                'subject': 'amplifier',
                'category': 'audio equipment',
                'clarify_options': ['guitar amplifier', 'car audio amplifier'],
              },
            }
          : null),
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '71', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I need an amplifier, show me');
    expect(h.matches.deals, isEmpty, reason: 'no guessed search before the one question');
    expect(find.textContaining('guitar amplifier or a car audio amplifier'), findsWidgets);

    await h.send(tester, '2');
    expect(h.matches.deals, hasLength(1));
    expect(h.matches.deals.single.subject!.toLowerCase(), contains('car audio amplifier'));
    expect(h.matches.deals.single.dynamicFields['aiCategory'], 'audio equipment',
        reason: 'the AI category travels with the requirement (and into the Admin trace slots)');
  });

  testWidgets('native speech word events reach the friend (lip-sync hook)', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
    await h.pump(tester);
    final element = tester.element(find.byType(AskodoxPrimaryHomeScreen));
    final voice = ProviderScope.containerOf(element).read(askodoxCompanionVoiceProvider)..speechBegin('hello world');
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'com.askodox.app/device',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('speechRange', {'start': 6, 'end': 11})),
      (_) {},
    );
    expect(voice.currentCharIndex(), 6);
    voice.speechEnd();
  });

  testWidgets('car: a short brand reply replaces the old brand in the searched subject (no fixed brand list)',
      (tester) async {
    final h = _Harness(
      // The AI names the first brand (it knows every maker); the later
      // "Tata" reply works even with the AI unavailable.
      assistant: _Assistant((message) => message.contains('Maruti')
          ? {
              'reply': 'Looking for Maruti cars under 10 lakh.',
              'domain': 'PRODUCT',
              'transactional': true,
              'action': 'buy_product',
              'confidence': 0.9,
              'source': 'universal_ai',
              'entities': {'subject': 'Maruti car', 'brand': 'Maruti', 'budget': 1000000, 'location': 'Vijayawada'},
            }
          : null),
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '1', matches: [_localMatch]),
        const UniversalMatchResult(dealId: '2', matches: [_localMatch]),
        const UniversalMatchResult(dealId: '3', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a Maruti car under 10 lakh in Vijayawada, show me');
    await h.send(tester, 'Tata');
    await h.send(tester, 'show me');

    final searched = h.matches.deals.last.subject ?? '';
    expect(searched.toLowerCase(), contains('tata'));
    expect(searched.toLowerCase(), isNot(contains('maruti')), reason: 'the old brand never drifts back');
    expect(h.matches.deals.last.dynamicFields['brand'], 'Tata');
  });

  Future<_Harness> advisorHarness(WidgetTester tester) async {
    const shoe = UniversalMatch(id: 'online-0-shoe', title: 'Cushioned running shoes at Store A', source: 'online',
        destinationUrl: 'https://a.example/shoes');
    final h = _Harness(
      assistant: _Assistant((message) => message.toLowerCase().contains('shoes')
          ? {
              'reply': 'Sure. Any brand you prefer?',
              'domain': 'PRODUCT',
              'transactional': true,
              'action': 'buy_product',
              'confidence': 0.9,
              'source': 'universal_ai',
              'entities': {'subject': 'running shoes', 'location': 'Vijayawada'},
            }
          : null),
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '1', matches: [shoe], advisor: AskodoxAdvisorView(
            ready: false, field: 'budget', required: true, question: 'What budget do you have in mind?',
            guidance: ['For running, a light shoe with good cushioning and a snug fit matters most.'])),
        const UniversalMatchResult(dealId: '2', matches: [shoe], advisor: AskodoxAdvisorView(ready: true)),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I need running shoes in Vijayawada');
    // The AI asked about the brand; "any" settles the BRAND only and the
    // still-missing size is asked next (never filled with "any").
    await h.send(tester, 'any');
    expect(h.matches.deals, isEmpty, reason: '"any" brand never jumps straight to results');
    expect(find.text('What size do you need?'), findsOneWidget);
    await h.send(tester, '9');
    expect(h.matches.deals.last.dynamicFields['no_preference'], ['brand']);
    expect(h.matches.deals.last.size, '9');
    // The advisor held the first results: guidance + the budget question,
    // no cards yet.
    expect(find.textContaining('What budget do you have in mind?'), findsWidgets);
    expect(find.textContaining('light shoe with good cushioning'), findsWidgets);
    expect(find.textContaining('Cushioned running shoes at Store A'), findsNothing,
        reason: 'no final recommendations before the decision-changing budget');
    return h;
  }

  testWidgets('Universal Advisor: budget is asked BEFORE final results, then the answer brings them', (tester) async {
    final h = await advisorHarness(tester);
    await h.send(tester, '2000');
    expect(find.textContaining('Cushioned running shoes at Store A'), findsWidgets);
    final searched = h.matches.deals.last;
    expect(h.matches.deals, hasLength(2));
    expect(searched.dynamicFields['no_preference'], ['brand'], reason: 'brand stays "any"; budget now known');
    expect(searched.dynamicFields['advisor_asked'], contains('budget'));
    expect(searched.dynamicFields['budget_max'] ?? searched.price, isNotNull, reason: 'the budget answer is applied');
    expect('${searched.size}', isNot('2000'), reason: 'the amount is never written into another slot');
  });

  testWidgets('Universal Advisor: "any" to the budget question settles the budget only, then results show',
      (tester) async {
    final h = await advisorHarness(tester);
    await h.send(tester, 'any');
    expect(find.textContaining('Cushioned running shoes at Store A'), findsWidgets);
    final searched = h.matches.deals.last;
    expect(searched.dynamicFields['no_preference'], containsAll(['brand', 'budget']));
    expect(searched.dynamicFields['usage'], isNull, reason: 'other fields keep their own state');
    expect(searched.size, isNot('any'));
  });

  testWidgets('several options = ONE compact horizontal rail; referral is a small chip; the friend says what it found',
      (tester) async {
    const a = UniversalMatch(id: 'online-0-a', title: 'Mixer grinder 750W at Store A', source: 'online',
        subtitle: '369 latest offers on mixer grinders in Vijayawada 2026 with free delivery and a very long snippet',
        destinationUrl: 'https://a.example/mixer', price: 3200, priceVerified: false);
    const b = UniversalMatch(id: 'online-1-b', title: 'Mixer grinder at Store B', source: 'online',
        destinationUrl: 'https://b.example/mixer');
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '', matches: [a, b], nextActions: ['refer_provider', 'find_more']),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');

    expect(find.byKey(const Key('askodoxComparisonRail')), findsOneWidget);
    final card = tester.getSize(find.byKey(const ValueKey('askodoxResultCard-online-online-0-a')));
    expect(card.width, lessThanOrEqualTo(282), reason: 'compact fixed-width card (272 + gap)');
    expect(find.text('Page mentions ₹3200'), findsOneWidget, reason: 'unverified price is labelled');
    // APK 1273: no unsolicited referral/join prompt on a plain buy request
    // (referral lives in Profile -> Refer & Earn).
    expect(find.text('Know someone? Refer'), findsNothing);
    expect(find.byKey(const Key('askodoxJoinAsProvider')), findsNothing);
    expect(find.text('Found 2 options — pick one to continue'), findsOneWidget);
  });

  testWidgets('results stay ABOVE; the conversation about them continues BELOW; input stays at the bottom',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '5', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');
    await _tapAsk(tester);
    await h.send(tester, 'is it available today?');

    final results = find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxChatResults-'));
    expect(results, findsOneWidget, reason: 'the selected result is not re-pinned elsewhere');
    final resultsTop = tester.getTopLeft(results).dy;
    final laterQuestion = tester.getTopLeft(find.text('is it available today?')).dy;
    final composer = tester.getTopLeft(find.byType(TextField)).dy;
    expect(laterQuestion, greaterThan(resultsTop), reason: 'conversation continues below the results');
    expect(composer, greaterThan(laterQuestion), reason: 'the input stays at the bottom');
  });

  testWidgets('APK 1316: after a listing is posted, "yes", a phone number or a place never post it again',
      (tester) async {
    final h = _Harness(matches: _FakeMatchRepository(const []));
    await h.pump(tester);
    await h.send(tester, 'I want to sell my 2 bicycles in Vijayawada for 3000');
    expect(h.listings.listed, hasLength(1));
    for (final reply in ['yes', '9876543210', 'Vijayawada', 'సరే']) {
      await h.send(tester, reply);
    }
    expect(h.listings.listed, hasLength(1), reason: 'ordinary replies are not new listings');
  });

  testWidgets('role follows activity: buyer then seller is announced and seller never runs a buyer search',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '5', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');
    expect(find.byKey(const Key('askodoxRoleNotice')), findsNothing);

    await h.send(tester, 'I want to sell my 2 bicycles in Vijayawada for 3000');

    expect(find.text('Active role changed: Buyer → Seller'), findsOneWidget);
    expect(h.listings.listed.single.intent, DealIntent.sell);
    expect(h.matches.deals, hasLength(1), reason: 'the sell turn must not run a buyer match');
  });

  testWidgets('live REST home never shows fake demo Nearby profiles', (tester) async {
    final live = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
    await live.pump(tester);
    expect(find.text('Demo local profiles'), findsNothing);
    expect(find.text('Sri Mobiles'), findsNothing);
  });

  testWidgets('mock sandbox home still shows labelled demo profiles', (tester) async {
    final sandbox = _Harness(
      matches: _FakeMatchRepository([StateError('unused')]),
      backend: BackendProvider.mock,
    );
    await sandbox.pump(tester);
    expect(find.text('Demo local profiles'), findsOneWidget);
  });

  // ------------------------------------------------ PR #88 acceptance --

  testWidgets('Chicken end-to-end: curry cut → 1 kg → skinless → fresh → delivery stays in the buying flow and matches once',
      (tester) async {
    final h = _Harness(
      assistant: _Assistant((message) {
        if (message.contains('chicken')) return null; // AI unavailable for the opener
        return {
          'reply': 'Noted.',
          'domain': 'PRODUCT',
          'transactional': false,
          'action': 'general_chat',
          'confidence': 0.4,
          'source': 'universal_ai',
          'entities': {'subject': message},
        };
      }),
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '301', matches: [_localMatch, _onlineMatch, _videoMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy chicken in Vijayawada');
    expect(find.text('How much chicken do you need?'), findsOneWidget);

    for (final answer in ['curry cut', '1 kg', 'skinless', 'fresh']) {
      await h.send(tester, answer);
      expect(h.matches.deals, isEmpty, reason: 'no matching before details are complete ($answer)');
    }
    await h.send(tester, 'delivery');

    expect(h.matches.deals, hasLength(1));
    final deal = h.matches.deals.single;
    expect(deal.intent, DealIntent.buy);
    expect(deal.subject, 'chicken');
    expect(deal.quantity, 1);
    expect(deal.unit, 'kg');
    expect(deal.dynamicFields['cut'], 'curry cut');
    expect(deal.dynamicFields['chickenPreference'], 'skinless');
    expect(deal.fulfilment, 'delivery');
    _expectKind('local');
    _expectKind('online');
    _expectKind('videos');
    expect(find.byKey(const ValueKey('askodoxChatResults-11')), findsOneWidget,
        reason: 'results sit under the last assistant reply in the same chat');
  });

  testWidgets('Chicken short answers survive an AI rewrite that looks like a new retail request',
      (tester) async {
    final h = _Harness(
      assistant: _Assistant((message) => message.contains('chicken')
          ? null
          : {
              'reply': 'Got it.',
              'domain': 'PRODUCT',
              'transactional': true,
              'action': 'buy',
              'confidence': 0.8,
              'source': 'universal_ai',
              'entities': {'subject': message},
            }),
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '302', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy chicken in Vijayawada');
    for (final answer in ['1 kg', 'curry cut', 'skinless', 'fresh', 'delivery']) {
      await h.send(tester, answer);
    }

    expect(h.matches.deals, hasLength(1));
    expect(h.matches.deals.single.subject, 'chicken');
    expect(h.matches.deals.single.dynamicFields['cut'], 'curry cut');
  });

  testWidgets('43-inch TV: no repeated size question, local + online + video results, refinement keeps context',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '401', matches: [_localMatch, _onlineMatch, _videoMatch]),
        const UniversalMatchResult(dealId: '402', matches: [_onlineMatch]),
      ]),
      assistant: _Assistant((message) => message.startsWith('Samsung')
          ? {
              'reply': 'Here are Samsung 43 inch TVs under ₹30,000.',
              'domain': 'PRODUCT',
              'transactional': true,
              'action': 'buy',
              'confidence': 0.9,
              'source': 'universal_ai',
              'entities': {'subject': 'Samsung 43 inch TV', 'location': 'Vijayawada', 'price': 30000},
            }
          : null),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a 43 inch TV in Vijayawada');

    expect(find.text('What TV screen size do you prefer?'), findsNothing);
    expect(h.matches.deals.single.size, '43 inch');
    _expectKind('local');
    // Owner 2026-12-15: only the word "Affiliate" on the card, no commission line under it.
    expect(find.byWidgetPredicate((w) => '${w.key}'.contains('askodoxPaidBadge-')), findsOneWidget);
    expect(find.textContaining('may earn a small commission'), findsNothing);
    expect(find.text('Play'), findsOneWidget);

    await h.send(tester, 'Samsung under 30000');

    expect(h.matches.deals, hasLength(2));
    expect(h.matches.deals.last.subject, contains('43 inch'));
    expect((h.assistant.requests.last['history'] as List).first['text'],
        contains('43 inch TV'));
    expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsNothing,
        reason: 'the refined search replaces the first results in the ONE workspace');
    expect(find.byKey(const ValueKey('askodoxChatResults-3')), findsOneWidget);
  });

  testWidgets('unfinished buyer deal: a sell request still switches role; an aside keeps the deal to resume',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '501', matches: [_localMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy chicken in Vijayawada');
    await h.send(tester, 'what is the weather today?');
    expect(find.byKey(const Key('askodoxRoleNotice')), findsNothing);
    await h.send(tester, 'curry cut');
    expect(find.text('How much chicken do you need?'), findsNWidgets(2),
        reason: 'the aside did not drop the chicken deal; the next question is still pending');

    await h.send(tester, 'I want to sell my 2 bicycles in Vijayawada for 3000');
    expect(find.text('Active role changed: Buyer → Seller'), findsOneWidget);
    expect(h.listings.listed.single.intent, DealIntent.sell);
    expect(h.matches.deals, isEmpty);
  });

  testWidgets('Build 1236: completed chicken deal never ends without result cards',
      (tester) async {
    Future<void> runChicken(_Harness h) async {
      await h.pump(tester);
      await h.send(tester, 'I want to buy chicken in Vijayawada');
      for (final answer in ['curry cut', '1 kg', 'skinless', 'fresh', 'delivery']) {
        await h.send(tester, answer);
      }
    }

    // Backend 422 with nothing missing (request could not be published):
    // honest failure + retry, never placeholder cards.
    final rejected = _Harness(matches: _FakeMatchRepository([
      const DealNeedsDetailsException(domain: 'commerce', action: 'buy', missingFields: []),
    ]));
    await runChicken(rejected);
    expect(rejected.matches.deals, hasLength(1));
    expect(find.byKey(const Key('askodoxResultsFailed')), findsOneWidget);
    expect(find.textContaining('Search online'), findsNothing);

    // Backend 200 but zero rows from every source: said plainly.
    final empty = _Harness(matches: _FakeMatchRepository([
      const UniversalMatchResult(dealId: '777', matches: [], sourceStatus: {
        'askodox': 'no_results', 'nearby': 'no_results', 'online': 'unavailable', 'videos': 'unavailable',
      }),
    ]));
    await runChicken(empty);
    expect(find.byKey(const Key('askodoxResultsNone')), findsOneWidget);
    expect(find.textContaining('Not available right now: online stores, videos'), findsOneWidget);
    expect(find.textContaining('reviews on YouTube'), findsNothing);
  });

  testWidgets('43-inch TV: registered, used, deals, nearby shops, online and videos all appear in one chat',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '600', matches: [
          UniversalMatch(id: '12', title: 'Sony 43 inch TV', source: 'local', segment: 'registered', price: 28000),
          UniversalMatch(id: '13', title: '43 inch TV, 2 years used', source: 'local', segment: 'used', price: 14000),
          UniversalMatch(id: '14', title: '43 inch TV open box', source: 'local', segment: 'surplus', price: 22000),
          UniversalMatch(id: '15', title: 'LG 43 inch TV (one-time seller)', source: 'local', segment: 'individual', price: 26500),
          UniversalMatch(id: 'external-p1', title: 'Sri Electronics', source: 'external', segment: 'nearby_external',
              distanceKm: 1.2, destinationUrl: 'https://maps.google.com/?cid=1'),
          UniversalMatch(id: 'deals-0-shop', title: '43 inch TV festival offers', source: 'online', segment: 'deals',
              destinationUrl: 'https://shop.example/tv'),
          UniversalMatch(id: 'online-0-partner', title: 'TV at Partner', source: 'online', affiliate: true,
              disclosure: 'Affiliate link', destinationUrl: 'https://partner.example/tv'),
          UniversalMatch(id: 'video-0-youtube.com', title: '43 inch TV comparison', source: 'video',
              destinationUrl: 'https://youtube.com/watch?v=x'),
        ]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a 43 inch TV in Vijayawada');

    for (final heading in [
      'local', 'used', 'surplus', 'deals', 'online', 'videos',
    ]) {
      _expectKind(heading);
    }
    // Owner 2026-12-15: only the word "Affiliate" on the card, no commission line under it.
    expect(find.byWidgetPredicate((w) => '${w.key}'.contains('askodoxPaidBadge-')), findsOneWidget);
    expect(find.textContaining('may earn a small commission'), findsNothing);
    // AI-first: no request buttons on first results.
    expect(find.text('Send request'), findsNothing);
    // No category chips / "View all" tiles in the top workspace: every card
    // is in the ONE horizontal rail.
    expect(find.byKey(const ValueKey('askodoxCompareTab-all')), findsNothing);
    expect(find.byKey(const ValueKey('askodoxViewAll-local')), findsNothing);
    // Tester 2026-12-11: only ASKODOX's own four listings keep the card's chat button (talking first opens their
    // request); outside cards (nearby shop, deals, shop link, video) ask from ⓘ details instead.
    expect(_askButtons(), findsNWidgets(4));
    expect(find.byKey(const ValueKey('askodoxAsk-external-p1')), findsNothing);
    // Nearby shop not on ASKODOX: open its real map page / ask ASKODOX,
    // never a request to a seller who is not on ASKODOX.
    expect(find.byKey(const ValueKey('askodoxOpen-external-p1')), findsOneWidget);

    // A comparison question stays in the conversation (no new search) ...
    await h.send(tester, 'Which one is better, new or used?');
    expect(h.matches.deals, hasLength(1));
    // Owner 2026-12-11: the options on screen travel as facts (searched_for), the AI decides what to do with them.
    expect(h.assistant.requests.last['message'], 'Which one is better, new or used?');
    final shown = h.assistant.requests.last['searched_for'] as Map;
    expect([for (final o in shown['options'] as List) (o as Map)['title']], contains('43 inch TV, 2 years used'));
  });

  testWidgets('support is not pushed in normal chat; offered after the AI tried, and at once for payment problems',
      (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
    await h.pump(tester);
    await h.send(tester, 'hello there');
    await h.send(tester, 'The app is not working when I upload a photo');
    expect(find.text('Still not solved? Send it to the ASKODOX team'), findsNothing,
        reason: 'ASKODOX AI answers first');

    await h.send(tester, 'Still not working');
    expect(find.text('Still not solved? Send it to the ASKODOX team'), findsOneWidget);
    expect(h.assistant.requests.last['message'], contains('ASKODOX app help'),
        reason: 'the AI tries again with what it knows about the app');

    await tester.ensureVisible(find.byKey(const Key('askodoxSupportChat')));
    await tester.tap(find.byKey(const Key('askodoxSupportChat')));
    await _Harness.settle(tester);

    final escalation = h.support.escalations.single;
    expect(escalation['issue'], 'Still not working');
    expect(escalation['critical'], isFalse);
    final conversation = escalation['conversation']! as List;
    expect(conversation.first, {'role': 'user', 'text': 'hello there'});
    expect(conversation.length, 6, reason: 'the whole conversation travels with the case');
    expect((escalation['actionsTried']! as List), isNotEmpty);
    expect(escalation['activeRole'], 'Buyer');
    expect(find.byKey(const Key('askodoxSupportCaseCreated')), findsOneWidget);
    expect(find.text('WhatsApp Support'), findsNothing, reason: 'no live chat with staff (owner 2026-11-15)');
    expect(find.text('Call Support'), findsNothing);

    // Customer Care's reply comes back into the same conversation.
    await tester.ensureVisible(find.byKey(const Key('askodoxSupportCheckReply')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxSupportCheckReply')));
    await _Harness.settle(tester);
    expect(find.text('Support resolved it: Engineer reset your account'), findsOneWidget);
  });

  testWidgets('"I want to talk to Customer Care": the AI answers from app knowledge first, then the team ticket',
      (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
    await h.pump(tester);
    await h.send(tester, 'I want to talk to Customer Care');
    expect(find.text('Still not solved? Send it to the ASKODOX team'), findsNothing, reason: 'never straight to staff');
    expect(h.assistant.requests.last['message'], contains('ASKODOX app help'));
    expect(h.matches.deals, isEmpty, reason: 'no search for a Customer Care question');
    await h.send(tester, 'Payment sound is still not coming, not solved');
    expect(find.text('Still not solved? Send it to the ASKODOX team'), findsOneWidget);
    expect(find.byKey(const Key('askodoxSupportChat')), findsOneWidget);
  });

  testWidgets('critical payment issue gets support immediately', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
    await h.pump(tester);
    await h.send(tester, 'Money deducted but order not confirmed');
    expect(find.text('Still not solved? Send it to the ASKODOX team'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxSupportChat')));
    await tester.tap(find.byKey(const Key('askodoxSupportChat')));
    await _Harness.settle(tester);
    expect(h.support.escalations.single['category'], 'PAYMENT');
    expect(h.support.escalations.single['critical'], isTrue);
  });

  testWidgets('ambiguous high-impact role switch asks first; stored roles stay', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
    await h.pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
    await h.send(tester, 'Can I sell things on ASKODOX?');

    expect(find.text('Switch to Seller mode?'), findsOneWidget);
    expect(container.read(askodoxRoleProvider).active, AskodoxUserRole.buyer);
    await _tapText(tester, 'Switch');
    expect(container.read(askodoxRoleProvider).active, AskodoxUserRole.seller);
    expect(container.read(askodoxRoleProvider).owned, {AskodoxUserRole.buyer});
    expect(find.text('Active role changed: Buyer → Seller'), findsOneWidget);

    await h.send(tester, 'I repair ACs in Vijayawada');
    expect(container.read(askodoxRoleProvider).active, AskodoxUserRole.serviceProvider);
    expect(find.text('Active role changed: Seller → Service Provider'), findsOneWidget);
  });

  testWidgets('History: New ask starts clean and reopening restores the exact conversation',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '901', matches: [_localMatch, _videoMatch]),
      ]),
    );
    await h.pump(tester);
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');
    await _tapAsk(tester);
    await _tapText(tester, 'Connect');
    expect(find.text('Request sent'), findsOneWidget);

    final saved = container.read(askodoxConversationArchiveProvider);
    expect(saved, hasLength(1));
    expect(saved.single.status, AskodoxConversationStatus.completed);
    expect(saved.single.title, 'I want to buy a mixer grinder in Vijayawada');

    container.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.newConversation();
    await _Harness.settle(tester);
    expect(find.text('I want to buy a mixer grinder in Vijayawada'), findsNothing);
    expect(container.read(universalDealControllerProvider).deal, isNull);

    container.read(askodoxChatRequestProvider.notifier).state =
        AskodoxChatRequest.restore(saved.single.id);
    await _Harness.settle(tester);

    expect(find.text('I want to buy a mixer grinder in Vijayawada'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget);
    expect(find.text('Request sent'), findsOneWidget, reason: 'deal state restored');
    _expectKind('videos');
    expect(container.read(universalDealControllerProvider).deal?.subject, contains('mixer grinder'));
    expect(h.matches.deals, hasLength(1), reason: 'restoring never re-runs matching');
  });

  group('fresh Main Chat on every app launch (History keeps everything)', () {
    const ask = 'I want to buy a mixer grinder in Vijayawada';

    Future<(_Harness, ProviderContainer)> converse(WidgetTester tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '901', matches: [_localMatch, _videoMatch]),
        ]),
      );
      await h.pump(tester);
      await h.send(tester, ask);
      await _tapAsk(tester);
      await _tapText(tester, 'Connect');
      expect(find.text('Request sent'), findsOneWidget);
      return (h, ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen))));
    }

    ProviderContainer scope(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));

    testWidgets('reopening the app shows a new ask; the old chat stays in History and restores exactly',
        (tester) async {
      final (h, _) = await converse(tester);
      await h.relaunch(tester);
      final c = scope(tester);

      expect(find.text(ask), findsNothing, reason: 'Main Chat starts as a new, clean ask');
      expect(find.text('Request sent'), findsNothing);
      expect(c.read(universalDealControllerProvider).deal, isNull, reason: 'temporary deal context reset');
      final saved = c.read(askodoxConversationArchiveProvider);
      expect(saved, hasLength(1), reason: 'the previous conversation is kept, not deleted');
      expect(saved.single.title, ask);

      c.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.restore(saved.single.id);
      await _Harness.settle(tester);
      expect(find.text(ask), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget);
      expect(find.text('Request sent'), findsOneWidget, reason: 'selected option + request state restored');
      _expectKind('videos');
      expect(c.read(universalDealControllerProvider).deal?.subject, contains('mixer grinder'));
      expect(h.matches.deals, hasLength(1), reason: 'History restore never re-runs matching');
    });

    testWidgets('same-session navigation keeps the active chat', (tester) async {
      final (h, _) = await converse(tester);
      await h.navigateAway(tester);
      expect(find.text('Explore screen'), findsOneWidget);
      await h.navigateBack(tester);
      expect(find.text(ask), findsOneWidget, reason: 'not a new launch: chat preserved');
      expect(find.text('Request sent'), findsOneWidget);
      expect(scope(tester).read(askodoxConversationArchiveProvider), hasLength(1));
    });

    testWidgets('New ask after a relaunch starts clean and both conversations coexist', (tester) async {
      final (h, _) = await converse(tester);
      await h.relaunch(tester);
      await h.send(tester, 'I need a plumber in Guntur');
      final c = scope(tester);
      expect(find.text('I need a plumber in Guntur'), findsOneWidget);
      c.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.newConversation();
      await _Harness.settle(tester);
      expect(find.text('I need a plumber in Guntur'), findsNothing);
      expect(c.read(askodoxConversationArchiveProvider).map((x) => x.title),
          containsAll([ask, 'I need a plumber in Guntur']));
    });

    // Tester 2026-12-16 pressed + four times: the new chat was open but nothing on the screen said so.
    testWidgets('+ always says what it did: a new chat opened, or this one is already new', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      final c = scope(tester);
      final cue = find.byKey(const Key('askodoxNewChatCue'));
      Future<void> plus() async {
        c.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.newConversation();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      expect(cue, findsNothing);
      await plus();
      expect(cue, findsOneWidget);
      expect(find.textContaining('already a new chat'), findsOneWidget);
      await plus();
      expect(cue, findsOneWidget, reason: 'every tap answers, never two lines');
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(cue, findsNothing, reason: 'it will go by itself');

      await h.send(tester, 'I need a plumber in Guntur');
      await plus();
      expect(find.textContaining('New chat opened'), findsOneWidget);
      expect(find.text('I need a plumber in Guntur'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('repeated launches never duplicate History and owned roles survive', (tester) async {
      final (h, c) = await converse(tester);
      c.read(askodoxRoleProvider.notifier).toggleOwned(AskodoxUserRole.seller, true);
      c.read(askodoxRoleProvider.notifier).toggleOwned(AskodoxUserRole.serviceProvider, true);
      await _Harness.settle(tester);
      for (var i = 0; i < 3; i++) {
        await h.relaunch(tester);
      }
      final after = scope(tester);
      after.read(askodoxRoleProvider); // created lazily; let it load from storage
      await _Harness.settle(tester);
      expect(after.read(askodoxConversationArchiveProvider), hasLength(1), reason: 'no duplicate per launch');
      expect(after.read(askodoxRoleProvider).owned,
          containsAll([AskodoxUserRole.buyer, AskodoxUserRole.seller, AskodoxUserRole.serviceProvider]),
          reason: 'profile/owned roles are account state, not chat state');
      expect(find.text(ask), findsNothing);
    });

    testWidgets('after a crash, turns only in the per-turn store are recovered into History', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      // Simulate a process killed after the per-turn store was written but
      // before the History snapshot was.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('askodox.active_conversation_turns.v1', jsonEncode([
        {'text': 'నాకు 1 కిలో చికెన్ కావాలి', 'isUser': true},
        {'text': 'ఏ కట్ కావాలి?', 'isUser': false},
      ]));
      await prefs.setString('askodox.conversation_current.v1', 'lost-conversation');
      await h.relaunch(tester);
      final c = scope(tester);
      expect(find.text('నాకు 1 కిలో చికెన్ కావాలి'), findsNothing, reason: 'fresh ask on the new launch');
      final saved = c.read(askodoxConversationArchiveProvider);
      expect(saved.single.id, 'lost-conversation');
      expect(saved.single.title, 'నాకు 1 కిలో చికెన్ కావాలి');
      c.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.restore('lost-conversation');
      await _Harness.settle(tester);
      expect(find.text('ఏ కట్ కావాలి?'), findsOneWidget);
    });
  });

  group('universal engine: results, AI-first routing and the deal lifecycle in chat', () {
    const tvAsk = 'I want a 43 inch portable battery TV in Vijayawada, budget 20000 to 30000';
    Map<String, Object?> advisory(String reply, {bool transactional = false, Map<String, Object?>? entities}) => {
          'reply': reply,
          'domain': 'PRODUCT',
          'transactional': transactional,
          'action': 'buying_advice',
          'confidence': 0.9,
          'source': 'universal_ai',
          'entities': entities ?? {'subject': '43 inch portable battery TV', 'location': 'Vijayawada', 'price': 30000},
        };

    Future<_Harness> withTvResults(WidgetTester tester, {Map<String, Object?>? Function(String)? later}) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '910', matches: [_registeredTv, _registeredTv2, _onlineMatch]),
        ]),
        assistant: _Assistant((message) => message.startsWith('I want a 43')
            ? advisory('Portable 43 inch battery TVs are rare; check battery backup hours and weight.')
            : later?.call(message)),
      );
      h.orders.orderId = '501';
      await h.pump(tester);
      await h.send(tester, tvAsk);
      return h;
    }

    testWidgets('an advisory AI reply for a concrete need still shows real result cards, not text only',
        (tester) async {
      final h = await withTvResults(tester);
      expect(h.matches.deals, hasLength(1), reason: 'the need was searched');
      expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget);
      expect(find.text('43 inch portable battery TV'), findsOneWidget);
      expect(find.textContaining('rare'), findsOneWidget, reason: 'AI guidance is kept next to the cards');
    });

    testWidgets('a missing detail is asked as the next question instead of a silent explanation',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('must not search yet')]),
        assistant: _Assistant((_) => advisory('Portable battery TVs are handy for outages.',
            entities: {'subject': '43 inch portable battery TV'})),
      );
      await h.pump(tester);
      await h.send(tester, 'I want a 43 inch portable battery TV');
      expect(h.matches.deals, isEmpty);
      final reply = tester.widgetList<Text>(find.textContaining('handy for outages')).single.data!;
      expect(reply.trim().endsWith('?'), isTrue, reason: 'the requirement asks its next question');
    });

    testWidgets('AI silent: a seller-only question before any request rides along with Send request',
        (tester) async {
      // Owner 2026-12-11: the word rule is the AI-down case only; with the AI answering it decides.
      final h = await withTvResults(tester, later: (_) => null);
      await h.send(tester, 'Is it in stock and is delivery free?');
      expect(find.textContaining('only be confirmed by the seller'), findsOneWidget);
      await tester.ensureVisible(find.text('Send request').first);
      await tester.tap(find.text('Send request').first);
      await _Harness.settle(tester);

      expect(h.orders.questions.single, 'Is it in stock and is delivery free?');
      expect(h.orders.contexts.single!['subject'], contains('battery TV'));
      expect(h.orders.contexts.single!['deal_id'], '910');
      expect(find.byKey(const Key('askodoxDealPanel')), findsOneWidget);
      expect(find.text('Request sent — waiting for the seller/provider'), findsOneWidget);
    });

    testWidgets('with a request open, the AI offers to send stock and price questions to the seller (one tap)',
        (tester) async {
      // Owner 2026-12-11: the AI chose "a message for the shop of the open order"; ONE chip sends it.
      final h = await withTvResults(tester, later: (_) => {
            ...advisory('Only the shop can say that. Shall I send it to them?', entities: const {}),
            'chat_card': 'message_seller',
          });
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxAsk-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxAsk-42')));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.text('Send request').first);
      await tester.tap(find.text('Send request').first);
      await _Harness.settle(tester);
      final aiCalls = h.assistant.requests.length;

      Future<void> sendToShop(String words) async {
        await h.send(tester, words);
        expect(h.lifecycle.calls.where((c) => c.contains(words.contains('24') ? '24000' : 'stock')), isEmpty,
            reason: 'nothing goes to the shop before the tap');
        await tester.ensureVisible(find.byKey(const Key('askodoxRelayToShop')));
        await tester.tap(find.byKey(const Key('askodoxRelayToShop')));
        await _Harness.settle(tester);
      }

      await sendToShop('Can they do ₹24,000?');
      await sendToShop('Is it in stock?');

      expect(h.lifecycle.calls, ['OFFER:24000', 'QUESTION:Is it in stock?']);
      expect(h.assistant.requests.length, aiCalls + 2, reason: 'the AI decided each time');
      for (final text in ['price proposal to the seller', 'Only the seller can confirm this']) {
        await tester.scrollUntilVisible(find.textContaining(text), 300, scrollable: find.byType(Scrollable).first);
        expect(find.textContaining(text), findsOneWidget);
      }
    });

    testWidgets('counter-offer, delivery, customer confirmation and review close the deal in the same chat',
        (tester) async {
      final h = await withTvResults(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxAsk-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxAsk-42')));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.text('Send request').first);
      await tester.tap(find.text('Send request').first);
      await _Harness.settle(tester);

      h.lifecycle.messages.add(const OrderMessage(fromRole: 'seller', kind: 'COUNTER_OFFER', amount: 25000));
      await tester.tap(find.byTooltip('Refresh'));
      await _Harness.settle(tester);
      expect(find.textContaining('counter-offer ₹25000'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxDealAcceptOffer')));
      await _Harness.settle(tester);
      expect(find.text('Price: ₹25000'), findsOneWidget);

      h.lifecycle.status = 'DELIVERED';
      await tester.tap(find.byTooltip('Refresh'));
      await _Harness.settle(tester);
      expect(find.text('Seller marked delivered — please confirm'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxDealConfirm')));
      await _Harness.settle(tester);
      expect(find.text('Did you receive the product?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxDealConfirmYes')));
      await _Harness.settle(tester);
      expect(find.text('Deal closed'), findsOneWidget);
      expect(find.byKey(const Key('askodoxDealReview')), findsOneWidget);
    });

    testWidgets('confirming completion reveals the server-decided Scratch & Reveal reward once', (tester) async {
      final h = await withTvResults(tester);
      h.benefits.scratchReward = const AskodoxClaimResult(value: 50, kind: 'credit', name: 'Thank-you credit');
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxAsk-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxAsk-42')));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.text('Send request').first);
      await tester.tap(find.text('Send request').first);
      await _Harness.settle(tester);
      h.lifecycle.status = 'DELIVERED';
      await tester.tap(find.byTooltip('Refresh'));
      await _Harness.settle(tester);
      expect(h.benefits.scratched, isEmpty, reason: 'nothing before the customer confirms');
      await tester.tap(find.byKey(const Key('askodoxDealConfirm')));
      await _Harness.settle(tester);
      await tester.tap(find.byKey(const Key('askodoxDealConfirmYes')));
      await _Harness.settle(tester);
      expect(h.benefits.scratched, hasLength(1), reason: 'asked once, for this order');
      expect(find.byKey(const Key('askodoxScratchCard')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxScratchArea')));
      await _Harness.settle(tester);
      expect(find.text('₹50 ASKODOX credit'), findsOneWidget, reason: 'exactly what the server issued');
    });

    testWidgets('a declined request keeps the need and shows other options without starting over',
        (tester) async {
      final h = await withTvResults(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxAsk-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxAsk-42')));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.text('Send request').first);
      await tester.tap(find.text('Send request').first);
      await _Harness.settle(tester);
      h.lifecycle.status = 'REJECTED';
      await tester.tap(find.byTooltip('Refresh'));
      await _Harness.settle(tester);
      await tester.tap(find.byKey(const Key('askodoxDealAlternatives')));
      await _Harness.settle(tester);
      expect(find.textContaining('Your request is kept'), findsOneWidget);
      expect(find.text('Other 43 inch TV'), findsOneWidget);
      expect(h.matches.deals, hasLength(1), reason: 'no new search, no retyping');
    });

    testWidgets('a service asks "completed properly?" and a problem goes to Customer Care, not closed',
        (tester) async {
      final h = await withTvResults(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxAsk-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxAsk-42')));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.text('Send request').first);
      await tester.tap(find.text('Send request').first);
      await _Harness.settle(tester);
      h.lifecycle
        ..kind = 'service'
        ..status = 'SERVICE_COMPLETED';
      await tester.tap(find.byTooltip('Refresh'));
      await _Harness.settle(tester);
      await tester.tap(find.byKey(const Key('askodoxDealConfirm')));
      await _Harness.settle(tester);
      expect(find.text('Was the service completed properly?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxDealConfirmNo')));
      await _Harness.settle(tester);
      await tester.enterText(find.byKey(const Key('askodoxDealInput')), 'Installation incomplete');
      await tester.tap(find.byKey(const Key('askodoxDealSubmit')));
      await _Harness.settle(tester);
      expect(h.lifecycle.calls.last, 'problem:Installation incomplete');
      expect(find.text('Problem reported — Customer Care is handling it'), findsOneWidget);
      expect(find.byKey(const Key('askodoxDealConfirm')), findsNothing, reason: 'a dispute blocks closing');
    });

    testWidgets('History restores the deal with its live status after an app relaunch', (tester) async {
      final h = await withTvResults(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxAsk-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxAsk-42')));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.text('Send request').first);
      await tester.tap(find.text('Send request').first);
      await _Harness.settle(tester);
      await h.relaunch(tester);
      expect(find.byKey(const Key('askodoxDealPanel')), findsNothing, reason: 'fresh Main Chat (PR #97)');
      final c = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
      h.lifecycle.status = 'DISPATCHED';
      c.read(askodoxChatRequestProvider.notifier).state =
          AskodoxChatRequest.restore(c.read(askodoxConversationArchiveProvider).single.id);
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxDealPanel')), findsOneWidget);
      expect(find.text('Dispatched'), findsOneWidget, reason: 'current state, not a stale copy');
      expect(h.matches.deals, hasLength(1), reason: 'restoring never re-runs matching');
    });

    testWidgets('Compare and Details are AI-first actions; Details shows only verified fields',
        (tester) async {
      final h = await withTvResults(tester, later: (_) => advisory('The Sony is cheaper.', entities: const {}));
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxDetails-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxDetails-42')));
      await _Harness.settle(tester);
      final sheet = find.byKey(const Key('askodoxDetailsSheet'));
      expect(find.descendant(of: sheet, matching: find.textContaining('₹24999')), findsOneWidget);
      expect(find.descendant(of: sheet, matching: find.textContaining('Distance')), findsNothing,
          reason: 'no distance was verified, so none is shown');
      Navigator.of(tester.element(sheet)).pop();
      await _Harness.settle(tester);

      await tester.ensureVisible(find.byKey(const ValueKey('askodoxCompare-42')));
      await tester.tap(find.byKey(const ValueKey('askodoxCompare-42')));
      await _Harness.settle(tester);
      final compare = h.assistant.requests.last['message'] as String;
      expect(compare, contains('Compare'));
      expect(compare, contains('43 inch battery backup TV'), reason: 'other options are in the AI context');
      expect(h.matches.deals, hasLength(1), reason: 'comparing never restarts the search');
    });
  });

  testWidgets('ambiguous "battery TV" asks ONE clarification before any search, then searches the chosen product',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '700', matches: [_onlineMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a 14 inch battery TV in Vijayawada');

    expect(find.textContaining('Do you mean a portable TV that runs on a battery'), findsOneWidget);
    expect(find.byKey(const Key('askodoxClarificationOptions')), findsOneWidget);
    expect(h.matches.deals, isEmpty, reason: 'no guessed search before the need is clear');

    await _tapText(tester, 'Portable battery TV');

    expect(h.matches.deals.single.subject, 'portable rechargeable battery TV');
    expect(find.byKey(const Key('askodoxClarificationOptions')), findsNothing);
    expect(find.byKey(const ValueKey('askodoxChatResults-3')), findsOneWidget);
  });

  testWidgets('Telugu "నాకు battery TV కావాలి" is clarified first, then the usual questions continue',
      (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '701', matches: [_onlineMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'నాకు battery TV కావాలి');
    // Asked in Telugu -> clarified in Telugu (the app UI is English here).
    expect(find.textContaining('బ్యాటరీతో నడిచే పోర్టబుల్ టీవీ'), findsWidgets);
    expect(find.textContaining('Do you mean a portable TV'), findsNothing);
    expect(h.matches.deals, isEmpty);

    await h.send(tester, 'inverter backup');
    expect(h.matches.deals, isEmpty, reason: 'size still needed for a TV');
    await h.send(tester, '32 inch');
    await h.send(tester, 'Vijayawada');

    expect(h.matches.deals, hasLength(1));
    expect(h.matches.deals.single.subject, 'low power TV for inverter battery backup');
  });

  testWidgets('Telugu 43-inch TV "show me" with a budget searches at once -- no questionnaire', (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '801', matches: [_onlineMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'నాకు 43-inch TV ₹20,000–₹30,000 లో కావాలి — show me');

    expect(h.matches.deals, hasLength(1), reason: 'show me + known subject = search now');
    final deal = h.matches.deals.single;
    expect(deal.subject, isNot(contains('₹')));
    expect(deal.subject!.toLowerCase(), contains('tv'));
    expect(deal.price, 30000);
    expect(deal.dynamicFields['budget_min'], 20000);
    expect(deal.dynamicFields['budget_max'], 30000);
    expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget);
    final trace = h.matches.traces.single!;
    expect(trace['query'], contains('43-inch TV'));
  });

  testWidgets('fridge + TV + car in one message: separate state and results per category', (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '811', matches: [_onlineMatch]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'నాకు fridge ₹30–40k, TV ₹20–30k, car ₹10 lakh లో కావాలి — show me');

    expect(h.matches.deals, hasLength(3));
    final bySubject = {for (final d in h.matches.deals) d.subject!.toLowerCase(): d};
    expect(bySubject.keys, containsAll(['fridge', 'tv', 'car']));
    expect(bySubject['fridge']!.dynamicFields['budget_min'], 30000);
    expect(bySubject['fridge']!.dynamicFields['budget_max'], 40000);
    expect(bySubject['tv']!.dynamicFields['budget_max'], 30000);
    expect(bySubject['car']!.price, 1000000);
    expect(find.textContaining('fridge · ₹30000–₹40000'), findsOneWidget);
    expect(find.textContaining('car · ₹10 lakh'), findsOneWidget);

    // Coming back to one category restores ITS answers, not another's.
    await h.send(tester, 'TV show me');
    expect(h.matches.deals, hasLength(4));
    expect(h.matches.deals.last.subject!.toLowerCase(), 'tv');
    expect(h.matches.deals.last.dynamicFields['budget_max'], 30000);
  });

  group('universal "show me" acceptance (no AI available, one pipeline for every category)', () {
    for (final (label, message, subjectWord, intents, price) in [
      ('chicken', '1 kg chicken curry cut in Vijayawada, show me', 'chicken', {DealIntent.buy}, null),
      ('car', 'I want a used car under ₹8 lakh in Vijayawada — show me', 'car', {DealIntent.buy}, 800000.0),
      ('service', 'I need a plumber in Vijayawada, show me options', 'plumber', {DealIntent.needService, DealIntent.needWorker}, null),
      ('job', 'I need a delivery boy job in Vijayawada, show me', 'delivery', {DealIntent.seekWork}, null),
      ('AC installation', 'I need AC installation service, show me', 'ac', {DealIntent.needService, DealIntent.needWorker}, null),
      ('TV', '43 inch TV under ₹30,000, show me', 'tv', {DealIntent.buy}, 30000.0),
      // Categories no keyword list knows: the same universal pipeline.
      ('guitar', 'I want an acoustic guitar under ₹6,000, show me', 'guitar', {DealIntent.buy}, 6000.0),
      ('tailor', 'I need a tailor for blouse stitching, show me', 'tailor', {DealIntent.needService, DealIntent.needWorker, DealIntent.buy}, null),
      ('solar panel', 'I want to buy a 1 kW solar panel, show me', 'solar', {DealIntent.buy}, null),
    ]) {
      testWidgets('$label: one search, real results in chat, no questionnaire restart', (tester) async {
        final h = _Harness(
          matches: _FakeMatchRepository([
            const UniversalMatchResult(dealId: '901', matches: [_localMatch]),
          ]),
        );
        await h.pump(tester);
        await h.send(tester, message);

        expect(h.matches.deals, hasLength(1), reason: '$label: show me searches once');
        final deal = h.matches.deals.single;
        // ignore: avoid_print
        print('ACCEPT $label -> intent=${deal.intent} subject=${deal.subject} price=${deal.price}');
        expect(deal.subject!.toLowerCase(), contains(subjectWord));
        expect(intents, contains(deal.intent));
        if (price != null) expect(deal.price, price);
        expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget);
        expect(find.textContaining('Sign in'), findsNothing);
        expect(h.matches.traces.single!['query'], message);
      });
    }
  });

  testWidgets('guest can browse; the sign-in prompt appears only when sending a request', (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '', matches: [_registeredTv]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, '43 inch TV ₹25,000 show me');
    expect(h.matches.deals, hasLength(1));
    expect(find.textContaining('Sign in'), findsNothing, reason: 'viewing results never needs sign-in');
  });

  group('human flow: chat actions are real backend actions', () {
    testWidgets('typed "yes, order the second one" places the SAME order as the Send request button', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([
          const UniversalMatchResult(dealId: '901', matches: [_registeredTv, _registeredTv2]),
        ]),
      );
      h.orders.orderId = '501';
      await h.pump(tester);
      await h.send(tester, '43 inch TV ₹30,000 show me');
      expect(h.matches.deals, hasLength(1));

      await h.send(tester, 'yes, order the second one');
      expect(h.orders.placed, ['43'], reason: 'POST /api/orders for the chosen registered listing');
      expect(h.orders.contexts.single, isNotNull, reason: 'the requirement travels with the request');
      expect(find.textContaining('Request sent to "43 inch battery backup TV" (#501)'), findsOneWidget);
      expect(h.matches.deals, hasLength(1), reason: 'confirming never restarts the search');

      await h.send(tester, 'order it');
      expect(h.orders.placed, ['43'], reason: 'no duplicate order');
      expect(find.textContaining('already sent (#501)'), findsOneWidget);
    });

    testWidgets('a snippet price is labelled, never shown as a confirmed price', (tester) async {
      const page = UniversalMatch(
        id: 'online-0-urbancompany.com',
        title: 'AC repair service Vijayawada',
        source: 'online',
        destinationUrl: 'https://www.urbancompany.com/vijayawada-ac-repair',
        price: 499,
        priceVerified: false,
      );
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '902', matches: [page]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need AC repair service in Vijayawada, show me');
      expect(find.text('Page mentions ₹499'), findsOneWidget);
      expect(find.text('₹499'), findsNothing);
    });

    testWidgets('catering: a saved need shows the REAL broadcast count, not "saved"', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '903', matches: [], broadcastSent: 4,
            sourceStatus: {'askodox': 'no_results', 'nearby': 'no_results'}),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need 10 catering staff tomorrow 6 pm in Vijayawada, ₹800 each, show me');
      expect(h.matches.deals, hasLength(1));
      expect(find.textContaining('sent your request to 4 registered ASKODOX provider(s)'), findsOneWidget);
      expect(find.textContaining('I saved your need'), findsNothing);
    });

    testWidgets('parcel with pickup + drop + time is searched at once -- no repeated questions', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '904', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'send a document from Benz Circle Vijayawada to Kukatpally Hyderabad tomorrow');
      expect(find.textContaining('Where does it start'), findsNothing);
      expect(find.textContaining('Where should it go'), findsNothing);
      expect(h.matches.deals, hasLength(1));
      final deal = h.matches.deals.single;
      expect(deal.intent, DealIntent.sendParcel);
      expect(deal.subject, isNot(contains('Hyderabad')), reason: 'route words never match listings');
      expect(deal.dynamicFields['to'], 'Kukatpally Hyderabad');
    });

    testWidgets('job seeker: skill + salary give results, never "Matching is unavailable"', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '905', matches: [], sourceStatus: {'askodox': 'no_results'}),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need a delivery driver job in Vijayawada, salary 18000, show me');
      expect(h.matches.deals, hasLength(1));
      expect(h.matches.deals.single.intent, DealIntent.seekWork);
      expect(askodoxEffectiveSubject(h.matches.deals.single), isNotNull);
      expect(find.textContaining('Matching is unavailable'), findsNothing);
      expect(find.textContaining('Request saved (in Updates)'), findsOneWidget, reason: 'the saved-request notice is shown ONCE (no internal id)');
    });

    testWidgets('electric scooter: a buyer search with its own slots; web price stays unverified', (tester) async {
      const shop = UniversalMatch(
        id: 'online-0-ev.example.in',
        title: 'Electric scooter 2 kW -- EV Store',
        source: 'online',
        destinationUrl: 'https://ev.example.in/p/scooter',
        price: 89999,
        priceVerified: false,
      );
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '907', matches: [shop]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I want to buy an electric scooter in Vijayawada under ₹1,00,000, show me');
      expect(h.matches.deals, hasLength(1));
      expect(h.matches.deals.single.intent, DealIntent.buy);
      expect(askodoxEffectiveSubject(h.matches.deals.single)?.toLowerCase(), contains('scooter'));
      expect(find.text('Page mentions ₹89999'), findsOneWidget);
      expect(h.listings.listed, isEmpty, reason: 'a buyer is never switched to Seller');
    });

    testWidgets('insurance: an online page opens its source link, never a fake "Send request"', (tester) async {
      const page = UniversalMatch(
        id: 'online-0-ins.example.in',
        title: 'Two wheeler insurance -- buy online',
        source: 'online',
        destinationUrl: 'https://ins.example.in/buy',
      );
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '908', matches: [page], nextActions: ['refer_provider']),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need two wheeler insurance in Vijayawada, show me');
      expect(h.matches.deals, hasLength(1));
      expect(find.text('Two wheeler insurance -- buy online'), findsOneWidget);
      expect(find.text('Send request'), findsNothing, reason: 'web pages are link-only');
      expect(find.byKey(const Key('askodoxReferProvider')), findsNothing, reason: 'no unsolicited referral prompt');
      expect(find.byKey(const Key('askodoxJoinAsProvider')), findsNothing, reason: 'no unsolicited join prompt');
    });

    testWidgets('browsing "best selling TV" keeps the Buyer role and never lists an item', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '906', matches: [_registeredTv]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'show me the best selling 43 inch TV under ₹30,000');
      expect(h.matches.deals.single.intent, DealIntent.buy);
      expect(h.listings.listed, isEmpty, reason: 'no listing published from a buyer search');
      expect(find.textContaining('Seller'), findsNothing);
    });
  });

  group('advisory, refer-to-ASKODOX, offers and route pins', () {
    testWidgets('contextual advice shows as a short notice under results', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '950', matches: [_localMatch], advice: [
          (text: 'For 10 people, ask 1-2 backup staff to stay available.', textTe: 'బ్యాకప్ సిబ్బంది'),
        ]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need 10 catering staff tomorrow in Vijayawada, show me');
      expect(find.byKey(const ValueKey('askodoxAdvice-0')), findsOneWidget);
      expect(find.textContaining('backup staff'), findsOneWidget);
    });

    testWidgets('no ASKODOX provider: "Refer them to ASKODOX" creates a real referral invite', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '951', matches: [], nextActions: ['refer_provider', 'find_more']),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need a welder in Vijayawada, show me -- or I can refer one');
      await tester.ensureVisible(find.byKey(const Key('askodoxReferProvider')));
      await tester.tap(find.byKey(const Key('askodoxReferProvider')));
      await _Harness.settle(tester);
      expect(h.growth.referrals.single.dealId, '951');
      expect(h.growth.referrals.single.category.toLowerCase(), contains('welder'));
      expect(find.textContaining('Referral code ASK1A2B3C'), findsOneWidget);
    });

    testWidgets('guests are asked to sign in only when they refer (browsing stayed open)', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '', matches: [], nextActions: ['refer_provider']),
      ]));
      h.growth.signedIn = false;
      await h.pump(tester);
      await h.send(tester, 'I need a welder in Vijayawada, show me -- or I can refer one');
      expect(find.textContaining('Sign in'), findsWidgets);
      await tester.ensureVisible(find.byKey(const Key('askodoxReferProvider')));
      await tester.tap(find.byKey(const Key('askodoxReferProvider')));
      await _Harness.settle(tester);
      expect(find.textContaining('Sign in to refer someone'), findsOneWidget);
    });

    testWidgets('guest refer: sign-in opens, then the SAME referral resumes (category, place, request kept)',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '953', matches: [], nextActions: ['refer_provider']),
      ]))
        ..signedIn = false
        ..withRouter = true;
      h.growth.signedIn = false;
      await h.pump(tester);
      await h.send(tester, 'I need a welder in Vijayawada, show me -- or I can refer one');
      await tester.ensureVisible(find.byKey(const Key('askodoxReferProvider')));
      await tester.tap(find.byKey(const Key('askodoxReferProvider')));
      await _Harness.settle(tester);
      expect(find.byKey(const Key('fakeOtpVerify')), findsOneWidget, reason: 'guests go to real sign-in');
      await tester.tap(find.byKey(const Key('fakeOtpVerify')));
      await _Harness.settle(tester);
      expect(h.growth.referrals.single.dealId, '953');
      expect(h.growth.referrals.single.category.toLowerCase(), contains('welder'));
      expect(find.textContaining('Referral code ASK1A2B3C'), findsOneWidget);
      expect(find.textContaining('I need a welder in Vijayawada'), findsWidgets, reason: 'the conversation is kept');
    });

    testWidgets('"Seller or provider? Join ASKODOX" continues in the same chat as the supply side',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '954', matches: [], nextActions: ['refer_provider']),
        const UniversalMatchResult(dealId: '955', matches: []),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need a welder in Vijayawada, show me -- or I can refer one');
      expect(find.text('Seller or provider? Join ASKODOX'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('askodoxJoinAsProvider')));
      await tester.tap(find.byKey(const Key('askodoxJoinAsProvider')));
      await _Harness.settle(tester);
      final said = find.textContaining(RegExp(r'I provide welder.* service in Vijayawada|I sell welder.* in Vijayawada',
          caseSensitive: false));
      expect(said, findsWidgets, reason: 'category and place are carried over');
      expect(find.textContaining('I need a welder in Vijayawada'), findsWidgets, reason: 'earlier chat is kept');
    });

    testWidgets('guest "contact the seller" -> sign in -> the SAME Send request runs', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('Sign in required -- no session token was sent')]),
        products: [
          {'id': '42', 'title': 'Mixer grinder — 750W', 'subtitle': '₹3,200 • Vijayawada', 'price': 3200, 'provider_id': ''},
        ],
      )
        ..signedIn = false
        ..withRouter = true;
      await h.pump(tester);
      await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');
      await h.send(tester, 'Please contact the seller');
      expect(h.orders.placed, isEmpty);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxSignInToAct')));
      await tester.tap(find.byKey(const ValueKey('askodoxSignInToAct')));
      await _Harness.settle(tester);
      await tester.tap(find.byKey(const Key('fakeOtpVerify')));
      await _Harness.settle(tester);
      expect(h.orders.placed, ['42'], reason: 'the exact action resumes after sign-in');
      expect(find.textContaining('Request sent to "Mixer grinder — 750W"'), findsOneWidget);
    });

    testWidgets('partner (affiliate) rows come after local ones, are labelled, open via the tracked redirect',
        (tester) async {
      const partner = UniversalMatch(
        id: 'partner-example-mart', title: '43 inch TV on Example Mart', source: 'online', segment: 'partner',
        sourceName: 'Example Mart', affiliate: true, disclosure: 'Partner link -- ASKODOX may earn a commission.',
        destinationUrl: 'https://mart.example/s?k=43+inch+TV&subid=ck1', clickId: 'ck1', redirectPath: '/go/ck1',
        priceVerified: false,
      );
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '956', matches: [_registeredTv, partner]),
      ]));
      await h.pump(tester);
      await h.send(tester, '43 inch TV ₹30,000 show me');
      _expectKind('affiliate');
      final partnerCard = find.byKey(const ValueKey('askodoxResultCard-online-partner-example-mart'));
      final localCard = find.byKey(ValueKey('askodoxResultCard-${_registeredTv.source}-${_registeredTv.id}'));
      expect(tester.getTopLeft(localCard).dx, lessThan(tester.getTopLeft(partnerCard).dx), reason: 'local first');
      expect(find.byKey(const ValueKey('askodoxPaidBadge-partner-example-mart')), findsOneWidget,
          reason: 'affiliate rows are disclosed');
      expect(find.descendant(of: find.byKey(const ValueKey('askodoxPaidBadge-partner-example-mart')),
          matching: find.text('Affiliate')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxDetails-partner-example-mart')));
      await tester.tap(find.byKey(const ValueKey('askodoxDetails-partner-example-mart')));
      await _Harness.settle(tester);
      await tester.tapAt(const Offset(5, 5));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxOpen-partner-example-mart')));
      await tester.tap(find.byKey(const ValueKey('askodoxOpen-partner-example-mart')));
      await _Harness.settle(tester);
      expect(h.partnerTracker.events, [('ck1', 'card_view'), ('ck1', 'click')]);
      expect(h.partnerTracker.openUri(partner).toString(), 'https://api.askodox.test/go/ck1');
      expect(h.partnerTracker.openUri(_registeredTv), isNull, reason: 'non-partner rows keep their own link');
    });

    testWidgets('verified offers show compactly; terms and coupon claim come from the server', (tester) async {
      const withBenefits = UniversalMatch(id: '78', title: 'Sony 43 inch TV', source: 'local', segment: 'registered',
          price: 25000, benefits: {
            'offers': [
              {'id': 1, 'name': 'Card offer', 'provider': 'Bank A', 'type': 'bank_card', 'kind': 'instant_discount',
               'value': 2000, 'conditions': [{'type': 'payment_method', 'value': ['Bank A credit card']},
                                            {'type': 'min_purchase', 'value': 20000}],
               'expires_at': '2026-10-31T23:59:00+05:30', 'verified_at': '2026-09-28T10:00:00+00:00',
               'source_url': 'https://banka.example/offers/tv', 'claimable': false},
              {'id': 2, 'name': 'ASKODOX coupon', 'provider': '', 'type': 'coupon', 'kind': 'coupon', 'value': 500,
               'conditions': [], 'claimable': true},
            ],
            'more': 0,
            'comparison_note': "Values depend on each offer's conditions (payment method, minimum purchase, limits).",
          });
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '957', matches: [withBenefits]),
      ]));
      await h.pump(tester);
      await h.send(tester, '43 inch TV ₹30,000 show me');
      expect(find.text('2 offer(s) · up to ₹2000'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('askodoxBenefits-78')));
      await _Harness.settle(tester);
      expect(find.text('₹2000 instant discount'), findsOneWidget);
      expect(find.text('Pay with: Bank A credit card'), findsOneWidget);
      expect(find.text('Min purchase: ₹20000'), findsOneWidget);
      expect(find.text('Valid till: 2026-10-31'), findsOneWidget);
      expect(find.textContaining('best'), findsNothing, reason: 'never claims a best offer');
      await tester.tap(find.byKey(const ValueKey('askodoxBenefitTerms-1')));
      await _Harness.settle(tester);
      expect(h.benefits.opened, [1]);
      await tester.tap(find.byKey(const ValueKey('askodoxBenefitClaim-2')));
      await _Harness.settle(tester);
      expect(h.benefits.claimed, [2]);
      expect(find.byKey(const ValueKey('askodoxCouponCode-2')), findsOneWidget);
      expect(find.text('SAVE500A'), findsOneWidget);
    });

    testWidgets('a live offer shows on the registered result card', (tester) async {
      const withOffer = UniversalMatch(id: '77', title: 'Sony 43 inch TV', source: 'local', segment: 'registered',
          price: 25000, offerTitle: 'Diwali 10% off');
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '952', matches: [withOffer]),
      ]));
      await h.pump(tester);
      await h.send(tester, '43 inch TV ₹30,000 show me');
      expect(find.textContaining('Diwali 10% off'), findsOneWidget);
    });

    testWidgets('provider leads inbox: a broadcast request shows and "I can do this" sends real interest',
        (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '960', matches: []),
      ]));
      h.growth.leadList = const [
        AskodoxLead(requestId: '42', message: 'New ASKODOX request: catering staff, qty 10, in Vijayawada'),
      ];
      await h.pump(tester);
      expect(find.byKey(const Key('askodoxLeadsInbox')), findsOneWidget);
      expect(find.textContaining('catering staff, qty 10'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('askodoxLeadReply-42')));
      await _Harness.settle(tester);
      expect(h.growth.interests, ['42']);
      expect(find.text('Sent'), findsOneWidget);
    });

    testWidgets('a parcel missing pickup/drop offers real map pins instead of re-asking', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '953', matches: [_localMatch]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'I need to send a parcel');
      expect(find.byKey(const Key('askodoxRoutePins')), findsOneWidget);
      expect(find.byKey(const Key('askodoxPickPickup')), findsOneWidget);
      expect(find.byKey(const Key('askodoxPickDrop')), findsOneWidget);
      expect(h.matches.deals, isEmpty, reason: 'nothing searched before the route is known');
    });
  });

  testWidgets('real multi-source results coexist; actual video opens inside ASKODOX and back keeps the chat',
      (tester) async {
    const video = UniversalMatch(
      id: 'video-0-youtube.com',
      title: 'Samsung 43 inch Crystal 4K TV review',
      source: 'video',
      imageUrl: 'https://i.ytimg.com/vi/AbCdEf12345/hqdefault.jpg',
      sourceName: 'Tech Telugu',
      duration: '08:12',
      destinationUrl: 'https://www.youtube.com/watch?v=AbCdEf12345',
    );
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '800', matches: [
          UniversalMatch(id: '21', title: 'Sony 43 inch TV', source: 'local', segment: 'registered', price: 28000),
          UniversalMatch(id: '22', title: '43 inch TV used 1 year', source: 'local', segment: 'used', price: 15000),
          UniversalMatch(id: 'online-0-shop.example', title: 'Samsung 43 inch Crystal 4K', source: 'online',
              price: 27990, sourceName: 'shop.example', imageUrl: 'https://imgs.example/tv.jpg',
              destinationUrl: 'https://shop.example/tv'),
          video,
        ], sourceStatus: {'askodox': 'ok', 'nearby': 'no_results', 'online': 'ok', 'videos': 'ok'}),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a 43 inch TV in Vijayawada');

    for (final kind in ['local', 'used', 'online', 'videos']) {
      _expectKind(kind);
    }
    expect(find.textContaining('No results from: nearby shops'), findsOneWidget);
    expect(find.text('shop.example'), findsOneWidget, reason: 'real source name');
    expect(find.text('₹27990'), findsOneWidget, reason: 'real returned price');
    expect(find.text('Tech Telugu'), findsOneWidget, reason: 'real creator');
    expect(find.text('08:12'), findsOneWidget);
    expect(find.textContaining('reviews on YouTube'), findsNothing);
    expect(find.textContaining('Search online for'), findsNothing);

    await tester.ensureVisible(find.byKey(const ValueKey('askodoxVideoThumb-video-0-youtube.com')));
    await tester.tap(find.byKey(const ValueKey('askodoxVideoThumb-video-0-youtube.com')));
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxVideoViewerScreen), findsOneWidget);
    expect(h.embeddedVideos.single.toString(),
        'https://www.youtube-nocookie.com/embed/AbCdEf12345?autoplay=1&playsinline=1&rel=0');
    expect(find.byKey(const Key('askodoxVideoOpenOriginal')), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxVideoViewerScreen), findsNothing);
    expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget, reason: 'same chat after back');

    // Ask about the video from the viewer: stays in the AI conversation.
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxVideoThumb-video-0-youtube.com')));
    await tester.tap(find.byKey(const ValueKey('askodoxVideoThumb-video-0-youtube.com')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxVideoAsk')));
    await _Harness.settle(tester);
    await tester.pumpAndSettle();
    expect(h.assistant.requests.last['message'], contains('Samsung 43 inch Crystal 4K TV review'));
    expect(h.matches.deals, hasLength(1), reason: 'asking about a video never re-runs matching');
  });


  testWidgets('a video ask searches even when the AI files it as chat (real production decision)',
      (tester) async {
    const video = UniversalMatch(
      id: 'video-yt_cgQhFuIFREs', title: 'Samsung 43 Inch Crystal UHD 4K Vision AI TV Review [2026]',
      source: 'video', segment: 'video', sourceName: 'Udrawat', videoId: 'yt_cgQhFuIFREs',
      destinationUrl: 'https://www.youtube.com/watch?v=cgQhFuIFREs',
      embedUrl: 'https://www.youtube-nocookie.com/embed/cgQhFuIFREs?playsinline=1&rel=0',
      disclosure: "Creator's opinion -- not verified by ASKODOX",
    );
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: 'v1', matches: [video], sourceStatus: {'videos': 'ok'}),
      ]),
      // Exactly what production's model answered (proof run 36581475451).
      assistant: _Assistant((_) => {
            'reply': 'Here are review videos for the Samsung 43-inch TV.', 'domain': 'GENERAL',
            'transactional': false, 'action': 'search_reviews', 'confidence': 0.95, 'source': 'universal_ai',
            'entities': {'subject': 'TV review videos', 'brand': 'Samsung', 'size': '43 inch',
                'location': 'Vijayawada'},
          }),
    );
    await h.pump(tester);
    await h.send(tester, 'Samsung 43 inch TV review videos in Vijayawada');
    await tester.pumpAndSettle();
    expect(find.textContaining('screen size'), findsNothing, reason: 'no purchase questions for a video ask');
    expect(h.matches.deals, isNotEmpty, reason: 'the video ask ran the real discovery');
    expect(find.textContaining('Samsung 43 Inch Crystal UHD'), findsWidgets, reason: 'real video shown');
    expect(find.text('Here are review videos for the Samsung 43-inch TV.'), findsNothing,
        reason: 'never an AI claim of results');
  });

  testWidgets('the AI decides about cards: a clarifying question on "AC service video" is asked, no word search',
      (tester) async {
    // Owner 2026-12-05 ("ఈ పదం వస్తే cards అని నేను ఎప్పుడైనా చెప్పానా?"): the word "video" never opens a video
    // search by itself. The AI chose to ask what they meant, so the question is shown and nothing is searched.
    final h = _Harness(
      matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'v1', matches: [])]),
      // What production's model answered for "AC service video" (proof run 36599793393).
      assistant: _Assistant((_) => {
            'reply': 'Are you looking for an AC service tutorial video, or do you want to book an AC servicing technician?',
            'domain': 'SERVICE', 'transactional': true, 'action': 'clarify_need', 'confidence': 0.8,
            'source': 'universal_ai',
            'entities': {'subject': 'AC service', 'clarify_options': ['AC service tutorial video', 'Book AC service technician']},
          }),
    );
    await h.pump(tester);
    await h.send(tester, 'AC service video');
    await tester.pumpAndSettle();
    expect(find.text('Book AC service technician'), findsWidgets, reason: "the AI's own question is asked");
    expect(h.matches.deals, isEmpty, reason: 'a word alone never searches');
  });

  // APK 1285 real phone: the deal's raw_text is the app's rewrite ("i want to
  // buy chicken biryani in Vijayawada"); the backend reads the customer's own
  // words ("videos, ... offers") from trace.query. Keep both on every search.
  testWidgets('signed-in search keeps the customer\'s own words (videos/offers) in trace.query', (tester) async {
    final h = _Harness(
      matches: _FakeMatchRepository([_productionResult('discover_biryani_mixed.json')]),
      assistant: _Assistant((_) => {
            'reply': 'సరే, నిజమైన వీడియోలు, రివ్యూలు వెతుకుతున్నాను -- ఫలితాలు కింద కనిపిస్తాయి.',
            'domain': 'PRODUCT', 'transactional': true, 'action': 'search_videos', 'confidence': 0.95,
            'source': 'universal_ai', 'entities': {'subject': 'chicken biryani', 'location': 'Vijayawada'},
          }),
    );
    await h.pump(tester, locale: 'te');
    const said = 'Vijayawada chicken biryani videos, restaurants, online links and offers చూపించు';
    await h.send(tester, said);
    await tester.pumpAndSettle();
    expect(h.matches.deals, hasLength(1));
    expect(h.matches.deals.single.subject, 'chicken biryani');
    expect(h.matches.traces.single?['query'], said, reason: 'the backend derives videos/offers from these words');
  });

  group('compact same-page results (mixed groups, categories, conversation below)', () {
    const mixedTe = 'Vijayawada chicken biryani videos, restaurants, online links and offers చూపించు';
    Map<String, Object?> searchDecision(String lang) => {
          'reply': lang == 'te'
              ? 'సరే, నిజమైన వీడియోలు, రివ్యూలు వెతుకుతున్నాను -- ఫలితాలు కింద కనిపిస్తాయి.'
              : 'Sure -- looking for real videos and reviews; the results appear below.',
          'domain': 'FOOD', 'transactional': true, 'action': 'search_videos', 'confidence': 0.95,
          'source': 'universal_ai', 'entities': {'subject': 'chicken biryani', 'location': 'Vijayawada'},
        };
    Finder cards() => find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxResultCard-'));
    Finder thumbs() => find.byWidgetPredicate(
        (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxVideoThumb-'));

    _Harness mixed({String lang = 'te', int searches = 1}) {
      var n = 0;
      return _Harness(
        matches: _FakeMatchRepository([_productionResult('discover_biryani_mixed.json')]),
        assistant: _Assistant((_) => n++ < searches ? searchDecision(lang) : null),
      );
    }

    for (final (lang, text) in [
      ('te', mixedTe),
      ('en', 'Vijayawada chicken biryani videos, restaurants, online links and offers'),
      ('en', 'chicken biryani వీడియోలు, restaurants, online links, offers చూపించు'),
    ]) {
      testWidgets('mixed request ($lang): LOCAL + DEALS + ONLINE + VIDEOS from the real production payload',
          (tester) async {
        final h = mixed(lang: lang);
        await h.pump(tester, locale: lang);
        await h.send(tester, text);
        await tester.pumpAndSettle();
        expect(h.matches.deals, hasLength(1), reason: 'ONE discovery returns every group');
        // Every kind is present as cards (the All / Local / Deals / Online
        // chips and "View all" tiles are hidden in the top workspace).
        for (final kind in ['local', 'deals', 'online', 'videos']) {
          _expectKind(kind);
        }
        expect(find.byKey(const ValueKey('askodoxCompareTab-all')), findsNothing);
        expect(cards(), findsNWidgets(1 + 1 + 3 + 5), reason: 'every card in ONE horizontal rail');
        expect(find.text(lang == 'te' ? 'అన్ని చూడండి' : 'View all'), findsNothing);
        // Real YouTube card: thumbnail, title, channel, duration.
        expect(find.byKey(const ValueKey('askodoxVideoThumb-video-yt-0-P8NlIQPsXNY')), findsOneWidget);
        expect(find.textContaining('Full Bucket Biryani Unboxing'), findsOneWidget);
        expect(find.text('Chetana Foods'), findsWidgets);
        expect(find.text('0:15'), findsOneWidget);
      });
    }

    testWidgets('no category chips: every category\'s cards stay in the one horizontal rail', (tester) async {
      final h = mixed();
      await h.pump(tester, locale: 'te');
      await h.send(tester, mixedTe);
      await tester.pumpAndSettle();
      for (final key in ['all', 'videos', 'online', 'deals', 'local']) {
        expect(find.byKey(ValueKey('askodoxCompareTab-$key')), findsNothing, reason: key);
      }
      expect(cards(), findsNWidgets(10));
      expect(thumbs(), findsNWidgets(5), reason: 'every video row has its thumbnail');
      expect(find.textContaining('EazyDiner'), findsOneWidget);
      final rail = find.byKey(const Key('askodoxComparisonRail'));
      expect(tester.widget<SingleChildScrollView>(rail).scrollDirection, Axis.horizontal);
      // The rail scrolls sideways to the last card.
      await tester.drag(rail, const Offset(-3000, 0));
      await tester.pumpAndSettle();
      expect(cards(), findsNWidgets(10));
    });

    testWidgets('layout: results above the latest conversation, then the input; compact card size', (tester) async {
      final h = mixed();
      await h.pump(tester, locale: 'te');
      await h.send(tester, mixedTe);
      await tester.pumpAndSettle();
      final context = find.byKey(const Key('askodoxResultContext'));
      expect(context, findsOneWidget);
      final input = find.byType(TextField).last;
      final userMessage = find.text(mixedTe).last;
      expect(tester.getBottomLeft(context).dy, lessThanOrEqualTo(tester.getTopLeft(userMessage).dy),
          reason: 'results sit above the conversation');
      expect(tester.getBottomLeft(userMessage).dy, lessThan(tester.getTopLeft(input).dy),
          reason: 'conversation sits above the input');
      expect(find.byKey(const ValueKey('askodoxChatResults-1')), findsOneWidget, reason: 'shown once, no duplicate');
      final card = find.byKey(const ValueKey('askodoxResultCard-video-video-yt-0-P8NlIQPsXNY'));
      expect(tester.getSize(card).width, askodoxCompactCardWidth + 8, reason: 'card + its 8px gap');
      expect(tester.getSize(card).height, lessThan(300), reason: 'compact row, not a tall card (test font is wider)');
      final thumb = tester.getSize(find.byKey(const ValueKey('askodoxVideoThumb-video-yt-0-P8NlIQPsXNY')));
      expect(thumb.width, lessThanOrEqualTo(96));
      // No fold toggle / header row: the cards are always in the workspace.
      expect(find.byKey(const Key('askodoxResultContextToggle')), findsNothing);
      expect(cards(), findsNWidgets(10));
    });

    testWidgets('small phone (360x640): results, the latest message and a usable input on one screen',
        (tester) async {
      final h = mixed();
      await h.pump(tester, locale: 'te');
      tester.view.physicalSize = const Size(1080, 1920);
      await tester.pumpAndSettle();
      await h.send(tester, mixedTe);
      await tester.pumpAndSettle();
      const screen = Size(360, 640);
      final context = tester.getRect(find.byKey(const Key('askodoxResultContext')));
      expect(context.height, lessThanOrEqualTo(screen.height * .5), reason: 'results never take the whole screen');
      final input = tester.getRect(find.byType(TextField).last);
      expect(input.bottom, lessThanOrEqualTo(screen.height), reason: 'input on screen');
      expect(input.top, greaterThan(context.bottom));
      await tester.enterText(find.byType(TextField).last, 'ఏది తక్కువ ధర?');
      await tester.pump();
      expect(find.text('ఏది తక్కువ ధర?'), findsOneWidget, reason: 'the input is usable');
      expect(tester.takeException(), isNull, reason: 'no overflow on a small screen');
    });

    testWidgets('long conversation: the active results stay above the latest follow-up', (tester) async {
      final h = mixed();
      await h.pump(tester, locale: 'en');
      await h.send(tester, 'Vijayawada chicken biryani videos, restaurants, online links and offers');
      await tester.pumpAndSettle();
      for (var i = 0; i < 6; i++) {
        await h.send(tester, 'Which one is better, the first or the second? ($i)');
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('askodoxResultContext')), findsOneWidget);
      _expectKind('videos');
      final latest = find.textContaining('(5)').last;
      expect(tester.getBottomLeft(find.byKey(const Key('askodoxResultContext'))).dy,
          lessThanOrEqualTo(tester.getTopLeft(latest).dy));
      final chatResults = find.byWidgetPredicate(
          (w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxChatResults-'));
      expect(chatResults, findsOneWidget, reason: 'one results block, never repeated in the chat');
    });

    testWidgets('actions: video Play opens the in-app player; URL and offer clicks open their real links',
        (tester) async {
      final h = mixed();
      await h.pump(tester, locale: 'te');
      await h.send(tester, mixedTe);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxOpen-online-0-swiggy.com')));
      await tester.tap(find.byKey(const ValueKey('askodoxOpen-online-0-swiggy.com')));
      await _Harness.settle(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('askodoxOpen-deals-0-eazydiner.com')));
      await tester.tap(find.byKey(const ValueKey('askodoxOpen-deals-0-eazydiner.com')));
      await _Harness.settle(tester);
      expect(h.matches.clicks, [
        'https://www.swiggy.com/city/vijayawada/kg-biryani-benz-circle-and-auto-nagar-tulasi-nagar-rest360679',
        'https://www.eazydiner.com/vijayawada/restaurants/biryani',
      ]);
      for (final id in ['online-0-swiggy.com', 'video-yt-0-P8NlIQPsXNY']) {
        expect(find.byKey(ValueKey('askodoxSave-$id')), findsOneWidget, reason: 'Save on $id');
        expect(find.byKey(ValueKey('askodoxShare-$id')), findsOneWidget, reason: 'Share on $id');
        expect(find.byKey(ValueKey('askodoxDetails-$id')), findsOneWidget, reason: 'Details on $id');
      }
      const thumb = ValueKey('askodoxVideoThumb-video-yt-0-P8NlIQPsXNY');
      await tester.ensureVisible(find.byKey(thumb));
      await tester.tap(find.byKey(thumb));
      await tester.pumpAndSettle();
      expect(find.byType(AskodoxVideoViewerScreen), findsOneWidget);
      expect(h.embeddedVideos.single.toString(), startsWith('https://www.youtube-nocookie.com/embed/P8NlIQPsXNY'));
    });

    // One kind only: no tab row, every row shown (nothing hidden behind "View all").
    for (final (name, rows) in [
      ('local only', const [
        UniversalMatch(id: 'l1', title: 'Sri Biryani Point', source: 'external', segment: 'nearby_external',
            latitude: 16.51, longitude: 80.64, locationLabel: 'Benz Circle, Vijayawada'),
        UniversalMatch(id: 'l2', title: 'Ravi Biryani House', source: 'external', segment: 'nearby_external',
            latitude: 16.50, longitude: 80.65, locationLabel: 'Labbipet, Vijayawada'),
        UniversalMatch(id: 'l3', title: 'Hotel Annapurna', source: 'external', segment: 'nearby_external',
            latitude: 16.52, longitude: 80.63, locationLabel: 'Governorpet, Vijayawada'),
      ]),
      ('online only (generic HTTPS)', const [
        UniversalMatch(id: 'o1', title: 'Biryani order page', source: 'online', destinationUrl: 'https://a.example/b'),
        UniversalMatch(id: 'o2', title: 'Second store', source: 'online', destinationUrl: 'https://b.example/c'),
        UniversalMatch(id: 'o3', title: 'Third store', source: 'online', destinationUrl: 'https://c.example/d'),
      ]),
      ('deals only', const [
        UniversalMatch(id: 'd1', title: 'Flat 25% off biryani', source: 'online', segment: 'deals',
            destinationUrl: 'https://deals.example/1'),
        UniversalMatch(id: 'd2', title: 'Combo offer', source: 'online', segment: 'deals',
            destinationUrl: 'https://deals.example/2'),
        UniversalMatch(id: 'd3', title: 'Bank offer', source: 'online', segment: 'deals',
            destinationUrl: 'https://deals.example/3'),
      ]),
      ('videos only (YouTube)', const [
        UniversalMatch(id: 'v1', title: 'Biryani review 1', source: 'video', sourceName: 'Food Vlogs',
            destinationUrl: 'https://www.youtube.com/watch?v=abc123def45', imageUrl: 'https://i.ytimg.com/vi/abc123def45/hqdefault.jpg',
            duration: '4:10'),
        UniversalMatch(id: 'v2', title: 'Biryani review 2', source: 'video', sourceName: 'Taste Trips',
            destinationUrl: 'https://www.youtube.com/watch?v=xyz987uvw65', imageUrl: 'https://i.ytimg.com/vi/xyz987uvw65/hqdefault.jpg',
            duration: '9:02'),
        UniversalMatch(id: 'v3', title: 'Biryani review 3', source: 'video', sourceName: 'Street Eats',
            destinationUrl: 'https://www.youtube.com/watch?v=qwe456rty78', imageUrl: 'https://i.ytimg.com/vi/qwe456rty78/hqdefault.jpg',
            duration: '2:33'),
      ]),
      ('affiliate only', const [
        UniversalMatch(id: 'a1', title: 'Partner store A', source: 'online', affiliate: true,
            disclosure: 'Affiliate link', destinationUrl: 'https://partner.example/a'),
        UniversalMatch(id: 'a2', title: 'Partner store B', source: 'online', affiliate: true,
            disclosure: 'Affiliate link', destinationUrl: 'https://partner.example/b'),
        UniversalMatch(id: 'a3', title: 'Partner store C', source: 'online', affiliate: true,
            disclosure: 'Affiliate link', destinationUrl: 'https://partner.example/c'),
      ]),
    ]) {
      testWidgets('$name: every row shown compactly with its own action', (tester) async {
        final h = _Harness(matches: _FakeMatchRepository([UniversalMatchResult(dealId: 'k1', matches: rows)]));
        await h.pump(tester);
        await h.send(tester, 'chicken biryani in Vijayawada show me');
        await tester.pumpAndSettle();
        expect(cards(), findsNWidgets(3), reason: 'no preview limit for a single kind');
        expect(find.byKey(const ValueKey('askodoxCompareTab-all')), findsNothing, reason: 'one kind: no tab row');
        final first = rows.first;
        if (first.source == 'video') {
          expect(thumbs(), findsNWidgets(3));
          expect(find.text('4:10'), findsOneWidget);
        } else if (first.destinationUrl != null) {
          await tester.ensureVisible(find.byKey(ValueKey('askodoxOpen-${first.id}')));
          await tester.tap(find.byKey(ValueKey('askodoxOpen-${first.id}')));
          await _Harness.settle(tester);
          expect(h.matches.clicks, [first.destinationUrl]);
        } else {
          expect(find.byKey(ValueKey('askodoxDirections-${first.id}')), findsOneWidget, reason: 'Map / directions');
        }
      });
    }

    testWidgets('Local + Online only: both kinds as cards, no chips, no empty groups invented', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: 'k2', matches: [
          UniversalMatch(id: 'l1', title: 'Sri Biryani Point', source: 'external', segment: 'nearby_external',
              latitude: 16.51, longitude: 80.64, locationLabel: 'Benz Circle, Vijayawada'),
          UniversalMatch(id: 'o1', title: 'Biryani order page', source: 'online', destinationUrl: 'https://a.example/b'),
        ]),
      ]));
      await h.pump(tester);
      await h.send(tester, 'chicken biryani in Vijayawada show me');
      await tester.pumpAndSettle();
      _expectKind('local');
      _expectKind('online');
      expect(find.byKey(const ValueKey('askodoxCompareTab-all')), findsNothing);
      for (final kind in ['videos', 'deals']) {
        expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxKind-$kind-')),
            findsNothing, reason: kind);
      }
    });
  });

  group('production replay (exact production JSON + decisions)', () {
    testWidgets('Telugu YouTube ask: real video cards (thumbnail, title, channel) + online links + in-app playback',
        (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([_productionResult('discover_biryani_videos.json')]),
        assistant: _Assistant((_) => {
              'reply': 'సరే, నిజమైన వీడియోలు, రివ్యూలు వెతుకుతున్నాను -- ఫలితాలు కింద కనిపిస్తాయి.',
              'domain': 'PRODUCT', 'transactional': true, 'action': 'search_videos', 'confidence': 0.95,
              'source': 'universal_ai', 'entities': {'subject': 'Vijayawada chicken biryani', 'location': 'Vijayawada'},
            }),
      );
      await h.pump(tester, locale: 'te');
      await h.send(tester, 'Vijayawada chicken biryani YouTube videos చూపించు');
      await tester.pumpAndSettle();
      expect(h.matches.deals, isNotEmpty, reason: 'discovery ran');
      const thumb = ValueKey('askodoxVideoThumb-video-yt-0-P8NlIQPsXNY');
      expect(find.byKey(thumb), findsOneWidget, reason: 'YouTube card with thumbnail');
      expect(find.textContaining('Full Bucket Biryani Unboxing'), findsWidgets, reason: 'video title');
      expect(find.text('Chetana Foods'), findsWidgets, reason: 'channel');
      expect(find.textContaining('KG BIRYANI in Tulasi Nagar'), findsWidgets, reason: 'online link card');
      await tester.ensureVisible(find.byKey(thumb));
      await tester.tap(find.byKey(thumb));
      await tester.pumpAndSettle();
      expect(find.byType(AskodoxVideoViewerScreen), findsOneWidget, reason: 'plays in ASKODOX');
      expect(h.embeddedVideos.single.toString(), startsWith('https://www.youtube-nocookie.com/embed/P8NlIQPsXNY'));
    });

    // ROOT CAUSE of "no links since ~1276/1277" (production logs: the phone sent
    // POST /api/in-app/assistant then POST /api/products/mine, never /deals):
    // with the Seller role saved on the device, every search was rewritten into
    // a SELL deal and published as a listing -- text reply, no results.
    for (final (lang, text, decision, fixture, visible) in [
      ('te', 'Vijayawada chicken biryani YouTube videos చూపించు', {
        'reply': 'సరే, నిజమైన వీడియోలు, రివ్యూలు వెతుకుతున్నాను -- ఫలితాలు కింద కనిపిస్తాయి.',
        'domain': 'PRODUCT', 'transactional': true, 'action': 'search_videos', 'confidence': 0.95,
        'source': 'universal_ai', 'entities': {'subject': 'Vijayawada chicken biryani', 'location': 'Vijayawada'},
      }, 'discover_biryani_videos.json', 'Full Bucket Biryani Unboxing'),
      ('en', 'AC repair near me', {
        'reply': 'I can help you find AC repair services in Vijayawada.', 'domain': 'SERVICE', 'transactional': true,
        'action': 'search_service', 'confidence': 0.95, 'source': 'universal_ai',
        'entities': {'subject': 'AC repair', 'location': 'Vijayawada'},
      }, 'discover_ac_repair.json', 'AC Repair & Service in Vijaywada'),
    ]) {
      testWidgets('Seller role saved on the phone: a search ($lang) still searches and shows links, never lists',
          (tester) async {
        final h = _Harness(
          matches: _FakeMatchRepository([_productionResult(fixture)]),
          assistant: _Assistant((_) => decision),
        );
        await h.pump(tester, locale: lang);
        ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)))
            .read(askodoxRoleProvider.notifier)
            .setActive(AskodoxUserRole.seller);
        await _Harness.settle(tester);
        await h.send(tester, text);
        await tester.pumpAndSettle();
        if (h.matches.deals.isEmpty && h.listings.listed.isEmpty) {
          await h.send(tester, lang == 'te' ? 'చూపించు' : 'show me');
          await tester.pumpAndSettle();
        }
        expect(h.listings.listed, isEmpty, reason: 'a search is never published as the seller\'s listing');
        expect(h.matches.deals, isNotEmpty, reason: 'the search ran');
        expect(h.matches.deals.last.intent, isNot(DealIntent.sell));
        expect(find.textContaining(visible), findsWidgets, reason: 'real result cards are visible');
      });
    }

    testWidgets('Seller describing their own goods still creates a listing (seller flow intact)', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 's1', matches: [])]),
        assistant: _Assistant((_) => {
              'reply': 'Great, I can list your fresh tomatoes.', 'domain': 'PRODUCT', 'transactional': true,
              'action': 'list_product', 'confidence': 0.9, 'source': 'universal_ai',
              'entities': {'subject': 'tomatoes', 'quantity': 50, 'unit': 'kg', 'price': 30},
            }),
      );
      await h.pump(tester);
      ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)))
          .read(askodoxRoleProvider.notifier)
          .setActive(AskodoxUserRole.seller);
      await _Harness.settle(tester);
      await h.send(tester, '50 kg fresh tomatoes at 30 rupees per kg');
      await tester.pumpAndSettle();
      final yes = find.byKey(const Key('askodoxChatConfirm-listing-yes'));
      for (var i = 0; i < 4 && yes.evaluate().isEmpty; i++) {
        await h.send(tester, 'Vuyyuru');
        await tester.pumpAndSettle();
      }
      // Owner 2026-12-11 (design §4.1 C6): the listing is put up only on the seller's yes.
      expect(h.listings.listed, isEmpty, reason: 'nothing is listed before the yes');
      await tester.ensureVisible(yes);
      await tester.tap(yes);
      await _Harness.settle(tester);
      expect(h.listings.listed, isNotEmpty, reason: 'a seller offering goods is still listed');
    });

    for (final (lang, text, reply) in [
      ('en', 'AC repair near me', 'I can help you find AC repair services in Vijayawada. What type of AC is it, or what issue are you facing?'),
      ('te', 'AC రిపేర్ కావాలి', 'విజయవాడలో AC రిపేర్ సర్వీస్ కోసం వివరాలు వెతుకుతున్నాను.'),
    ]) {
      testWidgets('service ask ($lang): real online result cards with links appear', (tester) async {
        final h = _Harness(
          matches: _FakeMatchRepository([_productionResult('discover_ac_repair.json')]),
          assistant: _Assistant((_) => {
                'reply': reply, 'domain': 'SERVICE', 'transactional': true, 'action': 'search_service',
                'confidence': 0.95, 'source': 'universal_ai',
                'entities': {'subject': 'AC repair', 'category': 'appliance repair', 'location': 'Vijayawada'},
              }),
        );
        await h.pump(tester, locale: lang);
        await h.send(tester, text);
        await tester.pumpAndSettle();
        // A detail question may come first; "show me" must then show the cards.
        if (h.matches.deals.isEmpty) {
          await h.send(tester, lang == 'te' ? 'చూపించు' : 'show me');
          await tester.pumpAndSettle();
        }
        expect(h.matches.deals, isNotEmpty, reason: 'discovery ran');
        expect(find.textContaining('AC Repair & Service in Vijaywada'), findsWidgets, reason: 'online card');
        expect(find.textContaining('Professional AC service'), findsWidgets);
      });
    }
  });

  // Real-content video proof (opt-in; run by .github/workflows/
  // video-real-content-proof.yml): the rows, thumbnails, explanations and
  // AI answers are the REAL ones that run captured.
  //   ASKODOX_VIDEO_PROOF=<dir with proof.json, thumbs.json, thumbs/>
  //   flutter test --update-goldens --plain-name "Real video proof"
  testWidgets('Real video proof render: search, videos, watch, ask, next step (EN + TE)',
      skip: !Platform.environment.containsKey('ASKODOX_VIDEO_PROOF'), (tester) async {
    final dir = Platform.environment['ASKODOX_VIDEO_PROOF']!;
    final proof = jsonDecode(File('$dir/proof.json').readAsStringSync()) as Map<String, dynamic>;
    final thumbs = jsonDecode(File('$dir/thumbs.json').readAsStringSync()) as Map<String, dynamic>;
    final out = Directory('$dir/renders')..createSync(recursive: true);
    Future<void> font(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files.where((f) => File(f).existsSync())) {
        loader.addFont(File(f).readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await loader.load();
    }

    final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? '/root/sdk/flutter';
    final fonts = '$flutterRoot/bin/cache/artifacts/material_fonts';
    final telugu = Platform.environment['ASKODOX_TELUGU_FONT'] ?? '$dir/NotoSansTelugu-Regular.ttf';
    await tester.runAsync(() async {
      // Telugu glyphs come from Noto Sans Telugu in the same family.
      await font('Roboto', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf',
          '$fonts/Roboto-Black.ttf']);
      await font('NotoSansTelugu', [telugu]);
      await font('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
      // Real thumbnails, pre-decoded into the image cache under their URLs.
      for (final entry in thumbs.entries) {
        final file = File('$dir/thumbs/${entry.value}');
        if (!file.existsSync()) continue;
        try {
          final codec = await ui.instantiateImageCodec(file.readAsBytesSync());
          final frame = await codec.getNextFrame();
          PaintingBinding.instance.imageCache.putIfAbsent(
              NetworkImage(entry.key), () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: frame.image))));
        } catch (_) {
          // an undecodable image keeps the card's normal fallback
        }
      }
    });
    Future<void> shot(String name) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await _Harness.settle(tester);
      }
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile(Uri.file('${out.path}/$name.png')));
    }

    // Scroll a target to the middle of its list (not under a header) before tapping.
    Future<void> centre(Finder target) async {
      await tester.runAsync(() => Scrollable.ensureVisible(tester.element(target.first), alignment: 0.5));
      await tester.pumpAndSettle();
    }

    for (final label in ['electronics', 'electronics-te', 'service']) {
      final c = (proof['cases'] as List).cast<Map<String, dynamic>>().firstWhere((c) => c['label'] == label,
          orElse: () => <String, dynamic>{});
      final videos = (c['videos'] as List? ?? const []).cast<Map<String, dynamic>>();
      if (videos.isEmpty) continue;
      final te = c['language'] == 'te';
      final videoMatches = [
        for (final v in videos)
          UniversalMatch.fromJson({
            ...v, 'id': 'video-${v['video_id']}', 'source': 'video', 'match_source': 'video', 'segment': 'video',
            'subtitle': null,
          }),
      ];
      final nextOptions = [
        for (final (i, o) in ((c['next'] as Map?)?['options'] as List? ?? const []).cast<Map<String, dynamic>>().indexed)
          UniversalMatch.fromJson({...o, 'id': 'next-$i', 'source': o['match_source'] ?? 'online'}),
      ];
      final ai = (c['ai'] as Map?)?.cast<String, dynamic>() ?? const {};
      final h = _Harness(
        matches: _FakeMatchRepository([
          UniversalMatchResult(dealId: 'proof-$label', matches: videoMatches, sourceStatus: const {'videos': 'ok'}),
          UniversalMatchResult(dealId: 'proof-$label-next', matches: nextOptions,
              sourceStatus: ((c['next'] as Map?)?['status'] as Map?)?.map((k, v) => MapEntry('$k', '$v')) ??
                  const {}),
        ]),
        // The REAL production AI decisions captured by the proof run: for
        // the search message itself and for "tell me more about this video".
        assistant: _Assistant((message) => message.contains('Option the user is asking about')
            ? {'reply': ai['reply'] ?? '', 'domain': 'PRODUCT', 'transactional': false, 'source': 'universal_ai'}
            : message.trim() == (c['text'] as String).trim()
                ? (c['search_decision'] as Map?)?.cast<String, Object?>()
                : null),
      );
      h.api = _ProofApi(c['explain'] as Map<String, dynamic>?);
      h.theme = ThemeData(fontFamily: 'Roboto', fontFamilyFallback: const ['NotoSansTelugu'], useMaterial3: true);
      await h.pump(tester, locale: te ? 'te' : 'en');
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      // The phone's location (as in the real app); discovery is local-first.
      final scope = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
      await tester.runAsync(() => scope.read(locationControllerProvider.notifier).selectManualLocation(
          const BuyerSavedLocation(id: 'proof', name: 'Vijayawada', address: 'Vijayawada, Andhra Pradesh',
              point: GeoPoint(16.5062, 80.648), type: SavedLocationType.custom)));
      await _Harness.settle(tester);
      await h.send(tester, c['text'] as String);
      await shot('${label}_1_search_videos');
      final thumb = find.byKey(ValueKey('askodoxVideoThumb-video-${videos.first['video_id']}'));
      expect(thumb, findsWidgets, reason: '$label: the real video must be shown for the video ask');
      await centre(thumb);
      await tester.tap(thumb);
      await tester.pumpAndSettle();
      await shot('${label}_2_watch');
      await centre(find.byKey(const Key('askodoxVideoAsk')));
      await tester.tap(find.byKey(const Key('askodoxVideoAsk')));
      await _Harness.settle(tester);
      await tester.pumpAndSettle();
      await shot('${label}_3_ask_ai_answer');
      await centre(thumb);
      await tester.tap(thumb);
      await tester.pumpAndSettle();
      final step = (c['next'] as Map?)?['step'] as String? ?? 'find_local';
      final chip = find.byKey(Key('askodoxVideoNext_$step'));
      await centre(chip);
      await tester.tap(chip);
      await _Harness.settle(tester);
      await tester.pumpAndSettle();
      await shot('${label}_4_next_step_options');
      expect(h.matches.deals, hasLength(2), reason: 'the next step ran the same discovery in the same chat');
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('Main Chat voice uses the ASKODOX/Sarvam pipeline', () {
    const channel = MethodChannel('com.askodox.app/device');
    final calls = <MethodCall>[];

    /// Simulated native recorder: `levels` are the amplitudes returned by
    /// successive voiceRecordingLevel polls (one per 200 ms sample).
    void mockRecorder({
      List<int> levels = const [],
      Object? startResult = true,
      PlatformException? startError,
      String? path = '/cache/askodox_voice_1.m4a',
      Future<Object?> Function(MethodCall call)? extra,
      bool levelNullUntilStarted = false, // like the phone: no recorder = no level
    }) {
      calls.clear();
      var sample = 0;
      var recording = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'startVoiceRecording':
            if (startError != null) throw startError;
            recording = startResult == true;
            return startResult;
          case 'voiceRecordingLevel':
            if (levelNullUntilStarted && !recording) return null;
            if (sample >= levels.length) return levels.isEmpty ? 0 : levels.last;
            return levels[sample++];
          case 'stopVoiceRecording':
            return path;
          default:
            return extra == null ? null : await extra(call);
        }
      });
    }

    List<String> methods() => [for (final c in calls) c.method];
    int levelPolls() => methods().where((m) => m == 'voiceRecordingLevel').length;

    List<int> speech(Duration d, {int level = 5000}) =>
        List.filled(d.inMilliseconds ~/ 200, level);
    List<int> quiet(Duration d, {int level = 150}) =>
        List.filled(d.inMilliseconds ~/ 200, level);

    Future<void> runFor(WidgetTester tester, Duration d) async {
      for (var i = 0; i < d.inMilliseconds ~/ 200; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await _Harness.settle(tester);
    }

    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    testWidgets('centre Ask = full-screen voice conversation: a short silence ends the turn, the orb interrupts, Close ends it',
        (tester) async {
      mockRecorder(levels: [
        ...quiet(const Duration(milliseconds: 600)),
        ...speech(const Duration(seconds: 2), level: 3000),
        ...quiet(const Duration(seconds: 4)),
      ]);
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'hello askodox',
        assistant: _Assistant((_) => {
              'reply': 'Hi! How can I help?',
              'domain': 'GENERAL',
              'transactional': false,
              'confidence': 0.9,
              'source': 'universal_ai',
            }),
      );
      await h.pump(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
      container.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.action(AskodoxHubAction.voice);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('askodoxTalkMode')), findsOneWidget, reason: 'the centre Ask opens the voice conversation');
      expect(methods(), contains('startVoiceRecording'));
      await runFor(tester, const Duration(seconds: 5));
      expect(methods(), contains('stopVoiceRecording'), reason: 'a short silence after speech ends the turn by itself');
      expect(h.voice.calls, hasLength(1));
      expect(find.text('Hi! How can I help?'), findsWidgets);
      expect(methods(), contains('speakReply'));
      // Barge in: a tap on the orb stops the reply (or ends the next turn) -- the conversation goes on.
      await tester.tap(find.byKey(const Key('askodoxTalkOrb')));
      // The mic opens again after a short echo gap (askodoxTalkEchoGap, owner 2026-11-26).
      await runFor(tester, const Duration(seconds: 2));
      int starts() => methods().where((m) => m == 'startVoiceRecording').length;
      expect(starts(), greaterThanOrEqualTo(2), reason: 'ASKODOX listens again after answering');
      await tester.tap(find.byKey(const Key('askodoxTalkClose')));
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxTalkMode')), findsNothing);
      final atClose = starts();
      await runFor(tester, const Duration(seconds: 2));
      expect(starts(), atClose, reason: 'Close ends the conversation: no more listening');
    });

    testWidgets('long Telugu speech with natural pauses keeps recording through silence until Stop and replies in Telugu voice',
        (tester) async {
      mockRecorder(levels: [
        ...quiet(const Duration(milliseconds: 600)),
        // ~25 s of speech with 2-second thinking pauses: the old native loop
        // stopped at ~10 s; this must keep recording.
        for (var i = 0; i < 5; i++) ...[
          ...speech(const Duration(seconds: 3), level: 1200), // soft voice
          ...quiet(const Duration(seconds: 2), level: 400),
        ],
        ...quiet(const Duration(seconds: 9)), // a long pause: must NOT end the turn
      ]);
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'నాకు విజయవాడలో చికెన్ కావాలి',
        assistant: _Assistant((_) => {
              'reply': 'సరే, ఎంత చికెన్ కావాలి?',
              'domain': 'FOOD',
              'transactional': false,
              'confidence': 0.9,
              'source': 'universal_ai',
            }),
      );
      await h.pump(tester, locale: 'te');
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 20));
      expect(methods(), isNot(contains('stopVoiceRecording')),
          reason: 'still speaking at 20 s: no premature stop');

      await runFor(tester, const Duration(seconds: 17));
      expect(methods(), isNot(contains('stopVoiceRecording')), reason: 'no auto-stop on silence: the mic stays on until Stop');
      await _stopVoice(tester);

      expect(methods(), isNot(contains('startVoiceSearch')), reason: 'never the system recognizer');
      expect(methods().where((m) => m == 'stopVoiceRecording'), hasLength(1));
      expect(levelPolls(), greaterThan(125), reason: 'recorded for well over 25 seconds');
      expect(h.voice.calls.single, ('/cache/askodox_voice_1.m4a', 'te'));
      expect(find.text('నాకు విజయవాడలో చికెన్ కావాలి'), findsOneWidget);
      final speak = calls.lastWhere((c) => c.method == 'speakReply');
      expect((speak.arguments as Map)['text'], 'సరే, ఎంత చికెన్ కావాలి?');
      expect((speak.arguments as Map)['languageCode'], 'te');
    });

    testWidgets('60 s of continuous Telugu speech records to the end and the full transcript is answered in Telugu voice',
        (tester) async {
      // Build 1241: ~35 s of Telugu became one word. The recording must run
      // for the whole utterance, finalize once, and hand the complete file
      // (not a chunk) to STT; the complete transcript drives the reply.
      mockRecorder(levels: [
        ...quiet(const Duration(milliseconds: 600)),
        for (var i = 0; i < 12; i++) ...[
          ...speech(const Duration(seconds: 4), level: 2400),
          ...quiet(const Duration(seconds: 1), level: 300), // breaths, not silence
        ],
        ...quiet(const Duration(seconds: 9)), // a long pause: must NOT end the turn
      ]);
      const longTranscript = 'నాకు విజయవాడలో రేపు ఉదయం పది గంటలకు రెండు కిలోల చికెన్ కావాలి '
          'స్కిన్‌లెస్ కర్రీ కట్ కావాలి డెలివరీ మా ఇంటికి కావాలి ధర ఎంత అవుతుందో కూడా చెప్పండి';
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: longTranscript,
        assistant: _Assistant((_) => {
              'reply': 'సరే, రెండు కిలోల స్కిన్‌లెస్ కర్రీ కట్ చికెన్ కోసం చూస్తున్నాను.',
              'domain': 'FOOD',
              'transactional': false,
              'confidence': 0.9,
              'source': 'universal_ai',
            }),
      );
      await h.pump(tester, locale: 'te');
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 58));
      expect(methods(), isNot(contains('stopVoiceRecording')), reason: 'still speaking at 58 s');

      await runFor(tester, const Duration(seconds: 15));
      expect(methods(), isNot(contains('stopVoiceRecording')), reason: 'no auto-stop on silence: the mic stays on until Stop');
      await _stopVoice(tester);

      expect(methods().where((m) => m == 'stopVoiceRecording'), hasLength(1), reason: 'finalized exactly once');
      expect(methods(), isNot(contains('cancelVoiceRecording')), reason: 'audio kept, not discarded');
      expect(levelPolls(), greaterThan(290), reason: 'recorded for the full ~60 s');
      expect(h.voice.calls.single, ('/cache/askodox_voice_1.m4a', 'te'), reason: 'the one complete file reaches STT');
      expect(find.text(longTranscript), findsOneWidget, reason: 'the full transcript, not the last word');
      final speak = calls.lastWhere((c) => c.method == 'speakReply');
      expect((speak.arguments as Map)['text'], 'సరే, రెండు కిలోల స్కిన్‌లెస్ కర్రీ కట్ చికెన్ కోసం చూస్తున్నాను.');
      expect((speak.arguments as Map)['languageCode'], 'te');
    });

    testWidgets('English question gets an English voice reply even in the Telugu UI',
        (tester) async {
      mockRecorder(levels: [
        ...quiet(const Duration(milliseconds: 600)),
        ...speech(const Duration(seconds: 12)),
        ...quiet(const Duration(seconds: 9)), // a long pause: must NOT end the turn
      ]);
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'I want to know the best time to visit Araku valley',
        assistant: _Assistant((_) => {
              'reply': 'October to March is the best time to visit Araku.',
              'domain': 'GENERAL',
              'transactional': false,
              'confidence': 0.9,
              'source': 'universal_ai',
            }),
      );
      await h.pump(tester, locale: 'te');
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 23));
      expect(methods(), isNot(contains('stopVoiceRecording')), reason: 'no auto-stop on silence: the mic stays on until Stop');
      await _stopVoice(tester);

      final speak = calls.lastWhere((c) => c.method == 'speakReply');
      expect((speak.arguments as Map)['languageCode'], 'en');
      expect((speak.arguments as Map)['text'], 'October to March is the best time to visit Araku.');
    });

    testWidgets('pressing Stop ends the recording immediately and sends it', (tester) async {
      mockRecorder(levels: speech(const Duration(seconds: 60)));
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'I need AC repair',
      );
      await h.pump(tester);
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 3));
      // Owner 2026-12-15: the bar's wave says it is listening; no second box above it.
      expect(_micListening, findsOneWidget);
      expect(find.byKey(const Key('askodoxComposerReading')), findsNothing);

      await _tapVoice(tester);
      await _Harness.settle(tester);

      expect(methods(), contains('stopVoiceRecording'));
      expect(h.voice.calls, hasLength(1));
      expect(find.text('I need AC repair'), findsOneWidget);
    });

    testWidgets('Claude-style bar: the square Stop puts the words in the box to fix; nothing is sent', (tester) async {
      mockRecorder(levels: speech(const Duration(seconds: 60)));
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), voiceTranscript: 'I need AC repair');
      await h.pump(tester);
      await tester.enterText(find.byType(TextField), 'Vijayawada');
      await tester.pump();
      // Idle bar: + · words · eye · mic · Talk -> with words the round button is Send.
      expect(find.byKey(const Key('askodoxComposerSend')), findsOneWidget);
      expect(find.byKey(const Key('askodoxComposerTalk')), findsNothing);
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 2));
      expect(find.byKey(const Key('askodoxComposerReading')), findsNothing, reason: 'no words heard yet = no box above');
      expect(find.byKey(const Key('askodoxComposerRecCancel')), findsOneWidget);
      expect(find.byKey(const Key('askodoxComposerRecSend')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxComposerRecStop')));
      await _Harness.settle(tester);

      expect(methods(), contains('stopVoiceRecording'));
      expect(h.voice.calls, hasLength(1));
      expect(h.assistant.requests, isEmpty, reason: 'Stop never sends');
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Vijayawada I need AC repair');
      expect(find.byKey(const Key('askodoxComposerReading')), findsNothing);
    });

    testWidgets('as in the real app (no companion in the chat): the wave is the one listening cue', (tester) async {
      final before = askodoxCompanionInChatOn;
      askodoxCompanionInChatOn = false;
      addTearDown(() => askodoxCompanionInChatOn = before);
      mockRecorder(levels: speech(const Duration(seconds: 60)));
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      await tester.tap(find.byKey(const Key('askodoxComposerMic')));
      await runFor(tester, const Duration(seconds: 2));
      expect(_micListening, findsOneWidget);
      expect(find.textContaining('Listening…'), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxVoiceCancel')));
      await _Harness.settle(tester);
    });

    testWidgets('Claude-style bar: the empty box shows Talk, and Talk opens the hands-free voice talk', (tester) async {
      mockRecorder(levels: speech(const Duration(seconds: 60)));
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      expect(find.byKey(const Key('askodoxComposerTalk')), findsOneWidget);
      expect(find.byKey(const Key('askodoxComposerSend')), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxComposerTalk')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('askodoxTalkMode')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxTalkClose')));
      await _Harness.settle(tester);
    });

    // Speed fix 4 (2026-12-11): the mic shows the words while the person speaks (the phone's own recogniser) and
    // sends them at once; the recording + server read stays as the fallback.
    group('live mic', () {
      const phoneOs = MethodChannel('com.askodox.app/phone_os');
      final os = <MethodCall>[];

      void mockPhone({bool liveOk = true}) {
        os.clear();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneOs, (call) async {
          os.add(call);
          if (call.method == 'wakeStart') return (call.arguments as Map)['live'] == true ? liveOk : true;
          if (call.method == 'wakeAvailable') return true;
          if (call.method == 'wakeFinish') return true;
          return null;
        });
      }

      Future<void> native(WidgetTester tester, String method, Object? args) async {
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
            phoneOs.name, const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)), (_) {});
        await tester.pump();
      }

      bool liveStarted() => os.any((c) => c.method == 'wakeStart' && (c.arguments as Map)['live'] == true);

      setUp(() => askodoxResetLiveMicForTest(ready: true));
      tearDown(() {
        askodoxResetLiveMicForTest();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneOs, null);
      });

      testWidgets('words appear while speaking; Stop sends them with no recording and no server read', (tester) async {
        mockRecorder(levels: speech(const Duration(seconds: 60)));
        mockPhone();
        final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), voiceTranscript: 'NOT USED');
        await h.pump(tester);
        await _tapVoice(tester);
        await tester.pump(const Duration(milliseconds: 400)); // the ear lets go of the mic first
        expect(liveStarted(), isTrue, reason: "the phone's recogniser listens");
        expect(methods(), isNot(contains('startVoiceRecording')), reason: 'nothing is recorded for upload');

        await native(tester, 'wake', {'text': 'I need', 'final': false});
        expect(find.byKey(const Key('askodoxVoiceLiveWords')), findsOneWidget);
        expect(find.text('I need'), findsOneWidget, reason: 'the words show while the person speaks');
        await native(tester, 'wakeLevel', 8.0);
        await native(tester, 'wake', {'text': 'I need AC repair', 'final': true});
        await native(tester, 'wake', {'text': 'today', 'final': false});
        await runFor(tester, const Duration(seconds: 1));
        expect(find.text('I need AC repair today'), findsOneWidget);

        await _tapVoice(tester); // Stop: the phone finishes the phrase in progress
        expect(os.where((c) => c.method == 'wakeFinish'), isNotEmpty);
        await native(tester, 'wake', {'text': 'today please', 'final': true});
        await _Harness.settle(tester);
        expect(h.voice.calls, isEmpty, reason: 'no 2-3 s server read');
        expect(methods(), isNot(contains('stopVoiceRecording')));
        expect(os.where((c) => c.method == 'wakeStop'), isNotEmpty, reason: 'the recogniser lets go of the mic');
        expect(h.assistant.requests, hasLength(1));
        expect(find.text('I need AC repair today please'), findsOneWidget,
            reason: "sent as the chat turn, with the phone's final words");
        expect(find.byKey(const Key('askodoxVoiceLiveWords')), findsNothing);
      });

      // Owner phone 2026-12-14 ("the Talk button does nothing"): the phone's recogniser never answered, the talk
      // screen said "listening" for ever, and after closing it every later Talk tap was ignored.
      testWidgets('Talk: a recogniser that never answers -> old recording; Close is at once; Talk opens again',
          (tester) async {
        mockRecorder(levels: speech(const Duration(seconds: 60)));
        final never = Completer<Object?>();
        os.clear();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(phoneOs, (call) {
          os.add(call);
          if (call.method == 'wakeStart' || call.method == 'wakeStop') return never.future;
          return Future<Object?>.value(true);
        });
        final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
        await h.pump(tester);
        await tester.tap(find.byKey(const Key('askodoxComposerTalk')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('askodoxTalkMode')), findsOneWidget);
        expect(liveStarted(), isTrue);
        await runFor(tester, const Duration(seconds: 5));
        expect(methods(), contains('startVoiceRecording'), reason: 'no answer in 4 s = this turn records the old way');

        await tester.tap(find.byKey(const Key('askodoxTalkClose')));
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const Key('askodoxTalkMode')), findsNothing, reason: 'Close never waits for the phone');
        await runFor(tester, const Duration(seconds: 4));

        await tester.tap(find.byKey(const Key('askodoxComposerTalk')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('askodoxTalkMode')), findsOneWidget, reason: 'a later Talk tap opens it again');
        await tester.tap(find.byKey(const Key('askodoxTalkClose')));
        await _Harness.settle(tester);
        await runFor(tester, const Duration(seconds: 6));
      });

      testWidgets("the phone's recogniser fails before any word: the same turn records and the server reads it",
          (tester) async {
        mockRecorder(levels: speech(const Duration(seconds: 60)), levelNullUntilStarted: true);
        mockPhone();
        final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), voiceTranscript: 'I need AC repair');
        await h.pump(tester);
        await _tapVoice(tester);
        await tester.pump(const Duration(milliseconds: 400)); // the ear lets go of the mic first
        expect(liveStarted(), isTrue);
        await native(tester, 'wakeError', 8); // busy: one blip is retried by the phone, no fallback yet
        expect(methods(), isNot(contains('startVoiceRecording')));
        await native(tester, 'wakeError', 13); // language not available on this phone
        await runFor(tester, const Duration(seconds: 1));
        expect(methods(), contains('startVoiceRecording'), reason: 'falls back inside the same mic turn');
        expect(_micListening, findsOneWidget);
        await _tapVoice(tester);
        await _Harness.settle(tester);
        expect(h.voice.calls, hasLength(1));
        expect(find.text('I need AC repair'), findsOneWidget);
        expect(askodoxLiveMicReady, isFalse, reason: 'later turns go straight to the recording');
      });

      testWidgets('no recogniser on the phone: the mic records the old way', (tester) async {
        mockRecorder(levels: speech(const Duration(seconds: 60)));
        mockPhone(liveOk: false);
        final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), voiceTranscript: 'I need AC repair');
        await h.pump(tester);
        await _tapVoice(tester);
        await runFor(tester, const Duration(seconds: 2));
        expect(methods(), contains('startVoiceRecording'));
        await _tapVoice(tester);
        await _Harness.settle(tester);
        expect(h.voice.calls, hasLength(1));
        expect(find.text('I need AC repair'), findsOneWidget);
      });

      testWidgets('voice conversation: a finished phrase is answered by itself', (tester) async {
        mockRecorder(levels: speech(const Duration(seconds: 60)));
        mockPhone();
        final h = _Harness(
          matches: _FakeMatchRepository([StateError('unused')]),
          voiceTranscript: 'NOT USED',
          assistant: _Assistant((_) => {
                'reply': 'Hi! How can I help?',
                'domain': 'GENERAL',
                'transactional': false,
                'confidence': 0.9,
                'source': 'universal_ai',
              }),
        );
        await h.pump(tester);
        final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
        container.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.action(AskodoxHubAction.voice);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(liveStarted(), isTrue);
        await native(tester, 'wake', {'text': 'hello', 'final': true});
        await tester.pump(const Duration(milliseconds: 500));
        await native(tester, 'wake', {'text': 'askodox', 'final': false}); // still speaking: wait
        await tester.pump(const Duration(milliseconds: 600));
        expect(h.assistant.requests, isEmpty);
        await native(tester, 'wake', {'text': 'askodox', 'final': true});
        await tester.pump(const Duration(milliseconds: 1000));
        await _Harness.settle(tester);
        expect((h.assistant.requests.single['message'] ?? h.assistant.requests.single.toString()).toString(),
            contains('hello askodox'));
        expect(h.voice.calls, isEmpty);
        expect(h.assistant.requests, hasLength(1));
        expect(find.text('Hi! How can I help?'), findsWidgets);
        await tester.tap(find.byKey(const Key('askodoxTalkClose')));
        await _Harness.settle(tester);
      });
    });

    testWidgets('no speech yet: the mic keeps listening (no timeout) until the user stops or cancels', (tester) async {
      mockRecorder(levels: quiet(const Duration(seconds: 40)));
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 30));
      expect(methods(), isNot(contains('cancelVoiceRecording')), reason: 'no no-speech timeout');
      expect(methods(), isNot(contains('stopVoiceRecording')));
      expect(_micListening, findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxVoiceCancel')));
      await _Harness.settle(tester);

      expect(methods(), contains('cancelVoiceRecording'));
      expect(h.voice.calls, isEmpty);
      expect(h.assistant.requests, isEmpty);
    });

    testWidgets('typed text + voice are ONE draft; Send while recording stops and sends both (nothing lost)',
        (tester) async {
      mockRecorder(levels: speech(const Duration(seconds: 60)));
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'విజయవాడలో కావాలి',
      );
      await h.pump(tester, locale: 'te');
      await tester.enterText(find.byType(TextField), 'స్ప్లిట్ AC');
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 3));
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await _Harness.settle(tester);

      expect(methods().where((m) => m == 'stopVoiceRecording'), hasLength(1), reason: 'Send finished the recording');
      expect(methods(), isNot(contains('cancelVoiceRecording')), reason: 'the pending speech is transcribed, not dropped');
      expect(h.voice.calls, hasLength(1));
      expect(find.text('స్ప్లిట్ AC విజయవాడలో కావాలి'), findsOneWidget, reason: 'typed + spoken in one message');
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    });

    testWidgets('cancel discards the recording without sending anything', (tester) async {
      mockRecorder(levels: speech(const Duration(seconds: 60)));
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 2));
      await tester.tap(find.byKey(const Key('askodoxVoiceCancel')));
      await _Harness.settle(tester);

      expect(methods(), contains('cancelVoiceRecording'));
      expect(methods(), isNot(contains('stopVoiceRecording')));
      expect(h.voice.calls, isEmpty);
      // Back to idle: the voice panel (and its stop hint) is gone.
      expect(find.byKey(const Key('askodoxVoiceStopHint')), findsNothing);
      expect(find.byKey(const Key('askodoxVoiceElapsed')), findsNothing);
    });

    testWidgets('microphone permission denied shows a clear error and no fallback recognizer',
        (tester) async {
      mockRecorder(startError: PlatformException(code: 'mic_denied'));
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      await _tapVoice(tester);
      await _Harness.settle(tester);

      expect(find.textContaining('Microphone permission is off'), findsOneWidget);
      expect(methods(), ['startVoiceRecording']);
      expect(h.voice.calls, isEmpty);
    });

    testWidgets('transcription failure is reported and nothing is sent', (tester) async {
      mockRecorder(levels: [
        ...quiet(const Duration(milliseconds: 600)),
        ...speech(const Duration(seconds: 2)),
        ...quiet(const Duration(seconds: 9)), // a long pause: must NOT end the turn
      ]);
      final failing = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await failing.pump(tester);
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 13));
      expect(methods(), isNot(contains('stopVoiceRecording')), reason: 'no auto-stop on silence: the mic stays on until Stop');
      await _stopVoice(tester);
      expect(find.textContaining('could not understand'), findsOneWidget);
      expect(failing.assistant.requests, isEmpty);
    });

    testWidgets('reply follows the input (owner rule 2026-10-29): a voice turn is spoken, later typed turns stay text',
        (tester) async {
      mockRecorder(levels: speech(const Duration(seconds: 60)));
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), voiceTranscript: 'hello');
      await h.pump(tester);
      await h.send(tester, 'hi there');
      expect(methods(), isNot(contains('speakReply')), reason: 'a typed turn is not spoken');
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 2));
      await _stopVoice(tester);
      final spokenAfterVoice = methods().where((m) => m == 'speakReply').length;
      // Owner 2026-11-25 (speed): the first spoken part is short (<= 90 chars), so one reply may be spoken in parts.
      expect(spokenAfterVoice, greaterThanOrEqualTo(1), reason: 'the voice turn is answered in voice');
      await h.send(tester, 'and what about tomorrow');
      expect(methods().where((m) => m == 'speakReply').length, spokenAfterVoice,
          reason: 'speaking once must not switch later typed turns to voice');
    });

    testWidgets('typing a new message interrupts a spoken reply', (tester) async {
      mockRecorder();
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      await h.send(tester, 'hello');
      expect(methods(), contains('stopSpeaking'));
      expect(methods(), isNot(contains('speakReply')), reason: 'typed turns are not spoken');
    });

    testWidgets('Listening panel shows live level bars driven by real amplitude and a separate Stop',
        (tester) async {
      mockRecorder(levels: [
        ...quiet(const Duration(milliseconds: 600)),
        ...speech(const Duration(seconds: 2), level: 200),
        ...speech(const Duration(seconds: 3), level: 9000),
        ...speech(const Duration(seconds: 30), level: 9000),
      ]);
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      await h.pump(tester);
      await _tapVoice(tester);
      await tester.pump();
      expect(_micListening, findsOneWidget);

      double lastBar() => tester.getSize(find.byKey(const ValueKey('askodoxLevelBar-23'))).height;
      Future<void> samples(int n) async {
        for (var i = 0; i < n; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        await tester.pump(const Duration(milliseconds: 200)); // bar animation
      }

      await samples(11); // 3 calibration + 8 soft (200) samples
      expect(_micListening, findsOneWidget);
      final quietHeight = lastBar();
      await samples(4); // now loud (9000) speech
      final loudHeight = lastBar();
      expect(loudHeight, greaterThan(quietHeight + 10), reason: 'bars react to the speaker');
      expect(find.byKey(const Key('askodoxVoiceStop')), findsOneWidget);

      await tester.tap(find.byKey(const Key('askodoxVoiceStop')));
      await _Harness.settle(tester);
      expect(methods(), contains('stopVoiceRecording'));
    });

    testWidgets('Listening → Understanding → Thinking → Speaking → idle, with Sarvam Bulbul reply audio',
        (tester) async {
      final playing = Completer<Object?>();
      mockRecorder(
        levels: [
          ...quiet(const Duration(milliseconds: 600)),
          ...speech(const Duration(seconds: 2)),
          ...quiet(const Duration(seconds: 9)), // a long pause: must NOT end the turn
        ],
        extra: (call) async => call.method == 'playReplyAudio' ? playing.future : null,
      );
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'hello ASKODOX',
        assistant: _Assistant((_) => {
              'reply': 'Hello! How can I help?',
              'domain': 'GENERAL',
              'transactional': false,
              'confidence': 0.9,
              'source': 'universal_ai',
            }),
      );
      h.voice.hold = Completer<void>();
      h.assistant.hold = Completer<void>();
      h.replySpeech.audio = Uint8List.fromList([79, 103, 103, 83]);
      await h.pump(tester);
      final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;

      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 1));
      expect(_micListening, findsOneWidget);

      await runFor(tester, const Duration(seconds: 10));
      expect(_micListening, findsOneWidget, reason: 'silence never ends the turn');
      await tester.tap(find.byKey(const Key('askodoxVoiceStop')));
      await tester.pump();
      expect(find.byKey(const Key('askodoxComposerReading-wait')), findsOneWidget, reason: 'the bar waits with a spinner');

      h.voice.hold!.complete();
      await _Harness.settle(tester);
      // Owner 2026-11-19: no "Thinking…" wait text while the answer is coming.
      expect(find.text('Thinking…'), findsNothing);

      h.assistant.hold!.complete();
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsOneWidget);
      final play = calls.lastWhere((c) => c.method == 'playReplyAudio');
      expect((play.arguments as Map)['bytes'], [79, 103, 103, 83]);
      expect(methods(), isNot(contains('speakReply')), reason: 'Sarvam audio, not device TTS');
      expect(h.replySpeech.calls.single, ('Hello! How can I help?', 'en'));

      playing.complete(true);
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxVoicePanel')), findsNothing);
      expect(state.lastReplyVoiceEngine, 'sarvam_bulbul_v3');
    });

    testWidgets('without Sarvam audio the reply falls back to device TTS and says so', (tester) async {
      mockRecorder(levels: [
        ...quiet(const Duration(milliseconds: 600)),
        ...speech(const Duration(seconds: 2)),
        ...quiet(const Duration(seconds: 9)), // a long pause: must NOT end the turn
      ]);
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'నమస్తే',
        assistant: _Assistant((_) => {
              'reply': 'నమస్తే! మీకు ఏమి కావాలి?',
              'domain': 'GENERAL',
              'transactional': false,
              'confidence': 0.9,
              'source': 'universal_ai',
            }),
      );
      await h.pump(tester, locale: 'te');
      final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 13));
      expect(methods(), isNot(contains('stopVoiceRecording')), reason: 'no auto-stop on silence: the mic stays on until Stop');
      await _stopVoice(tester);

      expect(h.replySpeech.calls.single.$2, 'te');
      final speak = calls.lastWhere((c) => c.method == 'speakReply');
      expect((speak.arguments as Map)['languageCode'], 'te');
      expect(state.lastReplyVoiceEngine, 'device');
    });

    testWidgets('a long voice reply is spoken chunk by chunk and its text appears as it is read', (tester) async {
      final first = Completer<Object?>();
      var plays = 0;
      mockRecorder(
        levels: speech(const Duration(seconds: 60)),
        extra: (call) async {
          if (call.method != 'playReplyAudio') return null;
          plays++;
          return plays == 1 ? first.future : true;
        },
      );
      final sentences = [
        for (var i = 1; i <= 5; i++) 'Point $i of the answer explains one more useful detail for you today.',
      ];
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        voiceTranscript: 'tell me about the protest',
        assistant: _Assistant((_) => {
              'reply': sentences.join(' '),
              'domain': 'GENERAL',
              'transactional': false,
              'confidence': 0.9,
              'source': 'universal_ai',
            }),
      );
      h.replySpeech.audio = Uint8List.fromList(List.filled(400, 1));
      await h.pump(tester);
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 2));
      await tester.tap(find.byKey(const Key('askodoxVoiceStop')));
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsOneWidget);
      expect(h.replySpeech.calls.first.$1.length, lessThan(sentences.join(' ').length),
          reason: 'the first chunk is synthesised alone -- voice starts without waiting for the whole reply');
      expect(find.textContaining(sentences.last), findsNothing, reason: 'later text appears only as it is read');
      first.complete(true);
      await _Harness.settle(tester);
      expect(plays, greaterThan(1), reason: 'one voice session, several chunks');
      expect(h.replySpeech.calls.map((c) => c.$1).join(' '), sentences.join(' '), reason: 'every word spoken once');
      expect(find.textContaining(sentences.last), findsOneWidget, reason: 'the whole reply is shown at the end');
      expect(find.byKey(const Key('askodoxVoicePanel')), findsNothing);
    });

    testWidgets('starting the mic while ASKODOX is speaking interrupts the reply', (tester) async {
      final playing = Completer<Object?>();
      mockRecorder(
        levels: [
          ...quiet(const Duration(milliseconds: 600)),
          ...speech(const Duration(seconds: 2)),
          ...quiet(const Duration(seconds: 9)), // a long pause: must NOT end the turn
          ...speech(const Duration(seconds: 60)),
        ],
        extra: (call) async {
          if (call.method == 'playReplyAudio') return playing.future;
          if (call.method == 'stopSpeaking' && !playing.isCompleted) playing.complete(false);
          return null;
        },
      );
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), voiceTranscript: 'hi');
      h.replySpeech.audio = Uint8List.fromList([1, 2, 3]);
      await h.pump(tester);
      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 13));
      expect(methods(), isNot(contains('stopVoiceRecording')), reason: 'no auto-stop on silence: the mic stays on until Stop');
      await _stopVoice(tester);
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsOneWidget);

      await _tapVoice(tester);
      await runFor(tester, const Duration(seconds: 1));
      expect(methods(), contains('stopSpeaking'));
      expect(_micListening, findsOneWidget);
    });

    testWidgets('a newer reply cuts off the older one -- never two voices, no device fallback for the old reply',
        (tester) async {
      final plays = <Completer<Object?>>[];
      mockRecorder(
        levels: const [],
        extra: (call) async {
          if (call.method == 'playReplyAudio') {
            // Native playReplyAudio stops the previous audio first: its call
            // returns false (cut off).
            for (final p in plays) {
              if (!p.isCompleted) p.complete(false);
            }
            final c = Completer<Object?>();
            plays.add(c);
            return c.future;
          }
          return null;
        },
      );
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      h.replySpeech.audio = Uint8List.fromList([1, 2, 3]);
      await h.pump(tester);
      final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;

      final first = state.speakReplyForTest('First reply') as Future<void>;
      await tester.pump();
      final second = state.speakReplyForTest('Second reply') as Future<void>;
      await tester.pump();
      await first;
      expect(methods(), isNot(contains('speakReply')),
          reason: 'the cut-off reply must not fall back to the device voice');
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsOneWidget, reason: 'the newer reply is still speaking');

      plays.last.complete(true);
      await second;
      await _Harness.settle(tester);
      expect(calls.where((c) => c.method == 'playReplyAudio'), hasLength(2));
      expect(methods(), isNot(contains('speakReply')));
      expect(state.lastReplyVoiceEngine, 'sarvam_bulbul_v3');
    });

    // Owner phone 2026-12-15: a screenshot while the reply was read ended the voice after its current part.
    for (final left in [false, true]) {
      testWidgets(left ? 'leaving the app stops the reply voice' : 'a screenshot / pop-up never cuts the reply voice short',
          (tester) async {
        final plays = <Completer<Object?>>[];
        mockRecorder(extra: (call) async {
          if (call.method == 'playReplyAudio') {
            plays.add(Completer<Object?>());
            return plays.last.future;
          }
          if (call.method == 'stopSpeaking') {
            for (final p in plays) {
              if (!p.isCompleted) p.complete(false);
            }
          }
          return null;
        });
        final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
        h.replySpeech.audio = Uint8List.fromList(List.filled(400, 1));
        await h.pump(tester);
        final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;
        final sentences = [for (var i = 1; i <= 8; i++) 'Point $i of the answer explains one more useful detail today.'];
        final speaking = state.speakReplyForTest(sentences.join(' ')) as Future<void>;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(plays, hasLength(1));
        for (final s in [
          AppLifecycleState.inactive,
          if (left) ...[AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive],
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
          await tester.pump();
        }
        for (var i = 0; i < 20; i++) {
          if (plays.isNotEmpty && !plays.last.isCompleted) plays.last.complete(true);
          await tester.pump(const Duration(milliseconds: 60));
        }
        await speaking;
        await _Harness.settle(tester);
        if (left) {
          expect(plays, hasLength(1), reason: 'nothing is read after the app was left');
        } else {
          expect(plays.length, greaterThan(1), reason: 'the rest is read too');
          expect(h.replySpeech.calls.map((c) => c.$1).join(' '), sentences.join(' '), reason: 'every word is spoken');
        }
      });
    }

    testWidgets('pause / resume Sarvam reply audio in place; never a second voice', (tester) async {
      final playing = Completer<Object?>();
      mockRecorder(extra: (call) async {
        if (call.method == 'playReplyAudio') return playing.future;
        if (call.method == 'pauseReplyAudio' || call.method == 'resumeReplyAudio') return true;
        return null;
      });
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      h.replySpeech.audio = Uint8List.fromList([1, 2, 3]);
      await h.pump(tester);
      final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;
      final speaking = state.speakReplyForTest('A long answer.') as Future<void>;
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxPauseSpeaking')));
      await tester.pump();
      expect(methods(), contains('pauseReplyAudio'));
      expect(find.byKey(const Key('askodoxResumeSpeaking')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxResumeSpeaking')));
      await tester.pump();
      expect(methods(), contains('resumeReplyAudio'));
      expect(find.byKey(const Key('askodoxPauseSpeaking')), findsOneWidget);
      playing.complete(true);
      await speaking;
      await _Harness.settle(tester);
      expect(methods(), isNot(contains('speakReply')));
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsNothing);
    });

    testWidgets('device voice: pause remembers the word reached; resume continues there with the SAME voice',
        (tester) async {
      final speaking = <Completer<Object?>>[];
      mockRecorder(extra: (call) async {
        if (call.method == 'speakReply') {
          final c = Completer<Object?>();
          speaking.add(c);
          return c.future;
        }
        if (call.method == 'stopSpeaking') {
          for (final c in speaking) {
            if (!c.isCompleted) c.complete(false);
          }
        }
        return null;
      });
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      h.replySpeech.audio = null; // no Sarvam audio -> device voice
      await h.pump(tester);
      final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;
      unawaited(state.speakReplyForTest('First part. Second part.') as Future<void>);
      await tester.pump();
      // Native word ranges: the device voice has reached "Second".
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('speechRange', {'start': 12, 'end': 18})),
          (_) {});
      await tester.tap(find.byKey(const Key('askodoxPauseSpeaking')));
      await tester.pump();
      expect(methods(), contains('stopSpeaking'));
      expect(find.byKey(const Key('askodoxResumeSpeaking')), findsOneWidget);
      final sarvamCalls = h.replySpeech.calls.length;

      await tester.tap(find.byKey(const Key('askodoxResumeSpeaking')));
      await tester.pump();
      final resumed = calls.lastWhere((c) => c.method == 'speakReply');
      expect((resumed.arguments as Map)['text'], 'Second part.');
      expect(h.replySpeech.calls.length, sarvamCalls, reason: 'resume never switches to another voice engine');
      speaking.last.complete(true);
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsNothing);
    });

    testWidgets('a video opened from the chat: the answer being read stops (2026-12-27)', (tester) async {
      final playing = Completer<Object?>();
      mockRecorder(extra: (call) async {
        if (call.method == 'playReplyAudio' && !playing.isCompleted) return playing.future;
        if (call.method == 'stopSpeaking' && !playing.isCompleted) playing.complete(false);
        return null;
      });
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), assistant: _Assistant((_) => const {}));
      h.replySpeech.audio = Uint8List.fromList([1, 2, 3]);
      await h.pump(tester);
      final home = find.byType(AskodoxPrimaryHomeScreen);
      unawaited((tester.state(home) as dynamic).speakReplyForTest('Speaking now.') as Future<void>);
      await tester.pump();
      calls.clear();
      ProviderScope.containerOf(tester.element(home)).read(askodoxDetailPagesOpenProvider.notifier).state++;
      await _Harness.settle(tester);
      expect(methods(), contains('stopSpeaking'));
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsNothing);
    });

    testWidgets('mute stops the voice and keeps later replies silent; replay speaks on request', (tester) async {
      final playing = Completer<Object?>();
      mockRecorder(extra: (call) async {
        if (call.method == 'playReplyAudio' && !playing.isCompleted) return playing.future;
        if (call.method == 'stopSpeaking' && !playing.isCompleted) playing.complete(false);
        return call.method == 'playReplyAudio' ? true : null;
      });
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        assistant: _Assistant((_) => {
              'reply': '**Tip:** check the warranty.', 'domain': 'GENERAL', 'transactional': false,
              'confidence': 0.9, 'source': 'universal_ai',
            }),
      );
      h.replySpeech.audio = Uint8List.fromList([1, 2, 3]);
      await h.pump(tester);
      final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;
      unawaited(state.speakReplyForTest('Speaking now.') as Future<void>);
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxMuteSpeaking')));
      await _Harness.settle(tester);
      expect(methods(), contains('stopSpeaking'));
      calls.clear();
      await state.speakReplyForTest('A later reply.');
      await tester.pump();
      expect(methods(), isNot(contains('playReplyAudio')), reason: 'muted: no voice');
      expect(methods(), isNot(contains('speakReply')));

      await h.send(tester, 'any advice?');
      await tester.longPress(find.byKey(const ValueKey('askodoxBubble-1')));
      await tester.pumpAndSettle();
      expect(find.text('Turn voice replies on'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxMessageReplay')));
      await _Harness.settle(tester);
      final replay = calls.lastWhere((c) => c.method == 'playReplyAudio');
      expect(replay, isNotNull, reason: 'replay is an explicit request: spoken even while muted');
      expect(h.replySpeech.calls.last.$1, 'Tip: check the warranty.', reason: 'no markup is spoken');
    });

    testWidgets('long-press a message: copy (plain text), select text, share via the system sheet', (tester) async {
      mockRecorder();
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('unused')]),
        assistant: _Assistant((_) => {
              'reply': '**Tip:** check the warranty.', 'domain': 'GENERAL', 'transactional': false,
              'confidence': 0.9, 'source': 'universal_ai',
            }),
      );
      await h.pump(tester);
      await h.send(tester, 'any advice?');
      final bubble = find.byKey(const ValueKey('askodoxBubble-1'));

      await tester.longPress(bubble);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxMessageCopy')));
      await tester.pumpAndSettle();
      expect(copied, 'Tip: check the warranty.');

      await tester.longPress(bubble);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxMessageSelect')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxMessageSelectable')), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.longPress(bubble);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxMessageShare')));
      await tester.pumpAndSettle();
      final share = calls.lastWhere((c) => c.method == 'shareText');
      expect((share.arguments as Map)['text'], 'Tip: check the warranty.');

      // The user's own message: copy / select / share, no replay.
      await tester.longPress(find.byKey(const ValueKey('askodoxBubble-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxMessageCopy')), findsOneWidget);
      expect(find.byKey(const Key('askodoxMessageReplay')), findsNothing);
    });

    testWidgets('Stop during the audio fetch: nothing is spoken afterwards', (tester) async {
      mockRecorder(levels: const []);
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]));
      h.replySpeech.audio = null; // would fall back to device TTS
      h.replySpeech.hold = Completer<void>();
      await h.pump(tester);
      final state = tester.state(find.byType(AskodoxPrimaryHomeScreen)) as dynamic;
      final speaking = state.speakReplyForTest('Hello') as Future<void>;
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxStopSpeaking')));
      await tester.pump();
      h.replySpeech.hold!.complete();
      await speaking;
      await _Harness.settle(tester);
      expect(methods(), isNot(contains('speakReply')), reason: 'Stop means silence, not the device voice');
      expect(find.byKey(const Key('askodoxStopSpeaking')), findsNothing);
    });
  });

  test('live repository never substitutes demo matches and parses rich result fields', () async {
    final empty = ApiUniversalMatchRepository(_ScriptedClient({'/deals': <String, Object?>{}}),
        appUserId: 'app-1', authToken: 't');
    final deal = UniversalDeal(
      rawText: 'buy mixer',
      intent: DealIntent.buy,
      partyA: const DealPartyRequirement(side: DealSide.demand, role: 'buyer', action: 'buy'),
      partyB: const DealPartyRequirement(side: DealSide.supply, role: 'seller', action: 'sell'),
      subject: 'mixer',
    );
    await expectLater(empty.createAndMatch(deal), throwsStateError);

    final live = ApiUniversalMatchRepository(
      _ScriptedClient({
        '/deals': {'id': 9},
        '/deals/9/matches': {
          'matches': [
            {'id': 'app-s', 'match_source': 'interest', 'rating_average': 4.0, 'review_count': 3},
            {'id': 'online-0', 'source': 'online', 'destination_url': 'https://a.b', 'affiliate': true},
          ],
        },
      }),
      appUserId: 'app-1',
      authToken: 't',
    );
    final result = await live.createAndMatch(deal);
    expect(result.dealId, '9');
    final interest = result.matches.firstWhere((m) => m.id == 'app-s');
    expect(interest.source, 'interest');
    expect(interest.ratingAverage, 4.0);
    expect(interest.reviewCount, 3);
    expect(result.matches.firstWhere((m) => m.id == 'online-0').affiliate, isTrue);
  });

  test('guests and expired sessions browse real results via /deals/discover (no sign-in wall)', () async {
    final deal = UniversalDeal(
      rawText: '43 inch TV show me',
      intent: DealIntent.buy,
      partyA: const DealPartyRequirement(side: DealSide.demand, role: 'buyer', action: 'buy'),
      partyB: const DealPartyRequirement(side: DealSide.supply, role: 'seller', action: 'sell'),
      subject: '43 inch TV',
    );
    const discover = {
      'matches': [
        {'id': 'online-0', 'source': 'online', 'title': 'TV', 'destination_url': 'https://a.b'},
      ],
      'source_status': {'master_web': 'ok'},
    };
    final guestClient = _RecordingClient({'/deals/discover': discover});
    final guest = ApiUniversalMatchRepository(guestClient, appUserId: 'guest-1', authToken: '');
    final result = await guest.createAndMatch(deal, trace: {'query': '43 inch TV show me'});
    expect(guestClient.posts.map((p) => p.$1), ['/deals/discover'], reason: 'no /deals create without sign-in');
    expect(result.dealId, isEmpty);
    expect(result.matches.single.id, 'online-0');
    expect(result.sourceStatus['master_web'], 'ok');
    final sentTrace = guestClient.posts.single.$2['trace'] as Map;
    expect(sentTrace['query'], '43 inch TV show me');
    expect(sentTrace['auth_gate'], contains('guest'));

    final expiredClient = _RecordingClient({'/deals/discover': discover}, unauthorized: {'/deals'});
    final expired = ApiUniversalMatchRepository(expiredClient, appUserId: 'app-1', authToken: 'old');
    final again = await expired.createAndMatch(deal);
    expect(expiredClient.posts.map((p) => p.$1), ['/deals', '/deals/discover']);
    expect(again.matches.single.id, 'online-0');
  });

  testWidgets('comparison flow: kind tabs filter, paid rows disclosed, Chat continues the SAME chat, Open is tracked',
      (tester) async {
    const local = UniversalMatch(id: '401', title: 'Sri Sai AC Services', source: 'local', segment: 'registered',
        ratingAverage: 4.6, reviewCount: 38, distanceKm: 1.2);
    const paid = UniversalMatch(id: 'sponsored-7', title: 'Blue Star 1.5 T AC', source: 'sponsored',
        segment: 'sponsored', sponsored: true, sponsoredLabel: 'Sponsored', clickId: 'spk1',
        redirectPath: '/go/sp/spk1', destinationUrl: 'https://ads.example/ac');
    const online = UniversalMatch(id: 'online-0-shop.example', title: 'LG 1.5 Ton AC', source: 'online',
        price: 42490, sourceName: 'shop.example', destinationUrl: 'https://shop.example/ac');
    final h = _Harness(
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '41', matches: [local, paid, online]),
      ]),
    );
    await h.pump(tester);
    await h.send(tester, 'I want to buy a 1.5 ton AC in Vijayawada');

    // Only the kinds this request returned, in column order.
    // Kinds are shown by the cards themselves (chips hidden in the workspace).
    expect(find.byKey(const ValueKey('askodoxCompareTab-all')), findsNothing);
    for (final kind in ['local', 'sponsored', 'online']) {
      _expectKind(kind);
    }
    for (final kind in ['deals', 'affiliate', 'used', 'surplus', 'videos', 'jobs']) {
      expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxKind-$kind-')),
          findsNothing, reason: kind);
    }
    final x = [local, paid, online]
        .map((m) => tester.getTopLeft(find.byKey(ValueKey('askodoxResultCard-${m.source}-${m.id}'))).dx)
        .toList();
    expect(x[0] < x[1] && x[1] < x[2], isTrue, reason: 'LOCAL | SPONSORED | ONLINE');
    // The paid row carries its disclosure, never the organic LOCAL label.
    expect(find.byKey(const ValueKey('askodoxPaidBadge-sponsored-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxKindLabel-sponsored-7')), findsNothing);
    expect(find.byKey(const ValueKey('askodoxKindLabel-401')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxPaidBadge-401')), findsNothing, reason: 'organic stays unlabelled as paid');

    // Every kind stays in the one rail (no filter chips to narrow it).
    expect(find.byKey(const ValueKey('askodoxResultCard-sponsored-sponsored-7')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxResultCard-local-401')), findsOneWidget);

    // Paid links open through ASKODOX's tracked redirect; organic links open directly.
    expect(h.partnerTracker.openUri(paid).toString(), 'https://api.askodox.test/go/sp/spk1');
    expect(h.partnerTracker.openUri(online).toString(), 'https://shop.example/ac');

    // Chat on a card: the conversation continues below, no new search.
    final searches = h.matches.deals.length;
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxAsk-401')));
    await tester.tap(find.byKey(const ValueKey('askodoxAsk-401')));
    await _Harness.settle(tester);
    expect(find.textContaining('Sri Sai AC Services'), findsWidgets);
    expect(h.matches.deals, hasLength(searches), reason: 'asking about an option is not a new search');
    final results = tester.getTopLeft(find.byKey(const ValueKey('askodoxComparison'))).dy;
    final composer = tester.getTopLeft(find.byType(TextField)).dy;
    expect(results, lessThan(composer), reason: 'results above, input at the bottom');
  });

  testWidgets('a single option stays one full card (no comparison board)', (tester) async {
    final h = _Harness(matches: _FakeMatchRepository([
      const UniversalMatchResult(dealId: '42', matches: [_localMatch]),
    ]));
    await h.pump(tester);
    await h.send(tester, 'I want to buy a mixer grinder in Vijayawada');
    expect(find.byKey(const Key('askodoxComparison')), findsNothing);
    expect(find.byKey(ValueKey('askodoxResultCard-${_localMatch.source}-${_localMatch.id}')), findsOneWidget);
  });

  // Visual renders for comparison with the approved reference (opt-in:
  // ASKODOX_RENDER=1 flutter test --update-goldens --plain-name "Home render").
  testWidgets('Home render: home, local, comparison, selected + chat, companion actions, floating',
      skip: !Platform.environment.containsKey('ASKODOX_RENDER'), (tester) async {
    Future<void> font(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(File(f).readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await loader.load();
    }

    const fonts = '/root/sdk/flutter/bin/cache/artifacts/material_fonts';
    await tester.runAsync(() async {
      await font('Roboto', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf',
          '$fonts/Roboto-Black.ttf']);
      await font('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    Future<void> shot(String name) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await _Harness.settle(tester);
      }
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('renders/$name.png'));
    }

    // Real-looking fixtures: only facts a source would return (nothing
    // invented by the app).
    const acLocal1 = UniversalMatch(id: '301', title: 'Sri Sai AC Services', subtitle: 'AC installation & repair',
        source: 'local', segment: 'registered', ratingAverage: 4.6, reviewCount: 38, distanceKm: 1.2,
        availability: 'Available today', locationLabel: 'Vuyyuru');
    const acLocal2 = UniversalMatch(id: 'external-p9', title: 'Cool Point Refrigeration', subtitle: 'Split AC installation',
        source: 'external', segment: 'nearby_external', ratingAverage: 4.3, reviewCount: 112, distanceKm: 2.8,
        sourceName: 'Google Maps', destinationUrl: 'https://maps.google.com/?cid=1', locationLabel: 'Vuyyuru');
    const sponsoredRow = UniversalMatch(id: 'sponsored-4', title: 'Blue Star 1.5 T Inverter AC', subtitle: 'Free installation',
        source: 'sponsored', segment: 'sponsored', sponsored: true, sponsoredLabel: 'Sponsored', price: 38990,
        priceVerified: false, sourceName: 'Advertiser', destinationUrl: 'https://ads.example/ac', offerTitle: '10% bank offer');
    const onlineRow = UniversalMatch(id: 'online-0-shop.example', title: 'LG 1.5 Ton 5 Star Split AC', source: 'online',
        price: 42490, sourceName: 'shop.example', availability: 'In stock', destinationUrl: 'https://shop.example/ac');
    final h = _Harness(
      // What the AI router returns for these two asks (service, then product).
      assistant: _Assistant((message) => message.contains('Tell me more') || message.contains('tomorrow')
          ? {
              'reply': message.contains('tomorrow')
                  ? 'I will ask Sri Sai AC Services about tomorrow and tell you here.'
                  : 'Sri Sai AC Services is 1.2 km away, rated 4.6 from 38 reviews, available today.',
              'transactional': false,
              'source': 'universal_ai',
            }
          : message.contains('installation')
          ? {
              'reply': 'Here are AC installation providers near Vuyyuru.',
              'domain': 'SERVICE',
              'transactional': true,
              'action': 'need_service',
              'confidence': 0.9,
              'source': 'universal_ai',
              'entities': {'service': 'AC installation', 'location': 'Vuyyuru'},
            }
          : {
              'reply': 'Here are 1.5 ton ACs -- local, sponsored and online, side by side.',
              'domain': 'PRODUCT',
              'transactional': true,
              'action': 'buy',
              'confidence': 0.9,
              'source': 'universal_ai',
              'entities': {'subject': '1.5 ton AC', 'location': 'Vuyyuru'},
            }),
      matches: _FakeMatchRepository([
        const UniversalMatchResult(dealId: '31', matches: [acLocal1, acLocal2]),
        const UniversalMatchResult(dealId: '32', matches: [acLocal1, sponsoredRow, onlineRow]),
      ]),
    )..withShell = true;
    await h.pump(tester);
    await shot('01_home');

    await h.send(tester, 'I need AC installation service in Vuyyuru');
    await shot('02_local_results');

    await h.send(tester, 'I want to buy a 1.5 ton AC in Vuyyuru');
    await shot('03_comparison');

    await _tapAsk(tester);
    await h.send(tester, 'Can they install it tomorrow?');
    await shot('04_selected_and_chat');


    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)));
    container.read(askodoxInAppFloatProvider.notifier).setEnabled(true);
    await tester.tap(find.byKey(const Key('askodoxFloatingCompanion')));
    await shot('06_floating_companion');
  });

  // Owner 2026-12-10 (design docs/designs/chat-status-line): one thin line says what is REALLY happening, like
  // Claude's "Searching the web…"; the companion figure leaves the chat (one switch).
  group('status line', () {
    Map<String, Object?> answer(String _) => {
          'reply': 'Wipe the blades with a damp cloth.',
          'domain': 'GENERAL',
          'transactional': false,
          'confidence': 0.9,
          'source': 'universal_ai',
        };
    Finder statusText(String text) =>
        find.descendant(of: find.byKey(const Key('askodoxChatStatus')), matching: find.text(text));
    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(); // the round button turns from Talk to Send
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await _Harness.settle(tester);
    }

    Future<void> wait(WidgetTester tester, Duration d) async {
      for (var spent = Duration.zero; spent < d; spent += const Duration(milliseconds: 250)) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    testWidgets('"Understanding…" while the answer is on the way, nothing once it came', (tester) async {
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), assistant: _Assistant(answer));
      h.assistant.hold = Completer<void>();
      await h.pump(tester);
      expect(find.byKey(const Key('askodoxChatStatus')), findsNothing, reason: 'nothing runs: no line');

      await type(tester, 'how do I clean a ceiling fan');
      expect(find.byKey(const ValueKey('askodoxChatStatus-understand')), findsOneWidget);
      expect(statusText('Understanding…'), findsOneWidget);

      h.assistant.hold!.complete();
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxChatStatus')), findsNothing);
      expect(find.textContaining('Wipe the blades'), findsWidgets);
    });

    testWidgets('a step the server names takes the line; a long step adds "still working"', (tester) async {
      final assistant = _StagedAssistant('web', answer);
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), assistant: assistant);
      await h.pump(tester);

      await type(tester, 'is the bank open on the second Saturday');
      expect(find.byKey(const ValueKey('askodoxChatStatus-web')), findsOneWidget);
      expect(statusText('Checking the internet…'), findsOneWidget);

      await wait(tester, const Duration(seconds: 9));
      expect(statusText('Checking the internet… · still working'), findsOneWidget,
          reason: 'never a promised time, only that work goes on');

      assistant.release.complete();
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxChatStatus')), findsNothing);
    });

    testWidgets('a search says what it looks for', (tester) async {
      final matches = _FakeMatchRepository([
        const UniversalMatchResult(dealId: '501', matches: [_localMatch]),
      ]);
      final h = _Harness(matches: matches);
      matches.hold = Completer<void>();
      await h.pump(tester);

      await type(tester, 'I want to buy a mixer grinder in Vijayawada');
      expect(find.byKey(const ValueKey('askodoxChatStatus-search')), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const Key('askodoxChatStatus')), matching: find.textContaining('Searching for')),
          findsOneWidget);

      matches.hold!.complete();
      await _Harness.settle(tester);
      expect(find.byKey(const ValueKey('askodoxChatStatus-search')), findsNothing);
    });

    testWidgets('companion switch off: no figure in the chat, the status line still says the step', (tester) async {
      askodoxCompanionInChatOn = false;
      addTearDown(() => askodoxCompanionInChatOn = true);
      final h = _Harness(matches: _FakeMatchRepository([StateError('unused')]), assistant: _Assistant(answer));
      h.assistant.hold = Completer<void>();
      await h.pump(tester);
      expect(find.byKey(const Key('askodoxCompanionStage')), findsNothing);
      expect(find.byKey(const Key('askodoxHomeOrb')), findsNothing);

      await type(tester, 'how do I clean a ceiling fan');
      expect(find.byKey(const Key('askodoxCompanionStage')), findsNothing);
      expect(find.byKey(const ValueKey('askodoxChatStatus-understand')), findsOneWidget);

      h.assistant.hold!.complete();
      await _Harness.settle(tester);
      expect(find.byKey(const Key('askodoxCompanionStage')), findsNothing);
      expect(find.textContaining('Wipe the blades'), findsWidgets);
    });
  });

  // Owner 2026-12-11 ("అవును, మొత్తం 60 మార్చండి", design docs/designs/ai-decides-actions §5): a word never acts while
  // the AI answers -- only the AI's own choice (its action, chat_card, entities) or a tap on ASKODOX's own row does.
  group('the AI decides every action (owner 2026-12-11)', () {
    Map<String, Object?> ai(String reply,
            {String action = 'chat',
            bool transactional = false,
            Map<String, Object?> entities = const {},
            String? card,
            String source = 'universal_ai',
            bool? ready,
            String domain = 'GENERAL'}) =>
        {
          'reply': reply, 'domain': domain, 'transactional': transactional, 'action': action, 'confidence': 0.9,
          'source': source, 'mode': transactional ? 'commerce' : 'chat', 'entities': entities,
          if (card != null) 'chat_card': card,
          if (ready != null) 'search_ready': ready,
        };
    Map<String, Object?> tvSearch() => ai('Here are 43 inch TVs near you.',
        action: 'search_products', transactional: true, domain: 'PRODUCT', ready: true,
        entities: {'subject': '43 inch TV'});
    _Harness tvHarness(Map<String, Object?>? Function(String message) later) => _Harness(
          matches: _FakeMatchRepository(
              [const UniversalMatchResult(dealId: '910', matches: [_registeredTv, _registeredTv2])]),
          assistant: _Assistant((message) => message.startsWith('I want a 43') ? tvSearch() : later(message)),
        );

    testWidgets('an answer found wrong after it went out is put right under it (owner 2026-12-29)', (tester) async {
      final api = _AnswerFixApi();
      final h = _Harness(
        matches: _FakeMatchRepository(const []),
        assistant: _Assistant((message) => {...ai('రాజధాని చెన్నై.'), if (message.contains('రాజధాని')) 'check_id': 'a1'}),
      )..api = api;
      await h.pump(tester);
      await h.send(tester, 'ఆంధ్రప్రదేశ్ రాజధాని ఏది?');
      expect(find.textContaining('చెన్నై'), findsOneWidget);
      expect(find.textContaining('అమరావతి'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await _Harness.settle(tester);
      expect(api.asked, contains('/api/in-app/answer-check/a1'));
      expect(find.textContaining('అమరావతి'), findsOneWidget, reason: 'the right answer comes by itself');
    });

    testWidgets('"40 పైన" after the AI\'s own age question refines nothing and searches nothing', (tester) async {
      final h = _Harness(
        matches: _FakeMatchRepository([const UniversalMatchResult(dealId: 'tv', matches: [_registeredTv])]),
        assistant: _Assistant((message) => switch (message) {
              'నాకు ఒక TV కావాలి' => ai('సరే. ఏ సైజు కావాలి?', action: 'ask_details', transactional: true,
                  domain: 'PRODUCT', ready: false, entities: {'subject': 'TV'}),
              'నాకు ఎంత ఇన్సూరెన్స్ కావాలి?' => ai('చెప్తాను. మీ వయసు ఎంత?'),
              _ => ai('40 పైబడిన వారికి ఆదాయానికి 10 రెట్లు టర్మ్ కవర్ సరిపోతుంది.'),
            }),
      );
      await h.pump(tester);
      await h.send(tester, 'నాకు ఒక TV కావాలి');
      await h.send(tester, 'నాకు ఎంత ఇన్సూరెన్స్ కావాలి?');
      await h.send(tester, '40 పైన');
      expect(h.matches.deals, isEmpty, reason: 'a short answer to the AI\'s other question never searches');
      final deal = ProviderScope.containerOf(tester.element(find.byType(AskodoxPrimaryHomeScreen)))
          .read(universalDealControllerProvider)
          .deal;
      expect('${deal?.dynamicFields.values.join(' ')} ${deal?.price ?? ''}', isNot(contains('40')),
          reason: 'the age is not written into the TV request');
      expect(find.textContaining('టర్మ్ కవర్'), findsOneWidget, reason: 'the AI answers the age question');
    });

    testWidgets('"ok" after results with an AI answer never orders', (tester) async {
      final h = tvHarness((_) => ai('Great. Tell me if you want to compare them.', action: 'answer'));
      await h.pump(tester);
      await h.send(tester, 'I want a 43 inch TV');
      expect(h.matches.deals, hasLength(1));
      await h.send(tester, 'ok');
      expect(h.orders.placed, isEmpty, reason: 'the word "ok" is not an order');
      expect(find.byKey(const Key('askodoxChatConfirm-option-yes')), findsNothing);
    });

    testWidgets('act_on_option: a yes / no / stop row first; "confirmed" orders the MATCHED option at once',
        (tester) async {
      final h = tvHarness((message) => message.contains('second')
          ? ai('Sure.', action: 'act_on_option', entities: {'option': '2'})
          : ai('Done.', action: 'act_on_option', entities: {'option': '1', 'confirmed': 'true'}));
      await h.pump(tester);
      await h.send(tester, 'I want a 43 inch TV');
      await h.send(tester, 'order the second one');
      expect(h.orders.placed, isEmpty, reason: 'nothing is sent before the yes');
      final no = find.byKey(const Key('askodoxChatConfirm-option-no'));
      await tester.ensureVisible(no);
      await tester.tap(no);
      await _Harness.settle(tester);
      expect(h.orders.placed, isEmpty, reason: 'no = nothing sent');

      await h.send(tester, 'order the second one');
      final yes = find.byKey(const Key('askodoxChatConfirm-option-yes'));
      await tester.ensureVisible(yes.last);
      await tester.tap(yes.last);
      await _Harness.settle(tester);
      expect(h.orders.placed, [_registeredTv2.id], reason: 'the option the AI named, never "the first"');

      await h.send(tester, 'yes send it to the first one');
      expect(h.orders.placed.last, _registeredTv.id, reason: 'the person already said yes: sent at once');
    });

    testWidgets('a fare card only when the AI chose it; the card shows the server\'s own words', (tester) async {
      final api = _PosApi({
        '/api/mobility/estimate': {
          'reply': 'ఆటో సుమారు ₹180 (అంచనా).',
          'card': {
            'from': 'Vuyyuru', 'to': 'Vijayawada', 'km': 10,
            'rows': [
              {'vehicle': 'auto', 'label': 'ఆటో', 'fair': 180, 'medium': 235, 'high': 360, 'minimum': 90},
            ],
          },
        },
      });
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('no search')]),
        assistant: _Assistant((message) => message.startsWith('auto 15')
            ? ai('15 rupees is the minimum auto fare in some towns.')
            : ai('Let me check.', card: 'fare')),
      )..pos = AskodoxPosRepository(api, authToken: 't');
      await h.pump(tester);
      await h.send(tester, 'auto 15 rupees');
      expect(api.calls.where((c) => c.contains('/api/mobility/estimate')), isEmpty,
          reason: 'the words "auto ... rupees" alone open no card');
      expect(find.byType(AskodoxFareCard), findsNothing);
      await h.send(tester, 'Vuyyuru nunchi Vijayawada ki auto entha');
      expect(api.calls.where((c) => c.contains('/api/mobility/estimate')), hasLength(1));
      expect(find.byType(AskodoxFareCard), findsOneWidget);
      expect(find.textContaining('ఆటో సుమారు ₹180'), findsWidgets);
    });

    // Owner's phone 2026-12-31, 21:50: "opening the items list" was said and nothing opened. From the words to the page.
    testWidgets('told to open a page: the page itself comes, not only the words', (tester) async {
      askodoxAutoOpenAppActions = true;
      addTearDown(() => askodoxAutoOpenAppActions = false);
      final api = _PosApi({
        '/api/pos/businesses': {
          'businesses': [
            {'id': 'A1', 'name': 'Test shop', 'my_role': 'owner'},
          ],
        },
      });
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('no search')]),
        assistant: _Assistant((_) => {
              ...ai('“ఐటమ్స్ లిస్ట్” తెరుస్తున్నాను.'),
              'action': 'open_page',
              'app_action': {'key': 'open_s_menu', 'route': '/my-shop/s.menu', 'label': 'ఐటమ్స్ లిస్ట్'},
            }),
      )
        ..pos = AskodoxPosRepository(api, authToken: 't')
        ..withRouter = true
        ..pages = [
          ...askodoxPosRoutes.where((r) => r.path == '/my-shop/:tool'),
          GoRoute(path: '/biz/:id/menu', builder: (_, s) => Scaffold(body: Text('ITEMS OF ${s.pathParameters['id']}'))),
        ];
      await h.pump(tester);
      await h.send(tester, 'item page teruvu');
      await _Harness.settle(tester);
      expect(find.text('ITEMS OF A1'), findsOneWidget);
    });

    testWidgets('a safety reply is shown as it is, nothing acts', (tester) async {
      const line = 'మీరు ఒంటరిగా లేరు. ఇప్పుడే Tele-MANAS 14416 కి కాల్ చేయండి.';
      final h = _Harness(
        matches: _FakeMatchRepository([StateError('no search')]),
        assistant: _Assistant((_) => ai(line, source: 'safety')),
      );
      await h.pump(tester);
      await h.send(tester, 'nenu ika bathakalani ledu');
      expect(find.textContaining('Tele-MANAS 14416'), findsOneWidget);
      expect(h.matches.deals, isEmpty);
      expect(h.orders.placed, isEmpty);
    });
  });
}

// Compact same-page renders from the REAL production payload (opt-in:
// ASKODOX_RENDER=<out dir> flutter test --update-goldens --plain-name "Compact results render").
void _compactRenders() {
  testWidgets('Compact results render: mixed request (TE/EN), categories, follow-up, small phone',
      skip: !Platform.environment.containsKey('ASKODOX_RENDER'), (tester) async {
    final out = Platform.environment['ASKODOX_RENDER']!;
    Future<void> font(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files.where((f) => File(f).existsSync())) {
        loader.addFont(File(f).readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await loader.load();
    }

    const fonts = '/root/sdk/flutter/bin/cache/artifacts/material_fonts';
    final telugu = Platform.environment['ASKODOX_TELUGU_FONT'] ?? '';
    await tester.runAsync(() async {
      await font('Roboto', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf',
          '$fonts/Roboto-Black.ttf']);
      await font('NotoSansTelugu', [telugu]);
      await font('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    });
    Future<void> shot(String name) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await _Harness.settle(tester);
      }
      await tester.pump(const Duration(milliseconds: 400));
      await expectLater(find.byType(MaterialApp), matchesGoldenFile(Uri.file('$out/$name.png')));
    }

    for (final (lang, text, size) in [
      ('te', 'Vijayawada chicken biryani videos, restaurants, online links and offers చూపించు', const Size(1080, 2340)),
      ('en', 'Vijayawada chicken biryani videos, restaurants, online links and offers', const Size(1080, 2340)),
      ('te', 'Vijayawada chicken biryani videos, restaurants, online links and offers చూపించు', const Size(1080, 1920)),
    ]) {
      var n = 0;
      final h = _Harness(
        matches: _FakeMatchRepository([_productionResult('discover_biryani_mixed.json')]),
        assistant: _Assistant((m) => n++ == 0
            ? {
                'reply': lang == 'te'
                    ? 'సరే, నిజమైన వీడియోలు, రెస్టారెంట్లు, లింకులు, ఆఫర్లు -- ఫలితాలు పైన కనిపిస్తాయి.'
                    : 'Here are real videos, restaurants, online links and offers -- results are above.',
                'domain': 'FOOD', 'transactional': true, 'action': 'search_videos', 'confidence': 0.95,
                'source': 'universal_ai', 'entities': {'subject': 'chicken biryani', 'location': 'Vijayawada'},
              }
            : {
                'reply': lang == 'te'
                    ? 'Swiggyలో KG BIRYANI ఆర్డర్ పేజీ ఉంది; EazyDinerలో బ్యాంక్ ఆఫర్లు కనిపిస్తున్నాయి -- ధర చెల్లించే ముందు నిర్ధారించుకోండి.'
                    : 'KG BIRYANI has an order page on Swiggy; EazyDiner lists bank offers -- confirm the price before paying.',
                'transactional': false, 'source': 'universal_ai',
              }),
      )
        // The shell applies the app's own light theme (the phone's system
        // font draws Telugu); the test renderer has no system font, so the
        // Telugu renders use the bare screen with a Telugu fallback font.
        ..withShell = lang != 'te'
        ..theme = ThemeData(fontFamily: 'Roboto', fontFamilyFallback: const ['NotoSansTelugu'], useMaterial3: true);
      await h.pump(tester, locale: lang);
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      final tag = '${lang}_${size.height.toInt() ~/ 3}';
      await h.send(tester, text);
      await shot('${tag}_1_all');
      await h.send(tester, lang == 'te' ? 'వీటిలో ఏది మంచిది? ఆఫర్ ఉందా?' : 'Which of these is best? Any offer?');
      await shot('${tag}_4_followup');
    }
  });
}

class _RecordingClient extends _ScriptedClient {
  _RecordingClient(super.routes, {this.unauthorized = const {}});
  final Set<String> unauthorized;
  final List<(String, Map<String, Object?>)> posts = [];

  @override
  Future<ApiResult<T>> post<T>(String path,
      {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    posts.add((path, Map<String, Object?>.from((body as Map?) ?? const {})));
    if (unauthorized.contains(path)) {
      return ApiError<T>(const ApiFailure(ApiFailureType.authentication, statusCode: 401, message: 'expired'));
    }
    return super.post<T>(path, body: body, options: options);
  }
}

class _ScriptedClient implements ApiClient {
  _ScriptedClient(this.routes);
  final Map<String, Map<String, Object?>> routes;

  Future<ApiResult<T>> _reply<T>(String path) async =>
      ApiSuccess<T>((routes[path] ?? <String, Object?>{}) as T);

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _reply<T>(path);

  @override
  Future<ApiResult<T>> post<T>(String path,
          {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _reply<T>(path);

  @override
  Future<ApiResult<T>> put<T>(String path,
          {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _reply<T>(path);

  @override
  Future<ApiResult<T>> patch<T>(String path,
          {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _reply<T>(path);

  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _reply<T>(path);

  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes,
          required String fileName,
          ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess<Uri>(Uri.parse('https://files.example/$fileName'));
}


/// The companion (in-chat stage, or the Home companion before the first
/// message).
Finder _companion() => find.byKey(const Key('askodoxCompanionStage')).evaluate().isNotEmpty
    ? find.byKey(const Key('askodoxCompanionStage'))
    : find.byKey(const Key('askodoxComposerMic'));

/// The old companion ring is gone (owner, 2026-11-04): photos / video /
/// files / camera come from the composer's "+", Type is the message box,
/// Voice is one tap on the companion.
Future<void> _companionPick(WidgetTester tester, String action) async {
  switch (action) {
    case 'chat':
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
    case 'voice':
      await tester.ensureVisible(_companion().first);
      await tester.pump();
      await tester.tap(_companion().first);
      await tester.pump();
    default:
      await tester.ensureVisible(find.byKey(const Key('askodoxAttachButton')));
      await tester.tap(find.byKey(const Key('askodoxAttachButton')));
      await _Harness.settle(tester); // the sheet opens (Home animates forever: no pumpAndSettle)
      await tester.tap(find.byKey(ValueKey('askodoxAttachChoice-$action')));
      await tester.pump();
  }
}

/// Voice is the companion's: tap it -> Voice starts listening; while
/// listening, a tap on the companion stops ("tap again to stop").
/// The user's Stop (the only way a Main Chat recording ends besides Cancel
/// and the max-duration safety limit).
Future<void> _stopVoice(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('askodoxVoiceStop')));
  await tester.tap(find.byKey(const Key('askodoxVoiceStop')));
  await _Harness.settle(tester);
}

/// The mic is listening: the bar shows X · wave · Stop · Send.
final _micListening = find.byKey(const Key('askodoxComposerRecStop'));

Future<void> _tapVoice(WidgetTester tester) async {
  final listening = _micListening.evaluate().isNotEmpty;
  if (listening) {
    // Owner 2026-12-12 (Claude-style bar): while listening the bar shows X · wave · Stop · Send; Send (the old
    // "Stop and send", key askodoxVoiceStop) stops and sends.
    final stop = find.byKey(const Key('askodoxCompanionStage')).evaluate().isNotEmpty
        ? find.byKey(const Key('askodoxCompanionStage'))
        : find.byKey(const Key('askodoxVoiceStop'));
    await tester.ensureVisible(stop.first);
    await tester.pump();
    await tester.tap(stop.first);
    await tester.pump();
    return;
  }
  await _companionPick(tester, 'voice');
  await tester.pump();
}


/// Replays the branch backend's real explain answer for the proof render.
class _ProofApi implements ApiClient {
  _ProofApi(this.explain);
  final Map<String, dynamic>? explain;

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path.endsWith('/explain') && explain != null) return ApiSuccess(Map<String, Object?>.from(explain!) as T);
    return ApiSuccess(<String, Object?>{'recorded': true} as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(<String, Object?>{} as T);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      post<T>(path, body: body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      post<T>(path, body: body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => get<T>(path);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(Uri.parse('mock://$fileName'));
}

// ---------------------------------------------------------------------------
// Production replay: the EXACT /deals/discover JSON and /api/in-app/assistant
// decisions production returned (results probe, 2026-10-03) go through the
// app's real parser (UniversalMatch.fromJson) and the real chat screen.
UniversalMatchResult _productionResult(String fixture) {
  final data = jsonDecode(File('test/fixtures/production/$fixture').readAsStringSync()) as Map<String, dynamic>;
  final rows = [
    for (final m in (data['matches'] as List).whereType<Map>()) UniversalMatch.fromJson(Map<String, Object?>.from(m)),
  ]..sort((a, b) => b.totalValueScore.compareTo(a.totalValueScore));
  final status = data['source_status'] as Map;
  return UniversalMatchResult(
      dealId: '', matches: rows, sourceStatus: {for (final e in status.entries) '${e.key}': '${e.value}'});
}

