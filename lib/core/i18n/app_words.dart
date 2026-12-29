import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../storage/own_files.dart';
import 'talk_lines.dart';

/// APP WORDS IN EVERY LANGUAGE (demo test 2026-12-22, design docs/designs/app-words-every-language/): the app writes
/// its lines as Telugu + English; every other language (Hindi, Tamil ...) gets the English line put into its own
/// language once on the server (`GET /api/app-words/{lang}`), kept on the phone. Telugu and English screens are
/// exactly as before.

/// On only in `main()` (widget tests never fetch or start timers).
bool askodoxAppWordsOn = false;

/// The screen language ('' = the phone's / not chosen). Set where the app locale is applied.
String askodoxWordsLanguage = '';

/// The language the chat is answering in ('' = the screen's): a person may speak Hindi on a phone set to English.
String _chatLang = '';

final _dicts = <String, Map<String, String>>{};
final _marks = <String, String>{};
final _asked = <String>{};
AskodoxWordsFetch? _fetcher;

/// `te ? '<Telugu>' : '<English>'`, with the English side in the screen language when it is neither.
String askodoxWords(bool te, String teText, String en) => te ? askodoxTalk(teText) : askodoxWordsFor(en);

/// The English line in the screen language when a translation is here, else the English line.
String askodoxWordsFor(String en) => _in(askodoxWordsLanguage, en);

/// The same for a value that may be absent or a list of lines (`te ? tool.nameTe : askodoxInWords(tool.nameEn)`).
T askodoxInWords<T>(T en) => switch (en) {
      final String line => askodoxWordsFor(line) as T,
      final List<String> lines => [for (final line in lines) askodoxWordsFor(line)] as T,
      _ => en,
    };

/// The voice for [text] on a page that knows only Telugu and English: a line already in the person's own language is read
/// in that language, not with the English voice.
String askodoxVoiceLanguage(String text, String language) =>
    language == 'en' && askodoxWordsLanguage.isNotEmpty && askodoxWordsLanguage != 'te' && RegExp(r'[\u0600-\u0DFF\uFB50-\uFEFF]').hasMatch(text)
        ? askodoxWordsLanguage
        : language;

/// The language a mic listens in when its page knows only Telugu and English.
String askodoxMicLanguage(String language) =>
    language == 'en' && askodoxWordsLanguage.isNotEmpty && askodoxWordsLanguage != 'te' ? askodoxWordsLanguage : language;

/// Under an English title some pages say the Telugu name too. In any other language that second name helps no one.
String askodoxTeluguToo(String teText) => askodoxWordsLanguage.isEmpty || askodoxWordsLanguage == 'en' ? teText : '';

const _serverKeys = {'title', 'label', 'about', 'short', 'why', 'kept', 'shared', 'summary', 'disclaimer', 'note'};

/// The server's own English lines ("en", "about_en", "title" ...) in the screen language, where a known line is there. What
/// people wrote (names, chats) is never a known line, so it stays as it is.
void askodoxServerWords(Object? json) {
  final words = _dicts[askodoxWordsLanguage];
  if (words == null || askodoxWordsLanguage == 'en' || askodoxWordsLanguage == 'te') return;
  void walk(Object? at) {
    if (at is List) {
      at.forEach(walk);
    } else if (at is Map) {
      for (final key in at.keys.toList()) {
        final value = at[key];
        if (value is String) {
          // A person's own short title ("Milk") or an item's English name is theirs: only our full lines change there.
          final ours = key == 'en' || ('$key'.endsWith('_en') && key != 'name_en') || (_serverKeys.contains(key) && value.length > 15 && value.contains(' '));
          final said = ours ? _serverSaid(words, value) : null;
          if (said != null && said.isNotEmpty) at[key] = said;
        } else {
          walk(value);
        }
      }
    }
  }

  walk(json);
}

