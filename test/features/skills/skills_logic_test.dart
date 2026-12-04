import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/skills/skills_logic.dart';

void main() {
  test('a draft from the server reads into one preview with its time chips', () {
    final s = AskodoxSkill.fromJson({
      'id': 'sk_1',
      'kind': 'recipe',
      'status': 'draft',
      'title': 'టమాటా ధర కాపలా',
      'lines': ['ప్రతి రోజు 07:00 కి', '', 'మీకు చెప్తుంది'],
      'notes': ['మీ data మీకే'],
      'chips': ['06:00', '07:00'],
      'at': '07:00',
      'can_redo': true,
      'last': {'message': '', 'drafts': []},
    });
    expect(s.isDraft, isTrue);
    expect(s.lines, ['ప్రతి రోజు 07:00 కి', 'మీకు చెప్తుంది'], reason: 'empty lines are dropped');
    expect(s.chips, ['06:00', '07:00']);
    expect(s.isKit, isFalse);
  });

  test('a run result keeps only the drafts that have text', () {
    final s = AskodoxSkill.fromJson({
      'id': 'sk_2',
      'status': 'on',
      'last': {
        'message': 'Tomato is ₹28 a kg',
        'drafts': [
          {'to': 'Ravi', 'text': 'Hello Ravi'},
          {'to': '', 'text': ''},
        ],
      },
      'runs_on_ask': true,
    });
    expect(s.isOn, isTrue);
    expect(s.runsOnAsk, isTrue);
    expect(s.drafts, ['Hello Ravi']);
    expect(s.lastMessage, 'Tomato is ₹28 a kg');
  });

  test('status words and the honest reason', () {
    expect(askodoxSkillStatusText('paused', te: true), contains('ఏదీ పోలేదు'));
    expect(askodoxSkillStatusText('on', te: false), 'Working');
    expect(askodoxSkillKindText('code', te: false), contains('server'));
    expect(askodoxSkillReason('Cannot pay bills here.|page:my_bills'), 'Cannot pay bills here.');
  });
}
