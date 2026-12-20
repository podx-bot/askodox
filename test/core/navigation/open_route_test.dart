// Demo-world phone sweep 2026-12-20: a red "A GlobalKey was used multiple times inside one widget's child list
// ... [root] ... HeroControllerScope" box. A launch / notification route that lands in the bottom-bar shell was
// PUSHED on top of an inner page, which gives the root Navigator two shell pages with the same page key.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/navigation/open_route.dart';

GoRouter _router() => GoRouter(
      initialLocation: '/',
      // like the app's own redirect: a page not shown now goes Home
      redirect: (context, state) => state.uri.path == '/hidden' ? '/' : null,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, shell) => Scaffold(body: shell),
          branches: [
            StatefulShellBranch(routes: [GoRoute(path: '/', builder: (context, state) => const Text('home'))]),
            StatefulShellBranch(routes: [GoRoute(path: '/updates', builder: (context, state) => const Text('updates'))]),
          ],
        ),
        GoRoute(path: '/inner', builder: (context, state) => const Text('inner')),
        GoRoute(path: '/alerts', redirect: (context, state) => '/updates'),
      ],
    );

Future<GoRouter> _pump(WidgetTester tester) async {
  final router = _router();
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('bottom-bar pages (also after a redirect) are told apart from inner pages', (tester) async {
    final router = await _pump(tester);
    final context = router.routerDelegate.navigatorKey.currentContext!;
    expect(askodoxLandsInShell(router, context, '/'), isTrue);
    expect(askodoxLandsInShell(router, context, '/updates'), isTrue);
    expect(askodoxLandsInShell(router, context, '/updates?x=1'), isTrue);
    expect(askodoxLandsInShell(router, context, '/hidden'), isTrue);
    expect(askodoxLandsInShell(router, context, '/alerts'), isTrue);
    expect(askodoxLandsInShell(router, context, '/inner'), isFalse);
    expect(askodoxLandsInShell(router, context, '/no-such-page'), isFalse);
  });

  testWidgets('a plain push of a shell page over an inner page duplicates the shell page key (the cause)',
      (tester) async {
    final router = await _pump(tester);
    unawaited(router.push('/inner'));
    await tester.pumpAndSettle();
    unawaited(router.push('/updates'));
    final shells = router.routerDelegate.currentConfiguration.matches.whereType<ShellRouteMatch>().toList();
    expect(shells, hasLength(2));
    expect(shells.first.pageKey, shells.last.pageKey);
    // Leave a clean stack (building the duplicate is what shows the red box).
    router.go('/');
    await tester.pumpAndSettle();
  });

  testWidgets('a launch route to a bottom-bar page over an inner page opens with one shell and no error',
      (tester) async {
    final router = await _pump(tester);
    for (final (route, lands) in [('/updates', '/updates'), ('/hidden', '/'), ('/alerts', '/updates')]) {
      unawaited(router.push('/inner'));
      await tester.pumpAndSettle();
      askodoxOpenRoute(router.routerDelegate.navigatorKey.currentContext!, route);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: route);
      expect(router.routerDelegate.currentConfiguration.matches.whereType<ShellRouteMatch>(), hasLength(1),
          reason: route);
      expect(router.routerDelegate.currentConfiguration.uri.path, lands);
    }
  });

  testWidgets('a launch route to an inner page is still pushed (back returns)', (tester) async {
    final router = await _pump(tester);
    askodoxOpenRoute(router.routerDelegate.navigatorKey.currentContext!, '/inner');
    await tester.pumpAndSettle();
    expect(find.text('inner'), findsOneWidget);
    expect(router.canPop(), isTrue);
  });
}
