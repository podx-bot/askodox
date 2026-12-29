import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/camera_eyes/eyes_store.dart';
import 'package:podx/features/camera_eyes/eyes_sync.dart';
import 'package:podx/features/camera_trial/camera_trial_logic.dart';
import 'package:podx/features/camera_trial/camera_trial_screen.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Camera trial (boards 32-37). Made-up shop data only.
class _Repo extends AskodoxPosRepository {
  _Repo(this.view, {this.report = const {}}) : super(const _NoApi(), authToken: 't');
  AskodoxJson view;
  AskodoxJson report;
  final calls = <String>[];

  @override
  Future<AskodoxJson> cameraTrial(String id) async => view;
  @override
  Future<AskodoxJson> cameraTrialReport(String id) async => report;
  @override
  Future<AskodoxJson> cameraTrialConsent(String id, String version, {bool pictures = false}) async {
    calls.add('consent $version${pictures ? ' pictures' : ''}');
    view = {...view, 'state': 'watching'};
    return view;
  }

  @override
  Future<AskodoxJson> cameraTrialMomentPicture(String id, int momentId) async {
    calls.add('picture $momentId');
    return {'id': momentId, 'mime': 'image/jpeg', 'data': ''};
  }

  @override
  Future<AskodoxJson> cameraTrialNotNow(String id) async {
    calls.add('not_now');
    return view;
  }

  @override
  Future<AskodoxJson> cameraTrialAnswer(String id, String answer, {int plan = 0}) async {
    calls.add('answer $answer $plan');
    view = {...view, 'state': answer == 'yes' ? 'yes' : 'no'};
    return {...view, 'forget_eyes': answer != 'yes'};
  }
}

class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const _kit = {'kind': 'kirana', 'cams_min': 2, 'cams_max': 4, 'days': 2, 'setup_days': 1, 'focus_te': 'కౌంటర్', 'focus_en': 'the counter'};
const _plans = [
  {'n': 1, 'key': 'now', 'cameras': 1, 'buy': 0, 'setup_days': 1},
  {'n': 2, 'key': 'enough', 'cameras': 2, 'buy': 1, 'setup_days': 1},
];

AskodoxJson _view(String state, {bool privateRooms = false}) => {
      'state': state,
      'role': 'owner',
      'kit': _kit,
      'consent_version': 'v1',
      'private_rooms': privateRooms,
      'joined': {'dvr': 0, 'eyes': true},
      'estimate': _plans,
      'days': 2,
      'day_n': 1,
      'started_at': '2026-12-18T04:00:00+00:00',
    };

