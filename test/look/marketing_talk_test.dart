@Timeout(Duration(minutes: 2))
library;

// MARKETING BY TALK in the real app (owner phone test 2026-12-28): the chosen work goes to the AI with the words, today's
// post opens as a ready poster, a job with nothing to show asks one line and the next words go to that job (never a bill),
// a misheard line changes nobody's role. With SHOTS=<folder holding poster1.png> it also saves pictures there.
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
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/providers/offline_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/agents/agent_picker.dart' show askodoxAgentProvider;
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/active_role.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAssistantServiceProvider;
import 'package:podx/features/home/presentation/skill_cards.dart';
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show LookShopApi, lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();
const _dot = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class _Shop extends LookShopApi {
  final posted = <String>[];
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    Map<String, Object?>? out;
    if (path.endsWith('/post-draft')) {
      posted.add('draft ${jsonEncode(body)}');
      final file = File('$_folder/poster1.png');
      out = {'caption': 'నూతన సంవత్సర శుభాకాంక్షలు', 'shop': 'S', 'image_base64': file.existsSync() ? base64Encode(file.readAsBytesSync()) : _dot};
    } else if (path.endsWith('/desk/menu/parse')) {
      out = {
        'items': [
          {'name': 'చికెన్', 'price_paise': 24000, 'old_price_paise': 22000, 'exists': true, 'unit': 'kg'}
        ]
      };
    }
    return out is T && out != null ? ApiSuccess<T>(out as T) : await super.post<T>(path, body: body, options: options);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    final out = <String, Object?>{
      'items': [
        {'id': 'p1', 'name': 'చికెన్', 'price_paise': 22000, 'unit': 'kg', 'item_no': 1}
      ]
    };
    return path.endsWith('/desk/menu') && out is T ? ApiSuccess<T>(out as T) : await super.get<T>(path, options: options);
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
  tearDown(() {
    AskodoxLook.setFresh(false);
    askodoxSellerMode = false;
    askodoxWorkNow
      ..agent = ''
      ..shop = ''
      ..ask('');
  });

  testWidgets('marketing: the words do the work, one line instead of an empty box', (tester) async {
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
    final api = _Shop();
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
    box.read(askodoxSellerModeProvider.notifier).state = true;
    box.read(askodoxAgentProvider.notifier).state = 'marketing';
    await _frames(tester);

    Future<void> tile(String key) async {
      box.read(askodoxSkillCardRequestProvider.notifier).state = AskodoxSkillCardRequest(key);
      await _frames(tester, 20);
    }

    Future<void> say(String words, Map<String, Object?> decision) async {
      next = decision;
      box.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(words);
      await _frames(tester, 40);
    }

    // Today's post: a ready poster and its one question, no box.
    await tile('shop_post');
    expect(api.posted, hasLength(1));
    expect(find.byKey(const Key('askodoxSkillPostPicture')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillPostYes')), findsOneWidget);
    await _save(tester, 'post');

    // A job with nothing said: one line in the chat; the answer is that job's, not a bill of two chickens.
    await tile('shop_prices');
    expect(find.textContaining('ఏ ఐటమ్ ధర ఎంత?'), findsOneWidget);
    expect(askodoxWorkNow.asked, 'shop_prices');
    await _save(tester, 'question');
    await say('చికెన్ 240', {'reply': '', 'chat_card': 'skill', 'entities': {'skill': 'shop_prices'}});
    final work = sent.last['work']! as Map;
    expect([work['agent'], work['shop'], work['asked']], ['marketing', 'S1', 'shop_prices']);
    expect(find.byKey(const Key('askodoxSkillPricesYes')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSkillBill')), findsNothing);
    await _save(tester, 'price');

    // "poster create" heard as something to buy: the AI's guess moves nobody.
    box.read(askodoxRoleProvider.notifier).setActive(AskodoxUserRole.employer);
    await say('కస్టల్ creates చేయండి', {'reply': 'ఏ బ్రాండ్ కావాలి?', 'domain': 'SHOPPING', 'transactional': true, 'action': 'buy', 'search_ready': false,
      'entities': {'product': 'custard cream biscuits'}});
    expect((sent.last['work']! as Map)['asked'], '', reason: 'the question was answered');
    expect(box.read(askodoxRoleProvider).active, AskodoxUserRole.employer);

    // The AI photo behind the poster (server: poster_shop.CHIPS): every chip and a bare yes / no reach the server as they
    // are. No bill of "₹10", no card of the phone's own.
    const yes = 'అవును, AI ఫోటోతో చెయ్యి', no = 'కాదు, ఇప్పటి పోస్టరే చాలు';
    for (final words in ['AI ఫోటోతో పోస్టర్ చెయ్యి', 'ఇంకో AI ఫోటోతో పోస్టర్', yes, no, 'అవును', 'కాదు']) {
      final before = sent.length;
      await say(words, {'reply': 'AI ఫోటో పోస్టర్‌కి ₹10 అవుతుంది, మీ AI Credits నుంచి. చెయ్యనా?', 'action': 'create_poster', 'suggestions': [yes, no]});
      expect(sent.length, before + 1, reason: '$words went to the server');
      expect('${sent.last['message']}', contains(words));
      expect((sent.last['work']! as Map)['agent'], 'marketing');
      expect(find.descendant(of: find.byKey(const Key('askodoxSideChips')), matching: find.text(yes)), findsOneWidget,
          reason: 'an answer\'s choices stand at the side (owner 2026-12-30)');
      if (words.startsWith('AI')) await _save(tester, 'photo_price');
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
