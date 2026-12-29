import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_models.dart';
import '../../../core/providers/backend_providers.dart';
import '../../deal_brain/domain/universal_deal.dart';
import '../domain/result_contract.dart';
import '../domain/sandbox_party_gate.dart';
import 'demo_natural_match_catalog.dart';

String _appUser(String raw) => raw.startsWith('app-') ? raw : 'app-$raw';
final String _guestAppUserId = 'app-guest-${DateTime.now().microsecondsSinceEpoch}';

String _acceptanceKey(String dealId, String matchId) => '$dealId::$matchId';

class SandboxMatchAcceptanceStore {
  final Set<String> _accepted = <String>{};

  void accept({required String dealId, required String matchId}) {
    _accepted.add(_acceptanceKey(dealId, matchId));
  }

  bool isAccepted({required String dealId, required String matchId}) =>
      _accepted.contains(_acceptanceKey(dealId, matchId));

  void clear({required String dealId, required String matchId}) {
    _accepted.remove(_acceptanceKey(dealId, matchId));
  }
}

final universalMatchRepositoryProvider = Provider<UniversalMatchRepository>((ref) {
  final session = ref.watch(authSessionProvider);
  final user = session.user;
  return ApiUniversalMatchRepository(
    ref.watch(apiClientProvider),
    appUserId: user == null ? _guestAppUserId : _appUser(user.id),
    // Added 2026-09-16 (round 14): the real signed session token from
    // POST /onboarding/otp/verify (see session_tokens.py on the backend).
    // This is an urgent fix -- round 13 required this same token on
    // POST /deals and POST /deals/{id}/accept-match (see universal_deals.py),
    // but this repository (the app's main "publish a request and get
    // matched" flow, used by universal_match_screen.dart and
    // home_screen.dart) was never updated to send it, so every real
    // signed-in user's request/accept calls started failing with "Sign in
    // required" the moment round 13 merged. A guest (user == null) still
    // has no token; that call now correctly gets a 401 instead of
    // silently acting as a throwaway identity, matching every other
    // repository's fix (orders, self-service listings, deal chat).
    authToken: user == null ? null : session.tokenPlaceholder,
  );
});

class DealNeedsDetailsException implements Exception {
  const DealNeedsDetailsException({
    required this.domain,
    required this.action,
    required this.missingFields,
  });

  final String domain;
  final String action;
  final List<String> missingFields;

  @override
  String toString() => missingFields.isEmpty
      ? 'More details are required before matching.'
      : 'Please complete: ${missingFields.join(', ')}';
}

class UniversalMatch {
  const UniversalMatch({
    required this.id,
    required this.title,
    this.subtitle,
    this.score,
    this.distanceKm,
    this.price,
    this.providerId,
    this.trustScore,
    this.availabilityScore,
    this.source = 'local',
    this.imageUrl,
    this.locationLabel,
    this.availability,
    this.destinationUrl,
    this.deepLink,
    this.webFallbackUrl,
    this.openStrategy,
    this.ondc,
    this.phone,
    this.disclosure,
    this.affiliate = false,
    this.ratingAverage,
    this.reviewCount = 0,
    this.segment,
    this.sourceName,
    this.duration,
    this.priceVerified = true,
    this.offerTitle,
    this.salaryText,
    this.pageType,
    this.clickId,
    this.redirectPath,
    this.benefits,
    this.latitude,
    this.longitude,
    this.sponsored = false,
    this.sponsoredLabel,
    this.videoId,
    this.embedUrl,
    this.videoPlatform,
    this.videoFormat,
    this.relationship,
    this.itemType,
    this.videoAnalyzed = false,
    this.relatedProducts = const [],
    this.relatedServices = const [],
    this.why,
    this.fitStatus,
    this.attributes = const {},
    this.merchantOffer,
    this.originalPrice,
    this.discountPercent,
    this.priceSource,
    this.priceKind,
    this.lowestPrice = false,
    this.listPrice,
    this.offerPrice,
    this.offerCondition,
    this.budgetFit,
    this.stockStatus,
    this.lastChecked,
    this.routing,
  });

  /// Original price / MRP when the source legitimately states one
  /// (staff catalog), with its discount; null otherwise.
  final double? originalPrice;
  final int? discountPercent;

  /// Where [price] came from: 'page_text' (web snippet) or 'catalog'
  /// (staff-entered from the product page, see [lastChecked]).
  final String? priceSource;

  /// Price provenance (backend price_truth): offer | starting_from |
  /// page_level | list | selling. A conditional price (bank card / coupon /
  /// exchange) is [offerPrice] + [offerCondition], never [price].
  final String? priceKind;

