import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../i18n/app_words.dart';
import '../net/server_restart.dart';
import 'api_models.dart';

/// The app's language for server error sentences (set in app.dart from the screen's locale). On 'te' the server's
/// `message_te` is shown instead of its English `message` (owner 2026-12-04, error_words.py).
String askodoxErrorLanguage = 'en';

/// Owner 2026-12-07 (production: payment-alerts heartbeat / order desk answered 401 when a session ran out): a
/// signed request the server refused with 401 asks this ONCE for a renewed session (lib/core/auth/session_renew.dart,
/// set in main.dart) and is sent again with the new token. Null renewer / null token = the 401 goes back as before.
/// Never used for the session / sign-in routes themselves (no loop).
typedef AskodoxSessionRenewer = Future<String?> Function(String rejectedToken);
AskodoxSessionRenewer? askodoxSessionRenewer;

bool askodoxRenewsOn401(String path) =>
    !path.startsWith('/onboarding') && !path.startsWith('/api/me/session') && !path.startsWith('/api/me/logout');

class ApiRequestOptions {
  const ApiRequestOptions({
    this.headers = const {},
    this.query = const {},
    this.authToken,
    this.timeout = const Duration(seconds: 15),
    this.pageToken,
    this.pageSize,
    this.retryCount = 0,
    this.requestId,
    this.idempotencyKey,
  });

  final Map<String, String> headers;
  final Map<String, Object?> query;
  final String? authToken;
  final Duration timeout;
  final String? pageToken;
  final int? pageSize;
  final int retryCount;
  final String? requestId;
  final String? idempotencyKey;

  /// The same request with another session token (the 401 renew-and-retry-once path).
  ApiRequestOptions withToken(String token) => ApiRequestOptions(
        headers: headers,
        query: query,
        authToken: token,
        timeout: timeout,
        pageToken: pageToken,
        pageSize: pageSize,
        retryCount: retryCount,
        requestId: requestId,
        idempotencyKey: idempotencyKey,
      );
}

abstract interface class ApiClient {
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()});
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()});
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()});
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()});
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()});
  Future<ApiResult<Uri>> upload(String path, {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()});
}

class RestApiClient implements ApiClient {
  RestApiClient({required this.baseUrl, http.Client? httpClient}) : _http = httpClient ?? http.Client();

  final Uri baseUrl;
  final http.Client _http;

  Uri _uri(String path, ApiRequestOptions options) {
    final cleanBasePath = baseUrl.path.endsWith('/') ? baseUrl.path.substring(0, baseUrl.path.length - 1) : baseUrl.path;
    // A query written into the path ("/api/greeting?language=te") is split
    // off and merged -- it used to be percent-encoded into the path itself
    // ("/api/greeting%3Flanguage...") and the server answered 404.
    final mark = path.indexOf('?');
    final rawPath = mark < 0 ? path : path.substring(0, mark);
    final pathQuery = mark < 0 ? const <String, String>{} : Uri.splitQueryString(path.substring(mark + 1));
    final cleanPath = rawPath.startsWith('/') ? rawPath : '/$rawPath';
    final query = <String, String>{
      ...baseUrl.queryParameters,
      ...pathQuery,
      for (final entry in options.query.entries)
        if (entry.value != null) entry.key: '${entry.value}',
      if (options.pageToken != null) 'page_token': options.pageToken!,
      if (options.pageSize != null) 'page_size': '${options.pageSize}',
    };
    return baseUrl.replace(path: '$cleanBasePath$cleanPath', queryParameters: query.isEmpty ? null : query);
  }

  Map<String, String> _headers(ApiRequestOptions options, {bool jsonBody = false}) => {
        'Accept': 'application/json',
        if (jsonBody) 'Content-Type': 'application/json',
        if (options.authToken != null && options.authToken!.isNotEmpty) 'Authorization': 'Bearer ${options.authToken}',
        if (options.requestId != null && options.requestId!.trim().isNotEmpty) 'X-Request-ID': options.requestId!.trim(),
        if (options.idempotencyKey != null && options.idempotencyKey!.trim().isNotEmpty) 'Idempotency-Key': options.idempotencyKey!.trim(),
        ...options.headers,
      };

  Map<String, String> _responseHeaders(http.Response response) => {
        for (final entry in response.headers.entries) entry.key.toLowerCase(): entry.value,
      };

  bool _canRetry(String method, ApiRequestOptions options) {
    final normalized = method.toUpperCase();
    if (normalized == 'GET') return true;
    return options.idempotencyKey != null && options.idempotencyKey!.trim().isNotEmpty;
  }

  bool _retryableStatus(int statusCode) => statusCode == 408 || statusCode == 429 || statusCode >= 500;

