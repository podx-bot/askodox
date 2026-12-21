import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/mentor/mentor_logic.dart';

void main() {
  const overview = <String, Object?>{
    'sides': ['start', 'job', 'me', 'business'],
    'topics': [
      {'id': 'weekly_review', 'side': 'business', 'te': 'ఈ వారం review', 'en': 'This week\'s review', 'q_te': 'ప్ర', 'q_en': 'Q'},
      {'id': 'resume', 'side': 'job', 'te': 'రెజ్యూమ్', 'en': 'Resume', 'q_te': 'ప్ర2', 'q_en': 'Q2'},
    ],
    'follow_up': {'id': 'n1', 'q_te': 'గత వారం ఎలా ఉంది?', 'q_en': 'How did last week go?'},
  };

  test('sides keep the fixed order and topics follow the screen language', () {
    expect(askodoxMentorSidesOf(overview), ['business', 'start', 'job', 'me']);
    final te = askodoxMentorTopics(overview, te: true);
    expect(te.map((t) => t.id), ['weekly_review', 'resume']);
    expect(te.first.name, 'ఈ వారం review');
    expect(askodoxMentorTopics(overview, te: false).last.question, 'Q2');
    expect(askodoxMentorFollowUp(overview, te: true), 'గత వారం ఎలా ఉంది?');
    expect(askodoxMentorFollowUp(const {}, te: true), '');
  });

  test('an answer keeps at most 4 lines, 5 steps, and only in-app setups', () {
    final a = AskodoxMentorAnswer.from({
      'id': 'x1',
      'topic': 'dues',
      'question': 'బాకీలు?',
      'lines': ['1', '2', '3', '4', '5', ''],
      'steps': ['a', 'b', 'c', 'd', 'e', 'f'],
      'ask_back': '',
      'setup': {'id': 'dues.0', 'te': 'బాకీ గుర్తులు', 'en': 'Dues reminders', 'route': '/pos/b1/dues'},
      'others': [
        {'id': 'dues.1', 'te': 'బయటి link', 'en': 'Outside', 'route': 'https://example.com'},
        {'id': 'dues.2', 'te': 'చాట్', 'en': 'Chat', 'ask': 'help me'},
      ],
    }, te: true);
    expect(a.lines, ['1', '2', '3', '4']);
    expect(a.steps.length, 5);
    expect(a.setup!.opensPage, isTrue);
    expect(a.setup!.label, 'బాకీ గుర్తులు');
    expect(a.others.map((o) => o.id), ['dues.2'], reason: 'a setup never opens an outside address');
    final speech = askodoxMentorSpeech(a, te: true);
    expect(speech, contains('అవును'));
    expect(speech, startsWith('1 2 3 4'));
  });

  test('yes / change / no words on the bar answer the advice; other words are a new question', () {
    expect(askodoxMentorChoiceOf('అవును'), 'yes');
    expect(askodoxMentorChoiceOf('Yes.'), 'yes');
    expect(askodoxMentorChoiceOf('కాదు'), 'no');
    expect(askodoxMentorChoiceOf('సరిచెయ్యి'), 'edit');
    expect(askodoxMentorChoiceOf('change'), 'edit');
    // owner 2026-12-20: no ఆపు in the app; a heard stop is a కాదు.
    expect(askodoxMentorChoiceOf('ఆపు'), 'no'); // heard-word
    expect(askodoxMentorChoiceOf('stop'), 'no');
    // The server API keeps its words: సరిచెయ్యి = 'no' (other ways), కాదు = 'stop' (close).
    expect(askodoxMentorServerChoice('edit'), 'no');
    expect(askodoxMentorServerChoice('no'), 'stop');
    expect(askodoxMentorServerChoice('yes'), 'yes');
    expect(askodoxMentorChoiceOf('నా షాప్ అమ్మకాలు ఎలా పెంచాలి'), '');
    expect(askodoxMentorSideName('job', te: true), 'పని / ఉద్యోగం');
  });
}
