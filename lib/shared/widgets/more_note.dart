import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// A long note folded into one line; a tap opens it (owner 2026-12-22: "the big notes: whoever wants them taps More").
/// ONE widget for every page: never put a long note open at the bottom of a page.
class AskodoxMoreNote extends StatelessWidget {
  const AskodoxMoreNote({super.key, required this.te, required this.lines, this.title});

  final bool te;
  final List<String> lines;
  final String? title;

  @override
  Widget build(BuildContext context) => Material(
      type: MaterialType.transparency, // also inside a coloured card of the chat
      child: ExpansionTile(
        shape: const Border(), // no lines above and below when open
        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
        childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        title: Text(title ?? askodoxWords(te, 'గమనిక', 'Note'),
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AskodoxLook.muted)),
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(line, style: TextStyle(fontSize: 13, height: 1.45, color: AskodoxLook.muted)),
            ),
        ],
      ));
}
