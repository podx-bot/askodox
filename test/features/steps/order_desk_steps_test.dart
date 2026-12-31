import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/order_desk_steps_screen.dart';
import 'package:podx/shared/maps/askodox_map.dart';

/// Owner 2026-11-25: Menu & order in 3 steps (made-up data only).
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

Future<void> _pump(WidgetTester tester, _Api api, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp.router(
      routerConfig: GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => home),
        GoRoute(path: '/order-desk/track/:oid', builder: (_, s) => Text('TRACK ${s.pathParameters['oid']}')),
      ]),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

/// The person marks a place on the big map.
Future<void> _mark(WidgetTester tester, String mapKey, double lat, double lng, String label) async {
  await tester.ensureVisible(find.byKey(Key(mapKey)));
  await tester.tap(find.byKey(Key(mapKey)));
  await tester.pumpAndSettle();
  Navigator.of(tester.element(find.byType(AskodoxMapPinPicker))).pop(AskodoxPlace(latitude: lat, longitude: lng, label: label));
  await tester.pumpAndSettle();
}

Map<String, Object?> _shop({List<String> modes = const ['dine_in', 'takeaway']}) => {
      'open': true,
      'business': {'id': 'b1', 'name': 'Test Hotel', 'gst': false},
      'modes': modes,
      'menu': [
        {'id': 'idli', 'name': 'Idli', 'price_paise': 3000, 'unit': 'plate', 'available': true, 'menu_group': 'Tiffin'},
        {'id': 'dosa', 'name': 'Dosa', 'price_paise': 5000, 'unit': 'pcs', 'available': true, 'menu_group': 'Tiffin'},
        {'id': 'tea', 'name': 'Tea', 'price_paise': 1000, 'unit': 'cup', 'available': false, 'menu_group': 'Drinks'},
      ],
      'last_items': <Object>[],
    };

