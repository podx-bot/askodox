import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/home/presentation/skill_cards.dart';
import 'package:podx/features/pos/data/pos_repository.dart';

/// Agents instead of pages (design section 13). Made-up shop data only.
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo() : super(const _NoApi(), authToken: 't');
  final imported = <List<AskodoxJson>>[];
  @override
  Future<AskodoxJson> deskMenuParse(String biz, String text) async => {
        'items': [
          {'name': 'Tea', 'price_paise': 1500, 'unit': 'cup', 'exists': true, 'old_price_paise': 1200},
          {'name': 'Bun', 'price_paise': 0, 'unit': 'pcs', 'exists': false},
        ],
      };
  @override
  Future<AskodoxJson> deskMenuImport(String biz, List<AskodoxJson> items, {int rateBp = 0}) async {
    imported.add(items);
    return {'created': 1, 'updated': 1};
  }

  final settled = <(String, String, int)>[];
  bool closedDay = false;
  AskodoxJson? closeBody;
  @override
  Future<AskodoxJson> dues(String biz) async => {
        'total_paise': 80000,
        'people': [
          {
            'name': 'Raju', 'last4': '1234', 'due_paise': 50000,
            'bills': [
              {'id': 'i2', 'number': 'A2', 'local_date': '2026-12-20', 'due_paise': 30000},
              {'id': 'i1', 'number': 'A1', 'local_date': '2026-12-10', 'due_paise': 20000},
            ],
          },
          {'name': 'Sita', 'last4': '5678', 'due_paise': 30000, 'bills': [{'id': 'i3', 'number': 'A3', 'local_date': '2026-12-11', 'due_paise': 30000}]},
        ],
      };
  @override
  Future<AskodoxJson> shopState(String biz) async => {'name': 'Test Shop'};
  @override
  Future<AskodoxJson> billSettle(String biz, String invoiceId, String pay, String txn, {int amountPaise = 0}) async {
    settled.add((invoiceId, pay, amountPaise));
    return {};
  }

  @override
  Future<AskodoxJson> day(String id, String date) async => {
        'sales_paise': 500000, 'invoices': 12,
        'payments': {'cash': {'net_paise': 300000}, 'upi': {'net_paise': 200000}},
        if (closedDay) 'closed': {'counted_cash_paise': 290000, 'difference_paise': -10000},
      };
  @override
  Future<AskodoxJson> closeDay(String id, AskodoxJson body) async {
    closeBody = body;
    closedDay = true;
    return day(id, '');
  }

  final sites = <String>[];
  final siteImported = <List<AskodoxJson>>[];
  bool verified = false;
  @override
  Future<AskodoxJson> deskMenuSite(String biz, String url) async {
    sites.add(url);
    return {
      'items': [
        {'name': 'Rice 5kg', 'price_paise': 45000, 'brand': 'Sona'},
        {'name': 'Dal', 'price_paise': 0},
      ],
      'verified': verified,
      'verify_code': 'ASKO-123',
    };
  }

  @override
  Future<AskodoxJson> deskMenuSiteImport(String biz, List<AskodoxJson> items, {int rateBp = 0}) async {
    siteImported.add(items);
    return {'created': items.length, 'updated': 0};
  }
}

