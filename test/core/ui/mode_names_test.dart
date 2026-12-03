import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/ui/mode_names.dart';

void main() {
  test('the two sides are Me and My Business, never Buy / Sell', () {
    expect(askodoxSideName(seller: false), 'Me');
    expect(askodoxSideName(seller: true), 'My Business');
    expect(askodoxSideLabel(seller: false, te: true), 'నేను');
    expect(askodoxSideLabel(seller: true, te: true), 'నా బిజినెస్');
    for (final seller in [true, false]) {
      for (final te in [true, false]) {
        for (final text in [
          askodoxSideLabel(seller: seller, te: te),
          askodoxSwitchToLabel(seller: seller, te: te),
          askodoxSwitchSemantics(seller: seller, te: te),
        ]) {
          expect(text, isNot(contains('కొను')));
          expect(text, isNot(contains('అమ్ము')));
          expect(text, isNot(contains('Buy')));
          expect(text, isNot(contains('Sell')));
        }
      }
    }
  });
  test('state line and screen-reader label follow the side and language', () {
    expect(askodoxSideStateName(seller: true, te: false), 'My Business');
    expect(askodoxSwitchSemantics(seller: true, te: false), contains('My Business'));
    expect(askodoxSwitchSemantics(seller: false, te: true), contains('నేను'));
  });
}
