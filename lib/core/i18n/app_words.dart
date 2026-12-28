import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'talk_lines.dart';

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
String askodoxWords(bool te, String teText, String en) => te ? askodoxTalk(teText) : askodoxWordsFor(en);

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
  if (code.isEmpty || code == 'en' || code == 'te') return;
  try {
    final kept = (await SharedPreferences.getInstance()).getString('$_prefsKey$code');
    if (kept != null && _dictLang != code) _use(code, (jsonDecode(kept) as Map).cast<String, String>());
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
        await (await SharedPreferences.getInstance()).setString('$_prefsKey$code', jsonEncode(words));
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
