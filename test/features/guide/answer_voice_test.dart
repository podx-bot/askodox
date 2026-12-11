import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/services/reply_speech_service.dart';

/// Tester 2026-12-11: the page box voice came long after its words (the whole answer went to the slow guide voice in
/// one piece). Answers are now spoken in parts like Main Chat, and the words wait only for the FIRST part.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const answer = 'Tap Add at the top, then type the item name and its price, and press Save. '
      'The item shows in your list at once and customers can order it. '
      'You can change the price later from the same page.';

  Uint8List audio(String engine) {
    final bytes = Uint8List.fromList([1, 2, 3]);
    askodoxAudioEngine[bytes] = engine;
    return bytes;
  }

  test('an answer is cut into parts and the first part is short', () {
    final parts = askodoxAnswerParts(answer);
    expect(parts.length, greaterThan(1));
    expect(parts.first.length, lessThanOrEqualTo(90));
    expect(parts.join(' ').replaceAll(RegExp(r'\s+'), ' '), answer.replaceAll(RegExp(r'\s+'), ' '));
  });

  test('the voice starts with the first part, the next part is asked before the first one ends', () async {
    final asked = <(String, String)>[];
    final played = <int>[];
    var started = false;
    var startedBeforeSecondPlayed = false;
    await askodoxSpeakAnswerInParts(answer, 'en',
        start: () => started = true,
        fetch: (part, engine) async {
          asked.add((part, engine));
          return audio('elevenlabs');
        },
        play: (bytes) async {
          if (played.length == 1) startedBeforeSecondPlayed = started && asked.length >= 2;
          played.add(played.length);
          return true;
        });
    final parts = askodoxAnswerParts(answer);
    expect(started, isTrue);
    expect(played.length, parts.length);
    expect(asked.first, (parts.first, ''), reason: 'the first part may use any engine');
    expect(asked.skip(1).every((a) => a.$2 == 'elevenlabs'), isTrue, reason: 'every later part keeps the first voice');
    expect(startedBeforeSecondPlayed, isTrue);
  });

  test('no voice for the first part = nothing is played, and the words are not held', () async {
    var started = false;
    var plays = 0;
    await askodoxSpeakAnswerInParts(answer, 'te', start: () => started = true, fetch: (part, engine) async => null,
        play: (bytes) async {
      plays++;
      return true;
    });
    expect(plays, 0);
    // The provider completes its "started" future when the speaking ends, so the words still show.
    expect(started, isFalse);
  });

  test('a newer guide line stops the rest of the answer', () async {
    var plays = 0;
    await askodoxSpeakAnswerInParts(answer, 'en', start: () {}, fetch: (part, engine) async => audio('sarvam'),
        play: (bytes) async {
      plays++;
      askodoxGuideSpeechTurn++; // a new line started while this part played
      return true;
    });
    expect(plays, 1);
  });

  test('voice switched off = no audio asked at all', () async {
    var asks = 0;
    await askodoxSpeakAnswerInParts(answer, 'en', start: () {}, voiceOn: false, fetch: (part, engine) async {
      asks++;
      return audio('elevenlabs');
    });
    expect(asks, 0);
  });
}
