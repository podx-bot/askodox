import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/shop_ready/shop_ready_screen.dart';

/// Owner 2027-01-01: ASKODOX fills the whole shop, the owner says one yes (made-up data only).
class _Api implements ApiClient {
  _Api(this.list);
  Map<String, Object?> list;
  final posts = <Map<String, Object?>>[];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(list as T);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    posts.add(Map<String, Object?>.from(body! as Map));
    return ApiSuccess({
      'added': [
        {'id': 'p1', 'name': 'Skinless'}
      ],
      'filled': const <Object?>[],
      'left': const <Object?>[]
    } as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Map<String, Object?> _item(String key, int paise, {bool ask = false}) => {
      'key': key, 'product_id': '', 'name': 'Item $key', 'name_te': '', 'unit': 'kg', 'price_paise': paise, 'price_now': 0, 'ask_price': ask, 'about': key == 'a' ? 'For curry and fry.' : '',
      'facts': [
        {'key': 'skin', 'label': {'en': 'Skin', 'te': 'తోలు'}, 'value': {'en': 'Skinless', 'te': 'తోలు లేకుండా'}}
      ],
      'questions': const <Object?>[],
    };

Map<String, Object?> _list(String state, {bool registered = false}) => {
      'state': state, 'registered': registered, 'new': 2, 'fills': 0,
      'items': [_item('a', state == 'making' ? 0 : 25000), _item('b', state == 'making' ? 0 : 9000)],
    };

Future<void> _pump(WidgetTester tester, _Api api) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: const MaterialApp(home: AskodoxShopReadyScreen(businessId: 'b1')),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('rates come by themselves, one is changed, one left out, one yes', (tester) async {
    final api = _Api(_list('making'));
    await _pump(tester, api);
    await tester.tap(find.byKey(const Key('askodoxShopReadyYes')));
    await tester.pump();
    expect(api.posts, isEmpty, reason: 'no yes before the rates are here');
    api.list = _list('ready');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('250'), findsWidgets);

    await tester.tap(find.byKey(const Key('askodoxShopReadyItem-a')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxShopReadyPrice')), '260');
    await tester.enterText(find.byKey(const Key('askodoxShopReadyAbout')), 'For curry.');
    await tester.tap(find.byKey(const Key('askodoxShopReadyKeep')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxShopReadyItem-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxShopReadyLeave')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));

    await tester.tap(find.byKey(const Key('askodoxShopReadyYes')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(api.posts.single, {
      'items': [
        {'key': 'a', 'price_paise': 26000, 'about': 'For curry.'}
      ]
    });
    expect(find.byKey(const Key('askodoxShopReadyDone')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a GST shop says its GST once', (tester) async {
    final api = _Api(_list('ready', registered: true));
    await _pump(tester, api);
    await tester.tap(find.byKey(const Key('askodoxShopReadyYes')));
    await tester.pump();
    expect(api.posts, isEmpty);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('askodoxShopReadyGst-500')));
    await tester.pump();
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.tap(find.byKey(const Key('askodoxShopReadyYes')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(api.posts.single['rate_bp'], 500);
  });

  testWidgets('nothing empty: said so', (tester) async {
    await _pump(tester, _Api({'state': 'ready', 'registered': false, 'items': const <Object?>[]}));
    expect(find.byKey(const Key('askodoxShopReadyNothing')), findsOneWidget);
  });
}
