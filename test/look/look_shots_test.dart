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
import 'package:podx/core/app_files/app_picture.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/shared/widgets/net_picture.dart' show askodoxPictureStandIn;
import 'package:shared_preferences/shared_preferences.dart';

import 'order_demo.dart';

final _now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)); // the shop's day is India's
String _day(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

class LookShopApi implements ApiClient {
  final asked = <String>[];

  Object? _answer(String path) {
    asked.add(path);
    final order = orderDemoAnswer(path, now: _now);
    if (order != null) {
      for (final m in (order['menu'] as List?) ?? const []) {
        if ((m as Map<String, Object?>)['id'] == 'm3') m.addAll({'has_photo': true, 'photos': const ['p2', 'p3']});
      }
      return order;
    }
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
  // A picture is opened outside the test's own clock.
  await tester.runAsync(() async {
    for (final e in find.byType(Image, skipOffstage: false).evaluate().toList()) {
      await precacheImage((e.widget as Image).image, e, onError: (_, __) {});
    }
  });
  await tester.pump(const Duration(milliseconds: 60));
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
    askodoxApplyOwnerUi();
    askodoxNewLookAsked = false; // the pictures choose the look themselves
    AskodoxBuddyPictures.instance.fetch = (name) async {
      final f = File('$_files/$name');
      return f.existsSync() ? f.readAsBytesSync() : null;
    };
    AskodoxAppPictures.instance.fetch = (name) async => File('$_files/$name').readAsBytesSync();
  });
  tearDownAll(() {
    AskodoxAppPictures.instance.fetch = null;
    AskodoxLook.setFresh(false);
    AskodoxLook.setDark(false);
    Directory('build/look_shots').createSync(recursive: true);
    File('build/look_shots/errors.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(errors));
  });

  const sizes = <(String, double, double, double)>[
    ('phone', 390, 844, 1),
    ('small', 320, 600, 1.15),
    ('tablet', 1180, 820, 1),
  ];
  for (final fresh in [true, false]) {
    for (final dark in [false, true]) {
      for (final (size, w, h, scale) in sizes) {
        if (!fresh && (dark || size != 'phone')) continue; // the old look once, to put beside the new one
        if (dark && size == 'small') continue;
        final tag = '${fresh ? 'new' : 'old'}-$size${dark ? '-dark' : ''}';
        testWidgets(tag, (tester) async {
          final previous = FlutterError.onError;
          FlutterError.onError = (d) {
            errors.add('$tag: ${d.exceptionAsString().split('\n').first} ${d.toString().contains('relevant error') ? RegExp(r'lib/\S+').firstMatch(d.toString())?.group(0) : ''}');
          };
          tester.view.physicalSize = Size(w * 2, h * 2);
          tester.view.devicePixelRatio = 2;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          AskodoxLook.setFresh(fresh);
          askodoxNewLookMay.value = fresh;
          AskodoxLook.setDark(dark);
          SharedPreferences.setMockInitialValues({
            'askodox.onboarding.complete': true,
            'askodox.auth.token': 'shots-token',
            'askodox.profile.mobile': '919999999999',
            'askodox.profile.name': 'రవి',
            'askodox.locale': 'te',
            askodoxNewLookMayKey: fresh,
            'askodox.buddy.v1': jsonEncode({'animal': 'puppy', 'hello_off': true}),
          });
          AskodoxStartupHint.onboardingComplete = true;
          final plate = MemoryImage(File('test/look/pictures/biryani.jpg').readAsBytesSync());
          askodoxPictureStandIn = (url) => url.contains('/photo/') ? plate : null;
          addTearDown(() => askodoxPictureStandIn = null);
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
          debugPrint('STAGE $tag signed in');
          unawaited(box.read(authSessionProvider.notifier).completeOnboarding(
              mobile: '9999999999', displayName: 'రవి', token: 'shots-token'));
          await _frames(tester, 4);
          await askodoxSetSellerModeForShots(box);
          final router = box.read(appRouterProvider);
          router.go('/');
          await _frames(tester);
          await tester.runAsync(() async {
            await precacheImage(plate, tester.element(find.byType(PodxApp)));
            for (final pose in ['buddy-puppy-idle-v2.webp', 'buddy-puppy-idle-v1.webp']) {
              final bytes = File('$_files/$pose').readAsBytesSync();
              await precacheImage(MemoryImage(bytes), tester.element(find.byType(PodxApp)))
                  .timeout(const Duration(seconds: 5), onTimeout: () => debugPrint('STAGE $tag picture late'));
            }
            await Future<void>.delayed(const Duration(milliseconds: 500));
          });
          await _frames(tester);
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
          await _frames(tester);
          debugPrint('STAGE $tag home');
          await _save(tester, '$tag-1-home');

          final archive = box.read(askodoxConversationArchiveProvider.notifier);
          await tester.runAsync(() async {
            await archive.save(_chat('c5', 'ఆదివారం ఆఫర్', 500)).timeout(const Duration(seconds: 5), onTimeout: () {});
            await archive.save(_chat('c4', 'స్టాక్ తక్కువ ఉన్నవి', 400)).timeout(const Duration(seconds: 5), onTimeout: () {});
            await archive.save(_chat('c3', 'సురేష్ గారి బాకీ', 300)).timeout(const Duration(seconds: 5), onTimeout: () {});
            await archive.save(_chat('c2', 'రేపటి 20 బిర్యానీలు', 200)).timeout(const Duration(seconds: 5), onTimeout: () {});
            await archive.save(_chat('c1', 'సుబ్బారావు గారి బిల్లు', 5, const [
              (true, 'సుబ్బారావు గారికి 2 కిలోల చికెన్, ఒక కిలో మటన్ బిల్'),
              (false, 'బిల్లు రెడీ.\n\n- చికెన్ 2 కిలోలు: ₹480\n- మటన్ 1 కిలో: ₹800\n\n**మొత్తం ₹1,280**\n\nడబ్బు ఎలా ఇస్తున్నారు?'),
              (true, 'UPI'),
              (false, 'సరే, QR చూపిస్తున్నాను. డబ్బు రాగానే చెప్తాను.'),
            ])).timeout(const Duration(seconds: 5), onTimeout: () {});
          });
          await _frames(tester, 4);
          final menu = find.byKey(const Key('askodoxHeaderMenu'));
          if (menu.evaluate().isNotEmpty) {
            await tester.tap(menu);
            await _frames(tester, 10);
            await _save(tester, '$tag-2-menu');
            await tester.tap(find.byKey(const Key('askodoxMenuClose')));
            await _frames(tester, 10);
          }
          box.read(askodoxChatRequestProvider.notifier).state = AskodoxChatRequest.restore('c1');
          await _frames(tester, 20);
          await _save(tester, '$tag-3-chat');
          if (size == 'phone') {
            for (final (name, page) in const [
              ('4-settings', '/me/setup'), ('8-history', '/me/history'), ('5-bills', '/pos/S1/invoices'), ('6-dues', '/pos/S1/dues'), ('7-theme', '/me/theme'), ('9-ready', '/pos/S1/ready'),
            ]) {
              router.go(page);
              await _frames(tester, 20);
              await _save(tester, '$tag-$name');
            }
          }
          if (size != 'tablet') {
            // Part 3: placing an order, both sides.
            Future<void> tap(String key) async {
              final at = find.byKey(Key(key));
              for (var i = 0; i < 8 && at.evaluate().isEmpty; i++) {
                await tester.dragFrom(Offset(w / 2, h * .62), const Offset(0, -90));
                await _frames(tester, 2);
              }
              if (at.evaluate().isEmpty) {
                errors.add('$tag: no $key');
                return;
              }
              await tester.ensureVisible(at.first);
              await _frames(tester, 2);
              await tester.tap(at.first, warnIfMissed: false);
              await _frames(tester, 12);
            }

            for (final (name, page) in const [
              ('a-enter', '/order-desk/enter'), ('b-menu', '/order-desk?code=ASKODOX-ORDER:S2'), ('e-cart', '/cart'),
              ('f-track', '/order-desk/track/o7'), ('g-shop', '/desk/S1'), ('h-talk', '/shopkeeper-talk'),
            ]) {
              router.go('/');
              await _frames(tester, 4);
              unawaited(router.push(page));
              await _frames(tester, 24);
              if (name == 'b-menu') {
                final one = fresh ? 'Plus' : 'Item'; // the new look: a tap on the item opens its own page
                await tap('askodoxOrderDeskSteps$one-m1');
                await tap('askodoxOrderDeskSteps$one-m1');
                await tap('askodoxOrderDeskStepsItem-m3');
                if (fresh) {
                  await _save(tester, '$tag-b2-item');
                  await tap('askodoxItemPick-size.full');
                  await tap('askodoxItemPick-extra.egg');
                  await _save(tester, '$tag-b3-item-choices');
                  await tap('askodoxItemAdd');
                }
              }
              if (name == 'b-menu') {
                await tester.dragFrom(Offset(w / 2, h * .62), const Offset(0, 2000)); // back to the top
                await _frames(tester, 12);
              }
              await _save(tester, '$tag-$name');
              if (name == 'b-menu') {
                await tap('askodoxOrderDeskStepsNext');
                await _save(tester, '$tag-c-how');
                await tap('askodoxOrderDeskStepsKind-takeaway');
                await tap('askodoxOrderDeskStepsNext');
                await _save(tester, '$tag-d-send');
              }
            }
          }
          final pill = find.byKey(const Key('askodoxAgentPill'));
          router.go('/');
          await _frames(tester, 20);
          if (pill.evaluate().isNotEmpty) {
            await tester.tap(pill.first, warnIfMissed: false);
            await _frames(tester, 16);
            await _save(tester, '$tag-9-modes');
            await tester.tapAt(const Offset(12, 12));
            await _frames(tester, 10);
          }
          FlutterError.onError = previous;
          for (var e = tester.takeException(); e != null; e = tester.takeException()) {
            errors.add('$tag: $e'.split('\n').first);
          }
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(minutes: 1));
          for (var e = tester.takeException(); e != null; e = tester.takeException()) {}
          tester.platformDispatcher.clearTextScaleFactorTestValue();
          tester.view.reset();
        });
      }
    }
  }
}

/// The shop side, as a shop owner's phone opens.
Future<void> askodoxSetSellerModeForShots(ProviderContainer box) async {
  box.read(askodoxSellerModeProvider.notifier).state = true;
}
