import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/auth/phone_auth.dart';
import 'package:podx/core/auth/sms_code_listener.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/auth/presentation/onboarding_screen.dart';
import 'package:podx/features/auth/presentation/opening_look.dart';
import 'package:podx/features/location/application/location_controller.dart' show deviceLocationGatewayProvider;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/auth/auth_fakes.dart';
import '../location/fakes/fake_device_location_gateway.dart';

(int, int) _steps(WidgetTester tester) {
  final bars = tester.widget<AskodoxOpeningSteps>(find.byKey(const Key('askodoxOnboardingStepCount')));
  return (bars.step, bars.of);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('first open: first page -> language -> three pictures -> terms (read to the end) -> number (owner 2027-01-02)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final router = GoRouter(initialLocation: '/onboarding', routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
      GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
    ]);
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(FakeAuthApi()),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
        askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
        deviceLocationGatewayProvider.overrideWithValue(FakeDeviceLocationGateway()),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await _settle(tester);

    // Owner 2026-12-04: no location page and no intro page of their own any more.
    expect(find.byKey(const Key('askodoxOnboardLocation')), findsNothing);
    expect(find.byKey(const ValueKey('mobile-input')), findsNothing);

    // 1 the first page: one button
    expect(find.byKey(const Key('askodoxOpeningBegin')), findsOneWidget);
    expect(find.byKey(const Key('askodoxLanguageContinue')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxOpeningBegin')));
    await _settle(tester);

    // 2 language: one box for each of the 23 languages
    expect(find.byKey(const Key('askodoxLanguageContinue')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxLanguageBox-te')), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('askodoxLanguageBox-')),
        findsNWidgets(23));
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxLanguageBox-te')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('askodoxLanguageBox-te')));
    await _settle(tester);

    // 3 to 5 three pictures, in the language just chosen
    expect(find.text('నోటితో అడగండి.\nనేను వెతికి చూపిస్తాను.'), findsOneWidget);
    expect(find.byKey(const Key('askodoxOpeningSkip')), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      expect(find.byKey(const Key('askodoxTermsAccept')), findsNothing);
      await tester.tap(find.byKey(const Key('askodoxOpeningNext')));
      for (var f = 0; f < 10; f++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    // 6 terms: the tick and the button wait until the text is read to the end
    FilledButton accept() => tester.widget<FilledButton>(find.byKey(const Key('askodoxTermsAccept')));
    expect(_steps(tester), (1, 5));
    expect(accept().onPressed, isNull);
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('askodoxTermsTick'))).onChanged, isNull);
    await tester.drag(find.byKey(const Key('askodoxTermsScroll')), const Offset(0, -2000));
    await _settle(tester);
    final tick = tester.widget<CheckboxListTile>(find.byKey(const Key('askodoxTermsTick')));
    expect(tick.onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('askodoxTermsTick')));
    await _settle(tester);
    expect(accept().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('askodoxTermsAccept')));
    await _settle(tester);

    // 7 number, the second of five steps
    expect(find.byKey(const ValueKey('mobile-input')), findsOneWidget);
    expect(_steps(tester), (2, 5));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('askodox.terms.accepted.v1'), isTrue);
    expect(prefs.getString('askodox.locale'), 'te');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('a phone with a language starts at the number as step 1 of 4 (owner phone 2026-12-15)', (tester) async {
    SharedPreferences.setMockInitialValues({'askodox.locale': 'en'});
    final router = GoRouter(initialLocation: '/onboarding', routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
      GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
    ]);
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(FakeAuthApi()),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
        askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
        deviceLocationGatewayProvider.overrideWithValue(FakeDeviceLocationGateway()),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    await _settle(tester);
    expect(find.byKey(const ValueKey('mobile-input')), findsOneWidget);
    expect(_steps(tester), (1, 4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  Future<void> open(WidgetTester tester, {required Size size, Map<String, Object> kept = const {}, double letters = 1}) async {
    SharedPreferences.setMockInitialValues(kept);
    final router = GoRouter(initialLocation: '/onboarding', routes: [
      GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
      GoRoute(path: '/onboarding', builder: (_, __) => const OnboardingScreen()),
    ]);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(FakeAuthApi()),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
        askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters), disableAnimations: true), child: child!),
      ),
    ));
    await _settle(tester);
  }

  testWidgets('a small phone with big letters: nothing is cut, the terms still wait for the end; Skip and Back work', (tester) async {
    await open(tester, size: const Size(320, 640), letters: 1.3);
    await tester.tap(find.byKey(const Key('askodoxOpeningBegin')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxLanguageBox-ta')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('askodoxLanguageBox-ta')));
    await _settle(tester);
    // Back from the second picture = the first one; from there = the language page again (its button now goes on in Tamil).
    await tester.tap(find.byKey(const Key('askodoxOpeningNext')));
    await _settle(tester);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('சொன்னால் போதும்.\nநான் தேடிக் காட்டுகிறேன்.'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('தமிழில் தொடரவும்'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxLanguageContinue')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxOpeningSkip')));
    await _settle(tester);
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('askodoxTermsTick'))).onChanged, isNull);
    await tester.drag(find.byKey(const Key('askodoxTermsScroll')), const Offset(0, -3000));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTermsTick')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('askodoxTermsAccept')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('mobile-input')), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getString('askodox.locale'), 'ta');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('the keyboard takes the picture away, never the box being typed in', (tester) async {
    await open(tester, size: const Size(390, 800), kept: {'askodox.locale': 'en'});
    expect(find.byKey(const ValueKey('askodoxOpeningPicture')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mobile-input')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('mobile-input')), '98765');
    tester.view.viewInsets = FakeViewPadding(bottom: 300 * tester.view.devicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await _settle(tester);
    expect(find.byKey(const ValueKey('askodoxOpeningPicture')), findsNothing);
    expect(find.text('98765'), findsOneWidget);
    expect(tester.testTextInput.hasAnyClients, isTrue, reason: 'the keyboard stays on the same box');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('the number page says the country line only to a number that is not +91', (tester) async {
    await open(tester, size: const Size(390, 800), kept: {'askodox.locale': 'en'});
    final line = find.textContaining('Other countries');
    expect(line, findsNothing);
    await tester.enterText(find.byKey(const ValueKey('mobile-input')), '+971 50');
    await tester.pump();
    expect(line, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('closed between the language and the terms: the next open goes on with the terms, never past them', (tester) async {
    await open(tester, size: const Size(390, 800));
    await tester.tap(find.byKey(const Key('askodoxOpeningBegin')));
    await _settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxLanguageBox-hi')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('askodoxLanguageBox-hi')));
    await _settle(tester);
    final prefs = await SharedPreferences.getInstance();
    final kept = {for (final k in prefs.getKeys()) k: prefs.get(k)!};
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await open(tester, size: const Size(390, 800), kept: kept);
    expect(find.byKey(const Key('askodoxTermsAccept')), findsOneWidget);
    expect(find.text('हमारे नियम,\nछह बातों में'), findsOneWidget);
    expect(find.byKey(const ValueKey('mobile-input')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('who took the phone\'s own language starts at the number the next time, not at the pictures', (tester) async {
    await open(tester, size: const Size(390, 800), kept: {'askodox.opening.v1': 'done'});
    expect(find.byKey(const ValueKey('mobile-input')), findsOneWidget);
    expect(_steps(tester), (1, 4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
