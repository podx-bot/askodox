import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/navigation/back_goes_home.dart';

void main() {
  test('only Home and sign-in close the app on back', () {
    expect(askodoxBackClosesApp('/'), isTrue);
    expect(askodoxBackClosesApp('/onboarding'), isTrue);
    expect(askodoxBackClosesApp('/auth/session-expired'), isTrue);
    expect(askodoxBackClosesApp('/profile'), isFalse);
    expect(askodoxBackClosesApp('/calls'), isFalse);
    expect(askodoxBackClosesApp('/pos/abc/sale'), isFalse);
  });
}
