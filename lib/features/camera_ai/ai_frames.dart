import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../camera_eyes/eyes_source.dart' show askodoxEyesYuvToRgb;
import 'ai_detect.dart';

// CAMERA AI: pictures into the object finder's 320 x 320 RGB square. The picture keeps its shape (letterbox: the
// long side fills the square, the short side is centred on black), so a lying animal still looks lying.

/// One camera frame (YUV 420, as the camera plugin / the native dual camera give it). [rotate] = the sensor's turn
/// (0 / 90 / 180 / 270) that makes it upright; [mirror] = flip left-right (front camera, so it looks like a mirror).
class AskodoxAiYuv {
  const AskodoxAiYuv(this.y, this.u, this.v, this.w, this.h, this.stride, this.uvStride, this.uvStep,
      {this.rotate = 0, this.mirror = false});
  final Uint8List y, u, v;
  final int w, h, stride, uvStride, uvStep, rotate;
  final bool mirror;

  bool get turned => rotate % 180 != 0;
  int get viewW => turned ? h : w;
  int get viewH => turned ? w : h;
}

/// The square input and where the picture sits in it.
class AskodoxAiSquare {
  const AskodoxAiSquare(this.rgb, this.box, this.aspect);
  final Uint8List rgb; // askodoxAiSide * askodoxAiSide * 3
  final AskodoxAiLetterbox box;
  final double aspect; // upright picture width / height
}

/// YUV frame -> letterboxed square (nearest pixel; fast enough for `compute` at a few frames a second).
AskodoxAiSquare askodoxAiYuvSquare(AskodoxAiYuv f) {
  const side = askodoxAiSide;
  final box = AskodoxAiLetterbox.fit(f.viewW, f.viewH);
  final out = Uint8List(side * side * 3);
  final x0 = (box.padX * side).round(), y0 = (box.padY * side).round();
  final pw = (box.scaleX * side).round().clamp(1, side), ph = (box.scaleY * side).round().clamp(1, side);
  for (var oy = 0; oy < ph; oy++) {
    final vy = ((oy + 0.5) * f.viewH / ph).floor().clamp(0, f.viewH - 1);
    for (var ox = 0; ox < pw; ox++) {
      var vx = ((ox + 0.5) * f.viewW / pw).floor().clamp(0, f.viewW - 1);
      if (f.mirror) vx = f.viewW - 1 - vx;
      final (px, py) = switch (f.rotate % 360) {
        90 => (vy, f.h - 1 - vx),
        180 => (f.w - 1 - vx, f.h - 1 - vy),
        270 => (f.w - 1 - vy, vx),
        _ => (vx, vy),
      };
      final yi = py * f.stride + px, ci = (py ~/ 2) * f.uvStride + (px ~/ 2) * f.uvStep;
      final (r, g, b) = askodoxEyesYuvToRgb(
          yi < f.y.length ? f.y[yi] : 0, ci < f.u.length ? f.u[ci] : 128, ci < f.v.length ? f.v[ci] : 128);
      final o = ((y0 + oy) * side + (x0 + ox)) * 3;
      if (o + 2 >= out.length) continue;
      out[o] = r;
      out[o + 1] = g;
      out[o + 2] = b;
    }
  }
  return AskodoxAiSquare(out, box, f.viewW / f.viewH);
}

/// A decoded still picture (a photo, a DVR / old-phone JPEG) -> letterboxed square.
AskodoxAiSquare askodoxAiImageSquare(img.Image picture) {
  const side = askodoxAiSide;
  final box = AskodoxAiLetterbox.fit(picture.width, picture.height);
  final out = Uint8List(side * side * 3);
  final x0 = (box.padX * side).round(), y0 = (box.padY * side).round();
  final pw = (box.scaleX * side).round().clamp(1, side), ph = (box.scaleY * side).round().clamp(1, side);
  final small = img.copyResize(picture, width: pw, height: ph, interpolation: img.Interpolation.average);
  for (var oy = 0; oy < ph; oy++) {
    for (var ox = 0; ox < pw; ox++) {
      final p = small.getPixel(ox, oy);
      final o = ((y0 + oy) * side + (x0 + ox)) * 3;
      if (o + 2 >= out.length) continue;
      out[o] = p.r.toInt();
      out[o + 1] = p.g.toInt();
      out[o + 2] = p.b.toInt();
    }
  }
  return AskodoxAiSquare(out, box, picture.width / picture.height);
}

/// JPEG / PNG bytes -> square, or null when the bytes are not a picture.
AskodoxAiSquare? askodoxAiBytesSquare(Uint8List bytes) {
  final picture = img.decodeImage(bytes);
  if (picture == null) return null;
  return askodoxAiImageSquare(img.bakeOrientation(picture));
}
