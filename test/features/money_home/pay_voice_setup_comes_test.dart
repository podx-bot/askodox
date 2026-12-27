import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/app.dart';
import 'package:podx/main.dart' show AskodoxAppRoot;
import 'package:podx/config/router/app_router.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/phone_auth.dart';
import 'package:podx/core/auth/sms_code_listener.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/net/net_quality.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/eye_bar.dart' show askodoxEyeWatchOn;
import 'package:podx/features/money_home/pay_voice_first_logic.dart';
import 'package:podx/features/money_home/pay_voice_memory.dart';
import 'package:podx/features/pos/data/payment_history_keep.dart' show askodoxPayAlertsForget;
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:podx/core/auth/sign_out.dart' show askodoxAccountScopedKeys;
import 'package:podx/features/signup_interview/interview_logic.dart' show askodoxSignupInterviewOn;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/auth_fakes.dart';

/// Owner 2026-12-27 ("the payment sound comes only on my staff phone, not on the outside phone"): an ordinary phone was
/// never asked for the two things a payment voice needs. These run the WHOLE app with its real router, as it starts.
const _channel = MethodChannel('com.askodox.app/payment_alerts');

/// A new phone: nothing switched on, no permission yet.
final _fresh = <String, Object?>{
  'listenerDeclared': true,
  'listenerAllowed': false,
  'personalEnabled': false,
  'enabled': false,
  'batteryUnrestricted': false,
  'autostartPage': false,
  'maker': 'samsung',
};

final _healthy = {..._fresh, 'listenerAllowed': true, 'personalEnabled': true, 'batteryUnrestricted': true};

/// What a phone keeps of a person who signed in on an earlier day.
void _signedInBefore([Map<String, Object> more = const {}]) => SharedPreferences.setMockInitialValues({
      'askodox.locale': 'en',
      'askodox.onboarding.complete': true,
      'askodox.profile.mobile': '919876543210',
      'askodox.profile.name': 'Asha K',
      'askodox.auth.token': 'tok-old',
      ...more,
    });

/// The app opened the way a phone opens it: main.dart's own first widget, nobody signs in.
Future<void> _open(WidgetTester tester, FakeAuthApi api, {int frames = 60, List<Override> more = const []}) async {
  AskodoxStartupHint.onboardingComplete = false;
  AskodoxStartupHint.checkInterview = false;
  AskodoxStartupHint.checkPayVoice = false;
  await tester.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [
    apiClientProvider.overrideWithValue(api),
    localStoreProvider.overrideWithValue(MemoryLocalStore()),
    askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
    askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
    ...more,
  ], child: const AskodoxAppRoot()));
  await _frames(tester, frames);
}

void _phone(Map<String, Object?> status) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    .setMockMethodCallHandler(_channel, (call) async => switch (call.method) {
          'status' => status,
          'joinShop' => true,
          _ => null,
        });

FakeAuthApi _server({bool returning = false, String interview = 'none'}) => FakeAuthApi()
  ..on('GET /onboarding/methods',
      (_) => const ApiSuccess<Object?>({'firebase_phone_auth': false, 'server_otp': true, 'resend_seconds': 45}))
  ..on('POST /onboarding/otp/send',
      (_) => const ApiSuccess<Object?>({'status': 'sent', 'channel': 'sms', 'resend_after_seconds': 45}))
  ..on(
      'POST /onboarding/otp/verify',
      (_) => ApiSuccess<Object?>(<String, Object?>{
            'status': 'verified',
            'app_user_id': 'app-phone-919876543210',
            'token': 'tok-new',
            'returning': returning,
            'profile': returning ? const {'name': 'Ravi', 'language': 'en', 'roles': ['buyer']} : const <String, Object?>{},
          }))
  ..on('GET /api/me/interview', (_) => ApiSuccess<Object?>({'status': interview, 'turns': const <Object?>[]}))
  ..on('GET /api/pos/businesses', (_) => const ApiSuccess<Object?>({'businesses': <Object?>[]}));

void _asInTheRealApp(WidgetTester tester) {
  askodoxApplyOwnerUi();
  askodoxPayVoiceFirstOn = true;
  askodoxSignupInterviewOn = true;
  askodoxEyeWatchOn = true;
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final onError = FlutterError.onError; // the test font is wide: overflow stripes are not what is asked here
  FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : onError?.call(d);
  addTearDown(() {
    FlutterError.onError = onError;
    askodoxPayVoiceFirstOn = false;
    askodoxSignupInterviewOn = false;
    askodoxEyeWatchOn = false;
    AskodoxStartupHint.onboardingComplete = false;
    AskodoxStartupHint.justOnboarded = false;
    AskodoxStartupHint.signedInNow = false;
    askodoxStaffVoicesJoining = null;
    askodoxAutoJoinStaffVoices = false;
    AskodoxStartupHint.checkInterview = false;
    AskodoxStartupHint.checkPayVoice = false;
  });
}

Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