  Future<ApiResult<T>> _request<T>(
    String method,
    String path, {
    Object? body,
    ApiRequestOptions options = const ApiRequestOptions(),
  }) async {
    final result = await _requestOnce<T>(method, path, body: body, options: options);
    final token = options.authToken?.trim() ?? '';
    final renewer = askodoxSessionRenewer;
    if (result is! ApiError<T> || result.failure.statusCode != 401 || token.isEmpty || renewer == null ||
        !askodoxRenewsOn401(path)) {
      return result;
    }
    String? fresh;
    try {
      fresh = await renewer(token);
    } catch (_) {
      fresh = null;
    }
    if (fresh == null || fresh.isEmpty || fresh == token) return result;
    // The server refused the session before doing anything, so sending the same request again is safe (once).
    return _requestOnce<T>(method, path, body: body, options: options.withToken(fresh));
  }

  /// How long a repeat-safe request may wait for a restarting server: about 3 of its own timeouts, 10-45 s.
  Duration _restartBudget(Duration timeout) {
    final three = timeout * 3;
    if (three < const Duration(seconds: 10)) return const Duration(seconds: 10);
    if (three > const Duration(seconds: 45)) return const Duration(seconds: 45);
    return three;
  }

  Future<bool> _healthy() async {
    try {
      final r = await _http.get(baseUrl.resolve('/health')).timeout(const Duration(seconds: 5));
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<ApiResult<T>> _requestOnce<T>(
    String method,
    String path, {
    Object? body,
    ApiRequestOptions options = const ApiRequestOptions(),
  }) async {
    final uri = _uri(path, options);
    var retriesUsed = 0;
    final canRetry = _canRetry(method, options);
    final restart = AskodoxServerRestart.instance;
    final deadline = DateTime.now().add(_restartBudget(options.timeout));
    var timeout = options.timeout;
    // Speed fix 2: a repeat-safe request waits (one shared /health poll) while Railway swaps server versions, then is
    // sent again. True = sent again; false = the budget ran out.
    Future<bool> waitForServer() async {
      final left = deadline.difference(DateTime.now());
      if (!canRetry || left <= Duration.zero) return false;
      final back = await restart.untilBack(_healthy, max: left);
      if (!back) return false;
      final after = deadline.difference(DateTime.now());
      if (after <= Duration.zero) return false;
      // The resend never runs past the budget by a whole extra timeout.
      timeout = after < const Duration(seconds: 5)
          ? const Duration(seconds: 5)
          : (after < options.timeout ? after : options.timeout);
      return true;
    }

    while (true) {
      try {
        final request = http.Request(method, uri)..headers.addAll(_headers(options, jsonBody: body != null));
        if (body != null) request.body = jsonEncode(body);
        final streamed = await _http.send(request).timeout(timeout);
        final response = await http.Response.fromStream(streamed);
        if (askodoxEdgeDown(response.statusCode, response.body)) {
          restart.markDown();
          if (await waitForServer()) continue;
          // Not repeat-safe (it may have reached the old server) or waited long enough: plain words, not Railway's JSON.
          final words = askodoxRestartWords(askodoxErrorLanguage);
          return ApiError<T>(ApiFailure(
            ApiFailureType.server,
            message: words,
            statusCode: response.statusCode,
            cause: response.body,
            headers: _responseHeaders(response),
          ));
        }
        // Any real answer from the app = the server is up.
        if (restart.waiting.value) restart.markUp();
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final Object? decoded = response.body.trim().isEmpty ? null : jsonDecode(response.body);
          askodoxServerWords(decoded);
          return ApiSuccess<T>(decoded as T);
        }
        if (canRetry && _retryableStatus(response.statusCode) && retriesUsed < options.retryCount) {
          retriesUsed += 1;
          continue;
        }
        final message = _errorMessage(response.body);
        final failure = mapApiError(message, statusCode: response.statusCode);
        return ApiError<T>(ApiFailure(
          failure.type,
          message: message,
          statusCode: response.statusCode,
          cause: response.body,
          headers: _responseHeaders(response),
        ));
      } on TimeoutException catch (error) {
        // During a restart Railway's edge can hold a request ~15 s before its 502: that timeout is the restart too.
        if (restart.waiting.value && await waitForServer()) continue;
        if (canRetry && retriesUsed < options.retryCount) {
          retriesUsed += 1;
          continue;
        }
        return ApiError<T>(ApiFailure(ApiFailureType.timeout, message: 'The request timed out.', cause: error));
      } on http.ClientException catch (error) {
        if (canRetry && retriesUsed < options.retryCount) {
          retriesUsed += 1;
          continue;
        }
        return ApiError<T>(ApiFailure(ApiFailureType.network, message: error.message, cause: error));
      } on FormatException catch (error) {
        return ApiError<T>(ApiFailure(ApiFailureType.server, message: 'Backend returned invalid JSON.', cause: error));
      } catch (error) {
        if (canRetry && retriesUsed < options.retryCount) {
          retriesUsed += 1;
          continue;
        }
        return ApiError<T>(mapApiError(error));
      }
    }
  }

  String _errorMessage(String body) {
    if (body.trim().isEmpty) return 'Backend request failed.';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        final detail = decoded['detail'] ?? decoded['message'] ?? decoded['error'];
        // {"message": "...", "reasons": [...]} -> "message: reason; reason"
        if (detail is Map && detail['message'] != null) {
          final reasons = detail['reasons'];
          final te = '${detail['message_te'] ?? ''}'.trim();
          final words = askodoxErrorLanguage == 'te' && te.isNotEmpty ? te : '${detail['message']}';
          return reasons is List && reasons.isNotEmpty ? '$words: ${reasons.join('; ')}' : words;
        }
        if (detail != null) return '$detail';
      }
    } catch (_) {}
    return body.length > 300 ? '${body.substring(0, 300)}…' : body;
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _request<T>('GET', path, options: options);

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _request<T>('POST', path, body: body, options: options);

  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _request<T>('PUT', path, body: body, options: options);

  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _request<T>('PATCH', path, body: body, options: options);

  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _request<T>('DELETE', path, options: options);

