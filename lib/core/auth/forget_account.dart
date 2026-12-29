import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/camera_eyes/eyes_recorder.dart' show askodoxEyesRecordDir;
import '../../features/camera_eyes/eyes_session.dart' show AskodoxEyesSession;
import '../../features/creator_camera/creator_library.dart' show askodoxCreatorOwner;
import '../../features/fast_bill/fast_bill_desk.dart' show askodoxFastHeldPrefsKey;
import '../../features/home/application/history_files.dart' show AskodoxHistoryFiles;
import '../../features/pos/data/payment_history_keep.dart' show askodoxPayAlertsForget;
import '../../features/pos/data/pos_payment_alerts.dart' show AskodoxPaymentAlertsBridge;
import '../../features/pos/data/pos_repository.dart' show askodoxPosQueueKey;
import '../share/own_copies.dart';
import '../storage/own_files.dart';
import 'sign_out.dart' show askodoxAccountGoingKey, askodoxForgetKept, askodoxIsPhoneSetting, askodoxStashAccountsKey;

/// DELETE ACCOUNT ON THIS PHONE: the ONE place that forgets everything of an account (full audit 2026-12-28: chats, vault
/// papers, cameras' passwords, unsent bills and recordings stayed on the phone after "Your account was deleted").
///
/// Settings: every `askodox.` key goes that is not a named setting of the phone, so a new key is forgotten without anybody
/// thinking of it. Files: the folders below. What another number left on this phone when it signed out stays for its return.

/// Folders this app keeps for a person, wherever Android puts them.
const askodoxPersonFolders = <String>[
  'askodox_vault', // bills and warranty papers
  'askodox_creator', // the person's own videos
  'askodox_clip_moments', // pictures of what happened in a video
  'askodox_live_moments', // pictures of what the live camera saw
  'askodox_eyes_rec', // camera recordings
  'askodox_eyes_clips',
  'askodox_pictures', // pictures that came from the net
  'askodox_guide_voice', // spoken lines, some with a name in them
  'payvoice', // spoken payment parts, with the payers' names
  'payalert',
];

/// Camera recordings and spoken parts belong to nobody by name: they go whole.
const _whole = {'askodox_eyes_rec', 'askodox_eyes_clips', 'askodox_pictures', 'askodox_guide_voice', 'payvoice', 'payalert'};

