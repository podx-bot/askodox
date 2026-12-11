import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/skills/skills_logic.dart';
import 'package:podx/features/skills/skills_screens.dart';

/// Tester 2026-12-11 on /skills: "ఏం button నొక్కాలో, ఈ page వల్ల ఉపయోగం ఏంటో అర్థం కాలేదు". The page now says what it
/// is for and has examples; one tap makes that auto job as a draft and opens its yes / no / stop preview.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path, Object? body) reply;
  final calls = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls['$method $path'] = body;
    return ApiSuccess(reply(method, path, body) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path.split('?').first, null);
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


void main() {
  testWidgets('the auto jobs page explains itself; an example opens its draft', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final api = _Api((m, path, b) => switch ((m, path)) {
          ('POST', '/api/me/skills/draft') => {'id': 'sk_1', 'kind': 'recipe', 'status': 'draft', 'title': 'x'},
          _ => {'skills': <Object?>[], 'ready': <Object?>[]},
        });
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => const AskodoxMySkillsScreen()),
      GoRoute(path: '/skills/:id', builder: (_, s) => Scaffold(body: Text('PREVIEW ${s.pathParameters['id']}'))),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.text('My auto jobs'), findsOneWidget);
    expect(find.byKey(const Key('askodoxAutoJobsIntro')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMySkillsEmpty')), findsOneWidget);
    for (var i = 0; i < askodoxAutoJobExamples.length; i++) {
      expect(find.byKey(Key('askodoxAutoJobExample-$i')), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('askodoxAutoJobExample-1')));
    await tester.pumpAndSettle();
    expect(api.calls['POST /api/me/skills/draft'], {'words': askodoxAutoJobExamples[1].$2, 'language': 'en'});
    expect(find.text('PREVIEW sk_1'), findsOneWidget);
  });
}
