import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/cash_count/cash_live_screen.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('small phone: the how-to with its answers fits, and leaves no empty card when it is taken away', (tester) async {
    SharedPreferences.setMockInitialValues({});
    AskodoxTeachBook.instance.reset();
    tester.view.physicalSize = const Size(720, 1280);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: AskodoxCashLiveScreen())));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.takeException(), isNull);
    final away = find.byKey(const Key('askodoxTeachAway-cash-live'));
    await tester.ensureVisible(away);
    await tester.pump();
    await tester.tap(away);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Hold one currency note'), findsNothing);
    expect(tester.getSize(find.byType(AskodoxTeach)).height, 0);
    expect(find.byKey(const Key('askodoxCashLiveDone')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
