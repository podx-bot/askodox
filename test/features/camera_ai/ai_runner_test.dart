import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/camera_ai/ai_detect.dart';
import 'package:podx/features/camera_ai/ai_frames.dart';
import 'package:podx/features/camera_ai/ai_jobs.dart';
import 'package:podx/features/camera_ai/ai_runner.dart';
import 'package:podx/features/camera_ai/ai_vision.dart';
import 'package:podx/features/camera_ai/ai_voice.dart';
import 'package:podx/features/camera_ai/camera_ai_screen.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-11: camera + AI on the phone (gate count, slow down, baby cry, fall, birth). These cover the runner
/// that joins the camera, the model and the rules, the alert voice, the night hold-back and the page's yes / no cards.
AskodoxAiThing thing(String label, double cx, double cy, double w, double h, {double score = 0.8}) =>
    AskodoxAiThing(label, score, cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2);

class _Vision extends AskodoxAiVision {
  _Vision({this.looks = const [], this.heard = const []});
  final List<List<AskodoxAiThing>> looks;
  final List<Map<int, double>> heard;
  int seen = 0, listened = 0;

  @override
  bool loaded(AskodoxAiKind kind) => true;

  @override
  Future<AskodoxAiLook?> detect(AskodoxAiSquare square, {double minScore = 0.3}) async {
    if (looks.isEmpty) return const AskodoxAiLook([], 1);
    return AskodoxAiLook(looks[seen++ % looks.length], 12);
  }

  @override
  Future<AskodoxAiHeard?> hear({List<int> labels = AskodoxAiSound.all}) async {
    if (heard.isEmpty) return null;
    return AskodoxAiHeard(heard[listened++ % heard.length], 0.2);
  }
}

final _square = AskodoxAiSquare(Uint8List(askodoxAiSide * askodoxAiSide * 3), AskodoxAiLetterbox.fit(320, 240), 4 / 3);

({AskodoxAiRunner runner, List<AskodoxAiAlert> alerts, void Function(int) at}) _runner(AskodoxAiSettings s,
    {_Vision? vision}) {
  var t = 1000000;
  final alerts = <AskodoxAiAlert>[];
  final r = AskodoxAiRunner(
      settings: s, vision: vision ?? _Vision(), frame: () async => _square, onAlert: alerts.add, clock: () => t);
  return (runner: r, alerts: alerts, at: (ms) => t = ms);
}

