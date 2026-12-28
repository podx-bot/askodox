import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart' show DeviceOrientation;

/// Live camera frames for ML Kit, shared by the creator camera and the live face check.

/// NV21 bytes of a frame (the camera gives NV21 when asked; some phones still give YUV 420 planes).
Uint8List? askodoxNv21(CameraImage image) {
  if (image.planes.length == 1) return image.planes.first.bytes;
  if (image.planes.length != 3) return null;
  final w = image.width, h = image.height;
  final out = Uint8List(w * h + 2 * (w ~/ 2) * (h ~/ 2));
  final y = image.planes[0];
  var o = 0;
  for (var row = 0; row < h; row++) {
    out.setRange(o, o + w, y.bytes, row * y.bytesPerRow);
    o += w;
  }
  final u = image.planes[1], v = image.planes[2];
  final px = u.bytesPerPixel ?? 1;
  for (var row = 0; row < h ~/ 2; row++) {
    for (var col = 0; col < w ~/ 2; col++) {
      final i = row * u.bytesPerRow + col * px;
      if (i >= v.bytes.length || i >= u.bytes.length) return out;
      out[o++] = v.bytes[i];
      out[o++] = u.bytes[i];
    }
  }
  return out;
}

/// How far the phone itself is turned, in degrees.
int askodoxDeviceTurn(DeviceOrientation o) => switch (o) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
