import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/camera_eyes/camera_eyes_screen.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_spots.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_eyes/eyes_sync.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Camera eyes phase 3 D (docs/designs/camera-eyes-3): goods carried over the unload line at a shop that is not a
// meat shop turn into "about N trips came, write the purchase bill?". Made-up data only.

List<int> _grid({int? row, int col = 24}) {
  final g = List<int>.filled(askodoxEyesGridW * askodoxEyesGridH, 50);
  if (row != null) {
    for (var dx = 0; dx < 3; dx++) {
      for (var dy = 0; dy < 3; dy++) {
        g[(row + dy) * askodoxEyesGridW + col + dx] = 220;
      }
    }
  }
  return g;
}

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

void main() {
  setUp(AskodoxEyesBookStore.forget);
  final key = askodoxEyesNewKey();

  group('runner', () {
    Future<List<Map<String, Object?>>> run({required int walks}) async {
      final boxes = <String>[];
      var now = DateTime(2026, 12, 11, 4, 10);
      final phone = AskodoxEyesPhone(
        secret: 's',
        practiceDone: '2026-12-01',
        cams: [
          const AskodoxEyesCam(
              no: 1, place: 'unload', line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b'), night: false),
        ],
      );
      final grids = <List<int>>[];
      final runner = AskodoxEyesRunner(
        businessId: 'B1',
        phone: phone,
        keyB64: key,
        nightFrom: '22:00',
        nightTo: '06:00',
        meat: false,
        clock: () => now,
        io: AskodoxEyesRunnerIo(
          picture: (cam, {bool sub = true}) async => [1, 2, 3],
          grey: (jpeg, w, h) async => grids.isEmpty ? _grid() : grids.removeAt(0),
          readDisplay: (jpeg, box, decimals) async => null,
          crop: (jpeg, box) => 'abc',
          ask: (b64, decimals) async => null,
          putBox: (box, {bool news = false, String? hint}) async {
            boxes.add(box);
            return true;
          },
          alert: (name) async {},
          alive: (from, to) async => null,
          savePhone: (p) async {},
        ),
      );
      // a person carrying goods walks in over the line [walks] times (no scale at this shop)
      for (var w = 0; w < walks; w++) {
        grids.addAll([_grid(), for (final r in [4, 9, 13, 18, 22, 26]) _grid(row: r), _grid()]);
        for (var i = 0; i < 8; i++) {
          await runner.tick();
          now = now.add(const Duration(milliseconds: 600));
        }
        now = now.add(const Duration(seconds: 40));
      }
      now = now.add(const Duration(minutes: 16));
      await runner.tick();
      return [for (final b in boxes) (await askodoxEyesOpen(b, keyB64: key, businessId: 'B1')).payload!];
    }

    test('two trips over the unload line with no scale make an arrival with 0 kg', () async {
      final opened = await run(walks: 2);
      final a = opened.firstWhere((p) => p['t'] == 'arrival');
      expect(a['kg'], 0.0);
      expect(a['trips'], 2);
      expect(a['crossed'], 2);
      expect(a['weighings'], 0);
      expect(DateTime.parse('${a['last']}').isAfter(DateTime.parse('${a['at']}')), isTrue);
    });

    test('one person stepping over the line once is not a delivery', () async {
      final opened = await run(walks: 1);
      expect(opened.where((p) => p['t'] == 'arrival'), isEmpty);
    });
  });

  test('a 5 kg weighing during unloading is stock in a meat shop; elsewhere only in a busy unloading', () {
    expect(askodoxEyesIsArrival(6, unloadingRecently: true), isTrue);
    expect(askodoxEyesIsArrival(6, unloadingRecently: true, meat: false, recentCrossings: 1), isFalse);
    expect(askodoxEyesIsArrival(6, unloadingRecently: true, meat: false, recentCrossings: 3), isTrue);
    expect(askodoxEyesIsArrival(2, unloadingRecently: true, meat: false, recentCrossings: 5, arrivalWeighings: 4),
        isFalse);
  });

  test('the book keeps a 0 kg arrival, asks once, again once the next day, and done / no / stop end it', () {
    final book = AskodoxEyesBook();
    expect(
        book.add({
          't': 'arrival',
          'at': '2026-12-11T09:40:00.000Z',
          'last': '2026-12-11T10:05:00.000Z',
          'kg': 0.0,
          'trips': 6,
          'crossed': 6,
        }, 1),
        'arrival');
    book.add({'t': 'arrival', 'at': '2026-12-08T09:00:00', 'kg': 10.0, 'trips': 2}, 2);
    final a = book.arrivals.first;
    expect(a.last, '2026-12-11T10:05:00.000Z');
    // only today's and yesterday's arrivals are asked about
    expect(book.purchaseWaiting('2026-12-11').map((x) => x.id), [a.id]);
    expect(book.purchaseWaiting('2026-12-12').map((x) => x.id), [a.id]);
    expect(book.purchaseWaiting('2026-12-13'), isEmpty);

    book.purchase(a.id, 'opened', day: '2026-12-11');
    expect(book.purchaseWaiting('2026-12-11'), isEmpty); // opened today: not asked again today
    expect(book.purchaseWaiting('2026-12-12'), hasLength(1)); // no bill saved: asked once more the next day
    book.purchase(a.id, 'opened', day: '2026-12-12');
    expect(book.purchaseWaiting('2026-12-12'), isEmpty);
    expect(book.purchaseWaiting('2026-12-13'), isEmpty);

    final back = AskodoxEyesBook.fromJson(jsonDecode(jsonEncode(book.toJson())) as Map<String, Object?>);
    expect(back.arrival(a.id)!.purchaseTries, 2);
    expect(back.arrival(a.id)!.last, a.last);

    back.purchase(a.id, 'done');
    expect(back.arrival(a.id)!.purchase, 'done');
    back.purchase(a.id, 'stop');
    expect(back.purchaseOff, isTrue);
    expect(back.arrivalsOff, isFalse); // meat yield cards are separate
    expect(AskodoxEyesBook.fromJson(jsonDecode(jsonEncode(back.toJson())) as Map<String, Object?>).purchaseOff, isTrue);
  });

  test('purchase wording in three languages, with the hour as the camera phone wrote it', () {
    expect(
        askodoxEyesPurchaseAsk(trips: 6, kg: 0, at: '2026-12-11T09:40:00.000Z', last: '2026-12-11T10:05:00.000Z'),
        'సరుకు సుమారు 6 ట్రిప్పులు వచ్చింది (9:40 AM - 10:05 AM). కొనుగోలు బిల్లు రాయనా?');
    expect(askodoxEyesPurchaseAsk(trips: 6, kg: 42.5, at: '2026-12-11T09:40:00', lang: 'en'),
        'Stock came in, about 6 trips, about 42.5 kg (9:40 AM). Write the purchase bill?');
    expect(askodoxEyesPurchaseAsk(trips: 0, kg: 40, at: '2026-12-11T13:05:00', lang: 'hi'),
        'सामान लगभग 40 kg आया (1:05 PM). खरीद का बिल लिखूँ?');
    expect(
        askodoxEyesPurchaseNote(trips: 6, kg: 42.5, at: '2026-12-11T09:40:00', last: '2026-12-11T10:05:00'),
        'కెమెరా: సరుకు సుమారు 6 ట్రిప్పులు, సుమారు 42.5 kg, 9:40 AM - 10:05 AM');
    expect(askodoxEyesMeatPurchaseLine('en'), 'If there is a supplier bill, write the purchase too.');
  });

  test('board 13: camera count against the supplier bill, gently, only when the bill can be counted', () {
    ({int? qtyMilli, String unit, String? pack}) l(int? q, String unit, [String? pack]) =>
        (qtyMilli: q, unit: unit, pack: pack);
    expect(askodoxEyesBillPieces([l(10000, 'kg', 'bag 25 kg')]), 10);
    expect(askodoxEyesBillPieces([l(6000, 'pcs'), l(4000, 'box')]), 10);
    expect(askodoxEyesBillPieces([l(42500, 'kg')]), isNull, reason: 'a weighed line has no count');
    expect(askodoxEyesBillPieces([l(2500, 'pcs')]), isNull, reason: 'half a piece is not a count');
    expect(askodoxEyesBillPieces([l(null, 'pcs')]), isNull);
    expect(askodoxEyesBillPieces(const []), isNull);

    final same = askodoxEyesBillMatch(trips: 10, perTrip: 1, billPieces: 10)!;
    expect(same.same, isTrue);
    expect(same.text, 'కెమెరా లెక్క (10), బిల్లు లెక్క (10) సరిపోయాయి.');
    final gap = askodoxEyesBillMatch(trips: 9, perTrip: 1, billPieces: 10)!;
    expect(gap.same, isFalse);
    expect(gap.text, 'బిల్లులో 10, కెమెరా 9 చూసింది. ఒకసారి చూస్తారా?');
    // trips of 5: one trip short is a gap, less than a trip is not
    expect(askodoxEyesBillMatch(trips: 4, perTrip: 5, billPieces: 22, lang: 'en')!.same, isTrue);
    expect(askodoxEyesBillMatch(trips: 4, perTrip: 5, billPieces: 25, lang: 'en')!.text,
        'Bill says 25, the camera saw about 20. Will you look once?');
    expect(askodoxEyesBillMatch(trips: 0, perTrip: 1, billPieces: 10), isNull);
    expect(askodoxEyesBillMatch(trips: 3, perTrip: 1, billPieces: null), isNull);
  });

  testWidgets('owner phone at a kirana: the arrival asks about the purchase bill, not a chicken lot', (tester) async {
    final u = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    final today = _ymd(u);
    final k = askodoxEyesNewKey();
    SharedPreferences.setMockInitialValues({
      askodoxEyesKeyPrefs: jsonEncode({
        'b1': {'key': k, 'kid': askodoxEyesKid(k)}
      }),
    });
    late String sealed;
    await tester.runAsync(() async {
      sealed = await askodoxEyesSeal({
        't': 'arrival',
        'at': '${today}T09:40:00.000Z',
        'last': '${today}T10:05:00.000Z',
        'kg': 0.0,
        'trips': 6,
        'weighings': 0,
        'crossed': 6,
        'item': 'chicken',
        'per_trip': 10,
      }, keyB64: k, businessId: 'b1', seq: 1);
    });
    final api = _Api((m, path, body) {
      if (path.endsWith('/camera-eyes/plan')) {
        return {'kind': 'kirana', 'places': [], 'night': {'from': '22:00', 'to': '06:00'}};
      }
      if (path.contains('/camera-eyes/relay')) {
        return {
          'boxes': [
            {'seq': 1, 'box': sealed}
          ],
          'last': 1,
          'more': false,
        };
      }
      if (path.contains('/camera-eyes/alerts')) return {'alerts': [], 'quiet_tonight': false};
      return <String, Object?>{};
    });
    tester.view.physicalSize = const Size(1080, 3400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final card = find.byKey(ValueKey('askodoxEyesPurchase-${today}T09:40:00.000Z'));
    await tester.runAsync(() async {
      await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
        child: const MaterialApp(home: AskodoxCameraEyesScreen(businessId: 'b1')),
      ));
      for (var i = 0; i < 40 && card.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    expect(card, findsOneWidget);
    expect(find.textContaining('about 6 trips (9:40 AM - 10:05 AM). Write the purchase bill?'), findsOneWidget);
    expect(find.byKey(ValueKey('askodoxEyesArrival-${today}T09:40:00.000Z')), findsNothing); // no yield lot
    await tester.runAsync(() async {
      await tester.tap(find.descendant(of: card, matching: find.textContaining('No')).first);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(card, findsNothing);
    final book = await tester.runAsync(() => AskodoxEyesBookStore.load('b1'));
    expect(book!.arrival('${today}T09:40:00.000Z')!.purchase, 'no');
  });
}

class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async =>
      ApiSuccess(reply(method, path.split('?').first, body) as T);

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('GET', path, null);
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
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}
