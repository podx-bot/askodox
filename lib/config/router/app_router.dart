import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/flags/askodox_release_phase.dart';

import '../../core/auth/route_guard.dart';
import '../../core/navigation/said_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../features/shopkeeper_talk/advisor_desk_screen.dart';
import '../../features/shopkeeper_talk/care_talk_screen.dart';
import '../../features/shopkeeper_talk/demo_talk_screen.dart';
import '../../features/shopkeeper_talk/shopkeeper_talk_screen.dart';
import '../../features/test_guide/test_guide_screen.dart';
import '../../features/home/presentation/chat_first_home_host.dart';
import '../../features/catalog/presentation/product_details_screen.dart';
import '../../features/catalog/presentation/product_not_found_screen.dart';
import '../../features/notices/notice_screens.dart';
import '../../features/profile/presentation/profile_screen.dart';
import '../../features/kyc/presentation/kyc_screen.dart';
import '../../features/money_home/money_home_screen.dart';
import '../../features/plans/presentation/ai_credits_screen.dart';
import '../../features/plans/presentation/plans_screen.dart';
import '../../features/radio/presentation/travel_radio_screen.dart';
import '../../features/pos/presentation/pos_routes.dart';
import '../../features/shops/presentation/shop_follow_routes.dart';
import '../../features/smart_tools/presentation/smart_tools_routes.dart';
import '../../features/talk/presentation/talk_routes.dart';
import '../../shared/widgets/app_shell.dart';
import '../../features/selling/presentation/my_listings_screen.dart';
import '../../features/notifications/presentation/message_screen.dart';
import '../../features/notifications/presentation/notification_settings_screen.dart';
import '../../features/notifications/presentation/updates_screen.dart';
import '../../features/business/presentation/business_center_screen.dart';
import '../../features/business/presentation/biz_routes.dart';
import '../../features/profile/presentation/profile_memory_screen.dart';
import '../../features/profile/presentation/my_roles_screen.dart';
import '../../features/business/presentation/business_promotions_screen.dart';
import '../../features/business/presentation/business_automation_screen.dart';
import '../../features/business/presentation/business_creations_screen.dart';
import '../../features/opportunities/presentation/seller_opportunities_screen.dart';
import '../../features/watchlist/presentation/alert_simulator_screen.dart';
import '../../features/watchlist/presentation/watchlist_screen.dart';
import '../../features/admin/application/admin_controller.dart';
import '../../features/admin/command_center/command_center_screen.dart';
import '../../features/admin/presentation/admin_screens.dart';
import '../../features/admin/presentation/localized_admin_entry.dart';
import '../../features/admin/presentation/localized_admin_sections.dart';
import '../../features/location/presentation/location_setup_screen.dart';
import '../../features/auth/presentation/auth_status_screens.dart';
import '../../features/auth/presentation/onboarding_screen.dart';
import '../../features/settings/developer_diagnostics_screen.dart';
import '../../features/developer/presentation/developer_settings_screen.dart';
import '../../features/developer/presentation/sync_status_screen.dart';
import '../../features/developer/presentation/storage_usage_screen.dart';
import '../../features/developer/presentation/performance_monitor_screen.dart';
import '../../features/deals/presentation/deal_screens.dart';
import '../../features/orders/presentation/order_screens.dart';
import '../../features/analytics/presentation/analytics_screens.dart';
import '../../features/privacy/presentation/privacy_center_screen.dart';
import '../../features/feedback/presentation/beta_feedback_screen.dart';
import '../../features/feedback/presentation/ideas_screen.dart';
import '../../features/mobility/presentation/mobility_screen.dart';
import '../../features/native_video/native_video.dart';
import '../../features/companion/companion_performance_panel.dart';
import '../../features/companion/companion_vrm_engine.dart';
import '../../features/companion/screen_guide.dart';
import '../../core/startup/startup_hint.dart';
import '../../features/guide_session/guide_session_screen.dart';
import '../../features/phone_health/phone_health_screen.dart';
import '../../features/glasses/glasses_screen.dart';
import '../../features/staff/askodox_staff_access.dart';
import '../../features/phone_os/phone_os_screens.dart';
import '../../features/phone_os/write_for_app.dart';
import '../../features/services/presentation/service_request_screen.dart';
import '../../features/services/presentation/service_shop_screen.dart';
import '../../features/early_access/soon_screen.dart';
import '../../core/flags/early_access.dart';
import '../../features/web_app/web_app_routes.dart';
import '../../features/agents/agent_picker.dart' show AskodoxOneSetupHop;
import '../../features/history/history_screen.dart';
import '../../features/home/presentation/saved_screen.dart';
import '../../features/settings/one_settings_screen.dart';
import '../../features/trips/presentation/join_partner_screen.dart';
import '../../core/ui/ui_switches.dart' show askodoxOneSetupOn;
import '../../core/navigation/link_door.dart';
import '../../features/link_open/link_open_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  // Only what the guard below reads: a renewed token used to build a new router and throw the open page away.
  ref.watch(authSessionProvider.select((s) => (s.status, s.user?.id, s.role)));
  final session = ref.read(authSessionProvider);
  // The link the app was opened with is read by the first router of a start only: the pages are built once more when the saved
  // sign-in is back, and that one read the same link again.
  final again = AskodoxLinkDoor.startRead && !kIsWeb;
  AskodoxLinkDoor.startRead = true;
  return GoRouter(
    overridePlatformDefaultLocation: again,
    errorBuilder: (context, state) => AuthMessageScreen(
        title: 'Page not found',
        message:
            'This link is unavailable or no longer exists. (${state.uri.path})'),
    redirect: (context, state) {
      // The old mock seller area (mock OTP, mock plans/payments, demo
      // analytics) is gone: sellers manage their REAL listings in one place.
      final path = state.uri.path;
      // App Links (owner 2026-11-27; 2027-01-01 "I tapped the shop's link and My Business stayed"): askodox.com/s|p|v/<id>, and a
      // shop's print page, wait at the door and open over Home as soon as the sign-in is there (link_door.dart).
      if (AskodoxLinkDoor.arrived(state.uri)) return AskodoxStartupHint.initialLocation;
      // A whole web address came from outside (a link somebody sent): Home, whatever page its path names.
      // "askodox.com/s/../my-shop/sale?say=2 tea cash" is read as the bill page and used to make that bill.
      if (state.uri.hasScheme || state.uri.host.isNotEmpty) return '/';
      if (path.startsWith('/v/') || path.startsWith('/s/') || path.startsWith('/p/')) return '/';
      if (path == '/seller' || path.startsWith('/seller/')) return '/listings/mine';
      // A notification's own words are shown only when this phone's app wrote them there.
      if (path == '/message' && !askodoxIsOwnMessage(state.uri)) return '/';
      // Someone who finished onboarding is sent Home by the router itself: building the onboarding page and leaving it
      // at once put two copies of the Home shell on screen (Screen Auditor 2026-12-05: duplicate GlobalKey).
      if (path == '/onboarding' && AskodoxStartupHint.onboardingComplete && state.uri.queryParameters['signin'] != '1') {
        return '/';
      }
      // Phase 1 (Play policy): pages left out of this build are never reachable from a notification,
      // promo or deep link either.
      // A payment-alert push names the POS page; in Phase 1 the same screen lives under /me.
      final alert = RegExp(r'^/pos/([^/]+)/payment-alerts$').firstMatch(path);
      if (alert != null && !askodoxPhase2) return '/me/payment-alerts/${alert.group(1)}';
      if (!askodoxRouteShownNow(path)) return '/';
      // Early Access (owner 2026-12-09): a page not ready yet opens the 🚧 "tell us how you want it" page.
      if (askodoxEarlyAccessSoon(path)) return askodoxSoonRoute(state.uri.toString());
      return const RouteGuard().redirect(session, state.matchedLocation);
    },
    // A rebuilt router (session changes) never re-opens onboarding for someone who finished it.
    initialLocation: AskodoxStartupHint.initialLocation,
    routes: [
      // The old search tab is gone; an old link lands on the chat.
      GoRoute(path: '/search', redirect: (context, state) => '/'),
      GoRoute(
          path: '/from-link',
          builder: (context, state) => AskodoxLinkOpenScreen(shop: state.uri.queryParameters['shop'] ?? '', page: state.uri.queryParameters['page'] ?? '')),
      GoRoute(path: '/soon', builder: (context, state) => AskodoxSoonScreen(to: state.uri.queryParameters['to'] ?? '')),
      GoRoute(
          path: '/onboarding',
          builder: (context, state) =>
              OnboardingScreen(signIn: state.uri.queryParameters['signin'] == '1')),
      // Real sign-in is phone + OTP (never a developer/demo role screen).
      GoRoute(path: '/auth/login', redirect: (context, state) => '/onboarding?signin=1'),
      GoRoute(
          path: '/auth/session-expired',
          builder: (context, state) => const AuthMessageScreen(
              title: 'Session expired',
              message: 'Your session expired. Sign in again to continue.')),
      GoRoute(
          path: '/account-status',
          builder: (context, state) => const AuthMessageScreen(
              title: 'Account suspended',
              message: 'This account is suspended. Contact support for help.')),
      GoRoute(
          path: '/forbidden',
          builder: (context, state) => const AuthMessageScreen(
              title: 'Access denied',
              message: 'Your current role cannot access this area.')),
      if (kDebugMode) ...[
        GoRoute(
            path: '/developer',
            builder: (context, state) => const DeveloperSettingsScreen()),
        GoRoute(
            path: '/sync-status',
            builder: (context, state) => const SyncStatusScreen()),
        GoRoute(
            path: '/conflict/:id',
            builder: (context, state) =>
                ConflictResolutionScreen(itemId: state.pathParameters['id']!)),
        GoRoute(
            path: '/storage-usage',
            builder: (context, state) => const StorageUsageScreen()),
        GoRoute(
            path: '/performance-monitor',
            builder: (context, state) => const PerformanceMonitorScreen()),
      ],
      StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => AppShell(shell: shell),
          branches: [
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/',
                  builder: (context, state) => const ChatFirstHomeHost())
            ]),
            // Owner 2026-11-22: "Money" on the bottom bar in both sides -- the person's own money (Buyer) or the
            // shop's money (Seller), each a phone-style screen of pages and folders.
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/money-home',
                  builder: (context, state) => askodoxOneSetupOn
                      ? const AskodoxOneSetupHop(path: '/money-home', agent: 'money')
                      : const AskodoxMoneyHomeScreen())
            ]),
            // Owner 2026-11-23 (design "Money · కొను · అమ్ము"): tapping కొను / అమ్ము on the bottom bar opens that side's
            // own page (orders, shops, items, staff, customers, settings); Money keeps only money. An old link to
            // /shopping still lands on the chat (top-level redirect below).
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/mode',
                  builder: (context, state) => askodoxOneSetupOn
                      ? AskodoxOneSetupHop(
                          path: '/mode',
                          shop: state.uri.queryParameters['shop'],
                          seller: state.uri.queryParameters['seller'] == '1')
                      : AskodoxMoneyHomeScreen(
                      section: 'side',
                      openShop: state.uri.queryParameters['shop'],
                      openSeller: state.uri.queryParameters['seller'] == '1'))
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/updates',
                  builder: (context, state) => const UpdatesScreen())
            ]),
            StatefulShellBranch(routes: [
              GoRoute(
                  path: '/profile',
                  // One setup (owner 2026-12-22): this page only repeated other pages; old links open Settings.
                  redirect: (context, state) => !askodoxOneSetupOn || askodoxPhase2
                      ? null
                      : state.uri.queryParameters['view'] == 'settings'
                          ? '/me/account'
                          : '/me/setup',
                  builder: (context, state) => ProfileScreen(view: state.uri.queryParameters['view']))
            ]),
          ]),
      // One place per function: the old mock alerts / communication centre
      // / preferences screens are merged into Updates + Notifications.
      GoRoute(path: '/shopping', redirect: (context, state) => '/'),
      GoRoute(path: '/me/setup', builder: (context, state) => const AskodoxOneSettingsScreen()),
      GoRoute(path: '/me/setup/help', builder: (context, state) => const AskodoxSetupHelpScreen()),
      GoRoute(path: '/me/setup/shop', builder: (context, state) => const AskodoxSetupShopScreen()),
      GoRoute(
          path: '/message',
          builder: (context, state) => AskodoxMessageScreen(
              title: state.uri.queryParameters['title'] ?? '', body: state.uri.queryParameters['body'] ?? '')),
      GoRoute(path: '/me/account', builder: (context, state) => const ProfileScreen(view: 'settings', alone: true)),
      GoRoute(path: '/me/saved', builder: (context, state) => const AskodoxSavedScreen()),
      GoRoute(path: '/me/history', builder: (context, state) => const AskodoxHistoryScreen()),
      GoRoute(path: '/me/join-partner', builder: (context, state) => AskodoxJoinPartnerScreen(kind: state.uri.queryParameters['as'] ?? '')),
      GoRoute(path: '/watchlist', builder: (context, state) => const WatchlistScreen()),
      GoRoute(path: '/alerts', redirect: (context, state) => '/updates'),
      GoRoute(path: '/explore', redirect: (context, state) => '/'),
      GoRoute(
          path: '/location',
          builder: (context, state) => const LocationSetupScreen()),
      // Nearby results appear in the chat for the chosen location; there is
      // no separate (empty) "Nearby shops" page to navigate through.
      GoRoute(path: '/nearby', redirect: (context, state) => '/'),
      // The old mock shop page (buttons that did nothing) is retired: shops
      // appear as result cards in Main Chat.
      GoRoute(path: '/shop/:id', redirect: (context, state) => '/'),
      GoRoute(path: '/map/shop/:id', redirect: (context, state) => '/'),
      GoRoute(path: '/nearby/product/:id', redirect: (context, state) => '/'),
      GoRoute(path: '/alert/:id/map', redirect: (context, state) => '/updates'),
      GoRoute(
          path: '/product/:id',
          builder: (context, state) =>
              ProductDetailsScreen(productId: state.pathParameters['id']!)),
      // The old barcode/OCR/image/voice discovery screen (system recognizer,
      // mock catalog) is gone: Main Chat does all of it (+ camera, voice).
      GoRoute(path: '/discover/:mode', redirect: (context, state) => '/'),
      GoRoute(
          path: '/product-not-found',
          builder: (context, state) => const ProductNotFoundScreen()),
      GoRoute(
          path: '/settings/notifications',
          builder: (context, state) => const NotificationSettingsScreen()),
      // Development builds only (never reachable in a production release).
      GoRoute(
          path: '/settings/diagnostics',
          redirect: (context, state) => askodoxDiagnosticsAllowed ? null : '/',
          builder: (context, state) => const AskodoxDeveloperDiagnosticsScreen()),
      GoRoute(path: '/companion/screen-guide', builder: (context, state) => const ScreenGuideScreen()),
      GoRoute(
          path: '/notification-preferences',
          redirect: (context, state) => '/settings/notifications'),
      GoRoute(
          path: '/communications',
          redirect: (context, state) => '/updates',
          routes: [
            GoRoute(path: 'notifications', redirect: (context, state) => '/updates'),
            GoRoute(path: 'requests', redirect: (context, state) => '/updates'),
            GoRoute(path: 'following', redirect: (context, state) => '/updates'),
            GoRoute(path: 'preferences', redirect: (context, state) => '/settings/notifications'),
          ]),
      GoRoute(
          path: '/deals', builder: (context, state) => const DealInboxScreen()),
      // Phase 2 screens are compiled into a Phase 2 build only: in Phase 1 they are left out of the
      // app entirely (owner 2026-11-09: a smaller, faster install), not just hidden.
      if (askodoxPhase2) ...[
      GoRoute(
          path: '/listings/mine',
          builder: (context, state) => const MyListingsScreen()),
      GoRoute(
          path: '/orders/mine',
          builder: (context, state) => const MyOrdersScreen()),
      GoRoute(
          path: '/orders/incoming',
          builder: (context, state) => const IncomingOrdersScreen()),
      GoRoute(
          path: '/opportunities',
          builder: (context, state) => const SellerOpportunitiesScreen()),
      GoRoute(
          path: '/business',
          builder: (context, state) => const BusinessCenterScreen()),
      GoRoute(path: '/profile/roles', builder: (context, state) => const MyRolesScreen()),
      GoRoute(path: '/business/promotions', builder: (context, state) => const BusinessPromotionsScreen()),
      GoRoute(path: '/business/creations', builder: (context, state) => const BusinessCreationsScreen()),
      GoRoute(
          path: '/business/automation',
          builder: (context, state) => BusinessAutomationScreen(section: state.uri.queryParameters['section'])),
      ],
      GoRoute(
          path: '/deal/:requestId',
          builder: (context, state) => DealThreadScreen(
              requestId:
                  int.tryParse(state.pathParameters['requestId'] ?? '') ?? 0,
              userId: state.uri.queryParameters['user'] ?? '',
              otherUserId: state.uri.queryParameters['other'] ?? '')),
      if (kDebugMode)
        GoRoute(
            path: '/alert-simulator',
            builder: (context, state) => const AlertSimulatorScreen()),
      // Demo buyer "insights" (sample charts) are not a customer feature.
      GoRoute(path: '/analytics/buyer', redirect: (context, state) => '/'),
      GoRoute(path: '/analytics/privacy', redirect: (context, state) => '/privacy'),
      // Profile > Companion: real-device performance + the Human HD engine lab.
      GoRoute(path: '/companion-performance', builder: (context, state) => const AskodoxCompanionPerformancePanel()),
      GoRoute(path: '/companion-lab', builder: (context, state) => const AskodoxCompanionEngineLab()),
      GoRoute(
          path: '/privacy',
          builder: (context, state) => PrivacyCenterScreen(item: state.uri.queryParameters['item'])),
      GoRoute(
          path: '/guide-session',
          builder: (context, state) => AskodoxGuideSessionScreen(tester: state.uri.queryParameters['tester'] == '1')),
      GoRoute(
          path: '/phone-health',
          builder: (context, state) => AskodoxPhoneHealthScreen(why: state.uri.queryParameters['why'] ?? 'user_asked')),
      GoRoute(path: '/staff-calls', builder: (context, state) => const AskodoxStaffCallsScreen()),
      GoRoute(path: '/glasses', builder: (context, state) => const AskodoxGlassesScreen()),
      // Phone-as-OS (owner 2026-12-08): one-time setup (screen 4) and the optional ASKODOX home screen (screen 2).
      GoRoute(path: '/phone-os', builder: (context, state) => const AskodoxPhoneOsSetupScreen()),
      GoRoute(path: '/launcher', builder: (context, state) => const AskodoxLauncherScreen()),
      GoRoute(path: '/write-for-app', builder: (context, state) => const AskodoxWriteForAppScreen()),
      // Voice test guide (owner 2026-12-05): start a test run / add testers; the run goes on over every screen.
      GoRoute(path: '/test-guide', builder: (context, state) => const AskodoxTestGuideScreen()),
      // Claude sells, the tester buys (owner 2026-12-24): a demo shop, a free talk, only the bill is fixed.
      GoRoute(path: '/shopkeeper-talk', builder: (context, state) => (state.uri.queryParameters['code'] ?? '').isNotEmpty || (state.uri.queryParameters['desk'] ?? '').isNotEmpty
          // a real shop's seller, from the customer's phone or the shop's desk phone (owner 2026-12-26)
          ? AskodoxShopkeeperTalkScreen(
              key: ValueKey('askodoxCounterTalk-${state.uri}'), code: state.uri.queryParameters['code'] ?? '', desk: state.uri.queryParameters['desk'] ?? '', lang: state.uri.queryParameters['lang'] ?? '')
          // the work a push opened (owner 2026-12-26): the one who asked, or the one who is asked to come
          : (state.uri.queryParameters['job'] ?? '').isNotEmpty
          ? AskodoxCareTalkScreen(key: ValueKey('askodoxRealWork-${state.uri}'), demand: true, real: true, job: state.uri.queryParameters['job']!)
          : AskodoxDemoTalkScreen(open: state.uri.queryParameters['mode'] == 'open', real: state.uri.queryParameters['real'] == '1', join: state.uri.queryParameters['mode'] == 'join', care: state.uri.queryParameters['mode'] == 'care', demand: state.uri.queryParameters['mode'] == 'demand', say: askodoxSaidHere(state.uri))),
      GoRoute(path: '/me/advisor-desk', builder: (context, state) => const AskodoxAdvisorDeskScreen()),
      // Recharge & bills done by nearby shops (owner 2026-12-04): the shop's requests + one request from a push.
      GoRoute(path: '/services/shop', builder: (context, state) => const AskodoxServiceShopScreen()),
      GoRoute(
          path: '/services/request/:id',
          builder: (context, state) => AskodoxServiceRequestScreen(requestId: state.pathParameters['id'] ?? '')),
      GoRoute(
          path: '/me/ideas',
          builder: (context, state) => AskodoxIdeasScreen(about: state.uri.queryParameters['about'] ?? '')),
      GoRoute(
          path: '/notices/new',
          builder: (context, state) => AskodoxNoticeCreateScreen(
              shopId: state.uri.queryParameters['shop'] ?? '',
              say: askodoxSaidHere(state.uri),
              again: state.uri.queryParameters['again'] ?? '',
              edit: state.uri.queryParameters['edit'] == '1')),
      GoRoute(
          path: '/notice/:id',
          builder: (context, state) => AskodoxNoticeViewScreen(id: state.pathParameters['id']!)),
      GoRoute(
          path: '/beta-feedback',
          builder: (context, state) => const BetaFeedbackScreen()),
      GoRoute(path: '/radio', builder: (context, state) => const TravelRadioScreen()),
      ...askodoxSmartToolRoutes,
      GoRoute(path: '/profile/memory', builder: (context, state) => const ProfileMemoryScreen()),
      ...askodoxPaymentMethodRoutes,
      ...askodoxFrontDeskRoutes,
      ...askodoxShopFollowRoutes,
      ...askodoxBizRoutes,
      // Owner 2026-11-18: the full POS + CRM ship in Phase 1 (a few customer-side pages in the list, e.g. the
      // buyer agent and self-shopping, stay closed by askodoxRouteShownNow).
      ...askodoxPosRoutes,
      // The iPhone web app's setup + payment voice pages (owner 2026-12-14).
      ...askodoxWebAppRoutes,
      GoRoute(path: '/me/ai-credits', builder: (context, state) => const AskodoxAiCreditsScreen()),
      if (askodoxPhase2) ...[
        GoRoute(path: '/videos/native', builder: (context, state) => const NativeVideoScreen()),
        ...askodoxTalkRoutes,
        GoRoute(path: '/plans', builder: (context, state) => const AskodoxPlansScreen()),
        GoRoute(path: '/verification', builder: (context, state) => const AskodoxKycScreen()),
        GoRoute(
            path: '/mobility',
            builder: (context, state) =>
                MobilityScreen(
                    initialTab: int.tryParse(state.uri.queryParameters['tab'] ?? '') ?? 0,
                    initialKind: state.uri.queryParameters['kind'],
                    initialFrom: state.uri.queryParameters['from'],
                    initialTo: state.uri.queryParameters['to'])),
      ],
      if (kDebugMode)
        GoRoute(
            path: '/developer/feedback',
            builder: (context, state) => const SubmittedFeedbackScreen()),
      // The old mock-backed subscriptions admin screen is retired: plans are
      // managed with real data in the Command Center (Growth -> Plans).
      GoRoute(
          path: '/admin/subscriptions',
          redirect: (context, state) => '/admin/command-center'),
      // The live Command Center is the admin entry point (real data, server-
      // side permissions); the legacy mock admin login now leads there.
      GoRoute(
          path: '/admin/login',
          redirect: (context, state) => '/admin/command-center'),
      GoRoute(
          path: '/admin/command-center',
          builder: (context, state) => const CommandCenterScreen()),
      GoRoute(
          path: '/admin/announcements',
          builder: (context, state) => const AnnouncementScreen()),
      GoRoute(
          path: '/admin/analytics',
          builder: (context, state) => const AdminBusinessIntelligenceScreen()),
      GoRoute(
          path: '/admin/reports',
          builder: (context, state) => const ReportBuilderScreen()),
      ShellRoute(
          builder: (context, state, child) => LocalizedAdminShell(child: child),
          routes: [
            for (final section in AdminSection.values)
              GoRoute(
                  path: '/admin/${section.name}',
                  builder: (context, state) =>
                      LocalizedAdminSectionScreen(section: section)),
          ]),
    ],
  );
});
