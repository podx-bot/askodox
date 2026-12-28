import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart' show TextRecognitionScript, TextRecognizer;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../camera_ai/ai_frames.dart' show AskodoxAiYuv, askodoxAiYuvSquare;
import '../camera_ai/ai_vision.dart' show AskodoxAiLook, AskodoxAiVision;
import '../camera_eyes/eyes_logic.dart' show AskodoxEyesBox;
import '../camera_eyes/eyes_source.dart' show askodoxEyesYuvToRgb;
import '../camera_eyes/eyes_vision.dart' show askodoxEyesFaceRects, askodoxEyesHideFaces, askodoxEyesTilt;
import 'live_boxes.dart' show AskodoxLiveGeometry;
import 'live_talk.dart' show AskodoxLiveText, askodoxLivePick;

// THE LIVE LOOK, its pictures (owner 2026-12-27): everything heavy runs beside the screen (`compute`), so the live picture
// and the buttons never stand still. Nothing here is saved; the working files are deleted at once.

/// The part [box] (0..1 of the upright picture) of a camera frame in colour, [outW] pixels wide.
img.Image askodoxLiveCut(AskodoxAiYuv f, AskodoxEyesBox box, int outW) {
  final x0 = (box.l * f.viewW).floor().clamp(0, f.viewW - 1), y0 = (box.t * f.viewH).floor().clamp(0, f.viewH - 1);
  final w = ((box.r - box.l) * f.viewW).round().clamp(1, f.viewW - x0), h = ((box.b - box.t) * f.viewH).round().clamp(1, f.viewH - y0);
  final ow = outW.clamp(1, w), oh = (h * ow / w).round().clamp(1, h);
  final out = img.Image(width: ow, height: oh);
  for (var oy = 0; oy < oh; oy++) {
    final vy = y0 + ((oy + 0.5) * h / oh).floor();
    for (var ox = 0; ox < ow; ox++) {
      final vx = x0 + ((ox + 0.5) * w / ow).floor();
      final (px, py) = switch (f.rotate % 360) {
        90 => (vy, f.h - 1 - vx),
        180 => (f.w - 1 - vx, f.h - 1 - vy),
        270 => (f.w - 1 - vy, vx),
        _ => (vx, vy),
      };
      final yi = py * f.stride + px, ci = (py ~/ 2) * f.uvStride + (px ~/ 2) * f.uvStep;
      final (r, g, b) = askodoxEyesYuvToRgb(
          yi < f.y.length ? f.y[yi] : 0, ci < f.u.length ? f.u[ci] : 128, ci < f.v.length ? f.v[ci] : 128);
      out.setPixelRgb(ox, oy, r, g, b);
    }
  }
  return out;
}

Uint8List _cutJpeg((AskodoxAiYuv, AskodoxEyesBox, int) a) => img.encodeJpg(askodoxLiveCut(a.$1, a.$2, a.$3), quality: 88);

Uint8List? _hideFaces((Uint8List, List<(int, int, int, int)>) a) {
  final pic = img.decodeImage(a.$1);
  if (pic == null) return null;
  askodoxEyesHideFaces(pic, a.$2);
  return img.encodeJpg(pic, quality: 80);
}

/// The digit window cut out, made level and big enough for the phone's reader.
(Uint8List, int, int) _digitJpeg((AskodoxAiYuv, AskodoxEyesBox) a) {
  var cut = askodoxLiveCut(a.$1, a.$2, 640);
  if (cut.width < 320) cut = img.copyResize(cut, width: cut.width * 2, interpolation: img.Interpolation.cubic);
  final tilt = askodoxEyesTilt(cut);
  if (tilt != 0) cut = img.copyRotate(cut, angle: -tilt, interpolation: img.Interpolation.linear);
  return (img.encodeJpg(cut, quality: 92), cut.width, cut.height);
}

(Uint8List, int, int) _scaleJpeg((AskodoxAiYuv, AskodoxEyesBox) a) {
  final cut = askodoxLiveCut(a.$1, a.$2, 960);
  return (img.encodeJpg(cut, quality: 92), cut.width, cut.height);
}

Future<T?> _withFile<T>(List<int> bytes, Future<T?> Function(String path) use) async {
  File? file;
  try {
    file = File('${(await getTemporaryDirectory()).path}/live_${DateTime.now().microsecondsSinceEpoch}.jpg');
    await file.writeAsBytes(bytes, flush: true);
    return await use(file.path);
  } catch (_) {
    return null;
  } finally {
    try {
      await file?.delete();
    } catch (_) {}
  }
}

