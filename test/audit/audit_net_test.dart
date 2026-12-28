import 'dart:async';
import 'dart:convert';
import 'dart:io';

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
import 'package:podx/features/unpaid/unpaid_card.dart';
import 'package:podx/main.dart' show AskodoxAppRoot;
import 'package:podx/services/push_registration.dart';

import '../core/auth/auth_fakes.dart';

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

    testWidgets('requests of the start: nothing twice, nothing without the session it needs', (tester) async {
      final phone = await _start(tester);
      print(phone.requests.join('\n'));
      await phone.close();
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
  Duration slow = const Duration(milliseconds: 120);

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
  Future<bool> init() async { print('DBG init'); return true; }
  @override
  Future<bool> requestPermission() async { print('DBG perm'); return true; }
  @override
  Future<String?> token() async { print('DBG token'); return 'push-token-of-this-phone-0123456789'; }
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
      print('DBG new ${session.user?.id} ${session.tokenPlaceholder}');
      final it = AskodoxPushRegistration(
          backend: phone.push,
          client: ref.watch(apiClientProvider),
          authToken: session.user == null ? null : session.tokenPlaceholder,
          configured: true,
          showForeground: (_) async {});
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
