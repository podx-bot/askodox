import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'askodox_fonts.dart';
import 'askodox_letter_size.dart';

/// The NEW LOOK (owner 2026-11-29 option C cream; 2026-12-09 option E royal teal + gold; 2026-12-22 "the whole app in the
/// Command Center colours"): a warm cream page, white cards with a thin warm line, a deep teal header, ONE gold accent
/// (the gold of the Command Center's "DOX"), dark brown text, Noto Sans Telugu letters and fixed-width figures for money.
///
/// This file is the ONLY place the new look's colours live. A page never writes a colour of its own: it reads the
/// theme, or these tokens. Since 1B (2026-11-27) the colours written on the pages are this look's colours too (codemod, value to value),
/// so the look is always on. Paper (QR posters, bills, PDFs, print) stays light: wrap it in [AskodoxPaper].
abstract final class AskodoxLook {
  /// Light or dark (owner 2026-12-19: "a dark theme for whoever wants it, a white one for whoever wants it"). Set ONLY by
  /// [askodoxApplyDark] (askodox_theme_mode.dart), which also redraws every page. The colours below that change with it
  /// are getters; colours that must look the same in both (paper, camera, picture guides, brand) stay `const`.
  static bool get isDark => _dark;
  static bool _dark = false;

  /// The ONLY switch. Returns true when it changed.
  static bool setDark(bool dark) {
    if (_dark == dark) return false;
    _dark = dark;
    return true;
  }

  static Color _pick(Color light, Color dark) => _dark ? dark : light;

  /// THE NEW LOOK (owner 2026-12-27, docs/designs/new-look): teal logo drawn in Dart, a header on the page's own colour,
  /// the teal "counter" at the bottom, Home that speaks first, the drawer menu, Anek Telugu letters. The ONE flag widgets
  /// read; set only by `askodox_new_look.dart`. False = every widget draws exactly as before.
  static bool get fresh => _fresh;
  static bool _fresh = false;

  /// The ONLY switch. Returns true when it changed.
  static bool setFresh(bool on) {
    if (_fresh == on) return false;
    _fresh = on;
    return true;
  }

  // Page: a soft light at the top fading into the page colour. Dark: a deep teal-grey, never pure black (owner
  // 2026-11-27: a fully black page felt uncomfortable).
  /// The page behind the cards of the older pages that painted their own cream: the new look's one page colour.
  static Color get page => _fresh ? bg : adapt(const Color(0xFFFFF6E8));
  static Color get bgTop => _pick(const Color(0xFFFFFBF3), _fresh ? const Color(0xFF162122) : const Color(0xFF1D2A2B));
  static Color get bg => _pick(_fresh ? const Color(0xFFFFFBF3) : const Color(0xFFFFF6E8), const Color(0xFF162122));

  // The new look's counter (the teal chat box at the bottom of every page) and what stands on it.
  static Color get dock => _pick(const Color(0xFF0B3F43), const Color(0xFF0A3538));
  static Color get dockRaised => _pick(const Color(0xFF17555A), const Color(0xFF174E52));
  static const dockInk = Color(0xFFFFF6E8);
  static const dockSoft = Color(0xFFBFD6D6);

  /// The new look: the person's own words in the chat.
  static Color get saidTint => _pick(const Color(0xFFE2EFED), const Color(0xFF1B4547));

  /// The small pictures of a page in Settings' theme row: they show the OTHER look too, so they never change.
  static const previewLight = Color(0xFFFFFBF3);
  static const previewDark = Color(0xFF162122);
  static const previewCounter = Color(0xFF0B3F43);
  static const previewLightLine = Color(0xFFDCCBB0);
  static const previewDarkLine = Color(0xFF46605F);

  /// Behind the open drawer.
  static const drawerScrim = Color(0xA60B1F21);

  // The drawn logo (owner 2026-12-10 option A): teal tile, cream brain, gold arrow. The same in light and dark.
  static const logoTile = Color(0xFF0B3F43);
  static const logoBrain = Color(0xFFFFF6E8);
  static const logoArrow = Color(0xFFF0BC3F);

  // Cards.
  static Color get cardA => _pick(const Color(0xFFFFFFFF), const Color(0xFF213031));
  static Color get cardB => _pick(const Color(0xFFFFFBF4), const Color(0xFF1E2C2D));
  static Color get raised => _pick(const Color(0xFFFFF0DA), const Color(0xFF2A3B3C));
  static Color get line => _pick(const Color(0xFFEBD9BF), const Color(0xFF365052));

