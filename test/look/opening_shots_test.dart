// The opening pages and the sign-in, walked from the very first open to the last page (owner 2027-01-02, docs/designs/opening-pages).
// With SHOTS=<folder> every page is saved as a picture of the real widgets (.github/workflows/look-opening.yml).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/app_files/app_picture.dart';
import 'package:podx/core/auth/phone_auth.dart';
import 'package:podx/core/auth/sms_code_listener.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/auth/presentation/onboarding_screen.dart';
import 'package:podx/features/home/presentation/question_mic.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/auth/auth_fakes.dart';
import 'look_shots_test.dart' show lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();
const _files = 'backend/app/assets/app_files';

FakeAuthApi _server() => FakeAuthApi()
  ..on('GET /onboarding/methods',
      (_) => const ApiSuccess<Object?>({'firebase_phone_auth': false, 'server_otp': true, 'resend_seconds': 45}))
  ..on('POST /onboarding/otp/send',
      (_) => const ApiSuccess<Object?>({'status': 'sent', 'channel': 'sms', 'resend_after_seconds': 45}))
  ..on('POST /onboarding/otp/verify', (body) {
    if ((body as Map)['otp'] == '000000') return httpError(400, 'Incorrect OTP.');
    return const ApiSuccess<Object?>({
      'token': 'tok', 'app_user_id': 'app-phone-919848000000', 'returning': false, 'profile': <String, Object?>{},
    });
  });

