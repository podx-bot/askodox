import 'package:flutter/widgets.dart';

/// Owner 2026-12-04: ASKODOX must fit every screen -- small Android phones, big phones, foldables, Android tablets,
/// iPhones and iPads (portrait, landscape and split screen). ONE place decides the layout size, by the width the page
/// really has (never by the device name), so a phone in landscape or an iPad in split view gets the right layout.
enum AskodoxScreenSize {
  /// One column: chat, then the buttons (every phone, an iPad in a narrow split view).
  phone,

  /// Two parts side by side: chat / list on the left, the opened work on the right (foldables, iPad mini, 8" tabs).
  smallTablet,

  /// Three parts: pins / menu, chat, work panel (10-13" tablets, iPad, iPad Pro, landscape).
  largeTablet,
}

/// Width (logical pixels) where two parts start.
const double askodoxTwoPaneWidth = 600;

/// Width where three parts start.
const double askodoxThreePaneWidth = 900;

/// Pure: the layout size for a width.
AskodoxScreenSize askodoxScreenSizeFor(double width) {
  if (width >= askodoxThreePaneWidth) return AskodoxScreenSize.largeTablet;
  if (width >= askodoxTwoPaneWidth) return AskodoxScreenSize.smallTablet;
  return AskodoxScreenSize.phone;
}

/// The layout size of the screen this [context] is drawn on.
AskodoxScreenSize askodoxScreenSize(BuildContext context) => askodoxScreenSizeFor(MediaQuery.sizeOf(context).width);

/// True when the page has room for two parts side by side.
bool askodoxIsWide(BuildContext context) => askodoxScreenSize(context) != AskodoxScreenSize.phone;

/// How many tiles fit in a row at [width] (tiles at least [minTile] wide), between [min] and [max].
int askodoxGridColumns(double width, {double minTile = 160, int min = 2, int max = 6}) {
  final n = (width / minTile).floor();
  if (n < min) return min;
  if (n > max) return max;
  return n;
}
