import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import 'askodox_logo.dart';

/// THE ASKODOX brand lockup: the logo tile + the "ASKODOX" wordmark in ONE fixed
/// style (owner 2026-12-08: "every place the logo, in the same font, like a company
/// logo -- never the name in normal letters"). Use this wherever the app shows the
/// brand name as a name (headers, first pages, posters, kiosk), never a
/// plain Text of the name. Guard: test/shared/brand_lockup_guard_test.dart.
class AskodoxBrand extends StatelessWidget {
  const AskodoxBrand({
    super.key,
    this.size = 28,
    this.onDark = false,
    this.suffix,
    this.showMark = true,
    this.onPaper = false,
  });

  /// Height of the logo tile; the wordmark follows it.
  final double size;

  /// True on dark / teal surfaces: the wordmark is white.
  final bool onDark;

  /// A small word after the name (e.g. "DESK"), drawn in the same style.
  final String? suffix;

  final bool showMark;

  /// True on paper (a printed QR poster), which stays white in the dark look too.
  final bool onPaper;

  /// The line under the name (owner 2026-12-28), in the new look, where the name is big enough for it to be read. Never on a
  /// small bar logo, beside a suffix or on paper.
  static const String tagline = 'AI ecommerce';
  static const double _taglineFrom = 28;

  /// The brand's own letter style -- the ONE place it is defined.
  static TextStyle wordStyle(double fontSize, {bool onDark = false}) => TextStyle(
        fontFamily: 'AskodoxBrand',
        fontSize: fontSize,
        fontWeight: FontWeight.w900,
        letterSpacing: fontSize * 0.12,
        height: 1.0,
        color: onDark ? AskodoxLook.headerInk : brandInk,
      );

  static const Color brandInk = AskodoxLook.brandInk;
  static const Color brandViolet = AskodoxLook.brandViolet;
  static const Color brandLight = AskodoxLook.brandLight;

  /// How wide the name is drawn.
  static double _letters(BuildContext context, Text word) {
    final painter = TextPainter(
      text: TextSpan(style: DefaultTextStyle.of(context).style.merge(word.style), children: [word.textSpan!]),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    // In the dark look the violet name cannot be read on the dark page: it takes its light shades (paper, which is
    // always light, keeps the violet).
    final onDark = !onPaper && (this.onDark || Theme.of(context).brightness == Brightness.dark);
    final fontSize = size * (AskodoxLook.fresh ? 0.6 : 0.68);
    final word = Text.rich(
      TextSpan(children: [
        const TextSpan(text: 'ASKO'),
        TextSpan(
            text: 'DOX',
            style: TextStyle(color: onDark ? brandLight : brandViolet)),
        if (suffix != null && suffix!.isNotEmpty)
          TextSpan(
              text: ' ${suffix!}',
              style: TextStyle(fontSize: fontSize * 0.62, letterSpacing: fontSize * 0.1)),
      ]),
      key: const Key('askodoxBrandWord'),
      maxLines: 1,
      softWrap: false,
      style: wordStyle(fontSize, onDark: onDark),
    );
    final named = AskodoxLook.fresh && !onPaper && size >= _taglineFrom && (suffix ?? '').isEmpty
        ? Column(mainAxisSize: MainAxisSize.min, children: [
            word,
            SizedBox(height: size * 0.08),
            // Centred under the letters (owner 2026-12-28) and never wider than them: a longer line takes smaller letters.
            // The name carries an empty letter gap after its X, so that gap is left out.
            Padding(
              padding: EdgeInsets.only(right: fontSize * 0.12),
              child: SizedBox(
                width: _letters(context, word) - fontSize * 0.12,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    tagline,
                    key: const Key('askodoxBrandTagline'),
                    maxLines: 1,
                    softWrap: false,
                    textScaler: TextScaler.noScaling, // it belongs to the logo, which keeps its shape
                    style: TextStyle(
                        fontSize: size < 34 ? 11.5 : size * 0.34,
                        height: 1.05,
                        fontWeight: FontWeight.w600,
                        letterSpacing: tagline.length > 20 ? 0 : 0.4,
                        color: onDark ? AskodoxLook.headerInk.withValues(alpha: .82) : AskodoxLook.muted),
                  ),
                ),
              ),
            ),
          ])
        : word;
    return Semantics(
      label: suffix == null ? 'ASKODOX' : 'ASKODOX $suffix',
      excludeSemantics: true,
      child: FittedBox(
        key: const Key('askodoxBrand'),
        fit: BoxFit.scaleDown,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (showMark) ...[
            ClipRRect(borderRadius: BorderRadius.circular(size * 0.24), child: AskodoxLogo(size: size)),
            SizedBox(width: size * (AskodoxLook.fresh ? 0.28 : 0.3)),
          ],
          named,
        ]),
      ),
    );
  }
}
