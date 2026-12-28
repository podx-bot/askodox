import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_helper.dart';
import 'package:podx/features/camera_eyes/eyes_helper_phone.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_recorder.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_source.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Camera eyes, many phones (owner 2026-12-11): old phones on the shop Wi-Fi are cameras 21 and up (no limit); the main phone
// pairs with a tap on both phones, looks at them like DVR channels and keeps the only recording.

List<int> _grid(int v) => List<int>.filled(askodoxEyesGridW * askodoxEyesGridH, v);

Future<(AskodoxEyesHelperServer, String)> _server({bool yes = true, List<int>? Function(int, int)? grey}) async {
  final s = AskodoxEyesHelperServer(
    id: 'old1',
    name: 'Redmi 9',
    grey: grey ?? (w, h) => List<int>.filled(w * h, 77),
    picture: (sub) async => [0xff, 0xd8, sub ? 1 : 2],
    status: () async => {'charging': false, 'battery': 41},
    askPair: (main) async => yes && main == 'Main phone',
  );
  final port = await s.start(port: 0, address: InternetAddress.loopbackIPv4);
  return (s, '127.0.0.1:$port');
}

void main() {
  test('an old phone pairs only after its own yes, then answers only the main phone', () async {
    final (server, host) = await _server();
    final client = AskodoxEyesHelperClient();
    addTearDown(() async {
      client.close();
      await server.stop();
    });
    final found = await client.hello(host);
    expect(found, isNotNull);
    expect(found!.id, 'old1');
    expect(found.name, 'Redmi 9');
    expect(found.paired, isFalse);
    expect(found.charging, isFalse);
    expect(found.battery, 41);

    // nothing without the token
    final stranger = AskodoxEyesHelperLink(id: 'old1', host: host, token: 'guess');
    expect(await client.look(stranger, 48, 32), isNull);
    expect(await client.picture(stranger), isNull);

    final link = await client.pair(found, 'Main phone');
    expect(link, isNotNull);
    expect(link!.token, server.token);
    expect(server.paired, isTrue);
    final grid = await client.look(link, 48, 32);
    expect(grid, hasLength(48 * 32));
    expect(grid!.first, 77);
    expect(await client.picture(link, sub: true), [0xff, 0xd8, 1]);
    expect(await client.picture(link, sub: false), [0xff, 0xd8, 2]);
    expect((await client.status(link))?['battery'], 41);
    expect(server.lastSeen, isNotNull);
  });

  test('a "no" on the old phone pairs nothing', () async {
    final (server, host) = await _server(yes: false);
    final client = AskodoxEyesHelperClient();
    addTearDown(() async {
      client.close();
      await server.stop();
    });
    final found = await client.hello(host);
    expect(await client.pair(found!, 'Main phone'), isNull);
    expect(server.paired, isFalse);
  });

  test('old-phone numbers, names and links are kept with the setup (and the phone camera 0 too)', () {
    expect(askodoxEyesIsHelper(21), isTrue);
    expect(askodoxEyesIsHelper(16), isFalse);
    expect(askodoxEyesFreeHelperNo([21, 22]), 23);
    expect(askodoxEyesFreeHelperNo([for (var n = 21; n <= 40; n++) n]), 41); // no 8-phone limit any more
    expect(askodoxEyesIsHelper(41), isTrue);
    expect(const AskodoxEyesCam(no: 21).label(true), 'ఫోన్ కెమెరా 2');
    expect(const AskodoxEyesCam(no: 22).label(false), 'Phone camera 3');
    final phone = AskodoxEyesPhone(
      cams: const [AskodoxEyesCam(no: 0), AskodoxEyesCam(no: 21)],
      helpers: const {21: AskodoxEyesHelperLink(id: 'a', host: '192.168.1.5:47800', token: 't', name: 'Redmi')},
      recordDays: 3,
    );
    final back = AskodoxEyesPhone.fromJson(Map<String, Object?>.from(phone.toJson()));
    expect([for (final c in back.cams) c.no], [0, 21]); // camera 0 survives a restart
    expect(back.helpers[21]?.host, '192.168.1.5:47800');
    expect(back.helpers[21]?.token, 't');
    expect(back.recordDays, 3);
    expect(const AskodoxEyesPhone().recordDays, 2);
  });

  test('sources: an old phone is looked at like a camera; moving pictures and Wi-Fi drops are noted', () async {
    var v = 50;
    var up = true;
    final (server, host) = await _server(grey: (w, h) => up ? List<int>.filled(w * h, v) : null);
    final client = AskodoxEyesHelperClient();
    addTearDown(() async {
      client.close();
      await server.stop();
    });
    final link = await client.pair((await client.hello(host))!, 'Main phone');
    var now = DateTime(2026, 12, 11, 10);
    final sources = AskodoxEyesSources(helpers: {21: link!}, helperClient: client, clock: () => now);
    expect(await sources.look(21, 48, 32), hasLength(48 * 32));
    expect(sources.motionAt[21], isNull);
    v = 120; // the whole picture changed: something moved
    await sources.look(21, 48, 32);
    expect(sources.motionAt[21], now);
    expect(await sources.look(7, 48, 32), isNull); // a DVR channel: no fast path

    up = false; // the old phone stops answering
    for (var i = 0; i < 3; i++) {
      now = now.add(const Duration(seconds: 1));
      expect(await sources.look(21, 48, 32), isNull);
    }
    expect(sources.offlineSince[21], isNotNull);
    up = true;
    await sources.look(21, 48, 32);
    expect(sources.offlineSince.containsKey(21), isFalse);
  });

  test('the recorder keeps a picture a second while moving, a small one every 2 s otherwise, and drops old days', () async {
    final dir = await Directory.systemTemp.createTemp('eyes_rec');
    addTearDown(() => dir.delete(recursive: true));
    var now = DateTime(2026, 12, 11, 14, 0, 0);
    DateTime? moved;
    final rec = AskodoxEyesRecorder(
      dir: dir,
      cams: const [0, 21],
      picture: (cam, w) async => List<int>.filled(100, cam),
      motionAt: (cam) => cam == 21 ? moved : null,
      clock: () => now,
    );
    moved = now;
    for (var i = 0; i < 10; i++) {
      await rec.tick();
      now = now.add(const Duration(seconds: 1));
      moved = now;
    }
    var hours = await AskodoxEyesRecorder.hours(dir);
    final cam21 = hours.firstWhere((h) => h.cam == 21);
    final cam0 = hours.firstWhere((h) => h.cam == 0);
    expect(cam21.frames, 10); // moving: every second
    expect(cam0.frames, 5); // still: every 2 s (owner 2026-12-22, was once a minute)
    final frames = await AskodoxEyesRecorder.frames(dir, cam21);
    expect(askodoxEyesRecTime(frames.first), '14:00:00');

    // two days later, the first day is gone (2 days kept)
    now = DateTime(2026, 12, 13, 9);
    moved = null;
    await rec.tick();
    await rec.trim();
    hours = await AskodoxEyesRecorder.hours(dir);
    expect(hours.every((h) => h.day == '2026-12-13'), isTrue);

    // over the space limit: the oldest hour goes first
    final small = AskodoxEyesRecorder(
        dir: dir, cams: const [0], picture: (cam, w) async => List<int>.filled(100, 1), motionAt: (_) => null,
        capBytes: 150, clock: () => now);
    now = DateTime(2026, 12, 13, 10);
    await small.tick();
    await small.trim();
    hours = await AskodoxEyesRecorder.hours(dir);
    expect([for (final h in hours) h.hour], ['10']);
  });

  test('recording space: half the free space, between 300 MB and 8 GB', () {
    const mb = 1024 * 1024;
    expect(askodoxEyesRecordCap(null, 0), 2048 * mb);
    expect(askodoxEyesRecordCap(100 * mb, 0), 300 * mb);
    expect(askodoxEyesRecordCap(4000 * mb, 1000 * mb), 2500 * mb);
    expect(askodoxEyesRecordCap(100000 * mb, 0), 8192 * mb);
  });

  test('colour from the camera: no colour means grey', () {
    expect(askodoxEyesYuvToRgb(120, 128, 128), (120, 120, 120));
    final (r, _, b) = askodoxEyesYuvToRgb(120, 128, 200);
    expect(r, greaterThan(b)); // V up = redder
  });

  test('the owner gets one line when a phone camera drops off the Wi-Fi', () async {
    final boxes = <String>[];
    final runner = AskodoxEyesRunner(
      businessId: 'b1',
      phone: const AskodoxEyesPhone(secret: 's', cams: [AskodoxEyesCam(no: 21)]),
      keyB64: askodoxEyesNewKey(),
      nightFrom: '22:00',
      nightTo: '06:00',
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) async => null,
        grey: (jpeg, w, h) async => null,
        readDisplay: (jpeg, box, d) async => null,
        crop: (jpeg, box) => null,
        ask: (b, decimals) async => null,
        putBox: (box, {bool news = false, String? hint}) async {
          boxes.add(box);
          return true;
        },
        alert: (name) async {},
        alive: (f, t) async => null,
        savePhone: (p) async {},
      ),
      clock: () => DateTime.utc(2026, 12, 11, 5),
    );
    await runner.offline('ఫోన్ కెమెరా 2', DateTime(2026, 12, 11, 10, 42));
    await runner.tick();
    expect(boxes, hasLength(1));
    final book = AskodoxEyesBook();
    expect(book.add({'t': 'offline', 'cam': 'ఫోన్ కెమెరా 2', 'at': '2026-12-11T10:42:00'}, 1), 'offline');
    expect(book.add({'t': 'offline', 'cam': 'ఫోన్ కెమెరా 2', 'at': '2026-12-11T10:42:00'}, 2), '');
    expect(AskodoxEyesBook.fromJson(Map<String, Object?>.from(book.toJson())).offline, hasLength(1));
  });

  test('the old phone says whether the main phone is watching', () {
    final now = DateTime(2026, 12, 11, 10);
    expect(askodoxEyesHelperLine(paired: false, main: '', te: true), contains('ఎదురు చూస్తున్నాను'));
    expect(askodoxEyesHelperLine(paired: true, main: 'Moto', te: false, lastSeen: now, now: now),
        'Moto is watching ✓ This phone works as a camera.');
    expect(
        askodoxEyesHelperLine(
            paired: true, main: 'Moto', te: false, lastSeen: now.subtract(const Duration(minutes: 5)), now: now),
        contains('not looking now'));
    expect(_grid(1), hasLength(askodoxEyesGridW * askodoxEyesGridH));
  });

  test('every phone camera (own + old phones) is looked at on every tick, beyond the DVR memory cap', () async {
    List<int> grid({int? row}) {
      final g = List<int>.filled(askodoxEyesGridW * askodoxEyesGridH, 50);
      if (row != null) {
        for (var dx = 0; dx < 3; dx++) {
          for (var dy = 0; dy < 3; dy++) {
            g[(row + dy) * askodoxEyesGridW + 24 + dx] = 220;
          }
        }
      }
      return g;
    }

    final walk = [grid(), for (final r in [4, 9, 13, 18, 22, 26]) grid(row: r), grid()];
    final queues = {0: [...walk], 21: [...walk], 22: [...walk]};
    var now = DateTime(2026, 12, 11, 10);
    const line = AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b');
    final runner = AskodoxEyesRunner(
      businessId: 'B1',
      keyB64: askodoxEyesNewKey(),
      nightFrom: '22:00',
      nightTo: '06:00',
      clock: () => now,
      phone: const AskodoxEyesPhone(secret: 's', practiceDone: '2026-12-01', liveCams: 1, cams: [
        AskodoxEyesCam(no: 0, place: 'unload', line: line, night: false),
        AskodoxEyesCam(no: 21, place: 'door', line: line, night: false),
        AskodoxEyesCam(no: 22, place: 'door', line: line, night: false),
      ]),
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) async => null,
        grey: (jpeg, w, h) async => null,
        look: (cam, w, h) async => (queues[cam]?.isNotEmpty ?? false) ? queues[cam]!.removeAt(0) : null,
        readDisplay: (jpeg, box, d) async => null,
        crop: (jpeg, box) => null,
        ask: (b, decimals) async => null,
        putBox: (box, {bool news = false, String? hint}) async => true,
        alert: (n) async {},
        alive: (f, t) async => null,
        savePhone: (p) async {},
      ),
    );
    for (var i = 0; i < 8; i++) {
      await runner.tick();
      now = now.add(const Duration(milliseconds: 600));
    }
    expect(runner.today['Phone camera']?['in'], 1);
    expect(runner.today['Phone camera 2']?['in'], 1);
    expect(runner.today['Phone camera 3']?['in'], 1);
  });

  _manyPhones();
}

