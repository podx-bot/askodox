import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_one/camera_stays.dart';

/// Does a camera that stays still see (owner 2026-12-28, docs/designs/four-videos/camera_stays.md)?
const _n = askodoxEyesGridW * askodoxEyesGridH;

/// A shop: shelves and shadows. [seed] = another place; [light] = the same place in another light.
List<int> _shop({int seed = 1, double light = 1}) {
  final r = math.Random(seed);
  final shelves = [for (var i = 0; i < _n ~/ 8; i++) 20 + r.nextInt(200)];
  return [for (var i = 0; i < _n; i++) (shelves[i ~/ 8] * light).round().clamp(0, 255)];
}

List<int> _flat(int v) => [for (var i = 0; i < _n; i++) v + i % 3];

void main() {
  final t0 = DateTime(2026, 11, 15, 12);

  /// Feeds [grid] every 2 s for [seconds]; what it answered.
  List<String> feed(AskodoxEyesSight s, List<int> grid, int from, int seconds, {bool turns = false}) => [
        for (var i = 0; i < seconds; i += 2) s.feed(grid, t0.add(Duration(seconds: from + i)), turns: turns)
      ].where((a) => a.isNotEmpty).toList();

  test('covered is told once after a minute, and once when it sees again', () {
    final s = AskodoxEyesSight();
    expect(feed(s, _shop(), 0, 60), isEmpty);
    expect(feed(s, _flat(90), 60, 50), isEmpty, reason: 'somebody stood before it');
    expect(feed(s, _flat(90), 110, 300), ['covered']);
    expect(s.dark, isFalse);
    expect(feed(s, _shop(), 410, 60), ['back']);
  });

  test('a short cover, a customer, a light switched on: nothing is told', () {
    final s = AskodoxEyesSight();
    feed(s, _shop(), 0, 400);
    expect(feed(s, _flat(6), 400, 30), isEmpty);
    expect(feed(s, _shop(light: 1.15), 430, 200), isEmpty);
    final customer = _shop();
    for (var i = 0; i < _n ~/ 4; i++) {
      customer[i] = 130;
    }
    expect(feed(s, customer, 630, 200), isEmpty);
  });

  test('turned: only once its usual view is known, and a new place that stays becomes the view', () {
    final young = AskodoxEyesSight();
    feed(young, _shop(), 0, 60);
    expect(feed(young, _shop(seed: 9), 60, 200), isEmpty);
    final s = AskodoxEyesSight();
    feed(s, _shop(), 0, 400);
    expect(feed(s, _shop(seed: 9), 400, 200), ['turned']);
    expect(feed(s, _shop(seed: 9), 600, 1400), isEmpty);
    final ptz = AskodoxEyesSight();
    feed(ptz, _shop(), 0, 400);
    expect(feed(ptz, _shop(seed: 9), 400, 200, turns: true), isEmpty, reason: 'it goes back by itself');
  });

  test('a shop still dark in the morning is not a covered camera', () {
    final s = AskodoxEyesSight();
    expect(feed(s, _flat(4), 0, 600), isEmpty);
    expect(feed(s, _shop(), 600, 60), isEmpty);
  });

  group('the camera phone', () {
    final key = askodoxEyesNewKey();

    /// Runs the loop for [minutes] from [start]; the pictures of camera n come from [see]. Returns the opened boxes and their hints.
    Future<(List<Map<String, Object?>>, List<String?>)> run(
        List<AskodoxEyesCam> cams, DateTime start, int minutes, List<int> Function(int cam, Duration since) see) async {
      var now = start;
      final boxes = <String>[], hints = <String?>[];
      final runner = AskodoxEyesRunner(
          businessId: 'B1', phone: AskodoxEyesPhone(secret: 's', practiceDone: '2026-12-01', cams: cams), keyB64: key,
          nightFrom: '22:00', nightTo: '06:00', clock: () => now,
          io: AskodoxEyesRunnerIo(
            look: (cam, w, h) async => w == askodoxEyesGridW ? see(cam, now.difference(start)) : null,
            picture: (cam, {bool sub = true}) async => null,
            grey: (jpeg, w, h) async => null,
            readDisplay: (jpeg, box, decimals) async => null,
            crop: (jpeg, box) => null,
            ask: (b64, decimals) async => null,
            putBox: (box, {bool news = false, String? hint}) async {
              boxes.add(box);
              hints.add(hint);
              return true;
            },
            alert: (name) async {},
            alive: (from, to) async => null,
            savePhone: (p) async {},
          ));
      for (var i = 0; i < minutes * 12; i++) {
        await runner.tick();
        now = now.add(const Duration(seconds: 5));
      }
      final open = [for (final b in boxes) (await askodoxEyesOpen(b, keyB64: key, businessId: 'B1')).payload!];
      return ([for (final p in open) if (p['t'] == 'blind') p], [for (final h in hints) if (h == 'blind') h]);
    }

    // noon and nine in the evening in India, whatever zone this machine is in
    final noon = DateTime.utc(2026, 11, 15, 6, 30), nine = DateTime.utc(2026, 11, 15, 15, 30);
    const door = AskodoxEyesCam(no: 0, place: 'door', line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5), night: false);
    const guard = AskodoxEyesCam(no: 21, place: 'door', night: true);
    const afterFive = Duration(minutes: 6);

    test('one push when it is covered, a quiet line when it sees again; the owner book keeps both times', () async {
      final (boxes, hints) = await run([door], noon, 12,
          (cam, d) => d < const Duration(minutes: 2) || d > const Duration(minutes: 8) ? _shop() : _flat(90));
      expect([for (final b in boxes) b['why']], ['covered', 'back']);
      expect(hints, hasLength(1));
      final book = AskodoxEyesBook();
      for (final (i, b) in boxes.indexed) {
        book.add(b, i + 1);
      }
      final line = book.blind.single.split('|');
      expect(line, hasLength(4));
      expect(line[3], isNotEmpty);
      expect(AskodoxEyesBook.fromJson(book.toJson()).blind, book.blind);
    });

    test('a camera that only guards the night is looked at by day too', () async {
      final (boxes, _) = await run([guard], noon, 12, (cam, d) => d < const Duration(minutes: 3) ? _shop() : _flat(80));
      expect([for (final b in boxes) b['why']], ['covered']);
    });

    test('lights out before closing time, or on every camera, is not a covered camera', () async {
      final (evening, _) = await run([door], nine, 10, (cam, d) => d < const Duration(minutes: 2) ? _shop() : _flat(3));
      expect(evening, isEmpty);
      final (cut, _) = await run([door, guard], noon, 12, (cam, d) => d < const Duration(minutes: 3) ? _shop(seed: cam + 1) : _flat(3));
      expect(cut, isEmpty);
      final (hand, _) = await run([door, guard], noon, 12, (cam, d) => cam == 21 || d < const Duration(minutes: 3) ? _shop(seed: cam + 1) : _flat(3));
      expect([for (final b in hand) b['why']], ['covered'], reason: 'one dark camera at noon');
    });

    test('turned away', () async {
      final (boxes, _) = await run([door], noon, 10, (cam, d) => _shop(seed: d < afterFive ? 1 : 9));
      expect([for (final b in boxes) b['why']], ['turned']);
    });
  });

  testWidgets('how to put it: the picture and five lines fit a small phone with big letters', (tester) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.3)), child: child!),
        home: const Scaffold(body: SingleChildScrollView(padding: EdgeInsets.all(16), child: AskodoxCameraStays(te: true)))));
    expect(tester.takeException(), isNull);
    for (final l in askodoxCameraStaysLines(true)) {
      expect(find.text(l), findsOneWidget);
    }
  });
}
