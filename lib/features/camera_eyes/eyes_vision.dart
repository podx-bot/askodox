import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../camera_ai/ai_frames.dart' show AskodoxAiSquare, askodoxAiImageSquare;
import 'eyes_logic.dart';

// Camera eyes: everything a picture goes through ON THE CAMERA PHONE. Faces are pixelated here before the one setup
// picture leaves the phone; scale digits are read here by ML Kit's on-phone text reader. Temp files are deleted at once.

/// Grey grid ([w] x [h]) of a JPEG, or null. Uses the phone's own decoder at the small size (cheap).
Future<List<int>?> askodoxEyesGrey(List<int> jpeg, {int w = askodoxEyesGridW, int h = askodoxEyesGridH}) async {
  try {
    final codec = await ui.instantiateImageCodec(Uint8List.fromList(jpeg), targetWidth: w, targetHeight: h);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;
    final px = data.buffer.asUint8List();
    return [for (var i = 0; i + 3 < px.length; i += 4) (px[i] * 30 + px[i + 1] * 59 + px[i + 2] * 11) ~/ 100];
  } catch (_) {
    return null;
  }
}

/// Pixel box of a 0..1 [box] on a [w] x [h] picture, kept inside it (at least 2 x 2).
(int, int, int, int) askodoxEyesPixelBox(AskodoxEyesBox box, int w, int h) {
  final x = (box.l * w).floor().clamp(0, w - 2), y = (box.t * h).floor().clamp(0, h - 2);
  final r = (box.r * w).ceil().clamp(x + 2, w), b = (box.b * h).ceil().clamp(y + 2, h);
  return (x, y, r - x, b - y);
}

/// Pixelates the given pixel rects (x, y, w, h) of [image] in [block]-pixel squares. Changes [image].
void askodoxEyesPixelate(img.Image image, List<(int, int, int, int)> rects, {int block = 16}) {
  for (final (rx, ry, rw, rh) in rects) {
    final x0 = rx.clamp(0, image.width), y0 = ry.clamp(0, image.height);
    final x1 = (rx + rw).clamp(0, image.width), y1 = (ry + rh).clamp(0, image.height);
    for (var by = y0; by < y1; by += block) {
      for (var bx = x0; bx < x1; bx += block) {
        final ex = (bx + block).clamp(0, x1), ey = (by + block).clamp(0, y1);
        var r = 0, g = 0, b = 0, n = 0;
        for (var y = by; y < ey; y++) {
          for (var x = bx; x < ex; x++) {
            final p = image.getPixel(x, y);
            r += p.r.toInt();
            g += p.g.toInt();
            b += p.b.toInt();
            n++;
          }
        }
        if (n == 0) continue;
        img.fillRect(image,
            x1: bx, y1: by, x2: ex - 1, y2: ey - 1, color: img.ColorRgb8(r ~/ n, g ~/ n, b ~/ n), alphaBlend: false);
      }
    }
  }
}

/// Hides faces: at most about six squares lie across a face, however near it is (a finer mosaic can still be recognised by
/// somebody who knows the person). [rects] are wider than the face itself ([askodoxEyesFaceRects]).
void askodoxEyesHideFaces(img.Image image, List<(int, int, int, int)> rects) {
  for (final r in rects) {
    askodoxEyesPixelate(image, [r], block: r.$3 > 120 ? r.$3 ~/ 10 : 12);
  }
}

/// A smaller JPEG cut from [jpeg] at [box] (0..1), at most [maxW] wide. Null if the picture can't be read.
Uint8List? askodoxEyesCrop(List<int> jpeg, AskodoxEyesBox box, {int maxW = 480, int quality = 85}) {
  final pic = img.decodeImage(Uint8List.fromList(jpeg));
  if (pic == null) return null;
  final (x, y, w, h) = askodoxEyesPixelBox(box, pic.width, pic.height);
  var cut = img.copyCrop(pic, x: x, y: y, width: w, height: h);
  if (cut.width > maxW) cut = img.copyResize(cut, width: maxW, interpolation: img.Interpolation.average);
  return img.encodeJpg(cut, quality: quality);
}

