import 'package:flutter_test/flutter_test.dart';

import 'package:podx/features/signup_interview/interview_logic.dart';

void main() {
  test('a talk in progress shows the last question chips and the filling strip', () {
    final it = AskodoxInterview.fromJson({
      'status': 'open',
      'turns': [
        {'who': 'askodox', 'text': 'నమస్తే'},
        {'who': 'person', 'text': 'చికెన్ షాప్'},
        {'who': 'askodox', 'text': 'పనివాళ్ళు ఉన్నారా?', 'chips': ['ఉన్నారు', 'లేరు']},
      ],
      'filled': {'me': ['బైక్'], 'business': ['Lakshmi Chicken · Vuyyuru']},
    });
    expect(it.talking, isTrue);
    expect(it.chips, ['ఉన్నారు', 'లేరు']);
    expect(it.filledBusiness.single, contains('Vuyyuru'));
    expect(it.turns[1].fromAskodox, isFalse);
  });

  test('the review waits for a State before the yes, and features keep their buttons', () {
    final it = AskodoxInterview.fromJson({
      'status': 'review',
      'turns': [
        {'who': 'askodox', 'text': 'చూడండి', 'chips': ['x']},
      ],
      'preview': {
        'me': [
          {'ref': 'fact:Vehicle', 'text': 'Vehicle: బైక్'},
        ],
        'shops': [
          {'ref': 'biz:b1', 'name': 'Lakshmi', 'kind': 'చికెన్', 'town': 'Vuyyuru', 'pages': ['బాకీ గుర్తులు'], 'missing': []},
          {'ref': 'biz:b2', 'name': 'Sai Recharge', 'pages': [], 'missing': ['state']},
        ],
        'features': [
          {'id': 'payment_voice', 'name': 'పేమెంట్ వాయిస్', 'why': 'ఉచితం', 'route': '', 'act': 'on'},
        ],
      },
    });
    expect(it.reviewing, isTrue);
    expect(it.chips, isEmpty, reason: 'no tap answers while reviewing');
    expect(it.needsState, isTrue);
    expect(it.shops.first.needsState, isFalse);
    expect(it.meLines.single.ref, 'fact:Vehicle');
    expect(askodoxInterviewActLabel(it.suggestions.single.act, true), 'ఆన్ చేయి');
  });

  test('done carries the shops made and the features with routes', () {
    final it = AskodoxInterview.fromJson({
      'status': 'done',
      'result': {
        'shops': [
          {'id': 'biz_1', 'name': 'Lakshmi'},
        ],
        'skipped': [
          {'name': 'Sai Recharge', 'reason': 'state'},
        ],
        'features': [
          {'id': 'shop_cameras', 'name': 'CCTV', 'why': 'w', 'route': '/pos/biz_1/cameras', 'act': 'show', 'side': 'business'},
          {'id': 'glasses', 'name': 'Glasses', 'why': 'w', 'route': '/glasses', 'act': 'later'},
        ],
      },
    });
    expect(it.done, isTrue);
    expect(it.madeShops, ['Lakshmi']);
    expect(it.skippedShops, ['Sai Recharge']);
    expect(it.features.first.route, '/pos/biz_1/cameras');
    expect(askodoxInterviewActLabel('later', false), 'Later');
    expect(askodoxInterviewActLabel('show', true), 'చూపించు');
  });

  test('the State list uses real GST codes', () {
    expect(askodoxInterviewStates.map((s) => s.$1), containsAll(['37', '36']));
  });
}
