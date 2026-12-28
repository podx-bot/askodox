import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/storage/own_files.dart';

/// The History on the phone's disk (full audit 2026-12-28): one small file per chat and one short list, instead of one text
/// of up to 2.5 MB in the settings, which Android read before the first page and wrote again at every chat turn and every tick.
///
///     askodox_chats/now/<chat>.json   the chats of the person signed in, each whole
///     askodox_chats/now/list.json     id, title, time and state of each, newest first (made again from the files when missing)
///     askodox_chats/kept/<account>/   the same for a number that signed out here, until it signs in again
///
/// The next number on this phone never sees the last one's chats: [putAway] at sign-out, [bringBack] at sign-in, [forget]
/// when the account is deleted. An archive made before that ([time]) can write nothing any more.
class AskodoxHistoryFiles {
  AskodoxHistoryFiles._();
  static final instance = AskodoxHistoryFiles._();

  /// The settings text of the versions before this one.
  static const oldKey = 'askodox.conversation_archive.v1';
  static const _oldKept = 'askodox.stash.';
  static const _list = 'list.json';

  /// The chat on the screen, turn by turn ([ConversationTurnStore]): found again after the app was killed.
  static const turns = 'turns.json';

  bool get used => askodoxKeepsFiles;

  /// Whose chats these are: a new number after every [putAway] / [forget].
  int time = 0;

  /// What the living archive still has to write; asked for before the chats are put away.
  Future<void> Function()? unwritten;

