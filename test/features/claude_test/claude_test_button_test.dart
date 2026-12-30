import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/claude_test/claude_test_button.dart';

void main() {
  test('the button never shows on sign-in, payment or staff pages', () {
    expect(askodoxClaudeTestShownOn('/onboarding'), isFalse);
    expect(askodoxClaudeTestShownOn('/payment/upi'), isFalse);
    expect(askodoxClaudeTestShownOn('/staff'), isFalse);
    expect(askodoxClaudeTestShownOn(''), isFalse);
    expect(askodoxClaudeTestShownOn('/me/bills'), isTrue);
  });

  test('the report keeps the words, the page, the pages before, the errors and the build', () {
    final text = askodoxClaudeTestReport(
        said: 'బటన్ నొక్కితే ఏమీ రాలేదు',
        path: '/pos/b1/sale',
        pages: const ['/', '/mode'],
        errors: const ['Item price missing'],
        build: '1975');
    expect(text, contains('బటన్ నొక్కితే ఏమీ రాలేదు'));
    expect(text, contains('page: /pos/b1/sale'));
    expect(text, contains('before: / > /mode'));
    expect(text, contains('errors: Item price missing'));
    expect(text, contains('build: 1975'));
    expect(askodoxClaudeTestReport(said: ' ', path: '/', pages: const [], errors: const [], build: ''),
        startsWith('(no words)'));
  });

  test('the first frame of an app start has no height yet: the tab still has a place', () {
    expect(askodoxClaudeTestTop(0, 0), 40);
    expect(askodoxClaudeTestTop(80, 190), 40);
    expect(askodoxClaudeTestTop(330, 780), 330);
    expect(askodoxClaudeTestTop(900, 780), 620);
  });

  // Owner's phone 2026-12-28: a sixth demo button pushed "Send" under the edge of the screen, and nothing scrolled.
  for (final size in const [Size(360, 780), Size(360, 640)]) {
    testWidgets('Send is always on the screen (${size.width.toInt()} x ${size.height.toInt()})', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final picture = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<String>(
                  context: context,
                  isScrollControlled: true,
                  showDragHandle: true,
                  builder: (_) => AskodoxClaudeTestSheet(path: '/', pattern: '/', pages: const ['/'], lang: 'te', picture: Uint8List.fromList(picture))),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('askodoxClaudeTestSend')).hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxClaudeTestCamera')).hitTestable(), findsOneWidget);
    });
  }
}
