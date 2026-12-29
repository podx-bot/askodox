import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_ai/ai_detect.dart';
import 'package:podx/features/camera_ai/ai_frames.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_live/live_look.dart';
import 'package:podx/features/camera_live/live_pictures.dart';
import 'package:podx/features/camera_live/live_sum.dart';

/// The live look (owner 2026-12-27, docs/designs/live-camera section 8): the rules without a camera.
AskodoxAiThing thing(String label, double cx, double cy, {double w = 0.2, double h = 0.4, double score = 0.8}) =>
    AskodoxAiThing(label, score, cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2);

const whole = AskodoxEyesBox(0, 0, 1, 1);
final t0 = DateTime(2026, 12, 27, 19);
DateTime at(num seconds) => t0.add(Duration(milliseconds: (seconds * 1000).round()));

void main() {
  group('boxes that follow', () {
    test('a walking person keeps ONE box that is on him, not behind him', () {
      final track = AskodoxLiveTrack();
      var ids = <int>{};
      for (var i = 0; i < 6; i++) {
        track.look([thing('person', 0.15 + i * 0.13, 0.5)]); // more than half his width in one look
        final shown = track.shown(whole, false);
        expect(shown.length, 1, reason: 'look $i');
        expect(shown.single.box.cx, closeTo(0.15 + i * 0.13, 0.001));
        ids.add(shown.single.id);
      }
      expect(ids.length, 1);
      expect(track.people, 1);
    });

    test('a small shake moves the box only half way; one missed look keeps it, two take it away', () {
      final track = AskodoxLiveTrack()..look([thing('person', 0.5, 0.5)]);
      track.look([thing('person', 0.52, 0.5)]);
      expect(track.shown(whole, false).single.box.cx, closeTo(0.51, 0.001));
      track.look(const []);
      expect(track.shown(whole, false).length, 1);
      expect(track.people, 0, reason: 'a missed one is not counted as here');
      track.look(const []);
      expect(track.shown(whole, false), isEmpty);
    });

    test('no blinking: starts at 0.5, stays down to 0.35', () {
      final track = AskodoxLiveTrack()..look([thing('person', 0.5, 0.5, score: 0.45)]);
      expect(track.shown(whole, false), isEmpty);
      track.look([thing('person', 0.5, 0.5, score: 0.55)]);
      track.look([thing('person', 0.5, 0.5, score: 0.38)]);
      expect(track.shown(whole, false).length, 1);
    });

    test('two people crossing stay two; only names that are hard to get wrong are drawn', () {
      final track = AskodoxLiveTrack();
      track.look([thing('person', 0.2, 0.5), thing('person', 0.8, 0.5), thing('microwave', 0.5, 0.8), thing('elephant', 0.5, 0.2), thing('bird', 0.5, 0.5, w: 0.1, h: 0.1)]);
      expect([for (final b in track.shown(whole, false)) b.name], ['Person', 'Person', 'Bird']);
      expect(askodoxLiveName('bird', true), 'కోడి / పక్షి');
    });

    test('a phone name lying on a place the server named is not drawn; a person in front of it is', () {
      final track = AskodoxLiveTrack()..look([thing('bowl', 0.5, 0.5), thing('person', 0.5, 0.5)]);
      final shown = track.shown(whole, false, places: const [AskodoxEyesBox(0.35, 0.25, 0.65, 0.75)]);
      expect([for (final b in shown) b.kind], [AskodoxLiveKind.person]);
    });

    test('only the part he sees counts: the preview is cut to fill the screen', () {
      final v = askodoxLiveVisible(720 / 1280, 400 / 480); // an upright picture in a wide place: top and bottom are cut
      expect(v.l, 0);
      expect(v.t, closeTo(0.1625, 0.001));
      expect(askodoxLiveSeen(const AskodoxEyesBox(0.4, 0.0, 0.6, 0.1), v), isNull);
      final b = askodoxLiveSeen(const AskodoxEyesBox(0.2, 0.4, 0.6, 0.6), v)!;
      final back = askodoxLiveWhole(b, v);
      expect([for (final v in back.toJson()) (v * 1000).round()], [200, 400, 600, 600]);
      expect(askodoxLiveVisible(0, 1).r, 1);
    });
  });

  group('still, moved', () {
    test('a hand that shakes is not still; standing for a second is', () {
      final m = AskodoxLiveMotion();
      for (var i = 0; i <= 20; i++) {
        m.turn(0.3 * (i.isEven ? 1 : -1), 0, 0, at(i * 0.06));
      }
      expect(m.still(at(1.3)), isFalse);
      for (var i = 21; i <= 45; i++) {
        m.turn(0.05, 0, 0, at(i * 0.06));
      }
      expect(m.still(at(2.71)), isTrue);
      expect(m.moved, isFalse, reason: 'shaking to and fro is not turning away');
    });

    test('turned away = moved, until the next picture; a phone lying on the counter never drifts', () {
      final m = AskodoxLiveMotion()..turn(0, 0, 0, at(0));
      for (var i = 1; i <= 10; i++) {
        m.turn(0, 0.4, 0, at(i * 0.06)); // about 14 degrees to the left
      }
      expect(m.moved, isTrue);
      m.looked();
      expect(m.moved, isFalse);
      for (var i = 11; i <= 20000; i++) {
        m.turn(0.01, 0.01, 0.005, at(i * 0.06)); // the sensor's own error, 20 minutes long
      }
      expect(m.moved, isFalse);
    });

    test('the box slides with its thing: turned left it goes right, tipped up it goes down', () {
      final m = AskodoxLiveMotion()..turn(0, 0, 0, at(0));
      m.turn(0.5, 1, 0, at(0.05));
      final (x, y) = m.slid(720 / 1280);
      expect(x, closeTo(0.06, 0.001));
      expect(y, closeTo(0.0169, 0.001));
    });

    test('a phone with no turning sensor: the picture itself tells it, and a lamp put on is no movement', () {
      final a = List<int>.generate(1536, (i) => (i * 37) % 200);
      final m = AskodoxLiveMotion()
        ..grid(a, at(1))
        ..grid(a, at(2));
      expect(m.still(at(9)), isTrue);
      m.looked();
      m.grid([for (final v in a) v + 40], at(3));
      expect((m.moved, m.turnedAt), (false, null));
      expect(m.still(at(9)), isTrue);
      m.grid(List<int>.generate(1536, (i) => ((i + 11) * 53) % 200), at(4));
      expect((m.moved, m.turnedAt), (true, at(4)));
    });

    test('lying on its side is told', () {
      final m = AskodoxLiveMotion()..gravity(9.6, 0.4);
      expect(m.sideways, isTrue);
      m.gravity(0.3, 9.7);
      expect(m.sideways, isFalse);
      m.gravity(0.2, 0.3); // lying flat over a counter, looking down
      expect(m.sideways, isFalse);
    });

    test('movement is ringed only where something moved, never when the whole picture moved', () {
      final a = List<int>.filled(48 * 32, 60);
      final b = [...a];
      for (var y = 10; y < 16; y++) {
        for (var x = 20; x < 26; x++) {
          b[y * 48 + x] = 180;
        }
      }
      final rings = askodoxLiveMoves(a, b, 48, 32);
      expect(rings.length, 1);
      expect(rings.single.has(0.47, 0.4), isTrue);
      expect(askodoxLiveMoves(a, [for (var i = 0; i < a.length; i++) i.isEven ? 0 : 200], 48, 32), isEmpty);
    });

    test('no ring for a lamp put on, nor for the edges of a door and a fridge while the hand sways', () {
      List<int> room(int by) => [
            for (var y = 0; y < 32; y++)
              for (var x = 0; x < 48; x++)
                y + by > 24 ? 40 : x + by > 30 && x + by < 38 ? 230 : x + by > 8 && x + by < 15 ? 50 : 170,
          ];
      expect(askodoxLiveMoves(room(0), [for (final v in room(0)) v + 25], 48, 32), isEmpty);
      for (final by in [1, 2]) {
        expect(askodoxLiveMoves(room(0), room(by), 48, 32), isEmpty, reason: '$by');
      }
    });
  });

  group('the numbered things', () {
    const box = AskodoxEyesBox(0.3, 0.3, 0.7, 0.6), left = AskodoxEyesBox(0.0, 0.7, 0.3, 0.95);
    AskodoxLiveAnswer saw({bool scale = true, bool cash = false, bool sure = true, List<(String, AskodoxEyesBox)> goods = const [], List<(int, AskodoxEyesBox)> again = const []}) =>
        AskodoxLiveAnswer([
          AskodoxLivePlace('scale', 'కాటా', 'scale', state: scale ? 'clear' : 'not_seen', box: scale ? box : null, sure: sure),
          AskodoxLivePlace('cashbox', 'గల్లా పెట్టె', 'cash box', state: cash ? 'clear' : 'not_seen', box: cash ? left : null, sure: sure),
        ], [for (final g in goods) AskodoxLiveOther(g.$1, g.$1, g.$2)], again: again, read: true);
    String list(AskodoxLiveMarks m) => m.rows.map((r) => '${r.n} ${r.en}').join(', ');

    test('told in the order 1, 2, 3, people as one; aloud at most four names', () {
      final m = AskodoxLiveMarks()..looked(saw(cash: true, goods: [('knife', const AskodoxEyesBox(0.7, 0.1, 0.8, 0.2))]), people: true);
      expect(list(m), '1 scale, 2 cash box, 3 people, 4 knife');
      expect(m.aloud(true), 'ఒకటో నంబర్ కాటా, రెండో నంబర్ గల్లా పెట్టె, మూడో నంబర్ మనుషులు, నాలుగో నంబర్ knife. కరెక్టేనా?');
      m.looked(saw(cash: true, goods: [('knife', const AskodoxEyesBox(0.7, 0.1, 0.8, 0.2)), ('bag', const AskodoxEyesBox(0.8, 0.8, 0.95, 0.95))]), people: true);
      expect(m.aloud(false), 'number 1, the scale, number 2, the cash box, number 3, the people, number 4, the knife, and some more. Right?');
    });

    test('before his yes a new view numbers from 1; after it a number stays on its thing for good', () {
      final m = AskodoxLiveMarks()..looked(saw(goods: [('knife', left)]));
      expect(list(m), '1 scale, 2 knife');
      m.looked(saw(scale: false, cash: true), turned: true);
      expect(list(m), '1 cash box');
      m
        ..agree()
        ..looked(saw(goods: [('knife', const AskodoxEyesBox(0.7, 0.1, 0.8, 0.2))]), turned: true);
      expect(list(m), '1 cash box, 2 scale', reason: 'goods found later are not numbered; the shop\'s own things are');
      expect(m.at(1)!.box, isNull, reason: 'out of view: no mark there');
      m.looked(saw(cash: true), turned: true);
      expect(m.at(1)!.box, isNotNull);
    });

    test('goods: the same spot or the same whole name keeps the number; one shared word does not', () {
      final m = AskodoxLiveMarks()..looked(saw(scale: false, goods: [('meat bag', left)]));
      m.looked(saw(scale: false, goods: [('bag of rice', const AskodoxEyesBox(0.6, 0.1, 0.9, 0.3)), ('Meat bags', const AskodoxEyesBox(0.5, 0.5, 0.7, 0.7))]));
      expect(list(m), '1 meat bag, 2 bag of rice');
      expect(m.at(1)!.box!.l, 0.5);
    });

    test('his word wins: a new name keeps the number and is known the next day; a shop thing moves its mark there', () {
      final m = AskodoxLiveMarks()..looked(saw(goods: [('box', left)]));
      m.rename(2, 'నా డబ్బు డబ్బా', 'my money tin');
      expect((m.at(2)!.te, m.at(2)!.his), ('నా డబ్బు డబ్బా', true));
      m.looked(saw(again: [(2, const AskodoxEyesBox(0.1, 0.1, 0.3, 0.3))]), turned: true);
      expect(m.at(2)!.box!.t, 0.1, reason: 'found again by its number');
      final n = AskodoxLiveMarks()..looked(saw(goods: [('box', left)]));
      n.rename(2, 'కాటా', 'scale', key: 'scale'); // the real scale is number 2
      expect(list(n), '1 scale');
      expect(n.at(1)!.box, left);
    });

    test('"not needed" bans that thing only; "all wrong" bans nothing', () {
      final m = AskodoxLiveMarks()..looked(saw(cash: true));
      m
        ..remove(1)
        ..looked(saw(cash: true));
      expect(list(m), '2 cash box');
      m
        ..startOver()
        ..looked(saw(cash: true));
      expect(list(m), '1 scale, 2 cash box');
    });

    test('everything known and sure = no question again', () {
      final m = AskodoxLiveMarks()..looked(saw(cash: true), people: true);
      expect(m.allKnown, isFalse);
      m.agree();
      final next = AskodoxLiveMarks()
        ..known.addAll(m.known)
        ..looked(saw(cash: true), people: true);
      expect(next.allKnown, isTrue);
      next.looked(saw(cash: true, goods: [('knife', const AskodoxEyesBox(0.7, 0.1, 0.8, 0.2))]), people: true);
      expect(next.allKnown, isFalse);
    });

    test('eight at most; a thing of the shop takes the place of a good nobody spoke of', () {
      final m = AskodoxLiveMarks()
        ..looked(saw(scale: false, goods: [for (var i = 0; i < 10; i++) ('thing$i', AskodoxEyesBox(i * 0.09, 0.0, i * 0.09 + 0.08, 0.1))]));
      expect(m.rows.length, 8);
      m.looked(saw(goods: [for (var i = 0; i < 10; i++) ('thing$i', AskodoxEyesBox(i * 0.09, 0.0, i * 0.09 + 0.08, 0.1))]));
      expect((m.rows.length, m.of('scale')?.n), (8, 8));
    });
  });

  group('the weighing book', () {
    final t0 = DateTime(2026, 12, 28, 10);
    DateTime at(int s) => t0.add(Duration(seconds: s));
    List<int> grams(AskodoxLiveWeighs b) => [for (final r in b.rows) r.grams];

    test('each weighing once, also when it is looked at a hundred times', () {
      final b = AskodoxLiveWeighs();
      for (var s = 0; s < 20; s++) {
        b.value(1850, at(s));
      }
      b
        ..glimpse(0)
        ..value(1850, at(30)); // the next customer takes the same weight
      expect(grams(b), [1850, 1850]);
      expect(b.total, 3700);
    });

    test('what he wants worked out goes on what lies there now; what was finished before keeps its own', () {
      const at240 = AskodoxLiveCalc(f: 'x*240', show: '₹{v}', te: '{v} రూపాయలు', en: '{v} rupees', adds: true);
      final b = AskodoxLiveWeighs()
        ..value(1850, at(0))
        ..glimpse(0)
        ..value(1365, at(30))
        ..work(at240);
      expect([for (final r in b.rows) b.result(r)], [null, 327.6]);
      expect((b.said(b.rows.last, false), b.line(b.rows.last, false)), ('1 kilo 365 grams, 327 rupees 60 paise', '1.365 kg = ₹327.60'));
      b
        ..glimpse(0)
        ..work(const AskodoxLiveCalc(f: 'x*260', adds: true)); // finished with its price: it keeps it
      expect((b.result(b.rows.last), b.sum), (327.6, 327.6));
      // he says it just after he took it off: it is that weighing he asks about
      final c = AskodoxLiveWeighs()
        ..value(2000, at(0))
        ..glimpse(0)
        ..work(at240);
      expect(c.result(c.rows.single), 480);
      // without the bowl: each has its result, together they are no total
      final d = AskodoxLiveWeighs()
        ..value(1850, at(0))
        ..work(const AskodoxLiveCalc(f: 'x-0.35', te: '{v} కిలోలు'));
      expect((d.result(d.rows.single), d.sum), (1.5, null));
    });

    test('goods put on one after the other: one row that goes up', () {
      final b = AskodoxLiveWeighs()
        ..value(500, at(0))
        ..value(950, at(2))
        ..value(1020, at(30));
      expect(grams(b), [1020]);
    });

    test('another customer without an empty scale between: a new row; put right in the first seconds: the same row', () {
      final b = AskodoxLiveWeighs()
        ..value(1850, at(0))
        ..value(1200, at(9));
      expect(grams(b), [1850, 1200]);
      final c = AskodoxLiveWeighs()
        ..value(1850, at(0))
        ..value(1790, at(3));
      expect(grams(c), [1790]);
    });

    test('a tray of 350 grams that stays on the scale is not a weighing, after it came back twice', () {
      final b = AskodoxLiveWeighs();
      var s = 0;
      for (final kg in [2150, 1350, 3350]) {
        b
          ..value(kg, at(s))
          ..value(350, at(s + 8));
        s += 20;
      }
      expect(grams(b), [2150, 1350, 3350]);
      expect(b.resting, 350);
    });

    test('said after it stood for three seconds, once', () {
      final b = AskodoxLiveWeighs()..value(1850, at(0));
      expect(b.toSay(at(1)), isNull);
      b.toSay(at(4))!.said = true;
      expect(b.toSay(at(5)), isNull);
      expect(askodoxLiveKgSaid(1850, true), '1 కిలో 850 గ్రాములు');
      expect(askodoxLiveKgSaid(2000, true), '2 కిలోలు');
      expect(askodoxLiveKgSaid(350, false), '350 grams');
    });
  });

  group('who reads the digits', () {
    test('the phone first; after three empty reads the AI, which reads again only what changed', () {
      final d = AskodoxLiveDigits();
      final t0 = DateTime(2026, 12, 28, 10);
      var s = 0;
      bool due(List<int> cells) => d.due(t0.add(Duration(seconds: s += 2)), 1, true, () => cells);
      for (var i = 0; i < 3; i++) {
        expect(due(const [1]), isTrue);
        d
          ..start(t0.add(Duration(seconds: s)), const [])
          ..got('', weight: true);
      }
      expect(d.ai, isTrue);
      final one = List.filled(100, 90), two = List.filled(100, 160);
      for (var i = 0; i < 2; i++) {
        expect(due(one), isTrue, reason: 'two reads must agree');
        d
          ..start(t0.add(Duration(seconds: s)), one)
          ..got('1.850', weight: true);
      }
      expect(d.shown(true), '1.850');
      expect(due(one), isFalse, reason: 'the same picture of the display: no money for it');
      expect(due(two), isTrue);
    });

    test('five empty reads = said; then the phone tries every five seconds, the AI once in half a minute', () {
      final d = AskodoxLiveDigits()..ai = true;
      final t0 = DateTime(2026, 12, 28, 10);
      for (var i = 0; i < 5; i++) {
        d
          ..start(t0.add(Duration(seconds: i * 3)), const [1])
          ..got('', weight: true);
      }
      expect(d.unread, isTrue);
      expect(d.due(t0.add(const Duration(seconds: 15)), 1, true, () => const [9]), isFalse);
      expect((d.due(t0.add(const Duration(seconds: 20)), 1, true, () => const [9]), d.ai), (true, false));
      expect((d.due(t0.add(const Duration(seconds: 45)), 1, true, () => const [9]), d.ai), (true, true));
      d.told = true;
      d.clear(); // a new look at the same view: no quick round of AI reads again
      expect(d.unread, isTrue);
      d
        ..start(t0.add(const Duration(seconds: 45)), const [1])
        ..got('1.850', weight: true);
      expect((d.unread, d.told), (false, false));
    });

    test('another display (a pump, a thermometer) stands after two equal reads', () {
      final d = AskodoxLiveDigits()..ai = true;
      d.got('38.5', weight: false);
      expect(d.shown(false), '');
      d.got('38.5', weight: false);
      expect(d.shown(false), '38.5');
    });
  });

  group('when it looks, and at which pictures', () {
    final t0 = DateTime(2026, 12, 28, 10);
    DateTime at(num s) => t0.add(Duration(milliseconds: (s * 1000).round()));
    const gap = Duration(seconds: 5), idle = Duration(seconds: 60);

    test('the quiet picture from before, the one with the most movement, the newest', () {
      final w = AskodoxLiveWatch<String>();
      expect(w.due(at(0), gap: gap, idle: idle), isTrue, reason: 'an order just started: how is it now?');
      expect([for (final p in w.take(at(0), 'first')) p.$1], ['first']);
      w
        ..see(at(6), 0, () => 'quiet')
        ..see(at(7), 0.1, () => 'hand')
        ..see(at(7.5), 0.4, () => 'lid open')
        ..see(at(8), 0.1, () => 'closing');
      expect(w.due(at(8.2), gap: gap, idle: idle), isFalse, reason: 'it still moves');
      expect(w.due(at(9.1), gap: gap, idle: idle), isTrue);
      expect([for (final p in w.take(at(9.1), 'after')) p.$1], ['quiet', 'lid open', 'after']);
      w.see(at(10), 0.3, () => 'again');
      expect([for (final p in w.take(at(15), 'last')) p.$1], ['after', 'again', 'last'], reason: 'nothing falls between two looks');
    });

    test('how many people the phone saw at each picture, -1 before it looked', () {
      DateTime at(int s) => DateTime(2026, 12, 28, 10, 0, s);
      final log = [(at(10), 0), (at(20), 1), (at(30), 0)];
      expect(askodoxLiveCrowd(log, [at(5), at(12), at(24), at(31)]), [-1, 0, 1, 0]);
      expect(askodoxLiveCrowd(const [], [at(5)]), [-1]);
    });

    test('a movement that never ends is looked at after three seconds; no movement = now and then', () {
      final w = AskodoxLiveWatch<int>()..take(at(0), 0);
      for (var s = 6.0; s < 9; s += 0.5) {
        w.see(at(s), 0.2, () => 1);
      }
      expect(w.due(at(9), gap: gap, idle: idle), isTrue);
      w.take(at(9), 2);
      expect(w.due(at(40), gap: gap, idle: idle), isFalse);
      expect(w.due(at(70), gap: gap, idle: idle), isTrue);
    });

    test('quick while he tries it, slower later, slowest when the day is nearly used', () {
      expect(askodoxLiveGap(at(60), at(0), 10).inSeconds, 5);
      expect(askodoxLiveGap(at(900), at(0), 10).inSeconds, 12);
      expect(askodoxLiveGap(at(60), at(0), 1300).inSeconds, 30);
      expect(askodoxLiveMissed(DateTime(2026, 1, 1, 10, 20), DateTime(2026, 1, 1, 10, 32), true), '10:20 నుంచి 10:32 వరకు చూడలేదు.');
    });

    test('hands come from the side: room about the ordered place, never outside the picture', () {
      final r = askodoxLiveRound(const [AskodoxEyesBox(0.9, 0.9, 1, 1)]);
      expect((r.r, r.b), (1.0, 1.0));
      expect(r.w, 0.4);
      expect(askodoxLiveRound(const []).area, 1);
    });
  });

  test('a moment a week old is gone, and one shop never shows another shop\'s', () {
    final now = DateTime(2026, 12, 28, 10);
    final raw = jsonEncode({
      'a': [AskodoxLiveMoment(now, 'x', 'x', count: 2, grams: 1850).toJson(), AskodoxLiveMoment(now, 'maybe', 'maybe', sure: false).toJson(), AskodoxLiveMoment(now.subtract(const Duration(days: 8)), 'old', 'old').toJson()],
      'b': [AskodoxLiveMoment(now, 'y', 'y').toJson()],
    });
    final got = askodoxLiveMomentsOf(raw, 'a', now);
    expect([for (final m in got) (m.te, m.count, m.grams)], [('x', 2, 1850)]);
    expect(askodoxLiveMomentsOf('broken', 'a', now), isEmpty);
  });

  group('the number on the scale', () {
    test('3605 on a three-place scale is 3.605, never 36.05; without a point seen before it is nothing', () {
      expect(askodoxLiveNumber('3605'), isNull);
      expect(askodoxLiveNumber('3605', decimals: 3), '3.605');
      expect(askodoxLiveNumber('3.605'), '3.605');
      expect(askodoxLiveNumber('3. 6O5 kg'), '3.605');
      expect(askodoxLiveNumber('36.05', decimals: 3), isNull);
      expect(askodoxLiveNumber('1.250 220.00'), isNull, reason: 'two windows: not sure which');
      expect(askodoxLiveNumber('0.000'), '0.000');
      expect(askodoxLiveNumber('Max 40 kg'), isNull);
      expect(askodoxLiveNumber('905.000'), isNull);
    });

    test('the weight among all that is written on a scale', () {
      AskodoxLiveText line(String s, double l, double t, double h) => AskodoxLiveText(s, AskodoxEyesBox(l, t, l + 0.1, t + h));
      const at = AskodoxEyesBox(0.1, 0.5, 0.2, 0.55);
      final print = line('Max 30kg e=0.005kg', 0.3, 0.7, 0.01);
      expect(askodoxLivePick([print, line('3.605', 0.12, 0.6, 0.05)], near: at), '3.605');
      final windows = [line('1.250', 0.1, 0.5, 0.05), line('220.00', 0.35, 0.5, 0.05), line('275.00', 0.6, 0.5, 0.05), print];
      expect(askodoxLivePick(windows, near: at), '1.250');
      expect(askodoxLivePick(windows, near: const AskodoxEyesBox(0.22, 0.5, 0.33, 0.55)), '1.250', reason: 'only a weight has three digits after the point');
      expect(askodoxLivePick(windows.sublist(1)), isNull);
      // the whole picture, nobody knows where the display is: a price board and a phone number are bigger
      final wall = [line('240', 0.5, 0.1, 0.12), line('9848012345', 0.5, 0.3, 0.1), line('120.00', 0.1, 0.1, 0.08)];
      expect(askodoxLivePick([...wall, line('2.500', 0.1, 0.6, 0.03)], decimals: 3), '2.500');
      expect(askodoxLivePick(wall, decimals: 3), isNull);
      expect(askodoxLivePick([...wall, line('2.500', 0.1, 0.6, 0.03), line('1.250', 0.6, 0.6, 0.03)]), isNull, reason: 'two scales: which one?');
      expect(askodoxLivePick([line('KERN', 0.1, 0.5, 0.05)], near: at), isNull);
      expect(askodoxLivePick([print], near: at), isNull, reason: 'the small print is never the weight, also when nothing else is read');
      expect(askodoxLivePick([line('0.005', 0.1, 0.7, 0.01)], near: at), isNull);
      expect(askodoxLivePick([line('0.125 kg', 0.1, 0.5, 0.05)], near: at), '0.125');
      // the weight's point was not read, or the weight not at all: the rate is never shown in its place
      expect(askodoxLivePick([line('1250', 0.1, 0.5, 0.05), windows[1], windows[2]], near: at), isNull);
      expect(askodoxLivePick([line('1250', 0.1, 0.5, 0.05), windows[1]], near: at, decimals: 3), '1.250');
      expect(askodoxLivePick([windows[1]], near: at), isNull);
      expect(askodoxLivePick([line('-0.350', 0.1, 0.5, 0.05)], near: at), '-0.350');
      expect(askodoxLivePick([line('O.OOO', 0.1, 0.5, 0.05)], near: at), '0.000');
      expect(askodoxLivePick([line('25.50', 0.1, 0.5, 0.05)], near: at), '25.50', reason: 'a scale with two places, the box is on it');
    });

    test('a scale with rate and amount: the windows stand close, the server\'s box is only a hint', () {
      AskodoxLiveText at(String s, double cx, {double cy = 0.5, double w = 0.12, double h = 0.05}) =>
          AskodoxLiveText(s, AskodoxEyesBox(cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2));
      const all = AskodoxEyesBox(0.3, 0.47, 0.72, 0.53); // round the whole panel
      final kg = at('1.250', 0.36), rate = at('220.00', 0.51), sum = at('275.00', 0.66);
      expect(askodoxLivePick([kg, rate, sum], near: all), '1.250', reason: 'not the middle one because it is nearest');
      expect(askodoxLivePick([rate, sum], near: all), isNull, reason: 'the weight was not read: nothing, never the rate');
      expect(askodoxLivePick([rate], near: all), isNull);
      expect(askodoxLivePick([rate], near: kg.box), isNull, reason: 'beside the window, a number with two places is no weight');
      expect(askodoxLivePick([rate, sum], near: kg.box), isNull);
      expect(askodoxLivePick([at('1250 220.00', 0.43, w: 0.27)], near: kg.box), isNull, reason: 'two windows read as one line');
      expect(askodoxLivePick([kg, at('1000', 0.51)], near: all, decimals: 3), isNull, reason: 'a rate of 1000 looks like 1.000 there');
      expect(askodoxLivePick([rate, const AskodoxLiveText('PRICE/kg', AskodoxEyesBox(0.45, 0.4, 0.57, 0.42))], near: rate.box), isNull);
      // the windows one under the other
      final under = [at('1.250', 0.5, cy: 0.4), at('220.00', 0.5, cy: 0.5), at('275.00', 0.5, cy: 0.6)];
      expect(askodoxLivePick(under, near: under[0].box), '1.250');
      expect(askodoxLivePick(under.sublist(1), near: under[0].box), isNull);
    });

    test('shown after two equal reads; a changing scale shows no old number', () {
      final s = AskodoxLiveScale()..read('3.605');
      expect(s.shown, '');
      s.read('3.605');
      expect((s.shown, s.decimals), ('3.605', 3));
      s.read('1200');
      expect(s.shown, '');
      s.read('1200');
      expect(s.shown, '1.200');
      for (var i = 0; i < 3; i++) {
        s.read(null);
      }
      expect(s.shown, '');
    });

    test('another scale: its own count of digits; a wrong first learning heals by itself', () {
      final s = AskodoxLiveScale()
        ..read('3.605')
        ..read('3.605')
        ..read('25.50');
      expect((s.shown, s.decimals), ('3.605', 3), reason: 'one miss changes nothing');
      s.forget();
      s
        ..read('25.50')
        ..read('25.50');
      expect((s.shown, s.decimals), ('25.50', 2));
      s.clear();
      expect(s.decimals, 2, reason: 'a new look from the same spot is the same scale');
      for (var i = 0; i < 6; i++) {
        s.read('3.605'); // the scale really has three
      }
      s
        ..read('3.605')
        ..read('3.605');
      expect(s.shown, '3.605');
    });

    test('below zero = the tray was lifted off: an empty scale, no number, and not "unreadable"', () {
      final s = AskodoxLiveScale();
      for (var i = 0; i < 9; i++) {
        s.read('-0.350');
      }
      expect((s.shown, s.stands, s.unread), ('', '0.000', false));
      s
        ..read('1.200')
        ..read('1.200');
      expect((s.shown, s.stands), ('1.200', '1.200'));
    });

    test('never readable is told, until the next picture', () {
      final s = AskodoxLiveScale();
      for (var i = 0; i < 6; i++) {
        s.read('');
      }
      expect(s.unread, isTrue);
      s.clear();
      expect(s.unread, isFalse);
    });
  });


  test('the cut picture is the part he sees, upright', () {
    // a 4 x 2 sensor picture that lies on its side (90): left half dark, right half light -> upright the TOP is dark
    final y = Uint8List.fromList([0, 0, 200, 200, 0, 0, 200, 200]);
    final grey = Uint8List.fromList(List.filled(4, 128));
    final f = AskodoxAiYuv(y, grey, grey, 4, 2, 4, 2, 1, rotate: 90);
    final pic = askodoxLiveCut(f, whole, 99);
    expect((pic.width, pic.height), (2, 4));
    expect(pic.getPixel(0, 0).r, lessThan(40));
    expect(pic.getPixel(0, 3).r, greaterThan(150));
    final low = askodoxLiveCut(f, const AskodoxEyesBox(0, 0.5, 1, 1), 99);
    expect((low.width, low.height), (2, 2));
    expect(low.getPixel(0, 0).r, greaterThan(150));
    expect(math.max(low.width, 1), 2);
  });
}
