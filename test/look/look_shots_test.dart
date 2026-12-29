@Tags(['screen-audit'])
@Timeout(Duration(seconds: 90))
library;

// PICTURES OF THE REAL APP for the owner (he reads pictures, not text; owner 2026-12-19). The real app (router, shell,
// theme, fonts) on a small phone, a normal phone and a tablet, with a fake server that knows one shop. Writes
// build/look_shots/<name>.png. Runs only in .github/workflows/look-shots.yml. Names and amounts are examples.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/app.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/core/flags/askodox_release_phase.dart' show askodoxPlansShown;
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_new_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/providers/offline_providers.dart';
import 'package:podx/core/offline/offline_models.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/buddy/buddy_store.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'order_demo.dart';

final _now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)); // the shop's day is India's
String _day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

String plans = 'before';

class LookShopApi implements ApiClient {
  final asked = <String>[];

  Object? _answer(String path) {
    asked.add(path);
    final order = orderDemoAnswer(path, now: _now);
    if (order != null) return order;
    if (path == '/api/pos/businesses') {
      return {
        'businesses': [
          {'id': 'S1', 'name': 'చికెన్ మరియు మటన్ షాప్', 'role': 'owner', 'status': 'open'}
        ]
      };
    }
    if (path.endsWith('/hub/month')) {
      final y = _now.subtract(const Duration(days: 1));
      return {
        'today': _day(_now),
        'days': [
          {'date': _day(y), 'paise': 778000},
          {'date': _day(_now), 'paise': 842000},
        ],
      };
    }
    if (path.endsWith('/hub')) {
      return {
        'role': 'owner',
        'date': _day(_now),
        'sales': {'paise': 842000, 'bills': 12},
        'dues': {'paise': 125000, 'people': 1},
        'orders': {'new': 0},
        'menu': {'low_stock': 0},
      };
    }
    if (path.endsWith('/bills')) {
      String at(int days, int h, int m) =>
          DateTime(_now.year, _now.month, _now.day - days, h, m).toIso8601String();
      Map<String, Object?> bill(int n, String name, int paise, String when, [int due = 0]) => {
            'id': 'i$n', 'number': '$n', 'customer_name': name, 'total_paise': paise, 'due_paise': due, 'issued_at': when,
            'local_date': when.substring(0, 10), 'status': 'issued', 'modes': const ['upi'],
          };
      return {
        'more': false,
        'totals': const <String, Object?>{},
        'bills': [
          bill(48, 'సుబ్బారావు', 128000, at(0, 18, 12)),
          bill(47, '', 24000, at(0, 15, 40), 24000),
          bill(41, 'లక్ష్మి', 56000, at(1, 19, 30)),
        ],
      };
    }
    if (path.endsWith('/payment-alerts/events')) {
      return {
        'events': [
          {
            'id': 'e1', 'amount_paise': 35000, 'source_app': 'phonepe', 'source_label': 'PhonePe', 'status': 'reported',
            'detected_at': DateTime(_now.year, _now.month, _now.day, 17, 5).toIso8601String(),
          },
        ],
      };
    }
    if (path.endsWith('/desk/orders')) {
      return {
        'orders': [
          ...orderDemoShop(),
          {
            'id': 'o1', 'stage': 'done', 'kind': 'delivery', 'customer_name': 'కృష్ణ', 'bill_paise': 60000,
            'placed_at': DateTime(_now.year, _now.month, _now.day - 1, 13, 20).toIso8601String(),
          },
        ],
      };
    }
    if (path == '/api/me/ai-credits') return (jsonDecode(File('test/look/credits.json').readAsStringSync()) as Map).cast<String, Object?>();
    if (path.endsWith('/shop-plan')) return (jsonDecode(File('test/look/plans_$plans.json').readAsStringSync()) as Map).cast<String, Object?>();
    if (path == '/api/pos/businesses/S1') {
      return {'id': 'S1', 'name': 'చికెన్ మరియు మటన్ షాప్', 'role': 'owner', 'status': 'open'};
    }
    return null;
  }

  Future<ApiResult<T>> _give<T>(String path) async {
    final own = _answer(path);
    if (own is T && own != null) return ApiSuccess<T>(own as T);
    final map = <String, Object?>{};
    if (map is T) return ApiSuccess<T>(map as T);
    final list = <Object?>[];
    if (list is T) return ApiSuccess<T>(list as T);
    return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'shots: no server'));
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _give<T>(path);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _give<T>(path);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _give<T>(path);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _give<T>(path);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _give<T>(path);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) async =>
      ApiSuccess(Uri.parse('https://example.invalid/$fileName'));
}