/// A server line as this language says it, or null when it is not known. The server fills its own numbers ("5 bills, ₹300
/// in all."), so the line is also looked up with holes for them; a text of many lines or sentences is said piece by piece.
String? _serverSaid(Map<String, String> words, String en) {
  final whole = words[en];
  if (whole != null && whole.isNotEmpty) return whole;
  if (en.contains('\n')) {
    var known = false;
    final lines = [
      for (final line in en.split('\n'))
        () {
          final said = line.trim().isEmpty ? null : _serverSaid(words, line);
          known = known || said != null;
          return said ?? line;
        }()
    ];
    return known ? lines.join('\n') : null;
  }
  final mark = _bullet.firstMatch(en);
  if (mark != null) {
    final said = _serverSaid(words, mark[2]!);
    return said == null ? null : '${mark[1]}$said';
  }
  for (final number in [_number, _rupees]) {
    final values = <String>[];
    final line = words[en.replaceAllMapped(number, (m) {
      values.add(m[0]!);
      return '{${values.length - 1}}';
    })];
    if (values.isNotEmpty && line != null && line.isNotEmpty) return _filled(line, values);
  }
  final sentences = en.split(_sentenceEnd);
  if (sentences.length < 2) return null;
  final said = [for (final s in sentences) _serverSaid(words, s)];
  return said.contains(null) ? null : said.join(' '); // never half in one language, half in another
}

final _bullet = RegExp(r'^([^\w\s₹("#]+\s+)(.+)$');
final _number = RegExp(r'\d+(?:,\d+)*(?:\.\d+)?');
final _rupees = RegExp(r'₹\d+(?:,\d+)*(?:\.\d+)?');
final _sentenceEnd = RegExp(r'(?<=[.!?]) (?=[A-Z0-9₹])');

String _in(String lang, String en) {
  if (lang.isEmpty || lang == 'en' || lang == 'te') return en;
  final out = _dicts[lang]?[en];
  return (out == null || out.isEmpty) ? en : out;
}

final _hole = RegExp(r'\{(\d+)\}');

/// Each `{0}` takes its value. A language may put the holes in its own order.
String _filled(String line, List<Object?> values) => values.isEmpty
    ? line
    : line.replaceAllMapped(_hole, (m) {
        final i = int.parse(m[1]!);
        return i < values.length ? '${values[i]}' : m[0]!;
      });

/// An English line with holes ("Bill {0} is ready") in the screen language, each hole filled.
String askodoxFill(String en, List<Object?> values) {
  final line = _filled(askodoxWordsFor(en), values);
  return line == _filled(en, values) ? line.replaceFirstMapped(_oneMany, (m) => '1 ${m[1]}') : line;
}

final _oneMany = RegExp(r'^1 (item|bill|day|job|member)s\b'); // English says "1 item", never "1 items".

/// The same for a line of the CHAT, in the language the chat is answering in.
String askodoxSaid(String en, [List<Object?> values = const []]) =>
    _filled(_in(_chatLang.isEmpty ? askodoxWordsLanguage : _chatLang, en), values);

/// A chat label whose holes have names ("Found {n} options") in [lang].
String askodoxLabelIn(String lang, String en) => _in(_code(lang), en);

/// Tells the chat's language; its words are brought once when they are not on the phone yet.
void askodoxChatWordsIn(String lang) {
  _chatLang = _code(lang);
  final fetch = _fetcher;
  if (fetch != null && askodoxAppWordsOn && !_dicts.containsKey(_chatLang)) unawaited(_bring(_chatLang, fetch));
}

String _code(String lang) => lang.toLowerCase().split(RegExp('[-_]')).first;

@visibleForTesting
void askodoxSetWordsForTest(String lang, Map<String, String> words) {
  _tries = 0;
  _chatLang = '';
  _asked.clear();
  _marks.clear();
  askodoxWordsLanguage = lang;
  _dicts
    ..clear()
    ..[lang] = Map.unmodifiable(words);
}

