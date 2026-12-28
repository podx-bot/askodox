// Owner 2026-12-11 ("అవును, మొత్తం 60 మార్చండి"): "అంతే" in the chat no longer sends a shop order by itself -- the
// menu card asks "పంపాలా?" with a yes / no / stop row, and the order goes only on the yes (made-up shop and items).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/home/application/chat_shop_cart.dart';
import 'package:podx/features/home/presentation/chat_confirm_row.dart';
import 'package:podx/features/home/presentation/chat_shop_menu_card.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api implements ApiClient {
  _Api({this.assist, this.mine = const []});
  final Map<String, Object?> Function()? assist;
  final List<Map<String, Object?>> mine;
  final calls = <String>[];
  Object? placed;

  Future<ApiResult<T>> _go<T>(String method, String path) async {
    calls.add('$method $path');
    final Object reply = switch (path) {
      '/api/pos/order-desk/mine' => {'orders': mine},
      '/api/pos/order-desk/assist' when assist != null => assist!(),
      '/api/pos/order-desk/assist' => {
          'confirm': true,
          'add': [
            {'product_id': 'p1', 'qty': 2},
          ],
          'reply': 'సరే.',
        },
      '/api/pos/order-desk/orders' => {'id': 'o1', 'status': 'placed'},
      _ => <String, Object?>{},
    };
    return ApiSuccess(reply as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) {
    if (path.endsWith('/order-desk/orders')) placed = body;
    return _go('POST', path);
  }
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

const _card = <String, Object?>{
  'business_id': 'b1',
  'name': 'Sri Ram Tiffins',
  'code': 'ABC123',
  'open': true,
  'modes': ['takeaway'],
  'items': [
    {'id': 'p1', 'name': 'Idli', 'price_paise': 4000, 'available': true},
  ],
};

void main() {
  test('only a bare yes / change / no answers the row; longer words go to the AI', () {
    expect(askodoxBareConfirmAnswer('అవును'), AskodoxConfirmAnswer.yes);
    expect(askodoxBareConfirmAnswer('yes'), AskodoxConfirmAnswer.yes);
    expect(askodoxBareConfirmAnswer('కాదు'), AskodoxConfirmAnswer.no);
    expect(askodoxBareConfirmAnswer('సరిచెయ్యి'), AskodoxConfirmAnswer.edit);
    expect(askodoxBareConfirmAnswer('change'), AskodoxConfirmAnswer.edit);
    expect(askodoxBareConfirmAnswer('बदलें'), AskodoxConfirmAnswer.edit);
    // A heard "stop" is a కాదు (owner 2026-12-20: no ఆపు in the app; people may still say it).
    expect(askodoxBareConfirmAnswer('ఆపు'), AskodoxConfirmAnswer.no); // heard-word
    expect(askodoxBareConfirmAnswer('stop'), AskodoxConfirmAnswer.no);
    expect(askodoxBareConfirmAnswer('yes but which shop is cheaper for idli today?'), isNull);
  });

  testWidgets('"అంతే" asks "send it?"; nothing is ordered until the yes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final container = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(
              path: '/',
              builder: (_, __) => const Scaffold(
                  body: SingleChildScrollView(child: AskodoxChatShopMenuCard(card: _card, te: true)))),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    final cart = container.read(askodoxChatShopCartProvider);
    expect(cart, isNotNull, reason: 'the card publishes its cart to the chat box');

    final said = await cart!.hear('రెండు ఇడ్లీ, అంతే');
    await tester.pump();
    expect(said, contains('పంపాలా?'), reason: 'the chat asks, it does not send');
    expect(api.calls.where((c) => c.endsWith('/order-desk/orders')), isEmpty);
    expect(container.read(askodoxChatShopCartProvider)!.confirmOpen, isTrue);
    expect(find.byKey(const Key('askodoxChatConfirm-cart-yes')), findsOneWidget);
    // The three answers: అవును / సరిచెయ్యి / కాదు (no ఆపు button).
    expect(find.text('సరిచెయ్యి'), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatConfirm-cart-edit')), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatConfirm-cart-stop')), findsNothing);

    await tester.tap(find.byKey(const Key('askodoxChatConfirm-cart-yes')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls.where((c) => c.endsWith('/order-desk/orders')), hasLength(1), reason: 'sent on the yes');
  });

  testWidgets('the change answer never places the order: tapped or handed over, the list stays to be changed', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final container = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxChatShopMenuCard(card: _card, te: true)))),
    ));
    await tester.pumpAndSettle();
    await container.read(askodoxChatShopCartProvider)!.hear('రెండు ఇడ్లీ, అంతే');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('askodoxChatConfirm-cart-edit')));
    await tester.tap(find.byKey(const Key('askodoxChatConfirm-cart-edit')));
    await tester.pumpAndSettle();
    expect(find.text('ఇక్కడే మార్చి మళ్ళీ పంపండి.'), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatConfirm-cart-yes')), findsNothing, reason: 'the question is closed');
    expect(container.read(askodoxChatShopCartProvider)!.count, 2, reason: 'the list is kept');
    await container.read(askodoxChatShopCartProvider)!.answer!(AskodoxConfirmAnswer.edit);
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.endsWith('/order-desk/orders')), isEmpty);
  });

  testWidgets('"put in cart" moves the picked items into the one cart from many shops, no order is placed',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Api();
    final container = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(
              path: '/',
              builder: (_, __) => const Scaffold(
                  body: SingleChildScrollView(child: AskodoxChatShopMenuCard(card: _card, te: true)))),
          GoRoute(path: '/cart', builder: (_, __) => const Scaffold(body: Text('CART PAGE'))),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxChatShopMenuToCart')), findsNothing, reason: 'nothing picked yet');
    await tester.tap(find.byKey(const Key('askodoxChatShopMenuAdd-p1')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxChatShopMenuToCart')));
    await tester.tap(find.byKey(const Key('askodoxChatShopMenuToCart')));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c == 'POST /api/me/cart/items'), hasLength(1));
    expect(api.calls.where((c) => c.endsWith('/order-desk/orders')), isEmpty, reason: 'the cart pays later, once');
    expect(find.byKey(const Key('askodoxChatShopMenuInCart')), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatShopMenuToCart')), findsNothing, reason: 'the picked items moved out');
    await tester.tap(find.text('కార్ట్ చూడు'));
    await tester.pumpAndSettle();
    expect(find.text('CART PAGE'), findsOneWidget);
  });

  Future<ProviderContainer> pumpDelivery(WidgetTester tester, _Api api) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [
          GoRoute(
              path: '/',
              builder: (_, __) => Scaffold(
                  body: SingleChildScrollView(
                      child: AskodoxChatShopMenuCard(card: {
                ..._card,
                'modes': const ['takeaway', 'delivery'],
              }, te: false)))),
          GoRoute(path: '/order-desk', builder: (_, __) => const Scaffold(body: Text('ORDER PAGE'))),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxChatShopMenuKind-delivery')));
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('a delivery finishes in the chat: the place is asked, said, shown, and the order goes on the yes', (tester) async {
    var line = 0;
    final api = _Api(assist: () => line++ == 0
        ? {'confirm': true, 'add': [{'product_id': 'p1', 'qty': 2}], 'reply': 'ok'}
        : <String, Object?>{'reply': 'not on the menu'});
    final container = await pumpDelivery(tester, api);
    AskodoxChatShopCart cart() => container.read(askodoxChatShopCartProvider)!;
    expect(await cart().hear('two idli, that is all'), contains('Where should it come?'));
    await tester.pumpAndSettle();
    expect(cart().confirmOpen, isFalse, reason: 'nothing to say yes to without a place');
    expect(await cart().hear('how much is delivery?'), isNull, reason: 'a question is never an address');
    final ask = await cart().hear('4-12 Gandhi Road, Vuyyuru');
    await tester.pumpAndSettle();
    expect(ask, allOf(contains('4-12 Gandhi Road, Vuyyuru'), contains('Send it?')));
    expect(api.placed, isNull);
    expect(await cart().answer!(AskodoxConfirmAnswer.yes), 'Order sent.');
    await tester.pumpAndSettle();
    expect((api.placed! as Map)['kind'], 'delivery');
    expect((api.placed! as Map)['address'], '4-12 Gandhi Road, Vuyyuru');
    expect(find.text('ORDER PAGE'), findsNothing);
  });

  testWidgets('the last delivery place is filled in; new words drop its old map pin', (tester) async {
    final api = _Api(mine: const [
      {'id': 'o8', 'kind': 'takeaway', 'address': ''},
      {'id': 'o7', 'kind': 'delivery', 'address': '1-2 Old Street, Vuyyuru', 'landmark': 'Temple', 'lat': 16.3, 'lng': 80.8},
    ]);
    final container = await pumpDelivery(tester, api);
    expect(find.text('1-2 Old Street, Vuyyuru'), findsOneWidget);
    expect(await container.read(askodoxChatShopCartProvider)!.hear('two idli, that is all'), contains('1-2 Old Street'));
    await tester.enterText(find.byKey(const Key('askodoxChatShopMenuAddress')), '9-9 New Street, Vuyyuru');
    await tester.pumpAndSettle();
    await container.read(askodoxChatShopCartProvider)!.answer!(AskodoxConfirmAnswer.yes);
    await tester.pumpAndSettle();
    expect((api.placed! as Map)['address'], '9-9 New Street, Vuyyuru');
    expect((api.placed! as Map)['lat'], isNull);
    expect((api.placed! as Map)['landmark'], '');
  });

  testWidgets('the map opens on the marked place; 0,0 of an older order is no place', (tester) async {
    await pumpDelivery(tester, _Api(mine: const [
      {'id': 'o7', 'kind': 'delivery', 'address': '1-2 Old Street, Vuyyuru', 'lat': 16.3, 'lng': 80.8},
    ]));
    await tester.tap(find.byKey(const Key('askodoxChatShopMenuPin')));
    await tester.pumpAndSettle();
    final picker = tester.widget<AskodoxMapPinPicker>(find.byType(AskodoxMapPinPicker));
    expect((picker.initial?.latitude, picker.initial?.longitude), (16.3, 80.8));
    Navigator.of(tester.element(find.byType(AskodoxMapPinPicker)))
        .pop(const AskodoxPlace(latitude: 16.36123, longitude: 80.84123, label: '16.36123, 80.84123'));
    await tester.pumpAndSettle();
    expect(find.text('The place shown on the map'), findsOneWidget, reason: 'the exact numbers are not an address');

    await pumpDelivery(tester, _Api(mine: const [
      {'id': 'o7', 'kind': 'delivery', 'address': '1-2 Old Street, Vuyyuru', 'lat': 0, 'lng': 0},
    ]));
    expect(find.text('1-2 Old Street, Vuyyuru'), findsOneWidget);
    expect(find.text('Show on the map'), findsOneWidget);
  });
}
