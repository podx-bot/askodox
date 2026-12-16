import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Phone test 2026-12-16: "Check the price" was dark letters on a dark teal button, and about 80 more buttons had the
/// same fault: a button that sets its own fill kept the theme's dark letters (made for the saffron button).
/// A FilledButton that picks its fill also picks its ink: `AskodoxLook.inkOn(fill)`, or `AskodoxLook.sheet` on a dark one.
void main() {
  test('every FilledButton with its own fill names its letter colour', () {
    final missing = <String>[];
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final text = e.readAsStringSync();
      for (final m in 'FilledButton.styleFrom('.allMatches(text)) {
        var depth = 1;
        var i = m.end;
        while (depth > 0 && i < text.length) {
          if (text[i] == '(') depth++;
          if (text[i] == ')') depth--;
          i++;
        }
        final style = text.substring(m.end, i);
        if (RegExp(r'\bbackgroundColor:').hasMatch(style) && !RegExp(r'\bforegroundColor:').hasMatch(style)) {
          missing.add('${e.path}:${'\n'.allMatches(text.substring(0, m.start)).length + 1}');
        }
      }
    }
    expect(missing, isEmpty, reason: 'Add foregroundColor: AskodoxLook.inkOn(<fill>):\n${missing.join('\n')}');
  });
}
