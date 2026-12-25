import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/shopkeeper_talk/demo_talk_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One patient until well (owner 2026-12-25): the tester speaks as each person in turn; everybody has their own talk about the one case.
class _Askodox extends MockApiClient {
  final sent = <(String, Map<String, Object?>)>[];
  final answers = <Object>[];

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    sent.add((path, (body! as Map).cast<String, Object?>()));
    final next = answers.removeAt(0);
    if (next is ApiFailure) return ApiError<T>(next);
    return ApiSuccess<T>(next as T);
  }
}

Map<String, Object?> _paper(String state) => {
      'which': 'op', 'id': 'op0', 'title': 'OP slip', 'place': 'Sri Sai Hospital', 'state': state, 'note': 'The time is an estimate.',
      'rows': [
        {'left': 'Patient', 'right': 'Lakshmi, 58'},
        {'left': 'OP number', 'right': '7'},
      ],
    };

Map<String, Object?> _answer(String reply, {String side = 'patient', String? paper, Map<String, Object?>? guide, bool quiet = false, List<Object?> box = const []}) => {
      'talk_id': 'c1', 'reply': reply, 'side': side, 'quiet': quiet, 'paper': paper == null ? null : _paper(paper),
      'papers': [if (paper != null) _paper(paper)], 'guide': guide, 'box': box, 'stage': '', 'place': 'Sri Sai Hospital',
    };

