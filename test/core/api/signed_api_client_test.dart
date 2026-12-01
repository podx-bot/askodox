import 'dart:io';

import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _Spy implements ApiClient {
  final List<ApiRequestOptions> seen = [];

  Future<ApiResult<T>> _ok<T>(ApiRequestOptions o) async {
    seen.add(o);
    return ApiSuccess<T>(<String, Object?>{} as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _ok<T>(options);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _ok<T>(options);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _ok<T>(options);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _ok<T>(options);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _ok<T>(options);
  @override
  Future<ApiResult<Uri>> upload(String path,
      {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) async {
    seen.add(options);
    return ApiSuccess<Uri>(Uri.parse('https://x'));
  }
}

void main() {
  test('signed client adds the token and keeps the rest of the options', () async {
    final spy = _Spy();
    final api = SignedApiClient(spy, 'tok');
    await api.get<Map<String, Object?>>('/api/calls/incoming');
    await api.get<Map<String, Object?>>('/api/calls/1', options: const ApiRequestOptions(query: {'since': '3'}));
    await api.post<Map<String, Object?>>('/api/calls', body: const {});
    expect(spy.seen.map((o) => o.authToken), ['tok', 'tok', 'tok']);
    expect(spy.seen[1].query, {'since': '3'});
    expect(api.signedIn, isTrue);
  });

  test('signed out sends no token and says so', () async {
    final spy = _Spy();
    final api = SignedApiClient(spy, null);
    await api.get<Map<String, Object?>>('/api/calls/incoming');
    expect(spy.seen.single.authToken, isNull);
    expect(api.signedIn, isFalse);
  });

  test('signed-in features never use the bare client (calls, face talk, ask links)', () {
    for (final path in const [
      'lib/features/calls/calls_screens.dart',
      'lib/features/face_talk/face_talk_screen.dart',
      'lib/features/ask_links/ask_links_screen.dart',
    ]) {
      expect(File(path).readAsStringSync().contains('apiClientProvider'), isFalse, reason: path);
    }
  });
}