  /// Store compare (2026-12-10): the lowest STATED page price of 2+ stores (server `lowest_price`).
  final bool lowestPrice;
  final double? listPrice;
  final double? offerPrice;
  final String? offerCondition;

  /// within | within_with_offer | over | unknown against the asked budget.
  final String? budgetFit;

  /// IN_STOCK / OUT_OF_STOCK / UNKNOWN when the source tracks stock.
  final String? stockStatus;

  /// ISO time the price / stock / commission was last checked.
  final String? lastChecked;

  /// 'affiliate' or 'organic' link routing (never shown as affiliate
  /// unless the backend says so).
  final String? routing;

  final String id;
  final String title;
  final String? subtitle;
  final double? score;
  final double? distanceKm;
  final double? price;
  final String? providerId;
  final double? trustScore;
  final double? availabilityScore;
  final String source;
  final String? imageUrl;
  final String? locationLabel;
  final String? availability;
  final String? destinationUrl;
  final String? deepLink;
  final String? webFallbackUrl;
  final String? openStrategy;

  /// An ONDC network shop's item (owner 2026-12-19, backend services/ondc): only ids + what the order sheet shows;
  /// the server keeps the price and the seller's address itself.
  final Map<String, Object?>? ondc;

  /// A nearby shop's public number from Google Places (never an ASKODOX seller's): the card's Call button.
  final String? phone;
  final String? disclosure;
  final bool affiliate;

  /// Average review rating from completed deals, when the backend has any.
  final double? ratingAverage;
  final int reviewCount;

  /// Result section from the multi-source backend (registered, used,
  /// surplus, deals, nearby_external, ...). Null on older rows.
  final String? segment;

  /// Real seller/site/creator name returned by the source (never invented).
  final String? sourceName;

  /// Video length as returned by the video source (e.g. "08:12").
  final String? duration;

  /// False when the price is only text found on a web page (snippet) --
  /// shown as "Page mentions ₹X", never as a confirmed price.
  final bool priceVerified;

  /// The listing's best live offer (seller or admin campaign), if any.
  final String? offerTitle;

  /// A job opening's salary exactly as the job page states it (never
  /// estimated); null when the page gives none.
  final String? salaryText;

  /// What kind of page an online row is (product_page, store, job_listing,
  /// directory...), as classified by the backend.
  final String? pageType;

  /// Partner Hub rows: the backend's click id for this shown result and the
  /// ASKODOX tracked-redirect path (`/go/{click id}`).
  final String? clickId;
  final String? redirectPath;

  /// Verified offers / coupons / cashback that apply to this result
  /// (backend benefits engine: {offers: [...], more, comparison_note}).
  final Map<String, Object?>? benefits;

  /// The option's real place (Directions); null when the source gave none.
  final double? latitude;
  final double? longitude;

  /// A paid placement (Command Center sponsored campaign). Served in its own
  /// section after the organic results -- never mixed into their ranking.
  final bool sponsored;

  /// The disclosure the campaign carries ("Sponsored" / "Promoted").
  final String? sponsoredLabel;

  /// Command Center (reviewed) video: its id for Ask / tracking, the
  /// official embed URL (null -> open in its own app / web), the platform,
  /// the commercial relationship (organic / merchant / creator / affiliate /
  /// sponsored), whether a transcript exists, and what it is about.
  final String? videoId;
  final String? embedUrl;
  final String? videoPlatform;

  /// 'short' for a confidently identified YouTube Short, else 'video'.
  final String? videoFormat;
  final String? relationship;

  /// The staff item's kind on a catalog row (`financial_offer` opens the document answers); null elsewhere.
  final String? itemType;
  final bool videoAnalyzed;
  final List<String> relatedProducts;
  final List<String> relatedServices;

  /// Registered listings: how this one fits the customer's own constraints
  /// ("Matches size 9, price ₹1,799 (under ₹2,000)") and its status
  /// (fits / missing_data / mismatch). Never assumed by the app.
  final String? why;
  final String? fitStatus;

  /// A registered listing's structured catalogue details as the seller gave
  /// them (e.g. {"size": "9", "colour": "Black"}); empty for other sources.
  final Map<String, String> attributes;

  /// A registered seller's live, reviewed merchant offer ({id, title,
  /// summary, min_bill, valid_to, claim_path}).
  final Map<String, Object?>? merchantOffer;

  bool get isJob => segment == 'jobs' || pageType == 'job_listing';

