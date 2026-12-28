import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_letter_size.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/business/presentation/biz_hub.dart' show AskodoxBizStrip;
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/day_steps_screen.dart';
import 'package:podx/features/steps/presentation/dues_steps_screen.dart';
import 'package:podx/features/steps/presentation/invoice_steps_screens.dart';
import 'package:podx/features/steps/presentation/money_faces.dart';
import 'package:podx/features/steps/presentation/report_steps_screens.dart';
import 'package:podx/features/steps/presentation/step_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// New look, part 4 (owner 2026-12-28 "అవును, అన్నీ మార్చు"): the bill, the bill history, the dues and the day close.
String _today() {
  final n = DateTime.now();
  return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
}

Map<String, Object?> _bill() => {
      'id': 'i1',
      'number': 'INV/2627/000010',
      'doc_kind': 'invoice',
      'status': 'issued',
      'local_date': _today(),
      'issued_at': DateTime.now().toUtc().toIso8601String(),
      'printed_at': '',
      'customer_name': 'రవి',
      'customer_snapshot': {'name': 'రవి'},
      'business_snapshot': {'name': 'డెమో చికెన్'},
      'lines': [
        {'line_no': 1, 'name': 'Chicken', 'name_te': 'చికెన్', 'qty_milli': 1500, 'unit': 'kg', 'unit_price_paise': 20000, 'total_paise': 30000},
      ],
      'totals': {'grand_total_paise': 30000, 'taxable_paise': 30000},
      'payments': [
        {'method': 'cash', 'amount_paise': 20000, 'verification': 'cashier_confirmed'},
      ],
      'balance_paise': 10000,
      'due_paise': 10000,
      'total_paise': 30000,
      'printed': false,
    };

