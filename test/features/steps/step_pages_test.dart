import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fast_bill/fast_bill_widgets.dart';
import 'package:podx/features/location/application/location_controller.dart' show deviceLocationGatewayProvider;
import 'package:podx/features/location/domain/device_location_gateway.dart';
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/bill_steps_screen.dart';
import 'package:podx/features/steps/presentation/checkin_steps_screen.dart';
import 'package:podx/features/steps/presentation/day_steps_screen.dart';
import 'package:podx/features/steps/presentation/dues_steps_screen.dart';
import 'package:podx/shared/maps/place_row.dart';

/// Owner 2026-11-22: every second page in 3 pieces, every job in 3 steps. Made-up shop data only.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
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

/// The phone's place in a test (owner 2026-11-23 attendance: location is compulsory; a fake-GPS fix says so).
class _Place extends DeviceLocationGateway {
  _Place(this.point, {this.allowed = true});
  final GeoPoint? point;
  final bool allowed;
  @override
  Future<LocationPermissionStatus> ensurePermission() async =>
      allowed ? LocationPermissionStatus.granted : LocationPermissionStatus.denied;
  @override
  Future<LocationPermissionStatus> checkPermission() => ensurePermission();
  @override
  Future<GeoPoint?> getCurrentPosition() async => point;
  @override
  Stream<GeoPoint> watchPosition({int distanceFilterMetres = 300}) => const Stream.empty();
}

Future<void> _pump(WidgetTester tester, _Api api, Widget child, {DeviceLocationGateway? place}) async {
  tester.view.physicalSize = const Size(1080, 2880); // 360 x 960 dp (the page's extra buttons now sit in view under the title) phone
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      if (place != null) deviceLocationGatewayProvider.overrideWithValue(place),
    ],
    child: MaterialApp(home: child),
  ));
  await tester.pumpAndSettle();
}

const _menu = {
  'items': [
    {'id': 'p1', 'name': 'Chicken skinless', 'unit': 'kg', 'price_paise': 24000, 'item_no': 12, 'available': true},
    {'id': 'p2', 'name': 'Eggs', 'unit': 'pcs', 'price_paise': 600, 'item_no': 3, 'available': true},
    {'id': 'p3', 'name': 'Mutton', 'unit': 'kg', 'price_paise': 75000, 'item_no': 21, 'available': false},
  ],
};

Object? _common(String method, String path) {
  if (path == '/api/shops/b1') return {'name': 'Test Chicken Centre'};
  if (path == '/api/me/payment-methods') return {'methods': []};
  return null;
}

