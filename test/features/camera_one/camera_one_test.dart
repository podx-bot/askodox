import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/agents/agent_pages.dart';
import 'package:podx/features/camera_eyes/eyes_clips.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_plan.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_live/live_look.dart';
import 'package:podx/features/camera_live/live_panel.dart' show askodoxLiveConsentLine;
import 'package:podx/features/camera_one/camera_one_logic.dart';
import 'package:podx/features/camera_one/camera_one_screen.dart';
import 'package:podx/features/guide/eye_bar.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One camera page (owner 2026-12-25): look and report -> this camera must do this -> the moments. Made-up shop data.
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _counter = {'key': 'counter_wait', 'te': 'కౌంటర్ దగ్గర వేచి ఉన్నారు', 'en': 'People waiting at the counter', 'way': 'people', 'place': 'counter', 'runs': 'eyes', 'mark': 'boxes'};
const _door = {'key': 'gate_count', 'te': 'గేట్ లెక్క', 'en': 'People in and out', 'way': 'line', 'place': 'door', 'runs': 'eyes', 'mark': 'line'};
const _boxes = {'key': 'count_boxes', 'te': 'బాక్సుల లెక్క', 'en': 'Boxes counted', 'way': 'count', 'place': 'photo', 'runs': 'hand', 'ready': 'part'};

class _Repo extends AskodoxPosRepository {
  _Repo({this.staff = false, this.trial = const {'state': 'none'}, this.say = const {}}) : super(const _NoApi(), authToken: 't');
  final bool staff;
  final AskodoxJson trial, say;
  final said = <String>[];

  @override
  Future<AskodoxJson> eyesPlan(String id) async {
    if (staff) throw const AskodoxPosException('permission', '', 'permission');
    return {
      'plan_options': [_counter, _door],
      'tasks': [_counter, _boxes, {'key': 'progress_photo', 'en': 'Progress', 'runs': 'hand', 'ready': 'no'}],
    };
  }

  @override
  Future<AskodoxJson> cameraTrial(String id) async => trial;

  @override
  Future<AskodoxJson> eyesSay(String id, String words) async {
    said.add(words);
    return say;
  }

  @override
  Future<AskodoxJson> business(String id) async => {'id': id, 'tools': ['camerajobs']};
  @override
  Future<AskodoxJson> hub(String id) async => const {};
}

Future<String Function()> _pump(WidgetTester tester, _Repo repo) async {
  tester.view.physicalSize = const Size(1080, 6600);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  var opened = '';
  final router = GoRouter(initialLocation: '/pos/b1/camera', routes: [
    GoRoute(path: '/pos/:id/camera', builder: (_, s) => AskodoxCameraOneScreen(businessId: s.pathParameters['id']!)),
    GoRoute(
        path: '/pos/:id/:page',
        builder: (_, s) {
          opened = s.uri.toString();
          return const Scaffold(body: Text('page'));
        }),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)], child: MaterialApp.router(routerConfig: router)));
  await tester.pumpAndSettle();
  return () => opened;
}

Finder _key(String k) => find.byKey(ValueKey(k));

