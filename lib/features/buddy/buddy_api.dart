import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_models.dart';

/// A voice from the server: mp3 bytes + mouth levels every [levelMs].
class AskodoxBuddyAudio {
  const AskodoxBuddyAudio(this.bytes, this.levels, {this.levelMs = 60});
  final Uint8List bytes;
  final List<double> levels;
  final int levelMs;
}

/// Why a call gave nothing (the page says it in plain words).
enum AskodoxBuddyMiss { noVoice, dayDone, busy, offline }

class AskodoxBuddyResult<T> {
  const AskodoxBuddyResult.ok(T this.value) : miss = null;
  const AskodoxBuddyResult.miss(this.miss) : value = null;
  final T? value;
  final AskodoxBuddyMiss? miss;
}

AskodoxBuddyMiss _missOf(ApiFailure failure) {
  switch (failure.statusCode) {
    case 422:
      return AskodoxBuddyMiss.noVoice;
    case 429:
      return AskodoxBuddyMiss.dayDone;
    case 503:
      return AskodoxBuddyMiss.busy;
    default:
      return AskodoxBuddyMiss.offline;
  }
}

List<double> _levels(Object? raw) =>
    raw is List ? [for (final v in raw) (v is num ? v.toDouble() : 0.0).clamp(0.0, 1.0)] : const <double>[];

/// What the friend answers: always the words, the voice when there is one. [serious] = a help line, never in the funny voice.
class AskodoxBuddyAnswer {
  const AskodoxBuddyAnswer(this.text, this.audio, {this.serious = false, this.act = ''});
  final String text;
  final AskodoxBuddyAudio? audio;
  final bool serious;

  /// What it does while it says it ('' = only talks): a Brownie clip, or `own_pet` (backend buddy_acts.py).
  final String act;
}

/// The server jobs (backend/app/api/routes/buddy.py). Signed in; free.
class AskodoxBuddyApi {
  AskodoxBuddyApi(this._api);
  final SignedApiClient _api;

  static const _long = ApiRequestOptions(timeout: Duration(seconds: 45));

  /// The person's own words said back by the animal.
  Future<AskodoxBuddyResult<AskodoxBuddyAudio>> voice(Uint8List recording, String animal, String mode) async {
    final out = await _api.post<Map<String, Object?>>('/api/buddy/voice',
        body: {'audio_b64': base64Encode(recording), 'character': animal, 'mode': mode}, options: _long);
    if (out is ApiSuccess<Map<String, Object?>>) {
      final data = out.data;
      final bytes = base64Decode('${data['audio_b64'] ?? ''}');
      if (bytes.isEmpty) return const AskodoxBuddyResult.miss(AskodoxBuddyMiss.noVoice);
      return AskodoxBuddyResult.ok(AskodoxBuddyAudio(bytes, _levels(data['levels']),
          levelMs: (data['level_ms'] as num?)?.toInt() ?? 60));
    }
    return AskodoxBuddyResult.miss(_missOf((out as ApiError<Map<String, Object?>>).failure));
  }

  /// The friend's answer to the recording, or why there is none (the page then lets it say the words back).
  Future<AskodoxBuddyResult<AskodoxBuddyAnswer>> answer(Uint8List recording, String animal, String mode,
      {required String name, required String lang}) async {
    final out = await _api.post<Map<String, Object?>>('/api/buddy/answer',
        body: {'audio_b64': base64Encode(recording), 'character': animal, 'mode': mode, 'name': name, 'lang': lang, 'can': const ['my_music']},
        options: const ApiRequestOptions(timeout: Duration(seconds: 40)));
    if (out is! ApiSuccess<Map<String, Object?>>) {
      return AskodoxBuddyResult.miss(_missOf((out as ApiError<Map<String, Object?>>).failure));
    }
    final data = out.data;
    final text = '${data['text'] ?? ''}'.trim();
    if (text.isEmpty) return const AskodoxBuddyResult.miss(AskodoxBuddyMiss.busy);
    final bytes = base64Decode('${data['audio_b64'] ?? ''}');
    return AskodoxBuddyResult.ok(AskodoxBuddyAnswer(text,
        bytes.isEmpty ? null : AskodoxBuddyAudio(bytes, _levels(data['levels']), levelMs: (data['level_ms'] as num?)?.toInt() ?? 60),
        serious: data['serious'] == true, act: '${data['act'] ?? ''}'));
  }

  /// A fixed line (hello, yum, giggle ...), said once by the app voice and kept on the server.
  Future<AskodoxBuddyAudio?> line(String animal, String mode, String line, String lang) async {
    final out = await _api.get<Map<String, Object?>>('/api/buddy/line/$animal/$mode/$line',
        options: ApiRequestOptions(query: {'lang': lang}, timeout: const Duration(seconds: 30)));
    if (out is! ApiSuccess<Map<String, Object?>>) return null;
    final bytes = base64Decode('${out.data['audio_b64'] ?? ''}');
    if (bytes.isEmpty) return null;
    return AskodoxBuddyAudio(bytes, _levels(out.data['levels']), levelMs: (out.data['level_ms'] as num?)?.toInt() ?? 60);
  }

  /// A short video of the friend saying the person's words (mp4 bytes).
  Future<AskodoxBuddyResult<Uint8List>> video(Uint8List recording,
      {required String animal, required String mode, required String name, required String lang, String businessId = ''}) async {
    final out = await _api.post<Map<String, Object?>>('/api/buddy/video',
        body: {
          'audio_b64': base64Encode(recording),
          'character': animal,
          'mode': mode,
          'name': name,
          'lang': lang,
          'business_id': businessId,
        },
        options: const ApiRequestOptions(timeout: Duration(seconds: 90)));
    if (out is ApiSuccess<Map<String, Object?>>) {
      final bytes = base64Decode('${out.data['video_b64'] ?? ''}');
      if (bytes.isEmpty) return const AskodoxBuddyResult.miss(AskodoxBuddyMiss.busy);
      return AskodoxBuddyResult.ok(bytes);
    }
    return AskodoxBuddyResult.miss(_missOf((out as ApiError<Map<String, Object?>>).failure));
  }
}

/// Plays one voice on the phone's reply player and reports the mouth level while it plays.
class AskodoxBuddyPlayer {
  AskodoxBuddyPlayer({MethodChannel? device}) : _device = device ?? const MethodChannel('com.askodox.app/device');
  final MethodChannel _device;
  Timer? _poll;
  int _turn = 0;

  /// Resolves when the voice ended (or was stopped). [onLevel] gets 0..1 about every 90 ms, and 0 at the end.
  Future<void> play(AskodoxBuddyAudio audio, String lang, void Function(double level) onLevel) async {
    final turn = ++_turn;
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 90), (_) async {
      try {
        final progress = await _device.invokeMethod<Map<Object?, Object?>>('replyAudioProgress');
        final position = (progress?['position'] as num?)?.toInt() ?? -1;
        if (turn != _turn) return;
        final index = position < 0 ? -1 : position ~/ audio.levelMs;
        onLevel(index >= 0 && index < audio.levels.length ? audio.levels[index] : 0);
      } catch (_) {
        _poll?.cancel();
      }
    });
    try {
      await _device.invokeMethod<bool>('playReplyAudio', {'bytes': audio.bytes, 'languageCode': lang});
    } catch (_) {
      // no player (tests, desktop): the words still show
    } finally {
      if (turn == _turn) {
        _poll?.cancel();
        onLevel(0);
      }
    }
  }

  Future<void> stop() async {
    _turn++;
    _poll?.cancel();
    try {
      await _device.invokeMethod<bool>('stopSpeaking');
    } catch (_) {}
  }
}