class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('GET', path.split('?').first, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

Object? _server(String method, String path, Object? body) => switch ('$method $path') {
      'GET /api/camera-ai/alerts' => {
          'alerts': [
            {'kind': 'baby_cry', 'at': '2026-12-11T21:05:00+05:30', 'mine': true, 'who': ''},
          ]
        },
      'GET /api/camera-ai/listeners' => {'listeners': [], 'watching': []},
      'POST /api/camera-ai/pair/start' => {'code': '482913', 'qr': 'askodox-ai:1:482913', 'expires_in': 600},
      _ => <String, Object?>{},
    };

Future<_Api> _pump(WidgetTester tester, {String? businessId, String job = ''}) async {
  tester.view.physicalSize = const Size(1080, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final api = _Api(_server);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => AskodoxCameraAiScreen(businessId: businessId, job: job)),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
  return api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a hot phone slows down, a very hot one pauses (the road watch only slows)', () {
    expect(askodoxAiBackOff(heat: 0, lowBattery: false, job: AskodoxAiJob.gate), 1);
    expect(askodoxAiBackOff(heat: 1, lowBattery: false, job: AskodoxAiJob.gate), 3);
    expect(askodoxAiBackOff(heat: 0, lowBattery: true, job: AskodoxAiJob.home), 3);
    expect(askodoxAiBackOff(heat: 2, lowBattery: false, job: AskodoxAiJob.gate), 0);
    expect(askodoxAiBackOff(heat: 2, lowBattery: false, job: AskodoxAiJob.vehicle), 4);
  });

  test('gate: cows going out across the line are counted, and the evening check says some are not back', () async {
    final looks = [
      for (var step = 0; step <= 10; step++)
        [thing('cow', 0.3, 0.1 + step * 0.08, 0.2, 0.15), thing('cow', 0.7, 0.05 + step * 0.08, 0.2, 0.15)],
    ];
    final s = _runner(const AskodoxAiSettings(job: AskodoxAiJob.gate), vision: _Vision(looks: looks));
    s.runner.setLine(const AskodoxEyesLine(0, 0.5, 1, 0.5));
    for (var i = 0; i < looks.length; i++) {
      s.at(1000000 + i * 500);
      expect(await s.runner.look(), isTrue);
    }
    expect(s.runner.out + s.runner.back, 2);
    expect(s.runner.rate.perSecond, greaterThan(0));
    expect(s.runner.checkHerd(), isTrue);
    expect(s.alerts.single.kind, 'herd_missing');
    s.runner.resetCounts();
    expect(s.runner.out + s.runner.back, 0);
    expect(s.runner.checkHerd(), isFalse);
  });

  test('vehicle: over the limit for 4 s says slow down once; a read board changes the limit', () {
    final s = _runner(const AskodoxAiSettings(job: AskodoxAiJob.vehicle, limit: 50));
    expect(s.runner.limitNow, 50);
    for (var t = 0; t <= 6000; t += 1000) {
      s.at(1000000 + t);
      s.runner.gps(62, 17.0 + t / 1e7, 78.0);
    }
    expect(s.alerts.map((a) => a.line), [AskodoxAiLine.slowDown]);
    expect(s.alerts.single.kind, isNull); // road lines stay on this phone
    for (var i = 0; i < 3; i++) {
      s.at(1010000 + i * 1500);
      s.runner.boardRead('80', 0.3);
    }
    expect(s.runner.limitNow, 80);
    expect(s.runner.limitFromBoard, isTrue);
  });

  test('home: a baby cry is said and sent; the fall question becomes an alert only when nobody answers', () async {
    const cry = {AskodoxAiSound.babyCry: 0.8};
    final s = _runner(
        const AskodoxAiSettings(job: AskodoxAiJob.home, homeSounds: {AskodoxAiHomeSound.babyCry}),
        vision: _Vision(heard: [cry]));
    for (var t = 0; t < 3000; t += 500) {
      s.at(1000000 + t);
      await s.runner.listen();
    }
    expect(s.alerts.where((a) => a.kind == 'baby_cry'), hasLength(1));

    s.alerts.clear();
    s.at(2000000);
    for (var t = 0; t <= 200; t += 20) {
      s.at(2000000 + t);
      s.runner.accel(0.1);
    }
    s.at(2000300);
    s.runner.accel(3.5);
    for (var t = 400; t <= 11000; t += 100) {
      s.at(2000000 + t);
      s.runner.accel(1.0);
    }
    expect(s.alerts.map((a) => a.line), [AskodoxAiLine.areYouOk]);
    s.at(2025000);
    s.runner.checkFall();
    expect(s.alerts, hasLength(1)); // not yet 30 s
    s.at(2045000);
    s.runner.checkFall();
    expect(s.alerts.last.kind, 'fall');

    // "I'm OK" in time: nothing goes out
    final ok = _runner(const AskodoxAiSettings(job: AskodoxAiJob.home, homeSounds: {}));
    for (var t = 0; t <= 200; t += 20) {
      ok.at(3000000 + t);
      ok.runner.accel(0.1);
    }
    ok.at(3000300);
    ok.runner.accel(3.5);
    for (var t = 400; t <= 11000; t += 100) {
      ok.at(3000000 + t);
      ok.runner.accel(1.0);
    }
    ok.runner.answeredOk();
    ok.at(3100000);
    ok.runner.checkFall();
    expect(ok.alerts.where((a) => a.kind == 'fall'), isEmpty);
  });

  test('the same line is not repeated within 3 s, and sleepy is said each time', () {
    final s = _runner(const AskodoxAiSettings(job: AskodoxAiJob.vehicle, driver: true));
    s.runner.gps(40, 17, 78);
    for (var t = 0; t <= 3000; t += 100) {
      s.at(1000000 + t);
      s.runner.face(leftOpen: 0.05, rightOpen: 0.05, headX: 0);
    }
    expect(s.alerts.where((a) => a.line == AskodoxAiLine.sleepy), isNotEmpty);
    expect(s.runner.trip.sleepyAlerts, greaterThan(0));
    // owner 2026-12-29: no GPS speed at all (no permission, no signal) must still alert on closed eyes
    final noGps = _runner(const AskodoxAiSettings(job: AskodoxAiJob.vehicle, driver: true));
    for (var t = 0; t <= 3000; t += 500) {
      noGps.at(1000000 + t);
      noGps.runner.face(leftOpen: 0.05, rightOpen: 0.05, headX: 0);
    }
    expect(noGps.runner.knownKmh, isNull);
    expect(noGps.alerts.map((a) => a.line), contains(AskodoxAiLine.sleepy));
    expect(const AskodoxAiSettings(job: AskodoxAiJob.vehicle, driver: true).detects, isFalse);
    expect(const AskodoxAiSettings(job: AskodoxAiJob.produce).detects, isFalse);
    expect(const AskodoxAiSettings(job: AskodoxAiJob.home).listens, isTrue);
  });

  test('every job has its fixed lines to fetch once at the start', () {
    for (final job in AskodoxAiJob.values) {
      final lines = askodoxAiJobLines(AskodoxAiSettings(job: job));
      if (const {AskodoxAiJob.produce, AskodoxAiJob.night, AskodoxAiJob.exercise}.contains(job)) continue; // shown, not said
      expect(lines, isNotEmpty, reason: job.name);
    }
  });

  group('voice', () {
    test('a kept clip plays after the tone; with no clip the phone voice says the line', () async {
      final said = <String>[];
      var tones = 0;
      final v = AskodoxAiVoice(
        lang: 'te',
        fetch: (text, lang) async => text.contains('112') ? null : Uint8List.fromList([1, 2, 3]),
        play: (clip, lang) async {
          said.add('clip');
          return true;
        },
        phoneVoice: (text, lang) async => said.add('phone:$text'),
        tone: () async => tones++,
      );
      await v.prefetch([AskodoxAiLine.slowDown, AskodoxAiLine.slowDown]);
      expect(v.kept([AskodoxAiLine.slowDown, AskodoxAiLine.babyCry]), 1);
      await v.say(AskodoxAiLine.slowDown);
      await v.say(AskodoxAiLine.babyCry);
      expect(tones, 2);
      expect(said.first, 'clip');
      expect(said.last, 'phone:${askodoxAiLine(AskodoxAiLine.babyCry, 'te')}');
      v.muted = true;
      await v.say(AskodoxAiLine.babyCry);
      expect(tones, 2);
    });
  });

  group('night hold-back', () {
    final bright = Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 48)..clear(img.ColorRgb8(180, 180, 180))));
    final dark = Uint8List.fromList(img.encodeJpg(img.Image(width: 64, height: 48)..clear(img.ColorRgb8(10, 10, 10))));

    test('a dog alone in good light, 3 of 3 looks, holds the alarm back', () async {
      final check = AskodoxAiNightCheck(vision: _Vision(looks: [[thing('dog', 0.5, 0.6, 0.3, 0.2)]]), gap: Duration.zero);
      expect(await check.holdBack(() async => bright), isTrue);
    });

    test('a person, the dark or a failed picture always rings', () async {
      final person =
          AskodoxAiNightCheck(vision: _Vision(looks: [[thing('dog', 0.5, 0.6, 0.3, 0.2), thing('person', 0.2, 0.5, 0.1, 0.4)]]), gap: Duration.zero);
      expect(await person.holdBack(() async => bright), isFalse);
      final night = AskodoxAiNightCheck(vision: _Vision(looks: [[thing('dog', 0.5, 0.6, 0.3, 0.2)]]), gap: Duration.zero);
      expect(await night.holdBack(() async => dark), isFalse);
      final none = AskodoxAiNightCheck(vision: _Vision(looks: [[thing('cat', 0.5, 0.6, 0.3, 0.2)]]), gap: Duration.zero);
      expect(await none.holdBack(() async => null), isFalse);
    });
  });

  group('page', () {
    test('the chat\'s words put that job first; the shop also has the night guard', () {
      expect(askodoxCameraAiOrder(askodoxCameraAiJobs(shop: false), 'బండి స్పీడ్').first, AskodoxAiJob.vehicle);
      expect(askodoxCameraAiOrder(askodoxCameraAiJobs(shop: false), 'vehicle').first, AskodoxAiJob.vehicle);
      expect(askodoxCameraAiOrder(askodoxCameraAiJobs(shop: false), 'గేదెలు లెక్క').first, AskodoxAiJob.gate);
      expect(askodoxCameraAiJobs(shop: false), isNot(contains(AskodoxAiJob.night)));
      expect(askodoxCameraAiJobs(shop: true), contains(AskodoxAiJob.night));
      for (final k in ['baby_cry', 'fall', 'scream', 'smoke_alarm', 'glass', 'herd_missing', 'birth']) {
        expect(askodoxCameraAiKindName(k).$1, isNot(k));
      }
    });

    testWidgets('pick a job with yes, answer its cards, and see the aid line and past alerts', (tester) async {
      final api = await _pump(tester);
      expect(find.byKey(const Key('askodoxCameraAiJob-night')), findsNothing);
      expect(find.byKey(const Key('askodoxCameraAiAlertRow')), findsOneWidget);
      expect(find.text('The baby is crying'), findsOneWidget);
      expect(api.calls.containsKey('GET /api/camera-ai/listeners'), isTrue);

      await tester.tap(find.byKey(const Key('askodoxCameraAiJob-vehicle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxCameraAiAid')), findsOneWidget);
      // one question that names the person's own limit; its yes is the yes to the limit too
      final start = find.byKey(const Key('askodoxCameraAiStart'));
      expect(find.text('Bike, limit 60 km/h. Start?'), findsOneWidget);
      expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
      expect(find.byKey(const Key('askodoxCameraAiLimitYes')), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxCameraAiEdit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lower'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxCameraAiLimitYes')));
      await tester.pumpAndSettle();
      expect(find.text('Bike, limit 50 km/h. Start?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('askodoxCameraAiNo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxCameraAiJob-home')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxCameraAiAid')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxCameraAiPairOpen')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxCameraAiPair')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxCameraAiCode')), findsOneWidget);
      expect(find.text('482913'), findsOneWidget);
    });

    testWidgets('how to place the phone can be taken away; the choices, the estimate and the other phone\'s alerts stay right',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      AskodoxTeachBook.instance.reset();
      await _pump(tester);
      Future<void> pick(String job) async {
        await tester.tap(find.byKey(Key('askodoxCameraAiJob-$job')));
        await tester.pumpAndSettle();
      }

      await pick('produce');
      expect(find.text('Show the pile from above.'), findsOneWidget);
      expect(find.text('Understood?'), findsOneWidget);
      // counting a pile sends no alerts: nothing about another phone here
      expect(find.byKey(const Key('askodoxCameraAiJoinCode')), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxTeachAway-camera-ai')));
      await tester.pumpAndSettle();
      expect(find.text('Show the pile from above.'), findsNothing);
      expect(find.textContaining('This is a rough count by colour'), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxCameraAiNo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('askodoxCameraAiJoinOpen')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('askodoxCameraAiJoinCode')), findsOneWidget);
      await pick('gate');
      expect(find.textContaining('Point the phone at the gate'), findsNothing);
      expect(find.byKey(const Key('askodoxCameraAiPairOpen')), findsOneWidget);
    });

    testWidgets('every job: a small phone with big letters, one question, yes / change / no, nothing cut', (tester) async {
      await _pump(tester, businessId: 'b1');
      tester.view.physicalSize = const Size(320, 1400);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      for (final job in askodoxCameraAiJobs(shop: true)) {
        await tester.ensureVisible(find.byKey(Key('askodoxCameraAiJob-${job.name}')));
        await tester.tap(find.byKey(Key('askodoxCameraAiJob-${job.name}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('askodoxCameraAiQuestion')), findsOneWidget, reason: job.name);
        expect(find.byKey(const Key('askodoxCameraAiStart')), findsOneWidget, reason: job.name);
        final edit = find.byKey(const Key('askodoxCameraAiEdit'));
        if (edit.evaluate().isNotEmpty) {
          await tester.ensureVisible(edit);
          await tester.tap(edit);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull, reason: job.name);
        await tester.ensureVisible(find.byKey(const Key('askodoxCameraAiNo')));
        await tester.tap(find.byKey(const Key('askodoxCameraAiNo')));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('the shop page offers the night guard, and the chat hint comes first', (tester) async {
      await _pump(tester, businessId: 'b1', job: 'gate');
      expect(find.byKey(const Key('askodoxCameraAiJob-night')), findsOneWidget);
      final gateY = tester.getTopLeft(find.byKey(const Key('askodoxCameraAiJob-gate'))).dy;
      final produceY = tester.getTopLeft(find.byKey(const Key('askodoxCameraAiJob-produce'))).dy;
      expect(gateY, lessThan(produceY));
    });
  });
}
