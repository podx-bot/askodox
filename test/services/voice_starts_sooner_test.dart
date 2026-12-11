import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/services/reply_speech_service.dart';

/// Speed fix 3 (owner 2026-12-10): reply voice parts start sooner.
void main() {
  Uint8List bytes(String engine) {
    final audio = Uint8List.fromList([1, 2, 3]);
    askodoxAudioEngine[audio] = engine;
    return audio;
  }

  group('a later part', () {
    test('is asked for at once in the server voice, before the first part is back', () async {
      final first = Completer<Uint8List?>();
      final asked = <String>[];
      final later = askodoxLaterPartAudio(
        first: first.future,
        fetch: (engine) async {
          asked.add(engine);
          return bytes(engine);
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(asked, ['elevenlabs'], reason: 'asked while the first part is still coming, with the long server wait');
      first.complete(bytes('elevenlabs'));
      expect(askodoxAudioEngine[(await later)!], 'elevenlabs');
      expect(asked, ['elevenlabs'], reason: 'same voice as the first part: used as is, no second ask');
    });

    test('is asked again at once in the first part\'s voice when that was another engine', () async {
      final asked = <String>[];
      final slow = Completer<Uint8List?>();
      final later = askodoxLaterPartAudio(
        first: Future.value(bytes('sarvam')),
        fetch: (engine) {
          asked.add(engine);
          return engine == 'sarvam' ? Future.value(bytes('sarvam')) : slow.future;
        },
      );
      expect(askodoxAudioEngine[(await later)!], 'sarvam', reason: 'never two voices; no wait for the dropped ask');
      expect(asked, ['elevenlabs', 'sarvam']);
    });

    test('gives no audio rather than a second voice when the re-ask fails', () async {
      final later = await askodoxLaterPartAudio(
        first: Future.value(bytes('sarvam')),
        fetch: (engine) async {
          if (engine == 'sarvam') throw StateError('network');
          return bytes(engine);
        },
      );
      expect(later, isNull);
    });

    test('keeps its own audio when the first part had none (the phone voice takes over the first)', () async {
      final asked = <String>[];
      final later = await askodoxLaterPartAudio(
        first: Future.value(null),
        fetch: (engine) async {
          asked.add(engine);
          return bytes(engine);
        },
      );
      expect(later, isNotNull);
      expect(asked, ['elevenlabs']);
    });

    test('a stopped reply makes no second ask', () async {
      final asked = <String>[];
      final later = await askodoxLaterPartAudio(
        first: Future.value(bytes('sarvam')),
        alive: () => false,
        fetch: (engine) async {
          asked.add(engine);
          return bytes(engine);
        },
      );
      expect(later, isNull);
      expect(asked, ['elevenlabs']);
    });
  });

  group('one connection pool', () {
    final defaultClient = ReplySpeechService.newClient;
    http.Response audio() => http.Response.bytes([1, 2, 3], 200, headers: {'x-askodox-tts-model': 'eleven_v4_turbo'});

    tearDown(() {
      ReplySpeechService.newClient = defaultClient;
      ReplySpeechService.resetShared();
    });

    test('every part of every reply uses the same open client', () async {
      var made = 0;
      var calls = 0;
      ReplySpeechService.newClient = () {
        made++;
        return MockClient((_) async {
          calls++;
          return audio();
        });
      };
      ReplySpeechService.resetShared();
      const speech = ReplySpeechService();
      for (final text in ['one', 'two', 'three']) {
        expect(await speech.sarvamAudio(text, locale: 'en'), isNotNull);
      }
      expect(calls, 3);
      expect(made, 1, reason: 'no new connection per part');
    });

    test('a dropped connection is tried once more on a fresh pool, the same words', () async {
      final bodies = <String>[];
      var made = 0;
      ReplySpeechService.newClient = () {
        final n = ++made;
        return MockClient((request) async {
          bodies.add(request.body);
          if (n == 1) throw http.ClientException('Connection closed before full header was received');
          return audio();
        });
      };
      ReplySpeechService.resetShared();
      const speech = ReplySpeechService();
      expect(await speech.sarvamAudio('hello', locale: 'en'), isNotNull);
      expect(made, 2);
      expect(bodies.toSet(), hasLength(1));
      expect((jsonDecode(bodies.first) as Map)['text'], 'hello');
      expect(await speech.sarvamAudio('again', locale: 'en'), isNotNull);
      expect(made, 2, reason: 'the fresh pool is kept for the next part');
    });

    test('a slow server is not asked twice (timeout means the phone voice, as before)', () async {
      var calls = 0;
      ReplySpeechService.newClient = () => MockClient((_) async {
            calls++;
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return audio();
          });
      ReplySpeechService.resetShared();
      const speech = ReplySpeechService();
      expect(await speech.sarvamAudio('slow', locale: 'en', timeout: const Duration(milliseconds: 30)), isNull);
      expect(calls, 1);
    });
  });
}
