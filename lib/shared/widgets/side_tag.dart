import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/ui/mode_names.dart';

/// "నేను" / the business's own name beside an old chat, bill or payment (owner 2026-12-30, 2027-01-02): one list, every place.
class AskodoxSideTag extends StatelessWidget {
  const AskodoxSideTag({super.key, required this.seller, required this.te, this.name = ''});
  final bool seller, te;

  /// The business; '' = "My Business".
  final String name;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        constraints: const BoxConstraints(maxWidth: 140),
        decoration: BoxDecoration(
            color: seller ? AskodoxLook.raised : AskodoxLook.saidTint, borderRadius: BorderRadius.circular(10)),
        child: Text(seller && name.isNotEmpty ? name : askodoxSideLabel(seller: seller, te: te),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: seller ? AskodoxLook.accentInk : AskodoxLook.accentText)),
      );
}
