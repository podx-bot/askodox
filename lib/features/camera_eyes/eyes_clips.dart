import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../../core/i18n/app_words.dart';
import 'eyes_budget.dart' show askodoxEyesCamWeight;
import 'eyes_recorder.dart' show askodoxEyesRecDay, askodoxEyesRecordDir;
import 'eyes_store.dart';

// EVENT CLIPS for cameras that do not record (owner 2026-12-22, "అవును, కట్టు"; design docs/designs/event-clips).
// A phone camera, an old phone used as a camera or an IP camera with no SD card / NVR keeps nothing between two looks.
// The main phone keeps the last 20 s of such a camera in memory (the "ring"); when something moves it saves a short
// clip: 10 s before + until 10 s after the last movement (at most 60 s, then the next clip starts at once). Only then
// ONE picture of the clip may go to the AI (the owner's yes, AI Credits). Everything else stays on this phone.

/// This phone's answer about the ONE AI look per clip: {answer: 'yes' | 'no' | '', limit: 20 / 50 / 100 / 300}.
const askodoxEyesEventAiPrefs = 'askodox.eyes.eventAi.v1';

/// Whether camera [c] is recorded on this phone (hour recording + event clips). Phone cameras and old phones: always.
/// DVR channels: never (the DVR records). ONVIF / RTSP cameras: the owner's answer, else ASKODOX's guess -- a device
/// with ONE channel is a single camera with nothing behind it (yes); more channels = an NVR / DVR (no); not known
/// (an older save) = no. RTSP: only the cameras this phone keeps open ([kept]); the others give no pictures.
bool askodoxEyesRecordHere(AskodoxEyesCam c, {int? channels, bool kept = true}) {
  if (!c.on) return false;
  if (askodoxEyesIsOwnPhone(c.no) || askodoxEyesIsHelper(c.no)) return true;
  final onvif = askodoxEyesIsOnvif(c.no), rtsp = askodoxEyesIsRtsp(c.no);
  if (!onvif && !rtsp) return false;
  if (rtsp && !kept) return false;
  if (c.recordHere == 'no') return false;
  if (c.recordHere == 'yes') return true;
  return channels == 1;
}

/// The cameras that keep the last 20 s in memory: this phone's own first, then the most important places
/// ([askodoxEyesCamWeight]), at most [askodoxEyesRingMax].
Set<int> askodoxEyesRingCams(List<AskodoxEyesCam> recorded, int liveCams) {
  final order = [...recorded]..sort((a, b) {
      final own = (askodoxEyesIsOwnPhone(b.no) ? 1 : 0) - (askodoxEyesIsOwnPhone(a.no) ? 1 : 0);
      return own != 0 ? own : askodoxEyesCamWeight(b).compareTo(askodoxEyesCamWeight(a));
    });
  return {for (final c in order.take(askodoxEyesRingMax(liveCams))) c.no};
}

/// What a clip shows in a list: the AI's line, else "movement" / "the camera's own alert".
String askodoxEyesClipLabel(AskodoxEyesClip c, bool te) {
  final ai = te ? c.te : askodoxInWords(c.en);
  if (ai.isNotEmpty) return ai;
  if ((te ? c.en : c.te).isNotEmpty) return te ? c.en : c.te;
  return c.trigger == 'event'
      ? askodoxWords(te, 'కెమెరా కదలిక అలర్ట్', 'The camera\'s motion alert')
      : askodoxWords(te, 'కదలిక', 'Movement');
}

/// How much the ring keeps per camera.
const askodoxEyesRingSpan = Duration(seconds: 20);

/// A clip starts this long before the first movement ...
const askodoxEyesClipBefore = Duration(seconds: 10);

/// ... and ends this long after the last one ...
const askodoxEyesClipAfter = Duration(seconds: 10);

/// ... and is never longer than this (a busy counter makes one clip after another).
const askodoxEyesClipMax = Duration(seconds: 60);

/// The AI picture is the one about this long after the first movement (the change in progress).
const askodoxEyesClipAiAt = Duration(seconds: 2);

/// One camera's AI looks are at least this far apart (never more often than the old "one look in 10 s" plan).
const askodoxEyesEventAiGap = Duration(seconds: 30);

/// Picture widths: while something moves / in the ring, and the small quiet-time pictures.
const askodoxEyesMoveW = 320, askodoxEyesQuietW = 160;

/// Grey grid for the free movement check on the pictures the recorder fetches.
const askodoxEyesClipGridW = 24, askodoxEyesClipGridH = 16;

