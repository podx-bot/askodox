import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/meeting/meeting_logic.dart';

void main() {
  final meeting = <String, Object?>{
    'speak_te': 'బాకీ / Accounts agent: 2 మందికి బాకీ ఉంది.',
    'speak_en': 'Accounts agent: 2 customers have baaki due.',
    'agents': [
      {
        'id': 'accounts',
        'name_en': 'Accounts agent',
        'name_te': 'బాకీ / Accounts agent',
        'report_en': '2 customers have baaki due.',
        'report_te': '2 మందికి బాకీ ఉంది.',
        'ask_en': 'Send the 2 baaki reminders?',
        'ask_te': '2 మందికి బాకీ reminder పంపనా?',
        'yes_route': '/pos/b1/dues',
        'count': 2,
        'busy': true,
      },
      {
        'id': 'orders',
        'name_en': 'Orders agent',
        'name_te': 'Orders agent',
        'report_en': 'Yesterday 4 bills.',
        'report_te': 'నిన్న 4 బిల్లులు.',
        'route': '/desk/b1',
      },
    ],
  };

  test('agents come in the person\'s language with one yes / no each', () {
    final te = askodoxMeetingAgents(meeting, te: true);
    expect(te.map((a) => a.id), ['accounts', 'orders']);
    expect(te.first.ask, '2 మందికి బాకీ reminder పంపనా?');
    expect(te.first.asks, isTrue);
    expect(te.last.asks, isFalse);
    expect(te.last.route, '/desk/b1');
    final en = askodoxMeetingAgents(meeting, te: false);
    expect(en.first.report, '2 customers have baaki due.');
  });

  test('a "no" today hides that agent; the speech follows the language', () {
    expect(askodoxMeetingAgents(meeting, te: true, said: {'accounts'}).map((a) => a.id), ['orders']);
    expect(askodoxMeetingSpeech(meeting, te: true), startsWith('బాకీ'));
    expect(askodoxMeetingSpeech(meeting, te: false), startsWith('Accounts'));
  });

  test('the "no" list is kept per scope and per day', () {
    final a = askodoxMeetingNoKey('me', DateTime(2026, 12, 4));
    expect(a, 'askodox.meeting.no.v1.me.2026-12-04');
    expect(askodoxMeetingNoKey('me', DateTime(2026, 12, 5)), isNot(a));
    expect(askodoxMeetingNoKey('shop-b1', DateTime(2026, 12, 4)), isNot(a));
  });

  test('a broken answer gives no agents, never a crash', () {
    expect(askodoxMeetingAgents(const {}, te: true), isEmpty);
    expect(askodoxMeetingAgents(const {'agents': 'x'}, te: true), isEmpty);
  });
}
