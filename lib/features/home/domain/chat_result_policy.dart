import 'package:flutter/foundation.dart';

import '../../matching/data/universal_match_repository.dart';
import '../../matching/domain/result_contract.dart';
import 'conversation_language.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/i18n/app_words.dart';

/// What a result card embedded in the ASKODOX chat lets the user do.
///
/// * [connect] -- a Party B from `/deals/{id}/matches` (or a sandbox demo
///   match): Party A accepts via `acceptMatch`, the existing consent-first
///   interest flow. Contact stays hidden until both sides accept.
/// * [sendRequest] -- a real seller listing from `/api/products/search`:
///   the existing order request, which the seller must Accept/Decline.
/// * [openLink] -- an online (normal or affiliate) destination.
/// * [watchVideo] -- a video / social result.
/// * [ondcCart] -- an ONDC network shop's item (owner 2026-12-19): the ONDC order sheet (shop's real price, one yes).
enum ChatResultAction { connect, sendRequest, openLink, watchVideo, ondcCart }

ChatResultAction chatResultActionFor(UniversalMatch match) {
  if (match.openStrategy == 'ondc_cart' && match.ondc != null) return ChatResultAction.ondcCart;
  final source = match.source.toLowerCase();
  if (source == 'video') return ChatResultAction.watchVideo;
  // Online pages and nearby shops not registered on ASKODOX are links: there
  // is no ASKODOX seller on the other side to accept a request.
  if (source == 'online' || source == 'external') {
    return ChatResultAction.openLink;
  }
  if (source == 'interest' ||
      source == 'demo_discovery' ||
      match.id.startsWith('demo-')) {
    return ChatResultAction.connect;
  }
  // Only a numeric seller_products id can become an order request.
  if (int.tryParse(match.id) != null) return ChatResultAction.sendRequest;
  final url = match.destinationUrl?.trim() ?? '';
  return url.isNotEmpty ? ChatResultAction.openLink : ChatResultAction.connect;
}

/// The result set ASKODOX embeds under one assistant reply in the chat.
@immutable
class AskodoxChatResults {
  const AskodoxChatResults({
    this.dealId,
    this.matches = const <UniversalMatch>[],
    this.failed = false,
    this.signInRequired = false,
    this.missingFields = const <String>[],
    this.sourceStatus = const <String, String>{},
    this.searched = false,
    this.broadcastSent,
    this.scopeMessage,
    this.scopeMessageTe,
    this.advice = const [],
    this.nextActions = const [],
    this.traceKey,
    this.advisor,
    this.contract,
  });

  final String? dealId;

  /// The canonical sectioned result contract (null on an older backend).
  final ResultContract? contract;

  /// Universal Advisor view of this search (open question, guidance).
  final AskodoxAdvisorView? advisor;

  /// Admin flow trace of this search (selected result / action outcome
  /// are appended to it).
  final String? traceKey;

  /// At most two short, contextual advice lines (never a lecture).
  final List<({String text, String textTe})> advice;

  /// e.g. refer_provider / find_more / contact_external when no ASKODOX
  /// provider has this yet.
  final List<String> nextActions;

  /// Real in-app leads the backend created for registered providers.
  final int? broadcastSent;

  /// "No suitable option near X, expanding to the wider city (~25 km)."
  final String? scopeMessage;

  /// The same line in Telugu; a Telugu screen never shows the English one.
  final String? scopeMessageTe;

  /// Backend-reported outcome per source (ok / no_results / unavailable).
  final Map<String, String> sourceStatus;

  /// A real search ran. With no rows the chat says so honestly instead of
  /// showing placeholder cards.
  final bool searched;
  final List<UniversalMatch> matches;

  /// Matching could not be reached (network / server error). The chat shows
  /// a retry action instead of pretending nothing matched.
  final bool failed;

  /// The backend refused because the user is signed out.
  final bool signInRequired;

  /// Backend said the request still needs these details (HTTP 422).
  final List<String> missingFields;

  List<UniversalMatch> get local => [
        for (final m in matches)
          if (chatResultActionFor(m) == ChatResultAction.connect ||
              chatResultActionFor(m) == ChatResultAction.sendRequest ||
              chatResultActionFor(m) == ChatResultAction.ondcCart)
            m,
      ];

  List<UniversalMatch> get online => [
        for (final m in matches)
          if (chatResultActionFor(m) == ChatResultAction.openLink) m,
      ];

  List<UniversalMatch> get videos => [
        for (final m in matches)
          if (chatResultActionFor(m) == ChatResultAction.watchVideo) m,
      ];

  bool get hasLocal => local.isNotEmpty;
  bool get isEmpty => matches.isEmpty && !failed && !signInRequired && !searched;

  /// Sources that were consulted but returned nothing, and sources that are
  /// not available right now -- shown as a one-line honest note.
  List<String> sourcesWith(String status) => [
        for (final e in sourceStatus.entries)
          if (e.value == status) e.key,
      ];
}

/// The ask used for reasoning when an attachment is sent without words. It
/// is never shown as the customer's message and never decides the language
/// (the reply follows the conversation language).
const askodoxAttachmentOnlyAsk =
    'The customer sent this attachment without a question. Say what it is and help with the likely need '
    '(where to get it nearby or online, a service for it, or what the document means).';

/// Combines the user's words with facts extracted from an attached photo or
/// file so the same intent → category → questions → matching pipeline runs
/// on both.
String askodoxAttachmentRequest(String userText, Object? facts) {
  final text = userText.trim();
  final clean = (facts ?? '').toString().trim();
  if (clean.isEmpty || clean.toLowerCase() == 'null') return text;
  return '$text\nAttachment facts: $clean';
}

/// Reply used when the AI reply is unavailable and the deal still needs a
/// category-specific detail (the deal brain's `lastQuestion`).
String askodoxDetailQuestionReply(String question, {required bool telugu}) =>
    telugu ? 'ఇంకా ఒక వివరం కావాలి: $question' : question;

/// Deterministic reply describing the embedded results when the AI reply is
/// unavailable. Honest about local vs online vs failure.
String askodoxResultsReply(AskodoxChatResults results, {required bool telugu}) {
  if (results.missingFields.isNotEmpty && results.matches.isEmpty) {
    final fields = results.missingFields
        .map((field) => field.replaceAll('_', ' '))
        .join(', ');
    return telugu
        ? 'మీకు సరిపోయేది వెతకడానికి ఇంకా ఈ వివరాలు కావాలి: $fields'
        : 'To find the right match I still need: $fields';
  }
  if (results.signInRequired && !results.hasLocal) {
    return telugu
        ? 'దగ్గర్లోని సెల్లర్లకి రిక్వెస్ట్ పంపడానికి సైన్ ఇన్ చేయండి.'
        : 'Sign in to send requests to local sellers and providers.';
  }
  if (results.failed) {
    return telugu
        ? askodoxTalk('ఇప్పుడు మ్యాచింగ్ సేవను చేరుకోలేకపోయాం. మీ అభ్యర్థన సురక్షితంగా ఉంది -- క్రింద "మళ్లీ ప్రయత్నించండి" నొక్కండి.')
        : askodoxWordsFor('I could not reach matching right now. Your request is safe -- tap Retry below.');
  }
  if (results.hasLocal) {
    return telugu
        ? 'మీరు అడిగినదానికి దగ్గర్లో సరిపోయేవి ఇవి. రిక్వెస్ట్ పంపండి, వారు ఒప్పుకున్నాకే కాంటాక్ట్ వివరాలు కనిపిస్తాయి.'
        : 'Here are local options that match your request. Send a request -- contact details appear only after they accept.';
  }
  if (results.online.isNotEmpty || results.videos.isNotEmpty) {
    // Only what really happened: an open request id / a real broadcast.
    final id = results.dealId ?? '';
    final sent = results.broadcastSent ?? 0;
    final next = sent > 0
        ? (telugu ? ' మీ రిక్వెస్ట్‌ని $sent నమోదైన ప్రొవైడర్లకు పంపాను.' : ' I sent your request to $sent registered provider(s).')
        : id.isNotEmpty
            // Internal ids never reach the customer's text (phone finding
            // "ID 47"); the request lives in Updates.
            ? (telugu ? ' మీ రిక్వెస్ట్ సేవ్ అయింది (అప్‌డేట్స్‌లో చూడండి).' : ' Your request is saved (see Updates).')
            : '';
    return telugu
        ? 'సరిచూసిన షాపు దగ్గర్లో ఇంకా దొరకలేదు.$next ఈలోగా ఆన్‌లైన్‌లో ఉన్నవి, వీడియోలు ఇవి.'
        : 'No verified local match yet.$next Meanwhile here are online options and videos.';
  }
  // The full, honest status (what was searched, broadcast count, open
  // request) is the notice under this reply -- not repeated here.
  return telugu ? 'ఇంకా సరైన ఫలితం దొరకలేదు -- వివరాలు క్రింద.' : 'Nothing suitable yet -- details below.';
}


