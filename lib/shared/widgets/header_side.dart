import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/ui/mode_names.dart';
import '../../features/agents/agent_pages.dart' show askodoxAutoAgent;
import '../../features/agents/agent_picker.dart' show askodoxAgentProvider;
import '../../features/home/domain/shopping_mode.dart';

/// Me / My Business at the top of the chat (owner 2026-12-30): whose work the talk is on. A tap goes to the other side and the
/// next tap comes back (owner 2027-01-02). On Auto it stays Auto: the next words may still move it by themselves.
class AskodoxHeaderSide extends ConsumerWidget {
  const AskodoxHeaderSide({super.key, required this.te});
  final bool te;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seller = ref.watch(askodoxSellerModeProvider);
    return Semantics(
      button: true,
      label: '${askodoxSideLabel(seller: seller, te: te)}. ${askodoxSwitchToLabel(seller: !seller, te: te)}',
      excludeSemantics: true,
      child: InkWell(
        key: const Key('askodoxHeaderSideSwitch'),
        borderRadius: BorderRadius.circular(24),
        onTap: () {
          // The other side = other work: the chat box's button goes back to Auto (the same as the menu's two names).
          ref.read(askodoxAgentProvider.notifier).state = askodoxAutoAgent;
          unawaited(askodoxSetSellerMode(ref, !seller));
        },
        child: SizedBox(
          height: 48,
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 6, 7, 6),
              decoration: BoxDecoration(
                color: AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AskodoxLook.line),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 104),
                  child: Text(askodoxSideLabel(seller: seller, te: te),
                      key: const Key('askodoxHeaderSide'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
                ),
                const SizedBox(width: 3),
                Icon(Icons.swap_horiz_rounded, size: 17, color: AskodoxLook.accentText),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
