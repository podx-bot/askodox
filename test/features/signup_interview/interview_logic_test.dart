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
    expect(askodoxInterviewActLabel('show', true), 'తెరువు');
  });

  test('the State list uses real GST codes', () {
    expect(askodoxInterviewStates.map((s) => s.$1), containsAll(['37', '36']));
  });

  test('every new ASKODOX question is said once, the done line once (owner: "నాకు చదవడం రాదు")', () {
    final asking = AskodoxInterview.fromJson({
      'status': 'open',
      'turns': [
        {'who': 'askodox', 'text': 'మీరు ఏం చేస్తుంటారు?'},
      ],
    });
    expect(askodoxInterviewLineToSay(asking, '', doneLine: 'done'), 'మీరు ఏం చేస్తుంటారు?');
    expect(askodoxInterviewLineToSay(asking, 'మీరు ఏం చేస్తుంటారు?', doneLine: 'done'), isNull);
    final answered = AskodoxInterview.fromJson({
      'status': 'open',
      'turns': [
        {'who': 'askodox', 'text': 'q'},
        {'who': 'user', 'text': 'చికెన్ షాప్'},
      ],
    });
    expect(askodoxInterviewLineToSay(answered, 'q', doneLine: 'done'), isNull);
    final done = AskodoxInterview.fromJson({'status': 'done'});
    expect(askodoxInterviewLineToSay(done, 'q', doneLine: 'done'), 'done');
    expect(askodoxInterviewLineToSay(done, 'done', doneLine: 'done'), isNull);
  });

  test('each feature can be TOLD, SHOWN and DONE (owner 2026-12-07: "చెప్పాలి, చూపించాలి, చేయాలి")', () {
    final it = AskodoxInterview.fromJson({
      'status': 'done',
      'result': {
        'features': [
          {'id': 'shop_cameras', 'name': 'షాప్ CCTV', 'why': 'మీకు CCTV ఉంది అన్నారు', 'how': 'పాత ఫోన్ తెరవండి. తర్వాత DVR ఇవ్వండి.',
           'said': true, 'route': '/pos/b1/cameras', 'act': 'show'},
          {'id': 'rights', 'name': 'Rights', 'why': 'w', 'route': '/rights', 'act': 'show'},
        ],
      },
    });
    final cam = it.features.first;
    expect(cam.said, isTrue);
    expect(cam.how, contains('DVR'));
    expect(askodoxInterviewHowToSay(cam), 'షాప్ CCTV. మీకు CCTV ఉంది అన్నారు. పాత ఫోన్ తెరవండి. తర్వాత DVR ఇవ్వండి.');
    expect(askodoxInterviewShowLine(cam, true), 'పాత ఫోన్ తెరవండి.', reason: 'the pointer says the first step only');
    expect(askodoxInterviewShowLine(it.features.last, false), 'Tap here.');
    expect(askodoxInterviewShowKeys['shop_cameras'], 'askodoxShopCamSetup');
    expect(askodoxInterviewFeaturesIntro(true), contains('చూపించు'));
  });

  test('the 📍 button shows only while the shop location is asked', () {
    final asking = AskodoxInterview.fromJson({
      'status': 'open',
      'asking': {'ref': 'b1', 'item': 'location'},
    });
    expect(asking.wantsPin, isTrue);
    expect(asking.askingRef, 'b1');
    expect(AskodoxInterview.fromJson({'status': 'open', 'asking': {'ref': 'b1', 'item': 'hours'}}).wantsPin, isFalse);
    expect(AskodoxInterview.fromJson({'status': 'review', 'asking': {'ref': 'b1', 'item': 'location'}}).wantsPin, isFalse);
  });
}
