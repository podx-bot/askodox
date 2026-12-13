import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/plans/data/plans_repository.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/cart_steps_screen.dart';

/// Safe pay through the payment partner (flag payments.escrow, OFF by default): అవును opens the server's hosted
/// Razorpay page, "Check" asks the server; కాదు cancels the unpaid orders. Made-up data only.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String>[];
  final bodies = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add('$method $path');
    bodies['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('GET', path.split('?').first, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

const _cart = {
  'total_paise': 15000,
  'escrow_possible': true,
  'shops': [
    {
      'business_id': 'b1',
      'name': 'Test Kirana',
      'total_paise': 15000,
      'lines': [
        {'product_id': 'p1', 'name': 'Oil', 'qty': 1, 'line_paise': 15000, 'ok': true},
      ],
    },
  ],
};

Map<String, Object?> _escrow(String status) => {
      'basket_id': 'bsk1',
      'test': false,
      'status': status,
      'total_paise': 15000,
      'reply': status == 'HELD' ? 'HELD reply' : 'Pay 150 once?',
      if (status == 'CREATED') 'pay_url': 'https://askodox.example/safe-pay/bsk1?t=1.abc',
    };

Future<List<Uri>> _pump(WidgetTester tester, _Api api) async {
  tester.view.physicalSize = const Size(1800, 2340); // test font is wider than Telugu glyphs
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final opened = <Uri>[];
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxPayLauncherProvider.overrideWithValue((url) async {
        opened.add(url);
        return true;
      }),
    ],
    child: MaterialApp.router(
        routerConfig: GoRouter(initialLocation: '/cart', routes: [
      GoRoute(path: '/cart', builder: (_, __) => const Scaffold(body: AskodoxCartStepsScreen())),
    ])),
  ));
  await tester.pumpAndSettle();
  return opened;
}

/// The checkout button spins while its sheet is open, so settle by time, not by "no more frames".
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _checkoutWithSafePay(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('askodoxCartPay_escrow')));
  await _settle(tester);
  await tester.tap(find.byKey(const Key('askodoxCartCheckout')));
  await _settle(tester);
  await tester.tap(find.byKey(const Key('askodoxCartPreviewYes')));
  await _settle(tester);
  expect(find.byKey(const Key('askodoxCartEscrowLiveReply')), findsOneWidget);
}

void main() {
  testWidgets('safe pay with the partner: yes opens the hosted page, Check asks the server', (tester) async {
    var paid = false;
    final api = _Api((method, path, body) {
      if (path == '/api/me/cart') return _cart;
      if (path.endsWith('/checkout/preview')) return {'reply': 'Order?', 'totals_hash': 'h1'};
      if (path == '/api/me/cart/checkout') {
        return {'id': 'bsk1', 'pay_way': 'escrow', 'orders': [], 'escrow': _escrow('CREATED')};
      }
      if (path == '/api/me/escrow/bsk1') return _escrow(paid ? 'HELD' : 'CREATED');
      return {};
    });
    final opened = await _pump(tester, api);
    await _checkoutWithSafePay(tester);
    await tester.tap(find.byKey(const Key('askodoxCartEscrowLiveYes')));
    await _settle(tester);
    expect(opened.single.toString(), 'https://askodox.example/safe-pay/bsk1?t=1.abc');
    expect(api.calls.where((c) => c.contains('/pay')), isEmpty, reason: 'the app never marks a partner basket paid');
    paid = true; // Razorpay signature checked on the server
    await tester.tap(find.byKey(const Key('askodoxCartEscrowCheck')));
    await _settle(tester);
    expect(find.text('HELD reply'), findsOneWidget);
  });

  testWidgets('safe pay with the partner: no cancels the unpaid orders, nothing is opened', (tester) async {
    final api = _Api((method, path, body) {
      if (path == '/api/me/cart') return _cart;
      if (path.endsWith('/checkout/preview')) return {'reply': 'Order?', 'totals_hash': 'h1'};
      if (path == '/api/me/cart/checkout') {
        return {'id': 'bsk1', 'pay_way': 'escrow', 'orders': [], 'escrow': _escrow('CREATED')};
      }
      if (path == '/api/me/escrow/bsk1/pay') return {'status': 'CANCELLED', 'reply': 'Cancelled reply'};
      return {};
    });
    final opened = await _pump(tester, api);
    await _checkoutWithSafePay(tester);
    await tester.tap(find.byKey(const Key('askodoxCartEscrowLiveNo')));
    await _settle(tester);
    expect(opened, isEmpty);
    expect(api.bodies['POST /api/me/escrow/bsk1/pay'], {'answer': 'no'});
    expect(find.text('Cancelled reply'), findsOneWidget);
  });
}
