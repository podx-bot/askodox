import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/early_access/soon_screen.dart';

void main() {
  tearDown(() {
    askodoxEarlyAccessOn = false;
    askodoxEarlyAccessFull = false;
  });

  test('off (tests, old builds): nothing is "soon"', () {
    expect(askodoxEarlyAccessSoon('/me/dues'), isFalse);
  });

  test('on: payment voice, chat and basics open; other pages go to /soon; staff see everything', () {
    askodoxEarlyAccessOn = true;
    for (final open in ['/', '/me/payment-alerts', '/pos/b1/payment-alerts', '/payment-voice?shop=b1', '/money-home',
        '/profile', '/me/interview', '/onboarding', '/soon']) {
      expect(askodoxEarlyAccessSoon(open), isFalse, reason: open);
    }
    for (final soon in ['/me/dues', '/pos/b1/dues', '/me/kitchen', '/biz/b1/school']) {
      expect(askodoxEarlyAccessSoon(soon), isTrue, reason: soon);
    }
    expect(askodoxSoonRoute('/pos/b1/dues?x=1'), '/soon?to=%2Fpos%2Fb1%2Fdues%3Fx%3D1');
    askodoxEarlyAccessFull = true;
    expect(askodoxEarlyAccessSoon('/me/dues'), isFalse, reason: 'the owner / staff see every page');
  });

  test('a real path finds its page help pattern', () {
    expect(askodoxSoonPattern('/me/dues'), '/me/dues');
    expect(askodoxSoonPattern('/nothing/like/this'), '/nothing/like/this');
  });
}
