/// The demo world's TEST server answers the pages of a widget test (tool/demo_world: made-up shops, no real person). Reads
/// only, by a blocking `curl`, so the page's future is ready inside the test's own clock. Without DEMO_BASE = no server.
library;

import 'dart:convert';
import 'dart:io';

import 'package:podx/core/i18n/app_words.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';

class DemoServer {
  DemoServer._(this.base, this.shop, this.token);
  factory DemoServer.of(String base, String shop, String token) => DemoServer._(base, shop, token);
  final String base;
  final String shop;
  final String token;
  static final _kept = <String, Object?>{};

  static DemoServer? open({required bool buyer}) {
    final env = Platform.environment;
    final base = env['DEMO_BASE'] ?? '';
    if (base.isEmpty) return null;
    return DemoServer._(base, env['DEMO_SHOP'] ?? '', env[buyer ? 'DEMO_BUYER' : 'DEMO_OWNER'] ?? '');
  }

  /// (status, body); an answer is kept: 340 pages ask for the same things.
  (int, Object?) read(String path, [Map<String, Object?> query = const {}]) {
    final uri = Uri.parse('$base$path').replace(
        queryParameters: query.isEmpty ? null : {for (final e in query.entries) if (e.value != null) e.key: '${e.value}'});
    final key = '$token $uri';
    if (_kept.containsKey(key)) return (200, _kept[key]);
    final out = Process.runSync('curl', ['-s', '-m', '8', '-w', '\n%{http_code}', '-H', 'Authorization: Bearer $token', '$uri'],
        stdoutEncoding: utf8);
    final text = '${out.stdout}';
    final cut = text.lastIndexOf('\n');
    final code = int.tryParse(cut < 0 ? '' : text.substring(cut + 1).trim()) ?? 0;
    Object? body;
    try {
      body = jsonDecode(text.substring(0, cut));
    } catch (_) {}
    if (code == 200) _kept[key] = body;
    return (code, body);
  }

  /// The first row's id of a list the server gives ('' = none), for a page that belongs to one thing.
  String firstId(String path, String list) {
    final (_, body) = read(path);
    final rows = body is Map ? body[list] : body;
    return rows is List && rows.isNotEmpty && rows.first is Map ? '${(rows.first as Map)['id'] ?? ''}' : '';
  }
}

class DemoServerApi implements ApiClient {
  DemoServerApi(this.server);
  final DemoServer server;

  ApiResult<T> _as<T>(int code, Object? body) {
    askodoxServerWords(body); // as the real client does
    if (code == 200 && body is T && body != null) return ApiSuccess<T>(body as T);
    return ApiError<T>(ApiFailure(code == 0 ? ApiFailureType.network : ApiFailureType.notFound,
        message: 'demo: $code', statusCode: code == 0 ? null : code));
  }

  /// A write is never sent: it answers with nothing.
  Future<ApiResult<T>> _nothing<T>() async {
    final map = <String, Object?>{};
    if (map is T) return ApiSuccess<T>(map as T);
    return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'demo: reads only'));
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    final (code, body) = server.read(path, options.query);
    return _as<T>(code, body);
  }

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _nothing<T>();
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _nothing<T>();
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _nothing<T>();
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _nothing<T>();
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(Uri.parse('https://example.invalid/$fileName'));
}
