import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/yield/clip_watch.dart';

// Owner 2026-12-20: "వీడియో గ్యాలరీలో సేవ్ అయింది, కానీ ఏం జరిగింది అనేది ఎక్కడ రికార్డ్ అవుతుంది?" -- the phone watches its own
// recording and keeps a small text record per gallery clip. Made-up frames; CLIP_FRAMES runs a real clip's looks.

const _w = askodoxEyesGridW, _h = askodoxEyesGridH;

List<int> _grid({double? x, double y = 0.5}) {
  final g = List<int>.filled(_w * _h, 70);
  if (x != null) {
    final cx = (x * _w).round(), cy = (y * _h).round();
    for (var dy = -3; dy <= 3; dy++) {
      for (var dx = -2; dx <= 2; dx++) {
        final px = cx + dx, py = cy + dy;
        if (px >= 0 && px < _w && py >= 0 && py < _h) g[py * _w + px] = 210;
      }
    }
  }
  return g;
}

void main() {
  test('a boy carrying crates from the van (left) into the shop (right) 3 times: 3 in, 3 back, with times', () {
    final watch = AskodoxClipWatch();
    var sec = 0.0;
    void look(List<int> g) {
      watch.look(g, sec);
      sec += 0.6;
    }

    for (var i = 0; i < 5; i++) {
      look(_grid());
    }
    for (var trip = 0; trip < 3; trip++) {
      for (final x in [0.1, 0.25, 0.4, 0.55, 0.7, 0.85]) {
        look(_grid(x: x));
      }
      for (var i = 0; i < 3; i++) {
        look(_grid());
      }
      for (final x in [0.85, 0.7, 0.55, 0.4, 0.25, 0.1]) {
        look(_grid(x: x, y: 0.55));
      }
      for (var i = 0; i < 8; i++) {
        look(_grid());
      }
    }
    watch.people(2, 4.2);
    watch.people(1, 9.0); // fewer later: the most stays 2
    final r = watch.finish(clip: 'askodox-unload-20261220-101500.mp4', at: DateTime(2026, 12, 20, 10, 15));
    expect(r.lineFound, isTrue);
    expect(r.ins + r.outs, 6);
    expect(r.ins, 3);
    expect(r.peopleMost, 2);
    expect(r.ai, isTrue);
    expect(r.movingSeconds, inInclusiveRange(15, 30));
    expect(r.seconds, closeTo(sec, 1));
    expect(r.events.where((e) => e.kind == 'move'), hasLength(3));
    expect(r.events.map((e) => e.sec).toList(), orderedEquals([...r.events.map((e) => e.sec)]..sort()));
    expect(r.lines(true).join(' '), contains('లోపలికి 3'));
    expect(r.timeline(true).first, startsWith('0:0'));
    // kept as text on the phone, newest first, the same clip once
    var store = askodoxClipAdd(null, r);
    store = askodoxClipAdd(store, r.withTyped(2));
    final back = askodoxClipList(store);
    expect(back, hasLength(1));
    expect(back.single.typedTrips, 2);
    expect(back.single.ins, 3);
    expect(back.single.events.length, r.events.length);
    expect(askodoxClipList('not json'), isEmpty);
    // owner 2026-12-20: live trips while it records, and ASKODOX's own guess of what the video is
    expect(watch.tripsNow, isNotNull);
    expect(watch.tripsNow!.$1 + watch.tripsNow!.$2, greaterThanOrEqualTo(4));
    expect(askodoxClipGuess(r), 'unload');
    final said = askodoxClipList(askodoxClipAdd(store, back.single.withKind('unload'))).single;
    expect((said.kind, said.typedTrips), ('unload', 2));
    expect(said.lines(true).first, 'వీడియో: సరుకు దింపడం / ఎక్కించడం');
    expect(r.say(true), contains('ఒకేసారి 2 మంది'));
  });

  test('every kind of video gets a guess, only "unload" is unloading; a rush needs 5+ people for 20 s', () {
    AskodoxClipRecord rec({int moving = 10, int people = 0, bool ai = false, bool line = false, int ins = 0}) =>
        AskodoxClipRecord(
            clip: 'c.mp4',
            at: DateTime(2026, 12, 20),
            seconds: 22,
            movingSeconds: moving,
            peopleMost: people,
            ai: ai,
            ins: ins,
            outs: 0,
            lineFound: line,
            events: const []);
    expect(askodoxClipGuess(rec(moving: 0)), 'still');
    // his meat-shop counter: 2-3 staff moving, no path -> a counter, never the weight pad
    expect(askodoxClipGuess(rec(people: 3, ai: true)), 'counter');
    expect(askodoxClipGuess(rec(people: 8, ai: true)), 'crowd');
    expect(askodoxClipGuess(rec(people: 8, ai: true, line: true, ins: 5)), 'crowd');
    expect(askodoxClipGuess(rec(line: true, ins: 4)), 'unload');
    expect(askodoxClipGuess(rec()), '', reason: 'movement alone says nothing: ask, never a general word');
    for (final k in askodoxClipKinds) {
      expect(askodoxClipKindName(k, true), isNot(contains('ఆపు')));
    }
    final watch = AskodoxClipWatch();
    watch.look(_grid(), 0);
    for (var s = 0; s <= 33; s += 3) {
      watch.look(_grid(), s.toDouble());
      watch.people(s == 9 ? 2 : 6, s.toDouble());
      if (s < 32) expect(watch.rushNow, isFalse, reason: 'second $s');
    }
    expect(watch.rushNow, isTrue);
    expect(watch.peopleMost, 6);
  });

  test('a still shop: no movement, no trips, no made-up path; the AI never looked: no people line', () {
    final watch = AskodoxClipWatch();
    for (var i = 0; i < 20; i++) {
      watch.look(_grid(), i * 0.6);
    }
    final r = watch.finish(clip: 'c.mp4', at: DateTime(2026, 12, 20));
    expect(r.movingSeconds, 0);
    expect(r.lineFound, isFalse);
    expect(r.ins + r.outs, 0);
    expect(r.ai, isFalse);
    expect(r.lines(true), ['కదలిక కనిపించలేదు']);
  });

  test('the owner\'s own clip (CLIP_FRAMES: a folder of 0.6 s looks) gives a record', () {
    final dir = Directory(Platform.environment['CLIP_FRAMES']!);
    final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.jpg')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final watch = AskodoxClipWatch();
    for (final (i, f) in files.indexed) {
      final pic = img.copyResize(img.decodeJpg(Uint8List.fromList(f.readAsBytesSync()))!,
          width: _w, height: _h, interpolation: img.Interpolation.average);
      watch.look([for (final p in pic) (p.r.toInt() * 30 + p.g.toInt() * 59 + p.b.toInt() * 11) ~/ 100], i * 0.6);
    }
    final people = Platform.environment['CLIP_PEOPLE'];
    if (people != null) {
      for (final (i, n) in (jsonDecode(people) as List).cast<int>().indexed) {
        watch.people(n, i * 3.0);
      }
    }
    final r = watch.finish(clip: 'IMG_93695.mp4', at: DateTime(2026, 12, 20, 11, 20));
    File('${dir.path}/record.json').writeAsStringSync(jsonEncode(r.toJson()));
    // ignore: avoid_print
    print('RECORD ${r.lines(true)} ${r.timeline(true, max: 12)}');
  }, skip: Platform.environment['CLIP_FRAMES'] == null ? 'set CLIP_FRAMES' : false);
}