/// "CCTV, an old phone, the report": the camera that stays in the shop.
Future<void> _unfold(WidgetTester tester) async {
  await tester.tap(_key('askodoxCameraFold'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxTeachBook.instance.reset();
  });

  test('the shop side has ONE camera page, and its agent opens it at once', () {
    final pages = [for (final s in askodoxAgentSections('camera', seller: true)) ...s.pages];
    expect(pages, ['s.camera']);
    expect(askodoxOnePageAgents, contains('s.camera'));
  });

  testWidgets('one card on top: his tap under the sentence is the yes, and this phone\'s camera opens', (tester) async {
    final opened = await _pump(tester, _Repo());
    expect(find.text(askodoxLiveConsentLine(false)), findsOneWidget);
    expect(_key('askodoxCameraStep1'), findsNothing, reason: 'nothing else to understand first');
    await tester.tap(_key('askodoxCameraLookVideo'));
    await tester.pumpAndSettle();
    expect(opened(), '/pos/b1/unload-live?look=1');
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), 'yes');
  });

  testWidgets('the explaining lines ask once and go away; where the pictures go stays', (tester) async {
    await _pump(tester, _Repo());
    await _unfold(tester);
    expect(find.text('Understood?'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxTeachAway-camera-one')));
    await tester.tap(find.byKey(const Key('askodoxTeachAway-camera-one')));
    await tester.pumpAndSettle();
    expect(find.textContaining('I tell you what I see'), findsNothing);
    expect(find.textContaining('Say it in your own words on the mic'), findsNothing);
    expect(_key('askodoxCameraMoments'), findsNothing, reason: 'that card held only its explaining line');
    expect(find.text(askodoxLiveConsentLine(false)), findsOneWidget);
    expect(_key('askodoxCameraStep2'), findsOneWidget);
  });

  testWidgets('only the camera, no pictures: kept as his no; what it caught stands under the card', (tester) async {
    SharedPreferences.setMockInitialValues({
      askodoxLiveMomentsPrefs: jsonEncode({
        'b1': [for (var i = 0; i < 8; i++) AskodoxLiveMoment(DateTime.now(), 'x$i', 'A customer came $i').toJson()],
        'b2': [AskodoxLiveMoment(DateTime.now(), 'y', 'Another shop').toJson()],
      })
    });
    final opened = await _pump(tester, _Repo());
    expect(find.textContaining('A customer came'), findsNWidgets(6));
    expect(find.textContaining('Another shop'), findsNothing);
    await tester.tap(_key('askodoxCameraCaughtMore'));
    await tester.pumpAndSettle();
    expect(find.textContaining('A customer came'), findsNWidgets(8));
    await tester.tap(_key('askodoxCameraNoAi'));
    await tester.pumpAndSettle();
    expect(opened(), '/pos/b1/unload-live?look=1');
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), 'no');
  });

  testWidgets('his words on the bar open the camera with them', (tester) async {
    final repo = _Repo();
    final opened = await _pump(tester, repo);
    expect(await AskodoxEyeBarWords.askerFor('/pos/:id/camera')!('tell me when the box opens'), '');
    await tester.pumpAndSettle();
    expect(opened(), '/pos/b1/unload-live?look=1&say=tell+me+when+the+box+opens');
    expect(repo.said, isEmpty);
    expect((await SharedPreferences.getInstance()).getString(askodoxLiveAiPrefs), isNull, reason: 'words are no yes for pictures');
  });

  testWidgets('a report waits, or he came for a job: the shop\'s cameras are open by themselves', (tester) async {
    await _pump(tester, _Repo(trial: const {'state': 'report'}));
    expect(_key('askodoxCameraStep1'), findsOneWidget);
    await _unfold(tester);
    expect(_key('askodoxCameraStep1'), findsNothing);
  });

  testWidgets('step 1 starts the look; not needed folds it and step 2 stays', (tester) async {
    final opened = await _pump(tester, _Repo());
    await _unfold(tester);
    expect(tester.takeException(), isNull);
    expect(_key('askodoxCameraStep1'), findsOneWidget);
    expect(_key('askodoxCameraStep2'), findsOneWidget);
    await tester.tap(_key('askodoxCameraLookNo'));
    await tester.pumpAndSettle();
    expect(_key('askodoxCameraStep1'), findsNothing);
    expect(_key('askodoxCameraStep2'), findsOneWidget);
    await tester.tap(_key('askodoxCameraLookAgain'));
    await tester.pumpAndSettle();
    await tester.tap(_key('askodoxCameraLookStart'));
    await tester.pumpAndSettle();
    expect(opened(), '/pos/b1/camera-trial');
  });

  testWidgets('the look tells the day, then that the report is ready', (tester) async {
    await _pump(tester, _Repo(trial: const {'state': 'watching', 'day_n': 2, 'days': 3}));
    expect(find.text('Watching: day 2 of 3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _Repo(trial: const {'state': 'report'}));
    expect(find.text('See the report'), findsOneWidget);
  });

  testWidgets('his words -> one job -> yes -> which camera -> the setup with that job', (tester) async {
    final repo = _Repo(say: const {'read': true, 'task': _counter, 'near': [_door], 'question': false});
    final opened = await _pump(tester, repo);
    await _unfold(tester);
    final answer = AskodoxEyeBarWords.askerFor('/pos/:id/camera')!('tell me when people wait');
    await tester.pumpAndSettle();
    expect(await answer, contains('People waiting at the counter'));
    expect(repo.said, ['tell me when people wait']);
    // Change = the near jobs, not a dead button
    await tester.tap(_key('askodoxCameraJobAsk-edit'));
    await tester.pumpAndSettle();
    expect(_key('askodoxCameraJob-gate_count'), findsOneWidget);
    await tester.tap(_key('askodoxCameraJob-gate_count'));
    await tester.pumpAndSettle();
    await tester.tap(_key('askodoxCameraJobAsk-yes'));
    await tester.pumpAndSettle();
    for (final f in AskodoxCameraFrom.values) {
      expect(_key('askodoxCameraFrom-${f.name}'), findsOneWidget);
    }
    await tester.tap(_key('askodoxCameraFrom-dvr'));
    await tester.pumpAndSettle();
    expect(opened(), '/pos/b1/camera-eyes?on=dvr&job=gate_count');
  });

  testWidgets('nothing fits is said plainly; a question goes on to the page help', (tester) async {
    await _pump(tester, _Repo(say: const {'read': true, 'task': null, 'near': [_door], 'question': false}));
    await _unfold(tester);
    final a = AskodoxEyeBarWords.askerFor('/pos/:id/camera')!('tell me who came');
    await tester.pumpAndSettle();
    expect(await a, contains('cannot do that'));
    expect(_key('askodoxCameraJobAsk'), findsNothing);
    expect(_key('askodoxCameraJob-gate_count'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(AskodoxEyeBarWords.askerFor('/pos/:id/camera'), isNull, reason: 'the page is gone');

    await _pump(tester, _Repo(say: const {'read': true, 'task': null, 'near': [], 'question': true}));
    await _unfold(tester);
    final q = AskodoxEyeBarWords.askerFor('/pos/:id/camera')!('what is this page');
    await tester.pumpAndSettle();
    expect(await q, isNull);
  });

  testWidgets('a photo job needs no camera: yes opens the photo page', (tester) async {
    final opened = await _pump(tester, _Repo());
    await _unfold(tester);
    await tester.tap(_key('askodoxCameraJob-count_boxes'));
    await tester.pumpAndSettle();
    await tester.tap(_key('askodoxCameraJobAsk-yes'));
    await tester.pumpAndSettle();
    expect(opened(), '/pos/b1/camera-work');
  });

  testWidgets('a worker sees only the camera work the owner ticked, no setup', (tester) async {
    final opened = await _pump(tester, _Repo(staff: true));
    expect(_key('askodoxCameraStep1'), findsNothing);
    expect(_key('askodoxCameraPhoto'), findsNothing);
    await tester.tap(_key('askodoxCameraMyJobs'));
    await tester.pumpAndSettle();
    expect(opened(), '/pos/b1/camera-jobs');
  });

  testWidgets('moments are a grid of small squares; a tap opens that one', (tester) async {
    final now = DateTime.now();
    final clips = [for (var i = 0; i < 4; i++) AskodoxEyesClip(cam: 0, start: now.subtract(Duration(minutes: i)), en: 'Goods came $i')];
    AskodoxEyesClip? got;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AskodoxMomentGrid(
                clips: clips, names: const {}, te: false, picture: (_) async => null, onOpen: (c) => got = c))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final a = tester.getTopLeft(find.text('Goods came 0')), b = tester.getTopLeft(find.text('Goods came 1'));
    expect(a.dy, b.dy, reason: 'side by side');
    await tester.tap(find.text('Goods came 2'));
    expect(got, same(clips[2]));
  });

  test('only moments the AI saw as his work are his work; nobody looked is never one', () {
    AskodoxEyesClip c(String job) => AskodoxEyesClip(cam: 0, start: DateTime(2026, 12, 25, 9), job: job);
    expect(askodoxMomentsAsked([c(''), c('yes'), c('no')]).map((e) => e.job), ['yes']);
    expect(AskodoxEyesClip.fromJson(c('yes').toJson())!.job, 'yes');
    expect(AskodoxEyesClip.fromJson(c('').toJson())!.job, '');
  });

  test('the camera keeps the job it was given; another place forgets it', () {
    const line = AskodoxEyesLine(.1, .5, .9, .5);
    final options = askodoxEyesPlanOptions(const [_counter, _door]);
    final cams = askodoxEyesPlanCams([
      AskodoxEyesPlanRow(no: 1, asked: true, on: true, task: options[1], line: line),
      AskodoxEyesPlanRow(no: 2, asked: true, on: true, task: options[1]),
    ], places: const ['door'], night: false, random: math.Random(1));
    expect([for (final c in cams) c.task], ['gate_count', '']);
    final kept = AskodoxEyesCam.fromJson(cams.first.toJson())!;
    expect(kept.task, 'gate_count');
    expect(kept.copyWith(night: true).task, 'gate_count');
    expect(kept.copyWith(place: 'counter').task, '');
  });

  test('a moment shows the picture just after the first movement, and a plain time', () {
    final t = DateTime(2026, 12, 25, 16, 5);
    final c = AskodoxEyesClip(cam: 0, start: t);
    final frames = [for (final s in [-10, 0, 3, 9]) (t.add(Duration(seconds: s)), s)];
    expect(askodoxMomentPicture(frames, c), 3);
    expect(askodoxMomentPicture(frames.take(2).toList(), c), 0);
    expect(askodoxMomentPicture(const <(DateTime, int)>[], c), isNull);
    expect(askodoxMomentTime(t, t), '4:05');
    expect(askodoxMomentTime(t, t.add(const Duration(days: 1))), '25/12 4:05');
  });

  group('the said job on the plan card', () {
    final options = askodoxEyesPlanOptions(const [_counter, _door]);
    const line = AskodoxEyesLine(.1, .5, .9, .5);

    test('one camera gets it; a missing line keeps it off until drawn', () {
      final out = askodoxEyesPlanWant(const [AskodoxEyesPlanRow(no: 0, asked: true)], options, 'gate_count', null);
      expect(out.single.task?.key, 'gate_count');
      expect(out.single.ready, isFalse);
      expect(out.single.unsure, isTrue);
      expect(askodoxEyesPlanWant(const [AskodoxEyesPlanRow(no: 0, asked: true, line: line)], options, 'gate_count', null).single.ready, isTrue);
    });

    test('many cameras: only the one that fits; none fits = nothing changed', () {
      final rows = [
        AskodoxEyesPlanRow(no: 1, asked: true, task: options[0]),
        AskodoxEyesPlanRow(no: 2, asked: true, task: options[1], line: line),
      ];
      final out = askodoxEyesPlanWant(rows, options, 'gate_count', null);
      expect([for (final r in out) r.ready], [false, true]);
      expect(askodoxEyesPlanWant([rows.first, const AskodoxEyesPlanRow(no: 3)], options, 'gate_count', null).last.task, isNull);
    });

    test('a private room or an unknown job never', () {
      const private = [AskodoxEyesPlanRow(no: 0, asked: true, private: true)];
      expect(askodoxEyesPlanWant(private, options, 'gate_count', null).single.task, isNull);
      expect(askodoxEyesPlanWant(const [AskodoxEyesPlanRow(no: 0)], options, 'x', null).single.task, isNull);
    });
  });

  test('every job leads to a page', () {
    AskodoxCameraJob j(String runs) => AskodoxCameraJob(key: 'k', te: 'k', en: 'k', runs: runs);
    expect(askodoxCameraJobRoute('b', j('eyes'), AskodoxCameraFrom.oldPhone), '/pos/b/camera-eyes?on=oldPhone&job=k');
    expect(askodoxCameraJobRoute('b', j('rack')), '/pos/b/cameras');
    expect(askodoxCameraJobRoute('b', j('ai_page')), '/pos/b/camera-ai');
    expect(askodoxCameraJobRoute('b', j('hand')), '/pos/b/camera-work');
  });
}
