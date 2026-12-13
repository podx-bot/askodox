import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/camera_eyes/camera_eyes_screen.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_fill.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_eyes/eyes_sync.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Camera eyes phase 2, owner side (docs/designs/camera-eyes-2, section 4): F1 sales scale -> bills on a yes,
// F3 open + check-in reminder, F6 / F7 the day report, F8 counter waits. Made-up data only.

AskodoxEyesBookSale _sale(int sec, int grams, {String day = '2026-12-10', int ix = 0, String pid = 'p1'}) =>
    AskodoxEyesBookSale(
        key: '${day.replaceAll('-', '')}-$sec-$ix', day: day, sec: sec, grams: grams, ix: ix, productId: pid);

/// A bill line [afterS] seconds after the 10:00 IST weighing of day 2026-12-10.
AskodoxEyesBillLine _line(int afterS, double kg, {String txn = '', bool cancelled = false}) => AskodoxEyesBillLine(
    at: askodoxEyesSaleAt('2026-12-10', 36000).add(Duration(seconds: afterS)), kg: kg, txn: txn, cancelled: cancelled);

void main() {
  setUp(AskodoxEyesBookStore.forget); // one in-memory book per business (phase 3)
  group('the book keeps the new boxes', () {
    test('sales rows: item from the spot, no double rows, learning week start, saved and read back', () {
      final book = AskodoxEyesBook();
      final box = <String, Object?>{
        't': 'sales',
        'day': '2026-12-10',
        's': [
          [36000, 1250, 0],
          [36100, 2000, 1],
          [36200, 3, 0], // below 5 g: not a weighing
        ],
        'spots': [
          {'ix': 0, 'product_id': 'p1', 'product_name': 'Chicken'},
          {'ix': 1, 'product_id': '', 'product_name': ''},
        ],
      };
      expect(book.add(box, 1), 'sales');
      expect(book.add(box, 2), ''); // the same box again
      expect(book.sales, hasLength(2));
      expect(book.sales.first.key, '20261210-36000-0');
      expect(book.sales.first.productName, 'Chicken');
      expect(book.sales.last.productId, '');
      expect(book.scaleSince, '2026-12-10');
      expect(askodoxEyesClockOf(book.sales.first.at), '10:00');

      expect(book.add({'t': 'open', 'day': '2026-12-10', 'at': '2026-12-10T08:52:00'}, 3), 'open');
      expect(book.add({'t': 'open', 'day': '2026-12-10', 'at': '2026-12-10T09:30:00'}, 4), ''); // first one stays
      expect(book.add({'t': 'day', 'day': '2026-12-10', 'sales_n': 2}, 5), 'day');
      expect(book.add({'t': 'wait', 'at': '2026-12-10T11:20:00'}, 6), 'wait');
      expect(book.add({'t': 'wait', 'at': '2026-12-10T11:20:00'}, 7), '');

      final back = AskodoxEyesBook.fromJson(jsonDecode(jsonEncode(book.toJson())) as Map<String, Object?>);
      expect(back.sales, hasLength(2));
      expect(back.sales.first.productId, 'p1');
      expect(back.opens['2026-12-10'], '2026-12-10T08:52:00');
      expect(back.reports['2026-12-10']?['sales_n'], 2);
      expect(back.waits, ['2026-12-10T11:20:00']);
      expect(back.scaleSince, '2026-12-10');
    });

    test('old sales rows go after 8 days; day reports keep 30 days', () {
      final book = AskodoxEyesBook(sales: [_sale(36000, 1000, day: '2026-12-01'), _sale(36000, 1000)]);
      book.rowAnswers['20261201-36000-0'] = 'cash';
      book.tidySales('2026-12-11');
      expect(book.sales.map((s) => s.day), ['2026-12-10']);
      expect(book.rowAnswers, isEmpty);
      for (var d = 1; d <= 35; d++) {
        book.add({'t': 'day', 'day': '2026-11-${(d % 30 + 1).toString().padLeft(2, '0')}'}, d);
      }
      expect(book.reports.length, lessThanOrEqualTo(30));
    });
  });

  group('F1 weighings with no bill', () {
    test('a bill from 2 min before to 30 min after, within 5% (at least 30 g), matches', () {
      final s = [_sale(36000, 1000)];
      expect(askodoxEyesUnbilled(s, [_line(600, 1.04)]), isEmpty);
      expect(askodoxEyesUnbilled(s, [_line(-120, 1.0)]), isEmpty);
      expect(askodoxEyesUnbilled(s, [_line(-121, 1.0)]), hasLength(1)); // billed before it was weighed
      expect(askodoxEyesUnbilled(s, [_line(1801, 1.0)]), hasLength(1)); // too late
      expect(askodoxEyesUnbilled(s, [_line(60, 1.06)]), hasLength(1)); // 6% off
      expect(askodoxEyesUnbilled([_sale(36000, 200)], [_line(60, 0.229)]), isEmpty); // small: 30 g allowed
    });

    test('closest in time first, each bill line used once; cancelled bills still match', () {
      final sales = [_sale(36000, 1000), _sale(36300, 1000)];
      final left = askodoxEyesUnbilled(sales, [_line(310, 1.0)]);
      expect(left.single.sec, 36000); // the line 10 s after the second weighing is its own
      expect(askodoxEyesUnbilled(sales, [_line(10, 1.0, cancelled: true), _line(310, 1.0)]), isEmpty);
    });

    test('a camera-made bill matches its own weighing by key, never another one', () {
      final sales = [_sale(36000, 1000), _sale(36005, 1000)];
      final left = askodoxEyesUnbilled(sales, [_line(5, 1.0, txn: 'eyes-20261210-36000-0')]);
      expect(left.single.sec, 36005);
    });

    test('the card shows only when more than 1 kg and 5% has no bill', () {
      final sales = [for (var i = 0; i < 10; i++) _sale(36000 + i * 600, 1000)];
      final lines = [for (var i = 0; i < 9; i++) _line(i * 600 + 30, 1.0)];
      expect(
          askodoxEyesSalesCardFor(day: '2026-12-10', sales: sales, lines: lines, closed: false, learning: false), isNull);
      final card = askodoxEyesSalesCardFor(
          day: '2026-12-10', sales: [...sales, _sale(43000, 900)], lines: lines, closed: false, learning: false)!;
      expect(card.missing, hasLength(2));
      expect(card.missingKg, closeTo(1.9, 1e-9));
      expect(card.cameraKg, closeTo(10.9, 1e-9));
      expect(card.billKg, closeTo(9, 1e-9));
      expect(card.mode, AskodoxEyesSalesMode.offer);
      expect(askodoxEyesSalesLine(card, te: true, today: '2026-12-10'),
          'ఈ రోజు సేల్స్ కాటా సుమారు 10.9 kg చూసింది, bills లో 9 kg. 2 కాటాలు (1.9 kg) bill లో కనబడలేదు. చూపించనా?');
      expect(
          askodoxEyesSalesCardFor(day: '2026-12-10', sales: sales, lines: const [], closed: true, learning: false)!.mode,
          AskodoxEyesSalesMode.report);
      expect(
          askodoxEyesSalesCardFor(day: '2026-12-10', sales: sales, lines: const [], closed: false, learning: true)!.mode,
          AskodoxEyesSalesMode.learn);
    });

    test('learning week: 7 days from the first scale day, money offer only after 3 "right" days', () {
      expect(askodoxEyesSalesLearning('2026-12-06', '2026-12-01', 5), isTrue);
      expect(askodoxEyesSalesLearning('2026-12-08', '2026-12-01', 3), isFalse);
      expect(askodoxEyesSalesLearning('2026-12-08', '2026-12-01', 2), isTrue);
    });

    test('which days get a card: day over, not answered, within 6 days, newest first', () {
      final sales = [
        _sale(1, 1000, day: '2026-12-11'),
        _sale(1, 1000, day: '2026-12-10'),
        _sale(1, 1000, day: '2026-12-09'),
        _sale(1, 1000, day: '2026-12-02'),
      ];
      expect(askodoxEyesSalesDays(sales: sales, answers: {'2026-12-09': 'no'}, reported: {}, today: '2026-12-11'),
          ['2026-12-10']);
      expect(
          askodoxEyesSalesDays(sales: sales, answers: const {}, reported: {'2026-12-11'}, today: '2026-12-11'),
          ['2026-12-11', '2026-12-10', '2026-12-09']);
    });

    test('a row: time, kg, item, rough price; the bill row keeps the weighing time', () {
      final s = _sale(37320, 1250); // 10:22
      expect(askodoxEyesSaleRowLine(s, item: 'Chicken', pricePaise: 22000), '10:22 · 1.25 kg · Chicken · ≈₹275');
      expect(askodoxEyesSaleRowLine(s, item: 'Dry fruit', pricePaise: 80, unit: 'g'), '10:22 · 1.25 kg · Dry fruit · ≈₹1000');
      expect(askodoxEyesBillRow(s, 'p1', 'upi'), {
        'key': '20261210-37320-0',
        'at': '2026-12-10T10:22:00+05:30',
        'kg': 1.25,
        'product_id': 'p1',
        'method': 'upi',
      });
      // after midnight (the shop closes at 1 am): still the same business day, the next date
      expect(askodoxEyesBillRow(_sale(86400 + 1800, 500), 'p1', 'cash')['at'], '2026-12-11T00:30:00+05:30');
    });
  });

  group('F3 open + check-in', () {
    Map<String, Object?> today({String date = '2026-12-11'}) => {
          'date': date,
          'boss': true,
          'settings': {'start_time': '09:00', 'grace_min': 10},
          'people': [
            {'ref': '1111', 'name': 'Ravi', 'role': 'staff', 'today': {'status': 'P'}},
            {'ref': '2222', 'name': 'Sita', 'role': 'staff', 'today': null},
            {'ref': '3333', 'name': '', 'role': 'staff', 'today': null},
            {'ref': '4444', 'name': 'Raju', 'role': 'delivery', 'today': null},
            {'ref': '5555', 'name': 'Anu', 'role': 'staff', 'today': {'status': 'leave'}},
          ],
        };

    test('only after the shop opened and check-in time + grace; delivery and leave are not asked', () {
      expect(
          askodoxEyesOpenCardFor(openedWall: '2026-12-11T08:52:00', today: today(), nowIst: DateTime(2026, 12, 11, 9, 5)),
          isNull);
      final c = askodoxEyesOpenCardFor(
          openedWall: '2026-12-11T08:52:00', today: today(), nowIst: DateTime(2026, 12, 11, 9, 11))!;
      expect(c.opened, '08:52');
      expect(c.checkedIn, 1);
      expect(c.notIn, ['Sita', '…3333']);
      expect(askodoxEyesOpenLine(c, true),
          'ఈ రోజు shop 08:52 కి తెరిచారు (కెమెరా). Check-in 1 మంది. ఇంకా check-in చేయనివాళ్లు 2: Sita, …3333. గుర్తుచేయనా?');
      expect(askodoxEyesOpenCardFor(openedWall: null, today: today(), nowIst: DateTime(2026, 12, 11, 10)), isNull);
      // yesterday's opening never asks about today
      expect(
          askodoxEyesOpenCardFor(
              openedWall: '2026-12-10T08:52:00', today: today(), nowIst: DateTime(2026, 12, 11, 10)),
          isNull);
    });

    test('the reminder result says who has no app and that nobody is marked', () {
      final line = askodoxEyesRemindLine({
        'sent': 1,
        'sent_to': ['Sita'],
        'already': [],
        'no_app': ['…3333'],
      }, true);
      expect(line, contains('1 మందికి గుర్తు పంపాను.'));
      expect(line, contains('…3333 కి ASKODOX app లేదు'));
      expect(line, contains('నేను mark చేయను'));
    });
  });

  group('F6 / F7 day report', () {
    test('every number becomes a plain line, and the voice says them', () {
      final box = <String, Object?>{
        't': 'day',
        'day': '2026-12-10',
        'opened': '09:12',
        'closed': '22:05',
        'visits': {
          'queue': [12, 1080, 2400, 12960],
          'chair': [9, 1800, 3000, 19200],
          'floor': [40, 300, 900, 12000],
          'counter': [0, 0, 0, 0],
        },
        'peaks': {'floor': 14},
        'tables': [
          {'table_id': 't1', 'name': 'T1', 'visits': 6, 'busy_s': 7800},
          {'table_id': 't2', 'name': 'T2', 'visits': 0, 'busy_s': 0},
        ],
        'drawer': 46,
        'door_in': 120,
        'sales_n': 31,
        'sales_g': 48250,
      };
      final lines = askodoxEyesDayLines(box,
          te: true, names: {'queue': ('వేచి ఉండే చోట', 'Waiting area'), 'chair': ('chair', 'Chair')}, startTime: '09:00');
      expect(lines, [
        'Shop 09:12 కి తెరిచారు (check-in time 09:00, ఆలస్యం), 22:05 కి మూసారు',
        'వేచి ఉండే చోట: 12 సార్లు, సగటు 18 ని వేచి ఉన్నారు (ఎక్కువ 40 ని)',
        'chair busy 5 గం 20 ని (9 సార్లు)',
        'floor లో 3 గం 20 ని మనుషులు ఉన్నారు, ఒకేసారి ఎక్కువ సుమారు 14',
        'టేబుల్స్: T1 6 సార్లు (2 గం 10 ని)',
        'Drawer సుమారు 46 సార్లు తెరిచారు',
        'Door దగ్గర సుమారు 120 మంది లోపలికి',
        'సేల్స్ కాటా: 31 కాటాలు, సుమారు 48.3 kg',
      ]);
      final say = askodoxEyesDaySay('2026-12-10', lines, true);
      expect(say, startsWith('10 డిసెం కెమెరా report.'));
      expect(say, endsWith('ఇవి కెమెరా అంచనాలు.'));
      expect(askodoxEyesDayLines(box, te: false)[0], 'Opened at 09:12, closed at 22:05');
    });

    test('counter waits: today only, at most 6', () {
      final waits = [for (var h = 9; h < 18; h++) '2026-12-11T${h.toString().padLeft(2, '0')}:05:00'];
      expect(askodoxEyesWaitTimes(['2026-12-10T10:00:00', ...waits], '2026-12-11'),
          ['12:05', '13:05', '14:05', '15:05', '16:05', '17:05']);
    });
  });

  testWidgets('owner phone: camera weighings with no bill become a cash bill on one tap', (tester) async {
    final u = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    // two days back is always an earlier working day, whatever the hour
    final d = DateTime(u.year, u.month, u.day).subtract(const Duration(days: 2));
    final day = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final since = DateTime(u.year, u.month, u.day).subtract(const Duration(days: 12));
    final key = askodoxEyesNewKey();
    final book = AskodoxEyesBook(
      scaleSince:
          '${since.year}-${since.month.toString().padLeft(2, '0')}-${since.day.toString().padLeft(2, '0')}',
      salesAnswers: {'a': 'ok', 'b': 'ok', 'c': 'ok'},
    );
    SharedPreferences.setMockInitialValues({
      askodoxEyesKeyPrefs: jsonEncode({
        'b1': {'key': key, 'kid': askodoxEyesKid(key)}
      }),
      askodoxEyesBookPrefs: jsonEncode({'b1': book.toJson()}),
    });
    late String sealed;
    await tester.runAsync(() async {
      sealed = await askodoxEyesSeal({
        't': 'sales',
        'day': day,
        's': [
          [36000, 1250, 0],
          [37000, 900, 0],
        ],
        'spots': [
          {'ix': 0, 'product_id': 'p1', 'product_name': 'Chicken'}
        ],
      }, keyB64: key, businessId: 'b1', seq: 1);
    });
    final bills = <Object?>[];
    final api = _Api((m, path, body) {
      if (path.endsWith('/camera-eyes/plan')) {
        return {
          'places': [],
          'products_kg': [
            {'id': 'p1', 'name': 'Chicken', 'unit': 'kg', 'price_paise': 22000}
          ],
          'night': {'from': '22:00', 'to': '06:00'},
        };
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
      if (path.contains('/camera-eyes/weighed')) return {'day': day, 'closed': false, 'lines': []};
      if (path.endsWith('/camera-eyes/sales-bills')) {
        bills.add(body);
        final rows = (body as Map)['rows'] as List;
        return {
          'made': [
            for (final r in rows) {'key': (r as Map)['key'], 'invoice_id': 'i', 'number': 'A/1'}
          ],
          'already': [],
          'failed': [],
        };
      }
      if (path.contains('/camera-eyes/alerts')) return {'alerts': [], 'quiet_tonight': false};
      return <String, Object?>{};
    });
    tester.view.physicalSize = const Size(1080, 3400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
        child: const MaterialApp(home: AskodoxCameraEyesScreen(businessId: 'b1')),
      ));
      for (var i = 0; i < 40 && find.byKey(const ValueKey('askodoxEyesSalesCard')).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    expect(find.byKey(const ValueKey('askodoxEyesSalesCard')), findsOneWidget);
    expect(find.textContaining('2 weighings (2.15 kg) have no bill'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesSalesCard-yes'))); // Show them
    await tester.pump();
    expect(find.text('10:00 · 1.25 kg · Chicken · ≈₹275'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(ValueKey('askodoxEyesSaleCash-${day.replaceAll('-', '')}-36000-0')));
      for (var i = 0; i < 20 && bills.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(bills, hasLength(1));
    final rows = (bills.single as Map)['rows'] as List;
    expect(rows.single, {
      'key': '${day.replaceAll('-', '')}-36000-0',
      'at': '${day}T10:00:00+05:30',
      'kg': 1.25,
      'product_id': 'p1',
      'method': 'cash',
    });
    expect(find.textContaining('Made 1 cash bills'), findsOneWidget);
    // the other row is still asked
    expect(find.byKey(ValueKey('askodoxEyesSaleCash-${day.replaceAll('-', '')}-37000-0')), findsOneWidget);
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
