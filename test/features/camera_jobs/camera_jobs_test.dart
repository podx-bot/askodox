import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/camera_jobs/camera_jobs_screen.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/pos_staff_tools.dart';
import 'package:podx/features/pos/domain/shop_page_names.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Camera jobs (boards 16, 17, 21-25). Made-up shop data only.
class _Repo extends AskodoxPosRepository {
  _Repo(this.view) : super(const _NoApi(), authToken: 't');
  AskodoxJson view;
  final calls = <String>[];

  @override
  Future<AskodoxJson> cameraJobs(String id) async => view;
  @override
  Future<AskodoxJson> cameraJobsAssign(String id, String answer, Map<String, List<String>> members) async {
    final picked = members.entries.map((e) => '${e.key}=${(e.value..sort()).join('+')}').join(',');
    calls.add('assign $answer $picked');
    view = {...view, 'on': answer == 'yes' ? true : (answer == 'stop' ? false : view['on']), 'decided': true};
    return view;
  }

  @override
  Future<AskodoxJson> cameraJobsNight(String id, String answer) async {
    calls.add('night $answer');
    view = {...view, 'night_on': answer == 'yes'};
    return view;
  }

  @override
  Future<AskodoxJson> cameraJobsTeam(String id, String q, String answer) async {
    calls.add('team $answer $q');
    final team = Map<String, Object?>.from(view['team'] as Map);
    view = {
      ...view,
      'team': {
        ...team,
        'questions': <Object>[],
        'stopped': answer == 'stop' ? true : (answer == 'on' ? false : team['stopped']),
      },
    };
    return view;
  }

  @override
  Future<AskodoxJson> cameraJobsChecks(String id, Map<String, Object?> body) async {
    calls.add('checks ${body.entries.map((e) => '${e.key}=${e.value}').join(',')}');
    final c = Map<String, Object?>.from(view['checks'] as Map);
    if (body['smoke'] != null) c['smoke_on'] = body['smoke'] == 'on';
    if (body['night'] != null) {
      c['night_watch'] = body['night'] == 'on';
      c['open'] = body['open'] ?? c['open'];
      c['close'] = body['close'] ?? c['close'];
    }
    if (body['queue_people'] != null) c['queue_people'] = body['queue_people'];
    view = {...view, 'checks': c};
    return view;
  }

  @override
  Future<AskodoxJson> cameraJobsRed(String id, String item, String answer) async {
    calls.add('red $answer $item');
    view = {...view, 'items': <Object>[]};
    return view;
  }

  @override
  Future<AskodoxJson> cameraJobsWhere(String id, String q) async {
    calls.add('where $q');
    if (q == 'soap') return {'q': q, 'found': <Object>[], 'none_te': 'లేదు', 'none_en': 'No item or rack by this name.'};
    return {
      'q': q,
      'found': [
        {'name': 'Sunflower Oil 1L', 'te': 'ఆయిల్: 9 pcs', 'en': "Sunflower Oil 1L: 9 pcs in stock · Aisle 4 camera, rack 'Oil': half (10:42)"}
      ],
    };
  }

  @override
  Future<AskodoxJson> cameraJobsGate(String id, String b64) async {
    calls.add('gate ${b64.length}');
    return {'result': 'different', 'cart': 14, 'bill': 12, 'token': 'tk1', 'te': 'బండిలో 14, బిల్లులో 12',
            'en': '14 in the cart, 12 on the bill: please look once (there may be free goods)'};
  }

  @override
  Future<AskodoxJson> cameraJobsGateAnswer(String id, String token, String answer) async {
    calls.add('gate-answer $token $answer');
    return {'ok': true};
  }

  @override
  Future<AskodoxJson> cameraChain() async {
    calls.add('chain');
    return {
      'help_te': 'ఇప్పుడు చూడాల్సిన షాపు: Mart B',
      'help_en': 'Shop to look at now: Mart B (red alarms 1, open work 2)',
      'mine': [
        {'id': 'b2', 'name': 'Mart B', 'red': 1, 'open': 2, 'camera': 0, 'hand': 0, 'avg_fix_min': null, 'bills': 40},
        {'id': 'b1', 'name': 'Mart A', 'red': 0, 'open': 0, 'camera': 5, 'hand': 1, 'avg_fix_min': 12, 'bills': 90},
      ],
      'watched': <Object>[],
    };
  }

  @override
  Future<AskodoxJson> cameraJobsMark(String id, String item, String what) async {
    calls.add('$what $item');
    view = {...view, 'items': <Object>[]};
    return view;
  }
}

