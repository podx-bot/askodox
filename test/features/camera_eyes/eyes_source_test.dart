import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/camera_eyes/eyes_camera_phone.dart';
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_source.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

// Camera eyes with the phone's OWN camera (owner 2026-12-11): a shop with no CCTV gets the same counting, scale
// and night guard; camera 0 is the phone, DVR channels come after it.

void main() {
  group('phone frame to grey', () {
    // a 4 x 2 sensor picture with row padding (stride 6): left half dark, right half bright
    final y = Uint8List.fromList([
      10, 10, 200, 200, 0, 0, //
      10, 10, 200, 200, 0, 0,
    ]);

    test('upright as taken', () {
      expect(askodoxEyesYToGrey(y, 4, 2, 6, 2, 1), [10, 200]);
    });

    test('sensor turned 90: the bright half ends up at the bottom of the upright picture', () {
      // upright view is 2 wide x 4 tall
      final g = askodoxEyesYToGrey(y, 4, 2, 6, 1, 2, rotate: 90);
      expect(g, [10, 200]);
      final g270 = askodoxEyesYToGrey(y, 4, 2, 6, 1, 2, rotate: 270);
      expect(g270, [200, 10]);
    });
  });

  group('stand guide', () {
    final normal = List<int>.filled(48 * 32, 120);
    test('dark, bright, shaking and ok', () {
      expect(askodoxEyesStandHint(List<int>.filled(48 * 32, 5), null), AskodoxEyesStand.dark);
      expect(askodoxEyesStandHint(List<int>.filled(48 * 32, 250), null), AskodoxEyesStand.bright);
      expect(askodoxEyesStandHint(normal, null), AskodoxEyesStand.waiting);
      final shifted = [for (var i = 0; i < 48 * 32; i++) i.isEven ? 60 : 180];
      expect(askodoxEyesStandHint(shifted, normal), AskodoxEyesStand.shaking);
      // one person walking through a corner is not shaking
      final person = [...normal];
      for (var i = 0; i < 100; i++) {
        person[i] = 220;
      }
      expect(askodoxEyesStandHint(person, normal), AskodoxEyesStand.ok);
    });

    test('every hint has words in both languages', () {
      for (final s in AskodoxEyesStand.values) {
        expect(askodoxEyesStandLine(s, true), isNotEmpty);
        expect(askodoxEyesStandLine(s, false), isNotEmpty);
      }
    });
  });

  test('the phone camera is named as such for the owner', () {
    expect(const AskodoxEyesCam(no: 0).label(true), 'ఫోన్ కెమెరా');
    expect(const AskodoxEyesCam(no: 0).label(false), 'Phone camera');
    expect(const AskodoxEyesCam(no: 3).label(false), 'Camera 3');
  });

  test('runner uses the phone fast path (no JPEG) and counts the same trip', () async {
    final key = askodoxEyesNewKey();
    var pictures = 0;
    final grids = <List<int>>[];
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

    grids.addAll([grid(), for (final r in [4, 9, 13, 18, 22, 26]) grid(row: r), grid()]);
    var now = DateTime(2026, 12, 11, 10);
    final runner = AskodoxEyesRunner(
      businessId: 'B1',
      keyB64: key,
      nightFrom: '22:00',
      nightTo: '06:00',
      clock: () => now,
      phone: const AskodoxEyesPhone(secret: 's', practiceDone: '2026-12-01', cams: [
        AskodoxEyesCam(no: 0, place: 'unload', line: AskodoxEyesLine(0.05, 0.5, 0.95, 0.5, inside: 'b'), night: false),
      ]),
      io: AskodoxEyesRunnerIo(
        picture: (cam, {bool sub = true}) async {
          pictures++;
          return null;
        },
        grey: (jpeg, w, h) async => null,
        look: (cam, w, h) async => cam == askodoxEyesPhoneCam && grids.isNotEmpty ? grids.removeAt(0) : null,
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
    expect(pictures, 0);
  });
}
