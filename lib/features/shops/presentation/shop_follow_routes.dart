import 'package:go_router/go_router.dart';
import '../../../core/navigation/said_words.dart';
import '../../product_check/product_check.dart';
import '../../auto_setup/auto_setup_screen.dart';
import '../../signup_interview/interview_screen.dart';

import '../../business/presentation/biz_work.dart' show AskodoxShopBookScreen, AskodoxMyWorkScreen;
import '../../finance/finance_item_screen.dart';
import '../../pos/presentation/shop_rating_screens.dart';
import '../../steps/presentation/bill_steps_screen.dart';
import '../../try_on/try_on_screen.dart';
import 'my_business_screens.dart';
import 'shop_follow_screens.dart';
import 'shop_post_screens.dart';
import '../../service_orders/service_steps_screens.dart';
import '../../ondc/ondc_orders_screen.dart';
import '../../service_orders/shop_extras_screens.dart';
import '../../followups/followups_screens.dart';
import '../../hospital/hospital_screens.dart';
import '../../buddy/buddy_screen.dart';
import '../../guide/guide_help_screen.dart';
import '../../guide/practice_screen.dart';
import '../../settings/theme_screen.dart';
import '../../guide/picture_guide_screen.dart';
import '../../pos/data/pos_payment_alerts.dart' show askodoxBankMailOn;
import '../../camera_ai/camera_ai_screen.dart';
import '../../memberships/memberships_screens.dart';
import '../../business_story/business_story.dart';
import '../../explainers/explainer_cards.dart';
import '../../home_hub/home_hub_screen.dart';
import '../../kitchen/kitchen_screen.dart';
import '../../vault/vault_screen.dart';
import '../../cash_count/cash_count_screen.dart';
import '../../creator_camera/creator_camera_screen.dart';
import '../../cash_count/note_check_screen.dart';
import '../../seats/seats_screens.dart';
import '../../seats/ticket_steps_screens.dart';
import '../../rights/rights_help_screen.dart';
import '../../money_study/money_study_screen.dart';
import '../../ask_links/ask_links_screen.dart';
import '../../face_talk/face_talk_screen.dart';
import '../../people_market/directory_screen.dart';
import '../../people_market/posts_screens.dart';
import '../../people_market/rx_screens.dart';
import '../../../config/router/old_shop_pages.dart';

