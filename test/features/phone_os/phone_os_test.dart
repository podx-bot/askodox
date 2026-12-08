import 'package:flutter_test/flutter_test.dart';

import 'package:podx/features/phone_os/phone_os.dart';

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

  test('setup has the five rows; the home screen is the last and optional', () {
    expect(askodoxPhoneOsSteps.map((s) => s.id), ['assistant', 'notifications', 'battery', 'mic', 'launcher']);
    expect(askodoxPhoneOsSteps.last.te, contains('మీ ఇష్టం'));
    for (final s in askodoxPhoneOsSteps) {
      expect(askodoxPhoneOsSay(s.id, 'other', te: true), isNotEmpty, reason: s.id);
    }
  });
}
