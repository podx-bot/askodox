@Timeout(Duration(minutes: 2))
library;

// ONE NAME ON TOP: Me, or one of my businesses, in the real app (owner 2027-01-02, docs/designs/one-name-on-top/). He chose
// Amaravathi Grand on the three lines and the top still said "Me". With SHOTS=<folder> it also saves pictures there.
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
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/application/my_place.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAssistantServiceProvider;
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show LookShopApi, lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();

Map<String, Object?> _shop(String id, String name, String te, String en, {String role = 'owner', String status = 'open', String note = ''}) => {
      'id': id, 'name': name, 'role': role, 'status': status, 'status_note': note,
      'kit': {'names': [{'key': id, 'te': te, 'en': en}]},
    };

final _hotel = _shop('h1', 'అమరావతి గ్రాండ్', 'హోటల్', 'Hotel');
final _chicken = _shop('c1', 'చికెన్ మరియు మటన్ షాప్', 'చికెన్, మటన్', 'Chicken and mutton');

class _Api extends LookShopApi {
  _Api(this.shops);
  List<Map<String, Object?>>? shops;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path == '/api/pos/businesses') {
      final now = shops;
      if (now == null) return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'no net'));
      return ApiSuccess<T>({'businesses': now} as T);
    }
    if (path.startsWith('/api/me/home-asks')) {
      return ApiSuccess<T>({
        'me': ['ఈ నెల ఖర్చు ఎంత?'], 'shop': ['టేబుళ్లు ఎన్ని ఖాళీ?'],
        'shops': {'h1': ['టేబుళ్లు ఎన్ని ఖాళీ?'], 'c1': ['ఈ రోజు కోళ్ల రేటు పెట్టు']}, 'own_shop': true,
      } as T);
    }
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

typedef _App = ({ProviderContainer box, List<Map<String, Object?>> sent, Future<void> Function(String, Map<String, Object?>) say});

