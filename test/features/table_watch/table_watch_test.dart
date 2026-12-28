import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/table_watch/table_report_screen.dart';
import 'package:podx/features/table_watch/table_watch_logic.dart';
import 'package:podx/features/table_watch/table_watch_screen.dart';

/// Owner 2026-11-27: table watch from the table QR (made-up data only).
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add('$method $path');
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('GET', path.split('?').first, null);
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

void main() {
  test('state words, minutes and the order of the tables', () {
    expect(askodoxTableWatchText('empty', false), 'Available');
    expect(askodoxTableWatchText('unseen', true), 'వెళ్ళి పలకరించాలి');
    expect(askodoxTableWatchText('something new', false), 'Available');
    for (final state in askodoxTableWatchStates) {
      expect(askodoxTableWatchText(state, true).contains('లేదు'), isFalse, reason: state);
    }
    expect(askodoxTableWatchTime('empty', 30), '');
    expect(askodoxTableWatchTime('seated', 6), '06m');
    expect(askodoxTableWatchTime('eating', 65), '1h 05m');
    expect(askodoxTableWatchTime('waiting', -3), '00m');
    expect(askodoxTableWatchAlert('T5', 5, false), 'Table T5 · seated 5 min. Go and take the order.');
    final ordered = askodoxTableWatchOrder([
      {'id': 't1', 'state': 'empty', 'minutes': 0},
      {'id': 't2', 'state': 'seated', 'minutes': 2},
      {'id': 't3', 'state': 'waiting', 'minutes': 6},
      {'id': 't4', 'state': 'eating', 'minutes': 25},
      {'id': 't5', 'state': 'unseen', 'minutes': 5},
      {'id': 't6', 'state': 'empty', 'minutes': 0},
      {'id': 't7', 'state': 'waiting', 'minutes': 14},
    ]);
    expect([for (final t in ordered) t['id']], ['t5', 't7', 't3', 't2', 't4', 't1', 't6']);
  });

  testWidgets('the page: unseen on top with its alert; "I am going" and "They left" call the shop', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    var seen = false;
    final api = _Api((method, path, body) {
      if (method == 'POST') {
        if (path.endsWith('/seen')) seen = true;
        return {'ok': true, 'changed': true};
      }
      return {
        'now': '2026-11-27T06:05:00+00:00',
        'unseen_minutes': 5,
        'counts': {'empty': 1, 'seated': seen ? 1 : 0, 'unseen': seen ? 0 : 1, 'waiting': 1, 'eating': 0},
        'tables': [
          {'id': 't1', 'name': 'T1', 'state': 'empty', 'minutes': 0},
          {'id': 't2', 'name': 'T2', 'state': 'waiting', 'minutes': 6, 'pos_order_id': 'ord1'},
          {'id': 't5', 'name': 'T5', 'state': seen ? 'seated' : 'unseen', 'minutes': 5, 'seen': seen},
        ],
        'alerts': seen
            ? <Object?>[]
            : [
                {'table_id': 't5', 'table_name': 'T5', 'minutes': 5},
              ],
      };
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp(theme: AppTheme.light, home: const AskodoxTableWatchScreen(businessId: 'b1')),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('askodoxTableWatch')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxTableWatchBusy'))).data, '2 / 3');
    expect(find.byKey(const ValueKey('askodoxTableWatchAlert-t5')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('askodoxTableWatchState-t5'))).data, 'Go to them');
    expect(tester.widget<Text>(find.byKey(const ValueKey('askodoxTableWatchTime-t2'))).data, '06m');
    expect(find.byKey(const ValueKey('askodoxTableWatchTime-t1')), findsNothing);
    // The unseen table is the first tile.
    final first = tester.getTopLeft(find.byKey(const ValueKey('askodoxTableWatchTable-t5')));
    final free = tester.getTopLeft(find.byKey(const ValueKey('askodoxTableWatchTable-t1')));
    expect(first.dy < free.dy || (first.dy == free.dy && first.dx < free.dx), isTrue);

    await tester.tap(find.byKey(const ValueKey('askodoxTableWatchTable-t5')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTableWatchTakeOrder')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTableWatchSeen')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('POST /api/pos/businesses/b1/desk/table-watch/t5/seen'));
    expect(find.byKey(const ValueKey('askodoxTableWatchAlert-t5')), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('askodoxTableWatchState-t5'))).data, 'Seated');

    await tester.tap(find.byKey(const ValueKey('askodoxTableWatchTable-t5')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTableWatchSeen')), findsNothing); // already attended
    await tester.tap(find.byKey(const Key('askodoxTableWatchFree')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('POST /api/pos/businesses/b1/desk/table-watch/t5/free'));

    // The open page reads the tables again by itself.
    final before = api.calls.where((c) => c.startsWith('GET')).length;
    await tester.pump(askodoxTableWatchRefresh);
    await tester.pump();
    expect(api.calls.where((c) => c.startsWith('GET')).length, before + 1);
  });

  test('dirty, waiting list and report words (owner 2026-12-09)', () {
    expect(askodoxTableWatchText('dirty', false), 'Clean it');
    expect(askodoxTableWatchTime('dirty', 7), '07m');
    expect(askodoxTableWaitLine('Ravi', 4, 12), 'Ravi · 4 · 12m');
    expect(askodoxTableNextAsk('Ravi', 4, 'T2', false), 'Ravi (4 people) are waiting. Table T2 fits them. Call them?');
    expect(askodoxTableNextAsk('Ravi', 4, 'T2', true).contains('లేదు'), isFalse);
    expect(askodoxTableWaitWhatsApp('', 'x'), isNull);
    expect(askodoxTableWaitWhatsApp('919848022338', 'Table ready')!.toString(), 'https://wa.me/919848022338?text=Table%20ready');
    expect(askodoxTableHour(7), '07:00');
    final ordered = askodoxTableWatchOrder([
      {'id': 'a', 'state': 'empty', 'minutes': 0},
      {'id': 'b', 'state': 'dirty', 'minutes': 3},
      {'id': 'c', 'state': 'unseen', 'minutes': 6},
      {'id': 'd', 'state': 'waiting', 'minutes': 9},
    ]);
    expect([for (final t in ordered) t['id']], ['c', 'b', 'd', 'a']);
  });

  testWidgets('dirty table, the one "call them?" card and adding to the waiting list', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    var cleaned = false;
    final api = _Api((method, path, body) {
      if (method == 'POST') {
        if (path.endsWith('/clean')) cleaned = true;
        if (path.endsWith('/call')) return {'ok': true, 'whatsapp_to': '', 'whatsapp_text': 'ready'};
        return {'ok': true, 'changed': true, 'next': <Object?>[]};
      }
      return {
        'unseen_minutes': 5,
        'clean_alert_minutes': 10,
        'counts': {'empty': cleaned ? 2 : 1, 'dirty': cleaned ? 0 : 1},
        'tables': [
          {'id': 't1', 'name': 'T1', 'state': 'empty', 'minutes': 0},
          {'id': 't2', 'name': 'T2', 'state': cleaned ? 'empty' : 'dirty', 'minutes': 4, 'dirty': !cleaned},
        ],
        'alerts': <Object?>[],
        'waitlist': [
          {'id': 'w1', 'name': 'Ravi', 'people': 2, 'state': 'waiting', 'waited': 12},
          {'id': 'w2', 'name': 'Sita', 'people': 2, 'state': 'waiting', 'waited': 3},
        ],
        'next': [
          {'wait_id': 'w1', 'name': 'Ravi', 'people': 2, 'table_id': 't1', 'table_name': 'T1'},
          if (cleaned) {'wait_id': 'w2', 'name': 'Sita', 'people': 2, 'table_id': 't2', 'table_name': 'T2'},
        ],
      };
    });
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp(theme: AppTheme.light, home: const AskodoxTableWatchScreen(businessId: 'b1')),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(tester.widget<Text>(find.byKey(const ValueKey('askodoxTableWatchState-t2'))).data, 'Clean it');
    expect(find.byKey(const ValueKey('askodoxTableWait-w1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTableNext')), findsOneWidget); // ONE card, the oldest party
    expect(find.textContaining('Ravi (2 people)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('askodoxTableWatchTable-t2')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('POST /api/pos/businesses/b1/desk/table-watch/t2/clean'));
    expect(tester.widget<Text>(find.byKey(const ValueKey('askodoxTableWatchState-t2'))).data, 'Available');

    // owner 2026-12-28: Call / Next party / Not now (ends the suggestions)
    expect(find.descendant(of: find.byKey(const Key('askodoxTableWaitStop')), matching: find.text('Not now')), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    expect(find.text('Next party'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTableWaitEdit')));
    await tester.pump();
    expect(find.textContaining('Sita (2 people)'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTableWaitYes')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('POST /api/pos/businesses/b1/desk/table-wait/w2/call'));
    await tester.tap(find.byKey(const Key('askodoxTableWaitStop')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTableNext')), findsNothing);

    await tester.tap(find.byKey(const Key('askodoxTableWaitAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxTableWaitPeople-4')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxTableWaitSave')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('POST /api/pos/businesses/b1/desk/table-wait'));
  });

  testWidgets('the table report shows the numbers, the busiest hour and each table', (tester) async {
    final api = _Api((method, path, body) => {
          'days': 1,
          'turns': 5,
          'avg_sit_minutes': 34,
          'avg_clean_minutes': 6,
          'left_without_order': 1,
          'busiest_hour': 20,
          'hours': [
            for (var h = 0; h < 24; h++) {'hour': h, 'turns': h == 20 ? 3 : (h == 13 ? 2 : 0)},
          ],
          'tables': [
            {'table_id': 't1', 'name': 'T1', 'turns': 3, 'avg_minutes': 30},
          ],
          'waitlist': {'added': 2, 'seated': 1, 'left': 1, 'avg_wait_minutes': 8},
        });
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp(theme: AppTheme.light, home: const AskodoxTableReportScreen(businessId: 'b1')),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.widget<Text>(find.byKey(const Key('askodoxTableReportTurns'))).data, '5');
    expect(tester.widget<Text>(find.byKey(const Key('askodoxTableReportBusy'))).data, 'Busiest hour: 20:00');
    expect(find.byKey(const ValueKey('askodoxTableReportRow-t1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTableReportWeek')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(api.calls.where((c) => c == 'GET /api/pos/businesses/b1/desk/table-report').length, 2);
  });
}
