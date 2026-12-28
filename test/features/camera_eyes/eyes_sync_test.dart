import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_fill.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_eyes/eyes_sync.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Camera eyes phase 3 B (design docs/designs/camera-eyes-3/): camera lines in the day close. One shared owner book,
// today's sales scale vs bills (learning week answered right there), drawer openings next to the cash bills.

void main() {
  setUp(AskodoxEyesBookStore.forget);

  group('lines', () {
    test('drawer: the day report or the live counts, whichever is higher; no drawer spot = no line', () {
      final book = AskodoxEyesBook();
      expect(askodoxEyesDrawerOn(book, '2026-12-13'), isNull);
      book.add({
        't': 'counts',
        'day': '2026-12-13',
        'cams': {
          'Counter': {'place': 'drawer', 'visits': 40, 'busy_s': 0},
          'Door': {'place': 'door', 'in': 9, 'out': 0},
        }
      }, 1);
      expect(askodoxEyesDrawerOn(book, '2026-12-13'), 40);
      book.add({'t': 'day', 'day': '2026-12-13', 'drawer': 46}, 2);
      expect(askodoxEyesDrawerOn(book, '2026-12-13'), 46);
      expect(askodoxEyesDrawerLine(drawer: 46, cashBills: 38, lang: 'te'),
          'కెమెరా: డ్రాయర్ సుమారు 46 సార్లు తెరిచారు (చిల్లర, ఖర్చులు కూడా కలిపి) · cash bills 38');
      expect(askodoxEyesDrawerLine(drawer: 46, cashBills: null, lang: 'en'),
          'Camera: the drawer opened about 46 times (change and expenses too)');
      expect(askodoxEyesDrawerLine(drawer: 46, cashBills: 38, lang: 'hi'), contains('46 बार'));
      expect(askodoxEyesDrawerLine(drawer: 0, cashBills: 38, lang: 'te'), isNull);
      expect(askodoxEyesDrawerLine(drawer: null, cashBills: 38, lang: 'te'), isNull);
    });

    test('sales line in te / hi / en; learning asks "is this right?"', () {
      final sale = AskodoxEyesBookSale(key: 'k', day: '2026-12-13', sec: 36000, grams: 14000, ix: 0);
      final offer = AskodoxEyesSalesCard(
          day: '2026-12-13', mode: AskodoxEyesSalesMode.offer, cameraKg: 241, billKg: 225, missing: [sale]);
      expect(askodoxEyesDayCloseSalesLine(offer, 'te'), 'కెమెరా: ఈ రోజు కాటా 241 kg, బిల్లులు 225 kg · 1 కాటాలు బిల్లులో లేవు');
      final learn = AskodoxEyesSalesCard(
          day: '2026-12-13', mode: AskodoxEyesSalesMode.learn, cameraKg: 241, billKg: 225, missing: [sale]);
      expect(askodoxEyesDayCloseSalesLine(learn, 'te'), endsWith('సరైనదేనా?'));
      expect(askodoxEyesDayCloseSalesLine(learn, 'hi'), endsWith('सही है?'));
      expect(askodoxEyesDayCloseSalesLine(offer, 'en'), contains('1 weighings have no bill'));
    });
  });

  testWidgets('day close: not paired = no camera lines', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _Api((m, path, body) => throw StateError('no call expected: $path'));
    await tester.runAsync(() async {
      await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
        child: const MaterialApp(home: Scaffold(body: AskodoxEyesDayCloseLines(businessId: 'b1', cashBills: 3))),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await tester.pump();
    });
    expect(find.byKey(const Key('askodoxEyesDayCloseSales')), findsNothing);
    expect(find.byKey(const Key('askodoxEyesDayCloseDrawer')), findsNothing);
  });

  testWidgets('day close: learning-week sales line answered right there, drawer line beside the cash bills',
      (tester) async {
    const plan = {
      'night': {'from': '22:00', 'to': '06:00'}
    };
    final today = askodoxEyesTodayFor(plan, DateTime.now());
    final key = askodoxEyesNewKey();
    SharedPreferences.setMockInitialValues({
      askodoxEyesKeyPrefs: jsonEncode({
        'b1': {'key': key, 'kid': askodoxEyesKid(key)}
      }),
    });
    late List<String> sealed;
    await tester.runAsync(() async {
      sealed = [
        await askodoxEyesSeal({
          't': 'sales',
          'day': today,
          's': [
            [36000, 1250, 0],
            [37000, 900, 0],
          ],
          'spots': [
            {'ix': 0, 'product_id': 'p1', 'product_name': 'Chicken'}
          ],
        }, keyB64: key, businessId: 'b1', seq: 1),
        await askodoxEyesSeal({
          't': 'counts',
          'day': today,
          'cams': {
            'Counter': {'place': 'drawer', 'visits': 46, 'busy_s': 0}
          }
        }, keyB64: key, businessId: 'b1', seq: 2),
      ];
    });
    final api = _Api((m, path, body) {
      if (path.endsWith('/camera-eyes/plan')) return plan;
      if (path.contains('/camera-eyes/relay')) {
        return {
          'boxes': [
            for (final (i, b) in sealed.indexed) {'seq': i + 1, 'box': b}
          ],
          'last': sealed.length,
          'more': false,
        };
      }
      if (path.contains('/camera-eyes/weighed')) return {'day': today, 'closed': false, 'lines': []};
      return <String, Object?>{};
    });
    await tester.runAsync(() async {
      await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
        child: const MaterialApp(home: Scaffold(body: AskodoxEyesDayCloseLines(businessId: 'b1', cashBills: 38))),
      ));
      for (var i = 0; i < 40 && find.byKey(const Key('askodoxEyesDayCloseSales')).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    expect(find.text('Camera: today the scale saw 2.15 kg, bills have 0 kg · 2 weighings have no bill. Is this right?'),
        findsOneWidget);
    expect(find.text('Camera: the drawer opened about 46 times (change and expenses too) · cash bills 38'), findsOneWidget);
    expect(find.byKey(const Key('askodoxEyesDayCloseSalesShow')), findsNothing); // learning week: no bills offered
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('askodoxEyesDayCloseSalesYes')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(find.byKey(const Key('askodoxEyesDayCloseSales')), findsNothing);
    final saved = jsonDecode((await SharedPreferences.getInstance()).getString(askodoxEyesBookPrefs)!) as Map;
    expect(((saved['b1'] as Map)['sales_answers'] as Map)[today], 'ok');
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
