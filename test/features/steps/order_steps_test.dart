import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:podx/features/steps/presentation/order_steps_screens.dart';

/// Owner 2026-11-24: live orders, kitchen, tables and purchases in 3 pieces (made-up data only).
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

Future<void> _pump(WidgetTester tester, _Api api, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: child),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('live orders: waiting number, new order first, tap = accept', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST') return {'ok': true};
      return {
        'counts': {'new': 1},
        'orders': [
          {'id': 'o2', 'stage': 'preparing', 'kind': 'takeaway', 'customer_name': 'Sita', 'estimate_paise': 20000, 'next_stage': 'ready', 'items': [{'name': 'Tea', 'qty': 2, 'product_id': 'p2'}]},
          {'id': 'o1', 'stage': 'placed', 'kind': 'dine_in', 'table_name': 'T1', 'estimate_paise': 15000, 'items': [{'name': 'Dosa', 'qty': 1, 'product_id': 'p1'}]},
        ],
      };
    });
    await _pump(tester, api, const AskodoxOrdersStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxOrdersSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrdersStepsRow-o1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrdersStepsRow-o2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsRow-o1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsAccept-o1')));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/businesses/b1/desk/orders/o1/confirm'] as Map;
    expect((sent['decisions'] as Map)['p1'], true);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('live orders: some items not there -> named yes; requests banner; part / card bill; typed assign; reject reason; no old page', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/requests')) {
        return {
          'requests': [
            {'id': 'r1', 'table_name': 'T3', 'kind': 'water', 'label': 'Water', 'text': '', 'qty': 2, 'created_at': ''},
          ],
        };
      }
      if (path.endsWith('/requests/r1/done')) return {'requests': []};
      if (path.endsWith('/desk/people')) return {'people': []};
      if (method == 'POST') return {'ok': true};
      return {
        'counts': {'new': 1},
        'orders': [
          {
            'id': 'o1', 'stage': 'placed', 'kind': 'delivery', 'customer_name': 'Ravi', 'escalated': true, 'estimate_paise': 30000,
            'address': '2-41 Main Road', 'landmark': 'near the temple', 'lat': 16.37, 'lng': 80.85, 'maps_url': 'https://maps.google.com/?q=1,2', 'customer_phone': '9000000001',
            'items': [
              {'name': 'Dosa', 'qty': 2, 'product_id': 'p1'},
              {'name': 'Vada', 'qty': 1, 'product_id': 'p2'},
            ],
          },
          {
            'id': 'o2', 'stage': 'preparing', 'kind': 'takeaway', 'estimate_paise': 20000, 'next_stage': 'ready', 'pay_choice': 'cash',
            'items': [{'name': 'Tea', 'qty': 2, 'product_id': 'p3'}],
          },
        ],
      };
    });
    await _pump(tester, api, const AskodoxOrdersStepsScreen(businessId: 'b1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('over a minute'), findsOneWidget);
    expect(find.byType(AskodoxMap), findsNothing);

    // Table requests banner -> brought it.
    await tester.tap(find.byKey(const Key('askodoxDeskRequestsBanner')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDeskRequestDone-r1')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.any((k) => k.startsWith('POST') && k.endsWith('/requests/r1/done')), isTrue, reason: '${api.calls.keys}');
    Navigator.of(tester.element(find.byKey(const Key('askodoxDeskRequests')))).pop();
    await tester.pumpAndSettle();

    // Some items not there: Vada off -> "Accept without Vada?" -> No goes back, Yes sends it.
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsRow-o1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMap-o1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeskPlace-o1')), findsOneWidget, reason: "the customer's pin, in the opened order only");
    expect(find.byType(AskodoxMap), findsOneWidget);
    expect(find.textContaining('near the temple'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsAcceptSome-o1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDeskAvail-p2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDeskAcceptGo')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Accept without Vada?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsDropEdit')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/orders/o1/confirm'), isFalse);
    await tester.tap(find.byKey(const Key('askodoxDeskAcceptGo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsDropYes')));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/businesses/b1/desk/orders/o1/confirm'] as Map;
    expect(sent['decisions'], {'p1': true, 'p2': false});

    // Part payment by card.
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsRow-o2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxDeskPayChoice-o2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsBillPart-o2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxDeskBillPaid')), '50');
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsPayWay-card')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDeskBillGo')));
    await tester.pumpAndSettle();
    final bill = api.calls.entries.firstWhere((e) => e.key.endsWith('/desk/orders/o2/bill')).value as Map;
    expect(bill['payments'], [
      {'method': 'card', 'amount_paise': 5000}
    ]);

    // Assign by a typed name (nobody on the staff list).
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsRow-o2')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxOrdersStepsAssign-o2')));
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsAssign-o2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxDeskAssignee')), 'Suresh');
    await tester.tap(find.byKey(const Key('askodoxDeskAssignTyped')));
    await tester.pumpAndSettle();
    final assigned = api.calls.entries.firstWhere((e) => e.key.endsWith('/desk/orders/o2/assign')).value as Map;
    expect(assigned['assignee'], 'Suresh');

    // Reject with the reason the customer sees.
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsRow-o1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsReject-o1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxOrdersStepsRejectReason')), 'Closed early');
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsRejectGo')));
    await tester.pumpAndSettle();
    final rejected = api.calls.entries.firstWhere((e) => e.key.endsWith('/desk/orders/o1/reject')).value as Map;
    expect(rejected.values, contains('Closed early'));

    expect(find.textContaining('Old orders desk'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('billed but not paid: money received buttons (cash / UPI / part), none once paid', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/requests')) return {'requests': []};
      if (method == 'POST') return {'ok': true};
      return {
        'counts': {'new': 0},
        'orders': [
          {
            'id': 'o3', 'stage': 'handed', 'kind': 'takeaway', 'customer_name': 'Ravi', 'estimate_paise': 20000, 'invoice_id': 'i3',
            'invoice': {'id': 'i3', 'total_paise': 20000, 'balance_paise': 15000},
            'items': [{'name': 'Tea', 'qty': 2, 'product_id': 'p3'}],
          },
          {
            'id': 'o4', 'stage': 'done', 'kind': 'takeaway', 'estimate_paise': 9000, 'invoice_id': 'i4',
            'invoice': {'id': 'i4', 'total_paise': 9000, 'balance_paise': 0},
            'items': [{'name': 'Vada', 'qty': 1, 'product_id': 'p4'}],
          },
        ],
      };
    });
    await _pump(tester, api, const AskodoxOrdersStepsScreen(businessId: 'b1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsRow-o3')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxOrdersStepsGotMoneyUpi-o3')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrdersStepsGotMoneyPart-o3')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxOrdersStepsGotMoneyCash-o3')));
    await tester.tap(find.byKey(const Key('askodoxOrdersStepsGotMoneyCash-o3')));
    await tester.pumpAndSettle();
    final bill = api.calls.entries.firstWhere((e) => e.key.endsWith('/desk/orders/o3/bill')).value as Map;
    expect(bill['payments'], [
      {'method': 'cash', 'amount_paise': 15000}
    ]);
    if (find.byKey(const Key('askodoxOrdersStepsRow-o4')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('askodoxOrdersStepsRow-o4')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxOrdersStepsGotMoneyCash-o4')), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('live orders: one tap on the row -- minutes accept, given + cash bills, the delivery finds its person', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/requests')) return {'requests': []};
      if (path.endsWith('/ride')) {
        return {'order': {'id': 'n1', 'customer_phone': '9000000001'}, 'job': {'id': 'd1', 'share_text': 'x', 'asks': []}, 'riders': 'none', 'place_known': true, 'problems': []};
      }
      if (method == 'POST') return {'ok': true};
      return {
        'orders': [
          {'id': 'n1', 'stage': 'placed', 'kind': 'delivery', 'estimate_paise': 3000, 'items': [{'name': 'Tea', 'qty': 2, 'product_id': 'p1'}]},
          {'id': 'p1', 'stage': 'preparing', 'kind': 'takeaway', 'estimate_paise': 3000, 'notes': 'Token 4. ', 'items': [{'name': 'Tea', 'qty': 2, 'product_id': 'p1'}]},
        ],
      };
    });
    await _pump(tester, api, const AskodoxOrdersStepsScreen(businessId: 'b1'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Token 4'), findsOneWidget);
    expect(find.textContaining('2 Tea'), findsWidgets);
    await tester.tap(find.byKey(const Key('askodoxOrdersQuickCash-p1')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/desk/orders/p1/advance'] as Map)['stage'], 'handed');
    expect((api.calls['POST /api/pos/businesses/b1/desk/orders/p1/bill'] as Map)['pay_full'], 'cash');
    await tester.tap(find.byKey(const Key('askodoxOrdersQuickIn-n1-10')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/orders/n1/confirm'), isTrue);
    expect((api.calls['POST /api/pos/businesses/b1/desk/orders/n1/not-ready'] as Map)['minutes'], 10);
    expect(find.byKey(const Key('askodoxCounterOutside-porter')), findsOneWidget, reason: 'nobody of their own: outside apps');
    expect(find.byKey(const Key('askodoxCounterLiveOrders')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('kitchen: new tickets number, tap = ready', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST') return {'ok': true};
      return {
        'kots': [
          {'id': 'k1', 'number': 5, 'status': 'new', 'table_name': 'T2', 'items': [{'name': 'Biryani', 'qty_milli': 1000}]},
        ],
      };
    });
    await _pump(tester, api, const AskodoxKitchenStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxKitchenStepsRow-5')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxKitchenStepsRow-5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxKitchenStepsReady-5')));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/businesses/b1/kitchen/k1'] as Map;
    expect(sent['status'], 'ready');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tables: busy count and takeaway button', (tester) async {
    final api = _Api((method, path, body) => {
          'tables': [
            {'id': 't1', 'name': 'T1', 'order': {'id': 'o1', 'estimate_paise': 10000}},
            {'id': 't2', 'name': 'T2', 'order': null},
          ],
        });
    await _pump(tester, api, const AskodoxTablesStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxTablesStepsTable-T1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTablesStepsTable-T2')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTablesStepsTakeaway')), findsOneWidget);
  });

  testWidgets('tables: KOT mark, open takeaway orders, add a table and reservations in the menu, no old page', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST' && path.endsWith('/tables')) return {'id': 't3', 'name': 'T3'};
      if (path.endsWith('/orders')) {
        return {
          'orders': [
            {'id': 'o1', 'table_id': 't1', 'kind': 'dine_in', 'item_count': 2, 'pending': 1, 'estimate_paise': 10000},
            {'id': 'o9', 'table_id': null, 'kind': 'takeaway', 'item_count': 3, 'pending': 2, 'estimate_paise': 45000},
          ],
        };
      }
      return {
        'tables': [
          {'id': 't1', 'name': 'T1', 'order': {'id': 'o1', 'estimate_paise': 10000, 'pending': 1}},
          {'id': 't2', 'name': 'T2', 'order': null},
        ],
      };
    });
    await _pump(tester, api, const AskodoxTablesStepsScreen(businessId: 'b1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTablesStepsKot-T1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTablesStepsKot-T2')), findsNothing);
    // Only the order without a table is listed under the tables.
    expect(find.byKey(const ValueKey('askodoxTablesStepsOrder-o9')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxTablesStepsOrder-o1')), findsNothing);
    expect(find.textContaining('KOT not sent'), findsNWidgets(2));

    expect(find.byKey(const Key('askodoxTablesStepsReservations')), findsOneWidget);
    expect(find.text('Full page'), findsNothing);
    expect(find.textContaining('Old page'), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxTablesStepsAddTable')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxTablesStepsTableName')), 'T3');
    await tester.tap(find.byKey(const Key('askodoxTablesStepsTableSave')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/tables'] as Map)['name'], 'T3');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tables: no tables yet = one add button', (tester) async {
    final api = _Api((method, path, body) => path.endsWith('/orders') ? {'orders': []} : {'tables': []});
    await _pump(tester, api, const AskodoxTablesStepsScreen(businessId: 'b1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTablesStepsNone')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTablesStepsAddFirst')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('purchases: what you owe and the supplier list', (tester) async {
    final api = _Api((method, path, body) => {
          'suppliers': [
            {'id': 's1', 'name': 'Ram Traders', 'owed_paise': 250000},
          ],
        });
    await _pump(tester, api, const AskodoxSuppliersStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxSuppliersStepsRow-s1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSuppliersStepsNew')), findsOneWidget);
  });

  testWidgets('purchases (no old page): "New supplier" sheet keeps the GSTIN; without one the State is sent', (tester) async {
    final added = <Map>[];
    final api = _Api((method, path, body) {
      if (method == 'POST' && path.endsWith('/suppliers')) {
        added.add(body! as Map);
        return {'id': 's${added.length + 1}', 'name': (body as Map)['name']};
      }
      return {
        'suppliers': [
          {'id': 's1', 'name': 'Ram Traders', 'owed_paise': 250000},
        ],
      };
    });
    await _pump(tester, api, const AskodoxSuppliersStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxSuppliersStepsFull')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxPosAddSupplier')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSupplierName')), 'Lakshmi Agencies');
    await tester.enterText(find.byKey(const Key('askodoxSupplierGstin')), '37abcde1234f1z5');
    await tester.pump();
    expect(find.byKey(const Key('askodoxSupplierState-36')), findsNothing, reason: 'the State comes from the GSTIN');
    await tester.tap(find.byKey(const Key('askodoxSupplierSave')));
    await tester.pumpAndSettle();
    expect(added.single['gstin'], '37ABCDE1234F1Z5');
    expect(added.single.containsKey('state_code'), isFalse);

    await tester.tap(find.byKey(const Key('askodoxPosAddSupplier')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSupplierName')), 'Village farmer');
    await tester.tap(find.byKey(const Key('askodoxSupplierState-36')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxSupplierSave')));
    await tester.pumpAndSettle();
    expect(added.last['state_code'], '36');
    expect(added.last.containsKey('gstin'), isFalse);
  });
}
