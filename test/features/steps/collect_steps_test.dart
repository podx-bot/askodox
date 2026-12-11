import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/collect_steps_screens.dart';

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
  testWidgets('collect: amount, QR, confirm after the bank check', (tester) async {
    final api = _Api((m, path, b) {
      if (m == 'POST' && path.endsWith('/collect/requests')) {
        return {'id': 'r1', 'status': 'pending', 'amount_paise': 25000, 'payee': 'Test Shop', 'upi_id': 'shop@upi', 'upi_link': 'upi://pay?pa=shop@upi&am=250'};
      }
      if (m == 'POST') return {'id': 'r1', 'status': 'confirmed', 'amount_paise': 25000, 'payee': 'Test Shop', 'upi_id': 'shop@upi'};
      if (path.endsWith('/collect/requests')) return {'requests': []};
      return {'method': {'upi_id': 'shop@upi'}, 'options': [], 'can_edit': true};
    });
    await _pump(tester, api, const AskodoxCollectStepsScreen(businessId: 'b1', pollEvery: Duration.zero));
    expect(find.byKey(const Key('askodoxCollectSteps')), findsOneWidget);
    for (final k in ['2', '5', '0']) {
      await tester.tap(find.text(k).first);
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('askodoxCollectStepsShow')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCollectSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCollectStepsConfirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCollectStepsCheckBank')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCollectStepsCheckBankYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCollectSteps3')), findsOneWidget);
  });

  testWidgets('collect: change UPI, a note on the request, copy the link; no old page', (tester) async {
    var method = 'pm_1';
    final api = _Api((m, path, b) {
      if (m == 'PUT' && path.endsWith('/collect')) {
        method = '${(b as Map)['method_id']}';
      }
      if (m == 'POST' && path.endsWith('/collect/requests')) {
        return {
          'id': 'r1', 'status': 'pending', 'amount_paise': 25000, 'label': 'Bill 12', 'payee': 'Test Shop',
          'upi_id': 'two@upi', 'upi_link': 'upi://pay?pa=two@upi&am=250', 'share_url': 'https://askodox.example/pay/upi/r1?t=x',
        };
      }
      if (m == 'POST') return {'id': 'r1', 'status': 'confirmed', 'confirm_basis': 'shop_checked', 'amount_paise': 25000};
      if (path.endsWith('/collect/requests')) return {'requests': []};
      return {
        'method': {'id': method, 'upi_id': method == 'pm_1' ? 'one@upi' : 'two@upi'},
        'options': [
          {'id': 'pm_1', 'upi_id': 'one@upi', 'app': 'PhonePe'},
          {'id': 'pm_2', 'upi_id': 'two@upi', 'app': 'GPay'},
        ],
        'can_edit': true,
      };
    });
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = '${(call.arguments as Map)['text']}';
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _pump(tester, api, const AskodoxCollectStepsScreen(businessId: 'b1', pollEvery: Duration.zero));
    await tester.pumpAndSettle();
    expect(find.text('one@upi'), findsOneWidget);
    // Change UPI: the owner's own IDs, the chosen one is saved for this shop.
    await tester.tap(find.byKey(const Key('askodoxCollectStepsChangeUpi')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCollectStepsUpiAdd')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCollectStepsUpi-pm_2')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/collect'], {'method_id': 'pm_2'});
    expect(find.text('two@upi'), findsOneWidget);
    // A note goes with the request.
    await tester.tap(find.byKey(const Key('askodoxCollectStepsNote')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCollectStepsNoteBox')), 'Bill 12');
    await tester.tap(find.byKey(const Key('askodoxCollectStepsNoteSave')));
    await tester.pumpAndSettle();
    expect(find.text('Bill 12'), findsOneWidget);
    for (final k in ['2', '5', '0']) {
      await tester.tap(find.text(k).first);
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('askodoxCollectStepsShow')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/businesses/b1/collect/requests'], {'amount_paise': 25000, 'label': 'Bill 12'});
    expect(find.byKey(const Key('askodoxCollectStepsLabel')), findsOneWidget);
    // ⋮: send to a number, copy the link; the old page is gone.
    await tester.tap(find.byKey(const Key('askodoxStepMore')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCollectStepsSend')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCollectStepsFull')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxCollectStepsCopy')));
    await tester.pumpAndSettle();
    expect(copied, 'https://askodox.example/pay/upi/r1?t=x');
    await tester.pump(const Duration(seconds: 5)); // the "copied" note goes away
    await tester.pumpAndSettle();
    // Confirmed after a bank check: the done page says how it was confirmed.
    await tester.tap(find.byKey(const Key('askodoxCollectStepsConfirm')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxCollectStepsCheckBankYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCollectStepsBasis')), findsOneWidget);
    expect(find.textContaining('checked your bank app'), findsOneWidget);
  });
}
