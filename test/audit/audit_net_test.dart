import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/auth/phone_auth.dart';
import 'package:podx/core/auth/sms_code_listener.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/core/net/kept_http.dart';
import 'package:podx/core/net/net_quality.dart';
import 'package:podx/core/net/while_in_front.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/flow_asks/flow_ask_card.dart';
import 'package:podx/features/trips/domain/trip_logic.dart' show askodoxTripBegan;
import 'package:podx/features/unpaid/unpaid_card.dart';
import 'package:podx/main.dart' show AskodoxAppRoot;
import 'package:podx/services/push_registration.dart';

import '../core/auth/auth_fakes.dart';

/// The pool of the real app (the tests below put their own in its place).
final pool = AskodoxKeptHttp.newPool;

/// The app and the server (full audit 2026-12-28): nothing is asked for nothing, nothing hangs, nothing asked at the wrong
/// moment.
void main() {
  group('AskodoxWhileInFront: ask again only while the page is in front', () {
    Future<void> leave(WidgetTester tester) async {
      for (final s in const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    Future<void> back(WidgetTester tester) async {
      for (final s in const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    testWidgets('nothing behind other apps, once at once when back, then the pace again', (tester) async {
      var asked = 0;
      final again = AskodoxWhileInFront(const Duration(seconds: 10), () => asked++);
      again.start();
      await tester.pump(const Duration(seconds: 31));
      expect(asked, 3);
      await leave(tester);
      await tester.pump(const Duration(minutes: 10));
      expect(asked, 3, reason: 'the phone is locked: nobody sees the answer');
      await back(tester);
      expect(asked, 4, reason: 'back: asked at once');
      await tester.pump(const Duration(seconds: 11));
      expect(asked, 5);
      again.every = const Duration(minutes: 5);
      await tester.pump(const Duration(minutes: 4));
      expect(asked, 5);
      await tester.pump(const Duration(minutes: 2));
      expect(asked, 6);
      again.stop();
      await tester.pump(const Duration(minutes: 20));
      await leave(tester);
      await back(tester);
      expect(asked, 6);
    });

    testWidgets('a page under another page or on a closed tab asks nothing, and asks at once when seen again', (tester) async {
      final asked = <String>[];
      final nav = GlobalKey<NavigatorState>();
      final tab = ValueNotifier(0);
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: ValueListenableBuilder<int>(
          valueListenable: tab,
          builder: (_, i, __) => Stack(children: [
            for (final n in const [0, 1])
              Offstage(offstage: i != n, child: TickerMode(enabled: i == n, child: _Page(() => asked.add('$n')))),
          ]),
        ),
      ));
      await tester.pump(const Duration(seconds: 9));
      expect(asked, ['0']);
      // A sheet over the page: the page is still seen.
      unawaited(showDialog<void>(context: nav.currentContext!, builder: (_) => const Text('?')));
      await tester.pump(const Duration(seconds: 8));
      expect(asked, ['0', '0']);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      asked.clear();
      // Another page over it.
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold())));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(minutes: 2));
      expect(asked, isEmpty);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(asked, ['0']);
      asked.clear();
      tab.value = 1;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(asked, ['1']);
      await tester.pumpWidget(const SizedBox());
      asked.clear();
      await tester.pump(const Duration(minutes: 2));
      expect(asked, isEmpty);
    });

    testWidgets('a slow answer is not asked a second time; one that never ends is given up', (tester) async {
      var asked = 0;
      final first = Completer<void>();
      final again = AskodoxWhileInFront(const Duration(seconds: 5), () {
        asked++;
        return asked == 1 ? first.future : Future<void>.error('no net');
      });
      again.start(now: true);
      await tester.pump(const Duration(seconds: 50));
      expect(asked, 1);
      await tester.pump(const Duration(seconds: 20));
      expect(asked, greaterThan(2), reason: 'given up after a minute, and an error does not stop the next turn');
      again.stop();
      first.complete();
      await tester.pump();
    });
  });

  testWidgets('something happens while a question is on its way: asked once more right after, not at the next turn', (tester) async {
    // A ride is booked in the very moment the strip on Home asks: that answer still says "no ride", and the next turn is
    // five minutes away.
    final gates = <Completer<void>>[];
    final again = AskodoxWhileInFront(const Duration(minutes: 5), () {
      gates.add(Completer<void>());
      return gates.last.future;
    })
      ..start(now: true);
    again
      ..now()
      ..now();
    await tester.pump(const Duration(seconds: 1));
    expect(gates, hasLength(1), reason: 'never two at the same time');
    gates[0].complete();
    await tester.pump(const Duration(milliseconds: 10));
    expect(gates, hasLength(2));
    gates[1].complete();
    await tester.pump(const Duration(minutes: 4));
    expect(gates, hasLength(2), reason: 'once is enough');
    again.stop();
  });

  group('the whole app at an ordinary start (the saved person is there, the session comes later)', () {
    for (final disk in const [Duration.zero, Duration(milliseconds: 350)]) {
      testWidgets('who am I, what waits for me and push are asked when the session is there (disk ${disk.inMilliseconds} ms)',
          (tester) async {
        final phone = await _start(tester, disk: disk);
        // One question for the staff doors and the new look, and the cards of this person.
        expect(phone.asked('/api/me/tester'), 1);
        expect(phone.asked('/api/me/flow-asks'), 1);
        expect(phone.asked('/api/pos/me/unpaid'), 1);
        expect(phone.queries('/api/me/flow-asks').single['lang'], 'en');
        expect(askodoxEarlyAccessFull, isTrue, reason: 'a staff number is staff in the app');
        expect(AskodoxUnpaid.instance.asks, hasLength(1));
        expect(askodoxFlowAsks.value, hasLength(1));
        // Push: this phone is registered and a message that comes while the app is open is heard.
        expect(phone.asked('/api/me/push-token'), 1);
        expect(phone.push.listening, isTrue);
        for (final r in phone.requests) {
          printOnFailure(r);
        }
        await phone.close();
      });
    }

    testWidgets('left for ten minutes: nothing is asked; back: each thing once, and "who am I" not again so soon', (tester) async {
      final phone = await _start(tester);
      expect(phone.requests.where((r) => r.contains('/api/me/') && r.contains('no session')), isEmpty);
      for (final path in ['/api/me/tester', '/api/me/session', '/api/me/flow-asks', '/api/orders/mine', '/api/me/push-token']) {
        expect(phone.asked(path), 1, reason: path);
      }
      phone.leave();
      await phone.run(const Duration(seconds: 1));
      phone.seen.clear();
      phone.requests.clear();
      await tester.pump(const Duration(minutes: 5));
      await tester.pump(const Duration(minutes: 5));
      expect(phone.requests, isEmpty, reason: 'it was 40 questions in ten minutes, from every phone');
      phone.back();
      await phone.run(const Duration(seconds: 3));
      for (final path in ['/api/orders/mine', '/api/orders/incoming', '/api/me/inbox', '/api/me/flow-asks', '/api/pos/me/unpaid']) {
        expect(phone.asked(path), 1, reason: path);
      }
      expect(phone.asked('/api/me/tester'), 0);
      await phone.close();
    });

    testWidgets('open and nothing going on: rides are asked for as often as the server says, not every 15 seconds', (tester) async {
      final phone = await _start(tester);
      final before = phone.asked('/api/dispatch/me');
      expect(before, 1);
      await phone.run(const Duration(minutes: 4));
      expect(phone.asked('/api/dispatch/me'), before);
      expect(phone.asked('/api/orders/mine'), 1);
      // Something was booked on this phone: looked at now.
      askodoxTripBegan.value++;
      await phone.run(const Duration(seconds: 1));
      expect(phone.asked('/api/dispatch/me'), before + 1);
      // An older server says nothing: as before.
      phone.rideAgain = 0;
      askodoxTripBegan.value++;
      await phone.run(const Duration(seconds: 46));
      expect(phone.asked('/api/dispatch/me'), before + 5);
      await phone.close();
    });

    testWidgets('a push message is shown once, also after the session was renewed', (tester) async {
      final phone = await _start(tester);
      final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxAppRoot)));
      final first = container.read(askodoxPushRegistrationProvider);
      expect(first.lastState, AskodoxPushState.registered);
      unawaited(container.read(authSessionProvider.notifier).replaceToken('tok-new'));
      await phone.run(const Duration(seconds: 2));
      expect(identical(container.read(askodoxPushRegistrationProvider), first), isFalse);
      expect(phone.asked('/api/me/push-token'), 2, reason: 'the server ties the phone to the new session');
      phone.push.messages.add(const AskodoxPushMessage(id: 'm1', title: 'New order', body: '2 tea'));
      await phone.run(const Duration(milliseconds: 300));
      expect(phone.shown, ['New order']);
      await phone.close();
    });

    testWidgets('signed out: the last person\'s cards are gone and nothing is asked in their name', (tester) async {
      final phone = await _start(tester);
      expect(AskodoxUnpaid.instance.asks, isNotEmpty);
      final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxAppRoot)));
      phone.seen.clear();
      unawaited(container.read(authSessionProvider.notifier).logout());
      await phone.run(const Duration(minutes: 2));
      expect(AskodoxUnpaid.instance.asks, isEmpty);
      expect(askodoxFlowAsks.value, isEmpty);
      expect(phone.asked('/api/pos/me/unpaid') + phone.asked('/api/me/flow-asks') + phone.asked('/api/me/tester'), 0);
      await phone.close();
    });
  });

  test('a page asks the server again only through AskodoxWhileInFront', () {
    // These look at the phone itself (its own files, sensors, frame times), never at the server.
    const own = {'companion_performance_panel.dart', 'unload_live.dart', 'extra_tools_screens.dart', 'eyes_helper_phone.dart'};
    final bare = RegExp(r'Timer\.periodic\(.*_(load|refresh|refreshJob|poll|look|check|read)\(');
    final found = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !own.contains(f.uri.pathSegments.last))
          for (final line in f.readAsLinesSync())
            if (bare.hasMatch(line)) '${f.path}: ${line.trim()}',
    ];
    expect(found, isEmpty, reason: 'use lib/core/net/while_in_front.dart: a bare timer goes on behind other apps and with the phone locked');
  });

  group('one request (RestApiClient)', () {
    final base = Uri.parse('https://example.invalid');
    http.Client streaming(Future<http.StreamedResponse> Function(http.BaseRequest r) answer) =>
        MockClient.streaming((r, body) async {
          await body.drain<void>();
          return answer(r);
        });
    http.StreamedResponse text(String body, {int code = 200, String type = 'application/json'}) =>
        http.StreamedResponse(Stream.value(utf8.encode(body)), code, headers: {'content-type': type});

    testWidgets('a net that stops in the middle of an answer ends the wait; a slow answer that keeps coming is not cut',
        (tester) async {
      final dead = StreamController<List<int>>()..add(utf8.encode('{"items":['));
      var let = false;
      dead.onCancel = () => let = true;
      var api = RestApiClient(baseUrl: base, httpClient: streaming((_) async => http.StreamedResponse(dead.stream, 200)));
      ApiResult<Object?>? out;
      unawaited(api.get<Object?>('/items', options: const ApiRequestOptions(timeout: Duration(seconds: 5))).then((v) => out = v));
      await tester.pump(const Duration(seconds: 4));
      expect(out, isNull);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect((out! as ApiError<Object?>).failure.type, ApiFailureType.timeout);
      expect(let, isTrue, reason: 'the dead connection is let go');

      Stream<List<int>> slow() async* {
        for (final part in ['{"n":', '1', '2', '3', '}']) {
          await Future<void>.delayed(const Duration(seconds: 3));
          yield utf8.encode(part);
        }
      }

      api = RestApiClient(baseUrl: base, httpClient: streaming((_) async => http.StreamedResponse(slow(), 200)));
      out = null;
      unawaited(api.get<Object?>('/items', options: const ApiRequestOptions(timeout: Duration(seconds: 5))).then((v) => out = v));
      for (var i = 0; i < 18; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect((out! as ApiSuccess<Object?>).data, {'n': 123});
    });

    test('the same question at the same moment is asked once; each asker has its own copy; a change ends the sharing', () async {
      final asked = <String>[];
      final gates = <Completer<void>>[];
      final api = RestApiClient(
          baseUrl: base,
          httpClient: streaming((r) async {
            asked.add('${r.method} ${r.url.path}?${r.url.query} ${r.headers['Authorization'] ?? ''}');
            if (r.method == 'GET') {
              final gate = Completer<void>();
              gates.add(gate);
              await gate.future;
            }
            return text('{"shops":["a"]}');
          }));
      ApiRequestOptions who(String token) => ApiRequestOptions(authToken: token);
      final first = api.get<Map<String, Object?>>('/shops', options: who('t1'));
      final second = api.get<Map<String, Object?>>('/shops', options: who('t1'));
      final other = api.get<Map<String, Object?>>('/shops', options: who('t2'));
      final query = api.get<Map<String, Object?>>('/shops', options: const ApiRequestOptions(authToken: 't1', query: {'q': 'x'}));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(asked, hasLength(3), reason: 'another person and another question are asked for themselves: $asked');
      // Something is saved while the answer is on its way: who asks now must not get the old state.
      await api.post<Object?>('/shops', body: const {'name': 'b'}, options: who('t1'));
      final after = api.get<Map<String, Object?>>('/shops', options: who('t1'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(asked, hasLength(5));
      for (final gate in gates) {
        gate.complete();
      }
      final one = (await first as ApiSuccess<Map<String, Object?>>).data;
      final two = (await second as ApiSuccess<Map<String, Object?>>).data;
      await Future.wait([other, query, after]);
      expect(one, two);
      (one['shops']! as List).add('mine');
      expect(two['shops'], ['a'], reason: 'one page changing its list changes nobody else\'s');
      // Answered: nothing is kept.
      gates.clear();
      final again = api.get<Map<String, Object?>>('/shops', options: who('t1'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(asked, hasLength(6));
      gates.single.complete();
      await again;
    });

    test('Telugu words arrive whole, in small and in big answers, and a broken answer is an error', () async {
      var body = '{"name":"టీ షాపు"}';
      final api = RestApiClient(baseUrl: base, httpClient: streaming((_) async => text(body)));
      expect((await api.get<Object?>('/a') as ApiSuccess<Object?>).data, {'name': 'టీ షాపు'});
      final big = [for (var i = 0; i < 9000; i++) {'id': i, 'name': 'అల్లం టీ $i'}];
      body = jsonEncode({'items': big});
      expect(utf8.encode(body).length, greaterThan(200 * 1024));
      final all = (await api.get<Map<String, Object?>>('/b') as ApiSuccess<Map<String, Object?>>).data['items']! as List;
      expect(all, hasLength(9000));
      expect(all.last, {'id': 8999, 'name': 'అల్లం టీ 8999'});
      body = '{"items":[';
      expect((await api.get<Object?>('/c') as ApiError<Object?>).failure.type, ApiFailureType.server);
      body = '';
      expect((await api.get<Object?>('/d') as ApiSuccess<Object?>).data, isNull);
    });

    test('time by size: an ordinary question keeps its limit, a photo gets a minute and more', () {
      const own = Duration(seconds: 20);
      expect(askodoxSendTime(own, 900), own);
      expect(askodoxSendTime(own, 300 * 1024), const Duration(seconds: 66));
      expect(askodoxSendTime(own, 10 * 1024 * 1024), greaterThan(const Duration(minutes: 4)));
      expect(askodoxSendTime(const Duration(seconds: 90), 300 * 1024), const Duration(seconds: 96), reason: 'never shorter');
    });

    testWidgets('a photo that needs 45 seconds on a slow line is not given up after 15', (tester) async {
      final api = RestApiClient(
          baseUrl: base,
          httpClient: streaming((r) async {
            await Future<void>.delayed(const Duration(seconds: 45));
            return text(r.url.path == '/file' ? '{"url":"https://example.invalid/x"}' : '{"ok":true}');
          }));
      final done = <String, Object?>{};
      unawaited(api.post<Object?>('/photo', body: {'data': 'x' * (400 * 1024)}).then((v) => done['photo'] = v));
      unawaited(api.upload('/file', bytes: List.filled(400 * 1024, 1), fileName: 'a.jpg').then((v) => done['file'] = v));
      unawaited(api.post<Object?>('/words', body: const {'a': 1}).then((v) => done['words'] = v));
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(done['photo'], isA<ApiSuccess<Object?>>());
      expect(done['file'], isA<ApiSuccess<Uri>>());
      expect((done['words']! as ApiError<Object?>).failure.type, ApiFailureType.timeout);
    });
  });

  group('the kept connection', () {
    setUp(AskodoxKeptHttp.reset);
    tearDown(() {
      AskodoxKeptHttp.reset();
      AskodoxKeptHttp.newPool = pool;
    });

    test('one for all questions; closing it closes nothing; a broken one is replaced', () async {
      var made = 0, broken = false;
      AskodoxKeptHttp.newPool = () {
        made++;
        return MockClient((r) async => broken ? throw http.ClientException('gone') : http.Response('{}', 200));
      };
      final url = Uri.parse('https://example.invalid/health');
      await askodoxKeptHttp.get(url);
      askodoxKeptHttp.close();
      await askodoxKeptHttp.get(url);
      expect(made, 1);
      broken = true;
      await expectLater(askodoxKeptHttp.get(url), throwsA(isA<http.ClientException>()));
      broken = false;
      await askodoxKeptHttp.get(url);
      expect(made, 2);
    });

    test('warm: one small question, and none when a connection was used a moment ago', () async {
      final paths = <String>[];
      AskodoxKeptHttp.newPool = () => MockClient((r) async {
            paths.add(r.url.path);
            return http.Response('{}', 200);
          });
      final base = Uri.parse('https://example.invalid');
      AskodoxKeptHttp.warm(base);
      expect(paths, isEmpty, reason: 'only the real app switches it on');
      AskodoxKeptHttp.warms = true;
      addTearDown(() => AskodoxKeptHttp.warms = false);
      AskodoxKeptHttp.warm(base);
      AskodoxKeptHttp.warm(base);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(paths, ['/health']);
    });
  });

  group('no question without a limit', () {
    tearDown(() {
      AskodoxKeptHttp.reset();
      AskodoxKeptHttp.newPool = pool;
    });

    test('a video for WhatsApp: written to the disk; a net that stops is an end; an error page is never a video', () async {
      final folder = Directory.systemTemp.createTempSync('net_fetch');
      addTearDown(() => folder.deleteSync(recursive: true));
      final to = File('${folder.path}/v.mp4'), from = Uri.parse('https://example.invalid/v.mp4');
      late http.StreamedResponse Function() answer;
      AskodoxKeptHttp.newPool = () => MockClient.streaming((r, body) async => answer());

      answer = () => http.StreamedResponse(Stream.fromIterable([[1, 2], [3]]), 200);
      await askodoxFetchTo(to, from);
      expect(to.readAsBytesSync(), [1, 2, 3]);

      final dead = StreamController<List<int>>()..add([1, 2]);
      answer = () => http.StreamedResponse(dead.stream, 200);
      await expectLater(askodoxFetchTo(to, from, quiet: const Duration(milliseconds: 60)), throwsA(isA<TimeoutException>()));

      answer = () => http.StreamedResponse(Stream.value(utf8.encode('{"detail":"gone"}')), 404);
      await expectLater(askodoxFetchTo(to, from), throwsA(isA<http.ClientException>()));
    });

    test('every question made without the shared client says how long it waits', () {
      final call = RegExp(r'\bhttp\s*\.(get|post|put|patch|delete)\([^;]*;');
      final found = [
        for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
          if (f.path.endsWith('.dart'))
            for (final m in call.allMatches(f.readAsStringSync()))
              // The report of a broken page goes by itself: nobody waits for it.
              if (!m[0]!.contains('.timeout(') && !f.path.endsWith('build_error_view.dart')) '${f.path}: ${m[0]!.split('\n').first}',
      ];
      expect(found, isEmpty, reason: 'on a net that has just gone the page works for ever');
    });
  });

  group('the net watcher', () {
    test('no net: every 5 s for a minute, then every 30 s; slow every 10 s; good every 2 minutes', () {
      List<int> due(AskodoxNet net) => [for (var t = 1; t <= 60; t++) if (askodoxNetCheckDue(net, t, sameFor: t)) t * 5];
      expect(due(AskodoxNet.offline).where((s) => s <= 60), hasLength(12));
      expect(due(AskodoxNet.offline).where((s) => s > 60), [90, 120, 150, 180, 210, 240, 270, 300]);
      expect(due(AskodoxNet.slow).take(3), [10, 20, 30]);
      expect(due(AskodoxNet.good), [120, 240]);
    });

    testWidgets('nothing while the phone is locked; an answer to the app takes "No internet" away', (tester) async {
      final net = AskodoxNetQuality.instance;
      int? ms;
      var looked = 0;
      net.start(() async {
        looked++;
        return ms;
      });
      await tester.pump(const Duration(seconds: 30));
      expect(net.state.value, AskodoxNet.offline);
      for (final s in const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      final before = looked;
      await tester.pump(const Duration(minutes: 10));
      expect(looked, before);
      for (final s in const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump();
      expect(looked, greaterThan(before));
      ms = 100;
      net.heard();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 11));
      expect(net.state.value, AskodoxNet.good);
      net.reset();
    });

    test('one connection for the readings of a slow net; a new one after a failure', () async {
      var opened = 0, fail = false;
      final probe = askodoxHealthProbe(Uri.parse('https://example.invalid'), open: () {
        opened++;
        return MockClient((_) async => fail ? throw http.ClientException('no net') : http.Response('{}', 200));
      });
      expect(await probe(), isNotNull);
      expect(await probe(), isNotNull);
      expect(opened, 1);
      fail = true;
      expect(await probe(), isNull);
      fail = false;
      expect(await probe(), isNotNull);
      expect(opened, 3, reason: 'the second try and the reading after it each on a new one');
    });
  });
}

/// The whole app over a pretend server that counts what it is asked.
class _Phone {
  _Phone(this.tester);
  final WidgetTester tester;
  final requests = <String>[];
  final seen = <http.Request>[];
  final push = _Push();
  final shown = <String>[];
  Duration slow = const Duration(milliseconds: 120);

  /// What the server says about asking for rides again; 0 = an older server says nothing.
  int rideAgain = 300;

  int asked(String path) => seen.where((r) => r.url.path == path).length;
  List<Map<String, String>> queries(String path) =>
      [for (final r in seen) if (r.url.path == path) r.url.queryParameters];

  Future<http.Response> answer(http.Request r) async {
    seen.add(r);
    requests.add('${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}'
        '${r.headers['Authorization'] == null ? '  (no session)' : ''}');
    await Future<void>.delayed(slow);
    final body = switch (r.url.path) {
      '/api/me/tester' => {'staff': true, 'new_look': false},
      '/api/me/session' => {'valid': true, 'issued_at': DateTime.now().millisecondsSinceEpoch ~/ 1000},
      '/api/me/flow-asks' => {
          'asks': [
            {'flow': 'shop', 'subject': 'b1', 'step': 'items', 'key': 'x', 'route': '/pos', 'group': 'shop', 'text': 'Add items'}
          ],
          'checklist': <Object?>[],
        },
      '/api/pos/me/unpaid' => {
          'keeper': true,
          'asks': [
            {'id': 'u1', 'business_id': 'b1', 'amount_paise': 5000}
          ],
        },
      '/api/pos/businesses' => {
          'businesses': [
            {'id': 'b1', 'name': 'Tea shop', 'my_role': 'owner', 'template': 'restaurant'}
          ]
        },
      '/api/dispatch/me' => {'trip': null, 'offers': <Object?>[], 'driving': <Object?>[], if (rideAgain > 0) 'again_s': rideAgain},
      '/api/me/interview' => {'status': 'done', 'turns': <Object?>[]},
      '/health' => {'status': 'ok'},
      _ => <String, Object?>{},
    };
    return http.Response(jsonEncode(body), 200, headers: const {'content-type': 'application/json'});
  }

  Future<void> run(Duration time) async {
    for (var t = Duration.zero; t < time; t += const Duration(milliseconds: 100)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  void life(List<AppLifecycleState> states) => states.forEach(tester.binding.handleAppLifecycleStateChanged);
  void leave() => life(const [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]);
  void back() => life(const [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]);

  Future<void> close() async {
    AskodoxNetQuality.instance.reset();
    AskodoxUnpaid.instance.reset();
    askodoxFlowAsks.value = const [];
    askodoxEarlyAccessFull = false;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }
}

class _Push implements AskodoxPushBackend {
  final messages = StreamController<AskodoxPushMessage>.broadcast();
  bool get listening => messages.hasListener;
  @override
  Future<bool> init() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<String?> token() async => 'push-token-of-this-phone-0123456789';
  @override
  Stream<String> get tokenRefresh => const Stream.empty();
  @override
  Stream<AskodoxPushMessage> get foregroundMessages => messages.stream;
  @override
  Stream<AskodoxPushMessage> get openedMessages => const Stream.empty();
  @override
  Future<AskodoxPushMessage?> initialMessage() async => null;
  @override
  Future<void> deleteToken() async {}
  @override
  Future<String?> installationId() async => null;
}

/// The phone's own storage: the saved person is there, never the token; writing takes [slow].
class _Disk extends MemoryLocalStore {
  _Disk(this.slow) {
    unawaited(super.write(
        LocalKeys.session,
        AuthSession(
          user: const AuthUser(id: 'phone-919876543210', role: UserRole.buyer, displayName: 'Asha K'),
          status: AuthStatus.loggedIn,
          expiresAt: DateTime.now().add(const Duration(days: 20)),
        ).toJson()));
  }
  final Duration slow;
  @override
  Future<void> write(String key, Object? value) async {
    await Future<void>.delayed(slow);
    await super.write(key, value);
  }
}

Future<_Phone> _start(WidgetTester tester, {Duration disk = Duration.zero, Duration wait = const Duration(seconds: 12)}) async {
  final phone = _Phone(tester);
  askodoxApplyOwnerUi();
  AskodoxStartupHint.onboardingComplete = false;
  SharedPreferences.setMockInitialValues(const {
    'askodox.locale': 'en',
    'askodox.onboarding.complete': true,
    'askodox.profile.mobile': '919876543210',
    'askodox.profile.name': 'Asha K',
    'askodox.auth.token': 'tok-old',
    'askodox.payvoice.first.v1': '{"done_at":"2026-12-20T00:00:00"}',
  });
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final onError = FlutterError.onError; // the test font is wide: overflow stripes are not what is asked here
  FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : onError?.call(d);
  addTearDown(() => FlutterError.onError = onError);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.askodox.app/payment_alerts'),
      (call) async => switch (call.method) {
            'status' => <String, Object?>{'listenerDeclared': true, 'listenerAllowed': true, 'personalEnabled': true, 'batteryUnrestricted': true},
            _ => null,
          });
  // A phone answers every native question; without this the test waits for the real one for ever.
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('com.askodox.app/device'), (_) async => null);
  final base = Uri.parse('https://example.invalid');
  await tester.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [
    appConfigProvider.overrideWithValue(
        AppConfig.fromEnvironment(const {'API_BASE_URL': 'https://example.invalid', 'BACKEND_PROVIDER': 'rest'})),
    apiClientProvider.overrideWithValue(RestApiClient(baseUrl: base, httpClient: MockClient(phone.answer))),
    localStoreProvider.overrideWithValue(_Disk(disk)),
    askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
    askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
    askodoxPushRegistrationProvider.overrideWith((ref) {
      final session = ref.watch(authSessionProvider);
      final it = AskodoxPushRegistration(
          backend: phone.push,
          client: ref.watch(apiClientProvider),
          authToken: session.user == null ? null : session.tokenPlaceholder,
          configured: true,
          showForeground: (m) async => phone.shown.add(m.title));
      ref.onDispose(it.dispose);
      return it;
    }),
  ], child: const AskodoxAppRoot()));
  await phone.run(wait);
  return phone;
}

class _Page extends StatefulWidget {
  const _Page(this.ask);
  final void Function() ask;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  late final _again = AskodoxWhileInFront(const Duration(seconds: 8), widget.ask, page: this);

  @override
  void initState() {
    super.initState();
    _again.start();
  }

  @override
  void dispose() {
    _again.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox(width: 10, height: 10);
}
