import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/ask_everywhere.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/guide/guide_help.dart';
import 'package:podx/features/guide/guide_help_screen.dart';
import 'package:podx/features/guide/guide_sheet.dart';
import 'package:podx/features/guide/guide_watch.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-25: "take the eye off every page, I see no big use". His app has no eye button and says nothing by
/// itself on a page; the bar still answers what is asked, and a place box keeps its map.
void main() {
  final spoken = <String>[];

  setUp(() {
    spoken.clear();
    // The eye was left OPEN on this phone, and the new-account question was never answered.
    SharedPreferences.setMockInitialValues({askodoxEyeOnPrefsKey: true, askodoxGuideHelpPrefsKey: '{}'});
    askodoxApplyOwnerUi();
    askodoxPageBrainOn = false; // the older page help; the one brain: page_brain_test.dart
    askodoxPageFeedbackOn = false;
    askodoxEyeWatchOn = true;
  });
  tearDown(() {
    askodoxPageMicsOn = true;
    askodoxGuideSwitchOn = true;
    askodoxAskEverywhereOn = false;
    askodoxEyeBarOn = false;
    askodoxEyeWatchOn = false;
    askodoxEyeShown = true;
  });

  Future<ProviderContainer> pump(WidgetTester tester, Widget page) async {
    final router = GoRouter(initialLocation: '/pos/b1/items', routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
      GoRoute(path: '/pos/:id/items', builder: (_, __) => Scaffold(body: page)),
    ]);
    late ProviderContainer container;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxGuideSpeakerProvider.overrideWithValue((text, language) async => spoken.add(text)),
        askodoxAnswerSpeakerProvider.overrideWithValue((text, language) async => spoken.add(text)),
        askodoxGuideAnswererProvider.overrideWithValue((q, screen, steps, guides, locale) async => 'Tap Add.'),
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

  testWidgets('no eye in the bar, nothing said by itself, and asking still works', (tester) async {
    final container = await pump(tester, const Text('ITEMS'));
    expect(find.byKey(const Key('askodoxEyeBar')), findsOneWidget);
    expect(find.byKey(const Key('askodoxEyeBarEye')), findsNothing);
    expect(find.byIcon(Icons.visibility_rounded), findsNothing);
    expect(find.byIcon(Icons.photo_camera_rounded), findsNothing, reason: 'nothing else takes its place');
    expect(container.read(askodoxEyeOnProvider), isFalse, reason: 'an eye left open on this phone does not come back');

    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const Key('askodoxEyeLine')), findsNothing, reason: 'no question about the page');
    AskodoxGuideNudges.instance.reportError('Price is missing.', 'ధర లేదు.');
    AskodoxGuideNudges.instance.reportError('Price is missing.', 'ధర లేదు.');
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('askodoxEyeLine')), findsNothing);
    expect(spoken, isEmpty);

    await tester.enterText(find.byKey(const Key('askodoxEyeBarBox')), 'how do I add an item');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxEyeBarSend')));
    await tester.pumpAndSettle();
    expect(find.text('Tap Add.'), findsOneWidget);
    expect(spoken, ['Tap Add.']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a place box keeps its map buttons, unspoken; any other box gets nothing', (tester) async {
    await pump(
        tester,
        const Column(children: [
          TextField(key: Key('name'), decoration: InputDecoration(labelText: 'Item name')),
          TextField(key: Key('place'), decoration: InputDecoration(labelText: 'Address')),
        ]));
    await tester.tap(find.byKey(const Key('name')));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byKey(const Key('askodoxEyeLine')), findsNothing);
    await tester.tap(find.byKey(const Key('place')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byKey(const Key('askodoxEyePlaceMap')), findsOneWidget);
    expect(spoken, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the help page has no eye switch or modes; practice, tour and voice stay', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: AskodoxGuideHelpScreen())));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxGuideHelpSwitch')), findsNothing);
    expect(find.byKey(const Key('askodoxGuideHelpKind-boxes')), findsNothing);
    expect(find.byKey(const Key('askodoxGuideHelpTour')), findsOneWidget);
    expect(find.byKey(const Key('askodoxHelpVoice')), findsOneWidget);
    expect(find.byKey(const Key('askodoxHelpPractice')), findsOneWidget);
  });
}
