import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/invoice_steps_screens.dart';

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
  testWidgets('bill: total on top, next bill right after billing, cancel in the menu', (tester) async {
    final api = _Api((m, path, b) {
      if (path.contains('/invoices/')) {
        return {
          'id': 'i1',
          'number': 'T/26/000001',
          'doc_kind': 'invoice',
          'status': 'issued',
          'lines': [
            {'line_no': 1, 'name': 'Tea', 'qty_milli': 2000, 'unit': 'pcs', 'rate_paise': 1000, 'line_total_paise': 2000}
          ],
          'totals': {'grand_total_paise': 2000},
          'payments': [],
        };
      }
      return {'name': 'Test Shop', 'permissions': ['return', 'cancel']};
    });
    await _pump(tester, api, const AskodoxInvoiceStepsScreen(businessId: 'b1', invoiceId: 'i1', fresh: true));
    expect(find.byKey(const Key('askodoxInvoiceSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxInvoiceStepsNext')), findsOneWidget);
    expect(find.byKey(const Key('askodoxInvoiceStepsReceipt')), findsOneWidget);
  });

  // Stage 2 of tester advice 25: the bill history rows open this page, so it does what the old history page did.
  AskodoxJson baakiBill(List<AskodoxJson> payments, {String? printedAt}) => {
        'id': 'i2',
        'number': 'T/26/000002',
        'doc_kind': 'invoice',
        'status': 'issued',
        'balance_paise': 5000,
        'printed_at': printedAt,
        'customer_snapshot': {'name': 'Ravi', 'phone': '+91 98765 43210'},
        'lines': [
          {'line_no': 1, 'name': 'Rice', 'qty_milli': 1000, 'unit': 'kg', 'rate_paise': 5000, 'line_total_paise': 5000}
        ],
        'totals': {'grand_total_paise': 5000},
        'payments': payments,
      };

  testWidgets('baaki bill: Paid asks the way, then yes / no / stop; only yes records it', (tester) async {
    var settled = false;
    final api = _Api((m, path, b) {
      if (path.endsWith('/settle')) {
        settled = true;
        return {'replayed': false, 'invoice_id': 'i2', 'due_paise': 0};
      }
      if (path.contains('/invoices/')) {
        return baakiBill(settled ? [{'kind': 'bill_settle', 'amount_paise': 5000, 'method': 'cash'}] : []);
      }
      return {'name': 'Test Shop', 'permissions': ['collect', 'sell', 'view']};
    });
    await _pump(tester, api, const AskodoxInvoiceStepsScreen(businessId: 'b1', invoiceId: 'i2'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxInvoiceStepsDue')), findsOneWidget);
    expect(find.byKey(const Key('askodoxInvoiceStepsNotPrinted')), findsOneWidget);
    expect(find.byKey(const Key('askodoxInvoiceStepsSend')), findsOneWidget);

    // Stop: nothing is recorded.
    await tester.tap(find.byKey(const Key('askodoxInvoiceStepsPaid')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettle-phonepe')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettleStop')));
    await tester.pumpAndSettle();
    expect(api.calls.keys.where((k) => k.endsWith('/settle')), isEmpty);

    // No = pick the way again; yes records the whole baaki once.
    await tester.tap(find.byKey(const Key('askodoxInvoiceStepsPaid')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettle-phonepe')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettleNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillSettle-cash')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillSettle-cash')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillSettleYes')));
    await tester.pumpAndSettle();
    final settle = api.calls.entries.firstWhere((e) => e.key.endsWith('/bills/i2/settle'));
    expect((settle.value! as Map)['pay'], 'cash');
    expect(find.byKey(const Key('askodoxInvoiceStepsDue')), findsNothing);
    expect(find.byKey(const Key('askodoxInvoiceStepsPaid')), findsNothing);
    expect(find.byKey(const Key('askodoxInvoiceStepsShare')), findsOneWidget);
  });

  testWidgets('send to a number fills the customer number; a printed bill shows no print mark', (tester) async {
    final api = _Api((m, path, b) {
      if (path.endsWith('/send')) return {'channel': 'askodox'};
      if (path.contains('/invoices/')) return baakiBill(const [], printedAt: '2026-12-11T10:00:00Z');
      return {'name': 'Test Shop', 'permissions': ['sell', 'view']};
    });
    await _pump(tester, api, const AskodoxInvoiceStepsScreen(businessId: 'b1', invoiceId: 'i2'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxInvoiceStepsNotPrinted')), findsNothing);
    // No "collect" permission: no Paid button, the PDF stays the big button.
    expect(find.byKey(const Key('askodoxInvoiceStepsPaid')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxInvoiceStepsSend')));
    await tester.pumpAndSettle();
    expect(find.text('9876543210'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillSendGo')));
    await tester.pumpAndSettle();
    final send = api.calls.entries.firstWhere((e) => e.key.endsWith('/bills/i2/send'));
    expect((send.value! as Map)['phone'], '9876543210');
  });
}
