import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/features/yield/clip_watch.dart';
import 'package:podx/features/yield/unload_live.dart';
import 'package:podx/features/yield/yield_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-16: unloading with the person's own phone (no camera in a test: the counting works all the same).
void main() {
  test('the trips add up; the pad keeps a count whole and a weight with three places', () {
    final t = askodoxUnloadTotal(const [AskodoxUnloadTrip(10, 20500), AskodoxUnloadTrip(12, 24000)]);
    expect((t.trips, t.count, t.grams), (2, 22, 44500));
    expect(askodoxUnloadKey('1', '.', weight: false), '1');
    expect(askodoxUnloadKey('20', '.', weight: true), '20.');
    expect(askodoxUnloadKey('20.125', '1', weight: true), '20.125');
    expect(askodoxUnloadKey('20', 'del', weight: true), '2');
  });

  testWidgets('count, weight, add; the count stays for the next crate; the rate makes today\'s lot', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, __) => const AskodoxUnloadLiveScreen(businessId: 'b1', item: 'chicken')),
          GoRoute(path: '/pos/b1/yield', builder: (_, __) => const Text('YIELD')),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxUnloadNoCamera')), findsOneWidget);
    Future<void> keys(String digits) async {
      for (final d in digits.split('')) {
        await tester.tap(find.byKey(Key('askodoxPadKey-$d')));
        await tester.pump();
      }
    }

    Future<void> tap(String key) async {
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await keys('10');
    await tap('askodoxUnloadAdd'); // on to the weight
    await keys('20.5');
    await tap('askodoxUnloadAdd');
    await keys('21');
    await tap('askodoxUnloadAdd');
    expect(tester.widget<Text>(find.byKey(const Key('askodoxUnloadTotal'))).data, '2 trips · 20 · 41.5 kg');
    await tap('askodoxUnloadDone');
    await keys('120');
    await tap('askodoxUnloadSaveLot');
    expect(find.text('YIELD'), findsOneWidget);
    final lot = container.read(askodoxYieldProvider).book('b1').batches.single;
    expect((lot.count, lot.liveGrams, lot.ratePaise), (20, 41500, 12000));
    expect(tester.takeException(), isNull);
  });

  testWidgets('any video from camera eyes: no weight pad; ASKODOX says what it is; only "unload" opens the pad',
      (tester) async {
    // Owner 2026-12-20: his meat-shop counter video landed on the trip / weight pad.
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => AskodoxUnloadLiveScreen.debugRecord = null);
    AskodoxUnloadLiveScreen.debugRecord = AskodoxClipRecord(
        clip: 'askodox-clip-20261220-134400.mp4',
        at: DateTime(2026, 12, 20, 13, 44),
        seconds: 22,
        movingSeconds: 22,
        peopleMost: 3,
        ai: true,
        ins: 0,
        outs: 0,
        lineFound: false,
        events: const []);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, __) => const AskodoxUnloadLiveScreen(businessId: 'b1', look: true)),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('askodoxUnloadTitle'))).data, 'My phone camera · live');
    expect(find.byKey(const Key('askodoxUnloadAdd')), findsNothing);
    expect(find.byKey(const Key('askodoxUnloadCount')), findsNothing);
    expect(find.byKey(const Key('askodoxUnloadDone')), findsNothing);
    // after a video nothing is asked by itself (owner 2026-12-28); his tap tells what happened
    expect(find.byKey(const Key('askodoxClipKind')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxClipLookAsk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxUnloadSeen')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxClipKindLine'))).data, contains('Counter / selling'));
    expect(find.text('Stop'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('askodoxClipKindEdit')));
    await tester.tap(find.byKey(const Key('askodoxClipKindEdit')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxClipKind-unload')));
    await tester.tap(find.byKey(const ValueKey('askodoxClipKind-unload')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxClipKind')), findsNothing);
    expect(find.byKey(const Key('askodoxUnloadAdd')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxUnloadTitle'))).data, 'Unloading · live');
    final kept = askodoxClipList((await SharedPreferences.getInstance()).getString(askodoxClipPrefs('b1')));
    expect(kept.single.kind, 'unload');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guess said yes to is kept; కాదు just closes the question', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => AskodoxUnloadLiveScreen.debugRecord = null);
    AskodoxUnloadLiveScreen.debugRecord = AskodoxClipRecord(
        clip: 'c.mp4', at: DateTime(2026, 12, 20), seconds: 22, movingSeconds: 22, peopleMost: 3, ai: true,
        ins: 0, outs: 0, lineFound: false, events: const []);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, __) => const AskodoxUnloadLiveScreen(businessId: 'b1', look: true)),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxClipLookAsk')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxClipKindNo')));
    await tester.tap(find.byKey(const Key('askodoxClipKindNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxClipKind')), findsNothing);
    expect(find.byKey(const Key('askodoxUnloadAdd')), findsNothing);
  });
}
