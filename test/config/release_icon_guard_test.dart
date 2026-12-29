import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/shared/widgets/release_icons.dart';

/// A Shorebird patch cannot change the tree-shaken icon font of the Play release
/// (1.0.0+2016). An icon the release never drew shows as an empty box after a
/// patch, and Shorebird refuses the patch ("assets changed"). So lib/ may only use
/// icons listed in test/fixtures/release_icons_2016.txt. When a new Play release
/// ships, refresh that list from the release branch's lib/.
void main() {
  final RegExp iconUse = RegExp(r'Icons\.[a-zA-Z_0-9]+');

  Set<String> releaseIcons() => File('test/fixtures/release_icons_2016.txt')
      .readAsLinesSync()
      .map((String l) => l.trim())
      .where((String l) => l.isNotEmpty)
      .toSet();

  test('lib uses only icons the Play release already draws', () {
    final Set<String> allowed = releaseIcons();
    final List<String> newOnes = <String>[];
    for (final FileSystemEntity f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final RegExpMatch m in iconUse.allMatches(f.readAsStringSync())) {
        final String icon = m.group(0)!;
        if (!allowed.contains(icon)) newOnes.add('${f.path}: $icon');
      }
    }
    expect(newOnes, isEmpty,
        reason: 'These icons are not in the Play release font, so a Shorebird patch '
            'cannot ship them. Use an icon from test/fixtures/release_icons_2016.txt.');
  });

  // 2026-12-29: `Icons.stop_circle_outlined` stood only in a page nobody opens, so it was in the list above but not in
  // the released font. A new page drew it and the patch was refused. The places below are the only ones that may name
  // such an icon (nothing reaches them); never add a line here, take an icon from release_icons.dart.
  test('a page draws only icons that are really in the released font', () {
    final Set<String> font = RegExp(r'Icons\.[a-zA-Z_0-9]+')
        .allMatches(File('lib/shared/widgets/release_icons.dart').readAsStringSync())
        .map((RegExpMatch m) => m.group(0)!)
        .toSet();
    final Set<String> neverDrawn = File('test/fixtures/icons_never_drawn.txt')
        .readAsLinesSync()
        .map((String l) => l.trim())
        .where((String l) => l.isNotEmpty)
        .toSet();
    final Set<String> bad = <String>{};
    for (final FileSystemEntity f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final RegExpMatch m in RegExp(r'(?<!\w)Icons\.[a-zA-Z_0-9]+').allMatches(f.readAsStringSync())) {
        final String icon = m.group(0)!;
        final String place = '${f.path}: $icon';
        if (!font.contains(icon) && !neverDrawn.contains(place)) bad.add(place);
      }
    }
    expect(bad, isEmpty, reason: 'Shorebird would refuse the patch: use an icon from release_icons.dart.');
  });

  test('step-group tiles keep release icons', () {
    final String pages =
        File('lib/features/money_home/money_home_pages.dart').readAsStringSync();
    for (final String gone in <String>[
      'Icons.call_split_rounded',
      'Icons.savings_rounded',
      'Icons.workspace_premium_rounded',
      'Icons.wb_sunny_rounded',
      'Icons.event_busy_rounded',
      'Icons.assignment_ind_rounded',
    ]) {
      expect(pages.contains(gone), isFalse, reason: gone);
    }
  });

  test('icons only the removed old shop pages drew stay in the release list', () {
    for (final IconData icon in <IconData>[
      Icons.point_of_sale,
      Icons.volume_up,
      Icons.volume_off_outlined,
      Icons.event_busy_outlined,
      Icons.groups_2_outlined,
    ]) {
      expect(askodoxReleaseIcons, contains(icon));
    }
  });
}