/// How often the ring takes a picture of a camera: every 0.5 s; 1 s for IP cameras (their pictures come over the
/// Wi-Fi), on a warm phone or a low battery; none at all when the phone is hot or the battery is under 15 % and not
/// charging (then a clip's "before" part comes from the 2 s pictures already saved).
Duration? askodoxEyesRingGap({required int heat, required bool lowBattery, int? battery, bool charging = false, bool ip = false}) {
  if (heat >= 2) return null;
  if (!charging && battery != null && battery < 15) return null;
  if (heat == 1 || lowBattery || ip) return const Duration(seconds: 1);
  return const Duration(milliseconds: 500);
}

/// Quiet time: one small picture every 2 s (owner's ask), every 4 s while the phone is hot.
Duration askodoxEyesQuietGap(int heat) => heat >= 2 ? const Duration(seconds: 4) : const Duration(seconds: 2);

/// How many cameras get a ring (memory): 2 on a small phone, 4, 8 on a big one.
int askodoxEyesRingMax(int liveCams) => liveCams <= 1 ? 2 : (liveCams >= 4 ? 8 : 4);

/// The rings' memory, all cameras together.
int askodoxEyesRingBytes(int liveCams) => (liveCams <= 1 ? 16 : 48) * 1024 * 1024;

/// The same rule as the runner's movement check: 3 or more cells changed clearly.
bool askodoxEyesGridMoved(List<int>? before, List<int> now) {
  if (before == null || before.length != now.length) return false;
  var moved = 0;
  for (var i = 0; i < now.length; i++) {
    if ((now[i] - before[i]).abs() >= 24) moved++;
  }
  return moved >= 3;
}

/// The last [askodoxEyesRingSpan] of pictures per camera, in memory, never more than [maxBytes] together.
class AskodoxEyesRing {
  AskodoxEyesRing({required this.maxBytes, this.span = askodoxEyesRingSpan});

  final int maxBytes;
  final Duration span;
  final Map<int, List<(DateTime, Uint8List)>> _frames = {};
  int bytes = 0;

  void add(int cam, DateTime at, Uint8List pic) {
    final list = _frames.putIfAbsent(cam, () => []);
    list.add((at, pic));
    bytes += pic.length;
    while (list.isNotEmpty && at.difference(list.first.$1) > span) {
      bytes -= list.removeAt(0).$2.length;
    }
    // over the memory: the oldest picture of the camera with the most pictures goes first
    while (bytes > maxBytes) {
      final fullest = _frames.entries.where((e) => e.value.isNotEmpty).fold<MapEntry<int, List<(DateTime, Uint8List)>>?>(
          null, (a, e) => a == null || e.value.length > a.value.length ? e : a);
      if (fullest == null) break;
      bytes -= fullest.value.removeAt(0).$2.length;
    }
  }

  /// The pictures of [cam] from [from] on, oldest first.
  List<(DateTime, Uint8List)> since(int cam, DateTime from) =>
      [for (final f in _frames[cam] ?? const <(DateTime, Uint8List)>[]) if (!f.$1.isBefore(from)) f];

  (DateTime, Uint8List)? newest(int cam) => _frames[cam]?.lastOrNull;

  int count(int cam) => _frames[cam]?.length ?? 0;

  void drop(int cam) {
    for (final f in _frames.remove(cam) ?? const <(DateTime, Uint8List)>[]) {
      bytes -= f.$2.length;
    }
  }

  void clear() {
    _frames.clear();
    bytes = 0;
  }
}

/// One event clip.
class AskodoxEyesClip {
  AskodoxEyesClip({
    required this.cam,
    required this.start,
    DateTime? lastMove,
    this.end,
    this.frames = 0,
    this.te = '',
    this.en = '',
    this.kind = '',
    this.job = '',
    this.ai = '',
    this.trigger = 'move',
  }) : lastMove = lastMove ?? start;

  final int cam;

  /// The first movement (the clip's pictures start [askodoxEyesClipBefore] earlier).
  final DateTime start;
  DateTime lastMove;
  DateTime? end;
  int frames;

  /// What happened: the AI's line when it looked, else empty (the screen then says "movement").
  String te, en, kind;

  /// Is this the work the owner gave this camera? 'yes' / 'no' = the AI's look, '' = nobody looked.
  String job;

  /// The AI look: '' not yet, 'yes' answered, 'off' (no yes from the owner), 'cap' (today's limit), 'low' (AI Credits
  /// low), 'skip' (no safe picture, a hot phone, no-AI business, too soon after the last look), 'none' (no answer).
  String ai;

  /// 'move' = the phone saw it move, 'event' = the IP camera itself said so (ONVIF).
  String trigger;
  bool aiAsked = false;
  DateTime? _lastFrame;

  bool get open => end == null;

  /// Folder name: HHMMSS of the start (and its milliseconds, so two clips in one second never share a folder).
  String get id =>
      '${_two(start.hour)}${_two(start.minute)}${_two(start.second)}_${start.millisecond.toString().padLeft(3, '0')}';
  String get day => askodoxEyesRecDay(start);