/// What he sees now, 720 wide, faces blurred ON THIS PHONE. Null = not safe, nothing is sent.
Future<Uint8List?> askodoxLiveSafePicture(AskodoxAiYuv f, AskodoxEyesBox visible) async {
  final small = await compute(_cutJpeg, (f, visible, 720));
  final detector = FaceDetector(options: FaceDetectorOptions(performanceMode: FaceDetectorMode.accurate, minFaceSize: 0.02));
  try {
    final rects = await _withFile<List<(int, int, int, int)>>(
        small, (path) async => askodoxEyesFaceRects(await detector.processImage(InputImage.fromFilePath(path))));
    return rects == null ? null : await compute(_hideFaces, (small, rects));
  } catch (_) {
    return null;
  } finally {
    try {
      await detector.close();
    } catch (_) {}
  }
}

(Uint8List, int) _sheet((List<AskodoxAiYuv>, AskodoxEyesBox, int) a) {
  final cuts = [for (final f in a.$1) askodoxLiveCut(f, a.$2, a.$3)];
  final sheet = img.Image(width: cuts.first.width, height: cuts.first.height * cuts.length);
  for (var i = 0; i < cuts.length; i++) {
    img.compositeImage(sheet, cuts[i], dstX: 0, dstY: i * cuts.first.height, blend: img.BlendMode.direct);
  }
  return (img.encodeJpg(sheet, quality: 88), cuts.length);
}

List<Uint8List>? _parts((Uint8List, int, List<(int, int, int, int)>, AskodoxEyesBox, int) a) {
  final (bytes, n, faces, part, longest) = a;
  final sheet = img.decodeImage(bytes);
  if (sheet == null) return null;
  askodoxEyesHideFaces(sheet, faces);
  final h = sheet.height ~/ n;
  final x = (part.l * sheet.width).floor().clamp(0, sheet.width - 1), y = (part.t * h).floor().clamp(0, h - 1);
  final w = ((part.r - part.l) * sheet.width).round().clamp(1, sheet.width - x), ph = ((part.b - part.t) * h).round().clamp(1, h - y);
  return [
    for (var i = 0; i < n; i++)
      () {
        var cut = img.copyCrop(sheet, x: x, y: i * h + y, width: w, height: ph);
        if (math.max(w, ph) > longest) {
          cut = w >= ph ? img.copyResize(cut, width: longest, interpolation: img.Interpolation.average) : img.copyResize(cut, height: longest, interpolation: img.Interpolation.average);
        }
        return img.encodeJpg(cut, quality: 75);
      }(),
  ];
}

/// The part [part] (shares of what he sees) of up to three pictures. The faces are looked for on EVERYTHING he sees, all pictures
/// on one sheet, and blurred before the part is cut out: half a face at the edge of a cut is not found any more. Null = not safe.
Future<List<Uint8List>?> askodoxLiveSafeParts(List<AskodoxAiYuv> frames, AskodoxEyesBox visible, AskodoxEyesBox part, {bool small = true}) async {
  if (frames.isEmpty) return null;
  final detector = FaceDetector(options: FaceDetectorOptions(performanceMode: FaceDetectorMode.accurate, minFaceSize: 0.02));
  try {
    final (sheet, n) = await compute(_sheet, (frames, visible, small ? 640 : 720));
    final rects = await _withFile<List<(int, int, int, int)>>(
        sheet, (path) async => askodoxEyesFaceRects(await detector.processImage(InputImage.fromFilePath(path))));
    return rects == null ? null : await compute(_parts, (sheet, n, rects, part, 640));
  } catch (_) {
    return null;
  } finally {
    try {
      await detector.close();
    } catch (_) {}
  }
}

/// A small clear picture of a moment. It never leaves this phone.
Future<Uint8List?> askodoxLiveMomentPicture(AskodoxAiYuv f, AskodoxEyesBox visible) async {
  try {
    return await compute(_cutJpeg, (f, visible, 480));
  } catch (_) {
    return null;
  }
}

/// A display in 32 x 12 grey cells: did its picture change?
List<int> askodoxLiveCells(AskodoxAiYuv f, AskodoxEyesBox box) {
  const w = 32, h = 12;
  final out = <int>[];
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final vx = ((box.l + (x + 0.5) / w * (box.r - box.l)) * f.viewW).floor().clamp(0, f.viewW - 1);
      final vy = ((box.t + (y + 0.5) / h * (box.b - box.t)) * f.viewH).floor().clamp(0, f.viewH - 1);
      final (px, py) = switch (f.rotate % 360) {
        90 => (vy, f.h - 1 - vx),
        180 => (f.w - 1 - vx, f.h - 1 - vy),
        270 => (f.w - 1 - vy, vx),
        _ => (vx, vy),
      };
      final i = py * f.stride + px;
      out.add(i >= 0 && i < f.y.length ? f.y[i] : 0);
    }
  }
  return out;
}