Future<void> _frames(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _save(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  if (_folder.isEmpty) return;
  // A picture is opened outside the test's own clock.
  await tester.runAsync(() async {
    for (final e in find.byType(Image, skipOffstage: false).evaluate().toList()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await _frames(tester);
  await tester.runAsync(() async {
    final ui.Image image = await (_shot.currentContext!.findRenderObject()! as dynamic).toImage(pixelRatio: 2.0) as ui.Image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_folder/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<void> _open(WidgetTester tester, Size size, {double letters = 1, bool dark = false, String phone = 'en'}) async {
  tester.platformDispatcher.localeTestValue = Locale(phone);
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = const FakeViewPadding(top: 56, bottom: 32);
  tester.view.viewPadding = const FakeViewPadding(top: 56, bottom: 32);
  addTearDown(tester.view.reset);
  AskodoxLook.setDark(dark);
  addTearDown(() => AskodoxLook.setDark(false));
  SharedPreferences.setMockInitialValues({});
  final router = GoRouter(initialLocation: '/onboarding', routes: [
    GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
    GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(_server()),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
        askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        supportedLocales: const [Locale('te'), Locale('en'), Locale('hi'), Locale('ta'), Locale('ml'), Locale('kn')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters), disableAnimations: true), child: child!),
      ),
    ),
  ));
  await _frames(tester);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pump();
  await tester.tap(find.byKey(key));
  await _frames(tester);
}

/// The whole way in [language]; [name] starts the pictures' names.
Future<void> _walk(WidgetTester tester, String name, String language, {String said = 'నా పేరు రవి కుమార్'}) async {
  await _save(tester, '$name-01-first');
  await _tap(tester, const Key('askodoxOpeningBegin'));
  await _save(tester, '$name-02-language');
  await _tap(tester, ValueKey('askodoxLanguageBox-$language'));
  for (final page in ['03-buy', '04-sell', '05-join']) {
    await _save(tester, '$name-$page');
    await _tap(tester, const Key('askodoxOpeningNext'));
  }
  await _save(tester, '$name-06-terms');
  await tester.drag(find.byKey(const Key('askodoxTermsScroll')), const Offset(0, -3000));
  await _frames(tester);
  await _tap(tester, const Key('askodoxTermsTick'));
  await _save(tester, '$name-06-terms-read');
  await _tap(tester, const Key('askodoxTermsAccept'));
  await tester.enterText(find.byKey(const ValueKey('mobile-input')), '+91 98480 00000');
  await _frames(tester);
  await _save(tester, '$name-07-number');
  await _tap(tester, const Key('askodoxSendOtp'));
  await tester.enterText(find.byKey(const ValueKey('otp-input')), '4827');
  await _frames(tester);
  await _save(tester, '$name-08-code');
  // With the keyboard open, as it really is on a phone.
  tester.view.viewInsets = FakeViewPadding(bottom: tester.view.physicalSize.height * .4);
  await _frames(tester);
  await _save(tester, '$name-08-code-keyboard');
  tester.view.resetViewInsets();
  await tester.enterText(find.byKey(const ValueKey('otp-input')), '000000');
  await _frames(tester);
  await _save(tester, '$name-08-code-wrong');
  await tester.enterText(find.byKey(const ValueKey('otp-input')), '482715');
  await _frames(tester);
  ScaffoldMessenger.of(tester.element(find.byType(OnboardingScreen))).clearSnackBars();
  await _frames(tester);
  await _save(tester, '$name-09-name');
  tester.widget<AskodoxQuestionMic>(find.byType(AskodoxQuestionMic)).onText(said);
  await _frames(tester);
  await _save(tester, '$name-09-name-heard');
  await _tap(tester, const Key('askodoxNameYes'));
  await _tap(tester, const ValueKey('askodoxSignUpRole-seller'));
  await _save(tester, '$name-10-use');
  await _tap(tester, const Key('askodoxFinishSignUp'));
  expect(find.text('HOME'), findsOneWidget);
  expect((await SharedPreferences.getInstance()).getString('askodox.locale'), language);
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

void main() {
  setUpAll(() async {
    await lookFont('AskodoxBrand', ['assets/fonts/brand/AskodoxBrand-Black.otf']);
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('NotoSansDevanagari', ['assets/fonts/noto/NotoSansDevanagari-Regular.ttf', 'assets/fonts/noto/NotoSansDevanagari-Bold.ttf']);
    await lookFont('NotoSansOlChiki', ['assets/fonts/noto/NotoSansOlChiki-Regular.ttf']);
    await lookFont('NotoSansMeeteiMayek', ['assets/fonts/noto/NotoSansMeeteiMayek-Regular.ttf']);
    for (final script in ['Tamil', 'Kannada', 'Malayalam', 'Bengali', 'Gujarati', 'Gurmukhi', 'Oriya', 'Arabic']) {
      await lookFont('NotoSans$script', ['$_files/NotoSans$script-Regular.ttf', '$_files/NotoSans$script-Bold.ttf']);
    }
    await lookFont('AnekTelugu', ['$_files/AnekTelugu-Regular.ttf', '$_files/AnekTelugu-Bold.ttf']);
    final material = '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  });
  setUp(() {
    askodoxGuideSwitchOn = false; // as in the real app (askodoxApplyOwnerUi)
    AskodoxAppPictures.instance.fetch = (name) async => Uint8List.fromList(File('$_files/$name').readAsBytesSync());
  });
  tearDown(() {
    AskodoxAppPictures.instance.fetch = null;
    askodoxGuideSwitchOn = true;
  });

  testWidgets('a phone, Telugu: first open to Home', (tester) async {
    await _open(tester, const Size(360, 780), phone: 'te');
    await _walk(tester, 'te', 'te');
  });

  testWidgets('a small phone with big letters, Tamil', (tester) async {
    await _open(tester, const Size(320, 568), letters: 1.3, phone: 'ta');
    await _walk(tester, 'small-ta', 'ta', said: 'என் பெயர் முத்துலட்சுமி');
  });

  testWidgets('Malayalam, the longest words, on a phone', (tester) async {
    await _open(tester, const Size(360, 740), letters: 1.15, phone: 'ml');
    await _walk(tester, 'ml', 'ml', said: 'എന്റെ പേര് രാധാകൃഷ്ണൻ');
  });

  testWidgets('a tablet lying down, Hindi, dark', (tester) async {
    await _open(tester, const Size(1180, 820), dark: true, phone: 'hi');
    await _walk(tester, 'tablet-hi', 'hi', said: 'मेरा नाम राजेश कुमार है');
  });
}
