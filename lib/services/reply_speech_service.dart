import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import '../config/theme/askodox_look.dart';
import '../core/net/kept_http.dart';
import '../core/auth/session_token.dart';
import '../core/storage/own_files.dart';

/// Main Chat reply voice via the backend (`POST /api/in-app/voice/speak`):
/// an ElevenLabs human voice first, Sarvam Bulbul v3 when ElevenLabs is off or
/// failing. Returns the audio only when the backend confirms one of those
/// engines produced it; otherwise null, and the app falls back to device
/// TextToSpeech.
class ReplySpeechService {
  const ReplySpeechService({http.Client? client}) : _client = client;

  static const _baseUrl = String.fromEnvironment(
    'ASKODOX_API_BASE_URL',
    defaultValue: 'https://podx-ai-connect-production-3279.up.railway.app',
  );

  final http.Client? _client;

  /// Speed fix 3: one connection pool for every reply voice, so the parts of a reply (and the next reply) reuse the
  /// open connection instead of a new TLS handshake each. Since 2026-12-28 it is the app's one kept pool
  /// (`kept_http.dart`), so the voice also uses the connection the question itself went on.
  static http.Client get _shared => AskodoxKeptHttp.pool;

  /// Makes the shared pool (tests pass a fake).
  @visibleForTesting
  static http.Client Function() get newClient => AskodoxKeptHttp.newPool;
  @visibleForTesting
  static set newClient(http.Client Function() make) => AskodoxKeptHttp.newPool = make;

  /// Forgets the shared pool (tests).
  @visibleForTesting
  static void resetShared() => AskodoxKeptHttp.reset();

  /// [voice]: the Profile choice (automatic | male | female). Audio is used
  /// only when the server confirms it was made with that voice.
  /// [timeout]: how long to wait for the server's voice before the caller falls
  /// back to the phone's own voice (guides pass a short one so text and voice
  /// stay together).
  /// [engine]: '' = ElevenLabs first, Sarvam when it fails; 'elevenlabs' / 'sarvam' = only that engine (owner
  /// 2026-11-21: the parts of ONE reply keep the voice of its first part -- never two voices in one answer). The
  /// engine that made the audio is readable with [askodoxAudioEngine].
  /// [purpose] 'guide' = a fixed line of the app: once heard it stays on this phone ([AskodoxKeptLines]) and is said the
  /// next time without the net.
  Future<Uint8List?> sarvamAudio(String text,
      {required String locale,
      String voice = 'automatic',
      Duration timeout = const Duration(seconds: 15),
      String engine = '',
      String purpose = ''}) {
    final clean = text.trim();
    if (clean.isEmpty) return Future.value();
    Future<Uint8List?> ask() => _ask(clean, locale: locale, voice: voice, timeout: timeout, engine: engine, purpose: purpose);
    return purpose == 'guide' && engine.isEmpty ? AskodoxKeptLines.line(clean, locale, voice, ask) : ask();
  }

  Future<Uint8List?> _ask(String clean,
      {required String locale,
      required String voice,
      required Duration timeout,
      required String engine,
      required String purpose}) async {
    final body = jsonEncode({
      'text': clean,
      'locale': locale,
      'voice': voice,
      if (engine.isNotEmpty) 'engine': engine,
      // 'guide' = a fixed page-guide line: the server records it once and plays it to everyone.
      if (purpose.isNotEmpty) 'purpose': purpose,
      // Telugu money, weights and times said as words: the new look's phones first (owner 2026-12-27).
      if (AskodoxLook.fresh) 'words': true,
    });
    final started = Stopwatch()..start();
    final client = _client ?? _shared;
    try {
      return _read(await _post(client, body, timeout), voice, locale);
    } on TimeoutException {
      // No second ask (a slow voice falls back to the phone, as before), but the next part gets a fresh pool in case
      // this connection was the one that hung.
      if (_client == null) AskodoxKeptHttp.drop(client);
      return null;
    } catch (_) {
      if (_client != null) return null;
      // The shared connection went stale (network change, server restart): once more on a fresh pool, within the
      // same time limit, so a dropped connection never turns the voice into the phone's own voice.
      final left = timeout - started.elapsed;
      if (left < const Duration(seconds: 1)) return null;
      // Not closed: other parts may still be reading from it; its idle connections end by themselves.
      AskodoxKeptHttp.drop(client);
      try {
        return _read(await _post(_shared, body, left), voice, locale);
      } catch (_) {
        return null;
      }
    }
  }

  Future<http.Response> _post(http.Client client, String body, Duration timeout) => client
      .post(
        Uri.parse('$_baseUrl/api/in-app/voice/speak'),
        headers: {'Content-Type': 'application/json', ...askodoxTokenHeader()},
        body: body,
      )
      .timeout(timeout);

