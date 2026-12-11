import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/services/in_app_assistant_service.dart';

/// Owner 2026-11-10: a long answer shows word by word while it is written; the final JSON
/// is still the real answer, and an older backend without the stream route keeps working.
void main() {
  String ndjson(List<Map<String, Object?>> events) => '${events.map(jsonEncode).join('\n')}\n';

  const finalDecision = {
    'reply': '1. Open udyamregistration.gov.in\n2. Login with OTP',
    'domain': 'GENERAL',
    'transactional': false,
    'action': 'explain_steps',
    'mode': 'advice',
    'source': 'universal_ai',
  };

  test('pieces grow the text so far, then the final decision is returned', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      return http.Response(
        ndjson([
          {'type': 'delta', 'text': '1. Open '},
          {'type': 'delta', 'text': 'udyamregistration.gov.in'},
          {'type': 'final', 'decision': finalDecision},
        ]),
        200,
        headers: {'content-type': 'application/x-ndjson; charset=utf-8'},
      );
    });
    final shown = <String>[];
    final decision = await InAppAssistantService(client: client).decideStreaming(
      message: 'Udyam registration ela cheyali?',
      locale: 'te',
      history: const [],
      onText: shown.add,
    );
    expect(paths, ['/api/in-app/assistant/stream']);
    expect(shown, ['1. Open ', '1. Open udyamregistration.gov.in']);
    expect(decision, isNotNull);
    expect(decision!.action, 'explain_steps');
    expect(decision.reply, finalDecision['reply']);
  });

  test('a withdrawn answer clears the text before the fallback answer', () async {
    final client = MockClient((request) async => http.Response(
          ndjson([
            {'type': 'delta', 'text': 'half'},
            {'type': 'reset'},
            {'type': 'delta', 'text': 'GEMINI GUIDE'},
            {'type': 'final', 'decision': {...finalDecision, 'reply': 'GEMINI GUIDE'}},
          ]),
          200,
        ));
    final shown = <String>[];
    final decision = await InAppAssistantService(client: client)
        .decideStreaming(message: 'how to', locale: 'en', history: const [], onText: shown.add);
    expect(shown, ['half', '', 'GEMINI GUIDE']);
    expect(decision!.reply, 'GEMINI GUIDE');
  });

  test('text_done says the streamed reply is complete before the final decision', () async {
    // Owner 2026-11-22 (voice 30-40 s late): the app may speak the last sentence while the rest is written.
    final client = MockClient((request) async => http.Response(
          ndjson([
            {'type': 'delta', 'text': 'Long layer cut suits you.'},
            {'type': 'text_done'},
            {'type': 'final', 'decision': {...finalDecision, 'reply': 'Long layer cut suits you.'}},
          ]),
          200,
        ));
    final order = <String>[];
    final decision = await InAppAssistantService(client: client).decideStreaming(
      message: 'haircut for my face',
      locale: 'en',
      history: const [],
      onText: (text) => order.add('text:$text'),
      onTextDone: () => order.add('done'),
    );
    expect(order, ['text:Long layer cut suits you.', 'done']);
    expect(decision!.reply, 'Long layer cut suits you.');
    // A caller without onTextDone is fine.
    final again = await InAppAssistantService(client: client)
        .decideStreaming(message: 'x', locale: 'en', history: const [], onText: (_) {});
    expect(again, isNotNull);
  });

  test('hold = one short line while a live search runs; never part of the answer text', () async {
    // Owner 2026-11-26: a search turn says "let me check" at once instead of 2-3 s of silence.
    final client = MockClient((request) async => http.Response(
          ndjson([
            {'type': 'hold', 'text': 'ఒక్క నిమిషం, చూస్తున్నాను.'},
            {'type': 'delta', 'text': 'Gold is ₹12,500 a gram.'},
            {'type': 'final', 'decision': {...finalDecision, 'reply': 'Gold is ₹12,500 a gram.'}},
          ]),
          200,
          headers: {'content-type': 'application/x-ndjson; charset=utf-8'},
        ));
    final order = <String>[];
    final decision = await InAppAssistantService(client: client).decideStreaming(
      message: 'gold price today',
      locale: 'te',
      history: const [],
      onText: (text) => order.add('text:$text'),
      onHold: (line) => order.add('hold:$line'),
    );
    expect(order, ['hold:ఒక్క నిమిషం, చూస్తున్నాను.', 'text:Gold is ₹12,500 a gram.']);
    expect(decision!.reply, 'Gold is ₹12,500 a gram.');
    // A caller without onHold ignores it.
    final quiet = <String>[];
    await InAppAssistantService(client: client)
        .decideStreaming(message: 'x', locale: 'en', history: const [], onText: quiet.add);
    expect(quiet, ['Gold is ₹12,500 a gram.']);
  });

  test('an older backend without the stream route is asked the plain way', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      paths.add(request.url.path);
      if (request.url.path.endsWith('/stream')) return http.Response('Not Found', 404);
      return http.Response(jsonEncode(finalDecision), 200, headers: {'content-type': 'application/json'});
    });
    final shown = <String>[];
    final decision = await InAppAssistantService(client: client)
        .decideStreaming(message: 'how to', locale: 'en', history: const [], onText: shown.add);
    expect(paths, ['/api/in-app/assistant/stream', '/api/in-app/assistant']);
    expect(shown, isEmpty);
    expect(decision!.action, 'explain_steps');
  });

  test('a plain JSON answer on the stream route is still read', () async {
    final client = MockClient((request) async =>
        http.Response(jsonEncode(finalDecision), 200, headers: {'content-type': 'application/json'}));
    final decision = await InAppAssistantService(client: client)
        .decideStreaming(message: 'how to', locale: 'en', history: const [], onText: (_) {});
    expect(decision!.reply, finalDecision['reply']);
  });

  test('the stream route gets the same request body as the plain route', () async {
    late Map<String, dynamic> body;
    final client = MockClient((request) async {
      body = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(ndjson([
        {'type': 'final', 'decision': finalDecision},
      ]), 200);
    });
    await InAppAssistantService(client: client).decideStreaming(
      message: 'how to',
      locale: 'te',
      history: const [InAppAssistantTurn(role: 'user', text: 'hi')],
      location: 'Vuyyuru',
      onText: (_) {},
    );
    expect(body['message'], 'how to');
    expect(body['location'], 'Vuyyuru');
    expect((body['history'] as List).length, 1);
    expect(body['capabilities'], contains('meaning_tags'));
  });

  test('a server error gives no decision (the app keeps its own flow)', () async {
    final client = MockClient((request) async => http.Response('oops', 500));
    final decision = await InAppAssistantService(client: client)
        .decideStreaming(message: 'how to', locale: 'en', history: const [], onText: (_) {});
    expect(decision, isNull);
  });

  test('a stage event says which real step starts; the answer is unchanged (owner 2026-12-10)', () async {
    final client = MockClient((request) async => http.Response(
          ndjson([
            {'type': 'stage', 'stage': 'web'},
            {'type': 'delta', 'text': '1. Open '},
            {'type': 'stage', 'stage': 'draw'},
            {'type': 'final', 'decision': finalDecision},
          ]),
          200,
        ));
    final stages = <String>[];
    final shown = <String>[];
    final decision = await InAppAssistantService(client: client).decideStreaming(
        message: 'how to', locale: 'en', history: const [], onText: shown.add, onStage: stages.add);
    expect(stages, ['web', 'draw']);
    expect(shown, ['1. Open ']);
    expect(decision!.reply, finalDecision['reply']);
  });
}
