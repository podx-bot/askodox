import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_ai/ai_detect.dart';
import 'package:podx/features/camera_ai/ai_frames.dart';
import 'package:podx/features/camera_ai/ai_jobs.dart';
import 'package:podx/features/camera_ai/ai_ride.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';

AskodoxAiThing thing(String label, double cx, double cy, double w, double h, {double score = 0.8}) =>
    AskodoxAiThing(label, score, cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2);

void main() {
  group('gate', () {
    test('cows walking down across a middle line are counted once each, buffalo count as cattle', () {
      final gate = AskodoxAiGate(const AskodoxEyesLine(0, 0.5, 1, 0.5), 'cattle');
      for (var step = 0; step <= 10; step++) {
        final y = 0.1 + step * 0.08;
        gate.feed([thing('cow', 0.3, y, 0.2, 0.15), thing('cow', 0.7, y - 0.05, 0.2, 0.15), thing('person', 0.5, y, 0.1, 0.3)]);
      }
      expect(gate.ins + gate.outs, 2);
      final people = AskodoxAiGate(const AskodoxEyesLine(0, 0.5, 1, 0.5), 'people');
      for (var step = 0; step <= 10; step++) {
        people.feed([thing('person', 0.5, 0.1 + step * 0.08, 0.1, 0.3)]);
      }
      expect(people.ins + people.outs, 1);
    });

    test('a bunch arriving at once is flagged as crowded', () {
      final gate = AskodoxAiGate(const AskodoxEyesLine(0, 0.5, 1, 0.5), 'goats_sheep');
      gate.feed([thing('sheep', 0.1, 0.1, 0.05, 0.05)]);
      expect(gate.crowded, isFalse);
      gate.feed([for (var i = 0; i < 6; i++) thing('sheep', 0.1 + i * 0.12, 0.15, 0.05, 0.05)]);
      expect(gate.crowded, isTrue);
    });

    test('the path finder puts the line across the way things walk', () {
      final finder = AskodoxAiPathFinder();
      for (var step = 0; step < 8; step++) {
        finder.feed([thing('cow', 0.2 + step * 0.08, 0.5, 0.1, 0.1)]); // walking left to right
      }
      final line = finder.line()!;
      expect((line.x1 - line.x2).abs(), lessThan(0.05)); // an upright line
      expect((line.x1 + line.x2) / 2, closeTo(0.48, 0.05));
      expect(AskodoxAiPathFinder().line(), isNull);
    });

    test('the herd is usually back by the middle of the last 5 days, else 7 pm', () {
      expect(askodoxAiBackBy([]), 19 * 60);
      expect(askodoxAiBackBy([1000, 1100, 1080, 1090, 1050, 1070]), 1080);
      expect(askodoxAiMissing(42, 41), 1);
      expect(askodoxAiMissing(40, 41), 0);
    });
  });

  group('produce', () {
    Uint8List picture(List<(int, int, int, int, int)> blobs, {int w = 100, int h = 100}) {
      final rgb = Uint8List(w * h * 3)..fillRange(0, w * h * 3, 235); // white tray
      for (final (cx, cy, r, color, _) in blobs) {
        for (var y = cy - r; y <= cy + r; y++) {
          for (var x = cx - r; x <= cx + r; x++) {
            if ((x - cx) * (x - cx) + (y - cy) * (y - cy) > r * r) continue;
            final o = (y * w + x) * 3;
            rgb[o] = (color >> 16) & 255;
            rgb[o + 1] = (color >> 8) & 255;
            rgb[o + 2] = color & 255;
          }
        }
      }
      return rgb;
    }

    test('tomatoes are counted by grade, and two touching ones count as two', () {
      const red = 0xD8201A, green = 0x3C9A2E, orange = 0xE8841C;
      final rgb = picture([
        (15, 15, 6, red, 0),
        (40, 15, 6, red, 0),
        (65, 15, 6, red, 0),
        (15, 45, 6, green, 0),
        (40, 45, 6, green, 0),
        (70, 50, 6, orange, 0),
        (20, 80, 6, red, 0),
        (31, 80, 6, red, 0), // touching the one before
      ]);
      final r = askodoxAiProduce(rgb, 100, 100, 'tomato');
      expect(r.counts, {'ripe': 5, 'raw': 2, 'half': 1});
      expect(r.spots.length, 7);
    });

    test('an unknown crop gives nothing (the page asks for the AI count)', () {
      expect(askodoxAiProduce(Uint8List(300), 10, 10, 'jackfruit').counts, isEmpty);
    });

    test('hsv', () {
      final (h, s, v) = askodoxAiHsv(255, 0, 0);
      expect([h, s, v], [0, 1, 1]);
      expect(askodoxAiHsv(0, 0, 255).$1, 240);
    });
  });

  group('night', () {
    test('a dog alone in good light holds the alarm back; a person, the dark or one clear look never does', () {
      final f = AskodoxAiNightFilter();
      final dog = [thing('dog', 0.5, 0.5, 0.2, 0.1)];
      f.feed(dog, goodLight: true);
      f.feed(dog, goodLight: true);
      expect(f.holdBack, isFalse);
      f.feed(dog, goodLight: true);
      expect(f.holdBack, isTrue);
      expect(f.animalVisits, 1);
      f.feed([...dog, thing('person', 0.3, 0.5, 0.1, 0.4)], goodLight: true);
      expect(f.holdBack, isFalse);
      final dark = AskodoxAiNightFilter();
      for (var i = 0; i < 3; i++) {
        dark.feed(dog, goodLight: false);
      }
      expect(dark.holdBack, isFalse);
    });
  });

  group('birth watch', () {
    const min = 60 * 1000;
    test('learns the pen for 2 hours, then says it once when the cow stays restless', () {
      final pen = AskodoxAiPen(0);
      var t = 0;
      var standing = true;
      // calm 2 hours: the cow changes posture every 30 minutes
      for (; t < 120 * min; t += min) {
        if (t % (30 * min) == 0) standing = !standing;
        expect(pen.feed(t, [standing ? thing('cow', 0.5, 0.5, 0.3, 0.3) : thing('cow', 0.5, 0.6, 0.4, 0.15)], 1), isFalse);
      }
      expect(pen.learning(t), isFalse);
      var said = 0;
      // restless: up and down every minute for 40 minutes
      for (final end = t + 40 * min; t < end; t += min) {
        standing = !standing;
        if (pen.feed(t, [standing ? thing('cow', 0.5, 0.5, 0.3, 0.3) : thing('cow', 0.5, 0.6, 0.4, 0.15)], 1)) said++;
      }
      expect(said, 1); // once per 30 minutes, and only after 20 restless minutes
    });

    test('nothing is said while learning', () {
      final pen = AskodoxAiPen(0);
      var standing = true;
      for (var t = 0; t < 60 * min; t += min) {
        standing = !standing;
        expect(pen.feed(t, [standing ? thing('cow', 0.5, 0.5, 0.3, 0.3) : thing('cow', 0.5, 0.6, 0.4, 0.15)], 1), isFalse);
      }
    });
  });

  group('vehicle', () {
    test('a speed board is taken after 2 of 3 reads with red around it, and holds for 2 km and 5 minutes', () {
      final board = AskodoxAiSpeedBoard();
      board.feed(0, 0, '60', 0.01); // no red ring: a shop board
      board.feed(1000, 0, '60', 0.01);
      expect(board.current(1000, 0), isNull);
      board.feed(2000, 0, 'SPEED 40', 0.1);
      expect(board.current(2000, 0), isNull);
      board.feed(3000, 0, '40 km', 0.1);
      expect(board.current(3000, 0), 40);
      board.feed(4000, 0, '43', 0.1); // not a board number
      expect(board.current(4000, 0), 40);
      expect(board.current(4000 + 6 * 60 * 1000, 1), 40); // 6 minutes but only 1 km
      expect(board.current(4000 + 6 * 60 * 1000, 3), isNull);
    });

    test('slow down is said after 4 s over the limit + 5, then not again for 30 s', () {
      final w = AskodoxAiSpeedWatch();
      expect(w.feed(0, 64, 60), isFalse); // within + 5
      expect(w.feed(1000, 70, 60), isFalse);
      expect(w.feed(4000, 70, 60), isFalse);
      expect(w.feed(5000, 70, 60), isTrue);
      expect(w.feed(10000, 70, 60), isFalse);
      expect(w.feed(36000, 70, 60), isTrue);
      expect(askodoxAiDefaultLimit(AskodoxAiVehicle.tractor), 30);
    });

    test('distance guess from the box width', () {
      final d = askodoxAiDistance(thing('car', 0.5, 0.6, 0.2, 0.15))!;
      expect(d, closeTo(1.8 / (2 * 0.637 * 0.2), 0.2)); // tan(32.5 deg) = 0.637
      expect(askodoxAiDistance(thing('umbrella', 0.5, 0.5, 0.2, 0.2)), isNull);
    });

    test('a car ahead growing fast warns once; one far away or at a walk does not', () {
      final road = AskodoxAiRoadWatch();
      var said = <AskodoxAiRoad>[];
      for (var t = 0; t <= 1200; t += 120) {
        final w = 0.2 + t / 1000 * 0.12; // width grows 0.12 a second: ttc about 2 s
        said += road.feed(t, 40, [thing('car', 0.5, 0.6, w, w * 0.7)]);
      }
      expect(said, [AskodoxAiRoad.closeAhead]);
      final slow = AskodoxAiRoadWatch();
      var none = <AskodoxAiRoad>[];
      for (var t = 0; t <= 1200; t += 120) {
        final w = 0.2 + t / 1000 * 0.12;
        none += slow.feed(t, 10, [thing('car', 0.5, 0.6, w, w * 0.7)]);
      }
      expect(none, isEmpty);
      final side = AskodoxAiRoadWatch();
      expect(side.feed(0, 40, [thing('car', 0.9, 0.6, 0.2, 0.15)]), isEmpty); // not in the lane
    });

    test('a cow in the lane at speed, and a stop sign while moving', () {
      final road = AskodoxAiRoadWatch();
      expect(road.feed(0, 45, [thing('cow', 0.5, 0.7, 0.2, 0.2)]), [AskodoxAiRoad.animalOnRoad]);
      expect(road.feed(100, 45, [thing('cow', 0.5, 0.7, 0.2, 0.2)]), isEmpty); // not again within 10 s
      expect(road.feed(200, 25, [thing('stop sign', 0.8, 0.3, 0.05, 0.05, score: 0.7)]), [AskodoxAiRoad.redSignal]);
      final red = AskodoxAiRoadWatch();
      expect(red.feed(0, 25, [thing('traffic light', 0.6, 0.2, 0.03, 0.08)], redOf: (_) => 0.4), [AskodoxAiRoad.redSignal]);
      expect(AskodoxAiRoadWatch().feed(0, 10, [thing('stop sign', 0.8, 0.3, 0.05, 0.05)]), isEmpty);
    });

    test('red share inside a box on the square', () {
      final rgb = Uint8List(askodoxAiSide * askodoxAiSide * 3);
      for (var y = 0; y < 160; y++) {
        for (var x = 0; x < askodoxAiSide; x++) {
          rgb[(y * askodoxAiSide + x) * 3] = 230; // top half red
        }
      }
      final s = AskodoxAiSquare(rgb, AskodoxAiLetterbox.stretch, 1);
      expect(askodoxAiRedShare(s, const AskodoxAiThing('traffic light', 0.9, 0.1, 0.1, 0.3, 0.3)), closeTo(1, 0.01));
      expect(askodoxAiRedShare(s, const AskodoxAiThing('traffic light', 0.9, 0.1, 0.7, 0.3, 0.9)), closeTo(0, 0.01));
    });

    test('drowsy: closed eyes for 1.2 s at speed; unknown eyes never count as closed', () {
      final d = AskodoxAiDrowsy();
      expect(d.feed(0, leftOpen: 0.1, rightOpen: 0.1, kmh: 40), isEmpty);
      expect(d.feed(1000, leftOpen: 0.1, rightOpen: 0.1, kmh: 40), isEmpty);
      expect(d.feed(1300, leftOpen: 0.1, rightOpen: 0.1, kmh: 40), [AskodoxAiDriver.sleepy]);
      final parked = AskodoxAiDrowsy();
      expect(parked.feed(0, leftOpen: 0.1, rightOpen: 0.1, kmh: 0), isEmpty);
      expect(parked.feed(2000, leftOpen: 0.1, rightOpen: 0.1, kmh: 0), [AskodoxAiDriver.sleepy]);
      expect(parked.closed, isTrue);
      // one look that lost the eyes does not start the count again
      final lost = AskodoxAiDrowsy();
      expect(lost.feed(0, leftOpen: 0.1, rightOpen: 0.1, kmh: null), isEmpty);
      expect(lost.feed(600, kmh: null), isEmpty);
      expect(lost.feed(1300, leftOpen: 0.1, rightOpen: 0.1, kmh: null), [AskodoxAiDriver.sleepy]);
      // looking down while standing is not sleep; with the speed unknown it counts
      final down = AskodoxAiDrowsy();
      expect(down.feed(0, leftOpen: 0.9, rightOpen: 0.9, headX: -30, kmh: 0), isEmpty);
      expect(down.feed(2500, leftOpen: 0.9, rightOpen: 0.9, headX: -30, kmh: 0), isEmpty);
      final dark = AskodoxAiDrowsy();
      var said = <AskodoxAiDriver>[];
      for (var t = 0; t < 30 * 120; t += 120) {
        said += dark.feed(t, kmh: 40);
      }
      expect(said, [AskodoxAiDriver.noFace]);
    });

    test('drowsy: head down for 2 s, and a tea break after 3 alerts', () {
      final d = AskodoxAiDrowsy();
      var said = <AskodoxAiDriver>[];
      for (var round = 0; round < 3; round++) {
        final t0 = round * 60000;
        said += d.feed(t0, leftOpen: 0.9, rightOpen: 0.9, headX: -30, kmh: 50);
        said += d.feed(t0 + 2100, leftOpen: 0.9, rightOpen: 0.9, headX: -30, kmh: 50);
        said += d.feed(t0 + 2200, leftOpen: 0.9, rightOpen: 0.9, headX: 0, kmh: 50);
      }
      expect(said, [AskodoxAiDriver.sleepy, AskodoxAiDriver.sleepy, AskodoxAiDriver.sleepy, AskodoxAiDriver.teaBreak]);
    });

    test('the trip ends after 3 minutes parked, only after it moved', () {
      final trip = AskodoxAiTrip();
      expect(trip.feed(0, 0, 17.0, 78.0), isFalse);
      expect(trip.feed(4 * 60 * 1000, 0, 17.0, 78.0), isFalse); // never moved
      expect(trip.feed(5 * 60 * 1000, 40, 17.001, 78.0), isFalse);
      expect(trip.km, closeTo(0.111, 0.005));
      expect(trip.feed(6 * 60 * 1000, 0, 17.001, 78.0), isFalse);
      expect(trip.feed(9 * 60 * 1000 + 1, 0, 17.001, 78.0), isTrue);
    });
  });

  test('at the gate: another group than the chosen one is offered only when it is really there', () {
    final s = AskodoxAiSeen();
    const man = [AskodoxAiThing('person', 0.9, 0.4, 0.2, 0.6, 0.9)];
    for (var i = 0; i < 5; i++) {
      s.feed(man);
    }
    expect(s.instead('cattle'), isNull);
    s.feed(man);
    expect(s.instead('cattle'), 'people');
    expect(s.instead('people'), isNull);
    s.feed(const [AskodoxAiThing('cow', 0.9, 0.1, 0.2, 0.6, 0.9)]);
    expect(s.instead('cattle'), isNull);
  });

  test('a phone standing sideways: the face is looked for turned, and the turn that found it stays', () {
    final t = AskodoxAiFaceTurn();
    expect(t.turn, 0);
    for (var i = 0; i < 3; i++) {
      t.saw(false);
    }
    expect(t.turn, 90);
    t.saw(true);
    t.saw(false);
    expect(t.turn, 90);
  });

  group('home', () {
    test('a baby cry in 3 of 5 windows alerts once, then quiet for 3 minutes', () {
      final w = AskodoxAiSoundWatch(AskodoxAiHomeSound.babyCry);
      const cry = {AskodoxAiSound.babyCry: 0.7};
      const quiet = {AskodoxAiSound.babyCry: 0.1};
      expect(w.feed(0, cry), isFalse);
      expect(w.feed(500, quiet), isFalse);
      expect(w.feed(1000, cry), isFalse);
      expect(w.feed(1500, cry), isTrue);
      for (var t = 2000; t < 60000; t += 500) {
        expect(w.feed(t, cry), isFalse);
      }
      var again = false;
      for (var t = 180000; t < 183000; t += 500) {
        again |= w.feed(t, {AskodoxAiSound.crying: 0.6});
      }
      expect(again, isTrue);
    });

    test('glass and smoke alarm use their own classes', () {
      final glass = AskodoxAiSoundWatch(AskodoxAiHomeSound.glass);
      var said = false;
      for (var t = 0; t < 3000; t += 500) {
        said |= glass.feed(t, {AskodoxAiSound.shatter: 0.5, AskodoxAiSound.babyCry: 0.9});
      }
      expect(said, isTrue);
      final smoke = AskodoxAiSoundWatch(AskodoxAiHomeSound.smokeAlarm);
      var none = false;
      for (var t = 0; t < 3000; t += 500) {
        none |= smoke.feed(t, {AskodoxAiSound.bark: 0.9});
      }
      expect(none, isFalse);
    });

    test('a person falling and lying 10 s asks once; lying down slowly on a bed does not', () {
      final f = AskodoxAiFallWatch();
      expect(f.feed(0, [thing('person', 0.5, 0.4, 0.15, 0.6)], 1), isFalse);
      expect(f.feed(1000, [thing('person', 0.5, 0.8, 0.5, 0.15)], 1), isFalse);
      expect(f.feed(6000, [thing('person', 0.5, 0.8, 0.5, 0.15)], 1), isFalse);
      expect(f.feed(11000, [thing('person', 0.5, 0.8, 0.5, 0.15)], 1), isTrue);
      expect(f.feed(12000, [thing('person', 0.5, 0.8, 0.5, 0.15)], 1), isFalse);
      final bed = AskodoxAiFallWatch();
      expect(bed.feed(0, [thing('person', 0.5, 0.4, 0.15, 0.6)], 1), isFalse);
      // sits a while first, then lies down: no standing within 1.5 s of lying
      expect(bed.feed(1000, [thing('person', 0.5, 0.55, 0.3, 0.3)], 1), isFalse);
      expect(bed.feed(5000, [thing('person', 0.5, 0.65, 0.5, 0.15)], 1), isFalse);
      expect(bed.feed(20000, [thing('person', 0.5, 0.65, 0.5, 0.15)], 1), isFalse);
    });

    test('a carried phone: free fall, a hit, then still for 10 s', () {
      final f = AskodoxAiPhoneFall();
      var said = false;
      for (var t = 0; t <= 200; t += 20) {
        said |= f.feed(t, 0.1);
      }
      said |= f.feed(300, 3.5);
      for (var t = 400; t <= 11000; t += 100) {
        said |= f.feed(t, 1.02);
      }
      expect(said, isTrue);
      final walk = AskodoxAiPhoneFall();
      var none = false;
      for (var t = 0; t < 20000; t += 50) {
        none |= walk.feed(t, t % 400 < 200 ? 1.4 : 0.7);
      }
      expect(none, isFalse);
    });
  });

  test('exercise: each jump counted once', () {
    final reps = AskodoxAiReps();
    var t = 0;
    for (var jump = 0; jump < 5; jump++) {
      for (final y in [0.6, 0.55, 0.5, 0.45, 0.5, 0.55, 0.6]) {
        reps.feed(t, y);
        t += 100;
      }
    }
    expect(reps.count, 5);
  });

  test('fixed lines in te / en / hi, and aid lines for the aid jobs', () {
    for (final l in AskodoxAiLine.values) {
      for (final lang in ['te', 'en', 'hi']) {
        final s = askodoxAiLine(l, lang);
        expect(s, isNotEmpty);
        expect(RegExp(r'\d').hasMatch(s), isFalse, reason: '$l $lang carries a number');
      }
    }
    expect(askodoxAiLine(AskodoxAiLine.slowDown, 'ta'), 'Slow down');
    expect(askodoxAiAidLine(AskodoxAiJob.home, 'te'), contains('112'));
    expect(askodoxAiAidLine(AskodoxAiJob.vehicle, 'en'), contains('aid'));
    expect(askodoxAiAidLine(AskodoxAiJob.gate, 'te'), isNull);
    expect(askodoxAiLookGap(AskodoxAiJob.vehicle).inMilliseconds, 120);
  });
}
