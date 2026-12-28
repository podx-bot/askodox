import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/location/application/location_controller.dart' show deviceLocationGatewayProvider;
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/people_market/directory_screen.dart';
import 'package:podx/features/people_market/posts_screens.dart';
import 'package:podx/features/people_market/rx_screens.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/returns/returns_screens.dart';
import 'package:podx/shared/maps/askodox_map.dart';

import '../location/fakes/fake_device_location_gateway.dart';

/// Marketplace wave 2B (owner 2026-12-11): prescriptions to nearby pharmacies, people's posts and the shops
/// directory end on yes / no / stop and send the right ask to the server.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body, Map<String, Object?> query) reply;
  final calls = <String, Object?>{};
  final queries = <String, Map<String, Object?>>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body, ApiRequestOptions o) async {
    calls['$method $path'] = body;
    queries['$method $path'] = Map.of(o.query);
    return ApiSuccess(reply(method, path, body, o.query) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('GET', path.split('?').first, null, options);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body, options);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body, options);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path, body, options);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path, null, options);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

Future<_Api> _pump(WidgetTester tester, Widget screen,
    Object? Function(String, String, Object?, Map<String, Object?>) reply, {bool gps = true}) async {
  tester.view.physicalSize = const Size(1080, 2800);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final api = _Api(reply);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => screen),
    GoRoute(path: '/posts/:id/talk/:t', builder: (_, s) => Scaffold(appBar: AppBar(), body: Text('TALK ${s.pathParameters['t']}'))),
    GoRoute(path: '/posts/mine', builder: (_, __) => const Scaffold(body: Text('MINE'))),
    GoRoute(path: '/me/prescriptions', builder: (_, __) => const Scaffold(body: Text('MY RX'))),
    GoRoute(path: '/me/prescriptions/new', builder: (_, __) => const Scaffold(body: Text('NEW RX'))),
    GoRoute(path: '/shops/:id', builder: (_, s) => Scaffold(body: Text('SHOP ${s.pathParameters['id']}'))),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      deviceLocationGatewayProvider.overrideWithValue(FakeDeviceLocationGateway(position: gps ? const GeoPoint(17.0, 78.0) : null)),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return api;
}