class _Api implements ApiClient {
  Future<ApiResult<T>> _go<T>(String path) async {
    Object? said = <String, Object?>{};
    if (path.contains('/invoices/')) said = _bill();
    if (path.endsWith('/bills')) said = {'bills': [_bill()], 'items': [_bill()], 'totals': {'cash': 20000, 'due': 10000}, 'count': 1, 'total_paise': 30000};
    if (path.endsWith('/dues')) {
      said = {
        'total_paise': 10000,
        'people': [
          {'name': 'రవి', 'last4': '1234', 'due_paise': 10000, 'since': _today(), 'bills': [_bill()]},
        ],
      };
    }
    if (path.contains('/day/')) {
      said = {
        'sales_paise': 30000,
        'invoices': 1,
        'tax_paise': 0,
        'payments': {'cash': {'net_paise': 20000}, 'upi': {'net_paise': 5000}},
      };
    }
    if (path.endsWith('/businesses/b1')) {
      said = {
        'id': 'b1',
        'name': 'డెమో చికెన్',
        'role': 'owner',
        'permissions': ['sell', 'collect', 'return', 'cancel', 'settings', 'reports'],
      };
    }
    return ApiSuccess<T>(said as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path.split('?').first);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, Widget page, {double width = 390, double height = 844, double scale = 1}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = _Api();
  final router = GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => page)]);
  addTearDown(router.dispose);
  final container = ProviderContainer(overrides: [
    askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
    apiClientProvider.overrideWithValue(api),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      theme: AppTheme.light,
      locale: const Locale('te'),
      supportedLocales: const [Locale('te'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: AskodoxLetterSize(child: child!)),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxLook.setFresh(true);
  });
  tearDown(() => AskodoxLook.setFresh(false));

  testWidgets('the bill page reads like a bill: whose, when, items, what came and what is still to come', (tester) async {
    await _pump(tester, const AskodoxInvoiceStepsScreen(businessId: 'b1', invoiceId: 'i1'));
    expect(find.text('INV/2627/000010'), findsOneWidget, reason: 'the full number stays on the bill\'s own page');
    expect(find.textContaining('రవి · ఈ రోజు'), findsOneWidget);
    expect(find.byKey(const Key('askodoxInvoiceStepsCalm')), findsOneWidget);
    expect(find.byKey(const Key('askodoxInvoiceStepsReceipt')), findsNothing);
    expect(find.text('చికెన్'), findsOneWidget);
    expect(find.text('1.5 kg × ₹200'), findsOneWidget);
    expect(find.text('క్యాష్ వచ్చింది'), findsOneWidget);
    expect(find.text('ఇంకా రావాల్సింది'), findsOneWidget);
    expect(find.textContaining('.00'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('off = the bill page is the paper as before', (tester) async {
    AskodoxLook.setFresh(false);
    await _pump(tester, const AskodoxInvoiceStepsScreen(businessId: 'b1', invoiceId: 'i1'));
    expect(find.byKey(const Key('askodoxInvoiceStepsReceipt')), findsOneWidget);
    expect(find.byKey(const Key('askodoxInvoiceStepsCalm')), findsNothing);
  });

  testWidgets('the bill history says "బిల్లు 10 · ఈ రోజు", no code, no small picture', (tester) async {
    await _pump(tester, const AskodoxBillHistoryStepsScreen(businessId: 'b1'));
    expect(find.textContaining('బిల్లు 10 · ఈ రోజు'), findsOneWidget);
    expect(find.textContaining('INV/'), findsNothing);
    expect(find.textContaining('🖨'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('one gold button on a job, whatever colour the older page had', (tester) async {
    await _pump(tester, const AskodoxDayStepsScreen(businessId: 'b1'));
    await tester.tap(find.byKey(const Key('askodoxDayStepsOnlineOk')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('askodoxStepKey-2')));
    await tester.pump();
    final close = tester.widget<FilledButton>(find.byKey(const Key('askodoxDayStepsClose')));
    expect(close.style?.backgroundColor?.resolve({}), AskodoxLook.accent);
    expect(tester.widget<AskodoxStepBar>(find.byType(AskodoxStepBar)).color, AskodoxLook.accent);
  });

  testWidgets('dues: the money that came is one gold card', (tester) async {
    await _pump(tester, const AskodoxDuesStepsScreen(businessId: 'b1'));
    await tester.tap(find.text('రవి'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('askodoxDuesStepsGot')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(AskodoxStepMoneyFace), findsOneWidget);
    expect(find.text('₹100'), findsOneWidget);
    expect(find.text('వచ్చింది'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('scan and pay: whose bill, how much, the QR; fits the smallest phone', (tester) async {
    for (final width in [320.0, 390.0, 800.0]) {
      await _pump(
          tester,
          const Scaffold(
              body: SingleChildScrollView(
                  child: AskodoxStepScanFace(
                      data: 'upi://pay?pa=shop@upi&am=1280.00&cu=INR', who: 'బిల్లు 48 · సుబ్బారావు', amount: '₹1,280', shop: 'డెమో చికెన్', note: 'డబ్బు రాగానే నేనే పైకి చెబుతాను'))),
          width: width,
          scale: 1.3);
      expect(find.text('₹1,280'), findsOneWidget);
      expect(find.text('ఏ UPI యాప్‌తో అయినా స్కాన్ చేయండి'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$width');
    }
  });

  testWidgets('dark look, old and new: a price written by hand on a card can be read', (tester) async {
    addTearDown(() => AskodoxLook.setDark(false));
    AskodoxLook.setDark(true);
    for (final fresh in [false, true]) {
      AskodoxLook.setFresh(fresh);
      await _pump(tester, Scaffold(body: AskodoxBizStrip(cells: [('ధర', '₹60', AskodoxLook.adapt(const Color(0xFF2B1A0B)))])));
      final ink = tester.widget<Text>(find.text('₹60')).style!.color!;
      expect(AskodoxLook.contrast(ink, AskodoxLook.sheet), greaterThan(4.5), reason: 'fresh $fresh');
    }
  });

  test('dark new look: cream surfaces become the page\'s teal-grey, letters stay light on them', () {
    addTearDown(() => AskodoxLook.setDark(false));
    AskodoxLook.setDark(true);
    final ink = AskodoxLook.adapt(const Color(0xFF2B1A0B)), soft = AskodoxLook.adapt(const Color(0xFF594430));
    for (final cream in const [Color(0xFFFFF6E8), Color(0xFFF7ECDA), Color(0xFFFCEDD7), Color(0xFFEBD9BF), Color(0xFFF9F2DB)]) {
      final back = AskodoxLook.adapt(cream);
      expect(AskodoxLook.contrast(ink, back), greaterThan(4.5), reason: '$cream');
      expect(AskodoxLook.contrast(soft, back), greaterThan(4.0), reason: '$cream');
    }
  });

  testWidgets('small phone with big letters: nothing runs off', (tester) async {
    for (final page in [
      const AskodoxInvoiceStepsScreen(businessId: 'b1', invoiceId: 'i1'),
      const AskodoxBillHistoryStepsScreen(businessId: 'b1'),
      const AskodoxDuesStepsScreen(businessId: 'b1'),
      const AskodoxDayStepsScreen(businessId: 'b1'),
    ]) {
      await _pump(tester, page, width: 320, height: 640, scale: 1.3);
      expect(tester.takeException(), isNull, reason: '$page');
    }
  });
}
