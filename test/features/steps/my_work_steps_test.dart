import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/growth/data/growth_repository.dart' show AskodoxPlace;
import 'package:podx/features/steps/presentation/my_work_steps_screen.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:podx/shared/maps/place_row.dart';

/// Owner 2026-11-25: I want work in 3 pieces (made-up data only).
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
  testWidgets('my work, no card: pick work -> name + 18+ -> card saved', (tester) async {
    var saved = false;
    final api = _Api((m, path, b) {
      if (m == 'PUT' && path == '/api/me/work') {
        saved = true;
        return {'ok': true};
      }
      if (path == '/api/me/work/orders') return {'offers': <Object?>[], 'mine': <Object?>[]};
      if (path == '/api/me/work') {
        return saved
            ? {
                'worker': {'name': 'Test Worker', 'work_types': <Object?>[]},
                'links': <Object?>[],
                'docs': <Object?>[],
                'postings': <Object?>[],
                'badge': <String, Object?>{},
              }
            : {
                'worker': null,
                'work_types': [
                  {'key': 'driver', 'en': 'Driver', 'te': 'డ్రైవర్'},
                  {'key': 'cook', 'en': 'Cook', 'te': 'వంట'},
                ],
              };
      }
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxMyWorkStepsScreen());
    expect(find.byKey(const Key('askodoxMyWorkSteps')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxMyWorkStepsType-driver')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsNext')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxMyWorkStepsName')), 'Test Worker');
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsAdult')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsSave')));
    await tester.pumpAndSettle();
    final body = api.calls['PUT /api/me/work'] as Map;
    expect(body['work_types'], ['driver']);
    expect(body['adult'], true);
    expect(find.byKey(const Key('askodoxMyWorkStepsWaiting')), findsOneWidget);
  });

  testWidgets('my work with a card: waiting count, offer answered from the big button', (tester) async {
    final api = _Api((m, path, b) {
      if (path == '/api/me/work/orders') {
        return {
          'offers': [
            {'id': 'o1', 'label': '#7', 'work_en': 'Driver', 'work_te': 'డ్రైవర్', 'authority': 'Test Agency', 'place': 'Town'}
          ],
          'mine': [
            {'id': 'j1', 'label': '#5', 'work_en': 'Cook', 'work_te': 'వంట', 'place': 'Hall', 'status': 'given'}
          ],
        };
      }
      if (path == '/api/me/work') {
        return {
          'worker': {
            'name': 'Test Worker',
            'work_types': [
              {'key': 'driver', 'en': 'Driver'}
            ],
            'jobs': 3,
          },
          'links': [
            {'business_id': 'b1', 'name': 'Test Shop', 'status': 'invited'},
            {'business_id': 'b2', 'name': 'Other Shop', 'status': 'joined'},
          ],
          'docs': <Object?>[],
          'postings': <Object?>[],
          'badge': {'has': false, 'steps': {'jobs': false}, 'need': {'jobs': 10}},
        };
      }
      return {'ok': true};
    });
    await _pump(tester, api, const AskodoxMyWorkStepsScreen());
    expect(find.byKey(const Key('askodoxMyWorkSteps')), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMyWorkStepsOfferRow-o1')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMyWorkStepsJob-j1')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMyWorkStepsLinkRow-b1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsOpen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxMyWorkStepsOffer-o1-take')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.any((k) => k.startsWith('POST /api/me/work/orders/o1')), isTrue);
  });

  // Stage 2 of tester advice 25: the old /me/work page is gone; its card form is the "change card" sheet here.
  testWidgets('change card: distance, day / night / Sundays, Udyam and UPI are saved; 18+ is still needed', (tester) async {
    final api = _Api((m, path, b) {
      if (m == 'PUT' && path == '/api/me/work') return {'ok': true};
      if (path == '/api/me/work/orders') return {'offers': <Object?>[], 'mine': <Object?>[]};
      if (path == '/api/me/work') {
        return {
          'worker': {
            'name': 'Test Worker',
            'town': 'Vuyyuru',
            'km': 10,
            'free_when': ['day'],
            'udyam': '',
            'upi': '',
            'work_types': [
              {'key': 'driver', 'en': 'Driver', 'te': 'డ్రైవర్'},
            ],
          },
          'work_types': [
            {'key': 'driver', 'en': 'Driver', 'te': 'డ్రైవర్'},
            {'key': 'cook', 'en': 'Cook', 'te': 'వంట'},
          ],
          'links': <Object?>[],
          'docs': <Object?>[],
          'postings': <Object?>[],
          'badge': <String, Object?>{},
        };
      }
      return <String, Object?>{};
    });
    await _pump(tester, api, const AskodoxMyWorkStepsScreen());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMyWorkStepsFull')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsCard')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsEdit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMyWorkStepsEditSheet')), findsOneWidget);
    // The saved card fills the boxes.
    expect(find.text('Vuyyuru'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxWorkType-cook')));
    await tester.tap(find.byKey(const ValueKey('askodoxWorkWhen-night')));
    await tester.tap(find.byKey(const ValueKey('askodoxWorkWhen-sundays')));
    await tester.drag(find.byKey(const Key('askodoxWorkKm')), const Offset(200, 0));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('askodoxWorkUpi')), 'worker@upi');
    await tester.enterText(find.byKey(const Key('askodoxWorkUdyam')), 'UDYAM-AP-01-0000001');
    // 18+ untick = Save waits.
    await tester.ensureVisible(find.byKey(const Key('askodoxWorkAdult')));
    await tester.tap(find.byKey(const Key('askodoxWorkAdult')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('askodoxWorkSave')));
    expect(tester.widget<FilledButton>(find.byKey(const Key('askodoxWorkSave'))).onPressed, isNull);
    await tester.tap(find.byKey(const Key('askodoxWorkAdult')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxWorkSave')));
    await tester.pumpAndSettle();
    final body = api.calls['PUT /api/me/work'] as Map;
    expect(body['name'], 'Test Worker');
    expect((body['work_types'] as List).toSet(), {'driver', 'cook'});
    expect((body['free_when'] as List).toSet(), {'day', 'night', 'sundays'});
    expect(body['km'] as int, greaterThan(10));
    expect(body['upi'], 'worker@upi');
    expect(body['udyam'], 'UDYAM-AP-01-0000001');
    expect(body['adult'], true);
  });

  AskodoxJson worker({Object? lat, Object? lon}) => {
        'worker': {'name': 'Test Worker', 'town': 'Vuyyuru', 'km': 10, 'free_when': ['day'], 'lat': lat, 'lon': lon,
          'work_types': [
            {'key': 'driver', 'en': 'Driver'}
          ]},
        'work_types': [
          {'key': 'driver', 'en': 'Driver'}
        ],
        'links': <Object?>[], 'docs': <Object?>[], 'postings': <Object?>[], 'badge': <String, Object?>{},
      };

  testWidgets('my work: an offer tells about how far, the work he took shows the place and the way (owner 2026-12-27)', (tester) async {
    final api = _Api((m, path, b) => path == '/api/me/work/orders'
        ? {
            'offers': [
              {'id': 'o1', 'label': '#7', 'work_en': 'Driver', 'authority': 'Test Agency', 'place': 'Temple Street', 'km_away': 6}
            ],
            'mine': [
              {'id': 'j1', 'label': '#5', 'work_en': 'Cook', 'place': 'House', 'status': 'taken', 'lat': 16.36, 'lng': 80.84},
              {'id': 'j2', 'label': '#4', 'work_en': 'Parcel', 'place': 'Temple Street → Market', 'status': 'taken', 'lat': 16.36, 'lng': 80.84, 'drop_lat': 16.43, 'drop_lng': 80.99},
              {'id': 'j3', 'label': '#3', 'work_en': 'Cook', 'place': 'Main Road, Gudivada', 'status': 'assigned'},
              {'id': 'j4', 'label': '#2', 'work_en': 'Cook', 'place': '', 'status': 'assigned'},
            ],
          }
        : worker());
    await _pump(tester, api, const AskodoxMyWorkStepsScreen());
    expect(find.byType(AskodoxMap), findsNothing, reason: 'never a map in the list');
    expect(find.text('Test Agency · Temple Street · About 6 km'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxMyWorkStepsOfferRow-o1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxMyWorkStepsOffer-o1-take')), findsOneWidget);
    expect(find.byType(AskodoxMap), findsNothing, reason: 'the exact place only after he takes it');
    await tester.tapAt(const Offset(180, 20));
    await tester.pumpAndSettle();

    Future<void> open(String id) async {
      await tester.ensureVisible(find.byKey(ValueKey('askodoxMyWorkStepsJob-$id')));
      await tester.tap(find.byKey(ValueKey('askodoxMyWorkStepsJob-$id')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('askodoxMyWorkStepsJobDo-$id-done')), findsOneWidget);
    }

    Future<void> shut() async {
      await tester.tapAt(const Offset(180, 20));
      await tester.pumpAndSettle();
    }

    await open('j1');
    expect(tester.widget<AskodoxMap>(find.byType(AskodoxMap)).marks, hasLength(1));
    expect(find.text('Way there'), findsOneWidget);
    await shut();
    await open('j2');
    final marks = tester.widget<AskodoxMap>(find.byType(AskodoxMap)).marks;
    expect(marks, hasLength(2));
    expect((marks.first.icon, marks.last.icon), (Icons.trip_origin, Icons.location_on), reason: 'the start is a ring, the end is the pin, as on the hire page');
    expect((marks.first.at.latitude, marks.last.at.latitude), (16.36, 16.43));
    expect(find.text('Way to the pickup'), findsOneWidget);
    expect(find.text('Way to the drop'), findsOneWidget);
    await shut();
    await open('j3'); // an order from before the map: words only
    expect(find.byType(AskodoxMap), findsNothing);
    expect(find.text('Way there'), findsOneWidget);
    await shut();
    await open('j4');
    expect(find.text('Way there'), findsNothing);
  });

  testWidgets('my work: his town on the map is saved for the distance, the card says only the town', (tester) async {
    final api = _Api((m, path, b) => path == '/api/me/work/orders' ? {'offers': <Object?>[], 'mine': <Object?>[]} : worker());
    await _pump(tester, api, const AskodoxMyWorkStepsScreen());
    Future<Map> save(Future<void> Function() change) async {
      await tester.tap(find.byKey(const Key('askodoxMyWorkStepsCard')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxMyWorkStepsEdit')));
      await tester.pumpAndSettle();
      await change();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('askodoxWorkSave')));
      await tester.tap(find.byKey(const Key('askodoxWorkSave')));
      await tester.pumpAndSettle();
      return api.calls['PUT /api/me/work'] as Map;
    }

    var body = await save(() async => expect(find.byKey(const Key('askodoxWorkTownMap')), findsOneWidget));
    expect((body['town'], body['lat'], body['lon'], body.containsKey('lat')), ('Vuyyuru', null, null, true));
    body = await save(() async {
      final box = tester.widget<TextField>(find.byKey(const Key('askodoxWorkTown'))).controller!;
      AskodoxPickedPlaces.keep(box, const AskodoxPlace(latitude: 16.402345, longitude: 80.882345, label: 'Vuyyuru, Andhra Pradesh, near Old Bus Stand'));
      box.text = 'Vuyyuru, Andhra Pradesh, near Old Bus Stand';
    });
    expect((body['town'], body['lat'], body['lon']), ('Vuyyuru, Andhra Pradesh', 16.402345, 80.882345));
  });

  testWidgets('my work: a place saved before opens on the card, another town drops it', (tester) async {
    final api = _Api((m, path, b) =>
        path == '/api/me/work/orders' ? {'offers': <Object?>[], 'mine': <Object?>[]} : worker(lat: 16.402345, lon: 80.882345));
    await _pump(tester, api, const AskodoxMyWorkStepsScreen());
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsCard')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMyWorkStepsEdit')));
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxMap), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxWorkTown')), 'Guntur');
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxMap), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('askodoxWorkSave')));
    await tester.tap(find.byKey(const Key('askodoxWorkSave')));
    await tester.pumpAndSettle();
    final body = api.calls['PUT /api/me/work'] as Map;
    expect((body['town'], body['lat'], body['lon']), ('Guntur', null, null));
  });

  test('the town on the card: a place without a name is no town, no corner beside his home, his own words stay', () {
    String town(String box, {bool pinned = true, bool te = false}) => askodoxWorkTownWords(box, pinned: pinned, te: te);
    for (final te in [true, false]) {
      expect(town('${askodoxWithoutNumbers('16.36123, 80.84123', te)}, near Bus stand', te: te), '');
    }
    expect(town('Near the temple, Vuyyuru'), 'Near the temple, Vuyyuru');
    expect(town('Vuyyuru, near Bus stand', pinned: false), 'Vuyyuru, near Bus stand');
    expect(town('x' * 90, pinned: false).length, 60);
  });
}
