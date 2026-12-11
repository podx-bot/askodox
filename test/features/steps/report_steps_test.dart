import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/report_steps_screens.dart';

/// Owner 2026-11-24: baaki reminders, bills, stock, cashbook and reports in 3 pieces (made-up data only).
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};
  final gets = <String>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) {
    gets.add('$path ${options.query}');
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

void main() {
  testWidgets('GST: tax on top, a row per rate, change month', (tester) async {
    final api = _Api((m, path, b) => {
          'by_rate': [
            {'rate_bp': 500, 'category': 'regular', 'taxable_paise': 100000, 'cgst_paise': 2500, 'sgst_paise': 2500, 'igst_paise': 0, 'cess_paise': 0},
          ],
          'disclaimer': 'Not a return',
        });
    await _pump(tester, api, const AskodoxGstStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxGstSteps')), findsOneWidget);
    expect(find.byKey(const Key('askodoxGstStepsRow-0')), findsOneWidget);
    expect(find.byKey(const Key('askodoxGstStepsDisclaimer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxGstStepsChange')));
    await tester.pumpAndSettle();
    expect(find.byType(OutlinedButton), findsWidgets);
  });

  testWidgets('GST (no old page): B2B / B2C, HSN, cancelled bills, and the tax split of a row', (tester) async {
    final api = _Api((m, path, b) => {
          'by_rate': [
            {'rate_bp': 1800, 'category': 'regular', 'taxable_paise': 100000, 'cgst_paise': 9000, 'sgst_paise': 9000, 'igst_paise': 0, 'cess_paise': 0},
          ],
          'b2b': {'taxable_paise': 60000, 'cgst_paise': 5400, 'sgst_paise': 5400, 'igst_paise': 0, 'cess_paise': 0},
          'b2c': {'taxable_paise': 40000, 'cgst_paise': 3600, 'sgst_paise': 3600, 'igst_paise': 0, 'cess_paise': 0},
          'hsn': [
            {'hsn_sac': '0207', 'unit': 'kg', 'qty_milli': 2000, 'taxable_paise': 100000, 'cgst_paise': 9000, 'sgst_paise': 9000, 'igst_paise': 0, 'cess_paise': 0},
          ],
          'cancelled_count': 1,
          'disclaimer': 'Not a return',
        });
    await _pump(tester, api, const AskodoxGstStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxGstStepsKind-b2b')), findsOneWidget);
    expect(find.byKey(const Key('askodoxGstStepsKind-b2c')), findsOneWidget);
    expect(find.byKey(const Key('askodoxGstStepsHsn-0')), findsOneWidget);
    expect(find.byKey(const Key('askodoxGstStepsCancelled')), findsOneWidget);
    expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxGstStepsRow-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxGstStepsSplitSheet')), findsOneWidget);
    expect(find.text('CGST'), findsOneWidget);
    expect(find.text('₹90'), findsWidgets);
  });

  testWidgets('purchase orders: waiting number and rows', (tester) async {
    final api = _Api((m, path, b) => {
          'orders': [
            {'id': 'o1', 'number': 'PO-1', 'supplier_name': 'Ravi Traders', 'status': 'sent'},
            {'id': 'o2', 'number': 'PO-2', 'supplier_name': 'Sita Stores', 'status': 'received'},
          ],
        });
    await _pump(tester, api, const AskodoxPurchaseOrdersStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxPurchaseOrdersStepsRow-o1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPurchaseOrdersStepsRow-o2')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPurchaseOrdersStepsNew')), findsOneWidget);
  });

  testWidgets('bill history: rows, search box and change day', (tester) async {
    final api = _Api((m, path, b) => {
          'bills': [
            {'id': 'v1', 'number': 'B1', 'customer_name': 'Ravi', 'local_date': '2026-11-24', 'total_paise': 20000, 'due_paise': 0, 'status': 'issued'},
            {'id': 'v2', 'number': 'B2', 'customer_name': '', 'local_date': '2026-11-24', 'total_paise': 30000, 'due_paise': 30000, 'status': 'issued'},
          ],
        });
    await _pump(tester, api, const AskodoxBillHistoryStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v2')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBillHistoryStepsSearch')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsChange')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsRange-week')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillHistorySteps')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  // Stage 2 of tester advice 25: the old history pages are gone; their filters and totals live here, a row opens the bill.
  testWidgets('bill history: kind chips, totals by way of paying, baaki from the server, a row opens the bill', (tester) async {
    final api = _Api((m, path, b) => {
          'bills': [
            {'id': 'v1', 'number': 'B1', 'customer_name': 'Ravi', 'local_date': '2026-11-24', 'total_paise': 20000, 'due_paise': 0, 'status': 'issued', 'modes': ['cash'], 'printed': true},
            {'id': 'v2', 'number': 'B2', 'customer_name': '', 'local_date': '2026-11-24', 'total_paise': 30000, 'due_paise': 30000, 'status': 'issued', 'modes': [], 'printed': false},
            {'id': 'v3', 'number': 'B3', 'customer_name': 'Sita', 'local_date': '2026-11-24', 'total_paise': 5000, 'due_paise': 0, 'status': 'cancelled', 'modes': ['cash'], 'printed': true},
            {'id': 'v4', 'number': 'B4', 'customer_name': 'Anil', 'local_date': '2026-11-24', 'total_paise': 7000, 'due_paise': 0, 'status': 'issued', 'modes': ['phonepe'], 'printed': true},
          ],
          'totals': {'cash': 20000, 'phonepe': 7000, 'due': 30000},
        });
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (c, s) => const AskodoxBillHistoryStepsScreen(businessId: 'b1')),
      GoRoute(path: '/pos/:id/invoice/:iid', builder: (c, s) => Text('bill ${s.pathParameters['iid']}', key: const Key('openedBill'))),
    ]);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillHistoryStepsFull')), findsNothing);
    expect(find.textContaining('Cash ₹200'), findsWidgets);
    expect(find.textContaining('PhonePe ₹70'), findsOneWidget);
    expect(find.textContaining('not printed'), findsOneWidget);

    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsKind-cash')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v3')), findsNothing);
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v4')), findsNothing);

    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsKind-online')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v4')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v1')), findsNothing);

    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsKind-cancelled')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v3')), findsOneWidget);

    // Baaki asks the server for every unpaid bill, any date.
    api.gets.clear();
    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsKind-due')));
    await tester.pumpAndSettle();
    expect(api.gets.any((g) => g.contains('due: true') && g.contains('date_from: ,')), isTrue, reason: '${api.gets}');
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v2')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBillHistoryStepsRow-v1')), findsNothing);

    await tester.tap(find.byKey(const Key('askodoxBillHistoryStepsRow-v2')));
    await tester.pumpAndSettle();
    expect(find.text('bill v2'), findsOneWidget);
  });

  testWidgets('sales: total, how it was paid, best sellers', (tester) async {
    final api = _Api((m, path, b) => {
          'net_paise': 500000,
          'bills': 7,
          'dues_paise': 10000,
          'payments': [
            {'method': 'cash', 'amount_paise': 300000},
          ],
          'top_items': [
            {'name': 'Tea', 'total_paise': 100000},
          ],
        });
    await _pump(tester, api, const AskodoxSalesStepsScreen(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxSalesStepsSplit')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSalesStepsPay-cash')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSalesStepsTop-Tea')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSalesStepsChange')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSalesStepsPeriod-week')), findsOneWidget);
  });

  testWidgets('sales (week): returns / cancelled, day by day, latest bills open the bill, the note; no old page', (tester) async {
    final api = _Api((m, path, b) => {
          'period': 'week',
          'net_paise': 380000,
          'bills': 12,
          'dues_paise': 0,
          'returns_paise': 20000,
          'cancelled': 1,
          'days': [
            {'date': '2026-12-07', 'sales_paise': 100000, 'bills': 3},
            {'date': '2026-12-08', 'sales_paise': -5000, 'bills': 0},
            {'date': '2026-12-11', 'sales_paise': 285000, 'bills': 9},
          ],
          'recent': [
            for (var i = 1; i <= 7; i++)
              {'id': 'v$i', 'number': 'S-$i', 'customer': i == 1 ? 'Ravi' : '', 'total_paise': 1000 * i, 'balance_paise': i == 1 ? 500 : 0},
          ],
          'note': 'From your bills only. UPI / card amounts are what the cashier confirmed.',
        });
    final router = GoRouter(initialLocation: '/s', routes: [
      GoRoute(path: '/s', builder: (_, __) => const AskodoxSalesStepsScreen(businessId: 'b1')),
      GoRoute(path: '/pos/:id/invoice/:iid', builder: (_, s) => Text('bill ${s.pathParameters['iid']}')),
    ]);
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.more_vert_rounded), findsNothing, reason: 'no old page left in the menu');
    expect(find.textContaining('Returns ₹200'), findsOneWidget);
    expect(find.textContaining('Cancelled 1'), findsOneWidget);
    // Day by day: a day with only returns draws no bar below zero.
    expect(find.byKey(const Key('askodoxReportsStepsDays')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxSalesStepsDays')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxSalesStepsDays')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSalesStepsDaysSheet')), findsOneWidget);
    expect(find.text('12-11'), findsOneWidget);
    Navigator.of(tester.element(find.byKey(const Key('askodoxSalesStepsDaysSheet')))).pop();
    await tester.pumpAndSettle();
    // Five latest bills on the page, the rest behind "All bills".
    expect(find.byKey(const ValueKey('askodoxSalesStepsBill-v5')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxSalesStepsBill-v6')), findsNothing);
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxSalesStepsNote')), 200,
        scrollable: find.descendant(of: find.byKey(const Key('askodoxSalesSteps')), matching: find.byType(Scrollable)).first);
    await tester.pumpAndSettle();
    expect(find.textContaining('From your bills only'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSalesStepsAllBills')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxSalesStepsBill-v7')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxSalesStepsBill-v7')));
    await tester.pumpAndSettle();
    expect(find.text('bill v7'), findsOneWidget);
  });
}
