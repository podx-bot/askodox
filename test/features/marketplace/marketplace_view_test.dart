import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/marketplace_view.dart';
import 'package:podx/features/steps/presentation/marketplace_widgets.dart';

void main() {
  group('short stock (marketplace_stock_hold_promise)', () {
    test('a 409 short becomes the N-left question', () {
      const e = AskodoxPosException('conflict', 'only 2 left', 'short', {'product_id': 'p1', 'left_milli': 2000, 'name': 'Milk'});
      final s = askodoxShortFrom(e)!;
      expect(s.productId, 'p1');
      expect(s.left, 2);
      expect(s.question(), contains('2 మాత్రమే ఉంది, 2 తీసుకోనా?'));
      expect(askodoxShortFrom(const AskodoxPosException('conflict', '', 'address')), isNull);
      expect(askodoxQtyText(1.5), '1.5');
    });
  });

  group('cart + pay first (buyer_multi_shop_cart, seller_pay_when)', () {
    test('shops with lines, promise line, changed preview, pay-first words', () {
      final cart = <String, Object?>{
        'shops': [
          {'business_id': 'b1', 'lines': [{'product_id': 'p'}], 'promise_text': {'te': 'ఈ రోజే', 'en': 'Today'}},
          {'business_id': 'b2', 'lines': []},
        ],
      };
      final shops = askodoxCartShops(cart);
      expect(shops.map((s) => s['business_id']), ['b1']);
      expect(askodoxCartPromiseTe(shops.first), 'ఈ రోజే');
      const changed = AskodoxPosException('conflict', '', 'changed', {'preview': {'totals_hash': 'h2', 'reply': 'new'}});
      expect(askodoxChangedPreview(changed)!['totals_hash'], 'h2');
      expect(askodoxChangedPreview(const AskodoxPosException('conflict', '', 'short')), isNull);
      const first = AskodoxPosException('conflict', 'en words', 'pay_first', {'te': 'ముందే', 'en': 'First'});
      expect(askodoxPayFirstAsk(first, true), 'ముందే');
      expect(askodoxPayFirstAsk(first, false), 'First');
    });
  });

  group('due reminders + listing fill (due_reminders_from_paper, listing_fill_from_photos)', () {
    test('only the kept fields go back to save', () {
      final save = askodoxDueToSave({'kind': 'card', 'last4': '1234', 'due_on': '2026-12-20', 'reply': 'x', 'keeps': ['a'], 'title': ''});
      expect(save.keys.toSet(), {'kind', 'last4', 'due_on'});
      final draft = askodoxListingToSave({'name': 'Soap', 'price_paise': 4000, 'read': {}, 'reply': 'x', 'missing': []});
      expect(draft.keys.toSet(), {'name', 'price_paise'});
    });

    testWidgets('the three-answer sheet: అవును / సరిచెయ్యి / కాదు only; returns yes / edit / no', (tester) async {
      String? got;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => got = await askodoxAskYesNoStop(context, keyPrefix: 'k', text: 'Save?', test: true),
            child: const Text('open'),
          ),
        ),
      ));
      Future<String?> answer(String key) async {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        return got;
      }

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('kTestBadge')), findsOneWidget);
      expect(find.text('Save?'), findsOneWidget);
      expect(find.text('అవును (Yes)'), findsOneWidget);
      expect(find.text('సరిచెయ్యి (Change)'), findsOneWidget);
      expect(find.text('కాదు (No)'), findsOneWidget);
      expect(find.textContaining('ఆపు'), findsNothing); // heard-word
      await tester.tap(find.byKey(const Key('kYes')));
      await tester.pumpAndSettle();
      expect(got, 'yes');
      expect(await answer('kEdit'), 'edit');
      expect(await answer('kNo'), 'no');
      // The old Stop key lives on కాదు, so older look-ups still land on "no".
      expect(await answer('kStop'), 'no');
    });
  });
}
