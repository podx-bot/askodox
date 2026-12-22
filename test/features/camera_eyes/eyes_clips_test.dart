import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/camera_eyes/eyes_clips.dart';
import 'package:podx/features/camera_eyes/eyes_recorder.dart';
import 'package:podx/features/camera_eyes/eyes_recordings.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Event clips (owner 2026-12-22, design docs/designs/event-clips): cameras with no 24/7 recording keep the last 20 s
// on the phone, and a change saves 10 s before + 10 s after; one AI look per clip at most.

Uint8List _pic(int n, [int size = 100]) => Uint8List.fromList(List<int>.filled(size, n % 256));

void main() {
  test('which cameras this phone records: phones always, DVR never, a single IP camera by guess, the owner wins', () {
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 0)), isTrue);
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 21)), isTrue);
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 3), channels: 1), isFalse, reason: 'a DVR channel');
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 1001), channels: 1), isTrue, reason: 'single ONVIF camera');
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 1001), channels: 8), isFalse, reason: 'an NVR records');
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 1001)), isFalse, reason: 'not known = no');
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 1001, recordHere: 'yes'), channels: 8), isTrue);
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 1001, recordHere: 'no'), channels: 1), isFalse);
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 1801), channels: 1, kept: false), isFalse,
        reason: 'an RTSP camera this phone does not keep open gives no pictures');
    expect(askodoxEyesRecordHere(const AskodoxEyesCam(no: 0, on: false)), isFalse);
  });

  test('record_here is saved with the camera and old saves read as the guess', () {
    const cam = AskodoxEyesCam(no: 1001, recordHere: 'no');
    expect(AskodoxEyesCam.fromJson(cam.toJson())!.recordHere, 'no');
    expect(AskodoxEyesCam.fromJson({'no': 1001})!.recordHere, '');
    expect(AskodoxEyesCam.fromJson({'no': 1001, 'record_here': 'maybe'})!.recordHere, '');
  });

  test('the ring backs off on heat and battery and takes IP pictures once a second', () {
    expect(askodoxEyesRingGap(heat: 0, lowBattery: false), const Duration(milliseconds: 500));
    expect(askodoxEyesRingGap(heat: 0, lowBattery: false, ip: true), const Duration(seconds: 1));
    expect(askodoxEyesRingGap(heat: 1, lowBattery: false), const Duration(seconds: 1));
    expect(askodoxEyesRingGap(heat: 0, lowBattery: true), const Duration(seconds: 1));
    expect(askodoxEyesRingGap(heat: 2, lowBattery: false), isNull);
    expect(askodoxEyesRingGap(heat: 0, lowBattery: true, battery: 10), isNull);
    expect(askodoxEyesRingGap(heat: 0, lowBattery: false, battery: 10, charging: true), const Duration(milliseconds: 500));
    expect(askodoxEyesQuietGap(0), const Duration(seconds: 2));
    expect(askodoxEyesQuietGap(2), const Duration(seconds: 4));
    expect(askodoxEyesRingMax(1), 2);
    expect(askodoxEyesRingMax(2), 4);
    expect(askodoxEyesRingMax(4), 8);
  });

  test('ring cameras: the phone own first, then the important places', () {
    final rings = askodoxEyesRingCams(const [
      AskodoxEyesCam(no: 1001, place: 'door'),
      AskodoxEyesCam(no: 21, place: 'counter_scale'),
      AskodoxEyesCam(no: 0, place: 'door'),
    ], 1);
    expect(rings, {0, 21});
  });

  test('the ring keeps 20 s and never more memory than allowed', () {
    final ring = AskodoxEyesRing(maxBytes: 1000000);
    final t0 = DateTime(2026, 12, 22, 10);
    for (var i = 0; i < 50; i++) {
      ring.add(0, t0.add(Duration(milliseconds: 500 * i)), _pic(i));
    }
    // 50 pictures over 24.5 s: only the last 20 s stay ...
    expect(ring.count(0), 41);
    expect(ring.since(0, t0.add(const Duration(seconds: 20))).length, 10);
    // ... and the memory cap holds across cameras
    final small = AskodoxEyesRing(maxBytes: 250);
    small.add(0, t0, _pic(1));
    small.add(21, t0, _pic(2));
    small.add(0, t0.add(const Duration(seconds: 1)), _pic(3));
    expect(small.bytes, lessThanOrEqualTo(250));
    expect(small.count(21), 1);
    small.drop(0);
    expect(small.bytes, 100);
  });

  test('clips: open on movement, grow while it moves, end 10 s after, chain past 60 s, one AI look', () {
    final book = AskodoxEyesClipBook();
    final t0 = DateTime(2026, 12, 22, 10);
    final c = book.moved(0, t0)!;
    expect(book.moved(0, t0.add(const Duration(seconds: 3))), isNull, reason: 'the open clip grows');
    expect(c.lastMove, t0.add(const Duration(seconds: 3)));
    expect(book.wantsAi(c, t0.add(const Duration(seconds: 1))), isFalse, reason: 'too early');
    expect(book.wantsAi(c, t0.add(const Duration(seconds: 2))), isTrue);
    expect(book.wantsAi(c, t0.add(const Duration(seconds: 4))), isFalse, reason: 'once a clip');
    expect(book.due(t0.add(const Duration(seconds: 12))), isEmpty);
    final done = book.due(t0.add(const Duration(seconds: 13)));
    expect(done.single.end, t0.add(const Duration(seconds: 13)));
    expect(book.moved(0, t0.add(const Duration(seconds: 12))), isNull, reason: 'already in the last clip');
    // a busy counter: moving all the time still gives a clip a minute
    final t1 = t0.add(const Duration(minutes: 5));
    final busy = book.moved(0, t1)!;
    for (var s = 1; s <= 60; s++) {
      book.moved(0, t1.add(Duration(seconds: s)));
    }
    expect(book.due(t1.add(const Duration(seconds: 60))).single, same(busy));
    final next = book.moved(0, t1.add(const Duration(seconds: 61)));
    expect(next, isNotNull, reason: 'the next clip starts at once');
    // AI looks of one camera stay 30 s apart: a short clip right after a looked-at one gets none
    final t2 = t0.add(const Duration(minutes: 30));
    final a = book.moved(5, t2)!;
    expect(book.wantsAi(a, t2.add(const Duration(seconds: 2))), isTrue);
    book.due(t2.add(const Duration(seconds: 10)));
    final b = book.moved(5, t2.add(const Duration(seconds: 11)))!;
    expect(book.wantsAi(b, t2.add(const Duration(seconds: 13))), isFalse,
        reason: 'the camera\'s AI looks stay 30 s apart');
    expect(b.ai, 'skip');
  });

  test('a clip survives a restart: its json is read back', () {
    final c = AskodoxEyesClip(cam: 1001, start: DateTime(2026, 12, 22, 9, 5, 7, 250), trigger: 'event')
      ..te = 'ఒకరు వచ్చారు'
      ..en = 'Someone came'
      ..ai = 'yes';
    final back = AskodoxEyesClip.fromJson(c.toJson())!;
    expect(back.id, '090507_250');
    expect(back.open, isTrue);
    expect(askodoxEyesClipLabel(back, true), 'ఒకరు వచ్చారు');
    expect(askodoxEyesClipLabel(AskodoxEyesClip(cam: 0, start: DateTime(2026)), false), 'Movement');
    expect(askodoxEyesClipLabel(AskodoxEyesClip(cam: 1001, start: DateTime(2026), trigger: 'event'), false),
        "The camera's motion alert");
  });

  test('the recorder saves 10 s before (from the ring) and keeps going 10 s after the last movement', () async {
    final rec = await Directory.systemTemp.createTemp('eyes_rec');
    final clips = await Directory.systemTemp.createTemp('eyes_clips');
    addTearDown(() async {
      await rec.delete(recursive: true);
      await clips.delete(recursive: true);
    });
    var now = DateTime(2026, 12, 22, 14, 0, 0);
    DateTime? moved;
    final looked = <int>[];
    final recorder = AskodoxEyesRecorder(
      dir: rec,
      cams: const [0],
      picture: (cam, w) async => _pic(now.second),
      motionAt: (_) => moved,
      clock: () => now,
      clipDir: clips,
      ringCams: const {0},
      eventLook: (cam, jpeg) async {
        looked.add(cam);
        return const AskodoxEyesEventLook('yes', te: 'ఒకరు వచ్చారు', en: 'Someone came', kind: 'person');
      },
    );
    // 15 quiet seconds, a picture every 0.5 s in the ring
    for (var i = 0; i < 30; i++) {
      await recorder.tick();
      now = now.add(const Duration(milliseconds: 500));
    }
    // something moves for 3 s
    for (var i = 0; i < 6; i++) {
      moved = now;
      await recorder.tick();
      now = now.add(const Duration(milliseconds: 500));
    }
    // then quiet: the clip ends 10 s after the last movement
    for (var i = 0; i < 24; i++) {
      await recorder.tick();
      now = now.add(const Duration(milliseconds: 500));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final list = await AskodoxEyesClipStore.list(clips);
    expect(list, hasLength(1));
    final clip = list.single;
    expect(clip.open, isFalse);
    expect(clip.en, 'Someone came');
    expect(looked, [0], reason: 'one AI look for the clip');
    final frames = await AskodoxEyesClipStore.frames(clips, clip);
    final first = frames.first.$1, last = frames.last.$1;
    expect(clip.start.difference(first).inSeconds, greaterThanOrEqualTo(9), reason: '10 s before');
    expect(last.difference(clip.lastMove).inSeconds, greaterThanOrEqualTo(9), reason: '10 s after');
    // quiet time in the hour recording: one picture every 2 s, more while moving
    final hours = await AskodoxEyesRecorder.hours(rec);
    expect(hours.single.frames, inInclusiveRange(14, 22));

    // the whole recording and the clips go together (recording off / sign-out)
    final store = AskodoxEyesClipStore(clips);
    expect(await store.usedBytes(), greaterThan(0));
    final (left, squeezed) = await store.trim(keepDays: 2, capBytes: 0, now: now);
    expect(left, 0);
    expect(squeezed, isTrue);
  });

  test('no ring (hot phone or many cameras): the 2 s pictures already saved are the clip\'s before', () async {
    final rec = await Directory.systemTemp.createTemp('eyes_rec');
    final clips = await Directory.systemTemp.createTemp('eyes_clips');
    addTearDown(() async {
      await rec.delete(recursive: true);
      await clips.delete(recursive: true);
    });
    var now = DateTime(2026, 12, 22, 15, 0, 0);
    DateTime? moved;
    final recorder = AskodoxEyesRecorder(
      dir: rec,
      cams: const [1001],
      picture: (cam, w) async => _pic(now.second),
      motionAt: (_) => moved,
      clock: () => now,
      clipDir: clips,
      ipCam: (_) => true,
    );
    for (var i = 0; i < 24; i++) {
      await recorder.tick();
      now = now.add(const Duration(milliseconds: 500));
    }
    moved = now;
    await recorder.tick();
    final open = recorder.book.open[1001]!;
    expect(open.trigger, 'event', reason: 'only the camera itself said it moved');
    final frames = await AskodoxEyesClipStore.frames(clips, open);
    expect(frames.length, greaterThanOrEqualTo(4), reason: 'about 5 quiet pictures 2 s apart');
    expect(open.ai, '');
    now = now.add(const Duration(seconds: 3));
    moved = now;
    await recorder.tick();
    expect(open.ai, 'off', reason: 'no AI look without the owner\'s yes (no look function)');
  });

  testWidgets('the recording screen opens on the events, with what happened, and jumps to the hour', (tester) async {
    late Directory rec, clips;
    await tester.runAsync(() async {
      rec = await Directory.systemTemp.createTemp('eyes_rec');
      clips = await Directory.systemTemp.createTemp('eyes_clips');
      await _seed(rec, clips);
      await tester.pumpWidget(MaterialApp(
          home: AskodoxEyesRecordingsScreen(names: const {0: 'Counter'}, dir: rec, clipDir: clips)));
      for (var i = 0; i < 40 && find.byKey(const ValueKey('askodoxEyesClipTitle')).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    });
    expect(find.byKey(const ValueKey('askodoxEyesRecTabEvents')), findsOneWidget);
    expect(find.textContaining('Someone came to the counter'), findsWidgets);
    expect(find.textContaining('Events (1)'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('askodoxEyesClipAround')));
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await tester.pump();
      }
    });
    expect(find.byKey(const ValueKey('askodoxEyesRecHour-2026-12-22-14')), findsOneWidget);
    expect(find.textContaining('14:05:00'), findsOneWidget, reason: '10 s before the first movement');
    await tester.runAsync(() async {
      await rec.delete(recursive: true);
      await clips.delete(recursive: true);
    });
  });

  test('playback follows the real gaps between pictures', () {
    final a = DateTime(2026, 12, 22, 10);
    expect(askodoxEyesPlayGap(a, a.add(const Duration(seconds: 2)), 4), const Duration(milliseconds: 500));
    expect(askodoxEyesPlayGap(a, a.add(const Duration(minutes: 5)), 1), const Duration(seconds: 2));
    expect(askodoxEyesPlayGap(a, a, 16), const Duration(milliseconds: 60));
  });
}

// The camera page's recording screen: events first, with what happened, and a jump to the hour around it.
List<int> _jpeg(int n) => img.encodeJpg(img.Image(width: 8, height: 6)..clear(img.ColorRgb8(n * 40 % 256, 90, 120)));

Future<void> _seed(Directory rec, Directory clips) async {
  final start = DateTime(2026, 12, 22, 14, 5, 10);
  final c = AskodoxEyesClip(cam: 0, start: start, end: start.add(const Duration(seconds: 12)))
    ..en = 'Someone came to the counter'
    ..ai = 'yes';
  final store = AskodoxEyesClipStore(clips);
  await store.writeMeta(c);
  for (var i = 0; i < 4; i++) {
    await store.writeFrame(c, start.add(Duration(seconds: i - 2)), _jpeg(i));
  }
  await store.writeMeta(c);
  final hour = Directory('${rec.path}/0/2026-12-22/14');
  await hour.create(recursive: true);
  for (final n in ['140458', '140500', '140502', '140504']) {
    await File('${hour.path}/$n.jpg').writeAsBytes(_jpeg(1));
  }
}
