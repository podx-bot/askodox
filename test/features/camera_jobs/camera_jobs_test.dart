import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/camera_jobs/camera_jobs_screen.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/domain/pos_staff_tools.dart';
import 'package:podx/features/pos/domain/shop_page_names.dart';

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
    expect(find.textContaining('to the manager'), findsOneWidget);
    expect(find.textContaining('never recognises a face'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxJobsChip-m2-bill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxJobsYes')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['assign yes m1=bill,m2=bill+goods_in']);
    expect(find.byKey(const Key('askodoxJobsStop')), findsOneWidget);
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
    expect(find.byKey(const Key('askodoxJobsNightYes')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxJobsNightYes')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['night stop', 'night yes']);
  });
}
