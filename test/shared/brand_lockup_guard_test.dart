import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