class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _jobs = [
  {'key': 'bill', 'te': 'బిల్లు / కౌంటర్', 'en': 'Billing counter', 'do_te': 'బిల్లు వేయండి', 'do_en': 'Bill the people waiting'},
  {'key': 'goods_in', 'te': 'సరుకు దించడం', 'en': 'Goods in', 'do_te': 'సర్దండి', 'do_en': 'Count and put away'},
];

AskodoxJson _boss({bool on = false}) => {
      'role': 'owner',
      'boss': true,
      'on': on,
      'decided': on,
      'my_jobs': <Object>[],
      'jobs': _jobs,
      'offered': ['bill', 'goods_in'],
      'needs': [
        {'job': 'stock', 'te': 'ర్యాక్ పేర్లు', 'en': 'Name the racks on a DVR camera', 'route': 'cameras'}
      ],
      'not_yet': [
        {'te': 'గేటు', 'en': 'Gate'}
      ],
      'totals': {'made': 1, 'camera': 0, 'hand': 0, 'time': 0, 'open': 1},
      'people': [
        {'id': 'm1', 'label': 'Ravi', 'last4': '5003', 'role': 'cashier', 'signed_in': true, 'jobs': <Object>[],
         'suggest': ['bill'], 'can_change': true},
        {'id': 'm2', 'label': '', 'last4': '5004', 'role': 'attendant', 'signed_in': false, 'jobs': <Object>[],
         'suggest': ['goods_in'], 'can_change': true},
      ],
      'items': [
        {'id': 7, 'job': 'bill', 'kind': 'counter_wait', 'place': 'counter', 'src': 'phone', 'status': 'open',
         'opened_at': '2026-12-18T05:30:00+00:00', 'te': 'కౌంటర్ దగ్గర కస్టమర్లు వేచి ఉన్నారు',
         'en': 'Customers are waiting at the counter', 'to_te': 'మేనేజర్‌కు', 'to_en': 'to the manager', 'cams': 0,
         'camera_clears': false},
      ],
    };

