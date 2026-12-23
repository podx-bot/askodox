// CAMERA DEMO (owner 2026-12-19): the REAL camera phone loop (AskodoxEyesRunner) watches demo CCTV "videos" of each
// role -- the bill counter, goods carried in, the counter scale, the cash drawer, people waiting at the counter, the
// shop at night -- and talks to a TEST server over real HTTP (the same routes the camera phone calls). Records what
// the phone saw, what it sent and what the server answered, for tool/camera_demo/report.py.
//
// Runs only when CAMERA_DEMO_CONFIG points at the config written by tool/camera_demo/run.py (a skip otherwise).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/camera_eyes/eyes_crypto.dart';
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_runner.dart';
import 'package:podx/features/camera_eyes/eyes_spots.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';

class _Api {
  _Api(this.base, this.token);
  final String base, token;
  final calls = <Map<String, Object?>>[];

  Future<Map<String, Object?>> post(String path, Map<String, Object?> body, {String? secret, String what = ''}) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('$base$path'));
      req.headers.set('Authorization', 'Bearer $token');
      req.headers.set('Content-Type', 'application/json');
      if (secret != null) req.headers.set('X-Eyes-Device', secret);
      req.add(utf8.encode(jsonEncode(body)));
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      Object? out;
      try {
        out = jsonDecode(text);
      } catch (_) {
        out = text;
      }
      calls.add({'path': path.replaceAll(RegExp(r'businesses/[^/]+'), 'businesses/:id'), 'what': what,
        'status': res.statusCode, 'answer': out is Map ? out : '$out'.substring(0, ('$out'.length).clamp(0, 300))});
      return out is Map<String, Object?> ? out : {'_status': res.statusCode, '_text': '$out'};
    } finally {
      client.close(force: true);
    }
  }
}

img.Image _decode(List<int> jpeg) => img.decodeJpg(Uint8List.fromList(jpeg))!;

List<int> _grey(List<int> jpeg, int w, int h) {
  final small = img.copyResize(_decode(jpeg), width: w, height: h, interpolation: img.Interpolation.average);
  return [
    for (final p in small) (p.r.toInt() * 30 + p.g.toInt() * 59 + p.b.toInt() * 11) ~/ 100,
  ];
}

List<int> _cropJpeg(List<int> jpeg, AskodoxEyesBox box, {AskodoxEyesBox? pixelate, int maxW = 1024}) {
  var im = _decode(jpeg);
  if (pixelate != null) {
    final x = (pixelate.l * im.width).round(), y = (pixelate.t * im.height).round();
    final w = ((pixelate.r - pixelate.l) * im.width).round(), h = ((pixelate.b - pixelate.t) * im.height).round();
    final part = img.copyCrop(im, x: x, y: y, width: w, height: h);
    final blocky = img.copyResize(img.copyResize(part, width: 6), width: w, height: h,
        interpolation: img.Interpolation.nearest);
    img.compositeImage(im, blocky, dstX: x, dstY: y);
  }
  final x = (box.l * im.width).round(), y = (box.t * im.height).round();
  im = img.copyCrop(im, x: x, y: y, width: ((box.r - box.l) * im.width).round(), height: ((box.b - box.t) * im.height).round());
  if (im.width > maxW) im = img.copyResize(im, width: maxW);
  return img.encodeJpg(im, quality: 85);
}

AskodoxEyesBox _box(Object? raw) => AskodoxEyesBox.from(raw)!;

String _hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

