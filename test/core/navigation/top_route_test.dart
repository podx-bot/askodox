import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/navigation/top_route.dart';
import 'package:podx/features/guide/screen_help.dart';

/// Owner 2026-12-08 phone: on the menu page (opened with push from My Business) the eye explained "నేను / నా బిజినెస్".
/// go_router's fullPath / uri skip pushed pages; the eye must read the page really on screen.
void main() {
  testWidgets('a pushed page is the page in front, inside a shell too', (tester) async {
    final router = GoRouter(initialLocation: '/mode', routes: [
      ShellRoute(
        builder: (_, __, child) => Scaffold(body: child),
        routes: [GoRoute(path: '/mode', builder: (_, __) => const Text('SIDE'))],
      ),
      GoRoute(path: '/desk/:id/menu', builder: (_, __) => const Text('MENU')),
    ]);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(askodoxTopRoute(router), ('/mode', '/mode'));

    router.push('/desk/b1/menu');
    await tester.pumpAndSettle();
    expect(find.text('MENU'), findsOneWidget);
    expect(router.routerDelegate.currentConfiguration.fullPath, '/mode', reason: 'go_router itself skips the push');
    expect(askodoxTopRoute(router), ('/desk/:id/menu', '/desk/b1/menu'));
    expect(askodoxEyeHelpFor('/desk/:id/menu')?.title(true), 'మెనూ');

    router.pop();
    await tester.pumpAndSettle();
    expect(askodoxTopRoute(router), ('/mode', '/mode'));
    expect(askodoxTopRoute(null), ('', ''));
  });
}
