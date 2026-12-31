import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/guide/in_app_guide.dart' show askodoxAnswerSpeakerProvider;
import 'package:podx/features/shopkeeper_talk/cloth_view.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends MockApiClient {
  final sent = <(String, Map<String, Object?>)>[];
  final answers = <Map<String, Object?>>[];

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    sent.add((path, (body! as Map).cast<String, Object?>()));
    return ApiSuccess<T>(answers.removeAt(0) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess<T>({'name': 'Wine saree', 'voice': 'See how it shines.'} as T);
}

class _Photos implements AskodoxMediaPicker {
  @override
  Future<List<ChatAttachment>> pick(String source) async => [ChatAttachment(name: 'saree.png', bytes: Uint8List.fromList([1, 2, 3]))];
}

void main() {
  late List<String> said;
  void Function(String, String)? page;

  Future<_Api> pump(WidgetTester tester, Widget screen) async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
    said = [];
    final api = _Api();
    await tester.binding.setSurfaceSize(const Size(360, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(overrides: [
      askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 'tok')),
      askodoxMediaPickerProvider.overrideWithValue(_Photos()),
      askodoxAnswerSpeakerProvider.overrideWithValue((text, _) async => said.add(text)),
      askodoxClothCanvasProvider.overrideWithValue((view, {required shot, required onEvent}) {
        page = onEvent;
        return Text('turning $view');
      }),
    ], child: MaterialApp(home: screen)));
    await tester.pumpAndSettle();
    return api;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('one photo, the voice heard and wanted, the price: it stands in the demo shop', (tester) async {
    final api = await pump(tester, const AskodoxClothMakeScreen());
    api.answers.addAll([
      {'id': '', 'problem': 'no_cloth'},
      {'id': 'v1', 'problem': '', 'name': 'Wine saree', 'voice': 'See the gold leaves.', 'clear': false},
      {'ok': true},
    ]);
    await tap(tester, 'askodoxClothCamera');
    expect(find.byKey(const Key('askodoxClothNote')), findsOneWidget);
    await tap(tester, 'askodoxClothGallery');
    expect(find.text('turning v1'), findsOneWidget);
    expect(find.byKey(const Key('askodoxClothDark')), findsOneWidget);
    page!('ready', 'data:image/jpeg;base64,${base64Encode([9])}');
    await tap(tester, 'askodoxClothHear');
    expect(said, ['See the gold leaves.']);
    await tap(tester, 'askodoxClothVoiceEdit');
    await tester.enterText(find.byKey(const Key('askodoxClothWords')), 'Gold leaves all over.');
    await tap(tester, 'askodoxClothWordsDone');
    await tap(tester, 'askodoxClothVoiceYes');
    await tap(tester, 'askodoxClothKeepYes');
    expect(api.sent, hasLength(2)); // no price, nothing sent
    await tester.enterText(find.byKey(const Key('askodoxClothPrice')), '1,250');
    await tap(tester, 'askodoxClothKeepYes');
    expect(api.sent.last.$1, '/api/me/cloth-views/v1/keep');
    expect(api.sent.last.$2, {'price': 1250, 'voice': true, 'words': 'Gold leaves all over.', 'front': base64Encode([9])});
    expect(find.byKey(const Key('askodoxClothDone')), findsOneWidget);
  });

  testWidgets('a photo without the pallu: its own photo is asked for, then the saree is drawn again', (tester) async {
    final api = await pump(tester, const AskodoxClothMakeScreen());
    api.answers.addAll([
      {'id': 'v1', 'problem': '', 'name': 'Wine saree', 'voice': 'See.', 'clear': true, 'border': true, 'pallu': false},
      {'ok': false, 'problem': 'no_pallu'},
      {'ok': true, 'problem': ''},
    ]);
    await tap(tester, 'askodoxClothCamera');
    await tap(tester, 'askodoxClothPallu');
    expect(find.byKey(const Key('askodoxClothNote')), findsOneWidget);
    expect(find.byKey(const ValueKey('v1-0')), findsOneWidget);
    await tap(tester, 'askodoxClothPallu');
    expect(api.sent.last.$1, '/api/me/cloth-views/v1/pallu');
    expect(find.byKey(const Key('askodoxClothPallu')), findsNothing);
    expect(find.byKey(const Key('askodoxClothNote')), findsNothing);
    expect(find.byKey(const ValueKey('v1-1')), findsOneWidget);
  });

  testWidgets('the buyer turns it, hears the seller, and sees it on herself; a phone without 3D gets the photo', (tester) async {
    await pump(tester, const AskodoxClothViewScreen(view: 'wine', name: 'Wine saree', picture: ''));
    expect(find.text('turning wine'), findsOneWidget);
    await tap(tester, 'askodoxClothVoice');
    expect(said, ['See how it shines.']);
    await tap(tester, 'askodoxClothOnMe');
    expect(find.byKey(const Key('askodoxSeeCamera')), findsOneWidget);
    page!('failed', 'webgl');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxClothFailed')), findsOneWidget);
  });
}