/// The person marks a place on the big map.
Future<void> _mark(WidgetTester tester, String mapKey, double lat, double lng, String label) async {
  await tester.ensureVisible(find.byKey(Key(mapKey)));
  await tester.tap(find.byKey(Key(mapKey)));
  await tester.pumpAndSettle();
  Navigator.of(tester.element(find.byType(AskodoxMapPinPicker))).pop(AskodoxPlace(latitude: lat, longitude: lng, label: label));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('buyer: a pharmacy reply ends on yes / change / no, yes is sent, H/X means pickup in person', (tester) async {
    final api = await _pump(tester, const AskodoxMyRxScreen(), (m, p, b, q) {
      if (m == 'GET' && p == '/api/pos/me/rx') {
        return {
          'requests': [
            {
              'id': 'rx1', 'status': 'open', 'photos': <String>[],
              'replies': [
                {
                  'business_id': 'b1', 'shop': 'Sai Medicals', 'status': 'replied', 'distance_km': 0.8,
                  'items': [
                    {'name': 'Paracetamol 500', 'qty': 2, 'line_paise': 4000}
                  ],
                  'total_paise': 4000, 'total': '₹40', 'schedule_hx': true, 'checked_by_pharmacist': true,
                  'question': 'Sai Medicals నుండి ₹40 కి తీసుకోనా? అవును / సరిచెయ్యి / కాదు',
                },
              ],
            },
          ],
        };
      }
      return {'id': 'rx1', 'status': 'picked', 'reply': 'Sai Medicals కి ఆర్డర్ పంపాను.'};
    });
    expect(find.byKey(const Key('askodoxMyRxPharmacistLine')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMyRxHx-b1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMyRxWay-b1-delivery')), findsNothing, reason: 'H/X is pickup only');
    await tester.tap(find.byKey(const Key('askodoxMyRx-b1Yes')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/me/rx/rx1/answer'] as Map;
    expect(body['business_id'], 'b1');
    expect(body['answer'], 'yes');
    expect(body['kind'], 'takeaway');
  });

  testWidgets('buyer: సరిచెయ్యి on a pharmacy reply switches pick-up / delivery (H/X: asks other shops); కాదు sends no',
      (tester) async {
    final api = await _pump(tester, const AskodoxMyRxScreen(), (m, p, b, q) {
      if (m == 'GET' && p == '/api/pos/me/rx') {
        return {
          'requests': [
            {
              'id': 'rx1', 'status': 'open', 'photos': <String>[],
              'replies': [
                {
                  'business_id': 'b1', 'shop': 'Sai Medicals', 'status': 'replied', 'items': <Object>[],
                  'total_paise': 4000, 'schedule_hx': false, 'question': 'తీసుకోనా? అవును / సరిచెయ్యి / కాదు',
                },
              ],
            },
          ],
        };
      }
      return {'id': 'rx1', 'status': 'open', 'reply': 'సరే'};
    });
    expect(find.byKey(const Key('askodoxMyRxAddr-b1')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxMyRx-b1Edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMyRxAddr-b1')), findsOneWidget, reason: 'సరిచెయ్యి = home delivery with the address box');
    expect(api.calls.containsKey('POST /api/pos/me/rx/rx1/answer'), isFalse);
    await tester.tap(find.byKey(const Key('askodoxMyRx-b1No')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/me/rx/rx1/answer'] as Map)['answer'], 'no');
  });

  testWidgets('pharmacy: AI names only pre-fill; nothing goes until the pharmacist ticks the check', (tester) async {
    final api = await _pump(tester, const AskodoxShopRxScreen(businessId: 'b1'), (m, p, b, q) {
      if (m == 'GET' && p == '/api/pos/businesses/b1/rx') {
        return {
          'requests': [
            {
              'id': 'rx1', 'status': 'asked', 'area': 'Kothapet', 'distance_km': 1.2, 'photos': <String>[],
              'items': <Object>[], 'ai_names': ['Amoxicillin'], 'ai_note': 'Names the AI read, may be wrong.',
            },
          ],
        };
      }
      return {'id': 'rx1', 'status': 'replied'};
    });
    await tester.tap(find.byKey(const Key('askodoxShopRxOpen-rx1')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const Key('askodoxShopRxName-rx1-0'))).controller!.text, 'Amoxicillin');
    await tester.enterText(find.byKey(const Key('askodoxShopRxPrice-rx1-0')), '85');
    await tester.tap(find.byKey(const Key('askodoxShopRxSend-rx1')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/rx/rx1/reply'), isFalse, reason: 'not checked yet');
    await tester.tap(find.byKey(const Key('askodoxShopRxChecked-rx1')));
    await tester.tap(find.byKey(const Key('askodoxShopRxHx-rx1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxShopRxSend-rx1')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/businesses/b1/rx/rx1/reply'] as Map;
    expect(body['checked'], isTrue);
    expect(body['schedule_hx'], isTrue);
    expect(body['items'], [
      {'name': 'Amoxicillin', 'price_paise': 8500, 'qty': 1}
    ]);
  });

  testWidgets('buyer: the photo goes to the 3 nearest pharmacies the person keeps', (tester) async {
    final old = askodoxReturnPhotoPicker;
    askodoxReturnPhotoPicker = (_) async => 'aGVsbG8=';
    addTearDown(() => askodoxReturnPhotoPicker = old);
    final api = await _pump(tester, const AskodoxRxAskScreen(), (m, p, b, q) {
      if (p == '/api/pos/rx/pharmacies') {
        return {
          'pharmacies': [
            for (final i in [1, 2, 3, 4]) {'id': 'b$i', 'name': 'Shop $i', 'address': '', 'distance_km': i * 0.5},
          ],
        };
      }
      return {'id': 'rx1', 'reply': '3 షాపులకు పంపాను.'};
    });
    expect(find.byKey(const Key('askodoxRxPharmacistLine')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxRxPhoto')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxRxNext')));
    await tester.pumpAndSettle();
    expect(api.queries['GET /api/pos/rx/pharmacies'], {'lat': '17.0', 'lng': '78.0'});
    await tester.tap(find.byKey(const Key('askodoxRxShop-b2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxRxSend')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/me/rx'] as Map;
    expect(body['business_ids'], ['b1', 'b3']);
    expect(body['photos'], ['aGVsbG8=']);
    expect(find.byKey(const Key('askodoxRxReply')), findsOneWidget);
  });

  testWidgets('poster: ASKODOX fills the post, the poster fixes the price and says yes', (tester) async {
    final old = askodoxReturnPhotoPicker;
    askodoxReturnPhotoPicker = (_) async => 'aGVsbG8=';
    addTearDown(() => askodoxReturnPhotoPicker = old);
    final api = await _pump(tester, const AskodoxPostNewScreen(kind: 'vehicle'), (m, p, b, q) {
      if (m == 'POST' && p == '/api/posts') {
        return {
          'id': 'cl1', 'kind': 'vehicle', 'title': 'Honda Activa 5G', 'details': {'brand': 'Honda', 'fuel': 'Petrol'},
          'price_paise': 0, 'status': 'draft', 'reply': 'ఫోటో చూసి వివరాలు నింపాను.',
        };
      }
      if (m == 'PATCH') return {'id': 'cl1', 'status': 'draft'};
      return {'id': 'cl1', 'status': 'live', 'reply': 'పోస్ట్ చేశాను. 30 రోజులు కనిపిస్తుంది.'};
    });
    await tester.tap(find.byKey(const Key('askodoxPostNewPhoto')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPostNewFill')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Honda Activa 5G'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxPostNewPrice')), '42000');
    await tester.tap(find.byKey(const Key('askodoxPostNewYes')));
    await tester.pumpAndSettle();
    final edit = api.calls['PATCH /api/posts/cl1'] as Map;
    expect(edit['price_paise'], 4200000);
    expect((edit['details'] as Map)['brand'], 'Honda');
    expect(api.calls['POST /api/posts/cl1/answer'], {'answer': 'yes'});
    expect(find.byKey(const Key('askodoxPostNewDoneText')), findsOneWidget);
  });

  testWidgets('buyer: talks on the post (no phone), asks a visit for a house, reports a fake', (tester) async {
    final api = await _pump(tester, const AskodoxPostScreen(postId: 'cl1'), (m, p, b, q) {
      if (m == 'GET' && p == '/api/posts/cl1') {
        return {
          'id': 'cl1', 'kind': 'rent', 'title': '2BHK near bus stand', 'price': '₹9,000', 'status': 'live',
          'mine': false, 'photos': <String>[], 'details': {'bhk': '2'}, 'thread_id': '', 'reported': false,
        };
      }
      if (p == '/api/posts/cl1/messages') return {'thread_id': 'clt1', 'messages': <Object>[]};
      return {'reply': 'థాంక్స్.'};
    });
    expect(find.text('BHK: 2'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxPostMsg')), 'Is it free from January?');
    await tester.tap(find.byKey(const Key('askodoxPostMsgSend')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/posts/cl1/messages'], {'text': 'Is it free from January?'});
    expect(find.text('TALK clt1'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPostVisitAsk')), findsOneWidget, reason: 'houses take a visit ask');
    await tester.tap(find.byKey(const Key('askodoxPostReport')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/posts/cl1/report'], {'reason': 'fake'});
  });

  testWidgets('directory: shops by kind and distance, open now and rating; a tap opens the shop', (tester) async {
    final api = await _pump(tester, const AskodoxShopsDirectoryScreen(), (m, p, b, q) {
      if (p == '/api/pos/directory/kinds') {
        return {
          'kinds': [
            {'key': 'food', 'en': 'Food', 'te': 'ఆహారం', 'subs': <Object>[]},
            {'key': 'stay', 'en': 'Stay', 'te': 'బస', 'subs': <Object>[]},
          ],
        };
      }
      return {
        'shops': [
          {
            'id': 'b9', 'name': 'Sri Lodge', 'address': 'Main road', 'open_now': true, 'distance_km': 0.4,
            'kinds': [
              {'en': 'Hotel / lodge', 'te': 'లాడ్జ్'}
            ],
            'rating': 4.5, 'ratings': 12,
          },
        ],
        'reply': '1 షాపులు దొరికాయి.',
      };
    });
    expect(find.text('Sri Lodge'), findsOneWidget);
    expect(find.textContaining('400 m'), findsOneWidget);
    expect(find.textContaining('★ 4.5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxDirKind-stay')));
    await tester.pumpAndSettle();
    expect(api.queries['GET /api/pos/directory']!['kind'], 'stay');
    expect(api.queries['GET /api/pos/directory']!['lat'], '17.0');
    await tester.tap(find.byKey(const Key('askodoxDirShop-b9')));
    await tester.pumpAndSettle();
    expect(find.text('SHOP b9'), findsOneWidget);
  });

  group('places on the map (owner 2026-12-27)', () {
    void photos() {
      final old = askodoxReturnPhotoPicker;
      askodoxReturnPhotoPicker = (_) async => 'aGVsbG8=';
      addTearDown(() => askodoxReturnPhotoPicker = old);
    }

    testWidgets('prescription: the home marked on the map goes with the yes; one map though two replies are open', (tester) async {
      final api = await _pump(tester, const AskodoxMyRxScreen(), (m, p, b, q) {
        if (m != 'GET') return {'id': 'rx1', 'status': 'picked', 'reply': 'ok'};
        return {
          'requests': [
            {
              'id': 'rx1', 'status': 'open', 'photos': <String>[],
              'replies': [
                for (final s in ['b1', 'b2'])
                  {'business_id': s, 'shop': 'Shop $s', 'status': 'replied', 'items': <Object>[], 'total_paise': 4000, 'schedule_hx': false, 'question': 'Take it?'},
              ],
            },
          ],
        };
      });
      for (final s in ['b1', 'b2']) {
        await tester.ensureVisible(find.byKey(Key('askodoxMyRxWay-$s-delivery')));
        await tester.tap(find.byKey(Key('askodoxMyRxWay-$s-delivery')));
        await tester.pumpAndSettle();
        await _mark(tester, 'askodoxMyRxMap-$s', 16.36, s == 'b1' ? 80.84 : 80.85, 'Temple Street');
      }
      expect(find.byType(AskodoxMap), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('askodoxMyRx-b1Yes')));
      await tester.tap(find.byKey(const Key('askodoxMyRx-b1Yes')));
      await tester.pumpAndSettle();
      final body = api.calls['POST /api/pos/me/rx/rx1/answer'] as Map;
      expect((body['kind'], body['address'], body['lat'], body['lng']), ('delivery', 'Temple Street', 16.36, 80.84));
    });

    testWidgets('prescription: with the phone location off the shops are found from a place shown on the map', (tester) async {
      photos();
      final api = await _pump(tester, const AskodoxRxAskScreen(), (m, p, b, q) {
        if (p == '/api/pos/rx/pharmacies') return {'pharmacies': [{'id': 'b1', 'name': 'Shop 1', 'address': '', 'distance_km': 0.5}]};
        return {'id': 'rx1', 'reply': 'ok'};
      }, gps: false);
      await tester.tap(find.byKey(const Key('askodoxRxPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxRxNext')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxRxLocate')), findsOneWidget);
      expect(api.queries.containsKey('GET /api/pos/rx/pharmacies'), isFalse);
      await _mark(tester, 'askodoxRxPlace', 16.36, 80.84, 'Vuyyuru');
      expect(api.queries['GET /api/pos/rx/pharmacies'], {'lat': '16.36', 'lng': '80.84'});
      expect(find.text('Vuyyuru'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxRxSend')));
      await tester.pumpAndSettle();
      final body = api.calls['POST /api/pos/me/rx'] as Map;
      expect((body['lat'], body['lng'], body['area'], body['business_ids'].toString()), (16.36, 80.84, '', '[b1]'));
    });

    testWidgets('prescription: going back for a second photo keeps the place shown on the map and the ticked shops', (tester) async {
      photos();
      final asked = <Object?>[];
      final api = await _pump(tester, const AskodoxRxAskScreen(), (m, p, b, q) {
        if (p != '/api/pos/rx/pharmacies') return {'id': 'rx1', 'reply': 'ok'};
        asked.add(q['lat']);
        return {'pharmacies': [for (final i in [1, 2]) {'id': '${q['lat']}-$i', 'name': 'Shop ${q['lat']}-$i', 'address': ''}]};
      });
      await tester.tap(find.byKey(const Key('askodoxRxPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxRxNext')));
      await tester.pumpAndSettle();
      await _mark(tester, 'askodoxRxPlace', 16.36, 80.84, 'Vuyyuru');
      await tester.tap(find.byKey(const Key('askodoxRxShop-16.36-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxStepBack')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxRxPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxRxNext')));
      await tester.pumpAndSettle();
      expect(find.text('Vuyyuru'), findsOneWidget);
      expect(asked, ['17.0', '16.36'], reason: 'the phone is not read again');
      await tester.tap(find.byKey(const Key('askodoxRxSend')));
      await tester.pumpAndSettle();
      final body = api.calls['POST /api/pos/me/rx'] as Map;
      expect((body['lat'], body['business_ids'].toString(), (body['photos'] as List).length), (16.36, '[16.36-1]', 2));
    });

    Object? post(String m, String p, Object? b, Map<String, Object?> q) {
      if (m == 'POST' && p == '/api/posts') return {'id': 'cl1', 'kind': 'item', 'title': 'Table', 'details': <String, Object?>{}, 'price_paise': 0, 'status': 'draft'};
      if (m == 'PATCH') return {'id': 'cl1', 'status': 'draft'};
      return {'id': 'cl1', 'status': 'live', 'reply': 'ok'};
    }

    testWidgets('post: without the phone location the map shows where it is, and the page goes on', (tester) async {
      photos();
      final api = await _pump(tester, const AskodoxPostNewScreen(kind: 'item'), post, gps: false);
      await tester.tap(find.byKey(const Key('askodoxPostNewPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxPostNewFill')));
      await tester.pumpAndSettle();
      expect(api.calls.containsKey('POST /api/posts'), isFalse);
      expect(find.text('Show on the map where it is.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5)); // the line at the bottom lies over the button
      await tester.pumpAndSettle();
      await _mark(tester, 'askodoxPostNewMap', 16.36123, 80.84123, '16.36123, 80.84123');
      expect(tester.widget<TextField>(find.byKey(const Key('askodoxPostNewArea'))).controller!.text, '',
          reason: 'bare numbers in the public line would show the exact house; the poster writes the area');
      expect(find.byType(AskodoxMap), findsOneWidget);
      await tester.enterText(find.byKey(const Key('askodoxPostNewArea')), 'Temple Street');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxPostNewFill')));
      await tester.pumpAndSettle();
      final body = api.calls['POST /api/posts'] as Map;
      expect((body['area'], body['lat'], body['lng']), ('Temple Street', 16.36123, 80.84123));
    });

    testWidgets('post: the phone place is shown first and a house elsewhere is marked on the map', (tester) async {
      photos();
      final api = await _pump(tester, const AskodoxPostNewScreen(kind: 'item'), post);
      expect(find.byKey(const Key('askodoxPostNewFromPhone')), findsOneWidget);
      await _mark(tester, 'askodoxPostNewMap', 16.36, 80.84, 'Vuyyuru');
      expect(find.byKey(const Key('askodoxPostNewFromPhone')), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxPostNewPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxPostNewFill')));
      await tester.pumpAndSettle();
      expect((api.calls['POST /api/posts'] as Map)['lat'], 16.36);
      await _mark(tester, 'askodoxPostNewMap', 16.43, 80.99, 'Gudivada');
      await tester.tap(find.byKey(const Key('askodoxPostNewYes')));
      await tester.pumpAndSettle();
      final edit = api.calls['PATCH /api/posts/cl1'] as Map;
      expect((edit['lat'], edit['lng']), (16.43, 80.99));
    });

    testWidgets('post: another area written before the yes asks for its place; nothing goes out over the old pin', (tester) async {
      photos();
      final api = await _pump(tester, const AskodoxPostNewScreen(kind: 'item'), post);
      await _mark(tester, 'askodoxPostNewMap', 16.36, 80.84, 'Vuyyuru');
      await tester.tap(find.byKey(const Key('askodoxPostNewPhoto')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxPostNewFill')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('askodoxPostNewArea')), 'Gudivada');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxPostNewYes')));
      await tester.pumpAndSettle();
      expect(api.calls.keys.where((k) => k.startsWith('PATCH') || k.endsWith('/answer')), isEmpty);
      expect(find.text('Show on the map where it is.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await _mark(tester, 'askodoxPostNewMap', 16.43, 80.99, 'Bus stand, Gudivada');
      await tester.tap(find.byKey(const Key('askodoxPostNewYes')));
      await tester.pumpAndSettle();
      final edit = api.calls['PATCH /api/posts/cl1'] as Map;
      expect((edit['area'], edit['lat'], edit['lng']), ('Gudivada', 16.43, 80.99));
      expect(api.calls['POST /api/posts/cl1/answer'], {'answer': 'yes'});
    });

    testWidgets('post: changing a draft moves the place only when a place was shown', (tester) async {
      Object? draft(String m, String p, Object? b, Map<String, Object?> q) => p.endsWith('/threads')
          ? {'threads': <Object>[]}
          : {'id': 'cl1', 'kind': 'item', 'title': 'Table', 'about': '', 'area': 'Abids', 'price_paise': 100, 'status': 'draft', 'mine': true, 'photos': <String>[]};
      var api = await _pump(tester, const AskodoxPostScreen(postId: 'cl1'), draft);
      Future<void> edit(Future<void> Function() change) async {
        await tester.ensureVisible(find.byKey(const Key('askodoxPostDraftEdit')));
        await tester.tap(find.byKey(const Key('askodoxPostDraftEdit')));
        await tester.pumpAndSettle();
        await change();
        await tester.ensureVisible(find.byKey(const Key('askodoxPostDraftEditSave')));
        await tester.tap(find.byKey(const Key('askodoxPostDraftEditSave')));
        await tester.pumpAndSettle();
      }

      await edit(() async => tester.enterText(find.byKey(const Key('askodoxPostDraftEditTitle')), 'Study table'));
      var body = api.calls['PATCH /api/posts/cl1'] as Map;
      expect(body['title'], 'Study table');
      expect(body.containsKey('lat') || body.containsKey('area'), isFalse);

      api = await _pump(tester, const AskodoxPostScreen(postId: 'cl1'), draft);
      await edit(() => _mark(tester, 'askodoxPostDraftEditMap', 16.43, 80.99, 'Gudivada'));
      body = api.calls['PATCH /api/posts/cl1'] as Map;
      expect((body['area'], body['lat'], body['lng']), ('Gudivada', 16.43, 80.99));

      Future<void> area(String words) => edit(() async => tester.enterText(find.byKey(const Key('askodoxPostDraftEditArea')), words));
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(Key('askodoxPostPlaceMoved$key')));
        await tester.pumpAndSettle();
      }

      // Another area without a place: asked once. No = only the words change, and the server hears that it was asked.
      api = await _pump(tester, const AskodoxPostScreen(postId: 'cl1'), draft);
      await area('Kothapet');
      expect(find.text('Abids → Kothapet'), findsOneWidget);
      expect(find.text('No, same place'), findsOneWidget);
      expect(find.byKey(const Key('askodoxPostPlaceMovedEdit')), findsNothing);
      await tester.tapAt(const Offset(10, 10)); // closed without an answer
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxPostPlaceMovedYes')), findsNothing);
      expect(api.calls.containsKey('PATCH /api/posts/cl1'), isFalse);
      expect(find.byKey(const Key('askodoxPostDraftEditSave')), findsOneWidget, reason: 'the boxes are still open');
      await tester.tap(find.byKey(const Key('askodoxPostDraftEditSave')));
      await tester.pumpAndSettle();
      await tap('No');
      body = api.calls['PATCH /api/posts/cl1'] as Map;
      expect((body['area'], body['same_place'], body.containsKey('lat')), ('Kothapet', true, false));

      // Yes = the map, then both go together.
      api = await _pump(tester, const AskodoxPostScreen(postId: 'cl1'), draft);
      await area('Kothapet');
      await tap('Yes');
      Navigator.of(tester.element(find.byType(AskodoxMapPinPicker))).pop(const AskodoxPlace(latitude: 17.36, longitude: 78.54, label: 'x'));
      await tester.pumpAndSettle();
      body = api.calls['PATCH /api/posts/cl1'] as Map;
      expect((body['area'], body['lat'], body['lng'], body.containsKey('same_place')), ('Kothapet', 17.36, 78.54, false));

      // A street added to the same area is the same place: nothing to ask.
      api = await _pump(tester, const AskodoxPostScreen(postId: 'cl1'), draft);
      await area('Abids, Main Road');
      expect((api.calls['PATCH /api/posts/cl1'] as Map)['area'], 'Abids, Main Road');

      // A place the map has no name for: the old area words may not stand over it.
      api = await _pump(tester, const AskodoxPostScreen(postId: 'cl1'), draft);
      await edit(() => _mark(tester, 'askodoxPostDraftEditMap', 16.43123, 80.99123, '16.43123, 80.99123'));
      expect(api.calls.containsKey('PATCH /api/posts/cl1'), isFalse);
      expect(find.text('Write the area name of the new place.'), findsOneWidget);
    });
  });
}
