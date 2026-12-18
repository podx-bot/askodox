import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/steps/presentation/step_kit.dart';

// Owner 2026-12-18: nothing stays inside a "⋮" menu — every extra page or action shows as a button.
void main() {
  testWidgets('step page shows its extra pages as buttons, with no ⋮ menu', (tester) async {
    var tapped = '';
    await tester.pumpWidget(MaterialApp(
      home: AskodoxStepScaffold(
        title: 'Bill',
        more: [
          AskodoxStepMore('askodoxTestCalc', 'Calculator bill', Icons.calculate_rounded, () => tapped = 'calc'),
          AskodoxStepMore('askodoxTestHistory', 'Bill history', Icons.history_rounded, () => tapped = 'history'),
        ],
        body: const SizedBox(),
      ),
    ));
    expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
    expect(find.byType(PopupMenuButton<int>), findsNothing);
    expect(find.text('Calculator bill'), findsOneWidget);
    expect(find.text('Bill history'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTestHistory')));
    expect(tapped, 'history');
  });
}