  /// The header bar: deep teal in both looks (a little deeper at night), white letters on it.
  static Color get headerBar => _pick(const Color(0xFF0B3F43), const Color(0xFF0A3538));
  static const headerInk = Color(0xFFFFFFFF);

  // The brand lockup (AskodoxBrand), owner 2026-12-10 logo option A + 2026-12-22 Command Center colours: "ASKO" deep
  // teal and "DOX" gold. [brandViolet] keeps its old name (camera pages use it as a marker colour) but is the gold that
  // can be read on the cream page; [brandLight] = the Command Center gold, for dark / teal surfaces.
  static const brandInk = Color(0xFF0B3F43);
  static const brandViolet = Color(0xFFA9761A);
  static const brandLight = Color(0xFFF0BC3F);

  // Text.
  static Color get text => _pick(const Color(0xFF2B1A0B), const Color(0xFFF2ECE3));
  static Color get muted => _pick(const Color(0xFF6B5A47), const Color(0xFFB9B0A4));

  // The one accent (buttons, chips, the number that matters): the Command Center gold, dark letters on it.
  static Color get accent => _pick(const Color(0xFFF0BC3F), const Color(0xFFF2C75A));
  static const onAccent = Color(0xFF2B1200);
  /// Gold that can be SEEN on the cream page (icons, small marks; 3.7:1). Letters on a page stay [text] / [accentText]:
  /// gold letters on cream cannot be read.
  static Color get accentInk => _pick(const Color(0xFFA9761A), const Color(0xFFF2C75A));

  /// Dark ink for letters / icons on a LIGHT fill (saffron, mint, sky ...). Owner 2026-12-10: white on a light fill was unreadable.
  static const inkOnLight = Color(0xFF2B1A0B);

  /// The ink that can be read on [fill]: dark ink on light fills, white on dark ones.
  static Color inkOn(Color fill) => fill.computeLuminance() > 0.35 ? inkOnLight : const Color(0xFFFFFFFF);
  static Color get accentText => _pick(const Color(0xFF0F5E63), const Color(0xFF72D0D3));
  /// Page tile tones on the home grid (owner 2026-12-18 step groups): one name per tone, so a new tile never writes
  /// its own colour.
  static const tileTeal = Color(0xFF0F5E63);
  static const tileGreen = Color(0xFF2B823E);
  static const tileOrange = Color(0xFFCA4816);
  static const tileRust = Color(0xFFC15315);
  static const tileSea = Color(0xFF297F74);
  static const tilePine = Color(0xFF27815C);
  static Color get good => _pick(const Color(0xFF167A4B), const Color(0xFF63D29C));
  /// Something that cannot wait (camera alerts passed on); text on light cards.
  static Color get bad => _pick(const Color(0xFFB42318), const Color(0xFFFF8A80));

  /// What used to be white: a card's face, and the letters / icons on a filled button.
  static Color get sheet => cardA;
  static const sheet70 = Color(0xB3FFFFFF);
  static const sheet54 = Color(0x8AFFFFFF);

  /// The toy town (town_map.dart): its picture is always by day, so its sand, letters and paper do not turn with the theme.
  static const Color townSand = Color(0xFFF3E6C8), townInk = Color(0xFF0B3F43), townPaper = Color(0xFFFFF6E6);

  /// A soft teal tint behind teal icons, and the "check this" (warning) card.
  static Color get tealTint => _fresh ? saidTint : _pick(const Color(0xFFCCFBF1), const Color(0xFF1B4547));
  static Color get warnBg => _pick(const Color(0xFFFEF3C7), const Color(0xFF3B3216));
  static Color get warnText => _pick(const Color(0xFF78350F), const Color(0xFFF6D88E));
  static Color get warnStrong => _pick(const Color(0xFFB45309), const Color(0xFFF2A65A));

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
  /// The small tag on a printed QR poster (paper: the same in both looks).
  static const posterTint = Color(0xFFE2EFED);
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

  /// The new look's letters: fetched once (askodox_font_loader.dart), Noto draws until they are here.
  static const freshFont = 'AnekTelugu';
  static String get letters => _fresh ? freshFont : font;

  /// Money and counts line up in columns.
  static const figures = <FontFeature>[FontFeature.tabularFigures()];

