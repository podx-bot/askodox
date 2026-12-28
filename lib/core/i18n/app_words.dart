import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/own_files.dart';

/// APP WORDS IN EVERY LANGUAGE (demo test 2026-12-22, design docs/designs/app-words-every-language/): the app writes
/// its lines as Telugu + English; every other language (Hindi, Tamil ...) gets the English line put into its own
/// language once on the server (`GET /api/app-words/{lang}`), kept on the phone. Telugu and English screens are
/// exactly as before.

/// On only in `main()` (widget tests never fetch or start timers).
bool askodoxAppWordsOn = false;

/// The screen language ('' = the phone's / not chosen). Set where the app locale is applied.
String askodoxWordsLanguage = '';

Map<String, String> _dict = const {};
String _dictLang = '';

/// `te ? '<Telugu>' : '<English>'`, with the English side in the screen language when it is neither.
String askodoxWords(bool te, String teText, String en) => te ? teText : askodoxWordsFor(en);

/// The English line in the screen language when a translation is here, else the English line.
String askodoxWordsFor(String en) {
  final lang = askodoxWordsLanguage;
  if (lang.isEmpty || lang == 'en' || lang == 'te' || lang != _dictLang) return en;
  final out = _dict[en];
  return (out == null || out.isEmpty) ? en : out;
}

@visibleForTesting
void askodoxSetWordsForTest(String lang, Map<String, String> words) {
  _tries = 0;
  askodoxWordsLanguage = lang;
  _dictLang = lang;
  _dict = Map.unmodifiable(words);
}

const _prefsKey = 'askodox.appwords.v1.';

/// The words of ONE language are half a megabyte: they live in a file of their own, never in the settings, which Android
/// reads whole before the first page (audit SPACE-13). Null = this build keeps no files (web): the settings, as before.
Future<File?> _file(String code) async {
  final dir = await askodoxOwnFolder('askodox_appwords');
  return dir == null ? null : File('${dir.path}/$code.json');
}

Future<String?> _read(String code) async {
  final file = await _file(code);
  if (file != null && await file.exists()) return file.readAsString();
  return (await SharedPreferences.getInstance()).getString('$_prefsKey$code');
}

/// Kept for the language of the screen only: what an earlier choice left (settings of older builds, files) goes.
Future<void> _keep(String code, String words) async {
  final prefs = await SharedPreferences.getInstance();
  final file = await _file(code);
  if (file == null) {
    await prefs.setString('$_prefsKey$code', words);
  } else {
    await askodoxWriteWhole(file, utf8.encode(words));
    await for (final other in file.parent.list()) {
      if (other is File && other.path != file.path) await other.delete();
    }
  }
  for (final key in prefs.getKeys().where((k) => k.startsWith(_prefsKey)).toList()) {
    if (file != null || key != '$_prefsKey$code') await prefs.remove(key);
  }
}

/// A Telugu or an English screen needs none, but an older build may have left Hindi in the settings: into its file, once.
Future<void> _outOfSettings() async {
  final prefs = await SharedPreferences.getInstance();
  for (final key in prefs.getKeys().where((k) => k.startsWith(_prefsKey)).toList()) {
    final file = await _file(key.substring(_prefsKey.length));
    if (file == null) return;
    if (!await file.exists()) await askodoxWriteWhole(file, utf8.encode(prefs.getString(key) ?? '{}'));
    await prefs.remove(key);
  }
}

int _tries = 0;
Timer? _again;

/// Sets the screen language and brings its words: the copy on the phone at once, then the server's (more lines come
/// while the server is still putting them in, asked again every minute, 5 times at most per app run).
/// [fetch] reads one GET path and gives its JSON body (null on any failure).
typedef AskodoxWordsFetch = Future<Map<String, Object?>?> Function(String path);

Future<void> askodoxLoadAppWords(String lang, AskodoxWordsFetch fetch) async {
  final code = lang.toLowerCase().split(RegExp('[-_]')).first;
  askodoxWordsLanguage = code;
  if (!askodoxAppWordsOn) return;
  _again?.cancel();
  if (code.isEmpty || code == 'en' || code == 'te') {
    try {
      await _outOfSettings();
    } catch (_) {}
    return;
  }
  try {
    final kept = _dictLang == code ? null : await _read(code);
    if (kept != null && askodoxWordsLanguage == code) {
      _use(code, (jsonDecode(kept) as Map).cast<String, String>());
      final file = await _file(code);
      if (file != null && !await file.exists()) await _keep(code, kept); // out of the settings of an older build, once
    }
  } catch (_) {}
  await _fetch(code, fetch);
}

Future<void> _fetch(String code, AskodoxWordsFetch fetch) async {
  try {
    final body = await fetch('/api/app-words/$code?have=${_dictLang == code ? _dict.length : 0}').timeout(const Duration(seconds: 20));
    if (body == null) return;
    final words = ((body['words'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    if (askodoxWordsLanguage != code) return;
    if (body['same'] != true && (words.length > _dict.length || _dictLang != code)) {
      _use(code, words);
      try {
        await _keep(code, jsonEncode(words));
      } catch (_) {}
    }
    final done = (body['done'] as num?)?.toInt() ?? 0;
    final total = (body['total'] as num?)?.toInt() ?? 0;
    if (done < total && _tries < 5) {
      _tries++;
      _again = Timer(const Duration(seconds: 60), () => unawaited(_fetch(code, fetch)));
    }
  } catch (_) {}
}

void _use(String code, Map<String, String> words) {
  _dictLang = code;
  _dict = Map.unmodifiable(words);
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return;
  void mark(Element element) {
    element.markNeedsBuild();
    element.visitChildren(mark);
  }

  root.markNeedsBuild();
  root.visitChildren(mark);
}
