// Owner 2026-12-24: goods given, money not in -- the owner / cashier answers yes / change / no by tap or by mouth
// (made-up shop and amounts).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/unpaid/unpaid_card.dart';

class _Api implements ApiClient {
  _Api(this.asks);
  List<Map<String, Object?>> asks;
  Map<String, Object?> reply = {'state': 'paid', 'amount_paise': 93600, 'method': 'cash', 'invoice_id': 'i1'};
  final bodies = <Map<String, Object?>>[];

  Future<ApiResult<T>> _go<T>(String method, String path, [Object? body]) async {
    if (method == 'POST' || method == 'PUT') bodies.add(Map<String, Object?>.from(body! as Map));
    final Object out = method == 'GET' ? <String, Object?>{'asks': asks, 'keeper': false} : reply;
    return ApiSuccess(out as T);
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

const _ask = <String, Object?>{
  'id': 'a1',
  'business_id': 'b1',
  'shop': 'Test Shop',
  'order_id': 'o1',
  'why': 'given',
  'token': 41,
  'table': '',
  'name': '',
  'items': [
    {'name': 'Item A', 'qty_milli': 1200},
  ],
  'amount_paise': 93600,
  'minutes': 2,
  'open_order': false,
  'customer_known': false,
  'upi': null,
  'can_cancel': true,
  'can_set': true,
};

Future<AskodoxPosRepository> _pump(WidgetTester tester, _Api api, {bool chatOpen = false}) async {
  final repo = AskodoxPosRepository(api, authToken: 't');
  AskodoxUnpaid.instance.reset();
  addTearDown(AskodoxUnpaid.instance.reset);
  await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxUnpaidCard(chatOpen: chatOpen))))));
  await tester.runAsync(() => AskodoxUnpaid.instance.refresh(repo));
  await tester.pumpAndSettle();
  return repo;
}

/// A card must have been on the screen a moment before a bare yes counts.
Future<void> _seen(WidgetTester tester) => tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2100)));