/// Result sections shown in chat, in display order. Each row carries a
/// backend `segment`; rows from older backends fall back by source.
enum AskodoxResultSegment {
  askodoxMatches,
  registered,
  individual,
  // ONDC network shops (owner 2026-12-19): right after our own sellers.
  ondc,
  used,
  surplus,
  deals,
  nearbyExternal,
  widerLocal,
  jobs,
  online,
  // Affiliate / partner stores (Partner Hub): after local and normal online.
  partner,
  // Paid placements (Command Center sponsored campaigns): their own labelled
  // section, never ranked among organic results.
  sponsored,
  video,
}

AskodoxResultSegment askodoxSegmentOf(UniversalMatch match) {
  if (match.sponsored) return AskodoxResultSegment.sponsored;
  switch (match.segment) {
    case 'registered':
      return AskodoxResultSegment.registered;
    case 'individual':
      return AskodoxResultSegment.individual;
    case 'used':
      return AskodoxResultSegment.used;
    case 'surplus':
      return AskodoxResultSegment.surplus;
    case 'deals':
      return AskodoxResultSegment.deals;
    case 'nearby_external':
      return AskodoxResultSegment.nearbyExternal;
    case 'wider_local':
      return AskodoxResultSegment.widerLocal;
    case 'jobs':
      return AskodoxResultSegment.jobs;
    case 'partner':
      return AskodoxResultSegment.partner;
    case 'ondc':
      return AskodoxResultSegment.ondc;
  }
  return switch (chatResultActionFor(match)) {
    ChatResultAction.watchVideo => AskodoxResultSegment.video,
    ChatResultAction.openLink => AskodoxResultSegment.online,
    ChatResultAction.connect => AskodoxResultSegment.askodoxMatches,
    ChatResultAction.sendRequest => AskodoxResultSegment.registered,
    ChatResultAction.ondcCart => AskodoxResultSegment.ondc,
  };
}

const _notBuyableSegments = {AskodoxResultSegment.online, AskodoxResultSegment.video, AskodoxResultSegment.jobs};

/// Owner 2026-12-20 (design docs/designs/nothing-found 8.4): the search ran and NOTHING came back that can be
/// bought -- no ASKODOX seller, ONDC shop, nearby shop, deal, affiliate / partner / sponsored row and no web store
/// row with a price. Plain web pages (no price) and videos do not count. False when the search failed or a provider outage made it say nothing.
bool askodoxNothingBuyable(AskodoxChatResults results) {
  if (!results.searched || results.failed || results.signInRequired) return false;
  if (results.matches.isEmpty && askodoxProviderProblemText(results, telugu: false) != null) return false;
  return !results.matches.any(
      (m) => m.paidPlacementLabel != null || (m.price ?? 0) > 0 || !_notBuyableSegments.contains(askodoxSegmentOf(m)));
}

/// Plain label for a result's condition/source segment (Details sheet).
String askodoxSegmentLabel(String segment) => switch (segment) {
      'used' => 'Used / second-hand',
      'surplus' => 'Surplus / open-box / clearance',
      'deals' => 'Deal / offer',
      'individual' => 'Individual seller',
      'registered' => 'New (ASKODOX seller)',
      'nearby_external' => 'Nearby shop',
      'wider_local' => 'Wider local area',
      'jobs' => 'Job opening (from a job site)',
      'partner' => 'Partner store (affiliate link)',
      'ondc' => 'Shop on the government ONDC network',
      'sponsored' => 'Sponsored (paid placement)',
      _ => segment,
    };

String askodoxSegmentTitle(
  AskodoxResultSegment segment, {
  required bool telugu,
  required bool hasLocal,
  String lang = 'en',
}) {
  // Other app languages: the online/no-local headings from the label table.
  if (segment == AskodoxResultSegment.sponsored) {
    return switch (lang) {
      'te' => 'స్పాన్సర్డ్',
      'hi' => 'स्पॉन्सर्ड',
      _ => telugu ? 'స్పాన్సర్డ్' : 'Sponsored',
    };
  }
  if (lang != 'en' && lang != 'te' && segment == AskodoxResultSegment.partner) {
    return askodoxChatLabel('partner', lang);
  }
  if (lang != 'en' && lang != 'te' && segment == AskodoxResultSegment.online) {
    return hasLocal
        ? askodoxChatLabel('online', lang)
        : '${askodoxChatLabel('no_local', lang)} -- ${askodoxChatLabel('online', lang)}';
  }
  if (telugu) {
    return switch (segment) {
      AskodoxResultSegment.askodoxMatches => 'ASKODOX మ్యాచ్‌లు',
      AskodoxResultSegment.registered => 'ASKODOX సెల్లర్లు',
      AskodoxResultSegment.individual => 'సొంతంగా అమ్మేవాళ్ళు',
      AskodoxResultSegment.ondc => 'దగ్గర్లో షాప్‌లు (ప్రభుత్వ ONDC నెట్‌వర్క్)',
      AskodoxResultSegment.used => 'వాడిన / సెకండ్ హ్యాండ్',
      AskodoxResultSegment.surplus => 'సర్ప్లస్ / క్లియరెన్స్ / ఓపెన్-బాక్స్',
      AskodoxResultSegment.deals => 'డీల్స్ & ఆఫర్లు',
      AskodoxResultSegment.nearbyExternal => 'దగ్గరలోని షాపులు',
      AskodoxResultSegment.widerLocal => 'కొంచెం దూరంలోని షాపులు',
      AskodoxResultSegment.jobs => 'ఉద్యోగ అవకాశాలు',
      AskodoxResultSegment.online => hasLocal
          ? 'ఆన్‌లైన్ ఎంపికలు'
          : 'దగ్గర దొరకలేదు -- ఆన్‌లైన్ ఎంపికలు',
      AskodoxResultSegment.partner => 'భాగస్వామి స్టోర్లు',
      AskodoxResultSegment.sponsored => 'స్పాన్సర్డ్',
      AskodoxResultSegment.video => 'వీడియోలు & రివ్యూలు',
    };
  }
  return switch (segment) {
    AskodoxResultSegment.askodoxMatches => 'ASKODOX matches',
    AskodoxResultSegment.registered => 'ASKODOX sellers',
    AskodoxResultSegment.individual => 'Individual sellers',
    AskodoxResultSegment.ondc => 'Nearby shops (government ONDC network)',
    AskodoxResultSegment.used => 'Used / second-hand',
    AskodoxResultSegment.surplus => 'Surplus / clearance / open-box',
    AskodoxResultSegment.deals => 'Deals & offers',
    AskodoxResultSegment.nearbyExternal => 'Nearby shops',
    AskodoxResultSegment.widerLocal => 'Shops a little farther away',
    AskodoxResultSegment.jobs => 'Job openings',
    AskodoxResultSegment.online =>
      hasLocal ? 'Online options' : 'No local match yet -- online options',
    AskodoxResultSegment.partner => 'Partner stores',
    AskodoxResultSegment.sponsored => 'Sponsored',
    AskodoxResultSegment.video => 'Videos & reviews',
  };
}

/// Groups rows into non-empty sections in display order (no empty sections
/// are ever shown just to fill the screen).
List<(AskodoxResultSegment, List<UniversalMatch>)> askodoxGroupResults(
  List<UniversalMatch> matches, {
  /// Keep the order the rows came in (the server already put the most useful kind first) instead of the fixed one.
  bool asRanked = false,
}) {
  final groups = <AskodoxResultSegment, List<UniversalMatch>>{};
  for (final match in matches) {
    groups.putIfAbsent(askodoxSegmentOf(match), () => []).add(match);
  }
  return [
    for (final segment in asRanked ? groups.keys.toList() : AskodoxResultSegment.values)
      if (groups[segment] case final rows?) (segment, rows),
  ];
}

// ------------------------------------------------------ AI-first deal flow --

/// Messages that genuinely need the seller/provider (confirmation,
/// negotiation, booking, availability): only then are Send request /
/// Connect exposed on the local options.
bool askodoxWantsHumanAction(String text) {
  final t = ' ${text.toLowerCase()} ';
  return [
    r'\bcontact (the )?(seller|provider|shop|owner)\b',
    r'\bsend (a |the )?request\b',
    r'\b(book|reserve) (it|this|that|now|a slot)\b',
    r'\bconfirm (availability|the price|stock)\b',
    r'\bnegotiat',
    r"\bi('ll| will) take (it|this|that)\b",
    r'\b(place|confirm) (the )?order\b',
    r'\bcall (the )?(seller|shop|provider)\b',
    r'విక్రేతను సంప్రదించ',
    r'బుక్ చేయ',
    r'ఆర్డర్ చేయ',
  ].any((p) => RegExp(p).hasMatch(t));
}

