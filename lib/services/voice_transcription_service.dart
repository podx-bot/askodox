import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/net/kept_http.dart';
import '../core/auth/session_token.dart';

/// Main Chat speech-to-text through the backend's Sarvam-first
/// `POST /api/in-app/voice/transcribe` (see in_app_assistant.py). This is
/// the ASKODOX voice pipeline for Telugu, English and mixed speech; the
/// Android system RecognizerIntent is deliberately not used as a fallback.
class VoiceTranscriptionService {
  const VoiceTranscriptionService({http.Client? client}) : _client = client;

  static const _baseUrl = String.fromEnvironment(
    'ASKODOX_API_BASE_URL',
    defaultValue: 'https://podx-ai-connect-production-3279.up.railway.app',
  );

  final http.Client? _client;

  /// Long recordings (up to the 2-minute endpointer maximum) are split into
  /// several Sarvam requests server-side, so allow more than a short clip.
  static const uploadTimeout = Duration(seconds: 90);

  /// Returns the transcript, or null when the audio could not be
  /// transcribed (network error, server error, empty speech).
  Future<String?> transcribeFile(String path, {required String locale}) async {
    try {
      final file = File(path);
      final bytes = await file.readAsBytes();
      return await transcribeBytes(bytes, locale: locale);
    } catch (_) {
      return null;
    } finally {
      try {
        await File(path).delete();
      } catch (_) {
        // The recording lives in the cache dir; a leftover file is harmless.
      }
    }
  }

  Future<String?> transcribeBytes(List<int> bytes, {required String locale}) async {
    if (bytes.isEmpty) return null;
    final client = _client ?? askodoxKeptHttp;
    try {
      http.MultipartRequest question() => http.MultipartRequest(
            'POST',
            Uri.parse('$_baseUrl/api/in-app/voice/transcribe'),
          )
            ..fields['locale'] = locale
            ..files.add(http.MultipartFile.fromBytes(
              'audio',
              bytes,
              filename: 'askodox_voice.m4a',
            ))
            ..headers.addAll({'Accept': 'application/json', ...askodoxTokenHeader()});
      // No limit used to stand on reading the answer: a net that died in the middle left the mic on "reading your voice".
      Future<http.Response> ask() async => askodoxWholeAnswer(
          await askodoxSend(client, question(), askodoxSendTime(uploadTimeout, bytes.length)), const Duration(seconds: 20));
      http.Response answer;
      try {
        answer = await ask();
      } on http.ClientException {
        if (_client != null) rethrow;
        answer = await ask(); // the kept connection had gone stale: the same words once more on a new one
      }
      if (answer.statusCode < 200 || answer.statusCode >= 300) return null;
      final decoded = jsonDecode(utf8.decode(answer.bodyBytes));
      if (decoded is! Map) return null;
      final transcript = decoded['transcript']?.toString().trim() ?? '';
      // Sizes/counts only -- never audio or transcript text.
      debugPrint('ASKODOX voice: upload_bytes=${bytes.length} '
          'server=${decoded['diagnostics'] ?? {}} transcript_chars=${transcript.length} '
          'transcript_words=${transcript.isEmpty ? 0 : transcript.split(RegExp(r'\s+')).length}');
      return transcript.isEmpty ? null : transcript;
    } catch (_) {
      return null;
    } finally {
      if (_client == null) client.close();
    }
  }
}
