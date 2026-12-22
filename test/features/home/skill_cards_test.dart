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
}
