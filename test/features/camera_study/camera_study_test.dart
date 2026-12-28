import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/camera_study/camera_study_screen.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The proposed setup has all its answers: OK, a change of his own, not now (owner 2026-12-29).
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo() : super(const _NoApi(), authToken: 't');
  final applied = <Map<String, String>>[];
  int decided = 0;

  @override
  Future<AskodoxJson> cameraStudies(String id) async => {
        'studies': [
          {
            'id': 's1',
            'status': 'proposed',
            'proposal': {
              'summary': 'A tea shop with four tables',
              'parts': [
                {'key': 'tables', 'title': 'Tables', 'why': 'four were seen', 'items': <Object>[], 'route': '/pos/b1/tables'}
              ],
              'questions': ['How many staff?'],
            },
          }
        ],
      };

  @override
  Future<AskodoxJson> cameraStudyApply(String id, String sid, Map<String, String> answers) async {
    applied.add(answers);
    return {'status': 'applied'};
  }

  @override
  Future<AskodoxJson> cameraStudyDecide(String id, String sid, bool yes) async {
    decided++;
    return {'status': 'declined'};
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxTeachBook.instance.reset();
  });

  Future<_Repo> open(WidgetTester tester, {String at = '/'}) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _Repo();
    final router = GoRouter(initialLocation: at, routes: [
      GoRoute(path: '/', builder: (c, s) => TextButton(onPressed: () => c.push('/study'), child: const Text('go'))),
      GoRoute(path: '/study', builder: (c, s) => const AskodoxCameraStudyScreen(businessId: 'b1')),
      GoRoute(path: '/pos/b1', builder: (c, s) => const Text('the shop')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)], child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    if (at == '/') {
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
    return repo;
  }

  testWidgets('his change is written in a box and goes with his OK', (tester) async {
    final repo = await open(tester);
    for (final w in ['OK, set it up like this', 'I want a change', 'Not now']) {
      expect(find.text(w), findsOneWidget);
    }
    expect(find.byKey(const Key('askodoxCameraStudyChange')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('askodoxCameraStudyAnswer-0')), '3');
    await tester.tap(find.byKey(const Key('askodoxCameraStudyEdit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxCameraStudyChange')), 'six tables, not four');
    await tester.tap(find.byKey(const Key('askodoxCameraStudyYes')));
    await tester.pumpAndSettle();
    expect(repo.applied, [
      {'0': '3', 'edit': 'six tables, not four'}
    ]);
    expect(find.byKey(const Key('askodoxCameraStudyDone')), findsOneWidget);
    expect(find.text('six tables, not four'), findsOneWidget, reason: 'it stands there while he opens each part');
  });

  testWidgets('not now leaves the page, nothing is saved or refused', (tester) async {
    final repo = await open(tester);
    await tester.tap(find.byKey(const Key('askodoxCameraStudyNo')));
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxCameraStudyScreen), findsNothing);
    expect((repo.applied.length, repo.decided), (0, 0));
  });

  testWidgets('not now on a page opened from a message goes to the shop', (tester) async {
    await open(tester, at: '/study');
    await tester.tap(find.byKey(const Key('askodoxCameraStudyNo')));
    await tester.pumpAndSettle();
    expect(find.text('the shop'), findsOneWidget);
  });

  testWidgets('how it works can be taken away; what happens to the video stays', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('askodoxTeachAway-camera-study')));
    await tester.pumpAndSettle();
    expect(find.textContaining('watches how your shop works'), findsNothing);
    expect(find.textContaining('Videos are deleted right after reading'), findsOneWidget);
  });
}
