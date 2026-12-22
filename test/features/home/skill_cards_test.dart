import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/camera_work/camera_work_screen.dart';
import 'package:podx/features/home/presentation/chat_confirm_row.dart';
import 'package:podx/features/home/presentation/skill_cards.dart';
import 'package:podx/features/money_home/money_home_store.dart';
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

  final read = <String>[];
  final bought = <(String, AskodoxJson)>[];
  AskodoxPosException? refuse;
  AskodoxJson bill = const {
    'read': true,
    'supplier': {'name': 'Sri Traders', 'gstin': '', 'phone': ''},
    'supplier_id': null,
    'supplier_name': 'Sri Traders',
    'bill_no': '',
    'bill_date': '2026-12-22',
    'total_paise': 1560000,
    'lines': [
      {'name': 'Live birds', 'unit': 'kg', 'qty_milli': 130000, 'cost_paise': 12000, 'rate_bp': 0, 'new': true, 'price_paise': null, 'ask': <String>[]},
    ],
  };
  @override
  Future<AskodoxJson> purchaseBillPhoto(String id, List<AskodoxJson> images) async {
    read.add(id);
    return bill;
  }

  @override
  Future<AskodoxJson> purchaseFromPhoto(String id, AskodoxJson body) async {
    bought.add((id, body));
    final no = refuse;
    refuse = null;
    if (no != null) throw no;
    return {'created_items': 1};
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

  // ---- a bill the shop bought goods with (owner 2026-12-22) ----

  const chicken = <String, Object?>{'id': 'c1', 'name': 'Ravi Chicken & Mutton', 'role': 'owner'};
  const tea = <String, Object?>{'id': 't1', 'name': 'Sai Tea Point', 'role': 'owner'};

  test('the shop named in the words is found in any script; unclear = null', () {
    expect(askodoxShopNamed([tea, chicken], 'నా చికెన్ అండ్ మటన్ షాప్ పేజీలో అప్‌లోడ్ చేయండి')?['id'], 'c1');
    expect(askodoxShopNamed([tea, chicken], 'upload it in my shop page'), isNull);
    expect(askodoxShopNamed([chicken, {...chicken, 'id': 'c2'}], 'chicken shop'), isNull);
  });

  test('a slip number comes from the photo: same photo = same number', () {
    final a = askodoxSlipNo([1, 2, 3], '2026-12-22');
    expect(a, startsWith('SLIP-2212-'));
    expect(askodoxSlipNo([1, 2, 3], '2026-12-22'), a);
    expect(askodoxSlipNo([1, 2, 4], '2026-12-22'), isNot(a));
  });

  Future<(_Repo, AskodoxSkillCardSlot)> purchase(WidgetTester tester,
      {bool photo = true, AskodoxJson? bill, AskodoxSkillCardSlot? kept}) async {
    final repo = _Repo();
    if (bill != null) repo.bill = bill;
    final slot = kept ?? AskodoxSkillCardSlot();
    await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPosRepositoryProvider.overrideWithValue(repo),
          askodoxMyShopsProvider.overrideWith((ref) async => const [chicken, tea]),
          if (photo)
            askodoxCameraWorkPhotoProvider.overrideWith((ref) =>
                AskodoxCameraWorkPhoto(bytes: Uint8List.fromList([1, 2, 3]), mimeType: 'image/jpeg', at: DateTime.now())),
        ],
        child: MaterialApp(
            home: Scaffold(
                body: SingleChildScrollView(
                    child: askodoxSkillCard(AskodoxSkillCardSpec(key: 'shop_purchase_bill', business: chicken, slot: slot),
                        te: false))))));
    await tester.pumpAndSettle();
    return (repo, slot);
  }

  testWidgets('purchase bill: the chat photo is read by itself; yes enters it in that shop', (tester) async {
    final (repo, _) = await purchase(tester);
    expect(repo.read, ['c1']);
    expect(find.text('Sri Traders'), findsOneWidget);
    expect(find.text('₹15600'), findsWidgets);
    expect(repo.bought, isEmpty);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    final (shop, body) = repo.bought.single;
    expect(shop, 'c1');
    expect(body['supplier_bill_no'], askodoxSlipNo([1, 2, 3], '2026-12-22'));
    expect((body['lines']! as List).single['qty_milli'], 130000);
    expect(find.byKey(const Key('askodoxSkillPurchaseDone')), findsOneWidget);
  });

  testWidgets('purchase bill: a said yes enters it, a said no saves nothing', (tester) async {
    final (repo, slot) = await purchase(tester);
    final done = slot.answer!(AskodoxConfirmAnswer.yes);
    await tester.pumpAndSettle();
    expect(await done, contains('Ravi Chicken & Mutton'));
    expect(repo.bought, hasLength(1));
    expect(slot.answer, isNull);
  });

  testWidgets('purchase bill: No saves nothing', (tester) async {
    final (repo, _) = await purchase(tester);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseNo')));
    await tester.pumpAndSettle();
    expect(repo.bought, isEmpty);
    expect(find.text('Okay, nothing was entered.'), findsOneWidget);
  });

  testWidgets('purchase bill: another shop is one tap, read again for that shop', (tester) async {
    final (repo, _) = await purchase(tester);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseShop-t1')));
    await tester.pumpAndSettle();
    expect(repo.read, ['c1', 't1']);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(repo.bought.single.$1, 't1');
  });

  testWidgets('purchase bill: a missing price is asked in the card before anything is saved', (tester) async {
    final (repo, _) = await purchase(tester, bill: const {
      'read': true,
      'supplier_name': '',
      'bill_no': '12',
      'lines': [
        {'name': 'Live birds', 'unit': 'kg', 'qty_milli': 5000, 'cost_paise': null, 'new': true},
      ],
    });
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(repo.bought, isEmpty);
    await tester.enterText(find.byKey(const Key('askodoxSkillPurchaseSupplier')), 'Balu');
    await tester.enterText(find.byKey(const Key('askodoxSkillPurchaseCost-0')), '120');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    final body = repo.bought.single.$2;
    expect((body['supplier']! as Map)['name'], 'Balu');
    expect((body['lines']! as List).single['cost_paise'], 12000);
  });

  testWidgets('purchase bill: a printed total that differs is asked once, then saved with the rows', (tester) async {
    final (repo, _) = await purchase(tester);
    repo.refuse = const AskodoxPosException('conflict', 'x', 'total_mismatch');
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(find.textContaining('the bill says'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(repo.bought.last.$2.containsKey('supplier_total_paise'), isFalse);
    expect(repo.bought.first.$2['client_txn_id'], isNot(repo.bought.last.$2['client_txn_id']));
  });

  testWidgets('purchase bill: drawn again by the chat, a refused bill stays refused and an edit stays', (tester) async {
    final (_, slot) = await purchase(tester);
    await slot.answer!(AskodoxConfirmAnswer.edit);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxSkillPurchaseQty-0')), '125');
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    final (again, _) = await purchase(tester, kept: slot);
    expect(again.read, isEmpty);
    expect(find.text('125'), findsOneWidget);
    final no = slot.answer!(AskodoxConfirmAnswer.no);
    await tester.pumpAndSettle();
    expect(await no, 'Okay, nothing was entered.');
    await tester.pumpWidget(const SizedBox());
    final (third, _) = await purchase(tester, kept: slot);
    expect(third.read, isEmpty);
    expect(slot.answer, isNull);
    expect(find.byKey(const Key('askodoxSkillPurchaseDone')), findsOneWidget);
  });

  testWidgets('purchase bill: a written quantity that differs is asked once', (tester) async {
    final (repo, _) = await purchase(tester);
    await tester.pumpWidget(const SizedBox());
    final (other, _) = await purchase(tester, bill: {...repo.bill, 'total_qty_milli': 120000});
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(other.bought, isEmpty);
    expect(find.textContaining('120 kg in total'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxSkillPurchaseYes')));
    await tester.pumpAndSettle();
    expect(other.bought, hasLength(1));
  });

  testWidgets('purchase bill: no photo yet = the card asks for it', (tester) async {
    final (repo, slot) = await purchase(tester, photo: false);
    expect(repo.read, isEmpty);
    expect(slot.answer, isNull);
    expect(find.byKey(const Key('askodoxSkillPurchaseCamera')), findsOneWidget);
  });
}
