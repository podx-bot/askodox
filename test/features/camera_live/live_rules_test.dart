import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_ai/ai_detect.dart';
import 'package:podx/features/camera_ai/ai_frames.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_live/live_look.dart';
import 'package:podx/features/camera_live/live_pictures.dart';

/// The live look (owner 2026-12-27, docs/designs/live-camera section 8): the rules without a camera.
AskodoxAiThing thing(String label, double cx, double cy, {double w = 0.2, double h = 0.4, double score = 0.8}) =>
    AskodoxAiThing(label, score, cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2);

const whole = AskodoxEyesBox(0, 0, 1, 1);
final t0 = DateTime(2026, 12, 27, 19);
DateTime at(num seconds) => t0.add(Duration(milliseconds: (seconds * 1000).round()));

AskodoxLivePlace place(String key, String te, {String state = 'clear', AskodoxEyesBox? box = const AskodoxEyesBox(0.3, 0.3, 0.7, 0.6), bool sure = true}) =>
    AskodoxLivePlace(key, te, key, state: state, box: box, sure: sure, ask: ('ఇది $te కదా?', 'This is the $key, right?'),
        say: state == 'clear' ? ('', '') : ('$te $state', '$key $state'));

const missing = 'not_seen';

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
        ..grid(a)
        ..grid(a);
      expect(m.still(at(9)), isTrue);
      m.looked();
      m.grid([for (final v in a) v + 40]);
      expect(m.moved, isFalse);
      expect(m.still(at(9)), isTrue);
      m.grid(List<int>.generate(1536, (i) => ((i + 11) * 53) % 200));
      expect(m.moved, isTrue);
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
  });

  group('one question at a time', () {
    final scale = place('scale', 'కాటా'), cash = place('cashbox', 'గల్లా పెట్టె', box: const AskodoxEyesBox(0, 0.7, 0.3, 0.9));

    test('yes makes it his; it is not asked again in this opening, nor on another day when the look is sure', () {
      final talk = AskodoxLiveTalk()..looked([scale, cash]);
      expect(talk.question!.key, 'scale');
      talk.yes();
      expect(talk.question!.key, 'cashbox');
      talk.no();
      expect(talk.question, isNull);
      expect(talk.confirmed('scale'), isTrue);
      expect(talk.places.last.box, isNull, reason: 'no = the box goes');
      talk.looked([scale, cash]);
      expect(talk.question, isNull);
      expect(talk.known, {'scale'});

      final tomorrow = AskodoxLiveTalk(known: {'scale'})..looked([scale]);
      expect(tomorrow.question, isNull);
      expect(tomorrow.confirmed('scale'), isTrue);
      final unsure = AskodoxLiveTalk(known: {'scale'})..looked([place('scale', 'కాటా', sure: false)]);
      expect(unsure.question!.key, 'scale');
    });

    test('at most four questions in one opening; no answer is not an answer', () {
      final talk = AskodoxLiveTalk();
      final many = [for (var i = 0; i < 7; i++) place('p$i', 'వస్తువు$i', box: AskodoxEyesBox(i * 0.1, 0.1, i * 0.1 + 0.09, 0.2))];
      talk.looked(many);
      talk.unanswered();
      expect(talk.question, isNull);
      talk.looked(many);
      for (var i = 0; i < 4; i++) {
        expect(talk.question!.key, 'p$i');
        talk.yes();
      }
      expect(talk.question, isNull);
    });

    test('changed by hand: another name, another place; his box is not taken by a guess', () {
      final talk = AskodoxLiveTalk()..looked([scale, place('cashbox', 'గల్లా పెట్టె', state: missing, box: null)]);
      talk.fixed('cashbox', const AskodoxEyesBox(0.1, 0.1, 0.3, 0.3));
      expect(talk.confirmed('cashbox'), isTrue);
      expect(talk.places.first.box, isNull, reason: 'it was not the scale');
      talk.looked([place('scale', 'కాటా', state: missing, box: null), place('cashbox', 'గల్లా పెట్టె', sure: false)]);
      expect(talk.places.last.box, isNull);
      talk.looked([place('cashbox', 'గల్లా పెట్టె')]);
      expect(talk.places.single.box, isNotNull);
    });

    test('far: said once after the yes, written the second time, then another phone is offered once', () {
      final far = place('scale', 'కాటా', state: 'far');
      final talk = AskodoxLiveTalk()..looked([far]);
      expect(talk.advice, isNull, reason: 'first the question');
      talk.yes();
      expect((talk.advice!.state, talk.adviceNew), ('far', true));
      talk.looked([far]);
      expect((talk.advice!.state, talk.adviceNew), ('far', false));
      talk.looked([far]);
      expect(talk.offer!.key, 'scale');
      expect(talk.advice, isNull);
      talk.offerDone();
      talk.looked([far]);
      expect(talk.offer, isNull);
      talk.looked([scale]);
      expect(talk.advice, isNull);
    });

    test('never a list of what is out of view: only the scale nobody saw yet, or the thing he named', () {
      final none = [place('scale', 'కాటా', state: missing, box: null), place('door', 'తలుపు', state: missing, box: null)];
      final talk = AskodoxLiveTalk()..looked(none);
      expect(talk.advice!.key, 'scale');
      expect([for (final p in talk.out) p.key], ['scale', 'door']);
      talk.looked([cash, ...none]);
      talk.yes();
      expect(talk.advice, isNull, reason: 'he is showing the cash box now');
      talk.looked(none, want: 'door');
      expect(talk.advice!.key, 'door');
    });

    test('the thing his words name', () {
      final talk = AskodoxLiveTalk()..looked([scale, cash]);
      expect(talk.named('కాటా ఎక్కడ')!.key, 'scale');
      expect(talk.named('అది గల్లా పెట్టె', not: 'scale')!.key, 'cashbox');
      expect(talk.named('కాటా కాదు, గల్లా పెట్టె', not: 'scale')!.key, 'cashbox');
      expect(talk.named('ఈ రోజు సేల్స్ ఎంత'), isNull);
    });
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
      expect(askodoxLivePick(windows, near: const AskodoxEyesBox(0.22, 0.5, 0.33, 0.55)), isNull, reason: 'between two windows');
      expect(askodoxLivePick(windows), isNull);
      expect(askodoxLivePick([line('KERN', 0.1, 0.5, 0.05)], near: at), isNull);
      expect(askodoxLivePick([print], near: at), isNull, reason: 'the small print is never the weight, also when nothing else is read');
      expect(askodoxLivePick([line('0.005', 0.1, 0.7, 0.01)], near: at), isNull);
      expect(askodoxLivePick([line('0.125 kg', 0.1, 0.5, 0.05)], near: at), '0.125');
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

  group('what happens, in one line', () {
    test('came, weighed, empty, gone; seen long enough before it is written', () {
      final e = AskodoxLiveEvents();
      var s = 0;
      void people(int n, int looks) {
        for (var i = 0; i < looks; i++) {
          e.people(n, at(s++), turned: false);
        }
      }

      people(0, 5);
      expect(e.rows, isEmpty);
      people(1, 2);
      expect(e.rows, isEmpty);
      people(1, 1);
      expect(e.rows.first.line(true), 'ఒకరు వచ్చారు');
      e.scale('3.605', at(s));
      expect(e.rows.first.line(false), 'Goods on the scale: 3.605');
      e.scale('0.000', at(s));
      expect(e.rows.first.line(true), 'తూచడం అయింది, కాటా ఖాళీ (3.605)');
      people(0, 4);
      expect(e.rows.first.kind, 'weighed', reason: 'a missed look is not "gone"');
      people(0, 1);
      expect(e.rows.first.line(true), 'ఇప్పుడు ఎవరూ లేరు');
      expect(e.rows.length, 3);
    });

    test('turning the phone to where people stand is not "came"', () {
      final e = AskodoxLiveEvents();
      for (var i = 0; i < 5; i++) {
        e.people(0, at(i), turned: false);
      }
      for (var i = 5; i < 9; i++) {
        e.people(3, at(i), turned: true);
      }
      expect(e.rows.single.line(false), '3 people are here');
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