const _prefsKey = 'askodox.appwords.v1.';
const _markKey = 'askodox.appwords.mark.';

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

/// Kept for the languages in use only (the screen's and the chat's): what an earlier choice left (settings of older builds,
/// files, marks) goes. The mark says which words these are, so the server need not send them again.
Future<void> _keep(String code, String words, String mark) async {
  final prefs = await SharedPreferences.getInstance();
  final file = await _file(code);
  final inUse = {code, askodoxWordsLanguage, _chatLang};
  if (file == null) {
    await prefs.setString('$_prefsKey$code', words);
  } else {
    await askodoxWriteWhole(file, utf8.encode(words));
    await for (final other in file.parent.list()) {
      if (other is File && !inUse.any((lang) => other.path == '${file.parent.path}/$lang.json')) await other.delete();
    }
  }
  // An empty mark = an older server: the next start asks for the words again.
  if (mark.isEmpty) {
    await prefs.remove('$_markKey$code');
  } else {
    await prefs.setString('$_markKey$code', mark);
  }
  for (final key in prefs.getKeys().toList()) {
    final old = key.startsWith(_prefsKey) && (file != null ? !await _alone(key) : !inUse.contains(key.substring(_prefsKey.length)));
    if (old || (key.startsWith(_markKey) && !inUse.contains(key.substring(_markKey.length)))) await prefs.remove(key);
  }
}

/// True while the settings hold the only copy of the words of a language in use (it has no file yet).
Future<bool> _alone(String key) async {
  final lang = key.substring(_prefsKey.length);
  if (lang != askodoxWordsLanguage && lang != _chatLang) return false;
  final file = await _file(lang);
  return file == null || !await file.exists();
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
  final code = _code(lang);
  askodoxWordsLanguage = code;
  _fetcher = fetch;
  if (!askodoxAppWordsOn) return;
  _again?.cancel();
  _asked.remove(code);
  if (code.isEmpty || code == 'en' || code == 'te') {
    try {
      await _outOfSettings();
    } catch (_) {}
    return;
  }
  await _bring(code, fetch);
}

Future<void> _bring(String code, AskodoxWordsFetch fetch) async {
  if (code.isEmpty || code == 'en' || code == 'te' || !_asked.add(code)) return;
  try {
    final kept = _dicts.containsKey(code) ? null : await _read(code);
    if (kept != null && (askodoxWordsLanguage == code || _chatLang == code)) {
      final mark = _marks[code] = (await SharedPreferences.getInstance()).getString('$_markKey$code') ?? '';
      _use(code, (jsonDecode(kept) as Map).cast<String, String>());
      final file = await _file(code);
      if (file != null && !await file.exists()) await _keep(code, kept, mark); // out of the settings of an older build, once
    }
  } catch (_) {}
  await _fetch(code, fetch);
}

Future<void> _fetch(String code, AskodoxWordsFetch fetch) async {
  try {
    final have = _dicts[code]?.length ?? 0;
    // The mark tells the server which words are here: a line put right later has the same count, not the same mark.
    final mark = _marks[code] ?? '';
    final body = await fetch('/api/app-words/$code?have=$have&mark=${mark.isEmpty ? '-' : mark}').timeout(const Duration(seconds: 20));
    if (body == null) return;
    final words = ((body['words'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v'));
    if (askodoxWordsLanguage != code && _chatLang != code) return;
    final now = '${body['mark'] ?? ''}';
    if (body['same'] != true && words.isNotEmpty && (words.length > have || (now.isNotEmpty && now != mark))) {
      _marks[code] = now;
      _use(code, words);
      try {
        await _keep(code, jsonEncode(words), now);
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
  _dicts[code] = Map.unmodifiable(words);
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return;
  void mark(Element element) {
    element.markNeedsBuild();
    element.visitChildren(mark);
  }

  root.markNeedsBuild();
  root.visitChildren(mark);
}
