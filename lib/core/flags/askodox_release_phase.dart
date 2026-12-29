/// Release phase (owner decision 2026-11-04).
///
/// Phase 1 ships: chat + result cards, the ASKODOX feed, payment alerts /
/// collect, OTP sign-in, the basic profile (language, location, history,
/// memory, notifications, payment methods, privacy, help), Smart Tools,
/// AI Credits and Travel Radio.
///
/// Phase 2 surfaces (business tools and POS, rides / parcels, several roles,
/// KYC, plans, money / tax tools, opportunities, own video uploads) stay in the
/// code, untouched, but are HIDDEN until Phase 2. A Phase 2 build turns them
/// back on with `--dart-define=ASKODOX_PHASE2=true`; nothing is deleted.
library;

import 'package:flutter/foundation.dart' show kIsWeb;

/// True only in a Phase 2 build.
const bool askodoxPhase2 = bool.fromEnvironment('ASKODOX_PHASE2');

/// Every Guide in the app -- the robot Guide buttons beside Profile / Settings rows, the robot next to section
/// headings, the header-menu Screen Guide, "Show me on screen" offers in chat and the walkthroughs they start.
/// Owner 2026-11-15 (pani C): none of them in Phase 1; Phase 2 turns them back on. The code, help texts and
/// walkthroughs stay (nothing deleted); ASKODOX_GUIDE_BUTTON=true also turns them on for a test build.
const bool askodoxGuidesOn = askodoxPhase2 || bool.fromEnvironment('ASKODOX_GUIDE_BUTTON');

/// Owner 2026-11-19: the Tools tab holds only work tools. Staff Workspace lives on the Home chat shortcut and
/// updates come from the Play Store, so these two Profile entries stay OFF unless a test build asks for them
/// (--dart-define=ASKODOX_STAFF_TILE=true / ASKODOX_APP_UPDATE_BUTTON=true for a sideloaded tester APK).
const bool askodoxShowStaffTile = bool.fromEnvironment('ASKODOX_STAFF_TILE');
/// Smart Tools (camera / measure / meters) are off the app until the owner says so (2026-11-19); the code and backend stay.
const bool askodoxShowSmartTools = bool.fromEnvironment('ASKODOX_SMART_TOOLS');
const bool askodoxShowInAppUpdate = bool.fromEnvironment('ASKODOX_APP_UPDATE_BUTTON');

/// The Google Play bundle (owner 2026-11-10). Digital goods there must go through Play Billing, so
/// the Razorpay AI Credits recharge is not offered in this build (balance + history still show).
const bool askodoxPlayStoreBuild = bool.fromEnvironment('ASKODOX_PLAY_STORE');

/// Profile rows hidden in Phase 1 (their widget keys stay in the code).
const askodoxPhase2ProfileKeys = <String>{
  'profile-shop-scan',
  'profile-smart-tools', // owner 2026-11-14: Smart Tools come back in Phase 2
  'profile-mobility',
  'profile-tax-assistant',
  'profile-personal-finance',
  'askodoxMyRolesEntry',
  'askodoxProfileEditRoles',
  'profile-opportunities',
  'askodoxProfileDeliveryOpportunities',
  'profile-business-center',
  'profile-my-listings',
  'profile-enquiries',
  'profile-promotions',
  'profile-automation',
  'profile-native-video',
  'profile-creations',
  'profile-verification',
  'profile-plans',
  'profile-buyer-agent',
  'profile-radio',
};

/// App screens that belong to Phase 2. A chat action pointing at one shows no
/// button, and a guide that walks to one is not offered.
const askodoxPhase2Routes = <String>{
  // Owner 2026-11-18: the full POS (/pos: tables, kitchen, GST, counter, stock, staff roles, printer ...), the
  // business CRM (/crm) and shop advances (/me/shop-advances) are OPEN in Phase 1 too -- reached from the business hub.
  '/business',
  '/listings/mine',
  '/orders/mine',
  '/orders/incoming',
  '/mobility',
  '/videos/native',
  '/profile/roles',
  '/verification',
  '/opportunities',
  '/me/finance',
  '/intel/tax',
  '/shop-scan',
  '/plans',
  '/me/agent',
  '/talk',
  // Owner 2026-11-09 / 11-10: Radio and the cross-app screen guide are not in Phase 1; developer pages
  // never open from a link in a customer build.
  '/radio',
  '/companion/screen-guide',
  '/companion-lab',
  '/companion-performance',
};

/// Taken OUT of the app (not a later phase): never opened in any build, links / pins go Home. Owner 2026-12-07: the
/// camera cash count (video, live, photo) was slower and less right than counting by hand -- "keep it only if it beats
/// a counting machine"; the note check lived inside it. Owner 2026-12-09: Live Work (the walking game and the workout
/// tracker) moves to the second phase and its code + pictures / sounds left the app to make it smaller.
/// Owner 2026-12-09 ("Yes remove"): ASKODOX internet calls (WebRTC, about 11 MB of every download) left the app too.
/// Pages that exist only in the iPhone web app (askodox.com/app/).
const askodoxWebOnlyRoutes = <String>{'/payment-voice/iphone', '/payment-voice/iphone-setup'};

const askodoxRemovedRoutes = <String>{'/me/cash-count', '/me/note-check', '/work', '/calls', '/call'};

/// ASKODOX'S OWN PAID PLANS (owner 2026-12-29: "hide the word plans for now, free until March, we begin in April"). The server says
/// whether the app may show them (`plans_shown` in /api/me/tester; the tick is in the Command Center). Until it says yes there is
/// no page, no button and no word of them. A shop's own monthly plans, reel plans and phone recharge plans are other things: they stay.
bool askodoxPlansShown = false;

final _plansPage = RegExp(r'^(/my-shop|/pos/[^/]+)/plans$');
bool askodoxPlansRoute(String path) => _plansPage.hasMatch(path);

/// Whether a Profile row with this key is shown in this build.
bool askodoxShownNow(String key) => askodoxPhase2 || !askodoxPhase2ProfileKeys.contains(key);

/// Whether an in-app route is open in this build ("/business/promotions" falls
/// under "/business"; a query string is ignored).
bool askodoxRouteShownNow(String route) {
  final path = route.split('?').first;
  // The iPhone web app's own pages (owner 2026-12-14): only in a browser, never in the Android app's lists or answers.
  if (!kIsWeb && askodoxWebOnlyRoutes.any((r) => path == r || path.startsWith('$r/'))) return false;
  if (!askodoxPlansShown && askodoxPlansRoute(path)) return false;
  if (askodoxRemovedRoutes.any((r) => path == r || path.startsWith('$r/'))) return false;
  if (askodoxPhase2) return true;
  return !askodoxPhase2Routes.any((r) => path == r || path.startsWith('$r/'));
}
