import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/early_access/ready_for_you.dart';
import 'package:podx/features/early_access/soon_screen.dart';

void main() {
  tearDown(() {
    askodoxEarlyAccessOn = false;
    askodoxResetEarlyAccess();
    askodoxEarlyAccessPages.value = const [];
  });

  test('off (tests, old builds): nothing is "soon"', () {
    expect(askodoxEarlyAccessSoon('/me/dues'), isFalse);
  });

  test('on: payment voice, chat and basics open; other pages go to /soon; staff see everything', () {
    askodoxEarlyAccessOn = true;
    for (final open in ['/', '/me/payment-alerts', '/pos/b1/payment-alerts', '/payment-voice?shop=b1', '/money-home',
        '/profile', '/me/interview', '/onboarding', '/soon', '/learn/money', '/learn/agents?say=x', '/rights', '/intel/fraud/3',
        '/me/solutions?card=stock', '/tools/count', '/money?owner=me&lock=1', '/pos/b1/staff?add=1']) {
      expect(askodoxEarlyAccessSoon(open), isFalse, reason: open);
    }
    for (final soon in ['/me/dues', '/pos/b1/dues', '/me/kitchen', '/biz/b1/school', '/pos/b1/staffing']) {
      expect(askodoxEarlyAccessSoon(soon), isTrue, reason: soon);
    }
    expect(askodoxSoonRoute('/pos/b1/dues?x=1'), '/soon?to=%2Fpos%2Fb1%2Fdues%3Fx%3D1');
    askodoxEarlyAccessFull = true;
    expect(askodoxEarlyAccessSoon('/me/dues'), isFalse, reason: 'the owner / staff see every page');
  });

  test('the 🚧 page opens with what the page will do, then the question (tester advice 2026-12-13)', () {
    final te = askodoxSoonFirstLine('నా డబ్బు', const ['ప్రతి పేమెంట్, బిల్లు ఒకే లిస్ట్‌లో.', 'రెండో లైన్'], te: true);
    expect(te, contains('ఈ పేజీ చేసేది: ప్రతి పేమెంట్, బిల్లు ఒకే లిస్ట్‌లో.'));
    expect(te.indexOf('ఈ పేజీ చేసేది'), lessThan(te.indexOf('ఎలా చేస్తున్నారు')));
    final en = askodoxSoonFirstLine('My money', const ['Every payment in one list.'], te: false);
    expect(en, contains('What it will do: Every payment in one list.'));
    expect(askodoxSoonFirstLine('X', const [], te: false), isNot(contains('What it will do')));
  });

  test('a real path finds its page help pattern', () {
    expect(askodoxSoonPattern('/me/dues'), '/me/dues');
    expect(askodoxSoonPattern('/nothing/like/this'), '/nothing/like/this');
  });

  test('page templates match the server rule (early_access_unlocks.template_of)', () {
    expect(askodoxPageTemplate('/pos/AB12/dues?x=1'), '/pos/<id>/dues');
    expect(askodoxPageTemplate('/my-shop/sale'), '/pos/<id>/sale');
    expect(askodoxPageTemplate('/my-shop/orders'), '/desk/<id>');
    expect(askodoxPageTemplate('/desk/AB12'), '/desk/<id>');
    expect(askodoxPageTemplate('/payment-voice?shop=AB12'), '/payment-voice');
    expect(askodoxPageTemplate('/me/vault/'), '/me/vault');
    expect(askodoxPageTemplate('/pos/new'), '/pos/new');
  });

  test('pages the interview opened: open with the pages under them, any of the person own shops; later = soon again',
      () async {
    askodoxEarlyAccessOn = true;
    await askodoxSetEarlyAccessUnlocked([
      {'id': 1, 'page': '/pos/<id>/dues', 'route': '/pos/S1/dues', 'state': 'new'},
      {'id': 2, 'page': '/pos/<id>/yield', 'route': '/pos/S1/yield', 'state': 'yes'},
      {'id': 3, 'page': '/me/vault', 'route': '/me/vault', 'state': 'no'},
      {'id': 4, 'page': '/desk/<id>/menu', 'route': '/desk/S1/menu', 'state': 'new'},
    ]);
    for (final open in ['/pos/S1/dues', '/my-shop/dues', '/pos/S2/dues?x=1', '/pos/S1/yield', '/pos/S1/yield/x',
        '/trend', '/weekly', '/desk/S1/menu']) {
      expect(askodoxEarlyAccessSoon(open), isFalse, reason: open);
    }
    for (final soon in ['/me/vault', '/pos/S1/sale', '/desk/S1', '/pos/S1/duesx']) {
      expect(askodoxEarlyAccessSoon(soon), isTrue, reason: soon);
    }
    askodoxResetEarlyAccess();
    expect(askodoxEarlyAccessSoon('/pos/S1/dues'), isTrue, reason: 'sign-out: the next account starts with nothing');
  });

  test('the card shows the next page waiting for an answer', () {
    final rows = [
      {'id': 1, 'page': '/pos/<id>/dues', 'state': 'yes', 'route': '/pos/S1/dues'},
      {'id': 2, 'page': '/me/bills', 'state': 'new', 'route': ''},
      {'id': 3, 'page': '/me/vault', 'state': 'new', 'route': '/me/vault'},
    ];
    expect(askodoxNextReadyPage(rows)?['id'], 3);
    expect(askodoxNextReadyPage(const []), isNull);
    askodoxEarlyAccessPages.value = rows;
    expect(askodoxEarlyAccessRowFor('/me/vault?x=1')?['id'], 3);
    expect(askodoxEarlyAccessRowFor('/pos/S9/dues')?['id'], 1);
  });
}