Future<_Repo> _pump(WidgetTester tester, _Repo repo) async {
  tester.view.physicalSize = const Size(360, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(home: AskodoxCameraJobsScreen(businessId: 'b1'))));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxTeachBook.instance.reset();
  });

  test('the tool, the tile name and the page name exist for every role', () {
    for (final role in ['manager', 'cashier', 'attendant', 'waiter', 'kitchen', 'delivery', 'accountant']) {
      expect(askodoxStaffToolsFor(role), contains('camerajobs'), reason: role);
    }
    expect(askodoxShopPageName('/pos/b1/camera-jobs')?.$1, 'Camera jobs');
  });

  testWidgets('boss: the suggestion is shown; yes sends exactly what is shown, a chip change included', (tester) async {
    final repo = await _pump(tester, _Repo(_boss()));
    expect(tester.takeException(), isNull);
    expect(find.text('Shall I give these jobs?'), findsOneWidget);
    expect(find.textContaining('Has not opened ASKODOX yet'), findsOneWidget);
    expect(find.textContaining('Coming (not built yet): Gate'), findsOneWidget);
    expect(find.textContaining('· to the manager'), findsOneWidget);
    expect(find.textContaining('never recognises a face'), findsOneWidget);
    // the chips show the suggestion; సరిచెయ్యి (owner 2026-12-20: అవును / సరిచెయ్యి / కాదు) opens them for change
    await tester.tap(find.byKey(const ValueKey('askodoxJobsChip-m2-bill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxJobsEdit')));
    await tester.pumpAndSettle();
    expect(find.text('Done changing'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxJobsChip-m2-bill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxJobsYes')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['assign yes m1=bill,m2=bill+goods_in']);
    expect(find.byKey(const Key('askodoxJobsStop')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('askodoxJobsStop')), matching: find.text('Send it to nobody')), findsOneWidget);
    // jobs are given already: each button says what it does, no line explains them (owner 2026-12-29)
    expect(find.text('Save it like this'), findsOneWidget);
    expect(find.text('Change who does what'), findsOneWidget);
    for (final w in ['Yes', 'Change', 'No']) {
      expect(find.descendant(of: find.byKey(const Key('askodoxJobsAssign')), matching: find.text(w)), findsNothing, reason: w);
    }
    await tester.tap(find.byKey(const Key('askodoxJobsStop')));
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'assign stop ');
  });

  testWidgets('no saves nothing and keeps routing off', (tester) async {
    final repo = await _pump(tester, _Repo(_boss()));
    await tester.tap(find.byKey(const Key('askodoxJobsNo')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['assign no ']);
  });

  testWidgets('staff: only my work, no assignment, on my way and done', (tester) async {
    final staff = {
      ..._boss(on: true),
      'role': 'cashier',
      'boss': false,
      'my_jobs': ['bill'],
    }..remove('people');
    final repo = await _pump(tester, _Repo(staff));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('askodoxJobsAssign')), findsNothing);
    expect(find.text('My work'), findsOneWidget);
    expect(find.textContaining('to the manager'), findsNothing, reason: 'who it went to is for bosses');
    await tester.tap(find.byKey(const ValueKey('askodoxJobsGoing-7')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['going 7']);
    expect(find.text('Nothing to do right now.'), findsOneWidget);
  });

  testWidgets('a passed-on item is red with a plain line; the day summary can be stopped and started', (tester) async {
    final boss = _boss(on: true);
    boss['items'] = [
      {...(boss['items'] as List).first as Map<String, Object?>, 'level': 'red', 'passed': true, 'src': 'dvr',
       'camera_clears': true},
    ];
    boss['waits'] = {'bill': 10, 'goods_in': 15, 'stock': 30};
    boss['has_staff'] = true;
    boss['totals'] = {'made': 3, 'camera': 1, 'hand': 1, 'time': 0, 'open': 1, 'passed': 1, 'avg_fix_min': 6};
    final repo = await _pump(tester, _Repo(boss));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('askodoxJobsLevel-7-red')), findsOneWidget);
    expect(find.text('Now'), findsOneWidget);
    expect(find.textContaining('Still like this at the last camera check'), findsOneWidget);
    expect(find.textContaining('Billing counter 10 min'), findsOneWidget);
    expect(find.textContaining('Phone camera work does not go on'), findsOneWidget);
    expect(find.textContaining('about 6 minutes to finish'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxJobsNightStop')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxJobsNightYes')), matching: find.text('Turn on')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxJobsNightYes')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['night stop', 'night yes']);
  });

  AskodoxJson withTeam({List<Object> questions = const [], bool eyesReady = true}) => {
        ..._boss(on: true),
        'team': {
          'day': '2026-12-18',
          'stopped': false,
          'questions': questions,
          'rows': [
            {'key': 'bill', 'te': 'బిల్లు కెమెరా', 'en': 'Billing camera', 'ready': true, 'bills': 42,
             'asks': {'yes': 40, 'expired': 2, 'by_hand': 3},
             'jobs': {'spotted': 5, 'camera': 3, 'hand': 1, 'time': 0, 'open': 1}, 'route': ''},
            {'key': 'eyes', 'te': 'కాటా, క్యాష్ డ్రాయర్ (కౌంటర్ ఫోన్)', 'en': 'Scale and cash drawer (counter phone)',
             'ready': eyesReady, 'route': 'camera-eyes?card=sales', 'need_te': 'కెమెరా కళ్ళు తెరవండి',
             'need_en': 'These numbers stay locked on the counter phone. Open camera eyes to see them'},
            {'key': 'goods_in', 'te': 'సరుకు కెమెరా', 'en': 'Goods-in camera', 'ready': true, 'supplier_bills': 0,
             'jobs': {'spotted': 1, 'camera': 0, 'hand': 0, 'time': 0, 'open': 1}, 'route': 'purchase/new'},
          ],
        },
      };

  testWidgets('team report: one row per camera helper with shop totals only', (tester) async {
    await _pump(tester, _Repo(withTeam(eyesReady: false)));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('askodoxTeamReport')), findsOneWidget);
    expect(find.text('Bills today 42'), findsOneWidget);
    expect(find.textContaining('no answer came to 2'), findsOneWidget);
    expect(find.textContaining('Camera spotted 5'), findsOneWidget);
    expect(find.textContaining('Open camera eyes to see them'), findsOneWidget);
    expect(find.textContaining('supplier bills today 0'), findsOneWidget);
    expect(find.byKey(const Key('askodoxTeamYes')), findsNothing);
  });

  testWidgets('team question: no asks later, the quiet switch turns questions off, ask again turns them on', (tester) async {
    final q = {'q': 'goods:9', 'route': 'purchase/new', 'te': 'సప్లయర్ బిల్లు', 'en': 'No supplier bill yet. Enter the bill now?'};
    final repo = await _pump(tester, _Repo(withTeam(questions: [q])));
    expect(find.text('No supplier bill yet. Enter the bill now?'), findsOneWidget);
    for (final w in ['Enter it', 'See supplier bills', 'Not now']) {
      expect(find.text(w), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('askodoxTeamNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTeamNo')), findsNothing);
    repo.view = withTeam(questions: [q]);
    await tester.tap(find.byKey(const Key('askodoxJobsNightStop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxTeamStop')));
    await tester.pumpAndSettle();
    expect(find.text('Questions are off.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTeamOn')));
    await tester.pumpAndSettle();
    expect(find.text('Questions are off.'), findsNothing);
    expect(repo.calls, ['team no goods:9', 'night stop', 'team stop goods:9', 'team on ']);
  });

  testWidgets('slice 4: smoke / night / long line switches; a red alarm says 101 and takes change / no', (tester) async {
    final boss = {
      ..._boss(on: true),
      'checks': {'dvr': 3, 'counters': 2, 'smoke_on': true, 'night_watch': false, 'open': '', 'close': '',
                 'queue_people': 4, 'queue_ready': true},
      'items': [
        {'id': 9, 'job': 'security', 'kind': 'smoke', 'place': 'shop', 'src': 'dvr', 'status': 'open',
         'opened_at': '2026-12-18T05:30:00+00:00', 'te': 'కెమెరాలో పొగ / మంట లాగా ఉంది',
         'en': 'Smoke or flame seen on a camera', 'to_te': 'అందరికీ', 'to_en': 'to everyone', 'cams': 1,
         'camera_clears': true, 'level': 'red', 'red': true, 'after_te': '', 'after_en': ''},
      ],
    };
    final repo = await _pump(tester, _Repo(boss));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('call 101'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxJobsLevel-9-red')), findsOneWidget);
    expect(find.textContaining('No need to tap'), findsNothing, reason: 'a red alarm is looked at by a person');
    expect(find.byKey(const ValueKey('askodoxJobsRedEdit-9')), findsOneWidget, reason: 'a boss can change the check');
    expect(find.byKey(const ValueKey('askodoxJobsRedStop-9')), findsNothing, reason: 'no stop answer: the off switch is below');
    await tester.tap(find.byKey(const Key('askodoxChecksQueueMore')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxChecksNightYes')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxChecksNightStop')), matching: find.text('Turn off')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxChecksSmokeStop')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxChecksSmokeYes')), findsOneWidget);
    expect(find.text('Change this check'), findsOneWidget);
    expect(find.text('The camera was wrong'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxJobsRedNo-9')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['checks queue_people=5', 'checks night=on,open=09:00,close=21:00', 'checks smoke=off', 'red no 9']);
  });

  testWidgets('explaining lines ask once and can be taken away; privacy, limits and fire words stay', (tester) async {
    final boss = {
      ...withTeam(),
      'gate_ok': true,
      'needs': <Object>[],
      'waits': {'bill': 10},
      'checks': {'dvr': 0, 'counters': 0, 'smoke_on': true, 'night_watch': false, 'open': '', 'close': '',
                 'queue_people': 4, 'queue_ready': false},
    };
    await _pump(tester, _Repo(boss));
    expect(find.text('Understood?'), findsOneWidget, reason: 'one question for the page');
    await tester.tap(find.byKey(const Key('askodoxTeachAway-camera-jobs')));
    await tester.pumpAndSettle();
    for (final gone in ['Each camera is like a helper', 'If nobody takes a DVR', 'Half an hour after closing', 'Coming (not built yet)',
      'Camera eyes on a phone already', 'when a camera sees smoke', 'Only with two or more counter', 'One photo with the cart', 'Type the item',
      'Understood?']) {
      expect(find.textContaining(gone), findsNothing, reason: gone);
    }
    expect(find.byKey(const Key('askodoxJobsNeeds')), findsNothing, reason: 'no empty card is left');
    for (final stays in ["no one's name", 'These need a DVR / IP camera', 'This is not a fire alarm', 'Faces are blurred', 'It never stops anyone',
      'leave this off', 'never recognises a face']) {
      expect(find.textContaining(stays), findsOneWidget, reason: stays);
    }
  });

  testWidgets('without the team card the item search asks', (tester) async {
    await _pump(tester, _Repo(_boss(on: true)));
    expect(find.descendant(of: find.byKey(const Key('askodoxJobsWhere')), matching: find.text('Understood?')), findsOneWidget);
    expect(find.text('Understood?'), findsOneWidget);
  });

  testWidgets('slice 4: a phone-only shop is told plainly that these checks need a DVR', (tester) async {
    final boss = {
      ..._boss(on: true),
      'checks': {'dvr': 0, 'counters': 0, 'smoke_on': true, 'night_watch': false, 'open': '', 'close': '',
                 'queue_people': 4, 'queue_ready': false},
    };
    await _pump(tester, _Repo(boss));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('These need a DVR / IP camera'), findsOneWidget);
    expect(find.byKey(const Key('askodoxChecksQueueMore')), findsNothing);
  });

  testWidgets('slice 5: anyone asks where an item is; the boss sees expiry and slow goods', (tester) async {
    final boss = {
      ..._boss(on: true),
      'team': {
        'day': '2026-12-18',
        'rows': [
          {'key': 'goods_age', 'te': 'ఎక్స్‌పైరీ', 'en': 'Expiry and slow goods', 'ready': true, 'route': 'stock-report',
           'dates': true, 'expired': 1, 'soon': 2, 'soon_days': 7, 'slow': 3, 'slow_days': 14},
        ],
        'questions': <Object>[],
        'stopped': false,
      },
    };
    final repo = await _pump(tester, _Repo(boss));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Expired 1 · expiring within 7 days 2'), findsOneWidget);
    expect(find.textContaining('not sold once in 14 days: 3'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxJobsWhereBox')), 'sunflower oil');
    await tester.tap(find.byKey(const Key('askodoxJobsWhereAsk')));
    await tester.pumpAndSettle();
    expect(find.textContaining("rack 'Oil': half"), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxJobsWhereBox')), 'soap');
    await tester.tap(find.byKey(const Key('askodoxJobsWhereAsk')));
    await tester.pumpAndSettle();
    expect(find.text('No item or rack by this name.'), findsOneWidget);
    expect(repo.calls, ['where sunflower oil', 'where soap']);
  });

  testWidgets('slice 5: the guard sends a blurred cart + bill photo and only answers fine / different', (tester) async {
    final guard = {
      'role': 'attendant', 'boss': false, 'on': true, 'my_jobs': ['security'], 'jobs': _jobs, 'items': <Object>[],
      'not_yet': <Object>[], 'gate_ok': true, 'totals': {'made': 0, 'camera': 0, 'hand': 0, 'time': 0, 'open': 0},
    };
    final repo = _Repo(guard);
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(repo),
      askodoxGatePhotoProvider.overrideWithValue(() async => [1, 2, 3]),
    ], child: const MaterialApp(home: AskodoxCameraJobsScreen(businessId: 'b1'))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('It never stops anyone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxJobsGatePhoto')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxJobsGateResult-different')), findsOneWidget);
    expect(find.textContaining('thief'), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxJobsGateFine')));
    await tester.pumpAndSettle();
    expect(find.text('Noted.'), findsOneWidget);
    expect(repo.calls, ['gate 4', 'gate-answer tk1 fine']);
  });

  testWidgets('slice 5: no gate card for people without the security job', (tester) async {
    final cashier = {
      'role': 'cashier', 'boss': false, 'on': true, 'my_jobs': ['bill'], 'jobs': _jobs, 'items': <Object>[],
      'not_yet': <Object>[], 'gate_ok': false, 'totals': {'made': 0, 'camera': 0, 'hand': 0, 'time': 0, 'open': 0},
    };
    await _pump(tester, _Repo(cashier));
    expect(find.byKey(const Key('askodoxJobsGate')), findsNothing);
    expect(find.byKey(const Key('askodoxJobsWhere')), findsOneWidget);
  });

  testWidgets('slice 6: an owner of many shops opens all shops, the one needing help first', (tester) async {
    final repo = await _pump(tester, _Repo({..._boss(on: true), 'chain_ok': true}));
    await tester.tap(find.byKey(const Key('askodoxJobsChain')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Shop to look at now: Mart B'), findsOneWidget);
    expect(find.text('My shops'), findsOneWidget);
    expect(find.text('Shops I watch'), findsNothing);
    expect(find.textContaining('avg 12 min'), findsOneWidget);
    expect(repo.calls, ['chain']);
  });

  testWidgets('slice 6: no all-shops button with one shop', (tester) async {
    await _pump(tester, _Repo(_boss(on: true)));
    expect(find.byKey(const Key('askodoxJobsChain')), findsNothing);
  });
}