  Duration get length => (end ?? lastMove).difference(start) + askodoxEyesClipBefore;

  Map<String, Object?> toJson() => {
        'cam': cam,
        'start': start.toIso8601String(),
        'last': lastMove.toIso8601String(),
        if (end != null) 'end': end!.toIso8601String(),
        'frames': frames,
        if (te.isNotEmpty) 'te': te,
        if (en.isNotEmpty) 'en': en,
        if (kind.isNotEmpty) 'kind': kind,
        if (job.isNotEmpty) 'job': job,
        'ai': ai,
        'trigger': trigger,
      };

  static AskodoxEyesClip? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final cam = int.tryParse('${raw['cam']}');
    final start = DateTime.tryParse('${raw['start']}');
    if (cam == null || start == null) return null;
    return AskodoxEyesClip(
      cam: cam,
      start: start,
      lastMove: DateTime.tryParse('${raw['last']}') ?? start,
      end: DateTime.tryParse('${raw['end'] ?? ''}'),
      frames: int.tryParse('${raw['frames']}') ?? 0,
      te: '${raw['te'] ?? ''}',
      en: '${raw['en'] ?? ''}',
      kind: '${raw['kind'] ?? ''}',
      job: '${raw['job'] ?? ''}',
      ai: '${raw['ai'] ?? ''}',
      trigger: '${raw['trigger'] ?? 'move'}',
    )..aiAsked = '${raw['ai'] ?? ''}'.isNotEmpty;
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// When clips open and close (pure, so the rules are tested).
class AskodoxEyesClipBook {
  final Map<int, AskodoxEyesClip> open = {};
  final Map<int, DateTime> lastEnd = {}, lastAi = {};

  /// A movement of [cam] at [at]. Returns the clip that opened because of it, or null (an open clip got longer, or
  /// the movement is not newer than the last clip's end).
  AskodoxEyesClip? moved(int cam, DateTime at, {String trigger = 'move'}) {
    final o = open[cam];
    if (o != null) {
      if (at.isAfter(o.lastMove)) o.lastMove = at;
      return null;
    }
    final e = lastEnd[cam];
    if (e != null && !at.isAfter(e)) return null;
    return open[cam] = AskodoxEyesClip(cam: cam, start: at, trigger: trigger);
  }

  /// Clips that end at [now]: [askodoxEyesClipAfter] after the last movement, or [askodoxEyesClipMax] long (a
  /// movement after that opens the next clip at once, so a busy shop keeps getting clips).
  List<AskodoxEyesClip> due(DateTime now) {
    final out = <AskodoxEyesClip>[];
    for (final c in open.values.toList()) {
      if (now.difference(c.lastMove) >= askodoxEyesClipAfter || now.difference(c.start) >= askodoxEyesClipMax) {
        c.end = now;
        open.remove(c.cam);
        lastEnd[c.cam] = now;
        out.add(c);
      }
    }
    return out;
  }

  /// Whether this clip's AI picture is [now]'s picture: once a clip, [askodoxEyesClipAiAt] after its start, and the
  /// camera's last AI look at least [askodoxEyesEventAiGap] ago. A clip that missed its turn gets 'skip'.
  bool wantsAi(AskodoxEyesClip c, DateTime now) {
    if (c.aiAsked || now.difference(c.start) < askodoxEyesClipAiAt) return false;
    c.aiAsked = true;
    final last = lastAi[c.cam];
    if (last != null && now.difference(last) < askodoxEyesEventAiGap) {
      c.ai = 'skip';
      return false;
    }
    lastAi[c.cam] = now;
    return true;
  }

  /// A frame for [c] at [at] is worth keeping (not closer than [gap] to the last one).
  bool takeFrame(AskodoxEyesClip c, DateTime at, Duration gap) {
    final last = c._lastFrame;
    if (last != null && at.difference(last) < gap) return false;
    c._lastFrame = at;
    return true;
  }

  void clear() {
    open.clear();
    lastEnd.clear();
    lastAi.clear();
  }
}

/// The AI's answer for one clip ([status] as in [AskodoxEyesClip.ai]).
class AskodoxEyesEventLook {
  const AskodoxEyesEventLook(this.status, {this.te = '', this.en = '', this.kind = '', this.job = ''});
  final String status, te, en, kind, job;
}

/// The clips folder, beside the hour recording (never inside it: the recorder's trim reads its own tree).
Future<Directory> askodoxEyesClipDir() async {
  final rec = await askodoxEyesRecordDir();
  final d = Directory('${rec.parent.path}/askodox_eyes_clips');
  await d.create(recursive: true);
  return d;
}

/// Clips on this phone: `<cam>/<day>/<id>/clip.json` + `<ms since epoch>.jpg` pictures.
class AskodoxEyesClipStore {
  AskodoxEyesClipStore(this.dir);
  final Directory dir;

