import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/buddy/brownie_face.dart';
import 'package:podx/features/buddy/buddy_corner.dart';
import 'package:podx/features/buddy/buddy_logic.dart';
import 'package:podx/features/buddy/buddy_screen.dart';
import 'package:podx/features/buddy/buddy_store.dart';
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// No voice engine: every call fails, so only the written words show (never a second voice).
class _NoServer implements ApiClient {
  final paths = <String>[];
  Future<ApiResult<T>> _fail<T>(String path) async {
    paths.add(path);
    return ApiError<T>(const ApiFailure(ApiFailureType.server, statusCode: 503));
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _fail<T>(path);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _fail<T>(path);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _fail<T>(path);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _fail<T>(path);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _fail<T>(path);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _fail<Uri>(path);
}

/// Answers (or today's answers are over), and can say the words back.
class _Talks extends _NoServer {
  _Talks(this.answers);
  final bool answers;

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    paths.add(path);
    final voice = {'audio_b64': base64Encode([1, 2, 3]), 'levels': [0.5], 'level_ms': 60};
    if (path == '/api/buddy/voice') return ApiSuccess<T>(Map<String, Object?>.from(voice) as T);
    if (path == '/api/buddy/answer' && answers) {
      return ApiSuccess<T>(<String, Object?>{...voice, 'text': 'Only if it is chicken!', 'serious': false, 'act': 'shake'} as T);
    }
    return ApiError<T>(const ApiFailure(ApiFailureType.server, statusCode: 429));
  }
}

Future<_NoServer> _pump(WidgetTester tester, Widget child, {Map<String, Object> prefs = const {}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  AskodoxBuddyPictures.instance.fetch = (_) async => null;
  final calls = <String>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async {
    calls.add(call.method);
    return null;
  });
  final server = _NoServer();
  await tester.binding.setSurfaceSize(const Size(360, 720));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxSignedApiProvider.overrideWithValue(SignedApiClient(server, 'tok')),
      askodoxMyShopsProvider.overrideWith((ref) async => const []),
    ],
    child: MaterialApp(home: child),
  ));
  await tester.pumpAndSettle();
  return server;
}

