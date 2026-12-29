import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import '../../core/storage/own_files.dart' show askodoxFileName;

/// Creator Camera videos kept INSIDE ASKODOX (owner 2026-12-04: "save chesthe gallery lo kaadu, ASKODOX lo ki upload
/// avvali"). Every take is moved into the app's own folder on the phone (never the phone gallery) and copied to the
/// person's ASKODOX account as a private draft; a small note beside each file remembers whether that copy went up and
/// whether it was posted for review. The note never holds anything but these flags and the title.
class AskodoxCreatorClip {
  const AskodoxCreatorClip({required this.file, required this.at, required this.title, this.uploaded = false,
      this.posted = false, this.bytes = 0, this.owner = ''});

  final File file;
  final DateTime at;
  final String title;
  final bool uploaded, posted;
  final int bytes;

  /// See [AskodoxCreatorLibrary.owner].
  final String owner;

  String get path => file.path;
}

/// The mark of an account in a take's note.
String askodoxCreatorOwner(String? account) {
  final id = (account ?? '').trim();
  return id.isEmpty ? '' : askodoxFileName('creator:$id');
}

/// The title the copy in ASKODOX gets (the person's own videos are found again by it). Month as a word: the server
/// hides long runs of digits as a phone number ("2026-12-04 09" was cut to "[contact hidden]").
String askodoxCreatorTitle(DateTime at) {
  String two(int v) => v.toString().padLeft(2, '0');
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return 'Creator video ${at.day} ${months[at.month - 1]} ${at.year} ${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}

/// "12.4 MB" style size.
String askodoxMegabytes(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(bytes < 10 * 1024 * 1024 ? 1 : 0)} MB';

class AskodoxCreatorLibrary {
  AskodoxCreatorLibrary({Future<Directory> Function()? base, String? account})
      : _base = base ?? getApplicationDocumentsDirectory,
        owner = askodoxCreatorOwner(account);

  final Future<Directory> Function() _base;

  /// Whose takes these are (full audit 2026-12-28: the next number on this phone saw, and could post, the last one's
  /// videos). Not the number itself; '' = nobody is signed in. A take kept before that has no owner and is seen by all.
  final String owner;

  Future<Directory> _dir() async {
    final dir = Directory('${(await _base()).path}/askodox_creator');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  File _note(File video) => File('${video.path}.json');

  /// Moves a finished take into the app's own folder and returns it (the camera's cache copy is gone afterwards).
  Future<AskodoxCreatorClip> keep(String path, {DateTime? at}) async {
    final when = at ?? DateTime.now();
    final dir = await _dir();
    final target = File('${dir.path}/askodox-${when.millisecondsSinceEpoch}.mp4');
    final source = File(path);
    File kept;
    try {
      kept = await source.rename(target.path);
    } catch (_) {
      // Another storage area: copy, then drop the cache copy.
      kept = await source.copy(target.path);
      try {
        await source.delete();
      } catch (_) {}
    }
    final clip =
        AskodoxCreatorClip(file: kept, at: when, title: askodoxCreatorTitle(when), bytes: kept.lengthSync(), owner: owner);
    await _write(clip);
    return clip;
  }

  Future<void> _write(AskodoxCreatorClip clip) => _note(clip.file).writeAsString(jsonEncode({
        'title': clip.title,
        'at': clip.at.millisecondsSinceEpoch,
        'uploaded': clip.uploaded,
        'posted': clip.posted,
        if (clip.owner.isNotEmpty) 'owner': clip.owner,
      }));

  /// The kept takes, newest first.
  Future<List<AskodoxCreatorClip>> list() async {
    final dir = await _dir();
    final out = <AskodoxCreatorClip>[];
    for (final entry in dir.listSync()) {
      if (entry is! File || !entry.path.endsWith('.mp4')) continue;
      Map<String, Object?> note = const {};
      try {
        final raw = jsonDecode(await _note(entry).readAsString());
        if (raw is Map) note = Map<String, Object?>.from(raw);
      } catch (_) {}
      final whose = '${note['owner'] ?? ''}';
      if (whose.isNotEmpty && whose != owner) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(
          (note['at'] as num?)?.toInt() ?? entry.lastModifiedSync().millisecondsSinceEpoch);
      out.add(AskodoxCreatorClip(
        file: entry,
        at: at,
        title: (note['title'] as String?) ?? askodoxCreatorTitle(at),
        uploaded: note['uploaded'] == true,
        posted: note['posted'] == true,
        bytes: entry.lengthSync(),
        owner: whose,
      ));
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }

  /// Remembers that the copy went up / was posted.
  Future<AskodoxCreatorClip> mark(AskodoxCreatorClip clip, {bool? uploaded, bool? posted}) async {
    final next = AskodoxCreatorClip(file: clip.file, at: clip.at, title: clip.title, bytes: clip.bytes,
        uploaded: uploaded ?? clip.uploaded, posted: posted ?? clip.posted, owner: clip.owner.isEmpty ? owner : clip.owner);
    await _write(next);
    return next;
  }

  /// Deletes the take from the phone (the copy in the ASKODOX account stays until the person deletes it there).
  Future<void> remove(AskodoxCreatorClip clip) async {
    for (final f in [clip.file, _note(clip.file)]) {
      try {
        if (f.existsSync()) await f.delete();
      } catch (_) {}
    }
  }
}
