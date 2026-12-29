import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/features/home/domain/app_care.dart';

void main() {
  test('the iPhone web pages never show in the Android app', () {
    // Tests run outside a browser, like the Android app.
    for (final route in askodoxWebOnlyRoutes) {
      expect(askodoxRouteShownNow(route), isFalse, reason: route);
      expect(askodoxRouteShownNow('$route?shop=1'), isFalse, reason: route);
    }
    expect(askodoxAppKnowledge(maxChars: 100000), isNot(contains('/payment-voice/iphone')));
  });
}