void main() {
  test('only words that fully say what happened are for the card', () {
    expect(askodoxUnpaidWordOf('అవును')!.said, 'yes');
    expect(askodoxUnpaidWordOf('కాదు')!.said, 'no');
    expect(askodoxUnpaidWordOf('సరిచెయ్యి')!.said, 'edit');
    // the buttons' own words
    expect((askodoxUnpaidWordOf('క్యాష్ వచ్చింది')!.said, askodoxUnpaidWordOf('క్యాష్ వచ్చింది')!.method), ('yes', 'cash'));
    expect((askodoxUnpaidWordOf('వేరేలా ఇచ్చారు')!.said, askodoxUnpaidWordOf('వేరేలా ఇచ్చారు')!.how), ('edit', ''));
    expect(askodoxUnpaidWordOf('ఇంకా రాలేదు')!.said, 'no');
    expect((askodoxUnpaidWordOf('Cash came')!.said, askodoxUnpaidWordOf('Another way')!.said, askodoxUnpaidWordOf('Not yet')!.said), ('yes', 'edit', 'no'));
    expect(askodoxUnpaidWordOf('UPI లో ఇచ్చాడు')!.method, 'upi');
    expect(askodoxUnpaidWordOf('క్యాష్ ఇచ్చారు')!.method, 'cash');
    final part = askodoxUnpaidWordOf('500 ఇచ్చాడు, మిగతాది బాకీ')!;
    expect((part.how, part.paise), ('part', 50000));
    expect(askodoxUnpaidWordOf('gave 500, rest on credit')!.how, 'part');
    expect(askodoxUnpaidWordOf('మొత్తం బాకీ')!.how, 'due');
    expect(askodoxUnpaidWordOf('సరుకు తీసుకోలేదు')!.how, 'cancel');
    expect(askodoxUnpaidWordOf('5 నిమిషాలు ఆగి చెప్పు')!.minutes, 5);
    for (final other in [
      'UPI వచ్చిందా',
      'cash came?',
      'క్యాష్ రాలేదు',
      '500 బాకీ',
      '500 బాకీ, మిగతాది ఇచ్చాడు',
      'ఈ రోజు అమ్మకాలు ఎంత',
      'UPI ఎలా పెట్టాలి',
      '2 కాఫీ బిల్ వేయి',
    ]) {
      expect(askodoxUnpaidWordOf(other), isNull, reason: other);
    }
  });

  testWidgets('yes writes the whole amount in cash and says so', (tester) async {
    final api = _Api([_ask]);
    await _pump(tester, api);
    expect(find.text('₹936 has not come yet'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxUnpaidYes')));
    await tester.pumpAndSettle();
    expect(api.bodies.single['said'], 'yes');
    expect(api.bodies.single['method'], 'cash');
    expect(api.bodies.single['total_paise'], 93600);
    expect(find.text('Wrote ₹936 cash. The bill is closed.'), findsOneWidget);
    expect(find.byKey(const Key('askodoxUnpaidBill')), findsOneWidget);
  });

  testWidgets('a UPI message is only named: the person says yes', (tester) async {
    final api = _Api([
      {..._ask, 'upi': {'event_id': 'e1', 'own': true, 'app': 'x'}},
    ]);
    await _pump(tester, api);
    expect(find.byKey(const Key('askodoxUnpaidUpiSeen')), findsOneWidget);
    expect(api.bodies, isEmpty);
    await tester.tap(find.byKey(const Key('askodoxUnpaidYes')));
    await tester.pumpAndSettle();
    expect((api.bodies.single['method'], api.bodies.single['upi_event_id']), ('upi', 'e1'));
  });

  testWidgets('a said yes counts only on the empty Home with one card seen for a moment', (tester) async {
    final api = _Api([_ask]);
    await _pump(tester, api);
    expect(AskodoxUnpaid.hear('yes', te: false, chatOpen: false), isNull, reason: 'the card came this very moment');
    await _seen(tester);
    expect(AskodoxUnpaid.hear('yes', te: false, chatOpen: true), isNull, reason: 'the yes may be for the assistant');
    expect(AskodoxUnpaid.hear('how is business', te: false, chatOpen: false), isNull);
    expect(await AskodoxUnpaid.hear('yes', te: false, chatOpen: false), contains('Wrote ₹936 cash'));
  });

  testWidgets('a part by mouth asks whose credit, and asks the heard name back before writing', (tester) async {
    final api = _Api([_ask])..reply = {'state': 'credit', 'amount_paise': 93600, 'due_paise': 43600, 'method': 'cash'};
    await _pump(tester, api);
    await _seen(tester);
    expect(await AskodoxUnpaid.hear('gave 500, rest on credit', te: false, chatOpen: false), contains('Whose credit'));
    expect(api.bodies, isEmpty);
    expect(await AskodoxUnpaid.hear('Ramesh', te: false, chatOpen: true), 'Write the credit on "Ramesh"?');
    expect(api.bodies, isEmpty);
    await tester.pumpAndSettle();
    expect(find.text('Ramesh'), findsOneWidget);
    expect(await AskodoxUnpaid.hear('yes', te: false, chatOpen: true), 'Wrote ₹500 cash. The other ₹436 is on credit.');
    expect((api.bodies.single['how'], api.bodies.single['amount_paise'], api.bodies.single['name']), ('part', 50000, 'Ramesh'));
    await tester.pumpAndSettle();
  });

  testWidgets('more than the bill is never written; one line while a chat is open', (tester) async {
    final api = _Api([_ask]);
    await _pump(tester, api, chatOpen: true);
    expect(find.byKey(const Key('askodoxUnpaidCard')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxUnpaidLine')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxUnpaidEdit')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxUnpaidPart')));
    await tester.tap(find.byKey(const Key('askodoxUnpaidPart')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxUnpaidAmount')), '1000');
    await tester.ensureVisible(find.byKey(const Key('askodoxUnpaidPartOk')));
    await tester.tap(find.byKey(const Key('askodoxUnpaidPartOk')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxUnpaidNote')), findsOneWidget);
    expect(api.bodies, isEmpty);
  });
}
