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
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/ask_everywhere.dart';
import 'package:podx/features/guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import 'package:podx/features/guide/page_brain.dart';
import 'package:podx/features/item_page/item_page_seller.dart';
import 'package:podx/features/item_page/neat_photo.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/order_desk_steps_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'order_demo.dart';

/// The item's own page (owner 2026-12-31): the look, and the AI behind a small mic in the side button.
class _Api implements ApiClient {
  _Api([this.own]);
  final Object? Function(String method, String path, Object? body)? own;
  final calls = <(String, Object?)>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add(('$method $path', body));
    final said = own?.call(method, path, body) ?? orderDemoAnswer(path) ?? <String, Object?>{};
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

const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

Future<void> _pump(WidgetTester tester, _Api api,
    {double width = 390, double height = 844, double scale = 1, String lang = 'te', Widget? seller, bool bar = false, List<AskodoxPageAsk>? asked}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: seller == null ? '/order-desk' : '/seller', routes: [
    GoRoute(path: '/order-desk', builder: (_, __) => const AskodoxOrderDeskStepsScreen(code: 'ASKODOX-ORDER:S2')),
    GoRoute(path: '/seller', builder: (_, __) => seller ?? const SizedBox()),
    GoRoute(path: '/order-desk/track/:oid', builder: (_, s) => Text('TRACK ${s.pathParameters['oid']}')),
  ]);
  addTearDown(router.dispose);
  final container = ProviderContainer(overrides: [
    askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
    apiClientProvider.overrideWithValue(api),
    askodoxAnswerSpeakerProvider.overrideWithValue((_, __) async {}),
    if (asked != null)
      askodoxPageBrainProvider.overrideWithValue((ask) async {
        asked.add(ask);
        return const AskodoxPageAnswer('ఇద్దరికి సరిపోతుంది.');
      }),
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
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: bar ? AskodoxAskLayer(router: router, child: child!) : child!),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _frames(WidgetTester tester, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  final at = find.byKey(Key(key));
  if (at.evaluate().isEmpty) {
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(at, 140, scrollable: list.first);
  }
  await tester.ensureVisible(at);
  await tester.pump();
  await tester.tap(at);
  await _frames(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxLook.setFresh(true);
  });
  tearDown(() {
    AskodoxLook.setFresh(false);
    AskodoxLook.setDark(false);
    askodoxAskEverywhereOn = false;
    askodoxEyeBarOn = false;
    askodoxPageBrainOn = false;
  });

  testWidgets('a tap on an item opens its page; size and extras change the money; two ways are two lines; what is sent is what was chosen',
      (tester) async {
    final api = _Api((m, p, b) => m == 'POST' && p.endsWith('/order-desk/orders') ? {'id': 'o7'} : null);
    await _pump(tester, api, height: 1400);
    await _tap(tester, 'askodoxOrderDeskStepsItem-m3');
    expect(find.byKey(const Key('askodoxItemPage')), findsOneWidget);
    expect(find.textContaining('బాస్మతి'), findsOneWidget);
    expect(find.text('35 నిమిషాలు'), findsNothing, reason: 'the shop has tables: nothing is brought');
    expect(find.text('చేర్చు · ₹180'), findsOneWidget, reason: 'the single plate is the ordinary one');
    await _tap(tester, 'askodoxItemPick-size.full');
    await _tap(tester, 'askodoxItemPick-extra.egg');
    await _tap(tester, 'askodoxItemMore');
    expect(find.text('చేర్చు · ₹630'), findsOneWidget);
    await _tap(tester, 'askodoxItemAdd');
    expect(find.byKey(const Key('askodoxItemPage')), findsNothing);
    expect(find.textContaining('2 ఐటమ్స్ · ₹630'), findsOneWidget);
    // One more of another kind.
    await _tap(tester, 'askodoxOrderDeskStepsAnother-m3');
    await _tap(tester, 'askodoxItemAdd');
    expect(find.textContaining('3 ఐటమ్స్ · ₹810'), findsOneWidget);
    await _tap(tester, 'askodoxOrderDeskStepsNext');
    await _tap(tester, 'askodoxOrderDeskStepsKind-takeaway');
    await _tap(tester, 'askodoxOrderDeskStepsNext');
    expect(find.textContaining('ఫుల్, గుడ్డు'), findsOneWidget);
    await _tap(tester, 'askodoxOrderDeskStepsSend');
    await tester.pumpAndSettle();
    expect((api.body('POST /api/pos/order-desk/orders')! as Map)['items'], [
      {'product_id': 'm3', 'qty': 2.0, 'choices': ['size.full', 'extra.egg']},
      {'product_id': 'm3', 'qty': 1.0, 'choices': ['size.single']},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('plus: an item with a size opens its page the first time, then adds the same; one without adds at once', (tester) async {
    await _pump(tester, _Api(), height: 1400);
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m1');
    expect(find.byKey(const Key('askodoxItemPage')), findsNothing);
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m3');
    expect(find.byKey(const Key('askodoxItemPage')), findsOneWidget);
    await _tap(tester, 'askodoxItemAdd');
    await _tap(tester, 'askodoxOrderDeskStepsPlus-m3');
    expect(find.byKey(const Key('askodoxItemPage')), findsNothing);
    expect(find.textContaining('3 ఐటమ్స్ · ₹390'), findsOneWidget);
    // Opened again it shows what is chosen, and can be taken out.
    await _tap(tester, 'askodoxOrderDeskStepsItem-m3');
    expect(find.text('సరే · ₹360'), findsOneWidget);
    await _tap(tester, 'askodoxItemLess');
    await _tap(tester, 'askodoxItemLess');
    await _tap(tester, 'askodoxItemAdd');
    expect(find.textContaining('1 ఐటమ్ · ₹30'), findsOneWidget);
  });

  testWidgets('a liked item is marked and has its own chip', (tester) async {
    await _pump(tester, _Api(), height: 1400);
    await _tap(tester, 'askodoxOrderDeskStepsItem-m2');
    await _tap(tester, 'askodoxItemLike');
    await _tap(tester, 'askodoxItemBack');
    expect(find.textContaining('♥ మసాలా దోశ'), findsOneWidget);
    await _tap(tester, 'askodoxOrderDeskStepsGroup-♥');
    expect(find.byKey(const Key('askodoxOrderDeskStepsItem-m1')), findsNothing);
    expect(find.byKey(const Key('askodoxOrderDeskStepsItem-m2')), findsOneWidget);
  });

  testWidgets('the bar waits behind the mic at the side; a chip there is answered above the button; the menu has its bar again', (tester) async {
    askodoxAskEverywhereOn = true;
    askodoxEyeBarOn = true;
    askodoxPageBrainOn = true;
    final asked = <AskodoxPageAsk>[];
    await _pump(tester, _Api(), bar: true, asked: asked);
    expect(find.byKey(const Key('askodoxEyeBar')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSideMic')), findsNothing);
    await _tap(tester, 'askodoxOrderDeskStepsItem-m3');
    await _frames(tester);
    expect(find.byKey(const Key('askodoxEyeBar')), findsNothing);
    final mic = tester.getRect(find.byKey(const Key('askodoxSideMic')));
    final add = tester.getRect(find.byKey(const Key('askodoxItemAdd')));
    expect(mic.bottom, lessThanOrEqualTo(add.top), reason: 'the mic never stands on the button');
    expect(mic.right, 390);
    expect(mic.shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(find.byKey(const Key('askodoxSideTab')));
    await _frames(tester);
    await tester.tap(find.text('ఎంత మందికి సరిపోతుంది?'));
    await _frames(tester, 14);
    expect(asked.single.steps.join(' '), contains('Chicken biryani'));
    final line = tester.getRect(find.byKey(const Key('askodoxEyeLine')));
    expect(find.text('ఇద్దరికి సరిపోతుంది.'), findsOneWidget);
    expect(line.bottom, lessThanOrEqualTo(add.top));
    // The mic brings the bar; closed with nothing said, it goes again.
    await tester.tap(find.byKey(const Key('askodoxSideMic')));
    await _frames(tester);
    await tester.tap(find.byKey(const Key('askodoxItemBack')));
    await _frames(tester, 14);
    expect(find.byKey(const Key('askodoxEyeBar')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSideMic')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 70));
  });

  for (final (w, h, scale) in const [(320.0, 568.0, 1.0), (360.0, 720.0, 1.6), (820.0, 1180.0, 1.0), (740.0, 360.0, 1.0)]) {
    testWidgets('the page stands on a $w x $h screen, letters x$scale, light and dark', (tester) async {
      for (final dark in [false, true]) {
        AskodoxLook.setDark(dark);
        await _pump(tester, _Api(), width: w, height: h, scale: scale);
        await _tap(tester, 'askodoxOrderDeskStepsItem-m3');
        expect(find.byKey(const Key('askodoxItemAdd')), findsOneWidget);
        await _tap(tester, 'askodoxItemPick-extra.raita');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('the owner takes a ready question, says what costs more, saves; words he did not touch keep their languages', (tester) async {
    final page = {
      'about': '', 'choices': const [], 'ready': orderDemoChoices, 'photos': const [], 'most_photos': 4,
    };
    final api = _Api((m, p, b) => p.endsWith('/products/m3/page')
        ? (m == 'PUT' ? {...page, 'choices': (b as Map)['choices'], 'about': b['about']} : page)
        : null);
    await _pump(tester, api,
        height: 2000, seller: const AskodoxItemPageEditor(businessId: 'S2', product: {'id': 'm3', 'name': 'Biryani', 'unit': 'plate', 'price_paise': 18000}));
    await _tap(tester, 'askodoxItemEditReady-size');
    expect(find.byKey(const Key('askodoxItemEditReady-size')), findsNothing);
    await _tap(tester, 'askodoxItemEditAnswerGone-0-2'); // no family pack here
    final prices = find.descendant(of: find.byKey(const Key('askodoxItemEditAsk-0')), matching: find.byType(TextField));
    await tester.enterText(prices.at(4), '100');
    await tester.enterText(find.byType(TextField).first, 'రోజూ తాజాగా');
    await _tap(tester, 'askodoxItemEditSave');
    final sent = api.body('PUT /api/pos/businesses/S2/products/m3/page')! as Map;
    expect(sent['about'], 'రోజూ తాజాగా');
    final size = (sent['choices'] as List).single as Map;
    expect(size['name_hi'], 'कौन सा साइज़?');
    expect(size['many'], false);
    expect([for (final o in size['options'] as List) '${(o as Map)['id']}:${o['add_paise']}'], ['single:0', 'full:10000']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the neat photo: both are shown, only a yes gives the new one', (tester) async {
    final wishes = <Object?>[];
    final api = _Api((m, p, b) {
      if (!p.endsWith('/photo/neat')) return null;
      wishes.add((b as Map)['wish']);
      return {'image_base64': _png, 'mime': 'image/png', 'how': wishes.length == 1 ? 'light' : 'ai', 'why': 'daily_limit'};
    });
    String? got = '-';
    await _pump(tester, api,
        seller: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () async => got = await askodoxNeatPhoto(context, AskodoxPosRepository(api, authToken: 't'),
                        businessId: 'S2', productId: 'm3', photo: _png),
                    child: const Text('GO')))));
    await tester.tap(find.text('GO'));
    await _frames(tester);
    expect(find.byKey(const Key('askodoxNeatLight')), findsOneWidget, reason: 'it says when only the light was put right');
    await _tap(tester, 'askodoxNeatEdit');
    await tester.enterText(find.byKey(const Key('askodoxNeatWish')), 'వెనక తెల్లగా');
    await _tap(tester, 'askodoxNeatAgain');
    expect(wishes, [null, 'వెనక తెల్లగా']);
    await _tap(tester, 'askodoxNeatYes');
    expect(got, _png);
    await tester.tap(find.text('GO'));
    await _frames(tester);
    await _tap(tester, 'askodoxNeatNo');
    expect(got, isNull);
  });
}
