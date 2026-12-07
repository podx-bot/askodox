import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/shared/widgets/show_me_pulse.dart';
import 'package:podx/features/auth/domain/signup_voice.dart';

void main() {
  test('every sign-up step has a line of its own (owner 2026-12-07: speak from step 1)', () {
    expect(askodoxSignupStageOf(pre: 1, step: 0), 'language');
    expect(askodoxSignupStageOf(pre: 3, step: 0), 'terms');
    expect(askodoxSignupStageOf(pre: 4, step: 0), 'language');
    expect(askodoxSignupStageOf(pre: 4, step: 1), 'number');
    expect(askodoxSignupStageOf(pre: 4, step: 2), 'code');
    expect(askodoxSignupStageOf(pre: 4, step: 3), 'name');
    expect(askodoxSignupStageOf(pre: 4, step: 4), 'side');
    for (final stage in ['language', 'location', 'helper', 'terms', 'number', 'code', 'name', 'side']) {
      final te = askodoxSignupLine(stage, 'te');
      final en = askodoxSignupLine(stage, 'en');
      expect(te.line, isNotEmpty, reason: stage);
      expect(en.line, isNotEmpty, reason: stage);
      expect(te.needsTranslation || en.needsTranslation, isFalse);
    }
  });

  test('other languages translate the English line; unknown steps say nothing', () {
    final hi = askodoxSignupLine('number', 'hi');
    expect(hi.needsTranslation, isTrue);
    expect(hi.line, contains('mobile number'));
    expect(askodoxSignupLine('nothing', 'te').line, isEmpty);
  });

  test('the code step never reads a code aloud: its line holds no digits', () {
    for (final pair in askodoxSignupStepLines.values) {
      expect(RegExp(r'\d').hasMatch(pair.$1) || RegExp(r'\d').hasMatch(pair.$2), isFalse);
    }
  });

  testWidgets('show-me pulse points at the button only while active', (tester) async {
    Widget page(bool on) => MaterialApp(
        home: Scaffold(body: Center(child: AskodoxShowMe(active: on, child: FilledButton(onPressed: () {}, child: const Text('Go'))))));
    await tester.pumpWidget(page(false));
    expect(find.text('👆'), findsNothing);
    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('👆'), findsOneWidget);
    await tester.pumpWidget(page(false));
    await tester.pump();
    expect(find.text('👆'), findsNothing);
  });
}