/// Shop follows and shop updates (any signed-in person). `/shop/:id` is a legacy redirect in app_router,
/// so the shop screen uses `/shops/:id`.
final askodoxShopFollowRoutes = <GoRoute>[
  GoRoute(path: '/me/following', builder: (context, state) => const AskodoxFollowingShopsScreen()),
  // Marketplace wave 2B (owner 2026-12-11): the shops directory (before /shops/:id), prescriptions to nearby
  // pharmacies, and people's own posts (used items, rent, property sale, vehicles).
  GoRoute(
      path: '/shops/directory',
      builder: (context, state) => AskodoxShopsDirectoryScreen(kind: state.uri.queryParameters['kind'] ?? '')),
  GoRoute(path: '/me/prescriptions/new', builder: (context, state) => const AskodoxRxAskScreen()),
  GoRoute(path: '/me/prescriptions', builder: (context, state) => const AskodoxMyRxScreen()),
  GoRoute(path: '/posts', builder: (context, state) => AskodoxPostsBrowseScreen(kind: state.uri.queryParameters['kind'] ?? '')),
  GoRoute(path: '/posts/new', builder: (context, state) => AskodoxPostNewScreen(kind: state.uri.queryParameters['kind'] ?? '')),
  GoRoute(path: '/posts/mine', builder: (context, state) => const AskodoxMyPostsScreen()),
  GoRoute(path: '/posts/:id', builder: (context, state) => AskodoxPostScreen(postId: state.pathParameters['id']!)),
  GoRoute(
      path: '/posts/:id/talk/:thread',
      builder: (context, state) =>
          AskodoxPostTalkScreen(postId: state.pathParameters['id']!, threadId: state.pathParameters['thread']!)),
  GoRoute(
      path: '/shops/:id',
      builder: (context, state) => AskodoxShopPageScreen(businessId: state.pathParameters['id']!)),
  // Business Kit (owner 2026-11-24): a customer books; their own bookings, job cards and monthly plans.
  GoRoute(path: '/shops/:id/book', builder: (context, state) => AskodoxShopBookScreen(businessId: state.pathParameters['id']!)),
  // Way 8 (owner 2026-11-30): shows / trips with seats, and the person's own tickets.
  GoRoute(path: '/shops/:id/shows', builder: (context, state) => AskodoxPublicShowsScreen(businessId: state.pathParameters['id']!)),
  GoRoute(
      path: '/shops/:id/shows/:show',
      builder: (context, state) => AskodoxSeatShowScreen(
          businessId: state.pathParameters['id']!, showId: state.pathParameters['show']!, customer: true)),
  GoRoute(path: '/me/tickets', builder: (context, state) => const AskodoxMyTicketsScreen()),
  GoRoute(path: '/shows/near', builder: (context, state) => const AskodoxShowsNearStepsScreen()),
  GoRoute(path: '/me/bookings', builder: (context, state) => const AskodoxMyWorkScreen(kind: 'bookings')),
  GoRoute(path: '/me/jobs', builder: (context, state) => const AskodoxMyWorkScreen(kind: 'jobs')),
  // Marketplace wave 2 (owner 2026-12-11): send work to any shop that takes things in; size, compare, exchange.
  GoRoute(
      path: '/shops/:id/service',
      builder: (context, state) => AskodoxServiceAskStepsScreen(
          businessId: state.pathParameters['id']!, kind: state.uri.queryParameters['kind'] ?? '')),
  GoRoute(path: '/me/service-orders', builder: (context, state) => const AskodoxMyServiceOrdersScreen()),
  // ONDC network orders (owner 2026-12-19; backend /api/ondc/orders).
  GoRoute(path: '/me/ondc-orders', builder: (context, state) => const AskodoxOndcOrdersScreen()),
  GoRoute(path: '/me/measurements', builder: (context, state) => const AskodoxMeasurementsScreen()),
  GoRoute(
      path: '/shops/:id/products/:pid/size',
      builder: (context, state) =>
          AskodoxBuyerSizeScreen(businessId: state.pathParameters['id']!, productId: state.pathParameters['pid']!)),
  GoRoute(
      path: '/shops/:id/compare',
      builder: (context, state) => AskodoxCompareScreen(
          businessId: state.pathParameters['id']!, code: state.uri.queryParameters['code'] ?? '')),
  GoRoute(path: '/shops/:id/exchange', builder: (context, state) => AskodoxExchangeAskScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/me/exchange', builder: (context, state) => const AskodoxMyExchangesScreen()),
  GoRoute(path: '/me/monthly', builder: (context, state) => const AskodoxMyWorkScreen(kind: 'monthly')),
  GoRoute(path: '/me/memberships', builder: (context, state) => const AskodoxMyMembershipsScreen()),
  // Owner 2026-12-01: every shop's follow-up steps for today (medicine, exercise, service, care) in one list.
  GoRoute(path: '/me/health-history', builder: (context, state) => const AskodoxHealthHistoryScreen()),
  GoRoute(path: '/hospital/:id', builder: (context, state) => AskodoxHospitalOpScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/me/follow-ups', builder: (context, state) => const AskodoxMyFollowUpsScreen()),
  // Owner 2026-11-27 (phase 6): bills & warranty papers, kept on the person's own phone.
  GoRoute(path: '/me/vault', builder: (context, state) => AskodoxVaultScreen(startPhoto: state.uri.queryParameters['photo'] ?? '', paper: state.uri.queryParameters['paper'] ?? '')),
  // Owner 2026-12-03: Creator Camera -- the phone watches the frame while a video is recorded (no motor tripod).
  GoRoute(path: '/me/creator-camera', builder: (context, state) => const AskodoxCreatorCameraScreen()),
  // Owner 2026-12-11: Camera AI for everyone (farm gate count, ripe / raw, road, home, birth, exercise), on the phone.
  // Owner 2026-12-12: the talking friend (docs/designs/askodox-buddy).
  GoRoute(path: '/me/buddy', builder: (context, state) => AskodoxBuddyScreen(start: state.uri.queryParameters['start'] ?? '')),
  // Owner 2026-12-14: ONE switch for all guide help + picture guides for steps outside ASKODOX.
  GoRoute(
      path: '/me/guide-help',
      builder: (context, state) => AskodoxGuideHelpScreen(from: state.uri.queryParameters['from'] ?? '')),
  GoRoute(path: '/me/practice', builder: (context, state) => const AskodoxPracticeScreen()),
  // Owner 2026-12-19: light / dark / same as phone; the chat opens '/me/theme/<choice>' and it is set at once.
  GoRoute(path: '/me/theme', builder: (context, state) => const AskodoxThemeScreen()),
  GoRoute(path: '/me/theme/:set', builder: (context, state) => AskodoxThemeScreen(set: state.pathParameters['set'] ?? '')),
  GoRoute(path: '/me/guide/phone-settings', builder: (context, state) => const AskodoxPictureGuideScreen(kind: 'phone')),
  // Owner 2026-12-20: bank mails hidden (askodoxBankMailOn): an old link to a Gmail guide opens My phone payments.
  GoRoute(
      path: '/me/guide/gmail-app',
      redirect: (context, state) => askodoxBankMailOn ? null : '/me/payments/phone',
      builder: (context, state) =>
          AskodoxPictureGuideScreen(kind: 'gmailapp', part: int.tryParse(state.uri.queryParameters['part'] ?? '') ?? 1)),
  GoRoute(
      path: '/me/guide/gmail-forward',
      redirect: (context, state) => askodoxBankMailOn ? null : '/me/payments/phone',
      builder: (context, state) {
        final extra = state.extra is Map ? state.extra! as Map : const {};
        return AskodoxPictureGuideScreen(
          kind: 'gmail',
          part: int.tryParse(state.uri.queryParameters['part'] ?? '') ?? 1,
          address: '${extra['address'] ?? ''}',
          filter: '${extra['filter'] ?? ''}',
        );
      }),
  GoRoute(path: '/me/camera-ai', builder: (context, state) => AskodoxCameraAiScreen(job: state.uri.queryParameters['job'] ?? '')),
  // Owner 2026-12-04: the shop's name (or its board photo) alone -> the whole setup, ONE preview, yes.
  GoRoute(path: '/me/auto-setup', builder: (context, state) => const AskodoxAutoSetupScreen()),
  // Owner 2026-12-06: after sign-up, a short talk fills Me + My Business; one yes saves it; then the fitting features.
  GoRoute(path: '/me/interview', builder: (context, state) => const AskodoxSignupInterviewScreen()),
  GoRoute(path: '/me/cash-count', builder: (context, state) => AskodoxCashCountScreen(startPhoto: state.uri.queryParameters['photo'] ?? '')),
  GoRoute(path: '/me/note-check', builder: (context, state) => const AskodoxNoteCheckScreen()),
  // Owner 2026-12-05 (problem 2): label / seal / expiry check of a packed product -- never "genuine / fake".
  GoRoute(path: '/me/product-check', builder: (context, state) => const AskodoxProductCheckScreen()),
  // Owner 2026-11-27 (phase 6): "My home" reads the kitchen stock and the papers kept on this phone.
  // Owner 2026-11-27 (phase 6): three spoken questions about the business; the answers stay on this phone.
  // Owner 2026-12-01: law points for a run-in with police / an officer, both sides, from the law library.
  // Owner 2026-12-07: money study library -- insurance, loans, cards, score, frauds, savings; and for agents.
  GoRoute(path: '/learn/money', builder: (context, state) => AskodoxMoneyStudyScreen(
      topic: state.uri.queryParameters['topic'] ?? '', say: askodoxSaidHere(state.uri))),
  GoRoute(path: '/learn/agents', builder: (context, state) => AskodoxMoneyStudyScreen(side: 'agent',
      topic: state.uri.queryParameters['topic'] ?? '', say: askodoxSaidHere(state.uri))),
  GoRoute(path: '/rights', builder: (context, state) => AskodoxRightsHelpScreen(
      say: askodoxSaidHere(state.uri), situation: state.uri.queryParameters['situation'] ?? '')),
  // Owner 2026-12-01: face-to-face talk (phone between two people, each in their own language) and AI ask links
  // (a link instead of a call for people not on ASKODOX).
  GoRoute(path: '/face-talk', builder: (context, state) =>
      AskodoxFaceTalkScreen(other: state.uri.queryParameters['lang'] ?? '')),
  GoRoute(path: '/ask-links', builder: (context, state) => AskodoxAskLinksScreen(
      open: state.uri.queryParameters['open'] ?? '', ask: askodoxSaidHere(state.uri, 'ask'))),
  GoRoute(path: '/me/tell-business', builder: (context, state) => const AskodoxBusinessStoryScreen()),
  GoRoute(path: '/me/solutions', builder: (context, state) => AskodoxExplainersScreen(only: state.uri.queryParameters['card'] ?? '')),
  GoRoute(path: '/me/home', builder: (context, state) => const AskodoxHomeHubScreen()),
  // Owner 2026-11-27 (phase 6): the home kitchen stock, on the person's own phone.
  GoRoute(path: '/me/kitchen', builder: (context, state) => const AskodoxKitchenScreen()),
  // Finance item: answers from the company's document + a call back on the customer's yes.
  GoRoute(path: '/finance/:id', builder: (context, state) => AskodoxFinanceItemScreen(itemId: state.pathParameters['id']!)),
  // Photo try-on: ?image=<item photo url>&name=<item>&mode=on_me|in_home (from a result card, or empty).
  GoRoute(
      path: '/try-on',
      builder: (context, state) => AskodoxTryOnScreen(
          imageUrl: state.uri.queryParameters['image'] ?? '',
          itemName: state.uri.queryParameters['name'] ?? '',
          mode: state.uri.queryParameters['mode'] ?? 'on_me')),
  GoRoute(
      path: '/shops/:id/post',
      builder: (context, state) => AskodoxShopPostScreen(businessId: state.pathParameters['id']!)),
  GoRoute(path: '/me/shop-feed', builder: (context, state) => const AskodoxShopFeedScreen()),
  // A new shop (`?new=1`). The old "My business" hub is gone (owner 2026-12-18): without `new=1` this lands on the
  // shop side page.
  GoRoute(
      path: '/me/business',
      builder: (context, state) => state.uri.queryParameters['new'] == '1'
          ? const AskodoxMyBusinessScreen(startNew: true)
          : const AskodoxOldShopPageHop(to: '/mode?seller=1')),
  GoRoute(
      path: '/me/business/:id/profile',
      // ?qa=1 (owner push "A customer asked"): the customer questions open at once.
      builder: (context, state) => AskodoxBusinessProfileScreen(
          businessId: state.pathParameters['id']!, openQuestions: state.uri.queryParameters['qa'] == '1')),
  GoRoute(
      path: '/me/business/:id/bill',
      // Owner 2026-11-22: the 3-step bill (items -> how paid -> done). GST, app pick, PDF, edit and the paper bill live
      // in it (owner 2026-12-11: no old page).
      builder: (context, state) => AskodoxBillStepsScreen(businessId: state.pathParameters['id']!)),
];
