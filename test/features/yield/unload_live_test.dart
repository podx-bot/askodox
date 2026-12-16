import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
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
}