String _name(FileSystemEntity e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');

Future<List<Directory>> _roots() async {
  if (!askodoxKeepsFiles) return const [];
  final out = <Directory>[];
  for (final where in <Future<Directory> Function()>[
    () async => (await askodoxOwnFolder('x'))!.parent,
    () async => (await askodoxOwnFolder('x', passing: true))!.parent,
    getApplicationDocumentsDirectory,
    () async => (await askodoxEyesRecordDir()).parent,
  ]) {
    try {
      final dir = await where();
      if (!out.any((d) => d.path == dir.path)) out.add(dir);
    } catch (_) {}
  }
  return out;
}

/// Camera recordings are found by looking into their folders, no setting names them: the next number on this phone would see
/// the shop of the last one. At a sign-out they are laid aside under the number's own mark and come back with it.
const _recordings = ['askodox_eyes_rec', 'askodox_eyes_clips'];

String _aside(String name, String account) => '$name.${askodoxFileName('recordings:$account')}';

Future<Directory?> _recordRoot() async {
  if (!askodoxKeepsFiles) return null;
  try {
    return (await askodoxEyesRecordDir()).parent;
  } catch (_) {
    return (await askodoxOwnFolder('x'))?.parent;
  }
}

Future<void> _moveInto(Directory from, Directory to) async {
  if (await to.exists()) {
    if (!await to.list().isEmpty) {
      for (final e in await from.list(followLinks: false).toList()) {
        final there = '${to.path}/${_name(e)}';
        if (e is Directory) await _moveInto(e, Directory(there));
        if (e is File && !await File(there).exists()) await e.rename(there);
      }
      await from.delete(recursive: true);
      return;
    }
    await to.delete(); // an empty one, made only by asking where the recordings are
  }
  await from.rename(to.path);
}

/// Sign-out of [account]; what numbers left that are not in [keep] any more goes for good.
Future<void> askodoxLayRecordingsAside(String account, {required Iterable<String> keep}) async {
  final root = await _recordRoot();
  if (root == null) return;
  for (final name in _recordings) {
    try {
      final now = Directory('${root.path}/$name');
      if (await now.exists()) await _moveInto(now, Directory('${root.path}/${_aside(name, account)}'));
    } catch (_) {}
  }
  await _dropAside(root, {...keep, account});
}

Future<void> _dropAside(Directory root, Iterable<String> keep) async {
  final stay = {for (final name in _recordings) for (final k in keep) _aside(name, k)};
  try {
    for (final e in await root.list(followLinks: false).toList()) {
      final name = _name(e);
      if (e is! Directory || stay.contains(name) || !_recordings.any((r) => name.startsWith('$r.'))) continue;
      await e.delete(recursive: true);
    }
  } catch (_) {}
}

/// Sign-in of [account].
Future<void> askodoxBringRecordingsBack(String account) async {
  final root = await _recordRoot();
  if (root == null) return;
  for (final name in _recordings) {
    try {
      final kept = Directory('${root.path}/${_aside(name, account)}');
      if (await kept.exists()) await _moveInto(kept, Directory('${root.path}/$name'));
    } catch (_) {}
  }
}

/// Photos of bills, warranty papers and stock that no record on this phone points at any more go: those of a fourth number
/// whose settings made room, of a guest, or of a paper that left the list. The records say which photo is whose, so a photo any
/// setting still names (this person's, or laid aside for a number that signed out here) stays.
Future<int> askodoxDropLoosePhotos(SharedPreferences prefs, {Duration olderThan = const Duration(days: 1), DateTime? now}) async {
  var gone = 0;
  try {
    final before = (now ?? DateTime.now()).subtract(olderThan);
    final named = [
      for (final key in prefs.getKeys())
        if (key.startsWith('askodox.'))
          switch (prefs.get(key)) { final String text => text, final List<Object?> list => list.join('\n'), _ => '' }
    ];
    for (final root in await _roots()) {
      final dir = Directory('${root.path}/askodox_vault');
      if (!await dir.exists()) continue;
      for (final e in await dir.list(followLinks: false).toList()) {
        final name = _name(e);
        if (e is! File || name.isEmpty || named.any((text) => text.contains(name))) continue;
        if ((await e.lastModified()).isAfter(before)) continue; // being saved at this moment
        await e.delete();
        gone++;
      }
    }
  } catch (_) {
    // A photo that could not go now goes with the next look.
  }
  return gone;
}

/// Bills made on this phone that the server does not have yet: asked before the account is deleted, they go with it.
int askodoxUnsentBills(SharedPreferences prefs) {
  var n = 0;
  for (final key in const [askodoxPosQueueKey, askodoxFastHeldPrefsKey]) {
    try {
      final rows = jsonDecode(prefs.getString(key) ?? '[]');
      if (rows is List) n += rows.length;
    } catch (_) {}
  }
  return n;
}

/// What the next start needs to find out that it was not finished: gone last of all, the mark at the very end.
const _untilTheEnd = [
  'askodox.onboarding.complete', 'askodox.profile.mobile', 'askodox.profile.name', 'askodox.auth.token', askodoxAccountGoingKey, //
];

/// The settings part; also run once more just before the app starts anew (a page that was still open may have written).
Future<void> askodoxForgetAccountKeys(SharedPreferences prefs, String? account) async {
  final id = (account ?? '').trim();
  final others = [...(prefs.getStringList(askodoxStashAccountsKey) ?? const <String>[])]..remove(id);
  bool another(String key) => others.any((o) => key.startsWith('askodox.stash.$o.'));
  for (final key in prefs.getKeys().where((k) => k.startsWith('askodox.')).toList()) {
    if (askodoxIsPhoneSetting(key) || another(key) || key == askodoxStashAccountsKey || _untilTheEnd.contains(key)) continue;
    await prefs.remove(key);
  }
  others.isEmpty ? await prefs.remove(askodoxStashAccountsKey) : await prefs.setStringList(askodoxStashAccountsKey, others);
  for (final key in _untilTheEnd) {
    await prefs.remove(key);
  }
}

/// Everything of [account] on this phone. Called only after the server said that the account is deleted. The settings go last:
/// closed in the middle, the next start begins it again ([askodoxAccountGoingKey]).
Future<void> askodoxForgetAccount(SharedPreferences prefs, String? account, {AskodoxPaymentAlertsBridge? bridge}) async {
  final id = (account ?? '').trim();
  try {
    await AskodoxEyesSession.instance.stop(); // it still writes pictures
  } catch (_) {}
  await askodoxPayAlertsForget(prefs, bridge: bridge);
  final others = [...(prefs.getStringList(askodoxStashAccountsKey) ?? const <String>[])]..remove(id);
  // The chats: this number's go, the ones laid aside for another number stay.
  await AskodoxHistoryFiles.instance.putAway(null, keep: others);
  askodoxForgetKept();
  await _forgetFiles(prefs, others);
  await askodoxCleanPassingCopies(olderThan: Duration.zero);
  await askodoxForgetAccountKeys(prefs, id);
}

Future<void> _forgetFiles(SharedPreferences prefs, List<String> others) async {
  // What the numbers that signed out here still point at.
  final theirs = [
    for (final key in prefs.getKeys())
      if (others.any((o) => key.startsWith('askodox.stash.$o.')))
        if (prefs.get(key) case final String text) text
  ];
  final owners = {for (final o in others) askodoxCreatorOwner(o)};
  Future<bool> another(FileSystemEntity e) async {
    final name = _name(e);
    if (theirs.any((t) => t.contains(name))) return true;
    if (owners.isEmpty || !e.parent.path.endsWith('askodox_creator')) return false;
    try {
      // A video and its note go together; a take from before the notes had an owner may be the other number's: it stays.
      final note = jsonDecode(await File(name.endsWith('.json') ? e.path : '${e.path}.json').readAsString());
      final whose = note is Map ? '${note['owner'] ?? ''}' : '';
      return whose.isEmpty || owners.contains(whose);
    } catch (_) {
      return true;
    }
  }

  for (final root in await _roots()) {
    await _dropAside(root, others);
    for (final folder in askodoxPersonFolders) {
      final dir = Directory('${root.path}/$folder');
      try {
        if (!await dir.exists()) continue;
        if (_whole.contains(folder) || others.isEmpty) {
          await dir.delete(recursive: true);
          continue;
        }
        // All are looked at before the first one goes: a video is known by the note beside it.
        final mine = [
          for (final e in await dir.list(followLinks: false).toList())
            if (!await another(e)) e
        ];
        for (final e in mine) {
          await e.delete(recursive: true);
        }
      } catch (_) {
        // The rest still goes.
      }
    }
  }
}
