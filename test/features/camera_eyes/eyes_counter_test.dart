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

  // ---- board 11: moving goods, each numbered, counted once after the line
  List<int> frame(List<int> lefts) {
    final c = List<int>.filled(40, 100); // a zone 10 cells across, 4 down
    for (final l in lefts) {
      for (final y in [1, 2]) {
        for (final x in [l, l + 1]) {
          c[y * 10 + x] = 200;
        }
      }
    }
    return c;
  }

  final flat = List<num>.filled(40, 100);

  test('blobs: each thing on the counter is one blob with its own centre', () {
    final b = askodoxCounterBlobs(flat, frame([0, 6]), 10);
    expect(b.length, 2);
    expect(b.first.$1, closeTo(0.1, 1e-9));
    expect(askodoxCounterBlobs(flat, frame([]), 10), isEmpty);
    expect(askodoxCounterCols(const AskodoxEyesBox(0.25, 0, 0.75, 1), 48), 24);
  });

  test('things slid across the line are counted once each, also when one joins the pile', () {
    final m = AskodoxCounterMoving();
    var ms = 0;
    void look(List<int> lefts) {
      m.feed(flat, frame(lefts), 10, at(ms));
      ms += 500;
    }

    for (final x in [0, 2, 4, 6, 8, 8, 8]) {
      look([x]);
    }
    expect(m.crossed, 1, reason: 'counted only after it was seen past the line twice');
    look([0, 8]);
    look([2, 8]);
    look([4, 8]); // past the line once ...
    look([6]); // ... then it joined the pile (one blob): still counted, once
    look([6]);
    expect(m.crossed, 2);
    expect(m.numbered, 2);
    expect(m.due(at(ms)), isFalse, reason: 'goods may still be coming');
    expect(m.due(at(ms + 4000)), isTrue);
    expect(m.take(), 2);
    expect(m.crossed, 0);
    look([6]);
    look([6]);
    expect(m.crossed, 0, reason: 'the same pile is never counted again');
  });

  test('a hand going back across the line is not a second thing', () {
    final m = AskodoxCounterMoving();
    var ms = 0;
    void look(List<int> lefts) {
      m.feed(flat, frame(lefts), 10, at(ms));
      ms += 500;
    }

    for (final x in [0, 2, 4, 6, 6, 4, 2, 0]) {
      look([x]);
    }
    for (var i = 0; i < 3; i++) {
      look([]);
    }
    for (final x in [8, 6, 4, 2, 0]) {
      look([x]);
    }
    expect(m.crossed, 1);
  });

  test('only product codes leave the phone, never the shop UPI QR', () {
    expect(askodoxCounterProductCodes(['8901234567890', 'upi://pay?pa=shop@ybl', '8901234567890', 'abc', ' 0123456 ']),
        ['8901234567890', '0123456']);
  });

  test('after the moving count took the picture, the same goods coming to rest are not asked again', () {
    final h = AskodoxCounterHandover();
    h.heldBy(at(0));
    expect(h.feed(_empty, _goods(20), at(0)), isFalse);
    expect(h.feed(_empty, _goods(20), at(500)), isFalse);
    expect(h.feed(_empty, _goods(20), at(2000)), isFalse);
    expect(h.feed(_empty, _goods(20), at(25000)), isFalse, reason: 'still the same goods');
    expect(h.feed(_empty, _goods(30), at(26000)), isFalse);
    expect(h.feed(_empty, _goods(30), at(26500)), isFalse);
    expect(h.feed(_empty, _goods(30), at(28000)), isTrue, reason: 'more goods added later get their own picture');
  });
}
