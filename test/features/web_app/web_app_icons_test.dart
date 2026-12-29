import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/shared/widgets/release_icons.dart';

/// The iPhone web pages are built into the Android app too (app.dart wraps every page in the Safari strip). An icon
/// there that the released font does not have changes MaterialIcons-Regular.otf, and Shorebird then refuses every
/// patch ("assets changed since the release"). Icons.stop_circle_outlined did that on Dec 29.
void main() {
  test('the iPhone web pages use only icons of the released font', () {
    final known = askodoxReleaseIcons.map((i) => i.codePoint).toSet();
    final names = <String, IconData>{
      'Icons.ios_share': Icons.ios_share,
      'Icons.close': Icons.close,
      'Icons.volume_up': Icons.volume_up,
      'Icons.stop_circle_rounded': Icons.stop_circle_rounded,
      'Icons.notifications_active_outlined': Icons.notifications_active_outlined,
    };
    final used = <String>{};
    for (final f in Directory('lib/features/web_app').listSync()) {
      if (f is File && f.path.endsWith('.dart')) {
        used.addAll(RegExp(r'Icons\.[a-zA-Z_0-9]+').allMatches(f.readAsStringSync()).map((m) => m.group(0)!));
      }
    }
    expect(used.difference(names.keys.toSet()), isEmpty,
        reason: 'A new icon on the iPhone pages: add it here only if askodoxReleaseIcons has it.');
    for (final e in names.entries) {
      expect(known, contains(e.value.codePoint), reason: '${e.key} is not in the released font');
    }
  });
}
