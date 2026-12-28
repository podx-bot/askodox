@Tags(['screen-audit'])
@Timeout(Duration(minutes: 8))
library;

// EVERY CHIP OF EVERY MODE (owner 2026-12-28: "a mode is tapped, chips come, those chips do not work"). The real app with a
// demo town: the mode button is tapped, the mode is tapped, then each chip, one after another, on an empty Home and over an
// open chat. Written down: where it landed, which card came, what the screen says. Needs DEMO_BASE (tool/demo_world).
// SIDE=sell|buy, MODES=shop,money (empty = all), OPEN=chat for an open chat, OUT = the report's folder.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/app.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_new_look.dart';
import 'package:podx/config/theme/askodox_theme_choice.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/agents/agent_pages.dart';
import 'package:podx/features/agents/agent_picker.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/home/presentation/skill_cards.dart';
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo_server_api.dart';
import 'look_shots_test.dart' show lookFont;

/// The throw-away test server also takes the questions the cards ask by POST.
class _Api extends DemoServerApi {
  _Api(super.server);
  static int slowMs = 0; // every answer comes this late
  static bool down = false; // no net
  static final asked = <String>[];
  Future<void> _net() async {
    if (slowMs > 0) await Future<void>.delayed(Duration(milliseconds: slowMs));
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    asked.add(path);
    await _net();
    if (down) return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'no net'));
    return super.get<T>(path, options: options);
  }

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    asked.add('POST $path');
    await _net();
    if (down) return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'no net'));
    final out = Process.runSync(
        'curl',
        ['-s', '-m', '8', '-w', '\n%{http_code}', '-X', 'POST', '-H', 'Content-Type: application/json', '-H', 'Authorization: Bearer ${server.token}',
          '-d', jsonEncode(body ?? const {}), '${server.base}$path'],
        stdoutEncoding: utf8);
    final text = '${out.stdout}', cut = '${out.stdout}'.lastIndexOf('\n');
    final code = int.tryParse(cut < 0 ? '' : text.substring(cut + 1).trim()) ?? 0;
    Object? data;
    try {
      data = jsonDecode(text.substring(0, cut));
    } catch (_) {}
    if (code == 200 && data is T && data != null) return ApiSuccess<T>(data as T);
    return ApiError<T>(ApiFailure(ApiFailureType.notFound, message: 'demo: $code', statusCode: code));
  }
}

Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

