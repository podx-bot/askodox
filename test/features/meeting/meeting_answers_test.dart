import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/features/guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/meeting/agents_meeting_screen.dart';
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Pos implements AskodoxPosRepository {
  @override
  Future<AskodoxJson> myMeeting() async => {
        'agents': [
          {
            'id': 'my_bills',
            'name_te': 'బిల్లులు',
            'name_en': 'Bills',
            'report_te': '2 బిల్లులు ఉన్నాయి.',
            'report_en': '2 bills wait.',
            'ask_te': 'ఈ రోజు కడతారా?',
            'ask_en': 'Pay them today?',
            'yes_route': '/me/bills',
          }
        ],
      };

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

/// Owner rule 2026-12-20: every choice ends in అవును / సరిచెయ్యి / కాదు, and సరిచెయ్యి is a real edit.
void main() {
  testWidgets('the meeting asks yes / change / no; change puts the words in the chat box and sends nothing', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final box = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(_Pos()),
      askodoxMyShopsProvider.overrideWith((ref) async => const []),
      askodoxAnswerSpeakerProvider.overrideWithValue((text, lang) async {}),
    ]);
    addTearDown(box.dispose);
    final router = GoRouter(initialLocation: '/meeting', routes: [
      GoRoute(path: '/', builder: (_, __) => const Text('home')),
      GoRoute(path: '/meeting', builder: (_, __) => const AskodoxAgentsMeetingScreen()),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    for (final word in ['Yes', 'Change', 'No']) {
      expect(find.text(word), findsOneWidget, reason: word);
    }
    await tester.tap(find.byKey(const Key('askodoxMeetingEdit-my_bills')));
    await tester.pumpAndSettle();
    expect(find.text('home'), findsOneWidget);
    final request = box.read(askodoxChatRequestProvider)!;
    expect((request.edit, request.prompt), (true, 'Pay them today?'));
  });
}
