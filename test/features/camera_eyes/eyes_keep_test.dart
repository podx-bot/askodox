import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_dual.dart';
import 'package:podx/features/camera_eyes/eyes_keep.dart';
import 'package:podx/features/camera_eyes/eyes_source.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Camera phone (owner 2026-12-11): "pick the camera you want (back / front / both); recording goes on with the
// screen dark or the phone locked; the picture need not show (saves battery); at night the flash light comes on and
// it records". Design: docs/designs/camera-phone-keep/design_draft.md.

class _FakeCam extends AskodoxEyesPhoneCamera {
  _FakeCam(bool front, this.log) : super(front: front);
  final List<String> log;

  @override
  Future<bool> start() async {
    log.add('plugin ${front ? 'front' : 'back'}');
    return true;
  }

  @override
  Future<void> stop() async => log.add('plugin close ${front ? 'front' : 'back'}');
}

const _support = {
  'sdk': 33,
  'cameras': [
    {'id': '0', 'back': true, 'front': false, 'flash': true},
    {'id': '1', 'back': false, 'front': true, 'flash': false},
  ],
  'pairs': [],
  'single': true,
  'torch': true,
  'keep': true,
  'light': false,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('what this app can do', () {
    test('flash, one side, light sensor and screen-off are read from the native part, never guessed', () {
      final s = AskodoxEyesDualSupport.parse(_support);
      expect(s.single && s.torch && s.keep, isTrue);
      expect(s.lightSensor, isFalse);
      expect(s.flashFor('0'), isTrue);
      expect(s.flashFor('1'), isFalse, reason: 'the front lens has no flash');
      expect(s.flashFor(null), isFalse);
      // an older app (no new keys): today's behaviour, no light row, no screen-off
      final old = AskodoxEyesDualSupport.parse({..._support}..removeWhere((k, _) => ['single', 'torch', 'keep'].contains(k)));
      expect(old.single || old.torch || old.keep, isFalse);
      expect(old.flashFor('0'), isFalse);
    });

    test('the person picks which cameras; ASKODOX picks how', () {
      AskodoxEyesDualMode m({bool back = true, bool front = true, Map<String, Object?> h = const {}}) =>
          askodoxEyesDualMode(
              useBack: back,
              useFront: front,
              together: true,
              health: h,
              current: AskodoxEyesDualMode.together,
              inMode: Duration.zero);
      expect(m(front: false), AskodoxEyesDualMode.backChosen);
      expect(m(back: false), AskodoxEyesDualMode.frontOnly);
      expect(m(), AskodoxEyesDualMode.together);
      // hot with one camera chosen: still that camera (there is nothing to step down to)
      expect(m(front: false, h: {'thermalStatus': 4}), AskodoxEyesDualMode.backChosen);
      expect(m(back: false, h: {'thermalStatus': 4}), AskodoxEyesDualMode.frontOnly);
      expect(askodoxEyesSideOf(back: true, front: false), 'back');
      expect(askodoxEyesSideOf(back: false, front: true), 'front');
      expect(askodoxEyesSideOf(back: true, front: true), 'both');
      expect(askodoxEyesSideOf(back: false, front: false), isNull);
    });
  });

  group('screen off', () {
    test('with the keep service the screen may go dark; without it the screen stays on (dimmed)', () {
      final on = askodoxEyesKeepPlan(true), off = askodoxEyesKeepPlan(false);
      expect(on.keepScreenOn, isFalse);
      expect(on.screenOffOk, isTrue);
      expect(off.keepScreenOn, isTrue);
      expect(on.dim && off.dim, isTrue);
    });

    test('the service is asked twice: running in front -> on; Android refused -> off and stopped', () async {
      const ch = MethodChannel('askodox.test/keep');
      final calls = <String>[];
      var answers = ['started', 'on', 'on', 'started'];
      messenger.setMockMethodCallHandler(ch, (call) async {
        final a = call.arguments as Map;
        calls.add('${a['on']}');
        return a['on'] == true ? answers.removeAt(0) : 'off';
      });
      final keep = AskodoxEyesKeep(channel: ch, wait: Duration.zero);
      expect(await keep.start(true), isTrue);
      await keep.renew(true);
      expect(keep.on, isTrue);
      // the service stopped (30 quiet minutes, Android): the page notices on the next renewal
      await keep.renew(true);
      expect(keep.on, isFalse);
      expect(calls.last, 'false', reason: 'a half-started service is stopped');
      answers = ['started', 'started'];
      expect(await keep.start(false), isFalse);
      messenger.setMockMethodCallHandler(ch, null);
    });

    test('an app without the native part: not running, nothing breaks', () async {
      const ch = MethodChannel('askodox.test/keep-none');
      final keep = AskodoxEyesKeep(channel: ch, wait: Duration.zero);
      expect(await keep.start(true), isFalse);
      await keep.stop();
    });

    test('preview and light are this phone\'s own settings (default: picture shown, light auto)', () {
      expect(AskodoxEyesLocal.from(const {}).preview, isTrue);
      expect(AskodoxEyesLocal.from(const {}).light, 'auto');
      final l = AskodoxEyesLocal.from({'preview': false, 'light': 'off', 'back': {'id': '0'}});
      expect(l.preview, isFalse);
      expect(l.light, 'off');
      expect(AskodoxEyesLocal.from(l.toJson()).toJson(), l.toJson());
    });

    test('battery card: shown only while Android limits ASKODOX; no = 7 days; stop = never on this phone', () {
      final now = DateTime(2026, 12, 11, 10);
      expect(const AskodoxEyesBatteryAsk().show(unrestricted: false, now: now), isTrue);
      expect(const AskodoxEyesBatteryAsk().show(unrestricted: true, now: now), isFalse);
      expect(const AskodoxEyesBatteryAsk().show(unrestricted: null, now: now), isFalse);
      final no = AskodoxEyesBatteryAsk(answer: 'no', at: now);
      expect(no.show(unrestricted: false, now: now.add(const Duration(days: 6))), isFalse);
      expect(no.show(unrestricted: false, now: now.add(const Duration(days: 8))), isTrue);
      expect(AskodoxEyesBatteryAsk(answer: 'stop', at: now).show(unrestricted: false, now: now.add(const Duration(days: 99))),
          isFalse);
      expect(AskodoxEyesBatteryAsk.from(no.toJson()).answer, 'no');
    });
  });

  group('night light', () {
    final t0 = DateTime(2026, 12, 11, 22);
    bool? step(AskodoxEyesTorch t, DateTime now,
            {double? mean = 10, double? lux, int heat = 0, bool busy = false, bool auto = true, bool night = true}) =>
        t.step(now: now, auto: auto, mean: mean, lux: lux, heat: heat, busy: busy, inNight: night);

    test('on only after a whole minute of dark; a bright moment starts the minute again', () {
      final t = AskodoxEyesTorch();
      expect(step(t, t0), isNull);
      expect(step(t, t0.add(const Duration(seconds: 30))), isNull);
      expect(step(t, t0.add(const Duration(seconds: 40)), mean: 80), isNull, reason: 'a light came on: not dark');
      expect(step(t, t0.add(const Duration(seconds: 50))), isNull);
      expect(step(t, t0.add(const Duration(seconds: 100))), isNull);
      expect(step(t, t0.add(const Duration(seconds: 111))), isTrue);
      expect(t.on, isTrue);
    });

    test('never with the light set to off, warm, while counting, or with the room lit (sensor)', () {
      for (final (heat, busy, auto, lux) in const [(1, false, true, null), (0, true, true, null), (0, false, false, null), (0, false, true, 40.0)]) {
        final t = AskodoxEyesTorch();
        step(t, t0, heat: heat, busy: busy, auto: auto, lux: lux);
        expect(step(t, t0.add(const Duration(minutes: 5)), heat: heat, busy: busy, auto: auto, lux: lux), isNull);
        expect(t.on, isFalse);
      }
    });

    test('very hot: off at once with a line; light set to off: off at once', () {
      final t = AskodoxEyesTorch();
      step(t, t0);
      expect(step(t, t0.add(const Duration(minutes: 1))), isTrue);
      expect(step(t, t0.add(const Duration(minutes: 1, seconds: 10)), mean: 120, heat: 2), isFalse);
      expect(t.why, 'hot');
      final u = AskodoxEyesTorch();
      step(u, t0);
      step(u, t0.add(const Duration(minutes: 1)));
      expect(step(u, t0.add(const Duration(minutes: 1, seconds: 10)), mean: 120, auto: false), isFalse);
    });

    test('still black with the light on: the camera is covered -> off, no light for 30 minutes', () {
      final t = AskodoxEyesTorch();
      step(t, t0);
      step(t, t0.add(const Duration(minutes: 1)));
      expect(step(t, t0.add(const Duration(minutes: 1, seconds: 10)), mean: 5), isNull, reason: 'settling');
      expect(step(t, t0.add(const Duration(minutes: 1, seconds: 30)), mean: 5), isFalse);
      expect(t.why, 'covered');
      step(t, t0.add(const Duration(minutes: 2)));
      expect(step(t, t0.add(const Duration(minutes: 20))), isNull);
      expect(step(t, t0.add(const Duration(minutes: 30))), isNull);
      expect(step(t, t0.add(const Duration(minutes: 32))), isTrue, reason: 'after 30 minutes it looks again');
    });

    test('with a light sensor: off when the room gets brighter for 2 minutes (and 5 minutes after the last change)', () {
      final t = AskodoxEyesTorch();
      step(t, t0, lux: 2);
      expect(step(t, t0.add(const Duration(minutes: 1)), lux: 2), isTrue);
      expect(step(t, t0.add(const Duration(minutes: 2)), mean: 120, lux: 60), isNull);
      expect(step(t, t0.add(const Duration(minutes: 4)), mean: 120, lux: 60), isNull, reason: '5-minute gap');
      expect(step(t, t0.add(const Duration(minutes: 6)), mean: 120, lux: 60), isFalse);
      // the torch's own light on the sensor (small rise) never turns it off
      final u = AskodoxEyesTorch();
      step(u, t0, lux: 2);
      step(u, t0.add(const Duration(minutes: 1)), lux: 2);
      expect(step(u, t0.add(const Duration(minutes: 20)), mean: 120, lux: 15), isNull);
    });

    test('no sensor: off when the night ends, then the dark rule decides again after a minute', () {
      final t = AskodoxEyesTorch();
      step(t, t0);
      expect(step(t, t0.add(const Duration(minutes: 1))), isTrue);
      expect(step(t, t0.add(const Duration(hours: 8)), mean: 120, night: false), isFalse);
      // still dark (a closed shutter in the morning): on again after a dark minute, no 5-minute wait
      step(t, t0.add(const Duration(hours: 8, seconds: 10)), night: false);
      expect(step(t, t0.add(const Duration(hours: 8, seconds: 75)), night: false), isTrue);
      // daytime: looks again every 30 minutes
      expect(step(t, t0.add(const Duration(hours: 8, minutes: 20)), mean: 120, night: false), isNull);
      expect(step(t, t0.add(const Duration(hours: 8, minutes: 32)), mean: 120, night: false), isFalse);
    });

    test('at most 10 hours of light a day', () {
      final t = AskodoxEyesTorch(maxPerDay: const Duration(minutes: 3));
      step(t, t0, mean: 10);
      expect(step(t, t0.add(const Duration(minutes: 1))), isTrue);
      var at = t0.add(const Duration(minutes: 1));
      bool? last;
      for (var i = 0; i < 30 && last == null; i++) {
        at = at.add(const Duration(seconds: 10));
        last = step(t, at, mean: 120);
      }
      expect(last, isFalse);
      expect(t.why, 'max');
    });
  });

  group('the camera phone with the newer native part', () {
    const ch = MethodChannel('askodox.test/eyes_keep_dual');
    tearDown(() => messenger.setMockMethodCallHandler(ch, null));

    test('back camera alone opens natively (no plugin), lights the flash when dark, counting starts fresh', () async {
      final log = <String>[];
      var now = DateTime(2026, 12, 11, 22);
      var level = 10;
      messenger.setMockMethodCallHandler(ch, (call) async {
        final a = call.arguments is Map ? call.arguments as Map : const {};
        if (call.method == 'open') {
          final sides = a['sides'] as List;
          log.add('open ${[for (final s in sides) (s as Map)['side']].join('+')} torch=${(sides.first as Map)['torch']}');
          return {'ok': true};
        }
        if (call.method == 'frame') {
          return {'y': Uint8List.fromList(List<int>.filled(16 * 12, level)), 'w': 16, 'h': 12, 'stride': 16, 'rotate': 0, 'ageMs': 50};
        }
        if (call.method == 'torch') {
          log.add('torch ${a['on']}');
          return {'ok': true};
        }
        log.add(call.method);
        return null;
      });
      final dual = AskodoxEyesDualPhone(
        useBack: true,
        useFront: false,
        support: AskodoxEyesDualSupport.parse(_support),
        backShape: (id: '0', w: 640, h: 480),
        health: () async => {'thermalStatus': 0, 'charging': true},
        lightAuto: () => true,
        inNight: () => true,
        channel: ch,
        plugin: (front) => _FakeCam(front, log),
        clock: () => now,
      );
      final started = dual.start();
      // the native side must give a picture within 5 s (the clock moves with the waits)
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 310));
        now = now.add(const Duration(milliseconds: 400));
      }
      expect(await started, isTrue);
      expect(dual.mode, AskodoxEyesDualMode.backChosen);
      expect(dual.hasLight, isTrue);
      expect(log, isNot(contains('plugin back')));
      expect(log.first, 'open back torch=false');
      expect(dual.line(true), 'వెనుక కెమెరా మాత్రమే');
      final gen = dual.back.generation;
      await dual.torchTick();
      now = now.add(const Duration(seconds: 61));
      await dual.torchTick();
      expect(log, contains('torch true'));
      expect(dual.back.generation, gen + 1, reason: 'the light changed the picture: a fresh baseline, no alarm');
      expect(await dual.back.look(8, 6), isNull, reason: 'the exposure settles first');
      now = now.add(const Duration(seconds: 3));
      level = 120;
      expect(await dual.back.look(8, 6), hasLength(48));
      expect(dual.lightLine(true), contains('లైట్'));
      await dual.lightOff();
      expect(log.last, 'torch false');
      await dual.stop();
      expect(log.last, 'close');
    });

    test('the native side fails: the plugin takes over (and the light row has nothing to light)', () async {
      final log = <String>[];
      messenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'open') return {'ok': false, 'error': 'open_timeout'};
        return null;
      });
      final dual = AskodoxEyesDualPhone(
        useBack: false,
        useFront: true,
        support: AskodoxEyesDualSupport.parse(_support),
        frontShape: (id: '1', w: 640, h: 480),
        channel: ch,
        plugin: (front) => _FakeCam(front, log),
      );
      expect(await dual.start(), isTrue);
      expect(dual.mode, AskodoxEyesDualMode.frontOnly);
      expect(log, contains('plugin front'));
      expect(dual.hasLight, isFalse);
      await dual.stop();
    });

    test('taking turns at night: a front camera that saw only dark is skipped for 15 minutes', () {
      final turns = AskodoxEyesTurns();
      final t = DateTime(2026, 12, 11, 23);
      expect(turns.next(t, (_) => false), isFalse);
      expect(turns.next(t.add(const Duration(seconds: 31)), (_) => false), isTrue);
      turns.skipFrontUntil = t.add(const Duration(minutes: 15));
      expect(turns.next(t.add(const Duration(seconds: 62)), (_) => false), isFalse);
      expect(turns.next(t.add(const Duration(seconds: 93)), (_) => false), isFalse);
      expect(turns.next(t.add(const Duration(minutes: 16)), (_) => false), isTrue, reason: 'one turn to look again');
    });

    test('the owner\'s book keeps "stopped" apart from "off the Wi-Fi"', () {
      final book = AskodoxEyesBook();
      expect(book.add({'t': 'offline', 'cam': 'ఫోన్ కెమెరా', 'at': '22:10', 'why': 'stopped'}, 1), 'offline');
      expect(book.add({'t': 'offline', 'cam': 'ఫోన్ కెమెరా', 'at': '22:10', 'why': 'stopped'}, 2), '');
      expect(book.add({'t': 'offline', 'cam': 'ఫోన్ కెమెరా', 'at': '22:10'}, 3), 'offline');
      expect(book.offline, ['ఫోన్ కెమెరా|22:10|stopped', 'ఫోన్ కెమెరా|22:10']);
    });

    test('no picture at all for minutes: the phone says how long (the owner gets one line)', () async {
      var now = DateTime(2026, 12, 11, 10);
      messenger.setMockMethodCallHandler(ch, (call) async => call.method == 'open' ? {'ok': false} : null);
      final dual = AskodoxEyesDualPhone(
        useBack: true,
        useFront: false,
        support: AskodoxEyesDualSupport.parse({..._support, 'single': false}),
        channel: ch,
        plugin: (front) => _FakeCam(front, []),
        clock: () => now,
      );
      await dual.start();
      now = now.add(const Duration(minutes: 4));
      expect(dual.stoppedFor(), const Duration(minutes: 4));
      await dual.stop();
      expect(askodoxEyesPhoneCam, 0);
    });
  });
}
