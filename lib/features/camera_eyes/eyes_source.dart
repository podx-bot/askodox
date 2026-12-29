import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'eyes_clips.dart' show askodoxEyesShrinkJpeg;
import 'eyes_dvr.dart';
import 'eyes_onvif.dart';
import 'eyes_helper.dart';
import 'eyes_rtsp.dart';
import 'eyes_store.dart';

// Camera eyes: ONE camera source for every look (owner 2026-12-11). The base is the phone's own back camera, so a
// small shop with no CCTV gets the same trips, scale reading, yes / no / stop cards and night guard; a DVR's
// cameras are the extra. Camera number 0 is always this phone's camera, DVR channels are 1..16, old phones on the
// same Wi-Fi are 21 and up (eyes_helper.dart), 20 is this phone's FRONT camera (eyes_dual.dart, owner 2026-12-11:
// "front and back camera together").
// Counting looks are only in memory. The one thing written down is the main phone's own loop recording of the
// phone cameras (eyes_recorder.dart), kept on that phone only; nothing goes to ASKODOX.

/// The camera number that means "this phone's own back camera".
const askodoxEyesPhoneCam = 0;

/// What one look at a phone camera needs. The plugin camera (one side at a time) and the native together mode
/// (both sides at once, eyes_dual.dart) both give it. Every method returns null while the side is off, still
/// settling its light after opening, or its frame is old: a stale frame must never count as a steady weighing.
abstract class AskodoxEyesLens {
  bool get ready;

  /// Bumps every time the side is (re)opened: the runner then forgets its tracks and night baseline for it.
  int get generation;

  /// A grey grid straight from the camera (no JPEG on the way).
  Future<List<int>?> look(int outW, int outH);
  Future<List<int>?> picture({bool sub = true});
  Future<List<int>?> colorPicture({int outW = 320});
}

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

