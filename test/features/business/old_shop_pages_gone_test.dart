// Owner 2026-12-18: "అవన్నీ పాత పేజీలు మొత్తం తీసేసేయండి, కొత్తవే ఉంచండి" -- the old shop hub (/biz/:id), its group pages
// (/biz/:id/:group), the old POS dashboard (/pos/:id), the "which shop?" page (/pos) and the My business hub
// (/me/business) no longer open. An old link (a push, a chat button, a server link) lands on the shop side page.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/router/old_shop_pages.dart';
import 'package:podx/features/business/presentation/biz_routes.dart';
import 'package:podx/features/pos/presentation/pos_routes.dart';
import 'package:podx/features/shops/presentation/shop_follow_routes.dart';

GoRoute _route(List<GoRoute> routes, String path) => routes.firstWhere((r) => r.path == path);

void main() {
  test('the shop side route carries the shop', () {
    expect(askodoxShopSideRoute('b1'), '/mode?shop=b1');
    expect(askodoxShopSideRoute('a b&c'), '/mode?shop=a+b%26c');
  });

  Future<Uri> landing(WidgetTester tester, String start) async {
    Uri? landed;
    final router = GoRouter(initialLocation: '/start', routes: [
      GoRoute(path: '/start', builder: (c, s) => const Scaffold(body: Text('start'))),
      GoRoute(
          path: '/mode',
          builder: (c, s) {
            landed = s.uri;
            return const Scaffold(body: Text('shop side'));
          }),
      _route(askodoxBizRoutes, '/biz/:id'),
      _route(askodoxBizRoutes, '/biz/:id/:group'),
      _route(askodoxPosRoutes, '/pos'),
      _route(askodoxPosRoutes, '/pos/:id'),
      _route(askodoxShopFollowRoutes, '/me/business'),
    ]);
    await tester.pumpWidget(ProviderScope(child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    router.push(start);
    await tester.pumpAndSettle();
    expect(find.text('shop side'), findsOneWidget, reason: start);
    expect(find.byKey(const Key('askodoxOldShopPageHop')), findsNothing, reason: start);
    return landed!;
  }

  testWidgets('/biz/<id> lands on that shop side', (tester) async {
    final uri = await landing(tester, '/biz/b1');
    expect(uri.queryParameters['shop'], 'b1');
  });

  testWidgets('/biz/<id>/<group> lands on that shop side', (tester) async {
    for (final group in ['orders', 'money', 'customers', 'settings']) {
      final uri = await landing(tester, '/biz/b2/$group');
      expect(uri.queryParameters['shop'], 'b2', reason: group);
    }
  });

  testWidgets('/pos/<id> lands on that shop side', (tester) async {
    final uri = await landing(tester, '/pos/b3');
    expect(uri.queryParameters['shop'], 'b3');
  });

  testWidgets('/pos and /me/business land on the shop side', (tester) async {
    for (final start in ['/pos', '/me/business']) {
      final uri = await landing(tester, start);
      expect(uri.queryParameters['seller'], '1', reason: start);
    }
  });
}
