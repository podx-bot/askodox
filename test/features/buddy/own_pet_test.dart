import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/buddy/own_pet.dart';

/// A 1 x 1 PNG.
const _dot = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class _Server implements ApiClient {
  _Server({this.canMake = true, this.credits = 0, this.makeError});
  final bool canMake;
  final int credits;
  final ApiFailure? makeError;
  final calls = <String>[];
  bool pet = false, making = false;
  bool? memory;

  Map<String, Object?> get _view => {
        'can_make': canMake,
        'credits': credits,
        'pet': pet ? {'photo_b64': _dot, 'memory': memory, 'group': 'dog'} : null,
        'actions': [
          if (pet) {'id': 'walk', 'emoji': '🚶', 'te': 'వాకింగ్', 'en': 'Walk', 'hi': 'सैर', 'state': making ? 'making' : '', 'video': ''},
        ],
      };

  Future<ApiResult<T>> _ok<T>(String call) async {
    calls.add(call);
    return ApiSuccess<T>(_view as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _ok<T>('GET $path');
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path.endsWith('/videos')) {
      calls.add('POST $path ${(body! as Map)['action']}');
      if (makeError != null) return ApiError<T>(makeError!);
      making = true;
      return ApiSuccess<T>(<String, Object?>{'id': 'v', 'state': 'making'} as T);
    }
    pet = true;
    return _ok<T>('POST $path ${((body! as Map)['photos'] as List).length}');
  }

  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) {
    memory = (body! as Map)['memory'] == true;
    return _ok<T>('PUT $path');
  }

  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _ok<T>('PATCH $path');
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) {
    pet = false;
    return _ok<T>('DELETE $path');
  }

  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _ok<Uri>(path);
}

Future<void> _pump(WidgetTester tester, _Server server) async {
  await tester.binding.setSurfaceSize(const Size(360, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxSignedApiProvider.overrideWithValue(SignedApiClient(server, 'tok')),
      askodoxPetPhotosProvider.overrideWithValue(({required bool camera}) async => <Uint8List>[base64Decode(_dot), base64Decode(_dot)]),
    ],
    child: const MaterialApp(home: Scaffold(body: AskodoxOwnPetSheet(lang: 'en'))),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final at = find.byKey(Key(key));
  await tester.ensureVisible(at);
  await tester.tap(at);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('photos -> yes -> with you -> walk -> yes -> being made', (tester) async {
    final server = _Server(credits: 450);
    await _pump(tester, server);
    await _tap(tester, 'askodoxOwnPetGallery');
    expect(server.calls.last, 'POST /api/buddy/pet 2');
    expect(find.text('Use this photo?'), findsOneWidget);
    await _tap(tester, 'askodoxOwnPetYes');
    expect(find.text('Is it with you now?'), findsOneWidget);
    await _tap(tester, 'askodoxOwnPetYes');
    expect(server.memory, isFalse);
    await _tap(tester, 'askodoxOwnPet-walk');
    expect(find.textContaining('450 credits'), findsOneWidget);
    await _tap(tester, 'askodoxOwnPetYes');
    expect(server.calls, contains('POST /api/buddy/pet/videos walk'));
    expect(find.byKey(const Key('askodoxOwnPetMaking')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pet that is gone becomes a memory', (tester) async {
    final server = _Server();
    await _pump(tester, server);
    await _tap(tester, 'askodoxOwnPetCamera');
    await _tap(tester, 'askodoxOwnPetYes');
    await _tap(tester, 'askodoxOwnPetNo');
    expect(server.memory, isTrue);
    expect(find.text('In loving memory'), findsOneWidget);
  });

  testWidgets('deleting the pet: the buttons say delete it / keep it, and keep it deletes nothing', (tester) async {
    final server = _Server();
    await _pump(tester, server);
    await _tap(tester, 'askodoxOwnPetGallery');
    await _tap(tester, 'askodoxOwnPetYes');
    await _tap(tester, 'askodoxOwnPetYes');
    await _tap(tester, 'askodoxOwnPetDelete');
    expect(find.text('Delete it'), findsOneWidget);
    expect(find.text('Yes'), findsNothing);
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    expect(server.calls.where((c) => c.startsWith('DELETE')), isEmpty);
    await _tap(tester, 'askodoxOwnPetDelete');
    await tester.tap(find.text('Delete it'));
    await tester.pumpAndSettle();
    expect(server.calls.last, 'DELETE /api/buddy/pet');
  });

  testWidgets('not open yet is said plainly, with no photo button', (tester) async {
    await _pump(tester, _Server(canMake: false));
    expect(find.byKey(const Key('askodoxOwnPetNotOpen')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOwnPetGallery')), findsNothing);
  });

  testWidgets('no credits = recharge button, nothing made', (tester) async {
    final server = _Server(makeError: const ApiFailure(ApiFailureType.server, statusCode: 402, message: 'AI_CREDITS_LOW'));
    await _pump(tester, server);
    await _tap(tester, 'askodoxOwnPetGallery');
    await _tap(tester, 'askodoxOwnPetYes');
    await _tap(tester, 'askodoxOwnPetYes');
    await _tap(tester, 'askodoxOwnPet-walk');
    await _tap(tester, 'askodoxOwnPetYes');
    expect(find.byKey(const Key('askodoxOwnPetRecharge')), findsOneWidget);
    expect(find.byKey(const Key('askodoxOwnPetMaking')), findsNothing);
  });
}