  /// The visible badge, or null for an organic result. Paid campaigns show
  /// "Sponsored" / "Promoted"; an affiliate / partner link (ASKODOX may earn a
  /// commission) is labelled "Affiliate" -- it is not a paid placement.
  String? get paidPlacementLabel {
    if (sponsored) {
      final label = sponsoredLabel?.trim() ?? '';
      return label == 'Promoted' ? 'Promoted' : 'Sponsored';
    }
    if (affiliate || segment == 'partner' || source == 'partner') return 'Affiliate';
    return null;
  }

  double get totalValueScore {
    final backend = (score ?? 0).clamp(0, 100).toDouble();
    final trust = (trustScore ?? 50).clamp(0, 100).toDouble();
    final available = (availabilityScore ?? 50).clamp(0, 100).toDouble();
    final distance = distanceKm;
    final distanceValue = distance == null
        ? 50.0
        : (100 - (distance.clamp(0, 50).toDouble() * 2)).clamp(0, 100).toDouble();

    return (backend * 0.55) +
        (trust * 0.20) +
        (available * 0.15) +
        (distanceValue * 0.10);
  }

  factory UniversalMatch.fromJson(Map<String, Object?> json) => UniversalMatch(
        id: '${json['id'] ?? json['match_id'] ?? ''}',
        title: '${json['title'] ?? json['name'] ?? json['provider_name'] ?? 'Match'}',
        subtitle: json['subtitle']?.toString() ?? json['summary']?.toString(),
        score: (json['score'] as num?)?.toDouble(),
        distanceKm: (json['distance_km'] as num?)?.toDouble(),
        price: (json['price'] as num?)?.toDouble(),
        providerId: json['provider_id']?.toString() ?? json['user_id']?.toString(),
        trustScore: ((json['trust_score'] ?? json['trust']) as num?)?.toDouble(),
        availabilityScore:
            ((json['availability_score'] ?? json['availability_fit']) as num?)?.toDouble(),
          source: '${json['source'] ?? json['match_source'] ?? json['channel'] ?? 'local'}',
          imageUrl: json['image_url']?.toString() ?? json['image']?.toString(),
          locationLabel: json['location_label']?.toString() ?? json['location']?.toString(),
          availability: json['availability']?.toString() ?? json['stock_status']?.toString(),
          destinationUrl: json['destination_url']?.toString() ?? json['normal_url']?.toString(),
          deepLink: json['deep_link']?.toString(),
          webFallbackUrl: json['web_fallback_url']?.toString(),
          openStrategy: json['open_strategy']?.toString(),
          ondc: json['ondc'] is Map ? Map<String, Object?>.from(json['ondc']! as Map) : null,
          phone: (json['phone']?.toString() ?? '').trim().isEmpty ? null : json['phone'].toString().trim(),
          disclosure: json['disclosure']?.toString(),
          affiliate: json['affiliate'] == true,
          ratingAverage: (json['rating_average'] as num?)?.toDouble(),
          latitude: (json['latitude'] as num?)?.toDouble(),
          longitude: (json['longitude'] as num?)?.toDouble(),
          reviewCount: (json['review_count'] as num?)?.toInt() ?? 0,
          segment: json['segment']?.toString(),
          sourceName: json['source_name']?.toString(),
          duration: json['duration']?.toString(),
          priceVerified: json['price_verified'] != false,
          offerTitle: (json['offer'] is Map
                  ? (json['offer'] as Map)['title']
                  : json['offer_title'] ??
                      (json['merchant_offer'] is Map ? (json['merchant_offer'] as Map)['summary'] : null))
              ?.toString(),
          salaryText: json['salary_text']?.toString(),
          pageType: json['page_type']?.toString(),
          clickId: json['click_id']?.toString(),
          redirectPath: json['redirect_path']?.toString(),
          benefits: json['benefits'] is Map ? Map<String, Object?>.from(json['benefits'] as Map) : null,
          sponsored: json['sponsored'] == true,
          sponsoredLabel: json['sponsored_label']?.toString(),
          videoId: json['video_id']?.toString(),
          embedUrl: json['embed_url']?.toString(),
          videoPlatform: json['platform']?.toString(),
          videoFormat: json['video_format']?.toString(),
          relationship: json['relationship']?.toString(),
          itemType: json['item_type']?.toString(),
          videoAnalyzed: json['analyzed'] == true,
          relatedProducts: _strings(json['products']),
          relatedServices: _strings(json['services']),
          why: (json['why']?.toString().trim().isEmpty ?? true) ? null : json['why'].toString(),
          fitStatus: json['fit'] is Map ? (json['fit'] as Map)['status']?.toString() : null,
          attributes: json['attributes'] is Map
              ? {
                  for (final e in (json['attributes'] as Map).entries)
                    if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}',
                }
              : const {},
          merchantOffer: json['merchant_offer'] is Map
              ? Map<String, Object?>.from(json['merchant_offer'] as Map)
              : null,
          originalPrice: (json['original_price'] as num?)?.toDouble(),
          discountPercent: (json['discount_percent'] as num?)?.toInt(),
          priceSource: json['price_source']?.toString(),
          priceKind: json['price_kind']?.toString(),
          lowestPrice: json['lowest_price'] == true,
          listPrice: (json['list_price'] as num?)?.toDouble(),
          offerPrice: (json['offer_price'] as num?)?.toDouble(),
          offerCondition: json['offer_condition']?.toString(),
          budgetFit: json['budget_fit']?.toString(),
          stockStatus: json['stock_status']?.toString(),
          lastChecked: (json['last_checked'] ?? json['price_checked_at'])?.toString(),
          routing: json['routing']?.toString(),
      );

  static List<String> _strings(Object? value) =>
      value is List ? [for (final v in value) if (v != null && '$v'.trim().isNotEmpty) '$v'] : const [];

  /// Round-trips through [UniversalMatch.fromJson] (History restoration).
  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'score': score,
        'distance_km': distanceKm,
        'price': price,
        'provider_id': providerId,
        'trust_score': trustScore,
        'availability_score': availabilityScore,
        'source': source,
        'image_url': imageUrl,
        'location_label': locationLabel,
        'availability': availability,
        'destination_url': destinationUrl,
        'deep_link': deepLink,
        'web_fallback_url': webFallbackUrl,
        'open_strategy': openStrategy,
        if (ondc != null) 'ondc': ondc,
        if (phone != null) 'phone': phone,
        'disclosure': disclosure,
        'affiliate': affiliate,
        'rating_average': ratingAverage,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        'review_count': reviewCount,
        'segment': segment,
        'source_name': sourceName,
        'duration': duration,
        'price_verified': priceVerified,
        if (originalPrice != null) 'original_price': originalPrice,
        if (discountPercent != null) 'discount_percent': discountPercent,
        if (priceSource != null) 'price_source': priceSource,
        if (priceKind != null) 'price_kind': priceKind,
        if (lowestPrice) 'lowest_price': true,
        if (listPrice != null) 'list_price': listPrice,
        if (offerPrice != null) 'offer_price': offerPrice,
        if (offerCondition != null) 'offer_condition': offerCondition,
        if (budgetFit != null) 'budget_fit': budgetFit,
        if (stockStatus != null) 'stock_status': stockStatus,
        if (lastChecked != null) 'last_checked': lastChecked,
        if (routing != null) 'routing': routing,
        'offer_title': offerTitle,
        'salary_text': salaryText,
        'page_type': pageType,
        'click_id': clickId,
        'redirect_path': redirectPath,
        'benefits': benefits,
        if (sponsored) 'sponsored': true,
        if (sponsoredLabel != null) 'sponsored_label': sponsoredLabel,
        if (videoId != null) 'video_id': videoId,
        if (embedUrl != null) 'embed_url': embedUrl,
        if (videoPlatform != null) 'platform': videoPlatform,
        if (videoFormat != null) 'video_format': videoFormat,
        if (relationship != null) 'relationship': relationship,
        if (itemType != null) 'item_type': itemType,
        if (videoAnalyzed) 'analyzed': true,
        if (relatedProducts.isNotEmpty) 'products': relatedProducts,
        if (relatedServices.isNotEmpty) 'services': relatedServices,
        if (why != null) 'why': why,
        if (fitStatus != null) 'fit': {'status': fitStatus},
        if (attributes.isNotEmpty) 'attributes': attributes,
        if (merchantOffer != null) 'merchant_offer': merchantOffer,
      };
}

