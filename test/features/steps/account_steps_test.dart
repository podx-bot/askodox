import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/account_steps_screens.dart';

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
  testWidgets('supplier: what you owe, rows, and the 3 steps to record a payment', (tester) async {
    final api = _Api((m, path, b) {
      if (m == 'POST') return {'ok': true};
      return {
        'supplier': {'name': 'Ravi Traders'},
        'opening_paise': 0,
        'closing_paise': 150000,
        'entries': [
          {'local_date': '2026-11-20', 'note': 'Bill 1', 'owed_paise': 150000, 'paid_paise': 0},
        ],
      };
    });
    await _pump(tester, api, const AskodoxSupplierAccountStepsScreen(businessId: 'b1', supplierId: 's1'));
    expect(find.byKey(const Key('askodoxSupplierAccountSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAccountStepsRow-0')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAccountStepsPay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAccountSteps1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxStepQuick-1500')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAccountStepsToMethod')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAccountSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAccountStepsMethod-upi')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxAccountStepsSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAccountSteps3')), findsOneWidget);
    expect(api.calls.keys.any((k) => k.startsWith('POST')), isTrue);
  });

  testWidgets('supplier (no old page): opening line, the purchase bills, and a payment reference', (tester) async {
    final api = _Api((m, path, b) {
      if (m == 'POST') return {'ok': true};
      if (path.endsWith('/purchases')) {
        return {
          'purchases': [
            {'id': 'pb1', 'supplier_bill_no': 'RT-101', 'bill_date': '2026-11-20', 'total_paise': 150000, 'status': 'recorded'},
            {'id': 'pb2', 'supplier_bill_no': 'RT-099', 'bill_date': '2026-11-02', 'total_paise': 40000, 'status': 'cancelled'},
          ],
        };
      }
      return {
        'supplier': {'name': 'Ravi Traders'},
        'opening_paise': 20000,
        'closing_paise': 170000,
        'entries': [
          {'local_date': '2026-11-20', 'note': 'Bill RT-101', 'owed_paise': 150000, 'paid_paise': 0},
        ],
      };
    });
    await _pump(tester, api, const AskodoxSupplierAccountStepsScreen(businessId: 'b1', supplierId: 's1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAccountStepsOpening')), findsOneWidget);
    expect(find.text('₹200'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxSupplierBill-pb2')), 200);
    expect(find.byKey(const Key('askodoxSupplierBill-pb1')), findsOneWidget);
    expect(find.textContaining('cancelled'), findsOneWidget);
    expect(find.byKey(const Key('askodoxAccountStepsFull')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxAccountStepsPay')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxStepQuick-1700')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAccountStepsToMethod')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAccountStepsMethod-cheque')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('askodoxAccountStepsReference')), 'CHQ 556677');
    await tester.tap(find.byKey(const Key('askodoxAccountStepsSave')));
    await tester.pumpAndSettle();
    final body = api.calls['POST /api/pos/businesses/b1/suppliers/s1/payments']! as Map;
    expect(body['method'], 'cheque');
    expect(body['reference'], 'CHQ 556677');
    expect(body['amount_paise'], 170000);
  });

  testWidgets('customer: baaki on top and the received button', (tester) async {
    final api = _Api((m, path, b) {
      if (path.contains('advance')) return {'balance_paise': 0, 'entries': [], 'pending': []};
      return {
        'customer': {'name': 'Sita'},
        'opening_paise': 0,
        'closing_paise': 50000,
        'entries': [
          {'local_date': '2026-11-21', 'kind': 'invoice', 'note': 'B1', 'debit_paise': 50000, 'credit_paise': 0, 'balance_paise': 50000},
        ],
      };
    });
    await _pump(tester, api, const AskodoxCustomerAccountStepsScreen(businessId: 'b1', customerId: 'c1'));
    expect(find.byKey(const Key('askodoxCustomerAccountSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAccountStepsRow-0')), findsOneWidget);
    expect(find.byKey(const Key('askodoxAccountStepsPay')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('customer (no old page): the statement is shared as text from ⋮, no old-page item', (tester) async {
    final shared = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async {
      if (call.method == 'shareText') shared.add(call.arguments);
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), null));
    final api = _Api((m, path, b) {
      if (path.contains('advance')) return {'balance_paise': 0, 'entries': [], 'pending': []};
      return {
        'customer': {'name': 'Sita'},
        'month': '2026-11',
        'opening_paise': 0,
        'closing_paise': 50000,
        'entries': [
          {'local_date': '2026-11-21', 'kind': 'invoice', 'note': 'B1', 'debit_paise': 50000, 'credit_paise': 0, 'balance_paise': 50000},
        ],
      };
    });
    await _pump(tester, api, const AskodoxCustomerAccountStepsScreen(businessId: 'b1', customerId: 'c1'));
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAccountStepsFull')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxAccountStepsShare')));
    await tester.pumpAndSettle();
    expect(shared, hasLength(1));
    final text = (shared.single as Map)['text'] as String;
    expect(text, contains('Sita'));
    expect(text, contains('Closing balance'));
    await tester.pumpWidget(const SizedBox());
  });
}
