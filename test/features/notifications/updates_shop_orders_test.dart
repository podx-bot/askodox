import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/notifications/application/askodox_notifications.dart';
import 'package:podx/features/notifications/presentation/updates_screen.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends AuthController {
  _Auth(super.manager) {
    state = AuthSession(
      user: const AuthUser(id: 'phone-919876500001', role: UserRole.buyer, displayName: 'Test'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 'test-token',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

class _Pos implements AskodoxPosRepository {
  _Pos(this.orders);
  final List<AskodoxJson>? orders;
  int reads = 0;

  @override
  Future<List<AskodoxJson>> deskMine() async {
    reads++;
    return orders ?? (throw StateError('no net'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

AskodoxJson _order(String id, String stage, String shop) => {
      'id': id,
      'stage': stage,
      'kind': 'takeaway',
      'business_name': shop,
      'stage_text': {'en': 'Stage $stage', 'te': 'దశ $stage'},
    };

/// Owner audit 2026-12-26: the button "My orders & updates" opened a page that never read orders made in a shop.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<GoRouter> pump(WidgetTester tester, _Pos pos) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(initialLocation: '/updates', routes: [
      GoRoute(path: '/updates', builder: (_, __) => const Scaffold(body: UpdatesScreen())),
      GoRoute(path: '/order-desk/track/:oid', builder: (_, s) => Scaffold(body: Text('track ${s.pathParameters['oid']}'))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
        askodoxPosRepositoryProvider.overrideWithValue(pos),
        askodoxUpdatesProvider.overrideWith((ref) async => const []),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('shop orders stand on top: running first, a tap tracks it, the older ones one tap away', (tester) async {
    final pos = _Pos([
      _order('d1', 'done', 'Done One'),
      _order('r1', 'preparing', 'Tea Stall'),
      _order('d2', 'cancelled', 'Done Two'),
      _order('d3', 'done', 'Done Three'),
    ]);
    final router = await pump(tester, pos);
    expect(find.byKey(const Key('askodoxUpdatesShopOrders')), findsOneWidget);
    expect(find.textContaining('No active orders yet'), findsNothing, reason: 'there IS an order');
    final running = tester.getTopLeft(find.byKey(const ValueKey('askodoxUpdatesShopOrder-r1'))).dy;
    expect(running, lessThan(tester.getTopLeft(find.byKey(const ValueKey('askodoxUpdatesShopOrder-d1'))).dy));
    expect(find.byKey(const ValueKey('askodoxUpdatesShopOrder-d3')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxUpdatesShopOrdersAll')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxUpdatesShopOrder-d3')), findsOneWidget);
    final reads = pos.reads;
    await tester.tap(find.byKey(const ValueKey('askodoxUpdatesShopOrder-r1')));
    await tester.pumpAndSettle();
    expect(find.text('track r1'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(pos.reads, greaterThan(reads), reason: 'its stage may have changed there');
  });

  testWidgets('orders that cannot be read leave the page as it was', (tester) async {
    await pump(tester, _Pos(null));
    expect(find.byKey(const Key('askodoxUpdatesShopOrders')), findsNothing);
    expect(find.byKey(const Key('askodoxUpdatesEmpty')), findsOneWidget);
  });
}
