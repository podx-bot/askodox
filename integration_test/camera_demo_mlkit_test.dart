// CAMERA DEMO on a real Android (emulator): the phone's own readers on the demo CCTV pictures -- ML Kit reading the
// chicken shop's scale display (the counter scale has NO AI fallback, so this reader is the whole sales scale) and
// the counter picture's face check. The pictures come over HTTP from the test computer (10.0.2.2:8766).
// Prints one line per check: CAMERA_DEMO_MLKIT {json}.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_vision.dart';

const _host = String.fromEnvironment('CAMERA_DEMO_HOST', defaultValue: 'http://10.0.2.2:8766');

Future<List<int>> _get(String path) async {
  final c = HttpClient();
  try {
    final r = await (await c.getUrl(Uri.parse('$_host/$path'))).close();
    return [for (final chunk in await r.toList()) ...chunk];
  } finally {
    c.close(force: true);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('camera demo: the phone reads the scale display and checks the counter picture', (tester) async {
    final scenes = jsonDecode(utf8.decode(await _get('scenes.json'))) as Map<String, dynamic>;
    final scale = scenes['scale'] as Map<String, dynamic>;
    final digits = AskodoxEyesBox.from(scale['spot']['digits'])!;
    final reader = AskodoxEyesDisplayReader();
    final raw = TextRecognizer(script: TextRecognitionScript.latin);
    final dir = await getTemporaryDirectory();
    // A sideloaded app gets the text model from Google Play services after install (manifest DEPENDENCIES = ocr);
    // until it lands every read throws "Waiting for the text optional module". Wait for it, up to 8 minutes.
    final warm = File('${dir.path}/demo_warm.jpg')
      ..writeAsBytesSync(askodoxEyesCrop(await _get('scale/${(scale['frames'] as List).first['f']}'), digits, maxW: 640, quality: 92)!);
    var waited = 0;
    for (; waited < 96; waited++) {
      try {
        await raw.processImage(InputImage.fromFilePath(warm.path));
        break;
      } catch (e) {
        if (!'$e'.contains('optional module')) rethrow;
        await Future<void>.delayed(const Duration(seconds: 5));
      }
    }
    // ignore: avoid_print
    print('CAMERA_DEMO_MLKIT ${jsonEncode({'check': 'model_wait_s', 'seconds': waited * 5})}');
    final seen = <String>{};
    for (final f in scale['frames'] as List) {
      final label = (f as Map)['label'] as String;
      if (!seen.add(label)) continue; // one frame of each kind: empty pan, chicken on the pan
      final jpeg = await _get('scale/${f['f']}');
      final kg = await reader.read(jpeg, digits, decimals: 3);
      final crop = askodoxEyesCrop(jpeg, digits, maxW: 640, quality: 92);
      var text = '';
      if (crop != null) {
        final file = File('${dir.path}/demo_crop.jpg')..writeAsBytesSync(crop);
        text = (await raw.processImage(InputImage.fromFilePath(file.path))).text;
      }
      // ignore: avoid_print
      print('CAMERA_DEMO_MLKIT ${jsonEncode({'check': 'scale', 'label': label, 'kg': kg, 'raw_text': text})}');
    }
    await reader.close();
    await raw.close();
    final counter = scenes['counter'] as Map<String, dynamic>;
    final box = AskodoxEyesBox.from(counter['spot']['box'])!;
    final mask = AskodoxEyesBox.from(counter['mask']);
    for (final f in const ['counter_goods.jpg', 'queue_waiting.jpg']) {
      final pic = await askodoxEyesCounterPicture(await _get(f), box, mask);
      // ignore: avoid_print
      print('CAMERA_DEMO_MLKIT ${jsonEncode({'check': 'counter_picture', 'file': f, 'sent': pic != null, 'bytes': pic?.length})}');
    }
  }, timeout: const Timeout(Duration(minutes: 15)));
}