void main() {
  testWidgets('bill: tap the tiles (kg goes 1, 1½), next, Cash -> one real bill and the big ✓', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/menu')) return _menu;
      if (path.endsWith('/quick-bill')) {
        return {'id': 'inv1', 'number': 'B1/26-27/000007', 'totals': {'grand_total_paise': 36600}, 'pending_paise': 0};
      }
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxBillStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxBillSteps1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxStepBar')), findsOneWidget);
    expect(find.text('What did they take?'), findsOneWidget);
    expect(find.byKey(const Key('askodoxBillTile-p3')), findsNothing, reason: 'sold out today');
    await tester.tap(find.byKey(const Key('askodoxBillTile-p1')));
    await tester.tap(find.byKey(const Key('askodoxBillTile-p1')));
    await tester.tap(find.byKey(const Key('askodoxBillTile-p2')));
    await tester.pump();
    expect(find.text('1½'), findsOneWidget);
    expect(find.text('Cash · ₹366'), findsOneWidget, reason: 'the way of paying is right here (owner 2026-12-16)');
    await tester.tap(find.byKey(const Key('askodoxBillStepsNext')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillSteps2')), findsOneWidget);
    expect(find.text('How did they pay?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillPayCash')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/businesses/b1/quick-bill']! as Map;
    expect(body['method'], 'cash');
    expect(body['advance_paise'], 36600);
    expect((body['lines'] as List).first,
        {'item_no': 12, 'name': 'Chicken skinless', 'amount_paise': 36000, 'rate_paise': 24000, 'qty_milli': 1500});
    expect((body['lines'] as List)[1], {'item_no': 3, 'name': 'Eggs', 'amount_paise': 600, 'rate_paise': 600, 'qty_milli': 1000});
    expect(find.byKey(const Key('askodoxBillSteps3')), findsOneWidget);
    expect(find.byKey(const Key('askodoxStepDone')), findsOneWidget);
    expect(find.text('Bill B1/26-27/000007 · cash'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillStepsNew')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillSteps1')), findsOneWidget);
    expect(find.text('1½'), findsNothing);
  });

  testWidgets('an "ask the price" item: the tile asks this sale\'s price once, then bills at it (never Rs 0)', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/menu')) {
        return {
          'items': [
            {'id': 'p9', 'name': 'Induction Stove', 'price_paise': 0, 'ask_price': true, 'unit': 'pcs', 'item_no': 9,
             'available': true},
          ],
        };
      }
      if (path.endsWith('/quick-bill')) {
        return {'id': 'inv9', 'number': 'B1/26-27/000010', 'totals': {'grand_total_paise': 4200000}, 'pending_paise': 0};
      }
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxBillStepsScreen(businessId: 'b1'));
    expect(find.textContaining('Ask the price'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillTile-p9')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxPosAskPrice')), '42000');
    await tester.tap(find.byKey(const Key('askodoxPosAskPriceOk')));
    await tester.pumpAndSettle();
    expect(find.text('Cash · ₹42,000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillStepsNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillPayCash')));
    await tester.pumpAndSettle();
    final lines = (api.calls['POST /api/pos/businesses/b1/quick-bill']! as Map)['lines'] as List;
    expect(lines.single, {'item_no': 9, 'name': 'Induction Stove', 'amount_paise': 4200000, 'rate_paise': 4200000, 'qty_milli': 1000});
  });

  testWidgets('calculator bill (owner 2026-11-26): qty x rate rows are added to the bill and billed as real lines', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/menu')) return _menu;
      if (path.endsWith('/quick-bill')) {
        return {'id': 'inv3', 'number': 'B1/26-27/000009', 'totals': {'grand_total_paise': 5500}, 'pending_paise': 0};
      }
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxBillStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxBillStepsCalc')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxBillCalcName-0')), 'Rope');
    await tester.enterText(find.byKey(const Key('askodoxBillCalcQty-0')), '2');
    await tester.enterText(find.byKey(const Key('askodoxBillCalcRate-0')), '12.50');
    await tester.tap(find.byKey(const Key('askodoxBillCalcAddRow')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxBillCalcQty-1')), '3');
    await tester.enterText(find.byKey(const Key('askodoxBillCalcRate-1')), '10');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillCalcTotal')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxBillCalcTotal'))).data, '₹55');
    await tester.tap(find.byKey(const Key('askodoxBillCalcOk')));
    await tester.pumpAndSettle();
    expect(find.text('Cash · ₹55'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillStepsNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillPayCash')));
    await tester.pumpAndSettle();
    final lines = (api.calls['POST /api/pos/businesses/b1/quick-bill']! as Map)['lines'] as List;
    expect(lines[0], {'name': 'Rope', 'amount_paise': 2500, 'qty_milli': 2000, 'rate_paise': 1250});
    expect(lines[1], {'name': 'Item', 'amount_paise': 3000, 'qty_milli': 3000, 'rate_paise': 1000});
  });

  testWidgets('bill by voice: "12 number 2, UPI" fills the tile and pre-selects Online -- nothing is billed by itself',
      (tester) async {
    final api = _Api((method, path, body) => path.endsWith('/desk/menu') ? _menu : (_common(method, path) ?? {}));
    await _pump(tester, api, const AskodoxBillStepsScreen(businessId: 'b1'));
    tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic)).onWords('12 number 2, UPI', true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillSteps2')), findsOneWidget);
    expect(find.text('You said'), findsOneWidget);
    expect(find.text('₹480'), findsOneWidget);
    expect(api.calls.keys.where((k) => k.endsWith('/quick-bill')), isEmpty);
    await tester.tap(find.byKey(const Key('askodoxStepBack')));
    await tester.pumpAndSettle();
    expect(find.text('2'), findsWidgets);
  });

  testWidgets('bill with no items yet: type the amount, then Due asks the name and the pay date', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/menu')) return {'items': []};
      if (path.endsWith('/quick-bill')) {
        return {'id': 'inv2', 'number': 'B1/26-27/000008', 'totals': {'grand_total_paise': 50000}, 'pending_paise': 50000};
      }
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxBillStepsScreen(businessId: 'b1'));
    expect(find.text('How much?'), findsOneWidget);
    for (final k in ['5', '00']) {
      await tester.tap(find.byKey(Key('askodoxStepKey-$k')));
      await tester.pump();
    }
    expect(find.text('Cash · ₹500'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillStepsNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillPayDue')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxBillDueName')), 'Ravi');
    await tester.tap(find.byKey(const Key('askodoxBillDueOk')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/businesses/b1/quick-bill']! as Map;
    expect(body['name'], 'Ravi');
    expect(body['advance_paise'], 0);
    expect(body['lines'], [
      {'name': '', 'amount_paise': 50000},
    ]);
    expect(api.calls.keys.any((k) => k.startsWith('PUT /api/pos/businesses/b1/dues/inv2/date')), isTrue);
    expect(find.byKey(const Key('askodoxBillSteps3')), findsOneWidget);
    expect(find.textContaining('Due ₹500'), findsOneWidget);
  });

  testWidgets('bill (no old page): GST shop rate on typed lines, payment sound yes -> app, PDF, paper bill, change with yes / no / stop',
      (tester) async {
    var posts = 0;
    final api = _Api((method, path, body) {
      if (path.endsWith('/desk/menu')) return {'items': []};
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'registration_type': 'regular'};
      if (path.endsWith('/payment-alerts/events')) {
        return {
          'events': [
            {'id': 'ev1', 'amount_paise': 50000, 'source_app': 'com.phonepe.app', 'source_label': 'PhonePe'},
          ],
        };
      }
      if (path.endsWith('/quick-bill')) {
        posts++;
        return posts == 1
            ? {'id': 'inv9', 'number': 'B1/26-27/000009', 'totals': {'grand_total_paise': 50000}, 'pending_paise': 0}
            : {
                'id': 'inv10',
                'number': 'B1/26-27/000010',
                'totals': {'grand_total_paise': 50000},
                'pending_paise': 0,
                'revised_from': 'B1/26-27/000009',
              };
      }
      if (path.endsWith('/paper')) return {'bill_kind': 'online', 'paper_lines': [], 'status': 'issued'};
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxBillStepsScreen(businessId: 'b1'));
    for (final k in ['5', '00']) {
      await tester.tap(find.byKey(Key('askodoxStepKey-$k')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('askodoxBillStepsNext')));
    await tester.pumpAndSettle();
    // A registered shop: the typed line takes the shop's own GST rate (never a GST on / off switch).
    expect(find.byKey(const Key('askodoxBillStepsGst')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillStepsGst-500')));
    await tester.pump();
    // A ₹500 payment sound came on PhonePe: one yes makes the online bill with that app.
    expect(find.byKey(const Key('askodoxBillStepsSound')), findsOneWidget);
    expect(find.textContaining('PhonePe'), findsWidgets);
    await tester.tap(find.byKey(const Key('askodoxBillStepsSoundYes')));
    await tester.pumpAndSettle();
    var body = api.calls['POST /api/pos/businesses/b1/quick-bill']! as Map;
    expect(body['method'], 'phonepe');
    expect(body['rate_bp'], 500);
    expect(body.containsKey('revise_of'), isFalse);
    expect(find.byKey(const Key('askodoxBillSteps3')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBillStepsPdf')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxPaperBill')), 200);
    expect(find.byKey(const Key('askodoxPaperBill')), findsOneWidget);

    // Change this bill: the lines come back; a pay tap asks yes / change / no with both totals first.
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxBillStepsEdit')), -200);
    await tester.tap(find.byKey(const Key('askodoxBillStepsEdit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillStepsRevising')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillStepsNext')));
    await tester.pumpAndSettle();
    // The same sound is offered again; "no" hides it for good.
    await tester.tap(find.byKey(const Key('askodoxBillStepsSoundNo')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxBillStepsSound')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxBillPayCash')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillReviseTotals')), findsOneWidget);
    expect(find.textContaining('B1/26-27/000009'), findsWidgets);
    await tester.tap(find.byKey(const Key('askodoxBillReviseEdit')));
    await tester.pumpAndSettle();
    expect(posts, 1, reason: 'సరిచెయ్యి = keep changing, nothing billed');
    expect(find.byKey(const Key('askodoxBillSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillPayCash')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillReviseStop')), findsOneWidget, reason: 'the old Stop key lives on కాదు');
    await tester.tap(find.byKey(const Key('askodoxBillReviseNo')));
    await tester.pumpAndSettle();
    expect(posts, 1, reason: 'కాదు = the old bill stays');
    expect(find.byKey(const Key('askodoxBillSteps3')), findsOneWidget);
    expect(find.text('Bill B1/26-27/000009 · online'), findsOneWidget);

    await tester.tap(find.byKey(const Key('askodoxBillStepsEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillStepsNext')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillStepsSound')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxBillPayCash')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillReviseYes')));
    await tester.pumpAndSettle();
    expect(posts, 2);
    body = api.calls['POST /api/pos/businesses/b1/quick-bill']! as Map;
    expect(body['revise_of'], 'inv9');
    expect(body['method'], 'cash');
    expect(find.byKey(const Key('askodoxBillStepsRevised')), findsOneWidget);
  });

  testWidgets('dues: who -> how much (keypad, quick ₹1,000) -> received; the money goes on the oldest bill first',
      (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/dues')) {
        return {
          'total_paise': 150000,
          'people': [
            {
              'name': 'Ramesh',
              'last4': '4321',
              'due_paise': 150000,
              'oldest': '2026-11-10',
              'bills': [
                {'id': 'i2', 'number': 'B/2', 'local_date': '2026-11-15', 'due_paise': 100000, 'total_paise': 100000},
                {'id': 'i1', 'number': 'B/1', 'local_date': '2026-11-10', 'due_paise': 50000, 'total_paise': 50000},
              ],
            },
          ],
        };
      }
      if (path.endsWith('/settle')) return {'due_paise': 0};
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxDuesStepsScreen(businessId: 'b1'));
    expect(find.text('Who paid?'), findsOneWidget);
    expect(find.text('₹1,500'), findsWidgets);
    await tester.tap(find.byKey(const Key('askodoxDuesStepsPerson-Ramesh-4321')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDuesSteps2')), findsOneWidget);
    expect(find.text('How much did they pay?'), findsOneWidget);
    // The whole due is only a suggestion: typing replaces it (was ₹1,500 + "200" = ₹15,00,200).
    for (final k in ['2', '00']) {
      await tester.ensureVisible(find.byKey(Key('askodoxStepKey-$k')));
      await tester.pump();
      await tester.tap(find.byKey(Key('askodoxStepKey-$k')));
      await tester.pump();
    }
    expect(find.text('₹200'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxStepQuick-1000')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxStepQuick-1000')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxDuesStepsGot')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/bills/i1/settle']! as Map)['amount_paise'], 50000);
    expect((api.calls['POST /api/pos/businesses/b1/bills/i2/settle']! as Map)['amount_paise'], 50000);
    expect(find.byKey(const Key('askodoxDuesSteps3')), findsOneWidget);
    expect(find.text('₹1,000 received'), findsOneWidget);
    expect(find.text('Still due ₹500'), findsOneWidget);
  });

  testWidgets('dues: bill by bill marks one chosen bill paid after yes; no picks the way again, stop saves nothing',
      (tester) async {
    var settled = false;
    final api = _Api((method, path, body) {
      if (path.endsWith('/dues')) {
        return {
          'total_paise': settled ? 100000 : 150000,
          'people': [
            {
              'name': 'Ramesh',
              'last4': '4321',
              'due_paise': settled ? 100000 : 150000,
              'oldest': '2026-11-10',
              'bills': [
                {'id': 'i2', 'number': 'B/2', 'local_date': '2026-11-15', 'due_paise': 100000, 'total_paise': 100000},
                if (!settled) {'id': 'i1', 'number': 'B/1', 'local_date': '2026-11-10', 'due_paise': 50000, 'total_paise': 80000},
              ],
            },
          ],
        };
      }
      if (path.endsWith('/settle')) {
        settled = true;
        return {'due_paise': 0};
      }
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxDuesStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxDuesStepsPerson-Ramesh-4321')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDuesStepsByBill')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDuesStepsBill-i2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDuesStepsBill-i1')));
    await tester.pumpAndSettle();
    // The way it came, then stop: nothing is written.
    await tester.tap(find.byKey(const Key('askodoxBillSettle-cash')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettleStop')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.endsWith('/settle')), isEmpty);
    // Again: no -> the way again -> yes writes that one bill only, with no amount (= its whole due).
    await tester.tap(find.byKey(const Key('askodoxDuesStepsByBill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDuesStepsBill-i1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettle-cash')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettleNo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettle-phonepe')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettleYes')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.endsWith('/settle')), ['POST /api/pos/businesses/b1/bills/i1/settle']);
    expect((api.calls['POST /api/pos/businesses/b1/bills/i1/settle']! as Map)['pay'], 'phonepe');
    expect((api.calls['POST /api/pos/businesses/b1/bills/i1/settle']! as Map).containsKey('amount_paise'), isFalse);
    // Still on the same person, with the rest due suggested; one bill left = no "bill by bill".
    expect(find.byKey(const Key('askodoxDuesSteps2')), findsOneWidget);
    expect(find.text('₹1,000'), findsWidgets);
    expect(find.byKey(const Key('askodoxDuesStepsByBill')), findsNothing);
  });

  testWidgets('check-in: one round button from the person\'s own day (in -> leaving -> done)', (tester) async {
    AskodoxJson? me;
    final api = _Api((method, path, body) {
      if (path.endsWith('/attendance/today')) {
        return {'boss': true, 'people': [], 'settings': {'start_time': '09:00'}, 'me': me};
      }
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxCheckInStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxCheckInSteps1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCheckInStepsGo-in')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCheckInStepsLeave')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    me = {'in_at': '2026-11-22T09:02:00+05:30', 'out_at': null, 'status': 'P'};
    await _pump(tester, api, const AskodoxCheckInStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxCheckInStepsGo-out')), findsOneWidget, reason: 'the owner checked in: now "leaving"');
    expect(find.byKey(const Key('askodoxCheckInStepsLeave')), findsNothing);
    await tester.pumpWidget(const SizedBox());

    me = {'in_at': '2026-11-22T09:02:00+05:30', 'out_at': '2026-11-22T21:10:00+05:30', 'status': 'P'};
    await _pump(tester, api, const AskodoxCheckInStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxCheckInStepsFinished')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('check-in (owner 2026-11-23): location off, far away, no shop pin and fake GPS each stop it in words',
      (tester) async {
    var pin = <String, Object?>{'lat': 16.3650, 'lng': 80.8470};
    final sent = <Object?>[];
    final api = _Api((method, path, body) {
      if (path.endsWith('/attendance/today')) return {'boss': true, 'people': [], 'settings': {'start_time': '09:00'}, 'me': null};
      if (path.endsWith('/attendance/settings') && method == 'GET') {
        return {'radius_m': 150, 'require_location': true, 'require_live_face': true, 'outside_needs_ok': true, 'pin': pin};
      }
      if (path.endsWith('/attendance/settings') && method == 'PUT') {
        pin = {'lat': (body as Map)['pin_lat'], 'lng': body['pin_lng']};
        return {'radius_m': 150, 'require_location': true, 'require_live_face': false, 'pin': pin};
      }
      if (path.endsWith('/attendance/check')) {
        sent.add(body);
        return {'in_at': '2026-11-23T09:01:00+05:30', 'status': 'P', 'distance_m': 0, 'far': false, 'method': 'device_lock'};
      }
      return _common(method, path) ?? {};
    });
    // location off
    await _pump(tester, api, const AskodoxCheckInStepsScreen(businessId: 'b1'), place: _Place(null, allowed: false));
    await tester.tap(find.byKey(const Key('askodoxCheckInStepsGo-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCheckInOpenLocation')), findsOneWidget);
    expect(sent, isEmpty, reason: 'nothing is marked without a place');
    await tester.pumpWidget(const SizedBox());
    // 2.3 km away: ask the owner or go back -- never marked silently
    await _pump(tester, api, const AskodoxCheckInStepsScreen(businessId: 'b1'), place: _Place(const GeoPoint(16.385, 80.847)));
    await tester.tap(find.byKey(const Key('askodoxCheckInStepsGo-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCheckInAskOwner')), findsOneWidget);
    expect(find.textContaining('2.2 km'), findsOneWidget);
    // owner 2026-12-27: why it was refused is seen -- the shop, the metres that count, and where I stand
    final far = tester.widget<AskodoxStillMap>(find.byKey(const Key('askodoxCheckInMapFar')));
    expect((far.at, far.other, far.metres), (const LatLng(16.3650, 80.8470), const LatLng(16.385, 80.847), 150.0));
    await tester.pumpWidget(const SizedBox());
    // fake GPS: sent as such -- the server refuses and tells the owner
    await _pump(tester, api, const AskodoxCheckInStepsScreen(businessId: 'b1'),
        place: _Place(const GeoPoint(16.3651, 80.8471, mocked: true)));
    await tester.tap(find.byKey(const Key('askodoxCheckInStepsGo-in')));
    await tester.pumpAndSettle();
    expect((sent.last as Map)['mocked'], isTrue);
    await tester.pumpWidget(const SizedBox());
    // no shop pin yet, the owner is in the shop: "yes, this is the shop" sets it once
    pin = {};
    await _pump(tester, api, const AskodoxCheckInStepsScreen(businessId: 'b1'), place: _Place(const GeoPoint(16.3651, 80.8471)));
    await tester.tap(find.byKey(const Key('askodoxCheckInStepsGo-in')));
    await tester.pumpAndSettle();
    expect(tester.widget<AskodoxStillMap>(find.byKey(const Key('askodoxCheckInMapHere'))).at, const LatLng(16.3651, 80.8471));
    await tester.tap(find.byKey(const Key('askodoxCheckInPinHere')));
    await tester.pumpAndSettle();
    expect(pin['lat'], 16.3651);
    expect(api.calls.keys, contains('PUT /api/pos/businesses/b1/attendance/settings'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('day close: online right? -> drawer cash -> asked once -> closed, sent on WhatsApp from ✓', (tester) async {
    var closed = false;
    final api = _Api((method, path, body) {
      final day = {
        'invoices': 5,
        'sales_paise': 500000,
        'tax_paise': 0,
        'credit_notes_paise': 12000,
        'note': 'UPI / card / bank amounts are what the cashier confirmed; match them with your bank statement.',
        'payments': {
          'cash': {'net_paise': 300000},
          'upi': {'net_paise': 200000},
        },
        'closed': closed ? {'counted_cash_paise': 300000, 'expected_cash_paise': 300000, 'difference_paise': 0} : null,
      };
      if (path.contains('/day/')) return day;
      if (path.endsWith('/day-close')) {
        closed = true;
        return {...day, 'closed': {'counted_cash_paise': 300000, 'expected_cash_paise': 300000, 'difference_paise': 0}};
      }
      return _common(method, path) ?? {};
    });
    await _pump(tester, api, const AskodoxDayStepsScreen(businessId: 'b1'));
    expect(find.text('Is the online money right?'), findsOneWidget);
    expect(find.text('₹2,000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDayStepsOnlineOk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDaySteps2')), findsOneWidget);
    for (final k in ['3', '0', '0', '0']) {
      await tester.tap(find.byKey(Key('askodoxStepKey-$k')));
      await tester.pump();
    }
    expect(find.text('Exact ✓'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDayStepsClose')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.endsWith('/day-close')), isEmpty, reason: 'closing is final: it asks first');
    await tester.tap(find.byKey(const Key('askodoxDayStepsConfirm')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/day-close']! as Map)['counted_cash_paise'], 300000);
    expect(find.byKey(const Key('askodoxDaySteps3')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDayStepsClosed')), findsOneWidget);
    expect(find.text('Cash drawer exact ✓'), findsOneWidget);
    // The old page's lines: credit notes, the server's expected cash, its note.
    expect(find.text('Credit notes (returns) ₹120'), findsOneWidget);
    expect(find.text('Expected cash ₹3,000 · counted ₹3,000'), findsOneWidget);
    expect(find.byKey(const Key('askodoxDayStepsNote')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    // A day already closed opens straight on the ✓.
    await _pump(tester, api, const AskodoxDayStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxDaySteps3')), findsOneWidget);
  });
}