/// The Universal Advisor's view of one search (backend `advisor` block):
/// the next decision-relevant question, whether final recommendations should
/// wait for it, and trade-off guidance. Each field's state is separate --
/// "any brand" never settles the budget.
@immutable
class AskodoxAdvisorView {
  const AskodoxAdvisorView({
    this.ready = true,
    this.field,
    this.question,
    this.required = false,
    this.choices = const [],
    this.guidance = const [],
    this.highStakes = false,
  });

  final bool ready;
  final String? field;
  final String? question;
  final bool required;
  final List<String> choices;
  final List<String> guidance;
  final bool highStakes;

  static AskodoxAdvisorView? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final questions = raw['questions'] is List ? raw['questions'] as List : const [];
    final first = questions.isNotEmpty && questions.first is Map ? questions.first as Map : null;
    final guidance = raw['guidance'] is List ? raw['guidance'] as List : const [];
    return AskodoxAdvisorView(
      ready: raw['ready'] != false,
      field: first?['field']?.toString(),
      question: first?['question']?.toString(),
      required: first?['required'] == true,
      choices: [for (final c in (first?['choices'] is List ? first!['choices'] as List : const [])) '$c'],
      guidance: [
        for (final g in guidance)
          if (g is Map && '${g['advice'] ?? ''}'.trim().isNotEmpty) '${g['advice']}'.trim(),
      ],
      highStakes: guidance.any((g) => g is Map && g['high_stakes'] == true),
    );
  }
}