  Directory folder(AskodoxEyesClip c) => Directory('${dir.path}/${c.cam}/${c.day}/${c.id}');

  /// Written when the clip opens and again when it changes, so a clip cut short (the app killed) is still listed.
  Future<void> writeMeta(AskodoxEyesClip c) async {
    final d = folder(c);
    await d.create(recursive: true);
    await File('${d.path}/clip.json').writeAsString(jsonEncode(c.toJson()), flush: false);
  }

  /// One picture of [c] taken at [at]; returns the bytes written.
  Future<int> writeFrame(AskodoxEyesClip c, DateTime at, List<int> pic) async {
    final d = folder(c);
    await d.create(recursive: true);
    await File('${d.path}/${at.millisecondsSinceEpoch}.jpg').writeAsBytes(pic, flush: false);
    c.frames++;
    return pic.length;
  }

  /// Every clip, newest first (at most [limit]).
  static Future<List<AskodoxEyesClip>> list(Directory dir, {int limit = 500}) async {
    final out = <AskodoxEyesClip>[];
    if (!await dir.exists()) return out;
    await for (final f in dir.list(recursive: true, followLinks: false)) {
      if (f is! File || !f.path.endsWith('clip.json')) continue;
      try {
        final c = AskodoxEyesClip.fromJson(jsonDecode(await f.readAsString()));
        if (c != null) out.add(c);
      } catch (_) {}
    }
    out.sort((a, b) => b.start.compareTo(a.start));
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  /// The pictures of one clip with their times, in order.
  static Future<List<(DateTime, File)>> frames(Directory dir, AskodoxEyesClip c) async {
    final d = AskodoxEyesClipStore(dir).folder(c);
    if (!await d.exists()) return const [];
    final out = <(DateTime, File)>[];
    await for (final f in d.list()) {
      if (f is! File || !f.path.endsWith('.jpg')) continue;
      final ms = int.tryParse(f.uri.pathSegments.last.replaceAll('.jpg', ''));
      if (ms != null) out.add((DateTime.fromMillisecondsSinceEpoch(ms), f));
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return out;
  }

  Future<int> usedBytes() async {
    var n = 0;
    if (!await dir.exists()) return 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File) n += await e.length();
    }
    return n;
  }

  /// Days older than [keepDays] go, then the oldest clips until under [capBytes]; the [keep] folders (clips still
  /// open) are never removed. Returns the bytes left and whether space ran out before [keepDays].
  Future<(int, bool)> trim({required int keepDays, required int capBytes, required DateTime now, Set<String> keep = const {}}) async {
    final oldest = askodoxEyesRecDay(DateTime(now.year, now.month, now.day - (keepDays - 1)));
    final clips = <(String, Directory)>[];
    if (!await dir.exists()) return (0, false);
    await for (final camDir in dir.list(followLinks: false)) {
      if (camDir is! Directory) continue;
      await for (final dayDir in camDir.list(followLinks: false)) {
        if (dayDir is! Directory) continue;
        final day = dayDir.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (day.compareTo(oldest) < 0) {
          await dayDir.delete(recursive: true);
          continue;
        }
        await for (final c in dayDir.list(followLinks: false)) {
          if (c is Directory) clips.add(('$day/${c.uri.pathSegments.where((s) => s.isNotEmpty).last}', c));
        }
      }
    }
    var used = await usedBytes();
    var squeezed = false;
    clips.sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, d) in clips) {
      if (used <= capBytes) break;
      if (keep.contains(d.path)) continue;
      squeezed = true;
      var n = 0;
      await for (final f in d.list(recursive: true)) {
        if (f is File) n += await f.length();
      }
      await d.delete(recursive: true);
      used -= n;
    }
    return (used, squeezed);
  }

  static Future<void> clear() async {
    try {
      final d = await askodoxEyesClipDir();
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }
}

/// A JPEG made at most [maxW] wide (same picture when it already is). Runs off the screen's thread.
Future<Uint8List?> askodoxEyesShrinkJpeg(List<int> jpeg, int maxW, {int quality = 60}) =>
    compute(_shrink, (jpeg is Uint8List ? jpeg : Uint8List.fromList(jpeg), maxW, quality));

Uint8List? _shrink((Uint8List, int, int) a) {
  final (bytes, maxW, quality) = a;
  try {
    final pic = img.decodeJpg(bytes);
    if (pic == null) return null;
    if (pic.width <= maxW) return bytes;
    return img.encodeJpg(img.copyResize(pic, width: maxW, interpolation: img.Interpolation.average), quality: quality);
  } catch (_) {
    return null;
  }
}
