import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-07 phone: the chip "దగ్గరలో మంచి షాప్ చూపించు" showed a random nearby shop while the AI asked
/// "which kind of shop?". When the AI answered, a "show me" WORD must never open cards by itself
/// (.claude/rules/ai-decides-cards.md); the word rule is only for the AI-down case.
void main() {
  test('the show-me word never overrides the AI search decision', () {
    final src = File('lib/features/home/presentation/askodox_primary_home_screen.dart').readAsStringSync();
    expect(src.contains('userAskedNow: (brainGates ? false : askodoxWantsResultsNow(text))'), isTrue);
    expect(src.contains('userAskedNow: showNow || videoAsk,'), isFalse);
  });
}
