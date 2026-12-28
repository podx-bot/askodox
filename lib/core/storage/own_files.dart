import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// The app's own files on this phone (full audit 2026-12-28): big things live in files, never in the settings, because
/// Android reads the whole settings file before the first page and writes all of it again for every small tick.
///
/// Null folder = this build keeps no files and the caller does what it did before: the web app has no disk, and in a widget
/// test a real disk never answers inside fake time (a test that wants files gives [askodoxFilesForTest]).
@visibleForTesting
Directory? askodoxFilesForTest;

bool get askodoxKeepsFiles {
  if (kIsWeb) return false;
  if (askodoxFilesForTest != null) return true;
  try {
    return !Platform.environment.containsKey('FLUTTER_TEST');
  } catch (_) {
    return false;
  }
}

/// `<app>/files/<name>`; [passing] = the cache folder, which Android may empty when the phone is short of room.
Future<Directory?> askodoxOwnFolder(String name, {bool passing = false}) async {
  if (!askodoxKeepsFiles) return null;
  try {
    final root = askodoxFilesForTest ?? await (passing ? getTemporaryDirectory() : getApplicationSupportDirectory());
    return Directory('${root.path}/$name');
  } catch (_) {
    return null;
  }
}

/// A short file name for any text: an address, a line, an account.
String askodoxFileName(String text) => sha256.convert(text.codeUnits.expand((c) => [c >> 8, c & 0xff]).toList()).toString().substring(0, 32);

/// Written beside the file first and then given its name, so a half-written file is never read back.
Future<void> askodoxWriteWhole(File file, List<int> bytes) async {
  final part = File('${file.path}.part');
  await part.parent.create(recursive: true);
  await part.writeAsBytes(bytes, flush: true);
  await part.rename(file.path);
}

/// Things that came from the net and may come again: pictures, spoken guide lines. A named folder with a size limit; what
/// was not used for the longest goes first.
class AskodoxKeptFiles {
  AskodoxKeptFiles(this.name, {required this.most});

  final String name;

  /// Bytes the whole folder may hold.
  final int most;

  Directory? _folder;
  Map<String, ({int size, DateTime used})>? _held;
  final Map<String, Future<Uint8List?>> _coming = {};

  Future<Directory?> _dir() async => _folder ??= await askodoxOwnFolder(name, passing: true);

  Future<Map<String, ({int size, DateTime used})>> _list(Directory dir) async {
    final held = _held;
    if (held != null) return held;
    final found = <String, ({int size, DateTime used})>{};
    if (await dir.exists()) {
      await for (final f in dir.list()) {
        if (f is! File) continue;
        final stat = await f.stat();
        found[f.uri.pathSegments.last] = (size: stat.size, used: stat.modified);
      }
    }
    return _held ??= found;
  }

  /// The bytes kept under [key] with the time they came, or null. A read moves them to the end of the line.
  Future<({Uint8List bytes, DateTime at})?> read(String key) async {
    try {
      final dir = await _dir();
      if (dir == null) return null;
      final file = File('${dir.path}/${askodoxFileName(key)}');
      if (!await file.exists()) return null;
      final all = await file.readAsBytes();
      if (all.length <= 8) return null;
      final at = DateTime.fromMillisecondsSinceEpoch(ByteData.sublistView(all, 0, 8).getInt64(0));
      final now = DateTime.now();
      final held = await _list(dir);
      final id = askodoxFileName(key);
      if (now.difference(held[id]?.used ?? DateTime(2000)) > const Duration(hours: 1)) {
        await file.setLastModified(now);
        held[id] = (size: all.length, used: now);
      }
      return (bytes: Uint8List.sublistView(all, 8), at: at);
    } catch (_) {
      return null;
    }
  }

  /// Raised by [clear]: what was asked for before it is not kept any more.
  int get time => _time;
  int _time = 0;

  Future<void> write(String key, Uint8List bytes, {int? asked}) async {
    if (bytes.isEmpty || bytes.length > most ~/ 4 || (asked != null && asked != _time)) return;
    try {
      final dir = await _dir();
      if (dir == null) return;
      final now = DateTime.now();
      final whole = Uint8List(bytes.length + 8)..setAll(8, bytes);
      ByteData.sublistView(whole, 0, 8).setInt64(0, now.millisecondsSinceEpoch);
      final id = askodoxFileName(key);
      final held = await _list(dir);
      await askodoxWriteWhole(File('${dir.path}/$id'), whole);
      held[id] = (size: whole.length, used: now);
      await _trim(dir, held);
    } catch (_) {
      // A full disk: the picture is shown, it is only not kept.
    }
  }

  Future<void> _trim(Directory dir, Map<String, ({int size, DateTime used})> held) async {
    var total = held.values.fold<int>(0, (sum, f) => sum + f.size);
    if (total <= most) return;
    final oldest = held.entries.toList()..sort((a, b) => a.value.used.compareTo(b.value.used));
    for (final f in oldest) {
      if (total <= most * 8 ~/ 10) break;
      held.remove(f.key);
      total -= f.value.size;
      try {
        await File('${dir.path}/${f.key}').delete();
      } catch (_) {}
    }
  }

  /// What is kept, else what [fetch] brings (kept then). Older than [fresh]: the kept one is given at once and the new one is
  /// fetched behind it for the next time, so nobody waits for the net to see what is already here. Two askers of one thing wait
  /// for one fetch.
  Future<Uint8List?> get(String key, Future<Uint8List?> Function() fetch, {Duration? fresh}) =>
      _coming[key] ??= _get(key, fetch, fresh).whenComplete(() {
        _coming.remove(key);
      });

  Future<Uint8List?> _get(String key, Future<Uint8List?> Function() fetch, Duration? fresh) async {
    final kept = await read(key);
    if (kept == null) return _bring(key, fetch);
    if (fresh != null && DateTime.now().difference(kept.at).abs() > fresh) {
      unawaited(_bring(key, fetch).then((_) {}, onError: (_) {}));
    }
    return kept.bytes;
  }

  Future<Uint8List?> _bring(String key, Future<Uint8List?> Function() fetch) async {
    final asked = _time;
    final came = await fetch();
    if (came == null || came.isEmpty) return null;
    unawaited(write(key, came, asked: asked));
    return came;
  }

  /// Sign-out, delete account.
  Future<void> clear() async {
    _time++;
    _held = null;
    try {
      final dir = await _dir();
      if (dir != null && await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  @visibleForTesting
  void forgetFolder() {
    _folder = null;
    _held = null;
  }
}