Future<_Repo> _pump(WidgetTester tester, _Repo repo) async {
  tester.view.physicalSize = const Size(360, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(home: AskodoxCameraTrialScreen(businessId: 'b1'))));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxEyesBookStore.forget();
  });

  group('logic', () {
    test('hours join the server numbers with the phone camera hours', () {
      final server = {
        'day': '2026-12-18',
        'bills': [for (var h = 0; h < 24; h++) h == 10 ? 3 : 0],
        'people': [for (var h = 0; h < 24; h++) h == 10 ? 5 : 0],
      };
      final eyes = {
        'hours': {
          'door_in': [for (var h = 0; h < 24; h++) h == 11 ? 7 : 0],
          'visits': [for (var h = 0; h < 24; h++) 0],
          'peak': [for (var h = 0; h < 24; h++) h == 10 ? 6 : 0],
        }
      };
      final rows = askodoxTrialHours(server, eyes);
      expect(rows.map((r) => r.hour), [10, 11]);
      expect(rows.first.seen, 6, reason: 'most at once from any camera');
      expect(rows.first.bills, 3);
      expect(rows.last.seen, 7, reason: 'door ins when nobody was counted at once');
      expect(askodoxTrialHours(server, null).single.seen, 5);
      expect(askodoxTrialHourLabel(10), '10-11');
    });

    test('money is never made up', () {
      expect(askodoxTrialMoney({'buy': 0}, te: false), 'Monthly fee: not decided yet');
      expect(askodoxTrialMoney({'buy': 2}, te: false), contains('your CCTV person'));
      expect(askodoxTrialMoney({'buy': 2, 'monthly': 500, 'one_time': [3000, 5000]}, te: false),
          '₹500 a month · To buy about ₹3000 - ₹5000');
      expect(askodoxTrialMoney({'buy': 0}, te: true), contains('ఇంకా నిర్ణయించలేదు'));
    });

    test('setup steps open only pages that exist', () {
      expect(askodoxTrialStepRoute('b1', 'camera-eyes'), '/pos/b1/camera-eyes');
      expect(askodoxTrialStepRoute('b1', 'cameras'), '/pos/b1/cameras');
      expect(askodoxTrialStepRoute('b1', 'staff'), '/pos/b1/staff');
      expect(askodoxTrialStepRoute('b1', ''), isNull);
    });
  });

  testWidgets('first visit: rules, estimate, then the yes sends the consent version', (tester) async {
    final repo = await _pump(tester, _Repo(_view('none', privateRooms: true)));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('askodoxTrialConsent')), findsOneWidget);
    expect(find.textContaining('No face is ever recognised'), findsOneWidget);
    expect(find.textContaining('changing room'), findsOneWidget);
    expect(find.textContaining('Monthly fee: not decided yet'), findsWidgets);
    expect(find.byKey(const ValueKey('askodoxTrialYes-1')), findsNothing, reason: 'no picking before the report');
    await tester.tap(find.byKey(const Key('askodoxTrialConsentYes')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['consent v1 pictures'], reason: 'this card names the pictures');
    expect(find.byKey(const Key('askodoxTrialWatching')), findsOneWidget);
  });

  testWidgets('pictures: each with its camera, count and time; none says why', (tester) async {
    final report = {
      ..._view('report'),
      'final': false,
      'numbers': const [],
      'findings': const [],
      'moments_max': 8,
      'moments_none': '',
      'moments_delete_on': '2027-01-20T04:00:00+00:00',
      'moments': [
        {'id': 7, 'cam_no': 1, 'camera': 'Door', 'reason': 'peak', 'te': 'ఎక్కువ', 'en': 'the most people',
         'day': '2026-12-18', 'people': 6, 'rack': '', 'at': '2026-12-18T13:30:00+00:00'},
      ],
    };
    final repo = await _pump(tester, _Repo(_view('report'), report: report));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('askodoxTrialMoments')), findsOneWidget);
    expect(find.text('Pictures (1 of 8)'), findsOneWidget);
    expect(find.textContaining('Door · 6 people at once'), findsOneWidget);
    expect(find.textContaining('7:00 PM'), findsOneWidget, reason: 'IST time');
    expect(find.textContaining('20/1'), findsOneWidget, reason: 'delete date shown');
    expect(repo.calls, ['picture 7']);
  });

  testWidgets('no pictures: the reason is said', (tester) async {
    final empty = {
      ..._view('report'),
      'final': false,
      'numbers': const [],
      'findings': const [],
      'moments_max': 8,
      'moments_none': 'phone_only',
      'moments': const [],
    };
    await _pump(tester, _Repo(_view('report'), report: empty));
    expect(find.text('Pictures (0 of 8)'), findsOneWidget);
    expect(find.textContaining('numbers only'), findsOneWidget);
  });

  testWidgets('report: graphs per day, a plan yes, and no asks first and clears the phone', (tester) async {
    await askodoxEyesWrite(askodoxEyesKeyPrefs, 'b1', {'key': ''});
    final report = {
      ..._view('report'),
      'final': true,
      'numbers': [
        {
          'day': '2026-12-18',
          'bills': [for (var h = 0; h < 24; h++) h == 10 ? 2 : 0],
          'people': [for (var h = 0; h < 24; h++) h == 10 ? 6 : 0],
        }
      ],
      'findings': [
        {'te': 'కనిపించింది', 'en': 'Between 10:00 and 11:00 up to 6 people were seen at once and 2 bills were made.'}
      ],
    };
    final repo = await _pump(tester, _Repo(_view('report'), report: report));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('askodoxTrialDay-2026-12-18')), findsOneWidget);
    expect(find.text('10-11'), findsOneWidget);
    expect(find.textContaining('up to 6 people'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTrialNo')));
    await tester.pumpAndSettle();
    expect(repo.calls, isEmpty, reason: 'no asks first');
    expect(find.text('End and delete'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTrialSure')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['answer no 0']);
    expect((await askodoxEyesRead(askodoxEyesKeyPrefs, 'b1')).isEmpty, isTrue);
    expect(find.byKey(const Key('askodoxTrialEnded')), findsOneWidget);
  });

  testWidgets('a plan yes goes straight with its number', (tester) async {
    final report = {..._view('report'), 'final': true, 'numbers': const [], 'findings': const []};
    final repo = await _pump(tester, _Repo(_view('report'), report: report));
    await tester.tap(find.byKey(const ValueKey('askodoxTrialYes-2')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['answer yes 2']);
  });
}
