import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:podx/features/phone_os/hey_asko_ear.dart';
import 'package:podx/features/phone_os/phone_os.dart';
import 'package:podx/features/phone_os/write_for_app.dart';

void main() {
  test('"Hey Asko" is never sent: only what comes after it', () {
    expect(askodoxStripWakeWords('Hey Asko, రాజు కి 500 పంపు'), 'రాజు కి 500 పంపు');
    expect(askodoxStripWakeWords('hey askodox today sales'), 'today sales');
    expect(askodoxStripWakeWords('హే ఆస్కో ఈరోజు ఎంత వచ్చింది'), 'ఈరోజు ఎంత వచ్చింది');
    expect(askodoxStripWakeWords('हे आस्को आज कितना आया'), 'आज कितना आया');
    expect(askodoxStripWakeWords('Hey Asko'), '', reason: 'said alone = just listen again');
    expect(askodoxStripWakeWords('500 to Raju'), '500 to Raju', reason: 'no wake words = unchanged');
  });

  test('every phone family has an honest assistant gesture; the setup speaks this phone\'s own words', () {
    expect(askodoxAssistGesture['other'], isNotNull);
    for (final f in ['samsung', 'xiaomi', 'vivo', 'oppo', 'realme', 'oneplus']) {
      expect(askodoxAssistGesture[f], isNotNull, reason: f);
      expect(askodoxPhoneOsSay('assistant', f, te: true), contains('ASKODOX'));
    }
    expect(askodoxPhoneOsSay('assistant', 'unknown-maker', te: false), contains('Home button'));
  });

  test('setup has five rows (bubble out, owner 2026-12-08); the home screen is the last and optional', () {
    expect(askodoxPhoneOsSteps.map((s) => s.id), ['assistant', 'notifications', 'battery', 'mic', 'launcher']);
    expect(askodoxPhoneOsSteps.last.te, contains('మీ ఇష్టం'));
    for (final s in askodoxPhoneOsSteps) {
      expect(askodoxPhoneOsSay(s.id, 'other', te: true), isNotEmpty, reason: s.id);
    }
  });

  test('"Hey Asko" is heard however the phone writes it; ordinary words never wake it', () {
    for (final heard in ['Hey Asko', 'hey ask o what is the rate', 'Hey Asco', 'ok askodox', 'హే ఆస్కో', 'हे आस्को', 'hello asko']) {
      expect(askodoxIsWakeWord(heard), isTrue, reason: heard);
    }
    for (final heard in ['hello', 'he asked me', 'ask the shop', 'హలో రాజు', 'chicken rate entha']) {
      expect(askodoxIsWakeWord(heard), isFalse, reason: heard);
    }
  });

  test('the ear listens ONLY while the chat is in front, the app is in front and nothing else is going on', () {
    expect(askodoxEarShouldListen(switchOn: true, idle: true, appInFront: true, pageInFront: true), isTrue);
    expect(askodoxEarShouldListen(switchOn: false, idle: true, appInFront: true, pageInFront: true), isFalse);
    expect(askodoxEarShouldListen(switchOn: true, idle: false, appInFront: true, pageInFront: true), isFalse,
        reason: 'recording / speaking / sending');
    expect(askodoxEarShouldListen(switchOn: true, idle: true, appInFront: false, pageInFront: true), isFalse,
        reason: 'other app or locked screen');
    expect(askodoxEarShouldListen(switchOn: true, idle: true, appInFront: true, pageInFront: false), isFalse,
        reason: 'another page');
  });

  test('the bubble write page reads the server answer', () {
    final w = AskodoxWritten.from({'text': ' రేపు 10 గంటలకు వస్తాను ', 'to': 'రాజు', 'source': 'ai'});
    expect(w.text, 'రేపు 10 గంటలకు వస్తాను');
    expect(w.to, 'రాజు');
    expect(AskodoxWritten.from(const {}).text, '');
  });

  test('live mic words: finished phrases stay in order, the phrase being said is replaced as it grows', () {
    final w = AskodoxLiveWords();
    expect(w.heardAny, isFalse);
    w.add('రాజు', isFinal: false);
    w.add('రాజు కి 500', isFinal: false);
    expect(w.text, 'రాజు కి 500');
    w.add('రాజు కి 500 పంపు', isFinal: true);
    w.add('ఇప్పుడే', isFinal: false);
    expect(w.text, 'రాజు కి 500 పంపు ఇప్పుడే');
    w.add('  ', isFinal: true);
    expect(w.text, 'రాజు కి 500 పంపు', reason: 'an empty final drops the unfinished words, never adds blanks');
    expect(w.phrases, 1);
    expect(askodoxLiveLevel(-2), 0);
    expect(askodoxLiveLevel(10), 1);
    expect(askodoxLiveLevel(4), closeTo(0.5, 0.01));
  });

  group('live mic shares the "Hey Asko" recogniser safely', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final calls = <MethodCall>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<void> native(String method, Object? args) => messenger.handlePlatformMessage(
        askodoxPhoneOsChannel.name, const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)), (_) {});

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(askodoxPhoneOsChannel, (call) async {
        calls.add(call);
        if (call.method == 'wakeStart') return true;
        return null;
      });
    });
    tearDown(() => messenger.setMockMethodCallHandler(askodoxPhoneOsChannel, null));

    test('while the mic listens live, words go to the mic (never wake the ear) and the ear cannot stop it', () async {
      final os = AskodoxPhoneOs();
      final live = <AskodoxLiveHeard>[];
      final ear = <String>[];
      final a = askodoxLiveHeard.stream.listen(live.add);
      final b = askodoxWakeHeard.stream.listen(ear.add);
      expect(await os.wakeStart('te'), isTrue); // the ear was listening
      await askodoxFreeMicForRecording(); // the mic button frees the mic first
      expect(await os.liveStart('te'), isTrue);
      expect(calls.last.arguments, {'lang': 'te', 'live': true, 'silence': 4000}, reason: 'the chat mic lets people pause');

      await native('wake', {'text': 'Hey Asko రాజు', 'final': false});
      await native('wakeLevel', 6.5);
      await native('wakeError', 7);
      expect(ear, isEmpty, reason: '"Hey Asko" inside a mic turn does not start a second turn');
      expect(live.map((e) => e.text).first, 'Hey Asko రాజు');
      expect(live[1].level, 6.5);
      expect(live[2].error, 7);

      calls.clear();
      await os.wakeStop(); // the ear reacting to the mic turn
      expect(calls, isEmpty, reason: 'the ear leaves the live mic running');
      expect(await os.wakeStart('te'), isTrue);
      expect(calls, isEmpty, reason: 'the ear waits until the mic turn ends');

      await os.liveStop();
      expect(calls.map((c) => c.method), ['wakeStop', 'wakeStart'], reason: 'the ear listens again after the mic turn');
      expect(calls.last.arguments, {'lang': 'te'});
      await native('wake', {'text': 'hey asko', 'final': true});
      expect(ear, ['hey asko']);
      await os.wakeStop();
      await a.cancel();
      await b.cancel();
    });

    test('a phone without the recogniser: live start says no and words stay with the ear', () async {
      messenger.setMockMethodCallHandler(askodoxPhoneOsChannel, (call) async => call.method == 'wakeStart' ? false : null);
      final os = AskodoxPhoneOs(listen: false);
      expect(await os.liveStart('en'), isFalse);
      askodoxResetLiveMicForTest();
      await askodoxCheckLiveMic();
      expect(askodoxLiveMicReady, isFalse);
      messenger.setMockMethodCallHandler(askodoxPhoneOsChannel, (call) async => call.method == 'wakeAvailable' ? true : null);
      await askodoxCheckLiveMic();
      expect(askodoxLiveMicReady, isTrue, reason: 'asked again once the mic is allowed');
      askodoxLiveMicBroken = true;
      expect(askodoxLiveMicReady, isFalse, reason: 'a failure in this app run turns it off');
      askodoxResetLiveMicForTest();
    });
  });
}
