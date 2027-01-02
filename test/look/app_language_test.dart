@Timeout(Duration(minutes: 2))
library;

// THE APP'S OWN LANGUAGE BY TALKING in the real app (docs/designs/app-language-by-chat/): English buttons, a person who speaks Telugu, the
// question under an answer, the yes, and the buttons in Telugu on the same screen. With SHOTS=<folder> it also saves pictures there.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:podx/app.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_new_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/offline/offline_models.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/app_settings_provider.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/providers/offline_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/conversation_language.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAssistantServiceProvider;
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show LookShopApi, lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();

class _Api extends LookShopApi {
  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path == '/api/pos/businesses') return ApiSuccess<T>({'businesses': const <Object>[]} as T);
    return super.get<T>(path, options: options);
  }
}

Future<void> _frames(WidgetTester tester, [int n = 16]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _save(WidgetTester tester, String name) async {
  if (_folder.isEmpty) return;
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });
  await _frames(tester, 6);
  await tester.runAsync(() async {
    final ui.Image image = await (_shot.currentContext!.findRenderObject()! as dynamic).toImage(pixelRatio: 2.0) as ui.Image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_folder/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  const files = 'backend/app/assets/app_files';
  setUpAll(() async {
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('AnekTelugu', ['$files/AnekTelugu-Regular.ttf', '$files/AnekTelugu-Bold.ttf']);
    await lookFont('AskodoxBrand', ['assets/fonts/brand/AskodoxBrand-Black.otf']);
    final material = '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
    askodoxApplyOwnerUi();
  });
  tearDown(() => AskodoxLook.setFresh(false));

  testWidgets('English buttons, a Telugu talk: asked once, yes, and the same screen is in Telugu', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    AskodoxLook.setFresh(true);
    askodoxNewLookMay.value = true;
    SharedPreferences.setMockInitialValues({
      'askodox.onboarding.complete': true, 'askodox.auth.token': 't-token', 'askodox.profile.mobile': '919999999999',
      'askodox.profile.name': 'రవి', 'askodox.locale': 'en', askodoxNewLookMayKey: true,
    });
    AskodoxStartupHint.onboardingComplete = true;
    final sent = <Map<String, Object?>>[];
    var next = <String, Object?>{};
    final ai = InAppAssistantService(client: MockClient((request) async {
      if (!request.url.path.contains('/assistant')) return http.Response('{}', 200);
      sent.add(Map<String, Object?>.from(jsonDecode(request.body) as Map));
      return http.Response.bytes(
          utf8.encode('${jsonEncode({'type': 'final', 'decision': {'domain': 'GENERAL', 'transactional': false, 'source': 'universal_ai', 'confidence': 1.0, 'reply_language': 'te', ...next}})}\n'),
          200, headers: {'content-type': 'application/x-ndjson; charset=utf-8'});
    }));
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: ProviderScope(key: UniqueKey(), overrides: [
        apiClientProvider.overrideWithValue(_Api()),
        askodoxAssistantServiceProvider.overrideWithValue(ai),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        connectivityStatusProvider.overrideWith((ref) => Stream.value(ConnectivityStatus.online)),
      ], child: const PodxApp()),
    ));
    await _frames(tester, 6);
    final box = ProviderScope.containerOf(tester.element(find.byType(PodxApp)));
    unawaited(box.read(authSessionProvider.notifier).completeOnboarding(mobile: '9999999999', displayName: 'రవి', token: 't-token'));
    await _frames(tester, 24);
    String locale() => '${box.read(appSettingsProvider).locale?.languageCode}';
    Future<void> say(String words, Map<String, Object?> decision) async {
      next = decision;
      box.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(words);
      await _frames(tester, 40);
    }

    // The three lines: what the language of the buttons means to the person.
    Future<void> menu(String shot) async {
      await tester.tap(find.byKey(const Key('askodoxHeaderMenu')).first);
      await _frames(tester, 16);
      await _save(tester, shot);
      await tester.tapAt(const Offset(380, 800));
      await _frames(tester, 16);
    }

    expect(locale(), 'en');
    await menu('language-0-menu-english');
    const ask = 'బటన్లు, పేజీలు కూడా తెలుగులో పెట్టనా?';
    await say('పిల్లలకి పొద్దున్నే ఏ టిఫిన్ పెడితే మంచిది?', {
      'reply': 'ఇడ్లీ, పెసరట్టు మంచివి. ఒక గుడ్డు లేదా పాలు కూడా ఇస్తే మధ్యాహ్నం వరకు ఆకలి వేయదు.\n\n$ask',
      'suggestions': ['అవును', 'సరిచెయ్యి', 'కాదు'],
    });
    expect(sent.last['screens'], 'en', reason: 'the server knows what the buttons are in');
    expect(find.textContaining(ask), findsWidgets);
    expect(locale(), 'en', reason: 'nothing changes before the yes');
    expect(find.text('చెప్పండి, నేను చేస్తాను'), findsOneWidget, reason: 'nobody asked for English buttons: the box speaks as they do');
    await _save(tester, 'language-1-asked');
    await say('అవును', {'action': 'app_language', 'reply': 'సరే, బటన్లు, పేజీలు ఇప్పుడు తెలుగులో ఉన్నాయి.', 'app_language': 'te'});
    expect(locale(), 'te');
    expect((await SharedPreferences.getInstance()).getString('askodox.locale'), 'te', reason: 'also after the app was closed');
    expect(find.textContaining('ఇప్పుడు తెలుగులో ఉన్నాయి'), findsWidgets, reason: 'the talk stays on the screen');
    await _save(tester, 'language-2-telugu');
    await menu('language-3-menu-telugu');

    // English buttons again, in the same talk: the answers stay in Telugu.
    await say('బటన్లు మళ్ళీ ఇంగ్లీష్‌లో పెట్టు', {'action': 'app_language', 'reply': 'సరే, బటన్లు ఇంగ్లీష్‌లో ఉన్నాయి.', 'app_language': 'en'});
    expect(sent.last['screens'], 'te');
    expect(locale(), 'en');
    expect(box.read(askodoxReplyLanguageProvider), 'te');
    // Asked for: then ALL the buttons, the box too (owner's phone 2027-01-02).
    expect(find.text('Tell me, I will do it'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('ASKODOX can make mistakes. Check important details.'), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getBool('askodox.locale.said'), isTrue);
    await _save(tester, 'language-4-english-again');
    await say('సరే', {'reply': 'సరే.', 'app_language': 'klingon'});
    expect(locale(), 'en');
    expect(tester.takeException(), isNull);
  });

  test('a language the app has, the phone\'s own, or nothing', () {
    final box = ProviderContainer();
    addTearDown(box.dispose);
    SharedPreferences.setMockInitialValues({});
    void to(String code) => askodoxSetScreensLanguage(box.read(appSettingsProvider.notifier), code);
    to('ta');
    expect(box.read(appSettingsProvider).locale?.languageCode, 'ta');
    to('');
    to('xx');
    expect(box.read(appSettingsProvider).locale?.languageCode, 'ta');
    expect(box.read(appSettingsProvider).said, isTrue);
    to('auto');
    expect(box.read(appSettingsProvider).locale, isNull);
    expect(box.read(appSettingsProvider).said, isFalse);
    box.read(appSettingsProvider.notifier).setLocale(const Locale('en'));
    expect(box.read(appSettingsProvider).said, isFalse, reason: 'the first question of the sign-up is no wish for the chat');
  });
}