  Uint8List? _read(http.Response response, String voice, String locale) {
    final model = response.headers['x-askodox-tts-model'] ?? '';
    if (response.statusCode != 200 ||
        !askodoxServerVoiceModel(model) ||
        response.bodyBytes.isEmpty ||
        (voice != 'automatic' && response.headers['x-askodox-tts-voice'] != voice)) {
      return null;
    }
    final audio = response.bodyBytes;
    askodoxAudioEngine[audio] = askodoxEngineOfModel(model);
    AskodoxKeptLines.heard(locale, response.headers['x-askodox-tts-voice-id']);
    return audio;
  }
}

/// The app's own fixed spoken lines (page guides, setup steps, practice), kept on this phone after the first hearing (full
/// audit 2026-12-28: about 80 KB came down again at every "say it", and on weak net a line heard yesterday was silent for 15
/// seconds). At most 20 MB, what was not heard for the longest goes first; only the app's own voice, never a stand-in.
/// Another voice at the server = the old lines are never played again. Free answers are never kept.
class AskodoxKeptLines {
  AskodoxKeptLines._();

  static final kept = AskodoxKeptFiles('askodox_guide_voice', most: 20 << 20);

  /// After this the line is asked for once more behind the hearing, so a new voice is noticed also by who never chats.
  static const _fresh = Duration(days: 14);

  /// The server's voice of a language, as its last audio said.
  static final Map<String, String> _voice = {};

  static String _of(String locale) => locale.toLowerCase().split(RegExp('[-_]')).first;

  static Future<String> _voiceId(String locale) async {
    final language = _of(locale);
    final known = _voice[language];
    if (known != null) return known;
    final written = await kept.read('voice of $language');
    return _voice[language] ??= written == null ? '' : utf8.decode(written.bytes, allowMalformed: true);
  }

  static void heard(String locale, String? id) {
    final language = _of(locale);
    if (id == null || id.isEmpty || !askodoxKeepsFiles || _voice[language] == id) return;
    _voice[language] = id;
    unawaited(kept.write('voice of $language', Uint8List.fromList(utf8.encode(id))));
  }

  static Future<Uint8List?> line(String text, String locale, String voice, Future<Uint8List?> Function() ask) async {
    if (!askodoxKeepsFiles) return ask();
    Future<String> key() async => '${await _voiceId(locale)}|${_of(locale)}|$voice|${AskodoxLook.fresh}|$text';
    final here = await kept.read(await key());
    if (here != null) {
      askodoxAudioEngine[here.bytes] = 'elevenlabs';
      if (DateTime.now().difference(here.at).abs() > _fresh) unawaited(_bring(key, ask));
      return here.bytes;
    }
    return _bring(key, ask);
  }

  static Future<Uint8List?> _bring(Future<String> Function() key, Future<Uint8List?> Function() ask) async {
    final came = await ask();
    if (came != null && askodoxAudioEngine[came] == 'elevenlabs') {
      final time = kept.time;
      unawaited(key().then((k) => kept.write(k, came, asked: time))); // the voice it was really said in is known now
    }
    return came;
  }

  /// Sign-out: some lines name a person or a sum.
  static Future<void> forget() {
    _voice.clear();
    return kept.clear();
  }
}

/// Speed fix 3: the audio of a LATER part of one reply. It is asked for at once in [guess] (the server's voice,
/// ElevenLabs: the locked request keeps the long server wait, so a slow part is never cut short and asked twice), not
/// after the first part is back as before, so it is ready when the first part ends. Owner 2026-11-21 "never two
/// voices in one answer" still holds: when the first part came from another engine, this part is asked for in that
/// engine at once and the guessed audio is dropped; if that ask fails, no audio (never a second voice).
/// [alive]: false once the reply was stopped or replaced -- no second ask then.
Future<Uint8List?> askodoxLaterPartAudio({
  required Future<Uint8List?> first,
  required Future<Uint8List?> Function(String engine) fetch,
  String guess = 'elevenlabs',
  bool Function()? alive,
}) async {
  Future<Uint8List?> ask(String engine) async {
    try {
      return await fetch(engine);
    } catch (_) {
      return null;
    }
  }

  final guessed = ask(guess);
  Uint8List? firstBytes;
  try {
    firstBytes = await first;
  } catch (_) {}
  final engine = firstBytes == null ? '' : (askodoxAudioEngine[firstBytes] ?? '');
  if (engine.isEmpty || engine == guess) return guessed;
  if (alive != null && !alive()) return null;
  return ask(engine);
}

/// Engines the app accepts reply audio from (ElevenLabs `eleven_*`, Sarvam `bulbul*`).
bool askodoxServerVoiceModel(String model) {
  final m = model.toLowerCase();
  return m.startsWith('bulbul') || m.startsWith('eleven');
}

/// Which engine made a reply audio ('elevenlabs' / 'sarvam'); empty for audio from elsewhere.
final Expando<String> askodoxAudioEngine = Expando<String>('askodoxAudioEngine');

/// 'elevenlabs' for `eleven_*` models, 'sarvam' for `bulbul*`, else ''.
String askodoxEngineOfModel(String model) {
  final m = model.toLowerCase();
  if (m.startsWith('eleven')) return 'elevenlabs';
  if (m.startsWith('bulbul')) return 'sarvam';
  return '';
}