  static LinearGradient get cardGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [cardA, cardB],
      );

  static RadialGradient get pageGradient => RadialGradient(
        center: const Alignment(0, -1),
        radius: 1.1,
        colors: [bgTop, bg],
        stops: const [0, .62],
      );

  /// A colour written by hand on a page (from before the light / dark choice), as it should look now: itself in the
  /// light look; in the dark look its lightness turns over (cream pages -> deep teal-grey, brown letters -> soft
  /// white) while its hue stays, so pairs written together keep their contrast. Never black: the darkest is 12 %.
  static Color adapt(Color c) {
    if (!_dark) return c;
    final hsl = HSLColor.fromColor(c);
    final l = (.12 + (1 - hsl.lightness) * .80).clamp(0.0, 1.0);
    // The new look: a cream surface or line becomes the page's own teal-grey, not brown (warning yellows keep their hue).
    if (_fresh && hsl.lightness > .8 && hsl.hue >= 20 && hsl.hue <= 42) {
      return HSLColor.fromAHSL(c.a, 185, .2, l.clamp(0.0, .30)).toColor();
    }
    // Very light tints (cream, pale mint) become calm dark surfaces, not loud dark colours.
    final s = hsl.lightness > .85 ? hsl.saturation * .35 : hsl.saturation;
    return hsl.withLightness(l).withSaturation(s.clamp(0.0, 1.0)).toColor().withValues(alpha: c.a);
  }

  /// WCAG contrast ratio of two colours (4.5 is the least for small text).
  static double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + .05) / (lo + .05);
  }
}

/// Picture colours of the today board (owner 2026-12-19): sky, hill, jar, flowers. Like the camera colours they are the
/// same in the light and the dark look, because they draw a picture, not the page.
abstract final class AskodoxBoardArt {
  static const bud = Color(0xFFF2A65A);
  static const coin = Color(0xFFF2C14E);
  static const dawnGround = Color(0xFF9CCB95);
  static const dawnMid = Color(0xFFFFE3B3);
  static const dawnTop = Color(0xFFF6B48B);
  static const dot = Color(0x33000000);
  static const eveningGround = Color(0xFF6E9E6B);
  static const eveningMid = Color(0xFFF9C784);
  static const eveningTop = Color(0xFFF08A5D);
  static const flagOff = Color(0xFFBDBDBD);
  static const flagOn = Color(0xFFFF8A3D);
  static const gold = Color(0xFFFFD36E);
  static const hill = Color(0xFF6A9C7A);
  static const hillNight = Color(0xFF4E7A5C);
  static const hillSky = Color(0xFFDDF0FA);
  static const hillSkyNight = Color(0xFF233B4A);
  static const jarGlass = Color(0x14000000);
  static const jarGlassNight = Color(0x22FFFFFF);
  static const jarMoney = Color(0xFF2B8244);
  static const jarRim = Color(0xFF8AA3A8);
  static const labelNight = Color(0xFFF2ECE3);
  static const leaf = Color(0xFF6DB56E);
  static const moon = Color(0xFFF4F1DE);
  static const morningGround = Color(0xFF8CC98A);
  static const morningMid = Color(0xFFFFE6AE);
  static const morningTop = Color(0xFF86CDF2);
  static const nightGround = Color(0xFF2F4A3A);
  static const nightMid = Color(0xFF2E4372);
  static const nightTop = Color(0xFF1B2A4A);
  static const noonGround = Color(0xFF7DBE7C);
  static const noonMid = Color(0xFFBFE4F7);
  static const noonTop = Color(0xFF5DB4EA);
  static const petal = Color(0xFFE85D75);
  static const pole = Color(0xFF2B1A0B);
  static const ringTrack = Color(0x55FFFFFF);
  static const shadow = Color(0x99000000);
  static const starTrail = Color(0xCCFFFFFF);
  static const stem = Color(0xFF3F8F4E);
  static const sun = Color(0xFFFFC93C);
  static const teal = Color(0xFF0F5E63);
  static const white = Color(0xFFFFFFFF);
}