class UniversalMatchResult {
  const UniversalMatchResult({
    this.advisor,
    required this.dealId,
    required this.matches,
    this.sourceStatus = const <String, String>{},
    this.broadcastSent,
    this.scopeMessage,
    this.scopeMessageTe,
    this.advice = const [],
    this.nextActions = const [],
    this.traceKey,
    this.contract,
  });
  final String dealId;

  /// The canonical sectioned contract (null on an older backend).
  final ResultContract? contract;

  /// Universal Advisor: open question / readiness / guidance (null on older backends).
  final AskodoxAdvisorView? advisor;

  /// The admin flow trace this search wrote (browse:... / deal:...): later
  /// app events (result selected, action outcome) are appended to it.
  final String? traceKey;

  /// Short contextual advice from the backend (English / Telugu).
  final List<({String text, String textTe})> advice;

  /// What to offer when no ASKODOX provider has it yet (refer_provider...).
  final List<String> nextActions;
  final List<UniversalMatch> matches;

  /// Real in-app leads created for registered providers (backend count);
  /// null when no broadcast ran (e.g. guest browsing).
  final int? broadcastSent;

  /// One line when the search widened beyond the customer's area.
  final String? scopeMessage;

  /// The same line in Telugu (phone test 2026-12-19: the English line showed on a Telugu screen).
  final String? scopeMessageTe;

  /// Per source (askodox, nearby, used_deals, online, videos): ok,
  /// no_results or unavailable -- as reported by the backend.
  final Map<String, String> sourceStatus;
}

abstract interface class UniversalMatchRepository {
  /// Real results for [deal]. Signed-in users get a saved request (so a
  /// seller can respond); guests and expired sessions still get the same
  /// real results through public discovery -- viewing never needs sign-in.
  /// [trace] is app-side context for the admin flow trace.
  Future<UniversalMatchResult> createAndMatch(UniversalDeal deal, {Map<String, Object?>? trace});
  Future<void> acceptMatch({required String dealId, required String matchId});
  Future<void> recordExternalClick({required UniversalMatch match, required String destinationUrl});

  /// Explicit Party B acknowledgement for production-like sandbox flows.
  /// Live flows continue to use the backend acceptance/interest endpoints.
  Future<void> acceptSandboxPartyB({required String dealId, required String matchId});

  bool sandboxConversationReady({required String dealId, required String matchId});
  bool sandboxContactSharingAllowed({required String dealId, required String matchId});

  /// Nothing to buy came back (owner 2026-12-20): up to 3 closest items / services to search instead
  /// (`POST /deals/similar`). Empty when the server has none, refuses or is unreachable; [skip] = 'health' when a
  /// medicine ask must never get a substitute.
  Future<({List<String> names, String skip})> similarItems(String subject, {String lang = 'en'});

  /// The buyer's yes: tell nearby ASKODOX shops someone wants it (`POST /deals/{id}/ask-sellers`). Null = refused /
  /// unreachable / signed out; else how many shops now know (new + told earlier).
  Future<({int shops, int sent})?> askSellers(String dealId);
}

class ApiUniversalMatchRepository implements UniversalMatchRepository {
  ApiUniversalMatchRepository(
    this._client, {
    required this.appUserId,
    this.authToken,
    SandboxMatchAcceptanceStore? sandboxAcceptanceStore,
    SandboxPartyGateStore? sandboxPartyGateStore,
  })  : sandboxAcceptanceStore = sandboxAcceptanceStore ?? SandboxMatchAcceptanceStore(),
        sandboxPartyGateStore = sandboxPartyGateStore ?? SandboxPartyGateStore();

  final ApiClient _client;
  final String? appUserId;
  final String? authToken;
  final SandboxMatchAcceptanceStore sandboxAcceptanceStore;
  final SandboxPartyGateStore sandboxPartyGateStore;

  // Added 2026-09-16 (round 14): no longer `static const` since these must
  // carry this instance's authToken (mirrors order_repository.dart's,
  // seller_listing_repository.dart's, and deal_screens.dart's identical
  // round-10/12/13 changes).
  ApiRequestOptions get _createOptions => ApiRequestOptions(
        timeout: const Duration(seconds: 30),
        authToken: authToken,
      );

