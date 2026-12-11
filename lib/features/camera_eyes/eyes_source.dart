import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'eyes_dvr.dart';

// Camera eyes: ONE camera source for every look (owner 2026-12-11). The base is the phone's own back camera, so a
// small shop with no CCTV gets the same trips, scale reading, yes / no / stop cards and night guard; a DVR's
// cameras are the extra. Camera number 0 is always this phone's camera, DVR channels are 1..16.
// Frames are only looked at in memory: nothing is recorded or saved, on the phone or in ASKODOX.

/// The camera number that means "this phone's own back camera".
const askodoxEyesPhoneCam = 0;

/// Turns the camera's brightness plane (Y of YUV) into an [outW] x [outH] grey grid as the PERSON sees the
/// picture: [rotate] is the sensor's turn (0 / 90 / 180 / 270) so a phone standing upright gives an upright grid.
/// Each output cell is the average of the source pixels it covers (a few samples, fast enough for 600 ms looks).
List<int> askodoxEyesYToGrey(Uint8List y, int w, int h, int stride, int outW, int outH, {int rotate = 0}) {
  final turned = rotate % 180 != 0;
  final viewW = turned ? h : w, viewH = turned ? w : h;
  final out = List<int>.filled(outW * outH, 0);
  const samples = 3; // 3 x 3 samples per cell
  for (var oy = 0; oy < outH; oy++) {
    for (var ox = 0; ox < outW; ox++) {
      var sum = 0, n = 0;
      for (var sy = 0; sy < samples; sy++) {
        for (var sx = 0; sx < samples; sx++) {
          // a point in the upright view ...
          final vx = ((ox + (sx + 0.5) / samples) * viewW / outW).floor().clamp(0, viewW - 1);
          final vy = ((oy + (sy + 0.5) / samples) * viewH / outH).floor().clamp(0, viewH - 1);
          // ... back to the sensor's own rows and columns
          final (px, py) = switch (rotate % 360) {
            90 => (vy, h - 1 - vx),
            180 => (w - 1 - vx, h - 1 - vy),
            270 => (w - 1 - vy, vx),
            _ => (vx, vy),
          };
          final i = py * stride + px;
          if (i >= 0 && i < y.length) {
            sum += y[i];
            n++;
          }
        }
      }
      out[oy * outW + ox] = n == 0 ? 0 : sum ~/ n;
    }
  }
  return out;
}

/// What the stand guide tells the person about where the phone is placed, from two looks a second apart.
enum AskodoxEyesStand { ok, dark, bright, shaking, waiting }

/// [now] / [before] are 48 x 32 grids. Dark = mostly black (night without a light, or the lens covered);
/// bright = mostly white (pointing at the sun or a tube light); shaking = the WHOLE picture moved (a hand, not a
/// stand). A person walking across one part of the picture is fine.
AskodoxEyesStand askodoxEyesStandHint(List<int> now, List<int>? before) {
  if (now.isEmpty) return AskodoxEyesStand.waiting;
  final mean = now.reduce((a, b) => a + b) / now.length;
  if (mean < 28) return AskodoxEyesStand.dark;
  if (mean > 235) return AskodoxEyesStand.bright;
  if (before == null || before.length != now.length) return AskodoxEyesStand.waiting;
  var moved = 0;
  for (var i = 0; i < now.length; i++) {
    if ((now[i] - before[i]).abs() >= 24) moved++;
  }
  return moved / now.length > 0.55 ? AskodoxEyesStand.shaking : AskodoxEyesStand.ok;
}

/// The phone's own camera, kept open while camera eyes runs. It keeps only the LATEST frame's brightness plane in
/// memory (grey is enough to count, read a scale and guard; colour is never needed) and makes a small grey JPEG
/// only when a look needs one (the AI's setup guess, the scale reader).
class AskodoxEyesPhoneCamera {
  AskodoxEyesPhoneCamera({this.lowMemory = false});

