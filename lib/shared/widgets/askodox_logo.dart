import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';

/// The ONE in-app ASKODOX logo (brain circuit + arrow "D"). Same artwork as
/// the launcher icon (android/app/src/main/res/mipmap-*). [boxed] draws the
/// dark rounded app-icon tile; otherwise the bare mark (for dark surfaces).
class AskodoxLogo extends StatelessWidget {
  const AskodoxLogo({super.key, this.size = 28, this.boxed = true});

  final double size;
  final bool boxed;

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      boxed ? 'assets/brand/askodox_icon.png' : 'assets/brand/askodox_mark.png',
      key: const Key('askodoxLogo'),
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      semanticLabel: 'ASKODOX',
      errorBuilder: (_, __, ___) => SizedBox(width: size, height: size),
    );
    if (!boxed) return image;
    // Owner 2026-12-10: the dark icon tile vanished on the dark teal header -- a gold ring keeps it seen.
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.24),
        border: Border.all(color: AskodoxLook.accent, width: size >= 40 ? 2 : 1.5),
      ),
      child: image,
    );
  }
}
