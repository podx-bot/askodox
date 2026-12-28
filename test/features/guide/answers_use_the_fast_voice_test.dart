import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-25 (demo shop) and tester 2026-12-11 (page box): free words written for ONE person must go to the answer
/// voice (short parts, the first in about a second). The guide voice records a whole line in full quality: 10 s and more.
void main() {
  const pages = [
    'shopkeeper_talk/shopkeeper_talk_screen',
    'signup_interview/interview_screen',
    'early_access/soon_screen',
    'guide_session/guide_session_screen',
    'face_talk/face_talk_screen',
    'mentor/mentor_screen',
    'meeting/agents_meeting_screen',
  ];
  for (final page in pages) {
    test('$page speaks with the answer voice', () {
      final code = File('lib/features/$page.dart').readAsStringSync();
      expect(code, contains('askodoxAnswerSpeakerProvider'));
      expect(code, isNot(contains('askodoxGuideSpeakerProvider')));
    });
  }
}
