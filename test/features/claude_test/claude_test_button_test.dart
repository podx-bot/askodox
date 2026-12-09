import 'package:podx/features/claude_test/claude_test_button.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the button never shows on sign-in, payment or staff pages', () {
    expect(askodoxClaudeTestShownOn('/onboarding'), isFalse);
    expect(askodoxClaudeTestShownOn('/payment/upi'), isFalse);
    expect(askodoxClaudeTestShownOn('/staff'), isFalse);
    expect(askodoxClaudeTestShownOn(''), isFalse);
    expect(askodoxClaudeTestShownOn('/me/bills'), isTrue);
  });

  test('the report keeps the words, the page, the pages before, the errors and the build', () {
    final text = askodoxClaudeTestReport(
        said: 'బటన్ నొక్కితే ఏమీ రాలేదు',
        path: '/pos/b1/sale',
        pages: const ['/', '/mode'],
        errors: const ['Item price missing'],
        build: '1975');
    expect(text, contains('బటన్ నొక్కితే ఏమీ రాలేదు'));
    expect(text, contains('page: /pos/b1/sale'));
    expect(text, contains('before: / > /mode'));
    expect(text, contains('errors: Item price missing'));
    expect(text, contains('build: 1975'));
    expect(askodoxClaudeTestReport(said: ' ', path: '/', pages: const [], errors: const [], build: ''),
        startsWith('(no words)'));
  });
}
