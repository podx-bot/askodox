import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/page_feedback/page_feedback.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-29: "understood? yes" and "take this card away" under every card that only explains.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxTeachBook.instance.reset();
  });

  Widget page() => const MaterialApp(
        home: Scaffold(
          body: Column(children: [
            AskodoxTeach(id: 'p', te: true, child: Text('ఎలా అంటే')),
            AskodoxTeach(id: 'p', te: true, ask: false, child: Text('ఇంకో మాట')),
          ]),
        ),
      );

  testWidgets('yes folds every line of the page into one small line; a tap opens it', (tester) async {
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('అర్థమైందా?'), findsOneWidget);
    await tester.tap(find.text('అవును'));
    await tester.pumpAndSettle();
    expect(find.text('ఎలా అంటే'), findsNothing);
    expect(find.text('ఇంకో మాట'), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxTeachOpen-p')));
    await tester.pumpAndSettle();
    expect(find.text('ఎలా అంటే'), findsOneWidget);
    expect(find.text('ఇంకో మాట'), findsOneWidget, reason: 'every line of the page opens again');
  });

  testWidgets('take this card away: gone, and still gone when the app is opened again', (tester) async {
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    await tester.tap(find.text('ఈ కార్డ్ తీసేయి'));
    await tester.pumpAndSettle();
    expect(find.textContaining('ఎలా'), findsNothing);
    AskodoxTeachBook.instance.reset();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.textContaining('ఎలా'), findsNothing);
    expect(find.text('ఇంకో మాట'), findsNothing);
  });

  testWidgets('not clear: asks for the page to be explained, the card stays', (tester) async {
    var asked = 0;
    void ping() => asked++;
    AskodoxPageFeedback.instance.explainAsked.addListener(ping);
    addTearDown(() => AskodoxPageFeedback.instance.explainAsked.removeListener(ping));
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    await tester.tap(find.text('అర్థం కాలేదు'));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(find.text('ఎలా అంటే'), findsOneWidget);
  });
}