  ApiRequestOptions get _matchOptions => ApiRequestOptions(
        timeout: const Duration(seconds: 30),
        retryCount: 1,
        authToken: authToken,
        // This app opens the ONDC order sheet (owner 2026-12-19); older apps never get ONDC rows.
        headers: const {'X-Askodox-Ondc': '1'},
      );

  @override
  Future<({List<String> names, String skip})> similarItems(String subject, {String lang = 'en'}) async {
    final response = await _client.post<Map<String, Object?>>(
      '/deals/similar',
      body: {'subject': subject, 'lang': lang},
      options: ApiRequestOptions(timeout: const Duration(seconds: 15)),
    );
    if (response is! ApiSuccess<Map<String, Object?>>) return (names: const <String>[], skip: '');
    final data = response.data;
    return (
      names: [
        for (final n in (data['names'] as List? ?? const [])) if ('$n'.trim().isNotEmpty) '$n'.trim(),
      ].take(3).toList(),
      skip: '${data['skip'] ?? ''}',
    );
  }

  @override
  Future<({int shops, int sent})?> askSellers(String dealId) async {
    if (dealId.isEmpty || dealId.startsWith('local-') || (authToken ?? '').isEmpty) return null;
    final response = await _client.post<Map<String, Object?>>(
      '/deals/$dealId/ask-sellers',
      options: ApiRequestOptions(authToken: authToken, timeout: const Duration(seconds: 20)),
    );
    if (response is! ApiSuccess<Map<String, Object?>>) return null;
    final data = response.data;
    return (shops: (data['shops'] as num?)?.toInt() ?? 0, sent: (data['sent'] as num?)?.toInt() ?? 0);
  }

  ApiRequestOptions get _acceptOptions => ApiRequestOptions(authToken: authToken);

  bool _isSandbox(String dealId, String matchId) =>
      dealId.startsWith('local-') || matchId.startsWith('demo-');

  @override
  Future<void> recordExternalClick({required UniversalMatch match, required String destinationUrl}) async {
    final provider = (match.providerId ?? match.sourceName ?? match.source).trim();
    if (provider.isEmpty || destinationUrl.trim().isEmpty) return;
    // Tracking must never block navigation. The backend stores only a masked user reference.
    try {
      await _client.post<Map<String, Object?>>(
        '/deals/external/click',
        body: <String, Object?>{
          'provider_id': provider,
          'result_id': match.id,
          'destination_url': destinationUrl.trim(),
          'user_id': appUserId ?? '',
        },
        options: ApiRequestOptions(timeout: const Duration(seconds: 4), authToken: authToken),
      );
    } catch (_) {}
  }

