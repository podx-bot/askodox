import 'dart:io';

import 'package:podx/core/net/outbound_clicks.dart';
import 'package:flutter_test/flutter_test.dart';

/// Files that still call launchUrl directly (2026-12-11). Each opens a call, SMS, UPI, WhatsApp, directions, a
/// payment page, a shop's own ASKODOX page, or counts its outside tap itself (askodoxCountOutside*). A NEW file that
/// opens a web link must go through askodoxOpenOutside (lib/core/net/outbound_clicks.dart) so the Command Center's
/// "బయటి sites కి వెళ్ళినవాళ్ళు" numbers stay complete; add it here only when the link is not another site.
const _directLaunchers = {
  'lib/features/ask_links/ask_links_screen.dart',
  'lib/features/automations/shop_automations_screen.dart',
  'lib/features/fast_bill/delivery_live.dart', // a call to the delivery person
  'lib/features/followups/followups_screens.dart',
  'lib/features/home/presentation/answer_card_view.dart',
  'lib/features/home/presentation/askodox_primary_home_screen.dart',
  'lib/features/home/presentation/chat_calc_card.dart',
  'lib/features/home/presentation/deal_lifecycle_panel.dart',
  'lib/features/home/presentation/reply_link_chips.dart',
  'lib/features/hospital/hospital_screens.dart',
  'lib/features/memberships/memberships_screens.dart',
  'lib/features/mobility/presentation/mobility_screen.dart',
  'lib/features/money_study/money_study_screen.dart',
  'lib/features/notices/notice_screens.dart', // a call to the shop, directions
  'lib/features/paymail/paymail_screen.dart',
  'lib/features/plans/data/plans_repository.dart',
  'lib/features/print/print_order_card.dart',
  'lib/features/print/print_track_card.dart',
  'lib/features/pos/presentation/courier_sheet.dart',
  'lib/features/pos/presentation/delivery_jobs_screens.dart',
  'lib/features/pos/presentation/pos_bills_screens.dart',
  'lib/features/pos/presentation/pos_dues_screen.dart',
  'lib/features/pos/presentation/pos_frontdesk_screens.dart',
  'lib/features/pos/presentation/pos_frontdesk_staff_screens.dart',
  'lib/features/pos/presentation/pos_payment_alerts_screen.dart',
  'lib/features/pos/presentation/shop_rating_screens.dart',
  'lib/features/profile/presentation/profile_screen.dart',
  'lib/features/rights/rights_help_screen.dart',
  'lib/features/school/school_screens.dart',
  'lib/features/services/presentation/service_card.dart',
  'lib/features/services/presentation/service_shop_screen.dart',
  'lib/features/shops/presentation/my_business_screens.dart',
  'lib/features/staff/askodox_staff_access.dart', // tel: call to a shop from the Staff Workspace page
  'lib/features/steps/presentation/bill_steps_screen.dart',
  'lib/features/steps/presentation/collect_steps_screens.dart',
  'lib/features/steps/presentation/day_steps_screen.dart',
  'lib/features/steps/presentation/desk_qr_steps_screens.dart',
  'lib/features/steps/presentation/dues_steps_screen.dart',
  'lib/features/steps/presentation/glance_steps_screens.dart',
  'lib/features/steps/presentation/my_bills_steps_screen.dart',
  'lib/features/steps/presentation/my_deliveries_steps_screen.dart',
  'lib/features/steps/presentation/order_track_steps_screen.dart',
  'lib/features/steps/presentation/people_steps_screens.dart',
  'lib/features/steps/presentation/shop_link_steps_screen.dart',
  'lib/features/steps/presentation/work_steps_screens.dart',
  'lib/features/table_watch/table_watch_screen.dart',
  'lib/features/trips/presentation/ride_safety.dart', // SOS: opens the dialer with 112
  'lib/features/trips/presentation/trip_card.dart',
  'lib/features/trips/presentation/trip_strip.dart',
  'lib/shared/widgets/header_menu.dart',
  'lib/shared/widgets/picture_viewer.dart',
  'lib/shared/widgets/video_viewer.dart',
};

