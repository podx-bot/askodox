import 'package:flutter_test/flutter_test.dart';

import 'package:podx/features/creator_camera/auto_dub_screen.dart';

void main() {
  test('a line with a [..] blank is not ready to be spoken (same rule as the server)', () {
    expect(askodoxDubLineBlank('ధర [ధర] మాత్రమే'), isTrue);
    expect(askodoxDubLineBlank('ఇది [ప్రోడక్ట్]'), isTrue);
    expect(askodoxDubLineBlank('ఇది చాలా బాగుంది'), isFalse);
    expect(askodoxDubLineBlank('[ ]'), isTrue);
  });

  test('the second a line starts is shown as minutes:seconds', () {
    expect(askodoxDubClock(2), '0:02');
    expect(askodoxDubClock(75.4), '1:15');
  });

  test('failures say what happened, and credits are named only when they ran out', () {
    expect(askodoxDubProblem('AI_CREDITS_LOW', false), contains('Recharge'));
    expect(askodoxDubProblem('voice_unavailable', true), contains('క్రెడిట్స్ కట్ కాలేదు'));
    expect(askodoxDubProblem('net', false), contains('Network'));
    // The cost is never part of any message here (it shows only in the credits history).
    for (final c in ['AI_CREDITS_LOW', 'too_long', 'too_short', 'voice_unavailable', 'no_lines', 'EXPIRED', 'net']) {
      expect(askodoxDubProblem(c, false), isNot(contains('₹')));
    }
  });
}
