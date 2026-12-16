// Owner 2026-12-16 (Samsung, Counter bill): the fast bill on the page he uses, and a delivery finished in one sheet.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/pos_counter_orders.dart';
import 'package:podx/features/pos/presentation/pos_sale_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CounterApi implements ApiClient {
  CounterApi({required this.tables});
  final List<Map<String, Object?>> tables;
  final calls = <String>[];
  final bodies = <String, Object?>{};

  Map<String, Object?> body(String end) => (bodies.entries.firstWhere((e) => e.key.endsWith(end)).value! as Map).cast<String, Object?>();

  Object? _reply(String method, String path, Object? body) {
    if (path == '/api/pos/businesses/b1') {
      return {'id': 'b1', 'template': 'restaurant', 'kit': {'page_family': 'food'}, 'registration_type': 'unregistered',
        'state_code': '37', 'permissions': ['view', 'sell'], 'rules': <String, Object?>{}};
    }
    if (path.endsWith('/products')) {
      return {
        'products': [
          {'id': 'tea', 'name': 'Tea', 'unit': 'plate', 'price_paise': 1000, 'rate_bp': 0, 'category': 'exempt', 'price_includes_tax': true},
          {'id': 'idli', 'name': 'Idli', 'unit': 'plate', 'price_paise': 4000, 'rate_bp': 0, 'category': 'exempt', 'price_includes_tax': true},
        ],
      };
    }
    if (path.endsWith('/device-series')) return {'prefix': 'SD1', 'fy': '2627', 'next_number': 1};
    if (path.endsWith('/tables')) {
      if (method == 'POST') {
        final t = <String, Object?>{'id': 't${tables.length + 1}', 'name': (body! as Map)['name']};
        tables.add(t);
        return t;
      }
      return {'tables': [for (final t in tables) {...t}]};
    }
    if (path.endsWith('/desk/receivers')) {
      return {
        'receivers': [
          {'phone': '9400000811', 'name': 'Latha', 'address': 'Main road', 'landmark': 'Temple', 'lat': 16.37, 'lng': 80.85, 'km': 1.2},
        ],
        'shop_pin': {'lat': 16.36, 'lng': 80.84},
      };
    }
    if (path.endsWith('/delivery-jobs/people')) {
      return {
        'people': [
          {'id': 'r1', 'role': 'delivery', 'label': 'Ravi', 'colour': 'free'},
        ],
      };
    }
    if (method == 'POST' && path.endsWith('/delivery-jobs')) {
      return {'id': 'dlv1', 'label': '#1', 'share_text': 'track', 'km': 1.2, 'minutes': 5, 'status': 'asking'};
    }
    if (method == 'POST' && path.endsWith('/desk/orders')) return {'id': 'dsk1', 'token': 7};
    if (path.endsWith('/invoices')) return {'id': 'inv1', 'number': 'A1', 'totals': {'grand_total_paise': 3000}};
    return <String, Object?>{};
  }

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add('$method $path');
    if (method == 'POST') bodies[path] = body;
    return ApiSuccess(_reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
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

void main() {
  late CounterApi api;

  Future<void> pump(WidgetTester tester, {List<Map<String, Object?>> tables = const []}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(380, 780); // a phone
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    api = CounterApi(tables: [...tables]);
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, __) => const AskodoxPosSaleScreen(businessId: 'b1')),
          GoRoute(path: '/pos/b1/invoice/:iid', builder: (_, s) => Text('INVOICE ${s.pathParameters['iid']}')),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final f = find.byKey(ValueKey(key));
    await tester.ensureVisible(f);
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  String total(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('askodoxPosTotal'))).data!;

  testWidgets('a phone opens with the pad, no keyboard boxes; taps and numbers count', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('askodoxBillPad')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPosCommand')), findsNothing);
    expect(find.byType(TextField), findsNothing);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxPosProduct-tea');
    expect(total(tester), '₹20.00', reason: 'two taps = two');
    await tap(tester, 'askodoxPadKey-5');
    expect(total(tester), '₹50.00', reason: 'the number is for the chosen item');
    await tap(tester, 'askodoxPadKey-del');
    expect(total(tester), '₹0.00', reason: 'taken off again');
    await tap(tester, 'askodoxPosFind');
    expect(find.byKey(const Key('askodoxPosSearch')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the number first, then the item; Cash makes the bill on the page', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPadKey-3');
    await tap(tester, 'askodoxPosProduct-tea');
    expect(total(tester), '₹30.00');
    await tester.tap(find.byKey(const Key('askodoxPosCash')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('askodoxFastBillCard')), findsOneWidget);
    expect(total(tester), '₹0.00', reason: 'ready for the next customer');
    await tester.pump(askodoxFastHold + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c == 'POST /api/pos/businesses/b1/invoices'), hasLength(1));
  });

  testWidgets('no tables yet: how many, right there; then one tap on the table sends', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-dine_in');
    await tap(tester, 'askodoxPosSendOrder');
    await tap(tester, 'askodoxCounterTablesMake-2');
    expect(api.tables.map((t) => t['name']), ['T1', 'T2']);
    await tap(tester, 'askodoxCounterTable-t2');
    expect(api.body('/desk/orders')['table_id'], 't2');
  });

  testWidgets('a parcel asks nothing and says its token', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-takeaway');
    await tester.tap(find.byKey(const Key('askodoxPosSendOrder')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(TextField), findsNothing);
    expect(find.textContaining('7'), findsWidgets);
    expect(find.byKey(const Key('askodoxCounterSentToken')), findsOneWidget);
  });

  testWidgets('delivery: the number finds the customer, the person is chosen, the job goes with the order', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tap(tester, 'askodoxPosSendOrder');
    await tap(tester, 'askodoxCounterKnown-9400000811');
    expect(find.text('Main road, Temple'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCounterMap')), findsOneWidget);
    await tap(tester, 'askodoxCounterRider-r1');
    await tap(tester, 'askodoxCounterSend');
    final order = api.body('/desk/orders');
    expect(order['phone'], '9400000811');
    expect(order['lat'], 16.37);
    expect(order.containsKey('rider'), isFalse);
    final job = api.body('/delivery-jobs');
    expect(job['ask'], ['r1']);
    expect(job['desk_order_id'], 'dsk1');
    expect(job['collect_paise'], 1000);
    expect(find.byKey(const Key('askodoxCounterTrackShare')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('new tables leave out the names already there', () {
    expect(askodoxNewTableNames(3, ['t2']), ['T1', 'T3']);
  });
}
