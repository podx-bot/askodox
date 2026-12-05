import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/bargain/group_buy.dart';

void main() {
  test('group progress and words (owner 2026-12-05)', () {
    expect(askodoxGroupProgress({'target': 10, 'total': 7}), closeTo(0.7, 0.001));
    expect(askodoxGroupProgress({'target': 10, 'total': 12}), 1);
    expect(askodoxGroupProgress({'target': 0, 'total': 3}), 0);
    expect(askodoxGroupStatus('reached', false), contains('order now'));
  });
}
