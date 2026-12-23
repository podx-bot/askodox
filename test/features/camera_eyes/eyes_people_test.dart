import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_ai/ai_detect.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_people.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_spots.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Camera eyes phase 3 G (docs/designs/camera-eyes-3): people counts with the on-phone AI. Counts only, never who.
// Made-up data only.

const _w = askodoxEyesGridW, _h = askodoxEyesGridH;
const _queue = AskodoxEyesBox(0.25, 0.25, 0.5, 0.6); // cells x 12..24, y 8..20

List<int> _grid({int? col, int row = 10, int size = 8}) {
  final g = List<int>.filled(_w * _h, 80);
  if (col != null) {
    for (var y = row; y < row + size && y < _h; y++) {
      for (var x = col; x < col + size && x < _w; x++) {
        g[y * _w + x] = 220;
      }
    }
  }
  return g;
}

void main() {
  test('the AI sees the spot with a margin; only people whose middle is inside the spot count', () {
    final crop = askodoxEyesPeopleCrop(_queue);
    expect(crop.l, closeTo(0.2, 1e-9));
    expect(crop.t, closeTo(0.18, 1e-9));
    expect(crop.r, closeTo(0.55, 1e-9));
    expect(crop.b, closeTo(0.67, 1e-9));
    final edge = askodoxEyesPeopleCrop(const AskodoxEyesBox(0, 0.9, 0.3, 1));
    expect([edge.l, edge.b], [0, 1]);

    const things = [
      AskodoxAiThing('person', 0.9, 0.3, 0.2, 0.5, 0.8), // middle (0.4, 0.5) of the crop -> inside
      AskodoxAiThing('person', 0.7, 0.6, 0.3, 0.8, 0.9), // inside
      AskodoxAiThing('person', 0.8, 0.0, 0.0, 0.1, 0.2), // in the margin only
      AskodoxAiThing('person', 0.3, 0.4, 0.4, 0.6, 0.6), // too unsure
      AskodoxAiThing('chair', 0.9, 0.4, 0.4, 0.6, 0.6),
    ];
    expect(askodoxEyesPeopleIn(things, crop, _queue), 2);
  });

  test('the AI runs only with its file loaded, a cool phone and a good battery', () {
    expect(askodoxEyesPeopleOk(loaded: true, heat: 0, lowBattery: false), isTrue);
    expect(askodoxEyesPeopleOk(loaded: false, heat: 0, lowBattery: false), isFalse);
    expect(askodoxEyesPeopleOk(loaded: true, heat: 1, lowBattery: false), isFalse);
    expect(askodoxEyesPeopleOk(loaded: true, heat: 0, lowBattery: true), isFalse);
  });

  test('a visit keeps the larger of the AI count and the rough count; nothing while free', () {
    final w = AskodoxEyesSpotWatch(const AskodoxEyesSpot(id: 'q', place: 'queue', box: _queue))..takeReference(_grid());
    final t0 = DateTime(2026, 12, 13, 13);
    w.seen(5);
    expect(w.peakNow, 0);
    for (var s = 0; s <= 15; s++) {
      w.feed(_grid(col: 14), const [], t0.add(Duration(seconds: s)));
    }
    expect(w.busy, isTrue);
    w.seen(3);
    w.seen(2);
    expect(w.peakNow, 3);
    AskodoxEyesVisit? visit;
    for (var s = 16; s < 50; s++) {
      visit ??= w.feed(_grid(), const [], t0.add(Duration(seconds: s))).ended;
    }
    expect(visit!.peak, 3);
  });

  test('runner: a taken, moving queue spot is counted by the AI once every 10 s; the day keeps that count', () async {
    var now = DateTime.utc(2026, 12, 13, 5); // 10:30 AM IST
    var grid = _grid();
    final asked = <(int, AskodoxEyesBox)>[];
    final runner = AskodoxEyesRunner(
      businessId: 'B1',
      phone: AskodoxEyesPhone(
        secret: 's',
        practiceDone: '2026-12-01',
        cams: [
          AskodoxEyesCam(no: 0, place: 'floor', night: false, spots: [
            AskodoxEyesSpot(id: 'q', place: 'queue', box: _queue, ref: List.filled(12 * 12, 80)),
          ]),
        ],
      ),
      keyB64: askodoxEyesNewKey(),
      nightFrom: '22:00',
      nightTo: '06:00',
      clock: () => now,
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) async => [1],
        grey: (jpeg, w, h) async => grid,
        readDisplay: (jpeg, box, decimals) async => null,
        crop: (jpeg, box) => null,
        ask: (b64, decimals) async => null,
        putBox: (box, {bool news = false, String? hint}) async => true,
        alert: (name) async {},
        alive: (from, to) async => null,
        savePhone: (p) async {},
        people: (cam, box) async {
          asked.add((cam, box));
          return 4;
        },
      ),
    );
    Future<void> step() async {
      await runner.tick();
      now = now.add(const Duration(seconds: 2));
    }

    await step(); // background
    // people waiting (moving a little) for 30 s
    for (var i = 0; i < 15; i++) {
      grid = _grid(col: i.isEven ? 14 : 15);
      await step();
    }
    expect(asked.length, inInclusiveRange(2, 3));
    expect(asked.first.$1, 0);
    expect(asked.first.$2, _queue);
    grid = _grid();
    for (var i = 0; i < 15; i++) {
      await step();
    }
    final row = runner.today.values.firstWhere((r) => r['place'] == 'queue');
    expect(row['visits'], 1);
    expect(row['zone'], 4);
  });

  test('runner: no AI on this phone -> never asked, the rough count as before', () async {
    var now = DateTime.utc(2026, 12, 13, 5);
    var grid = _grid();
    final runner = AskodoxEyesRunner(
      businessId: 'B1',
      phone: AskodoxEyesPhone(secret: 's', practiceDone: '2026-12-01', cams: [
        AskodoxEyesCam(no: 0, place: 'floor', night: false, spots: [
          AskodoxEyesSpot(id: 'q', place: 'queue', box: _queue, ref: List.filled(12 * 12, 80)),
        ]),
      ]),
      keyB64: askodoxEyesNewKey(),
      nightFrom: '22:00',
      nightTo: '06:00',
      clock: () => now,
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) async => [1],
        grey: (jpeg, w, h) async => grid,
        readDisplay: (jpeg, box, decimals) async => null,
        crop: (jpeg, box) => null,
        ask: (b64, decimals) async => null,
        putBox: (box, {bool news = false, String? hint}) async => true,
        alert: (name) async {},
        alive: (from, to) async => null,
        savePhone: (p) async {},
      ),
    );
    await runner.tick();
    for (var i = 0; i < 15; i++) {
      now = now.add(const Duration(seconds: 2));
      grid = _grid(col: i.isEven ? 14 : 15);
      await runner.tick();
    }
    grid = _grid();
    for (var i = 0; i < 15; i++) {
      now = now.add(const Duration(seconds: 2));
      await runner.tick();
    }
    final row = runner.today.values.firstWhere((r) => r['place'] == 'queue');
    expect(row['visits'], 1);
    expect(row['zone'], lessThanOrEqualTo(1));
  });

  group('crowd counting piece by piece (owner 2026-12-20)', () {
    test('pieces: 3 x 2 on a wide picture, 2 x 3 on a tall one, overlapping, covering the whole area', () {
      const area = AskodoxEyesBox(0, 0, 1, 1);
      final wide = askodoxEyesCrowdTiles(area, wide: true);
      final tall = askodoxEyesCrowdTiles(area, wide: false);
      expect(wide, hasLength(6));
      expect(tall, hasLength(6));
      for (final tiles in [wide, tall]) {
        expect(tiles.map((t) => t.l).reduce((a, b) => a < b ? a : b), closeTo(0, 1e-9));
        expect(tiles.map((t) => t.r).reduce((a, b) => a > b ? a : b), closeTo(1, 1e-9));
        expect(tiles.map((t) => t.b).reduce((a, b) => a > b ? a : b), closeTo(1, 1e-9));
      }
      expect(wide[1].l, lessThan(wide[0].r)); // neighbours overlap
      final inner = askodoxEyesCrowdTiles(const AskodoxEyesBox(0.2, 0.4, 0.6, 0.8), wide: true);
      expect(inner.first.l, closeTo(0.2, 1e-9));
      expect(inner.last.b, closeTo(0.8, 1e-9));
    });

    test('near people from the whole look, far ones from the pieces; a person cut by a piece or seen twice counts once',
        () {
      const area = AskodoxEyesBox(0, 0, 1, 1);
      final tiles = askodoxEyesCrowdTiles(area, wide: true);
      const near = AskodoxAiThing('person', 0.9, 0.4, 0.1, 0.6, 1.0); // a big person in front
      final pieces = [
        for (final t in tiles) (t, <AskodoxAiThing>[]),
      ];
      // piece 0 (top left): two small far people, and the near person's head cut by the piece's inner edge
      pieces[0].$2.addAll(const [
        AskodoxAiThing('person', 0.5, 0.1, 0.1, 0.2, 0.4),
        AskodoxAiThing('person', 0.3, 0.3, 0.1, 0.4, 0.4),
        AskodoxAiThing('person', 0.8, 0.85, 0.1, 1.0, 0.6), // touches the right edge it shares with piece 1
      ]);
      // piece 1 sees the same far person as piece 0 where they overlap
      final p0 = tiles[0], p1 = tiles[1];
      final sameX = (p0.l + 0.3 * (p0.r - p0.l) - p1.l) / (p1.r - p1.l), sameR = (p0.l + 0.4 * (p0.r - p0.l) - p1.l) / (p1.r - p1.l);
      if (sameX > 0) pieces[1].$2.add(AskodoxAiThing('person', 0.6, sameX, 0.1, sameR, 0.4));
      // a dog is never a person
      pieces[2].$2.add(const AskodoxAiThing('dog', 0.9, 0.2, 0.2, 0.4, 0.4));
      final people = askodoxEyesCrowdPeople(area, const [near], pieces);
      expect(people, hasLength(3)); // near + two far
    });

    test('no upper limit: dozens of small people across the pieces all count (the old cap was 50); a crowd lets half-hidden people count', () {
      const area = AskodoxEyesBox(0, 0, 1, 1);
      final tiles = askodoxEyesCrowdTiles(area, wide: true);
      final pieces = [
        for (final t in tiles)
          (
            t,
            [
              for (var i = 0; i < 25; i++)
                AskodoxAiThing('person', 0.5, 0.05 + (i % 5) * 0.18, 0.05 + (i ~/ 5) * 0.18, 0.05 + (i % 5) * 0.18 + 0.08,
                    0.05 + (i ~/ 5) * 0.18 + 0.12)
            ]
          ),
      ];
      // overlapping pieces see some people twice; keep only those in each piece's own part so the truth is clear
      final own = <(AskodoxEyesBox, List<AskodoxAiThing>)>[];
      var truth = 0;
      for (final (i, (t, things)) in pieces.indexed) {
        final col = i % 3, row = i ~/ 3;
        final keep = [
          for (final th in things)
            if ((col == 0 || th.l >= 0.3) && (row == 0 || th.t >= 0.3)) th
        ];
        truth += keep.length;
        own.add((t, keep));
      }
      expect(truth, greaterThan(50));
      expect(askodoxEyesCrowdPeople(area, const [], own), hasLength(truth));
      // a half-hidden person (score 0.25) counts only in a crowd (the whole look saw 3 or more)
      final hidden = [(tiles[0], const [AskodoxAiThing('person', 0.25, 0.1, 0.1, 0.2, 0.4)])];
      expect(askodoxEyesCrowdPeople(area, const [], hidden), isEmpty);
      final three = [
        for (final x in [0.7, 0.8, 0.9]) AskodoxAiThing('person', 0.9, x, 0.5, x + 0.05, 0.95),
      ];
      expect(askodoxEyesCrowdPeople(area, three, hidden), hasLength(4));
    });
  });
}