void _manyPhones() {
  test('no limit on old phones: more than the batch take turns, so the main phone is not overloaded', () async {
    final looks = <int, int>{};
    final runner = AskodoxEyesRunner(
      businessId: 'B1',
      keyB64: askodoxEyesNewKey(),
      nightFrom: '22:00',
      nightTo: '06:00',
      clock: () => DateTime(2026, 12, 11, 10),
      phone: AskodoxEyesPhone(secret: 's', practiceDone: '2026-12-01', liveCams: 1, cams: [
        const AskodoxEyesCam(no: 0, place: 'door', line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b')),
        for (var n = 21; n < 31; n++)
          AskodoxEyesCam(no: n, place: 'door', line: const AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b')),
      ]),
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) async => null,
        grey: (jpeg, w, h) async => null,
        look: (cam, w, h) async {
          looks[cam] = (looks[cam] ?? 0) + 1;
          return null;
        },
        readDisplay: (jpeg, box, d) async => null,
        crop: (jpeg, box) => null,
        ask: (b, decimals) async => null,
        putBox: (box, {bool news = false, String? hint}) async => true,
        alert: (n) async {},
        alive: (f, t) async => null,
        savePhone: (p) async {},
      ),
    );
    expect(askodoxEyesHelperBatch(1), 2);
    expect(askodoxEyesHelperBatch(3), 4);
    await runner.tick();
    expect(looks.keys.where((c) => c != 0), hasLength(2)); // a 2 GB phone: 2 old phones a tick
    for (var i = 0; i < 4; i++) {
      await runner.tick();
    }
    expect(looks[0], 5); // its own camera every tick
    for (var n = 21; n < 31; n++) {
      expect(looks[n], 1, reason: 'camera $n looked at once in 5 ticks');
    }
  });

  test('many-phones lines: space, Wi-Fi and taking turns', () {
    final now = DateTime(2026, 12, 11, 10);
    expect(
        askodoxEyesLoadLines(helpers: 3, batch: 4, wifiBusy: false, squeezedAt: null, now: now, days: 2, te: true),
        isEmpty);
    final lines = askodoxEyesLoadLines(
        helpers: 10, batch: 4, wifiBusy: true, squeezedAt: now.subtract(const Duration(minutes: 5)), now: now, days: 2,
        te: false);
    expect(lines, hasLength(3));
    expect(lines[0], contains('2 days of recording do not fit'));
    expect(lines[1], contains('Wi-Fi is busy'));
    expect(lines[2], contains('10 old phones'));
  });

  test('Wi-Fi busy: a third of the old-phone looks slow over a minute', () async {
    var now = DateTime(2026, 12, 11, 10);
    var slow = false;
    final client = AskodoxEyesHelperClient(
        client: MockClient((req) async {
      if (slow) now = now.add(const Duration(seconds: 2));
      return http.Response.bytes(List<int>.filled(16, 9), 200);
    }));
    const link = AskodoxEyesHelperLink(id: 'p1', host: '10.0.0.5:47800', token: 't');
    final sources = AskodoxEyesSources(helpers: {21: link}, helperClient: client, clock: () => now);
    for (var i = 0; i < 10; i++) {
      await sources.look(21, 4, 4);
    }
    expect(sources.wifiBusy, isFalse);
    slow = true;
    for (var i = 0; i < 5; i++) {
      await sources.look(21, 4, 4);
    }
    expect(sources.wifiBusy, isTrue);
  });
}