/// Questions about options already shown (compare, reviews, distance...).
/// These stay in the AI conversation instead of starting a new search.
bool askodoxIsResultsQuestion(String text) {
  final t = ' ${text.toLowerCase()} ';
  final explicit = [
    r'\bcompare\b',
    r'\bwhich (one|is|should|of)\b',
    r'\bdifference between\b',
    r'\bhow far\b',
    r'\bis (it|this|that) (new|used|available|good|genuine)\b',
    r'\b(this|that|first|second|third|last) (one|option)\b',
    r'\breviews? (of|for|about) (this|that|it|them)\b',
    r'ఏది మంచిది',
    r'పోల్చ',
  ].any((p) => RegExp(p).hasMatch(t));
  // "best/cheapest/closest" only counts when asked as a question about the
  // shown options -- "I want the best mixer grinder" is a new request.
  final comparativeQuestion = t.contains('?') &&
      RegExp(r'\b(better|best|cheapest|cheaper|closest|nearest|reviews?)\b').hasMatch(t);
  return explicit || comparativeQuestion;
}

/// Sent with every question about shown options: ASKODOX answers only from
/// what the source actually provided -- never an invented rating, review,
/// condition, stock, specification, distance or seller reputation.
const askodoxGroundingRule =
    'Answer ONLY from the facts listed for each option. If a fact (price, rating, reviews, condition, stock, '
    'specifications, distance, seller verification) is "not provided", say it is not provided by the source -- '
    'never guess it, never say customers generally rate it well. Offer to ask the seller for seller-only facts.';

/// Short, factual description of an option so ASKODOX AI can discuss it.
/// Facts the source did not give are stated as "not provided".
String askodoxOptionContext(UniversalMatch match) {
  final parts = <String>[askodoxComparableLabel(match) ?? 'Option (no product name given by the source)'];
  if (match.subtitle?.trim().isNotEmpty == true) parts.add(match.subtitle!.trim());
  parts.add(match.price == null
      ? 'price: not provided'
      : match.priceVerified
          ? 'price ₹${match.price!.toStringAsFixed(0)}'
          : 'page text mentions ₹${match.price!.toStringAsFixed(0)} (unverified)');
  if (match.salaryText?.trim().isNotEmpty == true) parts.add('salary as stated: ${match.salaryText!.trim()}');
  parts.add(match.distanceKm == null ? 'distance: not provided' : '${match.distanceKm!.toStringAsFixed(1)} km away');
  parts.add(match.availability?.trim().isNotEmpty == true ? match.availability!.trim() : 'stock/availability: not provided');
  parts.add(match.ratingAverage == null
      ? 'rating/reviews: not provided'
      : 'rated ${match.ratingAverage!.toStringAsFixed(1)} (${match.reviewCount} reviews)');
  if (match.sourceName?.trim().isNotEmpty == true) parts.add('source: ${match.sourceName!.trim()}');
  if (match.segment?.isNotEmpty == true) parts.add('type: ${match.segment}');
  return parts.join('; ');
}

// ------------------------------------------------ universal routing --
// ONE decision for every question, any category:
//   ASKODOX AI answers what it can know (specs, comparisons, process, shown
//   data) -> the seller/provider only for facts/actions only they can give
//   (stock, final/negotiated price, delivery or appointment commitment)
//   -> Customer Care when AI + seller cannot resolve (support policy below).

enum AskodoxRoute { ai, seller, support }

/// Questions ASKODOX must not guess: seller-specific facts or commitments.
bool askodoxNeedsSeller(String text) {
  final t = ' ${text.toLowerCase()} ';
  return [
    r'\b(in|out of) stock\b',
    r'\bstock\b',
    r'\bis (it|this|that) (still )?available\b',
    r'\bavailable (today|tomorrow|now|this week)\b',
    r'\b(final|lowest|best|last) price\b',
    r'\bdiscount\b',
    r'\bcan (they|you|he|she) (do|give|make it)\b',
    r'\b(reduce|lower) the price\b',
    r'\bnegotiat',
    r'\b(deliver|delivery)\b.*\b(today|tomorrow|by|when|included|free|charge)\b',
    r'\b(free|home) delivery\b',
    r'\binstallation (included|free|charge)\b',
    r'\b(slot|appointment)\b',
    r'\b(come|visit|arrive) (today|tomorrow|at|on|by)\b',
    r'\bwhen can (they|you|he|she) (come|deliver|start)\b',
    'స్టాక్',
    'తగ్గిస్తారా',
    'తగ్గించ',
    'డిస్కౌంట్',
    'డెలివరీ',
    'ఎప్పుడు వస్తారు',
    'అందుబాటులో ఉందా',
    'ఫైనల్ ధర',
  ].any((p) => RegExp(p).hasMatch(t));
}

/// A price the customer proposes ("can they do ₹24,000?", "24000 ki istara").
double? askodoxOfferAmount(String text) {
  final match = RegExp(r'(?:₹|rs\.?|inr)?\s*(\d{1,3}(?:,\d{2,3})+|\d{3,7})(?:\s*(?:/-|rupees|రూపాయ))?',
          caseSensitive: false)
      .firstMatch(text);
  if (match == null) return null;
  final amount = double.tryParse(match.group(1)!.replaceAll(',', ''));
  final negotiating = RegExp(r'(can (they|you|he|she) do|for|at|offer|ok with|కి ఇస్తారా|ఇస్తారా|తగ్గించ)',
          caseSensitive: false)
      .hasMatch(text);
  return amount != null && amount >= 100 && negotiating ? amount : null;
}

/// Where this message goes. [hasOpenDeal]: a request is already with a
/// seller/provider in this conversation, so a seller question can be
/// relayed; otherwise ASKODOX answers what it can and offers Send request.
AskodoxRoute askodoxRouteMessage(String text,
    {required bool hasOpenDeal, int previousIssueTurns = 0}) {
  final support = askodoxAssessSupport(text, previousIssueTurns: previousIssueTurns);
  if (support.need != AskodoxSupportNeed.none) return AskodoxRoute.support;
  if (hasOpenDeal && askodoxNeedsSeller(text)) return AskodoxRoute.seller;
  return AskodoxRoute.ai;
}

String askodoxSellerRelayReply({required bool offer, required bool telugu}) => telugu
    ? (offer
        ? 'మీరు చెప్పిన ధరను ASKODOX ద్వారా సెల్లర్‌కి పంపాను. వారి జవాబు కింది డీల్ కార్డ్‌లో కనిపిస్తుంది; మీ ఫోన్ నంబర్ ఇవ్వను.'
        : 'ఇది సెల్లర్ మాత్రమే ఖచ్చితంగా చెప్పగలరు, అందుకే ASKODOX ద్వారా వారిని అడిగాను. వారి జవాబు కింది డీల్ కార్డ్‌లో కనిపిస్తుంది.')
    : (offer
        ? "I've sent your price proposal to the seller through ASKODOX. Their answer will appear on the deal card below -- your phone number is not shared."
        : 'Only the seller can confirm this, so I asked them through ASKODOX. Their answer will appear on the deal card below.');

String askodoxSellerQuestionHint({required bool telugu}) => telugu
    ? '\n\nస్టాక్/ఫైనల్ ధర/డెలివరీ గురించి సెల్లర్ మాత్రమే ఖాయంగా చెప్పగలరు. నచ్చినదానిపై "రిక్వెస్ట్ పంపండి" నొక్కితే ఈ ప్రశ్నను వారికి పంపుతాను.'
    : '\n\nStock, final price and delivery can only be confirmed by the seller -- tap "Send request" on an option and I will send them this question.';

// --------------------------------------------------------- support policy --

enum AskodoxSupportNeed { none, afterAiAttempt, immediate }

class AskodoxSupportAssessment {
  const AskodoxSupportAssessment(this.need, {this.category = 'GENERAL'});
  final AskodoxSupportNeed need;
  final String category;
  bool get critical => need == AskodoxSupportNeed.immediate;
}

const _criticalSupport = <String, List<String>>{
  'PAYMENT': [r'\bpayment (failed|failure|issue|problem|stuck|not (done|received|reflected|confirmed))', r'\brefund\b', r'money (was )?(deducted|debited)', r'\bupi\b.*\b(fail|stuck)', r'డబ్బులు (పోయాయి|కట్)'],
  'DISPUTE': [r'\bdispute\b', r'\bcheat', r'\bscam\b', r'\bfraud\b', r'మోసం'],
  'ORDER': [r'order (not|never) (delivered|received|arrived)', r'\bwrong (item|product)\b', r'\bdamaged\b', r'\bmissing item'],
  'SAFETY': [r'\bunsafe\b', r'\bharass', r'\bthreat', r'\babuse', r'\bemergency\b'],
  'ACCOUNT': [r'account (hacked|blocked|locked|suspended)', r"\bcan('|no)t (log ?in|sign in)\b", r'\botp not\b'],
};

const _issueWords = [
  r'\bproblem\b', r'\bissue\b', r'not working', r'\berror\b', r'\bcomplain', r'\bbroken\b',
  r'\bcrash', r'\bfailed\b', r'సమస్య', r'పని చేయడం లేదు',
];

const _unresolvedWords = [
  r'\bstill\b', r"didn'?t (help|work)", r'not (solved|resolved|fixed)', r'ఇంకా అలాగే',
];

const _askForHumanWords = [
  r'\bhuman\b', r'\b(real )?agent\b', r'\b(talk|speak|chat) (to|with) (support|someone|a person)\b',
  r'customer (care|support)', r'సపోర్ట్',
];

