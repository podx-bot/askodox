import 'package:go_router/go_router.dart';

import 'web_iphone_setup_screen.dart';
import 'web_pay_voice_screen.dart';

/// The iPhone web app's own pages (owner 2026-12-14). Under /payment-voice, which every tester can open.
final askodoxWebAppRoutes = <RouteBase>[
  GoRoute(
    path: '/payment-voice/iphone',
    builder: (context, state) => AskodoxWebPayVoiceScreen(shop: state.uri.queryParameters['shop']),
  ),
  GoRoute(path: '/payment-voice/iphone-setup', builder: (context, state) => const AskodoxWebIphoneSetupScreen()),
];
