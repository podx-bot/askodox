import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:image_picker/image_picker.dart' show XFile;

import '../storage/own_files.dart';

/// Copies that pass through the phone's cache folder (full audit 2026-12-28): a photo handed over by the picker, a bill on its way to
/// WhatsApp, a reel, an old update. Android empties that folder only when the phone is short of room, so each of them
/// stayed for months, also after a sign-out. Everything is by NAME: what is not in this list (payment voice parts, game
/// sounds, kept pictures, web pages) is never touched.

/// Folders that hold only such copies.
const _folders = {'invoices', 'reports', 'images', 'file_picker', 'mlkit_docscan_ui_client', askodoxUpdatesFolder};
const askodoxUpdatesFolder = 'askodox_updates';

/// What the pickers, the camera and our own share buttons call their files.
final _files = RegExp(r'^(askodox-(video|reel|shop|dub)-.*\.mp4|buddy_.*\.mp4|scaled_.+|CAP.*\.jpg|REC.*\.mp4|clean-.*\.m4a'
    r'|askodox_voice_.*\.m4a|askodox-paper\.(pdf|png|jpg)|(live|eyes|askodox_ai)_\d+\.jpg|[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-.*\.(jpg|jpeg|png|mp4))$');

/// Android's image picker lays each chosen file in a folder of its own.
final _pickerFolder = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');

@visibleForTesting
bool askodoxIsPassingCopy(String name, {required bool folder}) =>
    folder ? _folders.contains(name) || _pickerFolder.hasMatch(name) : _files.hasMatch(name);

Future<Directory?> _cache() async => (await askodoxOwnFolder('x', passing: true))?.parent;

String _name(FileSystemEntity e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');

/// Removes passing copies older than [olderThan] (zero at a sign-out and when an account is deleted: all of them), and
/// every downloaded update that is not newer than [build]. Never waited for by a screen; never fails. Returns how many went.
Future<int> askodoxCleanPassingCopies({Duration olderThan = const Duration(hours: 24), int build = 0, DateTime? now}) async {
  final cache = await _cache();
  if (cache == null) return 0;
  final limit = (now ?? DateTime.now()).subtract(olderThan);
  var gone = 0;

  Future<void> drop(File f) async {
    try {
      final update = int.tryParse(RegExp(r'^askodox-(\d+)\.apk$').firstMatch(_name(f))?.group(1) ?? '') ?? 0;
      final done = update > 0 && update <= build;
      if (!done && olderThan > Duration.zero && (await f.lastModified()).isAfter(limit)) return;
      await f.delete();
      gone++;
    } catch (_) {}
  }

  try {
    await for (final e in cache.list(followLinks: false)) {
      if (e is File) {
        if (askodoxIsPassingCopy(_name(e), folder: false)) await drop(e);
      } else if (e is Directory && askodoxIsPassingCopy(_name(e), folder: true)) {
        final folders = <Directory>[e];
        try {
          await for (final inner in e.list(recursive: true, followLinks: false)) {
            if (inner is File) await drop(inner);
            if (inner is Directory) folders.add(inner);
          }
        } catch (_) {}
        // The deepest first; one that still holds a new file says no and stays.
        for (final d in folders.reversed) {
          try {
            await d.delete();
          } catch (_) {}
        }
      }
    }
  } catch (_) {}
  return gone;
}

/// Before a new update comes down: the older ones are never used again.
Future<void> askodoxDropOldUpdates() async {
  try {
    final cache = await _cache();
    if (cache == null) return;
    final dir = Directory('${cache.path}/$askodoxUpdatesFolder');
    if (await dir.exists()) await dir.delete(recursive: true);
  } catch (_) {}
}

/// The bytes of a photo or video the person just picked or took. The copy the picker / the camera made is removed at once: it was
/// needed only for this reading. The person's own gallery is never touched ([askodoxDropPicked]).
Future<Uint8List> askodoxReadPicked(XFile file) => askodoxTakePicked(file.path, file.readAsBytes);

/// The same for anything that names a [path] and gives its bytes (a chosen document, a scanned page).
Future<Uint8List> askodoxTakePicked(String? path, Future<Uint8List> Function() read) async {
  try {
    return await read();
  } finally {
    unawaited(askodoxDropPicked(path));
  }
}

/// Removes [path] when, and only when, it lies in this app's own cache folder. A shrunk photo (`scaled_x.jpg`) has its
/// full-size copy beside it: that goes too.
Future<void> askodoxDropPicked(String? path) async {
  if (path == null || path.isEmpty) return;
  try {
    final cache = await _cache();
    if (cache == null) return;
    final file = File(path);
    if (!await file.exists()) return;
    // /data/user/0/... and /data/data/... are one folder: both sides are asked for their real name.
    final root = '${await cache.resolveSymbolicLinks()}/';
    final real = await file.resolveSymbolicLinks();
    if (!real.startsWith(root)) return;
    final name = _name(file);
    await file.delete();
    await _emptyFolder(file.parent, cache);
    if (!name.startsWith('scaled_')) return;
    final full = name.substring('scaled_'.length);
    await for (final e in cache.list(followLinks: false)) {
      if (e is File && _name(e) == full && _files.hasMatch(full)) await e.delete();
      if (e is Directory && _pickerFolder.hasMatch(_name(e))) {
        final twin = File('${e.path}/$full');
        if (await twin.exists()) await twin.delete();
        await _emptyFolder(e, cache);
      }
    }
  } catch (_) {
    // It goes with the next cleaning.
  }
}

Future<void> _emptyFolder(Directory dir, Directory cache) async {
  if (dir.path == cache.path || !_pickerFolder.hasMatch(_name(dir))) return;
  try {
    await dir.delete(); // not empty = it stays
  } catch (_) {}
}
