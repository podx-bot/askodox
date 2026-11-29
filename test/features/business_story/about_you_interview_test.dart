import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/business_story/about_you_interview.dart';
import 'package:podx/features/business_story/business_story.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/profile/data/user_profile_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Canvas "Interview" (owner 2026-11-29): name -> work words -> what I understood -> save (made-up data only).
class _Api implements ApiClient {
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    final Object reply = path.endsWith('/form-fill')
        ? {
            'values': {'meat': 'yes', 'hotel': 'yes', 'cloth': 'no'}
          }
        : {'ok': true};
    return ApiSuccess(reply as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

class _NoProfile extends AskodoxUserProfileController {
  @override
  Future<AskodoxUserProfile?> build() async => null;
}

void main() {
  test('the words choose only the kinds answered yes', () {
    expect(askodoxAboutYouFields().length, askodoxStoryKinds.length);
    expect(askodoxAboutYouKindsFrom({'meat': 'yes', 'hotel': 'YES', 'cloth': 'no', 'x': 'yes'}), ['hotel', 'meat']);
  });

  testWidgets('name -> what you do -> what I understood -> save keeps the kinds', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final api = _Api();
    final container = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxUserProfileProvider.overrideWith(_NoProfile.new),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: AskodoxAboutYouCard())),
    ));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('askodoxAboutYouName')), 'Ramu');
    await tester.tap(find.byKey(const Key('askodoxAboutYouNext')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxAboutYouWork')), 'chicken shop and a biryani point');
    await tester.tap(find.byKey(const Key('askodoxAboutYouUnderstand')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAboutYouSummary')), findsOneWidget);
    expect(find.text('2 kinds of work'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxAboutYouSave')));
    await tester.tap(find.byKey(const Key('askodoxAboutYouSave')));
    await tester.pumpAndSettle();
    expect(container.read(askodoxStoryProvider).picks, ['hotel', 'meat']);
    expect((await SharedPreferences.getInstance()).getBool(askodoxAboutYouPrefsKey), isTrue);
  });
}
