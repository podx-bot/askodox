import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fair_deal/fair_deal.dart';
import 'package:podx/features/pack_check/pack_check.dart';
import 'package:podx/features/pos/data/pos_repository.dart';

/// Owner 2026-12-25: keep the goods and pay less; three answers on both sides, nobody blamed (made-up data only).
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path.split('?').first, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

AskodoxJson _case(String status, {int offer = 6000, int back = 0, int paid = 0, bool change = true}) => {
      'id': 'f1', 'kind': 'leaned', 'status': status, 'offer_paise': offer, 'claim_paise': 0, 'back_paise': back, 'paid_paise': paid,
      'less_paise': 0, 'can_change': change, 'want_back': false, 'reason': '', 'helpline': false,
    };

Future<void> _pump(WidgetTester tester, _Api api, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the customer says what happened, with a photo taken now', (tester) async {
    final old = askodoxPackPhotoPicker;
    addTearDown(() => askodoxPackPhotoPicker = old);
    askodoxPackPhotoPicker = () async => _png;
    final api = _Api((m, p) => <String, dynamic>{});
    var read = 0;
    await _pump(
        tester,
        api,
        AskodoxFairCard(
            orderId: 'o1',
            fair: const {
              'kinds': ['late', 'leaned', 'broken'],
              'lines': [
                {'line_no': 1, 'name': 'కేక్', 'amount_paise': 40000},
                {'line_no': 2, 'name': 'కొవ్వొత్తులు', 'amount_paise': 2000},
              ],
              'cases': [],
            },
            te: true,
            onChanged: () async => read++));
    await tester.tap(find.byKey(const Key('askodoxFairOpen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxFairKind-leaned')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxFairLine-1')));
    await tester.tap(find.byKey(const Key('askodoxFairPhoto')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxFairSend')));
    await tester.tap(find.byKey(const Key('askodoxFairSend')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/order-desk/mine/o1/fair'], {'kind': 'leaned', 'lines': [1], 'photos': [_png]});
    expect(read, 1);
  });

  testWidgets('an offer has yes / change / no and carries the figure it showed', (tester) async {
    final api = _Api((m, p) => <String, dynamic>{});
    await _pump(tester, api,
        AskodoxFairCard(orderId: 'o1', fair: {'kinds': [], 'lines': [], 'cases': [_case('offered')]}, te: true, onChanged: () async {}));
    expect(find.textContaining('₹60 తగ్గిస్తాం'), findsOneWidget);
    expect(find.textContaining('ఆపు'), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxFairEdit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxFairAsk-box')), '80');
    await tester.tap(find.byKey(const Key('askodoxFairAsk-send')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/order-desk/mine/o1/fair/f1/answer'], {'answer': 'change', 'seen_paise': 6000, 'amount_paise': 8000});
    await tester.tap(find.byKey(const Key('askodoxFairYes')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/order-desk/mine/o1/fair/f1/answer'] as Map)['answer'], 'yes');
  });

  testWidgets('"how much less?" and "will you take it back?" have their own answers', (tester) async {
    for (final (extra, words, middle) in const [
      ({'suggest_paise': 0}, ['మొత్తం రాస్తా', 'తగ్గించను'], false),
      ({'want_back': true}, ['తీసుకుంటా', 'బదులు డబ్బు తగ్గిస్తా', 'తీసుకోను'], true),
    ]) {
      final api = _Api((m, p) => {
            'cases': [
              {..._case('asked'), 'suggest_paise': 6000, 'claim_paise': 0, 'items': ['కేక్'], 'bill': 'A/1', 'photos': [], ...extra},
            ],
          });
      await _pump(tester, api, AskodoxShopFairStrip(key: ValueKey(words.first), businessId: 'b1', te: true));
      for (final w in words) {
        expect(find.text(w), findsOneWidget);
      }
      expect(find.byKey(const Key('askodoxShopFair-f1-Edit')), middle ? findsOneWidget : findsNothing);
    }
  });

  testWidgets('the shop decides, says why when it says no, and writes the money it gave back', (tester) async {
    AskodoxJson shop(String status, {int back = 0}) => {
          'rule': null, 'start': <String, dynamic>{}, 'is_owner': true,
          'cases': [
            {..._case(status, back: back), 'suggest_paise': 6000, 'items': ['కేక్'], 'bill': 'A/1', 'customer': '', 'note': '', 'photos': []},
          ],
        };
    var now = shop('asked');
    final api = _Api((m, p) => now);
    await _pump(tester, api, const AskodoxShopFairStrip(businessId: 'b1', te: true));
    await tester.tap(find.byKey(const Key('askodoxShopFair-f1-No')));
    await tester.pumpAndSettle();
    expect(find.textContaining('చట్టం'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxShopFairReason')), 'సరిగ్గా పంపాం');
    await tester.tap(find.byKey(const Key('askodoxShopFairNoSend')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/businesses/b1/fair/f1/decide'],
        {'answer': 'no', 'seen_paise': 6000, 'amount_paise': 0, 'reason': 'సరిగ్గా పంపాం'});
    now = shop('agreed', back: 6000);
    await tester.tap(find.byKey(const Key('askodoxShopFair-f1-Yes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxShopFairUpi-f1')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/businesses/b1/fair/f1/paid'], {'how': 'upi', 'seen_paise': 6000});
  });

  testWidgets('the owner sets it once', (tester) async {
    final api = _Api((m, p) => {
          'rule': m == 'PUT' ? {'late_pct': 15, 'small_pct': 15, 'big_pct': 30, 'max_paise': 50000} : null,
          'start': {'late_pct': 10, 'small_pct': 15, 'big_pct': 30, 'max_paise': 50000},
          'is_owner': true, 'cases': [],
        });
    await _pump(tester, api, const AskodoxFairRuleCard(businessId: 'b1', te: true));
    await tester.tap(find.byKey(const Key('askodoxFairRuleEdit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxFairRule-late_pct-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxFairRuleYes')));
    await tester.pumpAndSettle();
    expect(api.calls['PUT /api/pos/businesses/b1/fair/rule'], {'late_pct': 15, 'small_pct': 15, 'big_pct': 30, 'max_paise': 50000});
    expect(find.text('15%'), findsNWidgets(2));
  });
}
