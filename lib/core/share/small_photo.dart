import 'dart:math' show max;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A photo made small enough to send (full audit 2026-12-28): a scanned paper or a chosen file came at its full size and was
/// refused as "too large", though the person cannot make it smaller. Upright, at most [side] points on its long side, JPEG;
/// still over [most] bytes = smaller once more, until it fits. The phone opens it itself (also HEIC and PNG); the writing goes
/// on beside the screen. Null = not a picture this phone can open.
Future<Uint8List?> askodoxSmallPhoto(Uint8List bytes, {int side = 1600, int quality = 85, int? most}) async {
  var points = side, good = quality;
  for (var round = 0; round < 5; round++) {
    final jpeg = await _photo(bytes, points, good);
    if (jpeg == null || most == null || jpeg.length <= most) return jpeg;
    points = points * 4 ~/ 5;
    good = max(60, good - 8);
  }
  return null;
}

/// Bill and paper photos: small letters stay readable at 2000 points.
const askodoxPaperSide = 2000;

/// The photo as it is when it is light enough, else a small one of it; what cannot be opened stays as it was.
Future<Uint8List> askodoxLightPhoto(Uint8List bytes, {int over = 1 << 20, int side = askodoxPaperSide, int? most}) async {
  if (bytes.length <= over) return bytes;
  final small = await askodoxSmallPhoto(bytes, side: side, most: most);
  return small == null || small.length >= bytes.length ? bytes : small;
}

Future<Uint8List?> _photo(Uint8List bytes, int side, int quality) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(buffer, getTargetSize: (w, h) {
      final long = max(w, h);
      if (long <= side) return ui.TargetImageSize(width: w, height: h);
      return ui.TargetImageSize(width: max(1, w * side ~/ long), height: max(1, h * side ~/ long));
    });
    final frame = await codec.getNextFrame();
    final picture = frame.image;
    final points = await picture.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    final w = picture.width, h = picture.height;
    picture.dispose();
    codec.dispose();
    if (points == null) return null;
    return await compute(_jpeg, (points.buffer.asUint8List(points.offsetInBytes, points.lengthInBytes), w, h, quality));
  } catch (_) {
    return null;
  }
}

Uint8List _jpeg((Uint8List, int, int, int) a) {
  final (rgba, w, h, quality) = a;
  // What is see-through becomes white, as on paper.
  for (var i = 0; i < rgba.length; i += 4) {
    final see = rgba[i + 3];
    if (see == 255) continue;
    for (var c = 0; c < 3; c++) {
      rgba[i + c] = 255 - (255 - rgba[i + c]) * see ~/ 255;
    }
    rgba[i + 3] = 255;
  }
  final picture = img.Image.fromBytes(width: w, height: h, bytes: rgba.buffer, bytesOffset: rgba.offsetInBytes, numChannels: 4);
  return img.encodeJpg(picture, quality: quality);
}
