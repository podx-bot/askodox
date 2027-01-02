import 'package:shared_preferences/shared_preferences.dart';

import '../../features/pos/domain/shop_page_names.dart' show askodoxShopToolPages;

import '../ui/ui_switches.dart';

/// EARLY ACCESS (owner 2026-12-09): ASKODOX goes out with the payment voice first. Every page that is not ready opens
/// `/soon` ("🚧 being built -- tell us how you want it"), where ASKODOX interviews the person about that page; their
/// words + photos go to the owner's page-feedback list. ASKODOX staff numbers (the owner) see every page as it is.
///
/// ONE list of what is open. A page becomes ready = add its path prefix here. Never gate a page inside the page.
const askodoxEarlyAccessOpen = <String>[
  '/onboarding', '/auth', '/account-status', '/forbidden', '/soon',
  // the chat + the side pages (their tiles carry the 🚧 badge)
  '/money-home', '/mode', '/updates', '/profile', '/location', '/settings', '/me/setup', '/me/account', '/me/join-partner', '/me/saved', '/me/history',
  '/notification-preferences',
  // what a tapped notification opens: its own words, and an offer sent to this person (never the sending page)
  '/message', '/notice',
  // the headline feature: payment voice (personal + shop), its mail backup and phone setup
  '/me/payment-alerts', '/me/payment-methods', '/me/payments', '/my-shop/payment-alerts', '/payment-voice',
  '/phone-health', '/phone-os', '/launcher', '/write-for-app',
  // talking to us: introduction / interview, business story, advice, testing
  '/me/interview', '/me/tell-business', '/me/business', '/guide-session', '/test-guide', '/shopkeeper-talk', '/me/advisor-desk', '/staff-calls', '/beta-feedback',
  '/privacy', '/me/ai-credits', '/my-shop/plans',
  // finished learning pages (owner 2026-12-11, tester advice 26: "డబ్బు చదువు" showed 🚧 though it works)
  '/learn/money', '/learn/agents',
  // finished help pages, no setup or money (owner 2026-12-12 "నాలుగూ తెరవండి"): rights help, fraud / tax / GST /
  // tricks, problem -> solution cards, smart tools
  '/rights', '/intel', '/me/solutions', '/tools',
  // the talking friend (owner 2026-12-12): free, no setup, no money
  '/me/buddy',
  // guide help: one switch + picture guides (owner 2026-12-14), no setup, no money
  '/me/guide-help', '/me/guide/', '/me/practice',
  // My money (owner 2026-12-13, tester advice 32 "అవును, రెండూ చేయండి"): the payments the payment voice heard, in
  // one list
  '/money',
  // what the chat keeps for a person to pay, and where its reminder opens (owner 2026-12-30)
  '/me/due-reminders',
  // a shop's delivery person (owner 2026-12-17): the push of a delivery opens here, and they are not ASKODOX staff
  '/me/deliveries',
  // A customer of a shop (QR print 2026-12-13; a shop's link 2027-01-01): they have no interview, so the menu with its order, the
  // print page, their own order's track page and what a tapped link opens are open for everyone.
  '/order-desk', '/from-link',
];

// Owner 2026-12-14: the shop's people page belongs to payment voice (add a person + their payment sound switch).
final _shopPaymentVoice = RegExp(r'^/pos/[^/]+/(payment-alerts|staff|plans)(/|$)');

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

/// PAGES THE INTERVIEW OPENED FOR THIS PERSON (owner 2026-12-09, design docs/designs/interview-unlocks/): page
/// templates (`/pos/<id>/dues`, `/me/vault`) from `GET /api/me/early-access` whose answer is not "later". A template
/// opens itself AND the pages under it (the yield page's stock setup, the orders page's settings), for the person's
/// own shops (the server only serves shops they belong to). Kept on the phone (account-scoped) for the next start.
Set<String> askodoxEarlyAccessUnlocked = {};
const askodoxEarlyAccessUnlockedKey = 'askodox.earlyaccess.unlocked.v1';

