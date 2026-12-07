import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/features/guide/in_app_guide.dart';

/// Release phase (owner decision 2026-11-04): Phase 2 surfaces stay in the code
/// but are hidden from a Phase 1 build; nothing is deleted.
void main() {
  test('a normal build is Phase 1', () {
    expect(askodoxPhase2, isFalse, reason: 'Phase 2 needs --dart-define=ASKODOX_PHASE2=true');
  });

  test('Phase 2 routes are closed (with their sub-screens), Phase 1 routes stay open', () {
    for (final route in ['/business/promotions', '/me/agent', '/shop-scan', '/mobility?tab=3', '/profile/roles',
        '/listings/mine', '/orders/incoming', '/me/finance', '/intel/tax', '/videos/native', '/verification',
        // Owner 2026-11-09 / 11-10: Radio, the cross-app guide and developer pages are not in Phase 1.
        '/radio', '/talk', '/companion/screen-guide', '/companion-lab']) {
      expect(askodoxRouteShownNow(route), isFalse, reason: route);
    }
    for (final route in ['/', '/profile', '/profile/memory', '/me/payment-methods', '/me/ai-credits',
        '/privacy', '/settings/notifications', '/updates', '/watchlist', '/tools', '/location', '/businesses',
        // Owner 2026-11-14: the simple My business desk and the shop page are open in Phase 1 (the full POS is not).
        '/me/business', '/me/business/b1/profile', '/me/business/b1/bill', '/shops/b1', '/shops/b1/post',
        '/me/following', '/me/shop-feed',
        // Owner 2026-11-18: the full POS, CRM and shop advances open in Phase 1 too.
        '/pos', '/pos/b1/items', '/pos/b1/tables', '/pos/b1/kitchen', '/pos/b1/gst', '/crm', '/me/shop-advances']) {
      expect(askodoxRouteShownNow(route), isTrue, reason: route);
    }
  });

  test('every hidden Profile row key really exists in the Profile screen (no typo hides nothing)', () {
    final source = File('lib/features/profile/presentation/profile_screen.dart').readAsStringSync();
    for (final key in askodoxPhase2ProfileKeys) {
      expect(source.contains("'$key'"), isTrue, reason: key);
      expect(askodoxShownNow(key), isFalse, reason: key);
    }
    expect(askodoxShownNow('profile-ai-credits'), isTrue);
    expect(askodoxShownNow('profile-radio'), isFalse);
    expect(askodoxShownNow('profile-smart-tools'), isFalse, reason: 'Smart Tools wait for Phase 2 (owner 2026-11-14)');
    expect(askodoxShownNow('profile-privacy'), isTrue);
  });

  test('guides to Phase 2 screens are not offered; Phase 1 guides are', () {
    final available = {for (final f in askodoxGuideFlows) if (askodoxGuideAvailable(f)) f.id};
    for (final id in ['upload_video', 'add_listing', 'accept_order', 'send_parcel', 'become_partner']) {
      expect(available, isNot(contains(id)), reason: id);
    }
    for (final id in ['change_location', 'report_problem', 'screen_profile_details', 'screen_notifications']) {
      expect(available, contains(id), reason: id);
    }
  });

  test('camera cash counting is taken out of every build (owner 2026-12-07), links go Home', () {
    for (final r in ['/me/cash-count', '/me/cash-count?photo=camera', '/me/note-check']) {
      expect(askodoxRouteShownNow(r), isFalse, reason: r);
    }
    expect(askodoxRouteShownNow('/me/vault'), isTrue);
  });
}
