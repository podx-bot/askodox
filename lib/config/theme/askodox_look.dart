import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'askodox_fonts.dart';

/// The NEW LOOK (owner 2026-11-29, design canvas "ASKODOX కొత్త ఫ్రెష్ డిజైన్", option C): a warm cream page, white cards with a
/// thin warm line, ONE saffron accent, a deep teal for links and highlights, dark brown text, Noto Sans Telugu as the main letters and fixed-width figures for money.
///
/// This file is the ONLY place the new look's colours live. A page never writes a colour of its own: it reads the
/// theme, or these tokens. Since 1B (2026-11-27) the colours written on the pages are this look's colours too (codemod, value to value),
/// so the look is always on. Paper (QR posters, bills, PDFs, print) stays light: wrap it in [AskodoxPaper].
abstract final class AskodoxLook {
  // Page: a soft light at the top fading into the page colour.
  static const bgTop = Color(0xFFFFFBF3);
  static const bg = Color(0xFFFFF6E8);

  // Cards.
  static const cardA = Color(0xFFFFFFFF);
  static const cardB = Color(0xFFFFFBF4);
  static const raised = Color(0xFFFFF0DA);
  static const line = Color(0xFFEBD9BF);

  // The brand lockup (AskodoxBrand): the logo's deep violet, its bright arrow, and the light shade on dark surfaces.
  static const brandInk = Color(0xFF3B1E9E);
  static const brandViolet = Color(0xFF5B2EE6);
  static const brandLight = Color(0xFFD4BCFF);

  // Text.
  static const text = Color(0xFF2B1A0B);
  static const muted = Color(0xFF6B5A47);

  // The one accent (buttons, chips, the number that matters) and the "all good" colour.
  static const accent = Color(0xFFFF8A3D);
  static const onAccent = Color(0xFF2B1200);

  /// Dark ink for letters / icons on a LIGHT fill (saffron, mint, sky ...). Owner 2026-12-10: white on a light fill was unreadable.
  static const inkOnLight = Color(0xFF2B1A0B);

  /// The ink that can be read on [fill]: dark ink on light fills, white on dark ones.
  static Color inkOn(Color fill) => fill.computeLuminance() > 0.35 ? inkOnLight : const Color(0xFFFFFFFF);
  static const accentText = Color(0xFF0F5E63);
  /// Page tile tones on the home grid (owner 2026-12-18 step groups): one name per tone, so a new tile never writes
  /// its own colour.
  static const tileTeal = accentText;
  static const tileGreen = Color(0xFF2B823E);
  static const tileOrange = Color(0xFFCA4816);
  static const tileRust = Color(0xFFC15315);
  static const tileSea = Color(0xFF297F74);
  static const tilePine = Color(0xFF27815C);
  static const good = Color(0xFF167A4B);
  /// Something that cannot wait (camera alerts passed on); text on light cards.
  static const bad = Color(0xFFB42318);

  /// What used to be white: a card's face, and the letters / icons on a filled button.
  static const sheet = cardA;
  static const sheet70 = Color(0xB3FFFFFF);
  static const sheet54 = Color(0x8AFFFFFF);

  /// A soft teal tint behind teal icons, and the "check this" (warning) card.
  static const tealTint = Color(0xFFCCFBF1);
  static const warnBg = Color(0xFFFEF3C7);
  static const warnText = Color(0xFF78350F);
  static const warnStrong = Color(0xFFB45309);

  /// Camera screens stay dark around the live picture (cash live count, scanners).
  static const camBg = Color(0xFF1C1917);
  static const camCard = Color(0xFF292524);
  static const camLine = Color(0xFF44403C);
  static const camEdge = Color(0xFF78716C);
  static const camMuted = Color(0xFFD6D3D1);

  /// Guide help (owner 2026-12-14): the gold ring of the box guide / picture guides and the dim around a lit box.
  static const guideGold = Color(0xFFE2B33C);
  static const guideDim = Color(0xA3041C22);

  /// Shop plan cards (owner 2026-12-16): the metal band on top of each card, dark letters on it.
  static const planSilver = Color(0xFFCBD3DB);
  static const planGold = Color(0xFFF2C14E);
  static const planPlatinum = Color(0xFFB4CCD3);
  static const planDiamond = Color(0xFFA9DAF6);

  /// Picture guides draw OTHER apps' plain pages (phone settings, Gmail in Chrome): their own neutral colours,
  /// so the picture looks like what the person will see.
  static const mockPage = Color(0xFFFFFFFF);
  static const mockInk = Color(0xFF1F1F1F);
  static const mockSub = Color(0xFF5F6368);
  static const mockBlue = Color(0xFF1A73E8);
  static const mockLine = Color(0xFFDADCE0);
  static const mockOff = Color(0xFFE0E0E0);
  static const mockBar = Color(0xFFF1F3F4);
  static const mockFrame = Color(0xFF263238);
  static const mockScrim = Color(0x66000000);
  static const camText = Color(0xFFFFFFFF);
  static const camMint = Color(0xFF5EEAD4);

  /// Paper (QR posters, bill pictures, anything shared or printed) stays black on white. See [AskodoxPaper].
  static const paperWhite = Color(0xFFFFFFFF);
  static const paperInk = Color(0xFF0F172A);

