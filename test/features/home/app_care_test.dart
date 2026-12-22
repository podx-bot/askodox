import 'package:podx/features/home/domain/app_care.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('talk to Customer Care always fits what the server takes (owner phone 2026-12-22)', () {
    const said = 'నేను కస్టమర్ కేర్‌తో మాట్లాడాలి';
    final guidance = askodoxAppCareGuidance();
    // The first release's servers took 6000 letters: the care message stays under even that.
    expect(said.length + 1 + guidance.length, lessThan(6000));
    expect(askodoxAiMessage(said, guidance), '$said\n$guidance');
  });

  test('added facts are cut, never the words the person said', () {
    expect(askodoxAiMessage('hello', null), 'hello');
    final long = askodoxAiMessage('hello', 'x' * 50000);
    expect(long.length, askodoxAiMessageMax);
    expect(long.startsWith('hello\n'), isTrue);
    final said = 'a' * askodoxAiMessageMax;
    expect(askodoxAiMessage(said, 'facts'), said);
  });
}