/// Degrees a scale display is tilted in the picture (+ = downhill to the right), or 0 when it is level or not clear.
/// The window's and the scale's own long edges tell it (a histogram of edge directions). A real shop photo with the
/// display about 30 degrees off was read as 3695 / 36.95 instead of 3.605; made level it was read right every time.
double askodoxEyesTilt(img.Image picture) {
  final pic = picture.width > 200
      ? img.copyResize(picture, width: 200, interpolation: img.Interpolation.average)
      : picture;
  final w = pic.width, h = pic.height;
  if (w < 12 || h < 12) return 0;
  var grey = List<int>.filled(w * h, 0);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = pic.getPixel(x, y);
      grey[y * w + x] = (p.r * 30 + p.g * 59 + p.b * 11) ~/ 100;
    }
  }
  // smoothed twice: the pixel steps of a sharp edge would otherwise look like level / 45 degree edges
  for (var pass = 0; pass < 2; pass++) {
    final soft = List<int>.of(grey);
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        var sum = 0;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            sum += grey[(y + dy) * w + x + dx];
          }
        }
        soft[y * w + x] = sum ~/ 9;
      }
    }
    grey = soft;
  }
  int at(int x, int y) => grey[y * w + x];
  final hist = List<double>.filled(91, 0);
  var total = 0.0;
  for (var y = 1; y < h - 1; y++) {
    for (var x = 1; x < w - 1; x++) {
      final gx = (at(x + 1, y - 1) + 2 * at(x + 1, y) + at(x + 1, y + 1)) -
          (at(x - 1, y - 1) + 2 * at(x - 1, y) + at(x - 1, y + 1));
      final gy = (at(x - 1, y + 1) + 2 * at(x, y + 1) + at(x + 1, y + 1)) -
          (at(x - 1, y - 1) + 2 * at(x, y - 1) + at(x + 1, y - 1));
      final m = math.sqrt((gx * gx + gy * gy).toDouble());
      if (m < 40) continue;
      final a = (math.atan2(gx, -gy) * 180 / math.pi + 90) % 180 - 90;
      if (a.abs() > 45) continue;
      final v = math.min(m, 200.0);
      hist[a.round() + 45] += v;
      total += v;
    }
  }
  if (total <= 0) return 0;
  var best = 0.0, at0 = 45;
  for (var i = 0; i < 91; i++) {
    var sum = 0.0;
    for (var j = math.max(0, i - 3); j <= math.min(90, i + 3); j++) {
      sum += hist[j];
    }
    if (sum > best) {
      best = sum;
      at0 = i;
    }
  }
  if (best / total < 0.18) return 0; // no clear direction: left as it is
  var mean = 0.0;
  for (var j = math.max(0, at0 - 3); j <= math.min(90, at0 + 3); j++) {
    mean += hist[j] * (j - 45);
  }
  final deg = mean / best;
  return deg.abs() < 4 ? 0 : deg;
}

/// The scale display cut out of [jpeg] and turned level, for the phone's own reader and for the AI.
Uint8List? askodoxEyesDisplayCrop(List<int> jpeg, AskodoxEyesBox box, {int maxW = 640, int quality = 90}) {
  final pic = img.decodeImage(Uint8List.fromList(jpeg));
  if (pic == null) return null;
  final (x, y, w, h) = askodoxEyesPixelBox(box, pic.width, pic.height);
  var cut = img.copyCrop(pic, x: x, y: y, width: w, height: h);
  final tilt = askodoxEyesTilt(cut);
  if (tilt != 0) {
    if (cut.width < 480) cut = img.copyResize(cut, width: cut.width * 2, interpolation: img.Interpolation.cubic);
    cut = img.copyRotate(cut, angle: -tilt, interpolation: img.Interpolation.linear);
  }
  if (cut.width > maxW) cut = img.copyResize(cut, width: maxW, interpolation: img.Interpolation.average);
  return img.encodeJpg(cut, quality: quality);
}

Future<File> _temp(List<int> bytes) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/eyes_${DateTime.now().microsecondsSinceEpoch}.jpg');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

Future<void> _drop(File f) async {
  try {
    await f.delete();
  } catch (_) {}
}

/// The parts to pixelate for the found faces: each face with its hair and chin.
List<(int, int, int, int)> askodoxEyesFaceRects(List<Face> faces) => [
      for (final f in faces)
        (
          (f.boundingBox.left - f.boundingBox.width * 0.3).round(),
          (f.boundingBox.top - f.boundingBox.height * 0.4).round(),
          (f.boundingBox.width * 1.6).round(),
          (f.boundingBox.height * 1.8).round(),
        )
    ];

/// A picture that may go to the AI: faces pixelated on this phone, at most [maxW] wide (640 for the setup picture). Null =
/// not safe to send (the picture could not be read, or the face check failed: then nothing leaves the phone).
Future<Uint8List?> askodoxEyesBlurForGuess(List<int> jpeg, {int maxW = 640}) async {
  final pic = img.decodeImage(Uint8List.fromList(jpeg));
  if (pic == null) return null;
  var small = pic.width > maxW ? img.copyResize(pic, width: maxW, interpolation: img.Interpolation.average) : pic;
  final file = await _temp(img.encodeJpg(small, quality: 90));
  final detector = FaceDetector(options: FaceDetectorOptions(performanceMode: FaceDetectorMode.accurate, minFaceSize: 0.02));
  try {
    askodoxEyesHideFaces(small, askodoxEyesFaceRects(await detector.processImage(InputImage.fromFilePath(file.path))));
    return img.encodeJpg(small, quality: 80);
  } catch (_) {
    return null;
  } finally {
    await detector.close();
    await _drop(file);
  }
}

