// "How should the camera be put?" in real letters: nothing is cut on a small phone. SHOTS=<folder> saves the picture.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/features/camera_one/camera_stays.dart';

import 'look_shots_test.dart' show lookFont;

void main() {
  final folder = Platform.environment['SHOTS'] ?? '';
  setUpAll(() async {
    const files = 'backend/app/assets/app_files';
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('AnekTelugu', ['$files/AnekTelugu-Regular.ttf', '$files/AnekTelugu-Bold.ttf']);
    final material = '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
  });
  tearDown(() => AskodoxLook.setFresh(false));
  for (final (name, width, scale) in [('new', 390.0, 1.0), ('small', 320.0, 1.3)]) {
    testWidgets('fits: $name', (tester) async {
      tester.view.physicalSize = Size(width * 2, 1900);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      AskodoxLook.setFresh(true);
      final shot = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: shot,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: askodoxLookTheme(),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
          home: const Scaffold(body: SafeArea(child: SingleChildScrollView(padding: EdgeInsets.all(16), child: AskodoxCameraStays(te: true)))),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      if (folder.isEmpty) return;
      await tester.runAsync(() async {
        final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
        File('$folder/camera_$name.png').writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    });
  }
}
