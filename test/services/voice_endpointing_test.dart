import 'package:flutter_test/flutter_test.dart';
import 'package:podx/services/voice_endpointing.dart';

List<VoiceEndpointDecision> _run(AskodoxVoiceEndpointer e, List<int> levels) {
  final decisions = <VoiceEndpointDecision>[];
  for (var i = 0; i < levels.length; i++) {
    final d = e.add(levels[i], Duration(milliseconds: 200 * (i + 1)));
    decisions.add(d);
    if (d != VoiceEndpointDecision.keepRecording) break;
  }
  return decisions;
}

List<int> _n(int count, int level) => List.filled(count, level);

void main() {
  test('soft speech in a quiet room is heard (Build 1237 threshold was 1800)', () {
    final e = AskodoxVoiceEndpointer();
    final d = _run(e, [..._n(3, 120), ..._n(60, 900)]); // 12 s of soft speech
    expect(d.last, VoiceEndpointDecision.keepRecording);
    expect(e.heardSpeech, isTrue);
  });

  test('pauses shorter than the silence window never end the turn', () {
    final e = AskodoxVoiceEndpointer();
    final levels = [
      ..._n(3, 150),
      for (var i = 0; i < 8; i++) ...[..._n(15, 4000), ..._n(12, 200)], // 2.4 s pauses
    ];
    expect(_run(e, levels).last, VoiceEndpointDecision.keepRecording);
  });

  test('35 s of continuous Telugu speech with short pauses keeps recording (Build 1241)', () {
    final e = AskodoxVoiceEndpointer();
    final levels = [
      ..._n(3, 150),
      // 35 s: 5 s phrases with 1 s breaths, like a long Telugu request.
      for (var i = 0; i < 6; i++) ...[..._n(25, 2500), ..._n(5, 300)],
      ..._n(10, 2500),
    ];
    final d = _run(e, levels);
    expect(d.length, levels.length, reason: 'no decision other than keepRecording for 35 s');
    expect(d.every((x) => x == VoiceEndpointDecision.keepRecording), isTrue);
  });

  test('60 s of speech keeps recording, then genuine silence ends it once', () {
    final e = AskodoxVoiceEndpointer();
    final levels = [
      ..._n(3, 150),
      for (var i = 0; i < 10; i++) ...[..._n(25, 2200), ..._n(5, 250)], // 60 s
      ..._n(45, 150),
    ];
    final d = _run(e, levels);
    expect(d.last, VoiceEndpointDecision.stopAfterSilence);
    expect(d.length, greaterThan(3 + 300), reason: 'stopped only after the full 60 s of speech');
  });

  test('genuine silence after speech stops the turn', () {
    final e = AskodoxVoiceEndpointer();
    final d = _run(e, [..._n(3, 150), ..._n(20, 4000), ..._n(45, 150)]);
    expect(d.last, VoiceEndpointDecision.stopAfterSilence);
    expect(d.length, 3 + 20 + 40, reason: 'only after 8 s of silence (safety limit)');
  });

  test('noisy room: background noise is not speech and does not block silence detection', () {
    final e = AskodoxVoiceEndpointer();
    final d = _run(e, [..._n(3, 1500), ..._n(25, 9000), ..._n(45, 1600)]);
    expect(d.last, VoiceEndpointDecision.stopAfterSilence);
  });

  test('APK 1312: a 5 s thinking pause and a short phrase never end the turn', () {
    final e = AskodoxVoiceEndpointer();
    // "I want..." (1 s) -- 5 s pause -- the rest of the request (3 s) -- 5 s pause.
    final levels = [..._n(3, 150), ..._n(5, 3000), ..._n(25, 200), ..._n(15, 3000), ..._n(25, 200)];
    final d = _run(e, levels);
    expect(d.every((x) => x == VoiceEndpointDecision.keepRecording), isTrue);
  });

  test('a cough is not speech that arms the silence stop', () {
    final e = AskodoxVoiceEndpointer();
    final d = _run(e, [..._n(3, 150), ..._n(2, 6000), ..._n(50, 150)]);
    expect(d.contains(VoiceEndpointDecision.stopAfterSilence), isFalse);
  });

  test('no speech at all ends only after the long timeout', () {
    final e = AskodoxVoiceEndpointer();
    final d = _run(e, _n(200, 150));
    expect(d.last, VoiceEndpointDecision.stopNoSpeech);
    expect(d.length, 75, reason: '15 seconds');
  });

  test('a two-minute cap bounds a runaway recording', () {
    final e = AskodoxVoiceEndpointer();
    final d = _run(e, [..._n(3, 150), ..._n(700, 5000)]);
    expect(d.last, VoiceEndpointDecision.stopMaxDuration);
  });

  test('reply language follows the reply, then the question, then the UI', () {
    expect(askodoxSpeechLanguage(reply: 'సరే', userText: 'hi', uiTelugu: false), 'te');
    expect(askodoxSpeechLanguage(reply: 'Okay', userText: 'నమస్తే', uiTelugu: true), 'en');
    expect(askodoxSpeechLanguage(reply: '👍', userText: 'నమస్తే', uiTelugu: false), 'te');
    expect(askodoxSpeechLanguage(reply: '👍', userText: '42', uiTelugu: true), 'te');
  });

  test('Main Chat (until Stop): long silence or no speech never ends the turn; only the max-duration cap does', () {
    final silent = _run(AskodoxVoiceEndpointer.untilStop(), _n(500, 150)); // 100 s of nothing
    expect(silent.every((x) => x == VoiceEndpointDecision.keepRecording), isTrue);
    final paused = _run(AskodoxVoiceEndpointer.untilStop(),
        [..._n(3, 150), ..._n(20, 5000), ..._n(200, 150), ..._n(20, 5000)]); // 40 s pause mid-speech
    expect(paused.every((x) => x == VoiceEndpointDecision.keepRecording), isTrue);
    final runaway = _run(AskodoxVoiceEndpointer.untilStop(), _n(700, 5000));
    expect(runaway.last, VoiceEndpointDecision.stopMaxDuration);
    expect(runaway.length, 600, reason: 'two-minute safety cap');
  });

  test('one draft: typed words + transcript, no duplication, nothing dropped', () {
    expect(askodoxMergeVoiceDraft('', 'నాకు AC కావాలి'), 'నాకు AC కావాలి');
    expect(askodoxMergeVoiceDraft('1.5 ton', 'split AC under 40000'), '1.5 ton split AC under 40000');
    expect(askodoxMergeVoiceDraft('AC', 'AC repair near me'), 'AC repair near me');
    expect(askodoxMergeVoiceDraft('  bill  ', ''), 'bill');
  });

  test('long replies are spoken in sentence chunks (first one short) that cover the whole text', () {
    final text = List.generate(6, (i) => 'Sentence number $i explains one more useful detail for the customer.').join(' ');
    final chunks = askodoxSpeechChunks(text);
    expect(chunks.length, greaterThan(1));
    expect(chunks.first.end - chunks.first.start, lessThanOrEqualTo(160), reason: 'the first words play fast');
    expect(chunks.first.start, 0);
    expect(chunks.last.end, text.length);
    for (var i = 1; i < chunks.length; i++) {
      expect(chunks[i].start, chunks[i - 1].end, reason: 'no gap, no overlap');
    }
    expect(askodoxSpeechChunks('Short reply.'), hasLength(1));
    expect(askodoxSpeechChunks(''), isEmpty);
  });

  test('a long first sentence starts the voice at a comma, and a streaming reply keeps the same first part', () {
    // Owner 2026-11-25: chat speed -- a 100-140 character first clip took 2-3 s to voice.
    const text = 'మీకు లోన్ ఇస్తామని ఫోన్ చేసినవాళ్ళు నిజమైనవాళ్ళో కాదో తెలుసుకోవాలంటే, ముందుగా ఆ కంపెనీ పేరు RBI లిస్ట్‌లో '
        'ఉందో లేదో చూడండి, ఎవరికీ OTP చెప్పకండి. రెండో విషయం.';
    final max = askodoxFirstSpeechMax(talk: false);
    final chunks = askodoxSpeechChunks(text, firstMax: max);
    final first = text.substring(chunks.first.start, chunks.first.end);
    expect(first.trim().endsWith(','), isTrue, reason: first);
    expect(chunks.first.end, lessThanOrEqualTo(max));
    expect(chunks.first.end, greaterThanOrEqualTo(askodoxFirstChunkMin));
    expect(chunks.last.end, text.length);
    // While streaming: as soon as the text runs past the limit, the same first part is ready.
    final partial = text.substring(0, max + 5);
    final early = askodoxSpeechChunks(partial, firstMax: max);
    expect(early.length, greaterThan(1));
    expect(early.first.end, chunks.first.end);
    // A short first sentence is untouched.
    expect(askodoxSpeechChunks('OK, done. Next step here.', firstMax: max).first.end, 'OK, done. Next step here.'.length);
  });

  test('speed fix 3: the first part ends at an early comma, the second stays short, nothing is lost', () {
    const text = 'Your stock report is ready, and three items are running low this week. '
        'Rice is at two bags, oil is at five tins, and sugar is nearly out. '
        'I can draft an order for your usual supplier. Shall I send it?';
    for (final talk in [true, false]) {
      final max = askodoxFirstSpeechMax(talk: talk);
      final chunks = askodoxSpeechChunks(text, firstMax: max);
      final first = text.substring(chunks.first.start, chunks.first.end);
      expect(first, 'Your stock report is ready, ');
      expect(chunks.first.end, lessThanOrEqualTo(askodoxFirstSpeechAim));
      expect(chunks[1].end - chunks[1].start, lessThanOrEqualTo(askodoxSecondSpeechMax));
      expect(chunks.last.end, text.length);
      for (var i = 1; i < chunks.length; i++) {
        expect(chunks[i].start, chunks[i - 1].end, reason: 'no gap, no overlap');
      }
    }
    // A first sentence that ends before the aim is never cut at its comma (short sentences still share a part).
    const short = 'Yes, it is ready. Next part here.';
    expect(askodoxSpeechChunks(short, firstMax: 90).first.end, short.length);
    // No comma before the aim: a long first sentence falls back to the first comma after it (never later than today).
    const late = 'This first sentence has no early pause in it at all until here, then it goes on for quite a while '
        'longer than the limit allows. Next.';
    final lateChunks = askodoxSpeechChunks(late, firstMax: 90);
    expect(late.substring(0, lateChunks.first.end), 'This first sentence has no early pause in it at all until here, ');
    // No comma at all: the whole first sentence, as before.
    const none = 'This first sentence has no pause anywhere and it keeps going on and on well past the limit set. Next.';
    expect(askodoxSpeechChunks(none, firstMax: 90).first.end, none.indexOf('Next.'));
  });

  test('speed fix 3: a part that is ready while the reply streams in never changes later', () {
    const texts = [
      'Your stock report is ready, and three items are running low this week. Rice is at two bags, oil is at five '
          'tins, and sugar is nearly out. I can draft an order for your usual supplier. Shall I send it?',
      'మీకు లోన్ ఇస్తామని ఫోన్ చేసినవాళ్ళు నిజమైనవాళ్ళో కాదో తెలుసుకోవాలంటే, ముందుగా ఆ కంపెనీ పేరు RBI లిస్ట్‌లో '
          'ఉందో లేదో చూడండి, ఎవరికీ OTP చెప్పకండి. రెండో విషయం. మూడో విషయం చాలా పెద్దది, దాన్ని జాగ్రత్తగా చదవండి.',
      'OK. Sure. Here is a much longer sentence that keeps going without any pause at all for a long time now. '
          'Then a second one, with a comma. And a third.',
      'సరే, చూస్తాను.\nమొదటి లైన్ ఇక్కడ ఉంది, రెండో లైన్ కూడా ఉంది.\nమూడో లైన్.',
    ];
    for (final text in texts) {
      for (final talk in [true, false]) {
        final max = askodoxFirstSpeechMax(talk: talk);
        final whole = askodoxSpeechChunks(text, firstMax: max);
        for (var k = 1; k <= text.length; k++) {
          final part = askodoxSpeechChunks(text.substring(0, k), firstMax: max);
          for (var i = 0; i < part.length - 1; i++) {
            expect(part[i], whole[i], reason: 'prefix $k part $i of "$text"');
          }
        }
      }
    }
  });

  test('revealed text cuts at a word end and never shows a raw **', () {
    const markup = 'Intro. **Cockroach Party** is a protest.';
    expect(askodoxRevealPrefix(markup, 10), 'Intro. **Cockroach**');
    expect(askodoxRevealPrefix(markup, 3), 'Intro.');
    expect(askodoxRevealPrefix(markup, 999), markup);
  });

  test('a loud room (always above the calibrated floor) still ends the turn after the voice stops', () {
    final e = AskodoxVoiceEndpointer(silenceAfterSpeech: const Duration(milliseconds: 1800));
    var at = Duration.zero;
    VoiceEndpointDecision feed(int level) {
      at += const Duration(milliseconds: 200);
      return e.add(level, at);
    }

    for (var i = 0; i < 3; i++) {
      feed(100); // calibration: a quiet moment
    }
    for (var i = 0; i < 15; i++) {
      feed(7000); // speaking
    }
    var decision = VoiceEndpointDecision.keepRecording;
    for (var i = 0; i < 20 && decision == VoiceEndpointDecision.keepRecording; i++) {
      decision = feed(1500); // the room is noisy (above the old 600 threshold) but the voice stopped
    }
    expect(decision, VoiceEndpointDecision.stopAfterSilence);
  });
}