void main() {
  test('only real visits to other sites are counted', () {
    for (final url in [
      'https://www.amazon.in/dp/B0',
      'https://amzn.to/x',
      'https://www.flipkart.com/p',
      'https://www.policybazaar.com/',
      'intent://x#Intent;package=com.flipkart.android;end',
      'flipkart://product/1',
    ]) {
      expect(askodoxIsOutsideSite(Uri.parse(url)), isTrue, reason: url);
    }
    for (final url in [
      'tel:9876543210',
      'upi://pay?pa=a@b',
      'sms:1',
      'https://wa.me/91900',
      'https://askodox.com/go/af/1',
      'https://api.askodox.com/x',
      'https://maps.google.com/?q=1,2',
      'https://www.google.com/maps/dir/a/b',
      'https://play.google.com/store/apps/details?id=x',
      '',
    ]) {
      expect(askodoxIsOutsideSite(Uri.parse(url)), isFalse, reason: url);
    }
    expect(askodoxIsOutsideSite(null), isFalse);
  });

  test('the real destination skips the tracked /go/ redirect', () {
    expect(askodoxRealDestination([null, ' ', 'https://api.askodox.com/go/af/9', 'https://www.amazon.in/dp/1']).toString(),
        'https://www.amazon.in/dp/1');
    expect(askodoxRealDestination(['https://api.askodox.com/go/af/9']).toString(), 'https://api.askodox.com/go/af/9');
    expect(askodoxRealDestination([null, '']), isNull);
  });

  test('a WhatsApp link opens in any WhatsApp on the phone, never only in the one that owns wa.me', () {
    String? app(String url) => askodoxWhatsAppAppLink(Uri.parse(url))?.toString();
    expect(app('https://wa.me/?text=Hi%20there%26%0A'), 'whatsapp://send?text=Hi%20there%26%0A');
    expect(app('https://wa.me/919300002001?text=Hi'), 'whatsapp://send?phone=919300002001&text=Hi');
    expect(app('https://wa.me/919300002001'), 'whatsapp://send?phone=919300002001');
    expect(app('https://wa.me/message/ABC'), isNull);
    expect(app('https://wa.me/'), isNull);
    expect(app('https://askodox.com/s/sai'), isNull);
    final te = askodoxWhatsAppAppLink(Uri.parse('https://wa.me/?text=${Uri.encodeComponent('మీ బిల్లు & లింక్')}'))!;
    expect(te.queryParameters['text'], 'మీ బిల్లు & లింక్');
  });

  test('no page opens a wa.me link with launchUrl itself', () {
    final bad = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')).where((f) =>
        RegExp(r"launchUrl\(\s*Uri\.parse\('https://wa\.me").hasMatch(f.readAsStringSync()));
    expect(bad.map((f) => f.path), isEmpty, reason: 'use askodoxLaunchOut (outbound_clicks.dart)');
  });

  test('the tap body carries no name or number and is kept short', () {
    final body = askodoxOutsideTapBody(Uri.parse('https://www.amazon.in/dp/1'),
        source: AskodoxOutSource.resultCard, category: 'mobiles', search: 'x' * 500, place: 'Vuyyuru', partner: true,
        installId: 'abcd1234abcd1234');
    expect(body.keys.toSet(), {'url', 'source', 'category', 'search', 'place', 'partner', 'install_id'});
    expect((body['search']! as String).length, 200);
    expect(body['source'], 'result_card');
  });

  test('a new web link opener goes through askodoxOpenOutside', () {
    final now = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('core/net/outbound_clicks.dart'))
        .where((f) => f.readAsStringSync().contains('launchUrl'))
        .map((f) => f.path.replaceAll(r'\', '/'))
        .toSet();
    final added = now.difference(_directLaunchers);
    expect(added, isEmpty,
        reason: 'These files call launchUrl directly. Use askodoxOpenOutside (lib/core/net/outbound_clicks.dart) '
            'for a link to another site, or add the file to _directLaunchers if it only opens a call / UPI / '
            'WhatsApp / map: $added');
  });
}
