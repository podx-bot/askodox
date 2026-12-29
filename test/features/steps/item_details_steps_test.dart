import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/selling/data/catalogue_repository.dart';
import 'package:podx/features/steps/presentation/item_details_steps_screen.dart';

/// Owner 2026-11-25: Item details in 3 pieces (made-up data only).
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

Future<void> _pump(WidgetTester tester, _Api api, Widget child, {bool smartFill = false}) async {
  tester.view.physicalSize = const Size(1080, 2880); // 360 x 960 dp (the page's extra buttons now sit in view under the title)
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      if (smartFill) askodoxCatalogueRepositoryProvider.overrideWithValue(AskodoxCatalogueRepository(api, authToken: 't')),
    ],
    child: MaterialApp(home: child),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('item details: missing count, pick a choice, save', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1/products/p1') return {'id': 'p1', 'name': 'Test Shirt', 'attributes': <String, Object?>{}};
      if (path == '/api/pos/businesses/b1/catalogue') {
        return {
          'template_key': null,
          'attributes': [
            {'key': 'size', 'kind': 'choice', 'options': ['S', 'M', 'L'], 'required': true, 'label': {'en': 'Size', 'te': 'సైజు'}},
            {'key': 'colour', 'kind': 'text', 'label': {'en': 'Colour'}},
          ],
        };
      }
      if (path == '/api/pos/businesses/b1/products/p1/attributes') return {'missing': <Object?>[]};
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxItemDetailsSteps')), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsRow-size')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsOption-size-M')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsOk-size')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxItemDetailsStepsMissing')), findsNothing, reason: 'nothing missing = nothing said');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsSave')));
    await tester.pumpAndSettle();
    expect((api.calls['PUT /api/pos/businesses/b1/products/p1/attributes'] as Map)['values'], {'size': 'M'});
  });

  // ---------------------------------------------------------------- tester advice 25: the old page's parts live here

  testWidgets('item details: filled from the item name, "fill from my words" fills more empty details', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1/products/p1') {
        return {'id': 'p1', 'name': 'Silk saree', 'unit': 'pcs', 'price_paise': 99900, 'attributes': <String, Object?>{}};
      }
      if (path == '/api/pos/businesses/b1/catalogue') return {'template_key': 'fashion', 'attributes': _attrs};
      if (path.endsWith('/smart-fill')) {
        final text = '${(b as Map)['text']}';
        return {'values': text.contains('1200') ? {'mrp': 1200} : {'fabric': 'Silk'}, 'price': null};
      }
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'), smartFill: true);
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/catalog/templates/fashion/smart-fill'], {'text': 'Silk saree'});
    expect(find.descendant(of: find.byKey(const ValueKey('askodoxItemDetailsStepsRow-fabric')), matching: find.textContaining('filled for you')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsFill')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxItemDetailsStepsWords')), 'MRP 1200');
    await tester.tap(find.text('Fill'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('askodoxItemDetailsStepsRow-mrp')), matching: find.textContaining('1200')),
        findsOneWidget);
  });

  testWidgets('item details: the old page is gone; a cashier sees only the details, no stock / price rows', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': ['view', 'sell']};
      if (path == '/api/pos/businesses/b1/products/p1') return _product();
      if (path == '/api/pos/businesses/b1/online') return {'default': 'pos', 'items': <Object>[]};
      return {'template_key': null, 'attributes': <Object>[]};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    for (final key in [
      'askodoxItemDetailsStepsStock',
      'askodoxPosItemUnits',
      'askodoxItemDetailsStepsOnlinePrice',
      'askodoxItemDetailsStepsOffer',
      'askodoxItemDetailsStepsChannel',
      'askodoxItemDetailsStepsRates',
    ]) {
      expect(find.byKey(Key(key)), findsNothing, reason: key);
    }
    expect(find.byKey(const Key('askodoxItemDetailsStepsFill')), findsOneWidget);
    expect(find.byKey(const Key('askodoxItemDetailsStepsFull')), findsNothing);
  });

  testWidgets('item details: stock in / out on a sheet (wastage needs the reason)', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': _owner};
      if (path == '/api/pos/businesses/b1/products/p1') return _product();
      if (path == '/api/pos/businesses/b1/stock') return {'move_id': 'm1'};
      return {'template_key': null, 'attributes': <Object>[]};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxItemDetailsStepsStock')), matching: find.textContaining('4 kg')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsStock')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsStockKind-wastage')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('askodoxItemDetailsStepsStockQty')), '1.5');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsStockSave')));
    await tester.pump();
    expect(find.text('Say why it was wasted.'), findsOneWidget);
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/stock'), isFalse);
    await tester.enterText(find.byKey(const Key('askodoxItemDetailsStepsStockReason')), 'went bad');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsStockSave')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/businesses/b1/stock'] as Map;
    expect(body['product_id'], 'p1');
    expect(body['kind'], 'wastage');
    expect(body['qty_milli'], 1500);
    expect(body['reason'], 'went bad');
    expect('${body['client_txn_id']}', isNotEmpty);
  });

  testWidgets('item details: units (box = N pieces) added and removed on the item page', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': _owner};
      if (path == '/api/pos/businesses/b1/products/p1') {
        return _product(extra: {
          'unit': 'pcs',
          'packs': [
            {'name': 'case', 'factor_milli': 24000, 'price_paise': null},
          ],
        });
      }
      if (path.endsWith('/packs')) return {'ok': true};
      return {'template_key': null, 'attributes': <Object>[]};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxPosItemUnits')), matching: find.textContaining('case = 24 piece')),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPosItemUnits')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxItemDetailsStepsPackName')), 'Box');
    await tester.enterText(find.byKey(const Key('askodoxItemDetailsStepsPackFactor')), '12');
    await tester.enterText(find.byKey(const Key('askodoxItemDetailsStepsPackPrice')), '100');
    await tester.ensureVisible(find.byKey(const Key('askodoxPosSavePack')));
    await tester.tap(find.byKey(const Key('askodoxPosSavePack')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/products/p1/packs'],
        {'name': 'box', 'factor_milli': 12000, 'price_paise': 10000, 'barcode': ''});
    await tester.tap(find.byKey(const Key('askodoxPosItemUnits')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsPackRemove-case')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/products/p1/packs'], {'name': 'case', 'remove': true});
  });

  testWidgets('item details: the online price changes only on a yes ("no" = keep changing)', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': _owner};
      if (path == '/api/pos/businesses/b1/products/p1') return _product();
      if (path.endsWith('/online-price')) return _product();
      return {'template_key': null, 'attributes': <Object>[]};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsOnlinePrice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPosSamePrice')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxPosOnlinePrice')), '529');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsOnlinePriceOk')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxItemDetailsStepsPriceWhat')), matching: find.textContaining('₹529.00'), matchRoot: true),
        findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsPriceEdit')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('PUT /api/pos/businesses/b1/products/p1/online-price'), isFalse);
    expect(find.text('529'), findsOneWidget, reason: 'సరిచెయ్యి opens the price again with what was typed');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsOnlinePriceOk')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsPriceYes')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/products/p1/online-price'], {'online_price_paise': 52900});
  });

  testWidgets('item details: an offer is saved on a yes; కాదు keeps the old one', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': _owner};
      if (path == '/api/pos/businesses/b1/products/p1') return _product();
      return {'template_key': null, 'attributes': <Object>[]};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    Future<void> twoPlusOne() async {
      await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsOffer')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('askodoxPosOfferKind-bxgy')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('askodoxPosOfferBuy')), '2');
      await tester.enterText(find.byKey(const Key('askodoxPosOfferFree')), '1');
      await tester.tap(find.byKey(const Key('askodoxPosOfferSave')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const Key('askodoxItemDetailsStepsPriceWhat')), matching: find.textContaining('2 + 1 free'), matchRoot: true),
          findsOneWidget);
    }

    await twoPlusOne();
    expect(find.byKey(const Key('askodoxItemDetailsStepsPriceStop')), findsOneWidget, reason: 'the old Stop key lives on కాదు');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsPriceNo')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('PATCH /api/pos/businesses/b1/products/p1'), isFalse);
    await twoPlusOne();
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsPriceYes')));
    await tester.pumpAndSettle();
    expect(api.calls['PATCH /api/pos/businesses/b1/products/p1'], {
      'offer': {'kind': 'bxgy', 'buy': 2, 'free': 1},
    });
  });

  testWidgets('item details: where the item is sold (its online state, then Online only)', (tester) async {
    var online = <String, Object?>{
      'default': 'pos',
      'items': [
        {'product_id': 'p1', 'state': 'not_published', 'reasons': <Object>[]},
      ],
    };
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': _owner};
      if (path == '/api/pos/businesses/b1/products/p1') return _product();
      if (path == '/api/pos/businesses/b1/products/p1/online') {
        online = {
          'default': 'pos',
          'items': [
            {'product_id': 'p1', 'state': 'live', 'reasons': <Object>[]},
          ],
        };
        return online;
      }
      if (path == '/api/pos/businesses/b1/online') return online;
      return {'template_key': null, 'attributes': <Object>[]};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxItemDetailsStepsChannel')), matching: find.textContaining('POS only')),
        findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxItemDetailsStepsChannel')));
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsChannel')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxPosChannelState')), matching: find.text('Not online'), matchRoot: true), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxPosChannelPick-online')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/products/p1/online'], {'channel': 'online'});
    expect(find.descendant(of: find.byKey(const Key('askodoxItemDetailsStepsChannel')), matching: find.textContaining('Showing in ASKODOX')),
        findsOneWidget);
  });

  testWidgets('item details: rates by quantity (the counter card) saved per unit after a yes', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': _owner};
      if (path == '/api/pos/businesses/b1/products/p1') return _product(extra: {'name': 'Kandi pappu', 'price_paise': 18000});
      if (path.endsWith('/pricing')) return _product();
      return {'template_key': null, 'attributes': <Object>[]};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxItemDetailsStepsRates')));
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsRates')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPosRatesCard')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPosTieredRate')));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('askodoxPosTierTotal-0')), matching: find.byType(TextField)), '45');
    await tester.ensureVisible(find.byKey(const Key('askodoxPosTierAdd')));
    await tester.tap(find.byKey(const Key('askodoxPosTierAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('askodoxPosTierQty-1')), matching: find.byType(TextField)), '10');
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('askodoxPosTierTotal-1')), matching: find.byType(TextField)), '1500');
    await tester.enterText(find.descendant(of: find.byKey(const Key('askodoxPosMinQty')), matching: find.byType(TextField)), '0.25');
    await tester.ensureVisible(find.byKey(const Key('askodoxPosRatesSave')));
    await tester.tap(find.byKey(const Key('askodoxPosRatesSave')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxItemDetailsStepsPriceWhat')), matching: find.textContaining('From 10 kg: ₹150.00 / kg'), matchRoot: true),
        findsOneWidget);
    expect(api.calls.containsKey('PUT /api/pos/businesses/b1/products/p1/pricing'), isFalse);
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsPriceYes')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/products/p1/pricing'], {
      'tiers': [
        {'min_qty_milli': 250, 'price_paise': 18000},
        {'min_qty_milli': 10000, 'price_paise': 15000},
      ],
      'min_qty_milli': 250,
    }, reason: '¼ kg for ₹45 = ₹180/kg; 10 kg for ₹1500 = ₹150/kg');
    expect(find.byKey(const Key('askodoxPosRatesCard')), findsNothing, reason: 'the sheet closes after saving');
  });

  testWidgets('a text with ready answers: taps and own words are kept together', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') return {'id': 'b1', 'permissions': _owner};
      if (path == '/api/pos/businesses/b1/products/p1') return _product(extra: {'attributes': <String, Object?>{'color': 'Red, Peacock'}});
      return {
        'template_key': 'kit.clothes.clothes',
        'attributes': [
          {'key': 'color', 'kind': 'text', 'multi': true, 'options': ['Red', 'Blue'], 'label': {'en': 'Colours', 'te': 'రంగులు'}},
        ],
      };
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('askodoxItemDetailsStepsRow-color'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('askodoxItemDetailsStepsBox-color'))).controller!.text, 'Peacock');
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsOption-color-Blue')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsOk-color')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: row, matching: find.text('Red, Blue, Peacock')), findsOneWidget);
  });

  testWidgets('an item saved as pieces in a chicken shop: tap kilos, hear the price back, yes changes it', (tester) async {
    var unit = 'pcs';
    final api = _Api((m, path, b) {
      if (path == '/api/pos/businesses/b1') {
        return {
          'id': 'b1',
          'my_role': 'owner',
          'permissions': ['products', 'price_override'],
          'kit': {
            'forms': {
              'units': ['kg', 'pack', 'pcs'],
              'packs': {
                'kg': [
                  {'name': '500 g', 'factor_milli': 500, 'te': 'అర కేజీ'},
                ],
              },
            },
          },
        };
      }
      if (path == '/api/pos/businesses/b1/products/p1') {
        if (m == 'PATCH') unit = '${(b! as Map)['unit']}';
        return {'id': 'p1', 'name': 'Chicken', 'unit': unit, 'price_paise': 20000, 'attributes': <String, Object?>{}};
      }
      if (path == '/api/pos/businesses/b1/catalogue') {
        return {
          'template_key': null,
          'attributes': [
            {'key': 'cut', 'kind': 'choice', 'options': ['Curry cut', 'Mince'], 'units': ['kg'], 'label': {'en': 'Cut', 'te': 'కట్'}},
          ],
        };
      }
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxItemDetailsStepsRow-cut')), findsNothing, reason: 'a piece has no cut');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsSoldBy')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsSoldBy-kg')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.startsWith('PATCH')), isEmpty, reason: 'nothing changes before the yes');
    await tester.tap(find.byKey(const Key('askodoxItemDetailsStepsPriceYes')));
    await tester.pumpAndSettle();
    expect(unit, 'kg');
    expect(find.byKey(const ValueKey('askodoxItemDetailsStepsRow-cut')), findsOneWidget);
    // Half a kilo is one tap, its price worked out.
    await tester.tap(find.byKey(const Key('askodoxPosItemUnits')));
    await tester.pumpAndSettle();
    expect(find.textContaining('100'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('askodoxItemDetailsStepsPackReady-500 g')));
    await tester.pumpAndSettle();
    expect((api.calls['PUT /api/pos/businesses/b1/products/p1/packs']! as Map)['factor_milli'], 500);
  });
}

const _owner = ['view', 'sell', 'products', 'stock', 'price_override', 'settings'];

final _attrs = [
  {'key': 'fabric', 'label': {'en': 'Fabric', 'te': 'బట్ట'}, 'kind': 'choice', 'options': ['Cotton', 'Silk'], 'required': true},
  {'key': 'mrp', 'label': {'en': 'MRP', 'te': 'MRP'}, 'kind': 'number', 'unit': '₹', 'options': <String>[], 'required': false},
];

Map<String, Object?> _product({Map<String, Object?> extra = const {}}) => {
      'id': 'p1',
      'name': 'Test rice',
      'unit': 'kg',
      'price_paise': 49900,
      'track_stock': true,
      'track_serials': false,
      'stock_milli': 4000,
      'packs': <Object>[],
      'tiers': <Object>[],
      'offer': null,
      'channel': null,
      'online_price_paise': null,
      'attributes': <String, Object?>{},
      ...extra,
    };
