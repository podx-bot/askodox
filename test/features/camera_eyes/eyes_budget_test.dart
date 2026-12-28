import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_budget.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Camera eyes phase 3 A (design docs/designs/camera-eyes-3): any number of recorder / IP cameras are ALL looked at,
// the important places (scale, unload line, tables) more often, and the camera phone says when it has too many.

const _scale = AskodoxEyesCam(no: 1, place: 'counter_scale', display: AskodoxEyesBox(0.1, 0.1, 0.3, 0.2), night: false);
const _unload = AskodoxEyesCam(no: 2, place: 'unload', line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b'));

AskodoxEyesCam _plain(int no) => AskodoxEyesCam(no: no, place: 'outside', night: false);

void main() {
  group('weights', () {
    test('scale and unload line count most, a plain view least', () {
      expect(askodoxEyesCamWeight(_scale), 8);
      expect(askodoxEyesCamWeight(_unload), 6);
      expect(askodoxEyesCamWeight(_plain(3)), 1);
      expect(askodoxEyesCamNeedsPace(_scale), isTrue);
      expect(askodoxEyesCamNeedsPace(_unload), isTrue);
      expect(askodoxEyesCamNeedsPace(_plain(3)), isFalse);
    });
  });

  group('budget', () {
    test('40 cameras: every one is looked at, the scale about 8 times as often as a plain view', () {
      final weights = {1: 8.0, for (var i = 2; i <= 40; i++) i: 1.0};
      final b = AskodoxEyesBudget(weights);
      var now = DateTime(2026, 12, 13, 10);
      final count = <int, int>{};
      for (var i = 0; i < 4700; i++) {
        final cam = b.pick(now)!;
        b.looked(cam, now);
        count[cam] = (count[cam] ?? 0) + 1;
        now = now.add(const Duration(milliseconds: 600));
      }
      expect(count.keys.length, 40);
      final plain = count[2]!;
      expect(count[1]! / plain, inInclusiveRange(6, 9));
    });

    test('movement boosts a camera; a camera kept waiting 30 s goes first', () {
      final b = AskodoxEyesBudget({for (var i = 1; i <= 20; i++) i: 1.0});
      var now = DateTime(2026, 12, 13, 10);
      final seen = <int>[];
      for (var i = 0; i < 200; i++) {
        final cam = b.pick(now, boosted: (c) => c == 5)!;
        b.looked(cam, now);
        seen.add(cam);
        now = now.add(const Duration(milliseconds: 600));
      }
      final five = seen.where((c) => c == 5).length, six = seen.where((c) => c == 6).length;
      expect(five, greaterThan(six * 3));
      // nobody waited much longer than the starve limit
      for (var c = 1; c <= 20; c++) {
        expect(now.difference(b.lastLook(c)!), lessThan(const Duration(seconds: 31)));
      }
    });

    test('a paced camera looked at less often than every 3 s for 2 minutes is slow', () {
      final b = AskodoxEyesBudget({for (var i = 1; i <= 10; i++) i: 1.0});
      var now = DateTime(2026, 12, 13, 10);
      List<int> slow = const [];
      for (var i = 0; i < 300; i++) {
        final cam = b.pick(now)!;
        b.looked(cam, now);
        now = now.add(const Duration(milliseconds: 600));
        slow = b.slow(now, const [1]);
        if (i == 50) expect(slow, isEmpty); // 30 s in: not yet 2 minutes
      }
      expect(slow, [1]);
      // 4 cameras at one look per 0.6 s: every 2.4 s, never slow
      final small = AskodoxEyesBudget({for (var i = 1; i <= 4; i++) i: 1.0});
      for (var i = 0; i < 300; i++) {
        final cam = small.pick(now)!;
        small.looked(cam, now);
        now = now.add(const Duration(milliseconds: 600));
        expect(small.slow(now, const [1]), isEmpty);
      }
    });

    test('the switch-off proposal never names a camera that needs regular looks', () {
      final off = askodoxEyesOffProposal([_scale, _unload, _plain(3), _plain(4), _plain(5), _plain(6)]);
      expect(off.length, 3);
      expect(off.map((c) => c.no), isNot(contains(1)));
      expect(off.map((c) => c.no), isNot(contains(2)));
      expect(askodoxEyesOffProposal([_scale, _unload]), isEmpty);
    });

    test('the too-many line in te / hi / en, and its answer', () {
      final te = askodoxEyesTooManyLine(slow: ['Scale'], off: ['Gate'], gapS: 6, lang: 'te');
      expect(te, contains('6 సెకన్లకు'));
      expect(te, contains('Gate'));
      expect(askodoxEyesTooManyLine(slow: ['Scale'], off: const [], gapS: 6, lang: 'hi'), contains('पुराना फ़ोन'));
      expect(askodoxEyesTooManyLine(slow: ['Scale'], off: ['Gate'], gapS: 6, lang: 'en'), contains('Switch off Gate'));
      final day = DateTime(2026, 12, 13, 11);
      expect(const AskodoxEyesTooManyAsk().show(day), isTrue);
      expect(AskodoxEyesTooManyAsk(answer: 'no', at: day).show(day.add(const Duration(hours: 3))), isFalse);
      expect(AskodoxEyesTooManyAsk(answer: 'no', at: day).show(day.add(const Duration(days: 1))), isTrue);
      expect(AskodoxEyesTooManyAsk(answer: 'stop', at: day).show(day.add(const Duration(days: 30))), isFalse);
      final back = AskodoxEyesTooManyAsk.from(AskodoxEyesTooManyAsk(answer: 'no', at: day).toJson());
      expect(back.answer, 'no');
      expect(back.at, day);
    });
  });

  test('runner: 8 recorder cameras on a low-memory phone are all looked at (before: only the first one)', () async {
    final looked = <int>{};
    var now = DateTime(2026, 12, 13, 5); // device clock; only gaps matter
    final phone = AskodoxEyesPhone(
      secret: 's',
      practiceDone: '2026-12-01',
      liveCams: 1,
      cams: [
        for (var i = 1; i <= 8; i++)
          AskodoxEyesCam(no: i, place: 'door', line: const AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b'), night: false)
      ],
    );
    final runner = AskodoxEyesRunner(
      businessId: 'B1',
      phone: phone,
      keyB64: askodoxEyesNewKey(),
      nightFrom: '22:00',
      nightTo: '06:00',
      clock: () => now,
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) async {
          looked.add(cam);
          return [1, 2, 3];
        },
        grey: (jpeg, w, h) async => List<int>.filled(w * h, 50),
        readDisplay: (jpeg, box, decimals) async => null,
        crop: (jpeg, box) => 'abc',
        ask: (b64, decimals) async => null,
        putBox: (box, {bool news = false, String? hint}) async => true,
        alert: (name) async {},
        alive: (from, to) async => null,
        savePhone: (p) async {},
      ),
    );
    for (var i = 0; i < 20; i++) {
      await runner.tick();
      now = now.add(const Duration(milliseconds: 600));
    }
    expect(looked, {1, 2, 3, 4, 5, 6, 7, 8});
    expect(runner.poolCams.length, 8);
    expect(runner.slowCams, isEmpty); // 12 s in: nobody is slow yet (it takes 2 minutes)
  });
}
