import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/returns/returns_screens.dart';
import 'package:podx/shared/maps/askodox_map.dart';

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

/// The person marks a place on the big map.
Future<void> _mark(WidgetTester tester, String mapKey, double lat, double lng, String label) async {
  await tester.ensureVisible(find.byKey(Key(mapKey)));
  await tester.tap(find.byKey(Key(mapKey)));
  await tester.pumpAndSettle();
  Navigator.of(tester.element(find.byType(AskodoxMapPinPicker))).pop(AskodoxPlace(latitude: lat, longitude: lng, label: label));
  await tester.pumpAndSettle();
}

/// Where the phone's map app was opened to.
List<String> _ways(WidgetTester tester) {
  final opened = <String>[];
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
    if (c.method == 'launch') opened.add('${(c.arguments as Map)['url']}');
    return true;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  return opened;
}

Future<_Api> _pump(WidgetTester tester, Widget screen, Object? Function(String, String, Object?) reply, {double height = 3600}) async {
  tester.view.physicalSize = Size(1080, height);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final api = _Api(reply);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: screen),
  ));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  test('return status words for both sides (owner 2026-12-05)', () {
    expect(askodoxReturnStatus('asked', true), 'షాపు నిర్ణయం కోసం');
    expect(askodoxReturnStatus('refunded', false), 'Refunded');
    expect(askodoxReturnStatus('pickup', false), 'Pickup on the way');
    expect(askodoxReturnStatus('odd', false), 'odd');
  });

  test('photo look words: a doubt only asks the owner to check, never a no', () {
    expect(askodoxReturnPhotoWord('matches', false), contains('shows'));
    expect(askodoxReturnPhotoWord('not_seen', true), contains('మీరు చూడండి'));
    expect(askodoxReturnPhotoWord('', true), '');
    expect(askodoxReturnPhotoMax, 3);
  });

  group('the pickup place (owner 2026-12-27)', () {
    Future<_Api> form(WidgetTester tester, Object? place) async {
      final api = await _pump(tester, const AskodoxMyReturnsScreen(bill: 'i1'), (m, p, b) {
        if (p.endsWith('/options/i1')) {
          return {
            'invoice_id': 'i1', 'likely': 'asked', if (place != null) 'place': place,
            'lines': [{'line_no': 1, 'name': 'Shirt', 'qty_milli': 1000, 'amount_paise': 50000, 'never': false}],
          };
        }
        if (m == 'POST') return {'id': 'r1', 'status': 'asked'};
        return {'returns': <Object>[]};
      });
      await tester.tap(find.byKey(const Key('askodoxReturnLine-1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxReturnReason-size')));
      await tester.pumpAndSettle();
      return api;
    }

    Future<Map<Object?, Object?>> send(WidgetTester tester, _Api api) async {
      await tester.ensureVisible(find.byKey(const Key('askodoxReturnSend')));
      await tester.tap(find.byKey(const Key('askodoxReturnSend')));
      await tester.pumpAndSettle();
      return api.calls['POST /api/me/returns'] as Map;
    }

    const home = {'address': '4-12, Temple Street, Vuyyuru', 'lat': 16.36, 'lng': 80.84};

    testWidgets('the form starts from where the bill was delivered and sends that place', (tester) async {
      final api = await form(tester, home);
      expect(find.text('4-12, Temple Street, Vuyyuru'), findsOneWidget);
      expect(find.byType(AskodoxMap), findsOneWidget);
      final body = await send(tester, api);
      expect((body['address'], body['lat'], body['lng']), ('4-12, Temple Street, Vuyyuru', 16.36, 80.84));
    });

    testWidgets('an older server gives no place: the form asks, words alone send no pin', (tester) async {
      final api = await form(tester, null);
      expect(find.byType(AskodoxMap), findsNothing);
      await tester.enterText(find.byKey(const Key('askodoxReturnAddress')), '9-9, Main Road');
      await tester.pumpAndSettle();
      final body = await send(tester, api);
      expect(body['address'], '9-9, Main Road');
      expect(body.containsKey('lat'), isFalse);
    });

    testWidgets('another place on the map takes the old address with it; who brings it sends no home', (tester) async {
      var api = await form(tester, home);
      await _mark(tester, 'askodoxReturnMap', 16.43, 80.99, 'Bus stand, Gudivada');
      expect(find.text('4-12, Temple Street, Vuyyuru'), findsNothing);
      // The box holds the new place's words now (it used to be left empty): a house number goes in front of them.
      await tester.enterText(find.byKey(const Key('askodoxReturnAddress')), '5-5, Bus stand, Gudivada');
      await tester.pumpAndSettle();
      var body = await send(tester, api);
      expect((body['address'], body['lat'], body['lng']), ('5-5, Bus stand, Gudivada', 16.43, 80.99));

      // Nothing written after the move: the map's own words go, the form is not stuck with an empty box.
      await tester.pumpWidget(const SizedBox());
      api = await form(tester, home);
      await _mark(tester, 'askodoxReturnMap', 16.43, 80.99, 'Bus stand, Gudivada');
      body = await send(tester, api);
      expect((body['address'], body['lat'], body['lng']), ('Bus stand, Gudivada', 16.43, 80.99));

      await tester.pumpWidget(const SizedBox());
      api = await form(tester, home);
      await tester.ensureVisible(find.byKey(const Key('askodoxReturnBringSelf')));
      await tester.tap(find.byKey(const Key('askodoxReturnBringSelf')));
      await tester.pumpAndSettle();
      body = await send(tester, api);
      expect(body['bring_self'], true);
      expect(body.containsKey('lat'), isFalse);
    });

    testWidgets('an earlier address is never sent under a place nobody can compare: the person is asked', (tester) async {
      const old = {'address': '4-12, Temple Street, Vuyyuru', 'lat': null, 'lng': null};
      Future<void> tap(String key) async {
        await tester.tap(find.byKey(Key('askodoxFilledAddress$key')));
        await tester.pumpAndSettle();
      }

      // Yes: the same home, now with its pin.
      var api = await form(tester, old);
      await _mark(tester, 'askodoxReturnMap', 16.36, 80.84, 'Temple Street');
      expect(find.byType(AskodoxMap), findsNothing, reason: 'not settled yet');
      await tap('Yes');
      expect(find.byType(AskodoxMap), findsOneWidget);
      var body = await send(tester, api);
      expect((body['address'], body['lat'], body['lng']), ('4-12, Temple Street, Vuyyuru', 16.36, 80.84));

      // No: the old address goes. Something written before it does not save it.
      await tester.pumpWidget(const SizedBox());
      api = await form(tester, old);
      await tester.enterText(find.byKey(const Key('askodoxReturnAddress')), 'Flat 3, 4-12, Temple Street, Vuyyuru');
      await tester.pumpAndSettle();
      await _mark(tester, 'askodoxReturnMap', 16.43, 80.99, 'Bus stand, Gudivada');
      await tap('No');
      body = await send(tester, api);
      expect((body['address'], body['lat'], body['lng']), ('The place shown on the map', 16.43, 80.99));

      // Put away without an answer: as it was before, words without a pin.
      await tester.pumpWidget(const SizedBox());
      api = await form(tester, old);
      await _mark(tester, 'askodoxReturnMap', 16.43, 80.99, 'Bus stand, Gudivada');
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      body = await send(tester, api);
      expect((body['address'], body.containsKey('lat')), ('4-12, Temple Street, Vuyyuru', false));
    });

    testWidgets('shop: a return asked for is accepted or not taken, in those words', (tester) async {
      final api = await _pump(tester, const AskodoxShopReturnsScreen(businessId: 'b1'), (m, p, b) => {
            'returns': [
              {'id': 'a', 'shop': 'Kirana', 'number': 'a', 'status': 'asked', 'reason': 'size', 'lines': <Object>[], 'photos': <String>[], 'address': 'Door a'}
            ],
            'rules': null,
          });
      expect(find.text('I accept'), findsOneWidget);
      expect(find.text('Yes'), findsNothing);
      await tester.ensureVisible(find.text('We cannot take it'));
      await tester.tap(find.text('We cannot take it'));
      await tester.pumpAndSettle();
      final sent = api.calls.entries.where((e) => e.key.startsWith('POST')).toList();
      expect(sent, hasLength(1));
      expect('${sent.single.value}', contains('false'));
    });

    testWidgets('shop: one map at a time, the way there by pin or by words, nothing once it is done', (tester) async {
      final ways = _ways(tester);
      Map<String, Object?> row(String id, String status, {double? lat, bool bring = false}) => {
            'id': id, 'shop': 'Kirana', 'number': id, 'status': status, 'reason': 'size', 'lines': <Object>[], 'photos': <String>[],
            'address': 'Door $id', 'bring_self': bring, 'pickup_at': '2026-12-27T18:00:00', if (lat != null) ...{'lat': lat, 'lng': 80.84},
          };
      await _pump(tester, const AskodoxShopReturnsScreen(businessId: 'b1'), (m, p, b) => {
            'returns': [row('a', 'asked', lat: 16.36), row('b', 'accepted', lat: 16.43), row('c', 'pickup'), row('d', 'refunded'), row('e', 'accepted', bring: true)],
            'rules': null,
          }, height: 7800);
      expect(find.textContaining('Kirana · ').evaluate().length, 5, reason: 'every row is on the screen');
      expect(find.byType(AskodoxMap), findsNothing, reason: 'never a map in every row');
      for (final id in ['a', 'b']) {
        await tester.tap(find.byKey(Key('askodoxShopReturnPlace-$id')));
        await tester.pumpAndSettle();
        expect(find.byType(AskodoxMap), findsOneWidget);
        expect(find.byKey(Key('askodoxShopReturnMap-$id')), findsOneWidget);
      }
      expect(find.byKey(const Key('askodoxShopReturnPlace-c')), findsNothing);
      for (final id in ['d', 'e']) {
        expect(find.byKey(Key('askodoxShopReturnWay-$id')), findsNothing);
      }
      await tester.tap(find.byKey(const Key('askodoxShopReturnWay-a')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxShopReturnWay-c')));
      await tester.pumpAndSettle();
      expect(ways, [contains('destination=16.36%2C80.84'), contains('destination=Door+c')]);
    });
  });
}
