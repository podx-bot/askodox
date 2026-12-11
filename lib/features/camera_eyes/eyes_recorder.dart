import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

// Camera eyes RECORDING (owner 2026-12-11): with old phones as cameras, the MAIN phone keeps the recording, like a
// DVR. Small colour pictures of each phone camera, more of them when something moves (one a second) and one a minute
// when nothing does, so 2 days fit on an ordinary phone. Kept ONLY on this phone, in a folder Android does not back
// up; never sent to ASKODOX. When the days are up or the space limit is reached, the oldest hour is removed first.

const _device = MethodChannel('com.askodox.app/device');

/// Folder for the recording: Android's no-backup folder (falls back to the cache folder).
Future<Directory> askodoxEyesRecordDir() async {
  String? base;
  try {
    base = await _device.invokeMethod<String>('noBackupDir');
  } catch (_) {}
  base ??= (await getApplicationCacheDirectory()).path;
  final d = Directory('$base/askodox_eyes_rec');
  await d.create(recursive: true);
  return d;
}

/// Free space on the phone in bytes, or null when the phone does not say.
Future<int?> askodoxEyesFreeBytes() async {
  try {
    return await _device.invokeMethod<int>('freeBytes');
  } catch (_) {
    return null;
  }
}

/// The recording may use at most half the free space (plus what it already uses), between 300 MB and 8 GB;
/// 2 GB when the phone does not say.
int askodoxEyesRecordCap(int? freeBytes, int usedBytes) {
  const mb = 1024 * 1024;
  if (freeBytes == null) return 2048 * mb;
  return ((freeBytes + usedBytes) ~/ 2).clamp(300 * mb, 8192 * mb);
}

String _two(int n) => n.toString().padLeft(2, '0');
String askodoxEyesRecDay(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}';

/// One hour of one camera's recording.
class AskodoxEyesRecHour {
  const AskodoxEyesRecHour(this.cam, this.day, this.hour, this.frames);
  final int cam;
  final String day, hour;
  final int frames;
}

class AskodoxEyesRecorder {
  AskodoxEyesRecorder({
    required this.dir,
    required this.cams,
    required this.picture,
    required this.motionAt,
    this.keepDays = 2,
    int? capBytes,
    DateTime Function()? clock,
  })  : capBytes = capBytes ?? 2048 * 1024 * 1024,
        _clock = clock ?? DateTime.now;

  final Directory dir;
  final List<int> cams;
  final Future<List<int>?> Function(int cam) picture;
  final DateTime? Function(int cam) motionAt;
  final int keepDays;
  int capBytes;
  final DateTime Function() _clock;

  final Map<int, DateTime> _last = {};
  DateTime? _lastTrim;
  int? _used;
  bool _busy = false;

  /// When recordings last had to be cut short (oldest hours deleted inside [keepDays] because the space cap was
  /// reached). Null when every chosen day still fits.
  DateTime? squeezedAt;
  Timer? _timer;

