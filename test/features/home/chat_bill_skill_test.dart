import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/fast_bill/fast_bill_logic.dart' show askodoxHearBill;
import 'package:podx/features/fast_bill/money_said.dart' show askodoxMoneySaidProvider;
import 'package:podx/features/home/presentation/skill_cards.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-23: "2 coffee 3 tea bill" -> cash / UPI / credit -> done, all inside the chat, in 10-20 seconds.
/// Made-up shop data only.
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo() : super(const _NoApi(), authToken: 't');
  final bills = <AskodoxJson>[];
  final added = <AskodoxJson>[];
  int menus = 0;
  List<AskodoxJson> people = [];

  static final rows = <AskodoxJson>[
    for (final (id, name, price) in const [('tea', 'Tea', 1000), ('cof', 'Coffee', 1500)])
      {'id': id, 'name': name, 'unit': 'pcs', 'price_paise': price, 'available': true, 'price_includes_tax': true, 'active': true},
  ];

  @override
  Future<AskodoxJson> deskMenu(String biz) async {
    menus++;
    return {'items': rows};
  }

  @override
  Future<List<AskodoxJson>> products(String id, {String q = ''}) async => rows;
  @override
  Future<List<AskodoxJson>> combos(String id) async => const [];
  @override
  Future<AskodoxJson> business(String id) async => {'id': id, 'registration_type': 'unregistered'};
  @override
  Future<List<AskodoxJson>> myPaymentMethods() async => [
        {'kind': 'upi', 'upi_id': 'test@ybl', 'payee_name': 'Test Shop', 'is_default': true},
      ];
  @override
  Future<List<AskodoxJson>> customers(String id, {String q = ''}) async => people;
  @override
  Future<AskodoxJson> addCustomer(String id, AskodoxJson body) async {
    added.add(body);
    return {'id': 'c9', ...body};
  }

  @override
  Future<AskodoxJson> createInvoice(String id, AskodoxJson body, {bool here = true}) async {
    bills.add(body);
    return {'id': 'inv${bills.length}', 'number': 'B/1', 'totals': {'grand_total_paise': 6000}};
  }
}

Future<_Repo> _pump(WidgetTester tester, String said, {_Repo? with_, List<AskodoxJson> shops = const [], bool sure = true}) async {
  SharedPreferences.setMockInitialValues({});
  AskodoxFastBillDesk.resetForTests();
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final repo = with_ ?? _Repo();
  await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxPosRepositoryProvider.overrideWithValue(repo),
        askodoxMoneySaidProvider.overrideWithValue(({int cash = 0, int online = 0}) {}),
      ],
      child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: AskodoxBillSkillCard(businessId: 'b1', said: said, shops: shops, sure: sure))))));
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
  return repo;
}

