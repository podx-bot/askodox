import 'package:shared_preferences/shared_preferences.dart';

import '../ui/ui_switches.dart';

/// EARLY ACCESS (owner 2026-12-09): ASKODOX goes out with the payment voice first. Every page that is not ready opens
/// `/soon` ("🚧 being built -- tell us how you want it"), where ASKODOX interviews the person about that page; their
/// words + photos go to the owner's page-feedback list. ASKODOX staff numbers (the owner) see every page as it is.
///
/// ONE list of what is open. A page becomes ready = add its path prefix here. Never gate a page inside the page.
const askodoxEarlyAccessOpen = <String>[
  '/onboarding', '/auth', '/account-status', '/forbidden', '/soon',
  // the chat + the side pages (their tiles carry the 🚧 badge)
  '/money-home', '/mode', '/updates', '/profile', '/location', '/settings', '/notification-preferences',
  // the headline feature: payment voice (personal + shop), its mail backup and phone setup
  '/me/payment-alerts', '/me/payment-methods', '/me/payments', '/my-shop/payment-alerts', '/payment-voice',
  '/phone-health', '/phone-os', '/launcher', '/write-for-app',
  // talking to us: introduction / interview, business story, advice, testing
  '/me/interview', '/me/tell-business', '/me/business', '/guide-session', '/test-guide', '/beta-feedback',
  '/privacy', '/me/ai-credits',
];

final _shopPaymentVoice = RegExp(r'^/pos/[^/]+/payment-alerts(/|$)');

/// Set at start from `/api/me/tester` (`staff`): staff see every page. Kept on the phone for the next start.
bool askodoxEarlyAccessFull = false;
const askodoxEarlyAccessFullKey = 'askodox.earlyaccess.full.v1';

Future<void> askodoxLoadEarlyAccessFull() async {
  try {
    askodoxEarlyAccessFull = (await SharedPreferences.getInstance()).getBool(askodoxEarlyAccessFullKey) ?? false;
  } catch (_) {}
}

Future<void> askodoxSetEarlyAccessFull(bool full) async {
  askodoxEarlyAccessFull = full;
  try {
    await (await SharedPreferences.getInstance()).setBool(askodoxEarlyAccessFullKey, full);
  } catch (_) {}
}

/// True when [route] is not ready yet for this person: its tile gets 🚧 and opening it goes to `/soon`.
bool askodoxEarlyAccessSoon(String route) {
  if (!askodoxEarlyAccessOn || askodoxEarlyAccessFull) return false;
  final path = route.split('?').first;
  if (path.isEmpty || path == '/') return false;
  if (_shopPaymentVoice.hasMatch(path)) return false;
  return !askodoxEarlyAccessOpen.any((p) => path == p || path.startsWith('$p/'));
}

/// Where the router sends a page that is not ready: `/soon?to=<the page>`.
String askodoxSoonRoute(String location) => '/soon?to=${Uri.encodeComponent(location)}';
