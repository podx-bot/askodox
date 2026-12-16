import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-16 ("remove all the bot words"): when the AI gives no answer the chat says so. No word list picks a
/// ready-made sentence that sounds like an answer.
void main() {
  test('the chat holds no ready-made answers for when the AI is silent', () {
    final source = File('lib/features/home/presentation/askodox_primary_home_screen.dart').readAsStringSync();
    for (final words in [
      'దీనిలో నేను మీకు సహాయం చేస్తాను',
      'అర్థం చేసుకున్నాను',
      'Tell me the main goal',
      'showing local openings',
      'మొదటి అంశాన్ని ఎంచుకుని',
    ]) {
      expect(source.contains(words), isFalse, reason: words);
    }
    expect(source, contains('askodoxRestartWords('));
  });
}