Future<_App> _open(WidgetTester tester, _Api api, {Size size = const Size(390, 844), double letters = 1, Map<String, Object> more = const {}}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = letters;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  AskodoxLook.setFresh(true);
  askodoxNewLookMay.value = true;
  SharedPreferences.setMockInitialValues({
    'askodox.onboarding.complete': true, 'askodox.auth.token': 't-token', 'askodox.profile.mobile': '919999999999',
    'askodox.profile.name': 'రవి', 'askodox.locale': 'te', askodoxNewLookMayKey: true, ...more,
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
  Future<void> say(String words, Map<String, Object?> decision) async {
    next = decision;
    box.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.ask(words);
    await _frames(tester, 40);
  }

  return (box: box, sent: sent, say: say);
}

String _top(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('askodoxHeaderSide'))).data!;

Future<void> _tap(WidgetTester tester, String key) async {
  final one = find.byKey(ValueKey(key));
  await tester.ensureVisible(one.last);
  await _frames(tester, 3);
  await tester.tap(one.last);
  await _frames(tester, 14);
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
      ..whose = ''
      ..open = false
      ..ask('');
  });

  testWidgets('chosen on the three lines = chosen: the name on top, the work and the talks go there', (tester) async {
    final app = await _open(tester, _Api([_hotel, _chicken, _shop('x1', 'మూసిన షాప్', 'కిరాణా', 'Kirana', status: 'closed')]));
    expect(_top(tester), 'నేను');
    await _save(tester, 'top-1-me');
    await app.say('నాకు ఒక చీర కావాలి', {'reply': 'ఎంతలో కావాలి?'});
    expect(app.sent.last['capabilities']! as List, containsAll(['auto_side', 'place_on_top', 'buyer_mode']));

    await tester.tap(find.byKey(const Key('askodoxHeaderMenu')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('askodoxPlace-h1')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxPlace-x1')), findsNothing, reason: 'closed for good: nowhere to stand');
    expect(find.byKey(const ValueKey('askodoxMenuRecent-0')), findsOneWidget, reason: 'the saree talk is the person\'s own');
    await _save(tester, 'top-2-three-lines');
    await _tap(tester, 'askodoxPlace-h1');
    await _frames(tester);
    expect(_top(tester), 'అమరావతి గ్రాండ్');
    expect(app.box.read(askodoxPlaceProvider), const AskodoxMyPlace.business('h1', name: 'అమరావతి గ్రాండ్'));
    expect(find.text('ఎంతలో కావాలి?'), findsNothing, reason: 'another place, its own Home; the old talk is in the history');
    await _save(tester, 'top-3-hotel');

    // Its own ready lines, and the words go to the brain as this business.
    await tester.tap(find.byKey(const Key('askodoxSideTab')));
    await _frames(tester, 6);
    expect(find.text('టేబుళ్లు ఎన్ని ఖాళీ?'), findsOneWidget);
    await app.say('ఈ రోజు ఎంత?', {'reply': '₹8,420.'});
    expect((app.sent.last['work']! as Map)['shop'], 'h1');
    expect(app.sent.last['capabilities']! as List, contains('seller_mode'));

    // The three lines show this place's talks only; the other business has none yet.
    await tester.tap(find.byKey(const Key('askodoxHeaderMenu')));
    await _frames(tester);
    expect(find.text('ఈ రోజు ఎంత?').last, findsOneWidget);
    expect(find.text('నాకు ఒక చీర కావాలి'), findsNothing);
    await _tap(tester, 'askodoxPlace-c1');
    await _frames(tester);
    expect(_top(tester), 'చికెన్ మరియు మటన్ షాప్');
    await tester.tap(find.byKey(const Key('askodoxHeaderMenu')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('askodoxMenuRecent-0')), findsNothing);
    await tester.tapAt(const Offset(385, 600));
    await _frames(tester);

    // An old talk opens in its own place.
    final saree = app.box.read(askodoxConversationArchiveProvider).firstWhere((c) => c.title.contains('చీర'));
    app.box.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.restore(saree.id);
    await _frames(tester, 24);
    expect(_top(tester), 'నేను');
    expect(find.text('ఎంతలో కావాలి?'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the words go to a business by themselves, one line says it, and one tap comes back and stays', (tester) async {
    final app = await _open(tester, _Api([_hotel, _chicken]));
    await app.say('చికెన్ షాపులో ఈ రోజు ఎంత?', {'reply': 'చికెన్ షాపులో ₹480.', 'switch_mode': 'seller', 'switch_shop': 'c1'});
    expect(_top(tester), 'చికెన్ మరియు మటన్ షాప్');
    expect(find.text('చికెన్ మరియు మటన్ షాప్ కి మారాను'), findsOneWidget);
    await _save(tester, 'top-4-moved');
    // From one business to the other.
    await app.say('హోటల్ కి కస్టమర్లు తగ్గిపోతున్నారు', {'reply': 'రెండు కారణాలు కావచ్చు.', 'switch_shop': 'h1'});
    expect(_top(tester), 'అమరావతి గ్రాండ్');
    expect(find.byKey(const Key('askodoxMovedBack')), findsOneWidget, reason: 'only the last line leads back');
    await tester.tap(find.byKey(const Key('askodoxMovedBack')));
    await _frames(tester, 6);
    expect(_top(tester), 'చికెన్ మరియు మటన్ షాప్');
    // Sent back by hand: this talk stays; another place is only offered.
    await app.say('హోటల్ లో టేబుల్ ఖాళీయా?', {'reply': '4 ఖాళీ.', 'switch_shop': 'h1', 'suggestions': ['బుక్ చేయి', 'వద్దు']});
    expect((app.sent.last['work']! as Map)['whose'], 'held');
    expect(_top(tester), 'చికెన్ మరియు మటన్ షాప్');
    expect(find.text('అమరావతి గ్రాండ్ కి మారండి'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxSwitchMode-seller')));
    await _frames(tester, 6);
    expect(_top(tester), 'అమరావతి గ్రాండ్');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the name on top opens the same list; no shop yet: one row leads to the first one', (tester) async {
    final app = await _open(tester, _Api([]), size: const Size(320, 568), letters: 1.3);
    await tester.tap(find.byKey(const Key('askodoxHeaderSideSwitch')));
    await _frames(tester);
    expect(find.byKey(const ValueKey('askodoxPlace-me')), findsOneWidget);
    await _save(tester, 'top-5-no-shop');
    await _tap(tester, 'askodoxPlace-new');
    await _frames(tester);
    expect(_top(tester), 'నా బిజినెస్');
    expect(app.box.read(askodoxPlaceProvider), const AskodoxMyPlace.business(''));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a small phone, big letters and a long name fit; without net the last name stands there', (tester) async {
    final more = <String, Object>{'askodox.mode.seller.v1': true, askodoxMoneyShopKey: 'c1', askodoxPlaceNamePrefsKey: ['c1', 'శ్రీ వెంకటేశ్వర చికెన్ మరియు మటన్ సెంటర్']};
    await _open(tester, _Api(null), size: const Size(320, 568), letters: 1.4, more: more);
    expect(_top(tester), 'శ్రీ వెంకటేశ్వర చికెన్ మరియు మటన్ సెంటర్');
    await _save(tester, 'top-6-small');
    await tester.tap(find.byKey(const Key('askodoxHeaderSideSwitch')));
    await _frames(tester);
    expect(find.byKey(const Key('askodoxPlaceRetry')), findsOneWidget, reason: 'nothing is hidden when the list did not come');
    expect(find.byKey(const ValueKey('askodoxPlace-new')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('a talk belongs to one place; an old one that does not say stands everywhere it may belong to', () {
    AskodoxConversationSnapshot talk(String side, [String shop = '']) => AskodoxConversationSnapshot.fromJson(AskodoxConversationSnapshot(
            id: 't', title: 't', updatedAt: DateTime(2027), status: AskodoxConversationStatus.active, data: const {}, side: side, shop: shop)
        .toJson())!;
    expect(talk('seller', 'h1').isOf(seller: true, shop: 'h1'), isTrue);
    expect(talk('seller', 'h1').isOf(seller: true, shop: 'c1'), isFalse);
    expect(talk('seller').isOf(seller: true, shop: 'c1'), isTrue);
    expect(talk('buyer').isOf(seller: true, shop: 'c1'), isFalse);
    expect(talk('').isOf(seller: false), isTrue);
    final shops = askodoxLivingShops([_hotel, _shop('s', 'S', '', '', status: 'closed'), _shop('n', 'N', '', '', status: 'closed', note: 'setup')]);
    expect([for (final s in shops) s['id']], ['h1', 'n'], reason: 'one being set up is theirs already');
  });
}