  void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => unawaited(tick()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// One step: a picture from each camera that is due. Public for tests.
  Future<void> tick() async {
    if (_busy || keepDays <= 0) return;
    _busy = true;
    try {
      final now = _clock();
      final due = <int>[];
      for (final cam in cams) {
        final m = motionAt(cam);
        final moving = m != null && now.difference(m) < const Duration(seconds: 5);
        final last = _last[cam];
        if (last == null || now.difference(last) >= (moving ? const Duration(seconds: 1) : const Duration(minutes: 1))) {
          _last[cam] = now;
          due.add(cam);
        }
      }
      // Many old phones (no limit): fetch four pictures at a time, so one slow phone does not hold up the rest.
      for (var i = 0; i < due.length; i += 4) {
        final batch = due.sublist(i, (i + 4).clamp(0, due.length));
        final pics = await Future.wait([for (final cam in batch) picture(cam)]);
        for (var j = 0; j < batch.length; j++) {
          final pic = pics[j];
          if (pic == null) continue;
          final f = File('${dir.path}/${batch[j]}/${askodoxEyesRecDay(now)}/${_two(now.hour)}/'
              '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}.jpg');
          await f.parent.create(recursive: true);
          await f.writeAsBytes(pic, flush: false);
          _used = (_used ?? await usedBytes()) + pic.length;
        }
      }
      if (_lastTrim == null || now.difference(_lastTrim!) >= const Duration(minutes: 10) || (_used ?? 0) > capBytes) {
        _lastTrim = now;
        await trim();
      }
    } catch (_) {
      // a full disk or a removed folder: try again next second
    } finally {
      _busy = false;
    }
  }

  Future<int> usedBytes() async {
    var n = 0;
    if (!await dir.exists()) return 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) n += await e.length();
    }
    return n;
  }

  /// Removes days older than [keepDays], then the oldest hours until under [capBytes].
  Future<void> trim() async {
    final today = _clock();
    final oldest = askodoxEyesRecDay(DateTime(today.year, today.month, today.day - (keepDays - 1)));
    final hours = <(String, Directory)>[];
    if (!await dir.exists()) return;
    await for (final camDir in dir.list(followLinks: false)) {
      if (camDir is! Directory) continue;
      await for (final dayDir in camDir.list(followLinks: false)) {
        if (dayDir is! Directory) continue;
        final day = dayDir.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (day.compareTo(oldest) < 0) {
          await dayDir.delete(recursive: true);
          continue;
        }
        await for (final hourDir in dayDir.list(followLinks: false)) {
          if (hourDir is Directory) hours.add(('$day/${hourDir.uri.pathSegments.where((s) => s.isNotEmpty).last}', hourDir));
        }
      }
    }
    var used = await usedBytes();
    hours.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, d) in hours) {
      if (used <= capBytes) break;
      squeezedAt = today; // space ran out before [keepDays]: the owner sees a line on the main phone
      var n = 0;
      await for (final f in d.list(recursive: true)) {
        if (f is File) n += await f.length();
      }
      await d.delete(recursive: true);
      used -= n;
    }
    _used = used;
  }

  /// What is recorded, newest first.
  static Future<List<AskodoxEyesRecHour>> hours(Directory dir) async {
    final out = <AskodoxEyesRecHour>[];
    if (!await dir.exists()) return out;
    await for (final camDir in dir.list(followLinks: false)) {
      if (camDir is! Directory) continue;
      final cam = int.tryParse(camDir.uri.pathSegments.where((s) => s.isNotEmpty).last);
      if (cam == null) continue;
      await for (final dayDir in camDir.list(followLinks: false)) {
        if (dayDir is! Directory) continue;
        final day = dayDir.uri.pathSegments.where((s) => s.isNotEmpty).last;
        await for (final hourDir in dayDir.list(followLinks: false)) {
          if (hourDir is! Directory) continue;
          final n = await hourDir.list().where((f) => f is File && f.path.endsWith('.jpg')).length;
          if (n > 0) out.add(AskodoxEyesRecHour(cam, day, hourDir.uri.pathSegments.where((s) => s.isNotEmpty).last, n));
        }
      }
    }
    out.sort((a, b) => '${b.day}${b.hour}'.compareTo('${a.day}${a.hour}'));
    return out;
  }

  /// The pictures of one hour, in time order.
  static Future<List<File>> frames(Directory dir, AskodoxEyesRecHour h) async {
    final d = Directory('${dir.path}/${h.cam}/${h.day}/${h.hour}');
    if (!await d.exists()) return const [];
    final files = [await for (final f in d.list()) if (f is File && f.path.endsWith('.jpg')) f];
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  /// Removes the whole recording (sign-out, or the owner turns recording off).
  static Future<void> clear() async {
    try {
      final d = await askodoxEyesRecordDir();
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }
}

/// "14:05:32" from a recorded picture's file name.
String askodoxEyesRecTime(File f) {
  final name = f.uri.pathSegments.last.replaceAll('.jpg', '');
  return name.length == 6 ? '${name.substring(0, 2)}:${name.substring(2, 4)}:${name.substring(4, 6)}' : name;
}
