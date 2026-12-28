import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/page_questions.dart';
import 'package:podx/features/page_feedback/page_feedback.dart';
import 'package:podx/features/steps/presentation/step_kit.dart';

/// Owner 2026-12-09: "ఈ పేజీ మీకు అర్థమైందా?" once per page after its job; never on Home / private / camera pages.
void main() {
  group('when the card may ask', () {
    setUp(() {
      askodoxAskEverywhereOn = true;
      askodoxEyeBarOn = true;
      askodoxPageFeedbackOn = true;
    });
    tearDown(() {
      askodoxAskEverywhereOn = false;
      askodoxEyeBarOn = false;
      askodoxPageFeedbackOn = false;
    });

    final now = DateTime(2026, 12, 9, 10);
    bool may(String pattern, String path,
            {Set<String> asked = const {}, bool run = false, DateTime? last, bool busy = false}) =>
        askodoxPageFeedbackAllowed(
            pattern: pattern, path: path, asked: asked, askedThisRun: run, now: now, lastCardAt: last, busy: busy);

    test('an ordinary page, once', () {
      expect(may('/me/bills', '/me/bills'), isTrue);
      expect(may('/me/bills', '/me/bills', asked: {'/me/bills'}), isFalse);
      expect(may('/me/bills', '/me/bills', run: true), isFalse);
    });

    test('never on Home, private or live camera pages', () {
      expect(may('/', '/'), isFalse);
      expect(may('/onboarding', '/onboarding'), isFalse);
      expect(may('/payment/:id', '/payment/7'), isFalse);
      expect(may('/me/creator-camera', '/me/creator-camera'), isFalse);
      expect(may('/biz/:id/staff/kiosk', '/biz/7/staff/kiosk'), isFalse);
    });

    test('never over another line, and 10 minutes after the last card', () {
      expect(may('/me/bills', '/me/bills', busy: true), isFalse);
      expect(may('/me/bills', '/me/bills', last: now.subtract(const Duration(minutes: 5))), isFalse);
      expect(may('/me/bills', '/me/bills', last: now.subtract(const Duration(minutes: 11))), isTrue);
    });

    test('"do not show again" = never, on any page', () {
      expect(may('/me/bills', '/me/bills', asked: {askodoxPageFeedbackEverywhere}), isFalse);
      expect(may('/pos/:id/sale', '/pos/7/sale', asked: {askodoxPageFeedbackEverywhere}), isFalse);
    });

    test('switch off = never', () {
      askodoxPageFeedbackOn = false;
      expect(may('/me/bills', '/me/bills'), isFalse);
    });
  });

  test('the answers fit the question: yes / not clear / do not show again (owner 2026-12-28)', () {
    expect(askodoxPageFeedbackQuestion(true), 'ఈ పేజీ మీకు అర్థమైందా?');
    var unclear = 0, never = 0;
    final te = askodoxPageFeedbackButtons(true, onYes: () {}, onNotClear: () => unclear++, onNever: () => never++);
    expect(te.map((b) => b.label), ['అవును', 'అర్థం కాలేదు', 'ఇక చూపించకు']);
    expect(askodoxPageFeedbackButtons(false, onYes: () {}, onNotClear: () {}, onNever: () {}).map((b) => b.label),
        ['Yes', 'Not clear', 'Do not show again']);
    te[1].onTap();
    te[2].onTap();
    expect((unclear, never), (1, 1));
    expect(te.map((b) => b.key), ['askodoxPageFeedbackYes', 'askodoxPageFeedbackNo', 'askodoxPageFeedbackStop']);
    for (final te in [true, false]) {
      final all = '${askodoxPageFeedbackQuestion(te)} ${askodoxPageFeedbackThanks(te)} ${askodoxPageFeedbackConsent(te)}';
      expect(all.toLowerCase(), isNot(contains('demo')));
      expect(all.toLowerCase(), isNot(contains('not ready')));
    }
  });

  test('"not clear" explains: what the page is, then what can be done on it', () {
    final said = askodoxExplainPage('/me/bills')!;
    expect(said.lead(true), startsWith('ఇది '));
    expect(said.steps(true), isNotEmpty);
    expect(said.stepsTe.length, said.stepsEn.length);
  });

  testWidgets('the step kit ✓ tells that the page job is done', (tester) async {
    var done = 0;
    void hit() => done++;
    AskodoxPageFeedback.instance.addListener(hit);
    addTearDown(() => AskodoxPageFeedback.instance.removeListener(hit));
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(child: AskodoxStepDoneMark()))));
    await tester.pump();
    expect(done, 1);
    await tester.pump();
    expect(done, 1, reason: 'once per ✓, not on every frame');
  });

  testWidgets('advice sheet asks for words or a photo before sending, fits 320 dp', (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: Scaffold(body: AskodoxPageAdviceSheet(page: '/me/bills', lang: 'te')))));
    await tester.pump();
    expect(find.text('మీ సలహా చెప్పండి'), findsOneWidget);
    expect(find.text(askodoxPageFeedbackConsent(true)), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPageAdviceSend')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxPageAdviceNote')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
