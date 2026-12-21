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
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api implements ApiClient {
  final calls = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path) async {
    calls.add('$method $path');
    final Object reply = switch (path) {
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
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path);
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
}
