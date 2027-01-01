import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/application/catalog_video_handoff.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/desk_menu_steps_screens.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';

/// Owner 2026-11-24: the desk menu in 3 pieces (made-up data only).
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

class _Picker implements AskodoxMediaPicker {
  final asked = <String>[];
  @override
  Future<List<ChatAttachment>> pick(String source) async {
    asked.add(source);
    return [ChatAttachment(name: 'menu.jpg', bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]))];
  }
}

Future<void> _pumpPicker(WidgetTester tester, _Api api, _Picker picker, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxMediaPickerProvider.overrideWithValue(picker),
    ],
    child: MaterialApp(home: child),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _pump(WidgetTester tester, _Api api, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: child),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('menu: count, list, item sheet, add in 2 steps', (tester) async {
    final api = _Api((m, path, b) {
      if (path.endsWith('/desk/menu/parse')) {
        return {
          'items': [
            {'name': 'Idli', 'price_paise': 3000},
            {'name': 'Dosa', 'price_paise': 5000},
          ],
          'gst': false,
        };
      }
      if (path.endsWith('/desk/menu/import')) return {'created': 2, 'updated': 0};
      if (path.endsWith('/desk/menu')) {
        return {
          'items': [
            {'id': 'i1', 'name': 'Biryani', 'price_paise': 18000, 'available': true, 'item_no': 1},
            {'id': 'i2', 'name': 'Tea', 'price_paise': 1000, 'available': false},
          ]
        };
      }
      return {'ok': true};
    });
    await _pump(tester, api, const AskodoxDeskMenuStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxDeskMenuSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeskMenuStepsItem-i1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsItem-i2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuStepsAvail-i2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsAvail-i2')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.any((k) => k.startsWith('POST') || k.startsWith('PUT') || k.startsWith('PATCH')), isTrue);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxDeskMenuStepsText')), 'Idli 30\nDosa 50');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsCheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuSteps3')), findsOneWidget);
    expect(api.calls.keys.any((k) => k.contains('/desk/menu/import')), isTrue);
  });

  testWidgets('an Add item button opens the typing step at once (one tap, not two)', (tester) async {
    final api = _Api((m, path, b) => path.endsWith('/desk/menu') ? {'items': <Object?>[]} : {'ok': true});
    await _pump(tester, api, const AskodoxDeskMenuStepsScreen(businessId: 'b1', startAdd: true));
    expect(find.byKey(const Key('askodoxDeskMenuStepsText')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeskMenuStepsAdd')), findsNothing);
  });

  testWidgets('menu: the shop video sent in the chat -> every item with photo, price, condition; shop details by one yes',
      (tester) async {
    final api = _Api((m, path, b) {
      if (path.endsWith('/desk/menu/video')) {
        return {
          'items': [
            {'name': 'Vivo X300 Ultra 16/512 GB', 'price_paise': 11500000, 'pack': '16/512 GB · used 60 days', 'unit': 'pcs'},
            {'name': 'Vivo X500', 'price_paise': 0, 'needs_price': true, 'pack': 'open box', 'unit': 'pcs'},
          ],
          'gst': false,
          'shop': {'name': 'Sree Sambhavi Mobiles', 'phone': '7290872918', 'area': 'Arundelpet, Vijayawada', 'offers': []},
          'hints': [],
        };
      }
      if (path.endsWith('/desk/menu/import')) return {'created': 1, 'updated': 0};
      if (path.endsWith('/desk/menu')) return {'items': <Object?>[]};
      return {'ok': true};
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        askodoxCatalogVideoProvider.overrideWith((ref) =>
            AskodoxCatalogVideo(bytes: Uint8List.fromList([0, 0, 0, 24]), mimeType: 'video/mp4', at: DateTime.now())),
      ],
      child: const MaterialApp(home: AskodoxDeskMenuStepsScreen(businessId: 'b1', startVideo: true)),
    ));
    await tester.pumpAndSettle();
    final sent = api.calls['POST /api/pos/businesses/b1/desk/menu/video'] as Map?;
    expect(sent?['mime'], 'video/mp4');
    expect(find.byKey(const Key('askodoxDeskMenuSteps2')), findsOneWidget);
    expect(find.textContaining('used 60 days'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsSave')));
    await tester.pumpAndSettle();
    final saved = api.calls['POST /api/pos/businesses/b1/desk/menu/import'] as Map?;
    expect((saved?['items'] as List).length, 1, reason: 'an item without a price is never saved');
    expect(find.byKey(const Key('askodoxDeskMenuStepsShop')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsShopYes')));
    await tester.pumpAndSettle();
    final details = api.calls['PATCH /api/pos/businesses/b1'] as Map?;
    expect(details?['phone'], '7290872918');
    expect(details?['name'], 'Sree Sambhavi Mobiles');
    expect(find.byKey(const Key('askodoxDeskMenuStepsShop')), findsNothing);
  });

  testWidgets('menu: a video design in many colours = one item; no price = "ask the price"; what was said = shop answers',
      (tester) async {
    final api = _Api((m, path, b) {
      if (path.endsWith('/desk/menu/video')) {
        return {
          'items': [
            {'name': 'Party Wear Saree DB1', 'price_paise': 140000, 'options': ['Red', 'Green', 'Blue'],
             'about': 'Soft silk', 'unit': 'pcs', 'clip': 'tok1'},
            {'name': 'Jackson Induction Stove', 'price_paise': 0, 'needs_price': true, 'ask_price': true, 'unit': 'pcs'},
          ],
          'gst': false,
          'shop': {'name': '', 'phone': '', 'area': '', 'offers': [],
                   'qa': [{'question': 'Do you deliver outside Vijayawada?', 'answer': 'Yes, courier all over AP'}]},
          'hints': [],
        };
      }
      if (path.endsWith('/desk/menu/import')) return {'created': 2, 'updated': 0};
      if (path.endsWith('/desk/menu')) return {'items': <Object?>[]};
      return {'ok': true};
    });
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
        askodoxCatalogVideoProvider.overrideWith((ref) =>
            AskodoxCatalogVideo(bytes: Uint8List.fromList([0, 0, 0, 24]), mimeType: 'video/mp4', at: DateTime.now())),
      ],
      child: const MaterialApp(home: AskodoxDeskMenuStepsScreen(businessId: 'b1', startVideo: true)),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('Red, Green, Blue'), findsOneWidget);
    expect(find.text('Ask price'), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeskMenuStepsClip-0')), findsOneWidget, reason: 'the item\'s own reel');
    expect(find.byKey(const Key('askodoxDeskMenuStepsClip-1')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsSave')));
    await tester.pumpAndSettle();
    final saved = api.calls['POST /api/pos/businesses/b1/desk/menu/import'] as Map?;
    final items = saved?['items'] as List;
    expect(items.length, 2, reason: 'the no-price item goes in as "ask the price"');
    expect((items[1] as Map)['ask_price'], true);
    expect((items[0] as Map)['clip'], 'tok1', reason: 'the reel is saved with the item on the yes');
    expect(find.textContaining('Yes, courier all over AP'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsShopYes')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('PATCH /api/pos/businesses/b1'), isFalse, reason: 'no shop details: nothing to change');
    final qa = api.calls['POST /api/pos/businesses/b1/desk/menu/video/qa'] as Map?;
    expect(((qa?['qa'] as List).single as Map)['answer'], 'Yes, courier all over AP');
  });

  testWidgets('menu: a menu photo (?photo=1 asks at once) and a shelf photo fill the check; AI sections in ⋮; no old page',
      (tester) async {
    final api = _Api((m, path, b) {
      if (path.endsWith('/desk/menu/photo')) {
        return {
          'items': [
            {'name': 'Idli', 'price_paise': 3000},
            {'name': 'Vada', 'price_paise': 0, 'needs_price': true},
          ],
          'gst': false,
        };
      }
      if (path.endsWith('/desk/menu/shelf')) {
        return {
          'items': [
            {'name': 'Good Day 100g', 'brand': 'Britannia', 'pack': '100 g', 'price_paise': 3000, 'price_from': 'mrp',
             'photo': 'm:8901063', 'credit': 'Photo: Open Food Facts'},
          ],
          'gst': true,
        };
      }
      if (path.endsWith('/desk/menu/import')) return {'created': 1, 'updated': 0};
      if (path.endsWith('/desk/menu')) {
        return {
          'items': [
            {'id': 'i1', 'name': 'Biryani', 'price_paise': 18000, 'available': true},
          ]
        };
      }
      return {'ok': true};
    });
    final picker = _Picker();
    await _pumpPicker(tester, api, picker, const AskodoxDeskMenuStepsScreen(businessId: 'b1', startPhoto: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuPhotoCamera')), findsOneWidget, reason: '?photo=1 asks for the photo at once');
    await tester.tap(find.byKey(const Key('askodoxDeskMenuPhotoGallery')));
    await tester.pumpAndSettle();
    expect(picker.asked, ['photos']);
    final sent = api.calls['POST /api/pos/businesses/b1/desk/menu/photo'] as Map?;
    expect((sent?['images'] as List).single['mime'], 'image/jpeg');
    expect(find.byKey(const Key('askodoxDeskMenuSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsSave')));
    await tester.pumpAndSettle();
    final saved = api.calls['POST /api/pos/businesses/b1/desk/menu/import'] as Map?;
    expect((saved?['items'] as List).length, 1, reason: 'the item without a price is never saved');
    expect(find.byKey(const Key('askodoxDeskMenuSteps3')), findsOneWidget);
    // Shelf photo: every pack with its brand, MRP and the photo credit.
    await _pumpPicker(tester, api, picker, const AskodoxDeskMenuStepsScreen(key: ValueKey('again'), businessId: 'b1'));
    await tester.pump(const Duration(seconds: 6)); // the "left out" note goes
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsAdd')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -200)); // it stands under the "fill my shop" button
    await tester.pump();
    expect(find.byKey(const Key('askodoxDeskMenuBulkHint')), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, 400));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxDeskMenuShelf')));
    await tester.pumpAndSettle();
    expect(picker.asked.last, 'camera');
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/desk/menu/shelf'), isTrue);
    expect(find.textContaining('Britannia'), findsOneWidget);
    expect(find.textContaining('MRP'), findsOneWidget);
    expect(find.textContaining('Open Food Facts'), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeskMenuStepsGst-500')), findsOneWidget);
  });

  testWidgets('menu: the ⋮ has AI sections and no old page; an item opens its section / veg page', (tester) async {
    final api = _Api((m, path, b) => path.endsWith('/desk/menu')
        ? {
            'items': [
              {'id': 'i1', 'name': 'Biryani', 'price_paise': 18000, 'available': true},
            ]
          }
        : {'ok': true});
    await _pump(tester, api, const AskodoxDeskMenuStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsAdd')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuStepsPhoto')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeskMenuStepsSort')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDeskMenuStepsFull')), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsItem-i1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuStepsMore-i1')), findsOneWidget);
  });

  test('a menu item is saved with a price, or as "ask the price"', () {
    expect(askodoxDeskMenuSavable({'price_paise': 100}), isTrue);
    expect(askodoxDeskMenuSavable({'price_paise': 0, 'ask_price': true}), isTrue);
    expect(askodoxDeskMenuSavable({'price_paise': 0, 'needs_price': true}), isFalse);
  });

  testWidgets('menu: step 1 offers a shop video', (tester) async {
    final api = _Api((m, path, b) => path.endsWith('/desk/menu') ? {'items': <Object?>[]} : {'ok': true});
    await _pump(tester, api, const AskodoxDeskMenuStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsAdd')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuStepsVideo')), findsOneWidget);
  });

  test('the website link is found in the person words', () {
    expect(askodoxSiteLinkIn('naa website shop.example.in, items anni pettu'), 'shop.example.in');
    expect(askodoxSiteLinkIn('https://kitchen.example/shop/'), 'https://kitchen.example/shop/');
    expect(askodoxSiteLinkIn('items anni pettu'), '');
  });

  testWidgets('menu: the shop website from the chat -> prove it is yours -> save', (tester) async {
    var proven = false;
    final api = _Api((m, path, b) {
      if (path.endsWith('/desk/menu/site')) {
        return {
          'items': [
            {'name': 'Kanchi Pattu Saree', 'price_paise': 420000, 'pack': 'Red, Green', 'site_url': 'https://shop.example.in/products/k'},
          ],
          'gst': false,
          'how': 'shopify',
          'verified': proven,
          'verify_code': 'askodox-ab12cd',
          'blocked': false,
        };
      }
      if (path.endsWith('/desk/menu/site/import')) return {'created': 1, 'updated': 0};
      if (path.endsWith('/desk/menu')) return {'items': <Object?>[]};
      return {'ok': true};
    });
    await _pump(tester, api,
        const AskodoxDeskMenuStepsScreen(businessId: 'b1', startSite: 'naa website shop.example.in, items anni pettu'));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/desk/menu/site'] as Map?)?['url'], 'shop.example.in');
    expect(find.byKey(const Key('askodoxDeskMenuStepsSiteProve')), findsOneWidget);
    expect(find.text('askodox-ab12cd'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsSave')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.any((k) => k.contains('/site/import')), isFalse, reason: 'not saved before the site is proven');
    proven = true;
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsSiteRecheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxDeskMenuStepsSiteProve')), findsNothing);
    await tester.pump(const Duration(seconds: 12)); // the earlier "prove it first" message goes away
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxDeskMenuStepsSave')));
    await tester.pumpAndSettle();
    final saved = api.calls['POST /api/pos/businesses/b1/desk/menu/site/import'] as Map?;
    expect((saved?['items'] as List).single['site_url'], 'https://shop.example.in/products/k');
  });
}