  /// One change of the folders at a time.
  Future<void> _last = Future<void>.value();
  Future<T> _alone<T>(Future<T> Function() work) {
    final mine = _last.then((_) => work());
    _last = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  Future<Directory?> _root() => askodoxOwnFolder('askodox_chats');
  Future<Directory?> _now() async => switch (await _root()) { final d? => Directory('${d.path}/now'), _ => null };
  static String _account(String account) => askodoxFileName(account.trim());
  static String _file(String chat) =>
      RegExp(r'^[A-Za-z0-9_-]{1,60}$').hasMatch(chat) && chat != 'list' && chat != 'turns' ? '$chat.json' : 'x${askodoxFileName(chat)}.json';

  static bool _isChat(String name) => name.endsWith('.json') && name != _list && name != turns;

  /// False = not written (another number's time began, or the disk said no): the caller keeps it and tries again.
  Future<bool> write(int asked, String name, Object? json, {bool chat = true}) => _alone(() async {
        if (asked != time) return false;
        try {
          final dir = await _now();
          if (dir == null) return false;
          final bytes = utf8.encode(jsonEncode(json));
          final file = File('${dir.path}/${chat ? _file(name) : name}');
          await askodoxWriteWhole(file, bytes);
          return await file.length() == bytes.length;
        } catch (_) {
          return false;
        }
      });

  Future<void> remove(int asked, String name, {bool chat = true}) => _alone(() async {
        if (asked != time) return;
        try {
          final dir = await _now();
          if (dir != null) await File('${dir.path}/${chat ? _file(name) : name}').delete();
        } catch (_) {}
      });

  Future<Object?> read(String name, {bool chat = true}) => _alone(() async {
        try {
          final dir = await _now();
          return dir == null ? null : await _read(File('${dir.path}/${chat ? _file(name) : name}'));
        } catch (_) {
          return null;
        }
      });

  static Future<Object?> _read(File file) async {
    if (!await file.exists()) return null;
    try {
      return jsonDecode(utf8.decode(await file.readAsBytes()));
    } catch (_) {
      return null;
    }
  }

  Future<bool> writeList(int asked, List<Object?> chats) => write(asked, _list, chats, chat: false);

  /// The short list. A chat whose file is there but not in the list (the app was killed between the two, a sign-in brought
  /// chats back) is read and added; a line without its file is left out. [short] = a whole chat -> its line.
  Future<List<Object?>> readList(Object? Function(Object? whole) short) => _alone(() async {
        final dir = await _now();
        if (dir == null || !await dir.exists()) return const [];
        final files = {
          await for (final f in dir.list())
            if (f is File && _isChat(f.uri.pathSegments.last)) f.uri.pathSegments.last: f,
        };
        final list = await _read(File('${dir.path}/$_list'));
        return [
          if (list is List)
            for (final line in list)
              if (line is Map && files.remove(_file('${line['id'] ?? ''}')) != null) line,
          for (final f in files.values)
            if (short(await _read(f)) case final line?) line,
        ];
      });

  /// Sign-out: this number's chats are laid aside under its own name, only the numbers in [keep] stay on this phone. No
  /// number (a guest) = deleted, as the settings always were.
  Future<void> putAway(String? account, {Iterable<String> keep = const []}) async {
    if (!used) return;
    try {
      await unwritten?.call();
    } catch (_) {}
    time++;
    await _alone(() async {
      final root = await _root();
      final now = await _now();
      if (root == null || now == null) return;
      final id = (account ?? '').trim();
      try {
        if (id.isEmpty) {
          if (await now.exists()) await now.delete(recursive: true);
        } else {
          await _move(now, Directory('${root.path}/kept/${_account(id)}'));
        }
        final stay = {for (final k in keep) _account(k), if (id.isNotEmpty) _account(id)};
        final kept = Directory('${root.path}/kept');
        if (await kept.exists()) {
          await for (final d in kept.list()) {
            final name = d.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
            if (!stay.contains(name)) await d.delete(recursive: true);
          }
        }
      } catch (_) {
        // Never leave one number's chats open to the next one.
        if (await now.exists()) await now.delete(recursive: true);
      }
    });
  }

  /// Sign-in: the chats this number left on this phone come back.
  Future<bool> bringBack(String? account) async {
    final id = (account ?? '').trim();
    if (!used || id.isEmpty) return false;
    return _alone(() async {
      try {
        final root = await _root();
        final now = await _now();
        if (root == null || now == null) return false;
        final from = Directory('${root.path}/kept/${_account(id)}');
        if (!await from.exists()) return false;
        await _move(from, now);
        return true;
      } catch (_) {
        return false;
      }
    });
  }

  /// Every file of [from] goes to [to]; of one chat on both sides the later one stays. The short list is made again.
  static Future<void> _move(Directory from, Directory to) async {
    if (!await from.exists()) return;
    if (!await to.exists()) {
      await to.parent.create(recursive: true);
      await from.rename(to.path);
      return;
    }
    await for (final f in from.list()) {
      if (f is! File) continue;
      final name = f.uri.pathSegments.last;
      if (!name.endsWith('.json') || name == _list) continue;
      final there = File('${to.path}/$name');
      if (_isChat(name) && await there.exists() && _at(await _read(there)).compareTo(_at(await _read(f))) > 0) continue;
      await f.rename(there.path);
    }
    final list = File('${to.path}/$_list');
    if (await list.exists()) await list.delete();
    await from.delete(recursive: true);
  }

  static String _at(Object? chat) => chat is Map ? '${chat['updatedAt'] ?? ''}' : '';

  /// The account was deleted: nothing of it stays on this phone.
  Future<void> forget() async {
    if (!used) return;
    time++;
    await _alone(() async {
      try {
        final root = await _root();
        if (root != null && await root.exists()) await root.delete(recursive: true);
      } catch (_) {}
    });
  }

  /// The chats of numbers that signed out under an older version still lie in the settings: each becomes a file of its own.
  /// A text is taken out of the settings only when all of its chats are written.
  Future<void> moveOldKept(SharedPreferences prefs) async {
    if (!used) return;
    const end = '.$oldKey';
    for (final key in prefs.getKeys().where((k) => k.startsWith(_oldKept) && k.endsWith(end)).toList()) {
      final account = key.substring(_oldKept.length, key.length - end.length);
      final done = await _alone(() async {
        try {
          final root = await _root();
          if (root == null) return false;
          final dir = Directory('${root.path}/kept/${_account(account)}');
          final chats = jsonDecode(prefs.getString(key) ?? '[]');
          for (final chat in chats is List ? chats : const []) {
            final id = chat is Map ? '${chat['id'] ?? ''}' : '';
            if (id.isEmpty) continue;
            await askodoxWriteWhole(File('${dir.path}/${_file(id)}'), utf8.encode(jsonEncode(chat)));
          }
          return true;
        } on FormatException {
          return true; // it could not be read before either
        } catch (_) {
          return false;
        }
      });
      if (done) await prefs.remove(key);
    }
  }
}
