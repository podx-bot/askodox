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
}
