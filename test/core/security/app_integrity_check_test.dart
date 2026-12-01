import 'package:podx/core/security/app_integrity_check.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('integrity check runs at most once every 6 hours', () {
    final now = DateTime(2026, 12, 1, 15);
    expect(askodoxIntegrityDue(null, now), isTrue);
    expect(askodoxIntegrityDue(now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch, now), isFalse);
    expect(askodoxIntegrityDue(now.subtract(const Duration(hours: 7)).millisecondsSinceEpoch, now), isTrue);
  });
}
