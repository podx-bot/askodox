import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/presentation/courier_sheet.dart';

/// Owner 2026-12-04: a parcel sent by courier -- the shop gives the courier + AWB, the customer sees it and tracks it.
void main() {
  test('AWB numbers follow the server rule', () {
    expect(askodoxAwbOk('D12345678'), isTrue);
    expect(askodoxAwbOk('LR-55/21'), isTrue);
    expect(askodoxAwbOk('12'), isFalse);
    expect(askodoxAwbOk('<x>'), isFalse);
  });

  testWidgets('the shop picks a courier, types the AWB and gets both back', (tester) async {
    (String, String)? sent;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => sent = await askodoxAskCourier(context, te: true),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxCourierPick-India Post')));
    await tester.enterText(find.byKey(const Key('askodoxCourierAwb')), 'EE123456789IN');
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxCourierSave')));
    await tester.pumpAndSettle();
    expect(sent, ('India Post', 'EE123456789IN'));
  });

  testWidgets('the customer sees the courier, the AWB and a track button', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AskodoxCourierCard(
            courier: 'DTDC', awb: 'D12345678', trackUrl: 'https://www.google.com/search?q=DTDC+tracking+D12345678', te: true),
      ),
    ));
    expect(find.textContaining('DTDC'), findsOneWidget);
    expect(find.textContaining('D12345678'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCourierTrack')), findsOneWidget);
  });
}
