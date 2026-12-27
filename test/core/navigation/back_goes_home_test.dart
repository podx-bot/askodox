import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/navigation/back_goes_home.dart';

void main() {
  test('only Home and sign-in close the app on back', () {
    expect(askodoxBackClosesApp('/'), isTrue);
    expect(askodoxBackClosesApp('/onboarding'), isTrue);
    expect(askodoxBackClosesApp('/auth/session-expired'), isTrue);
    expect(askodoxBackClosesApp('/profile'), isFalse);
    expect(askodoxBackClosesApp('/calls'), isFalse);
    expect(askodoxBackClosesApp('/pos/abc/sale'), isFalse);
  });

  test('the phone hands Back to the app everywhere but an empty Home', () {
    expect(askodoxAppHandlesBack('/', canPop: false), isFalse);
    expect(askodoxAppHandlesBack('/', canPop: true), isTrue, reason: 'a sheet over Home closes first');
    for (final path in ['/profile', '/me/setup', '/updates', '/pos/a/sale', '/me/bills']) {
      expect(askodoxAppHandlesBack(path, canPop: false), isTrue, reason: path);
    }
  });

  testWidgets('Back in an open chat: the page it came from, then the chat closes, then the app may', (tester) async {
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const Text('home')),
      GoRoute(path: '/me/setup', builder: (_, __) => const Text('settings')),
    ]);
    addTearDown(router.dispose);
    addTearDown(() => AskodoxBackGoesHome.homeChat.value = null);
    final back = AskodoxBackGoesHome.of(router);
    await tester.pumpWidget(MaterialApp.router(
      routeInformationProvider: router.routeInformationProvider,
      routeInformationParser: router.routeInformationParser,
      routerDelegate: router.routerDelegate,
      backButtonDispatcher: back,
      onNavigationNotification: back.navigation,
    ));
    await tester.pumpAndSettle();
    unawaited(router.push('/me/setup'));
    await tester.pumpAndSettle();
    var closed = 0;
    back.leavingForChat();
    router.go('/');
    AskodoxBackGoesHome.homeChat.value = () {
      closed++;
      AskodoxBackGoesHome.homeChat.value = null;
    };
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('settings'), findsOneWidget);
    expect(closed, 0);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(closed, 1, reason: 'the chat closes first');
  });

  testWidgets('a page opened with nothing under it: the phone is told, and Back shows Home', (tester) async {
    final told = <bool>[];
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') told.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const Text('home')),
      GoRoute(path: '/updates', builder: (_, __) => const Text('updates')),
    ]);
    addTearDown(router.dispose);
    final back = AskodoxBackGoesHome.of(router);
    await tester.pumpWidget(MaterialApp.router(
      routeInformationProvider: router.routeInformationProvider,
      routeInformationParser: router.routeInformationParser,
      routerDelegate: router.routerDelegate,
      backButtonDispatcher: back,
      onNavigationNotification: back.navigation,
    ));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    router.go('/updates');
    await tester.pumpAndSettle();
    expect(find.text('updates'), findsOneWidget);
    expect(told.last, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(told.last, isFalse, reason: 'Home itself may close the app');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a dialog closed over a page that still lies on Home: the phone still hands Back to the app', (tester) async {
    final told = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.setFrameworkHandlesBack') told.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    late BuildContext home;
    final router = GoRouter(routes: [
      StatefulShellRoute.indexedStack(builder: (_, __, shell) => shell, branches: [
        StatefulShellBranch(routes: [
          GoRoute(
              path: '/',
              builder: (context, _) {
                home = context;
                return const Text('home');
              })
        ]),
      ]),
    ]);
    addTearDown(router.dispose);
    final back = AskodoxBackGoesHome.of(router);
    await tester.pumpWidget(MaterialApp.router(
        routeInformationProvider: router.routeInformationProvider,
        routeInformationParser: router.routeInformationParser,
        routerDelegate: router.routerDelegate,
        backButtonDispatcher: back,
        onNavigationNotification: back.navigation));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    unawaited(Navigator.of(home).push(MaterialPageRoute<void>(builder: (_) => const Text('over home'))));
    await tester.pumpAndSettle();
    unawaited(showDialog<void>(context: home, builder: (_) => const Text('dialog')));
    await tester.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);
    Navigator.of(home, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    expect(find.text('over home'), findsOneWidget);
    expect(told.last, isTrue, reason: 'or a new Android closes ASKODOX without asking it');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    expect(told.last, isFalse);
  });
}
