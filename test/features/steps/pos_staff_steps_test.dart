import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/pos_staff_steps_screens.dart';

/// Owner 2026-11-24: baaki reminders, bills, stock, cashbook and reports in 3 pieces (made-up data only).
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
  testWidgets('staff: accepting count, rows, add in 3 steps (owner 2026-12-14: payment sound asked plainly)', (tester) async {
    final api = _Api((m, path, b) {
      if (m == 'POST') return {'ok': true};
      return {
        'members': [
          {'role': 'owner', 'label': '', 'phone_last4': '0001', 'active': true, 'accepts_orders': true},
          {'role': 'waiter', 'label': 'Ravi', 'phone_last4': '1234', 'active': true, 'accepts_orders': true},
        ]
      };
    });
    await _pump(tester, api, const AskodoxPosStaffStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxPosStaffSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPosStaffStepsRow-1234')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxPosStaffStepsPhone')), '9000000001');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsNext1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPosStaffSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsNext2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPosStaffStepsSoundStep')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsSoundNo')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPosStaffSteps3')), findsOneWidget);
    final body = api.calls['POST /api/pos/businesses/b1/members'] as Map;
    expect(body['tools'], ['tables'], reason: 'a waiter added with "no" never hears the payment sound');
    expect(tester.widget<Text>(find.byKey(const Key('askodoxPosStaffStepsDoneTools'))).data, contains('No payment sound'));
  });

  // Tester advice 25 (owner 2026-12-11): the old staff page is gone; name + ticks live in the person's sheet.
  List<Map<String, Object?>> members() => [
        {'role': 'owner', 'label': '', 'phone_last4': '0001', 'active': true, 'accepts_orders': true},
        {
          'role': 'waiter',
          'label': 'Ravi',
          'phone_last4': '1234',
          'active': true,
          'accepts_orders': true,
          'tools': ['payalerts', 'tables'],
        },
      ];

  testWidgets('staff: name & what they can open -> no keeps the picks -> yes saves both', (tester) async {
    final api = _Api((m, path, b) => m == 'GET' ? {'members': members()} : {'ok': true});
    await _pump(tester, api, const AskodoxPosStaffStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRow-1234')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('askodoxPosStaffStepsCanOpen-1234'))).data, isNot(contains('Payment sound')));
    expect(find.byKey(const Key('askodoxPosStaffStepsSound-1234')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxStaffEdit-1234')));
    await tester.tap(find.byKey(const Key('askodoxStaffEdit-1234')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxStaffTool-payalerts')), findsNothing, reason: 'payment sound has its own switch');
    await tester.enterText(find.byKey(const Key('askodoxStaffName')), 'Ravi K');
    await tester.tap(find.byKey(const Key('askodoxStaffTool-tables')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('askodoxPosSaveMember')));
    await tester.tap(find.byKey(const Key('askodoxPosSaveMember')));
    await tester.pumpAndSettle();
    final what = tester.widget<Text>(find.byKey(const Key('askodoxStaffEditWhat'))).data!;
    expect(what, contains('Ravi K'));
    expect(what, contains('Can no longer open: Tables & KOT'));
    expect(api.calls.keys.where((k) => k.startsWith('PATCH')), isEmpty);
    // సరిచెయ్యి = back to the sheet with the picks kept.
    await tester.tap(find.byKey(const Key('askodoxStaffEditEdit')));
    await tester.pumpAndSettle();
    expect(find.text('Ravi K'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxPosSaveMember')));
    await tester.tap(find.byKey(const Key('askodoxPosSaveMember')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxStaffEditYes')));
    await tester.pumpAndSettle();
    final body = api.calls['PATCH /api/pos/businesses/b1/members/1234'] as Map;
    expect(body['label'], 'Ravi K');
    expect(body['tools'], ['payalerts'], reason: 'the payment sound stays exactly as it was');
  });

  testWidgets('staff: the payment sound switch saves at once and Undo puts it back', (tester) async {
    final api = _Api((m, path, b) => m == 'GET' ? {'members': members()} : {'people': const []});
    await _pump(tester, api, const AskodoxPosStaffStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRow-1234')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsSound-1234')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/payment-sound/people/1234'], {'hears': false});
    expect(find.textContaining('Payment sound OFF'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/payment-sound/people/1234'], {'hears': true});
  });

  testWidgets('staff: a new job never flips the payment sound of a row without ticks', (tester) async {
    final api = _Api((m, path, b) => m == 'GET'
        ? {
            'members': [
              {'role': 'owner', 'label': '', 'phone_last4': '0001', 'active': true},
              {'role': 'cashier', 'label': 'Chinna', 'phone_last4': '3096', 'active': true, 'hears_payments': true},
            ]
          }
        : {'ok': true});
    await _pump(tester, api, const AskodoxPosStaffStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRow-3096')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxPosStaffStepsRole-3096-attendant')));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRole-3096-attendant')));
    await tester.pumpAndSettle();
    final body = api.calls['PATCH /api/pos/businesses/b1/members/3096'] as Map;
    expect(body['role'], 'attendant');
    expect(body['tools'], contains('payalerts'));
  });

  testWidgets('staff: stop keeps everything as it was', (tester) async {
    final api = _Api((m, path, b) => m == 'GET' ? {'members': members()} : {'ok': true});
    await _pump(tester, api, const AskodoxPosStaffStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRow-1234')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxStaffEdit-1234')));
    await tester.tap(find.byKey(const Key('askodoxStaffEdit-1234')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxStaffTool-items')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('askodoxPosSaveMember')));
    await tester.tap(find.byKey(const Key('askodoxPosSaveMember')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('askodoxStaffEditWhat'))).data, contains('Can now open: Items (menu)'));
    // కాదు (the old Stop key lives on it) = nothing changes.
    await tester.tap(find.byKey(const Key('askodoxStaffEditStop')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.startsWith('PATCH')), isEmpty);
  });

  testWidgets('staff: remove asks first, then Undo brings them back', (tester) async {
    final api = _Api((m, path, b) => m == 'GET' ? {'members': members()} : {'ok': true});
    await _pump(tester, api, const AskodoxPosStaffStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRow-1234')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxPosStaffStepsRemove-1234')));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRemove-1234')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsRemoveYes')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('DELETE /api/pos/businesses/b1/members/1234'), isTrue);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect((api.calls['PATCH /api/pos/businesses/b1/members/1234'] as Map)['role'], 'waiter');
  });

  testWidgets('staff: the done step says what the new person can open', (tester) async {
    final api = _Api((m, path, b) => m == 'POST' ? {'ok': true} : {'members': members()});
    await _pump(tester, api, const AskodoxPosStaffStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxPosStaffStepsPhone')), '9000001234');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsNext1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsNext2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxPosStaffStepsSave')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('askodoxPosStaffStepsDoneTools'))).data, contains('They hear the payment sound'));
    expect(find.byKey(const Key('askodoxPosStaffStepsDoneEdit')), findsOneWidget);
  });
}