  @override
  Future<UniversalMatchResult> createAndMatch(UniversalDeal deal, {Map<String, Object?>? trace}) async {
    final userId = appUserId;
    if (userId == null || userId.isEmpty) {
      throw StateError('Unable to establish an app session for matching.');
    }
    final signedIn = authToken != null && authToken!.isNotEmpty;
    if (!signedIn && _client is! MockApiClient) {
      return _browse(deal, userId, trace, authGate: 'guest: results shown without sign-in');
    }

    // Railway can need more than the global 15 second API timeout while a
    // service is waking up. Creating a real deal is not retried automatically
    // because it is a POST and we must not risk duplicate requirements.
    final create = await _client.post<Map<String, Object?>>(
      '/deals',
      body: {..._payload(deal, userId), if (trace != null) 'trace': trace},
      options: _createOptions,
    );
    if (create is ApiError<Map<String, Object?>>) {
      final failure = create.failure;
      if (failure.statusCode == 401) {
        // Expired session: still show real results; sign-in is asked for
        // only when the user acts (send request / contact).
        return _browse(deal, userId, trace, authGate: 'session expired: browsing without sign-in');
      }
      if (failure.statusCode == 422) {
        final missing = (failure.header('x-askodox-missing-fields') ?? '')
            .split(',')
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toList(growable: false);
        if (missing.isNotEmpty) {
          throw DealNeedsDetailsException(
            domain: failure.header('x-askodox-intent-domain') ?? '',
            action: failure.header('x-askodox-intent-action') ?? '',
            missingFields: missing,
          );
        }
      }
      // The requirement could not be saved (validation with nothing missing,
      // permission, server error): the SAME universal search still runs
      // without saving, so the user sees real results instead of
      // "Matching is unavailable". Only a network failure reaches the UI.
      if (failure.statusCode != null && _client is! MockApiClient) {
        return _browse(deal, userId, trace,
            authGate: 'requirement not saved (HTTP ${failure.statusCode}): results shown without saving');
      }
      throw StateError(failure.message ?? 'Unable to create requirement.');
    }

    final created = (create as ApiSuccess<Map<String, Object?>>).data;
    var dealId = '${created['id'] ?? created['deal_id'] ?? ''}';

    // Demo data is allowed only when the app is explicitly using MockApiClient.
    // A live backend must never be replaced by fake matches, because that hides
    // genuine no-match, validation, and provider-availability states.
    if (dealId.isEmpty && _client is MockApiClient) {
      dealId = 'local-${DateTime.now().microsecondsSinceEpoch}';
      final demoMatches = DemoNaturalMatchCatalog.forDeal(deal, enabled: true)
        ..sort((a, b) => b.totalValueScore.compareTo(a.totalValueScore));
      return UniversalMatchResult(dealId: dealId, matches: demoMatches);
    }

    if (dealId.isEmpty) {
      throw StateError('Matching backend did not return a deal id.');
    }

    // Match lookup is a safe GET, so retry once after a cold-start/network
    // timeout. A successful empty response then flows to the real no-match UI.
    final response = await _client.get<Map<String, Object?>>(
      '/deals/$dealId/matches',
      options: _matchOptions,
    );
    if (response is ApiError<Map<String, Object?>>) {
      throw StateError(response.failure.message ?? 'Unable to load matches.');
    }

    final data = (response as ApiSuccess<Map<String, Object?>>).data;
    final rows = (data['matches'] as List? ?? const <Object?>[])
        .whereType<Map>()
        .map((item) => UniversalMatch.fromJson(Map<String, Object?>.from(item)))
        .where((item) => item.id.isNotEmpty)
        .toList();

    final contract = ResultContract.fromJson(data);
    final ordered = _ordered(rows, contract);
    final status = data['source_status'];
    final broadcast = created['broadcast'];
    return UniversalMatchResult(
      contract: contract,
      dealId: dealId,
      traceKey: 'deal:$dealId',
      matches: ordered,
      broadcastSent: broadcast is Map ? (broadcast['sent'] as num?)?.toInt() : null,
      scopeMessage: _scopeMessage(data['scope']),
      scopeMessageTe: _scopeMessage(data['scope'], key: 'message_te'),
      advice: _advice(data['advice']),
      advisor: AskodoxAdvisorView.fromJson(data['advisor']),
      nextActions: _nextActions(data['next_actions']),
      sourceStatus: status is Map
          ? {for (final e in status.entries) '${e.key}': '${e.value}'}
          : const {},
    );
  }

  @override
  Future<void> acceptMatch({required String dealId, required String matchId}) async {
    if (_isSandbox(dealId, matchId)) {
      // This action is Party A accepting the selected Party B match.
      sandboxAcceptanceStore.accept(dealId: dealId, matchId: matchId);
      sandboxPartyGateStore.accept(
        dealId: dealId,
        matchId: matchId,
        side: SandboxPartySide.partyA,
      );
      return;
    }

    final result = await _client.post<Map<String, Object?>>(
      '/deals/$dealId/accept-match',
      body: {'match_id': matchId},
      options: _acceptOptions,
    );
    if (result is ApiError<Map<String, Object?>>) {
      throw StateError(result.failure.message ?? 'Unable to accept this match.');
    }
  }

  @override
  Future<void> acceptSandboxPartyB({
    required String dealId,
    required String matchId,
  }) async {
    if (!_isSandbox(dealId, matchId)) {
      throw StateError('Party B sandbox acceptance is only available in TEST/SANDBOX.');
    }
    if (!sandboxAcceptanceStore.isAccepted(dealId: dealId, matchId: matchId)) {
      throw StateError('Party A must accept the match before Party B can confirm it.');
    }
    sandboxPartyGateStore.accept(
      dealId: dealId,
      matchId: matchId,
      side: SandboxPartySide.partyB,
    );
  }

  @override
  bool sandboxConversationReady({required String dealId, required String matchId}) {
    if (!_isSandbox(dealId, matchId)) return false;
    return sandboxPartyGateStore.canOpenConversation(dealId: dealId, matchId: matchId);
  }

  @override
  bool sandboxContactSharingAllowed({required String dealId, required String matchId}) {
    if (!_isSandbox(dealId, matchId)) return false;
    return sandboxPartyGateStore.canShareContact(dealId: dealId, matchId: matchId);
  }

