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
import 'sign_out.dart' show askodoxIsPhoneSetting, askodoxStashAccountsKey;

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
  'payvoice', // spoken payment parts, with the payers' names
  'payalert',
];

/// Camera recordings and spoken parts belong to nobody by name: they go whole.
const _whole = {'askodox_eyes_rec', 'askodox_eyes_clips', 'askodox_pictures', 'payvoice', 'payalert'};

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

/// The settings part; also run once more just before the app starts anew (a page that was still open may have written).
Future<void> askodoxForgetAccountKeys(SharedPreferences prefs, String? account) async {
  final id = (account ?? '').trim();
  final others = [...(prefs.getStringList(askodoxStashAccountsKey) ?? const <String>[])]..remove(id);
  bool another(String key) => others.any((o) => key.startsWith('askodox.stash.$o.'));
  for (final key in prefs.getKeys().where((k) => k.startsWith('askodox.')).toList()) {
    if (askodoxIsPhoneSetting(key) || another(key)) continue;
    await prefs.remove(key);
  }
  if (others.isNotEmpty) await prefs.setStringList(askodoxStashAccountsKey, others);
}

/// Everything of [account] on this phone. Called only after the server said that the account is deleted.
Future<void> askodoxForgetAccount(SharedPreferences prefs, String? account, {AskodoxPaymentAlertsBridge? bridge}) async {
  final id = (account ?? '').trim();
  try {
    await AskodoxEyesSession.instance.stop(); // it still writes pictures
  } catch (_) {}
  await askodoxPayAlertsForget(prefs, bridge: bridge);
  final others = [...(prefs.getStringList(askodoxStashAccountsKey) ?? const <String>[])]..remove(id);
  // The chats: this number's go, the ones laid aside for another number stay.
  await AskodoxHistoryFiles.instance.putAway(null, keep: others);
  await askodoxForgetAccountKeys(prefs, id);
  await _forgetFiles(prefs, others);
  await askodoxCleanPassingCopies(olderThan: Duration.zero);
}

Future<void> _forgetFiles(SharedPreferences prefs, List<String> others) async {
  // What the numbers that signed out here still point at.
  final theirs = [
    for (final key in prefs.getKeys())
      if (key.startsWith('askodox.stash.'))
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
