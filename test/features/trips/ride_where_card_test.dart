import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/growth/data/growth_repository.dart';
import 'package:podx/features/trips/presentation/ride_where_card.dart';

void main() {
  const a = AskodoxPlace(latitude: 16.36, longitude: 80.84, label: 'Gandigunta');
  const b = AskodoxPlace(latitude: 16.51, longitude: 80.65, label: 'Benz Circle');

  testWidgets('nothing is asked before అవును; అవును sends exactly the two shown points', (tester) async {
    AskodoxPlace? from, to;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AskodoxRideWhereCard(te: true, pickup: a, drop: b, showTiles: false, onYes: (x, y) {
            from = x;
            to = y;
          }),
        ),
      ),
    ));
    expect(find.text('Gandigunta'), findsOneWidget);
    expect(find.text('Benz Circle'), findsOneWidget);
    expect(from, isNull);
    await tester.tap(find.byKey(const Key('askodoxRideWhereYes')));
    await tester.pump();
    expect(from?.label, 'Gandigunta');
    expect(to?.label, 'Benz Circle');
  });

  testWidgets('కాదు asks nobody', (tester) async {
    var asked = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AskodoxRideWhereCard(te: true, pickup: a, drop: b, showTiles: false, onYes: (_, __) => asked = true),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('askodoxRideWhereNo')));
    await tester.pump();
    expect(asked, isFalse);
    expect(find.byKey(const Key('askodoxRideWhereYes')), findsNothing);
  });
}