  static List<({String text, String textTe})> _advice(Object? raw) => [
        for (final a in (raw is List ? raw : const []))
          // The per-result "prices are from web pages" warning is replaced by
          // ONE small accuracy note under the chat input (older backends
          // still send it).
          if (a is Map && '${a['text'] ?? ''}'.isNotEmpty && a['code'] != 'verify_price')
            (text: '${a['text']}', textTe: '${a['text_te'] ?? a['text']}'),
      ];

  /// The backend's section order when it sent the canonical contract;
  /// otherwise the old value-score order (older backends).
  static List<UniversalMatch> _ordered(List<UniversalMatch> rows, ResultContract? contract) {
    if (contract != null) return contract.order(rows, (m) => m.id);
    return rows..sort((a, b) => b.totalValueScore.compareTo(a.totalValueScore));
  }

  static List<String> _nextActions(Object? raw) => [for (final a in (raw is List ? raw : const [])) '$a'];

  static String? _scopeMessage(Object? scope, {String key = 'message'}) {
    if (scope is! Map || scope['expanded'] != true) return null;
    final message = scope[key]?.toString().trim() ?? '';
    return message.isEmpty ? null : message;
  }

  Future<UniversalMatchResult> _browse(
    UniversalDeal deal,
    String userId,
    Map<String, Object?>? trace, {
    required String authGate,
  }) async {
    final response = await _client.post<Map<String, Object?>>(
      '/deals/discover',
      body: {
        ..._payload(deal, userId),
        'trace': {...?trace, 'auth_gate': authGate},
      },
      // Open to a guest too; with the sign-in the server counts the search for the person, not for the address.
      options: ApiRequestOptions(timeout: const Duration(seconds: 30), authToken: authToken),
    );
    if (response is ApiError<Map<String, Object?>>) {
      throw StateError(response.failure.message ?? 'Unable to load results.');
    }
    final data = (response as ApiSuccess<Map<String, Object?>>).data;
    final rows = (data['matches'] as List? ?? const <Object?>[])
        .whereType<Map>()
        .map((item) => UniversalMatch.fromJson(Map<String, Object?>.from(item)))
        .where((item) => item.id.isNotEmpty)
        .toList();
    final contract = ResultContract.fromJson(data);
    final status = data['source_status'];
    return UniversalMatchResult(
      contract: contract,
      dealId: '',
      traceKey: data['trace_key']?.toString(),
      matches: _ordered(rows, contract),
      scopeMessage: _scopeMessage(data['scope']),
      scopeMessageTe: _scopeMessage(data['scope'], key: 'message_te'),
      advice: _advice(data['advice']),
      advisor: AskodoxAdvisorView.fromJson(data['advisor']),
      nextActions: _nextActions(data['next_actions']),
      sourceStatus: status is Map ? {for (final e in status.entries) '${e.key}': '${e.value}'} : const {},
    );
  }

  Map<String, Object?> _payload(UniversalDeal deal, String userId) => {
        'user_id': userId,
        'raw_text': deal.rawText,
        'intent': deal.intent.name,
        'opposite_intent': deal.oppositeIntent.name,
        // A job seeker's skill / a parcel's item is the subject when the
        // brain left it empty (otherwise the backend 422 surfaced as
        // "Matching is unavailable right now").
        'subject': askodoxEffectiveSubject(deal),
        'category': deal.category,
        'quantity': deal.quantity,
        'unit': deal.unit,
        'price': deal.price,
        'price_basis': deal.priceBasis,
        'quality': deal.quality,
        'variant': deal.variant,
        'size': deal.size,
        'weight': deal.weight,
        'model': deal.model,
        'availability': deal.availability,
        'fulfilment': deal.fulfilment,
        'timing': deal.timing,
        'location': {
          'label': deal.location.label,
          'latitude': deal.location.latitude,
          'longitude': deal.location.longitude,
          'radius_km': deal.location.radiusKm,
        },
        'dynamic_fields': deal.dynamicFields,
        'party_a': {
          'side': deal.partyA.side.name,
          'role': deal.partyA.role,
          'action': deal.partyA.action,
        },
        'party_b': {
          'side': deal.partyB.side.name,
          'role': deal.partyB.role,
          'action': deal.partyB.action,
        },
      };
}


/// The "what" of a requirement, falling back to the detail field that holds
/// it (skill, role, service, item) when the subject slot is empty.
String? askodoxEffectiveSubject(UniversalDeal deal) {
  final subject = deal.subject?.trim();
  if (subject != null && subject.isNotEmpty) return subject;
  for (final key in const ['skill', 'role', 'jobRole', 'service', 'item', 'product', 'cargo', 'speciality']) {
    final value = deal.dynamicFields[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }
  return null;
}