void main() {
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), null));

  testWidgets('pick a friend with yes, then it greets in words', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen());
    expect(find.text('Pick your friend'), findsOneWidget);
    for (final animal in askodoxBuddyAnimals) {
      expect(find.byKey(Key('askodoxBuddyPick-$animal')), findsOneWidget);
    }
    // Brownie is a friend like the others: no play mark, no separate video button.
    expect(find.byType(AskodoxBrownieFace), findsOneWidget);
    expect(find.text('Brownie'), findsOneWidget);
    expect(find.byKey(const Key('askodoxPetVideosOwn')), findsOneWidget); // the own pet's videos start here
    await tester.tap(find.byKey(const Key('askodoxBuddyPick-calf')));
    await tester.pumpAndSettle();
    expect(find.text('Make the Calf your friend?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBuddyYes')));
    await tester.pumpAndSettle();
    expect(find.text('Golu'), findsOneWidget);
    expect(find.text(askodoxBuddyLine('hello', 'en')), findsOneWidget);
    for (final key in ['askodoxBuddyTalk', 'askodoxBuddyFeed', 'askodoxBuddyTickle', 'askodoxBuddyVideo']) {
      expect(find.byKey(Key(key)), findsOneWidget);
    }
    final saved = jsonDecode((await SharedPreferences.getInstance()).getString(askodoxBuddyPrefsKey)!) as Map;
    expect(saved['animal'], 'calf');
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('no on the pick card keeps the picker', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen());
    await tester.tap(find.byKey(const Key('askodoxBuddyPick-chick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBuddyNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBuddyAsk')), findsNothing);
    expect(find.text('Pick your friend'), findsOneWidget);
  });

  testWidgets('feed shows 3 foods; a food says yum and fills the tummy', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen(),
        prefs: {askodoxBuddyPrefsKey: jsonEncode({'animal': 'elephant', 'belly': 40})});
    await tester.tap(find.byKey(const Key('askodoxBuddyFeed')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sugarcane'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBuddyFood-0')));
    await tester.pumpAndSettle();
    expect(find.text(askodoxBuddyLine('yum', 'en')), findsOneWidget);
    final saved = jsonDecode((await SharedPreferences.getInstance()).getString(askodoxBuddyPrefsKey)!) as Map;
    expect(saved['belly'], 65);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('tickle laughs; video asks first; leaving kids mode asks a grown-up', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen(),
        prefs: {askodoxBuddyPrefsKey: jsonEncode({'animal': 'chick', 'mode': 'kids'})});
    await tester.tap(find.byKey(const Key('askodoxBuddyTickle')));
    await tester.pumpAndSettle();
    expect(find.text(askodoxBuddyLine('giggle1', 'en')), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const Key('askodoxBuddyVideo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBuddyAsk')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBuddyNo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBuddyMode-fun')));
    await tester.pumpAndSettle();
    expect(find.text('Leaving Kids mode: is a grown-up choosing this?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBuddyNo')));
    await tester.pumpAndSettle();
    final saved = jsonDecode((await SharedPreferences.getInstance()).getString(askodoxBuddyPrefsKey)!) as Map;
    expect(saved['mode'], 'kids');
  });

  testWidgets('the corner invites before a pick', (tester) async {
    await _pump(tester, const Scaffold(body: Center(child: AskodoxBuddyCorner(lang: 'en'))));
    expect(find.byKey(const Key('askodoxBuddyCorner')), findsOneWidget);
  });

  testWidgets('"no thanks" hides the corner', (tester) async {
    await _pump(tester, const Scaffold(body: Center(child: AskodoxBuddyCorner(lang: 'en'))),
        prefs: {askodoxBuddyPrefsKey: jsonEncode({'picker_off': true})});
    expect(find.byKey(const Key('askodoxBuddyCorner')), findsNothing);
  });

  testWidgets('a small phone fits the page', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen(),
        prefs: {askodoxBuddyPrefsKey: jsonEncode({'animal': 'puppy'})});
    await tester.binding.setSurfaceSize(const Size(320, 560));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Brownie is picked like the others, eats and says yum', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen());
    await tester.ensureVisible(find.byKey(const Key('askodoxBuddyPick-puppy')));
    await tester.tap(find.byKey(const Key('askodoxBuddyPick-puppy')));
    await tester.pumpAndSettle();
    expect(find.text('Make the Brownie your friend?'), findsNothing);
    expect(find.text('Make Brownie your friend?'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxBuddyYes')));
    await tester.tap(find.byKey(const Key('askodoxBuddyYes')));
    await tester.pumpAndSettle();
    expect(find.byType(AskodoxBrownieFace), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byKey(const Key('askodoxBuddyFeed')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxBuddyFood-3'))); // chicken; its video does not come with no net
    final yum = find.text(askodoxBuddyLine('yum', 'en'));
    for (var i = 0; i < 40 && yum.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25))); // real file steps
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(yum, findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('the answer comes at once, without saying the words back; only when none came are they said back', (tester) async {
    for (final answers in [true, false]) {
      await _pump(tester, const SizedBox(), prefs: {askodoxBuddyPrefsKey: jsonEncode({'animal': 'puppy'})});
      var loud = 100; // a quiet room first, then words
      final rec = File('${Directory.systemTemp.createTempSync('buddy').path}/rec.m4a')..writeAsBytesSync([1, 2, 3]);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (call) async => switch (call.method) {
                'startVoiceRecording' => true,
                'voiceRecordingLevel' => loud,
                'stopVoiceRecording' => rec.path,
                _ => null,
              });
      final server = _Talks(answers);
      await tester.pumpWidget(ProviderScope(
        key: ValueKey(answers),
        overrides: [
          askodoxSignedApiProvider.overrideWithValue(SignedApiClient(server, 'tok')),
          askodoxMyShopsProvider.overrideWith((ref) async => const []),
        ],
        child: const MaterialApp(home: AskodoxBuddyScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.tap(find.byKey(const Key('askodoxBuddyTalk')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400))); // the ear's own clock
      loud = 9000;
      await tester.pump(const Duration(milliseconds: 150));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.tap(find.byKey(const Key('askodoxBuddyTalk')));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10))); // the recording's file
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(server.paths, contains('/api/buddy/answer'));
      expect(server.paths.contains('/api/buddy/voice'), !answers);
      expect(find.text('Only if it is chicken!'), answers ? findsOneWidget : findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(seconds: 3));
    }
  });

  testWidgets('no separate video button on her page; the tap never waits for what she is doing', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen(),
        prefs: {askodoxBuddyPrefsKey: jsonEncode({'animal': 'puppy'})});
    expect(find.textContaining('Walk, party'), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxBuddyFeed')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxBuddyFood-0')), findsOneWidget);
    await tester.pump(const Duration(seconds: 16));
  });

  test('left alone: asleep at night, asking for food when hungry, else happy', () {
    expect(askodoxBrownieMood(23, 90, 0), 'sleep');
    expect(askodoxBrownieMood(3, 10, 1), 'sleep');
    expect(askodoxBrownieMood(12, 20, 0), 'hungry');
    expect([askodoxBrownieMood(12, 90, 0), askodoxBrownieMood(12, 90, 1)], ['tail', 'joy']);
  });

  // --- songs, dancing, a mouth that matches (owner 2026-12-18) -----------------------------------------------

  test('the mouth opens at once with the voice and closes one step at a time', () {
    expect([for (final level in [0.0, 0.2, 0.4, 0.6, 1.0]) askodoxBrownieMouth(level, 0)], [0, 1, 2, 3, 4]);
    expect(askodoxBrownieMouth(0, 4), 3);
    expect(askodoxBrownieMouth(0, 1), 0);
  });

  test('she dances while there is sound, stands still when it stops, and a long quiet ends it', () {
    final music = AskodoxBrownieMusic();
    expect(music.hear(200, const Duration(milliseconds: 100)), isFalse); // only the room
    expect(music.hear(9000, const Duration(seconds: 1)), isTrue);
    expect(music.hear(200, const Duration(milliseconds: 1500)), isTrue); // between two claps
    expect(music.hear(200, const Duration(seconds: 3)), isFalse);
    expect(music.hear(9000, const Duration(seconds: 5)), isTrue);
    expect(music.hear(200, const Duration(seconds: 17)), isNull);
    expect(AskodoxBrownieMusic().hear(9000, const Duration(seconds: 60)), isNull);
  });

  test('a clip made again is asked first, the old one after it', () {
    expect(askodoxBrownieFiles('chicken'), ['pet-brownie-chicken-v2.mp4', 'pet-brownie-chicken-v1.mp4']);
    expect(askodoxBrownieFiles('sing'), ['pet-brownie-sing-v1.mp4']);
  });

  testWidgets('a touch on the head is a stroke, lower down a tickle; she tells what to ask', (tester) async {
    await _pump(tester, const AskodoxBuddyScreen(),
        prefs: {askodoxBuddyPrefsKey: jsonEncode({'animal': 'puppy'})});
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBrownieHints')), findsOneWidget);
    final stage = tester.getRect(find.byKey(const Key('askodoxBuddyStage')));
    await tester.tapAt(stage.topCenter + const Offset(0, 20));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text(askodoxBuddyLine('pat', 'en')), findsOneWidget);
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    await tester.tapAt(stage.bottomCenter - const Offset(0, 20));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text(askodoxBuddyLine('giggle1', 'en')), findsOneWidget);
    await tester.pump(const Duration(seconds: 16));
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('her talking face shows the mouth that fits the loudness', (tester) async {
    final dot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
    Widget at(double level) => MaterialApp(
        home: SizedBox(width: 200, height: 200, child: AskodoxBrownieTalking(pictures: List.filled(6, dot), level: level)));
    await tester.pumpWidget(at(0));
    expect(find.byKey(const Key('askodoxBrownieMouth-0')), findsOneWidget);
    await tester.pumpWidget(at(0.9));
    expect(find.byKey(const Key('askodoxBrownieMouth-4')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
