import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/companion/companion_hub.dart';
import 'package:podx/features/guide/ask_everywhere.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/guide_help.dart';
import 'package:podx/features/guide/guide_pages.dart';
import 'package:podx/features/guide/guide_sheet.dart';
import 'package:podx/features/guide/guide_watch.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/guide/screen_help.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _spoken = <String>[];
final _asked = <String>[];
final _quiet = [
  askodoxGuideSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text)),
  askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text)),
  askodoxGuideAnswererProvider.overrideWithValue((q, screen, steps, guides, locale) async {
    _asked.add('$screen|$q|$locale');
    return 'Tap Add, type the name and the price.';
  }),
  askodoxGuidePageLineProvider.overrideWithValue((screen, steps, locale) async => 'line in $locale'),
];

/// Owner 2026-12-06 / 12-07: the chat's bottom bar (+, box with the eye, mic, send) on EVERY page; the eye watches only
/// the ASKODOX screen and speaks when something goes wrong; tap the eye = closed.
void main() {
  setUp(() {
    _spoken.clear();
    _asked.clear();
    // Owner 2026-12-14: a person who already answered "ASKODOX మీకు కొత్తా?" (the new-account question has its own test).
    SharedPreferences.setMockInitialValues({askodoxGuideHelpPrefsKey: '{"asked":true}'});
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

  test('the bar is on every page except Home and the private pages, and steps aside for the keyboard', () {
    expect(askodoxEyeBarShownOn('/pos/:id/items', '/pos/b1/items'), isTrue);
    expect(askodoxEyeBarShownOn('/money-home', '/money-home'), isTrue, reason: 'side pages get it too now');
    expect(askodoxEyeBarShownOn('/profile', '/profile'), isTrue);
    expect(askodoxEyeBarShownOn('/shopkeeper-talk', '/shopkeeper-talk'), isFalse, reason: 'a talk has its own box (owner 2026-12-27)');
    expect(askodoxEyeBarShownOn('/', '/'), isFalse, reason: 'Home is the chat itself');
    expect(askodoxEyeBarShownOn('/onboarding', '/onboarding'), isFalse);
    expect(askodoxEyeBarShownOn('/payment/x', '/payment/x'), isFalse);
    expect(askodoxEyeBarShownOn('/pos/:id/items', '/pos/b1/items', pageTyping: true), isFalse);
    expect(askodoxEyeBarShownOn('/pos/:id/items', '/pos/b1/items', guiding: true), isFalse);
    askodoxEyeBarOn = false;
    expect(askodoxEyeBarShownOn('/pos/:id/items', '/pos/b1/items'), isFalse);
  });

  test('the eye speaks plain lines in Telugu and English', () {
    const help = AskodoxScreenHelp('Make a bill', 'బిల్ వేయడం', ['Tap the items.'], ['ఐటమ్స్ నొక్కండి.']);
    expect(askodoxEyePageLine(help, true), 'ఇది బిల్ వేయడం పేజీ. ఐటమ్స్ నొక్కండి.');
    expect(askodoxEyePageLine(help, false), 'This is the Make a bill page. Tap the items.');
  });

  test('every page line reads right: no doubled "page", no old Buy / Sell side names (owner 2026-12-07 phone)', () {
    final oldSides = RegExp(r'కొను\s*/\s*అమ్ము|కొను లేదా అమ్ము|కొను (వైపు|పేజీ)|అమ్ము (వైపు|పేజీ)|Buy / Sell|Buyer side|Seller side');
    for (final entry in askodoxScreenHelp.entries) {
      for (final te in [true, false]) {
        final line = askodoxEyePageLine(entry.value, te);
        expect(line.contains('పేజీ పేజీ') || line.toLowerCase().contains('page page'), isFalse, reason: '${entry.key}: $line');
        final all = [entry.value.title(te), ...entry.value.steps(te)].join(' ');
        expect(oldSides.hasMatch(all), isFalse, reason: '${entry.key} still uses the old side names: $all');
      }
    }
    expect(askodoxEyePageLine(const AskodoxScreenHelp('Shop page', 'షాప్ పేజీ', ['x'], ['ఎ']), true), 'ఇది షాప్ పేజీ. ఎ');
    expect(askodoxEyeErrorLine('Price is missing.', false), contains('Price is missing.'));
    expect(askodoxEyeErrorLine('', true), startsWith('అది జరగలేదు'));
    final box = askodoxEyeBoxLine(label: 'Price', help: 'Selling price for one.', example: '40', te: false);
    expect(box, allOf(contains('"Price"'), contains('Selling price for one.'), contains('Example: 40'), contains('I will fill it')));
    expect(askodoxEyeSwitchLine(false, true), contains('మూశాను'));
  });

  Future<(ProviderContainer, GoRouter)> pumpApp(WidgetTester tester, {String at = '/pos/b1/items'}) async {
    final router = GoRouter(initialLocation: at, routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
      GoRoute(path: '/me/guide-help', builder: (_, __) => const Scaffold(body: Text('HELP MODES'))),
      GoRoute(
          path: '/pos/:id/items',
          builder: (_, __) => Scaffold(
                body: const Text('ITEMS'),
                bottomNavigationBar: FilledButton(onPressed: () {}, child: const Text('PAGE BUTTON')),
              )),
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
    await tester.pumpAndSettle();
    return (container, router);
  }

  testWidgets('asking on the bar answers on the same page; the page keeps its own button above the bar',
      (tester) async {
    final (container, _) = await pumpApp(tester);
    expect(find.byKey(const Key('askodoxEyeBar')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAskHere')), findsNothing, reason: 'the bar replaces the side button');
    final pageButton = tester.getRect(find.text('PAGE BUTTON'));
    final bar = tester.getRect(find.byKey(const Key('askodoxEyeBar')));
    expect(pageButton.bottom, lessThanOrEqualTo(bar.top), reason: 'the page button is never under the bar');

    await tester.enterText(find.byKey(const Key('askodoxEyeBarBox')), 'how do I add an item');
    await tester.pump(); // the round button turns from Talk to Send
    await tester.tap(find.byKey(const Key('askodoxEyeBarSend')));
    await tester.pumpAndSettle();
    // Owner 2026-12-09: the answer comes back in the small box above the bar -- no second chat room.
    expect(find.byKey(const Key('askodoxAskSheet')), findsNothing);
    expect(find.byKey(const Key('askodoxEyeLine')), findsOneWidget);
    expect(find.text('Tap Add, type the name and the price.'), findsOneWidget);
    expect(find.byKey(const Key('askodoxEyeLineAi')), findsOneWidget, reason: 'the round AI button');
    expect(_asked.single, contains('|how do I add an item|en'));
    expect(_spoken, ['Tap Add, type the name and the price.']);
    expect(find.text('ITEMS'), findsOneWidget);
    expect(container.read(askodoxChatRequestProvider), isNull);
  });

  testWidgets('"open my bill page" on the bar opens it; a question gets an Open button (owner 2026-12-16)', (tester) async {
    for (final open in [true, false]) {
      final router = GoRouter(initialLocation: '/mode', routes: [
        GoRoute(path: '/mode', builder: (_, __) => const Scaffold(body: Text('MY BUSINESS'))),
        GoRoute(path: '/me/business/:id/bill', builder: (_, __) => const Scaffold(body: Text('BILL PAGE'))),
      ]);
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          askodoxGuideSpeakerProvider.overrideWithValue((text, language) async {}),
          askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async {}),
          askodoxGuidePageLineProvider.overrideWithValue((screen, steps, locale) async => ''),
          askodoxGuidePagesProvider.overrideWithValue((path) async =>
              const [AskodoxGuidePage('s.bill', 'Make a bill', 'బిల్లు చేయి', '/me/business/b1/bill')]),
          askodoxGuideAnswererProvider.overrideWith((ref) => (q, screen, steps, guides, locale) async {
                ref.read(askodoxGuidePagePickProvider)
                  ..key = 's.bill'
                  ..open = open;
                return 'Make a bill is here.';
              }),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => AskodoxAskLayer(router: router, child: child!),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('askodoxEyeBarBox')), 'open my bill page');
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxEyeBarSend')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      if (!open) {
        expect(find.text('BILL PAGE'), findsNothing, reason: 'a question never jumps');
        await tester.tap(find.byKey(const Key('askodoxEyeOpenPage')));
        await tester.pumpAndSettle();
      }
      expect(find.text('BILL PAGE'), findsOneWidget);
      router.dispose();
    }
  });

  test('the shop in front is known from its page', () {
    expect(askodoxShopOfPath('/pos/b1/items'), 'b1');
    expect(askodoxShopOfPath('/me/business/b2/bill'), 'b2');
    expect(askodoxShopOfPath('/mode'), '');
    expect(askodoxAlreadyOn('/pos/b1/sale', '/pos/b1/sale'), isTrue);
  });

  testWidgets('the eye closes and opens with one tap and says so', (tester) async {
    final (container, _) = await pumpApp(tester);
    expect(container.read(askodoxEyeOnProvider), isTrue, reason: 'open by default');
    expect(find.byIcon(Icons.visibility_rounded), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxEyeBarEye')));
    await tester.pump();
    expect(container.read(askodoxEyeOnProvider), isFalse);
    expect(find.byIcon(Icons.visibility_off_rounded), findsOneWidget);
    expect(find.byKey(const Key('askodoxEyeLine')), findsOneWidget);
    expect(find.textContaining('Eye closed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxEyeLineClose')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxEyeLine')), findsNothing);
    expect((await SharedPreferences.getInstance()).getBool(askodoxEyeOnPrefsKey), isFalse);
  });

  testWidgets('+ takes a photo into the chat; Home has no second bar', (tester) async {
    final (container, _) = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('askodoxEyeBarPlus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxEyeBarPlus-photos')));
    await tester.pumpAndSettle();
    expect(container.read(askodoxChatRequestProvider)?.hubAction, AskodoxHubAction.photos);
    expect(find.text('HOME'), findsOneWidget);
    expect(find.byKey(const Key('askodoxEyeBar')), findsNothing);
  });

  testWidgets('with the eye open the page is explained once, and a refused action is said at once', (tester) async {
    askodoxEyeWatchOn = true;
    await pumpApp(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final help = askodoxScreenHelpFor('/pos/:id/items')!;
    // Owner 2026-12-09: first ONE question; the page is explained only on yes.
    expect(_spoken, ['Shall I explain this page?']);
    await tester.tap(find.byKey(const Key('askodoxEyeExplainYes')));
    await tester.pump();
    expect(_spoken, ['Shall I explain this page?', askodoxEyePageLine(help, false)]);
    expect((await SharedPreferences.getInstance()).getStringList(askodoxEyeSeenPrefsKey), ['/pos/:id/items']);

    AskodoxGuideNudges.instance.reportError('Price is missing.');
    await tester.pump();
    await tester.pump();
    expect(_spoken.last, askodoxEyeErrorLine('Price is missing.', false));
    expect(find.byKey(const Key('askodoxEyeLine')), findsOneWidget);
    await tester.pump(askodoxEyeLineStays);
    await tester.pump();
    expect(find.byKey(const Key('askodoxEyeLine')), findsNothing);
  });

  testWidgets('a new account is asked once "are you new?"; no = the eye closes and it counts as answered',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    askodoxEyeWatchOn = true;
    final (container, _) = await pumpApp(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxGuideNewYes')), findsOneWidget);
    expect(find.textContaining(askodoxGuideNewQuestion(false)), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxGuideNewNo')));
    await tester.pumpAndSettle();
    expect(container.read(askodoxEyeOnProvider), isFalse);
    expect(container.read(askodoxGuideHelpProvider).asked, isTrue);
  });

  // Owner 2026-12-20: the three answers are అవును / సరిచెయ్యి / కాదు (no ఆపు); సరిచెయ్యి opens help modes to choose.
  testWidgets('"are you new?" has అవును / సరిచెయ్యి / కాదు; సరిచెయ్యి opens help modes, asked again later',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    askodoxEyeWatchOn = true;
    final (container, _) = await pumpApp(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxGuideNewLater')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxGuideNewEdit')));
    await tester.pumpAndSettle();
    expect(find.text('HELP MODES'), findsOneWidget);
    expect(container.read(askodoxGuideHelpProvider).asked, isFalse, reason: 'not answered: asked again tomorrow');
    expect(container.read(askodoxGuideHelpProvider).askLaterUntil, greaterThan(0));
  });

  // Owner 2026-12-16: "I press X, I press Stop, and the voice still goes on to the end."
  // (సరిచెయ్యి opens another page, so its own test above checks it.)
  for (final key in ['askodoxEyeLineClose', 'askodoxGuideNewNo']) {
    testWidgets('$key silences the voice at once, and audio still on its way never plays', (tester) async {
      SharedPreferences.setMockInitialValues({});
      askodoxEyeWatchOn = true;
      var stops = 0;
      const device = MethodChannel('com.askodox.app/device');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'stopSpeaking') stops++;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await pumpApp(tester);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(_spoken, isNotEmpty);
      final turn = askodoxGuideSpeechTurn;
      stops = 0;
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
      expect(stops, 1);
      expect(askodoxGuideSpeechTurn, greaterThan(turn), reason: 'a line whose turn is old never plays');
      if (key != 'askodoxGuideNewNo') expect(find.byKey(const Key('askodoxEyeLine')), findsNothing);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('first visit: one question; no = nothing more, and no chat room ever opens by itself; AI explains',
      (tester) async {
    askodoxEyeWatchOn = true;
    await pumpApp(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('Shall I explain this page?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxEyeExplainNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxEyeLine')), findsNothing);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAskSheet')), findsNothing, reason: 'the room never opens by itself');
    expect(_spoken, ['Shall I explain this page?']);

    // Any later question on the bar: the answer + the round AI button in the small box; AI = what this page is.
    await tester.enterText(find.byKey(const Key('askodoxEyeBarBox')), 'how do I add an item');
    await tester.pump(); // the round button turns from Talk to Send
    await tester.tap(find.byKey(const Key('askodoxEyeBarSend')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxEyeLineAi')));
    await tester.pumpAndSettle();
    expect(_spoken.last, askodoxEyePageLine(askodoxScreenHelpFor('/pos/:id/items')!, false));
    expect(find.byKey(const Key('askodoxAskSheet')), findsNothing);
  });

  testWidgets('a closed eye says nothing by itself', (tester) async {
    askodoxEyeWatchOn = true;
    SharedPreferences.setMockInitialValues({askodoxEyeOnPrefsKey: false});
    await pumpApp(tester);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    AskodoxGuideNudges.instance.reportError('Price is missing.');
    await tester.pump();
    await tester.pump();
    expect(_spoken, isEmpty);
    AskodoxGuideNudges.instance.clear();
  });
}
