import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import 'package:podx/shared/widgets/askodox_brand.dart';

/// Owner 2026-12-08: the brand name is never drawn in normal letters -- the logo
/// + the one wordmark style (`AskodoxBrand`) everywhere it stands as a name.
void main() {
  test('no page draws the brand name as a plain Text', () {
    final bad = <String>[];
    final plain = RegExp(r"""Text\(\s*'ASKODOX( DESK)?'\s*[,)]""");
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      if (f.path.contains('l10n_generated') || f.path.endsWith('live_test_main.dart')) continue;
      for (final m in plain.allMatches(f.readAsStringSync())) {
        bad.add('${f.path}: ${m.group(0)}');
      }
    }
    expect(bad, isEmpty, reason: 'Use AskodoxBrand instead of a plain Text for the brand name');
  });

  testWidgets('lockup shows the logo and the wordmark, also with a suffix', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(children: [
          AskodoxBrand(size: 30),
          AskodoxBrand(size: 16, suffix: 'DESK', onDark: true),
          SizedBox(width: 60, child: AskodoxBrand(size: 40)),
        ]),
      ),
    ));
    expect(find.byKey(const Key('askodoxLogo')), findsNWidgets(3));
    expect(find.text('ASKODOX'), findsNWidgets(2));
    expect(find.text('ASKODOX DESK'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('every page top bar comes from AskodoxAppBar (one place), never a bare AppBar', () {
    final bad = <String>[];
    final bare = RegExp(r'(?<![A-Za-z_.])AppBar\(');
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart') || f.path.endsWith('askodox_app_bar.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (bare.hasMatch(lines[i])) bad.add('${f.path}:${i + 1}');
      }
    }
    expect(bad, isEmpty, reason: 'Use AskodoxAppBar so the logo comes from one place');
  });

  test('no logo on private pages, live camera screens', () {
    for (final r in ['/onboarding', '/auth/otp', '/payment/x', '/checkout', '/me/creator-camera',
        '/biz/7/staff/kiosk', '/pos/3/camera-study', '/shop-scan', '/face-talk']) {
      expect(askodoxBrandHiddenOn(r), isTrue, reason: r);
    }
    for (final r in ['/me/bills', '/pos/3/agents', '/videos', '/mentor?topic=x']) {
      expect(askodoxBrandHiddenOn(r), isFalse, reason: r);
    }
    expect(askodoxTitleAfterBrand('ASKODOX వీడియోలు'), 'వీడియోలు');
    expect(askodoxTitleAfterBrand('ASKODOX'), '');
    expect(askodoxTitleAfterBrand('ASKODOX లో ఉన్నాయి'), 'లో ఉన్నాయి');
    expect(askodoxTitleAfterBrand('My bills'), isNull);
  });

  group('top bar logo', () {
    tearDown(() => askodoxBrandInTopBarsOn = false);

    Future<void> pump(WidgetTester tester, String title, double width) async {
      tester.view.physicalSize = Size(width * 3, 2000 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AskodoxAppBar(title: Text(title), actions: [IconButton(tooltip: 'x', onPressed: () {}, icon: const Icon(Icons.more_vert))]),
          body: const SizedBox(),
        ),
      ));
    }

    testWidgets('switch off = the page title only', (tester) async {
      await pump(tester, 'My bills', 390);
      expect(find.byKey(const Key('askodoxBarLogo')), findsNothing);
      expect(find.text('My bills'), findsOneWidget);
    });

    testWidgets('switch on = logo before the title, fits 320 dp and tablets', (tester) async {
      askodoxBrandInTopBarsOn = true;
      for (final w in [320.0, 390.0, 1280.0]) {
        await pump(tester, 'Very long page title that would never fit on a small phone screen at all', w);
        expect(find.byKey(const Key('askodoxBarLogo')), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$w');
      }
    });

    testWidgets('a title that starts with the brand becomes the lockup', (tester) async {
      askodoxBrandInTopBarsOn = true;
      await pump(tester, 'ASKODOX వీడియోలు', 320);
      expect(find.byKey(const Key('askodoxBrand')), findsOneWidget);
      expect(find.byKey(const Key('askodoxBarLogo')), findsNothing);
      expect(find.text('వీడియోలు'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a bar that draws its own logo gets no second tile (Home header)', (tester) async {
      askodoxBrandInTopBarsOn = true;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AskodoxAppBar(
            brandTile: false,
            title: Row(children: [
              IconButton(onPressed: () {}, icon: const Icon(Icons.menu_rounded)),
              const Expanded(child: Center(child: AskodoxBrand(size: 30, onDark: true))),
            ]),
          ),
          body: const SizedBox(),
        ),
      ));
      expect(find.byKey(const Key('askodoxBarLogo')), findsNothing);
      expect(find.byKey(const Key('askodoxLogo')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