Future<Map<String, Object?>> _runScene(String name, Map<String, Object?> cfg, Map<String, Object?> scene) async {
  final framesDir = cfg['frames'] as String;
  final outDir = Directory('${cfg['out']}/$name')..createSync(recursive: true);
  final shop = (cfg['shops'] as Map)[(cfg['scene_shop'] as Map)[name]] as Map;
  final biz = shop['id'] as String;
  final api = _Api(cfg['base'] as String, shop['owner_token'] as String);
  final key = askodoxEyesNewKey();
  final reg = await api.post('/api/pos/businesses/$biz/camera-eyes/device', {'kid': askodoxEyesKid(key)},
      what: 'this phone becomes the camera phone');
  final secret = '${reg['secret']}';
  final frames = [for (final f in scene['frames'] as List) f as Map];
  List<int> frameBytes(String f) => File('$framesDir/$name/$f').readAsBytesSync();

  // the spots the owner draws at setup, each with its EMPTY picture taken on his yes
  final cams = <AskodoxEyesCam>[];
  List<int> grid(List<int> jpeg) => _grey(jpeg, askodoxEyesGridW, askodoxEyesGridH);
  List<int> refFor(String frame, AskodoxEyesBox box) =>
      askodoxEyesCellsIn(box, grid(frameBytes(frame)), askodoxEyesGridW, askodoxEyesGridH);
  final spots = <AskodoxEyesSpot>[];
  if (scene['spot'] is Map) {
    final s = scene['spot'] as Map;
    final box = _box(s['box']);
    spots.add(AskodoxEyesSpot(
        id: 's1',
        place: s['place'] as String,
        box: box,
        digits: s['digits'] == null ? null : _box(s['digits']),
        decimals: (s['decimals'] as int?) ?? 2,
        mask: scene['mask'] == null ? null : _box(scene['mask']),
        ref: refFor(scene['ref_frame'] as String, box)));
  }
  if (scene['spots'] is List) {
    var i = 0;
    for (final s in scene['spots'] as List) {
      final place = (s as Map)['place'] as String;
      final box = _box(s['box']);
      spots.add(AskodoxEyesSpot(
          id: 's${++i}', place: place, box: box, ref: refFor((scene['ref_frames'] as Map)[place] as String, box)));
    }
  }
  final line = scene['line'] == null ? null : AskodoxEyesLine.from(scene['line'], scene['inside']);
  cams.add(AskodoxEyesCam(
      no: 1,
      name: name,
      place: name == 'unload' ? 'unload' : (name == 'night' ? 'door' : 'counter'),
      line: line,
      spots: spots,
      night: name == 'night'));

  final start = DateTime.now().toUtc();
  var now = start;
  // the runner works in India wall time (device clock + 5:30); the shop's hours below are India time too
  DateTime ist(DateTime device) => device.toUtc().add(const Duration(hours: 5, minutes: 30));
  final nightScene = name == 'night';
  // the shop's night: around now for the night scene, a few hours away for the day scenes
  final nightFrom = nightScene
      ? _hhmm(ist(now).subtract(const Duration(hours: 1)))
      : _hhmm(ist(now).add(const Duration(hours: 3)));
  final nightTo = nightScene ? _hhmm(ist(now).add(const Duration(hours: 5))) : _hhmm(ist(now).add(const Duration(hours: 6)));
  var phone = AskodoxEyesPhone(
      secret: secret, cams: cams, item: 'chicken', perTrip: 10, practiceDone: '2026-12-01', nudgeOn: name == 'queue');
  var current = frames.first['f'] as String;
  final notes = <Map<String, Object?>>[], boxes = <Map<String, Object?>>[], sees = <Map<String, Object?>>[];
  final timeline = <Map<String, Object?>>[];
  var seeN = 0, askN = 0;
  final runner = AskodoxEyesRunner(
    businessId: biz,
    phone: phone,
    keyB64: key,
    nightFrom: nightFrom,
    nightTo: nightTo,
    meat: name == 'unload' || name == 'scale',
    clock: () => now,
    onNote: (te, en) => notes.add({'at': now.difference(start).inSeconds, 'te': te, 'en': en, 'frame': current}),
    io: AskodoxEyesRunnerIo(
      picture: (cam, {bool sub = true}) async => frameBytes(current),
      grey: (jpeg, w, h) async => _grey(jpeg, w, h),
      // ML Kit (the phone's own text reader) does not run in this test: null = "could not read", the same as a
      // phone that cannot read the display. The runner then sends ONE crop to the AI (unload scale only).
      readDisplay: (jpeg, box, decimals) async => null,
      crop: (jpeg, box) => base64Encode(_cropJpeg(jpeg, box, maxW: 480)),
      ask: (b64, decimals) async {
        askN++;
        File('${outDir.path}/scale_crop_$askN.jpg').writeAsBytesSync(base64Decode(b64));
        final out = await api.post('/api/pos/businesses/$biz/camera-eyes/ask', {'data': b64, 'decimals': decimals}, secret: secret,
            what: 'AI reads the scale digits the phone could not read');
        final kg = out['kg'];
        return kg is num ? kg.toDouble() : null;
      },
      putBox: (box, {bool news = false, String? hint}) async {
        final opened = await askodoxEyesOpen(box, keyB64: key, businessId: biz);
        boxes.add({'at': now.difference(start).inSeconds, 'hint': hint, 'news': news, 'payload': opened.payload});
        final out = await api.post('/api/pos/businesses/$biz/camera-eyes/relay', {'box': box, 'news': news, 'hint': hint},
            secret: secret, what: 'sealed numbers box${hint == null ? '' : ' ($hint)'}');
        return out['id'] != null;
      },
      alert: (camName) async {
        await api.post('/api/pos/businesses/$biz/camera-eyes/alert', {'cam_name': 'కౌంటర్ కెమెరా', 'kind': 'motion'},
            secret: secret, what: 'night: movement -> ONE alarm on the owner phone');
      },
      alive: (from, to) async {
        final out = await api.post('/api/pos/businesses/$biz/camera-eyes/alive', {'guard_from': from, 'guard_to': to},
            secret: secret, what: 'camera phone alive${from == null ? '' : ' + tonight\'s guard'}');
        // the server's clock is NOT handed back: this test runs the shop's day on a fast clock (the real phone
        // corrects its clock with it)
        return out.isEmpty ? null : null;
      },
      savePhone: (p) async => phone = p,
      counterSee: (cam, box, mask, seq, crossed) async {
        seeN++;
        final shot = _cropJpeg(frameBytes(current), box, pixelate: mask); // PIN pad pixelated first, like the phone
        File('${outDir.path}/counter_sent_$seeN.jpg').writeAsBytesSync(shot);
        final out = await api.post('/api/pos/businesses/$biz/counter-camera/see',
            {'data': base64Encode(shot), 'seq': seq, 'crossed': crossed}, secret: secret,
            what: 'ONE hand-over picture -> "bill it?"');
        sees.add({'at': now.difference(start).inSeconds, 'frame': current, 'answer': out});
        if (out['stopped'] == true) return 'stopped';
        if (out['seen'] == true || out['again'] == true) return 'seen';
        if (out['seen'] == false) return 'none';
        return 'fail';
      },
    ),
  );

  for (final f in frames) {
    current = f['f'] as String;
    timeline.add({'at': now.difference(start).inSeconds, 'frame': current, 'label': f['label']});
    for (var s = 0; s < (f['secs'] as int); s++) {
      await runner.tick();
      // let a counter picture's call finish before the next look (the real phone looks every 0.6 s meanwhile)
      for (var k = 0; k < 60 && seeN > sees.length; k++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      now = now.add(const Duration(seconds: 1));
    }
  }
  // 16 quiet minutes (an unloading closes after 15 minutes without trips; counts go every 5 minutes) ...
  final quiet = frames.last['f'] as String;
  current = quiet;
  for (var i = 0; i < 33; i++) {
    now = now.add(const Duration(seconds: 30));
    await runner.tick();
  }
  // ... then the shop closes, so the day's numbers box leaves the phone (drawer, scale sales, visits)
  if (!nightScene) {
    final i = ist(now);
    var close = DateTime.utc(i.year, i.month, i.day, int.parse(nightFrom.substring(0, 2)), int.parse(nightFrom.substring(3)));
    if (close.isBefore(i)) close = close.add(const Duration(days: 1));
    now = close.subtract(const Duration(hours: 5, minutes: 30)).add(const Duration(minutes: 5));
    for (var k = 0; k < 3; k++) {
      await runner.tick();
      now = now.add(const Duration(seconds: 2));
    }
  }
  final result = {
    'scene': name,
    'shop': (cfg['scene_shop'] as Map)[name],
    'frames': frames.length,
    'notes': notes,
    'boxes': boxes,
    'counter_sees': sees,
    'scale_asks': askN,
    'calls': api.calls,
    'pending_sales': phone.pendingSales,
    'today': runner.today,
    'counter_asks': runner.counterAsks,
  };
  File('${outDir.path}/phone.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(result));
  return result;
}

void main() {
  final path = Platform.environment['CAMERA_DEMO_CONFIG'];
  if (path == null || !File(path).existsSync()) {
    test('camera demo (needs CAMERA_DEMO_CONFIG from tool/camera_demo/run.py)', () {}, skip: 'no demo config');
    return;
  }
  HttpOverrides.global = null; // real HTTP to the local TEST server only
  final cfg = jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;
  final scenes = jsonDecode(File('${cfg['frames']}/scenes.json').readAsStringSync()) as Map<String, Object?>;
  for (final name in (cfg['scene_shop'] as Map).keys) {
    test('camera demo: $name', () async {
      final r = await _runScene(name as String, cfg, scenes[name] as Map<String, Object?>);
      // the demo records; it does not fail on what the camera did (the report judges it)
      expect(r['frames'], greaterThan(0));
    }, timeout: const Timeout(Duration(minutes: 20)));
  }
}
