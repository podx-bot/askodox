import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/service_orders/service_steps_screens.dart';
import 'package:podx/features/service_orders/shop_extras_screens.dart';

/// Marketplace wave 2 (owner 2026-12-11): the service-order and shop-extras screens end on yes / no / stop and send
/// the right ask to the server.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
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

Future<_Api> _pump(WidgetTester tester, Widget screen, Object? Function(String, String, Object?) reply) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final api = _Api(reply);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => screen),
    GoRoute(path: '/me/measurements', builder: (_, __) => const Scaffold(body: Text('MEASURES'))),
    GoRoute(path: '/shops/:id/service', builder: (_, s) => Scaffold(body: Text('ASK AGAIN ${s.pathParameters['id']}'))),
    GoRoute(path: '/shops/:id/exchange', builder: (_, s) => Scaffold(body: Text('EXCHANGE AGAIN ${s.pathParameters['id']}'))),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  testWidgets('customer: the shop price ends on yes / change / no and yes is sent', (tester) async {
    var status = 'quoted';
    final api = await _pump(tester, const AskodoxMyServiceOrdersScreen(), (m, p, b) {
      if (p == '/api/pos/me/service-orders') {
        return {
          'orders': [
            {
              'id': 'j1', 'token': 3, 'shop': 'Sri Tailors', 'item': '2 blouses', 'status': status, 'estimate_paise': 45000,
              'reply': 'Sri Tailors: 2 blouses కి ₹450 అవుతుంది. చేయనా? అవును / సరిచెయ్యి / కాదు', 'proof': {'after': false},
            }
          ]
        };
      }
      status = 'pickup';
      return {'id': 'j1', 'status': 'pickup', 'reply': 'సరే. షాపుకి తీసుకెళ్ళి ఇవ్వండి.'};
    });
    expect(find.textContaining('చేయనా? అవును / సరిచెయ్యి / కాదు'), findsOneWidget);
    expect(find.byKey(const Key('askodoxMyService-j1Edit')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxMyService-j1Yes')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/me/service-orders/j1/answer'], {'answer': 'yes'});
    expect(find.byKey(const Key('askodoxMyServiceCancel-j1')), findsOneWidget);
  });

  testWidgets('shop: types the price and warranty, sends the quote', (tester) async {
    final api = await _pump(tester, const AskodoxShopServiceJobScreen(businessId: 'b1', jobId: 'j1'), (m, p, b) {
      if (m == 'GET') {
        return {
          'id': 'j1', 'token': 3, 'item': 'Redmi Note 9', 'kind': 'repair_phone', 'status': 'asked', 'details': 'screen',
          'pickup': false, 'photos': <Object?>[], 'estimate_paise': 0,
        };
      }
      return {'id': 'j1', 'status': 'quoted', 'reply': 'ధర పంపాను.'};
    });
    expect(find.byKey(const Key('askodoxJobQuoteSend')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxJobQuotePrice')), '1200');
    await tester.enterText(find.byKey(const Key('askodoxJobQuoteWarranty')), '90');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxJobQuoteSend')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/businesses/b1/jobs/j1/quote'], {'estimate_paise': 120000, 'warranty_days': 90, 'note': ''});
  });

  testWidgets('shop: a ready job moves on to delivered', (tester) async {
    final api = await _pump(tester, const AskodoxShopServiceJobScreen(businessId: 'b1', jobId: 'j1'), (m, p, b) {
      if (m == 'GET') {
        return {'id': 'j1', 'token': 3, 'item': 'shirts', 'kind': 'laundry', 'status': 'ready', 'pickup': true,
          'pickup_addr': 'Flat 2', 'pickup_when': 'evening', 'photos': <Object?>[], 'item_count': 6};
      }
      return {'id': 'j1', 'status': 'delivered'};
    });
    expect(find.textContaining('Count: 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxJobMove-delivered')));
    await tester.pumpAndSettle();
    expect(api.calls['PATCH /api/pos/businesses/b1/jobs/j1'], {'status': 'delivered'});
  });

  testWidgets('shop: a size chart is typed once, one line per size', (tester) async {
    final api = await _pump(tester, const AskodoxSizeChartsScreen(businessId: 'b1'), (m, p, b) {
      if (m == 'GET') return {'charts': <Object?>[]};
      return {'id': 'sz1', 'reply': 'ok'};
    });
    await tester.tap(find.byKey(const Key('askodoxSizeChartAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSizeChartName')), "Men's shirts");
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxSizeChartNext')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSizeChartRows')), 'S 38 27\nM 40 28');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxSizeChartSave')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/businesses/b1/size-charts']! as Map;
    expect(body['measures'], ['chest', 'length']);
    expect((body['rows'] as List).length, 2);
  });

  testWidgets('buyer: the app says the size and asks yes / change / no; change shows the chart', (tester) async {
    await _pump(tester, const AskodoxBuyerSizeScreen(businessId: 'b1', productId: 'p1'), (m, p, b) {
      if (p == '/api/pos/me/measurements') {
        return {'measurements': [{'id': 'm1', 'label': 'Me', 'unit': 'in', 'values': {'chest': 39}}]};
      }
      return {
        'chart': {'name': 'Shirts', 'unit': 'in', 'measures': ['chest'], 'rows': [
          {'size': 'S', 'values': {'chest': 38}},
          {'size': 'M', 'values': {'chest': 40}},
        ]},
        'measurement': {'id': 'm1', 'label': 'Me'},
        'size': 'M',
        'reply': "'Me' కొలతలతో మీకు M సరిపోతుంది. ఇదేనా? అవును / కాదు",
      };
    });
    expect(find.byKey(const Key('askodoxBuyerSizeReply')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBuyerSizeEdit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('S:  chest 38'), findsOneWidget);
  });

  testWidgets('buyer: the exchange price ends on yes / change / no', (tester) async {
    final api = await _pump(tester, const AskodoxMyExchangesScreen(), (m, p, b) {
      if (m == 'GET') {
        return {
          'exchanges': [
            {'id': 'x1', 'shop': 'Mobile World', 'model': 'Redmi Note 9', 'status': 'offered', 'low_paise': 459000,
              'high_paise': 540000, 'reply': 'Mobile World: ₹5000 ఇస్తాం. సరేనా? అవును / సరిచెయ్యి / కాదు'}
          ]
        };
      }
      return {'id': 'x1', 'status': 'declined', 'reply': 'సరే'};
    });
    expect(find.textContaining('₹4590 – ₹5400'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxMyExchange-x1No')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/me/exchange/x1/answer'], {'answer': 'no'});
  });

  testWidgets('customer: సరిచెయ్యి on a shop price opens the ask page of that shop; nothing is answered', (tester) async {
    final api = await _pump(tester, const AskodoxMyServiceOrdersScreen(), (m, p, b) {
      if (p == '/api/pos/me/service-orders') {
        return {
          'orders': [
            {
              'id': 'j1', 'business_id': 'b7', 'kind': 'tailor', 'token': 3, 'shop': 'Sri Tailors', 'item': '2 blouses',
              'status': 'quoted', 'estimate_paise': 45000, 'reply': 'చేయనా? అవును / సరిచెయ్యి / కాదు', 'proof': {'after': false},
            }
          ]
        };
      }
      return {'id': 'j1', 'status': 'declined', 'reply': 'సరే'};
    });
    await tester.tap(find.byKey(const Key('askodoxMyService-j1Edit')));
    await tester.pumpAndSettle();
    expect(find.text('ASK AGAIN b7'), findsOneWidget);
    expect(api.calls.containsKey('POST /api/pos/me/service-orders/j1/answer'), isFalse);
  });

  testWidgets('buyer: సరిచెయ్యి on an exchange price asks that shop again; కాదు sends no', (tester) async {
    final api = await _pump(tester, const AskodoxMyExchangesScreen(), (m, p, b) {
      if (m == 'GET') {
        return {
          'exchanges': [
            {'id': 'x1', 'business_id': 'b5', 'shop': 'Mobile World', 'model': 'Redmi Note 9', 'status': 'offered',
              'low_paise': 459000, 'high_paise': 540000, 'reply': 'సరేనా? అవును / సరిచెయ్యి / కాదు'}
          ]
        };
      }
      return {'id': 'x1', 'status': 'declined', 'reply': 'సరే'};
    });
    await tester.tap(find.byKey(const Key('askodoxMyExchange-x1Edit')));
    await tester.pumpAndSettle();
    expect(find.text('EXCHANGE AGAIN b5'), findsOneWidget);
    expect(api.calls.containsKey('POST /api/pos/me/exchange/x1/answer'), isFalse);
  });

  testWidgets('shop: sends its exchange price for an ask', (tester) async {
    final api = await _pump(tester, const AskodoxShopExchangeScreen(businessId: 'b1'), (m, p, b) {
      if (m == 'GET') {
        return {
          'asks': [
            {'id': 'x1', 'model': 'Redmi Note 9', 'status': 'asked', 'answers': {'screen': 'good'}, 'low_paise': 0,
              'high_paise': 0, 'photos': <Object?>[], 'look_note': ''}
          ],
          'prices': <Object?>[],
          'cuts': <String, Object?>{},
          'questions': {'screen': [{'key': 'good', 'en': 'Screen fine', 'te': 'స్క్రీన్ బాగుంది'}]},
        };
      }
      return {'id': 'x1', 'reply': 'ధర పంపాను.'};
    });
    expect(find.text('Screen fine'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxShopExchangeOffer-x1')), '5000');
    await tester.tap(find.byKey(const Key('askodoxShopExchangeSend-x1')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/businesses/b1/exchange/x1/offer'], {'offer_paise': 500000, 'note': ''});
  });
}
