import 'dart:async';

import 'package:flutter/services.dart';

import '../../services/reply_speech_service.dart';
import 'ai_jobs.dart';

// Camera AI voice (design camera-ai-modes 7): the phone's own voice is not used for normal lines (owner 2026-12-09).
// When a job starts (online) its fixed alert lines are fetched ONCE in the ASKODOX voice and kept in memory; an
// alert plays a short alarm tone, then the kept clip. With no clip (no net at the start) the phone's voice says it:
// safety beats voice quality, the same exception as the creator camera's frame line.

const _device = MethodChannel('com.askodox.app/device');

class AskodoxAiVoice {
  AskodoxAiVoice({
    required this.lang,
    Future<Uint8List?> Function(String text, String lang)? fetch,
    Future<bool> Function(Uint8List clip, String lang)? play,
    Future<void> Function(String text, String lang)? phoneVoice,
    Future<void> Function()? tone,
  })  : _fetch = fetch ?? ((text, l) => const ReplySpeechService().sarvamAudio(text, locale: l, purpose: 'guide')),
        _play = play ?? _playClip,
        _phoneVoice = phoneVoice ?? _speakPhone,
        _tone = tone ?? _alarmTone;

  final String lang;
  final Future<Uint8List?> Function(String text, String lang) _fetch;
  final Future<bool> Function(Uint8List clip, String lang) _play;
  final Future<void> Function(String text, String lang) _phoneVoice;
  final Future<void> Function() _tone;
  final _clips = <AskodoxAiLine, Uint8List>{};
  bool muted = false;

  /// How many of [lines] are kept in the ASKODOX voice.
  int kept(Iterable<AskodoxAiLine> lines) => lines.where(_clips.containsKey).length;

  /// Fetches the job's lines (once each). Failures are fine: those lines use the phone's voice.
  Future<void> prefetch(Iterable<AskodoxAiLine> lines) async {
    await Future.wait([
      for (final l in lines.toSet())
        if (!_clips.containsKey(l))
          () async {
            try {
              final clip = await _fetch(askodoxAiLine(l, lang), lang);
              if (clip != null && clip.isNotEmpty) _clips[l] = clip;
            } catch (_) {}
          }(),
    ]);
  }

  /// Tone, then the line. Never throws.
  Future<void> say(AskodoxAiLine line) async {
    if (muted) return;
    try {
      await _tone();
      final clip = _clips[line];
      if (clip != null && await _play(clip, lang)) return;
      await _phoneVoice(askodoxAiLine(line, lang), lang);
    } catch (_) {}
  }
}

Future<bool> _playClip(Uint8List clip, String lang) async {
  try {
    return await _device.invokeMethod<bool>('playReplyAudio', {'bytes': clip, 'languageCode': lang}) == true;
  } catch (_) {
    return false;
  }
}

Future<void> _speakPhone(String text, String lang) async {
  try {
    await _device.invokeMethod<bool>('stopSpeaking');
    await _device
        .invokeMethod<bool>('speakReply', {'text': text, 'languageCode': lang, 'voicePreference': 'female', 'allowPhoneVoice': true});
  } catch (_) {}
}

Future<void> _alarmTone() async {
  try {
    await SystemSound.play(SystemSoundType.alert);
    await HapticFeedback.heavyImpact();
  } catch (_) {}
  await Future<void>.delayed(const Duration(milliseconds: 350));
}
