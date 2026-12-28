import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/camera_eyes/camera_eyes_screen.dart';
import 'package:podx/features/camera_eyes/eyes_camera_phone.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_dvr.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_eyes/eyes_vision.dart';
import 'package:podx/features/camera_eyes/eyes_widgets.dart';

// Camera eyes phase 1 (owner 2026-12-10): the camera phone's loop end to end with a stand-in DVR, the DVR client
// (one sign-in round trip, stops at a wrong password), what the owner's book keeps, and the face pixelation.

List<int> _grid({int? row, int col = 24, int base = 50}) {
  final g = List<int>.filled(askodoxEyesGridW * askodoxEyesGridH, base);
  if (row != null) {
    for (var dx = 0; dx < 3; dx++) {
      for (var dy = 0; dy < 3; dy++) {
        g[(row + dy) * askodoxEyesGridW + col + dx] = 220;
      }
    }
  }
  return g;
}

class _Fake {
  final grids = <List<int>>[];
  final boxes = <String>[];
  final alerts = <String>[];
  final reads = <double?>[];
  var pictures = 0;
  AskodoxEyesPhone? saved;

  bool? animal; // camera AI's answer before a night alarm (null = no AI)
  int asked = 0;
  List<List<AskodoxEyesBox>?>? crowdLooks; // crowd counting's people per look (null list = crowd counting off)
  int crowdAsked = 0;

  AskodoxEyesRunnerIo io() => AskodoxEyesRunnerIo(
        crowd: crowdLooks == null
            ? null
            : (cam) async {
                crowdAsked++;
                return crowdLooks!.isEmpty ? const <AskodoxEyesBox>[] : crowdLooks!.removeAt(0);
              },
        holdBack: animal == null
            ? null
            : (cam) async {
                asked++;
                return animal!;
              },
        picture: (cam, {bool sub = true}) async {
          pictures++;
          return [1, 2, 3];
        },
        grey: (jpeg, w, h) async => grids.isEmpty ? _grid() : grids.removeAt(0),
        readDisplay: (jpeg, box, decimals) async => reads.isEmpty ? null : reads.removeAt(0),
        crop: (jpeg, box) => 'abc',
        ask: (b64, decimals) async => null,
        putBox: (box, {bool news = false, String? hint}) async {
          boxes.add(box);
          return true;
        },
        alert: (name) async => alerts.add(name),
        alive: (from, to) async => null,
        savePhone: (p) async => saved = p,
      );
}

