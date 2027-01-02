@Timeout(Duration(minutes: 2))
library;

// "I HAVE PREPARED THIS FOR YOU" in the real app (owner 2027-01-02, docs/designs/prepared-for-you/): the offer under the answer, what will be
// kept, the yes, and where it lives. With SHOTS=<folder> it also saves pictures there.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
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
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart' show askodoxAssistantServiceProvider;
import 'package:podx/features/steps/presentation/due_reminders_steps_screen.dart';
import 'package:podx/features/vault/vault_logic.dart';
import 'package:podx/features/vault/vault_screen.dart';
import 'package:podx/features/vault/vault_store.dart';
import 'package:podx/services/chat_attachment_service.dart';
import 'package:podx/services/in_app_assistant_service.dart';
import 'package:podx/services/media_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show LookShopApi, lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();

const _tablets = {
  'id': 'd1', 'kind': 'remember', 'kind_te': 'గుర్తు', 'title': 'నాన్నగారి మాత్రలు', 'last4': '', 'due_on': '2027-01-03', 'amount_paise': null, 'every': 'day', 'status': 'on',
  'when_te': 'ప్రతి రోజూ, ఉదయం 8 గంటలకు, రాత్రి 8 గంటలకు', 'when_hi': 'हर दिन, सुबह 8 बजे, रात 8 बजे', 'when_en': 'every day, 8 am, 8 pm',
};
const _rent = {
  'id': 'd2', 'kind': 'rent', 'kind_te': 'అద్దె', 'title': '', 'last4': '', 'due_on': '2027-01-05', 'amount_paise': 800000, 'every': 'month', 'status': 'on',
};

class _Api extends LookShopApi {
  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path == '/api/pos/businesses') return ApiSuccess<T>({'businesses': const <Object>[]} as T);
    if (path == '/api/me/due') return ApiSuccess<T>({'reminders': const [_tablets, _rent]} as T);
    return super.get<T>(path, options: options);
  }
}

class _Files implements AskodoxVaultFiles {
  final Map<String, Uint8List> kept = {};
  @override
  Future<String> save(String id, Uint8List bytes) async {
    kept['$id.jpg'] = bytes;
    return '$id.jpg';
  }

  @override
  Future<Uint8List?> read(String name) async => kept[name];

  @override
  Future<void> remove(String name) async => kept.remove(name);
}

class _Picker implements AskodoxMediaPicker {
  @override
  Future<List<ChatAttachment>> pick(String source) async => [ChatAttachment(name: 'bill.jpg', bytes: Uint8List.fromList(const [1, 2, 3]), mimeType: 'image/jpeg')];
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

