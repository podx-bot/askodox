import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_spots.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Camera eyes phase 2 (owner 2026-12-11, docs/designs/camera-eyes-2): spots, taken / free from the empty picture,
// the sales scale, one scale doing both jobs, the working day after midnight, sales boxes and the runner end to end.

const _w = askodoxEyesGridW, _h = askodoxEyesGridH;

/// A grid of [base] grey with a bright square of [size] cells at ([col], [row]).
List<int> _grid({int base = 80, int? col, int row = 10, int size = 8, int value = 220}) {
  final g = List<int>.filled(_w * _h, base);
  if (col != null) {
    for (var y = row; y < row + size && y < _h; y++) {
      for (var x = col; x < col + size && x < _w; x++) {
        g[y * _w + x] = value;
      }
    }
  }
  return g;
}

const _tableBox = AskodoxEyesBox(0.25, 0.25, 0.5, 0.6); // cells x 12..24, y 8..20

void main() {
  group('spots', () {
    test('a phase 1 camera keeps its zone and display as spots, and new spots survive a save', () {
      final old = AskodoxEyesCam.fromJson({
        'no': 2,
        'place': 'counter_scale',
        'zone': [0.2, 0.3, 0.8, 0.95],
        'display': [0.1, 0.1, 0.3, 0.2],
        'decimals': 3,
      })!;
      final spots = old.allSpots;
      expect([for (final s in spots) '${s.id}:${s.place}'], ['z:counter', 'd:counter_scale']);
      expect(spots.last.sales, isTrue);
      expect(spots.last.decimals, 3);
      final unload = AskodoxEyesCam.fromJson({
        'no': 1,
        'place': 'unload',
        'display': [0.1, 0.1, 0.3, 0.2]
      })!;
      expect(unload.allSpots.single.place, 'unload');
      expect(unload.allSpots.single.sales, isFalse);

      final cam = AskodoxEyesCam(no: 3, place: 'table', spots: [
        AskodoxEyesSpot(id: 'ab12', place: 'table', box: _tableBox, ref: List.filled(12 * 12, 90), tableId: 'T1'),
      ]);
      final back = AskodoxEyesCam.fromJson(cam.toJson())!;
      expect(back.spots.single.tableId, 'T1');
      expect(back.spots.single.ref, hasLength(144));
      // a broken empty picture is dropped (the spot asks again), not a crash
      final broken = AskodoxEyesSpot.fromJson({
        'id': 'x',
        'place': 'table',
        'box': [0, 0, 0.5, 0.5],
        'ref': '%%'
      });
      expect(broken!.ref, isNull);
      expect(askodoxEyesSpotId(math.Random(1), const ['abcd']), hasLength(4));
    });

    test('setup edits: a phase 1 zone becomes a saved spot when changed, removing it clears the old zone', () {
      final cam = AskodoxEyesCam(no: 1, place: 'counter', zone: const AskodoxEyesBox(0.2, 0.3, 0.8, 0.95));
      final z = cam.allSpots.single;
      final moved = cam.withSpot(z.copyWith(box: _tableBox, ref: List.filled(144, 80)));
      expect(moved.allSpots, hasLength(1)); // the saved 'z' replaces the phase 1 one
      expect(moved.allSpots.single.box.l, 0.25);
      final gone = moved.withoutSpot('z');
      expect(gone.allSpots, isEmpty);
      expect(gone.zone, isNull);
      var full = const AskodoxEyesCam(no: 2, place: 'table');
      for (var i = 0; i < 14; i++) {
        full = full.withSpot(AskodoxEyesSpot(id: 't$i', place: 'table', box: _tableBox));
      }
      expect(full.spots, hasLength(askodoxEyesSpotMax));
    });

    test('a spot is taken after 6 s, free after 20 s, a person sitting still stays taken, light changes do not count',
        () {
      final spot = AskodoxEyesSpot(id: 't', place: 'table', box: _tableBox);
      final w = AskodoxEyesSpotWatch(spot);
      final t0 = DateTime(2026, 12, 11, 13);
      // no empty picture yet: nothing
      expect(w.feed(_grid(col: 14), const [], t0).started, isFalse);
      w.takeReference(_grid());
      expect(w.ready, isTrue);
      // the whole picture gets brighter (sun): still free
      for (var s = 0; s < 30; s += 2) {
        w.feed(_grid(base: 140), const [], t0.add(Duration(seconds: s)));
      }
      expect(w.busy, isFalse);
      // someone sits down and stays still for a long time
      var started = 0;
      AskodoxEyesVisit? visit;
      var t = t0.add(const Duration(minutes: 1));
      for (var s = 0; s < 600; s += 2) {
        final c = w.feed(_grid(col: 14), const [], t.add(Duration(seconds: s)));
        if (c.started) started++;
        if (c.ended != null) visit = c.ended;
        if (s == 4) expect(w.busy, isFalse); // not yet 6 s
      }
      expect(started, 1);
      expect(w.busy, isTrue); // sitting still is not background here
      expect(visit, isNull);
      t = t.add(const Duration(seconds: 600));
      for (var s = 0; s < 30; s += 2) {
        final c = w.feed(_grid(), const [], t.add(Duration(seconds: s)));
        if (c.ended != null) visit = c.ended;
      }
      expect(w.busy, isFalse);
      expect(visit, isNotNull);
      expect(visit!.seconds, closeTo(600, 4));
    });

    test('a visit shorter than 8 s is dropped', () {
      final w = AskodoxEyesSpotWatch(AskodoxEyesSpot(id: 'q', place: 'queue', box: _tableBox))..takeReference(_grid());
      final t0 = DateTime(2026, 12, 11, 13);
      final ends = <AskodoxEyesVisit>[];
      for (var s = 0; s <= 6; s++) {
        final c = w.feed(_grid(col: 14), const [], t0.add(Duration(seconds: s)));
        if (c.ended != null) ends.add(c.ended!);
      }
      expect(w.busy, isTrue);
      for (var s = 7; s < 40; s++) {
        final c = w.feed(_grid(), const [], t0.add(Duration(seconds: s)));
        if (c.ended != null) ends.add(c.ended!);
      }
      expect(ends, isEmpty);
    });
  });

  group('sales scale', () {
    test('the last settled value before zero is one sale: top-up, live then dressed, misreads skipped', () {
      final s = AskodoxEyesSaleScale(maxKg: 50);
      final t = DateTime(2026, 12, 11, 10);
      final sales = <AskodoxEyesSale>[];
      void feed(List<double?> values) {
        for (final v in values) {
          final out = s.feed(v, t);
          if (out != null) sales.add(out);
        }
      }

      feed([0.0, 1.0, 1.0, 1.0, 1.3, 1.3, 1.3, 0.0]); // top-up
      feed([2.1, 2.1, 2.1, 1.6, 1.6, 1.6, 0.01]); // live bird, then the dressed meat
      feed([null, 88.0, 88.0, 88.0, 0.0]); // over the limit: a misread
      feed([0.4, 0.5, 0.4, 0.0]); // never steady: no sale
      expect([for (final x in sales) x.kg], [1.3, 1.6]);
      expect(sales.first.grams, 1300);
      s.feed(0.75, t);
      s.feed(0.75, t);
      s.feed(0.75, t);
      expect(s.holding, isTrue);
      expect(s.flush()!.kg, 0.75);
      expect(AskodoxEyesSaleScale(maxKg: 500).feed(88, t), isNull);
    });

    test('one scale: a delivery is an arrival, a customer sale is a sale', () {
      expect(askodoxEyesIsArrival(12, unloadingRecently: true), isTrue);
      expect(askodoxEyesIsArrival(1.2, unloadingRecently: true), isFalse);
      expect(askodoxEyesIsArrival(1.2, unloadingRecently: true, arrivalWeighings: 3), isTrue);
      expect(askodoxEyesIsArrival(12, unloadingRecently: false), isFalse);
    });

    test('a full sales box stays under 16,000 sealed characters; boxes go one day at a time', () async {
      final spots = [
        for (var i = 0; i < 12; i++)
          AskodoxEyesSpot(
              id: 's$i',
              place: 'counter_scale',
              box: _tableBox,
              digits: _tableBox,
              productId: 'p' * 36,
              productName: 'కోడి మాంసం skinless $i'),
      ];
      final pending = [
        for (var i = 0; i < 350; i++) [20261211, 86399 + 20000, 499999, i % 12],
        [20261212, 100, 1000, 0],
      ];
      final (payload, n) = askodoxEyesNextSalesBox(pending, spots)!;
      expect(n, askodoxEyesSalesPerBox);
      expect(payload['day'], '2026-12-11');
      final box = await askodoxEyesSeal(payload, keyB64: askodoxEyesNewKey(), businessId: 'B' * 36, seq: 999999);
      expect(box.length, lessThan(16000));
      final (next, m) = askodoxEyesNextSalesBox(pending.sublist(n), spots)!;
      expect(m, 50);
      expect(next['day'], '2026-12-11');
      expect(askodoxEyesNextSalesBox(pending.sublist(350), spots)!.$1['day'], '2026-12-12');
    });

    test('unsent sales are kept on the phone (at most 3000)', () {
      final phone = AskodoxEyesPhone(pendingSales: [
        for (var i = 0; i < 3100; i++) [20261211, i, 100, 0]
      ]);
      final back = AskodoxEyesPhone.fromJson(phone.toJson());
      expect(back.pendingSales, hasLength(askodoxEyesPendingMax));
      expect(back.pendingSales.last[1], 3099); // the newest kept
    });
  });

  group('working day', () {
    test('a shop closing after midnight keeps its night after the closing and its sales on its own day', () {
      // closes 01:30, opens 07:00
      final night = askodoxEyesNightWindow('01:30', '07:00', DateTime(2026, 12, 12, 0, 45))!;
      expect(night.$1, DateTime(2026, 12, 12, 1, 30));
      expect(askodoxEyesInNight('01:30', '07:00', DateTime(2026, 12, 12, 0, 45)), isFalse); // still selling
      expect(askodoxEyesInNight('01:30', '07:00', DateTime(2026, 12, 12, 3)), isTrue);
      expect(askodoxEyesInNight('01:30', '07:00', DateTime(2026, 12, 11, 23)), isFalse);
      final day = askodoxEyesBusinessDay('01:30', '07:00', DateTime(2026, 12, 12, 0, 45))!;
      expect(day.day, '2026-12-11');
      expect(day.from, DateTime(2026, 12, 11, 7));
      expect(day.to, DateTime(2026, 12, 12, 1, 30));
      // the usual 22:00 -> 06:00 is unchanged
      final usual = askodoxEyesBusinessDay('22:00', '06:00', DateTime(2026, 12, 11, 14))!;
      expect(usual.day, '2026-12-11');
      expect(usual.from, DateTime(2026, 12, 11, 6));
      expect(usual.to, DateTime(2026, 12, 11, 22));
      expect(askodoxEyesInNight('22:00', '06:00', DateTime(2026, 12, 12, 2)), isTrue);
      // the morning belongs to the new day, the night to the day that just ended
      final morning = askodoxEyesBusinessDay('22:00', '06:00', DateTime(2026, 12, 11, 9, 30))!;
      expect(morning.day, '2026-12-11');
      expect(morning.to, DateTime(2026, 12, 11, 22));
      expect(askodoxEyesBusinessDay('22:00', '06:00', DateTime(2026, 12, 12, 3))!.day, '2026-12-11');
      expect(askodoxEyesBusinessDay('01:30', '07:00', DateTime(2026, 12, 12, 10))!.day, '2026-12-12');
      expect(askodoxEyesBusinessDay('01:30', '07:00', DateTime(2026, 12, 12, 3))!.day, '2026-12-11');
    });

    test('the shop opened once a day', () {
      final d = AskodoxEyesDayWatch();
      expect(d.moved('2026-12-11', DateTime(2026, 12, 11, 8, 52)), isTrue);
      expect(d.moved('2026-12-11', DateTime(2026, 12, 11, 21, 10)), isFalse);
      expect(d.opened, DateTime(2026, 12, 11, 8, 52));
      expect(d.closed, DateTime(2026, 12, 11, 21, 10));
      expect(d.moved('2026-12-12', DateTime(2026, 12, 12, 9)), isTrue);
    });
  });

  group('tables + nudge', () {
    test('a table taken 60 s after 2 minutes free is "sat"; the camera\'s sitting free for 3 minutes is "left"', () {
      final w = AskodoxEyesSpotWatch(AskodoxEyesSpot(id: 't', place: 'table', box: _tableBox, tableId: 'T1'))
        ..takeReference(_grid());
      final rule = AskodoxEyesTableRule();
      final t0 = DateTime(2026, 12, 11, 13);
      final steps = <String>[];
      void run(int from, int to, List<int> grid) {
        for (var s = from; s < to; s += 2) {
          final now = t0.add(Duration(seconds: s));
          w.feed(grid, const [], now);
          final step = rule.step(w, now);
          if (step != null) {
            steps.add(step);
            if (step == 'sat') rule.sat = true;
          }
        }
      }

      run(0, 150, _grid()); // free 2.5 minutes
      run(150, 300, _grid(col: 14)); // taken
      expect(steps, ['sat']);
      run(300, 420, _grid()); // free 2 minutes: not yet
      expect(steps, ['sat']);
      run(420, 520, _grid());
      expect(steps, ['sat', 'left']);
      // someone walking past (taken < 60 s) after a short free spell: nothing
      run(520, 560, _grid(col: 14));
      run(560, 600, _grid());
      expect(steps, ['sat', 'left']);
    });

    test('people waiting at the counter with nobody at the staff spot', () {
      final counter = AskodoxEyesSpotWatch(AskodoxEyesSpot(id: 'c', place: 'counter', box: _tableBox))
        ..takeReference(_grid());
      final staff =
          AskodoxEyesSpotWatch(AskodoxEyesSpot(id: 's', place: 'staff', box: const AskodoxEyesBox(0.7, 0.1, 0.9, 0.3)))
            ..takeReference(_grid());
      final t0 = DateTime(2026, 12, 11, 13);
      final crowd = [
        for (var i = 0; i < 3; i++) AskodoxEyesBlob(0.3 + i * 0.05, 0.4, 4, 0.01),
      ];
      for (var s = 0; s < 300; s += 2) {
        counter.feed(_grid(col: 14), crowd, t0.add(Duration(seconds: s)));
        staff.feed(_grid(), const [], t0.add(Duration(seconds: s)));
      }
      final now = t0.add(const Duration(seconds: 300));
      expect(askodoxEyesCounterWait([counter], [staff], now), isTrue);
      expect(askodoxEyesCounterWait([counter], const [], now), isFalse); // no staff spot: no nudge
    });
  });

  group('runner', () {
    test('counter-scale sales are kept, sent in a sales box, and the day ends with one report', () async {
      final boxes = <(String, bool, String?)>[];
      AskodoxEyesPhone? saved;
      final reads = <double?>[];
      var grid = _grid();
      var now = DateTime.utc(2026, 12, 11, 4); // 09:30 IST
      final phone = AskodoxEyesPhone(
        secret: 's',
        practiceDone: '2026-12-01',
        cams: [
          AskodoxEyesCam(no: 0, place: 'counter_scale', night: false, spots: [
            AskodoxEyesSpot(
                id: 'sc',
                place: 'counter_scale',
                box: _tableBox,
                digits: const AskodoxEyesBox(0.6, 0.1, 0.8, 0.2),
                productId: 'P1',
                productName: 'Chicken',
                ref: List.filled(12 * 12, 80)),
          ]),
        ],
      );
      final key = askodoxEyesNewKey();
      final runner = AskodoxEyesRunner(
        businessId: 'B1',
        phone: phone,
        keyB64: key,
        nightFrom: '22:00',
        nightTo: '06:00',
        clock: () => now,
        io: AskodoxEyesRunnerIo(
          picture: (cam, {bool sub = true}) async => [1],
          grey: (jpeg, w, h) async => grid,
          readDisplay: (jpeg, box, decimals) async => reads.isEmpty ? 0.0 : reads.removeAt(0),
          crop: (jpeg, box) => null,
          ask: (b64, decimals) async => null,
          putBox: (box, {bool news = false, String? hint}) async {
            boxes.add((box, news, hint));
            return true;
          },
          alert: (name) async {},
          alive: (from, to) async => null,
          savePhone: (p) async => saved = p,
        ),
      );
      Future<void> step(int seconds) async {
        await runner.tick();
        now = now.add(Duration(seconds: seconds));
      }

      await step(2); // background
      grid = _grid(col: 14); // a hand at the scale
      reads.addAll([1.25, 1.25, 1.25]);
      for (var i = 0; i < 4; i++) {
        await step(2);
      }
      grid = _grid();
      reads.addAll([0.0]);
      await step(2);
      await step(2);
      expect(saved!.pendingSales, hasLength(1));
      expect(saved!.pendingSales.single[2], 1250);
      // five minutes later the sale goes in a sales box and leaves the phone
      now = now.add(const Duration(minutes: 6));
      await step(2);
      expect(saved!.pendingSales, isEmpty);
      // past 22:00 IST the day report goes once
      now = DateTime.utc(2026, 12, 11, 16, 40);
      await step(2);
      await step(2);
      final opened = <Map<String, Object?>>[];
      for (final b in boxes) {
        opened.add((await askodoxEyesOpen(b.$1, keyB64: key, businessId: 'B1')).payload!);
      }
      final sales = opened.firstWhere((p) => p['t'] == 'sales');
      expect(sales['day'], '2026-12-11');
      expect((sales['s'] as List).single, [isA<int>(), 1250, 0]);
      expect((sales['spots'] as List).single, {'ix': 0, 'product_id': 'P1', 'product_name': 'Chicken'});
      expect(opened.where((p) => p['t'] == 'open'), hasLength(1));
      final day = opened.where((p) => p['t'] == 'day').toList();
      expect(day, hasLength(1));
      expect(day.single['sales_n'], 1);
      expect(day.single['sales_g'], 1250);
      expect(boxes.where((b) => b.$3 == 'day_report'), hasLength(1));
    });
  });
}
