// The ride card at night in real letters: nothing is cut on a small phone with big letters. SHOTS=<folder> saves the pictures.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/features/trips/presentation/trip_card.dart';

import 'look_shots_test.dart' show lookFont;

const _live = <String, Object?>{'job_id': '', 'status': 'IN_TRANSIT', 'step': 2, 'live': true, 'sos': true,
  'steps': ['వెతుకుతున్నాం', 'వస్తున్నారు', 'వచ్చారు', 'దారిలో', 'అయింది'],
  'person': {'name': 'రవి', 'rating': 4.6, 'vehicle_number': 'AP 16 XX 0000', 'phone': '000'}, 'agreed_fare': 92};

void main() {
  final folder = Platform.environment['SHOTS'] ?? '';
  setUpAll(() async {
    const files = 'backend/app/assets/app_files';
    await lookFont('NotoSansTelugu', ['assets/fonts/noto/NotoSansTelugu-Regular.ttf', 'assets/fonts/noto/NotoSansTelugu-Bold.ttf']);
    await lookFont('AnekTelugu', ['$files/AnekTelugu-Regular.ttf', '$files/AnekTelugu-Bold.ttf']);
    final material = '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts';
    await lookFont('Roboto', ['$material/Roboto-Regular.ttf', '$material/Roboto-Medium.ttf', '$material/Roboto-Bold.ttf']);
    await lookFont('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
  });
  tearDown(() => AskodoxLook.setFresh(false));

  for (final (name, width, scale) in [('new', 390.0, 1.0), ('small', 320.0, 1.3)]) {
    testWidgets('the ride card fits: $name', (tester) async {
      tester.view.physicalSize = Size(width * 2, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      AskodoxLook.setFresh(true);
      final shot = GlobalKey();
      Future<void> show(Map<String, Object?> card) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(ProviderScope(
          child: RepaintBoundary(
            key: shot,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: askodoxLookTheme(),
              locale: const Locale('te'),
              supportedLocales: const [Locale('te'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              builder: (context, child) =>
                  MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
              home: Scaffold(body: SafeArea(child: SingleChildScrollView(child: AskodoxTripCard(card: card, te: true)))),
            ),
          ),
        ));
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> save(String step) async {
        expect(tester.takeException(), isNull, reason: step);
        if (folder.isEmpty) return;
        await tester.runAsync(() async {
          final image = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$folder/${name}_$step.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      }

      await show({..._live, 'share_offer': 'night'});
      await save('1_offer');
      await show({..._live, 'status': 'EN_ROUTE_PICKUP', 'step': 1, 'cancellable': true, 'ask_why': true, 'cancel_fee': 25});
      await tester.ensureVisible(find.byKey(const Key('askodoxTripCancel')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('askodoxTripCancel')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await save('2_why');
      await tester.ensureVisible(find.byKey(const Key('askodoxTripWhy-driver_asked')));
      await tester.tap(find.byKey(const Key('askodoxTripWhy-driver_asked')));
      await tester.pump(const Duration(milliseconds: 500));
      await save('3_driver');
      await show({..._live, 'status': 'DELIVERED', 'step': 4, 'live': false, 'rate': true, 'ended_ask': 'open'});
      await save('4_end');
      await show({..._live, 'status': 'DELIVERED', 'step': 4, 'live': false, 'rate': true, 'ended_ask': 'in'});
      await save('5_in');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
