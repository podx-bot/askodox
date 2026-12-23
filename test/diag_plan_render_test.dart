import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/features/camera_eyes/eyes_plan.dart';
import 'package:podx/features/camera_eyes/eyes_plan_card.dart';

void main() {
  testWidgets('render the plan card', (tester) async {
    Future<void> font(String family, List<String> files) async {
      final l = FontLoader(family);
      for (final f in files.where((f) => File(f).existsSync())) {
        l.addFont(File(f).readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await l.load();
    }

    final fonts = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
    await tester.runAsync(() async {
      await font('Roboto', ['$fonts/Roboto-Regular.ttf', '$fonts/Roboto-Medium.ttf', '$fonts/Roboto-Bold.ttf']);
      await font('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
      await font('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
    });
    AskodoxEyesPlanOption o(String key, String te, String way, String place, String mark, [String runs = 'eyes']) =>
        AskodoxEyesPlanOption(key: key, te: te, en: key, way: way, place: place, mark: mark, runs: runs);
    final options = [
      o('unload_goods', 'సరుకు దిగడం', 'line', 'unload', 'line'),
      o('counter_goods', 'కౌంటర్ సరుకు -> బిల్లు', 'counter', 'counter_bill', 'handover'),
      o('rack_empty', 'ఖాళీ అర', 'rack', 'rack', '', 'rack'),
      o('tables_busy', 'టేబుల్స్', 'spot', 'table', 'boxes'),
      o('chairs_busy', 'కుర్చీలు', 'spot', 'chair', 'boxes'),
      o('place_door', 'లోపలికి వచ్చే దారి', 'line', 'door', 'line'),
      o('night_guard', 'రాత్రి కాపలా', 'night', 'night', ''),
    ];
    final result = jsonDecode(File('tool/camera_plan_real/shots/result.json').readAsStringSync()) as Map;
    // (photo, kit, index of the picture in that kit's answers)
    const shots = [('wholesale_distributor-1', 'wholesale_distributor', 0), ('kirana-3', 'kirana', 1), ('tiffin-2', 'tiffin', 1), ('medical_shop-1', 'medical_shop', 0), ('salon-2', 'salon', 0), ('fish-3', 'fish', 2)];
    final pics = <int, List<int>>{}, rows = <AskodoxEyesPlanRow>[];
    for (final (i, s) in shots.indexed) {
      pics[i + 1] = File('out/shots/${s.$1}.jpg').readAsBytesSync();
      rows.add(askodoxEyesPlanRow(i + 1, ((result[s.$2] as Map)['runs'] as List)[0][s.$3], options, const {'on': false}));
    }
    final open = askodoxEyesPlanPick(rows[0], options[0]);
    Future<void> shot(String name, Widget child, double h) async {
      tester.view.physicalSize = Size(1080, h * 3);
      tester.view.devicePixelRatio = 3;
      final key = GlobalKey();
      await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          home: RepaintBoundary(key: key, child: Scaffold(body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(12), child: child))))));
      await tester.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e);
        }
      });
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 3);
        File('out/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }

    await shot('card', AskodoxEyesPlanCard(rows: rows, pictures: pics, te: true, onYes: () {}, onEdit: () {}, onNo: () {}, onTap: (_) {}), 460);
    await shot('card2', AskodoxEyesPlanCard(rows: rows.sublist(4), pictures: pics, te: true, onYes: () {}, onEdit: () {}, onNo: () {}, onTap: (_) {}), 460);
    await shot('edit', AskodoxEyesPlanEdit(row: open, at: 0, count: 6, options: options, te: true, picture: pics[1], onRow: (_) {}, onDone: (_) {}), 560);
  });
}
