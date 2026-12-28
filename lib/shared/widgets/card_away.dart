import 'dart:async';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import 'teach_card.dart';

/// A card that comes back after "later" (a setup, an offer, a tip) can also be taken away for good, on this phone (owner
/// 2026-12-29: "take this card away: everywhere such a card is used"). Beside the card's own answers, never in place of
/// them. NEVER for a live fault, money owed, consent or safety.
///
/// Nothing is drawn until the phone has read what was taken away, so a card that is gone never flashes.
class AskodoxCardAway extends StatefulWidget {
  const AskodoxCardAway({super.key, required this.id, required this.te, required this.builder, this.gone, this.onAway});

  /// Kept in the phone with the explaining cards ([AskodoxTeachBook]): never change one that is out.
  final String id;
  final bool te;

  /// The card; [away] is its small "take this card away" button.
  final Widget Function(BuildContext context, Widget away) builder;

  /// What stays in its place when this card was the only door to its job.
  final Widget? gone;
  final VoidCallback? onAway;

  @override
  State<AskodoxCardAway> createState() => _AskodoxCardAwayState();
}

class _AskodoxCardAwayState extends State<AskodoxCardAway> {
  final _book = AskodoxTeachBook.instance;

  @override
  void initState() {
    super.initState();
    if (!_book.ready) unawaited(_book.load());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _book,
        builder: (context, _) {
          if (!_book.ready) return const SizedBox.shrink();
          if (_book.of(widget.id) == AskodoxTeachState.gone) return widget.gone ?? const SizedBox.shrink();
          return widget.builder(
            context,
            AskodoxAwayButton(
              id: widget.id,
              te: widget.te,
              onPressed: () {
                widget.onAway?.call();
                _book.set(widget.id, AskodoxTeachState.gone);
              },
            ),
          );
        },
      );
}

/// The small "take this card away" button itself.
class AskodoxAwayButton extends StatelessWidget {
  const AskodoxAwayButton({super.key, required this.id, required this.te, required this.onPressed});
  final String id;
  final bool te;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: TextButton(
          key: Key('askodoxTeachAway-$id'),
          onPressed: onPressed,
          style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(44, 44), foregroundColor: AskodoxLook.muted),
          child: Text(askodoxWords(te, 'ఈ కార్డ్ తీసేయి', 'Take this card away'), style: const TextStyle(fontSize: 13)),
        ),
      );
}
