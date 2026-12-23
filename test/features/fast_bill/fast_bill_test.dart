import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/fast_bill/fast_bill_logic.dart';
import 'package:podx/features/fast_bill/fast_bill_widgets.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/pos_commands.dart';
import 'package:podx/features/steps/presentation/bill_steps_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-16: a bill faster than the cash note book -- one sentence, one press. Made-up shop data only.
const _menu = [
  AskodoxPosItemRef(id: 'tea', name: 'Tea', unit: 'pcs', itemNo: 1),
  AskodoxPosItemRef(id: 'bis', name: 'Biscuit', unit: 'pcs', itemNo: 2),
  AskodoxPosItemRef(id: 'cof', name: 'Coffee', unit: 'pcs', itemNo: 3),
  AskodoxPosItemRef(id: 'chk', name: 'Chicken', unit: 'kg', itemNo: 4),
];

Map<String, int> _q(AskodoxHeardBill b) => {for (final l in b.lines) l.item.id: l.qtyMilli};

class FastBillTestApi implements ApiClient {
  final posts = <Map<String, Object?>>[];
  bool down = false;

  Object? _reply(String method, String path, Object? body) {
    if (path.endsWith('/desk/menu')) return {'items': _rows};
    if (path.endsWith('/products')) return {'products': _rows};
    if (path.endsWith('/invoices') && method == 'POST') {
      posts.add(Map<String, Object?>.from(body! as Map));
      return {'id': 'inv${posts.length}', 'number': 'B/${posts.length}', 'totals': {'grand_total_paise': 5500}};
    }
    if (path == '/api/me/payment-methods') return {'methods': []};
    return <String, Object?>{};
  }

  static final _rows = [
    for (final (id, name, no, price) in const [('tea', 'Tea', 1, 1000), ('bis', 'Biscuit', 2, 500), ('cof', 'Coffee', 3, 1500)])
      {'id': id, 'name': name, 'unit': 'pcs', 'price_paise': price, 'item_no': no, 'available': true, 'price_includes_tax': true, 'active': true},
  ];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    if (down && method == 'POST' && path.endsWith('/invoices')) throw const FormatException('no net');
    return ApiSuccess(_reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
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

Future<void> _pump(WidgetTester tester, FastBillTestApi api) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: const MaterialApp(home: AskodoxBillStepsScreen(businessId: 'b1')),
  ));
  await tester.pumpAndSettle();
}

/// Owner 2026-12-20 ("2 ఛాయ్" = Tea): the shop's AI answers the meaning, the pick is learned.
class _NamesApi extends FastBillTestApi {
  _NamesApi(this.meant);
  final List<String> meant;
  final learned = <Object?>[];

  @override
  Object? _reply(String method, String path, Object? body) {
    if (path.endsWith('/names/meaning')) {
      final said = ((body! as Map)['phrases'] as List).cast<String>();
      return {
        'phrases': [for (final s in said) {'said': s, 'ids': meant}],
      };
    }
    if (path.endsWith('/names/learn')) {
      learned.add(body);
      return {'learned': true};
    }
    return super._reply(method, path, body);
  }
}

void _say(WidgetTester tester, String words, {bool complete = true}) =>
    tester.widget<AskodoxHoldMic>(find.byType(AskodoxHoldMic)).onWords(words, complete);

