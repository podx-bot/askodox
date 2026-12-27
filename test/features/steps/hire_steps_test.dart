import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/hire_steps_screen.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:podx/shared/maps/place_row.dart';

/// Owner 2026-11-25: Hire a worker in 3 pieces (made-up data only).
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};
  final asked = <String, Map<String, Object?>>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) {
    asked[path] = options.query;
    return _go('GET', path.split('?').first, null);
  }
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

/// A place marked on the map: the words in the box and the point beside them, as the picker and the bar give it.
Future<void> _mark(WidgetTester tester, String boxKey, String label, double lat, double lng) async {
  final box = tester.widget<TextField>(find.byKey(Key(boxKey))).controller!;
  AskodoxPickedPlaces.keep(box, AskodoxPlace(latitude: lat, longitude: lng, label: label));
  box.text = label;
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('hire: no bookings -> what work -> where / when -> through whom -> booked', (tester) async {
    var booked = false;
    final api = _Api((m, path, b) {
      if (path == '/api/hire/work-types') {
        return {
          'work_types': [
            {'key': 'driver', 'en': 'Driver', 'te': 'డ్రైవర్'}
          ]
        };
      }
      if (m == 'POST' && path == '/api/hire/orders') {
        booked = true;
        return {'ok': true};
      }
      if (path == '/api/hire/orders') {
        return {
          'orders': booked
              ? [
                  {'id': 'h1', 'label': '#1', 'work_en': 'Driver', 'work_te': 'డ్రైవర్', 'authority': 'Test Agency', 'status': 'asked'}
                ]
              : <Object?>[]
        };
      }
      if (path == '/api/hire/options') {
        return {
          'options': [
            {'kind': 'business', 'business_id': 'b1', 'name': 'Test Agency', 'address': 'Main Road', 'team': 4, 'price_paise': 50000}
          ]
        };
      }
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxHireStepsScreen());
    expect(find.byKey(const Key('askodoxHireSteps')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsType-driver')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxHireStepsPlace')), 'Test Street');
    await tester.enterText(find.byKey(const Key('askodoxHireStepsWhen')), 'tomorrow 9');
    await tester.tap(find.byKey(const Key('askodoxHireStepsNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsOption-b1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxHireStepsBookYes')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/hire/orders'] as Map;
    expect(body['business_id'], 'b1');
    expect(body['work_type'], 'driver');
    expect(body['place'], 'Test Street');
    expect(find.byKey(const ValueKey('askodoxHireStepsOrder-h1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxHireStepsNew')), findsOneWidget);
  });

  testWidgets('hire: moving work asks pickup + drop, day chips fill the time (owner 2026-12-10)', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/hire/work-types') {
        return {
          'work_types': [
            {'key': 'parcel', 'en': 'Parcel', 'te': 'పార్సిల్', 'moves': true}
          ]
        };
      }
      if (path == '/api/hire/orders') return {'orders': <Object?>[], 'ok': true};
      if (path == '/api/hire/options') {
        return {
          'options': [
            {'kind': 'business', 'business_id': 'b1', 'name': 'Test Agency', 'price_paise': 50000}
          ]
        };
      }
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxHireStepsScreen());
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsType-parcel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxHireStepsDrop')), findsOneWidget);
    expect(find.byKey(const Key('askodoxHireStepsPlaceMap')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxHireStepsPlace')), 'Test Shop');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxHireStepsNext')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('GET /api/hire/options'), isFalse, reason: 'no drop yet');
    await tester.enterText(find.byKey(const Key('askodoxHireStepsDrop')), 'Test Market');
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxHireStepsWhen-1')));
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsWhen-1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxHireStepsNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsOption-b1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxHireStepsBookYes')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/hire/orders'] as Map;
    expect(body['place'], 'Test Shop');
    expect(body['drop'], 'Test Market');
    expect('${body['at']}', isNotEmpty);
  });

  testWidgets('hire: a done booking is rated from its sheet', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/hire/work-types') return {'work_types': <Object?>[]};
      if (path == '/api/hire/orders') {
        return {
          'orders': [
            {'id': 'h2', 'label': '#2', 'work_en': 'Cook', 'work_te': 'వంట', 'authority': 'Test Agency', 'status': 'done', 'worker_name': 'Test Worker'}
          ]
        };
      }
      return {'ok': true};
    });
    await _pump(tester, api, const AskodoxHireStepsScreen());
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsOrder-h2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsRate-h2-5')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/hire/orders/h2/rating'] as Map)['stars'], 5);
  });

  Object? shop(String m, String path, {bool moves = false}) => switch (path) {
        '/api/hire/work-types' => {
            'work_types': [
              {'key': 'work', 'en': 'Work', 'te': 'పని', 'moves': moves}
            ]
          },
        '/api/hire/orders' => {'orders': <Object?>[], 'ok': true},
        '/api/hire/options' => {
            'options': [
              {'kind': 'business', 'business_id': 'b1', 'name': 'Test Agency', 'address': 'Main Road', 'team': 4, 'km_away': 0.4},
              {'kind': 'independent', 'worker': 'w1', 'name': 'Test Worker', 'label': 'Independent', 'km_away': 3},
              {'kind': 'business', 'business_id': 'b2', 'name': 'No Place Agency', 'address': 'Side Road', 'team': 1, 'km_away': null},
            ]
          },
        _ => <String, Object?>{},
      };

  Future<void> book(WidgetTester tester, String option) async {
    await tester.tap(find.byKey(const Key('askodoxHireStepsNext')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('askodoxHireStepsOption-$option')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxHireStepsBookYes')));
    await tester.pumpAndSettle();
  }

  testWidgets('hire: the place on the map goes with the order, who is near comes with about how far (owner 2026-12-27)', (tester) async {
    final api = _Api((m, path, b) => shop(m, path));
    await _pump(tester, api, const AskodoxHireStepsScreen());
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsType-work')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxHireStepsPlaceMap')), findsOneWidget);
    expect(find.byType(AskodoxMap), findsNothing, reason: 'nothing marked, no map');
    await _mark(tester, 'askodoxHireStepsPlace', 'Temple Street, Vuyyuru', 16.361234, 80.841234);
    expect(find.byType(AskodoxMap), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxHireStepsPlace')), '4-12, Temple Street, Vuyyuru');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxHireStepsNext')));
    await tester.pumpAndSettle();
    final near = api.asked['/api/hire/options']!;
    expect((near['lat'], near['lon']), ('16.361', '80.841'), reason: 'a web address is kept in logs: not the exact door');
    expect(find.textContaining('Within 1 km'), findsOneWidget);
    expect(find.textContaining('About 3 km'), findsOneWidget);
    expect(find.text('Side Road · 1 people'), findsOneWidget, reason: 'no place, no distance');
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsOption-b1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxHireStepsBookYes')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/hire/orders'] as Map;
    expect((body['place'], body['lat'], body['lng']), ('4-12, Temple Street, Vuyyuru', 16.361234, 80.841234));
    expect(body.containsKey('drop_lat'), isFalse);
  });

  testWidgets('hire: another address drops the pin, and the order goes with words only', (tester) async {
    final api = _Api((m, path, b) => shop(m, path));
    await _pump(tester, api, const AskodoxHireStepsScreen());
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsType-work')));
    await tester.pumpAndSettle();
    await _mark(tester, 'askodoxHireStepsPlace', 'Temple Street, Vuyyuru', 16.361234, 80.841234);
    await tester.enterText(find.byKey(const Key('askodoxHireStepsPlace')), 'Main Road, Gudivada ${'x' * 200}');
    await tester.pump();
    await tester.pump();
    expect(find.byType(AskodoxMap), findsNothing);
    await book(tester, 'b2');
    expect(api.asked['/api/hire/options']!.containsKey('lat'), isFalse);
    final body = api.calls['POST /api/hire/orders'] as Map;
    expect(body.containsKey('lat'), isFalse);
    expect('${body['place']}'.length, 120, reason: 'the server refuses a longer address');
  });

  testWidgets('hire: moving work shows both places on ONE map and sends both', (tester) async {
    final api = _Api((m, path, b) => shop(m, path, moves: true));
    await _pump(tester, api, const AskodoxHireStepsScreen());
    await tester.tap(find.byKey(const ValueKey('askodoxHireStepsType-work')));
    await tester.pumpAndSettle();
    await _mark(tester, 'askodoxHireStepsPlace', 'Temple Street', 16.36, 80.84);
    await _mark(tester, 'askodoxHireStepsDrop', 'Market, Gudivada', 16.43, 80.99);
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxMap), findsOneWidget);
    expect(tester.widget<AskodoxMap>(find.byType(AskodoxMap)).marks, hasLength(2));
    await book(tester, 'w1');
    final body = api.calls['POST /api/hire/orders'] as Map;
    expect((body['worker'], body['lat'], body['lng'], body['drop_lat'], body['drop_lng']), ('w1', 16.36, 80.84, 16.43, 80.99));
  });
}
