import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:podx/features/home/presentation/answer_card_view.dart';

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: Center(child: SizedBox(width: 220, height: 80, child: child))),
    );

void main() {
  testWidgets('long text shows the more-below arrow and can be scrolled to the end', (tester) async {
    await tester.pumpWidget(_host(AskodoxMoreBelow(
      child: Column(children: [for (var i = 0; i < 30; i++) Text('line $i')]),
    )));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('askodoxMoreBelow')), findsOneWidget);
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -3000));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('askodoxMoreBelow')), findsNothing);
    expect(find.text('line 29'), findsOneWidget);
  });

  testWidgets('short text shows no arrow', (tester) async {
    await tester.pumpWidget(_host(const AskodoxMoreBelow(child: Text('short'))));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('askodoxMoreBelow')), findsNothing);
  });
}
