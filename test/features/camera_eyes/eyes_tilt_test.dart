import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_vision.dart';

/// A display: a pale panel with a dark window, its long edges [deg] downhill to the right.
img.Image _display(double deg) {
  final pic = img.Image(width: 240, height: 180);
  img.fill(pic, color: img.ColorRgb8(235, 235, 235));
  final a = deg * math.pi / 180;
  for (var y = 0; y < 180; y++) {
    for (var x = 0; x < 240; x++) {
      final dx = x - 120.0, dy = y - 90.0;
      final u = dx * math.cos(a) + dy * math.sin(a), v = -dx * math.sin(a) + dy * math.cos(a);
      if (u.abs() < 80 && v.abs() < 26) pic.setPixelRgb(x, y, 60, 70, 65);
    }
  }
  return pic;
}

void main() {
  test('the tilt of a scale display is found from its edges', () {
    for (final d in <double>[-32, -20, 12, 30]) {
      expect(askodoxEyesTilt(_display(d)), closeTo(d, 2.5), reason: '$d');
    }
    expect(askodoxEyesTilt(_display(0)), 0);
    expect(askodoxEyesTilt(_display(2)), 0); // nearly level: left as it is
    expect(askodoxEyesTilt(img.Image(width: 100, height: 60)), 0);
  });

  test('the cut display comes out level', () {
    const box = AskodoxEyesBox(0.05, 0.05, 0.95, 0.95);
    for (final d in <double>[-30, 25]) {
      final out = askodoxEyesDisplayCrop(img.encodeJpg(_display(d), quality: 95), box)!;
      final pic = img.decodeImage(out)!;
      // the middle only: the corners of a turned picture are empty
      final mid = img.copyCrop(pic,
          x: pic.width ~/ 5, y: pic.height ~/ 4, width: pic.width * 3 ~/ 5, height: pic.height ~/ 2);
      expect(askodoxEyesTilt(mid).abs(), lessThan(5), reason: '$d');
    }
  });
}
