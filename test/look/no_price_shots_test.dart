// An item without a price (owner's phone 2027-01-01: "work it out from ₹0 / kg", a tab over the words). With SHOTS=<folder> it saves pictures.
import 'dart:io';
import 'dart:ui' as ui;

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
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/shop_ready/no_price.dart';
import 'package:podx/features/steps/presentation/biz_menu_steps_screens.dart';
import 'package:podx/features/steps/presentation/item_details_steps_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();

class _Api implements ApiClient {
  final calls = <String, Object?>{};
  Map<String, Object?> item = {
    'id': 'p1', 'name': 'Country chicken', 'name_te': 'నాటు కోడి', 'unit': 'kg', 'price_paise': 0, 'rate_bp': 0, 'attributes': <String, Object?>{},
  };

  Object _answer(String method, String path, Object? body) {
    if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'name': 'చికెన్ షాప్', 'permissions': ['view', 'sell', 'products', 'price_override', 'settings']};
    if (path.endsWith('/products/p1')) {
      if (method != 'GET') item = {...item, ...Map<String, Object?>.from(body! as Map)};
      return item;
    }
    if (path.endsWith('/desk/menu')) {
      return {
        'items': [
          {...item, 'available': true, 'menu_group': 'చికెన్'},
          {'id': 'p2', 'name': 'బ్రాయిలర్', 'unit': 'kg', 'price_paise': 17000, 'available': true, 'menu_group': 'చికెన్'},
          {'id': 'p3', 'name': 'గ్యాస్ సిలిండర్', 'unit': 'pcs', 'price_paise': 0, 'buy_only': true, 'available': true, 'menu_group': 'కొనేవి'},
          {'id': 'p4', 'name': 'పెళ్ళి ఆర్డర్', 'unit': 'kg', 'price_paise': 0, 'ask_price': true, 'available': true, 'menu_group': 'చికెన్'},
        ],
      };
    }
    return <String, Object?>{'template_key': null, 'attributes': <Object>[]};
  }

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess<T>(_answer(method, path, body) as T);
  }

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