void main() {
  setUp(AskodoxFastBillDesk.resetForTests);

  test('"bill it" words and a misheard coffee are a clear bill; a copy shop keeps its copies', () {
    for (final said in ['2 కాఫీ 3 టీ బిల్ వేయి', '2 కాపీ 3 టీ బిల్ వేయి', '2 coffee 3 tea bill veyi']) {
      final b = askodoxHearBill(said, _menu);
      expect(b.clear, isTrue, reason: said);
      expect(b.pay, isNull);
      expect(_q(b), {'cof': 2000, 'tea': 3000}, reason: said);
    }
    const copies = [AskodoxPosItemRef(id: 'cp', name: 'Copy', nameTe: 'కాపీ', unit: 'pcs')];
    expect(_q(askodoxHearBill('2 కాపీ బిల్ వేయి', copies)), {'cp': 2000});
  });

  test('the owner\'s sentence is a ready cash bill, in Telugu and in English', () {
    for (final said in [
      'ఒక కాఫీ రెండు టీ నాలుగు బిస్కెట్ క్యాష్',
      'ఒక కాఫీ, రెండు టీ, నాలుగు బిస్కెట్, క్యాష్.',
      'one coffee two tea four biscuit cash',
      '1 coffee 2 tea 4 biscuits paid in cash',
      'oka coffee rendu tea nalugu biscuit cash',
    ]) {
      final b = askodoxHearBill(said, _menu);
      expect(b.ready, isTrue, reason: said);
      expect(_q(b), {'cof': 1000, 'tea': 2000, 'bis': 4000}, reason: said);
    }
  });

  test('a way of paying is never an item, and "cashew" is never cash', () {
    expect(askodoxHearBill('రెండు టీ ఫోన్ పే', _menu).pay, 'online');
    expect(askodoxHearBill('two tea u p i', _menu).pay, 'online');
    const nuts = [AskodoxPosItemRef(id: 'cn', name: 'Cashew', unit: 'kg')];
    expect(askodoxHearBill('2 kg cashew', nuts).pay, isNull);
    final due = askodoxHearBill('రెండు టీ రాజు బాకీ', _menu);
    expect(due.pay, 'due');
    expect(due.ready, isFalse);
    expect(askodoxHearBill('two tea 20 cash 10 upi', _menu).ready, isFalse, reason: 'two ways');
  });

  test('a count the phone does not know is shown, never billed as 1', () {
    expect(_q(askodoxHearBill('twelve tea cash', _menu)), {'tea': 12000});
    expect(_q(askodoxHearBill('రెండున్నర కిలో చికెన్ క్యాష్', _menu)), {'chk': 2500});
    final strange = askodoxHearBill('zillion tea cash', _menu);
    expect(strange.ready, isFalse);
    expect(strange.unknown, contains('zillion'));
    expect(askodoxHearBill('ఓ టీ క్యాష్', _menu).ready, isFalse);
    expect(askodoxHearBill('2 kg 500 g chicken cash', _menu).ready, isFalse, reason: 'two counts in one item');
  });

  test('two readings are both shown; nothing is guessed', () {
    final b = askodoxHearBill('కాఫీ రెండు టీ నాలుగు బిస్కెట్ క్యాష్', _menu);
    expect(b.ready, isFalse);
    expect([for (final r in b.readings) {for (final l in r) l.item.id: l.qtyMilli}], [
      {'cof': 1000, 'tea': 2000, 'bis': 4000},
      {'cof': 2000, 'tea': 4000, 'bis': 1000},
    ]);
  });

  test('a price, "no", a big number, a one-sound name with no count, or a strange word waits for a tap', () {
    for (final said in ['2 tea at 5 cash', 'two tea no cash', '40 biscuit cash', 'tea cash', '2 tea 3 zebra cash', 'two tea']) {
      expect(askodoxHearBill(said, _menu).ready, isFalse, reason: said);
    }
  });

  test('questions, cancel, amounts', () {
    expect(askodoxFastIsQuestion('టీ రేటు ఎంత'), isTrue);
    expect(askodoxFastIsQuestion('two tea cash'), isFalse);
    expect(askodoxFastIsCancel('వద్దు'), isTrue);
    expect(askodoxFastIsCancel('cancel the tea'), isFalse);
    expect(askodoxFastAmount('55 cash'), 5500);
    expect(askodoxFastAmount('₹1,250 క్యాష్'), 125000);
    expect(askodoxFastAmount('2 tea'), isNull, reason: 'never Rs 2');
    expect(askodoxFastLooksAgain({'a': 1000}, {'a': 2000}), isTrue);
    expect(askodoxFastLooksAgain({'a': 1000}, {'a': 1000}), isFalse);
  });

  test('usual bills: seen twice, most often first, only what is sold now', () {
    final seen = {'tea:2000': (5, 10), 'cof:1000': (2, 20), 'bis:1000': (1, 30), 'old:1000': (9, 40)};
    expect(askodoxFastUsual(seen, (id) => id != 'old'), ['tea:2000', 'cof:1000']);
  });

  testWidgets('say it, let go: ONE cash bill after 5 seconds, the page is ready for the next customer', (tester) async {
    final api = FastBillTestApi();
    await _pump(tester, api);
    _say(tester, 'one coffee two tea four biscuit cash');
    await tester.pump();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsOneWidget);
    expect(find.text('₹55'), findsOneWidget);
    expect(api.posts, isEmpty, reason: 'held: it can still be changed');
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.posts, hasLength(1));
    expect(api.posts.single['pay_full_method'], 'cash');
    expect((api.posts.single['lines'] as List).length, 3);
    expect(find.byKey(const Key('askodoxFastBillOpen')), findsOneWidget);
  });

  testWidgets('Cancel inside the 5 seconds: nothing is ever sent', (tester) async {
    final api = FastBillTestApi();
    await _pump(tester, api);
    _say(tester, 'two tea cash');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxFastBillCancel')));
    await tester.pump(const Duration(seconds: 8));
    expect(api.posts, isEmpty);
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing);
  });

  testWidgets('same items, another count at once: asked; "correcting" makes ONE bill', (tester) async {
    final api = FastBillTestApi();
    await _pump(tester, api);
    _say(tester, 'two tea cash');
    await tester.pump();
    _say(tester, 'three tea cash');
    await tester.pump();
    expect(find.byKey(const Key('askodoxBillAgain')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillAgainFix')));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.posts, hasLength(1));
    expect(((api.posts.single['lines'] as List).single as Map)['qty_milli'], 3000);
  });

  testWidgets('tiles, then Cash right there; tiles already on + spoken cash waits for the tap', (tester) async {
    final api = FastBillTestApi();
    await _pump(tester, api);
    await tester.tap(find.byKey(const Key('askodoxBillTile-tea')));
    await tester.pump();
    _say(tester, 'one coffee cash');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing);
    expect(find.byKey(const Key('askodoxBillSteps2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxStepBack')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBillFastCash')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.posts, hasLength(1));
  });

  testWidgets('two readings on the page: one tap picks and bills', (tester) async {
    final api = FastBillTestApi();
    await _pump(tester, api);
    _say(tester, 'coffee two tea four biscuit cash');
    await tester.pump();
    expect(find.byKey(const Key('askodoxBillAsk')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBillAskReading-0')));
    await tester.pump();
    expect(find.text('₹55'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.posts, hasLength(1));
  });

  testWidgets('no answer from the server: kept on the phone and sent again under the SAME id', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FastBillTestApi()..down = true;
    final repo = AskodoxPosRepository(api, authToken: 't');
    final queue = AskodoxPosOfflineQueue(repo);
    final desk = AskodoxFastBillDesk(() => repo, () => queue, 'b1', hold: const Duration(milliseconds: 10));
    final bill = AskodoxFastBill(
        lines: const [AskodoxFastLine(id: 'tea', name: 'Tea', qtyMilli: 2000, pricePaise: 1000)], summary: '2 Tea');
    desk.make(bill);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(bill.stage, AskodoxFastStage.waiting, reason: 'never called "not made"');
    final prefs = await SharedPreferences.getInstance();
    expect((jsonDecode(prefs.getString(askodoxFastHeldPrefsKey)!) as List).single['txn'], bill.txn);
    api.down = false;
    await tester.pump(const Duration(seconds: 31));
    await tester.pump(const Duration(milliseconds: 50));
    expect(bill.stage, AskodoxFastStage.saved);
    expect(api.posts.single['client_txn_id'], bill.txn);
    expect(jsonDecode(prefs.getString(askodoxFastHeldPrefsKey)!), isEmpty);
    desk.dispose();
  });

  // Owner 2026-12-18: after the order is over, a swipe sends the card away; the bill stays saved.
  Future<void> savedBill(WidgetTester tester, FastBillTestApi api) async {
    await _pump(tester, api);
    _say(tester, 'one coffee two tea four biscuit cash'); // ₹55, the test server's total too
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.posts, hasLength(1));
    expect(find.byKey(const Key('askodoxFastBillOpen')), findsOneWidget);
  }

  testWidgets('a done bill swiped left or right leaves the screen; "bring back" shows it again; the bill stays', (tester) async {
    final api = FastBillTestApi();
    await savedBill(tester, api);
    await tester.drag(find.byKey(const Key('askodoxFastBillCard')), const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing);
    expect(find.byKey(const Key('askodoxFastBillGone')), findsOneWidget);
    expect(api.posts, hasLength(1), reason: 'only the card went, never the bill');
    await tester.tap(find.byKey(const Key('askodoxFastBillBack')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsOneWidget);
    await tester.drag(find.byKey(const Key('askodoxFastBillCard')), const Offset(700, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing);
    expect(api.posts, hasLength(1));
  });

  testWidgets('the next customer\'s first tap clears a done bill\'s card by itself', (tester) async {
    final api = FastBillTestApi();
    await savedBill(tester, api);
    // The page's buttons now sit under the title (no "⋮" menu), so the tiles may start below the fold: scroll to one.
    final tile = find.byKey(const Key('askodoxBillTile-cof'));
    await tester.scrollUntilVisible(tile, 60,
        scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing);
    expect(api.posts, hasLength(1));
  });

  testWidgets('a held bill swiped away is made at once, never lost', (tester) async {
    final api = FastBillTestApi();
    await _pump(tester, api);
    _say(tester, 'two tea cash');
    await tester.pump();
    expect(api.posts, isEmpty);
    await tester.drag(find.byKey(const Key('askodoxFastBillCard')), const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(api.posts, hasLength(1));
    expect(find.byKey(const Key('askodoxFastBillCard')), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('a bill with a problem cannot be swiped or cleared away; a changed price waits for a swipe', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = FastBillTestApi();
    final repo = AskodoxPosRepository(api, authToken: 't');
    final desk = AskodoxFastBillDesk(() => repo, () => AskodoxPosOfflineQueue(repo), 'b1');
    final bill = AskodoxFastBill(
        lines: const [AskodoxFastLine(id: 'tea', name: 'Tea', qtyMilli: 2000, pricePaise: 1000)], summary: '2 Tea')
      ..stage = AskodoxFastStage.saved
      ..result = {
        'problems': [
          {'step': 'bill'},
        ],
      };
    desk.current = bill;
    expect(desk.hide(bill), isFalse);
    desk.clearDone();
    expect(desk.current, same(bill));
    bill.result = null;
    expect(desk.hide(bill), isTrue);
    expect(desk.current, isNull);
    desk.unhide();
    expect(desk.current, same(bill));
    final dearer = AskodoxFastBill(
        lines: const [AskodoxFastLine(id: 'tea', name: 'Tea', qtyMilli: 2000, pricePaise: 1000)], summary: '2 Tea')
      ..stage = AskodoxFastStage.saved
      ..invoice = {
        'totals': {'grand_total_paise': 2400}, // the server's total differs from the one shown
      };
    desk.current = dearer;
    desk.clearDone();
    expect(desk.current, same(dearer), reason: 'the changed price is seen first');
    expect(desk.hide(dearer), isTrue);
    await tester.pump(const Duration(milliseconds: 50));
    desk.dispose();
  });

  testWidgets('owner 2026-12-20: "2 ఛాయ్" is asked as "Tea?" (never "not understood"); yes = 2 Tea and the shop learns it',
      (tester) async {
    final api = _NamesApi(['tea']);
    await _pump(tester, api);
    _say(tester, '2 ఛాయ్');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillAsk')), findsOneWidget);
    expect(find.textContaining('Tea'), findsWidgets);
    expect(find.textContaining('not understood'), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxBillAskYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillAsk')), findsNothing);
    expect(find.textContaining('Cash · ₹20'), findsOneWidget);
    expect(api.learned, [
      {'said': 'ఛాయ్', 'product_id': 'tea'},
    ]);
  });

  testWidgets('nothing known for the word: the shop\'s items to pick; the pick is learned', (tester) async {
    final api = _NamesApi(const []);
    await _pump(tester, api);
    _say(tester, '2 ఛాయ్');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBillAskYes')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxBillAskItem-tea')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Cash · ₹20'), findsOneWidget);
    expect(api.learned, hasLength(1));
  });
}
