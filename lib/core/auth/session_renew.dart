import 'dart:async';

import '../api/api_client.dart';
import '../api/api_models.dart';
import 'auth_log.dart';
import 'phone_auth.dart';
import 'sign_out.dart' show AskodoxSessionCheck, askodoxCheckSession;

/// Keeps the ASKODOX session alive without bothering the person (owner 2026-12-07: production showed the
/// payment-alerts heartbeat, order desk and calls answering 401 every few seconds once a session ran out).
///
/// * [renewIfOld]: on start, a session older than [renewAfter] is swapped for a new one (sliding 30 days), so an
///   active phone never reaches the expiry at all.
/// * [renew]: a request answered 401 (RestApiClient -> `askodoxSessionRenewer`) asks here ONCE:
///   1. the server is asked whether the session is really over (`/api/me/session`); valid = the 401 was the
///      route's own answer, nothing is renewed; offline = nothing changes now;
///   2. over -> the phone's own Firebase sign-in (Google SMS proved this number) gives an ID token and the server
///      renews the session (`/api/me/session/renew`) -- the request is then sent again with the new token;
///   3. the server says sign in again (account deleted / test reset / blocked, or no Firebase sign-in on this
///      phone) -> [onSessionOver]: signed out cleanly, back to number -> OTP. Never a loop of 401s.
/// One renewal at a time; a refused session is not asked again for [quietAfterFailure].
class AskodoxSessionRenewal {
  AskodoxSessionRenewal({
    required this.client,
    required this.phoneAuth,
    required this.currentToken,
    required this.onToken,
    required this.onSessionOver,
    this.renewAfter = const Duration(days: 7),
    this.quietAfterFailure = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final ApiClient client;
  final AskodoxPhoneAuth phoneAuth;
  final String? Function() currentToken;
  final Future<void> Function(String token) onToken;
  final Future<void> Function() onSessionOver;
  final Duration renewAfter;
  final Duration quietAfterFailure;
  final DateTime Function() _now;

  Future<String?>? _running;
  String? _runningFor;
  final Map<String, DateTime> _refused = {};
  bool _over = false;

  /// For RestApiClient: a fresh token for a request refused with 401, or null (the 401 stands).
  Future<String?> renew(String rejected) {
    // Placeholders are not sessions (demo / old builds): nothing to renew.
    if (rejected == 'OTP_VERIFIED' || rejected == 'DEMO_ONLY') return Future.value(null);
    final current = (currentToken() ?? '').trim();
    // Another request already renewed: just use the new token.
    if (current.isNotEmpty && current != rejected) return Future.value(current);
    if (_over) return Future.value(null);
    final refusedAt = _refused[rejected];
    if (refusedAt != null && _now().difference(refusedAt) < quietAfterFailure) return Future.value(null);
    if (_running != null && _runningFor == rejected) return _running!;
    _runningFor = rejected;
    final run = _renew(rejected);
    _running = run;
    return run.whenComplete(() {
      if (identical(_running, run)) {
        _running = null;
        _runningFor = null;
      }
    });
  }

  Future<String?> _renew(String rejected) async {
    final check = await askodoxCheckSession(client, rejected);
    if (check != AskodoxSessionCheck.invalid) {
      askodoxAuthLog('session.renew_skipped', {'server': check.name});
      _refused[rejected] = _now();
      return null;
    }
    final idToken = await phoneAuth.currentIdToken();
    if (idToken != null && idToken.isNotEmpty) {
      final result = await client.post<Map<String, Object?>>('/api/me/session/renew', body: {'id_token': idToken});
      if (result is ApiSuccess<Map<String, Object?>>) {
        final token = '${result.data['token'] ?? ''}'.trim();
        if (token.isNotEmpty) {
          askodoxAuthLog('session.renewed', {'how': 'firebase'});
          await onToken(token);
          return token;
        }
      }
      if (result is ApiError<Map<String, Object?>> && result.failure.statusCode != 401) {
        // Server busy / offline: keep the phone as it is, try again later.
        askodoxAuthLog('session.renew_later', {'http': result.failure.statusCode ?? 'none'});
        _refused[rejected] = _now();
        return null;
      }
    }
    askodoxAuthLog('session.over', {'firebase_user': idToken != null});
    _over = true;
    await onSessionOver();
    return null;
  }

  /// On start: a session older than [renewAfter] gets a new token (the old one stays valid until it ends).
  Future<String?> renewIfOld(String token) async {
    final result = await client.get<Map<String, Object?>>('/api/me/session',
        options: ApiRequestOptions(authToken: token));
    if (result is! ApiSuccess<Map<String, Object?>>) return null;
    final issued = (result.data['issued_at'] as num?)?.toInt();
    if (issued == null) return null;
    final age = _now().difference(DateTime.fromMillisecondsSinceEpoch(issued * 1000));
    if (age < renewAfter) return null;
    final renewed = await client.post<Map<String, Object?>>('/api/me/session/renew',
        body: const <String, Object?>{}, options: ApiRequestOptions(authToken: token));
    if (renewed is! ApiSuccess<Map<String, Object?>>) return null;
    final fresh = '${renewed.data['token'] ?? ''}'.trim();
    if (fresh.isEmpty) return null;
    askodoxAuthLog('session.renewed', {'how': 'sliding'});
    await onToken(fresh);
    return fresh;
  }
}
