import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/ui/mode_names.dart';

/// "నేను" / "నా బిజినెస్" beside an old chat, bill or payment (owner 2026-12-30): one list, both sides.
class AskodoxSideTag extends StatelessWidget {
  const AskodoxSideTag({super.key, required this.seller, required this.te});
  final bool seller, te;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(left: 8),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        decoration: BoxDecoration(
            color: seller ? AskodoxLook.raised : AskodoxLook.saidTint, borderRadius: BorderRadius.circular(10)),
        child: Text(askodoxSideLabel(seller: seller, te: te),
            maxLines: 1,
            style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: seller ? AskodoxLook.accentInk : AskodoxLook.accentText)),
      );
}
