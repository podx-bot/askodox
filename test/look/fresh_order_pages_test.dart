import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/home/presentation/chat_shop_menu_card.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/cart_steps_screen.dart';
import 'package:podx/features/steps/presentation/order_code_steps_screen.dart';
import 'package:podx/features/steps/presentation/order_desk_steps_screen.dart';
import 'package:podx/features/steps/presentation/order_steps_screens.dart';
import 'package:podx/features/steps/presentation/order_track_steps_screen.dart';
import 'package:podx/features/steps/presentation/step_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'order_demo.dart';

/// New look, part 3 (owner 2026-12-28 "అవును, మార్చు"): the pages of placing an order, both sides.
class _Api implements ApiClient {
  _Api({this.own});
  final Object? Function(String method, String path, Object? body)? own;
  final calls = <(String, Object?)>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add(('$method $path', body));
    final said = own?.call(method, path, body) ??
        orderDemoAnswer(path) ??
        (path.endsWith('/desk/orders') ? <String, Object?>{'orders': orderDemoShop()} : <String, Object?>{});
    if (said is ApiFailure) return ApiError<T>(said);
    return ApiSuccess<T>(said as T);
  }

  Object? body(String call) => calls.lastWhere((c) => c.$1 == call, orElse: () => ('', null)).$2;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path.split('?').first, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _menu = AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:S2');