  /// 2 GB phones: a smaller picture keeps the app from being closed.
  final bool lowMemory;
  CameraController? _controller;
  Uint8List? _y;
  int _w = 0, _h = 0, _stride = 0, _rotate = 0;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  bool failed = false;

  CameraController? get controller => _controller;
  bool get ready => _y != null;

  Future<bool> start() async {
    if (_controller != null) return true;
    try {
      final cameras = await availableCameras();
      final back = cameras.where((c) => c.lensDirection == CameraLensDirection.back).firstOrNull ?? cameras.firstOrNull;
      if (back == null) throw StateError('no camera');
      _rotate = back.sensorOrientation;
      final c = CameraController(back, lowMemory ? ResolutionPreset.low : ResolutionPreset.medium,
          enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
      await c.initialize();
      _controller = c;
      await c.startImageStream(_onFrame);
      failed = false;
      return true;
    } catch (_) {
      failed = true;
      await stop();
      return false;
    }
  }

  void _onFrame(CameraImage frame) {
    final now = DateTime.now();
    if (now.difference(_last).inMilliseconds < 250) return; // 4 frames a second is plenty
    _last = now;
    final plane = frame.planes.first;
    _y = Uint8List.fromList(plane.bytes); // the camera reuses its buffer
    _w = frame.width;
    _h = frame.height;
    _stride = plane.bytesPerRow;
  }

  /// Waits up to [wait] for the first frame (just after start).
  Future<bool> firstFrame({Duration wait = const Duration(seconds: 4)}) async {
    final until = DateTime.now().add(wait);
    while (_y == null && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return _y != null;
  }

  /// Grey grid straight from the camera (no JPEG on the way).
  List<int>? grey(int outW, int outH) {
    final y = _y;
    if (y == null) return null;
    return askodoxEyesYToGrey(y, _w, _h, _stride, outW, outH, rotate: _rotate);
  }

  /// A grey JPEG of the latest frame, upright; [sub] = small (looks), else full size (scale digits, setup).
  Future<List<int>?> picture({bool sub = true}) async {
    final y = _y;
    if (y == null) return null;
    final turned = _rotate % 180 != 0;
    final viewW = turned ? _h : _w, viewH = turned ? _w : _h;
    final outW = sub ? 320.clamp(1, viewW) : viewW;
    final outH = (viewH * outW / viewW).round();
    final args = (y, _w, _h, _stride, outW, outH, _rotate);
    return compute(_greyJpeg, args);
  }

  Future<void> stop() async {
    final c = _controller;
    _controller = null;
    _y = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }
}

List<int> _greyJpeg((Uint8List, int, int, int, int, int, int) a) {
  final (y, w, h, stride, outW, outH, rotate) = a;
  final grey = askodoxEyesYToGrey(y, w, h, stride, outW, outH, rotate: rotate);
  final pic = img.Image(width: outW, height: outH, numChannels: 1);
  for (var i = 0; i < grey.length; i++) {
    pic.setPixelR(i % outW, i ~/ outW, grey[i]);
  }
  return img.encodeJpg(pic, quality: 80);
}

/// Every look goes through here: camera 0 = this phone, 1.. = the DVR. One place, so every camera-eyes feature
/// works the same with a phone alone, a DVR alone, or both.
class AskodoxEyesSources {
  AskodoxEyesSources({this.phone, this.dvr});
  final AskodoxEyesPhoneCamera? phone;
  final AskodoxEyesDvr? dvr;

  Future<List<int>?> picture(int cam, {bool sub = true}) async =>
      cam == askodoxEyesPhoneCam ? await phone?.picture(sub: sub) : await dvr?.picture(cam, sub: sub);

  /// The fast path for the phone camera (no JPEG); null for a DVR camera, whose looks come as JPEGs.
  Future<List<int>?> look(int cam, int w, int h) async => cam == askodoxEyesPhoneCam ? phone?.grey(w, h) : null;

  Future<void> close() async {
    await phone?.stop();
    dvr?.close();
  }
}
