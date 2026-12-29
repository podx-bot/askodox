// The first seconds belong to Home (audit 2026-12-28, APPSPEED-9): the staff mark, Test Mode and the payment wordings are asked some
// seconds later, the customers' requests once for Home and the updates feed. What the phone knew last time is right from the start.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/diagnostics/test_mode.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/after_start.dart';
import 'package:podx/features/growth/application/leads_feed.dart';
import 'package:podx/features/notifications/application/askodox_notifications.dart';
import 'package:podx/features/staff/askodox_staff_access.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends AuthController {
  _Auth(super.manager, {required bool here}) {
    if (here) back('t1');
  }
  void back(String token) => state = AuthSession(
      user: const AuthUser(id: 'app-phone-9000000001', role: UserRole.buyer, displayName: 'T'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: token,
      expiresAt: DateTime.now().add(const Duration(days: 1)));
}

class _Server extends MockApiClient {
  final asked = <String>[];
  bool net = true, staff = true, testing = true;
  List<String> leads = const ['r1'];

  int times(String path) => asked.where((p) => p == path).length;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    asked.add(path);
    if (!net) return ApiError<T>(const ApiFailure(ApiFailureType.network));
    return ApiSuccess<T>(switch (path) {
      '/api/staff/me' => {'staff': staff},
      '/api/me/test-mode' => {'enabled': testing, 'allowed': staff, 'expires_at': '2999-01-01T00:00:00+00:00'},
      '/deals/leads' => {'leads': [for (final id in leads) {'request_id': id, 'lead_message': 'AC repair'}]},
      _ => <String, Object?>{},
    } as T);
  }
}

