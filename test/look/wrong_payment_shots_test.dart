// "Money went to a wrong number" in real letters: nothing is cut on a small phone with big letters, light and dark.
// With SHOTS=<folder> it also saves the pictures there. Made-up names and numbers.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:podx/features/wrong_payment/wrong_payment_screen.dart';
import 'package:podx/features/wrong_payment/wrong_payment_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'look_shots_test.dart' show lookFont;

class _Bridge extends AskodoxPaymentAlertsBridge {
  @override
  Future<List<Map<String, Object?>>> localEvents() async => [
        for (final (i, who) in ['RAMESH KUMAR', 'LAKSHMI STORES'].indexed)
          {
            'local_id': 'r$i', 'direction': 'out', 'amount_paise': 500000 - i * 455000, 'party': who, 'account': '1234',
            'at_ms': DateTime(2026, 11, 15 - i, 14, 3).millisecondsSinceEpoch, 'bank_sms_from': 'VM-HDFCBK-S',
            'raw_text': 'Sent Rs.5000.00 From HDFC Bank A/C *1234 To $who On ${15 - i}/11/26 Ref 53201234567$i',
          },
      ];
}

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

  for (final (name, width, scale, fresh) in [('new', 390.0, 1.0, true), ('small', 320.0, 1.3, true), ('old', 360.0, 1.0, false)]) {
    testWidgets('every step fits: $name', (tester) async {
      tester.view.physicalSize = Size(width * 2, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      AskodoxLook.setFresh(fresh);
      final shot = GlobalKey();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          askodoxPaymentAlertsBridgeProvider.overrideWithValue(_Bridge()),
          askodoxWrongPayClockProvider.overrideWithValue(() => DateTime(2026, 11, 15, 15)),
        ],
        child: RepaintBoundary(
          key: shot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: askodoxLookTheme(),
            locale: const Locale('te'),
            supportedLocales: const [Locale('te')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
            home: const AskodoxWrongPaymentScreen(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      Future<void> save(String step) async {
        expect(tester.takeException(), isNull, reason: '$name $step');
        if (folder.isEmpty) return;
        await tester.runAsync(() async {
          final ui.Image image = await (shot.currentContext!.findRenderObject()! as dynamic).toImage(pixelRatio: 1.5) as ui.Image;
          File('$folder/${name}_$step.png').writeAsBytesSync((await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        });
      }

      Future<void> tap(String key) async {
        final f = find.byKey(Key(key));
        await tester.scrollUntilVisible(f, 150, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await save('1');
      await tap('askodoxWrongPayRow-r0');
      await save('2');
      await tap('askodoxWrongPayWhat-slip');
      await save('3');
      await tap('askodoxWrongPayToLetter');
      await save('4');
      await tap('askodoxWrongPayToNext');
      await save('5');
      await tap('askodoxWrongPayRemind');
      await save('6');
    });
  }
}