bool _matchesAny(String text, List<String> patterns) =>
    patterns.any((p) => RegExp(p).hasMatch(text));

/// ASKODOX AI is first-line support. Support escalation is offered only
/// when the AI could not resolve the issue ([previousIssueTurns] earlier
/// problem messages, or the user says it is still unresolved), or
/// immediately for critical payment/dispute/order/safety/account problems.
AskodoxSupportAssessment askodoxAssessSupport(
  String text, {
  required int previousIssueTurns,
}) {
  final t = ' ${text.toLowerCase()} ';
  for (final entry in _criticalSupport.entries) {
    if (_matchesAny(t, entry.value)) {
      return AskodoxSupportAssessment(AskodoxSupportNeed.immediate, category: entry.key);
    }
  }
  // The user explicitly asks for a person / Customer Care: ASKODOX AI answers FIRST (owner 2026-11-15, pani D);
  // "Send to ASKODOX team" is offered only when they ask again after the AI tried.
  if (_matchesAny(t, _askForHumanWords)) {
    return previousIssueTurns >= 1
        ? const AskodoxSupportAssessment(AskodoxSupportNeed.afterAiAttempt)
        : const AskodoxSupportAssessment(AskodoxSupportNeed.none);
  }
  // The same problem persists after ASKODOX AI already tried to help.
  final issue = _matchesAny(t, _issueWords) || _matchesAny(t, _unresolvedWords);
  if (issue && previousIssueTurns >= 1) {
    return const AskodoxSupportAssessment(AskodoxSupportNeed.afterAiAttempt, category: 'TECHNICAL');
  }
  return const AskodoxSupportAssessment(AskodoxSupportNeed.none);
}

/// Whether a message describes a problem (used to count AI attempts).
bool askodoxLooksLikeIssue(String text) {
  final t = ' ${text.toLowerCase()} ';
  return _matchesAny(t, _issueWords) ||
      _matchesAny(t, _askForHumanWords) || // asking for Customer Care counts as the AI's first try
      _matchesAny(t, _unresolvedWords) ||
      _criticalSupport.values.any((patterns) => _matchesAny(t, patterns));
}

/// Prefixes of the contexts that describe ONE result option (what [askodoxOptionReply] may quote). Every other
/// context (money facts, photo / app-care / sign-off guidance) is an instruction to the AI and is never shown.
const askodoxOptionContextPrefixes = ['Option the user is asking about: ', 'Compare for the user. Selected: '];

/// The option facts inside [context], or null when [context] is AI guidance (owner 2026-12-04: with the AI down a
/// payments question showed the whole English instruction block as the answer).
String? askodoxOptionFactsOf(String? context) {
  if (context == null) return null;
  for (final prefix in askodoxOptionContextPrefixes) {
    if (context.startsWith(prefix)) return context.substring(prefix.length).split('\n').first.trim();
  }
  return null;
}

/// Deterministic reply when the user asks about one option and the AI reply
/// is unavailable: stay in the conversation, facts first, human last.
String askodoxOptionReply(String optionContext, {required bool telugu}) => telugu
    ? 'దీని గురించి నాకు తెలిసింది: $optionContext. ఇంకా ఏమైనా అడగండి; సెల్లర్ నుంచే తెలుసుకోవాలంటే "రిక్వెస్ట్ పంపండి" నొక్కండి.'
    : 'Here is what I know about this option: $optionContext. Ask me anything else, or tap Send request when you want the seller to confirm.';

/// Reply when the user needs the seller/provider to act.
String askodoxHumanActionReply({required bool telugu}) => telugu
    ? 'సరే. మీకు నచ్చినదానిపై "రిక్వెస్ట్ పంపండి" నొక్కండి. సెల్లర్ ఒప్పుకున్నాకే కాంటాక్ట్ వివరాలు కనిపిస్తాయి.'
    : 'Sure. Tap Send request on the option you want -- the seller confirms first, and contact details are shared only after they accept.';


const _sourceNames = {
  'askodox': ('ASKODOX sellers', 'ASKODOX సెల్లర్లు'),
  'nearby': ('nearby businesses', 'దగ్గరలోని వ్యాపారాలు'),
  'used_deals': ('used/deals pages', 'పాత/ఆఫర్ పేజీలు'),
  'online': ('online stores', 'ఆన్‌లైన్ స్టోర్లు'),
  'videos': ('videos', 'వీడియోలు'),
  'jobs': ('job sites', 'ఉద్యోగ సైట్లు'),
  'marketplaces': ('marketplaces', 'మార్కెట్‌ప్లేస్‌లు'),
};

/// Source statuses that mean "the provider failed", never "nothing found"
/// (mirrors backend provider_failure.FAILURE_STATES).
const askodoxProviderFailureStatuses = {'quota_exhausted', 'rate_limited', 'auth_failed', 'error'};

/// One line naming each failing source and WHY (quota used up, too many
/// requests, service key, not reachable) -- shown apart from "no results".
/// Null when every source answered.
String? askodoxProviderProblemText(AskodoxChatResults results, {required bool telugu}) {
  String reason(String status) => switch (status) {
        'quota_exhausted' => telugu ? 'సెర్చ్ కోటా అయిపోయింది' : 'search quota used up',
        'rate_limited' => telugu ? askodoxTalk('చాలా అభ్యర్థనలు -- కాసేపట్లో మళ్లీ') : askodoxWordsFor('too many requests -- try again shortly'),
        'auth_failed' => telugu ? askodoxTalk('సర్వీస్ కీ సమస్య') : askodoxWordsFor('service key problem'),
        _ => telugu ? askodoxTalk('చేరుకోలేకపోయాను') : askodoxWordsFor('could not be reached'),
      };
  final byReason = <String, List<String>>{};
  for (final e in results.sourceStatus.entries) {
    if (!askodoxProviderFailureStatuses.contains(e.value)) continue;
    final name = _sourceNames[e.key];
    if (name == null) continue;
    byReason.putIfAbsent(e.value, () => []).add(telugu ? name.$2 : askodoxInWords(name.$1));
  }
  if (byReason.isEmpty) return null;
  final parts = [for (final e in byReason.entries) '${e.value.join(', ')}: ${reason(e.key)}'];
  return telugu
      ? '${parts.join(' · ')}. ఇది మా వైపు సమస్య, ఫలితాలు లేవని కాదు.'
      : '${parts.join(' · ')}. This is a service problem -- not "no results".';
}

const _downStatuses = {'error', 'unavailable', 'disabled', 'quota_exhausted', 'rate_limited', 'auth_failed', 'needs_location', 'not_configured'};

final _claimsResults = RegExp(
    // "here is / here are" claims results only with a results noun: "Here is
    // a rough cost breakdown" is guidance, not a claim (APK 1311).
    r'\b(here are (?!(?:\S+ ){0,3}(?:tips|steps|points|things|factors|questions|reasons|ways|considerations|'
    r'estimates?|costs?|numbers|calculations?|pros|cons|checks)\b)|'
    r'here is (?:some |a few |the |your |\d+ )?(?:(?:best |top |nearby |local )?(?:options|results|matches|'
    r'shops|stores|sellers|dealers|listings|providers|products))|showing|'
    r'(?:^|(?<=[.!?]\s))(?:finding|searching for)\b|finding .{0,60}\bfor you\b|'
    r"i(?:'m| am) (?:now )?(?:showing|finding|searching|checking|looking|fetching)|"
    r"(?:i(?:'m| am)|let me|we(?:'re| are)) searching|"
    r'found (?:some|these|a few|\d+)|'
    r'results? (?:will )?(?:appear|are|is) (?:below|shown)|let me (?:find|show|check|search|look)|'
    r'finding (?:you )?(?:some |the )?(?:options|results)|options below)\b'
    r'|చూపిస్తున్నాను|వెతుకుతున్నాను|ఇవి ఉన్నాయి|క్రింద ఉన్నాయి|दिखा रहा|दिखा रही|ढूंढ रहा|ढूंढ रही|ये रहे',
    caseSensitive: false,
    multiLine: true);

/// The reply without its last line when that line is a question (the app
/// asks its own single question instead -- never two questions in a turn).
String askodoxWithoutTrailingQuestion(String reply) {
  final lines = reply.trim().split('\n');
  while (lines.isNotEmpty && (lines.last.trim().isEmpty || RegExp(r'[?？]\s*$').hasMatch(lines.last))) {
    lines.removeLast();
  }
  return lines.join('\n').trim();
}

/// The reply says results are shown / being found.
bool askodoxReplyClaimsResults(String reply) => _claimsResults.hasMatch(reply);