  @override
  Future<ApiResult<Uri>> upload(
    String path, {
    required List<int> bytes,
    required String fileName,
    ApiRequestOptions options = const ApiRequestOptions(),
  }) async {
    final uri = _uri(path, options);
    try {
      final request = http.MultipartRequest('POST', uri)
        ..headers.addAll(_headers(options))
        ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
      final response = await http.Response.fromStream(await _http.send(request).timeout(options.timeout));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final message = _errorMessage(response.body);
        final failure = mapApiError(message, statusCode: response.statusCode);
        return ApiError<Uri>(ApiFailure(
          failure.type,
          message: message,
          statusCode: response.statusCode,
          headers: _responseHeaders(response),
        ));
      }
      final decoded = jsonDecode(response.body);
      final value = decoded is Map ? decoded['url'] ?? decoded['uri'] : null;
      final uploaded = value == null ? null : Uri.tryParse('$value');
      return uploaded == null
          ? const ApiError<Uri>(ApiFailure(ApiFailureType.server, message: 'Upload response did not include a URL.'))
          : ApiSuccess<Uri>(uploaded);
    } on TimeoutException catch (error) {
      return ApiError<Uri>(ApiFailure(ApiFailureType.timeout, message: 'The upload timed out.', cause: error));
    } on http.ClientException catch (error) {
      return ApiError<Uri>(ApiFailure(ApiFailureType.network, message: error.message, cause: error));
    } catch (error) {
      return ApiError<Uri>(mapApiError(error));
    }
  }
}

class MockApiClient implements ApiClient {
  MockApiClient({this.delay = Duration.zero, this.failure});
  final Duration delay;
  final ApiFailure? failure;

  Future<ApiResult<T>> _reply<T>([Object? body]) async {
    await Future<void>.delayed(delay);
    if (failure != null) return ApiError(failure!);
    return ApiSuccess(body as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _reply<T>();
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _reply<T>(body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _reply<T>(body);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _reply<T>(body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _reply<T>();
  @override
  Future<ApiResult<Uri>> upload(String path, {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _reply(Uri.parse('mock://uploads/$fileName'));
}

/// Adds the signed-in person's session token to every request that did not set one.
///
/// Features whose server routes are signed in (calls, face talk, ask links ...) use this through
/// `askodoxSignedApiProvider`, so a request can never go out without the token by mistake (2026-12-01: every
/// `/api/calls*` request went out with no token and the server answered 401, so calls never rang).
class SignedApiClient implements ApiClient {
  SignedApiClient(this._inner, this.token);

  final ApiClient _inner;
  final String? token;

  bool get signedIn => token != null && token!.isNotEmpty;

  ApiRequestOptions _sign(ApiRequestOptions o) => (o.authToken != null && o.authToken!.isNotEmpty) || !signedIn
      ? o
      : ApiRequestOptions(
          headers: o.headers,
          query: o.query,
          authToken: token,
          timeout: o.timeout,
          pageToken: o.pageToken,
          pageSize: o.pageSize,
          retryCount: o.retryCount,
          requestId: o.requestId,
          idempotencyKey: o.idempotencyKey,
        );

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _inner.get<T>(path, options: _sign(options));

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _inner.post<T>(path, body: body, options: _sign(options));

  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _inner.put<T>(path, body: body, options: _sign(options));

  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _inner.patch<T>(path, body: body, options: _sign(options));

  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _inner.delete<T>(path, options: _sign(options));

  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _inner.upload(path, bytes: bytes, fileName: fileName, options: _sign(options));
}
