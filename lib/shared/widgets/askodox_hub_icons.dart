import 'package:flutter/material.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:go_router/go_router.dart';

import '../../core/flags/askodox_release_phase.dart';
import '../../core/i18n/app_words.dart';

/// The habit buttons beside the ASKODOX logo (owner 2026-11-08): anonymous Talk and Radio (the Work Mode game left
/// the app on 2026-12-09, second phase). Shown in the main header on every tab
/// and in the app bars of those three screens, so people get used to them.
class AskodoxHubIcons extends StatelessWidget {
  const AskodoxHubIcons({super.key, this.current, Color? color}) : _color = color;

  /// 'work' / 'talk' / 'radio' when shown on that screen (its own icon is lit).
  final String? current;
  final Color? _color;
  Color get color => _color ?? AskodoxLook.adapt(const Color(0xFF2B1A0B));

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    Widget icon(String id, String path, IconData glyph, String tipEn, String tipTe, Key key) {
      final here = current == id;
      return IconButton(
        key: key,
        tooltip: te ? tipTe : askodoxInWords(tipEn),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        isSelected: here,
        style: here ? IconButton.styleFrom(backgroundColor: AskodoxLook.adapt(const Color(0xFFDFF3E9))) : null,
        icon: Icon(glyph, size: 21, color: here ? AskodoxLook.adapt(const Color(0xFF2B8254)) : color),
        onPressed: here ? null : () => context.push(path),
      );
    }

    return Row(mainAxisSize: MainAxisSize.min, children: [
      // Talk and Radio wait for Phase 2 (owner 2026-11-09: Phase 1 is about the game).
      if (askodoxPhase2) ...[
        icon('talk', '/talk', Icons.forum_rounded, 'Talk (anonymous)', 'చర్చ (పేరు లేకుండా)',
            const Key('askodoxHeaderTalkButton')),
        icon('radio', '/radio', Icons.radio_rounded, 'Radio', 'రేడియో', const Key('askodoxHeaderRadioButton')),
      ],
    ]);
  }
}
