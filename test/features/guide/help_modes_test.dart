import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/ask_everywhere.dart';
import 'package:podx/features/guide/box_check.dart';
import 'package:podx/features/guide/box_walk.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/guide_help.dart';
import 'package:podx/features/guide/guide_help_screen.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/guide/page_help_sheet.dart';
import 'package:podx/features/guide/page_questions.dart';
import 'package:podx/features/guide/practice_screen.dart';
import 'package:podx/features/guide/screen_help.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-16: help as modes (docs/designs/help-modes).
final _spoken = <String>[];
final _quiet = [
  askodoxGuideSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text)),
  askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text)),
];

void main() {
  setUp(() {
    _spoken.clear();
    // Page explanation off: these tests are about typing, not the first-visit question.
    SharedPreferences.setMockInitialValues({askodoxGuideHelpPrefsKey: '{"asked":true,"page":false}'});
    askodoxApplyOwnerUi();
    askodoxPageBrainOn = false; // the older page help; the one brain: page_brain_test.dart
    askodoxEyeShown = true; // these tests cover the eye; the owner's app has none (no_eye_test.dart)
  });
  tearDown(() {
    askodoxPageMicsOn = true;
    askodoxGuideSwitchOn = true;
    askodoxAskEverywhereOn = false;
    askodoxEyeBarOn = false;
    askodoxEyeWatchOn = false;
  });

  group('what is checked', () {
    const phone = TextInputType.phone;
    const text = TextInputType.text;
    const number = TextInputType.number;

    test('real labels of the app: only certain boxes are checked', () {
      final checked = <(String, TextInputType), AskodoxCheckKind>{
        ('ఫోన్ నంబర్ (గుర్తు పంపడానికి)', phone): AskodoxCheckKind.phone,
        ('కస్టమర్ మొబైల్ నంబర్ (వద్దంటే ఖాళీ)', phone): AskodoxCheckKind.phone,
        ('Customer mobile number (or leave empty)', phone): AskodoxCheckKind.phone,
        ('WhatsApp backup number (optional)', phone): AskodoxCheckKind.phone,
        ('ఫోన్', number): AskodoxCheckKind.phone,
        ('GSTIN (if any — the State comes from it)', text): AskodoxCheckKind.gstin,
        ('GSTIN', text): AskodoxCheckKind.gstin,
        ('PIN code', number): AskodoxCheckKind.pincode,
        ('Email', TextInputType.emailAddress): AskodoxCheckKind.email,
      };
      for (final e in checked.entries) {
        expect(askodoxCheckKind(e.key.$1, e.key.$2), e.value, reason: e.key.$1);
      }
      for (final (label, keyboard) in [
        ('సప్లయర్ బిల్లు నంబర్', text),
        ('బ్యాచ్ నంబర్', text),
        ('AWB number', text),
        ('Phone, blouse, cake…', text),
        ('Phone maker + model', text),
        ('Reference (UPI ref / cheque no.)', text),
        ('GST %', number),
        ('GST rate', number),
        ('Say or paste: e-mail, website, number, GST, hours', text),
        ('Bill number / phone number', phone),
        ('ఖాతా చివరి 4 అంకెలు', number),
        ('UPI ID', text),
        ('IFSC', text),
        ('OTP', number),
        ('PIN', number),
        ('', phone),
      ]) {
        expect(askodoxCheckKind(label, keyboard), isNull, reason: label);
      }
    });

    test('phone numbers: every right shape is left alone, a short one says how many', () {
      for (final ok in [
        '', '9876543210', '98765 43210', '+91 98765-43210', '09876543210', '919876543210', '08676234567', '1800 123 4567',
        '18602662666', '+1 415 555 0100', 'Ramesh',
      ]) {
        expect(askodoxBoxMistake(AskodoxCheckKind.phone, ok), isNull, reason: ok);
      }
      expect(askodoxBoxMistake(AskodoxCheckKind.phone, '98765 4321')!.line(true),
          'ఫోన్ నంబర్‌కి 10 అంకెలు కావాలి. మీరు 9 రాశారు, ఒకటి తక్కువ.');
      expect(askodoxBoxMistake(AskodoxCheckKind.phone, '98765432101')!.line(false),
          'A phone number needs 10 digits. You wrote 11, one too many.');
    });

    test('GSTIN, PIN code, e-mail', () {
      expect(askodoxBoxMistake(AskodoxCheckKind.gstin, '36 abcde1234f1z5'), isNull);
      expect(askodoxBoxMistake(AskodoxCheckKind.gstin, '36ABCDE1234F1Z')!.countEn, 'You wrote 14, one short.');
      expect(askodoxBoxMistake(AskodoxCheckKind.gstin, 'A6ABCDE1234F1Z5'), isNotNull);
      expect(askodoxBoxMistake(AskodoxCheckKind.pincode, '521165'), isNull);
      expect(askodoxBoxMistake(AskodoxCheckKind.pincode, '52116'), isNotNull);
      expect(askodoxBoxMistake(AskodoxCheckKind.email, 'a.b@gmail.com'), isNull);
      expect(askodoxBoxMistake(AskodoxCheckKind.email, 'a.b@gmail'), isNotNull);
    });
  });

  Future<ProviderContainer> pumpPage(WidgetTester tester) async {
    final phone = TextEditingController();
    final name = TextEditingController();
    addTearDown(phone.dispose);
    addTearDown(name.dispose);
    final router = GoRouter(initialLocation: '/biz/b1/money/dues', routes: [
      GoRoute(
        path: '/biz/:id/money/dues',
        builder: (_, __) => Scaffold(
          body: Column(children: [
            const SizedBox(height: 260),
            TextField(
                key: const Key('phone'),
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone number')),
            TextField(key: const Key('name'), controller: name, decoration: const InputDecoration(labelText: 'Search')),
          ]),
        ),
      ),
    ]);
    late ProviderContainer container;
    await tester.pumpWidget(ProviderScope(
      overrides: _quiet,
      child: Consumer(builder: (context, ref, _) {
        container = ProviderScope.containerOf(context);
        return MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => AskodoxAskLayer(router: router, child: child!),
        );
      }),
    ));
    await tester.pump();
    await container.read(askodoxGuideHelpProvider.notifier).load();
    await tester.pump(const Duration(seconds: 2));
    _spoken.clear();
    return container;
  }

  // The ring keeps moving while it is up: pump fixed times, never pumpAndSettle.
  Future<void> wait(WidgetTester tester, [int ms = 2700]) async {
    await tester.pump(Duration(milliseconds: ms));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('a number one digit short is told while typing, and the card goes when it is right', (tester) async {
    askodoxEyeWatchOn = true;
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('phone')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('phone')), '987654321');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('askodoxMistake')), findsNothing, reason: 'still typing');
    await wait(tester);
    expect(find.byKey(const Key('askodoxMistake')), findsOneWidget);
    expect(find.text('A phone number needs 10 digits. You wrote 9, one short.'), findsOneWidget);
    expect(_spoken, ['A phone number needs 10 digits.'], reason: 'what was typed is never spoken');
    final card = tester.getRect(find.byKey(const Key('askodoxMistake')));
    final box = tester.getRect(find.byKey(const Key('phone')));
    expect(card.overlaps(box), isFalse, reason: 'the card never hides its box');

    await tester.enterText(find.byKey(const Key('phone')), '9876543210');
    await wait(tester, 100);
    expect(find.byKey(const Key('askodoxMistake')), findsNothing);
    await wait(tester);
    expect(find.byKey(const Key('askodoxMistake')), findsNothing);
  });

  testWidgets('leaving a wrong box tells it at once; "not on this box" is kept', (tester) async {
    askodoxEyeWatchOn = true;
    await pumpPage(tester);
    await tester.tap(find.byKey(const Key('phone')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('phone')), '98765');
    await tester.tap(find.byKey(const Key('name')));
    await wait(tester, 300);
    expect(find.byKey(const Key('askodoxMistake')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxMistakeMute')));
    await wait(tester, 100);
    expect(find.byKey(const Key('askodoxMistake')), findsNothing);
    await tester.tap(find.byKey(const Key('phone')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('phone')), '987');
    await wait(tester);
    expect(find.byKey(const Key('askodoxMistake')), findsNothing);
  });

  testWidgets('mistake mode off = nothing; voice off = shown, not spoken', (tester) async {
    askodoxEyeWatchOn = true;
    final container = await pumpPage(tester);
    await container.read(askodoxGuideHelpProvider.notifier).setKind(AskodoxGuideKind.mistakes, false);
    await tester.tap(find.byKey(const Key('phone')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('phone')), '98765');
    await wait(tester);
    expect(find.byKey(const Key('askodoxMistake')), findsNothing);

    await container.read(askodoxGuideHelpProvider.notifier).setKind(AskodoxGuideKind.mistakes, true);
    await container.read(askodoxGuideHelpProvider.notifier).setVoice(false);
    await tester.tap(find.byKey(const Key('name')));
    await wait(tester, 300);
    await tester.tap(find.byKey(const Key('phone')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('phone')), '987654');
    await wait(tester);
    expect(find.byKey(const Key('askodoxMistake')), findsOneWidget);
    expect(_spoken, isEmpty);
    await tester.tap(find.byKey(const Key('askodoxMistakeClose')));
    await wait(tester, 100);
    expect(find.byKey(const Key('askodoxMistake')), findsNothing);
  });

  testWidgets('tapping the empty bar shows this page\'s questions; typed words stay when the line goes', (tester) async {
    askodoxEyeWatchOn = true;
    await pumpPage(tester);
    await tester.showKeyboard(find.byKey(const Key('askodoxEyeBarBox')));
    await wait(tester, 100);
    expect(find.text('How do I write money they paid?'), findsOneWidget);
    expect(_spoken, isEmpty);
    await tester.enterText(find.byKey(const Key('askodoxEyeBarBox')), 'who owes me');
    await tester.pump(const Duration(seconds: 20)); // the line's time is up
    await tester.pump();
    expect(find.byKey(const Key('askodoxEyeLine')), findsNothing);
    expect(find.text('who owes me'), findsOneWidget);
  });

  testWidgets('the box guide tells the same mistake on Next, once (in the app builder, where no Overlay is above it)',
      (tester) async {
    final phone = TextEditingController();
    addTearDown(phone.dispose);
    final boxes = ValueNotifier<List<AskodoxWalkBox>?>(null);
    final said = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone number')),
      ),
      builder: (context, child) => Stack(fit: StackFit.expand, children: [
        child!,
        ValueListenableBuilder(
          valueListenable: boxes,
          builder: (_, list, __) => list == null
              ? const SizedBox.shrink()
              : AskodoxBoxWalkLayer(boxes: list, te: false, onEnd: (_) {}, speak: said.add, hear: said.add),
        ),
      ]),
    ));
    await tester.pump();
    boxes.value = askodoxWalkBoxes();
    await wait(tester, 500);
    expect(tester.takeException(), isNull);
    phone.text = '98765';
    await tester.tap(find.byKey(const Key('askodoxBoxWalkNext')));
    await wait(tester, 300);
    expect(find.byKey(const Key('askodoxBoxWalkWrong')), findsOneWidget);
    expect(said.last, 'A phone number needs 10 digits.');
    await tester.tap(find.byKey(const Key('askodoxBoxWalkHear')));
    await tester.pump();
    expect(said.last, 'A phone number needs 10 digits.');
    await tester.tap(find.byKey(const Key('askodoxBoxWalkNext')));
    await wait(tester, 600);
    expect(find.byKey(const Key('askodoxBoxWalkReadBack')), findsOneWidget);
    expect(find.textContaining('Keep it like that?'), findsOneWidget);
  });

  test('old settings keep the voice on; one mode turned on from all-off starts alone', () async {
    expect(AskodoxGuideHelp.fromJson(const {'asked': true}).voice, isTrue);
    expect(AskodoxGuideHelp.fromJson(const {'voice': false}).voice, isFalse);
    final n = AskodoxGuideHelpNotifier(autoload: false);
    await n.onlyKind(AskodoxGuideKind.mistakes);
    expect((n.state.page, n.state.boxes, n.state.mistakes, n.state.asked), (false, false, true, true));
  });

  testWidgets('the modes page: help off, one mode on opens the eye and starts only that mode', (tester) async {
    tester.view.physicalSize = const Size(400, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({askodoxEyeOnPrefsKey: false});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: AskodoxGuideHelpScreen(from: '/pos/:id/dues')),
    ));
    await tester.pumpAndSettle();
    expect(container.read(askodoxEyeOnProvider), isFalse);
    expect(find.text('Ask about "Baaki reminders"'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxGuideHelpKind-mistakes')));
    await tester.pumpAndSettle();
    expect(container.read(askodoxEyeOnProvider), isTrue);
    expect(container.read(askodoxGuideHelpProvider).boxes, isFalse);
    expect(container.read(askodoxGuideHelpProvider).mistakes, isTrue);
    await tester.tap(find.byKey(const Key('askodoxHelpVoice')));
    await tester.pumpAndSettle();
    expect(container.read(askodoxGuideHelpProvider).voice, isFalse);
  });

  testWidgets('a ready question is answered from the phone, typed out fast', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: _quiet,
      child: const MaterialApp(
          home: Scaffold(body: AskodoxPageHelpSheet(pattern: '/biz/:id/money/dues', lang: 'te', canShow: true))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ఇచ్చిన డబ్బు ఎలా రాయాలి?'));
    await tester.pump();
    expect(find.byKey(const Key('askodoxPageHelpAnswer')), findsOneWidget);
    expect(find.text('డబ్బు ఇచ్చిన వాళ్ల పేరు నొక్కి, ఎంత ఇచ్చారో రాస్తే చాలు.'), findsNothing, reason: 'being typed');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('డబ్బు ఇచ్చిన వాళ్ల పేరు నొక్కి, ఎంత ఇచ్చారో రాస్తే చాలు.'), findsOneWidget);
    expect(_spoken.single, startsWith('డబ్బు ఇచ్చిన'));
    await tester.tap(find.byKey(const Key('askodoxPageHelpBack')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPageHelpQuestions')), findsOneWidget);
  });

  test('every page with help has a question; own questions are for real pages and complete in both languages', () {
    for (final p in askodoxScreenHelp.keys) {
      expect(askodoxQuestionsFor(p), isNotEmpty, reason: p);
    }
    expect(askodoxQuestionsFor('/soon'), isEmpty, reason: 'never "this is a team tool" to a customer');
    for (final e in askodoxPageQuestions.entries) {
      expect(askodoxScreenHelp.containsKey(e.key), isTrue, reason: e.key);
      for (final q in e.value) {
        expect(q.stepsEn.length, q.stepsTe.length, reason: '${e.key}: ${q.askEn}');
        expect([q.askEn, q.askTe, q.leadEn, q.leadTe].every((s) => s.trim().isNotEmpty), isTrue);
      }
    }
  });

  testWidgets('practice: a wrong tap says why, the right ones finish the bill', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: _quiet, child: const MaterialApp(home: AskodoxPracticeScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Practice · nothing is saved'), findsOneWidget);
    Future<void> tap(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await tap('askodoxPracticeItem-soap');
    expect(_spoken.last, startsWith('Not Soap'));
    await tap('askodoxPracticeItem-rice');
    await tap('askodoxPracticeItem-rice');
    await tap('askodoxPracticeItem-oil');
    expect(find.text('Total ₹270'), findsOneWidget);
    await tap('askodoxPracticeNext');
    await tap('askodoxPracticePay-due');
    expect(_spoken.last, contains('tap Cash'));
    await tap('askodoxPracticePay-cash');
    expect(_spoken.last, startsWith('Right!'));
    await tap('askodoxPracticeNext');
    expect(find.text('Lesson 2 of 3'), findsOneWidget);
  });

  test('practice can save nothing, and is open for everyone', () {
    final src = File('lib/features/guide/practice_screen.dart').readAsStringSync();
    for (final no in ['epositoryProvider', 'SharedPreferences', 'piClient', 'AskodoxStepDoneMark']) {
      expect(src.contains(no), isFalse, reason: no);
    }
    expect(askodoxEarlyAccessOpen, contains('/me/practice'));
    expect(askodoxEyeQuietOn, contains('/me/practice'));
    // owner 2026-12-18: the customer desk never gets the owner's page talk
    expect(askodoxEyeQuietOn, contains('/pos/:id/desk-phone'));
  });
}
