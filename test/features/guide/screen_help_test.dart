import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/features/guide/screen_help.dart';
import 'package:podx/features/guide/guide_sheet.dart';
import 'package:podx/features/guide/guide_watch.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/guide/screen_help_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Every screen route (not a redirect) and its full path pattern.
List<String> _screenPaths(List<RouteBase> routes, [String parent = '']) {
  final out = <String>[];
  for (final r in routes) {
    if (r is GoRoute) {
      final full = r.path.startsWith('/') ? r.path : '${parent == '/' ? '' : parent}/${r.path}';
      final isScreen = r.builder != null || r.pageBuilder != null;
      if (isScreen) out.add(full);
      out.addAll(_screenPaths(r.routes, full));
    } else if (r is ShellRouteBase) {
      out.addAll(_screenPaths(r.routes, parent));
    }
  }
  return out;
}

final _spoken = <String>[];
final _asked = <String>[];
final _quiet = [
  askodoxGuideSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text)),
  askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async => _spoken.add(text)),
  askodoxGuideAnswererProvider.overrideWithValue((q, screen, steps, guides, locale) async {
    _asked.add('$screen|$q');
    return 'Open Profile, tap My videos, then Upload for review.';
  }),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    _spoken.clear();
    _asked.clear();
    askodoxGuideVoiceOn = true;
  });

  test('EVERY screen has a guide entry (en + te steps) or a stated reason', () {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    final paths = _screenPaths(router.configuration.routes).toSet();
    expect(paths.length, greaterThan(askodoxPhase2 ? 60 : 40), reason: 'the walk found the app routes');
    final missing = [
      for (final p in paths)
        if (askodoxScreenHelpFor(p) == null && !askodoxScreenHelpIsExempt(p)) p,
    ];
    expect(missing, isEmpty, reason: 'add these to askodoxScreenHelp (or askodoxScreenHelpExempt with a reason)');
    for (final entry in askodoxScreenHelp.entries) {
      final h = entry.value;
      expect(h.stepsEn, isNotEmpty, reason: entry.key);
      expect(h.stepsTe.length, h.stepsEn.length, reason: '${entry.key}: Telugu steps match English');
      expect(h.titleTe.trim(), isNotEmpty, reason: entry.key);
    }
    // Phase 2 screens are left out of a Phase 1 build; their help waits for them.
    final stale = [
      for (final k in askodoxScreenHelp.keys)
        if (!paths.contains(k) && (askodoxPhase2 || askodoxRouteShownNow(k))) k,
    ];
    expect(stale, isEmpty, reason: 'help for routes that no longer exist');
  });

  testWidgets('one press of the guide button explains the screen; exempt screens show none', (tester) async {
    final router = GoRouter(initialLocation: '/pos/b1/items', routes: [
      GoRoute(path: '/pos/:id/items', builder: (_, __) => const Scaffold(body: Text('ITEMS'))),
      GoRoute(path: '/onboarding', builder: (_, __) => const Scaffold(body: Text('SIGN UP'))),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: _quiet,
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => AskodoxScreenHelpLayer(router: router, child: child!),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxScreenHelpButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxScreenHelpSheet')), findsOneWidget);
    expect(find.text('Stock & barcodes'), findsOneWidget);
    expect(find.textContaining('POS / Online / Both'), findsOneWidget);
    await tester.ensureVisible(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    router.go('/onboarding');
    await tester.pumpAndSettle();
    expect(find.text('SIGN UP'), findsOneWidget);
    expect(find.byKey(const Key('askodoxScreenHelpButton')), findsNothing);
  });

  testWidgets('right after sign-up, Home opens the welcome guide once', (tester) async {
    AskodoxStartupHint.justOnboarded = true;
    addTearDown(() => AskodoxStartupHint.justOnboarded = false);
    final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME')))]);
    await tester.pumpWidget(ProviderScope(
      overrides: _quiet,
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => AskodoxScreenHelpLayer(router: router, child: child!),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxWelcomeGuide')), findsOneWidget);
    expect(find.textContaining('Examples:'), findsOneWidget);
    expect(AskodoxStartupHint.justOnboarded, isFalse);
    await tester.ensureVisible(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxWelcomeGuide')), findsNothing);
  });

  group('the guide watches', () {
    tearDown(AskodoxGuideNudges.instance.clear);

    Future<GoRouter> pumpForm(WidgetTester tester) async {
      final router = GoRouter(initialLocation: '/pos/b1/items', routes: [
        GoRoute(
            path: '/pos/:id/items',
            builder: (_, __) => const Scaffold(
                  body: Column(children: [
                    AskodoxFieldGuideInfo(
                      titleEn: 'HSN code',
                      titleTe: 'HSN కోడ్',
                      en: 'The tax code printed on your purchase bill.',
                      te: 'కొనుగోలు బిల్లుపై ఉండే పన్ను కోడ్.',
                      exampleEn: '1006',
                      child: TextField(key: Key('hsn'), decoration: InputDecoration(labelText: 'HSN code')),
                    ),
                  ]),
                )),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: _quiet,
        child: MaterialApp.router(
          routerConfig: router,
          builder: (context, child) => AskodoxScreenHelpLayer(router: router, child: child!),
        ),
      ));
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets('an empty box left for 5 s gets "need help?"; Yes explains the field, No stays quiet', (tester) async {
      await pumpForm(tester);
      await tester.tap(find.byKey(const Key('hsn')));
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(const Key('askodoxGuideNudge')), findsNothing, reason: 'not before the pause');
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.byKey(const Key('askodoxGuideNudge')), findsOneWidget);
      expect(find.byKey(const Key('askodoxScreenHelpButton')), findsNothing, reason: 'the tab turns into the question');
      await tester.tap(find.byKey(const Key('askodoxGuideNudgeYes')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxGuideNudgeSheet')), findsOneWidget);
      expect(find.text('The tax code printed on your purchase bill.'), findsOneWidget);
      expect(find.textContaining('1006'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxGuideNudge')), findsNothing);
    });

    testWidgets('Yes answers IN PLACE (no popup over the page) and never repeats an example the box shows',
        (tester) async {
      expect(askodoxExampleAlreadyShown('1006', 'e.g. 1006'), isTrue);
      expect(askodoxExampleAlreadyShown('Lakshmi Devi', 'ఉదా: Lakshmi Devi'), isTrue);
      expect(askodoxExampleAlreadyShown('1006', ''), isFalse);
      expect(askodoxExampleAlreadyShown('1006', 'e.g. 2203'), isFalse);
      await pumpForm(tester);
      await tester.tap(find.byKey(const Key('hsn')));
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxGuideNudgeYes')));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing, reason: 'the answer grows in the guide bubble, not a popup');
      expect(find.byKey(const Key('askodoxGuideNudgeSheet')), findsOneWidget);
      expect(find.byKey(const Key('hsn')).hitTestable(), findsOneWidget, reason: 'the page stays usable');
    });

    testWidgets('typing in time means no question; No is remembered for that box', (tester) async {
      await pumpForm(tester);
      await tester.enterText(find.byKey(const Key('hsn')), '1006');
      await tester.pump(const Duration(seconds: 6));
      expect(find.byKey(const Key('askodoxGuideNudge')), findsNothing);
      await tester.enterText(find.byKey(const Key('hsn')), '');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.tap(find.byKey(const Key('hsn')));
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(find.byKey(const Key('askodoxGuideNudge')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxGuideNudgeNo')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('askodoxGuideNudge')), findsNothing);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.tap(find.byKey(const Key('hsn')));
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(find.byKey(const Key('askodoxGuideNudge')), findsNothing, reason: 'declined for this box on this page');
    });

    testWidgets('a refused action asks "need help?" with the reason', (tester) async {
      await pumpForm(tester);
      AskodoxGuideNudges.instance.reportError('GST rate must be 0, 5, 12, 18 or 28.');
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('did not go through'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxGuideNudgeYes')));
      await tester.pumpAndSettle();
      expect(find.textContaining('GST rate must be'), findsOneWidget);
      expect(find.byKey(const Key('askodoxGuideNudgeExplain')), findsOneWidget, reason: 'the page has a guide entry');
      await tester.tap(find.byKey(const Key('askodoxGuideNudgeExplain')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxScreenHelpSheet')), findsOneWidget);
    });
  });

  testWidgets('each screen gets ITS OWN guide, read aloud; the guide answers questions', (tester) async {
    final router = GoRouter(initialLocation: '/profile', routes: [
      GoRoute(path: '/profile', builder: (_, __) => const Scaffold(body: Text('PROFILE'))),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: _quiet,
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => AskodoxScreenHelpLayer(router: router, child: child!),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxScreenHelpButton')));
    await tester.pumpAndSettle();
    expect(_spoken.single, startsWith('Tools'), reason: 'the guide reads the screen help aloud');
    expect(find.textContaining('Complete my profile'), findsOneWidget, reason: "the profile screen's own walkthrough");
    expect(find.textContaining('Upload a video'), findsNothing, reason: 'never the video guide on another screen');
    await tester.enterText(find.byKey(const Key('askodoxGuideAskField')), 'how do I upload a video?');
    await tester.pump(); // the round button turns from Talk to Send
    await tester.tap(find.byKey(const Key('askodoxGuideAskGo')));
    await tester.pumpAndSettle();
    expect(_asked.single, 'Tools|how do I upload a video?');
    expect(find.byKey(const Key('askodoxGuideAnswer')), findsOneWidget);
    // Uploading own videos is a Phase 2 screen: a Phase 1 build answers but offers no walkthrough to it.
    expect(find.byKey(const ValueKey('askodoxGuideAnswerFlow-upload_video')),
        askodoxPhase2 ? findsOneWidget : findsNothing);
    expect(_spoken.last, contains('Upload for review'), reason: 'the answer is spoken too');
    await tester.tap(find.byKey(const Key('askodoxGuideSpeak')));
    await tester.pump();
    await tester.ensureVisible(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  });

  test('a flow belongs to the screen it ends on', () {
    expect(askodoxFlowsOwnedBy('/profile').map((f) => f.id), isNot(contains('upload_video')));
    expect(askodoxFlowsOwnedBy('/videos/native').map((f) => f.id), contains('upload_video'));
  });
}
