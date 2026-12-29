import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/work_steps_screens.dart';

/// Owner 2026-11-24: job cards, monthly and bookings in 3 pieces (made-up data only).
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};
  final queries = <String, Map<String, Object?>>{};
  final log = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    log.add('$method $path');
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) {
    queries[path.split('?').first] = options.query;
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

/// Lets a sheet open / close and the fake answers land.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _settle(tester);
}

String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
DateTime _todayAt() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day);
}

/// A key inside the sheet on top (the page behind has its own keypad).
Finder _inSheet(String key) => find.descendant(of: find.byType(BottomSheet).last, matching: find.byKey(Key(key)));

void main() {
  testWidgets('job cards: one number + list, then a new job in 3 steps with a token', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST' && path.endsWith('/jobs')) {
        return {'id': 'j2', 'token': 8, 'item': 'Blouse'};
      }
      return {
        'jobs': [
          {'id': 'j1', 'token': 7, 'item': 'Phone screen', 'status': 'working', 'customer_name': 'Ravi', 'balance_paise': 50000, 'in_app': false},
        ],
        'counts': {},
      };
    });
    await _pump(tester, api, const AskodoxJobStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxJobSteps0')), findsOneWidget);
    expect(find.text('#7 Phone screen'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxJobStepsNew')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxJobSteps1')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('askodoxJobStepsNext1'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('askodoxJobStepsItem')), 'Blouse');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxJobStepsNext1')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxJobSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxJobStepsSave')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('askodoxJobSteps3')), findsOneWidget);
    expect(find.textContaining('8'), findsWidgets);
    final sent = api.calls['POST /api/pos/businesses/b1/jobs'] as Map;
    expect(sent['item'], 'Blouse');
  });

  testWidgets('monthly: who paid -> how much -> done', (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST') return {'month': '2026-12', 'members': [], 'owed_paise': 0};
      return {
        'month': '2026-12',
        'owed_paise': 50000,
        'members': [
          {'id': 'm1', 'name': 'Ravi', 'plan': 'Gym', 'status': 'active', 'left_paise': 50000, 'late': false},
        ],
      };
    });
    await _pump(tester, api, const AskodoxMonthlyStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxMonthlySteps1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxMonthlyStepsRow-m1')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxMonthlySteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxMonthlyStepsGot')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('askodoxMonthlySteps3')), findsOneWidget);
    final sent = api.calls['POST /api/pos/businesses/b1/monthly/members/m1/pay'] as Map;
    expect(sent['amount_paise'], 50000);
  });

  testWidgets('bookings: today\'s number and the list', (tester) async {
    final api = _Api((method, path, body) => {
          'bookings': [
            {'id': 'k1', 'item': 'Room 101', 'customer_name': 'Laxmi', 'status': 'booked', 'people': 2, 'mode': 'day'},
          ],
        });
    await _pump(tester, api, const AskodoxBookingStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxBookingSteps0')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBookingStepsRow-k1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBookingStepsRow-k1')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('askodoxBookingStepsQr-k1')), findsOneWidget);
  });

  // ---- 2026-12-11 (tester advice 25): what the old pages did, now on the 3-step pages.
  testWidgets('job cards: open / delivered / cancelled chips, details + advance + ready by on a new job, details on tap',
      (tester) async {
    final api = _Api((method, path, body) {
      if (method == 'POST' && path.endsWith('/jobs')) {
        return {
          'id': 'j2', 'token': 8, 'item': 'Blouse', 'ready_by': '2026-12-12', //
          'estimate_paise': 80000, 'advance_paise': 20000, 'balance_paise': 60000,
        };
      }
      if (method == 'PATCH') return {'id': 'j1', 'status': 'ready'};
      return {
        'jobs': [
          {
            'id': 'j1', 'token': 7, 'item': 'Phone screen', 'status': 'working', 'customer_name': 'Ravi', //
            'details': 'Crack on the top corner', 'estimate_paise': 150000, 'advance_paise': 50000,
            'balance_paise': 100000, 'ready_by': '2026-12-12', 'in_app': true,
          },
        ],
        'counts': {'working': 1, 'delivered': 4, 'cancelled': 1},
      };
    });
    await _pump(tester, api, const AskodoxJobStepsScreen(businessId: 'b1'));
    expect(find.text('In progress (1)'), findsOneWidget);
    expect(find.text('Delivered (4)'), findsOneWidget);
    expect(api.queries['/api/pos/businesses/b1/jobs']?['status'], 'open');
    await _tap(tester, 'askodoxJobsTab-delivered');
    expect(api.queries['/api/pos/businesses/b1/jobs']?['status'], 'delivered');
    await _tap(tester, 'askodoxJobsTab-open');
    expect(api.queries['/api/pos/businesses/b1/jobs']?['status'], 'open');
    expect(find.textContaining('Adv.'), findsOneWidget);

    // Tap a job: what to do, the money, the next step.
    await _tap(tester, 'askodoxJobStepsRow-j1');
    expect(find.byKey(const Key('askodoxJobStepsDetails')), findsOneWidget);
    expect(find.text('Crack on the top corner'), findsOneWidget);
    expect(find.byKey(const Key('askodoxJobStepsMoney')), findsOneWidget);
    expect(find.byKey(const Key('askodoxJobStepsQr-j1')), findsOneWidget);
    await _tap(tester, 'askodoxJobStepsMove-j1-ready');
    expect(api.calls['PATCH /api/pos/businesses/b1/jobs/j1'], {'status': 'ready'});
    expect(find.text('The customer was told in ASKODOX.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // the note goes away
    await _settle(tester);

    // A new job: details + ready by on step 1, estimate + advance on step 2.
    await _tap(tester, 'askodoxJobStepsNew');
    await tester.enterText(find.byKey(const Key('askodoxJobStepsItem')), 'Blouse');
    await tester.enterText(find.byKey(const Key('askodoxJobDetails')), 'Long sleeves, size 36');
    await tester.pump();
    expect(find.byKey(const Key('askodoxJobReady')), findsOneWidget);
    expect(find.text('Ready by Tomorrow'), findsOneWidget);
    await _tap(tester, 'askodoxJobStepsNext1');
    expect(find.byKey(const Key('askodoxJobSteps2')), findsOneWidget);
    for (final k in ['8', '0', '0']) {
      await tester.tap(find.byKey(Key('askodoxStepKey-$k')));
      await tester.pump();
    }
    await _tap(tester, 'askodoxJobAdvance');
    for (final k in ['2', '0', '0']) {
      await tester.tap(_inSheet('askodoxStepKey-$k'));
      await tester.pump();
    }
    await tester.tap(_inSheet('askodoxStepAmountOk'));
    await _settle(tester);
    expect(find.textContaining('Advance ₹200 taken'), findsOneWidget);
    await _tap(tester, 'askodoxJobStepsSave');
    expect(find.byKey(const Key('askodoxJobSteps3')), findsOneWidget);
    final sent = api.calls['POST /api/pos/businesses/b1/jobs'] as Map;
    expect(sent['item'], 'Blouse');
    expect(sent['details'], 'Long sleeves, size 36');
    expect(sent['estimate_paise'], 80000);
    expect(sent['advance_paise'], 20000);
    expect(sent['ready_by'], _iso(_todayAt().add(const Duration(days: 1))));
    expect(find.textContaining('Balance ₹600'), findsOneWidget);
  });

  testWidgets('monthly: no plan yet -> a new plan -> who -> member added', (tester) async {
    var plans = <Map<String, Object?>>[];
    final api = _Api((method, path, body) {
      if (path.endsWith('/monthly/plans')) {
        if (method == 'POST') {
          final plan = {'id': 'p1', 'name': (body as Map)['name'], 'amount_paise': body['amount_paise'], 'members': 0, 'active': true};
          plans = [plan];
          return plan;
        }
        return {'plans': plans};
      }
      if (method == 'POST' && path.endsWith('/monthly/members')) {
        return {
          'month': '2026-12',
          'owed_paise': 150000,
          'members': [
            {'id': 'm1', 'name': 'Ravi', 'plan': 'Milk 1 L', 'status': 'active', 'left_paise': 150000},
          ],
        };
      }
      return {'month': '2026-12', 'owed_paise': 0, 'members': []};
    });
    await _pump(tester, api, const AskodoxMonthlyStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxMonthlyStepsNone')), findsOneWidget);
    await _tap(tester, 'askodoxMemberAdd');
    expect(find.byKey(const Key('askodoxMemberSteps1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMemberStepsNoPlan')), findsOneWidget);
    await _tap(tester, 'askodoxPlanAdd');
    await tester.enterText(find.byKey(const Key('askodoxPlanName')), 'Milk 1 L');
    await tester.enterText(find.byKey(const Key('askodoxPlanAmount')), '1500');
    await _tap(tester, 'askodoxPlanSave');
    expect(api.calls['POST /api/pos/businesses/b1/monthly/plans'], {'name': 'Milk 1 L', 'amount_paise': 150000});
    expect(find.byKey(const Key('askodoxMemberSteps2')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('askodoxMemberSave'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('askodoxMemberName')), 'Ravi');
    await tester.pump();
    await _tap(tester, 'askodoxMemberDueDay-more');
    expect(find.text('Pays by date 6 of each month'), findsOneWidget);
    await _tap(tester, 'askodoxMemberSave');
    final sent = api.calls['POST /api/pos/businesses/b1/monthly/members'] as Map;
    expect(sent['plan_id'], 'p1');
    expect(sent['name'], 'Ravi');
    expect(sent['due_day'], 6);
    expect(find.byKey(const Key('askodoxMemberSteps3')), findsOneWidget);
    await _tap(tester, 'askodoxMemberStepsAnother');
    expect(find.byKey(const Key('askodoxMemberPlan-p1')), findsOneWidget);
  });

  testWidgets('monthly: start again / let a month go only after a yes; no = back, stop = nothing changes', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/monthly/plans')) return {'plans': []};
      if (method == 'POST') return {'month': '2026-12', 'owed_paise': 0, 'members': []};
      return {
        'month': '2026-12',
        'owed_paise': 50000,
        'collected_paise': 30000,
        'members': [
          {'id': 'm1', 'name': 'Sita', 'plan': 'Tuition', 'status': 'paused', 'left_paise': 0},
          {'id': 'm2', 'name': 'Ravi', 'plan': 'Gym', 'status': 'active', 'left_paise': 50000},
        ],
      };
    });
    await _pump(tester, api, const AskodoxMonthlyStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxMonthlyStepsCollected')), findsOneWidget);

    // A paused member: start again or stop, never pause or let go.
    await _tap(tester, 'askodoxMonthlyStepsRow-m1');
    expect(find.byKey(const Key('askodoxMemberStart')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMemberStop')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMemberPause')), findsNothing);
    expect(find.byKey(const Key('askodoxMemberWaive')), findsNothing);
    await _tap(tester, 'askodoxMemberStart');
    await _tap(tester, 'askodoxMonthlyAskEdit');
    expect(find.byKey(const Key('askodoxMemberStart')), findsOneWidget); // back to the choices
    expect(api.log.where((c) => c.startsWith('POST')), isEmpty);
    await _tap(tester, 'askodoxMemberStart');
    await _tap(tester, 'askodoxMonthlyAskYes');
    expect(api.calls['POST /api/pos/businesses/b1/monthly/members/m1/status'], {'status': 'active'});

    // A member who owes: "let this month go" from the amount step; కాదు (old Stop key) changes nothing, yes waives.
    await _tap(tester, 'askodoxMonthlyStepsRow-m2');
    expect(find.byKey(const Key('askodoxMonthlySteps2')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMonthlyStepsQr')), findsOneWidget);
    await _tap(tester, 'askodoxMonthlyStepsMember');
    await _tap(tester, 'askodoxMemberWaive');
    await _tap(tester, 'askodoxMonthlyAskStop');
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/monthly/members/m2/pay'), isFalse);
    await _tap(tester, 'askodoxMonthlyStepsMember');
    await _tap(tester, 'askodoxMemberWaive');
    await _tap(tester, 'askodoxMonthlyAskYes');
    // ... with the id that makes a second tap after a lost answer the same yes (audit 2026-12-28).
    expect(api.calls['POST /api/pos/businesses/b1/monthly/members/m2/pay'],
        {'waive': true, 'month': '2026-12', 'client_txn_id': isNotEmpty});
    expect(find.byKey(const Key('askodoxMonthlySteps1')), findsOneWidget);
  });

  testWidgets('bookings: day chips, a new booking in 3 steps, arrived, and what can be booked in the menu', (tester) async {
    final api = _Api((method, path, body) {
      if (path.endsWith('/book-items')) {
        if (method == 'POST') return {'id': 'h1'};
        return {
          'items': [
            {'id': 'r1', 'name': 'Room 101', 'mode': 'day', 'capacity': 2, 'price_paise': 150000},
            {'id': 'c1', 'name': 'Chair 1', 'mode': 'slot', 'slot_minutes': 30, 'capacity': 1},
          ],
        };
      }
      if (method == 'POST' && path.endsWith('/bookings')) return {'id': 'k2', 'item': 'Room 101', 'status': 'booked'};
      if (method == 'POST') return {'id': 'k1', 'status': 'arrived'};
      return {
        'bookings': [
          {'id': 'k1', 'item': 'Room 101', 'customer_name': 'Laxmi', 'status': 'booked', 'people': 2, 'mode': 'day'},
        ],
      };
    });
    await _pump(tester, api, const AskodoxBookingStepsScreen(businessId: 'b1'));
    final today = _todayAt();
    expect(api.queries['/api/pos/businesses/b1/bookings']?['day'], _iso(today));
    await _tap(tester, 'askodoxBookDay-1');
    expect(api.queries['/api/pos/businesses/b1/bookings']?['day'], _iso(today.add(const Duration(days: 1))));

    // Arrived = the server's own word.
    await _tap(tester, 'askodoxBookingStepsRow-k1');
    await _tap(tester, 'askodoxBookingStepsMove-k1-arrived');
    expect(api.calls['POST /api/pos/businesses/b1/bookings/k1/status'], {'status': 'arrived'});

    // A new booking for the chosen day: Room 101 for 2 nights, 2 people.
    await _tap(tester, 'askodoxBookAdd');
    expect(find.byKey(const Key('askodoxBookingSteps1')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('askodoxBookingStepsNext1'))).onPressed, isNull);
    await _tap(tester, 'askodoxBookingItem-r1');
    await _tap(tester, 'askodoxBookingNights-more');
    await _tap(tester, 'askodoxBookingStepsNext1');
    expect(find.byKey(const Key('askodoxBookingSteps2')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxBookingName')), 'Laxmi');
    await _tap(tester, 'askodoxBookingPeople-more');
    await _tap(tester, 'askodoxBookingSave');
    expect(find.byKey(const Key('askodoxBookingSteps3')), findsOneWidget);
    final sent = api.calls['POST /api/pos/businesses/b1/bookings'] as Map;
    expect(sent['item_id'], 'r1');
    expect(sent['name'], 'Laxmi');
    expect(sent['people'], 2);
    expect(sent['from_date'], _iso(today.add(const Duration(days: 1))));
    expect(sent['to_date'], _iso(today.add(const Duration(days: 3))));
    expect(sent.containsKey('at'), isFalse);
    await _tap(tester, 'askodoxBookingStepsAnother');
    await _tap(tester, 'askodoxBookingItem-c1');
    expect(find.byKey(const Key('askodoxBookingTime')), findsOneWidget);

    // ⋮ -> what can be booked -> add a hall by day.
    await _tap(tester, 'askodoxBookItems');
    expect(find.byKey(const Key('askodoxBookItem-r1')), findsOneWidget);
    await _tap(tester, 'askodoxBookItemAdd');
    await tester.enterText(find.byKey(const Key('askodoxBookItemName')), 'Hall');
    await _tap(tester, 'askodoxStepToggle-day');
    expect(find.byKey(const Key('askodoxBookItemMinutes')), findsNothing);
    await _tap(tester, 'askodoxBookItemSave');
    final item = api.calls['POST /api/pos/businesses/b1/book-items'] as Map;
    expect(item['name'], 'Hall');
    expect(item['mode'], 'day');
  });
}
