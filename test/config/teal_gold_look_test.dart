import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';

/// Owner 2026-12-22: the whole app in the Command Center colours -- deep teal header, gold accent, "ASKO" teal +
/// "DOX" gold. Letters must stay readable on every filled colour (4.5 = small text).
void main() {
  tearDown(() => AskodoxLook.setDark(false));

  test('the accent is the Command Center gold in the light look', () {
    AskodoxLook.setDark(false);
    expect(AskodoxLook.accent, const Color(0xFFF0BC3F));
    expect(AskodoxLook.headerBar, const Color(0xFF0B3F43));
  });

  for (final dark in [false, true]) {
    test('letters can be read on gold and on the header (dark: $dark)', () {
      AskodoxLook.setDark(dark);
      expect(AskodoxLook.contrast(AskodoxLook.onAccent, AskodoxLook.accent), greaterThanOrEqualTo(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.inkOn(AskodoxLook.accent), AskodoxLook.accent), greaterThanOrEqualTo(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.headerInk, AskodoxLook.headerBar), greaterThanOrEqualTo(4.5));
    });
  }

  test('the wordmark colours: teal + gold that can be read on the cream page and on the teal header', () {
    AskodoxLook.setDark(false);
    expect(AskodoxLook.contrast(AskodoxLook.brandInk, AskodoxLook.bg), greaterThanOrEqualTo(4.5));
    expect(AskodoxLook.contrast(AskodoxLook.brandViolet, AskodoxLook.bg), greaterThanOrEqualTo(3.0)); // large bold letters
    expect(AskodoxLook.contrast(AskodoxLook.brandLight, AskodoxLook.headerBar), greaterThanOrEqualTo(4.5));
  });
}
