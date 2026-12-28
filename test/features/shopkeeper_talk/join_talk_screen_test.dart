import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/shopkeeper_talk/demo_talk_screen.dart';
import 'package:podx/features/shopkeeper_talk/join_talk_screen.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A business joins by a talk (owner 2026-12-25): nothing fixed but the last paper; after the yes the owner walks into his own place.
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

class _Photos implements AskodoxMediaPicker {
  @override
  Future<List<ChatAttachment>> pick(String source) async => [
        ChatAttachment(
            name: 'board.png', bytes: base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='))
      ];
}

Map<String, Object?> _paper(String state) => {
      'state': state, 'name': 'Sri Sai Hospital', 'kind': 'Hospital', 'place': 'Main road, Vuyyuru', 'hours': '', 'customer_called': 'patient',
      'people': [
        {'name': 'Dr. Ramesh', 'what': 'Bone doctor', 'days': '', 'hours': 'Morning 9 - 1', 'minutes': 10, 'fee': 300, 'room': '2', 'note': ''}
      ],
      'things': [
        {'name': 'Blood test', 'price': 0, 'unit': '', 'note': ''}
      ],
      'facts': [
        {'label': 'Emergency', 'value': '24 hours'}
      ],
      'answers': <Object?>[], 'wishes': ['Lab reports on the phone'], 'open': ['Opening hours'], 'delivery_fee': -1,
    };

Map<String, Object?> _answer(String reply, {String? paper, bool go = false}) =>
    {'talk_id': 'j1', 'reply': reply, 'paper': paper == null ? null : _paper(paper), 'file': _paper(paper ?? 'talk'), 'go': go};

void main() {
  Future<_Askodox> pump(WidgetTester tester, List<Object> answers) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    final api = _Askodox()..answers.addAll(answers);
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 'tok')),
        askodoxMediaPickerProvider.overrideWithValue(_Photos()),
      ],
      child: const MaterialApp(home: AskodoxDemoTalkScreen(join: true)),
    ));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> say(WidgetTester tester, String words) async {
    await tester.enterText(find.byKey(const Key('askodoxJoinBox')), words);
    await tester.tap(find.byKey(const Key('askodoxJoinSend')));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('a hospital joins, says yes to the paper, and its owner goes in as a patient', (tester) async {
    final api = await pump(tester, [
      {'talk_id': 'j1', 'reply': 'Welcome to ASKODOX.', 'paper': null, 'file': const <String, Object?>{}, 'go': false},
      _answer('Glad. Which doctors sit there?'),
      _answer('Please have a look.', paper: 'open'),
      _answer('Wonderful.', paper: 'done'),
      {'talk_id': 's1', 'reply': 'Welcome to Sri Sai Hospital.', 'goods': const <Object?>[], 'shop': 'Sri Sai Hospital'},
    ]);
    expect(find.text('Welcome to ASKODOX.'), findsOneWidget);
    expect(find.byKey(const Key('askodoxJoinWritten')), findsNothing);
    await say(tester, 'I am from a hospital');
    expect(find.byKey(const Key('askodoxJoinPaper')), findsNothing); // a talk, no cards on the way
    await tap(tester, 'askodoxJoinWritten');
    expect(find.text('Written so far'), findsOneWidget);
    await tester.tapAt(const Offset(180, 10));
    await tester.pumpAndSettle();
    await say(tester, 'That is all');
    expect(find.text('Dr. Ramesh'), findsOneWidget);
    expect(find.text('₹300'), findsOneWidget);
    expect(find.text('price later'), findsOneWidget);
    expect(find.text('Lab reports on the phone'), findsOneWidget);
    await tap(tester, 'askodoxJoinYes');
    expect(api.sent.last.$2['yes'], true);
    expect(find.byKey(const Key('askodoxJoinYes')), findsNothing);
    expect(find.text('Registered (demo)'), findsOneWidget);
    await tap(tester, 'askodoxJoinGoIn');
    expect(api.sent.last.$1, '/api/me/shopkeeper-talk');
    expect(api.sent.last.$2['from_join'], 'j1');
    expect(find.text('Welcome to Sri Sai Hospital.'), findsOneWidget);
    await tap(tester, 'askodoxDemoJoin'); // the joining talk is still there
    expect(find.text('Registered (demo)'), findsOneWidget);
    expect(api.sent.length, 5);
  });

  testWidgets('"open it for me" by mouth opens it by itself', (tester) async {
    final api = await pump(tester, [
      _answer('Hello.'),
      _answer('It opens now.', go: true),
      {'talk_id': 's1', 'reply': 'Welcome.', 'goods': const <Object?>[], 'shop': 'Sri Sai Hospital'},
    ]);
    await say(tester, 'Let me see it');
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(api.sent.last.$2['from_join'], 'j1');
  });

  testWidgets('a photo of the board goes along; words that were not heard come back', (tester) async {
    final api = await pump(tester, [
      _answer('Hello.'),
      _answer('I wrote down four doctors.'),
      const ApiFailure(ApiFailureType.server, statusCode: 503),
    ]);
    await tap(tester, 'askodoxJoinPhoto');
    await tap(tester, 'askodoxJoinGallery');
    expect('${api.sent.last.$2['photo']}', isNotEmpty);
    expect(find.text('[a photo]'), findsOneWidget);
    await say(tester, 'Six beds');
    expect(find.byKey(const Key('askodoxJoinNote')), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Six beds'), findsOneWidget);
  });

  testWidgets('a real joining: the QR on the photo is read on the phone, the yes makes the shop, its owner goes in to try it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    final api = _Askodox()
      ..answers.addAll([
        _answer('Welcome!'),
        _answer('Is this all right?', paper: 'open'),
        {..._answer('Your shop is made. Try it once.', paper: 'done'), 'code': 'ASKODOX-ORDER:biz_1'},
      ]);
    await tester.binding.setSurfaceSize(const Size(360, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final went = <String>[];
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const AskodoxDemoTalkScreen(open: true)),
      GoRoute(
          path: '/shopkeeper-talk',
          builder: (_, state) {
            went.add(state.uri.queryParameters['code'] ?? '');
            return const SizedBox();
          }),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 'tok')),
        askodoxMediaPickerProvider.overrideWithValue(_Photos()),
        askodoxUpiQrProvider.overrideWithValue((_) async => 'upi://pay?pa=lakshmi@ybl'),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(api.sent.first.$2['real'], true);
    expect(find.byKey(const Key('askodoxDemoBuy')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxJoinPhoto')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxJoinCamera')));
    await tester.pumpAndSettle();
    expect(api.sent[1].$2['qr'], 'upi://pay?pa=lakshmi@ybl');
    await tester.ensureVisible(find.byKey(const Key('askodoxJoinYes')));
    await tester.tap(find.byKey(const Key('askodoxJoinYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxJoinOrders')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxJoinGoIn')));
    await tester.tap(find.byKey(const Key('askodoxJoinGoIn')));
    await tester.pumpAndSettle();
    expect(went, ['ASKODOX-ORDER:biz_1']);
  });
}
