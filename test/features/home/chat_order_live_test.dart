// Owner 2026-12-24 ("no half features"): a sent order stays in the chat -- where it is, the bill, paying, "I got it" and
// cancelling, by tap or by mouth (made-up shop and items).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/home/presentation/chat_order_live_card.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api implements ApiClient {
  _Api(this.order);
  Map<String, Object?> order;
  final calls = <String>[];
  final bodies = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, [Object? body]) async {
    calls.add('$method $path');
    bodies['$method $path'] = body;
    if (path.endsWith('/pay-choice')) order = {...order, 'pay_choice': (body! as Map)['choice']};
    if (path.endsWith('/received')) order = {...order, 'stage': 'handed'};
    if (path.endsWith('/cancel')) order = {...order, 'stage': 'cancelled', 'can_cancel': false};
    if (path.endsWith('/paid')) {
      order = {...order, 'pay_first': {'state': 'said', 'amount_paise': 8000, 'te': 'చెప్పాం', 'en': 'The shop was told'}};
    }
    final Object reply = path.endsWith('/pack') || !path.contains('/mine/') ? <String, Object?>{} : order;
    return ApiSuccess(reply as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path);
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
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

const _base = <String, Object?>{
  'id': 'o1',
  'kind': 'takeaway',
  'stage': 'placed',
  'stage_text': {'en': 'Order placed', 'te': 'ఆర్డర్ పెట్టారు'},
  'flow': ['placed', 'accepted', 'preparing', 'ready', 'handed', 'done'],
  'timeline': [
    {'stage': 'placed', 'at': '2026-12-24T10:00:00'},
  ],
  'items': [
    {'name': 'Idli', 'qty': 2, 'price_paise': 4000},
  ],
  'estimate_paise': 8000,
  'can_cancel': true,
};

Future<void> _pump(WidgetTester tester, _Api api, {VoidCallback? onChange}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp.router(
      routerConfig: GoRouter(routes: [
        GoRoute(
            path: '/',
            builder: (_, __) => Scaffold(
                body: SingleChildScrollView(child: AskodoxChatOrderLive(orderId: 'o1', te: false, onChange: onChange)))),
      ]),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  test('only the whole word answers the order; a sentence goes to the AI', () {
    expect(askodoxOrderWordOf('క్యాష్'), AskodoxOrderWord.cash);
    expect(askodoxOrderWordOf('UPI.'), AskodoxOrderWord.online);
    expect(askodoxOrderWordOf('కట్టాను'), AskodoxOrderWord.paid);
    expect(askodoxOrderWordOf('అందింది'), AskodoxOrderWord.received);
    expect(askodoxOrderWordOf('is cash cheaper than upi?'), isNull);
    expect(askodoxOrderWordOf('cash back offers'), isNull);
  });

  testWidgets('waiting, then accepted by itself; cash is said; "I got it" is said when it is ready', (tester) async {
    final api = _Api(_base);
    await _pump(tester, api);
    expect(find.textContaining('Waiting for the shop'), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatOrderOnline')), findsNothing, reason: 'no online payment before the bill');
    expect(AskodoxOpenOrder.hear('received'), isNull, reason: 'nothing is ready yet');

    api.order = {...api.order, 'stage': 'ready', 'stage_text': {'en': 'Ready', 'te': 'సిద్ధం'}, 'can_cancel': false};
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.text('Ready'), findsOneWidget);

    expect(await AskodoxOpenOrder.hear('cash'), contains('pay cash'));
    await tester.pumpAndSettle();
    expect((api.bodies['POST /api/pos/order-desk/mine/o1/pay-choice']! as Map)['choice'], 'cash');
    expect(find.textContaining('the shop knows you pay cash'), findsOneWidget);

    expect(await AskodoxOpenOrder.hear('received'), contains('you got it'));
    await tester.pumpAndSettle();
    expect(api.calls, contains('POST /api/pos/order-desk/mine/o1/received'));
    expect(find.byKey(const Key('askodoxChatOrderGotIt')), findsNothing);
  });

  testWidgets('the bill came: online opens here; paid = nothing more is asked', (tester) async {
    final api = _Api({
      ..._base,
      'stage': 'preparing',
      'can_cancel': false,
      'invoice': {'number': 'A/1', 'total_paise': 8000, 'balance_paise': 8000},
      'pay': [
        {'upi_link': 'upi://pay?pa=shop@test&am=80.00'},
      ],
    });
    await _pump(tester, api);
    expect(find.byKey(const Key('askodoxChatOrderOnline')), findsOneWidget);
    api.order = {...api.order, 'invoice': {'number': 'A/1', 'total_paise': 8000, 'balance_paise': 0}, 'pay': const []};
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxChatOrderPaid')), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatOrderPayAsk')), findsNothing);
    expect(AskodoxOpenOrder.hear('cash'), isNull);
  });

  testWidgets('a shop that wants the money first: "I have paid" tells the shop, the order is not marked paid', (tester) async {
    final api = _Api({
      ..._base,
      'stage': 'accepted',
      'pay_first': {'state': 'pay', 'amount_paise': 8000, 'te': '₹80 కట్టండి', 'en': 'Pay ₹80'},
      'pay': [
        {'upi_link': 'upi://pay?pa=shop@test&am=80.00'},
      ],
    });
    await _pump(tester, api);
    expect(find.byKey(const Key('askodoxChatOrderPayNow')), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatOrderCash')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxChatOrderSaidPaid')));
    await tester.pumpAndSettle();
    expect(api.calls, contains('POST /api/pos/order-desk/mine/o1/paid'));
    expect(find.text('The shop was told'), findsOneWidget);
    expect(find.byKey(const Key('askodoxChatOrderPaid')), findsNothing);
  });

  testWidgets('cancel asks first; Change cancels and gives the same list back', (tester) async {
    var changed = 0;
    final api = _Api(_base);
    await _pump(tester, api, onChange: () => changed++);
    await tester.tap(find.byKey(const Key('askodoxChatOrderCancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxChatOrderCancelNo')));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.endsWith('/cancel')), isEmpty);
    await tester.tap(find.byKey(const Key('askodoxChatOrderCancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxChatOrderCancelEdit')));
    await tester.pumpAndSettle();
    expect(api.calls.where((c) => c.endsWith('/cancel')), hasLength(1));
    expect(changed, 1);
  });
}