ProviderContainer _container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(PodxApp)));

String _page(WidgetTester tester) =>
    _container(tester).read(appRouterProvider).routerDelegate.currentConfiguration.uri.toString();

Future<void> _signUp(WidgetTester tester, FakeAuthApi api, {bool returning = false}) async {
  await tester.pumpWidget(ProviderScope(overrides: [
    apiClientProvider.overrideWithValue(api),
    localStoreProvider.overrideWithValue(MemoryLocalStore()),
    askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
    askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
  ], child: const PodxApp()));
  await _frames(tester, 20);
  await tester.enterText(find.byKey(const ValueKey('mobile-input')), '9876543210');
  await tester.tap(find.byKey(const Key('askodoxSendOtp')));
  await _frames(tester, 6);
  await tester.enterText(find.byKey(const ValueKey('otp-input')), '123456');
  await _frames(tester, 6);
  if (!returning) {
    await tester.enterText(find.byKey(const ValueKey('name-input')), 'Asha K');
    await tester.tap(find.byKey(const Key('askodoxNameNext')));
    await _frames(tester, 6);
    await tester.tap(find.byKey(const Key('askodoxFinishSignUp')));
  }
  await _frames(tester, 40);
}

Future<void> _close(WidgetTester tester) async {
  AskodoxNetQuality.instance.stop();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 1));
}