Future<void> _frames(WidgetTester tester, [int n = 14]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _save(WidgetTester tester, String name) async {
  if (_folder.isEmpty) return;
  await tester.runAsync(() async {
    final ui.Image image = await (_shot.currentContext!.findRenderObject()! as dynamic).toImage(pixelRatio: 2.0) as ui.Image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_folder/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<GoRouter> _open(WidgetTester tester, _Api api, String at, {String lang = 'te'}) async {
  tester.view.physicalSize = const Size(720, 1560); // 360 x 780, the phone in the picture
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: at, routes: [
    GoRoute(path: '/biz/:id/menu', builder: (_, s) => const AskodoxBizMenuStepsScreen(businessId: 'b1')),
    GoRoute(path: '/biz/:id/menu/section/:name', builder: (_, s) => AskodoxBizSectionStepsScreen(businessId: 'b1', section: s.pathParameters['name']!)),
    GoRoute(path: '/pos/:id/item/:pid', builder: (_, s) => const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1')),
    GoRoute(path: '/pos/:id/ready', builder: (_, s) => const Scaffold(body: Text('FILL PAGE'))),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        apiClientProvider.overrideWithValue(api),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        locale: Locale(lang),
        supportedLocales: const [Locale('te'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: router,
        builder: (context, child) => AskodoxAskLayer(router: router, child: child!),
      ),
    ),
  ));
  await _frames(tester);
  return router;
}

void main() {
  const files = 'backend/app/assets/app_files';
  setUpAll(() async {
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('AnekTelugu', ['$files/AnekTelugu-Regular.ttf', '$files/AnekTelugu-Bold.ttf']);
    final material = '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxLook.setFresh(true);
    askodoxAskEverywhereOn = true;
    askodoxEyeBarOn = true;
    askodoxPageBrainOn = true;
  });
  tearDown(() {
    AskodoxLook.setFresh(false);
    askodoxAskEverywhereOn = false;
    askodoxEyeBarOn = false;
    askodoxPageBrainOn = false;
  });

  test('what has no price, and what is not asked for one', () {
    expect(askodoxNeedsPrice({'price_paise': 0}), isTrue);
    expect(askodoxNeedsPrice({'price_paise': 17000}), isFalse);
    expect(askodoxNeedsPrice({'price_paise': 0, 'ask_price': true}), isFalse);
    expect(askodoxNeedsPrice({'price_paise': 0, 'buy_only': true}), isFalse);
    expect(askodoxItemRate({'price_paise': 17000}, false), '₹170');
    expect(askodoxItemRate({'price_paise': 0}, false), 'No price');
    expect(askodoxItemRate({'price_paise': 0, 'ask_price': true}, false), 'Ask the price');
  });

  testWidgets('the list says how many have no price; a tap opens the page that fills them', (tester) async {
    await _open(tester, _Api(), '/biz/b1/menu');
    expect(find.text('1 ఐటమ్‌కి ధర లేదు'), findsOneWidget, reason: 'bought goods and "ask the price" are not counted');
    await _save(tester, 'no-price-1-list');
    await tester.tap(find.byKey(const Key('askodoxBizMenuStepsUnpriced')));
    await _frames(tester);
    expect(find.text('FILL PAGE'), findsOneWidget);
  });

  testWidgets('a section never reads ₹0', (tester) async {
    await _open(tester, _Api(), '/biz/b1/menu/section/${Uri.encodeComponent('చికెన్')}');
    expect(find.text('₹0'), findsNothing);
    expect(find.text('ధర లేదు'), findsOneWidget);
    expect(find.text('₹170'), findsOneWidget);
  });

  testWidgets('the item itself: no "₹0 / kg", fill or write it, then the rates by quantity', (tester) async {
    final api = _Api();
    await _open(tester, api, '/pos/b1/item/p1');
    final rates = find.byKey(const Key('askodoxItemDetailsStepsRates'));
    await tester.ensureVisible(rates);
    await tester.tap(rates);
    await _frames(tester);
    expect(find.textContaining('₹0'), findsNothing);
    expect(find.byKey(const Key('askodoxPosNoPrice')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPosSameRate')), findsNothing);
    final camera = tester.getRect(find.byKey(const Key('askodoxPosPhotoCamera'))), gallery = tester.getRect(find.byKey(const Key('askodoxPosPhotoGallery')));
    expect(camera.top, gallery.top, reason: 'side by side');
    expect(camera.height, greaterThanOrEqualTo(44));
    await _save(tester, 'no-price-2-item');
    await tester.tap(find.byKey(const Key('askodoxPosNoPriceOwn')));
    await _frames(tester);
    await tester.enterText(find.byKey(const Key('askodoxItemPriceBox')), '450');
    await tester.tap(find.byKey(const Key('askodoxItemPriceSave')));
    await _frames(tester, 24);
    expect(api.item['price_paise'], 45000);
    await tester.ensureVisible(rates);
    await tester.tap(rates);
    await _frames(tester);
    expect(find.byKey(const Key('askodoxPosNoPrice')), findsNothing);
    expect(find.textContaining('₹450'), findsWidgets);
    await _save(tester, 'no-price-3-priced');
    // The side tab leaves the words alone: the card's own text ends before it.
    final tab = find.byKey(const Key('askodoxSideTab'));
    expect(tab, findsOneWidget);
    expect(tester.getRect(tab).left, greaterThanOrEqualTo(tester.getRect(find.byKey(const Key('askodoxPosTieredRate'))).right));
  });

  testWidgets('"you fill it" closes the sheet and opens the page', (tester) async {
    await _open(tester, _Api(), '/pos/b1/item/p1', lang: 'en');
    final rates = find.byKey(const Key('askodoxItemDetailsStepsRates'));
    await tester.ensureVisible(rates);
    await tester.tap(rates);
    await _frames(tester);
    await tester.tap(find.byKey(const Key('askodoxPosNoPriceFill')));
    await _frames(tester, 24);
    expect(find.text('FILL PAGE'), findsOneWidget);
  });
}
