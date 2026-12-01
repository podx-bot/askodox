import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/face_talk/face_talk_screen.dart';

void main() {
  test('the summary ask carries every line in order and asks before saving', () {
    final text = askodoxFaceTalkSummaryAsk(const [
      AskodoxFaceLine(mine: false, said: 'mujhe 5 kilo chicken chahiye', other: 'నాకు 5 కిలో చికెన్ కావాలి'),
      AskodoxFaceLine(mine: true, said: 'రేపు 8 కి, ₹1,100'),
    ], te: true);
    expect(text.indexOf('ఎదుటివారు: mujhe 5 kilo'), lessThan(text.indexOf('నేను: రేపు 8 కి')));
    expect(text, contains('save చేయనా'));
  });

  testWidgets('starts only after a language is picked and both agree', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [apiClientProvider.overrideWithValue(MockApiClient())],
      child: const MaterialApp(home: AskodoxFaceTalkScreen()),
    ));
    await tester.pumpAndSettle();
    final agree = find.byKey(const Key('askodoxFaceTalkAgree'));
    expect(tester.widget<FilledButton>(agree).onPressed, isNull);
    await tester.tap(find.byKey(const Key('askodoxFaceTalkLang-hi')));
    await tester.pump();
    await tester.ensureVisible(agree);
    await tester.tap(agree);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxFaceTalkMicMine')), findsOneWidget);
    expect(find.byKey(const Key('askodoxFaceTalkMicOther')), findsOneWidget);
    expect(find.byKey(const Key('askodoxFaceTalkEnd')), findsOneWidget);
  });
}