void main() {
  testWidgets('a NEW number: the payment voice setup is the first page, then the introduction', (tester) async {
    SharedPreferences.setMockInitialValues({'askodox.locale': 'en'});
    _asInTheRealApp(tester);
    _phone(_fresh);
    await _signUp(tester, _server());
    expect(_page(tester), startsWith(askodoxPayVoiceFirstRoute));
    expect(find.byKey(const Key('askodoxPayVoiceFirst')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPayVoiceFirstStop')));
    await _frames(tester, 40);
    expect(_page(tester), startsWith('/me/interview'));
    await _close(tester);
  });

  testWidgets('a returning number on a new phone: Home opens the setup', (tester) async {
    SharedPreferences.setMockInitialValues({'askodox.locale': 'en'});
    _asInTheRealApp(tester);
    _phone(_fresh);
    await _signUp(tester, _server(returning: true, interview: 'done'), returning: true);
    expect(_page(tester), startsWith(askodoxPayVoiceFirstRoute));
    final memory = AskodoxPayVoiceMemory.fromJson(
        jsonDecode((await SharedPreferences.getInstance()).getString(askodoxPayVoiceFirstKey) ?? '{}'));
    expect(memory.askedDay, askodoxPayVoiceDay(DateTime.now()));
    await _close(tester);
  });

  // ------------------------------------------------------------------ the app opened on another day (nobody signs in)
  group('an ordinary start', () {
    testWidgets('the setup that was missed comes; only once that day', (tester) async {
      _asInTheRealApp(tester);
      _phone(_fresh);
      _signedInBefore();
      await _open(tester, _server(interview: 'done'));
      expect(_page(tester), startsWith(askodoxPayVoiceFirstRoute));
      expect(find.byKey(const Key('askodoxPayVoiceFirst')), findsOneWidget);
      await _close(tester);

      await _open(tester, _server(interview: 'done'));
      expect(_page(tester), '/');
      await _close(tester);
    });

    testWidgets('Android closed ASKODOX behind its own settings page: the same day it goes on', (tester) async {
      _asInTheRealApp(tester);
      _phone(_fresh);
      final now = DateTime.now();
      _signedInBefore({
        askodoxPayVoiceFirstKey: jsonEncode(AskodoxPayVoiceMemory(
                askedDay: askodoxPayVoiceDay(now), awayAt: now.millisecondsSinceEpoch - const Duration(minutes: 3).inMilliseconds)
            .toJson()),
      });
      await _open(tester, _server(interview: 'done'));
      expect(_page(tester), startsWith(askodoxPayVoiceFirstRoute));
      await _close(tester);
    });

    testWidgets('a phone that works is left alone, also when only the sound test is missing', (tester) async {
      _asInTheRealApp(tester);
      _phone(_healthy);
      _signedInBefore();
      await _open(tester, _server(interview: 'done'));
      expect(_page(tester), '/');
      await _close(tester);
    });

    testWidgets('a staff phone that joined its shop by itself is not asked for a switch or a permission', (tester) async {
      _asInTheRealApp(tester);
      askodoxAutoJoinStaffVoices = true;
      _phone({..._fresh, 'enabled': true, 'batteryUnrestricted': true});
      _signedInBefore();
      final api = _server(interview: 'done')
        ..on('GET /api/pos/businesses',
            (_) => const ApiSuccess<Object?>({'businesses': [{'id': 'biz_a', 'name': 'Tea shop', 'my_role': 'cashier'}]}))
        ..on('POST /api/pos/businesses/biz_a/payment-alerts/devices', (_) => const ApiSuccess<Object?>({'device_id': 'dev_1'}));
      await _open(tester, api, more: [
        appConfigProvider.overrideWithValue(AppConfig.fromEnvironment({'API_BASE_URL': 'https://example.invalid', 'BACKEND_PROVIDER': 'rest'})),
      ]);
      expect(_page(tester), '/');
      expect((await SharedPreferences.getInstance()).getBool(askodoxPayAlertJoinedKey), isTrue);
      await _close(tester);
    });

    testWidgets('switched off by hand = never again by itself', (tester) async {
      _asInTheRealApp(tester);
      _phone(_fresh);
      _signedInBefore({askodoxMyPhoneAlertsKey: jsonEncode({'enabled': false, 'setup_done': true, 'off_by_hand': true})});
      await _open(tester, _server(interview: 'done'));
      expect(_page(tester), '/');
      expect(find.byKey(const Key('askodoxPaymentAlertBanner')), findsNothing);
      await _close(tester);
    });

    testWidgets('somebody already writing on Home is not interrupted; the next time Home opens it comes', (tester) async {
      _asInTheRealApp(tester);
      _phone(_fresh);
      _signedInBefore();
      await _open(tester, _server(interview: 'done'), frames: 8);
      await tester.enterText(find.byKey(const Key('askodoxComposerField')), 'two teas');
      await _frames(tester, 40);
      expect(_page(tester), '/');
      expect(AskodoxStartupHint.checkPayVoice, isTrue);
      await tester.enterText(find.byKey(const Key('askodoxComposerField')), '');
      _container(tester).read(appRouterProvider).go('/me/setup');
      await _frames(tester, 20);
      _container(tester).read(appRouterProvider).go('/');
      await _frames(tester, 40);
      expect(_page(tester), startsWith(askodoxPayVoiceFirstRoute));
      await _close(tester);
    });

    testWidgets('the introduction that was never begun comes after the setup; one begun and left stays closed', (tester) async {
      _asInTheRealApp(tester);
      _phone(_healthy);
      _signedInBefore();
      await _open(tester, _server(interview: 'none'));
      expect(_page(tester), startsWith('/me/interview'));
      await _close(tester);

      await _open(tester, _server(interview: 'talking'));
      expect(_page(tester), '/');
      await _close(tester);
    });
  });

  // ------------------------------------------------------------------------------------------- one no, one account
  test('no in the setup keeps the strip on Home quiet too; the third no in a row for a week', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime(2026, 12, 28, 9);
    await askodoxPayVoiceSaidNo(prefs, now);
    expect(prefs.getInt(askodoxPayAlertSnoozeKey), now.add(const Duration(days: 1)).millisecondsSinceEpoch);
    await askodoxPayVoiceSaidNo(prefs, now);
    await askodoxPayVoiceSaidNo(prefs, now);
    expect(prefs.getInt(askodoxPayAlertSnoozeKey), now.add(const Duration(days: 7)).millisecondsSinceEpoch);
    final memory = askodoxPayVoiceRemembered(prefs);
    expect(askodoxPayVoiceShouldOpen(_fresh, memory, now.add(const Duration(days: 2)), ordinaryStart: true), isNull);
    expect(askodoxPayVoiceShouldOpen(_fresh, memory, now.add(const Duration(days: 8)), ordinaryStart: true), 'first');
  });

  test('another number on the same phone is asked anew, a deleted account too', () async {
    const keys = [askodoxPayVoiceFirstKey, askodoxPayAlertSnoozeKey, askodoxPayAlertHearOnlyKey, askodoxPayAlertJoinedKey];
    expect(askodoxAccountScopedKeys, containsAll(keys));
    SharedPreferences.setMockInitialValues({
      askodoxPayVoiceFirstKey: '{"asked_day":"2026-12-27"}',
      askodoxPayAlertSnoozeKey: 5,
      askodoxPayAlertHearOnlyKey: true,
      askodoxPayAlertJoinedKey: true,
    });
    final prefs = await SharedPreferences.getInstance();
    await askodoxPayAlertsForget(prefs);
    for (final key in keys) {
      expect(prefs.containsKey(key), isFalse, reason: key);
    }
  });

  test('the switch in the hand: off is remembered, on again forgets it', () async {
    SharedPreferences.setMockInitialValues({});
    final mine = await AskodoxMyPhoneAlerts.load();
    mine
      ..enabled = false
      ..offByHand = true;
    await mine.save();
    expect((await AskodoxMyPhoneAlerts.load()).offByHand, isTrue);
    mine.enabled = true;
    await mine.save();
    expect((await AskodoxMyPhoneAlerts.load()).offByHand, isFalse);
  });
}
