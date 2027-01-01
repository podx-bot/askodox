import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/order_care/order_care.dart';
import 'package:podx/features/pos/data/pos_repository.dart';

/// Owner 2026-12-26: a trouble about an order stays open until it is settled; three answers on both sides (made-up data only).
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

AskodoxJson _case(String state, List<String> can, {String by = '', String kind = 'bad'}) => {
      'id': 'c1', 'kind': kind, 'kind_en': 'not good', 'kind_te': 'బాగాలేదు', 'state': state, 'by': by, 'paise': 5000, 'can': can,
      'en': 'Words of the server for $state', 'te': 'సర్వర్ మాట',
    };

void main() {
  test('what the pay-less card shows is not shown twice', () {
    final cases = [_case('wait', [], by: 'fair'), _case('person', [], by: 'fair'), _case('owed', [], by: 'desk')];
    expect([for (final c in askodoxCareToShow(cases, {'cases': []})) c['state']], ['person', 'owed']);
    expect(askodoxCareToShow(cases, const {}).length, 3);
  });

  testWidgets('the customer answers what the shop said, in their own words when it is not right', (tester) async {
    final api = _Api((m, p) => <String, dynamic>{'open': false});
    var read = 0;
    await _pump(tester, api, AskodoxOrderCareCard(orderId: 'o1', cases: [_case('says', ['yes', 'change', 'no'])], te: false, onChanged: () async => read++));
    expect(find.text('Words of the server for says'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCareOpen')), findsNothing); // staff and testers first
    await tester.tap(find.byKey(const Key('askodoxCare-c1-Edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCareEdit-box')), 'only half came');
    await tester.tap(find.byKey(const Key('askodoxCareEdit-send')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/me/order-care/c1'], {'answer': 'no', 'amount_paise': 0, 'words': 'only half came'});
    expect(read, 1);
  });

  testWidgets('a complaint shows its number and its copy, also after it is settled', (tester) async {
    final api = _Api((m, p) => <String, dynamic>{
          'open': true,
          'tickets': [
            {'no': 'AD-2701-0042', 'te': 'AD-2701-0042 · అందింది 2 జనవరి 2027, ఉ. 10:15', 'en': 'AD-2701-0042 · received 2 January 2027, 10:15 AM', 'url': 'https://askodox.com/t/care/abc', 'open': false},
          ],
        });
    await _pump(tester, api, AskodoxOrderCareCard(orderId: 'o1', cases: const [], te: false, onChanged: () async {}));
    expect(find.text('AD-2701-0042 · received 2 January 2027, 10:15 AM'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCareCopy-AD-2701-0042')), findsOneWidget);
    expect(find.text('See the copy of it'), findsOneWidget);
  });

  testWidgets('a question the server takes only yes or no for has no middle button, and its own words', (tester) async {
    final api = _Api((m, p) => <String, dynamic>{'open': false});
    for (final (state, yes, no) in const [('gave', 'It came', 'Not come'), ('no', 'Yes, please', 'No'), ('ok', 'It is fine', 'Not enough')]) {
      await _pump(tester, api, AskodoxOrderCareCard(key: ValueKey(state), orderId: 'o1', cases: [_case(state, ['yes', 'no'])], te: false, onChanged: () async {}));
      expect(find.text(yes), findsOneWidget);
      expect(find.text(no), findsOneWidget);
      expect(find.byKey(const Key('askodoxCare-c1-Edit')), findsNothing);
    }
  });

  testWidgets('another amount for an offer, and customer care by words', (tester) async {
    final api = _Api((m, p) => p.endsWith('/talk') ? <String, dynamic>{'talk_id': 't1', 'reply': 'The shop was asked.'} : <String, dynamic>{'open': true});
    await _pump(tester, api, AskodoxOrderCareCard(orderId: 'o1', cases: [_case('offer', ['yes', 'change', 'no'])], te: false, onChanged: () async {}));
    await tester.tap(find.byKey(const Key('askodoxCare-c1-Edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCareEdit-box')), '60');
    await tester.tap(find.byKey(const Key('askodoxCareEdit-send')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/me/order-care/c1'] as Map)['amount_paise'], 6000);
    await tester.tap(find.byKey(const Key('askodoxCareOpen')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCareTell-box')), 'the curry came cold');
    await tester.tap(find.byKey(const Key('askodoxCareTell-send')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/me/order-care/talk'] as Map)['order_id'], 'o1');
    expect(find.text('The shop was asked.'), findsOneWidget);
  });

  testWidgets('the shop: one tap where a yes is enough, words where the customer needs them', (tester) async {
    AskodoxJson ask(String id, String kind, String state, String asks, {String by = ''}) => {
          'id': id, 'kind': kind, 'kind_en': kind, 'kind_te': 'x', 'state': state, 'asks': asks, 'by': by, 'paise': 20000, 'order_no': 'ab123', 'customer': 'Ravi',
          'items': 'Tea ×1', 'words': '', 'en': 'Question $id', 'te': 'ప్రశ్న', 'with_person': false,
        };
    final api = _Api((m, p) => <String, dynamic>{
          'cases': m == 'GET' ? [ask('a', 'refund', 'claimed', '', by: 'desk'), ask('b', 'late', 'wait', 'words'), ask('c', 'bad', 'wait', '', by: 'fair')] : <Object?>[],
        });
    await _pump(tester, api, const AskodoxShopCareStrip(businessId: 'b1', te: false));
    expect(find.text('Question c'), findsNothing); // the pay-less strip asks that one
    // "How soon?" has one answer: the shop's own words. "Did it come?" says so on its buttons.
    expect(find.text('I will answer'), findsOneWidget);
    expect(find.byKey(const Key('askodoxShopCare-b-No')), findsNothing);
    for (final w in ['It came', 'Only part', 'Not come']) {
      expect(find.text(w), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('askodoxShopCare-b-Yes')));
    await tester.pumpAndSettle();
    expect(api.calls.containsKey('POST /api/pos/businesses/b1/care/b'), isFalse);
    await tester.enterText(find.byKey(const Key('askodoxShopCareWords-box')), 'in 10 minutes');
    await tester.tap(find.byKey(const Key('askodoxShopCareWords-send')));
    await tester.pumpAndSettle();
    expect((api.calls['POST /api/pos/businesses/b1/care/b'] as Map)['words'], 'in 10 minutes');
  });

  testWidgets('the shop says the money came with one tap', (tester) async {
    final api = _Api((m, p) => <String, dynamic>{
          'cases': m == 'GET' ? [{..._case('claimed', [], by: 'desk', kind: 'refund'), 'asks': '', 'order_no': 'ab123', 'customer': 'Ravi', 'items': 'Tea'}] : <Object?>[],
        });
    await _pump(tester, api, const AskodoxShopCareStrip(businessId: 'b1', te: false));
    await tester.tap(find.byKey(const Key('askodoxShopCare-c1-Yes')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/pos/businesses/b1/care/c1'], {'answer': 'yes', 'seen_paise': 5000, 'words': '', 'amount_paise': 0});
  });
}