void main() {
  late _Server server;
  late _Auth auth;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    AskodoxAfterStart.reset();
    AskodoxAfterStart.waits = true;
  });
  tearDown(() {
    AskodoxAfterStart.reset();
    AskodoxAfterStart.waits = false;
    AskodoxTestLog.instance.configure(on: false, sink: null);
  });

  ProviderContainer start({bool here = true}) {
    final box = ProviderContainer(overrides: [
      appConfigProvider.overrideWithValue(AppConfig.fromEnvironment({'BACKEND_PROVIDER': 'rest', 'API_BASE_URL': 'https://api.test'})),
      apiClientProvider.overrideWithValue(server),
      authSessionProvider.overrideWith((ref) => auth = _Auth(ref.watch(sessionManagerProvider), here: here)),
    ]);
    addTearDown(box.dispose);
    return box;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  testWidgets('a phone nobody knows yet: asked five seconds after Home is drawn, never before', (tester) async {
    final box = start();
    box.listen(askodoxIsStaffProvider, (_, __) {});
    box.listen(askodoxTestModeProvider, (_, __) {});
    AskodoxAfterStart.homeDrawn();
    await tester.pump(const Duration(seconds: 4));
    await settle(tester);
    expect(server.asked, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(server.asked..sort(), ['/api/me/test-mode', '/api/staff/me']);
    expect(box.read(askodoxIsStaffProvider).valueOrNull, isTrue);
    expect(box.read(askodoxTestModeProvider).enabled, isTrue);
    AskodoxTestLog.instance.configure(on: false);
  });

  testWidgets('a staff phone in a running test: both are right from the first moment, and corrected by the answer', (tester) async {
    SharedPreferences.setMockInitialValues({
      askodoxStaffMarkKey: true,
      askodoxTestModeLastKey: jsonEncode({'enabled': true, 'allowed': true, 'expires_at': '2999-01-01T00:00:00+00:00'}),
    });
    server
      ..staff = false
      ..testing = false;
    final box = start();
    box.listen(askodoxIsStaffProvider, (_, __) {});
    box.listen(askodoxTestModeProvider, (_, __) {});
    AskodoxAfterStart.homeDrawn();
    await settle(tester);
    expect(server.asked, isEmpty);
    expect(box.read(askodoxIsStaffProvider).valueOrNull, isTrue);
    expect(box.read(askodoxTestModeProvider).enabled, isTrue);
    expect(AskodoxTestLog.instance.enabled, isTrue, reason: 'an error in the first seconds is in the test too');
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(box.read(askodoxIsStaffProvider).valueOrNull, isFalse);
    expect(box.read(askodoxTestModeProvider).enabled, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(askodoxStaffMarkKey), isFalse);
    expect(prefs.getString(askodoxTestModeLastKey), contains('"enabled":false'));
    expect(askodoxIsAccountKey(askodoxStaffMarkKey) && askodoxIsAccountKey(askodoxTestModeLastKey), isTrue,
        reason: 'never the next account\'s');
  });

  testWidgets('a test that ran out is not taken up again; no net keeps the staff mark', (tester) async {
    SharedPreferences.setMockInitialValues({
      askodoxStaffMarkKey: true,
      askodoxTestModeLastKey: jsonEncode({'enabled': true, 'allowed': true, 'expires_at': '2020-01-01T00:00:00+00:00'}),
    });
    server.net = false;
    final box = start();
    box.listen(askodoxIsStaffProvider, (_, __) {});
    box.listen(askodoxTestModeProvider, (_, __) {});
    AskodoxAfterStart.homeDrawn();
    await settle(tester);
    expect(box.read(askodoxTestModeProvider).enabled, isFalse);
    expect(box.read(askodoxTestModeProvider).allowed, isTrue);
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    expect(server.times('/api/staff/me'), 1);
    expect(box.read(askodoxIsStaffProvider).valueOrNull, isTrue);
  });

  testWidgets('who needs the staff mark now (a shared link, the profile) does not wait', (tester) async {
    final box = start();
    AskodoxAfterStart.homeDrawn();
    final staff = box.read(askodoxIsStaffProvider.future);
    AskodoxAfterStart.now();
    await settle(tester);
    expect(await staff, isTrue);
  });

  test('customers\' requests: one question for Home and the updates feed, and Home sees a later one', () async {
    SharedPreferences.setMockInitialValues({'askodox.updates.seen.v1': '{}'});
    final box = start(here: false);
    box.listen(askodoxLeadsFeedProvider, (_, __) {});
    unawaited(box.read(askodoxLeadsFeedProvider.notifier).load(within: askodoxLeadsWithin)); // Home, before the session is back
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(server.times('/deals/leads'), 0);
    auth.back('t1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await box.read(askodoxLeadsFeedProvider.notifier).load(within: askodoxLeadsWithin);
    await box.read(askodoxUpdateNotifierProvider).check();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(server.times('/deals/leads'), 1);
    expect(box.read(askodoxLeadsFeedProvider).single.requestId, 'r1');
    auth.back('t2'); // the session is renewed: the box on Home does not go away
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(box.read(askodoxLeadsFeedProvider), hasLength(1));
    server.leads = const ['r1', 'r2'];
    await askodoxReadUpdatesForTest(box);
    expect(box.read(askodoxLeadsFeedProvider), hasLength(2), reason: 'the Updates page asked again: Home has it too');
  });

  test('notifications off: Home still gets the requests; no net keeps what it shows and disturbs nobody', () async {
    SharedPreferences.setMockInitialValues({});
    final box = start();
    box.listen(askodoxLeadsFeedProvider, (_, __) {});
    await box.read(askodoxNotificationSettingsProvider.notifier).setEnabled(false);
    expect(await box.read(askodoxUpdateNotifierProvider).check(), 0);
    expect(server.asked, ['/deals/leads']);
    expect(box.read(askodoxLeadsFeedProvider), hasLength(1));
    server.net = false;
    final other = start();
    await other.read(askodoxNotificationSettingsProvider.notifier).setEnabled(false);
    expect(await other.read(askodoxUpdateNotifierProvider).check(), 0);
    await askodoxReadUpdatesForTest(box);
    expect(box.read(askodoxLeadsFeedProvider), hasLength(1));
  });
}

/// The Updates page opens.
Future<void> askodoxReadUpdatesForTest(ProviderContainer box) async {
  final sub = box.listen(askodoxUpdatesProvider, (_, __) {});
  await box.read(askodoxUpdatesProvider.future);
  sub.close();
}
