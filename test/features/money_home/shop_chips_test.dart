import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/money_home/money_home_screen.dart';

// Owner 2026-12-18 (screenshot): the shops were inside a switch menu. Now each shop and "+ new shop" are in view.
void main() {
  testWidgets('every shop and "new shop" show without opening a menu; one tap changes the shop', (tester) async {
    String? chosen;
    var added = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AskodoxShopChips(
          shops: const [
            {'id': 's1', 'name': 'Chicken shop', 'role': 'owner'},
            {'id': 's2', 'name': 'Test Shop', 'role': 'owner'},
            {'id': 's3', 'name': 'Xerox', 'role': 'staff'},
          ],
          current: 's1',
          te: true,
          onChoose: (id) => chosen = id,
          onAdd: () => added = true,
        ),
      ),
    ));
    expect(find.byType(PopupMenuButton<String>), findsNothing);
    expect(find.text('నా బిజినెస్‌లు'), findsOneWidget);
    expect(find.text('నేను పనిచేసే చోట్లు'), findsOneWidget);
    for (final n in ['Chicken shop', 'Test Shop', 'Xerox', 'కొత్త షాప్']) {
      expect(find.text(n), findsOneWidget, reason: n);
    }
    await tester.tap(find.byKey(const ValueKey('askodoxMoneyShop-s2')));
    expect(chosen, 's2');
    await tester.ensureVisible(find.byKey(const Key('askodoxMoneyShopAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMoneyShopAdd')));
    expect(added, isTrue);
  });
}
