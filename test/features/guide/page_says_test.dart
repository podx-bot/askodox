import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/agents/agent_pages.dart';
import 'package:podx/features/guide/ask_everywhere.dart';
import 'package:podx/features/guide/guide_pages.dart';
import 'package:podx/features/guide/guide_sheet.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/guide/page_brain.dart';
import 'package:podx/features/guide/page_says.dart';
import 'package:podx/features/guide/screen_help.dart';
import 'package:podx/features/money_home/money_home_pages.dart';

int opened = 0;

class _Dues extends StatefulWidget {
  const _Dues();
  @override
  State<_Dues> createState() => _DuesState();
}

class _DuesState extends State<_Dues> {
  @override
  void initState() {
    super.initState();
    opened++;
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Text('DUES'), bottomNavigationBar: SizedBox(height: 60, child: Text('OWN BUTTON')));
}

/// Owner 2026-12-28: every page shows what can be said and done there; saying it is enough.
void main() {
  AskodoxPageSaysHave shop({bool talk = true, List<String> may = const ['reports', 'customers', 'sell', 'stock', 'members', 'purchases']}) => (
        shop: {'id': 'b1', 'shop_talk': talk, 'permissions': may},
        pages: const [
          AskodoxGuidePage('s.collect', 'Collect by UPI', 'UPI తో కట్టించుకోండి', '/pos/b1/collect'),
          AskodoxGuidePage('s.history', 'Bill history', 'బిల్లుల చరిత్ర', '/biz/b1/money/history'),
          AskodoxGuidePage('s.dues', 'Dues', 'బాకీలు', '/biz/b1/money/dues'),
        ],
      );

  test('every line of the table is a real page, opens a real page and says nothing twice', () {
    final ids = {
      ...askodoxSellerPageIds,
      for (final p in askodoxBuyerPages) p.id,
      for (final p in askodoxAgentExtraPages(shop: 'x', rechargeWork: true)) p.id,
      for (final p in askodoxAgentExtraPages()) p.id,
    };
    // The permission words `pos_store.py` knows.
    const permissions = {'reports', 'day_close', 'customers', 'sell', 'stock', 'tables', 'kitchen', 'deliver', 'members', 'purchases'};
    askodoxPageSays.forEach((pattern, says) {
      expect(askodoxScreenHelpFor(pattern), isNotNull, reason: '$pattern is no page with help');
      for (final id in says.opens) {
        expect(ids, contains(id), reason: '$pattern opens $id');
      }
      expect(says.opens.toSet().length, says.opens.length, reason: pattern);
      final words = [for (final a in says.asks) a.words(true)];
      expect(words.toSet().length, words.length, reason: pattern);
      for (final a in says.asks) {
        expect(permissions, containsAll(a.may.split('|')), reason: pattern);
        expect(a.words(true).endsWith('?'), isTrue, reason: 'a tap only asks, it never writes: ${a.words(true)}');
      }
      if (says.asks.isNotEmpty || says.example != null) {
        expect(pattern.contains(':id') || pattern == '/me/business', isTrue, reason: '$pattern has no shop to ask about');
      }
    });
  });

  test('a page shows its own asks, pages and one question; never the page it is on', () {
    final chips = askodoxPageChips('/biz/:id/money/dues', '/biz/b1/money/dues', te: true, have: shop());
    expect([for (final c in chips) c.label],
        ['"రవి 200 కట్టాడు"', 'ఎవరు ఎక్కువ బాకీ ఉన్నారు?', 'UPI తో కట్టించుకోండి', 'బిల్లుల చరిత్ర', 'ఇచ్చిన డబ్బు ఎలా రాయాలి?']);
  });

  test('no right, no shop talk or no net: nothing is offered that would be refused', () {
    List<String> labels(AskodoxPageSaysHave? have) =>
        [for (final c in askodoxPageChips('/biz/:id/money/dues', '/biz/b1/money/dues', te: true, have: have)) c.label];
    expect(labels(shop(may: const ['view'])), isNot(contains('ఎవరు ఎక్కువ బాకీ ఉన్నారు?')));
    expect(labels(shop(talk: false)), isNot(contains('ఎవరు ఎక్కువ బాకీ ఉన్నారు?')));
    expect(labels(shop(talk: false)), isNot(contains('"రవి 200 కట్టాడు"')));
    expect(labels(null), isNotEmpty, reason: 'the ready questions are on the phone');
  });

  test('a page without a line still shows what it is for; never before customers', () {
    final chips = askodoxPageChips('/me/theme', '/me/theme', te: true);
    expect(chips, isNotEmpty);
    expect(chips, everyElement(isA<AskodoxQuestionChip>()));
    expect(askodoxPageSaysFits('/pos/:id/desk-phone', '/pos/b1/desk-phone', 900), isFalse);
    expect(askodoxPageSaysFits('/me/bills', '/me/bills', 568), isTrue, reason: 'the tab takes no room of the page');
    expect(askodoxPageSaysFits('/me/bills', '/me/bills', 360), isFalse);
    expect(askodoxPageSaysFits('/me/bills', '/me/bills', 640), isTrue);
    expect(askodoxPageSaysFits('/pos/:id/sale', '/pos/b1/sale', 640), isTrue);
  });

  group('on the page', () {
    final asked = <String>[];
    setUp(() {
      asked.clear();
      askodoxAskEverywhereOn = askodoxEyeBarOn = askodoxPageSaysOn = askodoxPageBrainOn = true;
      askodoxEyeShown = false;
      AskodoxLook.setFresh(true);
    });
    tearDown(() {
      askodoxAskEverywhereOn = askodoxEyeBarOn = askodoxPageSaysOn = askodoxPageBrainOn = false;
      askodoxEyeShown = true;
      AskodoxLook.setFresh(false);
    });

    Future<GoRouter> pump(WidgetTester tester, {AskodoxPageAnswer? answer, Size size = const Size(360, 740)}) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
        GoRoute(
            path: '/biz/:id/money/dues',
            builder: (_, __) => const _Dues()),
        GoRoute(path: '/biz/:id/money/history', builder: (_, __) => const Scaffold(body: Text('HISTORY'))),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPageSaysHaveProvider.overrideWith((ref, id) async => shop()),
          askodoxGuidePagesProvider.overrideWithValue((path) async => const []),
          askodoxGuideAnswererProvider.overrideWithValue((q, screen, steps, guides, locale) async => ''),
          askodoxGuideSpeakerProvider.overrideWithValue((text, language) async {}),
          askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async {}),
          askodoxPageBrainProvider.overrideWithValue((ask) async {
            asked.add(ask.words);
            return answer ?? const AskodoxPageAnswer('Ravi owes the most: 200.');
          }),
        ],
        child: MaterialApp.router(
          locale: const Locale('en'),
          routerConfig: router,
          builder: (context, child) => AskodoxAskLayer(router: router, child: child!),
        ),
      ));
      unawaited(router.push('/biz/b1/money/dues'));
      await tester.pumpAndSettle();
      return router;
    }

    final chips = find.byKey(const Key('askodoxSideChips'));
    Future<void> openTab(WidgetTester tester) async {
      expect(chips, findsNothing, reason: 'a page opens neat');
      expect(tester.getSize(find.byKey(const Key('askodoxSideTab'))).width, lessThanOrEqualTo(24), reason: "it stays inside the page's edge, never on its words");
      await tester.tap(find.byKey(const Key('askodoxSideTab')));
      await tester.pumpAndSettle();
    }

    testWidgets('a tapped sentence is said for them and answered on the page; the page keeps its place', (tester) async {
      await pump(tester);
      final own = tester.getRect(find.text('OWN BUTTON'));
      expect(tester.getRect(find.byKey(const Key('askodoxSideTab'))).bottom, lessThanOrEqualTo(own.top + 0.5),
          reason: "the page's own button is never under the tab");
      await openTab(tester);
      await tester.tap(find.byKey(const Key('askodoxPageSay-1')));
      await tester.pumpAndSettle();
      expect(asked, ['Who owes the most?']);
      expect(find.text('Ravi owes the most: 200.'), findsOneWidget);
      expect(chips, findsNothing);
      expect(tester.getRect(find.text('OWN BUTTON')), own, reason: 'nothing jumps under the finger');
    });

    testWidgets('the choices of an answer open at the side, above its box; a tap says one; a touch on the page puts them aside', (tester) async {
      await pump(tester, answer: const AskodoxPageAnswer('Which Ravi?', chips: ['Ravi Kumar', 'Ravi Teja']));
      await openTab(tester);
      await tester.tap(find.byKey(const Key('askodoxPageSay-1')));
      await tester.pumpAndSettle();
      expect(chips, findsOneWidget, reason: 'by themselves');
      final box = tester.getRect(find.byKey(const ValueKey('askodoxEyeLineSlot')));
      expect(tester.getRect(chips).bottom, lessThanOrEqualTo(box.top + 0.5));
      expect(find.text('Ravi Teja'), findsOneWidget, reason: 'only at the side, not in the box too');
      await tester.tapAt(const Offset(40, 90));
      await tester.pumpAndSettle();
      expect(chips, findsNothing);
      await tester.tap(find.byKey(const Key('askodoxSideTab')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ravi Teja'));
      await tester.pumpAndSettle();
      expect(asked, ['Who owes the most?', 'Ravi Teja']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('something only the chat can show is asked first: a chip never throws the page away', (tester) async {
      await pump(tester, answer: const AskodoxPageAnswer('', toChat: true));
      await openTab(tester);
      await tester.tap(find.byKey(const Key('askodoxPageSay-1')));
      await tester.pumpAndSettle();
      expect(find.text('DUES'), findsOneWidget);
      expect(find.byKey(const Key('askodoxEyeToChat')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a sample only stands in the box: nothing is sent', (tester) async {
      await pump(tester);
      await openTab(tester);
      await tester.tap(find.byKey(const Key('askodoxPageSay-0')));
      await tester.pumpAndSettle();
      expect(asked, isEmpty);
      expect(tester.widget<EditableText>(find.descendant(of: find.byKey(const Key('askodoxEyeBarBox')), matching: find.byType(EditableText))).controller.text,
          'Ravi paid 200');
    });

    testWidgets('what was said and written shows on the page at once', (tester) async {
      opened = 0;
      await pump(tester, answer: const AskodoxPageAnswer('Done.', wrote: true));
      expect(opened, 1);
      await tester.enterText(find.byKey(const Key('askodoxEyeBarBox')), 'Ravi paid 200');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxEyeBarSend')));
      await tester.pumpAndSettle();
      expect(opened, 2, reason: 'the page read its records again');
      expect(find.text('Done.'), findsOneWidget);
    });

    testWidgets('a page chip opens its page on top; a question is answered on the phone', (tester) async {
      await pump(tester);
      await openTab(tester);
      await tester.tap(find.text('Bill history'));
      await tester.pumpAndSettle();
      expect(find.text('HISTORY'), findsOneWidget);
      expect(asked, isEmpty);
    });

    testWidgets('a 320 x 568 phone has it too: it takes no room', (tester) async {
      await pump(tester, size: const Size(320, 568));
      await openTab(tester);
      expect(chips, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
