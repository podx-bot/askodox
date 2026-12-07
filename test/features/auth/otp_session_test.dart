// Owner 2026-12-07 (production logs): a sign-in code is always checked on the SAME Firebase session as the last
// send. Covered here: Firebase OK, a lost session (invalid-verification-id) -> ONE new code at once with a plain line,
// resend -> the newest session, app resume / app restart between send and verify, the server's "use Firebase"
// answer, and the trace tags that keep the CI emulator and web builds out of real people's sign-in log.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/pending_code.dart';
import 'package:podx/core/auth/phone_auth.dart';
import 'package:podx/core/auth/sms_code_listener.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/auth/presentation/onboarding_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/auth_fakes.dart';

const _newUser = {
  'status': 'verified',
  'app_user_id': 'app-phone-919876543210',
  'token': 'tok-new',
  'returning': false,
  'profile': <String, Object?>{},
};

FakeAuthApi _api({bool firebase = true}) => FakeAuthApi()
  ..on('GET /onboarding/methods',
      (_) => ApiSuccess<Object?>({'firebase_phone_auth': firebase, 'server_otp': false, 'resend_seconds': 45}))
  ..on('POST /onboarding/firebase/verify', (_) => const ApiSuccess<Object?>(_newUser));

/// [freshPrefs] false = the same phone storage as before (an app restart), true = a new phone.
Future<void> _pumpApp(WidgetTester tester, FakeAuthApi api, AskodoxPhoneAuth phoneAuth, {bool freshPrefs = true}) async {
  if (freshPrefs) SharedPreferences.setMockInitialValues({'askodox.locale': 'en'});
  final router = GoRouter(initialLocation: '/onboarding', routes: [
    GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
    GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
  ]);
  await tester.binding.setSurfaceSize(const Size(800, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(api),
      localStoreProvider.overrideWithValue(MemoryLocalStore()),
      askodoxPhoneAuthProvider.overrideWithValue(phoneAuth),
      askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _sendCode(WidgetTester tester, String typed) async {
  await tester.enterText(find.byKey(const ValueKey('mobile-input')), typed);
  await tester.tap(find.byKey(const Key('askodoxSendOtp')));
  await _settle(tester);
}

Future<void> _enterCode(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(const ValueKey('otp-input')), code);
  await _settle(tester);
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

String? _inlineError(WidgetTester tester) {
  final found = find.byKey(const Key('askodoxSignInError'));
  return found.evaluate().isEmpty ? null : tester.widget<Text>(found).data;
}

/// Gives a NEW verification id on every send, like Firebase does.
class _CountingPhoneAuth extends FakePhoneAuth {
  int sends = 0;
  final resendTokens = <int?>[];

  @override
  Future<AskodoxPhoneAuthStart> start(String e164,
      {int? resendToken, void Function(AskodoxPhoneAuthStart event)? onLate}) async {
    started.add(e164);
    resendTokens.add(resendToken);
    lastOnLate = onLate;
    sends++;
    return AskodoxPhoneCodeSent('vid-$sends', 70 + sends);
  }
}

void main() {
  testWidgets('Firebase OK: the code is confirmed on the id of the send, then the server verifies the token',
      (tester) async {
    final api = _api();
    final phone = _CountingPhoneAuth();
    await _pumpApp(tester, api, phone);
    await _sendCode(tester, '9876543210');
    await _enterCode(tester, '123456');
    expect(phone.confirmed, [('vid-1', '123456')]);
    expect(api.to('POST', '/onboarding/firebase/verify'), hasLength(1));
    expect(find.byKey(const ValueKey('name-input')), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('lost session (invalid-verification-id): ONE new code at once, a plain line, then the new id is used',
      (tester) async {
    final api = _api();
    final phone = _CountingPhoneAuth()..confirmError = 'invalid-verification-id';
    await _pumpApp(tester, api, phone);
    await _sendCode(tester, '9876543210');
    await _enterCode(tester, '111111');
    expect(phone.sends, 2, reason: 'a new code went out by itself');
    expect(find.byKey(const ValueKey('otp-input')), findsOneWidget, reason: 'still on the code step, never a dead end');
    expect(find.byKey(const Key('askodoxSignInInfoSnack')), findsOneWidget);
    expect(api.to('POST', '/onboarding/otp/verify'), isEmpty, reason: 'a Firebase code never goes to the server');
    // Lost again: no endless SMS loop -- the person decides, Resend is ready at once.
    await _enterCode(tester, '222222');
    expect(phone.sends, 2);
    expect(_inlineError(tester), contains('Resend OTP'));
    final resend = tester.widget<TextButton>(find.byKey(const Key('askodoxResendOtp')));
    expect(resend.onPressed, isNotNull);
    // With a working session the code from the newest SMS signs in.
    phone.confirmError = null;
    await tester.tap(find.byKey(const Key('askodoxResendOtp')));
    await _settle(tester);
    await _enterCode(tester, '333333');
    expect(phone.confirmed.last, ('vid-3', '333333'));
    expect(find.byKey(const ValueKey('name-input')), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('resend: the newest session (and Firebase resend token) is the one used to verify', (tester) async {
    final phone = _CountingPhoneAuth();
    await _pumpApp(tester, _api(), phone);
    await _sendCode(tester, '9876543210');
    await tester.pump(const Duration(seconds: 46)); // resend countdown
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxResendOtp')));
    await _settle(tester);
    expect(phone.resendTokens, [null, 71], reason: 'the resend carries the first send\'s token');
    await _enterCode(tester, '123456');
    expect(phone.confirmed, [('vid-2', '123456')]);
    await _dispose(tester);
  });

  testWidgets('app goes to the SMS app and comes back: the same session verifies', (tester) async {
    final phone = _CountingPhoneAuth();
    await _pumpApp(tester, _api(), phone);
    await _sendCode(tester, '9876543210');
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await _settle(tester);
    await _enterCode(tester, '123456');
    expect(phone.sends, 1);
    expect(phone.confirmed, [('vid-1', '123456')]);
    await _dispose(tester);
  });

  testWidgets('app closed by Android between send and verify: the code step and its session come back',
      (tester) async {
    final phone = _CountingPhoneAuth();
    await _pumpApp(tester, _api(), phone);
    await _sendCode(tester, '9876543210');
    await _dispose(tester); // the app process ends; the phone storage stays
    final again = _CountingPhoneAuth();
    await _pumpApp(tester, _api(), again, freshPrefs: false);
    expect(find.byKey(const ValueKey('otp-input')), findsOneWidget, reason: 'opens on the code step');
    await _enterCode(tester, '123456');
    expect(again.sends, 0, reason: 'no new SMS needed');
    expect(again.confirmed, [('vid-1', '123456')]);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AskodoxPendingCode.key), isNull, reason: 'deleted once signed in');
    await _dispose(tester);
  });

  testWidgets('Change number forgets the kept session', (tester) async {
    await _pumpApp(tester, _api(), _CountingPhoneAuth());
    await _sendCode(tester, '9876543210');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AskodoxPendingCode.key), isNotNull);
    await tester.tap(find.byKey(const Key('askodoxChangeNumber')));
    await _settle(tester);
    expect(prefs.getString(AskodoxPendingCode.key), isNull);
    await _dispose(tester);
  });

  testWidgets('server says "use Firebase" and Firebase is ready: Google SMS starts at once', (tester) async {
    final api = _api(firebase: false)
      ..on('POST /onboarding/otp/send', (_) => httpError(503, 'Sign-in codes come by Google SMS. Tap Send OTP again.'));
    final phone = _CountingPhoneAuth();
    await _pumpApp(tester, api, phone);
    await _sendCode(tester, '9876543210');
    expect(api.to('POST', '/onboarding/otp/send'), hasLength(1));
    expect(phone.sends, 1);
    expect(find.byKey(const ValueKey('otp-input')), findsOneWidget);
    await _dispose(tester);
  });

  testWidgets('server says "use Firebase" and this build has no Firebase: the plain line, not a raw error',
      (tester) async {
    final api = _api(firebase: false)
      ..on('POST /onboarding/otp/send', (_) => httpError(503, 'Sign-in codes come by Google SMS. Tap Send OTP again.'));
    await _pumpApp(tester, api, FakePhoneAuth(available: false));
    await _sendCode(tester, '9876543210');
    expect(_inlineError(tester), contains('Google SMS'));
    expect(_inlineError(tester), isNot(contains('503')));
    await _dispose(tester);
  });

  test('kept session: expires after 10 minutes, never from the future, broken values ignored', () {
    final sent = DateTime(2026, 12, 7, 10);
    final code = AskodoxPendingCode(e164: '+919876543210', verificationId: 'vid-1', resendToken: 7, sentAt: sent);
    final raw = code.encode();
    expect(AskodoxPendingCode.decode(raw, sent.add(const Duration(minutes: 9)))?.verificationId, 'vid-1');
    expect(AskodoxPendingCode.decode(raw, sent.add(const Duration(minutes: 9)))?.resendToken, 7);
    expect(AskodoxPendingCode.decode(raw, sent.add(const Duration(minutes: 11))), isNull);
    expect(AskodoxPendingCode.decode(raw, sent.subtract(const Duration(minutes: 1))), isNull);
    expect(AskodoxPendingCode.decode('{bad', sent), isNull);
    expect(AskodoxPendingCode.decode('{"e164":"+91","vid":""}', sent), isNull);
    expect(code.resendWaitLeft(45, sent.add(const Duration(seconds: 30))), 15);
    expect(code.resendWaitLeft(45, sent.add(const Duration(minutes: 2))), 0);
  });

  test('trace tags keep the CI emulator and web builds out of real people\'s sign-in log', () {
    expect(askodoxTraceAppTag(1, e2e: true, web: false), 'e2e-1');
    expect(askodoxTraceAppTag(1938, e2e: false, web: true), 'web-1938');
    expect(askodoxTraceAppTag(1, e2e: false, web: false), 'dev-1');
    expect(askodoxTraceAppTag(1938, e2e: false, web: false), '1938');
    expect(askodoxLostSessionCodes, containsAll(['invalid-verification-id', 'session-expired']));
    expect(askodoxLostSessionCodes, isNot(contains('invalid-verification-code')),
        reason: 'a wrong code is the person\'s typo, not a lost session');
  });
}