/// One RGB colour from YUV (BT.601, video range is close enough for a shop picture).
(int, int, int) askodoxEyesYuvToRgb(int y, int u, int v) {
  final d = u - 128, e = v - 128;
  int c(double x) => x.round().clamp(0, 255);
  return (c(y + 1.402 * e), c(y - 0.344136 * d - 0.714136 * e), c(y + 1.772 * d));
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

/// The phone's own camera, kept open while camera eyes runs. It keeps only the LATEST frame in memory (grey is
/// enough to count, read a scale and guard) and makes a small JPEG only when a look needs one: grey for the AI's
/// setup guess and the scale reader, colour for the main phone's recording.
class AskodoxEyesPhoneCamera implements AskodoxEyesLens {
  AskodoxEyesPhoneCamera(
      {this.lowMemory = false,
      this.front = false,
      this.settle = Duration.zero,
      this.minGap = const Duration(milliseconds: 250)});

  /// 2 GB phones: a smaller picture keeps the app from being closed.
  final bool lowMemory;

  /// The phone's FRONT camera (camera 20) instead of the back one.
  final bool front;

  /// After opening, looks wait this long past the first frame (the light is still settling: taking turns between
  /// the two sides reopens the camera every few seconds, and that first second would look like movement).
  final Duration settle;

  /// The least time between two kept frames: 250 ms for camera eyes (4 a second is plenty); the camera AI page
  /// asks for 120 ms on a road or a skipping rope (owner 2026-12-11, design camera-ai-modes 7).
  final Duration minGap;
  CameraController? _controller;
  Uint8List? _y, _u, _v;
  int _w = 0, _h = 0, _stride = 0, _rotate = 0, _uvStride = 0, _uvStep = 1;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _firstAt;
  bool failed = false;
  int _generation = 0;
  String _id = '';

  CameraController? get controller => _controller;
  @override
  bool get ready => _y != null && _fresh;
  @override
  int get generation => _generation;

  /// The camera's own id ("0", "1" ...) and the picture size it gave: the together mode opens the SAME lens at
  /// the same shape, so every line and box drawn at setup still fits.
  String get id => _id;
  (int, int)? get size => _y == null ? null : (_w, _h);

  bool get _settled => _firstAt != null && DateTime.now().difference(_firstAt!) >= settle;

  /// The latest frame is recent: a camera that stopped (app in the background, another app took it) must not
  /// keep giving its last picture, or a still scale reads as the same weight again and again.
  bool get _fresh => _settled && DateTime.now().difference(_last) <= const Duration(seconds: 2);

  /// The lens [start] would open (null = this phone has none on that side). Nothing is opened.
  static Future<CameraDescription?> pick({required bool front}) async {
    final cameras = await availableCameras();
    final want = front ? CameraLensDirection.front : CameraLensDirection.back;
    final match = cameras.where((c) => c.lensDirection == want).firstOrNull;
    return front ? match : (match ?? cameras.firstOrNull);
  }

  Future<bool> start() async {
    if (_controller != null) return true;
    try {
      final back = await pick(front: front);
      if (back == null) throw StateError('no camera');
      _rotate = back.sensorOrientation;
      _id = back.name;
      _firstAt = null;
      final c = CameraController(back, lowMemory ? ResolutionPreset.low : ResolutionPreset.medium,
          enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
      await c.initialize();
      _controller = c;
      await c.startImageStream(_onFrame);
      failed = false;
      _generation++;
      return true;
    } catch (_) {
      failed = true;
      await stop();
      return false;
    }
  }

  void _onFrame(CameraImage frame) {
    final now = DateTime.now();
    if (now.difference(_last) < minGap) return;
    _last = now;
    _firstAt ??= now;
    final plane = frame.planes.first;
    _y = Uint8List.fromList(plane.bytes); // the camera reuses its buffer
    _w = frame.width;
    _h = frame.height;
    _stride = plane.bytesPerRow;
    if (frame.planes.length >= 3) {
      _u = Uint8List.fromList(frame.planes[1].bytes);
      _v = Uint8List.fromList(frame.planes[2].bytes);
      _uvStride = frame.planes[1].bytesPerRow;
      _uvStep = frame.planes[1].bytesPerPixel ?? 1;
    } else {
      _u = _v = null;
    }
  }

  /// The latest colour frame exactly as the camera gave it (camera AI turns it into its own square), or null while
  /// off, settling, stale, or grey only. The planes are this frame's own copies.
  ({Uint8List y, Uint8List u, Uint8List v, int w, int h, int stride, int uvStride, int uvStep, int rotate})? get raw {
    final y = _y, u = _u, v = _v;
    if (y == null || u == null || v == null || !_fresh) return null;
    return (y: y, u: u, v: v, w: _w, h: _h, stride: _stride, uvStride: _uvStride, uvStep: _uvStep, rotate: _rotate);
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
    if (y == null || !_fresh) return null;
    return askodoxEyesYToGrey(y, _w, _h, _stride, outW, outH, rotate: _rotate);
  }

  @override
  Future<List<int>?> look(int outW, int outH) async => grey(outW, outH);

  /// A grey JPEG of the latest frame, upright; [sub] = small (looks), else full size (scale digits, setup).
  @override
  Future<List<int>?> picture({bool sub = true}) async {
    final y = _y;
    if (y == null || !_fresh) return null;
    final turned = _rotate % 180 != 0;
    final viewW = turned ? _h : _w, viewH = turned ? _w : _h;
    final outW = sub ? 320.clamp(1, viewW) : viewW;
    final outH = (viewH * outW / viewW).round();
    final args = (y, _w, _h, _stride, outW, outH, _rotate);
    return compute(_greyJpeg, args);
  }

  /// A small COLOUR JPEG of the latest frame, upright ([outW] wide), for the recording. Grey when the camera gave
  /// no colour planes.
  @override
  Future<List<int>?> colorPicture({int outW = 320}) async {
    final y = _y, u = _u, v = _v;
    if (y == null || !_fresh) return null;
    if (u == null || v == null) return picture(sub: true);
    final turned = _rotate % 180 != 0;
    final viewW = turned ? _h : _w, viewH = turned ? _w : _h;
    final w = outW.clamp(1, viewW);
    final h = (viewH * w / viewW).round();
    return compute(_colorJpeg, (y, u, v, _w, _h, _stride, _uvStride, _uvStep, w, h, _rotate));
  }

  Future<void> stop() async {
    final c = _controller;
    _controller = null;
    _y = _u = _v = null;
    _firstAt = null;
    if (c == null) return;
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } catch (_) {}
    try {
      await c.dispose();
    } catch (_) {}
  }
}

/// A grey JPEG of one raw frame, upright: [sub] = 320 wide, else full size. Shared by the plugin camera and the
/// together mode (eyes_dual.dart), so both sides give the same picture.
Future<List<int>> askodoxEyesFrameGreyJpeg(Uint8List y, int w, int h, int stride, int rotate, {bool sub = true}) {
  final turned = rotate % 180 != 0;
  final viewW = turned ? h : w, viewH = turned ? w : h;
  final outW = sub ? 320.clamp(1, viewW) : viewW;
  final outH = (viewH * outW / viewW).round();
  return compute(_greyJpeg, (y, w, h, stride, outW, outH, rotate));
}

/// A small colour JPEG of one raw frame, upright ([outW] wide), for the recording.
Future<List<int>> askodoxEyesFrameColorJpeg(
    Uint8List y, Uint8List u, Uint8List v, int w, int h, int stride, int uvStride, int uvStep, int rotate,
    {int outW = 320}) {
  final turned = rotate % 180 != 0;
  final viewW = turned ? h : w, viewH = turned ? w : h;
  final ow = outW.clamp(1, viewW);
  final oh = (viewH * ow / viewW).round();
  return compute(_colorJpeg, (y, u, v, w, h, stride, uvStride, uvStep, ow, oh, rotate));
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

List<int> _colorJpeg((Uint8List, Uint8List, Uint8List, int, int, int, int, int, int, int, int) a) {
  final (y, u, v, w, h, stride, uvStride, uvStep, outW, outH, rotate) = a;
  final turned = rotate % 180 != 0;
  final viewW = turned ? h : w, viewH = turned ? w : h;
  final pic = img.Image(width: outW, height: outH);
  for (var oy = 0; oy < outH; oy++) {
    for (var ox = 0; ox < outW; ox++) {
      final vx = ((ox + 0.5) * viewW / outW).floor().clamp(0, viewW - 1);
      final vy = ((oy + 0.5) * viewH / outH).floor().clamp(0, viewH - 1);
      final (px, py) = switch (rotate % 360) {
        90 => (vy, h - 1 - vx),
        180 => (w - 1 - vx, h - 1 - vy),
        270 => (w - 1 - vy, vx),
        _ => (vx, vy),
      };
      final yi = py * stride + px, ci = (py ~/ 2) * uvStride + (px ~/ 2) * uvStep;
      final (r, g, b) = askodoxEyesYuvToRgb(yi < y.length ? y[yi] : 0, ci < u.length ? u[ci] : 128,
          ci < v.length ? v[ci] : 128);
      pic.setPixelRgb(ox, oy, r, g, b);
    }
  }
  return img.encodeJpg(pic, quality: 70);
}

/// Every look goes through here: camera 0 = this phone, 20 = its front camera, 1..16 = the DVR, 21 and up = old
/// phones on the Wi-Fi, 1000 and up = ONVIF IP cameras, 1801 and up = RTSP cameras. One
/// place, so every camera-eyes feature works the same with a phone alone, a DVR, old phones, or all of them.
/// It also notes, per phone camera, when its picture last MOVED (the recorder keeps more pictures then) and since
/// when an old phone has stopped answering (off the Wi-Fi, battery dead).
class AskodoxEyesSources {
  AskodoxEyesSources({
    this.phone,
    this.front,
    this.closeLenses,
    this.dvr,
    this.onvif = const [],
    this.rtsp,
    Map<int, AskodoxEyesHelperLink>? helpers,
    AskodoxEyesHelperClient? helperClient,
    this.onMoved,
    DateTime Function()? clock,
  })  : helpers = helpers ?? {},
        _client = helperClient ?? ((helpers ?? const {}).isEmpty ? null : AskodoxEyesHelperClient()),
        _clock = clock ?? DateTime.now;

  /// This phone's back camera (0) and front camera (20); either may be missing.
  final AskodoxEyesLens? phone, front;

  /// Closes the phone lenses (the plugin camera, or the together mode) when the run stops.
  final Future<void> Function()? closeLenses;
  final AskodoxEyesDvr? dvr;

  /// ONVIF cameras / recorders (phase 2): camera 1000 + 100 x index + channel is channel of onvif[index].
  final List<AskodoxEyesDvr> onvif;

  /// RTSP cameras (phase 3 H, cameras 1801 and up): grey grids straight from the phone's decoder.
  final AskodoxEyesRtspHub? rtsp;
  final Map<int, AskodoxEyesHelperLink> helpers;

  /// An old phone was found again at a new address (the router gave it another one): save the link.
  final void Function(int cam, AskodoxEyesHelperLink link)? onMoved;
  AskodoxEyesHelperClient? _client;
  final DateTime Function() _clock;

  final Map<int, DateTime> motionAt = {}, offlineSince = {};
  final Map<int, (DateTime, List<int>?)> _ipCache = {};
  final Map<int, Future<List<int>?>> _ipFetch = {};
  final Map<int, int> _fails = {};
  final Map<int, List<int>> _lastGrid = {};
  final Map<int, DateTime> _lastRefind = {};
  final Map<int, int> _gen = {};

  AskodoxEyesHelperClient get _helperClient => _client ??= AskodoxEyesHelperClient();

  AskodoxEyesLens? _lens(int cam) => cam == askodoxEyesPhoneCam ? phone : front;

  /// How many times the phone camera [cam] has been (re)opened; 0 for every other camera.
  int generation(int cam) => askodoxEyesIsOwnPhone(cam) ? (_lens(cam)?.generation ?? 0) : 0;

  Future<List<int>?> picture(int cam, {bool sub = true}) async {
    // this phone's cameras never fall through to the DVR (20 is not a DVR channel)
    if (askodoxEyesIsOwnPhone(cam)) return await _lens(cam)?.picture(sub: sub);
    final link = helpers[cam];
    if (link != null) return _mark(cam, await _helperClient.picture(_known(cam, link), sub: sub));
    if (askodoxOnvifSplit(cam) case (final i, final ch)) {
      if (i >= onvif.length) return null;
      // the runner and the recorder may ask at the same moment: one request to the camera, shared (its sign-in state
      // is shared too, so two at once could look like a wrong password)
      final key = sub ? cam : -cam;
      final cached = _ipCache[key];
      if (cached != null && _clock().difference(cached.$1) < const Duration(milliseconds: 400)) return cached.$2;
      final running = _ipFetch[key];
      if (running != null) return await running;
      final f = onvif[i].picture(ch, sub: sub);
      _ipFetch[key] = f;
      try {
        final got = await f;
        if (got != null) _ipCache[key] = (_clock(), got);
        return got;
      } finally {
        _ipFetch.remove(key);
      }
    }
    // RTSP: kept cameras only (the others give grey looks, never a wait)
    if (askodoxEyesIsRtsp(cam)) return await rtsp?.picture(cam);
    return await dvr?.picture(cam, sub: sub);
  }

  /// A small colour picture for the recording, at most [outW] wide: phone cameras, old phones, and (event clips,
  /// owner 2026-12-22) IP cameras with no storage of their own -- ONVIF and the RTSP cameras this phone keeps open.
  /// DVR channels: null (the DVR records them).
  Future<List<int>?> colorPicture(int cam, {int outW = 320}) async {
    if (askodoxEyesIsOwnPhone(cam)) return await _lens(cam)?.colorPicture(outW: outW);
    final link = helpers[cam];
    if (link != null) return _mark(cam, await _helperClient.picture(_known(cam, link), sub: true));
    List<int>? jpeg;
    if (askodoxOnvifSplit(cam) != null) {
      jpeg = await picture(cam, sub: true);
    } else if (askodoxEyesIsRtsp(cam)) {
      jpeg = await rtsp?.picture(cam);
    }
    if (jpeg == null) return null;
    // IP pictures can be big (a main stream): never kept or sent at that size
    return await askodoxEyesShrinkJpeg(jpeg, outW) ?? jpeg;
  }

  /// The fast path for phone cameras (a grey grid, no JPEG); null for a DVR camera, whose looks come as JPEGs.
  Future<List<int>?> look(int cam, int w, int h) async {
    List<int>? g;
    if (askodoxEyesIsOwnPhone(cam)) {
      g = await _lens(cam)?.look(w, h);
    } else if (helpers[cam] case final link?) {
      final t0 = _clock();
      g = _mark(cam, await _helperClient.look(_known(cam, link), w, h));
      if (!offlineSince.containsKey(cam)) _note(g == null || _clock().difference(t0) > const Duration(seconds: 1));
    } else if (askodoxEyesIsRtsp(cam)) {
      g = await rtsp?.look(cam, w, h);
    } else {
      return null;
    }
    if (g != null) {
      // a phone side that was just reopened (taking turns) starts a fresh comparison: the jump is not movement
      final gen = generation(cam);
      if (_gen[cam] != gen) {
        _gen[cam] = gen;
        _lastGrid.remove(cam);
      }
      _motion(cam, g);
    }
    return g;
  }

  final List<(DateTime, bool)> _looks = [];

  void _note(bool slow) {
    final now = _clock();
    _looks.add((now, slow));
    _looks.removeWhere((e) => now.difference(e.$1) > const Duration(minutes: 1));
  }

  /// The Wi-Fi is struggling with the old phones: over the last minute at least 10 looks and a third or more of
  /// them slow (over a second) or lost. Phones already off the Wi-Fi are not counted (they get their own line).
  bool get wifiBusy {
    final now = _clock();
    final recent = [for (final e in _looks) if (now.difference(e.$1) <= const Duration(minutes: 1)) e.$2];
    if (recent.length < 10) return false;
    return recent.where((s) => s).length * 3 >= recent.length;
  }

  void _motion(int cam, List<int> g) {
    final before = _lastGrid[cam];
    _lastGrid[cam] = g;
    if (before == null || before.length != g.length) return;
    var moved = 0;
    for (var i = 0; i < g.length; i++) {
      if ((g[i] - before[i]).abs() >= 24) moved++;
    }
    if (moved >= 3) motionAt[cam] = _clock();
  }

  T? _mark<T>(int cam, T? got) {
    if (got != null) {
      _fails.remove(cam);
      offlineSince.remove(cam);
      return got;
    }
    final n = (_fails[cam] ?? 0) + 1;
    _fails[cam] = n;
    if (n >= 3) {
      offlineSince.putIfAbsent(cam, _clock);
      unawaited(_refind(cam));
    }
    return null;
  }

  /// The old phone stopped answering: maybe the router gave it a new address. Looks for it by its id, once a minute.
  Future<void> _refind(int cam) async {
    final link = helpers[cam];
    if (link == null) return;
    final now = _clock();
    final last = _lastRefind[cam];
    if (last != null && now.difference(last) < const Duration(minutes: 1)) return;
    _lastRefind[cam] = now;
    final found = await _helperClient.scan();
    for (final f in found) {
      if (f.id == link.id && f.host != link.host) {
        var moved = link.moved(f.host);
        // Everybody on the Wi-Fi can say this id: the key goes there only when the phone shows that it holds it. One that
        // never could (an older app on it) is followed as before.
        final shows = await _helperClient.holdsKey(moved) == true;
        if (!shows && link.proves) continue;
        if (shows) moved = moved.proven();
        helpers[cam] = moved;
        onMoved?.call(cam, moved);
        return;
      }
    }
  }

  Future<Map<String, Object?>?> helperStatus(int cam) async {
    final link = helpers[cam];
    return link == null ? null : _helperClient.status(link);
  }

  final _asked = <int>{};

  /// An old phone paired before it could show that it holds the key is asked once in a run: when its app was updated since,
  /// that is remembered, and from then on only that phone gets the key.
  AskodoxEyesHelperLink _known(int cam, AskodoxEyesHelperLink link) {
    if (!link.proves && _asked.add(cam)) {
      unawaited(_helperClient.holdsKey(link).then((shows) {
        if (shows != true || helpers[cam] != link) return;
        final known = link.proven();
        helpers[cam] = known;
        onMoved?.call(cam, known);
      }));
    }
    return link;
  }

  Future<void> close() async {
    await closeLenses?.call();
    dvr?.close();
    for (final o in onvif) {
      o.close();
    }
    await rtsp?.close();
    _client?.close();
  }
}
