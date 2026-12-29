@Tags(['screen-audit'])
@Timeout(Duration(minutes: 4))
library;

// EVERY KIND OF BUSINESS, THE REAL ITEM PAGES (owner 2026-12-29: "check every attribute, every option with demo shops").
// The shops come from tool/demo_world/inner_pages.py --shops. For each kind the real widgets are opened: the item page
// (every detail row opened, every answer tapped), how it is sold, packs, rates, the new item page, the ready list, the size
// charts; what a Telugu owner could not read, what is not this shop's and what runs out of its box is written down.
// Runs only in .github/workflows/look-kit-pages.yml.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/pos_records_screens.dart';
import 'package:podx/features/service_orders/shop_extras_screens.dart';
import 'package:podx/features/steps/presentation/biz_menu_steps_screens.dart';
import 'package:podx/features/steps/presentation/catalogue_steps_screen.dart';
import 'package:podx/features/steps/presentation/item_details_steps_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo_server_api.dart';
import 'look_shots_test.dart' show lookFont;

const _pictured = {'chicken', 'clothes', 'footwear', 'mobile_shop', 'salon', 'meals', 'gold_jewellery', 'rice_grains'};
final _shot = GlobalKey();

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 80));
  }
}

Future<void> _picture(WidgetTester t, String name) async {
  final box = _shot.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (box == null) return;
  await t.runAsync(() async {
    final image = await box.toImage(pixelRatio: 1.6);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('build/kit_pages/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final env = Platform.environment;
  final file = File(env['DEMO_SHOPS'] ?? '');
  final shops = file.existsSync() ? (jsonDecode(file.readAsStringSync()) as Map).cast<String, Object?>() : const <String, Object?>{};
  final report = <Map<String, Object?>>[];
  var tapped = 0;

  setUpAll(() async {
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    const files = 'backend/app/assets/app_files';
    await lookFont('AnekTelugu', ['$files/AnekTelugu-Regular.ttf', '$files/AnekTelugu-Bold.ttf']);
    final material = '${env['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
    askodoxApplyOwnerUi();
    AskodoxLook.setFresh(true);
    Directory('build/kit_pages').createSync(recursive: true);
  });
  tearDownAll(() {
    AskodoxLook.setFresh(false);
    File('build/kit_pages/report.json')
        .writeAsStringSync(const JsonEncoder.withIndent(' ').convert({'kinds': shops.length, 'answers_tapped': tapped, 'faults': report}));
  });

  for (final kind in shops.keys) {
    testWidgets(kind, (t) async {
      final shop = (shops[kind]! as Map).cast<String, Object?>();
      final id = '${shop['shop']}', item = '${shop['item']}';
      final api = DemoServerApi(DemoServer.of(env['DEMO_BASE'] ?? '', id, '${shop['token']}'));
      final faults = <String>{};
      var page = '';
      final previous = FlutterError.onError;
      FlutterError.onError = (d) => faults.add('$page: ${d.exceptionAsString().split('\n').first}');
      addTearDown(t.view.reset);
      Future<void> open(String name, Widget child, {double h = 3200, double w = 390, double letters = 1}) async {
        page = name;
        t.view.physicalSize = Size(w, h);
        t.view.devicePixelRatio = 1;
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpWidget(ProviderScope(
          overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't'))],
          child: RepaintBoundary(
            key: _shot,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: askodoxLookTheme(),
              locale: const Locale('te'),
              supportedLocales: const [Locale('te'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (c, x) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(letters)), child: x!),
              home: child,
            ),
          ),
        ));
        await _settle(t);
      }

      List<String> texts() => [for (final x in t.widgetList<Text>(find.byType(Text))) x.data ?? x.textSpan?.toPlainText() ?? ''];
      void readable(String where) {
        for (final s in texts()) {
          if (!s.startsWith('ఉదా:') && RegExp(r'(^|[ /(])(pcs|dozen|plate|service|litre)(\)|$| )').hasMatch(s)) faults.add('$where: English unit "$s"');
        }
      }

      try {
        final server = DemoServer.of(env['DEMO_BASE'] ?? '', id, '${shop['token']}');
        final forms = (((server.read('/api/pos/businesses/$id').$2 as Map)['kit'] as Map)['forms'] as Map);
        final charts = (forms['charts'] as List).length;
        final details = AskodoxItemDetailsStepsScreen(businessId: id, productId: item);
        await open('item', details);
        readable('item');
        if (_pictured.contains(kind)) {
          await open('item', details, h: 1500);
          await _picture(t, '$kind-1-item');
          await open('item', details);
        }
        // Every detail: opened, every answer tapped, kept.
        final rows = [
          for (final e in find.byWidgetPredicate((x) => x.key is ValueKey<String> && (x.key! as ValueKey<String>).value.startsWith('askodoxItemDetailsStepsRow-')).evaluate())
            (e.widget.key! as ValueKey<String>).value,
        ];
        if (rows.isEmpty) faults.add('item: no detail is asked');
        for (final (i, row) in rows.indexed) {
          final name = row.substring('askodoxItemDetailsStepsRow-'.length);
          page = 'detail $name';
          await t.tap(find.byKey(ValueKey(row)));
          await _settle(t);
          readable('detail $name');
          if (i == 0 && _pictured.contains(kind)) await _picture(t, '$kind-2-detail');
          final options = [
            for (final e in find.byWidgetPredicate((x) => x is FilterChip && x.key is ValueKey<String>).evaluate()) (e.widget.key! as ValueKey<String>).value,
          ];
          for (final o in options) {
            final chip = find.byKey(ValueKey(o));
            await t.ensureVisible(chip);
            await t.tap(chip);
            await t.pump();
            if (!t.widget<FilterChip>(chip).selected) faults.add('$page: "$o" does not stay chosen');
            tapped++;
          }
          if (options.isEmpty) await t.enterText(find.byKey(ValueKey('askodoxItemDetailsStepsBox-$name')), '12');
          await t.tap(find.byKey(ValueKey('askodoxItemDetailsStepsOk-$name')));
          await _settle(t);
        }
        for (final (key, name) in const [('askodoxItemDetailsStepsSoldBy', 'sold by'), ('askodoxPosItemUnits', 'packs'), ('askodoxItemDetailsStepsRates', 'rates')]) {
          if (find.byKey(Key(key)).evaluate().isEmpty) continue;
          await open(name, details, h: _pictured.contains(kind) ? 1100 : 3200);
          await t.ensureVisible(find.byKey(Key(key)));
          await t.tap(find.byKey(Key(key)));
          await _settle(t);
          if (name == 'rates') {
            await t.tap(find.byKey(const Key('askodoxPosTieredRate')));
            await _settle(t);
            final step = find.byWidgetPredicate((x) => x is ActionChip && '${x.key}'.contains('askodoxPosTierStep-'));
            if (step.evaluate().isEmpty) {
              faults.add('rates: no ready quantity');
            } else {
              await t.ensureVisible(step.first);
              await t.tap(step.first);
              await _settle(t);
            }
          }
          readable(name);
          if (_pictured.contains(kind)) await _picture(t, '$kind-3-${name.replaceAll(' ', '-')}');
          await open(name, details);
        }
        await open('new item', AskodoxPosItemForm(businessId: id), h: _pictured.contains(kind) ? 1300 : 2400);
        readable('new item');
        if (_pictured.contains(kind)) await _picture(t, '$kind-4-new-item');
        await open('ready list', AskodoxCatalogueStepsScreen(businessId: id), h: 1100);
        if (_pictured.contains(kind)) {
          final group = find.byWidgetPredicate((x) => '${x.key}'.contains('askodoxCatalogueStepsGroup-'));
          if (group.evaluate().isNotEmpty) {
            await t.tap(group.first);
            await _settle(t);
          }
          await _picture(t, '$kind-5-ready-list');
        }
        await open('items list', AskodoxBizMenuStepsScreen(businessId: id), h: 1100);
        final more = find.byIcon(Icons.more_vert_rounded).evaluate().isNotEmpty ? find.byIcon(Icons.more_vert_rounded) : find.byIcon(Icons.more_vert);
        if (find.byKey(const Key('askodoxBizMenuStepsSizes')).evaluate().isEmpty && more.evaluate().isNotEmpty) {
          await t.tap(more.first);
          await _settle(t);
        }
        final sizes = find.byKey(const Key('askodoxBizMenuStepsSizes')).evaluate().isNotEmpty;
        if (sizes != (charts > 0)) faults.add('items list: size charts ${sizes ? 'stand in' : 'are missing from'} a $kind shop');
        if (charts > 0) {
          await open('size charts', AskodoxSizeChartsScreen(businessId: id), h: 1000);
          if (_pictured.contains(kind)) await _picture(t, '$kind-6-size-charts');
        }
        // A small phone with big letters.
        await open('small: item', details, w: 320, h: 640, letters: 1.3);
        await open('small: new item', AskodoxPosItemForm(businessId: id), w: 320, h: 640, letters: 1.3);
      } catch (e) {
        faults.add('$page: stopped: ${'$e'.split('\n').first}');
      } finally {
        FlutterError.onError = previous;
      }
      if (faults.isNotEmpty) report.add({'kind': kind, 'faults': faults.toList()});
      expect(faults, isEmpty);
    });
  }
}
