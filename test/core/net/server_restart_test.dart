import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/net/net_quality.dart';
import 'package:podx/core/net/server_restart.dart';
import 'package:podx/services/in_app_assistant_service.dart';

/// Speed fix 2 (owner 2026-12-10 "మొత్తం 9 వరుసగా"): the app waits through a Railway server restart.
final _edge = jsonEncode({'status': 'error', 'code': 502, 'message': 'Application failed to respond', 'request_id': 'x'});

void main() {
  setUp(() {
    AskodoxServerRestart.pollEvery = const Duration(milliseconds: 10);
    AskodoxServerRestart.instance.reset();
  });
  tearDown(() {
    AskodoxServerRestart.instance.reset();
    AskodoxServerRestart.pollEvery = const Duration(milliseconds: 2500);
    AskodoxNetQuality.instance.reset();
  });

  test('only Railway\'s own "not answering" counts, never our app errors or other pages', () {
    expect(askodoxEdgeDown(502, _edge), isTrue);
    expect(askodoxEdgeDown(502, '<html><h1>Application failed to respond</h1></html>'), isTrue);
    expect(askodoxEdgeDown(503, jsonEncode({'detail': 'TTS_DISABLED'})), isFalse);
    expect(askodoxEdgeDown(503, jsonEncode({'error': 'meta off'})), isFalse);
    expect(askodoxEdgeDown(503, 'temporary'), isFalse);
    expect(askodoxEdgeDown(502, '<html>Login to the Wi-Fi</html>'), isFalse);
    expect(askodoxEdgeDown(500, _edge), isFalse);
    expect(askodoxEdgeDown(502, ''), isFalse);
  });

  test('a GET waits for the server, is sent again, and the strip goes away', () async {
    var gets = 0;
    var health = 0;
    final seen = <bool>[];
    AskodoxServerRestart.instance.waiting.addListener(() => seen.add(AskodoxServerRestart.instance.waiting.value));
    final mock = MockClient((request) async {
      if (request.url.path == '/health') {
        health += 1;
        return http.Response('', health < 2 ? 502 : 200);
      }
      gets += 1;
      return gets < 3 ? http.Response(_edge, 502) : http.Response(jsonEncode({'ok': true}), 200);
    });
    final client = RestApiClient(baseUrl: Uri.parse('https://api.example.com'), httpClient: mock);
    final result = await client.get<Map<String, Object?>>('/api/me/home');
    expect(result, isA<ApiSuccess<Map<String, Object?>>>());
    expect(gets, 3);
    expect(AskodoxServerRestart.instance.waiting.value, isFalse);
    expect(seen.first, isTrue);
  });

  test('our own 503 comes back at once, no wait, no strip', () async {
    var calls = 0;
    final mock = MockClient((request) async {
      calls += 1;
      return http.Response(jsonEncode({'detail': 'TTS_DISABLED'}), 503);
    });
    final client = RestApiClient(baseUrl: Uri.parse('https://api.example.com'), httpClient: mock);
    final result = await client.get<Object?>('/api/x');
    expect(result, isA<ApiError<Object?>>());
    expect(calls, 1);
    expect(AskodoxServerRestart.instance.waiting.value, isFalse);
  });

  test('a plain POST is never sent twice; the person gets plain words', () async {
    var posts = 0;
    final mock = MockClient((request) async {
      if (request.url.path == '/health') return http.Response('', 200);
      posts += 1;
      return http.Response(_edge, 502);
    });
    final client = RestApiClient(baseUrl: Uri.parse('https://api.example.com'), httpClient: mock);
    try {
      askodoxErrorLanguage = 'te';
      final result = await client.post<Object?>('/api/pos/businesses/b/invoices', body: const {'x': 1});
      expect(posts, 1);
      expect((result as ApiError).failure.message, contains('కొత్త వెర్షన్'));
      expect(result.failure.statusCode, 502);
      expect(AskodoxServerRestart.instance.waiting.value, isTrue);
    } finally {
      askodoxErrorLanguage = 'en';
    }
  });

  test('a POST with an Idempotency-Key waits and is sent again', () async {
    var posts = 0;
    final mock = MockClient((request) async {
      if (request.url.path == '/health') return http.Response('', 200);
      posts += 1;
      return posts == 1 ? http.Response(_edge, 502) : http.Response(jsonEncode({'id': 1}), 201);
    });
    final client = RestApiClient(baseUrl: Uri.parse('https://api.example.com'), httpClient: mock);
    final result = await client.post<Object?>('/api/x',
        body: const {'x': 1}, options: const ApiRequestOptions(idempotencyKey: 'k-1'));
    expect(result, isA<ApiSuccess<Object?>>());
    expect(posts, 2);
  });

  test('the wait stops at its budget when the server never comes back', () async {
    var gets = 0;
    final mock = MockClient((request) async {
      if (request.url.path == '/health') return http.Response('', 502);
      gets += 1;
      return http.Response(_edge, 502);
    });
    final client = RestApiClient(baseUrl: Uri.parse('https://api.example.com'), httpClient: mock);
    final watch = Stopwatch()..start();
    // 1 s timeout -> 10 s budget (the floor); a poll every 10 ms.
    final result = await client.get<Object?>('/api/x', options: const ApiRequestOptions(timeout: Duration(seconds: 1)));
    expect(result, isA<ApiError<Object?>>());
    expect(gets, 1, reason: 'nothing is sent again until /health says the server is back');
    expect(watch.elapsed, lessThan(const Duration(seconds: 13)));
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('16 parallel GETs share ONE /health poll', () async {
    var health = 0;
    var up = false;
    final mock = MockClient((request) async {
      if (request.url.path == '/health') {
        health += 1;
        if (health >= 3) up = true;
        return http.Response('', up ? 200 : 502);
      }
      return up ? http.Response(jsonEncode({'ok': true}), 200) : http.Response(_edge, 502);
    });
    final client = RestApiClient(baseUrl: Uri.parse('https://api.example.com'), httpClient: mock);
    final results = await Future.wait([for (var i = 0; i < 16; i++) client.get<Object?>('/api/x$i')]);
    expect(results.whereType<ApiSuccess<Object?>>().length, 16);
    expect(health, lessThan(6));
  });

  test('a failed /health reading during a restart is not "no internet"', () {
    AskodoxServerRestart.instance.markDown();
    AskodoxNetQuality.instance.take(null);
    expect(AskodoxNetQuality.instance.state.value, AskodoxNet.good);
    AskodoxServerRestart.instance.markUp();
    AskodoxNetQuality.instance.take(null);
    expect(AskodoxNetQuality.instance.state.value, AskodoxNet.offline);
  });

  const answer = {
    'reply': 'ok',
    'domain': 'GENERAL',
    'transactional': false,
    'action': 'chat',
    'source': 'universal_ai',
  };

  test('a chat question refused by the edge is asked ONCE more when the server is back', () async {
    var asks = 0;
    final mock = MockClient((request) async {
      if (request.url.path == '/health') return http.Response('', 200);
      asks += 1;
      return asks == 1
          ? http.Response(_edge, 502)
          : http.Response(jsonEncode(answer), 200, headers: {'content-type': 'application/json'});
    });
    final decision =
        await InAppAssistantService(client: mock).decide(message: 'hi', locale: 'te', history: const []);
    expect(decision?.reply, 'ok');
    expect(asks, 2);
  });

  test('the streamed chat does the same, and gives up when the edge refuses again', () async {
    var asks = 0;
    final mock = MockClient((request) async {
      if (request.url.path == '/health') return http.Response('', 200);
      asks += 1;
      return http.Response(_edge, 502);
    });
    final decision = await InAppAssistantService(client: mock)
        .decideStreaming(message: 'hi', locale: 'te', history: const [], onText: (_) {});
    expect(decision, isNull);
    expect(asks, 2, reason: 'sent again once, never a third time');
    expect(AskodoxServerRestart.instance.waiting.value, isTrue);
  });

  test('the streamed chat also waits when the edge needed 15 s to refuse (tester 2026-12-16)', () {
    // Railway tries the stopped server three times, 5 s each, before its 502.
    expect(InAppAssistantService.streamResendWithin, greaterThan(const Duration(seconds: 16)));
    expect(InAppAssistantService.streamResendWithin, lessThan(const Duration(seconds: 30)));
  });

  testWidgets('the strip shows on any screen while waiting and keeps the screen as it is', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: AskodoxRestartStrip(child: Scaffold(body: Text('page'))),
    ));
    expect(find.byKey(const Key('askodoxRestartStrip')), findsNothing);
    AskodoxServerRestart.instance.markDown();
    await tester.pump();
    expect(find.byKey(const Key('askodoxRestartStrip')), findsOneWidget);
    expect(find.textContaining('new version'), findsOneWidget);
    expect(find.text('page'), findsOneWidget);
    AskodoxServerRestart.instance.markUp();
    await tester.pump();
    expect(find.byKey(const Key('askodoxRestartStrip')), findsNothing);
  });
}
