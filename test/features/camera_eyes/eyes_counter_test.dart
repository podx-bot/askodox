import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_budget.dart';
import 'package:podx/features/camera_eyes/eyes_counter.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_spots.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Counter camera (design docs/designs/counter-camera, binding 13): goods put down on the bill counter and left still
// = ONE picture; the same goods lying there = no second picture; more goods added = a new picture.

final _empty = List<int>.filled(40, 100);
List<int> _goods(int n) => [for (var i = 0; i < 40; i++) i < n ? 200 : 100];

void main() {
  final t0 = DateTime(2026, 12, 18, 10);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('an empty counter never asks', () {
    final h = AskodoxCounterHandover();
    for (var i = 0; i < 10; i++) {
      expect(h.feed(_empty, _empty, at(i * 500)), isFalse);
    }
  });

  test('goods put down and left still: one picture after 1.5 s, not again while they lie there', () {
    final h = AskodoxCounterHandover();
    expect(h.feed(_empty, _goods(20), at(0)), isFalse); // just put down (moving)
    expect(h.feed(_empty, _goods(20), at(500)), isFalse);
    expect(h.feed(_empty, _goods(20), at(1000)), isFalse);
    expect(h.feed(_empty, _goods(20), at(1600)), isTrue);
    for (var i = 4; i < 12; i++) {
      expect(h.feed(_empty, _goods(20), at(i * 500)), isFalse);
    }
    expect(h.snaps, 1);
  });

  test('more goods added: a new picture, but not within 4 s of the last', () {
    final h = AskodoxCounterHandover();
    h.feed(_empty, _goods(10), at(0));
    expect(h.feed(_empty, _goods(10), at(1600)), isTrue);
    h.feed(_empty, _goods(25), at(2000)); // a second item put down
    expect(h.feed(_empty, _goods(25), at(3600)), isFalse); // still, but only 2 s after the first picture
    expect(h.feed(_empty, _goods(25), at(5700)), isTrue);
    expect(h.snaps, 2);
  });

  test('the counter emptied, then the same goods again: asked again', () {
    final h = AskodoxCounterHandover();
    h.feed(_empty, _goods(20), at(0));
    expect(h.feed(_empty, _goods(20), at(1600)), isTrue);
    h.feed(_empty, _empty, at(6000));
    h.feed(_empty, _empty, at(8000)); // seen empty
    h.feed(_empty, _goods(20), at(10000));
    expect(h.feed(_empty, _goods(20), at(11600)), isTrue);
  });

  test('a picture that could not be sent is tried again on the next still look', () {
    final h = AskodoxCounterHandover();
    h.feed(_empty, _goods(20), at(0));
    expect(h.feed(_empty, _goods(20), at(1600)), isTrue);
    h.forget();
    expect(h.feed(_empty, _goods(20), at(3000)), isFalse); // inside the 4 s gap
    expect(h.feed(_empty, _goods(20), at(6000)), isTrue);
  });

  test('a busy counter that never empties still asks for each new state', () {
    final h = AskodoxCounterHandover();
    var t = 0;
    for (final n in [8, 16, 24, 32]) {
      h.feed(_empty, _goods(n), at(t));
      t += 2000;
      expect(h.feed(_empty, _goods(n), at(t)), isTrue, reason: '$n cells');
      t += 3000;
    }
  });

  test('the counter spot keeps its PIN pad box and needs regular looks', () {
    const spot = AskodoxEyesSpot(
        id: 'c1', place: 'counter_bill', box: askodoxCounterDefaultBox, mask: AskodoxEyesBox(0.7, 0.6, 0.9, 0.8));
    final back = AskodoxEyesSpot.fromJson(spot.toJson())!;
    expect(back.mask!.l, 0.7);
    expect(back.dwell, isTrue);
    expect(back.copyWith(clearMask: true).mask, isNull);
    expect(askodoxEyesCamNeedsPace(const AskodoxEyesCam(no: 0, place: 'counter', spots: [spot])), isTrue);
  });

  test('the picture is cut a little wider than the counter, never outside the picture', () {
    final g = askodoxCounterGrow(const AskodoxEyesBox(0.05, 0.2, 0.95, 0.6));
    expect(g.l, 0.0);
    expect(g.r, 1.0);
    expect(g.t, closeTo(0.16, 1e-9));
    expect(g.b, closeTo(0.64, 1e-9));
  });
}