Future<void> lookFont(String family, List<String> files) async {
  final loader = FontLoader(family);
  var any = false;
  for (final path in files) {
    final file = File(path);
    if (!file.existsSync()) continue;
    loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
    any = true;
  }
  if (any) await loader.load();
}

const _files = 'backend/app/assets/app_files';
final _shot = GlobalKey();

Future<void> _save(WidgetTester tester, String name) async {
  debugPrint('SHOT $name');
  await tester.runAsync(() async {
    final box = _shot.currentContext!.findRenderObject()! as dynamic;
    final ui.Image image = await box.toImage(pixelRatio: 2.0) as ui.Image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/look_shots')..createSync(recursive: true);
    File('${dir.path}/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Future<void> _frames(WidgetTester tester, [int n = 16]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

AskodoxConversationSnapshot _chat(String id, String title, int minutes, [List<(bool, String)> turns = const []]) =>
    AskodoxConversationSnapshot(
      id: id,
      title: title,
      updatedAt: _now.subtract(Duration(minutes: minutes)),
      status: AskodoxConversationStatus.active,
      data: {
        'turns': [
          for (final (me, text) in turns) {'text': text, 'isUser': me}
        ]
      },
    );

void main() {
  final errors = <String>[];
  setUpAll(() async {
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('AnekTelugu', ['$_files/AnekTelugu-Regular.ttf', '$_files/AnekTelugu-Bold.ttf']);
    await lookFont('AskodoxBrand', ['assets/fonts/brand/AskodoxBrand-Black.otf']);
    final material = '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
    await lookFont('NotoSansDevanagari', ['test/look/tick.ttf', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf']);
    askodoxApplyOwnerUi();
    askodoxNewLookAsked = false; // the pictures choose the look themselves
    AskodoxBuddyPictures.instance.fetch = (name) async {
      final f = File('$_files/$name');
      return f.existsSync() ? f.readAsBytesSync() : null;
    };
  });
  tearDownAll(() {
    AskodoxLook.setFresh(false);
    AskodoxLook.setDark(false);
    Directory('build/look_shots').createSync(recursive: true);
    File('build/look_shots/errors.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(errors));
  });

  for (final which in ['before', 'after']) {
    for (final (name, h) in const [('setup', 844.0), ('credits', 1300.0)]) {
      testWidgets('$which $name', (tester) async {
        plans = which;
        const w = 390.0;
        final previous = FlutterError.onError;
        FlutterError.onError = (d) => errors.add('$which $name: ${d.exceptionAsString().split('\n').first}');
        tester.view.physicalSize = Size(w * 2, h * 2);
        tester.view.devicePixelRatio = 2;
        AskodoxLook.setFresh(true);
        askodoxNewLookMay.value = true;
        SharedPreferences.setMockInitialValues({
          'askodox.onboarding.complete': true, 'askodox.auth.token': 'shots-token', 'askodox.profile.mobile': '919999999999',
          'askodox.profile.name': 'రవి', 'askodox.locale': 'te', askodoxNewLookMayKey: true,
          'askodox.buddy.v1': jsonEncode({'animal': 'puppy', 'hello_off': true}),
        });
        AskodoxStartupHint.onboardingComplete = true;
        await tester.pumpWidget(RepaintBoundary(
          key: _shot,
          child: ProviderScope(overrides: [
            apiClientProvider.overrideWithValue(LookShopApi()),
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            connectivityStatusProvider.overrideWith((ref) => Stream.value(ConnectivityStatus.online)),
          ], child: const PodxApp()),
        ));
        await _frames(tester, 6);
        final box = ProviderScope.containerOf(tester.element(find.byType(PodxApp)));
        unawaited(box.read(authSessionProvider.notifier).completeOnboarding(mobile: '9999999999', displayName: 'రవి', token: 'shots-token'));
        await _frames(tester, 4);
        await askodoxSetSellerModeForShots(box);
        final router = box.read(appRouterProvider);
        router.go('/');
        await _frames(tester);
        askodoxPlansShown = which == 'before';
        unawaited(router.push(name == 'setup' ? '/me/setup/shop' : '/me/ai-credits'));
        await _frames(tester, 30);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
        await _frames(tester);
        await _save(tester, 'plans-$which-$name');
        FlutterError.onError = previous;
        for (var e = tester.takeException(); e != null; e = tester.takeException()) {
          errors.add('$which $name: $e'.split('\n').first);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
        for (var e = tester.takeException(); e != null; e = tester.takeException()) {}
        tester.view.reset();
      });
    }
  }
}

/// The shop side, as a shop owner's phone opens.
Future<void> askodoxSetSellerModeForShots(ProviderContainer box) async {
  box.read(askodoxSellerModeProvider.notifier).state = true;
}
