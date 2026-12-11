import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';

/// The chat's one thin "what is happening now" line (owner 2026-12-10, design docs/designs/chat-status-line).
///
/// It only says a step that is really running (a server stage, a search, a picture ...); the home screen decides
/// when it shows. Never spoken by the reply voice; a screen reader hears it only while the reply voice is quiet.
class AskodoxChatStatusLine extends StatelessWidget {
  const AskodoxChatStatusLine({
    super.key,
    required this.step,
    required this.text,
    this.slowText,
    this.announce = true,
  });

  /// Step key, e.g. `web`, `search`, `understand` (widget key `askodoxChatStatus-<step>`).
  final String step;
  final String text;

  /// "still working" after 8 s on one step, or null.
  final String? slowText;

  /// Live region for screen readers (off while the reply voice speaks).
  final bool announce;

  @override
  Widget build(BuildContext context) {
    final line = slowText == null ? text : '$text · $slowText';
    return Semantics(
      liveRegion: announce,
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 8, bottom: 12),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              line,
              key: ValueKey('askodoxChatStatus-$step'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, height: 1.3, color: AskodoxLook.muted),
            ),
          ),
        ]),
      ),
    );
  }
}
