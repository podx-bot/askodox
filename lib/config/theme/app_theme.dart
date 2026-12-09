import 'package:flutter/material.dart';

import '../../core/ui/ui_switches.dart';
import 'askodox_design_tokens.dart';
import 'askodox_look.dart';
import 'askodox_fonts.dart';

abstract final class AppTheme {
  static ThemeData get light => askodoxNewLookOn ? askodoxLookTheme() : _theme(Brightness.light);
  static ThemeData get dark => _theme(Brightness.dark);

  static ThemeData _theme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final colors = ColorScheme.fromSeed(
      seedColor: AskodoxDesignTokens.violet500,
      brightness: brightness,
      surface: isDark ? AskodoxDesignTokens.surface : AskodoxLook.sheet,
    );

    final foreground = isDark ? AskodoxLook.sheet : const Color(0xFF0B4542);
    final muted = isDark ? const Color(0xFFB9D3CB) : const Color(0xFF252E41);
    final cardColor = isDark ? AskodoxDesignTokens.surfaceRaised : AskodoxLook.sheet;
    final outline = isDark ? AskodoxDesignTokens.outline : const Color(0xFFB9D3CB);
    final inputFill = isDark ? AskodoxDesignTokens.surfaceRaised : AskodoxLook.sheet;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colors,
      scaffoldBackgroundColor: isDark ? AskodoxDesignTokens.ink : const Color(0xFFA7B0C8),
      textTheme: ThemeData(brightness: brightness).textTheme.apply(
            bodyColor: foreground,
            displayColor: foreground,
            fontFamilyFallback: askodoxFontFallback,
          ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        backgroundColor: isDark ? Colors.transparent : AskodoxLook.cardA,
        foregroundColor: foreground,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        surfaceTintColor: cardColor,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: outline),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: inputFill,
        hintStyle: TextStyle(fontFamilyFallback: askodoxFontFallback, color: muted),
        prefixIconColor: isDark ? AskodoxDesignTokens.violet100 : const Color(0xFF192C4D),
        suffixIconColor: isDark ? AskodoxDesignTokens.violet100 : const Color(0xFF192C4D),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(
            color: isDark ? AskodoxDesignTokens.violet300 : const Color(0xFF8EB7FF),
            width: 1.7,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: isDark ? AskodoxDesignTokens.surfaceRaised : const Color(0xFF272E3C),
        labelStyle: TextStyle(fontFamilyFallback: askodoxFontFallback, color: foreground),
        side: BorderSide(color: outline),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: isDark ? AskodoxDesignTokens.surface : AskodoxLook.cardA,
        indicatorColor: isDark ? AskodoxDesignTokens.surfaceRaised : const Color(0xFF1B3424),
        labelTextStyle: WidgetStatePropertyAll(TextStyle(fontFamilyFallback: askodoxFontFallback, color: foreground)),
        iconTheme: WidgetStatePropertyAll(IconThemeData(color: foreground)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        ),
      ),
    );
  }
}
