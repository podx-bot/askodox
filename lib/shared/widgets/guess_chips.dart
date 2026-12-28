import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/providers/backend_providers.dart';
import '../../features/profile/data/user_profile_repository.dart';
import '../../core/i18n/app_words.dart';

/// New look (owner 2026-12-04 / 2026-12-28: "no empty boxes"): under a box that can only be filled by the person,
/// two or three ready answers. One tap fills the box; the person still sends it. Gone once the box holds words.
class AskodoxGuessChips extends StatelessWidget {
  const AskodoxGuessChips({super.key, required this.box, required this.te, required this.guesses, this.fill, this.onPick});

  final TextEditingController box;
  final bool te;

  /// (Telugu, English) for each ready answer.
  final List<(String, String)> guesses;

  /// What goes into the box when it is not the words themselves (a number box: "20 లక్షలు" fills 2000000).
  final List<String>? fill;
  final ValueChanged<String>? onPick;

  @override
  Widget build(BuildContext context) {
    if (!AskodoxLook.fresh) return const SizedBox.shrink();
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: box,
      builder: (context, v, _) => v.text.trim().isNotEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (i, g) in guesses.indexed)
                  ActionChip(
                    key: ValueKey('askodoxGuess-$i'),
                    label: Text(te ? g.$1 : askodoxInWords(g.$2)),
                    onPressed: () {
                      final words = fill?[i] ?? (te ? g.$1 : askodoxInWords<String>(g.$2));
                      box.value = TextEditingValue(text: words, selection: TextSelection.collapsed(offset: words.length));
                      onPick?.call(words);
                    },
                  ),
              ]),
            ),
    );
  }
}

/// The person's own name / shop name as they gave it; '' when not known. Used to open a page with the box filled.
String askodoxKnownName(WidgetRef ref) =>
    (ref.read(askodoxUserProfileProvider).valueOrNull?.name ?? ref.read(authSessionProvider).user?.displayName ?? '').trim();

String askodoxKnownShopName(WidgetRef ref) =>
    (ref.read(askodoxUserProfileProvider).valueOrNull?.businessName ?? '').trim();
