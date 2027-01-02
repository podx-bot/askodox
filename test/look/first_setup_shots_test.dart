// The sound setup and the introduction right after the sign-in, walked with the real widgets (owner 2027-01-02,
// docs/designs/opening-pages, part 2). With SHOTS=<folder> every page is saved as a picture (.github/workflows/look-opening.yml).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/app_files/app_picture.dart';
import 'package:podx/core/i18n/app_words.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/money_home/pay_voice_first_screen.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/signup_interview/interview_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show lookFont;

final _folder = Platform.environment['SHOTS'] ?? '';
final _shot = GlobalKey();
const _files = 'backend/app/assets/app_files';
const _alerts = MethodChannel('com.askodox.app/payment_alerts');

/// The server of the introduction: what it says next is [now].
class _Talk implements ApiClient {
  Map<String, Object?> now = const {};
  Map<String, Object?> after = const {};
  final asked = <String>[];

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    return ApiSuccess((path.startsWith('/api/me/interview') ? now : <String, Object?>{}) as T);
  }

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    asked.add(path);
    if (path.startsWith('/api/me/interview')) now = after;
    return ApiSuccess((path.startsWith('/api/me/interview') ? now : <String, Object?>{}) as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

Map<String, Object?> _line(String text, {List<String> chips = const []}) => {'who': 'askodox', 'text': text, 'chips': chips};
Map<String, Object?> _said(String text) => {'who': 'me', 'text': text};

final _talking = <String, Object?>{
  'status': 'open',
  'turns': [
    _line('నమస్తే రవి గారు! నేను ASKODOX, మీ పనుల్లో సాయం చేసే AI ని. ముందు మీ గురించి, మీ పని గురించి కొంచెం మాట్లాడుకుందాం.'),
    _line('మీరు ఏం చేస్తుంటారు? ఉద్యోగమా, వ్యాపారమా, చదువా, పని వెతుకుతున్నారా?'),
    _said('ఊళ్లో టిఫిన్ షాపు ఉంది'),
    _line('బాగుంది. మీ షాపు ఎక్కడ ఉంది? ఇప్పుడు షాప్ దగ్గరే ఉంటే కింద బటన్ నొక్కండి.', chips: const ['తర్వాత చెప్తా']),
  ],
  'filled': {
    'me': ['రవి కుమార్'],
    'business': ['టిఫిన్ షాపు', 'ఉదయం 6 నుండి 11'],
  },
  'asking': {'item': 'location', 'ref': 'shop-0'},
};

Map<String, Object?> _feature(String id, String name, String why, {bool said = false}) =>
    {'id': id, 'name': name, 'why': why, 'how': '$why ఇలా వాడండి.', 'route': '/x', 'act': 'show', 'side': 'business', 'said': said};

final _review = <String, Object?>{
  'status': 'review',
  'turns': [_line('ఇవి చూడండి. సరిగ్గా ఉన్నాయా?')],
  'preview': {
    'me': [
      {'ref': 'me-0', 'text': 'రవి కుమార్'},
      {'ref': 'me-1', 'text': 'రోజూ ఉదయం 5 కి లేస్తారు'},
    ],
    'shops': [
      {
        'ref': 'shop-0', 'name': 'రవి టిఫిన్స్', 'kind': 'టిఫిన్ షాపు', 'town': 'ఉయ్యూరు',
        'pages': ['సరుకులు, రేట్లు', 'బిల్లు', 'బాకీలు', 'లైవ్ ఆర్డర్లు'], 'missing': <String>[],
      },
    ],
    'features': [_feature('items_media', 'వీడియోతో సరుకులు', 'షాపు వీడియో ఒక్కటి తీస్తే సరుకులు నేనే రాస్తాను.')],
  },
};

final _done = <String, Object?>{
  'status': 'done',
  'turns': [_line('అయిపోయింది.')],
  'result': {
    'shops': [
      {'id': 's1', 'name': 'రవి టిఫిన్స్'},
    ],
    'skipped': <Object?>[],
    'features': [
      _feature('items_media', 'వీడియోతో సరుకులు', 'షాపు వీడియో ఒక్కటి తీస్తే సరుకులు నేనే రాస్తాను.', said: true),
      _feature('dues', 'బాకీలు', 'ఎవరు ఎంత ఇవ్వాలో గుర్తు పెట్టుకుని నేనే గుర్తు చేస్తాను.'),
    ],
  },
};

Future<void> _frames(WidgetTester tester, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _save(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  if (_folder.isEmpty) return;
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

Future<void> _open(WidgetTester tester, String path, Size size, _Talk talk, {double letters = 1, bool dark = false, String phone = 'te'}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  tester.view.padding = const FakeViewPadding(top: 56, bottom: 32);
  tester.view.viewPadding = const FakeViewPadding(top: 56, bottom: 32);
  addTearDown(tester.view.reset);
  AskodoxLook.setDark(dark);
  addTearDown(() => AskodoxLook.setDark(false));
  final list = File('backend/app/assets/app_words/$phone.json');
  if (list.existsSync()) askodoxSetWordsForTest(phone, (jsonDecode(list.readAsStringSync()) as Map).cast<String, String>());
  askodoxWordsLanguage = phone;
  addTearDown(() => askodoxWordsLanguage = '');
  SharedPreferences.setMockInitialValues({});
  final router = GoRouter(initialLocation: path, routes: [
    GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('HOME'))),
    GoRoute(path: '/sound', builder: (_, __) => const AskodoxPayVoiceFirstScreen(next: '/talk')),
    GoRoute(path: '/talk', builder: (_, __) => const AskodoxSignupInterviewScreen()),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(talk),
        askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(talk, authToken: 't')),
        askodoxSignedApiProvider.overrideWithValue(SignedApiClient(talk, 't')),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        locale: Locale(phone),
        supportedLocales: [Locale(phone), const Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: router,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters), disableAnimations: true), child: child!),
      ),
    ),
  ));
  await _frames(tester);
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pump();
  await tester.tap(find.byKey(Key(key)));
  await _frames(tester);
}