/// The whole app's theme in the new look. Used by `AppTheme.light` and `askodoxInnerTheme` when `askodoxNewLookOn`.
ThemeData askodoxLookTheme() {
  final text = AskodoxLook.text;
  final brightness = AskodoxLook.isDark ? Brightness.dark : Brightness.light;
  // The new look: a soft fill (tonal buttons, picked segments, round picture backs) is the calm teal, never a brown.
  final soft = AskodoxLook.fresh ? AskodoxLook.saidTint : null;
  final onSoft = AskodoxLook.fresh ? text : null;
  final scheme = ColorScheme.fromSeed(
    seedColor: AskodoxLook.accent,
    brightness: brightness,
  ).copyWith(
    primaryContainer: soft,
    onPrimaryContainer: onSoft,
    secondaryContainer: soft,
    onSecondaryContainer: onSoft,
    tertiaryContainer: soft,
    onTertiaryContainer: onSoft,
    primary: AskodoxLook.accent,
    onPrimary: AskodoxLook.onAccent,
    secondary: AskodoxLook.accentText,
    onSecondary: AskodoxLook.onAccent,
    surface: AskodoxLook.cardB,
    onSurface: text,
    surfaceTint: Colors.transparent,
    outline: AskodoxLook.line,
  );
  final fresh = AskodoxLook.fresh; // the new look: bigger calm letters, thin lines, round buttons
  final radius14 = BorderRadius.circular(fresh ? 18 : 16);
  final fieldBorder = OutlineInputBorder(
    borderRadius: radius14,
    borderSide: BorderSide(color: AskodoxLook.line, width: fresh ? 1 : 1.5),
  );
  final label = TextStyle(
    fontFamily: AskodoxLook.letters,
    fontFamilyFallback: askodoxFontFallback,
    fontWeight: FontWeight.w700,
    fontSize: fresh ? 16.5 : null,
  );
  final buttonShape = RoundedRectangleBorder(borderRadius: fresh ? BorderRadius.circular(26) : radius14);
  var words = ThemeData(brightness: brightness).textTheme.apply(
        fontFamily: AskodoxLook.letters,
        fontFamilyFallback: askodoxFontFallback,
        bodyColor: text,
        displayColor: text,
      );
  if (fresh) {
    TextStyle? size(TextStyle? s, double size, [FontWeight weight = FontWeight.w400]) =>
        s?.copyWith(fontSize: size, height: 1.4, letterSpacing: 0, fontWeight: weight);
    words = words.copyWith(
      bodyLarge: size(words.bodyLarge, 16.5),
      bodyMedium: size(words.bodyMedium, 16),
      bodySmall: size(words.bodySmall, 14.5),
      titleLarge: size(words.titleLarge, 21, FontWeight.w700),
      titleMedium: size(words.titleMedium, 18, FontWeight.w700),
      titleSmall: size(words.titleSmall, 16, FontWeight.w700),
      headlineLarge: size(words.headlineLarge, 28, FontWeight.w700),
      headlineMedium: size(words.headlineMedium, 25, FontWeight.w700),
      headlineSmall: size(words.headlineSmall, 23, FontWeight.w700),
      labelLarge: size(words.labelLarge, 16.5, FontWeight.w700),
    );
  }
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: AskodoxLook.bg,
    canvasColor: AskodoxLook.bg,
    textTheme: words,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      backgroundColor: AskodoxLook.bg,
      foregroundColor: text,
      surfaceTintColor: Colors.transparent,
      systemOverlayStyle: AskodoxLook.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      titleTextStyle: TextStyle(
        fontFamily: AskodoxLook.letters,
        fontFamilyFallback: askodoxFontFallback,
        fontSize: fresh ? 19 : 20,
        fontWeight: fresh ? FontWeight.w700 : FontWeight.w800,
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
        side: BorderSide(color: AskodoxLook.line, width: fresh ? 1 : 1.5),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AskodoxLook.cardA,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: AskodoxLook.cardA,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    dividerTheme: DividerThemeData(color: AskodoxLook.line, thickness: 1, space: 1),
    listTileTheme: ListTileThemeData(
      iconColor: AskodoxLook.accentText,
      textColor: text,
      titleTextStyle: TextStyle(
        fontFamily: AskodoxLook.letters,
        fontFamilyFallback: askodoxFontFallback,
        fontSize: fresh ? 16.5 : 15,
        height: fresh ? 1.4 : null,
        fontWeight: FontWeight.w700,
        color: text,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: AskodoxLook.letters,
        fontFamilyFallback: askodoxFontFallback,
        fontSize: fresh ? 15 : 12.5,
        height: fresh ? 1.4 : null,
        color: AskodoxLook.muted,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: AskodoxLook.accent,
        foregroundColor: AskodoxLook.onAccent,
        minimumSize: Size(48, fresh ? 52 : 48),
        shape: buttonShape,
        textStyle: label,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: text,
        minimumSize: Size(48, fresh ? 52 : 48),
        side: BorderSide(color: AskodoxLook.line, width: fresh ? 1 : 1.5),
        shape: buttonShape,
        textStyle: label,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: AskodoxLook.accentText, textStyle: label),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: fresh ? AskodoxLook.sheet : AskodoxLook.bg,
      labelStyle: TextStyle(
        fontFamily: AskodoxLook.letters,
        fontFamilyFallback: askodoxFontFallback,
        color: fresh ? text : AskodoxLook.accentText,
        fontWeight: fresh ? FontWeight.w400 : FontWeight.w700,
        fontSize: fresh ? 15.5 : null,
      ),
      selectedColor: fresh ? AskodoxLook.saidTint : null,
      checkmarkColor: fresh ? AskodoxLook.accentText : null,
      side: fresh
          ? WidgetStateBorderSide.resolveWith((s) =>
              BorderSide(color: s.contains(WidgetState.selected) ? AskodoxLook.accentText : AskodoxLook.line))
          : BorderSide(color: AskodoxLook.accent),
      shape: const StadiumBorder(),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AskodoxLook.cardA,
      hintStyle: TextStyle(fontFamilyFallback: askodoxFontFallback, color: AskodoxLook.muted),
      border: fieldBorder,
      enabledBorder: fieldBorder,
      focusedBorder: OutlineInputBorder(
        borderRadius: radius14,
        borderSide: BorderSide(color: AskodoxLook.accentText, width: 2),
      ),
    ),
    // The new look: a short word from the app rises from the counter, in the counter's colours.
    snackBarTheme: fresh
        ? SnackBarThemeData(
            backgroundColor: AskodoxLook.dockRaised,
            contentTextStyle: TextStyle(
                fontFamily: AskodoxLook.letters,
                fontFamilyFallback: askodoxFontFallback,
                fontSize: 16,
                height: 1.4,
                color: AskodoxLook.dockInk),
            actionTextColor: AskodoxLook.accent,
            behavior: SnackBarBehavior.floating,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          )
        : null,
    tabBarTheme: fresh
        ? TabBarThemeData(
            labelColor: AskodoxLook.accentText,
            unselectedLabelColor: AskodoxLook.muted,
            indicatorColor: AskodoxLook.accentText,
            dividerColor: AskodoxLook.line,
            labelStyle: label,
            unselectedLabelStyle: label.copyWith(fontWeight: FontWeight.w400),
          )
        : null,
    floatingActionButtonTheme: fresh
        ? FloatingActionButtonThemeData(
            backgroundColor: AskodoxLook.accent,
            foregroundColor: AskodoxLook.onAccent,
            elevation: 0,
            focusElevation: 0,
            hoverElevation: 0,
            highlightElevation: 0,
            extendedTextStyle: label,
            shape: const StadiumBorder(),
          )
        : null,
    segmentedButtonTheme: fresh
        ? SegmentedButtonThemeData(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.selected) ? AskodoxLook.saidTint : AskodoxLook.sheet),
              foregroundColor: WidgetStateProperty.all(AskodoxLook.text),
              side: WidgetStateProperty.all(BorderSide(color: AskodoxLook.line)),
            ),
          )
        : null,
    progressIndicatorTheme:
        fresh ? ProgressIndicatorThemeData(color: AskodoxLook.accentText, linearTrackColor: AskodoxLook.line) : null,
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? AskodoxLook.good : (AskodoxLook.fresh ? AskodoxLook.line : AskodoxLook.adapt(const Color(0xFFCBB896))),
      ),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 72,
      backgroundColor: AskodoxLook.cardB,
      indicatorColor: AskodoxLook.raised,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontFamily: AskodoxLook.letters, fontFamilyFallback: askodoxFontFallback, color: text),
      ),
      iconTheme: WidgetStatePropertyAll(IconThemeData(color: text)),
    ),
    expansionTileTheme: ExpansionTileThemeData(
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
  Widget build(BuildContext context) => AskodoxLetterSize(on: false, child: Theme(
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
      ));
}


/// A button that deletes / removes / signs out (design rule 2026-12-22, from the owner's design videos): never the gold
/// main colour. Red letters and a red line, so the safe choice stays the obvious one.
ButtonStyle askodoxDangerStyle() => FilledButton.styleFrom(
      backgroundColor: AskodoxLook.cardA,
      foregroundColor: AskodoxLook.bad,
      side: BorderSide(color: AskodoxLook.bad, width: 1.5),
    );
