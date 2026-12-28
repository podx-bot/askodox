import 'package:podx/features/guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import 'package:podx/features/shopkeeper_talk/hear_all.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the voice says the short words of the server, an older server all of them', () {
    expect(askodoxAloud({'aloud': 'చిన్న మాట'}, 'చిన్న మాట. ఇంకా చాలా.'), 'చిన్న మాట');
    expect(askodoxAloud({}, 'అన్నీ'), 'అన్నీ');
    expect(askodoxAloud({'aloud': 'x'}, ''), '');
  });

  testWidgets('a long answer can be heard whole, a short one has no button', (tester) async {
    final said = <String>[];
    Widget page(String text) => ProviderScope(
          overrides: [askodoxAnswerSpeakerProvider.overrideWithValue((t, l) async => said.add(t))],
          child: MaterialApp(home: Scaffold(body: AskodoxHearAll(text: text))),
        );
    await tester.pumpWidget(page('short'));
    expect(find.byKey(const Key('askodoxTalkHearAll')), findsNothing);
    final long = 'word ' * 40;
    await tester.pumpWidget(page(long));
    await tester.tap(find.byKey(const Key('askodoxTalkHearAll')));
    expect(said, [long]);
  });
}
