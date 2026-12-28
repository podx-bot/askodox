import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_dual.dart';
import 'package:podx/features/camera_eyes/eyes_dvr.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_source.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Camera eyes with the phone's FRONT and BACK camera (owner 2026-12-11: "record from both cameras when needed").
// Both at once only where the phone itself says it can; otherwise they take turns; heat and a low battery step
// it down. The front camera is camera 20 and is never asked of a DVR.

class _FakeCam extends AskodoxEyesPhoneCamera {
  _FakeCam(bool front, this.log) : super(front: front);
  final List<String> log;

  @override
  Future<bool> start() async {
    log.add('open ${front ? 'front' : 'back'}');
    return true;
  }

  @override
  Future<void> stop() async => log.add('close ${front ? 'front' : 'back'}');
}

class _Lens implements AskodoxEyesLens {
  _Lens(this.grids);
  final List<List<int>> grids;
  @override
  int generation = 1;
  var pictures = 0;

  @override
  bool get ready => true;

  @override
  Future<List<int>?> look(int outW, int outH) async => grids.isEmpty ? null : grids.removeAt(0);

  @override
  Future<List<int>?> picture({bool sub = true}) async {
    pictures++;
    return [9, 9];
  }

  @override
  Future<List<int>?> colorPicture({int outW = 320}) async => [8];
}

List<int> _grid({int? row}) {
  final g = List<int>.filled(askodoxEyesGridW * askodoxEyesGridH, 50);
  if (row != null) {
    for (var dx = 0; dx < 3; dx++) {
      for (var dy = 0; dy < 3; dy++) {
        g[(row + dy) * askodoxEyesGridW + 24 + dx] = 220;
      }
    }
  }
  return g;
}