void main() {
  final key = askodoxEyesNewKey();

  group('runner', () {
    test('a man walking across the unload line is one trip; a steady scale read while unloading is one weighing',
        () async {
      final fake = _Fake();
      var now = DateTime(2026, 12, 11, 4, 30); // device clock (UTC on a test machine is fine: only gaps matter)
      final phone = AskodoxEyesPhone(
        secret: 's',
        perTrip: 10,
        practiceDone: '2026-12-01',
        cams: [
          const AskodoxEyesCam(
            no: 1,
            place: 'unload',
            line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b'),
            display: AskodoxEyesBox(0.1, 0.1, 0.3, 0.2),
            night: false,
          ),
        ],
      );
      final runner = AskodoxEyesRunner(
          businessId: 'B1', phone: phone, keyB64: key, nightFrom: '22:00', nightTo: '06:00', io: fake.io(),
          clock: () => now);
      // background first, then a thing walking down across the line (rows 4 -> 26)
      fake.grids.addAll([_grid(), for (final r in [4, 9, 13, 18, 22, 26]) _grid(row: r), _grid()]);
      fake.reads.addAll([null, 12.5, 12.5, 12.5, 12.5, 12.5]);
      for (var i = 0; i < 8; i++) {
        await runner.tick();
        now = now.add(const Duration(milliseconds: 600));
      }
      final row = runner.today.values.single;
      expect(row['in'], 1);
      expect(row['out'], 0);
      // 16 minutes later the arrival closes into one sealed box (and the counts box goes too)
      now = now.add(const Duration(minutes: 16));
      await runner.tick();
      final opened = [
        for (final b in fake.boxes) (await askodoxEyesOpen(b, keyB64: key, businessId: 'B1')).payload!
      ];
      final arrival = opened.firstWhere((p) => p['t'] == 'arrival');
      expect(arrival['kg'], 12.5);
      expect(arrival['trips'], 1);
      expect(arrival['per_trip'], 10);
      expect(opened.any((p) => p['t'] == 'counts'), isTrue);
      expect(fake.saved!.seq, greaterThanOrEqualTo(2));
    });

    test('crowd counting (owner 2026-12-20): three people walking in together are three, not one bunch', () async {
      Future<Map<String, Object?>> run({required bool crowd, bool aiStops = false}) async {
        final fake = _Fake();
        var now = DateTime(2026, 12, 20, 5, 0);
        final phone = AskodoxEyesPhone(
          secret: 's',
          practiceDone: '2026-12-01',
          cams: [
            const AskodoxEyesCam(
                no: 1, place: 'door', line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b'), night: false),
          ],
        );
        // movement sees ONE bunch walking down across the line (rows 4 -> 26); the AI sees the three people in it
        fake.grids.addAll([_grid(), for (final r in [4, 9, 13, 18, 22, 26]) _grid(row: r), _grid(), _grid()]);
        if (crowd) {
          fake.crowdLooks = [
            for (final y in [0.15, 0.3, 0.42, 0.56, 0.7, 0.85])
              if (aiStops && y > 0.4)
                null
              else
                [for (final x in [0.3, 0.5, 0.7]) AskodoxEyesBox(x - 0.04, y - 0.08, x + 0.04, y + 0.08)],
          ];
        }
        final runner = AskodoxEyesRunner(
            businessId: 'B1', phone: phone, keyB64: key, nightFrom: '22:00', nightTo: '06:00', io: fake.io(),
            clock: () => now);
        for (var i = 0; i < 9; i++) {
          await runner.tick();
          now = now.add(const Duration(milliseconds: 600));
        }
        return {...runner.today.values.single, 'asked': fake.crowdAsked};
      }

      expect((await run(crowd: false))['in'], 1); // before: the bunch is one
      final on = await run(crowd: true);
      expect(on['in'], 3);
      expect(on['out'], 0);
      // the AI looks only while something moves or someone was just there (a still shop costs no AI)
      expect(on['asked'], lessThanOrEqualTo(8));
      // the AI stops (warm phone) half way: the line goes back to movement without counting anyone twice
      final stopped = await run(crowd: true, aiStops: true);
      expect(stopped['in'] as int, lessThanOrEqualTo(3));
    });

    test('night movement rings ONE alert (practice night only leaves a box)', () async {
      for (final practice in [true, false]) {
        final fake = _Fake();
        var now = DateTime.utc(2026, 12, 10, 18, 0); // 23:30 IST
        final phone = AskodoxEyesPhone(
          secret: 's',
          practiceDone: practice ? '' : '2026-12-01',
          cams: const [AskodoxEyesCam(no: 4, name: 'Back door', place: 'night')],
        );
        final runner = AskodoxEyesRunner(
            businessId: 'B1', phone: phone, keyB64: key, nightFrom: '22:00', nightTo: '06:00', io: fake.io(),
            clock: () => now);
        final still = List<int>.filled(24 * 16, 60);
        final moving = [for (var i = 0; i < 24 * 16; i++) i % 10 == 0 ? 200 : 60];
        fake.grids.addAll([still, moving, still, moving, still, moving]);
        for (var i = 0; i < 6; i++) {
          await runner.tick();
          now = now.add(const Duration(seconds: 6));
        }
        if (practice) {
          expect(fake.alerts, isEmpty);
          final kinds = [
            for (final b in fake.boxes) (await askodoxEyesOpen(b, keyB64: key, businessId: 'B1')).payload!['t']
          ];
          expect(kinds.where((t) => t == 'practice'), hasLength(1));
        } else {
          expect(fake.alerts, ['Back door']);
        }
      }
    });
    test('camera AI: only a cat / dog in good light holds the night alarm back; otherwise it rings', () async {
      for (final animal in [true, false]) {
        final fake = _Fake()..animal = animal;
        var now = DateTime.utc(2026, 12, 10, 18, 0); // 23:30 IST
        final phone = AskodoxEyesPhone(
          secret: 's',
          practiceDone: '2026-12-01',
          cams: const [AskodoxEyesCam(no: 4, name: 'Back door', place: 'night')],
        );
        final notes = <String>[];
        final runner = AskodoxEyesRunner(
            businessId: 'B1', phone: phone, keyB64: key, nightFrom: '22:00', nightTo: '06:00', io: fake.io(),
            clock: () => now, onNote: (te, en) => notes.add(en));
        final still = List<int>.filled(24 * 16, 60);
        final moving = [for (var i = 0; i < 24 * 16; i++) i % 10 == 0 ? 200 : 60];
        fake.grids.addAll([still, moving, still, moving, still, moving]);
        for (var i = 0; i < 6; i++) {
          await runner.tick();
          now = now.add(const Duration(seconds: 6));
        }
        expect(fake.asked, greaterThan(0));
        if (animal) {
          expect(fake.alerts, isEmpty);
          expect(notes.any((n) => n.contains('held back')), isTrue);
        } else {
          expect(fake.alerts, ['Back door']);
        }
      }
    });
  });

  group('owner book', () {
    test('an arrival is kept once, answered, and "no, it was N" teaches the factor', () {
      final book = AskodoxEyesBook();
      final box = {'t': 'arrival', 'at': '2026-12-11T05:10:00', 'kg': 230.0, 'trips': 10, 'per_trip': 10};
      expect(book.add(box, 3), 'arrival');
      expect(book.add(box, 4), ''); // the same arrival sent again
      expect(book.waiting, hasLength(1));
      book.answer('2026-12-11T05:10:00', 'no', real: 120);
      expect(book.waiting, isEmpty);
      expect(book.factor, closeTo(1.2, 0.001));
      final again = AskodoxEyesBook.fromJson(book.toJson());
      expect(again.lastSeq, 4);
      expect(again.factor, closeTo(1.2, 0.001));
      again.add({'t': 'counts', 'day': '2026-12-11', 'cams': {'Door': {'place': 'door', 'in': 40, 'out': 38}}}, 5);
      expect(again.doorIn('2026-12-11'), 40);
      again.add({'t': 'arrival', 'at': '2026-12-11T09:00:00', 'kg': 50.0, 'trips': 2}, 6);
      again.answer('2026-12-11T09:00:00', 'stop');
      expect(again.arrivalsOff, isTrue);
      expect(again.waiting, isEmpty);
    });

    test('camera setup survives a restart', () {
      const phone = AskodoxEyesPhone(secret: 'x', item: 'mutton', perTrip: 2, cams: [
        AskodoxEyesCam(no: 2, place: 'unload', line: AskodoxEyesLine(0.1, 0.5, 0.9, 0.5, inside: 'b'),
            display: AskodoxEyesBox(0.1, 0.1, 0.4, 0.3), decimals: 1),
      ]);
      final back = AskodoxEyesPhone.fromJson(phone.toJson());
      expect(back.cams.single.line!.inside, 'b');
      expect(back.cams.single.display!.r, 0.4);
      expect(back.cams.single.decimals, 1);
      expect(back.item, 'mutton');
    });

    test('count chips and yield item', () {
      expect(askodoxEyesCountChips(100), [80, 90, 110, 120]);
      expect(askodoxEyesCountChips(6), [1, 11, 16]);
      expect(askodoxEyesYieldItem('country_chicken'), 'chicken');
      expect(askodoxEyesYieldItem('mutton'), 'mutton');
    });
  });

  group('DVR', () {
    test('small stream addresses per brand', () {
      expect(askodoxEyesPictureUrl('hikvision', '10.0.0.5', 3), 'http://10.0.0.5/ISAPI/Streaming/channels/302/picture');
      expect(askodoxEyesPictureUrl('hikvision', '10.0.0.5', 3, sub: false),
          'http://10.0.0.5/ISAPI/Streaming/channels/301/picture');
      expect(askodoxEyesPictureUrl('dahua', '10.0.0.5', 2), endsWith('channel=2&subtype=1'));
      expect(askodoxEyesBrandFrom('/ISAPI/System/deviceInfo', 401, ''), 'hikvision');
      expect(askodoxEyesBrandFrom('/cgi-bin/magicBox.cgi', 200, 'deviceType=CP-UVR'), 'cpplus');
      expect(askodoxEyesBrandFrom('/cgi-bin/magicBox.cgi', 404, ''), isNull);
    });

    test('one sign-in round trip, then the challenge is reused; a wrong password stops at once', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        final auth = req.headers['Authorization'] ?? '';
        if (!auth.startsWith('Digest')) {
          return http.Response('', 401, headers: {'www-authenticate': 'Digest realm="r", nonce="n1", qop="auth"'});
        }
        if (auth.contains('username="bad"')) return http.Response('', 401, headers: {'www-authenticate': 'Digest realm="r", nonce="n2", qop="auth"'});
        return http.Response.bytes([1, 2, 3], 200, headers: {'content-type': 'image/jpeg'});
      });
      final dvr = AskodoxEyesDvr(brand: 'hikvision', host: 'h', user: 'admin', password: 'p', client: client);
      expect(await dvr.picture(1), [1, 2, 3]);
      expect(await dvr.picture(1), [1, 2, 3]);
      expect(calls, 3); // 401 + ok, then ok straight away
      final bad = AskodoxEyesDvr(brand: 'hikvision', host: 'h', user: 'bad', password: 'p', client: client);
      expect(await bad.picture(1), isNull);
      expect(bad.state, AskodoxEyesDvrState.wrongPassword);
      final before = calls;
      expect(await bad.picture(1), isNull);
      expect(calls, before); // never tries again by itself
    });
  });

  group('vision', () {
    test('pixelation turns a face area into flat squares; boxes stay inside the picture', () {
      final pic = img.Image(width: 64, height: 64);
      for (var y = 0; y < 64; y++) {
        for (var x = 0; x < 64; x++) {
          pic.setPixelRgb(x, y, (x * 4) % 256, (y * 4) % 256, 0);
        }
      }
      askodoxEyesPixelate(pic, [(0, 0, 32, 32)], block: 16);
      expect(pic.getPixel(0, 0).r, pic.getPixel(15, 15).r);
      expect(pic.getPixel(40, 40).r, 160);
      expect(askodoxEyesPixelBox(const AskodoxEyesBox(0.9, 0.9, 1.0, 1.0), 100, 50), (90, 45, 10, 5));
    });

    test('a face near the phone is hidden as well as a far one: never more than about six squares across it', () {
      int squares(int wide) {
        final pic = img.Image(width: 720, height: 720);
        for (final p in pic) {
          p.setRgb((p.x * 7) % 256, (p.y * 5) % 256, 0);
        }
        askodoxEyesHideFaces(pic, [(40, 40, wide, wide)]); // the hidden part is 1.6 times the face
        return {for (var x = 40; x < 40 + wide; x++) pic.getPixel(x, 45).r.toInt()}.length;
      }

      for (final wide in [60, 200, 400, 640]) {
        expect(squares(wide), lessThanOrEqualTo(11), reason: '$wide');
      }
      expect(squares(60), 5, reason: 'a small one as before');
    });

    test('background: a passing thing never becomes background, the picture settles', () {
      var bg = askodoxEyesBackground(null, _grid());
      bg = askodoxEyesBackground(bg, _grid(row: 10));
      expect(askodoxEyesBlobs([for (final v in bg) v.round()], _grid(row: 10), askodoxEyesGridW, askodoxEyesGridH),
          hasLength(1));
    });

    test('live cameras by phone memory', () {
      expect(askodoxEyesLiveCamsFor(1900), 1);
      expect(askodoxEyesLiveCamsFor(3800), 2);
      expect(askodoxEyesLiveCamsFor(8000), 4);
      expect(askodoxEyesLiveCamsFor(null), 2);
      expect(askodoxEyesDefaultPlace(['unload', 'cut', 'door'], 5), 'door');
    });
  });

  testWidgets('every camera-eyes question ends in at most అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు)',
      (tester) async {
    final said = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesDvr'),
          title: 'DVR',
          line: 'ఇది మీ DVR నా?',
          te: true,
          yes: () => said.add('yes'),
          edit: () => said.add('edit'),
          no: () => said.add('no'),
        ),
      ),
    ));
    expect(find.text('అవును'), findsOneWidget);
    expect(find.text('సరిచెయ్యి'), findsOneWidget);
    expect(find.text('కాదు'), findsOneWidget);
    expect(find.text('ఆపు'), findsNothing);
    expect(find.byKey(const ValueKey('askodoxEyesDvr-stop')), findsNothing);
    for (final k in ['yes', 'edit', 'no']) {
      await tester.tap(find.byKey(ValueKey('askodoxEyesDvr-$k')));
    }
    expect(said, ['yes', 'edit', 'no']);
  });

  testWidgets('a control that ends the running watch says ముగించు, never ఆపు', (tester) async {
    var stopped = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesRun'),
          title: 'చూస్తున్నాను',
          line: 'రాత్రి కాపలా సిద్ధం.',
          te: true,
          no: () => stopped = true,
          noLabel: 'ముగించు',
        ),
      ),
    ));
    expect(find.text('ముగించు'), findsOneWidget);
    expect(find.text('ఆపు'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('askodoxEyesRun-no')));
    expect(stopped, isTrue);
  });

  test('the third కాదు in a row turns those cards off (the old long quiet)', () {
    expect(askodoxEyesThirdNo({'2026-12-18': 'no', '2026-12-19': 'no'}), isFalse);
    expect(askodoxEyesThirdNo({'2026-12-20': 'no', '2026-12-18': 'no', '2026-12-19': 'no'}), isTrue);
    expect(askodoxEyesThirdNo({'2026-12-17': 'no', '2026-12-18': 'yes', '2026-12-19': 'no', '2026-12-20': 'no'}),
        isFalse);
    expect(askodoxEyesThirdNo({'b': 'no', 'a': 'no', 'c': 'no'}, byKey: false), isTrue);
    expect(askodoxEyesThirdNo({'a': 'no', 'b': 'opened', 'c': 'no', 'd': 'no'}, byKey: false), isFalse);
  });

  testWidgets('owner 2026-12-20: a question can be అవును / సరిచెయ్యి / కాదు, with no ఆపు', (tester) async {
    final said = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: AskodoxEyesAsk(
          key: const ValueKey('askodoxEyesCrowdAsk'),
          title: 'గుంపు',
          line: 'ముక్కలుగా చూడనా?',
          te: true,
          yes: () => said.add('yes'),
          edit: () => said.add('edit'),
          no: () => said.add('no'),
        ),
      ),
    ));
    expect(find.text('సరిచెయ్యి'), findsOneWidget);
    expect(find.text('ఆపు'), findsNothing);
    for (final k in ['yes', 'edit', 'no']) {
      await tester.tap(find.byKey(ValueKey('askodoxEyesCrowdAsk-$k')));
    }
    expect(said, ['yes', 'edit', 'no']);
  });
}