List<String> _words() => [
      for (final e in find.byType(RichText).evaluate())
        if ((e.widget as RichText).text.toPlainText().trim() case final w when RegExp(r'[\u0C00-\u0C7Fa-zA-Z0-9]{2}').hasMatch(w)) w,
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final env = Platform.environment;
  final seller = (env['SIDE'] ?? 'sell') == 'sell';
  final inChat = env['OPEN'] == 'chat';
  final want = (env['MODES'] ?? '').split(',').where((m) => m.isNotEmpty).toSet();
  final out = env['OUT'] ?? 'build/mode_chips';
  final report = <Map<String, Object?>>[];
  final shot = GlobalKey();

  setUpAll(() async {
    const files = 'backend/app/assets/app_files';
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('AnekTelugu', ['$files/AnekTelugu-Regular.ttf', '$files/AnekTelugu-Bold.ttf']);
    await lookFont('AskodoxBrand', ['assets/fonts/brand/AskodoxBrand-Black.otf']);
    final material = '${env['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
    askodoxApplyOwnerUi();
    askodoxNewLookAsked = false;
    Directory(out).createSync(recursive: true);
  });
  tearDownAll(() {
    AskodoxLook.setFresh(false);
    File('$out/report-${env['SIDE'] ?? 'sell'}-${env['INSIDE'] == '1' ? 'inside${env['PART'] ?? ''}' : env['WALK'] == '1' ? 'walk${env['SLOW'] ?? ''}${env['DOWN'] == '1' ? 'down' : ''}' : inChat ? 'chat' : 'home'}-${want.join('_')}.json')
        .writeAsStringSync(const JsonEncoder.withIndent(' ').convert(report));
  });

  Future<ProviderContainer> open(WidgetTester tester, DemoServer server) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    AskodoxLook.setFresh(true);
    askodoxNewLookMay.value = true;
    SharedPreferences.setMockInitialValues({
      'askodox.onboarding.complete': true,
      'askodox.auth.token': 'shots-token',
      'askodox.profile.mobile': '919999999999',
      'askodox.profile.name': 'రవి',
      'askodox.locale': 'te',
      askodoxNewLookMayKey: true,
      askodoxThemeChoiceKey: 'light',
    });
    AskodoxStartupHint.onboardingComplete = true;
    await tester.pumpWidget(RepaintBoundary(
      key: shot,
      child: ProviderScope(key: UniqueKey(), overrides: [
        apiClientProvider.overrideWithValue(_Api(server)),
        localStoreProvider.overrideWithValue(MemoryLocalStore()),
      ], child: const PodxApp()),
    ));
    await _frames(tester, 6);
    final box = ProviderScope.containerOf(tester.element(find.byType(PodxApp)));
    unawaited(box.read(authSessionProvider.notifier).completeOnboarding(mobile: '9999999999', displayName: 'రవి', token: 'shots-token'));
    await _frames(tester, 4);
    if (seller) {
      box.read(askodoxSellerModeProvider.notifier).state = true;
      unawaited(box.read(askodoxMoneyShopProvider.notifier).choose(server.shop));
    }
    await _frames(tester, 10);
    if (inChat) {
      box.read(askodoxSkillCardRequestProvider.notifier).state = const AskodoxSkillCardRequest('shop_link');
      await _frames(tester, 12);
    }
    return box;
  }

  /// Closes the app and gives back what went wrong while it closed (a page that lives on after it is gone).
  Future<List<String>> close(WidgetTester tester) async {
    final wrong = <String>{};
    final previous = FlutterError.onError;
    FlutterError.onError = (d) => wrong.add(
        '${d.exceptionAsString().split('\n').first} @ ${'${d.stack}'.split('\n').where((l) => l.contains('package:podx')).take(2).join(' < ')}');
    try {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
      for (var e = tester.takeException(); e != null; e = tester.takeException()) {
        wrong.add('$e'.split('\n').first);
      }
    } finally {
      FlutterError.onError = previous;
    }
    tester.view.reset();
    return wrong.toList();
  }

  Future<void> picture(WidgetTester tester, String name) => tester.runAsync(() async {
        final painted = shot.currentContext!.findRenderObject()! as dynamic;
        final ui.Image image = await painted.toImage(pixelRatio: 1.0) as ui.Image;
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      });

  /// The person's own taps: the button in the chat box, then the mode.
  Future<void> mode(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(const Key('askodoxAgentPill')));
    await _frames(tester, 10);
    final card = find.byKey(ValueKey('askodoxAgent-$id'));
    await tester.ensureVisible(card);
    await _frames(tester, 2);
    await tester.tap(card);
    await _frames(tester, 12);
  }

  // One sitting: mode after mode, chip after chip, no fresh start (a page is closed by its back arrow).
  if (env['WALK'] == '1') {
    testWidgets('one sitting', (tester) async {
      _Api.slowMs = int.tryParse(env['SLOW'] ?? '') ?? 0;
      final server = DemoServer.open(buyer: !seller)!;
      final box = await open(tester, server);
      await _frames(tester, 60 + _Api.slowMs ~/ 15);
      final errors = <String>{};
      final previous = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
      final side = box.read(askodoxSidePagesProvider).valueOrNull;
      final router = box.read(appRouterProvider);
      for (final a in askodoxAgentsFor(seller: seller)) {
        if (a.id == askodoxAutoAgent || (want.isNotEmpty && !want.contains(a.id))) continue;
        for (final chip in [for (final (_, p) in askodoxAgentView(a.id, side?.pages ?? const [], seller: seller)) ...p]) {
          final row = <String, Object?>{'mode': a.id, 'chip': chip.id, 'label': chip.te};
          try {
            if (env['DOWN'] == '1') _Api.down = false;
            await mode(tester, a.id);
            final button = find.byKey(ValueKey('askodoxAgentPage-${chip.id}'));
            final before = _words();
            if (button.evaluate().isEmpty) {
              row['result'] = 'CHIP NOT ON SCREEN';
            } else {
              await tester.ensureVisible(button.last);
              await _frames(tester, 2);
              if (env['DOWN'] == '1') _Api.down = true;
              await tester.tap(button.last);
              await _frames(tester, 8);
              final soon = _words().where((w) => !before.contains(w)).toList();
              if (_Api.slowMs > 0) await _frames(tester, 60 + _Api.slowMs * 3 ~/ 60);
              await _frames(tester, 25);
              final said = _words().where((w) => !before.contains(w)).toList();
              row['landed'] = router.routerDelegate.currentConfiguration.last.matchedLocation;
              row['new'] = said.take(12).toList();
              row['result'] = soon.isEmpty ? (said.isEmpty ? 'NOTHING HAPPENED' : 'NOTHING FOR HALF A SECOND') : 'changed';
            }
            if (env['SHOTS'] == '1') await picture(tester, 'walk-${a.id}-${chip.id}');
          } catch (e) {
            row['result'] = 'FAILED ${'$e'.split('\n').first}';
          }
          _Api.down = false;
          row['errors'] = errors.toList();
          errors.clear();
          report.add(row);
          if (router.routerDelegate.currentConfiguration.last.matchedLocation != '/') {
            router.canPop() ? router.pop() : router.go('/');
            await _frames(tester, 10);
          }
        }
      }
      FlutterError.onError = previous;
      await close(tester);
    });
    return;
  }

  // What stands behind each chip is tapped too: every button and chip on the card / page it opened, each on a fresh start.
  if (env['INSIDE'] == '1') {
    final part = int.tryParse(env['PART'] ?? '') ?? 0, parts = int.tryParse(env['PARTS'] ?? '') ?? 1;
    testWidgets('inside', (tester) async {
      final server = DemoServer.open(buyer: !seller)!;
      var box = await open(tester, server);
      final side = box.read(askodoxSidePagesProvider).valueOrNull;
      final all = [
        for (final a in askodoxAgentsFor(seller: seller))
          if (a.id != askodoxAutoAgent && (want.isEmpty || want.contains(a.id)))
            for (final (_, p) in askodoxAgentView(a.id, side?.pages ?? const [], seller: seller))
              for (final c in p) (a.id, c),
      ];
      await close(tester);
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.allMessagesHandler = (channel, handler, message) {
        if (!channel.startsWith('flutter/') || channel == 'flutter/platform') calls.add(channel);
        return handler?.call(message);
      };
      bool on(Widget w) =>
          (w is ButtonStyleButton && w.onPressed != null) ||
          (w is RawChip && (w.onPressed != null || w.onSelected != null)) ||
          (w is IconButton && w.onPressed != null) ||
          (w is InkWell && w.onTap != null) ||
          (w is Switch && w.onChanged != null) ||
          (w is Checkbox && w.onChanged != null);
      String said(Element e) {
        final words = <String>[];
        void look(Element c) {
          if (c.widget case final RichText t) words.add(t.text.toPlainText());
          c.visitChildren(look);
        }
        look(e);
        final tip = e.widget is IconButton ? (e.widget as IconButton).tooltip ?? '' : '';
        return [...words, tip].where((w) => w.trim().isNotEmpty).join(' | ');
      }
      List<Element> controls() {
        final out = <Element>[];
        for (final e in find.byWidgetPredicate(on).evaluate()) {
          var inside = false, dock = false;
          e.visitAncestorElements((a) {
            if (on(a.widget)) inside = true;
            final k = '${a.widget.key ?? ''}';
            if (k.contains('askodoxComposer') || k.contains('askodoxEyeBar') || k.contains('askodoxAskBar') || a.widget is AppBar) dock = true;
            return !(inside || dock);
          });
          final r = e.renderObject;
          if (inside || dock || r is! RenderBox || !r.attached || !r.hasSize || ModalRoute.of(e)?.isCurrent == false) continue;
          out.add(e);
        }
        return out;
      }
      Future<String> look() async {
        var hash = '';
        await tester.runAsync(() async {
          final painted = shot.currentContext!.findRenderObject()! as dynamic;
          final ui.Image image = await painted.toImage(pixelRatio: .5) as ui.Image;
          hash = '${Object.hashAll((await image.toByteData())!.buffer.asUint32List())}';
        });
        return hash;
      }
      for (final (n, (id, chip)) in all.indexed) {
        if (n % parts != part) continue;
        var count = 1;
        for (var i = 0; i < count && i < 40; i++) {
          final errors = <String>{};
          final previous = FlutterError.onError;
          FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
          final row = <String, Object?>{'mode': id, 'chip': chip.id, 'label': chip.te, 'n': i};
          try {
            box = await open(tester, server);
            askodoxOpenAgentPage(tester.element(find.byKey(const Key('askodoxAgentPill'))), chip, box.read(askodoxSidePagesProvider).valueOrNull?.shop);
            await _frames(tester, 30);
            final list = controls();
            count = list.length;
            if (list.isEmpty) break;
            final e = list[i];
            row['say'] = said(e);
            row['key'] = '${e.widget.key ?? ''}';
            row['kind'] = '${e.widget.runtimeType}';
            await tester.ensureVisible(find.byElementPredicate((x) => identical(x, e)));
            await _frames(tester, 4);
            final router = box.read(appRouterProvider);
            String at() => router.routerDelegate.currentConfiguration.last.matchedLocation;
            final before = _words(), was = at(), looked = await look();
            calls.clear();
            _Api.asked.clear();
            await tester.tap(find.byElementPredicate((x) => identical(x, e)), warnIfMissed: false);
            await _frames(tester, 20);
            final after = _words();
            row['new'] = after.where((w) => !before.contains(w)).take(6).toList();
            row['gone'] = before.where((w) => !after.contains(w)).length;
            row['went'] = at() == was ? '' : at();
            row['calls'] = calls.toSet().toList();
            row['asked'] = _Api.asked.toSet().take(4).toList();
            row['picture'] = await look() != looked;
            if (env['SHOTS'] == '1') await picture(tester, 'in-$id-${chip.id}-$i');
          } catch (e) {
            row['failed'] = '$e'.split('\n').first;
          } finally {
            FlutterError.onError = previous;
          }
          for (var e = tester.takeException(); e != null; e = tester.takeException()) {
            errors.add('$e'.split('\n').first);
          }
          row['errors'] = errors.toList();
          report.add(row);
          await close(tester);
        }
      }
    });
    return;
  }

  for (final a in askodoxAgentsFor(seller: seller)) {
    if (a.id == askodoxAutoAgent || (want.isNotEmpty && !want.contains(a.id))) continue;
    testWidgets('${seller ? 'sell' : 'buy'} ${a.id}', (tester) async {
      final server = DemoServer.open(buyer: !seller)!;
      var box = await open(tester, server);
      final side = box.read(askodoxSidePagesProvider).valueOrNull;
      final chips = [for (final (_, p) in askodoxAgentView(a.id, side?.pages ?? const [], seller: seller)) ...p];
      await close(tester);
      for (final chip in chips) {
        final errors = <String>{};
        final previous = FlutterError.onError;
        FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
        final name = '${seller ? 'sell' : 'buy'}-${inChat ? 'chat' : 'home'}-${a.id}-${chip.id}';
        final row = <String, Object?>{'mode': a.id, 'chip': chip.id, 'label': chip.te, 'route': chip.route ?? chip.action};
        try {
          box = await open(tester, server);
          await mode(tester, a.id);
          final button = find.byKey(ValueKey('askodoxAgentPage-${chip.id}'));
          final before = _words();
          if (button.evaluate().isEmpty) {
            row['result'] = chips.length == 1 ? 'opened at once' : 'CHIP NOT ON SCREEN';
          } else {
            await tester.ensureVisible(button);
            await _frames(tester, 2);
            await tester.tap(button);
            await _frames(tester, 30);
          }
          await picture(tester, name);
          final landed = box.read(appRouterProvider).routerDelegate.currentConfiguration.last.matchedLocation;
          final after = _words();
          row['landed'] = landed;
          final said = after.where((w) => !before.contains(w)).toList();
          row['new'] = said.take(30).toList();
          row['result'] ??= said.isEmpty ? 'NOTHING HAPPENED' : 'changed';
        } catch (e) {
          row['result'] = 'FAILED ${'$e'.split('\n').first}';
        } finally {
          FlutterError.onError = previous;
        }
        for (var e = tester.takeException(); e != null; e = tester.takeException()) {
          errors.add('$e'.split('\n').first);
        }
        row['errors'] = errors.toList();
        report.add(row);
        row['closing'] = await close(tester);
      }
    });
  }
}