  testWidgets('offer, show, yes; the page shows its times; a warranty stays on the phone with its bill', (tester) async {
    tester.view.physicalSize = const Size(390, 844) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    AskodoxLook.setFresh(true);
    askodoxNewLookMay.value = true;
    // A paper kept long ago on this phone: the chat's yes must never write over it.
    final old = askodoxVaultEncode([const AskodoxVaultPaper(id: 'old', item: 'Mixer')]);
    SharedPreferences.setMockInitialValues({
      'askodox.onboarding.complete': true, 'askodox.auth.token': 't-token', 'askodox.profile.mobile': '919999999999',
      'askodox.profile.name': 'రవి', 'askodox.locale': 'te', askodoxNewLookMayKey: true, askodoxVaultPrefsKey: old,
    });
    AskodoxStartupHint.onboardingComplete = true;
    final sent = <Map<String, Object?>>[];
    var next = <String, Object?>{};
    final ai = InAppAssistantService(client: MockClient((request) async {
      if (!request.url.path.contains('/assistant')) return http.Response('{}', 200);
      sent.add(Map<String, Object?>.from(jsonDecode(request.body) as Map));
      return http.Response.bytes(
          utf8.encode('${jsonEncode({'type': 'final', 'decision': {'domain': 'GENERAL', 'transactional': false, 'source': 'universal_ai', 'confidence': 1.0, ...next}})}\n'),
          200, headers: {'content-type': 'application/x-ndjson; charset=utf-8'});
    }));
    final kept = _Files();
    await tester.pumpWidget(RepaintBoundary(
      key: _shot,
      child: ProviderScope(key: UniqueKey(), overrides: [
        apiClientProvider.overrideWithValue(_Api()),
        askodoxAssistantServiceProvider.overrideWithValue(ai),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
        connectivityStatusProvider.overrideWith((ref) => Stream.value(ConnectivityStatus.online)),
        askodoxVaultFilesProvider.overrideWithValue(kept),
        askodoxMediaPickerProvider.overrideWithValue(_Picker()),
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

    const offer = 'నాన్నగారి మాత్రలకి ఉదయం 8, రాత్రి 8 గుర్తు సిద్ధం చేశాను, ఒకసారి చూస్తారా?';
    await say('మా నాన్నగారు బీపీ మాత్రలు ఉదయం 8, రాత్రి 8 కి వేసుకోవాలి, రోజూ మర్చిపోతున్నారు', {
      'reply': 'వారానికి సరిపడా గదులున్న మాత్రల డబ్బా కొనండి, ఆదివారం నింపి పెట్టండి. ఖాళీ గది చూస్తే వేసుకున్నారో లేదో మీకు తెలుస్తుంది.\n\n$offer',
      'suggestions': ['చూపించు', 'వద్దు'],
    });
    expect(find.textContaining('ఒకసారి చూస్తారా?'), findsWidgets);
    expect(find.text('చూపించు'), findsWidgets);
    await _save(tester, 'ready-1-offer');
    await say('చూపించు', {
      'action': 'keep',
      'reply': '**నాన్నగారి మాత్రలు**: ప్రతి రోజూ, ఉదయం 8 గంటలకు, రాత్రి 8 గంటలకు. ఆ సమయానికి మీ ఫోన్‌కి నోటిఫికేషన్ వస్తుంది. ఇలా ఉంచనా?',
      'suggestions': ['అవును', 'సరిచెయ్యి', 'కాదు'],
    });
    await _save(tester, 'ready-2-shown');
    await say('అవును', {
      'action': 'keep',
      'reply': 'సరే, ఉంచాను. మొదటిది శనివారం, జనవరి 2, రాత్రి 8 గంటలకు. ఇంకోటి కావాలంటే ఇలాగే చాట్‌లో చెప్పండి చాలు.',
      'app_action': {'key': 'where_b_duephoto', 'route': '/me/due-reminders', 'label': 'గుర్తులు', 'stay': 'yes'},
    });
    expect(find.text('గుర్తులు'), findsWidgets);
    await _save(tester, 'ready-3-kept');

    // A warranty: this phone keeps it, beside what was there.
    await say('అవును', {
      'action': 'keep',
      'reply': 'సరే, ఉంచాను. ఇప్పుడు బిల్లు ఫోటో కూడా పెట్టండి: రిపేర్‌కి వెళ్తే అదే అడుగుతారు.',
      'keep': [{'kind': 'warranty', 'id': 'p1', 'item': 'Samsung ఫ్రిజ్', 'shop': 'రిలయన్స్ డిజిటల్', 'bought_on': '2027-01-02', 'until': '2029-01-02'}],
      'app_action': {'key': 'where_b_vault', 'route': '/me/vault?paper=p1&photo=camera', 'label': 'బిల్లు ఫోటో పెట్టు', 'stay': 'yes'},
    });
    expect([for (final p in box.read(askodoxVaultProvider).papers) p.item], ['Mixer', 'Samsung ఫ్రిజ్']);
    expect(box.read(askodoxVaultProvider).papers.last.warrantyUntil, '2029-01-02');
    await _save(tester, 'ready-4-warranty');

    final context = tester.element(find.byType(Navigator).last);
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const AskodoxVaultScreen(startPhoto: 'camera', paper: 'p1'))));
    await _frames(tester, 20);
    expect(kept.kept.keys, ['p1.jpg'], reason: 'the photo joins the paper that was kept; no second paper, nothing read by AI');
    expect(box.read(askodoxVaultProvider).papers.length, 2);
    unawaited(Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => const AskodoxDueRemindersScreen())));
    await _frames(tester, 24);
    expect(find.text('ప్రతి రోజూ, ఉదయం 8 గంటలకు, రాత్రి 8 గంటలకు'), findsOneWidget);
    expect(find.text('ఇవి మీకు గుర్తు చేస్తాను'), findsOneWidget);
    expect(find.byKey(const Key('askodoxDuePaid_d1')), findsNothing, reason: 'nothing to pay there');
    expect(find.byKey(const Key('askodoxDueStop_d1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxDuePaid_d2')), findsOneWidget);
    await _save(tester, 'ready-5-page');
    expect(tester.takeException(), isNull);
  });

  test('what is kept on the phone comes only from a warranty of the server', () {
    final d = InAppAssistantDecision.fromJson({
      'reply': 'ok', 'domain': 'GENERAL', 'transactional': false, 'action': 'keep', 'confidence': 1.0, 'source': 'universal_ai',
      'keep': [{'kind': 'warranty', 'id': 'p1', 'item': 'TV', 'bought_on': 'soon'}, {'kind': 'list', 'id': 'x', 'item': 'y'}, 'no'],
    });
    expect([for (final k in d.keep) askodoxVaultOfChat(k)?.item], ['TV', null]);
    expect(askodoxVaultOfChat(d.keep.first)?.boughtOn, '');
  });
}