void main() {
  Future<_Askodox> pump(WidgetTester tester, List<Object> answers) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    final api = _Askodox()..answers.addAll(answers);
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(overrides: [askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 'tok'))], child: const MaterialApp(home: AskodoxDemoTalkScreen(care: true))));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> say(WidgetTester tester, String words) async {
    await tester.enterText(find.byKey(const Key('askodoxCareBox')), words);
    await tap(tester, 'askodoxCareSend');
  }

  testWidgets('the slip waits for the yes, then time passes and the desk speaks', (tester) async {
    final api = await pump(tester, [
      _answer('Good evening, welcome.'),
      _answer('Look at the slip.', paper: 'open'),
      _answer('Number 7 is yours.', paper: 'done', guide: {'side': 'patient', 'time': true, 'words': 'Go on until the turn is near'}),
      _answer('Start now.', guide: {'side': 'desk', 'time': false, 'words': 'Speak as the OP desk'}),
      _answer('Lakshmi has come.', side: 'desk'),
    ]);
    expect(api.sent.single.$1, '/api/me/care-talk');
    expect(api.sent.single.$2['enter'], true);
    expect(find.text('Good evening, welcome.'), findsOneWidget);
    await say(tester, 'Knee pain, an OP number please');
    expect(find.byKey(const Key('askodoxCarePaper-op')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxCareYes')));
    await tap(tester, 'askodoxCareYes');
    expect(api.sent.last.$2['yes'], true);
    expect(find.byKey(const Key('askodoxCareYes')), findsNothing);
    await tap(tester, 'askodoxCareNext');
    expect(api.sent.last.$2['step'], true);
    await tap(tester, 'askodoxCareNext');
    expect(api.sent.last.$2['side'], 'desk');
    expect(find.text('Lakshmi has come.'), findsOneWidget);
    expect(find.text('Good evening, welcome.'), findsNothing); // the patient's own talk
    expect(tester.takeException(), isNull);
  });

  testWidgets('each person keeps their own talk, and nothing new says nothing', (tester) async {
    await pump(tester, [_answer('Welcome.'), _answer('No patient waits.', side: 'doctor'), _answer('', quiet: true)]);
    await tap(tester, 'askodoxCareSide-doctor');
    expect(find.text('No patient waits.'), findsOneWidget);
    await tap(tester, 'askodoxCareSide-patient');
    expect(find.text('Welcome.'), findsOneWidget);
    expect(find.text('No patient waits.'), findsNothing);
  });

  testWidgets('words that were not heard go back to the box', (tester) async {
    await pump(tester, [_answer('Welcome.'), const ApiFailure(ApiFailureType.server, statusCode: 503)]);
    await say(tester, 'My knee hurts');
    expect(find.byKey(const Key('askodoxCareNote')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('askodoxCareBox'))).controller!.text, 'My knee hurts');
  });

  Map<String, Object?> question(String draft, {bool urgent = false}) =>
      {'id': 'q1', 'who': 'Patient', 'about': 'Lakshmi, 58', 'taking': 'Paracetamol', 'words': 'It burns after the tablet', 'draft': draft, 'urgent': urgent, 'can_pass': !urgent};

  testWidgets('a question from home: one tap sends the answer that is ready', (tester) async {
    final api = await pump(tester, [
      _answer('Welcome.'),
      _answer('', side: 'doctor', quiet: true, box: [question('Take it after food.')]),
      _answer('All right, I tell them.', side: 'doctor'),
    ]);
    await tap(tester, 'askodoxCareSide-doctor');
    expect(api.sent.last.$2['box'], true);
    expect(find.text('It burns after the tablet'), findsOneWidget);
    expect(find.text('Take it after food.'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxDoctorBoxYes')));
    await tap(tester, 'askodoxDoctorBoxYes');
    expect(api.sent.last.$2['pick'], 'yes');
    expect(api.sent.last.$2['ask'], 'q1');
    expect(find.byKey(const Key('askodoxDoctorBox-q1')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('change puts the ready answer into the box, and his own words go to that question', (tester) async {
    final api = await pump(tester, [
      _answer('Welcome.'),
      _answer('', side: 'doctor', quiet: true, box: [question('Take it after food.')]),
      _answer('I tell them.', side: 'doctor'),
    ]);
    await tap(tester, 'askodoxCareSide-doctor');
    await tester.ensureVisible(find.byKey(const Key('askodoxDoctorBoxEdit')));
    await tap(tester, 'askodoxDoctorBoxEdit');
    expect(tester.widget<TextField>(find.byKey(const Key('askodoxCareBox'))).controller!.text, 'Take it after food.');
    await say(tester, 'Stop that tablet, come tomorrow');
    expect(api.sent.last.$2['ask'], 'q1');
    expect(api.sent.last.$2.containsKey('pick'), false);
    expect(api.sent.last.$2['text'], 'Stop that tablet, come tomorrow');
  });

  testWidgets('a ready answer that is being changed never lands in the box of the patient', (tester) async {
    final api = await pump(tester, [
      _answer('Welcome.'),
      _answer('', side: 'doctor', quiet: true, box: [question('Take it after food.')]),
      _answer('How are you?', side: 'patient'),
    ]);
    await tap(tester, 'askodoxCareSide-doctor');
    await tester.ensureVisible(find.byKey(const Key('askodoxDoctorBoxEdit')));
    await tap(tester, 'askodoxDoctorBoxEdit');
    await tap(tester, 'askodoxCareSide-patient');
    expect(tester.widget<TextField>(find.byKey(const Key('askodoxCareBox'))).controller!.text, '');
    expect(api.sent.last.$2['side'], 'patient');
  });

  testWidgets('no answer lies ready: he says it or the assistant does; an urgent one stays with him', (tester) async {
    final api = await pump(tester, [
      _answer('Welcome.'),
      _answer('', side: 'doctor', quiet: true, box: [question('')]),
      _answer('The assistant answers.', side: 'doctor', box: [question('', urgent: true)]),
    ]);
    await tap(tester, 'askodoxCareSide-doctor');
    expect(find.byKey(const Key('askodoxDoctorBoxYes')), findsNothing);
    expect(find.byKey(const Key('askodoxDoctorBoxSay')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxDoctorBoxPass')));
    await tap(tester, 'askodoxDoctorBoxPass');
    expect(api.sent.last.$2['pick'], 'pass');
    expect(find.text('Urgent'), findsOneWidget);
    expect(find.byKey(const Key('askodoxDoctorBoxPass')), findsNothing);
  });
}
