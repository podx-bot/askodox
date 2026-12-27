import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAppActionRoute;
import 'package:podx/features/steps/presentation/said_attendance_card.dart';
import 'package:podx/features/steps/presentation/staff_steps_screens.dart';

/// Owner 2026-11-24: today's attendance and salary in 3 pieces (made-up data only).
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
  testWidgets('attendance: here today number, tap a person, mark present', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST') return {'ok': true};
      return {
        'counts': {'present': 1},
        'people': [
          {'ref': 'r1', 'name': 'Ravi', 'role': 'cashier', 'today': {'status': 'P', 'in_at': '2026-11-24T04:00:00Z'}},
          {'ref': 'r2', 'name': 'Sita', 'role': 'cook', 'today': null},
        ],
      };
    });
    await _pump(tester, api, const AskodoxAttendanceStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxAttendanceSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAttendanceStepsRow-r2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAttendanceStepsRow-r2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAttStepsMark-r2-P')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.any((k) => k.startsWith('POST') && k.contains('attendance')), isTrue);
  });

  testWidgets('owner 2026-12-26: a person\'s month opens from the attendance row, and "Add staff" opens the adding page',
      (tester) async {
    var people = <Map<String, Object?>>[
      {'ref': 'r1', 'name': 'Ravi', 'role': 'cashier', 'today': null},
    ];
    final api = _Api((method, path, body) => {'counts': {'present': 0}, 'people': people});
    final router = GoRouter(initialLocation: '/today', routes: [
      GoRoute(path: '/today', builder: (_, __) => const AskodoxAttendanceStepsScreen(businessId: 'b1')),
      GoRoute(path: '/pos/:id/staff', builder: (_, __) => const Text('staff page')),
      GoRoute(path: '/biz/:id/staff/person/:ref', builder: (_, s) => Text('month ${s.pathParameters['ref']}')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAttendanceStepsRow-r1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAttStepsMonth-r1')));
    await tester.pumpAndSettle();
    expect(find.text('month r1'), findsOneWidget);
    people = [];
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAttendanceStepsNoneAdd')));
    await tester.pumpAndSettle();
    expect(find.text('staff page'), findsOneWidget);
  });

  testWidgets('salary: what is left to give and the give button', (tester) async {
    final api = _Api((method, path, body) => {
          'month': '2026-11',
          'people': [
            {'ref': 'r1', 'name': 'Ravi', 'paid': null, 'salary': {'set': true, 'net_paise': 1200000, 'days': 25}},
            {'ref': 'r2', 'name': 'Sita', 'paid': {'at': 'x'}, 'salary': {'set': true, 'net_paise': 900000, 'days': 26}},
          ],
        });
    await _pump(tester, api, const AskodoxSalaryStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxSalaryStepsRow-r1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSalaryStepsGive')), findsOneWidget);
  });

  test('chat words reach today\'s attendance; names and phones are read safely', () {
    expect(askodoxAppActionRoute('/my-shop/attendance', 'Sita came today'), '/my-shop/attendance?say=Sita+came+today');
    expect(askodoxAppActionRoute('/my-shop/attendance', ''), '/my-shop/attendance');
    final people = [
      {'ref': 'r1', 'name': 'Ravi'},
      {'ref': 'r2', 'name': 'Sita'},
      {'ref': 'r3', 'name': ''},
    ];
    expect([for (final p in askodoxSaidStaff(people, 'sita came today')) p['ref']], ['r2']);
    expect(askodoxSaidStaff(people, 'Kiran came'), isEmpty);
    expect(askodoxSaidStaffPhone('+91 98765 43210'), '9876543210');
    expect(askodoxSaidStaffPhone('12345'), isNull);
  });

  testWidgets('attendance from chat: a named person on the list is marked in one tap', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST') return {'ok': true};
      return {
        'counts': {'present': 0},
        'people': [
          {'ref': 'r2', 'name': 'Sita', 'role': 'cook', 'today': null},
        ],
      };
    });
    await _pump(tester, api, const AskodoxAttendanceStepsScreen(businessId: 'b1', said: 'Sita came today, mark attendance'));
    expect(find.byKey(const Key('askodoxSaidAttOne')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSaidAttMark')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/attendance/mark'] as Map)['ref'], 'r2');
    expect(find.byKey(const Key('askodoxSaidAttDone')), findsOneWidget);
  });

  testWidgets('attendance from chat: someone not on the list -> add card -> save adds, sets day pay, marks present', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/form-fill')) return {'values': {'name': 'Kiran', 'pay': 400}};
      if (path.endsWith('/members')) return {'phone_last4': '3210', 'role': 'attendant', 'label': 'Kiran'};
      if (method != 'GET') return {'ok': true};
      return {
        'counts': {'present': 0},
        'people': [
          {'ref': 'r2', 'name': 'Sita', 'role': 'cook', 'today': null},
        ],
      };
    });
    await _pump(tester, api, const AskodoxAttendanceStepsScreen(businessId: 'b1', said: 'Kiran came today, 400 a day'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSaidAttAdd')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxSaidAttPhone')), '9876543210');
    await tester.ensureVisible(find.byKey(const Key('askodoxSaidAttSave')));
    await tester.tap(find.byKey(const Key('askodoxSaidAttSave')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/members'] as Map)['label'], 'Kiran');
    expect((api.calls['PUT /api/pos/businesses/b1/staff/3210/pay'] as Map)['salary_paise'], 40000);
    expect((api.calls['POST /api/pos/businesses/b1/attendance/mark'] as Map)['ref'], '3210');
    expect(find.byKey(const Key('askodoxSaidAttDone')), findsOneWidget);
  });

  // Tester advice 25 (owner 2026-12-11): the old attendance and salary pages are gone.
  testWidgets('attendance: method, far / at shop, late, from outside and old app are shown under the name', (tester) async {
    final api = _Api((method, path, body) => method == 'POST'
        ? {'ok': true}
        : {
            'counts': {'present': 2, 'absent': 1, 'late': 1, 'far': 1},
            'people': [
              {
                'ref': 'r1',
                'name': 'Ravi',
                'role': 'cashier',
                'today': {
                  'status': 'P',
                  'in_at': '2026-11-24T04:00:00Z',
                  'method': 'face_live',
                  'distance_m': 450,
                  'far': true,
                  'late_min': 12,
                  'note': 'outside old_app',
                },
              },
              {
                'ref': 'r2',
                'name': 'Sita',
                'role': 'cook',
                'today': {'status': 'P', 'in_at': '2026-11-24T03:30:00Z', 'method': 'kiosk_live', 'distance_m': 20, 'far': false},
              },
              {'ref': 'r3', 'name': 'Kiran', 'role': 'waiter', 'today': null},
            ],
          });
    await _pump(tester, api, const AskodoxAttendanceStepsScreen(businessId: 'b1'));
    expect(tester.widget<Text>(find.byKey(const Key('askodoxAttendanceStepsCounts'))).data, 'Absent 1 · Late 1 · Far away 1');
    expect(find.byKey(const Key('askodoxAttTodayOutside-r1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAttTodayOldApp-r1')), findsOneWidget);
    expect(find.text('Far from the shop · 450 m'), findsOneWidget);
    expect(find.text('Live face ✓'), findsOneWidget);
    expect(find.text('Late 12 min'), findsOneWidget);
    expect(find.text('At the shop · 20 m'), findsOneWidget);
    expect(find.text('Shop phone · live face ✓'), findsOneWidget);
    expect(find.byKey(const Key('askodoxAttendanceStepsMarks-r3')), findsNothing);
    expect(find.byKey(const Key('askodoxAttTodayOutside-r2')), findsNothing);
  });

  testWidgets('attendance: overtime takes typed hours', (tester) async {
    final api = _Api((method, path, body) => method == 'POST'
        ? {'ok': true}
        : {
            'counts': {'present': 0},
            'people': [
              {'ref': 'r2', 'name': 'Sita', 'role': 'cook', 'today': null},
            ],
          });
    await _pump(tester, api, const AskodoxAttendanceStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxAttendanceStepsRow-r2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAttStepsMark-r2-OT')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAttStepsOtOther-r2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxAttStepsOtHours-r2')), '2.5');
    await tester.tap(find.byKey(const Key('askodoxAttStepsOtOk-r2')));
    await tester.pumpAndSettle();
    final mark = api.calls['POST /api/pos/businesses/b1/attendance/mark'] as Map;
    expect(mark['status'], 'OT');
    expect(mark['ot_min'], 150);
  });

  testWidgets('salary: rows show days / OT / advance; any person can be marked given', (tester) async {
    final api = _Api((method, path, body) => method == 'POST'
        ? {'ok': true}
        : {
            'month': '2026-11',
            'people': [
              {
                'ref': 'r1',
                'name': 'Ravi',
                'paid': null,
                'salary': {'set': true, 'net_paise': 1200000, 'days': 25, 'ot_hours': 2.0, 'advance_paise': 50000},
              },
              {
                'ref': 'r2',
                'name': 'Sita',
                'paid': null,
                'salary': {'set': true, 'net_paise': 900000, 'days': 26, 'ot_hours': 0, 'advance_paise': 0},
              },
            ],
          });
    await _pump(tester, api, const AskodoxSalaryStepsScreen(businessId: 'b1'));
    expect(find.text('25 days · OT 2.0 h · advance ₹500.00'), findsOneWidget);
    expect(find.byKey(const Key('askodoxSalaryStepsCashbookLine')), findsOneWidget);
    // Sita is not first in the list, but her salary can be marked given from her row.
    await tester.tap(find.byKey(const Key('askodoxSalaryStepsRow-r2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSalaryStepsMonth-r2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSalaryPaid-r2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxSalaryStepsConfirm')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/staff/r2/salary/2026-11/paid'), isTrue);
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/staff/r1/salary/2026-11/paid'), isFalse);
  });
}