Future<void> _pump(WidgetTester tester, _Api api, Widget page, {double width = 390, double height = 844, double scale = 1, String lang = 'te'}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => page),
    GoRoute(path: '/order-desk/track/:oid', builder: (_, s) => Text('TRACK ${s.pathParameters['oid']}')),
    GoRoute(path: '/order-desk/enter', builder: (_, __) => const Text('ENTER')),
  ]);
  addTearDown(router.dispose);
  // The providers outlive the page, as in the app (the chat card tidies up after it is gone).
  final container = ProviderContainer(overrides: [
    askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
    apiClientProvider.overrideWithValue(api),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      theme: AppTheme.light,
      locale: Locale(lang),
      supportedLocales: const [Locale('te'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tap(WidgetTester tester, String key) async {
  final at = find.byKey(Key(key));
  final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)); // not the row of buttons
  if (at.evaluate().isEmpty && list.evaluate().isNotEmpty) await tester.scrollUntilVisible(at, 120, scrollable: list.first);
  await tester.ensureVisible(at);
  await tester.pump();
  await tester.tap(at);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxLook.setFresh(true);
  });
  tearDown(() {
    AskodoxLook.setFresh(false);
    AskodoxLook.setDark(false);
  });

  testWidgets('the menu: plus and minus on the row, the whole row still adds one, short prices', (tester) async {
    final api = _Api();
    await _pump(tester, api, _menu, height: 1400);
    expect(find.text('₹30 / ప్లేట్ · వెజ్'), findsOneWidget, reason: 'no ".00"');
    expect(find.byKey(const Key('askodoxOrderDeskStepsMinus-m1')), findsNothing, reason: 'nothing to take away yet');
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m1');
    await _tap(tester, 'askodoxOrderDeskStepsItem-m1');
    expect(find.textContaining('2 ఐటమ్స్ · ₹60'), findsOneWidget);
    await _tap(tester, 'askodoxOrderDeskStepsMinus-m1');
    expect(find.textContaining('1 ఐటమ్ · ₹30'), findsOneWidget);
    // Finished today, and "ask the price": nothing to add.
    expect(find.byKey(const Key('askodoxOrderDeskStepsPlus-m4')), findsNothing);
    expect(find.byKey(const Key('askodoxOrderDeskStepsPlus-m5')), findsNothing);
    // The note has its own word on the row.
    await _tap(tester, 'askodoxOrderDeskStepsNote-m1');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxOrderDeskStepsNoteBox')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('placing an order end to end: choose, how, send; what is sent is what was chosen', (tester) async {
    final api = _Api(own: (m, p, b) => m == 'POST' && p.endsWith('/order-desk/orders') ? {'id': 'o7'} : null);
    await _pump(tester, api, _menu, height: 1400);
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m1');
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m1');
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m2');
    await _tap(tester, 'askodoxOrderDeskStepsNext');
    expect(find.text('ఎలా కావాలి?'), findsOneWidget);
    await _tap(tester, 'askodoxOrderDeskStepsKind-takeaway');
    await _tap(tester, 'askodoxOrderDeskStepsNext');
    expect(find.descendant(of: find.byKey(const Key('askodoxOrderDeskStepsTotal')), matching: find.text('₹120')), findsOneWidget);
    await _tap(tester, 'askodoxOrderDeskStepsSend');
    await tester.pumpAndSettle();
    final sent = api.body('POST /api/pos/order-desk/orders')! as Map;
    expect(sent['kind'], 'takeaway');
    expect(sent['items'], [
      {'product_id': 'm1', 'qty': 2.0},
      {'product_id': 'm2', 'qty': 1.0},
    ]);
    expect(find.text('TRACK o7'), findsOneWidget);
  });

  testWidgets('the cart: one more keeps the note, only one language, an unavailable thing says why', (tester) async {
    final api = _Api();
    await _pump(tester, api, const AskodoxCartStepsScreen(), height: 1400);
    expect(find.text('నా కార్ట్'), findsOneWidget);
    expect(find.textContaining('(My cart)'), findsNothing);
    expect(find.textContaining('(Remove)'), findsNothing);
    expect(find.text('ఈ రోజు అయిపోయింది'), findsOneWidget);
    await _tap(tester, 'askodoxCartMore_p1');
    expect(api.body('POST /api/me/cart/items'), {'business_id': 'S3', 'product_id': 'p1', 'qty': 2.0, 'note': 'కొత్త స్టాక్'});
    // 1.5 kg has no "one more": it can only be taken out.
    expect(find.byKey(const Key('askodoxCartMore_p2')), findsNothing);
    await _tap(tester, 'askodoxCartRemove_p2');
    expect((api.body('POST /api/me/cart/items')! as Map)['qty'], 0);
    // More than the shop has: said in words, one less is a tap away, one more is not.
    expect(find.text('2 మాత్రమే ఉంది'), findsOneWidget);
    expect(find.text('short'), findsNothing);
    final before = api.calls.length;
    await _tap(tester, 'askodoxCartMore_m6');
    expect(api.calls.length, before);
    await _tap(tester, 'askodoxCartRemove_m6');
    expect((api.body('POST /api/me/cart/items')! as Map)['qty'], 2.0);
    // The whole shop's problem once, in one language; a line's own problem is not said twice.
    expect(find.text('ఈ షాప్ ఇప్పుడు తెరిచి లేదు.'), findsOneWidget);
    expect(find.textContaining('finished for today'), findsNothing);
  });

  testWidgets('an empty cart says why and what next', (tester) async {
    await _pump(tester, _Api(own: (m, p, b) => p == '/api/me/cart' ? {'shops': const [], 'total_paise': 0} : null), const AskodoxCartStepsScreen());
    expect(find.byKey(const Key('askodoxCartEmpty')), findsOneWidget);
    await _tap(tester, 'askodoxCartFindShop');
    await tester.pumpAndSettle();
    expect(find.text('ENTER'), findsOneWidget);
  });

  testWidgets('my order: the way with its times comes before the bill; one pay button', (tester) async {
    await _pump(tester, _Api(), const AskodoxOrderTrackStepsScreen(orderId: 'o7'), height: 1400);
    expect(find.text('తయారవుతోంది'), findsNWidgets(2), reason: 'the big line, and the step');
    final step = tester.getTopLeft(find.byKey(const Key('askodoxOrderTrackStepsStep-placed'))).dy;
    final total = tester.getTopLeft(find.byKey(const Key('askodoxOrderTrackStepsTotal'))).dy;
    expect(step, lessThan(total));
    expect(find.byKey(const Key('askodoxOrderTrackStepsTotal')), findsOneWidget);
    // The step it is at now stands out, not the one it waits for.
    final now = tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('askodoxOrderTrackStepsStep-preparing')), matching: find.text('తయారవుతోంది')));
    expect(now.style!.fontWeight, FontWeight.w700);
    expect(find.text('₹360 · ఎలా కడతారు?'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the shop: each order is one card with its own answer', (tester) async {
    final api = _Api();
    await _pump(tester, api, const AskodoxOrdersStepsScreen(businessId: 'S1'), height: 1600);
    expect(find.text('ఒక కొత్త ఆర్డర్ వచ్చింది'), findsOneWidget);
    expect(find.text('2 పనిలో ఉన్నాయి'), findsOneWidget);
    expect(find.text('ఇంకా 1'), findsOneWidget, reason: 'the fifth thing is counted, not hidden');
    expect(find.byKey(const Key('askodoxOrdersQuickReady-n2')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrdersQuickCash-n3')), findsOneWidget);
    final card = find.ancestor(of: find.byKey(const Key('askodoxOrdersStepsRow-n1')), matching: find.byType(AskodoxStepCard));
    expect(find.descendant(of: card, matching: find.byKey(const Key('askodoxOrdersQuickIn-n1-15'))), findsOneWidget);
    await _tap(tester, 'askodoxOrdersStepsRow-n1');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxOrdersStepsAccept-n1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('finding a shop: no net is said, not shown as "no orders"', (tester) async {
    await _pump(tester, _Api(own: (m, p, b) => p.endsWith('/mine') ? const ApiFailure(ApiFailureType.network, message: 'no net') : null),
        const AskodoxOrderCodeStepsScreen());
    await tester.pump(const Duration(milliseconds: 1500)); // a read is tried once more by itself first
    expect(find.byKey(const Key('askodoxOrderCodeStepsNoneYet')), findsOneWidget);
    expect(find.textContaining('ఇప్పుడు చూపలేకపోయాను'), findsOneWidget);
  });

  testWidgets('the shop menu card in the chat fits a small phone with a rated, offered thing chosen', (tester) async {
    await _pump(
        tester,
        _Api(),
        const Scaffold(
            body: SingleChildScrollView(
                child: AskodoxChatShopMenuCard(te: true, card: {
          'business_id': 'b1', 'name': 'శ్రీ లక్ష్మి హోటల్', 'code': 'ABC', 'open': true, 'modes': ['takeaway'],
          'items': [
            {
              'id': 'p1', 'name': 'Chicken biryani', 'name_te': 'చికెన్ బిర్యానీ', 'price_paise': 18000, 'available': true,
              'food_type': 'nonveg', 'rating': {'average': 4.5, 'count': 12},
            },
          ],
        }))),
        width: 320,
        scale: 1.3);
    await _tap(tester, 'askodoxChatShopMenuAdd-p1');
    expect(find.byKey(const Key('askodoxChatShopMenuLess-p1')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _tap(tester, 'askodoxChatShopMenuLess-p1');
    expect(find.byKey(const Key('askodoxChatShopMenuAdd-p1')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a short small phone with big letters: the buttons slide on one line, a chosen row fits', (tester) async {
    await _pump(tester, _Api(), _menu, width: 320, height: 640, scale: 1.3);
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m1');
    expect(find.byKey(const Key('askodoxOrderDeskStepsMinus-m1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOrderDeskStepsNote-m1')), findsOneWidget);
    expect(tester.widget(find.byKey(const Key('askodoxStepMore'))), isA<SingleChildScrollView>());
    expect(tester.takeException(), isNull);
  });

  final pages = <String, Widget>{
    'enter': const AskodoxOrderCodeStepsScreen(),
    'menu': _menu,
    'send': const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:S2', kind: 'takeaway', cart: 'm1:2,m3:1'),
    'cart': const AskodoxCartStepsScreen(),
    'track': const AskodoxOrderTrackStepsScreen(orderId: 'o7'),
    'shop': const AskodoxOrdersStepsScreen(businessId: 'S1'),
  };
  for (final MapEntry(key: name, value: page) in pages.entries) {
    testWidgets('$name fits 320 with big letters, light and dark, and the old look still draws', (tester) async {
      for (final (fresh, dark, width, scale) in const [(true, false, 320.0, 1.3), (true, true, 390.0, 1.0), (false, false, 390.0, 1.0)]) {
        AskodoxLook.setFresh(fresh);
        AskodoxLook.setDark(dark);
        await tester.pumpWidget(const SizedBox());
        await _pump(tester, _Api(), page, width: width, scale: scale);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: '$name fresh=$fresh dark=$dark');
        expect(find.byType(AskodoxStepScaffold), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      }
    });
  }

  testWidgets('the old look keeps its words and its rows', (tester) async {
    AskodoxLook.setFresh(false);
    await _pump(tester, _Api(), const AskodoxCartStepsScreen());
    expect(find.text('నా కార్ట్ (My cart)'), findsOneWidget);
    expect(find.byType(AskodoxStepCount), findsNothing);
  });
}