/// The held bill goes, and the desk's own timers end.
Future<void> _sent(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _over(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('said with cash: the bill is made with no other tap', (tester) async {
    final repo = await _pump(tester, '2 coffee 3 tea cash');
    expect(find.byKey(const Key('askodoxSkillBillFast')), findsOneWidget);
    await _sent(tester);
    expect(repo.bills.single['pay_full_method'], 'cash');
    expect(repo.menus, 1);
    await _over(tester);
  });

  testWidgets('UPI: the QR with the amount in the chat; Yes = the money came = the bill', (tester) async {
    final repo = await _pump(tester, '2 coffee 3 tea bill');
    expect(find.text('₹60'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillBillUpi')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('askodoxSkillBillQr')), findsOneWidget);
    expect(repo.bills, isEmpty);
    await tester.tap(find.byKey(const Key('askodoxSkillBillQrYes')));
    await tester.pump(const Duration(milliseconds: 50));
    await _sent(tester);
    expect(repo.bills.single['pay_full_method'], 'upi');
    await _over(tester);
  });

  testWidgets('credit: the name here, a new customer, one bill with nothing paid', (tester) async {
    final repo = await _pump(tester, '2 coffee 3 tea bill');
    await tester.tap(find.byKey(const Key('askodoxSkillBillDue')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const Key('askodoxSkillBillDueYes')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('askodoxSkillBillDueError')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxSkillBillDueName')), 'Raju');
    await tester.tap(find.byKey(const Key('askodoxSkillBillDueYes')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(repo.added.single['name'], 'Raju');
    expect(repo.bills.single['customer_id'], 'c9');
    expect(repo.bills.single['payments'], isEmpty);
    expect(find.byKey(const Key('askodoxSkillBillClosed')), findsOneWidget);
    await _over(tester);
  });

  testWidgets('said next: one more item, then the way of paying; a question is not taken', (tester) async {
    final repo = await _pump(tester, '2 coffee 3 tea bill');
    expect(AskodoxOpenBill.hear('how much is tea?'), isNull);
    expect(AskodoxOpenBill.hear('1 tea'), contains('₹70'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(AskodoxOpenBill.hear('cash'), isNotNull);
    await tester.pump(const Duration(milliseconds: 50));
    expect(AskodoxOpenBill.hear('cash'), isNull, reason: 'the bill is made: nothing is open');
    await _sent(tester);
    expect((repo.bills.single['lines']! as List).length, 2);
    await _over(tester);
  });

  testWidgets('the words fit two shops: both names, nothing billed before the tap', (tester) async {
    const two = <AskodoxJson>[{'id': 'b1', 'name': 'Shop A'}, {'id': 'b2', 'name': 'Shop B'}];
    final repo = await _pump(tester, '2 coffee 3 tea cash', shops: two, sure: false);
    expect(find.byKey(const Key('askodoxSkillBillFast')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxSkillBillShop-b2')));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('askodoxSkillBillFast')), findsNothing);
    expect(repo.menus, 2);
    await tester.tap(find.byKey(const Key('askodoxSkillBillYes')));
    await tester.pump(const Duration(milliseconds: 50));
    await _sent(tester);
    expect(repo.bills, hasLength(1));
    await _over(tester);
  });

  test('the shop that sells the items fits best', () {
    final tea = AskodoxBillMenu(menu: _Repo.rows, full: const {}, gstShop: false);
    final other = AskodoxBillMenu(menu: [{..._Repo.rows.first, 'name': 'Chicken'}], full: const {}, gstShop: false);
    expect(askodoxBillFit('2 coffee 3 tea bill', tea), askodoxBillFitClear);
    expect(askodoxBillFit('2 coffee 3 tea bill', other), 0);
    expect(askodoxBillFit('2 coffee 3 xyz bill', tea), 1);
  });

  test('"make the bill" takes the items said just before, and never an empty shop (phone test 2026-12-24)', () {
    final tea = AskodoxBillMenu(menu: _Repo.rows, full: const {}, gstShop: false);
    const none = AskodoxBillMenu(menu: [], full: {}, gstShop: false);
    expect(askodoxMayBeBill('2 coffee, 3 tea', counted: true), isTrue);
    expect(askodoxOnlyBillWords('బిల్లు వెయ్యాలి'), isTrue);
    expect(askodoxOnlyBillWords('current bill 500'), isFalse);
    // The chicken shop with no items stands first (it was in view).
    final items = askodoxBillPlan('రెండు కాఫీ, మూడు టీ', [none, tea])!;
    expect(items.shops, [1]);
    expect(items.clear, isTrue);
    final bill = askodoxBillPlan('బిల్లు వెయ్యాలి', [none, tea], before: ['రెండు కాఫీ, మూడు టీ'])!;
    expect(bill.shops, [1]);
    expect(bill.clear && bill.fresh, isTrue);
    expect(askodoxHearBill(bill.said, tea.refs).lines.map((l) => l.qtyMilli), unorderedEquals([2000, 3000]));
    expect(askodoxHearBill(bill.said, tea.refs).clear, isTrue);
    final empty = askodoxBillPlan('బిల్లు వెయ్యాలి', [none, tea], before: ['హలో'])!;
    expect(empty.shops, [1]);
    expect(empty.empty, isTrue);
    expect(askodoxBillPlan('బిల్లు వెయ్యాలి', [none]), isNull);
  });

  test('only a bill every word of which is the shop\'s own item goes past the AI', () {
    final menu = AskodoxBillMenu(menu: _Repo.rows, full: const {}, gstShop: false);
    expect(askodoxMayBeBill('2 coffee 3 tea bill'), isTrue);
    expect(askodoxClearBill('2 coffee 3 tea bill', menu), isTrue);
    expect(askodoxMayBeBill('how do I make a bill?'), isFalse);
    expect(askodoxMayBeBill('2 coffee'), isFalse);
    expect(askodoxClearBill('current bill 500', menu), isFalse);
    expect(askodoxClearBill('I bought 2 tea bill enter', menu), isFalse);
  });
}