/// Pages a page opens that live outside its own path (the yield page's trend / weekly report).
const _companions = <String, List<String>>{
  '/pos/<id>/yield': ['/trend', '/weekly'],
  '/desk/<id>/menu': ['/pos/<id>/ready'], // the items page and the page that fills it (owner 2027-01-01)
  // the one camera page and the pages under it (owner 2026-12-25): whoever was given one of them has its door too
  '/pos/<id>/camera': [
    '/pos/<id>/cameras', '/pos/<id>/camera-eyes', '/pos/<id>/camera-trial', '/pos/<id>/camera-work', '/pos/<id>/camera-ai',
    '/pos/<id>/camera-jobs',
  ],
  '/pos/<id>/cameras': ['/pos/<id>/camera'],
  '/pos/<id>/camera-eyes': ['/pos/<id>/camera'],
  '/pos/<id>/camera-work': ['/pos/<id>/camera'],
  '/pos/<id>/camera-ai': ['/pos/<id>/camera'],
};

/// `/pos/A1/dues?x=1` -> `/pos/<id>/dues`; `/my-shop/dues` -> `/pos/<id>/dues`; anything else -> its path. The same
/// rule as the server's `early_access_unlocks.template_of` (keep the two equal).
String askodoxPageTemplate(String route) {
  var path = route.split('?').first;
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final mine = RegExp(r'^/my-shop/([^/]+)$').firstMatch(path);
  if (mine != null) return askodoxShopToolPages[mine[1]] ?? path;
  final shop = RegExp(r'^/(pos|biz|desk)/([^/]+)(/.*)?$').firstMatch(path);
  if (shop != null && shop[2] != 'new' && shop[2] != 'me') return '/${shop[1]}/<id>${shop[3] ?? ''}';
  return path;
}

bool _unlocked(String path) {
  if (askodoxEarlyAccessUnlocked.isEmpty) return false;
  final page = askodoxPageTemplate(path);
  for (final t in askodoxEarlyAccessUnlocked) {
    if (page == t || page.startsWith('$t/')) return true;
    if ((_companions[t] ?? const []).any((c) => page == c || page.startsWith('$c/'))) return true;
  }
  return false;
}

Future<void> askodoxLoadEarlyAccessUnlocked() async {
  try {
    askodoxEarlyAccessUnlocked =
        ((await SharedPreferences.getInstance()).getStringList(askodoxEarlyAccessUnlockedKey) ?? const []).toSet();
  } catch (_) {}
}

/// From the server's rows: every page not answered "no" stays open.
Future<void> askodoxSetEarlyAccessUnlocked(Iterable<Map<String, Object?>> pages) async {
  askodoxEarlyAccessUnlocked = {
    for (final p in pages)
      if ('${p['state'] ?? ''}' != 'no' && '${p['page'] ?? ''}'.startsWith('/')) '${p['page']}',
  };
  try {
    await (await SharedPreferences.getInstance())
        .setStringList(askodoxEarlyAccessUnlockedKey, askodoxEarlyAccessUnlocked.toList());
  } catch (_) {}
}

/// Sign-out: the next account starts with nothing opened and no staff view (the prefs keys are account-scoped too).
void askodoxResetEarlyAccess() {
  askodoxEarlyAccessFull = false;
  askodoxEarlyAccessUnlocked = {};
}

/// True when [route] is not ready yet for this person: its tile gets 🚧 and opening it goes to `/soon`.
bool askodoxEarlyAccessSoon(String route) {
  if (!askodoxEarlyAccessOn || askodoxEarlyAccessFull) return false;
  final path = route.split('?').first;
  if (path.isEmpty || path == '/') return false;
  if (_shopPaymentVoice.hasMatch(path)) return false;
  if (path.startsWith('/my-shop/s.')) return false; // only the way to a page of the shop: that page is asked about itself
  if (_unlocked(path)) return false;
  return !askodoxEarlyAccessOpen.any((p) => path == p || path.startsWith('$p/'));
}

/// Where the router sends a page that is not ready: `/soon?to=<the page>`.
String askodoxSoonRoute(String location) => '/soon?to=${Uri.encodeComponent(location)}';