const _support = {
  'sdk': 31,
  'cameras': [
    {'id': '0', 'back': true, 'front': false},
    {'id': '1', 'back': false, 'front': true},
    {'id': '2', 'back': true, 'front': false},
  ],
  'pairs': [
    ['0', '1'],
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  group('what the phone can do', () {
    test('the phone lists which back + front pair can stream together', () {
      final s = AskodoxEyesDualSupport.parse(_support);
      expect(s.hasFront, isTrue);
      expect(s.togetherFor('0', '1'), isTrue);
      expect(s.togetherFor('2', '1'), isFalse); // the wide lens is not in the pair
      expect(s.anyTogether, isTrue);
      // Android 10 and older cannot, whatever it lists
      expect(AskodoxEyesDualSupport.parse({..._support, 'sdk': 29}).togetherFor('0', '1'), isFalse);
      expect(AskodoxEyesDualSupport.parse('nonsense').hasFront, isFalse);
    });

    test('an app without the native part (a Dart-only patch) reads as no front camera', () async {
      const ch = MethodChannel('askodox.test/no_native');
      final s = await askodoxEyesDualSupport(channel: ch);
      expect(s.hasFront, isFalse);
    });
  });

  group('which mode ASKODOX picks', () {
    AskodoxEyesDualMode mode(Map<String, Object?> h,
            {bool together = true,
            bool useBack = true,
            AskodoxEyesDualMode current = AskodoxEyesDualMode.together,
            Duration inMode = Duration.zero}) =>
        askodoxEyesDualMode(
            useBack: useBack, together: together, health: h, current: current, inMode: inMode, lowMemory: false);
    const cool = {'thermalStatus': 0, 'batteryPercent': 80, 'charging': true};

    test('both at once where the phone can, turns where it cannot, front alone when the back is off', () {
      expect(mode(cool), AskodoxEyesDualMode.together);
      expect(mode(cool, together: false), AskodoxEyesDualMode.turns);
      expect(mode(cool, useBack: false), AskodoxEyesDualMode.frontOnly);
    });

    test('warm -> turns, hot -> back camera only, low battery off the charger -> turns', () {
      expect(mode({'thermalStatus': 3}), AskodoxEyesDualMode.turns);
      expect(mode({'thermalStatus': 4}), AskodoxEyesDualMode.backOnly);
      expect(mode({'thermalStatus': 0, 'batteryPercent': 20, 'charging': false}), AskodoxEyesDualMode.turns);
      // old phones without a thermal status: the battery temperature decides
      expect(askodoxEyesHeat({'batteryTempC': 46.0}), 2);
      expect(askodoxEyesHeat({'batteryTempC': 43}), 1);
      expect(askodoxEyesHeat({'batteryTempC': 35}), 0);
    });

    test('back to both at once only after 10 cool minutes', () {
      expect(mode(cool, current: AskodoxEyesDualMode.turns, inMode: const Duration(minutes: 3)),
          AskodoxEyesDualMode.turns);
      expect(mode(cool, current: AskodoxEyesDualMode.turns, inMode: const Duration(minutes: 11)),
          AskodoxEyesDualMode.together);
      // cooled down from "very hot": first turns, not straight to both
      expect(mode(cool, current: AskodoxEyesDualMode.backOnly, inMode: const Duration(minutes: 2)),
          AskodoxEyesDualMode.turns);
    });
  });

  test('turns: 30 s each, held up to a minute more while unloading or weighing', () {
    final t = AskodoxEyesTurns();
    final t0 = DateTime(2026, 12, 11, 10);
    expect(t.next(t0, (_) => false), isFalse);
    expect(t.next(t0.add(const Duration(seconds: 29)), (_) => false), isFalse);
    expect(t.next(t0.add(const Duration(seconds: 30)), (_) => false), isTrue);
    // the front side is busy: kept past its 30 s, but not for ever
    final t1 = t0.add(const Duration(seconds: 30));
    expect(t.next(t1.add(const Duration(seconds: 45)), (front) => front), isTrue);
    expect(t.next(t1.add(const Duration(seconds: 91)), (front) => front), isFalse);
  });

  group('the dual phone', () {
    const ch = MethodChannel('askodox.test/eyes_dual');
    tearDown(() => messenger.setMockMethodCallHandler(ch, null));

    test('both at once fails on this phone -> it takes turns and remembers', () async {
      final log = <String>[];
      var failed = 0;
      messenger.setMockMethodCallHandler(ch, (call) async {
        log.add(call.method);
        return call.method == 'open' ? {'ok': false, 'error': 'not_together'} : null;
      });
      final dual = AskodoxEyesDualPhone(
        useBack: true,
        support: AskodoxEyesDualSupport.parse(_support),
        backShape: (id: '0', w: 640, h: 480),
        frontShape: (id: '1', w: 640, h: 480),
        health: () async => {'thermalStatus': 0, 'charging': true, 'batteryPercent': 90},
        onTogetherFailed: () => failed++,
        channel: ch,
        plugin: (front) => _FakeCam(front, log),
      );
      expect(await dual.start(), isTrue);
      expect(dual.mode, AskodoxEyesDualMode.turns);
      expect(failed, 1);
      expect(log, containsAllInOrder(['open', 'open back']));
      await dual.stop();
    });

    test('a phone that cannot stream both never asks the native side, and swaps sides on the turn', () async {
      final log = <String>[];
      var now = DateTime(2026, 12, 11, 10);
      messenger.setMockMethodCallHandler(ch, (call) async {
        log.add(call.method);
        return null;
      });
      final dual = AskodoxEyesDualPhone(
        useBack: true,
        support: AskodoxEyesDualSupport.parse({..._support, 'pairs': const []}),
        backShape: (id: '0', w: 640, h: 480),
        frontShape: (id: '1', w: 640, h: 480),
        channel: ch,
        plugin: (front) => _FakeCam(front, log),
        clock: () => now,
      );
      await dual.start();
      expect(dual.mode, AskodoxEyesDualMode.turns);
      expect(log, isNot(contains('open')));
      final gen = dual.front.generation;
      await dual.tickTurns();
      now = now.add(const Duration(seconds: 31));
      await dual.tickTurns();
      expect(log, containsAllInOrder(['open back', 'close back', 'open front']));
      // the front side was reopened: the runner and the sources start it fresh
      expect(dual.front.generation, gen + 1);
      expect(dual.line(true), contains('30'));
      await dual.stop();
    });

    test('both at once: frames come from the native side, the plugin camera is let go first', () async {
      final log = <String>[];
      var now = DateTime(2026, 12, 11, 10);
      final y = Uint8List.fromList(List<int>.filled(16 * 12, 120));
      messenger.setMockMethodCallHandler(ch, (call) async {
        log.add(call.method);
        if (call.method == 'open') return {'ok': true};
        if (call.method == 'frame') return {'y': y, 'w': 16, 'h': 12, 'stride': 16, 'rotate': 0, 'ageMs': 50};
        return null;
      });
      final dual = AskodoxEyesDualPhone(
        useBack: true,
        support: AskodoxEyesDualSupport.parse(_support),
        backShape: (id: '0', w: 640, h: 480),
        frontShape: (id: '1', w: 640, h: 480),
        health: () async => {'thermalStatus': 0, 'charging': true},
        channel: ch,
        plugin: (front) => _FakeCam(front, log),
        clock: () => now = now.add(const Duration(milliseconds: 400)),
      );
      expect(await dual.start(), isTrue);
      expect(dual.mode, AskodoxEyesDualMode.together);
      expect(log, isNot(contains('open back')));
      expect(await dual.front.look(8, 6), hasLength(48));
      expect(await dual.back.look(8, 6), hasLength(48));
      await dual.stop();
      expect(log.last, 'close');
    });

    test('an old frame is never used (it would read as a steady weighing)', () async {
      var now = DateTime(2026, 12, 11, 10);
      var age = 50;
      final y = Uint8List.fromList(List<int>.filled(16 * 12, 120));
      messenger.setMockMethodCallHandler(ch, (call) async {
        if (call.method == 'open') return {'ok': true};
        if (call.method == 'frame') return {'y': y, 'w': 16, 'h': 12, 'stride': 16, 'rotate': 0, 'ageMs': age};
        return null;
      });
      final dual = AskodoxEyesDualPhone(
        useBack: true,
        support: AskodoxEyesDualSupport.parse(_support),
        backShape: (id: '0', w: 640, h: 480),
        frontShape: (id: '1', w: 640, h: 480),
        channel: ch,
        plugin: (front) => _FakeCam(front, []),
        clock: () => now = now.add(const Duration(milliseconds: 400)),
      );
      await dual.start();
      age = 5000;
      expect(await dual.front.look(8, 6), isNull);
      await dual.stop();
    });
  });

  group('camera 20', () {
    test('is named for the owner and kept when saved', () {
      expect(const AskodoxEyesCam(no: askodoxEyesFrontCam).label(true), 'ఫోన్ ముందు కెమెరా');
      expect(const AskodoxEyesCam(no: askodoxEyesFrontCam).label(false), 'Phone front camera');
      expect(AskodoxEyesCam.fromJson(const AskodoxEyesCam(no: askodoxEyesFrontCam).toJson())?.no, 20);
      expect(askodoxEyesIsOwnPhone(20), isTrue);
      expect(askodoxEyesIsOwnPhone(0), isTrue);
      expect(askodoxEyesIsOwnPhone(1), isFalse);
      expect(askodoxEyesIsHelper(20), isFalse);
    });

    test('its pictures come from the phone, never from a DVR channel 20', () async {
      final back = _Lens([]), front = _Lens([]);
      final dvr = _NeverDvr();
      final s = AskodoxEyesSources(phone: back, front: front, dvr: dvr);
      expect(await s.picture(20), [9, 9]);
      expect(await s.picture(0), [9, 9]);
      expect(front.pictures, 1);
      expect(back.pictures, 1);
      expect(dvr.asked, 0);
      // no front lens (front camera off): nothing, still not the DVR
      final s2 = AskodoxEyesSources(phone: back, dvr: dvr);
      expect(await s2.picture(20), isNull);
      expect(dvr.asked, 0);
      expect(s.generation(20), 1);
      expect(s.generation(3), 0);
    });

    test('closing the sources closes the lenses', () async {
      var closed = 0;
      final s = AskodoxEyesSources(phone: _Lens([]), closeLenses: () async => closed++);
      await s.close();
      expect(closed, 1);
    });

    test('the default place for the front camera follows the shop plan', () {
      expect(askodoxEyesFrontPlace(['unload', 'counter_scale', 'night']), 'counter_scale');
      expect(askodoxEyesFrontPlace(['door', 'counter', 'night'], backPlace: 'counter'), 'door');
      expect(askodoxEyesFrontPlace(['door', 'chair', 'counter']), 'counter');
      // the cash drawer is watched only on the owner's own yes, never by default
      expect(askodoxEyesFrontPlace(['drawer', 'door'], backPlace: 'door'), 'door');
      expect(askodoxEyesFrontPlace(const []), 'door');
    });
  });

  group('runner', () {
    AskodoxEyesRunner runner(List<List<int>> grids, {int Function()? gen, DateTime Function()? clock}) =>
        AskodoxEyesRunner(
          businessId: 'B1',
          keyB64: askodoxEyesNewKey(),
          nightFrom: '22:00',
          nightTo: '06:00',
          clock: clock,
          phone: const AskodoxEyesPhone(secret: 's', practiceDone: '2026-12-01', cams: [
            AskodoxEyesCam(
                no: askodoxEyesFrontCam,
                place: 'unload',
                line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b'),
                night: false),
          ]),
          io: AskodoxEyesRunnerIo(
            picture: (cam, {bool sub = true}) async => null,
            grey: (jpeg, w, h) async => null,
            look: (cam, w, h) async => cam == askodoxEyesFrontCam && grids.isNotEmpty ? grids.removeAt(0) : null,
            generation: (cam) => gen?.call() ?? 0,
            readDisplay: (jpeg, box, d) async => null,
            crop: (jpeg, box) => null,
            ask: (b, decimals) async => null,
            putBox: (box, {bool news = false, String? hint}) async => true,
            alert: (n) async {},
            alive: (f, t) async => null,
            savePhone: (p) async {},
          ),
        );

    test('the front camera is looked at every tick and counts a trip; busy while unloading', () async {
      var now = DateTime(2026, 12, 11, 10);
      final grids = [_grid(), for (final r in [4, 9, 13, 18, 22, 26]) _grid(row: r), _grid()];
      final r = runner(grids, clock: () => now);
      expect(r.busy(askodoxEyesFrontCam), isFalse);
      for (var i = 0; i < 8; i++) {
        await r.tick();
        now = now.add(const Duration(milliseconds: 600));
      }
      expect(r.today['Phone front camera']?['in'], 1);
      expect(r.busy(askodoxEyesFrontCam), isTrue);
      now = now.add(const Duration(minutes: 3));
      expect(r.busy(askodoxEyesFrontCam), isFalse);
    });

    test('a side reopened halfway (turns) starts fresh: no crossing made up across the gap', () async {
      var now = DateTime(2026, 12, 11, 10);
      var g = 1;
      final grids = [_grid(), for (final r in [4, 9, 13]) _grid(row: r), _grid(row: 18), _grid(row: 22), _grid()];
      final r = runner(grids, gen: () => g, clock: () => now);
      for (var i = 0; i < 4; i++) {
        await r.tick();
        now = now.add(const Duration(milliseconds: 600));
      }
      g = 2; // the camera went to the back side and came back
      for (var i = 0; i < 4; i++) {
        await r.tick();
        now = now.add(const Duration(milliseconds: 600));
      }
      expect(r.today['Phone front camera']?['in'] ?? 0, 0);
    });
  });
}

class _NeverDvr extends AskodoxEyesDvr {
  _NeverDvr() : super(brand: 'hikvision', host: '1.2.3.4', user: 'u', password: 'p');
  var asked = 0;

  @override
  Future<List<int>?> picture(int channel, {bool sub = true}) async {
    asked++;
    return [1];
  }
}