/// The reply without the sentences / lines that claim results; everything
/// else (the answer, estimates, advice, the question) is kept. A turn with
/// no cards loses only its false claim, never its reasoning (APK 1311: a
/// whole cost / quantity answer was replaced by a canned line).
String askodoxStripResultClaims(String reply) {
  final kept = <String>[];
  for (final line in reply.split('\n')) {
    final sentences = line.split(RegExp(r'(?<=[.!?।])\s+'));
    final clean = sentences.where((sentence) => !_claimsResults.hasMatch(sentence)).join(' ').trimRight();
    if (clean.trim().isNotEmpty || line.trim().isEmpty) kept.add(clean);
  }
  return kept.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// Rupee figures a reply states: "₹20,000", "Rs 23000", "20k", "1.2 lakh",
/// "20 వేలు", and ranges whose unit is written once ("20 నుంచి 23 వేలు",
/// "20-23k"). Figures below ₹500 are ignored (counts, sizes, years...).
List<double> askodoxRupeeFigures(String text) {
  double unit(String? u) {
    final w = (u ?? '').toLowerCase();
    if (w.isEmpty) return 1;
    if (w == 'k' || w.startsWith('thousand') || w.startsWith('వేల') || w.startsWith('వేలు') || w.startsWith('हज़ार') ||
        w.startsWith('हजार')) {
      return 1000;
    }
    if (w.startsWith('lakh') || w.startsWith('lac') || w == 'l' || w.startsWith('లక్ష') || w.startsWith('लाख')) {
      return 100000;
    }
    return 1;
  }

  double? parse(String raw) => double.tryParse(raw.replaceAll(',', ''));
  const units = r'(k(?![a-z])|thousands?|lakhs?|lacs?|l(?![a-z])|వేల\S*|లక్ష\S*|हज़ार|हजार|लाख)';
  final out = <double>[];
  final taken = <int>[];
  final range = RegExp(
      r'(₹|rs\.?|inr)?\s*([0-9][0-9,]*(?:\.[0-9]+)?)\s*' + units + r'?\s*(?:-|–|to|నుంచి|నుండి|से)\s*(₹|rs\.?|inr)?\s*([0-9][0-9,]*(?:\.[0-9]+)?)\s*' + units + r'?',
      caseSensitive: false);
  for (final m in range.allMatches(text)) {
    final rupee = m.group(1) != null || m.group(4) != null;
    final u1 = m.group(3), u2 = m.group(6);
    if (!rupee && u1 == null && u2 == null) continue;
    final a = parse(m.group(2)!), b = parse(m.group(5)!);
    if (a == null || b == null) continue;
    out..add(a * unit(u1 ?? u2))..add(b * unit(u2 ?? u1));
    taken.add(m.start);
  }
  // Without a ₹ / Rs the unit must be a word ("20 thousand", "20 వేలు"):
  // a bare "4k" is a screen, not a price.
  const wordUnits = r'(thousands?|lakhs?|lacs?|వేల\S*|లక్ష\S*|हज़ार|हजार|लाख)';
  final single = RegExp(r'(₹|rs\.?|inr)\s*([0-9][0-9,]*(?:\.[0-9]+)?)\s*' + units + r'?|([0-9][0-9,]*(?:\.[0-9]+)?)\s*' + wordUnits,
      caseSensitive: false);
  final ranges = range.allMatches(text).where((m) => taken.contains(m.start)).toList();
  for (final m in single.allMatches(text)) {
    if (ranges.any((r) => m.start >= r.start && m.start < r.end)) continue;
    final value = m.group(2) != null ? parse(m.group(2)!) : parse(m.group(4)!);
    if (value == null) continue;
    out.add(value * unit(m.group(2) != null ? m.group(3) : m.group(5)));
  }
  return out.where((v) => v >= 500).toList();
}

/// The reply's own price figures disagree with the prices on the cards
/// shown with it (owner 2026-11-04: reply "20-23 thousand", cards up to
/// ₹40,000 -- the reply came from the model's memory, the cards from live
/// store pages). The AI's answer is NEVER cut (owner 2026-12-17: a camera
/// quality answer vanished because its price was far from cheap cards): the
/// whole answer stays and one line with the cards' real range is added under
/// it. Figures the customer said themselves (their budget) are never counted
/// as disagreeing. Null = no change.
String? askodoxReconcileReplyPrices(String reply, List<UniversalMatch> cards,
    {required bool telugu, String userText = ''}) {
  final prices = [
    for (final c in cards)
      if (c.source != 'content' && (c.price ?? 0) >= 500) c.price!,
  ]..sort();
  if (prices.isEmpty) return null;
  final low = prices.first, high = prices.last;
  // Their own figures: "₹25,000", "25 వేలు", or a bare "25000" in their words.
  final said = [
    ...askodoxRupeeFigures(userText),
    for (final m in RegExp(r'[0-9][0-9,]*(?:\.[0-9]+)?').allMatches(userText))
      if ((double.tryParse(m.group(0)!.replaceAll(',', '')) ?? 0) >= 500) double.parse(m.group(0)!.replaceAll(',', '')),
  ];
  bool theirs(double v) => said.any((s) => (s - v).abs() <= s * 0.02);
  bool off(double v) => !theirs(v) && (v < low * 0.7 || v > high * 1.4);
  if (!askodoxRupeeFigures(reply).any(off)) return null;
  String rupees(double v) {
    final digits = v.round().toString();
    if (digits.length <= 3) return '₹$digits';
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final groups = <String>[];
    while (rest.length > 2) {
      groups.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) groups.insert(0, rest);
    return '₹${groups.join(',')},$last3';
  }

  final range = low == high ? rupees(low) : '${rupees(low)} – ${rupees(high)}';
  final line = telugu
      ? 'కింద చూపిన వాటిలో ఇప్పటి ధర: **$range** (స్టోర్ పేజీల ప్రకారం; మారవచ్చు).'
      : 'Prices on the listings below right now: **$range** (from the store pages; they can change).';
  final rest = reply.trim();
  return rest.isEmpty ? line : '$rest\n\n$line';
}

/// The reply names a size other than the one the customer gave ("Size 8
/// or 9" when they said 9) -- an explicit constraint must never change.
bool askodoxReplyAltersSize(String reply, String? size) {
  final kept = (size ?? '').replaceAll(RegExp(r'\s+'), '').toLowerCase();
  if (kept.isEmpty || kept == 'any') return false;
  final said = RegExp(r'\bsize\s*([0-9]{1,2}(?:\.5)?(?:\s*(?:or|/|-|to)\s*[0-9]{1,2}(?:\.5)?)?)',
          caseSensitive: false)
      .allMatches(reply)
      .map((m) => m.group(1)!.replaceAll(RegExp(r'\s+'), '').toLowerCase());
  return said.any((value) => value != kept && kept != 'uk$value' && kept != 'eu$value');
}

/// What to say when NO cards are shown this turn: the next question when
/// one is pending, the honest search outcome when a search ran, else a plain
/// "not searched yet" -- never "showing options".
String askodoxNoCardsReply({AskodoxChatResults? results, String? question, required bool telugu}) {
  if (question != null && question.trim().isNotEmpty) return askodoxDetailQuestionReply(question, telugu: telugu);
  if (results != null) return askodoxResultsReply(results, telugu: telugu);
  return telugu
      ? 'ఇంకా వెతకలేదు -- మీకు ఏం కావాలో కొంచెం చెప్పండి.'
      : "I haven't searched yet -- tell me a little more about what you need.";
}

/// Honest empty-results line: what was actually searched, what could not be
/// reached, and what happens next (a real broadcast count, the open
/// request, or signing in to save it) -- never a generic "saved".
String askodoxNoResultsText(AskodoxChatResults results, {required bool telugu}) {
  String names(String status) => [
        for (final e in results.sourceStatus.entries)
          if (e.value == status && _sourceNames.containsKey(e.key))
            telugu ? _sourceNames[e.key]!.$2 : askodoxInWords(_sourceNames[e.key]!.$1),
      ].join(', ');
  final searched = names('no_results');
  // Every way a source can be down is said -- never silently skipped
  // (Brave out of credit, Places not enabled, a source switched off).
  final failed = [
    for (final e in results.sourceStatus.entries)
      if (_downStatuses.contains(e.value) && _sourceNames.containsKey(e.key))
        telugu ? _sourceNames[e.key]!.$2 : askodoxInWords(_sourceNames[e.key]!.$1),
  ].join(', ');
  final parts = <String>[];
  if (searched.isNotEmpty) {
    parts.add(telugu ? 'వెతికాను: $searched -- సరైన ఫలితం లేదు.' : 'Searched $searched -- nothing suitable yet.');
  } else if (failed.isNotEmpty) {
    // Nothing answered: a failure, not an empty market.
    parts.add(telugu ? askodoxTalk('ఇప్పుడు వెతకలేకపోయాను.') : askodoxWordsFor('I could not search right now.'));
  } else {
    parts.add(telugu ? 'ఇంకా సరైన ఫలితం దొరకలేదు.' : 'No suitable result yet.');
  }
  if (failed.isNotEmpty) {
    parts.add(telugu ? '$failed ఇప్పుడు చూడలేకపోయాను.' : '$failed could not be reached right now.');
  }
  final sent = results.broadcastSent ?? 0;
  final id = results.dealId ?? '';
  if (sent > 0) {
    parts.add(telugu
        ? 'మీ రిక్వెస్ట్‌ని దగ్గర్లోని $sent నమోదైన ASKODOX ప్రొవైడర్లకు పంపాను; వారి జవాబులు ఇక్కడే కనిపిస్తాయి.'
        : 'I sent your request to $sent registered ASKODOX provider(s) nearby; their replies will appear here.');
  } else if (id.isNotEmpty) {
    parts.add(telugu
        ? 'రిక్వెస్ట్ సేవ్ అయింది (అప్‌డేట్స్‌లో); ఎవరైనా జవాబు ఇవ్వగానే చెబుతాను. ఇది చేసే వారు తెలుసా? వారిని ASKODOX కి సూచించండి, దగ్గర్లోని లీడ్స్ వారికి నేరుగా వస్తాయి.'
        : 'Request saved (in Updates) -- I will tell you when someone responds. Know someone who does this? Refer them to ASKODOX -- they get direct local leads.');
  } else {
    parts.add(telugu
        ? 'ప్రొవైడర్లు మీకు జవాబు ఇచ్చేలా ఈ అవసరాన్ని సేవ్ చేయడానికి సైన్ ఇన్ చేయండి.'
        : 'Sign in to save this need so providers can reply to you.');
  }
  return parts.join(' ');
}

/// The comparison columns shown after a request (the approved reference:
/// LOCAL | SPONSORED | ONLINE, extended only when a type is present).
/// Paid placements keep their own column and label; they never change the
/// order of the organic rows inside the other columns.
enum AskodoxCompareKind { local, jobs, deals, sponsored, online, affiliate, news, used, surplus, videos, shorts }

AskodoxCompareKind askodoxCompareKindOf(UniversalMatch match) =>
    // Staff-approved news / guides get their own group inside the same
    // conversation results (no separate screen to hunt for).
    match.source == 'content' && !match.sponsored ? AskodoxCompareKind.news : _compareKindBySegment(match);

AskodoxCompareKind _compareKindBySegment(UniversalMatch match) => switch (askodoxSegmentOf(match)) {
      AskodoxResultSegment.askodoxMatches ||
      AskodoxResultSegment.registered ||
      AskodoxResultSegment.individual ||
      AskodoxResultSegment.nearbyExternal ||
      AskodoxResultSegment.widerLocal ||
      AskodoxResultSegment.ondc =>
        AskodoxCompareKind.local,
      AskodoxResultSegment.jobs => AskodoxCompareKind.jobs,
      AskodoxResultSegment.deals => AskodoxCompareKind.deals,
      AskodoxResultSegment.sponsored => AskodoxCompareKind.sponsored,
      AskodoxResultSegment.online => AskodoxCompareKind.online,
      AskodoxResultSegment.partner => AskodoxCompareKind.affiliate,
      AskodoxResultSegment.used => AskodoxCompareKind.used,
      AskodoxResultSegment.surplus => AskodoxCompareKind.surplus,
      // A confidently identified YouTube Short gets its own group;
      // ordinary videos stay in Videos.
      AskodoxResultSegment.video =>
        match.videoFormat == 'short' ? AskodoxCompareKind.shorts : AskodoxCompareKind.videos,
    };

/// Only the kinds this request actually returned, in column order; rows keep
/// their organic order inside each kind.
List<(AskodoxCompareKind, List<UniversalMatch>)> askodoxCompareGroups(List<UniversalMatch> matches) {
  final groups = <AskodoxCompareKind, List<UniversalMatch>>{};
  for (final match in matches) {
    groups.putIfAbsent(askodoxCompareKindOf(match), () => []).add(match);
  }
  return [
    for (final kind in AskodoxCompareKind.values)
      if (groups[kind] case final rows?) (kind, rows),
  ];
}

/// How many results of each group the "All" tab previews; the rest are one
/// tap away ("View all" / the group's own tab).
const askodoxAllPreviewPerGroup = 2;

/// Width of a result card in a horizontal rail (a phone shows ~1.5).
const askodoxCompactCardWidth = 236.0;

String askodoxCompareLabel(AskodoxCompareKind kind, String lang) => switch (lang) {
      'te' => switch (kind) {
          AskodoxCompareKind.local => 'స్థానికం',
          AskodoxCompareKind.jobs => 'ఉద్యోగాలు',
          AskodoxCompareKind.deals => 'డీల్స్',
          AskodoxCompareKind.sponsored => 'స్పాన్సర్డ్',
          AskodoxCompareKind.online => 'ఆన్‌లైన్',
          AskodoxCompareKind.affiliate => 'Affiliate',
          AskodoxCompareKind.news => 'వార్తలు',
          AskodoxCompareKind.used => 'వాడినవి',
          AskodoxCompareKind.surplus => 'సర్ప్లస్',
          AskodoxCompareKind.videos => 'వీడియోలు',
          AskodoxCompareKind.shorts => 'షార్ట్స్',
        },
      'hi' => switch (kind) {
          AskodoxCompareKind.local => 'लोकल',
          AskodoxCompareKind.jobs => 'नौकरियाँ',
          AskodoxCompareKind.deals => 'डील्स',
          AskodoxCompareKind.sponsored => 'स्पॉन्सर्ड',
          AskodoxCompareKind.online => 'ऑनलाइन',
          AskodoxCompareKind.affiliate => 'Affiliate',
          AskodoxCompareKind.news => 'ख़बरें',
          AskodoxCompareKind.used => 'पुराना',
          AskodoxCompareKind.surplus => 'सरप्लस',
          AskodoxCompareKind.videos => 'वीडियो',
          AskodoxCompareKind.shorts => 'शॉर्ट्स',
        },
      _ => switch (kind) {
          AskodoxCompareKind.local => 'Local',
          AskodoxCompareKind.jobs => 'Jobs',
          AskodoxCompareKind.deals => 'Deals',
          AskodoxCompareKind.sponsored => 'Sponsored',
          AskodoxCompareKind.online => 'Online',
          AskodoxCompareKind.affiliate => 'Affiliate',
          AskodoxCompareKind.news => 'News',
          AskodoxCompareKind.used => 'Used',
          AskodoxCompareKind.surplus => 'Surplus',
          AskodoxCompareKind.videos => 'Videos',
          AskodoxCompareKind.shorts => 'Shorts',
        },
    };


/// The customer asked for videos / reviews / demos (English, Telugu, Hindi).
/// Such a message is always a real search -- the chat never answers it with
/// an AI "here are the videos" claim that shows nothing.
final _videoAsk = RegExp(
    r'\b(videos?|reviews?|youtube|unboxing|demo|comparison|reels?|shorts|clips?)\b|(వీడియో|విడియో|రివ్యూ|రివ్యు|సమీక్ష|పోలిక|యూట్యూబ్|वीडियो|रिव्यू|समीक्षा)',
    caseSensitive: false);

bool askodoxAsksForVideos(String text) => _videoAsk.hasMatch(text);

/// Asking ASKODOX to MAKE a video / reel ("ఈ వీడియో క్రియేట్ చేయగలుగుతారా?" with
/// two photos -- owner phone test 2026-12-05) is never a video search and
/// never a shopping deal. Same words as the backend's _VIDEO_CREATE; a
/// "video call" is not making a video.
final _videoCreate = RegExp(
    r'\b(create|make|generate|animate|produce|render)\b[^.?!\n]{0,40}\b(videos?|reels?|shorts|clips?|animation)\b'
    r'|\b(videos?|reels?|clips?)\b[^.?!\n]{0,30}\b(create|make|generate|animate|banao|banado|banaiye|cheyyi|cheyi|tayaru)\w*'
    r'|(వీడియో|విడియో|రీల్)[^.?!\n]{0,40}(క్రియేట్|తయారు|జనరేట్|ఎడిట్|చేసి ?ఇవ్వ|చేసివ్వ|చేయగల|చెయ్యగల|చేయండి|చెయ్యండి|చేసిపెట్ట|మేక్)'
    r'|(క్రియేట్|తయారు|జనరేట్)[^.?!\n]{0,40}(వీడియో|విడియో|రీల్)'
    r'|(वीडियो|रील)[^.?!\n]{0,30}(बना|तैयार|क्रिएट|जनरेट)|(बना|तैयार|क्रिएट|जनरेट)[^.?!\n]{0,30}(वीडियो|रील)',
    caseSensitive: false);
final _videoCall = RegExp(r'\bvideo\s*calls?\b|వీడియో\s*కాల్|विडियो\s*कॉल|वीडियो\s*कॉल', caseSensitive: false);

bool askodoxAsksToCreateVideo(String text) => _videoCreate.hasMatch(text) && !_videoCall.hasMatch(text);

/// Talk ABOUT a video platform / its setup ("facebook and instagram videos
/// kuda chupinchali ga", "Meta API setup lo videos permission kavala?") is
/// conversation, not a request to search videos of something. Same words as
/// the backend's _PLATFORM_TALK.
final _platformTalk = RegExp(
    r'\b(facebook|fb|instagram|insta|ig|meta|whatsapp|youtube|yt|tiktok|snapchat|twitter|threads|api|apis|sdk|'
    r'app|apps|account|accounts|page|pages|profile|handle|setup|set\s*up|integration|integrate|configure|'
    r'configuration|config|login|channel|token|webhook|permission|permissions)\b'
    r'|ఫేస్‌?బుక్|ఇన్‌?స్టా|యూట్యూబ్|వాట్సాప్|फेसबुक|इंस्टाग्राम|यूट्यूब',
    caseSensitive: false);

bool askodoxTalksAboutVideoPlatform(String text) => _platformTalk.hasMatch(text);

/// The price line of a result card. A staff-catalog price is shown as the
/// listed price with its MRP / discount when the source states them; a price
/// found only in web-page text stays "Page mentions ₹X".
String? askodoxPriceLabel(UniversalMatch match, {required bool te}) {
  final base = _basePriceLabel(match, te: te);
  final offer = match.offerPrice;
  final parts = <String>[
    if (base != null) base,
    // A conditional price is never shown as THE price.
    if (offer != null)
      te
          ? '₹${offer.toStringAsFixed(0)} అర్హత ఉన్న ఆఫర్‌తో${match.offerCondition == null ? '' : ' (${match.offerCondition})'}'
          : askodoxSaid('₹{0} if you can use the offer{1}', [offer.toStringAsFixed(0), match.offerCondition == null ? '' : ' (${match.offerCondition})']),
    if (match.budgetFit == 'over') te ? 'మీ బడ్జెట్ కంటే ఎక్కువ' : askodoxSaid('Over your budget'),
    if (match.budgetFit == 'within_with_offer') te ? 'ఆఫర్‌తో మాత్రమే బడ్జెట్‌లో' : askodoxSaid('In budget only with the offer'),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String? _basePriceLabel(UniversalMatch match, {required bool te}) {
  final price = match.price;
  if (price == null) return null;
  final amount = '₹${price.toStringAsFixed(0)}';
  if (match.priceKind == 'starting_from') return te ? '$amount నుంచి (చౌకైన వేరియంట్)' : askodoxSaid('From {0} (cheapest kind)', [amount]);
  if (match.priceVerified) return amount;
  if (match.priceSource == 'catalog') {
    final mrp = match.originalPrice;
    if (mrp != null && mrp > price) {
      final off = match.discountPercent ?? ((mrp - price) / mrp * 100).round();
      return te
          ? '$amount (MRP ₹${mrp.toStringAsFixed(0)}, $off% తగ్గింపు)'
          : askodoxSaid('{0} (MRP ₹{1}, {2}% off)', [amount, mrp.toStringAsFixed(0), off]);
    }
    return amount;
  }
  return te ? 'పేజీలో $amount' : askodoxSaid('Page mentions {0}', [amount]);
}

/// "In stock" only when the source actually tracks stock; UNKNOWN is never
/// shown as a fact.
String? askodoxStockLabel(UniversalMatch match, {required bool te}) {
  switch ((match.stockStatus ?? '').toUpperCase()) {
    case 'IN_STOCK':
      return te ? 'స్టాక్‌లో ఉంది' : askodoxSaid('In stock');
    case 'OUT_OF_STOCK':
      return te ? 'స్టాక్ లేదు' : askodoxSaid('Out of stock');
  }
  return null;
}

/// When the price / stock was last checked, e.g. "Checked 3 Oct".
String? askodoxCheckedLabel(UniversalMatch match, {required bool te}) {
  final at = DateTime.tryParse(match.lastChecked ?? '');
  if (at == null) return null;
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final local = at.toLocal();
  final day = '${local.day} ${months[local.month - 1]}';
  return te ? '$day న చూశాను' : askodoxSaid('Checked {0}', [day]);
}


/// The size the customer stated, EXACTLY as stated ("size 9" -> "9",
/// "UK 9.5" -> "UK 9.5", "size 8 or 9" -> "8 or 9", "సైజు 9" -> "9").
/// Null when no size was named. Never widened or rounded.
String? askodoxExplicitSize(String text) {
  final t = text.trim();
  const number = r'[0-9]{1,2}(?:\.5)?';
  final range = '$number(?:\\s*(?:or|/|-|to)\\s*$number)?';
  final sized = RegExp('(?:\\bsize|సైజు|సైజ్|साइज़|साइज)\\s*(?:is\\s*|:\\s*)?($range|xxxl|xxl|xl|xs|s|m|l)\\b',
      caseSensitive: false).firstMatch(t);
  if (sized != null) return sized.group(1)!.trim();
  final system = RegExp('\\b(uk|eu)\\s*($number)\\b', caseSensitive: false).firstMatch(t);
  if (system != null) return '${system.group(1)!.toUpperCase()} ${system.group(2)}';
  return null;
}

/// "any", "no preference", "ఏదైనా", "कोई भी"...: the user does not mind for
/// THE field just asked -- it settles that one field only.
bool askodoxIsNoPreference(String text) {
  final t = text.trim().toLowerCase().replaceAll(RegExp(r'[.!?,]+$'), '');
  const words = {
    'any', 'anything', 'any brand', 'any one', 'anyone', 'no preference', "doesn't matter", 'does not matter',
    "don't care", 'dont care', 'whatever', 'no idea', 'not sure', 'skip',
    'ఏదైనా', 'ఏదైనా సరే', 'ఏదో ఒకటి', 'పర్వాలేదు', 'ఏదైనా పర్వాలేదు', 'తెలియదు',
    'कोई भी', 'कुछ भी', 'कोई फर्क नहीं', 'पता नहीं',
  };
  return words.contains(t);
}

/// Final recommendations wait while the advisor still needs a REQUIRED,
/// decision-changing answer (e.g. budget for a TV) -- unless the user asked
/// to see options now or asked for videos.
bool askodoxAdvisorHolds(AskodoxAdvisorView? advisor, {required bool showNow, required bool videoAsk}) =>
    advisor != null &&
    !advisor.ready &&
    advisor.required &&
    (advisor.question?.trim().isNotEmpty ?? false) &&
    !showNow &&
    !videoAsk;

// Online / local channel -- mirrors backend channel_preference.py. Longer
// online phrases first: "online shops" never counts as a local ask.
final _onlineChannel = RegExp(
    r'\b(online (?:shops?|stores?|links?|sites?|sellers?|marketplaces?)|order (?:it )?online|buy online|'
    r'online|on-line|websites?|web ?sites?|e-?commerce|internet)\b|'
    r'ఆన్\s*లైన్\S*|ఆన్‌లైన్\S*|వెబ్‌సైట్\S*|ऑनलाइन|वेबसाइट',
    caseSensitive: false);
final _localChannel = RegExp(
    r'\b(near ?(?:me|by|here)|nearby|around me|in my area|local(?:ly)?|offline|walk-?in|'
    r'shops?|stores?|dealers?|showrooms?|outlets?)\b|'
    r'దగ్గర\S*|నా దగ్గర|స్థానిక\S*|షాప్\S*|షాపు\S*|దుకాణ\S*|लोकल|पास में|नज़दीक|नजदीक|दुकान',
    caseSensitive: false);

/// 'online' / 'local' when the customer's own words name only one channel;
/// null when they name both or none (any category, en / te / hi).
String? askodoxChannelPreference(String text) {
  final online = _onlineChannel.hasMatch(text);
  final local = _localChannel.hasMatch(text.replaceAll(_onlineChannel, ' '));
  if (online && !local) return 'online';
  if (local && !online) return 'local';
  return null;
}

/// Result groups named in the customer's own words (any of en / te / hi).
List<String> askodoxRequestedGroups(String text) {
  final t = text.toLowerCase();
  return [
    // Reviews are the videos group on the backend (review videos, unboxing).
    if (RegExp(r'\b(videos?|shorts?|reels?|youtube|reviews?|unboxing)\b|వీడియో|రివ్యూ|वीडियो|रिव्यू').hasMatch(t))
      'videos',
    if (RegExp(r'\b(deals?|offers?|discounts?|coupons?|cashback|bank offer)\b|ఆఫర్|డీల్|ऑफ़र|डील').hasMatch(t))
      'deals',
  ];
}


/// Which canonical sections the chat draws for [shown] rows, and the reason
/// for every returned section it does not draw (Result Diagnostics).
({List<String> rendered, Map<String, String> hidden}) askodoxRenderedSections(
    ResultContract contract, List<UniversalMatch> shown, {String? heldReason}) {
  final ids = {for (final m in shown) m.id};
  final rendered = <String>[];
  final hidden = <String, String>{};
  for (final section in contract.sections) {
    if (section.itemIds.isEmpty) {
      // An asked-for empty section is drawn as its honest notice.
      if (section.requested && heldReason == null) rendered.add(section.kind);
      continue;
    }
    if (heldReason != null) {
      hidden[section.kind] = heldReason;
    } else if (section.itemIds.any(ids.contains)) {
      rendered.add(section.kind);
    } else {
      hidden[section.kind] = 'rows not passed to the chat view';
    }
  }
  return (rendered: rendered, hidden: hidden);
}

/// Results workspace size: full cards, one compact strip, or only a summary
/// line. Changing it never drops results, filters or the selection.
enum AskodoxResultsMode { expanded, compact, hidden }

/// The one-line summary shown when the results are folded: counts per kind
/// and the nearest local option (its distance is straight-line unless the
/// row says it was measured by road).
String askodoxResultsSummary(AskodoxChatResults results, {required bool telugu}) {
  final parts = <String>[];
  void add(int n, String en, String te) {
    if (n > 0) parts.add(telugu ? '$te $n' : '$en $n');
  }

  bool isDeal(UniversalMatch m) =>
      const {'deals', 'used', 'surplus'}.contains(m.segment) ||
      m.offerTitle?.trim().isNotEmpty == true ||
      m.offerPrice != null ||
      (m.originalPrice != null && m.price != null && m.originalPrice! > m.price!);
  final online = results.online;
  final deals = [for (final m in online) if (isDeal(m)) m];
  add(results.matches.length - results.videos.length, 'Results', 'ఫలితాలు');
  add(results.local.length, 'Local', 'దగ్గర');
  add(deals.length, 'Deals', 'డీల్స్');
  add(online.length - deals.length, 'Online', 'ఆన్‌లైన్');
  add(results.videos.length, 'Videos', 'వీడియోలు');
  final near = [for (final m in results.local) if (m.distanceKm != null) m]
    ..sort((a, b) => a.distanceKm!.compareTo(b.distanceKm!));
  if (near.isNotEmpty) {
    final m = near.first;
    final km = m.distanceKm! < 1 ? '${(m.distanceKm! * 1000).round()} m' : '${m.distanceKm!.toStringAsFixed(1)} km';
    parts.add(telugu ? 'దగ్గరగా: ${m.title} ($km)' : 'Nearest: ${m.title} ($km)');
  }
  return parts.join(' | ');
}

/// "2.4 km away (straight line)" -- result distances are measured point to
/// point; road distance is longer and comes from Maps directions.
String askodoxDistanceLabel(double km, {required bool telugu, bool byRoad = false}) {
  final value = km < 1 ? '${(km * 1000).round()} m' : '${km.toStringAsFixed(1)} km';
  if (byRoad) return telugu ? '$value (రోడ్డు మార్గం)' : '$value by road';
  return telugu ? '$value (నేరుగా)' : '$value (straight line)';
}


// ------------------------------------------------ comparison entities --
// A comparison is between real things. A place ("in Vuyyuru, Andhra
// Pradesh"), a price or constraint ("under ₹20,000"), a source or status
// label ("Sponsored", "In stock", "Online") is metadata of an option, never
// the option itself. Same rule as backend comparison_entities.py.

final _locationLead = RegExp(
    r'^\s*(in|near|at|around|from|within|nearby|close\s+to|located\s+in|based\s+in|lo|daggara|mein|me)\b',
    caseSensitive: false);
final _locationTail = RegExp(r'(లో|దగ్గర|వద్ద|में|के\s+पास)\s*$');
final _priceLike = RegExp(
    r'^\s*((under|below|above|over|within|upto|up\s+to|around|less\s+than|more\s+than|budget)\s*)?'
    r'(₹|rs\.?|inr)?\s*[\d,.]+\s*(k|l|lakh|lakhs|thousand|rs|rupees?|/-)?\s*$',
    caseSensitive: false);
final _constraintLead =
    RegExp(r'^\s*(under|below|above|over|within|upto|up\s+to|around|less\s+than|more\s+than)\b', caseSensitive: false);
const _metaLabels = {
  'available', 'unavailable', 'in stock', 'out of stock', 'stock', 'verified', 'unverified', 'not verified',
  'sponsored', 'ad', 'online', 'offline', 'local', 'nearby', 'open now', 'open', 'closed', 'new', 'used',
  'refurbished', 'deal', 'deals', 'offer', 'offers', 'result', 'results', 'option', 'options', 'item', 'items',
  'the other options', 'other options', 'the others', 'others', 'price not provided', 'not provided', 'unknown',
  'best', 'cheapest', 'nearest', 'top rated', 'featured', 'partner', 'affiliate', 'marketplace', 'store', 'shop',
  'seller', 'provider', 'listing',
};

/// True only for a phrase that can stand for a comparable thing.
bool askodoxIsEntityLabel(String? text, {Iterable<String?> locationLabels = const [], Iterable<String?> metaLabels = const []}) {
  final label = (text ?? '').replaceAll('"', ' ').replaceAll(RegExp(r'\s+'), ' ').trim()
      .replaceAll(RegExp(r'^[\s.,:;-]+|[\s.,:;-]+$'), '');
  if (label.isEmpty || !RegExp(r'[^\d\W_]', unicode: true).hasMatch(label)) return false;
  final low = label.toLowerCase();
  if (_metaLabels.contains(low)) return false;
  for (final m in metaLabels) {
    if ((m ?? '').trim().isNotEmpty && m!.trim().toLowerCase() == low) return false;
  }
  if (_locationLead.hasMatch(label) || _locationTail.hasMatch(label)) return false;
  if (_priceLike.hasMatch(label) || _constraintLead.hasMatch(label)) return false;
  for (final place in locationLabels) {
    final p = (place ?? '').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    if (p.isEmpty) continue;
    if (low == p || (low.length >= 4 && p.contains(low)) || p.startsWith(low)) return false;
  }
  return true;
}

/// The name a comparison may use for [match]: its title when that is a real
/// thing, otherwise the subtitle; null when the row names no thing at all.
String? askodoxComparableLabel(UniversalMatch match) {
  final places = [match.locationLabel];
  final meta = [match.source, match.sourceName, match.segment, match.availability, match.sponsoredLabel];
  for (final candidate in [match.title, match.subtitle]) {
    if (askodoxIsEntityLabel(candidate, locationLabels: places, metaLabels: meta)) return candidate!.trim();
  }
  return null;
}


// ------------------------------------------------------- Result Board --
// ONE board over the conversation, driven by the existing result state
// (_resultsByTurn / _pinnedResultsTurn / _resultsHiddenFor). States:
// expanded (fresh useful results) -> minimized pill ("7 Results • ₹20k
// phones ▲") -> restored; retired when a genuinely different need starts.
// Category-agnostic: it never reads what the rows are.

/// The customer asked for ONE answer ("the best one", "just one shop",
/// "ఒక్కటి చాలు", "sirf ek"), not a list to choose from.
final _singleResultAsk = RegExp(
    r'\b(the\s+best\s+one|best\s+one|just\s+one|only\s+one|one\s+best|top\s+(?:one|pick|1)|single\s+(?:best\s+)?'
    r'(?:option|one|result)|the\s+(?:nearest|cheapest|closest)\s+one|which\s+one\s+should\s+i\s+(?:buy|take|choose)|'
    r'sirf\s+ek|ek\s+hi|sabse\s+(?:accha|achha|best)|okkati|okkate)\b'
    r'|ఒక్కటి|ఒక్కటే|ఒకటి\s+చాలు|ఏదో\s+ఒకటి\s+చెప్పు|సబ్సే|सिर्फ\s+एक|एक\s+ही|सबसे\s+अच्छा',
    caseSensitive: false);

bool askodoxWantsSingleResult(String text) => _singleResultAsk.hasMatch(text);

/// The same results with only the first (best-ranked) row: one actionable
/// answer instead of a wall of cards.
AskodoxChatResults askodoxBestOnly(AskodoxChatResults results) {
  if (results.matches.length <= 1) return results;
  return AskodoxChatResults(
    dealId: results.dealId,
    matches: [results.matches.first],
    failed: results.failed,
    signInRequired: results.signInRequired,
    missingFields: results.missingFields,
    sourceStatus: results.sourceStatus,
    searched: results.searched,
    broadcastSent: results.broadcastSent,
    scopeMessage: results.scopeMessage,
    scopeMessageTe: results.scopeMessageTe,
    advice: results.advice,
    nextActions: results.nextActions,
    traceKey: results.traceKey,
    advisor: results.advisor,
    contract: results.contract,
  );
}

String _compactRupees(double value) {
  if (value >= 100000) {
    final l = value / 100000;
    return '₹${l == l.roundToDouble() ? l.toStringAsFixed(0) : l.toStringAsFixed(1)}L';
  }
  if (value >= 1000) {
    final k = value / 1000;
    return '₹${k == k.roundToDouble() ? k.toStringAsFixed(0) : k.toStringAsFixed(1)}k';
  }
  return '₹${value.toStringAsFixed(0)}';
}

/// The minimized board's one line: "7 Results • ₹20k phones". Budget and
/// subject come from what the search was FOR (never invented).
String askodoxBoardPillLabel(AskodoxChatResults results, {String? subject, double? budget, required String lang}) {
  final n = results.matches.length;
  final te = lang == 'te';
  final count = te ? '$n ఫలితాలు' : (n == 1 ? '1 Result' : '$n Results');
  final words = (subject ?? '').trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final about = [
    if (budget != null && budget > 0) _compactRupees(budget),
    if (words.isNotEmpty) words.take(4).join(' '),
  ].join(' ');
  return about.isEmpty ? count : '$count • $about';
}
