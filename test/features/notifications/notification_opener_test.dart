import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/core/navigation/notification_target.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/notifications/application/askodox_notifications.dart';
import 'package:podx/features/notifications/application/notification_opener.dart';
import 'package:podx/features/notifications/presentation/message_screen.dart';
import 'package:podx/services/push_registration.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Device extends AskodoxDeviceNotifications {
  String? route;

  @override
  Future<String?> consumeLaunchRoute() async {
    final r = route;
    route = null;
    return r;
  }
}

class _Fcm implements AskodoxPushBackend {
  final opened = StreamController<AskodoxPushMessage>.broadcast();
  AskodoxPushMessage? first;

  @override
  Future<bool> init() async => true;
  @override
  Stream<AskodoxPushMessage> get openedMessages => opened.stream;
  @override
  Future<AskodoxPushMessage?> initialMessage() async => first;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('$invocation');
}

GoRouter _router(String start) => GoRouter(initialLocation: start, routes: [
      GoRoute(path: '/', builder: (_, __) => const Text('home')),
      GoRoute(path: '/onboarding', builder: (_, __) => const Text('sign in')),
      GoRoute(path: '/pos/:id/sale', builder: (_, __) => const Text('bill page')),
      GoRoute(path: '/me/bills', builder: (_, __) => const Text('my bills')),
      GoRoute(
          path: '/message',
          builder: (_, s) => AskodoxMessageScreen(
              title: s.uri.queryParameters['title'] ?? '', body: s.uri.queryParameters['body'] ?? '')),
    ]);

Future<void> _pump(WidgetTester tester, GoRouter router, _Device device, _Fcm fcm) async {
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxDeviceNotificationsProvider.overrideWithValue(device),
      askodoxPushBackendProvider.overrideWithValue(fcm),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      builder: (_, child) => AskodoxNotificationOpener(router: router, child: child!),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    askodoxEarlyAccessOn = false;
    askodoxEarlyAccessFull = false;
  });

  test('a page that is closed for this person, or no page: the message itself opens', () {
    expect(askodoxNotificationTarget(route: '/me/bills', title: 'Bill'), '/me/bills');
    expect(askodoxNotificationTarget(route: '/orders/mine', title: 'Order', body: 'Accepted'),
        '/message?title=Order&body=Accepted', reason: 'hidden in this build: it went to Home and said nothing');
    expect(askodoxNotificationTarget(route: '/', title: 'Order', body: 'Accepted'), startsWith('/message?'));
    expect(askodoxNotificationTarget(route: 'https://evil.example', body: 'x'), startsWith('/message?'));
    expect(askodoxNotificationTarget(route: '/?ask=tea', title: 'Tea'), '/?ask=tea');
    expect(askodoxNotificationTarget(), isNull);
    askodoxEarlyAccessOn = true;
    expect(askodoxNotificationTarget(route: '/notice/ntc-1', title: 'Offer'), '/notice/ntc-1',
        reason: 'an offer opens for everyone, not the page being built');
    expect(askodoxNotificationTarget(route: '/pos/a/dues', title: 'Dues'), startsWith('/message?'));
  });

  testWidgets('a tap opens its page from any page, more than once', (tester) async {
    final fcm = _Fcm();
    final device = _Device();
    final router = _router('/pos/a/sale'); // no Home shell on this page
    await _pump(tester, router, device, fcm);
    fcm.opened.add(const AskodoxPushMessage(id: '1', title: 'Bill', body: 'came', route: '/me/bills'));
    await tester.pumpAndSettle();
    expect(find.text('my bills'), findsOneWidget);
    fcm.opened.add(const AskodoxPushMessage(id: '2', title: 'Hello', body: 'Your request was accepted', route: '/'));
    await tester.pumpAndSettle();
    expect(find.text('Your request was accepted'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('my bills'), findsOneWidget, reason: 'Back returns to where the person was');
    device.route = '/pos/b/sale';
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('bill page'), findsOneWidget);
  });

  testWidgets('tapped while signing in: opened once the app is reached', (tester) async {
    final fcm = _Fcm()..first = const AskodoxPushMessage(id: '1', title: 'Bill', body: 'x', route: '/me/bills');
    final router = _router('/onboarding');
    await _pump(tester, router, _Device(), fcm);
    expect(find.text('sign in'), findsOneWidget);
    router.go('/');
    await tester.pumpAndSettle();
    expect(find.text('my bills'), findsOneWidget);
  });

  testWidgets('the app already started on that page: opened once, not twice', (tester) async {
    final fcm = _Fcm()..first = const AskodoxPushMessage(id: '1', title: 'Bill', body: 'x', route: '/me/bills');
    final router = _router('/me/bills');
    await _pump(tester, router, _Device(), fcm);
    expect(find.text('my bills'), findsOneWidget);
    expect(router.canPop(), isFalse);
  });

  testWidgets('the router is built again right after: the page comes back', (tester) async {
    final fcm = _Fcm()..first = const AskodoxPushMessage(id: '1', title: 'Bill', body: 'x', route: '/me/bills');
    final device = _Device();
    await _pump(tester, _router('/'), device, fcm);
    expect(find.text('my bills'), findsOneWidget);
    await _pump(tester, _router('/'), device, fcm);
    expect(find.text('my bills'), findsOneWidget);
  });

  test('every page the server puts in a notification exists in the app', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final router = container.read(appRouterProvider);
    final found = <String>{};
    // `route="..."` and `"route": "..."`; `{id}` parts stand for a real id.
    final route = RegExp(r'''(?:\broute=|"route":\s*)f?"(/[^"]*)"''');
    for (final f in Directory('backend/app').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.py')) continue;
      for (final m in route.allMatches(f.readAsStringSync())) {
        found.add(m.group(1)!.replaceAll(RegExp(r'\{[^}]*\}'), 'x1'));
      }
    }
    expect(found.length, greaterThan(20));
    final missing = [
      for (final r in found)
        if (askodoxRouteShownNow(Uri.parse(r).path) && router.configuration.findMatch(Uri.parse(r)).isError) r
    ];
    expect(missing, isEmpty);
  });
}