Future<_Repo> _pump(WidgetTester tester, Widget card) async {
  final repo = _Repo();
  await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: card)))));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  test('price words: all up / down by percent or rupees, else item by item', () {
    expect(askodoxBulkPriceWords('అన్నీ 10% పెంచు'), (mode: 'up_percent', value: 10));
    expect(askodoxBulkPriceWords('all items down 5 percent'), (mode: 'down_percent', value: 5));
    expect(askodoxBulkPriceWords('అన్నిటికీ 2 రూపాయలు తగ్గించు'), (mode: 'down_rupees', value: 2));
    expect(askodoxBulkPriceWords('టీ 15, కాఫీ 20'), isNull);
    expect(askodoxBulkPriceWords('tea 15 rupees'), isNull); // one item, not all
  });

  test('every tile with a card names a key that has a card', () {
    for (final key in askodoxSkillOfPage.values) {
      expect(askodoxSkillCardKeys, contains(key));
    }
  });

  testWidgets('staff without the permission get one honest line, no card', (tester) async {
    await _pump(
        tester,
        askodoxSkillCard(
            const AskodoxSkillCardSpec(key: 'shop_items', business: {'id': 'b1', 'role': 'waiter', 'permissions': ['sell']}),
            te: false));
    expect(find.byKey(const Key('askodoxSkillCardNoPerm-shop_items')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillItems')), findsNothing);
  });

  testWidgets('items: new vs price change shown; a missing rate is asked before anything is saved', (tester) async {
    final repo = await _pump(tester, const AskodoxItemsSkillCard(businessId: 'b1', said: 'tea 15, bun'));
    expect(find.textContaining('Price changes'), findsOneWidget);
    expect(find.text('New'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillItemsYes')));
    await tester.pumpAndSettle();
    expect(repo.imported, isEmpty);
    expect(find.byKey(const Key('askodoxSkillItemsLine')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxSkillItemsPrice-1')), '10');
    await tester.tap(find.byKey(const Key('askodoxSkillItemsYes')));
    await tester.pumpAndSettle();
    expect(repo.imported.single.map((i) => i['price_paise']), [1500, 1000]);
    expect(find.byKey(const Key('askodoxSkillItemsDone')), findsOneWidget);
  });

  testWidgets('items: No saves nothing', (tester) async {
    final repo = await _pump(tester, const AskodoxItemsSkillCard(businessId: 'b1', said: 'tea 15'));
    await tester.tap(find.byKey(const Key('askodoxSkillItemsNo')));
    await tester.pumpAndSettle();
    expect(repo.imported, isEmpty);
    expect(find.text('Okay, nothing was added.'), findsOneWidget);
  });

  test('a website link is found in the said words', () {
    expect(askodoxLinkInWords('మా సైట్ myshop.in నుంచి పెట్టు'), 'https://myshop.in');
    expect(askodoxLinkInWords('items from https://shop.example.com/menu.'), 'https://shop.example.com/menu');
    expect(askodoxLinkInWords('టీ 15, కాఫీ 20'), '');
  });

  testWidgets('catalogue: a website is read from the words, saved only after it is shown to be the shop own', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(ProviderScope(
        overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
                    child: AskodoxCatalogSkillCard(businessId: 'b1', start: 'site', said: 'items from myshop.in'))))));
    await tester.pumpAndSettle();
    expect(repo.sites, ['https://myshop.in']);
    expect(find.byKey(const Key('askodoxSkillCatalogProve')), findsOneWidget);
    expect(find.text('ASKO-123'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogYes')));
    await tester.pumpAndSettle();
    expect(repo.siteImported, isEmpty);
    repo.verified = true;
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogRecheck')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSkillCatalogProve')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogYes')));
    await tester.pumpAndSettle();
    // The item without a rate is left out, never saved at zero.
    expect(repo.siteImported.single.map((i) => i['name']), ['Rice 5kg']);
    expect(find.byKey(const Key('askodoxSkillCatalogDone')), findsOneWidget);
  });

  testWidgets('catalogue: no link and no chat video = the four ways to show items, nothing read', (tester) async {
    final repo = await _pump(tester, const AskodoxCatalogSkillCard(businessId: 'b1'));
    for (final k in ['Photo', 'Shelf', 'Video', 'Site']) {
      expect(find.byKey(Key('askodoxSkillCatalog$k')), findsOneWidget);
    }
    expect(repo.sites, isEmpty);
    await tester.tap(find.byKey(const Key('askodoxSkillCatalogSite')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSkillCatalogLink')), findsOneWidget);
  });

  test('dues: a said name picks one person; an amount over the due is never guessed', () {
    final people = [
      {'name': 'Raju Kumar', 'due_paise': 50000},
      {'name': 'Sita', 'due_paise': 30000},
    ];
    final pick = askodoxDuePick(people, 'రాజు raju 200 ఇచ్చాడు');
    expect(pick?.person['name'], 'Raju Kumar');
    expect(pick?.paise, 20000);
    expect(askodoxDuePick(people, 'sita 900')?.paise, isNull);
    expect(askodoxDuePick(people, '500 ఇచ్చారు'), isNull);
  });

  testWidgets('dues: the said person and amount, yes writes it on the oldest bill first', (tester) async {
    final repo = await _pump(tester, const AskodoxDuesSkillCard(businessId: 'b1', said: 'raju 250 upi'));
    expect(find.byKey(const Key('askodoxSkillDuesShown')), findsOneWidget);
    expect(find.text('₹250'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillDuesYes')));
    await tester.pumpAndSettle();
    expect(repo.settled, [('i1', 'upi', 20000), ('i2', 'upi', 5000)]);
    expect(find.byKey(const Key('askodoxSkillDuesDone')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillDuesReceipt')), findsOneWidget);
  });

  testWidgets('dues: no name = the list of who owes; No writes nothing', (tester) async {
    final repo = await _pump(tester, const AskodoxDuesSkillCard(businessId: 'b1'));
    expect(find.byKey(const Key('askodoxSkillDuesTotal')), findsOneWidget);
    await tester.tap(find.text('Sita  ·  ₹300'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxSkillDuesNo')));
    await tester.pumpAndSettle();
    expect(repo.settled, isEmpty);
  });

  testWidgets('day: the drawer cash is filled from the cash sales; yes closes with that count', (tester) async {
    final repo = await _pump(tester, const AskodoxDaySkillCard(businessId: 'b1'));
    expect(find.text('₹3,000'), findsWidgets);
    expect(find.byKey(const Key('askodoxSkillDayDiff')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxSkillDayEdit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSkillDayCounted')), '2900');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxSkillDayDiff')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillDayYes')));
    await tester.pumpAndSettle();
    expect(repo.closeBody?['counted_cash_paise'], 290000);
    expect(find.byKey(const Key('askodoxSkillDaySend')), findsOneWidget);
  });
}
