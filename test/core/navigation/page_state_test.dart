import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/navigation/page_state.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

/// Owner phone 2026-12-27 ("the app hangs"): "Show my shop on the map" on Home stopped the whole app. The map is opened
/// by hand from inside a tab; its top bar asked go_router for its address, and go_router looked for it for ever.
void main() {
  // A loop here cannot be stopped by a test's time limit, so this one says it in words first.
  test('GoRouterState.of is called in ONE place only: askodoxPageState', () {
    final own = RegExp(r'GoRouterState\s*\.\s*of\s*\(');
    final found = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart') && own.hasMatch(f.readAsStringSync())) f.path
    ];
    expect(found, ['lib/core/navigation/page_state.dart'], reason: 'use askodoxPageState(context): a page opened by hand from a tab hangs the app');
    expect(File(found.single).readAsStringSync(), allOf(contains('is! Page<Object?>'), contains('!route.isActive')));
  });

  testWidgets('a page opened by hand from inside a tab opens, with its logo, and has no address', (tester) async {
    askodoxBrandInTopBarsOn = true;
    addTearDown(() => askodoxBrandInTopBarsOn = false);
    final seen = <String, String?>{};
    Widget page(String name, {VoidCallback? Function(BuildContext)? go}) => Builder(builder: (context) {
          seen[name] = askodoxPageState(context)?.uri.toString();
          return Scaffold(
              appBar: AskodoxAppBar(title: Text(name)),
              body: go == null ? const SizedBox() : TextButton(onPressed: go(context), child: Text('open from $name')));
        });
    VoidCallback byHand(BuildContext context) =>
        () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page('map')));
    final router = GoRouter(initialLocation: '/?a=1', routes: [
      StatefulShellRoute.indexedStack(builder: (context, state, shell) {
        seen['shell'] = askodoxPageState(context)?.uri.path;
        return shell;
      }, branches: [
        StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, __) => page('home', go: byHand))]),
      ]),
      GoRoute(path: '/other', builder: (_, __) => page('other', go: byHand)),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.text('open from home'));
    await tester.pumpAndSettle();
    expect(find.text('map'), findsOneWidget);
    expect(find.byKey(const Key('askodoxBarLogo')), findsOneWidget);
    expect(seen, containsPair('home', '/?a=1'));
    expect(seen, containsPair('map', null));

    router.go('/other');
    await tester.pumpAndSettle();
    await tester.tap(find.text('open from other'));
    await tester.pumpAndSettle();
    expect(find.text('map'), findsOneWidget);
    expect(seen, containsPair('other', '/other'));
    expect(seen, containsPair('map', null));
  });

  testWidgets('a tab page whose bar is first drawn while the page goes away does not hang either', (tester) async {
    final ready = ValueNotifier(false);
    addTearDown(ready.dispose);
    final router = GoRouter(routes: [
      StatefulShellRoute.indexedStack(builder: (_, __, shell) => shell, branches: [
        StatefulShellBranch(routes: [GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('home')))]),
        StatefulShellBranch(routes: [
          GoRoute(
              path: '/late',
              builder: (_, __) => ValueListenableBuilder<bool>(
                  valueListenable: ready,
                  builder: (context, on, _) =>
                      Scaffold(appBar: on ? AskodoxAppBar(title: Text('late ${askodoxPageState(context)?.uri}')) : null, body: const Text('late page')))),
        ]),
      ]),
    ]);
    addTearDown(router.dispose);
    askodoxBrandInTopBarsOn = true;
    addTearDown(() => askodoxBrandInTopBarsOn = false);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    unawaited(router.push('/late'));
    await tester.pumpAndSettle();
    router.pop();
    await tester.pump(const Duration(milliseconds: 50));
    ready.value = true;
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('late null'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
  });
}