  /// A camera screen is dark so the picture stands out (Creator Camera, owner 2026-12-03).
  static const camPanel = Color(0xFF24353A);
  static const camScrim = Color(0xD911191B);
  static const camGlass = Color(0x1AFFFFFF);
  static const camGlass2 = Color(0x33FFFFFF);
  static const camFaint = Color(0x8AFFFFFF);
  static const camSoft = Color(0xFFD5E1E3);
  static const camInPlace = Color(0xFF4ADE80);
  static const camRec = Color(0xFFB42318);
  static const camRecButton = Color(0xFFE5484D);

  /// Main letters: Telugu first, the other scripts come from [askodoxFontFallback].
  static const font = 'NotoSansTelugu';

  /// Money and counts line up in columns.
  static const figures = <FontFeature>[FontFeature.tabularFigures()];

  static const cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [cardA, cardB],
  );

  static const pageGradient = RadialGradient(
    center: Alignment(0, -1),
    radius: 1.1,
    colors: [bgTop, bg],
    stops: [0, .62],
  );

  /// WCAG contrast ratio of two colours (4.5 is the least for small text).
  static double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + .05) / (lo + .05);
  }
}

/// The whole app's theme in the new look. Used by `AppTheme.light` and `askodoxInnerTheme` when `askodoxNewLookOn`.
ThemeData askodoxLookTheme() {
  const text = AskodoxLook.text;
  final scheme = ColorScheme.fromSeed(
    seedColor: AskodoxLook.accent,
    brightness: Brightness.light,
  ).copyWith(
    primary: AskodoxLook.accent,
    onPrimary: AskodoxLook.onAccent,
    secondary: AskodoxLook.accentText,
    onSecondary: AskodoxLook.onAccent,
    surface: AskodoxLook.cardB,
    onSurface: text,
    surfaceTint: Colors.transparent,
    outline: AskodoxLook.line,
  );
  final radius14 = BorderRadius.circular(16);
  final fieldBorder = OutlineInputBorder(
    borderRadius: radius14,
    borderSide: const BorderSide(color: AskodoxLook.line, width: 1.5),
  );
  const label = TextStyle(
    fontFamily: AskodoxLook.font,
    fontFamilyFallback: askodoxFontFallback,
    fontWeight: FontWeight.w700,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: AskodoxLook.bg,
    canvasColor: AskodoxLook.bg,
    textTheme: ThemeData(brightness: Brightness.light).textTheme.apply(
          fontFamily: AskodoxLook.font,
          fontFamilyFallback: askodoxFontFallback,
          bodyColor: text,
          displayColor: text,
        ),
    appBarTheme: const AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: AskodoxLook.bg,
      foregroundColor: text,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: SystemUiOverlayStyle.dark,
      titleTextStyle: TextStyle(
        fontFamily: AskodoxLook.font,
        fontFamilyFallback: askodoxFontFallback,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: text,
      ),
    ),
    cardTheme: CardThemeData(
      color: AskodoxLook.cardA,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AskodoxLook.line, width: 1.5),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AskodoxLook.cardA,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AskodoxLook.cardA,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    dividerTheme: const DividerThemeData(color: AskodoxLook.line, thickness: 1, space: 1),
    listTileTheme: const ListTileThemeData(
      iconColor: AskodoxLook.accentText,
      textColor: text,
      titleTextStyle: TextStyle(
        fontFamily: AskodoxLook.font,
        fontFamilyFallback: askodoxFontFallback,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: text,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: AskodoxLook.font,
        fontFamilyFallback: askodoxFontFallback,
        fontSize: 12.5,
        color: AskodoxLook.muted,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AskodoxLook.accent,
        foregroundColor: AskodoxLook.onAccent,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: radius14),
        textStyle: label,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        minimumSize: const Size(48, 48),
        side: const BorderSide(color: AskodoxLook.line, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: radius14),
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AskodoxLook.accentText, textStyle: label),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AskodoxLook.bg,
      labelStyle: const TextStyle(
        fontFamily: AskodoxLook.font,
        fontFamilyFallback: askodoxFontFallback,
        color: AskodoxLook.accentText,
        fontWeight: FontWeight.w700,
      ),
      side: const BorderSide(color: AskodoxLook.accent),
      shape: const StadiumBorder(),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AskodoxLook.cardA,
      hintStyle: const TextStyle(fontFamilyFallback: askodoxFontFallback, color: AskodoxLook.muted),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: radius14,
        borderSide: const BorderSide(color: AskodoxLook.accentText, width: 2),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? AskodoxLook.good : const Color(0xFFCBB896),
      ),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: AskodoxLook.cardB,
      indicatorColor: AskodoxLook.raised,
      labelTextStyle: const WidgetStatePropertyAll(
        TextStyle(fontFamily: AskodoxLook.font, fontFamilyFallback: askodoxFontFallback, color: text),
      ),
      iconTheme: const WidgetStatePropertyAll(IconThemeData(color: text)),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
      iconColor: text,
      collapsedIconColor: AskodoxLook.muted,
    ),
  );
}

/// Paper inside the dark app: a bill picture, a QR poster, anything that is shared or printed. Letters and icons
/// with no colour of their own are dark here, whatever the page around it looks like.
class AskodoxPaper extends StatelessWidget {
  const AskodoxPaper({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
        data: ThemeData(
          useMaterial3: true,
          brightness: Brightness.light,
          colorScheme: ColorScheme.fromSeed(seedColor: AskodoxLook.accent, surface: AskodoxLook.paperWhite),
          dividerTheme: const DividerThemeData(color: Color(0xFFE5E7EB), thickness: 1),
        ),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: AskodoxLook.paperInk),
          child: IconTheme.merge(data: const IconThemeData(color: AskodoxLook.paperInk), child: child),
        ),
      );
}
