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

  group('cart + safe pay (buyer_multi_shop_cart, safe_pay_escrow)', () {
    test('shops with lines, promise line, changed preview, TEST flag', () {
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
      expect(askodoxEscrowIsTest({'test': true}), isTrue);
      expect(askodoxEscrowIsTest({'test': false}), isFalse);
    });
  });

  group('due reminders + listing fill (due_reminders_from_paper, listing_fill_from_photos)', () {
    test('only the kept fields go back to save', () {
      final save = askodoxDueToSave({'kind': 'card', 'last4': '1234', 'due_on': '2026-12-20', 'reply': 'x', 'keeps': ['a'], 'title': ''});
      expect(save.keys.toSet(), {'kind', 'last4', 'due_on'});
      final draft = askodoxListingToSave({'name': 'Soap', 'price_paise': 4000, 'read': {}, 'reply': 'x', 'missing': []});
      expect(draft.keys.toSet(), {'name', 'price_paise'});
    });

    testWidgets('the yes / no / stop sheet returns the answer', (tester) async {
      String? got;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => got = await askodoxAskYesNoStop(context, keyPrefix: 'k', text: 'Save?', test: true),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('kTestBadge')), findsOneWidget);
      expect(find.text('Save?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('kStop')));
      await tester.pumpAndSettle();
      expect(got, 'stop');
    });
  });
}
