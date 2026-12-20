// Camera demo, OWNER'S VIDEOS (owner 2026-12-20): ordinary videos turned into CCTV looks (tool/camera_demo/cctv.py)
// go through the camera phone's own counting, the same steps as AskodoxEyesRunner's day / night looks. CLIP_CONFIG
// names each clip's folder and the cameras placed on it (a door / unload line, a box to count people in, a spot that
// turns taken / free, a night watch); the result is a time line of what the phone did, written beside the expected
// answer to CLIP_CONFIG's folder as clip_result.json. Skips when CLIP_CONFIG is not set.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:podx/features/camera_eyes/eyes_logic.dart';
import 'package:podx/features/camera_eyes/eyes_spots.dart';
import 'package:podx/features/shop_cameras/shop_cameras_logic.dart';

List<int> _grey(List<int> jpeg, int w, int h) {
  final small = img.copyResize(img.decodeJpg(Uint8List.fromList(jpeg))!,
      width: w, height: h, interpolation: img.Interpolation.average);
  return [for (final p in small) (p.r.toInt() * 30 + p.g.toInt() * 59 + p.b.toInt() * 11) ~/ 100];
}

void main() {
  final config = Platform.environment['CLIP_CONFIG'];
  test('owner videos: what the camera phone did, beside the expected answer', () {
    final cfg = jsonDecode(File(config!).readAsStringSync()) as Map<String, dynamic>;
    final base = File(config).parent.path;
    final t0 = DateTime(2026, 12, 20, 10);
    final results = <Map<String, Object?>>[];
    for (final clip in (cfg['clips'] as List).cast<Map<String, dynamic>>()) {
      final dir = '$base/${clip['dir']}';
      final meta = jsonDecode(File('$dir/clip.json').readAsStringSync()) as Map<String, dynamic>;
      final frames = (meta['frames'] as List).cast<Map<String, dynamic>>();
      final roles = (clip['roles'] as List).cast<Map<String, dynamic>>();
      final events = <Map<String, Object?>>[];
      // DAY looks (every frame of the clip): background -> moving things -> line / box / spot
      final lines = {
        for (final r in roles)
          if (r['kind'] == 'line') r['name'] as String: AskodoxEyesTracker(AskodoxEyesLine.from(r['line'], r['inside'])!)
      };
      final boxes = {
        for (final r in roles)
          if (r['kind'] == 'zone') r['name'] as String: AskodoxEyesBox.from(r['box'])!
      };
      final zoneMax = {for (final k in boxes.keys) k: 0};
      final spots = <String, AskodoxEyesSpotWatch>{};
      List<double>? bg;
      for (final fr in frames) {
        final at = t0.add(Duration(milliseconds: ((fr['t'] as num) * 1000).round()));
        final grey = _grey(File('$dir/${fr['f']}').readAsBytesSync(), askodoxEyesGridW, askodoxEyesGridH);
        for (final r in roles.where((r) => r['kind'] == 'spot')) {
          // the owner says "empty now" on the clip's first look (or the look named in the config)
          spots.putIfAbsent(r['name'] as String, () {
            final box = AskodoxEyesBox.from(r['box'])!;
            final refFrame = (r['empty_at'] as String?) ?? fr['f'] as String;
            final ref = _grey(File('$dir/$refFrame').readAsBytesSync(), askodoxEyesGridW, askodoxEyesGridH);
            return AskodoxEyesSpotWatch(AskodoxEyesSpot(
                id: r['name'] as String,
                place: (r['place'] as String?) ?? 'counter',
                box: box,
                ref: askodoxEyesCellsIn(box, ref, askodoxEyesGridW, askodoxEyesGridH)));
          });
        }
        final before = bg;
        bg = askodoxEyesBackground(bg, grey);
        if (before == null) continue;
        final blobs = askodoxEyesBlobs([for (final v in before) v.round()], grey, askodoxEyesGridW, askodoxEyesGridH);
        for (final e in lines.entries) {
          final (i, o) = e.value.feed(blobs);
          if (i + o > 0) events.add({'t': fr['t'], 'camera': e.key, 'in': i, 'out': o});
        }
        for (final e in boxes.entries) {
          final n = askodoxEyesZoneCount(blobs, e.value);
          if (n > zoneMax[e.key]!) zoneMax[e.key] = n;
        }
        for (final e in spots.entries) {
          final ch = e.value.feed(grey, blobs, at);
          if (ch.started) events.add({'t': fr['t'], 'camera': e.key, 'spot': 'taken'});
          final v = ch.ended;
          if (v != null) {
            events.add({'t': fr['t'], 'camera': e.key, 'spot': 'free', 'busy_s': v.seconds, 'peak': v.peak});
          }
        }
      }
      // NIGHT watch: looks as the phone takes them (3 s, 1 s after movement), from the nearest frame
      for (final r in roles.where((r) => r['kind'] == 'night')) {
        final guard = AskodoxEyesNightGuard(threshold: askodoxMotionThreshold, w: askodoxMotionW);
        final times = [for (final f in frames) (f['t'] as num).toDouble()];
        var t = 0.0;
        while (t <= times.last) {
          var k = 0;
          for (var i = 0; i < times.length; i++) {
            if ((times[i] - t).abs() < (times[k] - t).abs()) k = i;
          }
          final g = _grey(File('$dir/${frames[k]['f']}').readAsBytesSync(), askodoxMotionW, askodoxMotionH);
          if (guard.feed(g, t0.add(Duration(milliseconds: (t * 1000).round())))) {
            events.add({'t': double.parse(t.toStringAsFixed(1)), 'camera': r['name'], 'night': 'alarm'});
          }
          t += guard.nextLook.inMilliseconds / 1000;
        }
      }
      results.add({
        'clip': clip['name'],
        'looks': frames.length,
        'counted': {
          for (final e in lines.entries) e.key: {'in': e.value.ins, 'out': e.value.outs},
          for (final e in zoneMax.entries) e.key: {'most_at_once': e.value},
        },
        'events': events,
        'expected': clip['expected'],
      });
    }
    File('$base/clip_result.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(results));
    // ignore: avoid_print
    print('CLIPS ${jsonEncode([for (final r in results) {'clip': r['clip'], 'counted': r['counted'], 'expected': r['expected']}])}');
  }, skip: config == null || config.isEmpty ? 'set CLIP_CONFIG' : false);
}
