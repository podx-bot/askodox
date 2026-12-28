import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';

// Camera eyes phase 1 (owner 2026-12-10): trips across a line (once each way), scale weighings only while unloading,
// night guard (3 of 4 looks, IR switch skipped, unloading mutes it), sealed boxes the server cannot open.

List<int> _grid(List<(int, int)> on, {int w = 48, int h = 32, int base = 50, int hot = 200}) {
  final g = List<int>.filled(w * h, base);
  for (final p in on) {
    for (var dx = 0; dx < 2; dx++) {
      for (var dy = 0; dy < 2; dy++) {
        g[(p.$2 + dy) * w + p.$1 + dx] = hot;
      }
    }
  }
  return g;
}

void main() {
  group('blobs', () {
    test('a moving thing is one blob; specks and whole-frame changes are not', () {
      final before = _grid([]);
      final blobs = askodoxEyesBlobs(before, _grid([(10, 10)]), 48, 32);
      expect(blobs, hasLength(1));
      expect(blobs.single.x, closeTo(11 / 48, 0.01));
      final speck = List<int>.from(before)..[5] = 255;
      expect(askodoxEyesBlobs(before, speck, 48, 32), isEmpty);
      expect(askodoxEyesBlobs(before, List<int>.filled(48 * 32, 250), 48, 32), isEmpty);
    });
  });

  group('line', () {
    const line = AskodoxEyesLine(0.1, 0.5, 0.9, 0.5, inside: 'b'); // inside = below the line
    test('side: above is a, below is b', () {
      expect(line.side(0.5, 0.2), greaterThan(0));
      expect(line.side(0.5, 0.8), lessThan(0));
    });

    test('a walk in counts one in; walking back counts one out; jitter never counts', () {
      final t = AskodoxEyesTracker(line);
      for (final y in [0.2, 0.35, 0.48, 0.52, 0.47, 0.53, 0.65, 0.8]) {
        t.feed([AskodoxEyesBlob(0.5, y, 4, 0.01)]);
      }
      expect((t.ins, t.outs), (1, 0));
      for (final y in [0.6, 0.4, 0.2]) {
        t.feed([AskodoxEyesBlob(0.5, y, 4, 0.01)]);
      }
      expect((t.ins, t.outs), (1, 1));
      for (final y in [0.6, 0.8]) {
        t.feed([AskodoxEyesBlob(0.5, y, 4, 0.01)]);
      }
      expect(t.ins, 1, reason: 'once per track per direction');
    });

    test('passing beside the drawn segment is not a crossing', () {
      final t = AskodoxEyesTracker(const AskodoxEyesLine(0.1, 0.5, 0.4, 0.5));
      for (final y in [0.2, 0.4, 0.6, 0.8]) {
        t.feed([AskodoxEyesBlob(0.8, y, 4, 0.01)]);
      }
      expect((t.ins, t.outs), (0, 0));
    });

    test('two people at once are two trips', () {
      final t = AskodoxEyesTracker(line);
      for (final y in [0.2, 0.4, 0.6, 0.8]) {
        t.feed([AskodoxEyesBlob(0.3, y, 4, 0.01), AskodoxEyesBlob(0.7, y, 4, 0.01)]);
      }
      expect(t.ins, 2);
    });

    test('a line from the guess / setup is read back, too short is refused', () {
      expect(AskodoxEyesLine.from([0.1, 0.5, 0.9, 0.5], 'b')!.inside, 'b');
      expect(AskodoxEyesLine.from([0.1, 0.5, 0.12, 0.5], 'a'), isNull);
    });
  });

  test('zone counts blobs inside the box', () {
    const box = AskodoxEyesBox(0, 0, 0.5, 0.5);
    expect(askodoxEyesZoneCount(const [AskodoxEyesBlob(0.2, 0.2, 3, 0.01), AskodoxEyesBlob(0.8, 0.8, 3, 0.01)], box),
        1);
  });

  group('scale', () {
    test('digits with fixed decimals; a lost point is put back; out of range refused', () {
      expect(askodoxScaleValue('52.40', decimals: 2), 52.4);
      expect(askodoxScaleValue('235', decimals: 2), 2.35);
      expect(askodoxScaleValue('kg 2.3', decimals: 2), isNull, reason: 'a lost digit is not trusted');
      expect(askodoxScaleValue('0.01'), isNull);
      expect(askodoxScaleValue('9999.00'), isNull);
      expect(askodoxScaleValue('l2.5O', decimals: 2), 12.5);
      expect(askodoxScaleValue('25', decimals: 0), 25);
    });

    test('a weighing settles after 3 equal reads, only while unloading', () {
      final s = AskodoxEyesScale();
      final at = DateTime(2026, 12, 11, 6);
      s.addTrips(2);
      expect(s.feed(12.4, at, unloading: true), isNull);
      expect(s.feed(12.4, at, unloading: true), isNull);
      final w = s.feed(12.41, at, unloading: true);
      expect(w?.kg, 12.41);
      expect(w?.trips, 2);
      expect(s.feed(12.4, at, unloading: true), isNull, reason: 'the same load is not weighed twice');
      for (final v in [0.0, 1.2, 1.2, 1.2]) {
        expect(s.feed(v, at, unloading: false), isNull, reason: 'a counter sale is ignored');
      }
    });

    test('weighings close together make one arrival', () {
      final a = AskodoxEyesArrival(DateTime(2026, 12, 11, 6));
      a.add(AskodoxEyesWeighing(DateTime(2026, 12, 11, 6), 12.4, 2));
      a.add(AskodoxEyesWeighing(DateTime(2026, 12, 11, 6, 5), 10.1, 1), ai: true);
      expect((a.kg, a.trips, a.weighings, a.aiRead), (22.5, 3, 2, true));
    });
  });

  group('night', () {
    test('night day and window past midnight', () {
      expect(askodoxEyesNightDay(DateTime(2026, 12, 11, 2)), '2026-12-10');
      expect(askodoxEyesInNight('22:00', '06:00', DateTime(2026, 12, 11, 2)), isTrue);
      expect(askodoxEyesInNight('22:00', '06:00', DateTime(2026, 12, 11, 7)), isFalse);
      expect(askodoxEyesInNight('22:00', '06:00', DateTime(2026, 12, 10, 23)), isTrue);
      expect(askodoxEyesInNight('20:30', '06:00', DateTime(2026, 12, 10, 21)), isTrue);
    });

    test('3 moving looks of 4 = one alert, then quiet 10 minutes', () {
      final g = AskodoxEyesNightGuard();
      final still = List<int>.filled(384, 40);
      List<int> moved(int k) => [for (var i = 0; i < 384; i++) i % 5 == k ? 120 : 40];
      var t = DateTime(2026, 12, 11, 1);
      expect(g.feed(still, t), isFalse);
      expect(g.feed(moved(0), t), isFalse);
      expect(g.feed(moved(1), t), isFalse);
      expect(g.feed(moved(2), t), isTrue);
      t = t.add(const Duration(minutes: 2));
      for (var k = 0; k < 4; k++) {
        expect(g.feed(moved(k), t), isFalse);
      }
    });

    test('one person far away (a small patch, under 6% of the picture) walking for 3 looks = one alert', () {
      // camera demo 2026-12-19: a person with a torch in a closed shop's wide CCTV view moved only 3-5% of the cells
      final g = AskodoxEyesNightGuard();
      List<int> person(int x) => [
            for (var i = 0; i < 384; i++) (i % 24 >= x && i % 24 < x + 2 && i ~/ 24 >= 6 && i ~/ 24 < 10) ? 150 : 40
          ];
      final t = DateTime(2026, 12, 11, 2);
      expect(g.feed(List<int>.filled(384, 40), t), isFalse);
      expect(g.feed(person(4), t), isFalse);
      expect(g.feed(person(8), t), isFalse);
      expect(g.feed(person(12), t), isTrue);
    });

    test('camera rush: a man who walks in and then stands still = one alert (looks compare with the still shop)', () {
      final g = AskodoxEyesNightGuard();
      List<int> person(int x) =>
          [for (var i = 0; i < 384; i++) (i % 24 >= x && i % 24 < x + 3 && i ~/ 24 >= 5 && i ~/ 24 < 12) ? 150 : 40];
      final t = DateTime(2026, 12, 20, 2);
      expect(g.feed(List<int>.filled(384, 40), t), isFalse);
      expect(g.feed(person(4), t), isFalse);
      expect(g.feed(person(6), t), isFalse);
      // he stops: two looks of a still man are the same, but he is not in the still shop
      expect(g.feed(person(6), t), isTrue);
    });

    test('camera rush: quicker looks while something moves; a moved box settles into the scene', () {
      final g = AskodoxEyesNightGuard();
      List<int> box() =>
          [for (var i = 0; i < 384; i++) (i % 24 >= 10 && i % 24 < 13 && i ~/ 24 >= 8 && i ~/ 24 < 11) ? 130 : 40];
      final t = DateTime(2026, 12, 20, 3);
      g.feed(List<int>.filled(384, 40), t);
      expect(g.nextLook, const Duration(seconds: askodoxNightLookSeconds));
      expect(g.feed(box(), t), isFalse);
      expect(g.nextLook, const Duration(seconds: askodoxNightBurstSeconds));
      expect(g.feed(box(), t), isFalse);
      expect(g.feed(box(), t), isTrue); // something new in the shut shop rings once
      for (var k = 0; k < askodoxNightSettleLooks + 2; k++) {
        g.feed(box(), t.add(Duration(minutes: 1, seconds: k)));
      }
      // after the quiet 10 minutes the box is part of the shop: no second alarm
      for (var k = 0; k < 5; k++) {
        expect(g.feed(box(), t.add(Duration(minutes: 12, seconds: k))), isFalse);
      }
      expect(g.nextLook, const Duration(seconds: askodoxNightLookSeconds));
    });

    test('scattered noise (many single cells, no patch) is not a person', () {
      final g = AskodoxEyesNightGuard();
      // 14 lone cells (3.6%) flicker on every look, none touching another
      List<int> noisy(int k) => [for (var i = 0; i < 384; i++) (i % 27 == k && (i ~/ 24).isEven) ? 120 : 40];
      final t = DateTime(2026, 12, 11, 2);
      g.feed(List<int>.filled(384, 40), t);
      for (var k = 0; k < 6; k++) {
        expect(g.feed(noisy(k), t), isFalse);
      }
      expect(askodoxEyesBiggestPatch([true, true, false, false, false, true], 3), 3);
    });

    test('an IR switch (whole picture brighter) is not movement; unloading mutes it', () {
      final g = AskodoxEyesNightGuard();
      final t = DateTime(2026, 12, 11, 5);
      g.feed(List<int>.filled(384, 30), t);
      expect(g.feed(List<int>.filled(384, 200), t), isFalse);
      final u = AskodoxEyesNightGuard();
      List<int> moved(int k) => [for (var i = 0; i < 384; i++) i % 5 == k ? 120 : 40];
      u.feed(List<int>.filled(384, 40), t);
      for (var k = 0; k < 4; k++) {
        expect(u.feed(moved(k), t, unloadingRecently: true), isFalse);
      }
    });
  });

  group('owner lines', () {
    test('learning factor is the median, kept 0.5..2', () {
      expect(askodoxEyesFactor(const []), 1);
      expect(askodoxEyesFactor(const [(120, 100), (110, 100), (130, 100)]), closeTo(1.2, 1e-9));
      expect(askodoxEyesFactor(const [(500, 100)]), 2.0);
    });

    test('arrival line: rate only from the owner\'s own lot, check when the weight per bird is odd', () {
      final chicken = askodoxEyesItem('chicken');
      expect(askodoxEyesSane(52.4, 24, chicken), isTrue);
      expect(askodoxEyesSane(52.4, 5, chicken), isFalse);
      expect(askodoxEyesSane(52.4, 0, askodoxEyesItem('fish')), isTrue);
      final withRate = askodoxEyesArrivalLine(
          kg: 52.4, birds: 24, trips: 3, item: chicken, ratePaise: 11000, sane: true, aiRead: false, te: true);
      expect(withRate, contains('₹110/kg (మీ చివరి లాట్ నుండి)'));
      expect(withRate, contains('కెమెరా అంచనా'));
      final noRate = askodoxEyesArrivalLine(
          kg: 52.4, birds: 24, trips: 3, item: chicken, ratePaise: null, sane: true, aiRead: true, te: false);
      expect(noRate, isNot(contains('₹')));
      expect(noRate, contains('scale read by AI'));
      expect(askodoxEyesBirds(3, 10, 1.2), 36);
    });

    test('pairing QR round trip', () {
      final key = askodoxEyesNewKey();
      final kid = askodoxEyesKid(key);
      final qr = askodoxEyesQr('biz_1', kid, key);
      expect(askodoxEyesParseQr(qr), ('biz_1', kid, key));
      expect(askodoxEyesParseQr('askodox-eyes:2:biz:$kid:$key'), isNull);
      expect(askodoxEyesParseQr('hello'), isNull);
    });
  });

  group('seal', () {
    test('opens with the same key and shop only', () async {
      final key = askodoxEyesNewKey();
      final box = await askodoxEyesSeal({'v': 1, 'in': 3}, keyB64: key, businessId: 'biz_1', seq: 7);
      expect(RegExp(r'^[A-Za-z0-9_\-.:=]+$').hasMatch(box), isTrue, reason: 'the server only takes these letters');
      final ok = await askodoxEyesOpen(box, keyB64: key, businessId: 'biz_1');
      expect(ok.payload, {'v': 1, 'in': 3});
      expect(ok.seq, 7);
      expect((await askodoxEyesOpen(box, keyB64: askodoxEyesNewKey(), businessId: 'biz_1')).fail,
          AskodoxEyesOpenFail.otherKey);
      expect((await askodoxEyesOpen(box, keyB64: key, businessId: 'biz_2')).fail, AskodoxEyesOpenFail.broken);
      final moved = box.replaceFirst('.7.', '.8.');
      expect((await askodoxEyesOpen(moved, keyB64: key, businessId: 'biz_1')).fail, AskodoxEyesOpenFail.broken,
          reason: 'a box replayed with another number does not open');
    });
  });
}
