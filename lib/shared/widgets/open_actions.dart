import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// One action that used to sit inside a "⋮" / popup menu.
class AskodoxOpenAction {
  const AskodoxOpenAction(this.label, this.onTap, {this.key, this.selected = false, this.danger = false});
  final String label;
  final VoidCallback? onTap;
  final Key? key;

  /// The current choice of a set (shown filled), e.g. "This week".
  final bool selected;

  /// A remove / stop kind of action (shown in red words).
  final bool danger;
}

/// Owner 2026-12-18: no page or action stays hidden inside a menu. The actions sit in view as small buttons
/// (a second line when there are many), each one tap.
class AskodoxOpenActions extends StatelessWidget {
  const AskodoxOpenActions(this.actions, {super.key, this.padding = EdgeInsets.zero, this.onDark = false});
  final List<AskodoxOpenAction> actions;
  final EdgeInsetsGeometry padding;

  /// On a coloured header (white words).
  final bool onDark;

  /// The new look has no coloured headers: its chips are the calm white ones everywhere.
  bool get _dark => onDark && !AskodoxLook.fresh;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Wrap(spacing: 6, runSpacing: 4, children: [
          for (final a in actions)
            ChoiceChip(
              key: a.key,
              label: Text(a.label,
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: AskodoxLook.fresh && !a.selected ? FontWeight.w400 : FontWeight.w700,
                      color: a.danger
                          ? AskodoxLook.bad
                          : _dark && !a.selected
                              ? AskodoxLook.sheet
                              : AskodoxLook.text)),
              selected: a.selected,
              showCheckmark: false,
              selectedColor: AskodoxLook.fresh ? AskodoxLook.saidTint : AskodoxLook.raised,
              backgroundColor: _dark ? AskodoxLook.sheet.withValues(alpha: 0.16) : AskodoxLook.cardB,
              side: BorderSide(color: _dark ? AskodoxLook.sheet54 : AskodoxLook.line),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onSelected: a.onTap == null ? null : (_) => a.onTap!(),
            ),
        ]),
      );
}

/// A remove / delete that used to need two taps inside a menu asks once (yes / no) now that it is one tap away.
Future<bool> askodoxAskYes(BuildContext context, String question, {required bool te}) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(question),
      actions: [
        TextButton(
            key: const Key('askodoxAskYesNo'), onPressed: () => Navigator.of(c).pop(false), child: Text(askodoxWords(te, 'కాదు', 'No'))),
        FilledButton(
            key: const Key('askodoxAskYesYes'), onPressed: () => Navigator.of(c).pop(true), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
      ],
    ),
  );
  return yes == true;
}
