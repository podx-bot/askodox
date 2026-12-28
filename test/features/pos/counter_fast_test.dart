// Owner 2026-12-16 (Samsung, Counter bill): the fast bill on the page he uses, and a delivery finished in one sheet.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart' show askodoxSignedApiProvider;
import 'package:podx/features/fast_bill/delivery_apps.dart';
import 'package:podx/features/fast_bill/delivery_live_logic.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/fast_bill/fast_bill_logic.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/home/presentation/question_mic.dart' show AskodoxQuestionMic;
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/pos_commands.dart';
import 'package:podx/features/pos/presentation/pos_counter_orders.dart';
import 'package:podx/features/pos/presentation/pos_sale_screen.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CounterApi implements ApiClient {
  CounterApi({required this.tables});
  final List<Map<String, Object?>> tables;
  final calls = <String>[];
  bool down = false;
  final deliveries = <Map<String, Object?>>[];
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
    if (path.endsWith('/desk/deliveries')) return {'deliveries': deliveries, 'shop_pin': {'lat': 16.36, 'lng': 80.84}};
    if (path.endsWith('/desk/fast-order')) {
      final b = body! as Map;
      if (b['kind'] == 'delivery') {
        deliveries.insert(0, {
          'order_id': 'dsk1', 'job_id': 'dlv1', 'token': 5, 'order_no': 1, 'total_paise': 1000, 'state': 'asking', 'asking': ['Ravi'],
          'seconds_left': 20, 'rider': '', 'rider_phone': '', 'place': b['address'] ?? '', 'customer_phone': b['phone'] ?? '',
          'collect_paise': b['pay'] == 'cash' ? 0 : 1000, 'money_mode': '', 'share_text': 'track',
        });
      }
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
  List<Map<String, String>>? phoneApps;

  Future<void> pump(WidgetTester tester, {List<Map<String, Object?>> tables = const []}) async {
    AskodoxFastBillDesk.resetForTests();
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(380, 780); // a phone
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    whatsapp.clear();
    api = CounterApi(tables: [...tables]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 't')),
        askodoxPhoneAppsProvider.overrideWithValue(() async => phoneApps),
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

  /// The 3 seconds in which it can be taken back, then the answer and the first look at the live deliveries.
  Future<void> sent(WidgetTester tester) async {
    await tester.pump(askodoxFastOrderHold + const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// The next look at the server.
  Future<void> look(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(milliseconds: 100));
  }

  String line(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('askodoxDeliveryLine-dsk1'))).data!;

  testWidgets('delivery is two taps: Delivery, Cash; no sheet, no number, the page is free and the card follows it (owner 2026-12-17)',
      (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    expect(find.byType(AskodoxCounterDelivery), findsNothing, reason: 'nothing opens over the page');
    await tester.tap(find.byKey(const Key('askodoxPosDeliveryCash')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(total(tester), '₹0.00', reason: 'the next customer can be billed at once');
    await sent(tester);
    final order = api.body('/desk/fast-order');
    expect((order['kind'], order['pay'], order.containsKey('phone'), order.containsKey('rider')), ('delivery', 'cash', false, false));
    expect(line(tester), 'Asking Ravi');
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing, reason: 'one card, not two');
    expect(find.byKey(const Key('askodoxPosOnTheWay')), findsNothing);

    api.deliveries.first.addAll({'state': 'picked', 'rider': 'Ravi', 'rider_phone': '9400000802', 'minutes': 6});
    await look(tester);
    expect(line(tester), 'Ravi is on the way · about 6 min');
    expect(find.text('1 on the way'), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeliveryCall-dsk1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeliverySay-dsk1')), findsOneWidget, reason: 'the place can be said now too');
    await tester.tap(find.byKey(const Key('askodoxDeliveryShare-dsk1')));
    await tester.pump();

    api.deliveries.first.addAll({'state': 'done'});
    await look(tester);
    expect(line(tester), startsWith('Delivered · Ravi'));
    await tester.tap(find.byKey(const Key('askodoxDeliveryClose-dsk1')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxDeliveryLive')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('another number said on the delivery row is another person: the first home never goes along (owner 2026-12-27)', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    void say(String words) => tester.widget<AskodoxQuestionMic>(find.byKey(const Key('askodoxPosDeliverySay'))).onText(words);
    say('Temple street 9400000801');
    await tester.pump();
    say('9400000899');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxPosDeliveryCash')));
    await sent(tester);
    final order = api.body('/desk/fast-order');
    expect((order['phone'], order['address'] ?? '', order['lat']), ('9400000899', '', null));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('nobody is free: Rapido / ask again are on the card; the outside app is finished by hand', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tester.tap(find.byKey(const Key('askodoxPosDeliveryThere')));
    await sent(tester);
    expect(api.body('/desk/fast-order')['pay'], '');
    api.deliveries.first.addAll({'state': 'nobody', 'asking': <String>[]});
    await look(tester);
    expect(line(tester), 'None of your people is free');
    String question() => tester.widget<Text>(find.byKey(const Key('askodoxDeliveryQuestion-dsk1'))).data!;
    expect(question(), 'Shall I open Rapido?');
    expect(find.byKey(const Key('askodoxDeliveryApp-porter-dsk1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeliveryNo-dsk1')));
    await tester.pump();
    expect(question(), 'Shall I open Porter?', reason: 'no = the next app');
    await tester.ensureVisible(find.byKey(const Key('askodoxDeliveryAskAgain-dsk1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxDeliveryAskAgain-dsk1')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.calls, contains('POST /api/pos/businesses/b1/desk/orders/dsk1/ride'));
    api.deliveries.first.addAll({'state': 'picked', 'rider': 'Rapido'});
    await look(tester);
    await tester.ensureVisible(find.byKey(const Key('askodoxDeliveryGot-dsk1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxDeliveryGot-dsk1')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.body('/desk/orders/dsk1/advance')['stage'], 'delivered');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a delivery taken back in time sends nothing and fills the page again', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tester.tap(find.byKey(const Key('askodoxPosDeliveryUpi')));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byKey(const Key('askodoxFastBillChange')));
    await tester.pumpAndSettle();
    expect(total(tester), '₹10.00');
    expect(find.byKey(const Key('askodoxPosDeliveryCash')), findsOneWidget);
    expect(api.calls.where((c) => c.endsWith('/desk/fast-order')), isEmpty);
  });

  testWidgets('number / map: an earlier customer, the money there sends it', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tap(tester, 'askodoxPosDeliveryMore');
    await tap(tester, 'askodoxCounterKnown-9400000811');
    expect(find.textContaining('Main road, Temple'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const Key('askodoxCounterSend')));
    await tester.pump(const Duration(milliseconds: 500));
    await sent(tester);
    final order = api.body('/desk/fast-order');
    expect((order['phone'], order['lat'], order['pay']), ('9400000811', 16.37, ''));
    expect(tester.takeException(), isNull);
  });

  group('an old pin never goes with another place (owner 2026-12-27)', () {
    Future<Map<String, Object?>> sendAfter(WidgetTester tester, Future<void> Function() change) async {
      await pump(tester);
      await tap(tester, 'askodoxPosProduct-tea');
      await tap(tester, 'askodoxCounterKind-delivery');
      await tap(tester, 'askodoxPosDeliveryMore');
      await tap(tester, 'askodoxCounterKnown-9400000811');
      await change();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.byKey(const Key('askodoxCounterSend')));
      await tester.pump(const Duration(milliseconds: 500));
      await sent(tester);
      expect(tester.takeException(), isNull);
      return api.body('/desk/fast-order');
    }

    Future<void> say(WidgetTester tester, String words) async {
      tester.widget<AskodoxQuestionMic>(find.byKey(const Key('askodoxCounterSayPlace'))).onText(words);
      await tester.pumpAndSettle();
    }

    testWidgets('another place is said', (tester) async {
      final order = await sendAfter(tester, () => say(tester, 'Gandhi nagar 3rd line'));
      expect((order['phone'], order['address'], order.containsKey('lat')), ('9400000811', 'Gandhi nagar 3rd line', false));
    });

    testWidgets('the same place with a door number keeps it', (tester) async {
      final order = await sendAfter(tester, () => say(tester, '4-12 Main road, Temple'));
      expect((order['address'], order['lat']), ('4-12 Main road, Temple', 16.37));
    });

    testWidgets('another number is said: the first customer is forgotten', (tester) async {
      final order = await sendAfter(tester, () => say(tester, '94000 00899'));
      expect((order['phone'], '${order['address'] ?? ''}', order.containsKey('lat')), ('9400000899', '', false));
    });

    // The place came back with the sheet: Change within the hold, or an order that did not go.
    Future<Map<String, Object?>> sendAfterChange(WidgetTester tester, String words) => sendAfter(tester, () async {
          await tester.pump(const Duration(milliseconds: 500));
          await tester.tap(find.byKey(const Key('askodoxCounterSend')));
          await tester.pump(const Duration(milliseconds: 500));
          await tester.tap(find.byKey(const Key('askodoxFastBillChange')));
          await tester.pumpAndSettle();
          expect(api.calls.where((c) => c.endsWith('/desk/fast-order')), isEmpty);
          await tap(tester, 'askodoxPosDeliveryMore');
          expect(find.descendant(of: find.byType(AskodoxCounterDelivery), matching: find.textContaining('Main road, Temple')), findsOneWidget);
          await say(tester, words);
        });

    testWidgets('Change, then another number: not to the first customer', (tester) async {
      final order = await sendAfterChange(tester, '94000 00899');
      expect((order['phone'], '${order['name'] ?? ''}', '${order['address'] ?? ''}', order.containsKey('lat')), ('9400000899', '', '', false));
    });

    testWidgets('Change, then the same number again: their home stays', (tester) async {
      final order = await sendAfterChange(tester, '94000 00811');
      expect((order['phone'], order['name'], order['address'], order['lat']), ('9400000811', 'Latha', 'Main road, Temple', 16.37));
    });

    testWidgets('another place is typed: the still map goes with the pin', (tester) async {
      final order = await sendAfter(tester, () async {
        await tap(tester, 'askodoxCounterPlace');
        expect(find.byType(AskodoxMap), findsOneWidget);
        await tester.enterText(find.byKey(const Key('askodoxCounterAddress')), 'Market street');
        await tester.pumpAndSettle();
        expect(find.byType(AskodoxMap), findsNothing);
      });
      expect((order['address'], order.containsKey('lat')), ('Market street', false));
    });

    testWidgets('shown on the map: it opens at the shop, the pin goes with the order', (tester) async {
      final order = await sendAfter(tester, () async {
        await tap(tester, 'askodoxCounterPhoneChange');
        await tap(tester, 'askodoxCounterPlace');
        await tester.ensureVisible(find.byKey(const Key('askodoxCounterMap')));
        await tester.tap(find.byKey(const Key('askodoxCounterMap')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final picker = find.byType(AskodoxMapPinPicker);
        expect(tester.widget<AskodoxMapPinPicker>(picker).center, (16.36, 80.84));
        Navigator.of(tester.element(picker)).pop(const AskodoxPlace(latitude: 16.39, longitude: 80.88, label: 'Bus stand'));
        await tester.pumpAndSettle();
      });
      expect((order['address'], order['lat'], order['lng']), ('Bus stand', 16.39, 80.88));
    });
  });

  testWidgets('the live card: "about here" for a guess, and the place is shown on the map with one small button', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tester.tap(find.byKey(const Key('askodoxPosDeliveryCash')));
    await sent(tester);
    expect(find.byKey(const Key('askodoxDeliveryAbout-dsk1')), findsNothing);
    final button = find.byKey(const Key('askodoxDeliveryPin-dsk1'));
    Future<AskodoxMapPinPicker> open() async {
      await tester.ensureVisible(button);
      await tester.pump();
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return tester.widget<AskodoxMapPinPicker>(find.byType(AskodoxMapPinPicker));
    }

    Future<Map<String, Object?>> choose(AskodoxPlace place) async {
      Navigator.of(tester.element(find.byType(AskodoxMapPinPicker))).pop(place);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return api.body('/desk/orders/dsk1/place');
    }

    expect((await open()).center, (16.36, 80.84), reason: "nobody has it yet: the shop's own pin");
    expect(await choose(const AskodoxPlace(latitude: 16.39, longitude: 80.88, label: '16.39000, 80.88000')),
        {'text': 'The place shown on the map', 'lat': 16.39, 'lng': 80.88});

    api.deliveries.first.addAll({
      'state': 'picked', 'rider': 'Ravi', 'rider_phone': '9400000802', 'place': 'Bus stand', 'drop_guess': true,
      'shop': {'lat': 16.36, 'lng': 80.84}, 'drop': {'lat': 16.40, 'lng': 80.84},
    });
    await look(tester);
    expect(find.byKey(const Key('askodoxDeliveryAbout-dsk1')), findsOneWidget);
    expect((await open()).initial?.latitude, 16.40, reason: 'corrected from the guess');
    expect(await choose(const AskodoxPlace(latitude: 16.41, longitude: 80.85, label: 'Bus stand road')), {'text': '', 'lat': 16.41, 'lng': 80.85},
        reason: 'the words that were said stay');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('number / map: a person can be chosen; Stop sends nothing', (tester) async {
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tap(tester, 'askodoxPosDeliveryMore');
    await tap(tester, 'askodoxCounterDeliveryStop');
    expect(find.byType(AskodoxCounterDelivery), findsNothing);
    expect(api.calls.where((c) => c.endsWith('/desk/fast-order')), isEmpty);
    await tap(tester, 'askodoxPosDeliveryMore');
    await tap(tester, 'askodoxCounterRider');
    await tap(tester, 'askodoxCounterRider-r1');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.ensureVisible(find.byKey(const Key('askodoxCounterPaid-cash')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxCounterPaid-cash')));
    await tester.pump(const Duration(milliseconds: 500));
    await sent(tester);
    final order = api.body('/desk/fast-order');
    expect((order['rider'], order['pay'], order.containsKey('rider_label')), ('r1', 'cash', false));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a delivery with no answer waits under the same id and goes again', (tester) async {
    await pump(tester);
    api.down = true;
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tester.tap(find.byKey(const Key('askodoxPosDeliveryCash')));
    await sent(tester);
    final first = api.body('/desk/fast-order')['client_txn_id'];
    expect(total(tester), '₹0.00', reason: 'it may have arrived: not made a second time by hand');
    expect(find.textContaining('waiting for the internet'), findsOneWidget);
    api.down = false;
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.body('/desk/fast-order')['client_txn_id'], first);
    expect(find.textContaining('waiting for the internet'), findsNothing);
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

  test('the items and the place are told apart in one sentence', () {
    const items = [
      AskodoxPosItemRef(id: 'tea', name: 'Tea', nameTe: 'టీ', unit: 'cup', itemNo: 1),
      AskodoxPosItemRef(id: 'idli', name: 'Idli', nameTe: 'ఇడ్లీ', unit: 'plate', itemNo: 2),
    ];
    final got = askodoxSplitBillPlace('2 idli railway station cash', items)!;
    expect((got.bill.lines.single.item.id, got.bill.lines.single.qtyMilli, got.place, got.bill.pay), ('idli', 2000, 'railway station', 'cash'));
    expect(askodoxSplitBillPlace('2 idli cash', items)!.place, '');
    expect(askodoxSplitBillPlace('railway station cash', items), isNull, reason: 'no item in it');
  });

  test('what is said when a delivery moves', () {
    Map<String, Object?> row(String state, {String rider = 'Raju', int collect = 3000, String money = 'cash'}) =>
        {'state': state, 'rider': rider, 'collect_paise': collect, 'money_mode': money, 'asking': ['Raju']};
    expect(askodoxDeliverySaid('asking:Raju', row('given'), 'te'), 'Raju తీసుకెళ్తున్నారు');
    expect(askodoxDeliverySaid('given:Raju', row('picked'), 'te'), isNull, reason: 'said once');
    expect(askodoxDeliverySaid('picked:Raju', row('done'), 'te'), 'డెలివరీ అయింది. Raju 30 రూపాయలు క్యాష్ తీసుకున్నారు');
    expect(askodoxDeliverySaid('picked:Raju', row('done', collect: 0), 'te'), 'డెలివరీ అయింది');
    expect(askodoxDeliverySaid('picked:Raju', row('done', money: 'upi'), 'en'), 'Delivered', reason: 'UPI at the door is for the shop to check');
    expect(askodoxDeliverySaid(null, row('asking'), 'te'), isNull);
    expect(askodoxDeliverySaid(null, row('nobody', rider: ''), 'te', outside: 'Porter'), 'మీ వాళ్ళు ఎవరూ ఖాళీగా లేరు. Porter తెరవనా?');
    expect(askodoxDeliverySaid(null, row('nobody', rider: ''), 'te', outside: 'Rapido', install: true), endsWith('Rapido ఇన్‌స్టాల్ చేయనా?'));
    expect(askodoxDeliverySaid(null, row('nobody', rider: ''), 'te'), 'మీ వాళ్ళు ఎవరూ ఖాళీగా లేరు.', reason: 'nothing to open = no question');
    for (final l in ['te', 'hi', 'ta', 'kn', 'ml', 'mr', 'bn', 'gu', 'pa', 'or', 'ur', 'en']) {
      final said = askodoxDeliverySaid('picked:Raju', row('done'), l)!;
      expect(said, allOf(contains('30'), contains('Raju'), isNot(contains('@')), isNot(contains('#'))), reason: l);
    }
  });

  test('only the delivery apps on this phone are offered, the last one booked first', () {
    final on = askodoxDeliveryAppsOn([
      {'label': 'Zomato', 'package': 'com.application.zomato'},
      {'label': 'Borzo', 'package': 'some.borzo.app'},
      {'label': 'Uber', 'package': 'com.ubercab'},
      {'label': 'Porter', 'package': 'com.theporter.android.customerapp'},
    ]);
    expect([for (final a in on) a.id], ['porter', 'uber', 'borzo']);
    expect(on.last.package, 'some.borzo.app');
    final apps = AskodoxDeliveryApps(found: on, last: 'uber');
    expect(apps.ask()!.id, 'uber');
    expect(apps.ask({'uber'})!.id, 'porter');
    expect(apps.ask({'uber', 'porter', 'borzo'}), isNull);
    const none = AskodoxDeliveryApps(found: []);
    expect(none.none, isTrue);
    expect(none.ask()!.id, 'rapido');
    expect(none.ask({'install'}), isNull);
    expect(const AskodoxDeliveryApps(found: [], stopInstall: true).ask(), isNull);
    expect(const AskodoxDeliveryApps().ask()!.id, 'rapido', reason: 'the phone did not say: open it, else its store page');
  });

  testWidgets('only the app on this phone is asked: opened, asked when back, booked', (tester) async {
    phoneApps = [
      {'label': 'Porter', 'package': 'com.theporter.android.customerapp'},
      {'label': 'Clock', 'package': 'x.clock'},
    ];
    const device = MethodChannel('com.askodox.app/device');
    final opened = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async {
      if (call.method == 'openPackage') opened.add((call.arguments as Map)['package']);
      return true;
    });
    addTearDown(() {
      phoneApps = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null);
    });
    await pump(tester);
    await tap(tester, 'askodoxPosProduct-tea');
    await tap(tester, 'askodoxCounterKind-delivery');
    await tester.tap(find.byKey(const Key('askodoxPosDeliveryThere')));
    await sent(tester);
    api.deliveries.first.addAll({'state': 'nobody', 'asking': <String>[]});
    await look(tester);
    String question() => tester.widget<Text>(find.byKey(const Key('askodoxDeliveryQuestion-dsk1'))).data!;
    expect(question(), 'Shall I open Porter?');
    expect(find.byKey(const Key('askodoxDeliveryApp-rapido-dsk1')), findsNothing, reason: 'not on this phone');
    await tester.tap(find.byKey(const Key('askodoxDeliveryYes-dsk1')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(question(), 'Is it booked in Porter?');
    expect(opened, ['com.theporter.android.customerapp']);
    await tester.tap(find.byKey(const Key('askodoxDeliveryYes-dsk1')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(api.body('/desk/orders/dsk1/advance')['assignee'], 'Porter');
    expect(tester.takeException(), isNull);
  });

  test('new tables leave out the names already there', () {
    expect(askodoxNewTableNames(3, ['t2']), ['T1', 'T3']);
  });
}
