import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/home/presentation/fare_card.dart';

void main() {
  test('a ride price question is caught; ordinary talk is not', () {
    expect(askodoxLooksLikeFare('Vuyyuru nunchi Vijayawada ki auto entha'), isTrue);
    expect(askodoxLooksLikeFare('tata ace 12 km entha'), isTrue);
    expect(askodoxLooksLikeFare('auto ante enti'), isFalse);
    expect(askodoxLooksLikeFare('12 km', pending: true), isTrue);
  });

  testWidgets('vehicle chips switch the three prices and the minimum', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AskodoxFareCard(te: true, card: {
          'from': 'A',
          'to': 'B',
          'km': 10,
          'rows': [
            {'vehicle': 'auto', 'label': 'ఆటో', 'fair': 180, 'medium': 235, 'high': 360, 'minimum': 90},
            {'vehicle': 'cab', 'label': 'క్యాబ్', 'fair': 245, 'medium': 320, 'high': 490, 'minimum': 125},
          ],
        }),
      ),
    ));
    expect(find.text('₹180'), findsOneWidget);
    expect(find.text('అంచనా'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxFareVehicle-cab')));
    await tester.pump();
    expect(find.text('₹245'), findsOneWidget);
    expect(find.text('కనీసం ₹125'), findsOneWidget);
    // Owner 2026-12-22: numbers only, never fair / busy / peak words.
    for (final word in ['సరైన ధర', 'రద్దీలో', 'పీక్ సమయం']) {
      expect(find.textContaining(word), findsNothing);
    }
  });

  testWidgets('a real rush shows the server hint and the max', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AskodoxFareCard(te: true, card: {
          'km': 8,
          'hint': 'ఈ చోటు ఇప్పుడు కొంచెం బిజీగా ఉంది, మధ్య రేటు పెట్టుకోవచ్చు. ఇది సలహా మాత్రమే.',
          'rows': [
            {'vehicle': 'auto', 'label': 'ఆటో', 'p1': 175, 'p2': 220, 'p3': 265, 'fair': 175, 'medium': 220,
             'high': 265, 'minimum': 75, 'max': 290, 'pick': 1},
          ],
        }),
      ),
    ));
    expect(find.byKey(const Key('askodoxFareHint')), findsOneWidget);
    expect(find.text('కనీసం ₹75 · గరిష్ఠం ₹290'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxFarePrice-1')), findsOneWidget);
  });
}