void main() {
  testWidgets('menu & order: tap items, choose the way, ONE Send order', (tester) async {
    final api = _Api((m, path, b) {
      if (m == 'POST' && path.endsWith('/order-desk/orders')) return {'id': 'o7'};
      if (path.endsWith('/resolve')) return _shop();
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1'));
    expect(find.byKey(const Key('askodoxOrderDeskSteps')), findsOneWidget);
    expect(find.text('What would you like?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsItem-idli')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsItem-idli')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsItem-dosa')));
    await tester.pump();
    expect(find.text('×2'), findsOneWidget);
    expect(find.textContaining('3 items'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsNext')));
    await tester.pump();
    expect(find.text('How do you want it?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsKind-takeaway')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsNext')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxOrderDeskStepsTotal')), findsOneWidget);
    expect(find.text('₹110.00'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsSend')));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/order-desk/orders'] as Map;
    expect(sent['kind'], 'takeaway');
    expect(sent['items'], [
      {'product_id': 'idli', 'qty': 2.0},
      {'product_id': 'dosa', 'qty': 1.0},
    ]);
    expect(find.text('TRACK o7'), findsOneWidget);
  });

  testWidgets('menu & order: one way only skips the second question; a cart from the chat opens the last step', (tester) async {
    final api = _Api((m, path, b) => path.endsWith('/resolve') ? _shop(modes: const ['takeaway']) : <String, Object?>{});
    await _pump(tester, api, const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1', kind: 'takeaway', cart: 'idli:2'));
    expect(find.byKey(const Key('askodoxOrderDeskStepsTotal')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderDeskStepsSend')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxStepBack')));
    await tester.pump();
    expect(find.text('What would you like?'), findsOneWidget);
    expect(find.text('×2'), findsOneWidget);
  });

  testWidgets('menu & order (owner 2026-12-31): an item filmed all round has its own button, the others none', (tester) async {
    final shop = _shop();
    (shop['menu']! as List<Object?>)[1] = {'id': 'dosa', 'name': 'Table', 'price_paise': 5000, 'unit': 'pcs', 'available': true, 'turn': 'ab12'};
    final api = _Api((m, path, b) => path.endsWith('/resolve') ? shop : <String, Object?>{});
    await _pump(tester, api, const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1'));
    expect(find.byKey(const Key('askodoxOrderDeskStepsTurn-dosa')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderDeskStepsTurn-idli')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('menu & order: a closed shop shows its message and no button', (tester) async {
    final api = _Api((m, path, b) => {'open': false, 'message': 'Closed now. Opens at 7 AM.', 'business': {'name': 'Test Hotel'}});
    await _pump(tester, api, const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1'));
    expect(find.byKey(const Key('askodoxOrderDeskStepsClosed')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderDeskStepsNext')), findsNothing);
  });

  testWidgets('menu & order (owner 2026-11-26): item photos lead the rows; "Try it" only where the shop kit offers it', (tester) async {
    Map<String, Object?> shop(String tryOn) => {
          ..._shop(),
          'try_on': tryOn,
          'menu': [
            {'id': 'shirt', 'name': 'Shirt', 'price_paise': 49900, 'unit': 'pcs', 'available': true, 'has_photo': true},
            {'id': 'belt', 'name': 'Belt', 'price_paise': 19900, 'unit': 'pcs', 'available': true, 'has_photo': false},
          ],
        };
    Future<void> pumpWith(String tryOn) async {
      final api = _Api((m, path, b) => path.endsWith('/resolve') ? shop(tryOn) : <String, Object?>{});
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
          appConfigProvider.overrideWithValue(AppConfig(
              environment: AppEnvironment.development,
              backendProvider: BackendProvider.mock,
              apiBaseUrl: Uri.parse('https://api.example.test'),
              storageUrl: null,
              authSettings: const {'otpEnabled': 'false'},
              mapsProvider: 'mock',
              loggingLevel: LoggingLevel.none)),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(routes: [
            GoRoute(path: '/', builder: (_, __) => const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1')),
            GoRoute(
                path: '/try-on',
                builder: (_, s) => Text('TRYON ${s.uri.queryParameters['mode']} ${s.uri.queryParameters['name']} ${s.uri.queryParameters['image']}')),
          ]),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    await pumpWith('on_me');
    expect(find.byKey(const Key('askodoxStepRowPhoto')), findsOneWidget, reason: 'only the item that has a photo');
    expect(find.byKey(const Key('askodoxOrderDeskStepsTry-shirt')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderDeskStepsTry-belt')), findsNothing, reason: 'no photo, nothing to try');
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsTry-shirt')));
    await tester.pumpAndSettle();
    expect(find.text('TRYON on_me Shirt https://api.example.test/api/pos/shops/b1/photo/product/shirt'), findsOneWidget);
  });

  testWidgets('menu & order: a shop whose kit offers no try-on shows photos but no "Try it"', (tester) async {
    final api = _Api((m, path, b) => path.endsWith('/resolve')
        ? {
            ..._shop(),
            'try_on': '',
            'menu': [
              {'id': 'shirt', 'name': 'Shirt', 'price_paise': 49900, 'unit': 'pcs', 'available': true, 'has_photo': true}
            ],
          }
        : <String, Object?>{});
    await _pump(tester, api, const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1'));
    expect(find.byKey(const Key('askodoxOrderDeskStepsTry-shirt')), findsNothing);
  });

  testWidgets('menu & order: visit count + your usual (tap = one), shop stars, group chips, item stars; no old page', (tester) async {
    final shop = _shop();
    shop['welcome'] = {'text': 'Welcome back, Ravi!', 'visits_this_month': 4, 'favourite': 'Dosa'};
    shop['business'] = {'id': 'b1', 'name': 'Test Hotel', 'gst': false, 'rating': {'average': 4.4, 'count': 21}};
    (shop['menu'] as List)[0] = {
      'id': 'idli', 'name': 'Idli', 'price_paise': 3000, 'unit': 'plate', 'available': true, 'menu_group': 'Tiffin',
      'rating': {'average': 4.8, 'count': 9},
    };
    (shop['menu'] as List)[2] = {'id': 'tea', 'name': 'Tea', 'price_paise': 1000, 'unit': 'cup', 'available': true, 'menu_group': 'Drinks'};
    final api = _Api((m, path, b) => path.endsWith('/resolve') ? shop : <String, Object?>{});
    await _pump(tester, api, const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back, Ravi!'), findsOneWidget);
    expect(find.textContaining('Visit 4 this month · Your usual: Dosa'), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderDeskStepsShopRow')), findsOneWidget);
    expect(find.textContaining('★ 4.8 (9)'), findsOneWidget);
    // The usual adds one with a tap.
    await tester.tap(find.byKey(const Key('askodoxOrderWelcome')));
    await tester.pump();
    expect(find.text('×1'), findsOneWidget);
    // Group chips show one menu group.
    expect(find.byKey(const Key('askodoxOrderMenuTabs')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsGroup-Drinks')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxOrderDeskStepsItem-tea')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderDeskStepsItem-idli')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsGroup-all')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxOrderDeskStepsItem-idli')), findsOneWidget);
    // The header menu holds no old page any more.
    expect(find.byKey(const Key('askodoxOrderDeskStepsShop')), findsOneWidget);
    expect(find.text('Old page'), findsNothing);
  });

  group('the delivery place (owner 2026-12-27)', () {
    Future<_Api> open(WidgetTester tester, {List<Map<String, Object?>> mine = const [], String kind = 'delivery'}) async {
      final api = _Api((m, path, b) {
        if (m == 'POST' && path.endsWith('/order-desk/orders')) return {'id': 'o7'};
        if (path.endsWith('/resolve')) return _shop(modes: const ['takeaway', 'delivery']);
        if (path.endsWith('/order-desk/mine')) return {'orders': mine};
        return <String, Object?>{};
      });
      await _pump(tester, api, AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:b1', kind: kind, cart: 'idli:2'));
      await tester.pumpAndSettle();
      return api;
    }

    Future<Map<Object?, Object?>> send(WidgetTester tester, _Api api) async {
      await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsNext')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsSend')));
      await tester.pumpAndSettle();
      return api.calls['POST /api/pos/order-desk/orders'] as Map;
    }

    const last = [
      {'id': 'o1', 'kind': 'delivery', 'address': '1-2 Old Street, Vuyyuru', 'landmark': 'Temple', 'lat': 16.3, 'lng': 80.8},
    ];

    testWidgets('the last delivery place is filled in with its pin, seen again before the send, and sent', (tester) async {
      final api = await open(tester, mine: last);
      expect(find.text('1-2 Old Street, Vuyyuru'), findsOneWidget);
      expect(find.byType(AskodoxMap), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsNext')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxOrderDeskStepsTo')), findsOneWidget);
      expect(find.text('1-2 Old Street, Vuyyuru'), findsOneWidget, reason: 'never sent unseen');
      await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsSend')));
      await tester.pumpAndSettle();
      final sent = api.calls['POST /api/pos/order-desk/orders'] as Map;
      expect((sent['address'], sent['landmark'], sent['lat'], sent['lng']), ('1-2 Old Street, Vuyyuru', 'Temple', 16.3, 80.8));
    });

    testWidgets('another address drops the old pin and the old landmark', (tester) async {
      final api = await open(tester, mine: last);
      await tester.enterText(find.byKey(const Key('askodoxOrderDeskStepsAddress')), '9-9 New Street, Gudivada');
      await tester.pumpAndSettle();
      expect(find.byType(AskodoxMap), findsNothing);
      final sent = await send(tester, api);
      expect((sent['address'], sent['landmark'], sent['lat'], sent['lng']), ('9-9 New Street, Gudivada', '', null, null));
    });

    testWidgets('a place far away on the map takes the old address with it; a small move keeps it', (tester) async {
      var api = await open(tester, mine: last);
      await _mark(tester, 'askodoxOrderDeskStepsPin', 16.3005, 80.8005, 'Temple corner');
      expect(find.text('1-2 Old Street, Vuyyuru'), findsOneWidget);
      expect((await send(tester, api))['lat'], 16.3005);

      api = await open(tester, mine: last);
      await _mark(tester, 'askodoxOrderDeskStepsPin', 16.43, 80.99, 'Bus stand, Gudivada');
      expect(find.text('1-2 Old Street, Vuyyuru'), findsNothing);
      // The box holds the new place's words now (it used to be left empty): a house number goes in front of them.
      await tester.enterText(find.byKey(const Key('askodoxOrderDeskStepsAddress')), '5-5, Bus stand, Gudivada');
      await tester.pumpAndSettle();
      final sent = await send(tester, api);
      expect((sent['address'], sent['landmark'], sent['lat'], sent['lng']), ('5-5, Bus stand, Gudivada', '', 16.43, 80.99));
    });

    testWidgets('the old home never goes out under another pin: without an old pin, or with something added, the person is asked', (tester) async {
      const noPin = [
        {'id': 'o1', 'kind': 'delivery', 'address': '1-2 Old Street, Vuyyuru', 'landmark': 'Temple', 'lat': null, 'lng': null},
      ];
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(Key('askodoxFilledAddress$key')));
        await tester.pumpAndSettle();
      }

      (Object?, Object?, Object?, Object?) place(Map<Object?, Object?> sent) => (sent['address'], sent['landmark'], sent['lat'], sent['lng']);

      var api = await open(tester, mine: noPin);
      await _mark(tester, 'askodoxOrderDeskStepsPin', 16.43, 80.99, 'Bus stand, Gudivada');
      await tap('No');
      expect(place(await send(tester, api)), ('The place shown on the map', '', 16.43, 80.99));

      api = await open(tester, mine: noPin);
      await _mark(tester, 'askodoxOrderDeskStepsPin', 16.3, 80.8, 'Old Street');
      await tap('Yes');
      expect(find.byType(AskodoxMap), findsOneWidget);
      expect(place(await send(tester, api)), ('1-2 Old Street, Vuyyuru', 'Temple', 16.3, 80.8));

      // The old order had a pin, something was added to its words, and the place moved far away.
      api = await open(tester, mine: last);
      await tester.enterText(find.byKey(const Key('askodoxOrderDeskStepsAddress')), 'Flat 3, 1-2 Old Street, Vuyyuru');
      await tester.pumpAndSettle();
      await _mark(tester, 'askodoxOrderDeskStepsPin', 16.43, 80.99, 'Bus stand, Gudivada');
      // Change = show it again on the map; that place has a name.
      await tap('Edit');
      Navigator.of(tester.element(find.byType(AskodoxMapPinPicker))).pop(const AskodoxPlace(latitude: 16.44, longitude: 80.98, label: 'Market, Gudivada'));
      await tester.pumpAndSettle();
      await tap('No');
      expect(place(await send(tester, api)), ('Market, Gudivada', '', 16.44, 80.98));

      // Nothing added: the map's own words take the place of the old ones, nothing is asked.
      api = await open(tester, mine: last);
      await _mark(tester, 'askodoxOrderDeskStepsPin', 16.43, 80.99, 'Bus stand, Gudivada');
      expect(find.byKey(const Key('askodoxFilledAddressYes')), findsNothing);
      expect(place(await send(tester, api)), ('Bus stand, Gudivada', '', 16.43, 80.99));
    });

    testWidgets('0,0 of an older order is no pin; a takeaway sends no home', (tester) async {
      final api = await open(tester, mine: const [
        {'id': 'o1', 'kind': 'delivery', 'address': '1-2 Old Street, Vuyyuru', 'lat': 0, 'lng': 0},
      ]);
      expect(find.byType(AskodoxMap), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxOrderDeskStepsKind-takeaway')));
      await tester.pumpAndSettle();
      final sent = await send(tester, api);
      expect((sent['kind'], sent['address'], sent['lat'], sent['lng']), ('takeaway', '', null, null));
    });

    testWidgets('a person who only takes away is never asked about their last home', (tester) async {
      final api = await open(tester, mine: last, kind: 'takeaway');
      expect(api.calls.containsKey('GET /api/pos/order-desk/mine'), isFalse);
    });
  });
}
