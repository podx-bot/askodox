import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import 'package:podx/shared/widgets/lesson_story.dart';
import 'package:podx/shared/widgets/rich_reply.dart';

/// Owner 2026-12-01: an explainer like a video, but drawn pictures + voice (no video cost).
void main() {
  storyFirstTests();
  const reply = 'Goods travel like this:\n'
      '@@ 🏭 | Factory & packing | బియ్యం, మసాలాలు ఫ్యాక్టరీల్లో ప్యాక్ అవుతాయి.\n'
      '@@ 🚚 | Road | Trucks take containers to the port.\n'
      '@@ 🚢 | Sea | The ship sails to the USA.';

  test('story lines become ONE story block; speech reads only the sentences', () {
    final stories = askodoxParseReply(reply).whereType<AskodoxStory>().toList();
    expect(stories, hasLength(1));
    expect(stories.single.slides.map((s) => s.title), ['Factory & packing', 'Road', 'Sea']);
    expect(stories.single.slides.first.picture, '🏭');
    final plain = askodoxPlainReply(reply);
    expect(plain, contains('Trucks take containers to the port.'));
    expect(plain, isNot(contains('@@')));
    expect(plain, isNot(contains('|')));
    expect(askodoxStorySlideOf('@@ only one part'), isNull);
    expect(askodoxStoryVoiceLanguage('బియ్యం'), 'te');
    expect(askodoxStoryVoiceLanguage('Road'), 'en');
  });

  testWidgets('Play speaks each slide and moves on by itself', (tester) async {
    final spoken = <String>[];
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxGuideSpeakerProvider.overrideWithValue((text, language) async => spoken.add(text))],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: AskodoxRichReply(reply, style: TextStyle(fontSize: 14)))),
      ),
    ));
    expect(find.byKey(const Key('askodoxLessonStory')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxLessonStoryPlay')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('askodoxLessonStoryPlay')));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    expect(spoken, hasLength(3));
    expect(spoken.last, 'The ship sails to the USA.');
    expect(tester.takeException(), isNull);
  });

  test('explainer pictures are kept by caption, links only, bounded', () {
    askodoxRememberStoryPictures([
      {'caption': 'Gearbox makes it strong.', 'url': 'https://api.example.com/api/in-app/files/png/abc'},
      {'caption': 'Bad link', 'url': 'javascript:alert(1)'},
      'not a map',
    ]);
    expect(askodoxStoryPictureFor('Gearbox makes it strong.'), 'https://api.example.com/api/in-app/files/png/abc');
    expect(askodoxStoryPictureFor('Bad link'), isNull);
    askodoxRememberStoryPictures([
      for (var i = 0; i < 250; i++) {'caption': 'c$i', 'url': 'https://x.com/$i'},
    ]);
    expect(askodoxStoryPictureFor('c249'), 'https://x.com/249');
    expect(askodoxStoryPictureFor('c0'), isNull);
    askodoxRememberStoryPictures(null);
  });
}

void storyFirstTests() {
  testWidgets('a story answer shows the slides first; the rest waits behind "full explanation" (owner 2026-12-04)',
      (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const reply = 'Pressure cookers cook fast because of the steam inside.\n'
        '@@ 🔥 | Heat | The flame boils the water.\n'
        '@@ 💨 | Steam | Steam pushes the whistle up.\n'
        '[▶ Watch it as a video](https://api.example.com/api/in-app/explain/abc/video)';
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxGuideSpeakerProvider.overrideWithValue((text, language) async {})],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: AskodoxRichReply(reply, style: TextStyle(fontSize: 14)))),
      ),
    ));
    String shown() => tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
        .join('\n');
    expect(find.byKey(const Key('askodoxLessonStory')), findsOneWidget);
    expect(shown(), isNot(contains('cook fast')));
    expect(shown(), contains('Watch it as a video'), reason: 'a video the person asked for stays in sight');
    await tester.tap(find.byKey(const Key('askodoxStoryFullText')));
    await tester.pump();
    expect(shown(), contains('cook fast'));
    expect(tester.takeException(), isNull);
  });
}
