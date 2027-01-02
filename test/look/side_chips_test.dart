@Timeout(Duration(minutes: 2))
library;

// THE CHIPS AT THE SIDE OF THE CHAT and the side that follows the words, in the real app (owner 2026-12-30,
// docs/designs/side-chips/). With SHOTS=<folder> it also saves pictures there.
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
import 'package:podx/config/router/app_router.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_new_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/offline/offline_models.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/providers/offline_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAssistantServiceProvider;
import 'package:podx/features/home/presentation/side_chips.dart';
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show LookShopApi, lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();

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
  tearDown(() {
    AskodoxLook.setFresh(false);
    askodoxSellerMode = false;
    askodoxAutoSide = false;
    askodoxWorkNow
      ..agent = ''
      ..shop = ''
      ..ask('');
  });

  testWidgets('the talk stays empty: choices at the side, the side follows the words', (tester) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    AskodoxLook.setFresh(true);
    askodoxNewLookMay.value = true;
    SharedPreferences.setMockInitialValues({
      'askodox.onboarding.complete': true, 'askodox.auth.token': 't-token', 'askodox.profile.mobile': '919999999999',
      'askodox.profile.name': 'రవి', 'askodox.locale': 'te', askodoxNewLookMayKey: true,
    });
    AskodoxStartupHint.onboardingComplete = true;
    final sent = <Map<String, Object?>>[];
    var next = <String, Object?>{};
    final ai = InAppAssistantService(client: MockClient((request) async {
      if (!request.url.path.contains('/assistant')) return http.Response('{}', 200);
      sent.add(Map<String, Object?>.from(jsonDecode(request.body) as Map));
      return http.Response.bytes(
          utf8.encode('${jsonEncode({'type': 'final', 'decision': {'domain': 'GENERAL', 'transactional': false, 'source': 'universal_ai', 'confidence': 0.9, ...next}})}\n'),
          200, headers: {'content-type': 'application/x-ndjson; charset=utf-8'});
    }));
    final api = LookShopApi();
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: ProviderScope(overrides: [
        apiClientProvider.overrideWithValue(api as ApiClient),
        askodoxAssistantServiceProvider.overrideWithValue(ai),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        connectivityStatusProvider.overrideWith((ref) => Stream.value(ConnectivityStatus.online)),
      ], child: const PodxApp()),
    ));
    await _frames(tester, 6);
    final box = ProviderScope.containerOf(tester.element(find.byType(PodxApp)));
    unawaited(box.read(authSessionProvider.notifier).completeOnboarding(mobile: '9999999999', displayName: 'రవి', token: 't-token'));
    await _frames(tester, 4);
    await _frames(tester);

    Future<void> say(String words, Map<String, Object?> decision) async {
      next = decision;
      box.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(words);
      await _frames(tester, 40);
    }

    final tab = find.byKey(const Key('askodoxSideTab'));
    final chips = find.byKey(const Key('askodoxSideChips'));
    Finder chip(int i) => find.byKey(ValueKey('askodoxSuggestionChip-$i'));

    // Home: the greeting and the tab, no chips until it is tapped.
    expect(tab, findsOneWidget);
    expect(chips, findsNothing);
    expect(find.byKey(const Key('askodoxHomeAsk-0')), findsNothing);
    await _save(tester, 'side-1-home');
    await tester.tap(tab);
    await _frames(tester, 4);
    expect(find.byKey(const Key('askodoxHomeAsk-0')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSideAll')), findsOneWidget);
    await _save(tester, 'side-2-home-open');
    await tester.tap(tab);
    await _frames(tester, 4);
    expect(chips, findsNothing);

    // Buying: the answer's choices open by themselves at the side, not under the answer.
    await say('రేపు 2 కేజీల చికెన్ కావాలి', {'reply': 'దగ్గరలో 3 షాపులు ఉన్నాయి. ఎలా చూపించను?', 'suggestions': ['దగ్గర షాపు', 'తక్కువ ధర', 'ఇంటికి తెప్పించు']});
    expect((sent.last['capabilities']! as List), containsAll(['auto_side', 'side_on_button', 'buyer_mode']));
    expect(chip(0), findsOneWidget);
    expect(find.byKey(const Key('askodoxSuggestionChips')), findsNothing);
    final answer = tester.getRect(find.byKey(const ValueKey('askodoxBubble-1')));
    expect(answer.overlaps(tester.getRect(chips)), isFalse, reason: 'never on the words');
    await _save(tester, 'side-3-buy');

    // A tap says it; the new answer brings its own.
    next = {'reply': 'కేజీ ₹210 దగ్గర మొదలు.', 'suggestions': ['ఆర్డర్ చేయి', 'దగ్గర షాపు']};
    await tester.tap(chip(1));
    await _frames(tester, 40);
    expect(sent.last['message'], contains('తక్కువ ధర'));
    expect(find.descendant(of: chips, matching: find.text('ఆర్డర్ చేయి')), findsOneWidget);
    await tester.tap(tab);
    await _frames(tester, 4);
    expect(chips, findsNothing);

    // Their own shop's words: the app moves by itself, says so once, and tells the brain from the next words on.
    await say('ఈ రోజు ఎంత అమ్మాను?', {'reply': 'ఈ రోజు 6 బిల్లులు, మొత్తం ₹480.', 'switch_mode': 'seller', 'suggestions': ['బిల్లు చేయి', 'బాకీలు']});
    expect(box.read(askodoxSellerModeProvider), isTrue);
    expect(find.byKey(const ValueKey('askodoxSideLine-seller')), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxHeaderSide'))).data, 'నా బిజినెస్');
    expect(find.byKey(const ValueKey('askodoxSwitchMode-seller')), findsNothing, reason: 'nothing to tap: it is done');
    await _save(tester, 'side-4-shop');
    await say('ధన్యవాదాలు చెప్పు', {'reply': 'సంతోషం.'});
    expect((sent.last['capabilities']! as List), contains('seller_mode'));
    expect(chips, findsNothing, reason: 'an answer without choices opens nothing');
    expect(tab, findsOneWidget);

    // A tap on the name at the top goes to the other side, the next one comes back; Auto stays Auto.
    final top = find.byKey(const Key('askodoxHeaderSideSwitch'));
    expect(tester.getSize(top).height, greaterThanOrEqualTo(48));
    await tester.tap(top);
    await _frames(tester, 4);
    expect(box.read(askodoxSellerModeProvider), isFalse);
    expect(tester.widget<Text>(find.byKey(const Key('askodoxHeaderSide'))).data, 'నేను');
    expect(box.read(askodoxSideFixedProvider), isFalse);
    await _save(tester, 'side-4b-tapped');
    await tester.tap(top);
    await _frames(tester, 4);
    expect(box.read(askodoxSellerModeProvider), isTrue);

    // From the shop's side, words about something to buy move it back by themselves.
    await say('frize konali', {'reply': 'Enta pedda fridge kavali?', 'switch_mode': 'buyer'});
    expect(box.read(askodoxSellerModeProvider), isFalse);
    expect(find.byKey(const ValueKey('askodoxSideLine-buyer')), findsOneWidget);
    await tester.tap(top);
    await _frames(tester, 4);

    // Chosen by hand: the words move nothing, the old one-tap offer comes instead.
    box.read(askodoxSideFixedProvider.notifier).state = true;
    await _frames(tester, 4);
    await say('నాకు ఒక చీర కావాలి', {'reply': 'ఎంతలో కావాలి?', 'switch_mode': 'buyer', 'suggestions': ['1,000 లోపు', '3,000 లోపు']});
    expect((sent.last['capabilities']! as List), isNot(contains('auto_side')));
    expect((sent.last['capabilities']! as List), contains('side_on_button'), reason: 'the way to a page is the new one all the same');
    expect(box.read(askodoxSellerModeProvider), isTrue);
    expect(find.byKey(const ValueKey('askodoxSwitchMode-buyer')), findsOneWidget);
    await _save(tester, 'side-5-kept');
    expect(tester.takeException(), isNull);

    // A big job opens its own page: its small jobs stand at the same tab.
    unawaited(box.read(appRouterProvider).push('/biz/S1/money/dues'));
    await _frames(tester, 24);
    await _save(tester, 'side-6-page');
    await tester.tap(find.byKey(const Key('askodoxSideTab')).last);
    await _frames(tester);
    expect(find.descendant(of: find.byKey(const Key('askodoxPageSays')), matching: chips), findsOneWidget);
    await _save(tester, 'side-7-page-open');
    expect(tester.takeException(), isNull);
  });

  test('the side an answer belongs to', () {
    expect(askodoxSideOfAnswer(seller: false, switchMode: 'seller'), isTrue);
    expect(askodoxSideOfAnswer(seller: true, switchMode: 'seller'), isNull);
    expect(askodoxSideOfAnswer(seller: true, switchMode: 'buyer'), isFalse);
    expect(askodoxSideOfAnswer(seller: false, chatCard: 'shop_talk'), isTrue);
    expect(askodoxSideOfAnswer(seller: false, chatCard: 'skill', skill: 'shop_dues'), isTrue);
    expect(askodoxSideOfAnswer(seller: false, chatCard: 'skill', skill: 'shop_purchase_bill'), isNull);
    expect(askodoxSideOfAnswer(seller: false, chatCard: 'fare'), isNull);
  });

  testWidgets('small phone, big letters, many chips: it scrolls, nothing overflows, a tap closes and says', (tester) async {
    tester.view.physicalSize = const Size(320, 460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AskodoxLook.setFresh(true);
    final away = ValueNotifier(false), foot = ValueNotifier<double>(0);
    final said = <int>[];
    Widget page(String token, {bool opens = true}) => MaterialApp(
          builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.4)), child: w!),
          home: Scaffold(
            body: Stack(children: [
              Positioned.fill(
                child: AskodoxSideChips(token: token, te: true, opens: opens, away: away, foot: foot, dot: true, chips: [
                  for (var i = 0; i < 9; i++)
                    AskodoxSideChip('నా షాప్‌లో ఈ రోజు ఏం జరిగింది? $i', () => said.add(i), key: ValueKey('c$i')),
                ]),
              ),
            ]),
          ),
        );
    await tester.pumpWidget(page('a'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(foot.value, greaterThan(200));
    away.value = true;
    await tester.pump();
    expect(find.byKey(const Key('askodoxSideChips')), findsNothing);
    expect(foot.value, greaterThan(200), reason: 'the page does not jump while older words are read');
    await tester.tap(find.byKey(const Key('askodoxSideTab')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxSideChips')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('c0')));
    await tester.pump();
    await tester.pump();
    expect(said, [0]);
    expect(find.byKey(const Key('askodoxSideChips')), findsNothing);
    expect(find.byKey(const Key('askodoxSideDot')), findsOneWidget);
    expect(foot.value, lessThan(120));
    await tester.pumpWidget(page('b', opens: false));
    await tester.pump();
    expect(find.byKey(const Key('askodoxSideChips')), findsNothing);
    await tester.pumpWidget(page('c'));
    await tester.pump();
    expect(find.byKey(const Key('askodoxSideChips')), findsOneWidget);
  });
}
