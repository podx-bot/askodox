// Owner 2026-12-07 (production): payment-alerts heartbeat, order desk and calls answered 401 every few seconds once
// a session ran out. A 401 now renews the session silently ONCE (the phone's own Firebase sign-in) and the request
// is sent again; a session that cannot come back (deleted / test reset / no Firebase sign-in) signs out cleanly.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/session_renew.dart';

import 'auth_fakes.dart';

class _Harness {
  _Harness({String? firebaseIdToken}) {
    phone.idToken = firebaseIdToken;
    renewal = AskodoxSessionRenewal(
      client: api,
      phoneAuth: phone,
      currentToken: () => current,
      onToken: (token) async {
        saved.add(token);
        current = token;
      },
      onSessionOver: () async => over++,
      clock: () => now,
    );
  }

  final api = FakeAuthApi();
  final phone = FakePhoneAuth();
  late final AskodoxSessionRenewal renewal;
  String? current = 'old-token';
  final saved = <String>[];
  int over = 0;
  DateTime now = DateTime(2026, 12, 7, 12);
}

void main() {
  test('a 401 with a session the server still accepts renews nothing (it was the route, not the session)', () async {
    final h = _Harness(firebaseIdToken: 'fb');
    expect(await h.renewal.renew('old-token'), isNull);
    expect(h.api.to('GET', '/api/me/session').single.$4, 'old-token');
    expect(h.api.to('POST', '/api/me/session/renew'), isEmpty);
    expect(h.over, 0);
  });

  test('session over + Firebase signed in on this phone -> new token, saved, nobody asked', () async {
    final h = _Harness(firebaseIdToken: 'firebase-id')
      ..api.on('GET /api/me/session', (_) => httpError(401, 'Session expired or invalid'))
      ..api.on('POST /api/me/session/renew', (_) => const ApiSuccess<Object?>({'token': 'new-token', 'how': 'firebase'}));
    expect(await h.renewal.renew('old-token'), 'new-token');
    expect(h.api.to('POST', '/api/me/session/renew').single.$3, {'id_token': 'firebase-id'});
    expect(h.saved, ['new-token']);
    expect(h.over, 0);
    // The next 401 of an older request just takes the token that is already new.
    expect(await h.renewal.renew('old-token'), 'new-token');
    expect(h.api.to('POST', '/api/me/session/renew'), hasLength(1));
  });

  test('server says sign in again (deleted / test reset) -> signed out ONCE, never a loop', () async {
    final h = _Harness(firebaseIdToken: 'firebase-id')
      ..api.on('GET /api/me/session', (_) => httpError(401, 'Session expired or invalid'))
      ..api.on('POST /api/me/session/renew', (_) => httpError(401, 'Please sign in again with your number.'));
    expect(await h.renewal.renew('old-token'), isNull);
    expect(h.over, 1);
    expect(await h.renewal.renew('old-token'), isNull);
    expect(h.over, 1);
    expect(h.api.to('GET', '/api/me/session'), hasLength(1), reason: 'no more server calls after the end');
  });

  test('no Firebase sign-in on this phone -> signed out to number -> OTP', () async {
    final h = _Harness()..api.on('GET /api/me/session', (_) => httpError(401, 'Session expired or invalid'));
    expect(await h.renewal.renew('old-token'), isNull);
    expect(h.api.to('POST', '/api/me/session/renew'), isEmpty);
    expect(h.over, 1);
  });

  test('server busy / offline -> nothing changes now, asked again only after a quiet minute', () async {
    final h = _Harness(firebaseIdToken: 'firebase-id')
      ..api.on('GET /api/me/session', (_) => httpError(401, 'Session expired or invalid'))
      ..api.on('POST /api/me/session/renew', (_) => httpError(503, 'busy'));
    expect(await h.renewal.renew('old-token'), isNull);
    expect(h.over, 0);
    expect(await h.renewal.renew('old-token'), isNull);
    expect(h.api.to('POST', '/api/me/session/renew'), hasLength(1));
    h.now = h.now.add(const Duration(seconds: 61));
    await h.renewal.renew('old-token');
    expect(h.api.to('POST', '/api/me/session/renew'), hasLength(2));
  });

  test('many 401s at once (heartbeat, order desk, calls) -> ONE renewal', () async {
    final h = _Harness(firebaseIdToken: 'firebase-id');
    h.api.on('GET /api/me/session', (_) => httpError(401, 'Session expired or invalid'));
    h.api.on('POST /api/me/session/renew', (_) => const ApiSuccess<Object?>({'token': 'new-token'}));
    final all = [for (var i = 0; i < 4; i++) h.renewal.renew('old-token')];
    expect(await Future.wait(all), everyElement('new-token'));
    expect(h.api.to('GET', '/api/me/session'), hasLength(1));
    expect(h.api.to('POST', '/api/me/session/renew'), hasLength(1));
  });

  test('placeholders are never renewed', () async {
    final h = _Harness(firebaseIdToken: 'fb');
    expect(await h.renewal.renew('OTP_VERIFIED'), isNull);
    expect(await h.renewal.renew('DEMO_ONLY'), isNull);
    expect(h.api.calls, isEmpty);
  });

  test('on start: a session older than a week gets a new token (sliding), a newer one is left alone', () async {
    final h = _Harness();
    final eightDaysAgo = h.now.subtract(const Duration(days: 8)).millisecondsSinceEpoch ~/ 1000;
    h.api
      ..on('GET /api/me/session', (_) => ApiSuccess<Object?>({'valid': true, 'issued_at': eightDaysAgo}))
      ..on('POST /api/me/session/renew', (_) => const ApiSuccess<Object?>({'token': 'slid-token', 'how': 'session'}));
    expect(await h.renewal.renewIfOld('old-token'), 'slid-token');
    expect(h.api.to('POST', '/api/me/session/renew').single.$4, 'old-token', reason: 'proved by the current token');
    expect(h.saved, ['slid-token']);
    final oneDayAgo = h.now.subtract(const Duration(days: 1)).millisecondsSinceEpoch ~/ 1000;
    h.api.on('GET /api/me/session', (_) => ApiSuccess<Object?>({'valid': true, 'issued_at': oneDayAgo}));
    expect(await h.renewal.renewIfOld('slid-token'), isNull);
    expect(h.api.to('POST', '/api/me/session/renew'), hasLength(1));
  });

  group('RestApiClient: a 401 is renewed and the request sent ONCE more', () {
    tearDown(() => askodoxSessionRenewer = null);

    RestApiClient client(List<String> seen, {bool newTokenWorks = true}) => RestApiClient(
          baseUrl: Uri.parse('https://api.test'),
          httpClient: MockClient((request) async {
            final auth = request.headers['Authorization'] ?? '';
            seen.add('${request.method} ${request.url.path} $auth');
            if (auth == 'Bearer new-token' && newTokenWorks) {
              return http.Response(jsonEncode({'ok': true}), 200, headers: {'content-type': 'application/json'});
            }
            return http.Response(jsonEncode({'detail': 'Session expired or invalid -- please sign in again'}), 401,
                headers: {'content-type': 'application/json'});
          }),
        );

    test('heartbeat 401 -> renewed -> sent again with the new token', () async {
      final seen = <String>[];
      final asked = <String>[];
      askodoxSessionRenewer = (rejected) async {
        asked.add(rejected);
        return 'new-token';
      };
      final result = await client(seen).post<Object?>('/api/pos/me/payment-alerts/heartbeat',
          body: {'device_key': 'k'}, options: const ApiRequestOptions(authToken: 'old-token'));
      expect(result, isA<ApiSuccess<Object?>>());
      expect(asked, ['old-token']);
      expect(seen, [
        'POST /api/pos/me/payment-alerts/heartbeat Bearer old-token',
        'POST /api/pos/me/payment-alerts/heartbeat Bearer new-token',
      ]);
    });

    test('still 401 after the renewal -> the 401 goes back (no second retry)', () async {
      final seen = <String>[];
      askodoxSessionRenewer = (_) async => 'new-token';
      final result = await client(seen, newTokenWorks: false)
          .get<Object?>('/api/pos/order-desk/mine', options: const ApiRequestOptions(authToken: 'old-token'));
      expect(result, isA<ApiError<Object?>>());
      expect((result as ApiError<Object?>).failure.statusCode, 401);
      expect(seen, hasLength(2));
    });

    test('no renewer, no token, or a sign-in route -> no renewal', () async {
      final seen = <String>[];
      var asked = 0;
      await client(seen).get<Object?>('/api/pos/order-desk/mine', options: const ApiRequestOptions(authToken: 'old-token'));
      askodoxSessionRenewer = (_) async {
        asked++;
        return 'new-token';
      };
      await client(seen).get<Object?>('/api/pos/order-desk/mine');
      await client(seen).get<Object?>('/api/me/session', options: const ApiRequestOptions(authToken: 'old-token'));
      await client(seen).post<Object?>('/onboarding/firebase/verify', body: const {'id_token': 'x'},
          options: const ApiRequestOptions(authToken: 'old-token'));
      expect(asked, 0);
      expect(seen, hasLength(4));
    });
  });
}