/// Camera trial moment (slice 1b): faces blurred, then every block of writing pixelated, then 320 wide. Null when
/// either check fails: then nothing leaves this phone.
Future<Uint8List?> askodoxTrialMomentPicture(List<int> jpeg) async {
  final safe = await askodoxEyesBlurForGuess(jpeg);
  if (safe == null) return null;
  final pic = img.decodeImage(safe);
  if (pic == null) return null;
  final file = await _temp(safe);
  final reader = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    final text = await reader.processImage(InputImage.fromFilePath(file.path));
    final rects = [
      for (final b in text.blocks)
        (
          (b.boundingBox.left - 4).round(),
          (b.boundingBox.top - 4).round(),
          (b.boundingBox.width + 8).round(),
          (b.boundingBox.height + 8).round(),
        )
    ];
    askodoxEyesPixelate(pic, rects, block: 10);
    final small = pic.width > 320 ? img.copyResize(pic, width: 320, interpolation: img.Interpolation.average) : pic;
    var out = img.encodeJpg(small, quality: 70);
    if (out.length > 80000) out = img.encodeJpg(small, quality: 50);
    return out.length > 80000 ? null : out;
  } catch (_) {
    return null;
  } finally {
    await reader.close();
    await _drop(file);
  }
}

/// Reads the scale display on this phone. One recognizer for the whole run (created once, closed at stop).
class AskodoxEyesDisplayReader {
  final _reader = TextRecognizer(script: TextRecognitionScript.latin);

  /// The weight shown in [box] of [jpeg], or null when it can't be read for sure.
  Future<double?> read(List<int> jpeg, AskodoxEyesBox box, {int decimals = 2}) async {
    final crop = askodoxEyesDisplayCrop(jpeg, box, quality: 92);
    if (crop == null) return null;
    final file = await _temp(crop);
    try {
      final text = await _reader.processImage(InputImage.fromFilePath(file.path));
      return askodoxScaleValue(text.text, decimals: decimals);
    } catch (_) {
      return null;
    } finally {
      await _drop(file);
    }
  }

  Future<void> close() => _reader.close();
}

/// Counter camera (design counter-camera, binding 14): the ONE hand-over picture. The card machine's PIN pad [mask] is
/// pixelated first, then faces on the WHOLE picture (null = the face check failed: nothing leaves this phone), then
/// it is cut to the counter [box] grown by 10%.
Future<Uint8List?> askodoxEyesCounterPicture(List<int> jpeg, AskodoxEyesBox box, AskodoxEyesBox? mask) async {
  var pic = img.decodeImage(Uint8List.fromList(jpeg));
  if (pic == null) return null;
  if (mask != null) askodoxEyesPixelate(pic, [askodoxEyesPixelBox(mask, pic.width, pic.height)], block: 24);
  final safe = await askodoxEyesBlurForGuess(img.encodeJpg(pic, quality: 92));
  if (safe == null) return null;
  pic = img.decodeImage(safe);
  if (pic == null) return null;
  const grow = 0.1;
  final dx = (box.r - box.l) * grow, dy = (box.b - box.t) * grow;
  final zone = AskodoxEyesBox((box.l - dx).clamp(0.0, 1.0), (box.t - dy).clamp(0.0, 1.0), (box.r + dx).clamp(0.0, 1.0),
      (box.b + dy).clamp(0.0, 1.0));
  final (x, y, w, h) = askodoxEyesPixelBox(zone, pic.width, pic.height);
  return img.encodeJpg(img.copyCrop(pic, x: x, y: y, width: w, height: h), quality: 85);
}

/// Crowd counting (owner 2026-12-20): the on-phone AI's input squares for [boxes] (0..1, as [l, t, r, b]) cut from one
/// JPEG, decoded once; null when the picture can't be read. Runs in a background isolate (`compute`).
({List<AskodoxAiSquare> squares, int w, int h})? askodoxEyesCrowdSquares((List<int>, List<List<double>>) job) {
  final pic = img.decodeImage(Uint8List.fromList(job.$1));
  if (pic == null) return null;
  final upright = img.bakeOrientation(pic);
  return (
    squares: [
      for (final b in job.$2)
        () {
          final (x, y, w, h) = askodoxEyesPixelBox(AskodoxEyesBox(b[0], b[1], b[2], b[3]), upright.width, upright.height);
          return askodoxAiImageSquare(img.copyCrop(upright, x: x, y: y, width: w, height: h));
        }(),
    ],
    w: upright.width,
    h: upright.height,
  );
}
