import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/cart_steps_screen.dart';
import 'package:podx/shared/maps/askodox_map.dart';

class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path.split('?').first, null);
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
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

/// The person marks a place on the big map.
Future<void> _mark(WidgetTester tester, String mapKey, double lat, double lng, String label) async {
  await tester.ensureVisible(find.byKey(Key(mapKey)));
  await tester.tap(find.byKey(Key(mapKey)));
  await tester.pumpAndSettle();
  Navigator.of(tester.element(find.byType(AskodoxMapPinPicker))).pop(AskodoxPlace(latitude: lat, longitude: lng, label: label));
  await tester.pumpAndSettle();
}

void main() {
  Future<_Api> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1800, 2340); // the test font is twice as wide as a real one
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final api = _Api((m, p, b) {
      if (p == '/api/me/cart') {
        return {
          'total_paise': 15000,
          'shops': [
            {
              'business_id': 'b1', 'name': 'Sri Kirana', 'total_paise': 15000, 'ok': true,
              'lines': [{'product_id': 'oil', 'name': 'Oil 1L', 'qty': 1, 'price_paise': 15000, 'line_paise': 15000, 'ok': true}],
            },
          ],
        };
      }
      if (p.endsWith('/preview')) return {'totals_hash': 'h1', 'reply': 'Sri Kirana: ₹150', 'orders': 1};
      return {'id': 'bk1', 'reply': 'ok', 'orders': [{'order_id': 'o5'}]};
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, __) => const AskodoxCartStepsScreen()),
          GoRoute(path: '/order-desk/track/:oid', builder: (_, s) => Text('TRACK ${s.pathParameters['oid']}')),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> order(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('askodoxCartCheckout')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // the button spins behind the question
    }
    await tester.tap(find.byKey(const Key('askodoxCartPreviewYes')));
    await tester.pumpAndSettle();
  }

  testWidgets('a delivery from the cart sends the place shown on the map with the address', (tester) async {
    final api = await open(tester);
    expect(find.byKey(const Key('askodoxCartAddress')), findsNothing, reason: 'takeaway asks no address');
    await tester.tap(find.byKey(const Key('askodoxCartKind_delivery')));
    await tester.pumpAndSettle();
    await _mark(tester, 'askodoxCartMap', 16.36012, 80.84034, 'Temple Street, Vuyyuru');
    expect(find.text('Temple Street, Vuyyuru'), findsOneWidget, reason: 'an empty box takes the map\'s words');
    expect(find.byType(AskodoxMap), findsOneWidget);
    await order(tester);
    for (final path in ['/api/me/cart/checkout/preview', '/api/me/cart/checkout']) {
      final body = api.calls['POST $path'] as Map;
      expect((body['address'], body['lat'], body['lng']), ('Temple Street, Vuyyuru', 16.36012, 80.84034), reason: path);
    }
    expect(find.text('TRACK o5'), findsOneWidget);
  });

  testWidgets('words alone send no place; a takeaway after a marked place sends neither', (tester) async {
    final api = await open(tester);
    await tester.tap(find.byKey(const Key('askodoxCartKind_delivery')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCartAddress')), '4-12, Gandhi Road');
    await tester.pumpAndSettle();
    await order(tester);
    var body = api.calls['POST /api/me/cart/checkout'] as Map;
    expect(body['address'], '4-12, Gandhi Road');
    expect(body.containsKey('lat') || body.containsKey('lng'), isFalse);

    final again = await open(tester);
    await tester.tap(find.byKey(const Key('askodoxCartKind_delivery')));
    await tester.pumpAndSettle();
    await _mark(tester, 'askodoxCartMap', 16.36012, 80.84034, 'Temple Street');
    await tester.tap(find.byKey(const Key('askodoxCartKind_takeaway')));
    await tester.pumpAndSettle();
    await order(tester);
    body = again.calls['POST /api/me/cart/checkout'] as Map;
    expect(body.containsKey('address') || body.containsKey('lat'), isFalse);
  });
}