/// Every line of letters on the scale [scale] and round its digits [display], read on this phone. The server's box of the
/// digits is a good hint, not exact (public pictures, real model, 2026-12-27: 3 of 11 held them whole), so the phone looks
/// at the whole scale; when the weight is not among what it read there, the digit window alone is made level and read again.
/// Without [display] (nobody knows where it is) all of [scale] is read once.
Future<List<AskodoxLiveText>> askodoxLiveDigits(AskodoxAiYuv f, AskodoxEyesBox scale, AskodoxEyesBox? display, int? decimals) async {
  final at = display ?? scale, dw = at.r - at.l, dh = at.b - at.t;
  double c(double v) => v.clamp(0.0, 1.0);
  final window = AskodoxEyesBox(c(at.l - dw * 0.5), c(at.t - dh), c(at.r + dw * 0.5), c(at.b + dh));
  final all = display == null ? scale : AskodoxEyesBox(math.min(scale.l, window.l), math.min(scale.t, window.t), math.max(scale.r, window.r), math.max(scale.b, window.b));
  final reader = TextRecognizer(script: TextRecognitionScript.latin);
  try {
    Future<List<AskodoxLiveText>> read(AskodoxEyesBox part, (Uint8List, int, int) pic) async =>
        await _withFile<List<AskodoxLiveText>>(pic.$1, (path) async {
          final got = await reader.processImage(InputImage.fromFilePath(path));
          final w = part.r - part.l, h = part.b - part.t;
          return [
            for (final block in got.blocks)
              for (final l in block.lines)
                AskodoxLiveText(
                    l.text,
                    AskodoxEyesBox(part.l + w * l.boundingBox.left / pic.$2, part.t + h * l.boundingBox.top / pic.$3,
                        part.l + w * l.boundingBox.right / pic.$2, part.t + h * l.boundingBox.bottom / pic.$3)),
          ];
        }) ??
        const [];
    final lines = await read(all, await compute(_scaleJpeg, (f, all)));
    if (display == null || askodoxLivePick(lines, near: display, decimals: decimals) != null) return lines;
    final level = await read(window, await compute(_digitJpeg, (f, window)));
    return [...level, for (final l in lines) if (!level.any((o) => o.box.cover(l.box) > 0)) l]; // one window, one line
  } catch (_) {
    return const [];
  } finally {
    try {
      await reader.close();
    } catch (_) {}
  }
}

/// One look of the phone's own finder (free, nothing leaves the phone).
Future<AskodoxAiLook?> askodoxLiveSee(AskodoxAiYuv f) async =>
    AskodoxAiVision.instance.detect(await compute(askodoxAiYuvSquare, f), minScore: 0.35);

/// The phone's own senses for the live look; replaced in tests.
class AskodoxLiveSenses {
  const AskodoxLiveSenses({this.see = askodoxLiveSee, this.picture = askodoxLiveSafePicture, this.digits = askodoxLiveDigits,
      this.parts = askodoxLiveSafeParts, this.small = askodoxLiveMomentPicture, this.cells = askodoxLiveCells, this.turns = _turns, this.gravity = _gravity});
  final Future<AskodoxAiLook?> Function(AskodoxAiYuv f) see;
  final Future<Uint8List?> Function(AskodoxAiYuv f, AskodoxEyesBox visible) picture;
  final Future<List<AskodoxLiveText>> Function(AskodoxAiYuv f, AskodoxEyesBox scale, AskodoxEyesBox? display, int? decimals) digits;
  final Future<List<Uint8List>?> Function(List<AskodoxAiYuv> frames, AskodoxEyesBox visible, AskodoxEyesBox part, {bool small}) parts;
  final Future<Uint8List?> Function(AskodoxAiYuv f, AskodoxEyesBox visible) small;
  final List<int> Function(AskodoxAiYuv f, AskodoxEyesBox box) cells;
  final Stream<(double, double, double)> Function() turns, gravity;

  static Stream<(double, double, double)> _turns() =>
      gyroscopeEventStream(samplingPeriod: SensorInterval.uiInterval).map((e) => (e.x, e.y, e.z));
  static Stream<(double, double, double)> _gravity() =>
      accelerometerEventStream(samplingPeriod: SensorInterval.normalInterval).map((e) => (e.x, e.y, e.z));
}

final askodoxLiveSensesProvider = Provider<AskodoxLiveSenses>((ref) => const AskodoxLiveSenses());

/// The time the live look goes by; replaced in tests.
final askodoxLiveClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);
