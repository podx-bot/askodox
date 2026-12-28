@Tags(['screen-audit'])
@Timeout(Duration(minutes: 3))
library;

// EVERY PAGE IN THE NEW LOOK (part 4 on, docs/designs/new-look/pages.md): opens each route of the real app with demo data and
// (1) takes one small picture on an ordinary phone, (2) opens it again on a small phone with big letters; what runs out of
// its box is written down. Runs only in .github/workflows/look-all-pages.yml: SHARD / SHARDS split the pages, ONLY = a prefix.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/app.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_new_look.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show LookShopApi, lookFont;

List<String> _paths(List<RouteBase> routes, [String parent = '']) {
  final out = <String>[];
  for (final r in routes) {
    if (r is GoRoute) {
      final full = r.path.startsWith('/') ? r.path : '${parent == '/' ? '' : parent}/${r.path}';
      if (r.builder != null || r.pageBuilder != null) out.add(full);
      out.addAll(_paths(r.routes, full));
    } else if (r is ShellRouteBase) {
      out.addAll(_paths(r.routes, parent));
    }
  }
  return out;
}

/// The shop's id where a page belongs to a shop, else a made-up one.
String _location(String pattern) => pattern
    .replaceFirstMapped(RegExp(r'^(/(?:pos|desk|biz|shop|shops))/:[A-Za-z_]+'), (m) => '${m[1]}/S1')
    .replaceAll(RegExp(r':[A-Za-z_]+'), 'demo');

Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

String _where(FlutterErrorDetails d) {
  final widget = RegExp(r'The relevant error-causing widget was:\s*\n\s*(.+)').firstMatch(d.toString())?.group(1);
  if (widget != null) return widget.replaceAll(RegExp(r'file:///\S*?/lib/'), 'lib/').trim();
  for (final line in '${d.stack ?? ''}'.split('\n')) {
    if (line.contains('package:podx/')) return line.replaceAll(RegExp(r'^#\d+\s+'), '').trim();
  }
  return '?';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final container = ProviderContainer();
  final all = _paths(container.read(appRouterProvider).configuration.routes)
      .toSet()
      .where((p) => askodoxPhase2 || askodoxRouteShownNow(p))
      .toList()
    ..sort();
  container.dispose();
  final env = Platform.environment;
  final only = env['ONLY'] ?? '';
  final shards = int.tryParse(env['SHARDS'] ?? '') ?? 1, shard = int.tryParse(env['SHARD'] ?? '') ?? 0;
  final report = <Map<String, Object?>>[];
  final shot = GlobalKey();

  setUpAll(() async {
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    const files = 'backend/app/assets/app_files';
    await lookFont('AnekTelugu', ['$files/AnekTelugu-Regular.ttf', '$files/AnekTelugu-Bold.ttf']);
    await lookFont('AskodoxBrand', ['assets/fonts/brand/AskodoxBrand-Black.otf']);
    final material = '${env['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
    askodoxApplyOwnerUi();
    askodoxNewLookAsked = false;
    Directory('build/all_pages').createSync(recursive: true);
  });
  tearDownAll(() {
    AskodoxLook.setFresh(false);
    File('build/all_pages/report-$shard.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(report));
  });

  for (final (i, pattern) in all.indexed) {
    if (i % shards != shard || (only.isNotEmpty && !pattern.startsWith(only))) continue;
    testWidgets(pattern, (tester) async {
      final me = RegExp(r'^/(me|cart|order-desk|shops|posts|jobs)').hasMatch(pattern);
      for (final (size, w, h, scale) in const [('phone', 390.0, 844.0, 1.0), ('small', 320.0, 640.0, 1.3)]) {
        final errors = <String>{};
        final previous = FlutterError.onError;
        FlutterError.onError = (d) => errors.add('${d.exceptionAsString().split('\n').first} @ ${_where(d)}');
        try {
          tester.view.physicalSize = Size(w, h);
          tester.view.devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          AskodoxLook.setFresh(true);
          askodoxNewLookMay.value = true;
          SharedPreferences.setMockInitialValues({
            'askodox.onboarding.complete': true,
            'askodox.auth.token': 'shots-token',
            'askodox.profile.mobile': '919999999999',
            'askodox.profile.name': 'రవి',
            'askodox.locale': 'te',
            askodoxNewLookMayKey: true,
          });
          AskodoxStartupHint.onboardingComplete = true;
          await tester.pumpWidget(RepaintBoundary(
            key: shot,
            child: ProviderScope(overrides: [
              apiClientProvider.overrideWithValue(LookShopApi()),
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
            ], child: const PodxApp()),
          ));
          await _frames(tester, 6);
          final box = ProviderScope.containerOf(tester.element(find.byType(PodxApp)));
          if (!me) box.read(askodoxSellerModeProvider.notifier).state = true;
          final router = box.read(appRouterProvider);
          router.go(_location(pattern));
          await _frames(tester, 24);
          if (size == 'phone') {
            await tester.runAsync(() async {
              final painted = shot.currentContext!.findRenderObject()! as dynamic;
              final ui.Image image = await painted.toImage(pixelRatio: 1.0) as ui.Image;
              final data = await image.toByteData(format: ui.ImageByteFormat.png);
              final name = pattern.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
              File('build/all_pages/p$name.png').writeAsBytesSync(data!.buffer.asUint8List());
            });
          }
          final landed = router.routerDelegate.currentConfiguration.uri.path;
          report.add({
            'page': pattern, 'size': size, if (landed != _location(pattern)) 'went': landed, 'errors': errors.toList(),
          });
        } catch (e) {
          report.add({'page': pattern, 'size': size, 'errors': [...errors, 'shots: ${'$e'.split('\n').first}']});
        } finally {
          FlutterError.onError = previous;
        }
        for (var e = tester.takeException(); e != null; e = tester.takeException()) {}
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
        for (var e = tester.takeException(); e != null; e = tester.takeException()) {}
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        tester.view.reset();
      }
    });
  }
}
