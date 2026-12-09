import 'package:flutter/material.dart';

abstract final class AskodoxDesignTokens {
  static const Color violet100 = Color(0xFF2B194D);
  static const Color violet300 = Color(0xFF8A5CF6);
  static const Color violet500 = Color(0xFF603EFF);
  static const Color electricBlue = Color(0xFF2F7BFF);
  static const Color cyan = Color(0xFF39C8FF);
  static const Color ink = Color(0xFFA0A9CF);
  static const Color navy = Color(0xFF929ADD);
  static const Color surface = Color(0xFF99A1D6);
  static const Color surfaceRaised = Color(0xFF9CA3D3);
  static const Color outline = Color(0xFFA0A7CF);
  static const Color white = Color(0xFF0B4542);

  static const LinearGradient brandGradient = LinearGradient(
    colors: [violet100, violet300, violet500, electricBlue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient backgroundGradient = LinearGradient(
    colors: [Color(0xFF9398DD), Color(0xFF9A98D8), Color(0xFFA18DE2)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );
}
