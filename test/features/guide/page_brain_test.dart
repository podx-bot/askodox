import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/ask_everywhere.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/guide_pages.dart';
import 'package:podx/features/guide/guide_sheet.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/guide/page_brain.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-25: one AI. The bar of every page asks the Home chat's brain, not a small helper of its own.
void main() {
  final asked = <AskodoxPageAsk>[];
  final oldHelp = <String>[];
  final shopReader = <String>[];
  AskodoxPageAnswer? answer;

  setUp(() {
    asked.clear();
    oldHelp.clear();
    shopReader.clear();
    answer = null;
    SharedPreferences.setMockInitialValues({});
    askodoxApplyOwnerUi();
    askodoxPageFeedbackOn = false;
    AskodoxEyeBarWords.takeAsks('/pos/:id/items', _reader(shopReader));
  });
  tearDown(() {
    askodoxPageMicsOn = true;
    askodoxGuideSwitchOn = true;
    askodoxAskEverywhereOn = false;
    askodoxEyeBarOn = false;
    askodoxEyeShown = true;
    askodoxPageBrainOn = false;
  });

  Future<ProviderContainer> pump(WidgetTester tester, ) async {
    final router = GoRouter(initialLocation: '/pos/b1/items', routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
      GoRoute(path: '/pos/:id/items', builder: (_, __) => const Scaffold(body: Text('ITEMS'))),
      GoRoute(path: '/biz/:id/staff/today', builder: (_, s) => Scaffold(body: Text('ATTENDANCE ${s.pathParameters['id']}'))),
      GoRoute(path: '/me/bills', builder: (_, __) => const Scaffold(body: Text('BILLS'))),
    ]);
    late ProviderContainer container;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async {}),
        askodoxGuideSpeakerProvider.overrideWithValue((text, language) async {}),
        askodoxGuideAnswererProvider.overrideWithValue((q, screen, steps, guides, locale) async {
          oldHelp.add(q);
          return 'OLD HELP';
        }),
        askodoxGuidePagesProvider.overrideWithValue((path) async => const [AskodoxGuidePage('x.bills', 'Bills', 'బిల్లులు', '/me/bills')]),
        askodoxPageBrainProvider.overrideWithValue((ask) async {
          asked.add(ask);
          return answer;
        }),
      ],
      child: Consumer(builder: (context, ref, _) {
        container = ProviderScope.containerOf(context);
        return MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => AskodoxAskLayer(router: router, child: child!),
        );
      }),
    ));
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> say(WidgetTester tester, String words) async {
    await tester.enterText(find.byKey(const Key('askodoxEyeBarBox')), words);
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxEyeBarSend')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
  }

  testWidgets('the brain answers with the page, the shop and what was said before', (tester) async {
    await pump(tester);
    answer = const AskodoxPageAnswer('Shall I make tea ₹15?', chips: ['Yes', 'No']);
    await say(tester, 'tea is 15 now');
    expect(find.text('Shall I make tea ₹15?'), findsOneWidget);
    expect(asked.single.shop, 'b1');
    expect(asked.single.title, isNotEmpty);
    shopReader.clear();
    expect(oldHelp, isEmpty);

    answer = const AskodoxPageAnswer('Done.');
    await tester.tap(find.text('Yes'));
    await tester.pumpAndSettle();
    expect(find.text('Done.'), findsOneWidget);
    expect(asked.last.words, 'Yes');
    expect(shopReader, isEmpty, reason: 'the answer to its own question goes to nobody else');
    expect(asked.last.history, [('user', 'tea is 15 now'), ('assistant', 'Shall I make tea ₹15?')]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('it opens the page the brain chose', (tester) async {
    await pump(tester);
    answer = const AskodoxPageAnswer('Opening my bills.',
        action: AskodoxAppAction(key: 'my_bills', route: '/me/bills', label: 'My bills'));
    await say(tester, 'open my bills');
    expect(find.text('BILLS'), findsOneWidget);
    expect(find.text('Opening my bills.'), findsOneWidget);
    // Owner's phone 2026-12-25: the words lay over the opened page's own button. They leave by themselves.
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Opening my bills.'), findsNothing);
    expect(find.text('BILLS'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('it opens one of the pages of this person', (tester) async {
    await pump(tester);
    answer = const AskodoxPageAnswer('Opening the bills.', openPage: 'x.bills');
    await say(tester, 'show bills');
    expect(asked.single.pages, [('x.bills', 'Bills')]);
    expect(find.text('BILLS'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a long answer with three choices stays a small box on a phone', (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester);
    answer = AskodoxPageAnswer('A page to set things once. ' * 7,
        chips: const ['Change my details', 'Change the language', 'Use the dark look']);
    await say(tester, 'what is this page');
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const Key('askodoxEyeLine'))).height, lessThan(290));
    final first = tester.getTopLeft(find.byKey(const Key('askodoxEyeChip-0'))).dy;
    expect(tester.getTopLeft(find.byKey(const Key('askodoxEyeChip-1'))).dy, first, reason: 'one row, not a tower');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('results and cards: the same words go to the chat', (tester) async {
    final container = await pump(tester);
    answer = const AskodoxPageAnswer('', toChat: true);
    await say(tester, 'buy 2 kg chicken');
    expect(find.text('HOME'), findsOneWidget);
    expect(container.read(askodoxChatRequestProvider)?.prompt, 'buy 2 kg chicken');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a shop page opens for the shop in front, and a link is a button', (tester) async {
    await pump(tester);
    answer = const AskodoxPageAnswer('Pay here: [UPI QR](https://askodox.com/pay/upi/1)',
        action: AskodoxAppAction(key: 'shop_attendance', route: '/my-shop/attendance', label: 'Attendance'));
    await say(tester, 'attendance');
    expect(find.text('ATTENDANCE b1'), findsOneWidget);
    expect(find.text('Pay here: UPI QR'), findsOneWidget);
    expect(find.byKey(const Key('askodoxEyeLink-0')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no answer from the brain = the page help', (tester) async {
    await pump(tester);
    await say(tester, 'how do I add an item');
    expect(shopReader, ['how do I add an item']);
    expect(asked, hasLength(1));
    expect(find.text('OLD HELP'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

Future<String?> Function(String) _reader(List<String> heard) => (words) async {
      heard.add(words);
      return null;
    };
