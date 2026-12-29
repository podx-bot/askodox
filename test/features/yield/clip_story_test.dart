import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/yield/clip_story.dart';
import 'package:podx/features/yield/clip_watch.dart';
import 'package:podx/features/yield/unload_live.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-25: his video of a chicken stall was called "work going on (kitchen, repair, farm…)".
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo(this.answer) : super(const _NoApi(), authToken: 't');
  final AskodoxJson answer;
  final asked = <List<(int, String)>>[];
  final told = <Object?>[];

  @override
  Future<AskodoxJson> eyesLiveOrder(String id, Map<String, Object?> body) async {
    told.add(body['words']);
    return const {'read': false};
  }

  @override
  Future<AskodoxJson> eyesClipLook(String id, List<(int, String)> stills, int seconds) async {
    asked.add(stills);
    return answer;
  }
}

const AskodoxJson _story = {
  'read': true,
  'place': {'te': 'చికెన్, మటన్ షాప్', 'en': 'Chicken and mutton stall'},
  'story': {'te': 'మాంసం కోశారు.', 'en': 'Meat was cut and a customer waited.'},
  'moments': [
    {'n': 1, 'at': 0, 'te': 'కోస్తున్నారు', 'en': 'Meat being cut'},
    {'n': 3, 'at': 4, 'te': 'చేతులు కలిశాయి', 'en': 'Hands met at the money box'},
  ],
  'unclear': {'te': '', 'en': 'Money was not clear'},
  'kind': 'counter',
  'jobs': [
    {'key': 'counter_wait', 'te': 'కౌంటర్', 'en': 'People waiting at the counter', 'runs': 'eyes'}
  ],
};

final _record = AskodoxClipRecord(
    clip: 'askodox-clip-1.mp4',
    at: DateTime(2026, 12, 25, 12, 17),
    seconds: 6,
    movingSeconds: 6,
    peopleMost: 0,
    ins: 0,
    outs: 0,
    lineFound: false,
    events: const []);

Future<List<String>> _pump(WidgetTester tester, _Repo repo, {bool safe = true}) async {
  tester.view.physicalSize = const Size(400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AskodoxClipPictures.base = () async => throw const FileSystemException('no folder in a test');
  AskodoxUnloadLiveScreen.debugRecord = _record;
  AskodoxUnloadLiveScreen.debugStills = [
    for (final s in [0, 2, 4])
      (s, <int>[1, 2, 3])
  ];
  addTearDown(() {
    AskodoxUnloadLiveScreen.debugRecord = null;
    AskodoxUnloadLiveScreen.debugStills = null;
  });
  final spoken = <String>[];
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(repo),
      askodoxClipSafeProvider.overrideWithValue((jpeg) async => safe ? jpeg : null),
      askodoxGuideSpeakerProvider.overrideWithValue((text, lang) async => spoken.add(text)),
      askodoxAnswerSpeakerProvider.overrideWithValue((text, lang) async => spoken.add(text)),
    ],
    child: MaterialApp.router(
      routerConfig: GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => const AskodoxUnloadLiveScreen(businessId: 'b1', look: true)),
      ]),
    ),
  ));
  await tester.pumpAndSettle();
  return spoken;
}

void main() {
  test('stills cover a long video with the same memory; the first and the last always go', () {
    final s = AskodoxClipStills(gap: 1, most: 8);
    for (var sec = 0; sec < 100; sec++) {
      if (!s.due(sec.toDouble())) continue;
      s.asked(sec.toDouble());
      s.add(sec.toDouble(), [sec]);
    }
    expect(s.kept.length, lessThan(8));
    expect(s.kept.first.$1, 0);
    expect(s.kept.last.$1, greaterThan(70));
    final many = AskodoxClipStills(most: 1000)..kept.addAll([for (var i = 0; i < 48; i++) (i, [i])]);
    final picked = many.pick();
    expect(picked.length, askodoxClipStillsMost);
    expect((picked.first.$1, picked.last.$1), (0, 47));
    expect({for (final p in picked) p.$1}.length, askodoxClipStillsMost);
  });

  test('the story is kept with the video; nothing said is no story', () {
    final kept = AskodoxClipRecord.from(_record.withStory(AskodoxClipStory.from(_story)!).toJson())!;
    expect(kept.story!.moments.last.at, 4);
    expect(kept.story!.jobs.single.key, 'counter_wait');
    expect(kept.lines(true).first, 'చికెన్, మటన్ షాప్');
    expect(kept.story!.say(true), contains('ఏం గమనించాలి'));
    expect(AskodoxClipStory.from(const {'read': false}), isNull);
    expect(AskodoxClipStory.from(null), isNull);
  });

  testWidgets('nothing is sent before his tap; then the place, the moments, and what to watch here', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Repo(_story);
    final spoken = await _pump(tester, repo);
    expect(repo.asked, isEmpty);
    expect(find.byKey(const Key('askodoxClipKind')), findsNothing, reason: 'one question at a time');
    expect(find.textContaining('3 pictures from it, faces blurred'), findsOneWidget, reason: 'what goes, under the button');
    await tester.tap(find.byKey(const ValueKey('askodoxClipLookAsk')));
    await tester.pumpAndSettle();
    expect([for (final s in repo.asked.single) s.$1], [0, 2, 4]);
    expect(find.text('Chicken and mutton stall'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxClipMoment-4')), findsOneWidget);
    expect(find.text('Hands met at the money box'), findsOneWidget);
    expect(find.byKey(const Key('askodoxClipKind')), findsNothing);
    expect(spoken.last, contains('What should the camera watch here?'));
    final prefs = await SharedPreferences.getInstance();
    expect(askodoxClipList(prefs.getString(askodoxClipPrefs('b1'))).single.story!.moments.length, 2);
    await tester.tap(find.byKey(const ValueKey('askodoxClipJob-counter_wait')));
    await tester.pumpAndSettle();
    // the work is given to the camera on this page, after the yes for its pictures
    expect(repo.told, isEmpty);
    expect(find.byKey(const Key('askodoxLiveConsent')), findsNothing, reason: 'no camera in this test: nothing to allow');
    expect(tester.takeException(), isNull);
  });

  testWidgets('no blurring, no sending; and never a general word', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Repo(_story);
    await _pump(tester, repo, safe: false);
    expect(find.byKey(const Key('askodoxClipKind')), findsNothing, reason: 'nothing is asked by itself after a video');
    await tester.tap(find.byKey(const ValueKey('askodoxClipLookAsk')));
    await tester.pumpAndSettle();
    expect(repo.asked, isEmpty);
    expect(find.byKey(const Key('askodoxClipLookNote')), findsOneWidget);
    expect(find.textContaining('I only saw movement'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxClipKind-counter')), findsOneWidget, reason: 'he can still say what the video is');
    expect(tester.takeException(), isNull);
  });
}
