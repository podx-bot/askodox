// Camera demo RUSH (owner 2026-12-20: "ఫాస్ట్ మూవింగ్ కెమెరాలో నడిపారా? crowd rush camera chesra").
// Runs the camera phone's own counting (the same steps as AskodoxEyesRunner's day / night looks) over the moving
// crowds that tool/camera_demo/rush.py drew, at the phone's real look rates, and writes what it counted beside the
// truth to RUSH_DIR/rush_result.json. Skips when RUSH_DIR is not set (normal test runs).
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
  final dir = Platform.environment['RUSH_DIR'];
  test('camera rush: counts beside the truth', () {
    final scenes = jsonDecode(File('$dir/rush.json').readAsStringSync()) as Map<String, dynamic>;
    final out = <String, Object?>{};
    final t0 = DateTime(2026, 12, 20, 11);
    List<int> frame(String scene, String f, int w, int h) => _grey(File('$dir/$scene/$f').readAsBytesSync(), w, h);

    // DAY: a line camera looked at every 0.6 s (door, road, unload): background -> blobs -> tracker
    for (final name in ['door', 'road', 'unload']) {
      final s = scenes[name] as Map<String, dynamic>;
      final line = AskodoxEyesLine.from(s['line'], s['inside'])!;
      final tracker = AskodoxEyesTracker(line);
      List<double>? bg;
      final perLook = <List<int>>[];
      var maxBlobs = 0;
      for (final f in s['frames'] as List) {
        final grey = frame(name, f['f'] as String, askodoxEyesGridW, askodoxEyesGridH);
        final before = bg;
        bg = askodoxEyesBackground(bg, grey);
        if (before == null) continue;
        final blobs = askodoxEyesBlobs([for (final v in before) v.round()], grey, askodoxEyesGridW, askodoxEyesGridH);
        if (blobs.length > maxBlobs) maxBlobs = blobs.length;
        final (i, o) = tracker.feed(blobs);
        perLook.add([i, o]);
      }
      out[name] = {'counted_in': tracker.ins, 'counted_out': tracker.outs, 'truth': s['truth'], 'max_blobs': maxBlobs};
    }

    // the earlier camera demo's single boy unloading 5 trips (must not get worse)
    final demo = Platform.environment['DEMO_FRAMES'];
    if (demo != null && demo.isNotEmpty) {
      final s = (jsonDecode(File('$demo/scenes.json').readAsStringSync()) as Map)['unload'] as Map;
      final tracker = AskodoxEyesTracker(AskodoxEyesLine.from(s['line'], s['inside'])!);
      List<double>? bg;
      for (final f in s['frames'] as List) {
        final grey = _grey(File('$demo/unload/${f['f']}').readAsBytesSync(), askodoxEyesGridW, askodoxEyesGridH);
        final before = bg;
        bg = askodoxEyesBackground(bg, grey);
        if (before == null) continue;
        final blobs = askodoxEyesBlobs([for (final v in before) v.round()], grey, askodoxEyesGridW, askodoxEyesGridH);
        tracker.feed(blobs);
      }
      out['demo_unload'] = {
        'counted_in': tracker.ins,
        'counted_out': tracker.outs,
        'truth': {'trips_in': 5},
      };
    }

    // DAY: the counter queue box (rough count = moving things in the box, the spot watch's visit peak)
    {
      final s = scenes['queue'] as Map<String, dynamic>;
      final box = AskodoxEyesBox.from(s['zone'])!;
      final frames = s['frames'] as List;
      final first = frame('queue', frames.first['f'] as String, askodoxEyesGridW, askodoxEyesGridH);
      final watch = AskodoxEyesSpotWatch(AskodoxEyesSpot(
          id: 'q',
          place: 'counter',
          box: box,
          ref: askodoxEyesCellsIn(box, first, askodoxEyesGridW, askodoxEyesGridH)));
      List<double>? bg;
      final counted = <int>[];
      var peak = 0;
      for (var k = 0; k < frames.length; k++) {
        final grey = frame('queue', frames[k]['f'] as String, askodoxEyesGridW, askodoxEyesGridH);
        final before = bg;
        bg = askodoxEyesBackground(bg, grey);
        if (before == null) continue;
        final blobs = askodoxEyesBlobs([for (final v in before) v.round()], grey, askodoxEyesGridW, askodoxEyesGridH);
        final at = t0.add(Duration(milliseconds: (frames[k]['t'] as num) * 1000 ~/ 1));
        final ch = watch.feed(grey, blobs, at);
        counted.add(askodoxEyesZoneCount(blobs, box));
        if (watch.peakNow > peak) peak = watch.peakNow;
        if (ch.ended != null && ch.ended!.peak > peak) peak = ch.ended!.peak;
      }
      out['queue'] = {'rough_per_look': counted, 'visit_peak': peak, 'truth': s['truth']};
    }

    // NIGHT: looks every 5 s (or sooner when the guard asks), started at every phase of the 5 s turn
    for (final name in ['night_run', 'night_walk', 'night_stay']) {
      final s = scenes[name] as Map<String, dynamic>;
      final frames = s['frames'] as List;
      final times = [for (final f in frames) (f['t'] as num).toDouble()];
      String nearest(double t) {
        var best = 0;
        for (var i = 0; i < times.length; i++) {
          if ((times[i] - t).abs() < (times[best] - t).abs()) best = i;
        }
        return frames[best]['f'] as String;
      }

      final phases = <Map<String, Object?>>[];
      for (var phase = 0.0; phase < 5.0; phase += 0.5) {
        final guard = AskodoxEyesNightGuard(threshold: askodoxMotionThreshold, w: askodoxMotionW);
        double? alarmAt;
        var t = phase;
        while (t <= times.last) {
          final g = frame(name, nearest(t), askodoxMotionW, askodoxMotionH);
          final at = t0.add(Duration(milliseconds: (t * 1000).round()));
          if (guard.feed(g, at) && alarmAt == null) alarmAt = t;
          t += guard.nextLook.inMilliseconds / 1000;
        }
        phases.add({'phase': phase, 'alarm_at': alarmAt});
      }
      final caught = phases.where((p) => p['alarm_at'] != null).length;
      out[name] = {'caught_of_phases': '$caught/${phases.length}', 'phases': phases, 'truth': s['truth']};
    }

    File('$dir/rush_result.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
    // ignore: avoid_print
    print('RUSH ${jsonEncode({
          for (final e in out.entries)
            e.key: (e.value as Map)
              ..remove('phases')
              ..remove('rough_per_look')
        })}');
  }, skip: dir == null || dir.isEmpty ? 'set RUSH_DIR' : false);
}
