import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_theme_choice.dart';
import 'package:podx/shared/widgets/header_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-19: light / dark / same as phone, one tap, kept on the phone.
void main() {
  tearDown(() {
    AskodoxLook.setDark(false);
    askodoxThemeChoice.value = AskodoxThemeChoice.light;
  });

  test('dark shows for "dark", and for "same as phone" only while the phone is dark', () {
    expect(askodoxDarkFor(AskodoxThemeChoice.light, Brightness.dark), isFalse);
    expect(askodoxDarkFor(AskodoxThemeChoice.dark, Brightness.light), isTrue);
    expect(askodoxDarkFor(AskodoxThemeChoice.phone, Brightness.dark), isTrue);
    expect(askodoxDarkFor(AskodoxThemeChoice.phone, Brightness.light), isFalse);
    expect(askodoxThemeChoiceFrom('dark'), AskodoxThemeChoice.dark);
    expect(askodoxThemeChoiceFrom('system'), AskodoxThemeChoice.phone);
    expect(askodoxThemeChoiceFrom('purple'), isNull);
  });

  test('the light look is exactly the look everyone knows; a written colour stays itself in it', () {
    expect(AskodoxLook.isDark, isFalse);
    expect(AskodoxLook.bg, const Color(0xFFFFF6E8));
    expect(AskodoxLook.text, const Color(0xFF2B1A0B));
    expect(AskodoxLook.accentText, const Color(0xFF0F5E63));
    expect(AskodoxLook.adapt(const Color(0xFFDFF3EC)), const Color(0xFFDFF3EC));
    expect(AppTheme.light.brightness, Brightness.light);
  });

  test('the dark look is readable, never pure black, and the theme follows it', () {
    AskodoxLook.setDark(true);
    expect(AppTheme.light.brightness, Brightness.dark);
    expect(AppTheme.light.scaffoldBackgroundColor, AskodoxLook.bg);
    for (final bg in [AskodoxLook.bg, AskodoxLook.bgTop, AskodoxLook.cardA, AskodoxLook.cardB]) {
      expect(bg.computeLuminance(), greaterThan(0.005), reason: 'owner: a fully black page felt uncomfortable');
      for (final ink in [AskodoxLook.text, AskodoxLook.muted, AskodoxLook.accentText, AskodoxLook.good]) {
        expect(AskodoxLook.contrast(ink, bg), greaterThanOrEqualTo(4.5));
      }
    }
    expect(AskodoxLook.contrast(AskodoxLook.warnText, AskodoxLook.warnBg), greaterThanOrEqualTo(4.5));
    expect(AskodoxLook.contrast(AskodoxLook.onAccent, AskodoxLook.accent), greaterThanOrEqualTo(4.5));
    // Letters written on a filled button with the card colour stay readable on the dark-look fills.
    for (final fill in [AskodoxLook.accentText, AskodoxLook.good]) {
      expect(AskodoxLook.contrast(AskodoxLook.sheet, fill), greaterThanOrEqualTo(4.5));
    }
    // A cream card + brown letters written by hand turn into a dark card + light letters, still readable.
    final card = AskodoxLook.adapt(const Color(0xFFFFF6E8));
    final ink = AskodoxLook.adapt(const Color(0xFF2B1A0B));
    expect(card.computeLuminance(), lessThan(0.05));
    expect(AskodoxLook.contrast(ink, card), greaterThanOrEqualTo(4.5));
    // Paper, the header and camera screens keep their own colours.
    expect(AskodoxLook.paperWhite, const Color(0xFFFFFFFF));
    expect(AskodoxLook.contrast(AskodoxLook.headerInk, AskodoxLook.headerBar), greaterThanOrEqualTo(4.5));
  });

  testWidgets('one tap on Dark in the theme row turns the look and keeps it on the phone', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: Builder(builder: (context) => AskodoxThemeRow(te: true, color: AskodoxLook.accentText)))));
    expect(find.text('వైట్'), findsOneWidget);
    expect(find.text('డార్క్'), findsOneWidget);
    expect(find.text('ఫోన్ లాగా'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxMenuTheme-dark')));
    await tester.pumpAndSettle();
    expect(AskodoxLook.isDark, isTrue);
    expect(askodoxThemeChoice.value, AskodoxThemeChoice.dark);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(askodoxThemeChoiceKey), 'dark');
    // The row itself was drawn again in the dark look.
    final card = tester.widget<Material>(find.byKey(const ValueKey('askodoxMenu-theme')));
    expect(card.color, AskodoxLook.cardA);
    await tester.tap(find.byKey(const ValueKey('askodoxMenuTheme-light')));
    await tester.pumpAndSettle();
    expect(AskodoxLook.isDark, isFalse);
    expect(prefs.getString(askodoxThemeChoiceKey), 'light');
  });
}
