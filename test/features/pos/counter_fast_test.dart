// Owner 2026-12-16 (Samsung, Counter bill): the fast bill on the page he uses, and a delivery finished in one sheet.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/fast_bill/fast_bill_logic.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/pos_commands.dart';
import 'package:podx/features/pos/presentation/pos_counter_orders.dart';
import 'package:podx/features/pos/presentation/pos_sale_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CounterApi implements ApiClient {
  CounterApi({required this.tables});
  final List<Map<String, Object?>> tables;
  final calls = <String>[];
  bool down = false;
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
    if (path.endsWith('/desk/fast-order')) {
      final b = body! as Map;
      final paid = b['pay'] == 'cash';
      return {
        'token': b['kind'] == 'takeaway' ? 7 : 0,
        'riders': 'asked',
        'place_known': b['lat'] != null,
        'problems': const <Object?>[],
        'order': {
          'id': 'dsk1', 'customer_phone': b['phone'], 'address': b['address'],
          'invoice': paid ? {'id': 'inv7', 'number': 'A7', 'total_paise': 1000, 'balance_paise': 0} : null,
        },
        'job': b['kind'] == 'delivery'
            ? {'id': 'dlv1', 'label': '#1', 'share_text': 'track', 'km': 1.2, 'minutes': 5, 'asks': [{'label': 'Ravi'}]}
            : null,
      };
    }
    if (path.endsWith('/invoices')) return {'id': 'inv1', 'number': 'A1', 'totals': {'grand_total_paise': 3000}};
    return <String, Object?>{};
  }

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add('$method $path');
    if (method == 'POST') bodies[path] = body;
    if (down && path.endsWith('/desk/fast-order')) return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'no net'));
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
  final whatsapp = <(String, String)>[];

  Future<void> pump(WidgetTester tester, {List<Map<String, Object?>> tables = const []}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(380, 780); // a phone
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    whatsapp.clear();
    api = CounterApi(tables: [...tables]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        askodoxCounterWhatsAppProvider.overrideWithValue((phone, text) async {
          whatsapp.add((phone, text));
          return true;
        }),
      ],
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
    await tap(tester, 'askodoxCounterKind-dine_in'); // the question comes at once
    await tap(tester, 'askodoxCounterTablesMake-2');
    expect(api.tables.map((t) => t['name']), ['T1', 'T2']);
    await tap(tester, 'askodoxCounterTable-t2');
    await tester.pump(askodoxFastHold);
    await tester.pumpAndSettle();
    expect(api.body('/desk/fast-order')['table_id'], 't2');
  });

  testWidgets('a parcel is two taps: Parcel, Cash; the page is free at once, the token comes on the card', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-takeaway');
    await tester.tap(find.byKey(const Key('askodoxPosParcelCash')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('askodoxFastBillCard')), findsOneWidget);
    expect(total(tester), '₹0.00');
    await tester.pump(askodoxFastOrderHold + const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final sent = api.body('/desk/fast-order');
    expect((sent['kind'], sent['pay'], sent['source']), ('takeaway', 'cash', 'counter'));
    expect(sent['items'], [
      {'product_id': 'tea', 'qty': 1.0, 'price_paise': 1000}
    ]);
    expect(find.byKey(const Key('askodoxFastBillToken')), findsOneWidget);
    expect(find.text('Token 7'), findsOneWidget);
    expect(api.calls.where((c) => c.endsWith('/invoices')), isEmpty, reason: 'one order, not a second bill');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a parcel taken back in time sends nothing and fills the page again', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-takeaway');
    await tester.tap(find.byKey(const Key('askodoxPosParcelLater')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('askodoxFastBillChange')));
    await tester.pumpAndSettle();
    expect(total(tester), '₹10.00');
    expect(find.byKey(const Key('askodoxPosParcelCash')), findsOneWidget);
    expect(api.calls.where((c) => c.endsWith('/desk/fast-order')), isEmpty);
  });

  testWidgets('delivery: a known customer, one tap on the money sends; then WhatsApp on their chat and the minutes', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tap(tester, 'askodoxCounterKnown-9400000811');
    expect(find.textContaining('Main road, Temple'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCounterMap')), findsNothing, reason: 'the place is decided; Change opens it');
    await tester.pump(const Duration(milliseconds: 500));
    await tap(tester, 'askodoxCounterSend');
    final order = api.body('/desk/fast-order');
    expect((order['phone'], order['lat'], order['pay']), ('9400000811', 16.37, ''));
    expect(order.containsKey('rider'), isFalse, reason: 'ASKODOX asks the shop people by itself');
    expect(find.textContaining('Ravi'), findsOneWidget);
    await tap(tester, 'askodoxCounterReady-10');
    expect(api.body('/desk/orders/dsk1/not-ready')['minutes'], 10);
    await tap(tester, 'askodoxCounterTrackShare');
    expect(whatsapp, [('9400000811', 'track')]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delivery to a new number: no address is asked, a person can be chosen', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    for (final d in '9876543210'.split('')) {
      await tester.tap(find.descendant(of: find.byType(AskodoxCounterDelivery), matching: find.byKey(Key('askodoxPadKey-$d'))));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('marks it on the link'), findsOneWidget);
    await tap(tester, 'askodoxCounterRider');
    await tap(tester, 'askodoxCounterRider-r1');
    await tester.pump(const Duration(milliseconds: 500));
    await tap(tester, 'askodoxCounterPaid-cash');
    final order = api.body('/desk/fast-order');
    expect((order['phone'], order['rider'], order['pay']), ('9876543210', 'r1', 'cash'));
    expect(find.textContaining('mark your place'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delivery with NO phone number: the money buttons are there at once, one tap sends (owner 2026-12-17)',
      (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    expect(find.byKey(const Key('askodoxCounterSayPlace')), findsOneWidget, reason: 'the place can be said, not typed');
    expect(find.byKey(const Key('askodoxCounterDeliveryStop')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tap(tester, 'askodoxCounterSend');
    final order = api.body('/desk/fast-order');
    expect((order['kind'], order['phone'], order['pay']), ('delivery', '', ''));
    expect(find.text('Send the customer the link'), findsOneWidget, reason: 'no number: the link goes by the share list');
    expect(tester.takeException(), isNull);
  });

  testWidgets('delivery: Stop closes the sheet and sends nothing', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tap(tester, 'askodoxCounterDeliveryStop');
    expect(find.byType(AskodoxCounterDelivery), findsNothing);
    expect(api.calls.where((c) => c.endsWith('/desk/fast-order')), isEmpty);
  });

  testWidgets('a delivery with no answer waits under the same id and goes again; the next bill starts empty', (tester) async {
    await pump(tester);
    api.down = true;
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tap(tester, 'askodoxCounterKnown-9400000811');
    await tester.pump(const Duration(milliseconds: 500));
    await tap(tester, 'askodoxCounterSend');
    final first = api.body('/desk/fast-order')['client_txn_id'];
    expect(total(tester), '₹0.00', reason: 'it may have arrived: not made a second time by hand');
    expect(find.textContaining('waiting for the net'), findsOneWidget);
    api.down = false;
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(api.body('/desk/fast-order')['client_txn_id'], first);
    expect(find.textContaining('waiting for the net'), findsNothing);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    expect(find.byKey(const Key('askodoxCounterPhoneChange')), findsNothing, reason: 'the earlier customer is not filled in');
  });

  test('"parcel" / "delivery 98480 22338" are heard beside the items', () {
    const items = [AskodoxPosItemRef(id: 'tea', name: 'Tea', nameTe: 'టీ', unit: 'cup', itemNo: 1)];
    expect(askodoxHearOrderWay('2 టీ పార్సిల్ క్యాష్', items), (kind: 'takeaway', phone: '', rest: '2 టీ క్యాష్'));
    expect(askodoxHearOrderWay('2 tea delivery 98480 22338', items), (kind: 'delivery', phone: '9848022338', rest: '2 tea'));
    expect(askodoxHearOrderWay('2 tea cash', items).kind, '');
    const box = [AskodoxPosItemRef(id: 'c', name: 'Parcel cover', nameTe: '', unit: 'pcs', itemNo: 2)];
    expect(askodoxHearOrderWay('2 parcel cover', box).kind, '', reason: 'an item of this shop');
  });

  test('the number and the place are heard in what the cashier said', () {
    expect(askodoxHearDeliverySaid('98480 22338 Gandhi nagar 3rd line'), (phone: '9848022338', place: 'Gandhi nagar 3rd line'));
    expect(askodoxHearDeliverySaid('delivery to Temple street'), (phone: '', place: 'Temple street'));
    expect(askodoxHearDeliverySaid('ఫోన్ +91 9876543210, గాంధీ నగర్ మూడో లైన్'), (phone: '9876543210', place: 'గాంధీ నగర్ మూడో లైన్'));
    expect(askodoxHearDeliverySaid('  '), (phone: '', place: ''));
  });

  test('new tables leave out the names already there', () {
    expect(askodoxNewTableNames(3, ['t2']), ['T1', 'T3']);
  });
}
