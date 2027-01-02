@Timeout(Duration(minutes: 2))
library;

// THE FIRST PAGE FOLLOWS THE PERSON (owner 2027-01-02, docs/designs/home-for-you/), in the real app: the same page for somebody who
// wants a fridge, somebody who looks for work and a tailor. With SHOTS=<folder> it also saves pictures there.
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
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/offline/offline_models.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/providers/offline_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/home/data/home_for_you.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAssistantServiceProvider;
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show LookShopApi, lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();

class _Api extends LookShopApi {
  _Api(this.answers);

  /// One answer after the other; the last one stays.
  final List<Map<String, Object?>> answers;
  int looks = 0;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) {
    if (!path.startsWith('/api/me/home-asks')) return super.get<T>(path, options: options);
    final now = answers[looks < answers.length ? looks : answers.length - 1];
    looks++;
    return Future.value(ApiSuccess<T>(now as T));
  }
}

Map<String, Object?> _lines({List<String> me = const [], List<String> shop = const [], Map<String, String>? offer, bool own = false, bool making = false}) =>
    {'me': me, 'shop': shop, 'offer': offer, 'own_shop': own, 'making': making};

const _fridge = {'id': 'f1', 'words': 'మీరు ఫ్రిజ్ చూస్తున్నారు. ఇంకొన్ని చూపించనా?', 'say': 'ఫ్రిజ్‌లు చూపించు'};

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

  Future<(ProviderContainer, List<String>)> open(WidgetTester tester, _Api api, {bool seller = false, Map<String, Object> more = const {}}) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    AskodoxLook.setFresh(true);
    askodoxNewLookMay.value = true;
    SharedPreferences.setMockInitialValues({
      'askodox.onboarding.complete': true, 'askodox.auth.token': 't-token', 'askodox.profile.mobile': '919999999999',
      'askodox.profile.name': 'రవి', 'askodox.locale': 'te', askodoxNewLookMayKey: true, askodoxSellerModePrefsKey: seller, ...more,
    });
    AskodoxStartupHint.onboardingComplete = true;
    final said = <String>[];
    final ai = InAppAssistantService(client: MockClient((request) async {
      if (!request.url.path.contains('/assistant')) return http.Response('{}', 200);
      said.add('${(jsonDecode(request.body) as Map)['message']}');
      return http.Response.bytes(
          utf8.encode('${jsonEncode({'type': 'final', 'decision': {'domain': 'GENERAL', 'transactional': false, 'source': 'universal_ai', 'confidence': 0.9, 'reply': 'సరే.'}})}\n'),
          200, headers: {'content-type': 'application/x-ndjson; charset=utf-8'});
    }));
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: ProviderScope(key: UniqueKey(), overrides: [
        apiClientProvider.overrideWithValue(api),
        askodoxAssistantServiceProvider.overrideWithValue(ai),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        connectivityStatusProvider.overrideWith((ref) => Stream.value(ConnectivityStatus.online)),
      ], child: const PodxApp()),
    ));
    await _frames(tester, 6);
    final box = ProviderScope.containerOf(tester.element(find.byType(PodxApp)));
    unawaited(box.read(authSessionProvider.notifier).completeOnboarding(mobile: '9999999999', displayName: 'రవి', token: 't-token'));
    await _frames(tester, 24);
    return (box, said);
  }

  testWidgets('somebody who wants a fridge: their own lines and one offer; answered once, it never comes again', (tester) async {
    final api = _Api([
      _lines(me: ['దగ్గరలో ఫ్రిజ్ షాపులు చూపించు', 'ఫ్రిజ్‌లు పోల్చి చెప్పు', 'ఈ నెల ఖర్చు ఎంత?', 'సాయంత్రం ఏం వండాలి?'], offer: _fridge),
    ]);
    final (box, said) = await open(tester, api);
    expect(find.text(_fridge['words']!), findsOneWidget);
    await _save(tester, 'you-1-buyer');
    await tester.tap(find.byKey(const Key('askodoxSideTab')));
    await _frames(tester, 6);
    expect(find.text('ఫ్రిజ్‌లు పోల్చి చెప్పు'), findsOneWidget);
    expect(find.text('కరెంట్ బిల్ ఎప్పుడు కట్టాలి?'), findsNothing, reason: 'not the fixed four');
    await _save(tester, 'you-2-buyer-open');
    await tester.tap(find.byKey(const Key('askodoxSideTab')));
    await _frames(tester, 4);

    await tester.tap(find.byKey(const Key('askodoxHomeOfferYes')));
    await _frames(tester, 30);
    expect(said.single, contains(_fridge['say']!));
    expect(box.read(askodoxHomeForYouProvider).hasOffer, isFalse);
    expect((await SharedPreferences.getInstance()).getStringList(askodoxHomeForYouNoKey), ['f1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('somebody who looks for work sees work; lines still being made are looked for once more', (tester) async {
    final api = _Api([
      _lines(making: true),
      _lines(me: ['దగ్గరలో డ్రైవర్ ఉద్యోగాలు', 'నా రెజ్యూమె తయారు చెయ్యి', 'ఇంటర్వ్యూలో ఏం అడుగుతారు?', 'ఈ నెల ఖర్చు ఎంత?'],
          offer: {'id': 'w1', 'words': 'డ్రైవర్ ఉద్యోగం వెతుకుతున్నారు. కొత్తగా వచ్చినవి చూడనా?', 'say': 'కొత్త డ్రైవర్ ఉద్యోగాలు చూపించు'}),
    ]);
    await open(tester, api);
    await tester.tap(find.byKey(const Key('askodoxSideTab')));
    await _frames(tester, 6);
    expect(find.text('దగ్గరలో మంచి షాప్ చూపించు'), findsOneWidget, reason: 'nothing known yet: the fixed lines');
    await tester.pump(AskodoxHomeForYouStore.making);
    await _frames(tester, 6);
    expect(api.looks, 2);
    expect(find.text('నా రెజ్యూమె తయారు చెయ్యి'), findsOneWidget);
    await _save(tester, 'you-3-job');
    await tester.pump(AskodoxHomeForYouStore.making * 2);
    expect(api.looks, 2, reason: 'one more look, not for ever');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tailor on My Business sees a tailor\'s day, and the phone keeps it for the next start', (tester) async {
    final api = _Api([
      _lines(shop: ['ఈ రోజు ఇవ్వాల్సిన బట్టలు', 'కొత్త కొలతలు రాసుకో', 'బాకీ ఎవరివి?', 'బ్లౌజ్ ఆఫర్ పెట్టు'], own: true),
    ]);
    await open(tester, api, seller: true);
    await tester.tap(find.byKey(const Key('askodoxSideTab')));
    await _frames(tester, 6);
    expect(find.text('ఈ రోజు ఇవ్వాల్సిన బట్టలు'), findsOneWidget);
    await _save(tester, 'you-4-tailor');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(askodoxOwnShopPrefsKey), isTrue);
    expect(prefs.getString(askodoxHomeForYouKey), contains('కొత్త కొలతలు'));
    expect(tester.takeException(), isNull);
  });

  test('each business has its own lines; one without any never shows another one\'s', () {
    final you = AskodoxHomeForYou.fromJson({
      'me': ['m'], 'shop': ['first'], 'shops': {'h1': ['టేబుల్ బుకింగ్‌లు'], 'c1': ['ఈ రోజు కోళ్ల రేటు'], 'x': const <String>[]},
    });
    expect(you.asks(seller: true, shop: 'c1'), ['ఈ రోజు కోళ్ల రేటు']);
    expect(you.asks(seller: true, shop: 'h1'), ['టేబుల్ బుకింగ్‌లు']);
    expect(you.asks(seller: true, shop: 'x'), isEmpty);
    expect(you.asks(seller: false, shop: 'c1'), ['m']);
    expect(AskodoxHomeForYou.fromJson(you.toJson()).shops, you.shops, reason: 'kept on the phone');
    expect(const AskodoxHomeForYou(shop: ['only']).asks(seller: true, shop: 'c1'), ['only'], reason: 'one business: as before');
  });

  testWidgets('left yesterday: whoever owns a shop opens on My Business, whoever does not on Me', (tester) async {
    final long = DateTime.now().subtract(const Duration(hours: 9)).millisecondsSinceEpoch;
    var (box, _) = await open(tester, _Api([_lines(own: true)]), more: {askodoxLeftAtPrefsKey: long, askodoxOwnShopPrefsKey: true});
    expect(box.read(askodoxSellerModeProvider), isTrue);
    (box, _) = await open(tester, _Api([_lines()]), seller: true, more: {askodoxLeftAtPrefsKey: long, askodoxOwnShopPrefsKey: false});
    expect(box.read(askodoxSellerModeProvider), isFalse);
  });

  testWidgets('something remembered was deleted: the lines leave the phone at once; they only work in a shop: nothing is kept', (tester) async {
    final api = _Api([
      {..._lines(me: ['ఉంగరం చూపించు', 'ఉంగరం ధరలు']), 'own_shop': null},
    ]);
    final (box, _) = await open(tester, api, more: {askodoxOwnShopPrefsKey: false});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(askodoxOwnShopPrefsKey), isNull);
    expect(box.read(askodoxHomeForYouProvider).me, hasLength(2));
    await box.read(askodoxHomeForYouProvider.notifier).forgotten();
    expect(box.read(askodoxHomeForYouProvider).me, isEmpty);
    expect(prefs.getString(askodoxHomeForYouKey), isNull);
  });

  testWidgets('the app stayed in memory overnight: the empty Home opens on their side all the same', (tester) async {
    final (box, _) = await open(tester, _Api([_lines(own: true)]));
    expect(box.read(askodoxSellerModeProvider), isFalse);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(askodoxLeftAtPrefsKey, DateTime.now().subtract(const Duration(hours: 9)).millisecondsSinceEpoch);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _frames(tester, 6);
    expect(box.read(askodoxSellerModeProvider), isTrue);
  });

  test('the side the app opens on', () {
    final now = DateTime(2027, 1, 2, 9);
    bool opens({required bool last, bool? own, int? hours}) => askodoxOpeningSide(
        last: last, ownShop: own, leftAt: hours == null ? null : now.subtract(Duration(hours: hours)), now: now);
    expect(opens(last: false, own: true, hours: 8), isTrue);
    expect(opens(last: true, own: false, hours: 8), isFalse);
    expect(opens(last: false, own: true, hours: 1), isFalse, reason: 'back soon: where they were');
    expect(opens(last: true, hours: 8), isTrue, reason: 'nothing known: as it was left');
    expect(opens(last: true, own: false), isTrue);
  });

  test('it goes with the account', () {
    expect(askodoxAccountScopedKeys, containsAll([askodoxHomeForYouKey, askodoxHomeForYouNoKey, askodoxLeftAtPrefsKey, askodoxOwnShopPrefsKey]));
  });

  test('odd answers are no lines', () {
    final odd = AskodoxHomeForYou.fromJson({'me': 'x', 'shop': [null, ' ', 'బిల్ చేయి'], 'offer': 'no'});
    expect(odd.me, isEmpty);
    expect(odd.hasOffer, isFalse);
    expect(odd.asks(seller: true), isNotEmpty);
  });
}
