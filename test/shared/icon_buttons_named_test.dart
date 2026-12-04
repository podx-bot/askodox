import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-05 (Screen Auditor "button with no name"): every icon-only button has a tooltip, so TalkBack reads
/// what it does and a long press shows it. Use `tooltip: askodoxIconTip(Icons.x)` (shared/widgets/icon_tips.dart) or
/// your own words.
void main() {
  test('every IconButton in lib has a tooltip', () {
    final opener = RegExp(r'IconButton(?:\.(?:filled|filledTonal|outlined))?\(');
    final missing = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final s = file.readAsStringSync();
      for (final m in opener.allMatches(s)) {
        var depth = 1;
        var j = m.end;
        while (depth > 0 && j < s.length) {
          final c = s[j];
          if (c == '(') depth++;
          if (c == ')') depth--;
          j++;
        }
        if (!s.substring(m.start, j).contains('tooltip')) {
          missing.add('${file.path}:${'\n'.allMatches(s.substring(0, m.start)).length + 1}');
        }
      }
    }
    expect(missing, isEmpty, reason: 'add a tooltip (askodoxIconTip) to these IconButtons');
  });
}
