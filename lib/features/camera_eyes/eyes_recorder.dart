import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'eyes_clips.dart';
import 'eyes_dual.dart' show askodoxEyesHeat, askodoxEyesLowBattery;

// Camera eyes RECORDING (owner 2026-12-11): with old phones as cameras, the MAIN phone keeps the recording, like a
// DVR. Small colour pictures of each phone camera, more of them when something moves (one a second) and a smaller one
// every 2 s when nothing does (owner 2026-12-22, was one a minute), so a gap can be scrubbed through. IP cameras with no
// SD card / NVR are recorded here too, and every recorded camera makes EVENT CLIPS (eyes_clips.dart). Kept ONLY on this phone, in a folder Android does not back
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
    this.clipDir,
    this.ringCams = const {},
    this.ringBytes = 16 * 1024 * 1024,
    this.ipCam,
    this.health,
    this.grey,
    this.eventLook,
    this.onClip,
    this.maxInFlight = 4,
  })  : capBytes = capBytes ?? 2048 * 1024 * 1024,
        _clock = clock ?? DateTime.now,
        _ring = AskodoxEyesRing(maxBytes: ringBytes);

  final Directory dir;
  final List<int> cams;

  /// A small colour picture of [cam], at most [outW] wide.
  final Future<List<int>?> Function(int cam, int outW) picture;

  /// When [cam] last moved by another check (the runner's grid looks, an IP camera's own ONVIF event); this phone's
  /// clock ([DateTime.now]), like this recorder's.
  final DateTime? Function(int cam) motionAt;
  final int keepDays;
  int capBytes;
  final DateTime Function() _clock;

  /// Event clips (design docs/designs/event-clips): their folder (null = no clips), the cameras that keep the last
  /// 20 s in memory, and the memory all those rings may use together.
  final Directory? clipDir;
  final Set<int> ringCams;
  final int ringBytes;

  /// IP cameras (their pictures come over the Wi-Fi: the ring takes one a second).
  final bool Function(int cam)? ipCam;

  /// The phone's health (thermalStatus / battery), read by the page once a minute.
  final Map<String, Object?> Function()? health;

  /// Grey grid of a picture for the free movement check (null = only [motionAt]).
  final Future<List<int>?> Function(List<int> jpeg)? grey;

  /// The ONE AI look of a clip (the page decides: owner's yes, limits, faces blurred). Null = no AI looks.
  final Future<AskodoxEyesEventLook> Function(int cam, List<int> jpeg)? eventLook;

  /// A clip opened, changed or closed (the page refreshes its line).
  final void Function(AskodoxEyesClip clip)? onClip;

  /// Pictures fetched at once (one slow camera never holds up the others).
  final int maxInFlight;

  final Map<int, DateTime> _last = {}, _lastDisk = {}, _lastGrey = {}, _moved = {};
  final Map<int, List<int>> _grid = {};
  final Set<int> _inFlight = {};
  final AskodoxEyesRing _ring;
  final AskodoxEyesClipBook book = AskodoxEyesClipBook();
  AskodoxEyesClipStore? _clips;
  DateTime? _lastTrim;
  int? _used, _clipUsed;
  bool _trimming = false;

  /// When recordings last had to be cut short (oldest hours deleted inside [keepDays] because the space cap was
  /// reached). Null when every chosen day still fits.
  DateTime? squeezedAt;

  /// The same for event clips.
  DateTime? clipsSqueezedAt;

  /// Clips made since the recorder started, and the newest one.
  int clipsMade = 0;
  AskodoxEyesClip? lastClip;
  Timer? _timer;

  /// The rings back off: true while the phone is hot / the battery is low.
  bool backedOff = false;

  /// Recording takes three quarters of the space, clips one quarter.
  int get _recCap => clipDir == null ? capBytes : capBytes * 3 ~/ 4;
  int get _clipCap => capBytes ~/ 4;

  void start() {
    _timer ??= Timer.periodic(const Duration(milliseconds: 500), (_) => unawaited(tick()));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _ring.clear();
    // clips still open end now, so their folder says how long they were
    final now = _clock();
    for (final c in book.open.values.toList()) {
      c.end = now;
      unawaited(_clips?.writeMeta(c));
    }
    book.clear();
  }

  DateTime? _movedAt(int cam) {
    final a = _moved[cam], b = motionAt(cam);
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  /// One step: a picture from each camera that is due. Public for tests (awaits the pictures it asked for).
  Future<void> tick() async {
    if (keepDays <= 0) return;
    final now = _clock();
    final h = health?.call() ?? const <String, Object?>{};
    final heat = askodoxEyesHeat(h), low = askodoxEyesLowBattery(h);
    final battery = int.tryParse('${h['batteryPercent']}');
    final charging = h['charging'] == true;
    backedOff = heat >= 1 || low;
    final jobs = <Future<void>>[];
    for (final cam in cams) {
      if (_inFlight.contains(cam) || _inFlight.length >= maxInFlight) continue;
      final m = _movedAt(cam);
      final moving = m != null && now.difference(m) < const Duration(seconds: 5);
      final ring = ringCams.contains(cam) && clipDir != null
          ? askodoxEyesRingGap(heat: heat, lowBattery: low, battery: battery, charging: charging, ip: ipCam?.call(cam) ?? false)
          : null;
      if (ring == null) _ring.drop(cam);
      final clipOpen = book.open.containsKey(cam);
      var gap = moving || clipOpen ? const Duration(seconds: 1) : askodoxEyesQuietGap(heat);
      if (ring != null && ring < gap) gap = ring;
      final last = _last[cam];
      if (last != null && now.difference(last) < gap) continue;
      _last[cam] = now;
      final big = ring != null || moving || clipOpen;
      _inFlight.add(cam);
      jobs.add(_take(cam, now, big ? askodoxEyesMoveW : askodoxEyesQuietW, ring != null, moving, heat).whenComplete(() => _inFlight.remove(cam)));
    }
    await Future.wait(jobs);
    for (final c in book.due(_clock())) {
      await _clips?.writeMeta(c);
      onClip?.call(c);
    }
    if (!_trimming &&
        (_lastTrim == null ||
            now.difference(_lastTrim!) >= const Duration(minutes: 10) ||
            (((_used ?? 0) > _recCap || (_clipUsed ?? 0) > _clipCap) && now.difference(_lastTrim!) >= const Duration(minutes: 1)))) {
      _lastTrim = now;
      _trimming = true;
      try {
        await trim();
      } catch (_) {
      } finally {
        _trimming = false;
      }
    }
  }

  Future<void> _take(int cam, DateTime now, int outW, bool ring, bool moving, int heat) async {
    try {
      final raw = await picture(cam, outW);
      if (raw == null) return;
      final pic = raw is Uint8List ? raw : Uint8List.fromList(raw);
      // the free movement check on the picture itself (every camera, even one the runner never looks at)
      final g = grey;
      if (g != null && (_lastGrey[cam] == null || now.difference(_lastGrey[cam]!) >= const Duration(milliseconds: 900))) {
        _lastGrey[cam] = now;
        final grid = await g(pic);
        if (grid != null) {
          if (askodoxEyesGridMoved(_grid[cam], grid)) _moved[cam] = now;
          _grid[cam] = grid;
        }
      }
      if (ring) _ring.add(cam, now, pic);
      // the hour recording: one a second while moving, one every 2 s (small) when quiet
      final m = _movedAt(cam);
      final mov = moving || (m != null && now.difference(m) < const Duration(seconds: 5));
      final lastDisk = _lastDisk[cam];
      if (lastDisk == null || now.difference(lastDisk) >= (mov ? const Duration(seconds: 1) : askodoxEyesQuietGap(heat))) {
        _lastDisk[cam] = now;
        var disk = pic;
        if (!mov && outW > askodoxEyesQuietW) disk = await askodoxEyesShrinkJpeg(pic, askodoxEyesQuietW) ?? pic;
        final f = File('${dir.path}/$cam/${askodoxEyesRecDay(now)}/${_two(now.hour)}/'
            '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}.jpg');
        await f.parent.create(recursive: true);
        await f.writeAsBytes(disk, flush: false);
        _used = (_used ?? await usedBytes()) + disk.length;
      }
      await _clip(cam, now, pic, m, ring);
    } catch (_) {
      // a full disk or a removed folder: try again next time
    }
  }

  Future<void> _clip(int cam, DateTime now, Uint8List pic, DateTime? movedAt, bool ring) async {
    final cd = clipDir;
    if (cd == null) return;
    final store = _clips ??= AskodoxEyesClipStore(cd);
    if (movedAt != null && now.difference(movedAt) < const Duration(seconds: 5)) {
      final own = _moved[cam];
      final trigger = own != null && !own.isBefore(movedAt) ? 'move' : (ipCam?.call(cam) ?? false ? 'event' : 'move');
      final opened = book.moved(cam, movedAt, trigger: trigger);
      if (opened != null) {
        clipsMade++;
        lastClip = opened;
        await store.writeMeta(opened);
        // the 10 s before: the ring's pictures, or (no ring) the 2 s pictures already in the hour recording
        final from = opened.start.subtract(askodoxEyesClipBefore);
        var bytes = 0;
        final before = _ring.since(cam, from);
        if (before.isNotEmpty) {
          for (final (at, p) in before) {
            if (at.isBefore(now) && book.takeFrame(opened, at, const Duration(milliseconds: 400))) {
              bytes += await store.writeFrame(opened, at, p);
            }
          }
        } else {
          for (final (at, f) in await recent(cam, from, now)) {
            if (book.takeFrame(opened, at, const Duration(milliseconds: 400))) {
              bytes += await store.writeFrame(opened, at, await f.readAsBytes());
            }
          }
        }
        _clipUsed = (_clipUsed ?? await store.usedBytes()) + bytes;
        onClip?.call(opened);
      }
    }
    final c = book.open[cam];
    if (c == null) return;
    if (book.takeFrame(c, now, ring ? const Duration(milliseconds: 400) : const Duration(milliseconds: 900))) {
      _clipUsed = (_clipUsed ?? await store.usedBytes()) + await store.writeFrame(c, now, pic);
      await store.writeMeta(c);
    }
    final look = eventLook;
    if (book.wantsAi(c, now)) {
      if (look == null) {
        c.ai = 'off';
      } else {
        c.ai = 'asking';
        unawaited(look(cam, pic).then((r) async {
          c
            ..ai = r.status
            ..te = r.te
            ..en = r.en
            ..kind = r.kind
            ..job = r.job;
          await store.writeMeta(c);
          onClip?.call(c);
        }).catchError((Object _) async {
          c.ai = 'none';
          await store.writeMeta(c);
        }));
      }
      await store.writeMeta(c);
    }
  }

  /// The hour recording's pictures of [cam] between [from] and [to] (the clip's "before" when there is no ring).
  Future<List<(DateTime, File)>> recent(int cam, DateTime from, DateTime to) async {
    final out = <(DateTime, File)>[];
    for (final t in {from, to}) {
      final d = Directory('${dir.path}/$cam/${askodoxEyesRecDay(t)}/${_two(t.hour)}');
      if (!await d.exists()) continue;
      await for (final f in d.list()) {
        if (f is! File || !f.path.endsWith('.jpg')) continue;
        final name = f.uri.pathSegments.last.replaceAll('.jpg', '');
        if (name.length != 6) continue;
        final at = DateTime(t.year, t.month, t.day, int.parse(name.substring(0, 2)), int.parse(name.substring(2, 4)),
            int.parse(name.substring(4, 6)));
        if (!at.isBefore(from) && at.isBefore(to)) out.add((at, f));
      }
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return out;
  }

  /// Bytes used by the recording and the clips together (the space cap counts both).
  Future<int> usedAllBytes() async {
    final clips = clipDir == null ? 0 : await AskodoxEyesClipStore(clipDir!).usedBytes();
    return await usedBytes() + clips;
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
      if (used <= _recCap) break;
      squeezedAt = today; // space ran out before [keepDays]: the owner sees a line on the main phone
      var n = 0;
      await for (final f in d.list(recursive: true)) {
        if (f is File) n += await f.length();
      }
      await d.delete(recursive: true);
      used -= n;
    }
    _used = used;
    final cd = clipDir;
    if (cd != null) {
      final store = _clips ??= AskodoxEyesClipStore(cd);
      final (left, squeezed) = await store.trim(
          keepDays: keepDays,
          capBytes: _clipCap,
          now: today,
          keep: {for (final c in book.open.values) store.folder(c).path});
      _clipUsed = left;
      if (squeezed) clipsSqueezedAt = today;
    }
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

  /// Removes the whole recording and every event clip (sign-out, or the owner turns recording off).
  static Future<void> clear() async {
    try {
      final d = await askodoxEyesRecordDir();
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
    await AskodoxEyesClipStore.clear();
  }
}

/// "14:05:32" from a recorded picture's file name.
String askodoxEyesRecTime(File f) {
  final name = f.uri.pathSegments.last.replaceAll('.jpg', '');
  return name.length == 6 ? '${name.substring(0, 2)}:${name.substring(2, 4)}:${name.substring(4, 6)}' : name;
}