void main() {
  late Map<String, Object?> phone;

  setUpAll(() async {
    await lookFont('AskodoxBrand', ['assets/fonts/brand/AskodoxBrand-Black.otf']);
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('NotoSansDevanagari', ['assets/fonts/noto/NotoSansDevanagari-Regular.ttf', 'assets/fonts/noto/NotoSansDevanagari-Bold.ttf']);
    for (final script in ['Tamil', 'Malayalam']) {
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
    phone = {
      'listenerDeclared': true, 'listenerAllowed': false, 'listenerPageDirect': true, 'personalEnabled': false, 'enabled': false,
      'batteryUnrestricted': false, 'autostartPage': true, 'maker': 'xiaomi',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_alerts, (call) async {
      if (call.method == 'configure') phone = {...phone, 'personalEnabled': true};
      return switch (call.method) { 'status' || 'configure' => phone, 'installedApps' => <Object?>[], 'events' => '[]', _ => null };
    });
  });
  tearDown(() {
    AskodoxAppPictures.instance.fetch = null;
    askodoxGuideSwitchOn = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_alerts, null);
  });

  /// Back from a page of the phone, where [now] was switched on.
  Future<void> back(WidgetTester tester, Map<String, Object?> now) async {
    phone = {...phone, ...now};
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _frames(tester);
  }

  Future<void> sound(WidgetTester tester, String name) async {
    await _save(tester, '$name-11-sound-1-on');
    await _tap(tester, 'askodoxPayVoiceFirstYes');
    await _save(tester, '$name-11-sound-2-access');
    await _tap(tester, 'askodoxPayVoiceFirstNo'); // the switch is grey
    await _save(tester, '$name-11-sound-2-grey');
    await _tap(tester, 'askodoxPayVoiceFirstNo');
    await _tap(tester, 'askodoxPayVoiceFirstYes');
    await back(tester, {'listenerAllowed': true});
    await _save(tester, '$name-11-sound-3-battery');
    await _tap(tester, 'askodoxPayVoiceFirstYes');
    await back(tester, {'batteryUnrestricted': true});
    await _save(tester, '$name-11-sound-4-autostart');
    await _tap(tester, 'askodoxPayVoiceFirstYes');
    await back(tester, {});
    await _save(tester, '$name-12-test-1');
    await _tap(tester, 'askodoxPayVoiceFirstYes');
    await _save(tester, '$name-12-test-2-heard');
    await _tap(tester, 'askodoxPayVoiceFirstHeardNo');
    await _save(tester, '$name-12-test-3-not-heard');
    await _tap(tester, 'askodoxPayVoiceFirstPlay'); // the big speaker itself plays it too
    await _tap(tester, 'askodoxPayVoiceFirstHeardYes');
    expect(find.byKey(const Key('askodoxPayVoiceFirstDone')), findsOneWidget);
    await _save(tester, '$name-12-test-4-done');
    await _tap(tester, 'askodoxPayVoiceFirstContinue');
  }

  Future<void> introduction(WidgetTester tester, _Talk talk, String name) async {
    expect(find.byKey(const Key('askodoxInterviewFill')), findsOneWidget);
    await _save(tester, '$name-13-talk');
    talk.after = _review;
    await _tap(tester, 'askodoxInterviewShow');
    // what was built is read from its top, its three answers stand under it without scrolling
    expect(find.byKey(const Key('askodoxInterviewYes')).hitTestable(), findsOneWidget);
    await _save(tester, '$name-14-review');
    talk.after = _done;
    await _tap(tester, 'askodoxInterviewYes');
    expect(talk.asked, contains('/api/me/interview/confirm'));
    expect(find.byKey(const Key('askodoxInterviewHome')).hitTestable(), findsOneWidget);
    await _save(tester, '$name-14-done');
    await _tap(tester, 'askodoxInterviewHome');
    expect(find.text('HOME'), findsOneWidget);
  }

  Future<void> walk(WidgetTester tester, String name, Size size, {double letters = 1, bool dark = false, String phone = 'te'}) async {
    final talk = _Talk()
      ..now = _talking
      ..after = _talking;
    await _open(tester, '/sound', size, talk, letters: letters, dark: dark, phone: phone);
    await sound(tester, name);
    await introduction(tester, talk, name);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets('a phone, Telugu: the sound setup, the introduction, Home', (t) => walk(t, 'te', const Size(360, 780)));
  testWidgets('a small phone with big letters, Tamil', (t) => walk(t, 'small-ta', const Size(320, 568), letters: 1.3, phone: 'ta'));
  testWidgets('Malayalam, the longest words, on a phone', (t) => walk(t, 'ml', const Size(360, 740), letters: 1.15, phone: 'ml'));
  testWidgets('a tablet lying down, Hindi, dark', (t) => walk(t, 'tablet-hi', const Size(1180, 820), dark: true, phone: 'hi'));
}
